-- Menutup reset password admin memakai kode bawaan atau NIP, dan membatasi percobaan kode pemulihan.
-- Jalankan sekali di Supabase > SQL Editor, SETELAH file 004. Aman dijalankan ulang.
-- Password, akun, dan data lain tidak diubah. Jika ada yang tidak cocok, semuanya dibatalkan otomatis.
-- Cara mengembalikan: jalankan 005-kembalikan.sql

begin;

create table if not exists public.cbt_cadangan_fungsi_005 (
  nama text primary key, definisi text not null, dibuat timestamptz default now()
);
create table if not exists public.cbt_gagal_pulih (
  id bigint generated always as identity primary key, ip text not null default '', waktu timestamptz not null default now()
);
alter table public.cbt_cadangan_fungsi_005 enable row level security;
alter table public.cbt_gagal_pulih enable row level security;
revoke all on public.cbt_cadangan_fungsi_005, public.cbt_gagal_pulih from public, anon, authenticated;

-- Kode dianggap kuat bila minimal 12 karakter, bukan kode bawaan, bukan contoh di layar, dan bukan NIP
create or replace function public.cbt_kode_pulih_kuat(p_kode text)
returns boolean language sql stable security definer set search_path to 'public' as $f$
  select length(trim(coalesce(p_kode, ''))) >= 12
    and upper(trim(p_kode)) not in ('CBTPRO-ADMIN-RESET', 'CBTPRO-2026-AMAN')
    and not exists (select 1 from public.settings where "Key" = 'PRINCIPAL_NIP' and trim("Value") = trim(p_kode));
$f$;

-- Paling banyak 10 kegagalan per alamat internet dan 200 dari semua alamat, tiap 15 menit
create or replace function public.cbt_periksa_kode_pulih(p_kode text)
returns text language plpgsql security definer set search_path to 'public' as $f$
declare
  h jsonb := coalesce(nullif(current_setting('request.headers', true), ''), '{}')::jsonb;
  v_ip text := coalesce(h->>'cf-connecting-ip', split_part(h->>'x-forwarded-for', ',', 1), '');
  v_kode text := coalesce((select trim("Value") from public.settings where "Key" = 'ADMIN_RECOVERY_CODE' limit 1), '');
begin
  delete from public.cbt_gagal_pulih where waktu < now() - interval '15 minutes';
  if (select count(*) >= 200 or count(*) filter (where ip = v_ip) >= 10 from public.cbt_gagal_pulih) then
    return 'Terlalu banyak percobaan. Coba lagi 15 menit lagi.';
  end if;
  if public.cbt_kode_pulih_kuat(v_kode) and v_kode = trim(coalesce(p_kode, '')) then
    return '';
  end if;
  insert into public.cbt_gagal_pulih (ip) values (v_ip);
  return 'Kode Pemulihan Admin tidak cocok.';
end $f$;
revoke all on function public.cbt_kode_pulih_kuat(text) from public, anon, authenticated;
revoke all on function public.cbt_periksa_kode_pulih(text) from public, anon, authenticated;

do $patch$
declare
  d text;
  asli text;
  awal text := $a$    SELECT coalesce((SELECT trim("Value") FROM public.settings WHERE "Key" = 'ADMIN_RECOVERY_CODE' LIMIT 1), '') INTO v_id2;$a$;
  akhir text := $a$    SELECT * INTO v_user FROM public.users WHERE lower("Username") = lower(v_txt) AND "Role" = 'GURU' LIMIT 1;$a$;
  simpan text := $a$    IF v_arg1 ? 'ADMIN_RECOVERY_CODE' AND trim(coalesce(v_arg1->>'ADMIN_RECOVERY_CODE', '')) <> '' THEN$a$;
  i int;
  j int;
begin
  asli := replace(pg_get_functiondef('public.cbt_api(text,jsonb)'::regprocedure), chr(13), '');
  if position('cbt_periksa_kode_pulih' in asli) > 0 then
    raise notice 'cbt_api sudah diperbarui sebelumnya.';
    return;
  end if;
  awal := replace(awal, chr(13), ''); akhir := replace(akhir, chr(13), ''); simpan := replace(simpan, chr(13), '');
  i := position(awal in asli); j := position(akhir in asli);
  if i = 0 or j <= i or j - i > 2000
     or length(asli) - length(replace(asli, awal, '')) <> length(awal)
     or length(asli) - length(replace(asli, akhir, '')) <> length(akhir)
     or length(asli) - length(replace(asli, simpan, '')) <> length(simpan) then
    raise exception 'Bagian reset admin tidak cocok. Tidak ada yang diubah.';
  end if;
  d := left(asli, i - 1) || replace($b$    v_id2 := public.cbt_periksa_kode_pulih(v_txt2);
    IF v_id2 <> '' THEN
      RETURN jsonb_build_object('success', false, 'message', v_id2);
    END IF;
$b$, chr(13), '') || substr(asli, j);
  d := replace(d, simpan, replace($b$    IF trim(coalesce(v_arg1->>'ADMIN_RECOVERY_CODE', '')) <> '' AND NOT public.cbt_kode_pulih_kuat(v_arg1->>'ADMIN_RECOVERY_CODE') THEN
      RAISE EXCEPTION 'Kode Pemulihan Admin minimal 12 karakter dan tidak boleh memakai kode contoh atau NIP.';
    END IF;
$b$, chr(13), '') || simpan);
  if position('CBTPRO-ADMIN-RESET' in d) > 0 then
    raise exception 'Kode bawaan masih tersisa. Tidak ada yang diubah.';
  end if;
  insert into public.cbt_cadangan_fungsi_005 (nama, definisi) values ('cbt_api', asli)
    on conflict (nama) do update set definisi = excluded.definisi, dibuat = now();
  execute d;
end $patch$;

commit;

select
  position('CBTPRO-ADMIN-RESET' in pg_get_functiondef('public.cbt_api(text,jsonb)'::regprocedure)) = 0 as celah_tertutup,
  has_function_privilege('anon', 'public.cbt_api(text,jsonb)', 'execute') as aplikasi_tetap_jalan,
  case when public.cbt_kode_pulih_kuat((select "Value" from public.settings where "Key" = 'ADMIN_RECOVERY_CODE'))
    then 'Sudah kuat' else 'BELUM ADA ATAU LEMAH: isi di Pengaturan Umum' end as kode_pemulihan;
