---
trigger: model_decision
---
# Security Rules (Pure Dart / Flutter 3.50)
- Encrypt the local SQLite database with `SQLite3MultipleCiphers` via `hooks.user_defines.sqlite3.source: sqlite3mc` in `pubspec.yaml` (never use EOL `sqlite3_flutter_libs`).
- Validate the DB encryption key as strictly 64 hex characters before passing it to `PRAGMA key`. Store the key ONLY in `flutter_secure_storage` (Android Keystore / libsecret / Windows Credential Locker).
- Android must set `minSdk >= 23` and `android:allowBackup="false"` after `flutter create`.
- Hash user passwords with PBKDF2-HMAC-SHA256 (`310,000` iterations) + per-user CSPRNG salt and compare in constant time (`package:cryptography`).
- Encrypt `.sbk` backup `.zip` bundles with owner's password using PBKDF2-HMAC-SHA256 + AES-256-GCM; reject Zip Slip traversal paths on restore.
- Enforce Admin vs Cashier RBAC inside `ShopBillStore` before privileged mutations.
- Never log customer name, phone, or GSTIN in `audit_log` or stdout.
- Validate image uploads by magic bytes, resize via `package:image` (`<=400px` logo/signature, `<=800px` product), re-encode to strip EXIF metadata, and save under UUID filenames.
