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
  last_activated_at timestamptz not null default now(),
  unique (license_id, device_id)
);

create table if not exists public.license_transfers (
  id uuid primary key default gen_random_uuid(),
  license_id uuid not null references public.licenses(id) on delete cascade,
  old_device_id text not null,
  new_device_id text not null,
  transferred_at timestamptz not null default now()
);

create index if not exists idx_licenses_owner_email on public.licenses(lower(owner_email));
create index if not exists idx_license_transfers_window on public.license_transfers(license_id, transferred_at desc);

-- Strict RLS: clients may only read their own claimed license row. No client writes.
alter table public.licenses enable row level security;
alter table public.license_devices enable row level security;
alter table public.license_transfers enable row level security;

drop policy if exists "licenses_select_own" on public.licenses;
create policy "licenses_select_own"
  on public.licenses for select
  using (owner_email is not null and lower(owner_email) = lower(auth.jwt() ->> 'email'));

-- Example: issue a Serial + Activation Key pair carrying company settings (no SMTP / OTP needed):
-- create extension if not exists pgcrypto;
-- insert into public.licenses (
--   license_key, activation_key_hash, company_profile, plan, max_devices, expires_at, notes
-- ) values (
--   'SB-SER-1001-XXXX',
--   encode(digest(upper('SB-ACT-1001-YYYY'), 'sha256'), 'hex'),
--   jsonb_build_object(
--     'name', 'Sharma Traders',
--     'owner_name', 'Rajesh Sharma',
--     'gstin', '09ABCDE1234F1Z5',
--     'address', '12 Main Market, Lucknow',
--     'phone', '9876543210',
--     'email', 'owner@sharmatraders.in',
--     'state_code', '09'
--   ),
--   'desktop_only',
--   1,
--   now() + interval '365 days',
--   'Pilot shop'
-- );
--
-- Example: issue an Email OTP license (no activation key):
-- insert into public.licenses (license_key, plan, max_devices, expires_at, notes)
-- values ('SB-TEST-0001', 'sync_pro', 2, now() + interval '365 days', 'Pilot shop');
