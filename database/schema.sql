-- ShopBill SQLite Schema (17 sync-ready tables from billing_software_plan PDF §7.2)
-- Invariants:
--   * All primary keys are UUID strings (never auto-increment integers).
--   * Every table has: id, created_at, updated_at, deleted_at (soft delete), device_id.
--   * All monetary amounts are stored as INTEGER in paise (₹1.00 = 100 paise).
--   * Stock quantities are integers (or milli-units via qty_milli where fractional units are needed; default qty * 1000).
--   * Invoices are NEVER deleted or mutated in totals; use status='cancelled' and credit_notes.

PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS shops (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  owner_name TEXT DEFAULT '',
  phone TEXT DEFAULT '',
  email TEXT DEFAULT '',
  address TEXT DEFAULT '',
  state_code TEXT NOT NULL DEFAULT '09',
  state_name TEXT NOT NULL DEFAULT 'Uttar Pradesh',
  gstin TEXT DEFAULT '',
  doc_mode TEXT NOT NULL DEFAULT 'tax_invoice' CHECK (doc_mode IN ('tax_invoice', 'bill_of_supply')),
  upi_id TEXT DEFAULT '',
  bank_details TEXT DEFAULT '',
  terms_text TEXT DEFAULT 'Goods once sold will not be returned without original bill.',
  footer_note TEXT DEFAULT 'Thank you for shopping with us!',
  logo_path TEXT DEFAULT '',
  signature_path TEXT DEFAULT '',
  invoice_prefix TEXT NOT NULL DEFAULT 'PC',
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  device_id TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS users (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL REFERENCES shops(id),
  username TEXT NOT NULL UNIQUE,
  full_name TEXT NOT NULL,
  role TEXT NOT NULL CHECK (role IN ('admin', 'cashier')),
  password_hash TEXT NOT NULL,
  password_salt TEXT NOT NULL,
  failed_attempts INTEGER NOT NULL DEFAULT 0,
  locked_until TEXT,
  is_active INTEGER NOT NULL DEFAULT 1,
  last_login_at TEXT,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  device_id TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS product_groups (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL REFERENCES shops(id),
  group_name TEXT NOT NULL,
  hsn_code TEXT NOT NULL,
  default_gst_rate_bps INTEGER NOT NULL DEFAULT 0 CHECK (default_gst_rate_bps IN (0, 500, 1200, 1800, 2800)),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  device_id TEXT NOT NULL,
  UNIQUE(shop_id, hsn_code)
);
CREATE INDEX IF NOT EXISTS idx_product_groups_hsn ON product_groups(hsn_code);

CREATE TABLE IF NOT EXISTS products (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL REFERENCES shops(id),
  group_id TEXT REFERENCES product_groups(id),
  name TEXT NOT NULL,
  name_hi TEXT DEFAULT '',
  print_name TEXT DEFAULT '',
  brand TEXT DEFAULT '',
  barcode TEXT UNIQUE,
  sku TEXT DEFAULT '',
  category TEXT NOT NULL DEFAULT 'General',
  unit TEXT NOT NULL DEFAULT 'PCS',
  size TEXT DEFAULT '',
  hsn_code TEXT DEFAULT '',
  gst_rate_bps INTEGER NOT NULL DEFAULT 0 CHECK (gst_rate_bps IN (0, 500, 1200, 1800, 2800)),
  mrp_paise INTEGER NOT NULL DEFAULT 0 CHECK (mrp_paise >= 0),
  cost_price_paise INTEGER NOT NULL DEFAULT 0 CHECK (cost_price_paise >= 0),
  selling_price_paise INTEGER NOT NULL DEFAULT 0 CHECK (selling_price_paise >= 0),
  margin_bps INTEGER NOT NULL DEFAULT 0,
  supplier_id TEXT REFERENCES suppliers(id),
  tax_inclusive INTEGER NOT NULL DEFAULT 1,
  low_stock_threshold INTEGER NOT NULL DEFAULT 5,
  image_path TEXT DEFAULT '',
  is_active INTEGER NOT NULL DEFAULT 1,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  device_id TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_products_barcode ON products(barcode);
CREATE INDEX IF NOT EXISTS idx_products_name ON products(name);
CREATE INDEX IF NOT EXISTS idx_products_group ON products(group_id);
CREATE INDEX IF NOT EXISTS idx_products_brand ON products(brand);
CREATE INDEX IF NOT EXISTS idx_products_supplier ON products(supplier_id);

CREATE TABLE IF NOT EXISTS product_variants (
  id TEXT PRIMARY KEY,
  product_id TEXT NOT NULL REFERENCES products(id),
  variant_name TEXT NOT NULL,
  size TEXT DEFAULT '',
  color TEXT DEFAULT '',
  batch_no TEXT DEFAULT '',
  expiry_date TEXT,
  barcode TEXT UNIQUE,
  mrp_paise INTEGER NOT NULL DEFAULT 0,
  cost_price_paise INTEGER NOT NULL DEFAULT 0,
  selling_price_paise INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  device_id TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS customers (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL REFERENCES shops(id),
  name TEXT NOT NULL,
  phone TEXT DEFAULT '',
  address TEXT DEFAULT '',
  state_code TEXT DEFAULT '09',
  gstin TEXT DEFAULT '',
  consent_given INTEGER NOT NULL DEFAULT 0,
  consent_at TEXT,
  notes TEXT DEFAULT '',
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  device_id TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_customers_phone ON customers(phone);

CREATE TABLE IF NOT EXISTS suppliers (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL REFERENCES shops(id),
  name TEXT NOT NULL,
  phone TEXT DEFAULT '',
  address TEXT DEFAULT '',
  city TEXT DEFAULT '',
  pin_code TEXT DEFAULT '',
  country TEXT DEFAULT 'India',
  email TEXT DEFAULT '',
  state_code TEXT DEFAULT '09',
  gstin TEXT DEFAULT '',
  pan_no TEXT DEFAULT '',
  contact_person TEXT DEFAULT '',
  contact_no TEXT DEFAULT '',
  bank_name TEXT DEFAULT '',
  bank_account_no TEXT DEFAULT '',
  ifsc_code TEXT DEFAULT '',
  opening_balance_paise INTEGER NOT NULL DEFAULT 0,
  opening_balance_type TEXT NOT NULL DEFAULT 'credit' CHECK (opening_balance_type IN ('debit', 'credit')),
  notes TEXT DEFAULT '',
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  device_id TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS templates (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL REFERENCES shops(id),
  name TEXT NOT NULL,
  paper_size TEXT NOT NULL CHECK (paper_size IN ('A4', 'A5', '80mm', '58mm')),
  doc_type TEXT NOT NULL DEFAULT 'invoice' CHECK (doc_type IN ('invoice', 'credit_note', 'debit_note', 'quotation')),
  version INTEGER NOT NULL DEFAULT 1,
  is_default INTEGER NOT NULL DEFAULT 0,
  config_json TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  device_id TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS invoices (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL REFERENCES shops(id),
  invoice_number TEXT NOT NULL UNIQUE CHECK (length(invoice_number) <= 16),
  invoice_seq INTEGER NOT NULL,
  financial_year TEXT NOT NULL,
  doc_type TEXT NOT NULL DEFAULT 'tax_invoice' CHECK (doc_type IN ('tax_invoice', 'bill_of_supply')),
  supply_type TEXT NOT NULL DEFAULT 'intra' CHECK (supply_type IN ('intra', 'inter')),
  place_of_supply TEXT NOT NULL DEFAULT '09-Uttar Pradesh',
  invoice_date TEXT NOT NULL,
  customer_id TEXT REFERENCES customers(id),
  customer_name_snapshot TEXT NOT NULL DEFAULT 'Walk-in Customer',
  customer_phone_snapshot TEXT DEFAULT '',
  customer_gstin_snapshot TEXT DEFAULT '',
  subtotal_paise INTEGER NOT NULL DEFAULT 0,
  item_discount_paise INTEGER NOT NULL DEFAULT 0,
  bill_discount_type TEXT NOT NULL DEFAULT 'amount' CHECK (bill_discount_type IN ('percent', 'amount')),
  bill_discount_value INTEGER NOT NULL DEFAULT 0,
  bill_discount_paise INTEGER NOT NULL DEFAULT 0,
  taxable_total_paise INTEGER NOT NULL DEFAULT 0,
  cgst_paise INTEGER NOT NULL DEFAULT 0,
  sgst_paise INTEGER NOT NULL DEFAULT 0,
  igst_paise INTEGER NOT NULL DEFAULT 0,
  round_off_paise INTEGER NOT NULL DEFAULT 0,
  grand_total_paise INTEGER NOT NULL DEFAULT 0,
  paid_paise INTEGER NOT NULL DEFAULT 0,
  due_paise INTEGER NOT NULL DEFAULT 0,
  payment_status TEXT NOT NULL DEFAULT 'paid' CHECK (payment_status IN ('paid', 'partial', 'unpaid')),
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'cancelled', 'returned_partial', 'returned_full')),
  cancel_reason TEXT DEFAULT '',
  terms_snapshot TEXT DEFAULT '',
  notes TEXT DEFAULT '',
  template_id TEXT REFERENCES templates(id),
  template_version INTEGER NOT NULL DEFAULT 1,
  template_snapshot_json TEXT DEFAULT '{}',
  created_by TEXT REFERENCES users(id),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  device_id TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_invoices_date ON invoices(invoice_date);
CREATE INDEX IF NOT EXISTS idx_invoices_customer ON invoices(customer_id);
CREATE INDEX IF NOT EXISTS idx_invoices_status ON invoices(status);

CREATE TABLE IF NOT EXISTS invoice_items (
  id TEXT PRIMARY KEY,
  invoice_id TEXT NOT NULL REFERENCES invoices(id),
  product_id TEXT REFERENCES products(id),
  variant_id TEXT REFERENCES product_variants(id),
  product_name_snapshot TEXT NOT NULL,
  hsn_snapshot TEXT DEFAULT '',
  unit_snapshot TEXT DEFAULT 'PCS',
  barcode_snapshot TEXT DEFAULT '',
  qty_milli INTEGER NOT NULL CHECK (qty_milli > 0),
  mrp_paise INTEGER NOT NULL DEFAULT 0,
  cost_price_paise INTEGER NOT NULL DEFAULT 0,
  unit_price_paise INTEGER NOT NULL CHECK (unit_price_paise >= 0),
  discount_type TEXT NOT NULL DEFAULT 'amount' CHECK (discount_type IN ('percent', 'amount')),
  discount_value INTEGER NOT NULL DEFAULT 0,
  discount_paise INTEGER NOT NULL DEFAULT 0,
  taxable_paise INTEGER NOT NULL DEFAULT 0,
  gst_rate_bps INTEGER NOT NULL DEFAULT 0,
  cgst_paise INTEGER NOT NULL DEFAULT 0,
  sgst_paise INTEGER NOT NULL DEFAULT 0,
  igst_paise INTEGER NOT NULL DEFAULT 0,
  line_total_paise INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  device_id TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_invoice_items_invoice ON invoice_items(invoice_id);

CREATE TABLE IF NOT EXISTS payments (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL REFERENCES shops(id),
  invoice_id TEXT REFERENCES invoices(id),
  customer_id TEXT REFERENCES customers(id),
  payment_date TEXT NOT NULL,
  method TEXT NOT NULL CHECK (method IN ('cash', 'upi', 'cheque', 'bank')),
  amount_paise INTEGER NOT NULL CHECK (amount_paise > 0),
  reference_no TEXT DEFAULT '',
  notes TEXT DEFAULT '',
  created_by TEXT REFERENCES users(id),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  device_id TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_payments_date ON payments(payment_date);
CREATE INDEX IF NOT EXISTS idx_payments_customer ON payments(customer_id);
CREATE INDEX IF NOT EXISTS idx_payments_invoice ON payments(invoice_id);

CREATE TABLE IF NOT EXISTS purchases (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL REFERENCES shops(id),
  purchase_number TEXT NOT NULL UNIQUE,
  purchase_date TEXT NOT NULL,
  supplier_id TEXT REFERENCES suppliers(id),
  supplier_name_snapshot TEXT NOT NULL DEFAULT '',
  supplier_invoice_no TEXT DEFAULT '',
  total_paise INTEGER NOT NULL DEFAULT 0,
  paid_paise INTEGER NOT NULL DEFAULT 0,
  due_paise INTEGER NOT NULL DEFAULT 0,
  notes TEXT DEFAULT '',
  created_by TEXT REFERENCES users(id),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  device_id TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS purchase_items (
  id TEXT PRIMARY KEY,
  purchase_id TEXT NOT NULL REFERENCES purchases(id),
  product_id TEXT NOT NULL REFERENCES products(id),
  variant_id TEXT REFERENCES product_variants(id),
  hsn_code TEXT DEFAULT '',
  qty_milli INTEGER NOT NULL CHECK (qty_milli > 0),
  cost_price_paise INTEGER NOT NULL CHECK (cost_price_paise >= 0),
  selling_price_paise INTEGER NOT NULL DEFAULT 0,
  margin_bps INTEGER NOT NULL DEFAULT 0,
  gst_rate_bps INTEGER NOT NULL DEFAULT 0,
  line_total_paise INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  device_id TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS stock_movements (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL REFERENCES shops(id),
  product_id TEXT NOT NULL REFERENCES products(id),
  variant_id TEXT REFERENCES product_variants(id),
  movement_type TEXT NOT NULL CHECK (movement_type IN ('opening', 'purchase', 'sale', 'sale_cancel', 'sale_return', 'purchase_return', 'adjustment')),
  qty_delta_milli INTEGER NOT NULL,
  unit_cost_paise INTEGER NOT NULL DEFAULT 0,
  ref_type TEXT DEFAULT '',
  ref_id TEXT DEFAULT '',
  note TEXT DEFAULT '',
  created_by TEXT REFERENCES users(id),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  device_id TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_stock_product ON stock_movements(product_id);
CREATE INDEX IF NOT EXISTS idx_stock_created ON stock_movements(created_at);

CREATE TABLE IF NOT EXISTS credit_notes (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL REFERENCES shops(id),
  note_number TEXT NOT NULL UNIQUE CHECK (length(note_number) <= 16),
  note_date TEXT NOT NULL,
  invoice_id TEXT NOT NULL REFERENCES invoices(id),
  customer_id TEXT REFERENCES customers(id),
  reason TEXT NOT NULL,
  taxable_paise INTEGER NOT NULL DEFAULT 0,
  cgst_paise INTEGER NOT NULL DEFAULT 0,
  sgst_paise INTEGER NOT NULL DEFAULT 0,
  igst_paise INTEGER NOT NULL DEFAULT 0,
  total_paise INTEGER NOT NULL DEFAULT 0,
  items_json TEXT NOT NULL DEFAULT '[]',
  refund_method TEXT NOT NULL DEFAULT 'adjust_due' CHECK (refund_method IN ('cash', 'upi', 'cheque', 'adjust_due')),
  created_by TEXT REFERENCES users(id),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  device_id TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS debit_notes (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL REFERENCES shops(id),
  note_number TEXT NOT NULL UNIQUE CHECK (length(note_number) <= 16),
  note_date TEXT NOT NULL,
  supplier_id TEXT REFERENCES suppliers(id),
  invoice_id TEXT REFERENCES invoices(id),
  party_name TEXT NOT NULL DEFAULT '',
  reason TEXT NOT NULL,
  taxable_paise INTEGER NOT NULL DEFAULT 0,
  gst_paise INTEGER NOT NULL DEFAULT 0,
  total_paise INTEGER NOT NULL DEFAULT 0,
  created_by TEXT REFERENCES users(id),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  device_id TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS settings (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL REFERENCES shops(id),
  key TEXT NOT NULL UNIQUE,
  value TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  device_id TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS audit_log (
  id TEXT PRIMARY KEY,
  shop_id TEXT REFERENCES shops(id),
  actor_user_id TEXT,
  actor_role TEXT DEFAULT '',
  action TEXT NOT NULL,
  entity_type TEXT NOT NULL,
  entity_id TEXT DEFAULT '',
  summary TEXT DEFAULT '',
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  device_id TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_audit_created ON audit_log(created_at);

CREATE TABLE IF NOT EXISTS expenses (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL REFERENCES shops(id),
  expense_date TEXT NOT NULL,
  category TEXT NOT NULL DEFAULT 'General',
  description TEXT DEFAULT '',
  paid_to TEXT DEFAULT '',
  paid_by TEXT DEFAULT '',
  payment_ref_no TEXT DEFAULT '',
  amount_paise INTEGER NOT NULL CHECK (amount_paise > 0),
  payment_method TEXT NOT NULL DEFAULT 'cash' CHECK (payment_method IN ('cash', 'upi', 'cheque', 'bank')),
  created_by TEXT REFERENCES users(id),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  device_id TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_expenses_date ON expenses(expense_date);

CREATE TABLE IF NOT EXISTS supplier_payments (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL REFERENCES shops(id),
  supplier_id TEXT NOT NULL REFERENCES suppliers(id),
  purchase_id TEXT REFERENCES purchases(id),
  payment_date TEXT NOT NULL,
  method TEXT NOT NULL CHECK (method IN ('cash', 'upi', 'cheque', 'bank')),
  amount_paise INTEGER NOT NULL CHECK (amount_paise > 0),
  reference_no TEXT DEFAULT '',
  notes TEXT DEFAULT '',
  created_by TEXT REFERENCES users(id),
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  device_id TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_supplier_payments_supplier ON supplier_payments(supplier_id);
CREATE INDEX IF NOT EXISTS idx_supplier_payments_date ON supplier_payments(payment_date);

CREATE TABLE IF NOT EXISTS document_sequences (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL REFERENCES shops(id),
  doc_key TEXT NOT NULL,
  label TEXT NOT NULL,
  prefix TEXT NOT NULL DEFAULT 'DOC',
  next_seq INTEGER NOT NULL DEFAULT 1 CHECK (next_seq >= 1),
  format_pattern TEXT NOT NULL DEFAULT 'PREFIX-FY-SEQ',
  min_digits INTEGER NOT NULL DEFAULT 5,
  reset_monthly INTEGER NOT NULL DEFAULT 0,
  last_reset_ym TEXT DEFAULT '',
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  deleted_at TEXT,
  device_id TEXT NOT NULL,
  UNIQUE(shop_id, doc_key)
);
