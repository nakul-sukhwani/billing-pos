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
  created_at timestamptz not null default now(),
  primary key (user_id, shop_id)
);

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
  );
$$;

drop policy if exists "shop_members_select_own" on public.shop_members;
create policy "shop_members_select_own"
  on public.shop_members for select
  using (user_id = auth.uid());

drop policy if exists "shop_members_claim_unclaimed" on public.shop_members;
create policy "shop_members_claim_unclaimed"
  on public.shop_members for insert
  with check (
    user_id = auth.uid()
    and not exists (
      select 1 from public.shop_members sm where sm.shop_id = shop_members.shop_id
    )
  );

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

do $$
declare
  t text;
begin
  foreach t in array array[
    'product_groups', 'suppliers', 'products', 'customers', 'templates',
    'invoices', 'payments', 'purchases', 'stock_movements',
    'credit_notes', 'debit_notes', 'settings', 'expenses',
    'supplier_payments', 'document_sequences'
  ] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists "%s_rw" on public.%I', t, t);
    execute format(
      'create policy "%s_rw" on public.%I for all using (public.is_shop_member(shop_id)) with check (public.is_shop_member(shop_id))',
      t, t
    );
  end loop;
end $$;

alter table public.invoice_items enable row level security;
drop policy if exists "invoice_items_rw" on public.invoice_items;
create policy "invoice_items_rw" on public.invoice_items
  for all
  using (exists (
    select 1 from public.invoices i
    where i.id = invoice_items.invoice_id and public.is_shop_member(i.shop_id)
  ))
  with check (exists (
    select 1 from public.invoices i
    where i.id = invoice_items.invoice_id and public.is_shop_member(i.shop_id)
  ));

alter table public.purchase_items enable row level security;
drop policy if exists "purchase_items_rw" on public.purchase_items;
create policy "purchase_items_rw" on public.purchase_items
  for all
  using (exists (
    select 1 from public.purchases p
    where p.id = purchase_items.purchase_id and public.is_shop_member(p.shop_id)
  ))
  with check (exists (
    select 1 from public.purchases p
    where p.id = purchase_items.purchase_id and public.is_shop_member(p.shop_id)
  ));
