-- Paket soal per pelanggan + kode kelas bebas.
-- Jalankan sekali di Supabase > SQL Editor, SETELAH file 001. Aman dijalankan ulang.
-- Jika ada bagian yang tidak cocok, seluruh perubahan dibatalkan otomatis.
-- Cara mengembalikan: jalankan 002-kembalikan.sql

begin;

alter table public.students add column if not exists "ExamIDs" text default '';

create table if not exists public.cbt_cadangan_fungsi_002 (
  nama text primary key, definisi text not null, dibuat timestamptz default now()
);
alter table public.cbt_cadangan_fungsi_002 enable row level security;
revoke all on public.cbt_cadangan_fungsi_002 from public, anon, authenticated;

-- Siswa boleh mengerjakan ujian bila paketnya diberikan kepadanya, atau ujian itu untuk kelasnya
create or replace function public.cbt_student_can_take(p_exam public.exams, p_sess jsonb)
returns boolean language sql stable security definer set search_path to 'public' as $f$
  select exists (
    select 1 from public.students s
    where s."StudentID" = p_sess->>'RefID'
      and (
        p_exam."ExamID" = any(string_to_array(coalesce(s."ExamIDs", ''), ','))
        or (
          string_to_array(coalesce(p_exam."ClassIDs", ''), ',') && array[s."ClassID", 'ALL']
          and not (s."StudentID" = any(string_to_array(coalesce(p_exam."ExcludedStudentIDs", ''), ',')))
        )
      )
  );
$f$;

-- p_mode: SET (ganti), ADD (tambah), REMOVE (cabut). ID ujian yang sudah dihapus ikut dibersihkan.
create or replace function public.cbt_set_student_packages(p_sid text, p_mode text, p_ids jsonb)
returns void language plpgsql security definer set search_path to 'public' as $f$
declare
  v_old text[];
  v_new text[] := array(select jsonb_array_elements_text(coalesce(p_ids, '[]'::jsonb)));
begin
  if upper(coalesce(p_mode, '')) not in ('SET', 'ADD', 'REMOVE') then
    raise exception 'Pilihan pengaturan paket tidak valid.';
  end if;
  select string_to_array(coalesce("ExamIDs", ''), ',') into v_old from public.students where "StudentID" = p_sid;
  update public.students set "ExamIDs" = coalesce((
    select string_agg(e."ExamID", ',' order by e."ExamID") from public.exams e
    where case upper(p_mode)
      when 'SET' then e."ExamID" = any(v_new)
      when 'ADD' then e."ExamID" = any(v_old) or e."ExamID" = any(v_new)
      else e."ExamID" = any(v_old) and not (e."ExamID" = any(v_new))
    end
  ), '') where "StudentID" = p_sid;
end $f$;

revoke all on function public.cbt_student_can_take(public.exams, jsonb) from public, anon, authenticated;
revoke all on function public.cbt_set_student_packages(text, text, jsonb) from public, anon, authenticated;

do $patch$
declare
  d text;
  r record;
