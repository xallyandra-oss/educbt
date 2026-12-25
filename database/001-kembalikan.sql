-- Mengembalikan fungsi seperti sebelum 001-masa-aktif-dan-rentang-tanggal.sql.
-- Kolom tambahan dan isinya dibiarkan, jadi tidak ada data yang hilang.
begin;
do $r$
declare r record;
begin
  if (select count(*) from public.cbt_cadangan_fungsi where nama in ('cbt_api', 'cbt_check_exam_open')) <> 2 then
    raise exception 'Cadangan tidak lengkap. Tidak ada yang diubah.';
  end if;
  for r in select definisi from public.cbt_cadangan_fungsi loop execute r.definisi; end loop;
end $r$;
commit;
select 'Berhasil: fungsi lama sudah dikembalikan.' as hasil;
