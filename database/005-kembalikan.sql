-- Mengembalikan cbt_api seperti sebelum 005-tutup-reset-admin.sql. CELAH RESET ADMIN AKAN TERBUKA LAGI.
-- Hanya jalankan kalau aplikasi bermasalah setelah file 005.
begin;
do $r$
declare v text;
begin
  select definisi into v from public.cbt_cadangan_fungsi_005 where nama = 'cbt_api';
  if v is null then raise exception 'Cadangan tidak ditemukan. Tidak ada yang diubah.'; end if;
  execute v;
end $r$;
commit;
select 'Berhasil: fungsi sebelum file 005 sudah dikembalikan.' as hasil;
