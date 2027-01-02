-- ShopBill — Optional Supabase Free Tier PostgreSQL Sync Schema + RLS
-- Paste and run this once in your Supabase Dashboard -> SQL Editor.
--
-- Security design:
--   * Mirrors ShopBill's 18 syncable business tables (matches SQLite column names verbatim).
--   * Does NOT store local `users` (PBKDF2 hashes), `audit_log`, or device `sqlite3mc` keys.
--   * Row-Level Security (RLS) isolates every shop by `shop_id` via `shop_members`.
--   * First device claims a `shop_id`; a second device signed into the SAME Supabase Auth
--     email/password automatically receives that `shop_id`. Another user cannot join it.

create table if not exists public.shop_members (
  user_id uuid not null references auth.users(id) on delete cascade,
  shop_id text not null,
  role text not null default 'owner' check (role in ('owner', 'admin', 'cashier')),
  revoked_at timestamptz,
  created_at timestamptz not null default now(),
  primary key (user_id, shop_id)
);

alter table public.shop_members
  add column if not exists role text not null default 'owner'
  check (role in ('owner', 'admin', 'cashier'));
alter table public.shop_members
  add column if not exists revoked_at timestamptz;

create table if not exists public.shop_owners (
  shop_id text primary key,
  owner_user_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

alter table public.shop_owners enable row level security;
revoke all on public.shop_owners from anon, authenticated;

-- Backfill existing shops so the earliest member keeps ownership before claims run.
insert into public.shop_owners (shop_id, owner_user_id, created_at)
select distinct on (sm.shop_id) sm.shop_id, sm.user_id, sm.created_at
from public.shop_members sm
order by sm.shop_id, sm.created_at asc
on conflict (shop_id) do nothing;

alter table public.shop_members enable row level security;

create or replace function public.is_shop_member(target_shop_id text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.shop_members sm
    where sm.user_id = auth.uid()
      and sm.shop_id = target_shop_id
      and sm.revoked_at is null
  );
$$;

revoke execute on function public.is_shop_member(text) from public, anon;
grant execute on function public.is_shop_member(text) to authenticated;

create or replace function public.is_shop_admin(target_shop_id text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.shop_members sm
    where sm.user_id = auth.uid()
      and sm.shop_id = target_shop_id
      and sm.role in ('owner', 'admin')
      and sm.revoked_at is null
  );
$$;

revoke execute on function public.is_shop_admin(text) from public, anon;
grant execute on function public.is_shop_admin(text) to authenticated;

create or replace function public.revoke_shop_member(
  target_shop_id text,
  target_user_id uuid
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_owner uuid;
begin
  if not public.is_shop_admin(target_shop_id) then
    raise exception 'Admin permission required' using errcode = '42501';
  end if;

  select owner_user_id into v_owner
  from public.shop_owners
  where shop_id = target_shop_id;

  if v_owner = target_user_id then
    raise exception 'Cannot revoke the shop owner' using errcode = '42501';
  end if;

  update public.shop_members
  set revoked_at = now()
  where shop_id = target_shop_id
    and user_id = target_user_id
    and revoked_at is null;
end;
$$;

revoke execute on function public.revoke_shop_member(text, uuid) from public, anon;
grant execute on function public.revoke_shop_member(text, uuid) to authenticated;

create or replace function public.claim_shop(target_shop_id text)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_owner uuid;
begin
  if v_uid is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if target_shop_id is null or btrim(target_shop_id) = '' then
    raise exception 'shop_id is required' using errcode = '22023';
  end if;

  insert into public.shop_owners (shop_id, owner_user_id)
  values (target_shop_id, v_uid)
  on conflict (shop_id) do nothing;

  select owner_user_id into v_owner
  from public.shop_owners
  where shop_id = target_shop_id;

  if v_owner <> v_uid then
    raise exception 'Shop is already claimed by another account' using errcode = '42501';
  end if;

  insert into public.shop_members (user_id, shop_id, role, revoked_at)
  values (v_uid, target_shop_id, 'owner', null)
  on conflict (user_id, shop_id) do nothing;

  return target_shop_id;
end;
$$;

revoke execute on function public.claim_shop(text) from public, anon;
grant execute on function public.claim_shop(text) to authenticated;

drop policy if exists "shop_members_select_own" on public.shop_members;
create policy "shop_members_select_own"
  on public.shop_members for select
  using (user_id = auth.uid());

drop policy if exists "shop_members_claim_unclaimed" on public.shop_members;
revoke insert, update, delete on public.shop_members from anon, authenticated;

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

-- ---------------- Row-Level Security (strict shop isolation) ----------------

alter table public.shops enable row level security;
drop policy if exists "shops_rw" on public.shops;
create policy "shops_rw" on public.shops
  for all
  using (public.is_shop_member(id))
  with check (public.is_shop_member(id));

-- Owner/admin-only management tables (cashiers cannot read reports/expenses/suppliers/settings).
do $$
declare
  t text;
begin
  foreach t in array array[
    'suppliers', 'purchases', 'credit_notes', 'debit_notes',
    'settings', 'expenses', 'supplier_payments', 'document_sequences'
  ] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists "%s_rw" on public.%I', t, t);
    execute format(
      'create policy "%s_rw" on public.%I for all using (public.is_shop_admin(shop_id)) with check (public.is_shop_admin(shop_id))',
      t, t
    );
  end loop;
end $$;

-- Shared read for active staff (catalog & customers); writes restricted to admin except new sales.
do $$
declare
  t text;
begin
  foreach t in array array['product_groups', 'products', 'templates'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists "%s_rw" on public.%I', t, t);
    execute format('drop policy if exists "%s_select" on public.%I', t, t);
    execute format('drop policy if exists "%s_admin_write" on public.%I', t, t);
    execute format(
      'create policy "%s_select" on public.%I for select using (public.is_shop_member(shop_id))',
      t, t
    );
    execute format(
      'create policy "%s_admin_write" on public.%I for insert with check (public.is_shop_admin(shop_id))',
      t, t
    );
    execute format(
      'create policy "%s_admin_update" on public.%I for update using (public.is_shop_admin(shop_id)) with check (public.is_shop_admin(shop_id))',
      t, t
    );
    execute format(
      'create policy "%s_admin_delete" on public.%I for delete using (public.is_shop_admin(shop_id))',
      t, t
    );
  end loop;
end $$;

alter table public.customers enable row level security;
drop policy if exists "customers_rw" on public.customers;
drop policy if exists "customers_select" on public.customers;
drop policy if exists "customers_insert" on public.customers;
drop policy if exists "customers_admin_update" on public.customers;
drop policy if exists "customers_admin_delete" on public.customers;
create policy "customers_select" on public.customers
  for select using (public.is_shop_member(shop_id));
create policy "customers_insert" on public.customers
  for insert with check (public.is_shop_member(shop_id));
create policy "customers_admin_update" on public.customers
  for update using (public.is_shop_admin(shop_id)) with check (public.is_shop_admin(shop_id));
create policy "customers_admin_delete" on public.customers
  for delete using (public.is_shop_admin(shop_id));

-- Active cashiers may read & insert invoices/payments, but only admins may update/cancel/delete.
do $$
declare
  t text;
begin
  foreach t in array array['invoices', 'payments'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists "%s_rw" on public.%I', t, t);
    execute format('drop policy if exists "%s_select" on public.%I', t, t);
    execute format('drop policy if exists "%s_insert" on public.%I', t, t);
    execute format('drop policy if exists "%s_admin_update" on public.%I', t, t);
    execute format(
      'create policy "%s_select" on public.%I for select using (public.is_shop_member(shop_id))',
      t, t
    );
    execute format(
      'create policy "%s_insert" on public.%I for insert with check (public.is_shop_member(shop_id))',
      t, t
    );
    execute format(
      'create policy "%s_admin_update" on public.%I for update using (public.is_shop_admin(shop_id)) with check (public.is_shop_admin(shop_id))',
      t, t
    );
  end loop;
end $$;

-- Append-only ledger: block UPDATE and DELETE on stock_movements at both privilege and RLS layers.
alter table public.stock_movements enable row level security;
drop policy if exists "stock_movements_rw" on public.stock_movements;
drop policy if exists "stock_movements_select" on public.stock_movements;
drop policy if exists "stock_movements_insert" on public.stock_movements;
create policy "stock_movements_select" on public.stock_movements
  for select using (public.is_shop_member(shop_id));
create policy "stock_movements_insert" on public.stock_movements
  for insert with check (public.is_shop_member(shop_id));
revoke update, delete on public.stock_movements from authenticated, anon;

alter table public.invoice_items enable row level security;
drop policy if exists "invoice_items_rw" on public.invoice_items;
drop policy if exists "invoice_items_select" on public.invoice_items;
drop policy if exists "invoice_items_insert" on public.invoice_items;
drop policy if exists "invoice_items_admin_update" on public.invoice_items;
drop policy if exists "invoice_items_admin_delete" on public.invoice_items;
create policy "invoice_items_select" on public.invoice_items
  for select using (exists (
    select 1 from public.invoices i
    where i.id = invoice_items.invoice_id and public.is_shop_member(i.shop_id)
  ));
create policy "invoice_items_insert" on public.invoice_items
  for insert with check (exists (
    select 1 from public.invoices i
    where i.id = invoice_items.invoice_id and public.is_shop_member(i.shop_id)
  ));
create policy "invoice_items_admin_update" on public.invoice_items
  for update using (exists (
    select 1 from public.invoices i
    where i.id = invoice_items.invoice_id and public.is_shop_admin(i.shop_id)
  ))
  with check (exists (
    select 1 from public.invoices i
    where i.id = invoice_items.invoice_id and public.is_shop_admin(i.shop_id)
  ));
create policy "invoice_items_admin_delete" on public.invoice_items
  for delete using (exists (
    select 1 from public.invoices i
    where i.id = invoice_items.invoice_id and public.is_shop_admin(i.shop_id)
  ));

alter table public.purchase_items enable row level security;
drop policy if exists "purchase_items_rw" on public.purchase_items;
drop policy if exists "purchase_items_select" on public.purchase_items;
drop policy if exists "purchase_items_insert" on public.purchase_items;
drop policy if exists "purchase_items_admin_update" on public.purchase_items;
drop policy if exists "purchase_items_admin_delete" on public.purchase_items;
create policy "purchase_items_select" on public.purchase_items
  for select using (exists (
    select 1 from public.purchases p
    where p.id = purchase_items.purchase_id and public.is_shop_member(p.shop_id)
  ));
create policy "purchase_items_insert" on public.purchase_items
  for insert with check (exists (
    select 1 from public.purchases p
    where p.id = purchase_items.purchase_id and public.is_shop_member(p.shop_id)
  ));
create policy "purchase_items_admin_update" on public.purchase_items
  for update using (exists (
    select 1 from public.purchases p
    where p.id = purchase_items.purchase_id and public.is_shop_admin(p.shop_id)
  ))
  with check (exists (
    select 1 from public.purchases p
    where p.id = purchase_items.purchase_id and public.is_shop_admin(p.shop_id)
  ));
create policy "purchase_items_admin_delete" on public.purchase_items
  for delete using (exists (
    select 1 from public.purchases p
    where p.id = purchase_items.purchase_id and public.is_shop_admin(p.shop_id)
  ));

-- Atomic single-sale push RPC: saves invoice + items + payments + stock_movements
-- in one Postgres transaction. Any constraint failure (e.g. duplicate invoice_number -> 409)
-- rolls back the entire bundle cleanly.
create or replace function public.push_invoice_bundle(
  p_invoice jsonb,
  p_items jsonb default '[]'::jsonb,
  p_payments jsonb default '[]'::jsonb,
  p_movements jsonb default '[]'::jsonb
)
returns void
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_shop_id text := p_invoice->>'shop_id';
begin
  if not public.is_shop_member(v_shop_id) then
    raise exception 'Not a member of shop %', v_shop_id using errcode = '42501';
  end if;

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
    id, invoice_id, product_id, variant_id, item_name_snapshot, hsn_snapshot,
    unit_snapshot, qty_milli, rate_paise, discount_type, discount_value,
    discount_paise, gst_rate_bps, tax_inclusive, taxable_paise, cgst_paise,
    sgst_paise, igst_paise, line_total_paise, created_at, updated_at, deleted_at, device_id
  )
  select
    id, invoice_id, product_id, variant_id, item_name_snapshot, hsn_snapshot,
    unit_snapshot, qty_milli, rate_paise, discount_type, discount_value,
    discount_paise, gst_rate_bps, tax_inclusive, taxable_paise, cgst_paise,
    sgst_paise, igst_paise, line_total_paise, created_at, updated_at, deleted_at, device_id
  from jsonb_populate_recordset(null::public.invoice_items, coalesce(p_items, '[]'::jsonb))
  on conflict (id) do nothing;

  insert into public.payments (
    id, shop_id, invoice_id, customer_id, amount_paise, payment_method,
    payment_date, reference_no, notes, created_by, created_at, updated_at, deleted_at, device_id
  )
  select
    id, shop_id, invoice_id, customer_id, amount_paise, payment_method,
    payment_date, reference_no, notes, created_by, created_at, updated_at, deleted_at, device_id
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

revoke execute on function public.push_invoice_bundle(jsonb, jsonb, jsonb, jsonb) from public, anon;
grant execute on function public.push_invoice_bundle(jsonb, jsonb, jsonb, jsonb) to authenticated;

-- Per-shop monotonic sync cursor: serializes writes per shop in commit order
-- so offline bills uploaded later never get skipped by another device's pull cursor.
create table if not exists public.shop_sync_counters (
  shop_id text primary key references public.shops(id) on delete cascade,
  last_seq bigint not null default 0
);

alter table public.shop_sync_counters enable row level security;
revoke all on public.shop_sync_counters from anon, authenticated;

do $$
declare
  t text;
begin
  foreach t in array array[
    'shops', 'product_groups', 'suppliers', 'products', 'customers', 'templates',
    'invoices', 'invoice_items', 'payments', 'purchases', 'purchase_items',
    'stock_movements', 'credit_notes', 'debit_notes', 'supplier_payments',
    'expenses', 'settings'
  ] loop
    execute format('alter table public.%I add column if not exists server_seq bigint not null default 0', t);
    execute format('create index if not exists idx_%s_server_seq on public.%I(server_seq)', t, t);
  end loop;
end $$;

create or replace function public.stamp_server_seq()
returns trigger
language plpgsql
security definer
set search_path = public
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

revoke execute on function public.stamp_server_seq() from public, anon, authenticated;

do $$
declare
  t text;
begin
  foreach t in array array[
    'shops', 'product_groups', 'suppliers', 'products', 'customers', 'templates',
    'invoices', 'invoice_items', 'payments', 'purchases', 'purchase_items',
    'stock_movements', 'credit_notes', 'debit_notes', 'supplier_payments',
    'expenses', 'settings'
  ] loop
    execute format('drop trigger if exists trg_%s_server_seq on public.%I', t, t);
    execute format(
      'create trigger trg_%s_server_seq before insert or update on public.%I for each row execute function public.stamp_server_seq()',
      t, t
    );
  end loop;
end $$;

-- Repair / backfill existing server rows where server_seq = 0.
do $$
declare
  t text;
begin
  foreach t in array array[
    'shops', 'product_groups', 'suppliers', 'products', 'customers', 'templates',
    'invoices', 'invoice_items', 'payments', 'purchases', 'purchase_items',
    'stock_movements', 'credit_notes', 'debit_notes', 'supplier_payments',
    'expenses', 'settings'
  ] loop
    execute format('update public.%I set server_seq = 0 where server_seq = 0', t);
  end loop;
end $$;
