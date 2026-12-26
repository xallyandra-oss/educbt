-- Akun otomatis setelah pembelian di Lynk.id.
-- Pembayaran diterima fungsi "lynk-webhook", akun dibuat di sini, lalu pembeli mengambilnya di halaman login (?ambil).
-- Tanpa webhook, admin menambah pesanan sendiri di menu Pembelian; pembeli tetap mengambil akunnya di halaman yang sama.
-- Akun masuk ke kelas "TKA SD" atau "TKA SMP". Paket yang didapat = ujian yang dipilih untuk kelas itu.
-- Jalankan sekali di Supabase > SQL Editor, SETELAH file 006. Aman dijalankan ulang.
-- Jika ada bagian yang tidak cocok, seluruh perubahan dibatalkan otomatis.
-- Cara mengembalikan: jalankan 007-kembalikan.sql

begin;

create table if not exists public.cbt_cadangan_fungsi_007 (
  nama text primary key, definisi text not null, dibuat timestamptz default now()
);
create table if not exists public.cbt_produk_lynk (
  kode text primary key, kata_kunci text not null, "ClassID" text not null, hari int not null default 90 check (hari between 1 and 3650)
);
create table if not exists public.cbt_pembelian (
  id bigint generated always as identity primary key,
  ref text not null, item int not null, unit int not null,
  judul text not null default '', nama text not null default '', email text not null default '', telepon text not null default '',
  harga numeric, kode_produk text, "StudentID" text, status text not null, catatan text not null default '',
  dibuat timestamptz not null default now(), diambil timestamptz,
  unique (ref, item, unit)
);
create table if not exists public.cbt_lynk_status (jenis text primary key, waktu timestamptz not null, jumlah int not null default 1);
create table if not exists public.cbt_ambil_gagal (
  id bigint generated always as identity primary key, ip text not null default '', waktu timestamptz not null default now()
);
do $$ declare t text; begin
  foreach t in array array['cbt_cadangan_fungsi_007','cbt_produk_lynk','cbt_pembelian','cbt_lynk_status','cbt_ambil_gagal'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
  end loop;
end $$;

insert into public.classes ("ClassID", "ClassName", "GradeLevel")
select k.id, k.nama, k.tingkat from (values ('CLS-TKA-SD', 'TKA SD', '6'), ('CLS-TKA-SMP', 'TKA SMP', '9')) k(id, nama, tingkat)
where not exists (select 1 from public.classes c where c."ClassID" = k.id or lower(trim(c."ClassName")) = lower(k.nama));
insert into public.cbt_produk_lynk
select k.kode, k.kode, (select "ClassID" from public.classes c where lower(trim(c."ClassName")) = lower('TKA ' || k.kode) or c."ClassID" = 'CLS-TKA-' || k.kode order by c."ClassID" limit 1), 90
from (values ('SD'), ('SMP')) k(kode)
on conflict do nothing;

create or replace function public.cbt_rapikan_telepon(t text)
returns text language sql immutable as $f$
  select regexp_replace(regexp_replace(coalesce(t, ''), '\D', '', 'g'), '^(0|620)', '62');
$f$;

create or replace function public.cbt_rapikan_ref(t text)
returns text language sql immutable as $f$
  select lower(regexp_replace(coalesce(t, ''), '[^A-Za-z0-9]', '', 'g'));
$f$;

-- Produk dikenali dari kata utuh pada judul. Kosong bila tidak ada atau lebih dari satu yang cocok.
create or replace function public.cbt_kenali_produk(p_judul text)
returns text language sql stable security definer set search_path to 'public' as $f$
  select case when count(*) = 1 then min(kode) end from public.cbt_produk_lynk p
  where ' ' || regexp_replace(lower(coalesce(p_judul, '')), '[^a-z0-9]+', ' ', 'g') || ' '
   like '% ' || trim(regexp_replace(lower(p.kata_kunci), '[^a-z0-9]+', ' ', 'g')) || ' %';
$f$;

create or replace function public.cbt_buat_akun_pembelian(p_id bigint, p_kode text)
returns void language plpgsql security definer set search_path to 'public', 'extensions' as $f$
declare
  b public.cbt_pembelian%rowtype;
  p public.cbt_produk_lynk%rowtype;
  v_kelas text; v_user text; v_sandi text; v_sid text; v_nama text;
  huruf constant text := 'abcdefghjkmnpqrstuvwxyz23456789';
begin
  select * into b from public.cbt_pembelian where id = p_id for update;
  select * into p from public.cbt_produk_lynk where kode = p_kode;
  if b.id is null or p.kode is null then raise exception 'Pembelian atau produk tidak ditemukan.'; end if;
  if b."StudentID" is not null then return; end if;
  select "ClassName" into v_kelas from public.classes where "ClassID" = p."ClassID";
  if v_kelas is null then raise exception 'Kelas untuk produk % sudah dihapus.', p.kode; end if;
  loop
    v_user := lower(p.kode) || (100000 + (('x' || encode(gen_random_bytes(4), 'hex'))::bit(32)::bigint % 900000))::text;
    exit when not exists (select 1 from public.users where lower("Username") = v_user)
          and not exists (select 1 from public.students where lower("Username") = v_user or lower("NIS") = v_user);
  end loop;
  select string_agg(substr(huruf, 1 + get_byte(gen_random_bytes(1), 0) % length(huruf), 1), '') into v_sandi from generate_series(1, 8);
  v_sid := public.cbt_gen_id('STD');
  v_nama := coalesce(nullif(left(trim(b.nama), 80), ''), 'Pelanggan ' || upper(p.kode));
  insert into public.students ("StudentID", "NIS", "FullName", "ClassID", "ClassName", "Username", "PlainPassword")
  values (v_sid, v_user, v_nama, p."ClassID", v_kelas, v_user, v_sandi);
  insert into public.users ("UserID", "Username", "PasswordHash", "Role", "RefID", "FullName", "IsActive")
  values (public.cbt_gen_id('USR'), v_user, public.cbt_hash_password(v_sandi), 'SISWA', v_sid, v_nama, 'TRUE');
  perform public.cbt_set_student_access(v_sid, jsonb_build_object('AccessMode', 'DAYS', 'AccessDays', p.hari::text));
  update public.cbt_pembelian set "StudentID" = v_sid, kode_produk = p.kode, status = 'SELESAI', catatan = '' where id = p_id;
end $f$;

-- Hanya dipanggil fungsi lynk-webhook, setelah tanda tangan Lynk.id diperiksa. Kiriman ulang tidak membuat akun dua kali.
create or replace function public.cbt_terima_lynk(p jsonb)
returns jsonb language plpgsql security definer set search_path to 'public' as $f$
declare
  m jsonb := p->'data'->'message_data';
  v_ref text := trim(coalesce(m->>'refId', m->>'ref_id', ''));
  c jsonb := coalesce(m->'customer', '{}');
  it jsonb; i int := 0; n int; u int; v_id bigint; v_kode text; v_akun int := 0;
begin
  if p ? 'catat' then
    insert into public.cbt_lynk_status values (left(p->>'catat', 20), now())
    on conflict (jenis) do update set waktu = now(), jumlah = least(public.cbt_lynk_status.jumlah, 1000000) + 1;
    return jsonb_build_object('ok', true);
  end if;
  if coalesce(p->>'event', '') <> 'payment.received' or upper(coalesce(p->'data'->>'message_action', 'SUCCESS')) <> 'SUCCESS' then
    return jsonb_build_object('ok', true, 'dilewati', true);
  end if;
  if v_ref = '' or jsonb_typeof(m->'items') is distinct from 'array' then raise exception 'Data pesanan tidak lengkap.'; end if;
  perform pg_advisory_xact_lock(hashtext('cbt_pembelian'));
  insert into public.cbt_lynk_status values ('PEMBAYARAN', now())
  on conflict (jenis) do update set waktu = now(), jumlah = public.cbt_lynk_status.jumlah + 1;

  -- Pesanan yang sudah ditambahkan admin (item bernomor minus) tidak dibuatkan akun lagi
  if exists (select 1 from public.cbt_pembelian where item < 0 and public.cbt_rapikan_ref(ref) = public.cbt_rapikan_ref(v_ref)) then
    return jsonb_build_object('ok', true, 'akun', 0);
  end if;
  for it in select * from jsonb_array_elements(m->'items') loop
    n := case when coalesce(it->>'qty', '') ~ '^\d{1,6}$' then greatest((it->>'qty')::int, 1) else 1 end;
    v_kode := public.cbt_kenali_produk(it->>'title');
    if n > 20 then v_kode := null; end if;
    for u in 1..(case when n > 20 then 1 else n end) loop
      v_id := null;
      insert into public.cbt_pembelian (ref, item, unit, judul, nama, email, telepon, harga, status, catatan)
      values (v_ref, i, u, left(coalesce(it->>'title', ''), 200), left(trim(coalesce(c->>'name', '')), 120),
        lower(left(trim(coalesce(c->>'email', '')), 200)), left(public.cbt_rapikan_telepon(c->>'phone'), 20),
        case when coalesce(it->>'price', '') ~ '^\d{1,12}(\.\d+)?$' then (it->>'price')::numeric end, 'PERLU_DICEK',
        case when n > 20 then 'Jumlah pembelian ' || n else 'Judul produk tidak memuat kata kunci yang cocok' end)
      on conflict (ref, item, unit) do nothing returning id into v_id;
      if v_id is not null and v_kode is not null then
        perform public.cbt_buat_akun_pembelian(v_id, v_kode);
        v_akun := v_akun + 1;
      end if;
    end loop;
    i := i + 1;
  end loop;
  return jsonb_build_object('ok', true, 'akun', v_akun);
end $f$;

-- Dipakai pembeli: nomor pesanan + email atau nomor WhatsApp yang dipakai saat membeli
create or replace function public.cbt_ambil_akun(p jsonb)
returns jsonb language plpgsql security definer set search_path to 'public' as $f$
declare
  h jsonb := coalesce(nullif(current_setting('request.headers', true), ''), '{}')::jsonb;
  v_ip text := coalesce(h->>'cf-connecting-ip', split_part(h->>'x-forwarded-for', ',', 1), '');
  v_ref text := public.cbt_rapikan_ref(p->>'pesanan');
  v_kontak text := lower(trim(coalesce(p->>'kontak', '')));
  v_telp text := public.cbt_rapikan_telepon(p->>'kontak');
  v_ids bigint[]; v_akun jsonb; v_sisa int;
begin
  if length(v_ref) < 8 or v_kontak = '' then
    return jsonb_build_object('success', false, 'message', 'Isi nomor pesanan lengkap dan email atau nomor WhatsApp saat membeli.');
  end if;
  delete from public.cbt_ambil_gagal where waktu < now() - interval '1 hour';
  if (select count(*) from public.cbt_ambil_gagal where ip = v_ip) >= 30 then
    return jsonb_build_object('success', false, 'message', 'Terlalu banyak percobaan. Silakan coba lagi 1 jam lagi.');
  end if;
  select array_agg(id) into v_ids from (
    select id, public.cbt_rapikan_ref(ref) r from public.cbt_pembelian
    where (email <> '' and email = v_kontak) or (length(v_telp) >= 9 and telepon = v_telp)
  ) x where v_ref in (r, right(r, length(v_ref)), left(r, length(v_ref)));
  if v_ids is null then
    insert into public.cbt_ambil_gagal (ip) values (v_ip);
    return jsonb_build_object('success', false, 'message',
      'Pesanan belum ditemukan. Periksa nomor pesanan dan email atau nomor WhatsApp-nya. Jika baru saja membayar, akun mungkin masih disiapkan. Silakan coba lagi nanti.');
  end if;
  if coalesce(p->>'reset', '') = 'true' then
    delete from public.user_sessions where "UserID" in (
      select u."UserID" from public.users u join public.cbt_pembelian b on b."StudentID" = u."RefID"
      where b.id = any(v_ids) and u."Role" = 'SISWA');
  end if;
  select jsonb_agg(jsonb_build_object('username', s."Username", 'password', s."PlainPassword", 'paket', s."ClassName",
      'hari', s."AccessDays", 'sampai', s."ExpiresAt") order by b.id), count(*) filter (where s."StudentID" is null)
    into v_akun, v_sisa
  from public.cbt_pembelian b left join public.students s on s."StudentID" = b."StudentID" where b.id = any(v_ids);
  select coalesce(jsonb_agg(e), '[]') into v_akun from jsonb_array_elements(v_akun) e where e->>'username' is not null;
  update public.cbt_pembelian set diambil = now() where id = any(v_ids) and diambil is null and "StudentID" is not null;
  return jsonb_build_object('success', true, 'akun', v_akun, 'menunggu', v_sisa);
end $f$;

create or replace function public.cbt_admin_pembelian(p_aksi text, p_sess jsonb, p jsonb)
returns jsonb language plpgsql security definer set search_path to 'public' as $f$
declare v_kata text; v_ref text; v_email text; v_telp text; v_no int; v_id bigint; n int;
begin
  if not coalesce((p_sess->>'IsAdmin')::boolean, false) or coalesce((p_sess->>'IsProctor')::boolean, false) then
    raise exception 'Akses Ditolak: Fitur ini hanya untuk Administrator.';
  end if;
  if p_aksi = 'prosesPembelian' and p->>'id' is null then
    -- Pesanan yang ditambahkan admin
    v_ref := public.cbt_rapikan_ref(p->>'pesanan');
    v_email := lower(trim(coalesce(p->>'email', '')));
    v_telp := public.cbt_rapikan_telepon(p->>'telepon');
    select x.no into v_no from (select kode, row_number() over (order by kode) no from public.cbt_produk_lynk) x where x.kode = p->>'kode';
    if length(v_ref) < 8 then return jsonb_build_object('success', false, 'message', 'Nomor pesanan minimal 8 huruf atau angka.'); end if;
    if v_email = '' and v_telp = '' then return jsonb_build_object('success', false, 'message', 'Isi email atau nomor WhatsApp pembeli.'); end if;
    if v_email <> '' and v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then return jsonb_build_object('success', false, 'message', 'Email pembeli belum benar.'); end if;
    if v_telp <> '' and length(v_telp) not between 9 and 15 then return jsonb_build_object('success', false, 'message', 'Nomor WhatsApp pembeli belum benar.'); end if;
    if v_no is null then return jsonb_build_object('success', false, 'message', 'Pilih produk SD atau SMP.'); end if;
    if coalesce(p->>'jumlah', '1') !~ '^\d{1,2}$' or (coalesce(p->>'jumlah', '1'))::int not between 1 and 20 then
      return jsonb_build_object('success', false, 'message', 'Jumlah akun 1 sampai 20.');
    end if;
    perform pg_advisory_xact_lock(hashtext('cbt_pembelian'));
    if exists (select 1 from public.cbt_pembelian where public.cbt_rapikan_ref(ref) = v_ref and (item >= 0 or item = -v_no)) then
      return jsonb_build_object('success', false, 'message', 'Pesanan ini sudah ada di riwayat pembelian.');
    end if;
    for n in 1..(coalesce(p->>'jumlah', '1'))::int loop
      insert into public.cbt_pembelian (ref, item, unit, judul, nama, email, telepon, status)
      values (left(trim(p->>'pesanan'), 100), -v_no, n, 'Ditambahkan admin: ' || (p->>'kode'), left(trim(coalesce(p->>'nama', '')), 120), left(v_email, 200), v_telp, 'PERLU_DICEK')
      returning id into v_id;
      perform public.cbt_buat_akun_pembelian(v_id, p->>'kode');
    end loop;
    return jsonb_build_object('success', true, 'message', 'Akun sudah dibuat. Pembeli bisa mengambilnya sekarang.');
  elsif p_aksi = 'prosesPembelian' then
    perform public.cbt_buat_akun_pembelian((p->>'id')::bigint, p->>'kode');
    return jsonb_build_object('success', true, 'message', 'Akun berhasil dibuat.');
  elsif p_aksi = 'saveProdukLynk' then
    v_kata := trim(regexp_replace(coalesce(p->>'kata_kunci', ''), '[^A-Za-z0-9]+', ' ', 'g'));
    if v_kata = '' or coalesce(p->>'hari', '') !~ '^\d{1,4}$' or (p->>'hari')::int not between 1 and 3650 then
      return jsonb_build_object('success', false, 'message', 'Isi kata kunci dan masa aktif 1 sampai 3650 hari.');
    end if;
    update public.cbt_produk_lynk set kata_kunci = v_kata, hari = (p->>'hari')::int where kode = p->>'kode';
    return jsonb_build_object('success', found, 'message', case when found then 'Pengaturan produk disimpan.' else 'Produk tidak ditemukan.' end);
  end if;
  return jsonb_build_object('success', true,
    'status', (select coalesce(jsonb_object_agg(jenis, waktu), '{}') from public.cbt_lynk_status),
    'produk', (select jsonb_agg(jsonb_build_object('kode', l.kode, 'kata_kunci', l.kata_kunci, 'hari', l.hari, 'kelas', c."ClassName",
        'ujian', (select count(*) from public.exams e where e."Status" = 'Aktif' and l."ClassID" = any(string_to_array(coalesce(e."ClassIDs", ''), ',')))
      ) order by l.kode) from public.cbt_produk_lynk l left join public.classes c on c."ClassID" = l."ClassID"),
    'pembelian', (select coalesce(jsonb_agg(x order by x.id desc), '[]') from (
      select b.*, s."Username" username, s."PlainPassword" sandi from public.cbt_pembelian b
      left join public.students s on s."StudentID" = b."StudentID" order by b.id desc limit 300) x));
end $f$;

do $$ declare r record; begin
  for r in select oid::regprocedure f, proname from pg_proc where pronamespace = 'public'::regnamespace and proname in
    ('cbt_rapikan_telepon','cbt_rapikan_ref','cbt_kenali_produk','cbt_buat_akun_pembelian','cbt_terima_lynk','cbt_ambil_akun','cbt_admin_pembelian') loop
    execute format('revoke all on function %s from public, anon, authenticated', r.f);
    if r.proname = 'cbt_terima_lynk' then execute format('grant execute on function %s to service_role', r.f); end if;
  end loop;
end $$;

do $patch$
declare r record; d text; v_baru text; v_asal text;
begin
  insert into public.cbt_cadangan_fungsi_007 (nama, definisi)
  select p.proname, pg_get_functiondef(p.oid) from pg_proc p
  where p.oid in ('public.cbt_api(text,jsonb)'::regprocedure, 'public.cbt_get_public_settings()'::regprocedure)
    and position('cbt_ambil_akun' in pg_get_functiondef('public.cbt_api(text,jsonb)'::regprocedure)) = 0
  on conflict (nama) do update set definisi = excluded.definisi, dibuat = now();

  for r in select * from (values
    (1, 'public.cbt_api(text,jsonb)', $a$  ELSIF p_action = 'setStudentAccess' THEN$a$,
     $b$  ELSIF p_action = 'ambilAkun' THEN
    RETURN public.cbt_ambil_akun(p_args->0);

  ELSIF p_action IN ('getPembelian', 'prosesPembelian', 'saveProdukLynk') THEN
    v_session := public.cbt_require_auth(v_token, ARRAY['GURU']);
    RETURN public.cbt_admin_pembelian(p_action, v_session, p_args->1);

  ELSIF p_action = 'setStudentAccess' THEN$b$, 'cbt_ambil_akun'),
    (2, 'public.cbt_get_public_settings()', $a$  RETURN jsonb_build_object($a$, $b$  RETURN jsonb_build_object(
    'AMBIL_AKUN', true,$b$, 'AMBIL_AKUN')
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
  position('cbt_ambil_akun' in pg_get_functiondef('public.cbt_api(text,jsonb)'::regprocedure)) > 0 as akun_otomatis_terpasang,
  has_function_privilege('anon', 'public.cbt_api(text,jsonb)', 'execute') as aplikasi_tetap_jalan,
  not has_function_privilege('anon', 'public.cbt_terima_lynk(jsonb)', 'execute') as penerima_pembayaran_terkunci;
