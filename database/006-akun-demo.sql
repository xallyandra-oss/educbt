-- Akun demo untuk calon pelanggan: username demo, password demo.
-- Setiap orang yang masuk mendapat tamu sendiri, jadi bisa dipakai banyak orang sekaligus tanpa reset login.
-- Tamu hanya melihat ujian untuk kelas "Demo Gratis". Tamu beserta jawabannya dihapus otomatis setelah 24 jam.
-- Jalankan sekali di Supabase > SQL Editor, SETELAH file 005. Aman dijalankan ulang.
-- Jika ada bagian yang tidak cocok, seluruh perubahan dibatalkan otomatis.
-- Cara mengembalikan: jalankan 006-kembalikan.sql

begin;

create table if not exists public.cbt_cadangan_fungsi_006 (
  nama text primary key, definisi text not null, dibuat timestamptz default now()
);
create table if not exists public.cbt_demo_masuk (
  id bigint generated always as identity primary key, ip text not null default '', waktu timestamptz not null default now()
);
alter table public.cbt_cadangan_fungsi_006 enable row level security;
alter table public.cbt_demo_masuk enable row level security;
revoke all on public.cbt_cadangan_fungsi_006, public.cbt_demo_masuk from public, anon, authenticated;

insert into public.classes ("ClassID", "ClassName", "GradeLevel") values ('CLS-DEMO', 'Demo Gratis', 'Demo')
on conflict do nothing;

-- Demo tersedia bila ada ujian untuk kelas Demo Gratis yang sedang dibuka
create or replace function public.cbt_demo_aktif()
returns boolean language plpgsql stable security definer set search_path to 'public' as $f$
declare e public.exams%rowtype;
begin
  for e in select * from public.exams where 'CLS-DEMO' = any(string_to_array(coalesce("ClassIDs", ''), ',')) loop
    begin
      if (public.cbt_check_exam_open(e)->>'open')::boolean then return true; end if;
    exception when others then null;
    end;
  end loop;
  return false;
end $f$;

-- Hanya menghapus tamu demo (StudentID berawalan DEMO-) yang dibuat lebih dari 24 jam lalu
create or replace function public.cbt_hapus_tamu_demo()
returns void language plpgsql security definer set search_path to 'public' as $f$
declare v text[];
begin
  select array_agg("StudentID") into v from public.students
   where left("StudentID", 5) = 'DEMO-' and "ClassID" = 'CLS-DEMO' and "CreatedAt" < now() - interval '24 hours';
  if v is null then return; end if;
  delete from public.answers where "StudentID" = any(v)
     or "ParticipantID" in (select "ParticipantID" from public.exam_participants where "StudentID" = any(v));
  delete from public.results where "StudentID" = any(v);
  delete from public.cheat_logs where "StudentID" = any(v);
  delete from public.exam_participants where "StudentID" = any(v);
  delete from public.user_sessions where "UserID" = any(v);
  delete from public.activity_logs where "UserID" = any(v);
  delete from public.users where "UserID" = any(v);
  delete from public.students where "StudentID" = any(v);
end $f$;

-- Membuat tamu baru. Batas: 60 per jam dari satu alamat internet, 1000 per 24 jam seluruhnya.
create or replace function public.cbt_masuk_demo()
returns jsonb language plpgsql security definer set search_path to 'public', 'extensions' as $f$
declare
  h jsonb := coalesce(nullif(current_setting('request.headers', true), ''), '{}')::jsonb;
  v_ip text := coalesce(h->>'cf-connecting-ip', split_part(h->>'x-forwarded-for', ',', 1), '');
  v_kode text := encode(gen_random_bytes(6), 'hex');
  v_sandi text := encode(gen_random_bytes(16), 'hex');
  v_id text := 'DEMO-' || upper(v_kode);
  v_nama text := 'Tamu Demo ' || upper(left(v_kode, 4));
begin
  if not public.cbt_demo_aktif() then
    return jsonb_build_object('success', false, 'message', 'Latihan demo belum tersedia. Silakan coba lagi nanti.');
  end if;
  perform public.cbt_hapus_tamu_demo();
  delete from public.cbt_demo_masuk where waktu < now() - interval '24 hours';
  if (select count(*) >= 1000 or count(*) filter (where ip = v_ip and waktu > now() - interval '1 hour') >= 60
      from public.cbt_demo_masuk) then
    return jsonb_build_object('success', false, 'message', 'Demo sedang ramai. Silakan coba lagi nanti.');
  end if;
  insert into public.cbt_demo_masuk (ip) values (v_ip);
  insert into public.students ("StudentID", "NIS", "FullName", "ClassID", "ClassName", "Username")
  values (v_id, 'demo-' || v_kode, v_nama, 'CLS-DEMO', 'Demo Gratis', 'demo-' || v_kode);
  insert into public.users ("UserID", "Username", "PasswordHash", "Role", "RefID", "FullName", "IsActive")
  values (v_id, 'demo-' || v_kode, public.cbt_hash_password(v_sandi), 'SISWA', v_id, v_nama, 'TRUE');
  return jsonb_build_object('success', true, 'username', 'demo-' || v_kode, 'password', v_sandi);
