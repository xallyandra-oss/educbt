-- Menambah produk TKA SD Premium dan TKA SMP Premium.
-- Paket yang didapat pembeli Premium = ujian yang dipilih untuk kelas "TKA SD Premium" atau "TKA SMP Premium".
-- Satu ujian boleh dipilih untuk kelas biasa dan Premium sekaligus.
-- Jalankan sekali di Supabase > SQL Editor, SETELAH file 007 (dan 008 bila memakai kasir). Aman dijalankan ulang.
-- Bila file 007 dijalankan ulang, jalankan juga file ini sekali lagi.
-- Cara mengembalikan: jalankan 009-kembalikan.sql

begin;

create table if not exists public.cbt_cadangan_fungsi_009 (
  nama text primary key, definisi text not null, dibuat timestamptz default now()
);
alter table public.cbt_cadangan_fungsi_009 enable row level security;
revoke all on public.cbt_cadangan_fungsi_009 from public, anon, authenticated;

do $patch$
declare
  d text := replace(pg_get_functiondef('public.cbt_admin_pembelian(text,jsonb,jsonb)'::regprocedure), chr(13), '');
  v_asal constant text := 'row_number() over (order by kode) no';
  v_baru constant text := 'row_number() over (order by kode not in (''SD'', ''SMP''), kode) no';
begin
  if position(v_baru in d) > 0 then return; end if;
  if length(d) - length(replace(d, v_asal, '')) <> length(v_asal) then
    raise exception 'Fungsi pembelian tidak cocok. Tidak ada yang diubah.';
  end if;
  insert into public.cbt_cadangan_fungsi_009 (nama, definisi)
  select p.proname, pg_get_functiondef(p.oid) from pg_proc p
  where p.oid in ('public.cbt_admin_pembelian(text,jsonb,jsonb)'::regprocedure, 'public.cbt_kenali_produk(text)'::regprocedure)
  on conflict (nama) do update set definisi = excluded.definisi, dibuat = now();
  -- Nomor SD dan SMP harus tetap 1 dan 2, supaya pesanan lama tetap dikenali sebagai pesanan yang sama
  d := replace(d, v_asal, v_baru);
  execute replace(d, 'Pilih produk SD atau SMP.', 'Pilih produk.');
end $patch$;

-- Semua kata kunci harus ada pada judul. "TKA SD Premium" cocok dengan SD dan SD Premium, jadi yang lebih lengkap yang dipakai.
create or replace function public.cbt_kenali_produk(p_judul text)
returns text language sql stable security definer set search_path to 'public' as $f$
  with cocok as (
    select kode, k.kata from public.cbt_produk_lynk p
    cross join lateral (select string_to_array(trim(regexp_replace(lower(p.kata_kunci), '[^a-z0-9]+', ' ', 'g')), ' ') kata) k
    where string_to_array(trim(regexp_replace(lower(coalesce(p_judul, '')), '[^a-z0-9]+', ' ', 'g')), ' ') @> k.kata
  )
  select case when count(*) = 1 then min(kode) end from cocok a
  where not exists (select 1 from cocok b where b.kata @> a.kata and not a.kata @> b.kata);
$f$;
revoke all on function public.cbt_kenali_produk(text) from public, anon, authenticated;

insert into public.classes ("ClassID", "ClassName", "GradeLevel")
select k.id, k.nama, k.tingkat from (values ('CLS-TKA-SDP', 'TKA SD Premium', '6'), ('CLS-TKA-SMPP', 'TKA SMP Premium', '9')) k(id, nama, tingkat)
where not exists (select 1 from public.classes c where c."ClassID" = k.id or lower(trim(c."ClassName")) = lower(k.nama));
insert into public.cbt_produk_lynk
select k.kode, k.kata, (select "ClassID" from public.classes c where lower(trim(c."ClassName")) = lower('TKA ' || k.kata) or c."ClassID" = 'CLS-TKA-' || k.kode order by c."ClassID" limit 1), 90
from (values ('SDP', 'SD Premium'), ('SMPP', 'SMP Premium')) k(kode, kata)
on conflict do nothing;

commit;

select
  (select count(*) from public.cbt_produk_lynk where kode in ('SDP', 'SMPP')) = 2 as paket_premium_terpasang,
  public.cbt_kenali_produk('TKA SD Premium') is not null as judul_premium_dikenali,
  not has_function_privilege('anon', 'public.cbt_admin_pembelian(text,jsonb,jsonb)', 'execute') as fungsi_tetap_terkunci;
