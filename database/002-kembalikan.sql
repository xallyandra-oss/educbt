-- Mengembalikan fungsi seperti sebelum 002-paket-soal-per-pelanggan.sql (file 001 tetap terpasang).
-- Kolom tambahan dan isinya dibiarkan, jadi tidak ada data yang hilang.
begin;
do $r$
declare v text;
begin
  select definisi into v from public.cbt_cadangan_fungsi_002 where nama = 'cbt_api';
  if v is null then raise exception 'Cadangan tidak ditemukan. Tidak ada yang diubah.'; end if;
  execute v;
end $r$;
commit;
select 'Berhasil: fungsi sebelum file 002 sudah dikembalikan.' as hasil;