end $f$;

revoke all on function public.cbt_demo_aktif() from public, anon, authenticated;
revoke all on function public.cbt_hapus_tamu_demo() from public, anon, authenticated;
revoke all on function public.cbt_masuk_demo() from public, anon, authenticated;

do $patch$
declare
  r record;
  d text;
  v_baru text;
  v_asal text;
begin
  -- Cadangan hanya diambil pada pemasangan pertama
  insert into public.cbt_cadangan_fungsi_006 (nama, definisi)
  select p.proname, pg_get_functiondef(p.oid) from pg_proc p
  where p.oid in ('public.cbt_api(text,jsonb)'::regprocedure, 'public.cbt_get_public_settings()'::regprocedure,
                  'public.cbt_student_can_take(public.exams,jsonb)'::regprocedure)
    and position('cbt_masuk_demo' in pg_get_functiondef('public.cbt_api(text,jsonb)'::regprocedure)) = 0
  on conflict (nama) do update set definisi = excluded.definisi, dibuat = now();

  for r in select * from (values
    (1, 'public.cbt_api(text,jsonb)', $a$    DELETE FROM public.user_sessions WHERE expires_at <= NOW();

    SELECT * INTO v_user FROM public.users$a$, $b$    IF lower(v_txt) = 'demo' AND lower(v_txt2) = 'demo' THEN
      v_res := public.cbt_masuk_demo();
      IF NOT (v_res->>'success')::boolean THEN RETURN v_res; END IF;
      v_txt := v_res->>'username';
      v_txt2 := v_res->>'password';
    END IF;

    DELETE FROM public.user_sessions WHERE expires_at <= NOW();

    SELECT * INTO v_user FROM public.users$b$, 'cbt_masuk_demo'),
    (2, 'public.cbt_api(text,jsonb)', $a$WHEN public.cbt_is_admin(v_session) THEN (SELECT count(*) FROM public.students)$a$,
        $b$WHEN public.cbt_is_admin(v_session) THEN (SELECT count(*) FROM public.students WHERE left("StudentID", 5) <> 'DEMO-')$b$,
        $c$count(*) FROM public.students WHERE left("StudentID", 5) <> 'DEMO-'$c$),
    (3, 'public.cbt_api(text,jsonb)', $a$          WHERE public.cbt_is_admin(v_session) OR s."ClassID" = ANY(public.cbt_allowed_classes(v_session))
        ), '[]'::jsonb)$a$, $b$          WHERE left(s."StudentID", 5) <> 'DEMO-' AND (public.cbt_is_admin(v_session) OR s."ClassID" = ANY(public.cbt_allowed_classes(v_session)))
        ), '[]'::jsonb)$b$, $c$left(s."StudentID", 5) <> 'DEMO-' AND$c$),
    (4, 'public.cbt_get_public_settings()', $a$  RETURN jsonb_build_object($a$, $b$  RETURN jsonb_build_object(
    'DEMO_AKTIF', public.cbt_demo_aktif(),$b$, 'DEMO_AKTIF')
  ) t(no, fungsi, cari, ganti, tanda) order by no loop
    d := replace(pg_get_functiondef(r.fungsi::regprocedure), chr(13), '');
    if position(r.tanda in d) > 0 then continue; end if;
    v_asal := replace(r.cari, chr(13), '');
    v_baru := replace(r.ganti, chr(13), '');
    if length(d) - length(replace(d, v_asal, '')) <> length(v_asal) then
      raise exception 'Bagian % pada % tidak cocok. Tidak ada yang diubah.', r.no, r.fungsi;
    end if;
    execute replace(d, v_asal, v_baru);
  end loop;
end $patch$;

-- Tamu demo hanya boleh ujian yang dipilih khusus untuk kelas Demo Gratis, tidak termasuk ujian "semua kelas"
create or replace function public.cbt_student_can_take(p_exam public.exams, p_sess jsonb)
returns boolean language sql stable security definer set search_path to 'public' as $f$
  select case when left(coalesce(p_sess->>'RefID', ''), 5) = 'DEMO-' then
    'CLS-DEMO' = any(string_to_array(coalesce(p_exam."ClassIDs", ''), ','))
  else exists (
    select 1 from public.students s
    where s."StudentID" = p_sess->>'RefID'
      and (
        p_exam."ExamID" = any(string_to_array(coalesce(s."ExamIDs", ''), ','))
        or (
          string_to_array(coalesce(p_exam."ClassIDs", ''), ',') && array[s."ClassID", 'ALL']
          and not (s."StudentID" = any(string_to_array(coalesce(p_exam."ExcludedStudentIDs", ''), ',')))
        )
      )
  ) end;
$f$;

commit;

select
  position('cbt_masuk_demo' in pg_get_functiondef('public.cbt_api(text,jsonb)'::regprocedure)) > 0 as demo_terpasang,
  has_function_privilege('anon', 'public.cbt_api(text,jsonb)', 'execute') as aplikasi_tetap_jalan,
  case when public.cbt_demo_aktif() then 'Siap dipakai'
    else 'Buat ujian untuk kelas Demo Gratis dulu' end as status_demo;
