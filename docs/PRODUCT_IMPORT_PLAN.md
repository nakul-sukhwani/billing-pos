# Excel / CSV Bulk Product Import — Draft Plan

> **Status:** DRAFT (not implemented yet)
> **Dependencies:** None new — reuses existing `file_picker` (`Frontend`), `csv` (`backend`), and `archive` (`backend`).

## Goal
Allow shop owners with 100s–1,000s of products to bulk-add or bulk-update their catalog from an **Excel (`.xlsx`) or CSV (`.csv`)** file, with **validation and live preview before writing anything** to the encrypted SQLite database.

## 1. Spreadsheet Columns
Header row (case-insensitive, trimmed):

| Column | Required | Notes / Default |
|---|---|---|
| `name` | Yes | Product display name (English) |
| `name_hi` | No | Hindi name (`""`) |
| `barcode` | No | Unique match key; blank allowed |
| `sku` | No | Optional secondary code (`""`) |
| `category` | No | Default `"General"` |
| `unit` | No | Default `"PCS"` |
| `size` | No | Default `""` |
| `hsn_code` | No | Default `""` |
| `gst_percent` | Yes | Must be `0`, `5`, `12`, `18`, or `28` (converted to bps) |
| `mrp` | No | Rupees, parsed via `parseRupeesToPaise()` (`0` if blank) |
| `cost_price` | No | Rupees, parsed via `parseRupeesToPaise()` (`0` if blank) |
| `selling_price` | Yes | Rupees, parsed via `parseRupeesToPaise()` (`>= 0`) |
| `opening_qty` | No | Milli-units (`qty * 1000`); **only applied to brand-new products** |
| `low_stock_threshold` | No | Default `5` |
| `tax_inclusive` | No | `true`/`false`/`yes`/`no`/`1`/`0` (default `true`) |

## 2. Safety & Data-Integrity Rules
- **Money is always `int` paise** (`parseRupeesToPaise`), never `double`.
- **No double-counted stock:** `opening_qty` writes a deterministic `opening-<productId>` row into `stock_movements` **only** when inserting a brand-new product. Updating an existing product never alters stock movements.
- **Duplicate matching:** match by `barcode` first (DB `UNIQUE` constraint), falling back to exact `sku` if provided and unambiguous.
- **Default duplicate behavior (confirm before implementing):** `Update existing details (no stock change)` vs `Skip duplicates` — expose as a toggle in the preview dialog.
- **Row validation before commit:** reject blank `name`, invalid `gst_percent`, negative prices/qty, or duplicate barcodes inside the same file. Show exact row number and plain reason.
- **Atomic write:** import valid rows inside a single SQLite `db.transaction` so 500–1,000 products save in under a second with no half-applied state.
- **Security:** never log customer/shop PII; keep `device_id`, `created_at`, `updated_at`, `deleted_at` populated on every inserted/updated row for sync readiness.

## 3. Proposed File Changes (Minimal Footprint)
1. `backend/lib/core/product_import.dart`
   - Pure Dart CSV parser (using `csv`).
   - Minimal pure Dart `.xlsx` reader (using `archive` to unzip and parse `xl/sharedStrings.xml` + `xl/worksheets/sheet1.xml`).
   - Header mapping, row validation, and structured result types (`ProductImportRow`, `ProductImportError`, `ProductImportPreview`).
   - Helper to generate a blank **Sample CSV Template** and export existing catalog to CSV.
2. `backend/lib/data/database/shopbill_store.dart`
   - `previewProductImport(...)`: compares parsed rows against existing active products to classify `new` / `update` / `skip` / `error`.
   - `importProductsBatch(...)`: inserts/updates inside one `db.transaction`, respecting `updateExisting` toggle and never double-counting opening stock.
   - `exportProductsCsv(...)`: writes current catalog to CSV for safe round-trip bulk editing.
3. `Frontend/lib/features/products/products_screen.dart`
   - Add **Import Excel / CSV**, **Sample Template**, and **Export CSV** actions (admin-only).
   - Preview dialog showing summary counts (`New`, `Updates`, `Skipped`, `Errors`), duplicate-handling toggle, scrollable row table with inline errors, and **Import Valid Rows** button.
4. Tests
   - `backend/test/product_import_test.dart`: CSV + `.xlsx` parsing, invalid GST/price rejection, duplicate barcode inside file, re-import does **not** double-count opening stock, single-transaction batch performance.

## 4. Implementation Order (When Approved)
1. Confirm default duplicate mode (`Update existing` vs `Skip`).
2. Add `backend/lib/core/product_import.dart` + unit tests.
3. Add `previewProductImport`, `importProductsBatch`, and `exportProductsCsv` in `shopbill_store.dart` + tests.
4. Wire UI buttons and preview dialog into `products_screen.dart`.
5. Run `backend` (`dart format . && dart analyze && dart test`) and `Frontend` (`dart format . && flutter analyze --no-fatal-infos && flutter test`).

## 5. Open Question Before Starting
- When an imported row matches an existing `barcode`, should the default toggle be **Update product details (without touching stock)** or **Skip existing**?
- Optional later: support multi-sheet `.xlsx` or supplier/variant columns.
