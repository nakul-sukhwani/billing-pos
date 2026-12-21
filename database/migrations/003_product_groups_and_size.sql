-- Migration 003: Parent product_groups table (unique HSN per group) + group_id & size on products.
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

ALTER TABLE products ADD COLUMN group_id TEXT REFERENCES product_groups(id);
ALTER TABLE products ADD COLUMN size TEXT DEFAULT '';
CREATE INDEX IF NOT EXISTS idx_products_group ON products(group_id);
