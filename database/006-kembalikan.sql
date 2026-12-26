-- Mencabut akun demo dan mengembalikan fungsi seperti sebelum 006-akun-demo.sql.
-- Kelas "Demo Gratis" dan ujiannya tidak dihapus; hapus dari aplikasi bila tidak diperlukan.
begin;
do $r$
declare r record; n int := 0;
begin
  for r in select definisi from public.cbt_cadangan_fungsi_006 loop
    execute r.definisi; n := n + 1;
  end loop;
  if n <> 3 then raise exception 'Cadangan tidak lengkap. Tidak ada yang diubah.'; end if;
end $r$;
delete from public.user_sessions where left("UserID", 5) = 'DEMO-';
delete from public.users where left("UserID", 5) = 'DEMO-';
delete from public.students where left("StudentID", 5) = 'DEMO-';
commit;
select 'Berhasil: akun demo sudah dicabut.' as hasil;
