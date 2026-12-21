-- Migration 004: Full Supplier profile, product supplier/margin link, Expense voucher fields,
-- sync-ready supplier_payments (Payment Out), and configurable document_sequences.

ALTER TABLE suppliers ADD COLUMN city TEXT DEFAULT '';
ALTER TABLE suppliers ADD COLUMN pin_code TEXT DEFAULT '';
ALTER TABLE suppliers ADD COLUMN country TEXT DEFAULT 'India';
ALTER TABLE suppliers ADD COLUMN email TEXT DEFAULT '';
ALTER TABLE suppliers ADD COLUMN pan_no TEXT DEFAULT '';
ALTER TABLE suppliers ADD COLUMN contact_person TEXT DEFAULT '';
ALTER TABLE suppliers ADD COLUMN contact_no TEXT DEFAULT '';
ALTER TABLE suppliers ADD COLUMN bank_name TEXT DEFAULT '';
ALTER TABLE suppliers ADD COLUMN bank_account_no TEXT DEFAULT '';
ALTER TABLE suppliers ADD COLUMN ifsc_code TEXT DEFAULT '';
ALTER TABLE suppliers ADD COLUMN opening_balance_paise INTEGER NOT NULL DEFAULT 0;
ALTER TABLE suppliers ADD COLUMN opening_balance_type TEXT NOT NULL DEFAULT 'credit' CHECK (opening_balance_type IN ('debit', 'credit'));
ALTER TABLE suppliers ADD COLUMN notes TEXT DEFAULT '';

ALTER TABLE products ADD COLUMN supplier_id TEXT REFERENCES suppliers(id);
ALTER TABLE products ADD COLUMN margin_bps INTEGER NOT NULL DEFAULT 0;
CREATE INDEX IF NOT EXISTS idx_products_supplier ON products(supplier_id);

ALTER TABLE expenses ADD COLUMN paid_to TEXT DEFAULT '';
ALTER TABLE expenses ADD COLUMN paid_by TEXT DEFAULT '';
ALTER TABLE expenses ADD COLUMN payment_ref_no TEXT DEFAULT '';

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
