# AGENTS.md - ShopBill, Flutter 3.50 offline billing app. Read fully before every task.

## 1. Truth order (never invent)
Sources: `docs/SPEC.md`, then `docs/ARCHITECTURE.md`, `docs/BUILD_ORDER.md`, `docs/DEPS.md`.
- Languages allowed in v1: **Dart (Flutter 3.50 / Dart 3.14), SQL (SQLite via drift), JSON, Markdown, YAML**.
- **No Rust, no React/web, no Python in v1.** Do not hand-write C++ (CMake) or Kotlin (Gradle) — let `flutter create` generate platform shells.
- Requirement missing or unclear: ask ONE short question. Do not guess.
- Verify packages on pub.dev (or the Dart MCP server) before using them. Flag unverifiable facts as `UNVERIFIED`.

## 2. Build order & folders
- Strict 3-folder layout: `Frontend/` (Flutter 3.50 app), `backend/` (pure Dart `shopbill_backend` package: core, domain, encrypted data), `database/` (SQL schema, migrations, JSON seeds, runtime storage folders).
- Work only on the current step in `docs/BUILD_ORDER.md`. Never skip ahead.

## 3. Proof before claims
- Pure Dart backend: `cd backend && dart format . && dart analyze && dart test`
- Flutter frontend: `cd Frontend && dart format . && flutter analyze && flutter test`
- Never claim done or passing without having run those commands.

## 4. Architecture limits
- Layers: `Frontend/lib/features` (UI + Riverpod state) -> `backend/lib/domain` (entities/interfaces) -> `backend/lib/core` (pure Dart math) & `backend/lib/data` (drift + sqlite3mc). UI never calls SQLite directly.
- Money is ALWAYS `int` in paise. Never use `double` for money.
- Saved invoices are never edited or deleted: cancel + issue a credit note only.
- Every table has UUID `id`, `created_at`, `updated_at`, `deleted_at`, `device_id`.

## 5. Security
- DB is always encrypted with `SQLite3MultipleCiphers` (`hooks.user_defines.sqlite3.source: sqlite3mc`); key lives only in `flutter_secure_storage`.
- Backups are compressed `.zip` encrypted with the owner's password (PBKDF2 + AES-256-GCM).
- Never log customer name, phone, or GSTIN. Ask before adding any permission or dependency.
