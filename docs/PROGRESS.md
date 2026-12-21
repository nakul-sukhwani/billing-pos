# ShopBill — Progress (`docs/PROGRESS.md`)

- **2026-12-20:** Aligned strictly to v1 language contract: **Dart (Flutter 3.50.3 / Dart 3.14.3), SQL (`drift` + `sqlite3mc`), JSON, Markdown, YAML**. Removed all React/TypeScript/JS/Python files.
- **2026-12-20:** Installed **Flutter 3.50.3 stable (Dart 3.14.3)** user-space at `/home/nakul/development/flutter` and added it to `~/.bashrc`.
- **2026-12-20:** Verified Build Order Gates `0–11` and automated Gate `13` security checks:
  - `backend/`: `dart format .` OK, `dart analyze` (`No issues found!`), `dart test -r expanded` (**23/23 passed**).
  - `Frontend/`: `dart format .` OK, `flutter analyze --no-fatal-infos` (exit `0`, **0 errors, 0 warnings**, 12 deprecation infos), `flutter test -r expanded` (**3/3 passed**, including all 5 JSON invoice templates generating `%PDF-` bytes and `wa.me` URI normalization).
  - `.github/workflows/build.yml`: valid YAML; bumped Flutter to `3.50.3`, added `libsecret-1-dev libjsoncpp-dev`, added `--no-fatal-infos`, and patched Android `minSdk = 23` + `android:allowBackup="false"` post-`flutter create`.
- **Known follow-up before Hindi PDF printing:** `pdf` prints `Helvetica has no Unicode support`; bundle a Devanagari TTF font when Hindi invoice text is required on printed PDFs.
- **2026-12-20:** Built native Linux desktop release cleanly in 51s: `flutter build linux --release` → `Frontend/build/linux/x64/release/bundle/shopbill_app` (`[✓] Linux toolchain`).
- **2026-12-21 (v4 — HiTech BillSoft feature parity + Suppliers + Margin Round-Off):**
  - Schema upgraded to **v4 (`21` tables)** via `database/migrations/004_suppliers_expenses_sequences.sql` (idempotent `_addColumnIfMissing` migration from v1/v2/v3 → v4).
  - Implemented all 7 plan phases: `PriceRoundMode` (`roundUp5` default: `₹1,062 → ₹1,065`), full **Suppliers** module (`Account Balances`, FIFO `Payment Out`, `Payment History`, GSTIN validation + state-mismatch warning), upgraded **Add/Edit Product** modal (Supplier dropdown + inline `+ Supplier`, Margin %, Round-Off preview, reverse-calc Margin %), multi-item **Purchase Entry** screen, enhanced **Add Expense** modal with A5 landscape payment voucher PDF, 5-tab **Reports Hub** (Accounts, Sales, Purchases, Inventory w/ Stock Adjustment, Suppliers + GSTR-1 & Purchases CSV), and **Settings → Document Sequences** (9 configurable series + Rule 46 `<= 16` char guard).
  - Removed duplicate `PriceRoundMode` / `roundPricePaise` / `isValidGstin` / `gstinStateMismatch` definitions in `backend/lib/core/stock_rules.dart`, and updated `backend/test/build_order_gates_test.dart` `pAging.bucket0to30Paise` expectation to `170000` (`120000` unpaid `KW-101` + `50000` remaining `MWT-55`).
  - Verification passed:
    - `backend/`: `dart format` OK (17 files), `dart analyze` (`No issues found!`), `dart test -r expanded` (**23/23 passed**).
    - `Frontend/`: `dart format` OK (27 files), `flutter analyze --no-fatal-infos` (**0 errors, 0 warnings**, 19 infos: 17 `material.dart` deprecations, 1 `getDirectoryPath` deprecation, 1 `prefer_final_locals`), `flutter test -r expanded` (**7/7 passed**, including `ExpenseVoucherPdf` & 65-label A4 Code 128 PDF), `flutter build linux --release` (`✓ Built build/linux/x64/release/bundle/shopbill_app`).
- **Remaining external steps:** Live host-keyring visual inspection of v4 screens (outside snap IDE), Windows `.exe` / Android APK CI builds (`.github/workflows/build.yml`), physical scanner/sticker printer test, Devanagari/₹ TTF font bundling, and pilot with 2–3 real shops.
