-- Login kasir di https://educbt.xallyandra.id/kasir/
-- Kasir hanya bisa membuat akun pelanggan, melihat riwayatnya, dan mengirim akun itu.
-- Akun dan sesi kasir disimpan terpisah dari guru/siswa, jadi tidak bisa membuka soal, nilai, atau pengaturan.
-- Admin mengelola kasir di menu Pembelian.
-- Jalankan sekali di Supabase > SQL Editor, SETELAH file 007. Aman dijalankan ulang.
-- Jika ada bagian yang tidak cocok, seluruh perubahan dibatalkan otomatis.
-- Cara mengembalikan: jalankan 008-kembalikan.sql

begin;

create table if not exists public.cbt_cadangan_fungsi_008 (
  nama text primary key, definisi text not null, dibuat timestamptz default now()
);
create table if not exists public.cbt_kasir (
  id bigint generated always as identity primary key,
  nama text not null, username text not null, sandi_hash text not null, aktif boolean not null default true,
  dibuat timestamptz not null default now(), terakhir_masuk timestamptz
);
create unique index if not exists cbt_kasir_username on public.cbt_kasir (lower(username));
create table if not exists public.cbt_kasir_sesi (
  token_hash text primary key, kasir_id bigint not null references public.cbt_kasir (id) on delete cascade, berakhir timestamptz not null
);
create table if not exists public.cbt_kasir_gagal (
  id bigint generated always as identity primary key, ip text not null default '', waktu timestamptz not null default now()
);
alter table public.cbt_pembelian add column if not exists kasir text not null default '';
alter table public.cbt_pembelian add column if not exists dikirim timestamptz;
do $$ declare t text; begin
  foreach t in array array['cbt_cadangan_fungsi_008','cbt_kasir','cbt_kasir_sesi','cbt_kasir_gagal'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
  end loop;
end $$;

-- Semua tindakan dari halaman kasir
create or replace function public.cbt_kasir_api(p_aksi text, p_token text, p jsonb)
returns jsonb language plpgsql security definer set search_path to 'public', 'extensions' as $f$
declare
  h jsonb := coalesce(nullif(current_setting('request.headers', true), ''), '{}')::jsonb;
  v_ip text := coalesce(h->>'cf-connecting-ip', split_part(h->>'x-forwarded-for', ',', 1), '');
  k public.cbt_kasir%rowtype; v_token text; v_hash text; v_res jsonb; v_ref text;
begin
  if p_aksi = 'kasirLogin' then
    delete from public.cbt_kasir_gagal where waktu < now() - interval '15 minutes';
    delete from public.cbt_kasir_sesi where berakhir < now();
    if (select count(*) from public.cbt_kasir_gagal where ip = v_ip) >= 10 then
      return jsonb_build_object('success', false, 'message', 'Terlalu banyak percobaan. Silakan coba lagi 15 menit lagi.');
    end if;
    select * into k from public.cbt_kasir where lower(username) = lower(trim(coalesce(p->>'username', ''))) and aktif;
    if k.id is null or k.sandi_hash <> crypt(coalesce(p->>'password', ''), k.sandi_hash) then
      insert into public.cbt_kasir_gagal (ip) values (v_ip);
      return jsonb_build_object('success', false, 'message', 'Username atau password salah.');
    end if;
    v_token := encode(gen_random_bytes(24), 'hex');
    insert into public.cbt_kasir_sesi values (encode(digest(v_token, 'sha256'), 'hex'), k.id, now() + interval '12 hours');
    update public.cbt_kasir set terakhir_masuk = now() where id = k.id;
    return jsonb_build_object('success', true, 'token', v_token, 'nama', k.nama);
  end if;

  v_hash := encode(digest(coalesce(p_token, ''), 'sha256'), 'hex');
  if p_aksi = 'kasirKeluar' then
    delete from public.cbt_kasir_sesi where token_hash = v_hash;
    return jsonb_build_object('success', true);
  end if;
  select c.* into k from public.cbt_kasir_sesi s join public.cbt_kasir c on c.id = s.kasir_id
  where s.token_hash = v_hash and s.berakhir > now() and c.aktif;
  if k.id is null then
    return jsonb_build_object('success', false, 'keluar', true, 'message', 'Sesi sudah berakhir. Silakan masuk lagi.');
  end if;
  update public.cbt_kasir_sesi set berakhir = now() + interval '12 hours' where token_hash = v_hash;

  if p_aksi = 'kasirTambah' then
    -- Hanya isian pesanan yang diteruskan, supaya kasir tidak bisa memakai fungsi admin lainnya
    v_res := public.cbt_admin_pembelian('prosesPembelian', '{"IsAdmin": true}', jsonb_build_object(
      'pesanan', p->>'pesanan', 'nama', p->>'nama', 'email', p->>'email', 'telepon', p->>'telepon', 'kode', p->>'kode', 'jumlah', coalesce(p->>'jumlah', '1')));
    if not (v_res->>'success')::boolean then return v_res; end if;
    v_ref := public.cbt_rapikan_ref(p->>'pesanan');
    update public.cbt_pembelian set kasir = k.nama, judul = 'Ditambahkan kasir: ' || (p->>'kode')
    where public.cbt_rapikan_ref(ref) = v_ref and item < 0 and kode_produk = p->>'kode';
    return jsonb_build_object('success', true, 'message', 'Akun sudah dibuat.');
  elsif p_aksi = 'kasirTerkirim' then
    update public.cbt_pembelian b set dikirim = now()
    where b."StudentID" is not null and exists (select 1 from public.cbt_pembelian x
      where x.id = (p->>'id')::bigint and x.ref = b.ref and x.item = b.item);
    return jsonb_build_object('success', found);
  elsif p_aksi = 'kasirData' then
    return jsonb_build_object('success', true, 'nama', k.nama,
      'produk', (select coalesce(jsonb_agg(jsonb_build_object('kode', l.kode, 'kelas', c."ClassName", 'hari', l.hari,
          'ujian', (select count(*) from public.exams e where e."Status" = 'Aktif' and l."ClassID" = any(string_to_array(coalesce(e."ClassIDs", ''), ',')))
        ) order by l.kode), '[]') from public.cbt_produk_lynk l join public.classes c on c."ClassID" = l."ClassID"),
      'pembelian', (select coalesce(jsonb_agg(x order by x.id desc), '[]') from (
        select b.id, b.ref, b.item, b.nama, b.email, b.telepon, b.kode_produk kode, b.kasir, b.dibuat, b.dikirim, b.diambil,
          s."ClassName" kelas, s."Username" username, s."PlainPassword" sandi, s."AccessDays" hari
        from public.cbt_pembelian b join public.students s on s."StudentID" = b."StudentID" order by b.id desc limit 300) x));
  end if;
  return jsonb_build_object('success', false, 'message', 'Tindakan tidak dikenali.');
end $f$;

-- Admin mengelola akun kasir
create or replace function public.cbt_admin_kasir(p_aksi text, p_sess jsonb, p jsonb)
returns jsonb language plpgsql security definer set search_path to 'public', 'extensions' as $f$
declare
  v_id bigint := nullif(p->>'id', '')::bigint;
  v_nama text := left(trim(coalesce(p->>'nama', '')), 80);
  v_user text := lower(trim(coalesce(p->>'username', '')));
  v_sandi text := coalesce(p->>'password', '');
  v_aktif boolean := coalesce(p->>'aktif', 'true') = 'true';
begin
  if not coalesce((p_sess->>'IsAdmin')::boolean, false) or coalesce((p_sess->>'IsProctor')::boolean, false) then
    raise exception 'Akses Ditolak: Fitur ini hanya untuk Administrator.';
  end if;
  if p_aksi = 'saveKasir' then
    if v_nama = '' then return jsonb_build_object('success', false, 'message', 'Isi nama kasir.'); end if;
    if v_user !~ '^[a-z0-9._-]{4,30}$' then
      return jsonb_build_object('success', false, 'message', 'Username 4 sampai 30 huruf kecil atau angka, tanpa spasi.');
    end if;
    if (v_id is null or v_sandi <> '') and (length(v_sandi) < 8 or octet_length(v_sandi) > 72 or lower(v_sandi) = v_user) then
      return jsonb_build_object('success', false, 'message', 'Password minimal 8 karakter dan tidak sama dengan username.');
    end if;
    if exists (select 1 from public.cbt_kasir where lower(username) = v_user and id is distinct from v_id) then
      return jsonb_build_object('success', false, 'message', 'Username ini sudah dipakai kasir lain.');
    end if;
    if v_id is null then
      insert into public.cbt_kasir (nama, username, sandi_hash) values (v_nama, v_user, crypt(v_sandi, gen_salt('bf', 10)));
    else
      update public.cbt_kasir set nama = v_nama, username = v_user, aktif = v_aktif,
        sandi_hash = case when v_sandi = '' then sandi_hash else crypt(v_sandi, gen_salt('bf', 10)) end where id = v_id;
      if not found then return jsonb_build_object('success', false, 'message', 'Kasir tidak ditemukan.'); end if;
      if v_sandi <> '' or not v_aktif then delete from public.cbt_kasir_sesi where kasir_id = v_id; end if;
    end if;
    return jsonb_build_object('success', true, 'message', 'Akun kasir disimpan.');
  elsif p_aksi = 'deleteKasir' then
    delete from public.cbt_kasir where id = v_id;
    return jsonb_build_object('success', found, 'message', case when found then 'Akun kasir dihapus.' else 'Kasir tidak ditemukan.' end);
  end if;
  return jsonb_build_object('success', true, 'kasir', (select coalesce(jsonb_agg(jsonb_build_object(
    'id', id, 'nama', nama, 'username', username, 'aktif', aktif, 'terakhir_masuk', terakhir_masuk) order by nama), '[]') from public.cbt_kasir));
end $f$;

revoke all on function public.cbt_kasir_api(text, text, jsonb) from public, anon, authenticated;
revoke all on function public.cbt_admin_kasir(text, jsonb, jsonb) from public, anon, authenticated;

do $patch$
declare r record; d text; v_baru text; v_asal text;
begin
  insert into public.cbt_cadangan_fungsi_008 (nama, definisi)
  select p.proname, pg_get_functiondef(p.oid) from pg_proc p
  where p.oid in ('public.cbt_api(text,jsonb)'::regprocedure, 'public.cbt_get_public_settings()'::regprocedure)
    and position('cbt_kasir_api' in pg_get_functiondef('public.cbt_api(text,jsonb)'::regprocedure)) = 0
  on conflict (nama) do update set definisi = excluded.definisi, dibuat = now();

  for r in select * from (values
    (1, 'public.cbt_api(text,jsonb)', $a$  ELSIF p_action = 'ambilAkun' THEN$a$,
     $b$  ELSIF p_action IN ('kasirLogin', 'kasirKeluar', 'kasirData', 'kasirTambah', 'kasirTerkirim') THEN
    RETURN public.cbt_kasir_api(p_action, v_token, p_args->1);

  ELSIF p_action IN ('getKasir', 'saveKasir', 'deleteKasir') THEN
    v_session := public.cbt_require_auth(v_token, ARRAY['GURU']);
    RETURN public.cbt_admin_kasir(p_action, v_session, p_args->1);

  ELSIF p_action = 'ambilAkun' THEN$b$, 'cbt_kasir_api'),
    (2, 'public.cbt_get_public_settings()', $a$    'AMBIL_AKUN', true,$a$, $b$    'AMBIL_AKUN', true,
    'KASIR', true,$b$, '''KASIR''')
  ) t(no, fungsi, cari, ganti, tanda) order by no loop
    d := replace(pg_get_functiondef(r.fungsi::regprocedure), chr(13), '');
    if position(r.tanda in d) > 0 then continue; end if;
    v_asal := replace(r.cari, chr(13), '');
    v_baru := replace(r.ganti, chr(13), '');
    if length(d) - length(replace(d, v_asal, '')) <> length(v_asal) then
      raise exception 'Bagian % pada % tidak cocok. Tidak ada yang diubah.', r.no, r.fungsi;
    end if;
    execute replace(d, v_asal, v_baru);
  end loop;
end $patch$;

commit;

select
  position('cbt_kasir_api' in pg_get_functiondef('public.cbt_api(text,jsonb)'::regprocedure)) > 0 as kasir_terpasang,
  has_function_privilege('anon', 'public.cbt_api(text,jsonb)', 'execute') as aplikasi_tetap_jalan,
  not has_table_privilege('anon', 'public.cbt_kasir', 'select')
    and not has_function_privilege('anon', 'public.cbt_kasir_api(text,text,jsonb)', 'execute') as data_kasir_terkunci;
