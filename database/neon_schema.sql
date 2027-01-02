-- ShopBill — Neon Lakebase Postgres Schema (Option A: Single Shared DB + shop_id Isolation)
-- Safe to re-run (idempotent). Apply with DATABASE_URL_UNPOOLED (direct connection).
--
-- Security design:
--   * All tenant tables are scoped by `shop_id` (or parent invoice/purchase FK).
--   * RLS is enabled on all tables as defense-in-depth; all client traffic goes
--     through the authenticated Neon Function API (NEVER ship DATABASE_URL in client apps).
--   * Monotonic per-shop `server_seq` cursors guarantee offline bills uploaded later
--     are never missed by another device's pull cursor.
--   * Keeps local SQLite (`sqlite3mc`) primary for 100% offline GST billing.

create extension if not exists pgcrypto;

-- ---------------- Multi-Tenant Membership (Neon Auth) ----------------

create table if not exists public.shop_members (
  user_id uuid not null references neon_auth."user"(id) on delete cascade,
  shop_id text not null,
  role text not null default 'owner' check (role in ('owner', 'admin', 'cashier')),
  revoked_at timestamptz,
  created_at timestamptz not null default now(),
  primary key (user_id, shop_id)
);

create table if not exists public.shop_owners (
  shop_id text primary key,
  owner_user_id uuid not null references neon_auth."user"(id) on delete cascade,
  created_at timestamptz not null default now()
);

create index if not exists idx_shop_members_shop_id on public.shop_members(shop_id);

-- ---------------- Core Business Tables (parent -> child order) ----------------

create table if not exists public.shops (
  id text primary key,
  name text not null,
  owner_name text default '',
  phone text default '',
  email text default '',
  address text default '',
  state_code text not null default '09',
  state_name text not null default 'Uttar Pradesh',
  gstin text default '',
  doc_mode text not null default 'tax_invoice',
  upi_id text default '',
  bank_details text default '',
  terms_text text default '',
  footer_note text default '',
  logo_path text default '',
  signature_path text default '',
  invoice_prefix text not null default 'PC',
  created_at text not null,
  updated_at text not null,
  deleted_at text,
  device_id text not null
);

create table if not exists public.product_groups (
  id text primary key,
  shop_id text not null references public.shops(id),
  group_name text not null,
  hsn_code text not null,
  default_gst_rate_bps integer not null default 0,
  created_at text not null,
  updated_at text not null,
  deleted_at text,
  device_id text not null,
  unique (shop_id, hsn_code)
);

create table if not exists public.suppliers (
  id text primary key,
  shop_id text not null references public.shops(id),
  name text not null,
  phone text default '',
  address text default '',
  city text default '',
  pin_code text default '',
  country text default 'India',
  email text default '',
  state_code text default '09',
  gstin text default '',
  pan_no text default '',
  contact_person text default '',
  contact_no text default '',
  bank_name text default '',
  bank_account_no text default '',
  ifsc_code text default '',
  opening_balance_paise integer not null default 0,
  opening_balance_type text not null default 'credit',
  notes text default '',
  created_at text not null,
  updated_at text not null,
  deleted_at text,
  device_id text not null
);

create table if not exists public.products (
  id text primary key,
  shop_id text not null references public.shops(id),
  group_id text references public.product_groups(id),
  supplier_id text references public.suppliers(id),
  name text not null,
  name_hi text default '',
  print_name text default '',
  brand text default '',
  barcode text unique,
  sku text default '',
  category text not null default 'General',
  unit text not null default 'PCS',
  size text default '',
  hsn_code text default '',
  gst_rate_bps integer not null default 0,
  mrp_paise integer not null default 0,
  cost_price_paise integer not null default 0,
  selling_price_paise integer not null default 0,
  margin_bps integer not null default 0,
  tax_inclusive integer not null default 1,
  low_stock_threshold integer not null default 5,
  image_path text default '',
  is_active integer not null default 1,
  created_at text not null,
  updated_at text not null,
  deleted_at text,
  device_id text not null
);

alter table public.products add column if not exists print_name text default '';
alter table public.products add column if not exists brand text default '';

