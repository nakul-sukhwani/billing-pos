# ShopBill — Product Specification (`docs/SPEC.md`)

Derived from `billing_software_plan (1).pdf` (Nakul's handwritten notes, 17–20 Mar 2025 + Dec 2026 review).

## v1 Stack Contract
- **Languages written:** Dart (Flutter 3.50 / Dart 3.14), SQL (SQLite via `drift` + `sqlite3mc`), JSON, Markdown, YAML.
- **Generated only (never hand-written):** C++ (CMake) for Windows/Linux shells; Kotlin (Gradle) for Android shell.
- **Not in v1:** No Rust, no React/web, no Python. *(Future cloud option: Python FastAPI + PostgreSQL.)*

## MVP Scope (Implemented)
1. **Account & Shop Profile:** Local login (`PBKDF2-HMAC-SHA256`, 310k iters, 5-try 15-min lockout), Admin & Cashier roles, shop name, address, contact, GSTIN (optional), document mode (`Tax Invoice` / `Bill of Supply`), UPI ID, bank details, compressed logo & e-signature (`<=400px`, EXIF stripped).
2. **Products & Stock:** English + Hindi name, barcode, HSN/SAC, category, unit, MRP, selling price, cost price, live margin %, GST rate (`0, 5, 12, 18, 28%`), low-stock alert threshold, offline Code-128 barcode generator (`barcode_widget`), wholesaler purchase entry.
3. **Billing Counter:** Search or USB barcode scan (auto-adds on Enter), Android camera scan (`mobile_scanner`), quantity `+/-`, bill discount (`%` or flat `₹`), automatic intra-state (`CGST+SGST`) or inter-state (`IGST`) split, rupee rounding, `Clear` / `Save Bill` / `Save & Print`.
4. **Invoices & Templates:** 5 built-in JSON templates (`A4 Classic GST`, `A5 Compact`, `80mm Thermal`, `58mm Thermal`, `Modern Coloured A4`), configurable logo placement, accent colour, columns, T&C, footer note, **Test Print**, deterministic PDF/print via `pdf` + `printing`, `wa.me` WhatsApp share.
5. **Payments & Customer Ledger:** Cash, UPI (offline UPI QR on invoice), Cheque, Bank; partial payment & FIFO running due balance per customer; DPDP Rules 2025 consent flag & anonymize/erase action.
6. **Inventory Ledger:** Append-only `stock_movements`; sale reduces stock, purchase/return increases stock, cancel restores stock.
7. **Returns, Credit & Debit Notes:** Original invoice remains immutable; cancel or returns create compensating `credit_notes` + `stock_movements`; `debit_notes` record supplier/party debits.
8. **Reports & Exports:** Daily summary (Sales, Collected, Due, Credit, Debit, GST), Monthly overview + estimated profit, product-wise profit breakdown, GSTR-1 style CSV export (`package:csv` v8 + `share_plus` v13).
9. **Local Data & Backups:** Encrypted `sqlite3mc` DB (`flutter_secure_storage` key), configurable backup folder (`file_picker` v13), compressed password-encrypted `.sbk` backup & restore (`PBKDF2` + `AES-256-GCM`, Zip Slip protected), SQLite `VACUUM`.

## Future Roadmap (Schema-Ready, Deferred)
- Multi-device Wi-Fi or Cloud sync (e.g. Python FastAPI + PostgreSQL) using UUID PKs + `device_id` + per-device invoice series (`PC-2627-00001`, `MOB-2627-00001`).
- E-invoicing / e-way bill (above statutory turnover threshold — verify current CBIC notification before enabling).
- ESC/POS direct Bluetooth/USB thermal byte streaming via approved `esc_pos_utils_plus` package.
- Multi-branch, loyalty points, customer portal.
