-- Migration 005: Add brand and print_name columns to products for HiTech/Excel bulk imports.
ALTER TABLE products ADD COLUMN brand TEXT DEFAULT '';
ALTER TABLE products ADD COLUMN print_name TEXT DEFAULT '';
CREATE INDEX IF NOT EXISTS idx_products_brand ON products(brand);
