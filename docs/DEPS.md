# ShopBill — Approved Dependencies (`docs/DEPS.md`)

All versions live-verified against `pub.dev` API on 2026-12-20.  
No package may be added without approval and an entry here.

## `backend/pubspec.yaml` (`shopbill_backend` — Pure Dart)
| Package | Verified Version | Reason |
| :--- | :--- | :--- |
| `drift` | `^2.36.0` | Type-safe SQLite ORM & migrations |
| `sqlite3` | `^3.9.3` | Native SQLite build hook (`source: sqlite3mc` for SQLite3MultipleCiphers encryption). Replaces EOL `sqlite3_flutter_libs` (`0.6.0+eol`). |
| `cryptography` | `^2.9.0` | Maintained Dart package: Argon2id/PBKDF2 password hashing & AES-256-GCM backup encryption |
| `archive` | `^4.7.1` | Compressed `.zip` backup archives |
| `image` | `^4.13.1` | Resize/compress logos & signatures (`<=400px`), product photos (`<=800px`) |
| `csv` | `^8.1.0` | CSV / GSTR-1 style exports |
| `uuid` | `^4.7.0` | UUIDv4 primary keys (sync-ready) |
| `intl` | `^0.20.3` | Date/number formatting |
| `path` | `^1.9.1` | Cross-platform path handling |
| `drift_dev` (dev) | `^2.36.0` | Drift code generation |
| `build_runner` (dev) | `^2.17.2` | Runs drift codegen |
| `test` (dev) | `^1.34.0` | Pure Dart unit tests |
| `lints` (dev) | `^6.0.0` | Standard Dart lints (use `flutter_lints` on Flutter app) |

## `Frontend/pubspec.yaml` (`shopbill_app` — Flutter 3.50)
| Package | Verified Version | Reason |
| :--- | :--- | :--- |
| `flutter_riverpod` | `^3.5.0` | State management |
| `flutter_secure_storage` | `^11.2.0` | Android Keystore / libsecret / Windows secure DB key storage |
| `pdf` | `^3.14.0` | Deterministic A4 / A5 / thermal PDF generation from JSON templates |
| `printing` | `^6.0.0` | Native OS print & PDF preview/share |
| `esc_pos_utils_plus` | `^2.0.4` | 80 mm & 58 mm thermal ESC/POS output |
| `barcode_widget` | `^2.0.5` | In-app barcode generator |
| `mobile_scanner` | `^7.5.1` | Android camera barcode scanner |
| `url_launcher` | `^6.3.3` | WhatsApp `wa.me` sharing |
| `share_plus` | `^13.3.1` | Share PDF/CSV files on PC & mobile |
| `path_provider` | `^2.1.7` | App documents & storage paths |
| `file_picker` | `^13.6.3` | User-chosen local backup folder & restore picker |
| `flutter_lints` (dev) | `^6.0.0` | Flutter recommended lint rules |
