---
name: add-drift-table
description: Add a new sync-ready SQLite table to ShopBill (SQL schema, embedded DDL, domain entity, and repository).
---
# Add a Sync-Ready SQLite Table

1. Every table MUST include: `id TEXT PRIMARY KEY` (UUID), `created_at TEXT NOT NULL`, `updated_at TEXT NOT NULL`, `deleted_at TEXT`, and `device_id TEXT NOT NULL`.
2. Store all money as `INTEGER` paise and fractional quantities as `INTEGER` milli-units (`* 1000`).
3. Update `database/schema.sql`, add a numbered SQL migration under `database/migrations/`, and mirror the statement in `backend/lib/data/database/schema_sql.dart`.
4. Bump `AppDatabase.schemaVersion` and handle upgrade inside `MigrationStrategy.onUpgrade`.
5. Add immutable entity to `backend/lib/domain/entities.dart`, contract method to `backend/lib/domain/repositories.dart`, and parameterized SQL implementation to `backend/lib/data/database/shopbill_store.dart`.
6. Add a unit test in `backend/test/` using `AppDatabase.inMemoryForTests()`, then run `cd backend && dart analyze && dart test`.