create table if not exists public.customers (
  id text primary key,
  shop_id text not null references public.shops(id),
  name text not null,
  phone text default '',
  address text default '',
  state_code text default '09',
  gstin text default '',
  consent_given integer not null default 0,
  consent_at text,
  notes text default '',
  created_at text not null,
  updated_at text not null,
  deleted_at text,
  device_id text not null
);

create table if not exists public.templates (
  id text primary key,
  shop_id text not null references public.shops(id),
  name text not null,
  paper_size text not null,
  doc_type text not null default 'invoice',
  version integer not null default 1,
  is_default integer not null default 0,
  config_json text not null,
  created_at text not null,
  updated_at text not null,
  deleted_at text,
  device_id text not null
);

create table if not exists public.invoices (
  id text primary key,
  shop_id text not null references public.shops(id),
  invoice_number text not null unique check (length(invoice_number) <= 16),
  invoice_seq integer not null,
  financial_year text not null,
  doc_type text not null default 'tax_invoice',
  supply_type text not null default 'intra',
  place_of_supply text not null default '09-Uttar Pradesh',
  invoice_date text not null,
  customer_id text references public.customers(id),
  customer_name_snapshot text not null default 'Walk-in Customer',
  customer_phone_snapshot text default '',
  customer_gstin_snapshot text default '',
  subtotal_paise integer not null default 0,
  item_discount_paise integer not null default 0,
  bill_discount_type text not null default 'amount',
  bill_discount_value integer not null default 0,
  bill_discount_paise integer not null default 0,
  taxable_total_paise integer not null default 0,
  cgst_paise integer not null default 0,
  sgst_paise integer not null default 0,
  igst_paise integer not null default 0,
  round_off_paise integer not null default 0,
  grand_total_paise integer not null default 0,
  paid_paise integer not null default 0,
  due_paise integer not null default 0,
  payment_status text not null default 'paid',
  status text not null default 'active',
  cancel_reason text default '',
  terms_snapshot text default '',
  notes text default '',
  template_id text references public.templates(id),
  template_version integer not null default 1,
  template_snapshot_json text default '{}',
  created_by text,
  created_at text not null,
  updated_at text not null,
  deleted_at text,
  device_id text not null
);

create table if not exists public.invoice_items (
  id text primary key,
  invoice_id text not null references public.invoices(id),
  product_id text references public.products(id),
  variant_id text,
  product_name_snapshot text not null,
  hsn_snapshot text default '',
  unit_snapshot text default 'PCS',
  barcode_snapshot text default '',
  qty_milli integer not null check (qty_milli > 0),
  mrp_paise integer not null default 0,
  cost_price_paise integer not null default 0,
  unit_price_paise integer not null check (unit_price_paise >= 0),
  discount_type text not null default 'amount',
  discount_value integer not null default 0,
  discount_paise integer not null default 0,
  taxable_paise integer not null default 0,
  gst_rate_bps integer not null default 0,
  cgst_paise integer not null default 0,
  sgst_paise integer not null default 0,
  igst_paise integer not null default 0,
  line_total_paise integer not null default 0,
  created_at text not null,
  updated_at text not null,
  deleted_at text,
  device_id text not null
);

create table if not exists public.payments (
  id text primary key,
  shop_id text not null references public.shops(id),
  invoice_id text references public.invoices(id),
  customer_id text references public.customers(id),
  payment_date text not null,
  method text not null,
  amount_paise integer not null check (amount_paise > 0),
  reference_no text default '',
  notes text default '',
  created_by text,
  created_at text not null,
  updated_at text not null,
  deleted_at text,
  device_id text not null
);

create table if not exists public.purchases (
  id text primary key,
  shop_id text not null references public.shops(id),
  purchase_number text not null unique,
  purchase_date text not null,
  supplier_id text references public.suppliers(id),
  supplier_name_snapshot text not null default '',
  supplier_invoice_no text default '',
  total_paise integer not null default 0,
  paid_paise integer not null default 0,
  due_paise integer not null default 0,
  notes text default '',
  created_by text,
  created_at text not null,
  updated_at text not null,
  deleted_at text,
  device_id text not null
);

create table if not exists public.purchase_items (
  id text primary key,
  purchase_id text not null references public.purchases(id),
  product_id text not null references public.products(id),
  variant_id text,
  hsn_code text default '',
  qty_milli integer not null check (qty_milli > 0),
  cost_price_paise integer not null check (cost_price_paise >= 0),
  selling_price_paise integer not null default 0,
  margin_bps integer not null default 0,
  gst_rate_bps integer not null default 0,
  line_total_paise integer not null default 0,
  created_at text not null,
  updated_at text not null,
  deleted_at text,
  device_id text not null
);

