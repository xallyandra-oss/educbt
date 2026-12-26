-- Mencabut produk Premium dan mengembalikan fungsi seperti sebelum 009-paket-premium.sql.
-- Akun pembeli, kelas Premium, dan riwayat pembelian tidak dihapus.
begin;
do $r$
declare r record; n int := 0;
begin
  for r in select definisi from public.cbt_cadangan_fungsi_009 loop
    execute r.definisi; n := n + 1;
  end loop;
  if n <> 2 then raise exception 'Cadangan tidak lengkap. Tidak ada yang diubah.'; end if;
end $r$;
delete from public.cbt_produk_lynk where kode in ('SDP', 'SMPP');
commit;
select 'Berhasil: paket Premium sudah dicabut.' as hasil;
