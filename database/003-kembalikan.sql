-- Membuka lagi fungsi bantu dan batas unggahan seperti sebelum 003-tutup-akses-fungsi.sql.
-- Hanya jalankan kalau aplikasi bermasalah setelah file 003.
begin;
do $$
declare r record;
begin
  for r in
    select p.oid::regprocedure as fungsi from pg_proc p
    where p.pronamespace = 'public'::regnamespace and p.prosecdef
      and p.proname like 'cbt\_%'
      and p.proname not in ('cbt_akhir_hari', 'cbt_student_access', 'cbt_set_student_access',
                            'cbt_student_can_take', 'cbt_set_student_packages')
  loop
    execute format('grant execute on function %s to anon, authenticated', r.fungsi);
  end loop;
end $$;
update storage.buckets set file_size_limit = null, allowed_mime_types = null where id = 'cbt-assets';
commit;
select 'Berhasil: akses sebelum file 003 sudah dikembalikan.' as hasil;
