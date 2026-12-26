-- Mencabut akun otomatis Lynk.id dan mengembalikan fungsi seperti sebelum 007-akun-otomatis-lynk.sql.
-- Akun pembeli, kelas, dan catatan pembelian tidak dihapus. Hapus juga alamat webhook di Lynk.id.
begin;
do $r$
declare r record; n int := 0;
begin
  for r in select definisi from public.cbt_cadangan_fungsi_007 loop
    execute r.definisi; n := n + 1;
  end loop;
  if n <> 2 then raise exception 'Cadangan tidak lengkap. Tidak ada yang diubah.'; end if;
end $r$;
drop function public.cbt_admin_pembelian(text, jsonb, jsonb);
drop function public.cbt_ambil_akun(jsonb);
drop function public.cbt_terima_lynk(jsonb);
drop function public.cbt_buat_akun_pembelian(bigint, text);
drop function public.cbt_kenali_produk(text);
drop function public.cbt_rapikan_telepon(text);
drop function public.cbt_rapikan_ref(text);
commit;
select 'Berhasil: akun otomatis Lynk.id sudah dicabut.' as hasil;