begin
  d := replace(pg_get_functiondef('public.cbt_api(text,jsonb)'::regprocedure), chr(13), '');
  if position('cbt_student_access' in d) = 0 then
    raise exception 'Jalankan dulu file 001-masa-aktif-dan-rentang-tanggal.sql.';
  end if;
  if position('cbt_student_can_take' in d) > 0 then
    raise notice 'cbt_api sudah diperbarui sebelumnya.';
    return;
  end if;
  insert into public.cbt_cadangan_fungsi_002 (nama, definisi) values ('cbt_api', d)
    on conflict (nama) do update set definisi = excluded.definisi, dibuat = now();

  for r in select * from (values
    ('simpan siswa',
     $a$PERFORM public.cbt_set_student_access(v_id, v_arg1);
      RETURN jsonb_build_object('success', true, 'message', 'Data siswa berhasil diperbarui.');$a$,
     $b$PERFORM public.cbt_set_student_access(v_id, v_arg1);
      IF v_arg1 ? 'ExamIDs' THEN PERFORM public.cbt_set_student_packages(v_id, 'SET', v_arg1->'ExamIDs'); END IF;
      RETURN jsonb_build_object('success', true, 'message', 'Data siswa berhasil diperbarui.');$b$),
    ('siswa baru',
     $a$PERFORM public.cbt_set_student_access(v_id, v_arg1);
      RETURN jsonb_build_object('success', true, 'message', 'Siswa baru berhasil ditambahkan.');$a$,
     $b$PERFORM public.cbt_set_student_access(v_id, v_arg1);
      IF v_arg1 ? 'ExamIDs' THEN PERFORM public.cbt_set_student_packages(v_id, 'SET', v_arg1->'ExamIDs'); END IF;
      RETURN jsonb_build_object('success', true, 'message', 'Siswa baru berhasil ditambahkan.');$b$),
    ('atur paket massal',
     $a$  ELSIF p_action = 'deleteStudent' THEN$a$,
     $b$  ELSIF p_action = 'setStudentPackages' THEN
    v_session := public.cbt_require_auth(v_token, ARRAY['GURU']);
    PERFORM public.cbt_require_admin(v_session);
    v_cnt := 0;
    FOR v_id IN SELECT s."StudentID" FROM public.students s
      WHERE s."StudentID" IN (SELECT jsonb_array_elements_text(coalesce(v_arg1->'StudentIDs', '[]'::jsonb))) LOOP
      PERFORM public.cbt_set_student_packages(v_id, v_arg1->>'Mode', v_arg1->'ExamIDs');
      v_cnt := v_cnt + 1;
    END LOOP;
    INSERT INTO public.activity_logs ("LogID", "Timestamp", "UserID", "Username", "Role", "Action", "Details")
    VALUES (public.cbt_gen_id('LOG'), v_now, v_session->>'UserID', v_session->>'Username', v_session->>'Role', 'SET_PACKAGES',
      'Paket soal ' || v_cnt || ' siswa: ' || coalesce(v_arg1->>'Mode', '') || ' ' || coalesce(v_arg1->>'ExamIDs', ''));
    RETURN jsonb_build_object('success', true, 'message', 'Paket soal ' || v_cnt || ' siswa berhasil diatur.');

  ELSIF p_action = 'deleteStudent' THEN$b$),
    ('daftar ujian siswa',
     $a$      IF NOT (v_session->>'ClassID' = ANY(string_to_array(v_exam."ClassIDs", ',')) OR 'ALL' = ANY(string_to_array(v_exam."ClassIDs", ','))) THEN
        CONTINUE;
      END IF;
      IF trim(coalesce(v_exam."ExcludedStudentIDs", '')) <> '' AND (v_session->>'RefID' = ANY(string_to_array(v_exam."ExcludedStudentIDs", ','))) THEN
        CONTINUE;
      END IF;$a$,
     $b$      IF NOT public.cbt_student_can_take(v_exam, v_session) THEN
        CONTINUE;
      END IF;$b$),
    ('izin mulai ujian',
     $a$    IF trim(coalesce(v_exam."ExcludedStudentIDs", '')) <> '' AND (v_session->>'RefID' = ANY(string_to_array(v_exam."ExcludedStudentIDs", ','))) THEN
      RETURN jsonb_build_object('success', false, 'message', 'Anda tidak terdaftar sebagai peserta pada sesi ujian ini.');$a$,
     $b$    IF NOT public.cbt_student_can_take(v_exam, v_session) THEN
      RETURN jsonb_build_object('success', false, 'message', 'Paket soal ini tidak tersedia untuk akun Anda.');$b$),
    ('urutan kelas',
     $a$ORDER BY NULLIF(regexp_replace(c."GradeLevel", '\D', '', 'g'), '')::int NULLS LAST$a$,
     $b$ORDER BY CASE WHEN c."GradeLevel" ~ '^\d{1,4}$' THEN c."GradeLevel"::int END NULLS LAST, c."GradeLevel"$b$),
    ('tingkat kelas impor siswa',
     $a$coalesce(NULLIF(substring(v_id2 from '\d+'), ''), '7')$a$,
     $b$coalesce(substring(v_id2 from '^(?:[Kk][Ee][Ll][Aa][Ss]\s*)?(\d{1,2})(?!\d)'), v_id2)$b$),
    ('tingkat kelas impor kelas',
     $a$v_txt2 := trim(coalesce(v_elem->>'GradeLevel', v_elem->>'Tingkat', v_elem->>'tingkat', '7'));$a$,
     $b$v_txt2 := coalesce(NULLIF(trim(coalesce(v_elem->>'GradeLevel', v_elem->>'Tingkat', v_elem->>'tingkat', '')), ''), v_txt);$b$),
    ('pulihkan siswa',
     $a$"ExpiresAt" = (v_elem->>'ExpiresAt')::timestamptz
$a$,
     $b$"ExpiresAt" = (v_elem->>'ExpiresAt')::timestamptz,
            "ExamIDs" = coalesce(v_elem->>'ExamIDs', '')
$b$)
  ) as t(nama, cari, ganti)
  loop
    r.cari := replace(r.cari, chr(13), '');
    if length(d) - length(replace(d, r.cari, '')) <> length(r.cari) then
      raise exception 'Bagian "%" tidak cocok. Tidak ada yang diubah.', r.nama;
    end if;
    d := replace(d, r.cari, replace(r.ganti, chr(13), ''));
  end loop;
  execute d;
end $patch$;

commit;

select 'Berhasil: paket soal per pelanggan sudah terpasang.' as hasil,
  (select count(*) from public.exams where "Status" <> 'Draft' and coalesce("ClassIDs", '') = '') as ujian_tanpa_kelas;
