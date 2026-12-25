-- Masa aktif per akun siswa + rentang tanggal ujian.
-- Jalankan sekali di Supabase > SQL Editor. Aman dijalankan ulang.
-- Jika ada bagian yang tidak cocok, seluruh perubahan dibatalkan otomatis.
-- Cara mengembalikan: jalankan 001-kembalikan.sql

begin;

alter table public.exams    add column if not exists "EndDate"    text default '';
alter table public.students add column if not exists "AccessDays" integer default 0;
alter table public.students add column if not exists "ExpiresAt"  timestamptz;

-- Cadangan fungsi asli (hanya bisa dibaca dari SQL Editor)
create table if not exists public.cbt_cadangan_fungsi (
  nama text primary key, definisi text not null, dibuat timestamptz default now()
);
alter table public.cbt_cadangan_fungsi enable row level security;
revoke all on public.cbt_cadangan_fungsi from public, anon, authenticated;

-- Akhir hari (23:59:59) pada tanggal p_day menurut zona waktu aplikasi
create or replace function public.cbt_akhir_hari(p_day date)
returns timestamptz language sql stable set search_path to 'public' as $f$
  select (p_day + time '23:59:59') at time zone public.cbt_get_tz_iana();
$f$;

-- Status masa aktif siswa. Hitungan hari dimulai saat siswa pertama kali membuka akunnya.
create or replace function public.cbt_student_access(p_sid text)
returns jsonb language plpgsql security definer set search_path to 'public' as $f$
declare
  s public.students%rowtype;
begin
  update public.students
     set "ExpiresAt" = public.cbt_akhir_hari((now() at time zone public.cbt_get_tz_iana())::date + "AccessDays")
   where "StudentID" = p_sid and "ExpiresAt" is null and coalesce("AccessDays", 0) > 0;
  select * into s from public.students where "StudentID" = p_sid;
  return jsonb_build_object(
    'active', s."ExpiresAt" is null or now() <= s."ExpiresAt",
    'expiresAt', s."ExpiresAt"
  );
end $f$;

-- AccessMode: NONE (tanpa batas), DAYS (n hari sejak dibuka), DATE (sampai tanggal), EXTEND (tambah n hari)
create or replace function public.cbt_set_student_access(p_sid text, p jsonb)
returns void language plpgsql security definer set search_path to 'public' as $f$
declare
  m text := upper(coalesce(p->>'AccessMode', ''));
  n integer := 0;
  tz text := public.cbt_get_tz_iana();
begin
  if m in ('DAYS', 'EXTEND') then
    if coalesce(p->>'AccessDays', '') !~ '^\d{1,4}$' or (p->>'AccessDays')::int not between 1 and 3650 then
      raise exception 'Masa aktif harus 1 sampai 3650 hari.';
    end if;
    n := (p->>'AccessDays')::int;
  end if;
  if m = 'NONE' then
    update public.students set "AccessDays" = 0, "ExpiresAt" = null where "StudentID" = p_sid;
  elsif m = 'DAYS' then
    update public.students set "AccessDays" = n, "ExpiresAt" = null where "StudentID" = p_sid;
  elsif m = 'DATE' then
    if coalesce(p->>'AccessUntil', '') !~ '^\d{4}-\d{2}-\d{2}$' then
      raise exception 'Tanggal akhir masa aktif tidak valid.';
    end if;
    update public.students set "AccessDays" = 0, "ExpiresAt" = public.cbt_akhir_hari((p->>'AccessUntil')::date)
     where "StudentID" = p_sid;
  elsif m = 'EXTEND' then
    update public.students
       set "ExpiresAt" = public.cbt_akhir_hari((greatest("ExpiresAt", now()) at time zone tz)::date + n)
     where "StudentID" = p_sid and "ExpiresAt" is not null;
    if not found then
      update public.students set "AccessDays" = "AccessDays" + n
       where "StudentID" = p_sid and coalesce("AccessDays", 0) > 0;
    end if;
  end if;
end $f$;