create table if not exists public.stock_movements (
  id text primary key,
  shop_id text not null references public.shops(id),
  product_id text not null references public.products(id),
  variant_id text,
  movement_type text not null,
  qty_delta_milli integer not null,
  unit_cost_paise integer not null default 0,
  ref_type text default '',
  ref_id text default '',
  note text default '',
  created_by text,
  created_at text not null,
  updated_at text not null,
  deleted_at text,
  device_id text not null
);

create table if not exists public.credit_notes (
  id text primary key,
  shop_id text not null references public.shops(id),
  note_number text not null unique check (length(note_number) <= 16),
  note_date text not null,
  invoice_id text not null references public.invoices(id),
  customer_id text references public.customers(id),
  reason text not null,
  taxable_paise integer not null default 0,
  cgst_paise integer not null default 0,
  sgst_paise integer not null default 0,
  igst_paise integer not null default 0,
  total_paise integer not null default 0,
  items_json text not null default '[]',
  refund_method text not null default 'adjust_due',
  created_by text,
  created_at text not null,
  updated_at text not null,
  deleted_at text,
  device_id text not null
);

create table if not exists public.debit_notes (
  id text primary key,
  shop_id text not null references public.shops(id),
  note_number text not null unique check (length(note_number) <= 16),
  note_date text not null,
  supplier_id text references public.suppliers(id),
  invoice_id text references public.invoices(id),
  party_name text not null default '',
  reason text not null,
  taxable_paise integer not null default 0,
  gst_paise integer not null default 0,
  total_paise integer not null default 0,
  created_by text,
  created_at text not null,
  updated_at text not null,
  deleted_at text,
  device_id text not null
);

create table if not exists public.settings (
  id text primary key,
  shop_id text not null references public.shops(id),
  key text not null unique,
  value text not null,
  created_at text not null,
  updated_at text not null,
  deleted_at text,
  device_id text not null
);

create table if not exists public.expenses (
  id text primary key,
  shop_id text not null references public.shops(id),
  expense_date text not null,
  category text not null default 'General',
  description text default '',
  paid_to text default '',
  paid_by text default '',
  payment_ref_no text default '',
  amount_paise integer not null check (amount_paise > 0),
  payment_method text not null default 'cash',
  created_by text,
  created_at text not null,
  updated_at text not null,
  deleted_at text,
  device_id text not null
);

create table if not exists public.supplier_payments (
  id text primary key,
  shop_id text not null references public.shops(id),
  supplier_id text not null references public.suppliers(id),
  purchase_id text references public.purchases(id),
  payment_date text not null,
  method text not null,
  amount_paise integer not null check (amount_paise > 0),
  reference_no text default '',
  notes text default '',
  created_by text,
  created_at text not null,
  updated_at text not null,
  deleted_at text,
  device_id text not null
);

create table if not exists public.document_sequences (
  id text primary key,
  shop_id text not null references public.shops(id),
  doc_key text not null,
  label text not null,
  prefix text not null default 'DOC',
  next_seq integer not null default 1 check (next_seq >= 1),
  format_pattern text not null default 'PREFIX-FY-SEQ',
  min_digits integer not null default 5,
  reset_monthly integer not null default 0,
  last_reset_ym text default '',
  created_at text not null,
  updated_at text not null,
  deleted_at text,
  device_id text not null,
  unique (shop_id, doc_key)
);

-- ---------------- Monotonic per-shop sync cursor ----------------

-- No FK to shops(id) because the BEFORE INSERT trigger on `shops` increments this counter
-- before the new shop row is visible in `public.shops`.
create table if not exists public.shop_sync_counters (
  shop_id text primary key,
  last_seq bigint not null default 0
);

do $$
declare
  t text;
begin
  foreach t in array array[
    'shops', 'product_groups', 'suppliers', 'products', 'customers', 'templates',
    'invoices', 'invoice_items', 'payments', 'purchases', 'purchase_items',
    'stock_movements', 'credit_notes', 'debit_notes', 'supplier_payments',
    'expenses', 'settings', 'document_sequences'
  ] loop
    execute format('alter table public.%I add column if not exists server_seq bigint not null default 0', t);
    execute format('create index if not exists idx_%s_server_seq on public.%I(server_seq)', t, t);
    execute format('alter table public.%I enable row level security', t);
  end loop;
