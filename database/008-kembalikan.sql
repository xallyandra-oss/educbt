-- Mencabut login kasir dan mengembalikan fungsi seperti sebelum 008-kasir.sql.
-- Akun pelanggan dan riwayat pembelian tidak dihapus. Daftar kasir disimpan, tetapi tidak bisa dipakai masuk.
begin;
do $r$
declare r record; n int := 0;
begin
  for r in select definisi from public.cbt_cadangan_fungsi_008 loop
    execute r.definisi; n := n + 1;
  end loop;
  if n <> 2 then raise exception 'Cadangan tidak lengkap. Tidak ada yang diubah.'; end if;
end $r$;
drop function public.cbt_kasir_api(text, text, jsonb);
drop function public.cbt_admin_kasir(text, jsonb, jsonb);
delete from public.cbt_kasir_sesi;
commit;
select 'Berhasil: login kasir sudah dicabut.' as hasil;
