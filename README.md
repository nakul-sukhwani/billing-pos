# ShopBill — Offline-First Billing & Inventory Software

Built from `billing_software_plan (1).pdf` using a strict 3-folder layout and **v1 language contract**: **Dart (Flutter 3.50 / Dart 3.14), SQL (SQLite via `drift` + `sqlite3mc`), JSON, Markdown, and YAML**.

- **No Rust, no React/web, no Python** in v1. *(Future cloud option: Python FastAPI + PostgreSQL.)*
- **No hand-written C++ or Kotlin** — let `flutter create` generate Windows/Linux (CMake) and Android (Gradle) shells.
- **Single codebase targets:** Windows `.exe`, Linux, and Android APK.

## Folder Structure

| Folder | Role |
| :--- | :--- |
| `Frontend/` | Flutter 3.50 app (`shopbill_app`): adaptive PC/phone UI, Riverpod 3.5 state, `pdf`/`printing`, `barcode_widget`, `mobile_scanner`, `flutter_secure_storage`, `wa.me` WhatsApp & CSV share |
| `backend/` | Pure Dart package (`shopbill_backend`, zero Flutter imports): integer-paise GST math, CGST Rule 46 numbering, `drift` + `sqlite3mc` encrypted DB, PBKDF2 + AES-256-GCM backups, image resize/EXIF strip |
| `database/` | Single-source 17-table sync-ready SQLite `schema.sql`, `migrations/001_initial_schema.sql`, JSON seeds (`default_templates.json`, `sample_catalog.json`), and local runtime folders (`data/`, `media/`, `backups/`, `archives/`, `exports/`) |
| `.github/workflows/build.yml` | CI matrix build producing Linux bundle, Windows `.exe` bundle, and Android APK |
| `docs/` & `.agents/` | Specs, architecture, build order, approved `pub.dev` dependencies, rules, skills, and workflow |

## Run & Verify (on a machine with Flutter 3.50)

1. Install Flutter 3.50 (stable) and check your environment:
   ```bash
   flutter doctor -v
   ```
2. Test the pure Dart backend:
   ```bash
   cd backend
   dart pub get
   dart format --output=none --set-exit-if-changed .
   dart analyze
   dart test
   ```
3. Generate platform shells (never hand-write C++/Kotlin) and run the Flutter app:
   ```bash
   cd Frontend
   flutter create . --platforms=linux,android,windows
   flutter pub get
   flutter analyze
   flutter test
   flutter run -d linux   # or -d windows / -d android
   ```
4. **Required Android manifest/Gradle tweaks** (after `flutter create`):
   - Set `minSdk = 23` in `Frontend/android/app/build.gradle.kts` (required by `flutter_secure_storage ^11.2.0`).
   - Set `android:allowBackup="false"` on `<application>` in `Frontend/android/app/src/main/AndroidManifest.xml`.
   - Windows `.exe` builds run on a Windows PC or automatically via `.github/workflows/build.yml` (`windows-latest` runner).

## Notes
- Saved invoices are immutable (Cancel + compensating Credit Note only).
- All monetary math uses integer paise (`₹1.00 = 100 paise`).
- See [AGENTS.md](AGENTS.md), [docs/SPEC.md](docs/SPEC.md), [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), [docs/BUILD_ORDER.md](docs/BUILD_ORDER.md), and [docs/DEPS.md](docs/DEPS.md).