end $$;

alter table public.shop_members enable row level security;
alter table public.shop_owners enable row level security;
alter table public.shop_sync_counters enable row level security;

create or replace function public.stamp_server_seq()
returns trigger
language plpgsql
as $$
declare
  v_shop_id text;
  v_next_seq bigint;
begin
  if tg_table_name = 'shops' then
    v_shop_id := new.id;
  elsif tg_table_name = 'invoice_items' then
    select i.shop_id into v_shop_id from public.invoices i where i.id = new.invoice_id;
  elsif tg_table_name = 'purchase_items' then
    select p.shop_id into v_shop_id from public.purchases p where p.id = new.purchase_id;
  else
    v_shop_id := new.shop_id;
  end if;

  if v_shop_id is null or v_shop_id = '' then
    return new;
  end if;

  insert into public.shop_sync_counters (shop_id, last_seq)
  values (v_shop_id, 1)
  on conflict (shop_id) do update
    set last_seq = public.shop_sync_counters.last_seq + 1
  returning last_seq into v_next_seq;

  new.server_seq := v_next_seq;
  return new;
end;
$$;

do $$
declare
  t text;
begin
  foreach t in array array[
    'shops', 'product_groups', 'suppliers', 'products', 'customers', 'templates',
    'invoices', 'invoice_items', 'payments', 'purchases', 'purchase_items',
    'stock_movements', 'credit_notes', 'debit_notes', 'supplier_payments',
    'expenses', 'settings', 'document_sequences'
  ] loop
    execute format('drop trigger if exists trg_%s_server_seq on public.%I', t, t);
    execute format(
      'create trigger trg_%s_server_seq before insert or update on public.%I for each row execute function public.stamp_server_seq()',
      t, t
    );
  end loop;
end $$;

-- ---------------- Atomic Single-Sale RPC (FIXED column names) ----------------

create or replace function public.push_invoice_bundle(
  p_invoice jsonb,
  p_items jsonb default '[]'::jsonb,
  p_payments jsonb default '[]'::jsonb,
  p_movements jsonb default '[]'::jsonb
)
returns void
language plpgsql
as $$
begin
  insert into public.invoices (
    id, shop_id, invoice_number, invoice_seq, financial_year, doc_type, supply_type,
    place_of_supply, invoice_date, customer_id, customer_name_snapshot,
    customer_phone_snapshot, customer_gstin_snapshot, subtotal_paise,
    item_discount_paise, bill_discount_type, bill_discount_value, bill_discount_paise,
    taxable_total_paise, cgst_paise, sgst_paise, igst_paise, round_off_paise,
    grand_total_paise, paid_paise, due_paise, payment_status, status,
    cancel_reason, terms_snapshot, notes, template_id, template_version,
    template_snapshot_json, created_by, created_at, updated_at, deleted_at, device_id
  )
  select
    id, shop_id, invoice_number, invoice_seq, financial_year, doc_type, supply_type,
    place_of_supply, invoice_date, customer_id, customer_name_snapshot,
    customer_phone_snapshot, customer_gstin_snapshot, subtotal_paise,
    item_discount_paise, bill_discount_type, bill_discount_value, bill_discount_paise,
    taxable_total_paise, cgst_paise, sgst_paise, igst_paise, round_off_paise,
    grand_total_paise, paid_paise, due_paise, payment_status, status,
    cancel_reason, terms_snapshot, notes, template_id, template_version,
    template_snapshot_json, created_by, created_at, updated_at, deleted_at, device_id
  from jsonb_populate_record(null::public.invoices, p_invoice)
  on conflict (id) do nothing;

  insert into public.invoice_items (
    id, invoice_id, product_id, variant_id, product_name_snapshot, hsn_snapshot,
    unit_snapshot, barcode_snapshot, qty_milli, mrp_paise, cost_price_paise,
    unit_price_paise, discount_type, discount_value, discount_paise,
    taxable_paise, gst_rate_bps, cgst_paise, sgst_paise, igst_paise,
    line_total_paise, created_at, updated_at, deleted_at, device_id
  )
  select
    id, invoice_id, product_id, variant_id, product_name_snapshot, hsn_snapshot,
    unit_snapshot, barcode_snapshot, qty_milli, mrp_paise, cost_price_paise,
    unit_price_paise, discount_type, discount_value, discount_paise,
    taxable_paise, gst_rate_bps, cgst_paise, sgst_paise, igst_paise,
    line_total_paise, created_at, updated_at, deleted_at, device_id
  from jsonb_populate_recordset(null::public.invoice_items, coalesce(p_items, '[]'::jsonb))
  on conflict (id) do nothing;

  insert into public.payments (
    id, shop_id, invoice_id, customer_id, payment_date, method,
    amount_paise, reference_no, notes, created_by, created_at, updated_at, deleted_at, device_id
  )
  select
    id, shop_id, invoice_id, customer_id, payment_date, method,
    amount_paise, reference_no, notes, created_by, created_at, updated_at, deleted_at, device_id
  from jsonb_populate_recordset(null::public.payments, coalesce(p_payments, '[]'::jsonb))
  on conflict (id) do nothing;

  insert into public.stock_movements (
    id, shop_id, product_id, variant_id, movement_type, qty_delta_milli,
    unit_cost_paise, ref_type, ref_id, note, created_by, created_at,
    updated_at, deleted_at, device_id
  )
  select
    id, shop_id, product_id, variant_id, movement_type, qty_delta_milli,
    unit_cost_paise, ref_type, ref_id, note, created_by, created_at,
    updated_at, deleted_at, device_id
  from jsonb_populate_recordset(null::public.stock_movements, coalesce(p_movements, '[]'::jsonb))
  on conflict (id) do nothing;
