-- Unggah gambar hanya untuk admin dan guru yang sudah login, dan daftar file tidak bisa dilihat publik.
-- Gambar yang sudah ada tetap tampil lewat alamatnya. Data tidak diubah. Aman dijalankan ulang.
-- Jalankan SETELAH versi situs yang baru terbit. Jika ada yang tidak cocok, semuanya dibatalkan otomatis.
-- Cara mengembalikan: jalankan 004-kembalikan.sql

begin;

create table if not exists public.cbt_izin_unggah (
  nama text primary key, berlaku_sampai timestamptz not null
);
create table if not exists public.cbt_cadangan_fungsi_004 (
  nama text primary key, definisi text not null, dibuat timestamptz default now()
);
alter table public.cbt_izin_unggah enable row level security;
alter table public.cbt_cadangan_fungsi_004 enable row level security;
revoke all on public.cbt_izin_unggah, public.cbt_cadangan_fungsi_004 from public, anon, authenticated;

-- Dipakai aturan penyimpanan, jadi memang harus bisa dipanggil publik. Hanya menjawab ya atau tidak.
create or replace function public.izin_unggah_berlaku(p_nama text)
returns boolean language sql stable security definer set search_path to 'public' as $f$
  select exists (select 1 from public.cbt_izin_unggah where nama = p_nama and berlaku_sampai > now());
$f$;
revoke all on function public.izin_unggah_berlaku(text) from public;
grant execute on function public.izin_unggah_berlaku(text) to anon, authenticated, service_role;

do $patch$
declare
  d text;
  cari text := $a$  ELSIF p_action = 'deleteStudent' THEN$a$;
  ganti text := $b$  ELSIF p_action = 'createUploadTicket' THEN
    v_session := public.cbt_require_auth(v_token, ARRAY['GURU']);
    v_txt := lower(coalesce(v_arg1->>'Ext', ''));
    IF v_txt NOT IN ('png', 'jpg', 'gif', 'webp') THEN
      RETURN jsonb_build_object('success', false, 'message', 'Jenis gambar tidak didukung.');
    END IF;
    DELETE FROM public.cbt_izin_unggah WHERE berlaku_sampai < now();
    v_id := left(regexp_replace(coalesce(v_arg1->>'Prefix', ''), '[^A-Za-z0-9_]', '', 'g'), 30)
      || replace(gen_random_uuid()::text, '-', '') || '.' || v_txt;
    INSERT INTO public.cbt_izin_unggah (nama, berlaku_sampai) VALUES (v_id, now() + interval '10 minutes');
    RETURN jsonb_build_object('success', true, 'fileName', v_id);

  ELSIF p_action = 'deleteStudent' THEN$b$;
begin
  d := replace(pg_get_functiondef('public.cbt_api(text,jsonb)'::regprocedure), chr(13), '');
  if position('createUploadTicket' in d) > 0 then
    raise notice 'cbt_api sudah diperbarui sebelumnya.';
    return;
  end if;
  cari := replace(cari, chr(13), '');
  if length(d) - length(replace(d, cari, '')) <> length(cari) then
    raise exception 'Bagian izin unggah tidak cocok. Tidak ada yang diubah.';
  end if;
  insert into public.cbt_cadangan_fungsi_004 (nama, definisi) values ('cbt_api', d)
    on conflict (nama) do update set definisi = excluded.definisi, dibuat = now();
  execute replace(d, cari, replace(ganti, chr(13), ''));
end $patch$;

do $$
begin
  if not exists (select 1 from storage.buckets where id = 'cbt-assets' and public) then
    raise exception 'Bucket cbt-assets tidak ditemukan atau bukan bucket publik. Tidak ada yang diubah.';
  end if;
end $$;

drop policy if exists cbt_assets_public_insert on storage.objects;
drop policy if exists cbt_assets_public_read on storage.objects;
drop policy if exists cbt_assets_izin_unggah on storage.objects;
create policy cbt_assets_izin_unggah on storage.objects for insert to public
  with check (bucket_id = 'cbt-assets' and public.izin_unggah_berlaku(name));

commit;

select
  position('createUploadTicket' in pg_get_functiondef('public.cbt_api(text,jsonb)'::regprocedure)) > 0 as izin_terpasang,
  (select string_agg(policyname, ', ' order by policyname) from pg_policies where schemaname = 'storage') as aturan_file;
