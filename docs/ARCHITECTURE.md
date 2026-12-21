# ShopBill — Architecture (`docs/ARCHITECTURE.md`)

Strict v1 stack: **Dart (Flutter 3.50 / Dart 3.14) + SQL (drift / sqlite3mc) + JSON + Markdown + YAML**.  
No Rust, no React/web, no Python in v1. *(Future cloud option: Python FastAPI + PostgreSQL.)*

## Folder Layout
- **`Frontend/`** — Flutter 3.50 application targeting **Windows `.exe`**, **Linux**, and **Android APK** from one adaptive codebase (`LayoutBuilder`). Depends on `shopbill_backend` via local path (`path: ../backend`).
- **`backend/`** — Pure Dart package (`shopbill_backend`) with **zero Flutter UI imports**:
  - `lib/core/` — `money.dart` (paise + Indian words), `tax_calculator.dart`, `invoice_numbering.dart`, `stock_rules.dart`.
  - `lib/domain/` — immutable entities and abstract repository interfaces (sync-ready for future cloud backend).
  - `lib/data/` — `drift` encrypted DB setup (`sqlite3mc`), password hashing & AES-256-GCM backup crypto, compressed `.zip` backup service, image compressor (`<=400px` logo/sig, `<=800px` products).
- **`database/`** — `schema.sql` (17 sync-ready tables), `migrations/001_initial_schema.sql`, `seeds/*.json` (5 built-in invoice templates + sample catalog), and local runtime folders (`data/`, `media/`, `backups/`, `archives/`, `exports/`).

## Native Platform Shells
Do not hand-write C++ (CMake) or Kotlin (Gradle). Run once after installing Flutter 3.50:
```bash
cd Frontend && flutter create . --platforms=linux,android,windows
```
Set `android:allowBackup="false"` and `minSdk 23` inside the generated Android config for `flutter_secure_storage`.