-- Fungsi bantu tidak boleh dipanggil langsung dari internet
revoke all on function public.cbt_akhir_hari(date) from public, anon, authenticated;
revoke all on function public.cbt_student_access(text) from public, anon, authenticated;
revoke all on function public.cbt_set_student_access(text, jsonb) from public, anon, authenticated;

do $patch$
declare
  d text;
  r record;
begin
  -- ===== 1. Jadwal: tanggal tutup =====
  d := replace(pg_get_functiondef('public.cbt_check_exam_open(public.exams)'::regprocedure), chr(13), '');
  if position('"EndDate"' in d) = 0 then
    insert into public.cbt_cadangan_fungsi (nama, definisi) values ('cbt_check_exam_open', d) on conflict (nama) do update set definisi = excluded.definisi, dibuat = now();
    if (length(d) - length(replace(d, $a$(p_exam."ExamDate" || ' ' || left(p_exam."EndTime", 5)$a$, ''))) <> length($a$(p_exam."ExamDate" || ' ' || left(p_exam."EndTime", 5)$a$) then
      raise exception 'Bagian jadwal tidak cocok. Tidak ada yang diubah.';
    end if;
    execute replace(d, $a$(p_exam."ExamDate" || ' ' || left(p_exam."EndTime", 5)$a$,
      $b$(coalesce(nullif(p_exam."EndDate", ''), p_exam."ExamDate") || ' ' || left(p_exam."EndTime", 5)$b$);
  end if;

  -- ===== 2. API utama =====
  d := replace(pg_get_functiondef('public.cbt_api(text,jsonb)'::regprocedure), chr(13), '');
  if position('cbt_student_access' in d) > 0 then
    raise notice 'cbt_api sudah diperbarui sebelumnya.';
    return;
  end if;
  insert into public.cbt_cadangan_fungsi (nama, definisi) values ('cbt_api', d) on conflict (nama) do update set definisi = excluded.definisi, dibuat = now();

  for r in select * from (values
    ('simpan siswa',
     $a$RETURN jsonb_build_object('success', true, 'message', 'Data siswa berhasil diperbarui.');$a$,
     $b$PERFORM public.cbt_set_student_access(v_id, v_arg1);
      RETURN jsonb_build_object('success', true, 'message', 'Data siswa berhasil diperbarui.');$b$),
    ('siswa baru',
     $a$RETURN jsonb_build_object('success', true, 'message', 'Siswa baru berhasil ditambahkan.');$a$,
     $b$PERFORM public.cbt_set_student_access(v_id, v_arg1);
      RETURN jsonb_build_object('success', true, 'message', 'Siswa baru berhasil ditambahkan.');$b$),
    ('atur masa aktif massal',
     $a$  ELSIF p_action = 'deleteStudent' THEN$a$,
     $b$  ELSIF p_action = 'setStudentAccess' THEN
    v_session := public.cbt_require_auth(v_token, ARRAY['GURU']);
    PERFORM public.cbt_require_admin(v_session);
    v_cnt := 0;
    FOR v_id IN SELECT s."StudentID" FROM public.students s
      WHERE s."StudentID" IN (SELECT jsonb_array_elements_text(coalesce(v_arg1->'StudentIDs', '[]'::jsonb))) LOOP
      PERFORM public.cbt_set_student_access(v_id, v_arg1);
      v_cnt := v_cnt + 1;
    END LOOP;
    INSERT INTO public.activity_logs ("LogID", "Timestamp", "UserID", "Username", "Role", "Action", "Details")
    VALUES (public.cbt_gen_id('LOG'), v_now, v_session->>'UserID', v_session->>'Username', v_session->>'Role', 'SET_ACCESS',
      'Masa aktif ' || v_cnt || ' siswa: ' || concat_ws(' ', v_arg1->>'AccessMode', v_arg1->>'AccessDays', v_arg1->>'AccessUntil'));
    RETURN jsonb_build_object('success', true, 'message', 'Masa aktif ' || v_cnt || ' siswa berhasil diatur.');

  ELSIF p_action = 'deleteStudent' THEN$b$),
    ('impor siswa',
     $a$          'SISWA', v_id2, v_txt2, 'TRUE');
        v_cnt := v_cnt + 1;$a$,
     $b$          'SISWA', v_id2, v_txt2, 'TRUE');
        IF coalesce(trim(v_elem->>'MasaAktifHari'), '') NOT IN ('', '0') THEN
          PERFORM public.cbt_set_student_access(v_id2, jsonb_build_object('AccessMode', 'DAYS', 'AccessDays', trim(v_elem->>'MasaAktifHari')));
        END IF;
        v_cnt := v_cnt + 1;$b$),
    ('simpan ujian',
     $a$    RETURN jsonb_build_object('success', true, 'ExamID', v_id, 'message', 'Jadwal ujian berhasil disimpan ($a$,
     $b$    IF v_arg1 ? 'EndDate' THEN
      UPDATE public.exams SET "EndDate" = CASE
        WHEN v_arg1->>'EndDate' ~ '^\d{4}-\d{2}-\d{2}$' AND v_arg1->>'EndDate' > "ExamDate" THEN v_arg1->>'EndDate' ELSE '' END
      WHERE "ExamID" = v_id;
    END IF;
    RETURN jsonb_build_object('success', true, 'ExamID', v_id, 'message', 'Jadwal ujian berhasil disimpan ($b$),
    ('beranda siswa',
     $a$    FOR v_exam IN SELECT * FROM public.exams WHERE "Status" <> 'Draft' ORDER BY "ExamDate" DESC LOOP$a$,
     $b$    v_res := public.cbt_student_access(v_session->>'RefID');
    FOR v_exam IN SELECT * FROM public.exams WHERE "Status" <> 'Draft' ORDER BY "ExamDate" DESC LOOP$b$),
    ('status jadwal siswa',
     $a$'IsScheduleOpen', (v_obj->>'open')::boolean, 'ScheduleMessage', v_obj->>'reason',$a$,
     $b$'EndDate', coalesce(v_exam."EndDate", ''),
        'IsScheduleOpen', (v_obj->>'open')::boolean AND (v_res->>'active')::boolean,
        'ScheduleMessage', CASE WHEN (v_res->>'active')::boolean THEN v_obj->>'reason' ELSE 'Masa aktif akun telah berakhir.' END,$b$),
    ('info masa aktif siswa',
     $a$      'availableExams', v_arr,$a$,
     $b$      'access', v_res,
      'availableExams', v_arr,$b$),
    ('mulai ujian',
     $a$      v_obj := public.cbt_check_exam_open(v_exam);
      IF NOT (v_obj->>'open')::boolean THEN$a$,
     $b$      IF NOT (public.cbt_student_access(v_session->>'RefID')->>'active')::boolean THEN
        RETURN jsonb_build_object('success', false, 'code', 'ACCESS_EXPIRED', 'message', 'Masa aktif akun telah berakhir. Perpanjang akun untuk melanjutkan latihan.');
      END IF;
      v_obj := public.cbt_check_exam_open(v_exam);
      IF NOT (v_obj->>'open')::boolean THEN$b$),
    ('pulihkan siswa',
     $a$          "Username" = EXCLUDED."Username", "PlainPassword" = EXCLUDED."PlainPassword";$a$,
     $b$          "Username" = EXCLUDED."Username", "PlainPassword" = EXCLUDED."PlainPassword";
        IF v_elem ? 'AccessDays' THEN
          UPDATE public.students SET "AccessDays" = coalesce((v_elem->>'AccessDays')::int, 0), "ExpiresAt" = (v_elem->>'ExpiresAt')::timestamptz
          WHERE "StudentID" = v_id;
        END IF;$b$),
    ('pulihkan ujian',
     $a$          "Token" = EXCLUDED."Token", "KKM" = EXCLUDED."KKM", "Status" = EXCLUDED."Status";$a$,
     $b$          "Token" = EXCLUDED."Token", "KKM" = EXCLUDED."KKM", "Status" = EXCLUDED."Status";
        IF v_elem ? 'EndDate' THEN
          UPDATE public.exams SET "EndDate" = coalesce(v_elem->>'EndDate', '') WHERE "ExamID" = v_id;
        END IF;$b$)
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

select 'Berhasil: masa aktif akun dan rentang tanggal sudah terpasang.' as hasil;
