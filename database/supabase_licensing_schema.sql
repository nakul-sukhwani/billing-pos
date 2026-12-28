-- ShopBill — Commercial Licensing Schema + Strict RLS (Supabase Free Tier)
-- Run ONCE in Supabase Dashboard -> SQL Editor (after supabase_sync_schema.sql).
--
-- Plans:
--   * desktop_only : 1 device (offline + local backups)
--   * mobile_only  : 1 device (offline + OS export backups)
--   * sync_pro     : 2+ devices (desktop + mobile Supabase Cloud Sync)
--
-- Security:
--   * Clients CANNOT insert/update/delete licenses or devices directly.
--   * Only the `activate-license` Edge Function (using service_role) mutates them.
--   * Self-transfer limit: max 2 transfers per 30 days per license.

create table if not exists public.licenses (
  id uuid primary key default gen_random_uuid(),
  license_key text not null unique,
  activation_key_hash text,
  company_profile jsonb not null default '{}'::jsonb,
  owner_email text,
  plan text not null check (plan in ('desktop_only', 'mobile_only', 'sync_pro')),
  max_devices integer not null default 1 check (max_devices >= 1),
  status text not null default 'active' check (status in ('active', 'revoked', 'expired')),
  expires_at timestamptz,
  notes text default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Safe upgrade for existing installs created before these columns existed.
alter table public.licenses add column if not exists activation_key_hash text;
alter table public.licenses add column if not exists company_profile jsonb not null default '{}'::jsonb;

create table if not exists public.license_devices (
  id uuid primary key default gen_random_uuid(),
  license_id uuid not null references public.licenses(id) on delete cascade,
  device_id text not null,
  platform text not null check (platform in ('linux', 'windows', 'android')),
  device_label text default '',
  renewal_secret_hash text,
  prev_renewal_secret_hash text,
  last_activated_at timestamptz not null default now(),
  unique (license_id, device_id)
);

alter table public.license_devices add column if not exists renewal_secret_hash text;
alter table public.license_devices add column if not exists prev_renewal_secret_hash text;

create table if not exists public.license_transfers (
  id uuid primary key default gen_random_uuid(),
  license_id uuid not null references public.licenses(id) on delete cascade,
  old_device_id text not null,
  new_device_id text not null,
  transferred_at timestamptz not null default now()
);

-- Tracks unique per-device invoice series codes (A, B, C, ...) per license
-- so a second device never reuses an existing device's series code.
create table if not exists public.device_series (
  id uuid primary key default gen_random_uuid(),
  license_id uuid not null references public.licenses(id) on delete cascade,
  device_id text not null,
  series_code text not null,
  created_at timestamptz not null default now(),
  unique (license_id, series_code),
  unique (license_id, device_id)
);

create index if not exists idx_licenses_owner_email on public.licenses(lower(owner_email));
create index if not exists idx_license_transfers_window on public.license_transfers(license_id, transferred_at desc);

-- Strict RLS: clients may only read their own claimed license row. No client writes.
alter table public.licenses enable row level security;
alter table public.license_devices enable row level security;
alter table public.license_transfers enable row level security;
alter table public.device_series enable row level security;
revoke insert, update, delete on public.licenses from anon, authenticated;
revoke insert, update, delete on public.license_devices from anon, authenticated;
revoke insert, update, delete on public.license_transfers from anon, authenticated;
revoke insert, update, delete on public.device_series from anon, authenticated;

-- Server-side rate limit buckets (no permanent lockouts; window resets automatically).
create table if not exists public.license_rate_limits (
  bucket_key text primary key,
  attempts integer not null default 0,
  window_started_at timestamptz not null default now()
);
alter table public.license_rate_limits enable row level security;
revoke all on public.license_rate_limits from anon, authenticated;

-- Atomically increments a rate-limit bucket. Returns 0 if allowed, or retry_after seconds (> 0) if limited.
create or replace function public.consume_license_rate_limit(
  p_bucket text,
  p_max_attempts integer,
  p_window_seconds integer
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row public.license_rate_limits;
  v_now timestamptz := now();
  v_window interval := make_interval(secs => p_window_seconds);
  v_retry integer;
begin
  insert into public.license_rate_limits (bucket_key, attempts, window_started_at)
  values (p_bucket, 1, v_now)
  on conflict (bucket_key) do update
    set attempts = case
          when public.license_rate_limits.window_started_at + v_window <= v_now then 1
          else public.license_rate_limits.attempts + 1
        end,
        window_started_at = case
          when public.license_rate_limits.window_started_at + v_window <= v_now then v_now
          else public.license_rate_limits.window_started_at
        end
  returning * into v_row;

  if v_row.attempts > p_max_attempts then
    v_retry := greatest(1, ceil(extract(epoch from (v_row.window_started_at + v_window - v_now)))::integer);
    return v_retry;
  end if;
  return 0;
end;
$$;
revoke execute on function public.consume_license_rate_limit(text, integer, integer) from public, anon, authenticated;

-- Atomic license transfer: locks the license row FOR UPDATE so concurrent transfers
-- cannot exceed p_max_transfers per 30 days.
create or replace function public.atomic_transfer_license(
  p_license_id uuid,
  p_old_device_id text,
  p_new_device_id text,
  p_platform text,
  p_device_label text,
  p_max_transfers integer default 2
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer;
begin
  perform 1 from public.licenses where id = p_license_id for update;

  if not exists (
    select 1 from public.license_devices
    where license_id = p_license_id and device_id = p_old_device_id
  ) then
    raise exception 'OLD_DEVICE_NOT_FOUND' using errcode = 'P0002';
  end if;

  select count(*) into v_count
  from public.license_transfers
  where license_id = p_license_id
    and transferred_at >= now() - interval '30 days';

  if v_count >= p_max_transfers then
    raise exception 'TRANSFER_LIMIT' using errcode = 'P0001';
  end if;

  delete from public.license_devices
  where license_id = p_license_id and device_id = p_old_device_id;

  insert into public.license_devices (license_id, device_id, platform, device_label, last_activated_at)
  values (p_license_id, p_new_device_id, p_platform, coalesce(p_device_label, ''), now())
  on conflict (license_id, device_id) do update
    set platform = excluded.platform,
        device_label = excluded.device_label,
        last_activated_at = now();

  insert into public.license_transfers (license_id, old_device_id, new_device_id)
  values (p_license_id, p_old_device_id, p_new_device_id);
end;
$$;
revoke execute on function public.atomic_transfer_license(uuid, text, text, text, text, integer) from public, anon, authenticated;

-- Atomic device registration + renewal-secret rotation:
-- Locks the license row FOR UPDATE so concurrent activations cannot exceed max_devices.
-- If the device already has a renewal_secret_hash and the caller supplies a stale/mismatched
-- secret (neither current nor previous retry hash), raises CLONE_DETECTED (409).
create or replace function public.atomic_register_device(
  p_license_id uuid,
  p_device_id text,
  p_platform text,
  p_device_label text,
  p_max_devices integer,
  p_prev_secret_hash text default null,
  p_next_secret_hash text default null
)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row public.license_devices%rowtype;
  v_count integer;
begin
  perform 1 from public.licenses where id = p_license_id for update;

  select * into v_row
  from public.license_devices
  where license_id = p_license_id and device_id = p_device_id;

  if found then
    -- Enforce rotation only when a renewal secret is stored and caller provided one
    -- (keeps initial pilot lifetime offline activations backward-compatible).
    if v_row.renewal_secret_hash is not null
       and p_prev_secret_hash is not null
       and v_row.renewal_secret_hash <> p_prev_secret_hash
       and coalesce(v_row.prev_renewal_secret_hash, '') <> p_prev_secret_hash then
      raise exception 'CLONE_DETECTED' using errcode = 'P0003';
    end if;

    update public.license_devices
    set platform = p_platform,
        device_label = coalesce(p_device_label, ''),
        last_activated_at = now(),
        prev_renewal_secret_hash = case
          when p_next_secret_hash is not null then v_row.renewal_secret_hash
          else v_row.prev_renewal_secret_hash
        end,
        renewal_secret_hash = coalesce(p_next_secret_hash, v_row.renewal_secret_hash)
    where id = v_row.id;

    return 'updated';
  end if;

  select count(*) into v_count
  from public.license_devices
  where license_id = p_license_id;

  if v_count >= p_max_devices then
    raise exception 'DEVICE_LIMIT' using errcode = 'P0004';
  end if;

  insert into public.license_devices (
    license_id, device_id, platform, device_label,
    renewal_secret_hash, last_activated_at
  )
  values (
    p_license_id, p_device_id, p_platform, coalesce(p_device_label, ''),
    p_next_secret_hash, now()
  );

  return 'inserted';
end;
$$;
revoke execute on function public.atomic_register_device(uuid, text, text, text, integer, text, text) from public, anon, authenticated;

drop policy if exists "licenses_select_own" on public.licenses;
create policy "licenses_select_own"
  on public.licenses for select
  using (owner_email is not null and lower(owner_email) = lower(auth.jwt() ->> 'email'));

-- Example: generate 128-bit CSPRNG Serial + Activation Key pair using pgcrypto:
-- create extension if not exists pgcrypto;
-- with keys as (
--   select
--     'SB-SER-' || upper(encode(gen_random_bytes(16), 'hex')) as serial_key,
--     'SB-ACT-' || upper(encode(gen_random_bytes(16), 'hex')) as act_key
-- )
-- insert into public.licenses (
--   license_key, activation_key_hash, company_profile, plan, max_devices, expires_at, notes
-- )
-- select
--   serial_key,
--   encode(digest(upper(act_key), 'sha256'), 'hex'),
--   jsonb_build_object('name', 'Sharma Traders', 'state_code', '09'),
--   'desktop_only', 1, now() + interval '365 days', 'Pilot shop'
-- from keys
-- returning license_key; -- Note: capture act_key before hashing when issuing to buyer!
--
-- Example: issue an Email OTP license (no activation key):
-- insert into public.licenses (license_key, plan, max_devices, expires_at, notes)
-- values ('SB-TEST-0001', 'sync_pro', 2, now() + interval '365 days', 'Pilot shop');