end;
$$;

-- ---------------- Commercial Licensing Tables & Atomic RPCs ----------------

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

create table if not exists public.license_transfers (
  id uuid primary key default gen_random_uuid(),
  license_id uuid not null references public.licenses(id) on delete cascade,
  old_device_id text not null,
  new_device_id text not null,
  transferred_at timestamptz not null default now()
);

create table if not exists public.device_series (
  id uuid primary key default gen_random_uuid(),
  license_id uuid not null references public.licenses(id) on delete cascade,
  device_id text not null,
  series_code text not null,
  created_at timestamptz not null default now(),
  unique (license_id, series_code),
  unique (license_id, device_id)
);

create table if not exists public.license_rate_limits (
  bucket_key text primary key,
  attempts integer not null default 0,
  window_started_at timestamptz not null default now()
);

create index if not exists idx_licenses_owner_email on public.licenses(lower(owner_email));
create index if not exists idx_license_transfers_window on public.license_transfers(license_id, transferred_at desc);

alter table public.licenses enable row level security;
alter table public.license_devices enable row level security;
alter table public.license_transfers enable row level security;
alter table public.device_series enable row level security;
alter table public.license_rate_limits enable row level security;

create or replace function public.consume_license_rate_limit(
  p_bucket text,
  p_max_attempts integer,
  p_window_seconds integer
)
returns integer
language plpgsql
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
    v_retry := greatest(1, ceil(extract(epoch from ((v_row.window_started_at + v_window) - v_now)))::integer);
    return v_retry;
  end if;
  return 0;
end;
$$;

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
as $$
declare
  v_recent integer;
  v_deleted integer;
begin
  perform 1 from public.licenses where id = p_license_id for update;

  select count(*) into v_recent
  from public.license_transfers
  where license_id = p_license_id
    and transferred_at >= now() - interval '30 days';

  if v_recent >= p_max_transfers then
    raise exception 'TRANSFER_LIMIT' using errcode = 'P0001';
  end if;

  delete from public.license_devices
  where license_id = p_license_id and device_id = p_old_device_id;
  get diagnostics v_deleted = row_count;

  if v_deleted = 0 then
    raise exception 'OLD_DEVICE_NOT_FOUND' using errcode = 'P0002';
  end if;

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

-- Server-side trial ledger: prevents clock rollback and OS/DB wipes from
-- resetting the 7-day trial on devices with a stable machine/hardware ID.
create table if not exists public.device_trials (
  device_id text primary key,
  platform text not null default '',
  first_seen_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now()
);

