# ShopBill — Build Order & Gates (`docs/BUILD_ORDER.md`)

Mirrors `billing_software_plan (1).pdf` §14 for the 3-folder pure Dart / Flutter 3.50 system:

| Step | Task | Status | Done When / Evidence |
| :---: | :--- | :---: | :--- |
| 0 | Workspace layout (`Frontend/`, `backend/`, `database/`), `AGENTS.md`, `docs/`, `.agents/` | **PASS** | Flutter `3.50.3` / Dart `3.14.3` installed; folder layout clean |
| 1 | Pure Dart core (`money.dart`, `tax_calculator.dart`, `invoice_numbering.dart`, `stock_rules.dart`) | **PASS** | `dart test` verifies integer paise, GST split, rounding, Indian words |
| 2 | Sync-ready 21-table SQLite schema (v4) & `schema_sql.dart` | **PASS** | `build_order_gates_test.dart`: 21 tables, all 5 sync columns, `PRAGMA foreign_keys = 1`, idempotent v1–v3→v4 migration |
| 3 | Repositories, `security.dart`, `image_compressor.dart`, `backup_service.dart` | **PASS** | PBKDF2, AES-256-GCM, `sqlite3mc` on-disk test, ImageStore resize (`400`/`800px`) & Zip-Slip rejection pass |
| 4 | Local auth (PBKDF2 310k iters), Admin/Cashier RBAC, 5-try lockout, shop profile | **PASS** | Cashier `UnauthorizedException`, 5-try lockout verified |
| 5 | Products, grouped HSN + auto-barcode, 65-label A4 PDF, Suppliers, Margin round-off & multi-item Purchase Entry | **PASS** | `stock_rules.dart` (`roundUp5`: ₹1,062→₹1,065), `supplier_payments` FIFO, `barcode_sheet_pdf_test.dart` & `build_order_gates_test.dart` pass |
| 6 | Customers & dues ledger + DPDP anonymize/erase | **PASS** | FIFO partial payments clear dues; DPDP wipes PII while keeping totals |
| 7 | Billing POS screen (search/USB/camera scan, discount, GST, payment, Save / Save & Print) | **PASS** (logic) | Intra/inter/Bill of Supply & sequential numbering pass (live UI runtime pending GTK) |
| 8 | 5 JSON invoice templates + A4/A5/80mm/58mm PDF & Test Print | **PASS** | `pdf_templates_and_share_test.dart`: all 5 JSON seeds render `%PDF-` bytes |
| 9 | WhatsApp `wa.me` share + CSV / GSTR-1 style export | **PASS** | `ShareService.buildWhatsAppUri` & `exportGstr1Csv` verified |
| 10 | Returns, credit notes, debit notes | **PASS** | Partial CN & DN issued; original invoice `grandTotalPaise` untouched |
| 11 | Dashboard, Expense Voucher PDF & 5-tab Reports Hub (Accounts, Sales, Purchases, Inventory, Suppliers) + Document Sequences | **PASS** | Hand-calculated day totals, Cash Book, Tax Summary, Aging, Velocity, Purchases CSV, 9 sequences & `expense_voucher_pdf_test.dart` pass |
| 12 | Native shells via `flutter create . --platforms=linux,android,windows` & CI matrix | **PARTIAL** | v4 Linux release bundle built (`build/linux/x64/release/bundle/shopbill_app`, exit `0`); Windows `.exe` & Android APK pending CI run |
| 13 | Security review & pilot testing with 2–3 real shops | **PARTIAL** | Zero-PII `audit_log`, `sqlite3mc`, `minSdk = 23`, `allowBackup="false"` verified; real-shop pilot testing pending |
