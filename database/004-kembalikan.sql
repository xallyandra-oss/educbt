-- Membuka lagi unggahan seperti sebelum 004-tutup-unggahan-publik.sql.
-- Hanya jalankan kalau unggah gambar bermasalah setelah file 004.
begin;
do $r$
declare v text;
begin
  select definisi into v from public.cbt_cadangan_fungsi_004 where nama = 'cbt_api';
  if v is null then raise exception 'Cadangan tidak ditemukan. Tidak ada yang diubah.'; end if;
  execute v;
end $r$;
drop policy if exists cbt_assets_izin_unggah on storage.objects;
drop policy if exists cbt_assets_public_insert on storage.objects;
drop policy if exists cbt_assets_public_read on storage.objects;
create policy cbt_assets_public_insert on storage.objects for insert to public with check (bucket_id = 'cbt-assets');
create policy cbt_assets_public_read on storage.objects for select to public using (bucket_id = 'cbt-assets');
commit;
select 'Berhasil: aturan sebelum file 004 sudah dikembalikan.' as hasil;
