-- Menutup fungsi bantu supaya tidak bisa dipanggil langsung oleh publik,
-- dan membatasi unggahan bucket cbt-assets hanya untuk gambar maksimal 10 MB.
-- Aplikasi tetap berjalan lewat cbt_api. Data tidak diubah. Aman dijalankan ulang.
-- Cara mengembalikan: jalankan 003-kembalikan.sql

begin;

do $$
declare r record;
begin
  for r in
    select p.oid::regprocedure as fungsi from pg_proc p
    where p.pronamespace = 'public'::regnamespace and p.prosecdef
      and p.proname like 'cbt\_%' and p.proname not in ('cbt_api', 'cbt_api_guru')
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.fungsi);
  end loop;
end $$;

update storage.buckets
set file_size_limit = 10485760,
    allowed_mime_types = array['image/png', 'image/jpeg', 'image/jpg', 'image/gif', 'image/webp']
where id = 'cbt-assets';

commit;

select
  (select count(*) from pg_proc p
   where p.pronamespace = 'public'::regnamespace and p.prosecdef
     and p.proname like 'cbt\_%' and p.proname not in ('cbt_api', 'cbt_api_guru')
     and has_function_privilege('anon', p.oid, 'execute')) as fungsi_masih_terbuka,
  has_function_privilege('anon', 'public.cbt_api(text,jsonb)', 'execute') as aplikasi_tetap_jalan,
  (select count(*) from storage.buckets where id = 'cbt-assets' and file_size_limit = 10485760) as unggahan_dibatasi;
