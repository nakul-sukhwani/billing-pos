/// Drift database wrapper using `sqlite3mc` encryption (`PRAGMA key`) via build hooks.
///
/// Uses codegen-free [GeneratedDatabase] with parameterized SQL statements
/// so the 17-table schema in `database/migrations/001_initial_schema.sql`
/// remains the single source of truth.
library;

import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';

import '../crypto/security.dart';
import 'schema_sql.dart';

class AppDatabase extends GeneratedDatabase {
  AppDatabase(super.e);

  /// Opens an encrypted on-disk database backed by SQLite3MultipleCiphers.
  factory AppDatabase.openEncrypted({
    required File file,
    required String encryptionKeyHex,
  }) {
    final safeKey = SecurityCrypto.assertSafePragmaKey(encryptionKeyHex);
    final executor = NativeDatabase.createInBackground(
      file,
      setup: (rawDb) {
        rawDb.execute("PRAGMA key = '$safeKey';");
        rawDb.execute('PRAGMA journal_mode = WAL;');
        rawDb.execute('PRAGMA foreign_keys = ON;');
        rawDb.execute('PRAGMA busy_timeout = 5000;');
      },
    );
    return AppDatabase(executor);
  }

  /// Opens an unencrypted in-memory database strictly for unit tests.
  factory AppDatabase.inMemoryForTests() => AppDatabase(
    NativeDatabase.memory(
      setup: (rawDb) {
        rawDb.execute('PRAGMA foreign_keys = ON;');
      },
    ),
  );

  @override
  int get schemaVersion => 5;

  @override
  Iterable<TableInfo<Table, dynamic>> get allTables => const [];

  Future<void> _addColumnIfMissing(
    String table,
    String column,
    String definition,
  ) async {
    final info = await customSelect('PRAGMA table_info($table)').get();
    final cols = info.map((r) => r.read<String>('name')).toSet();
    if (!cols.contains(column)) {
      await customStatement(
        'ALTER TABLE $table ADD COLUMN $column $definition',
      );
    }
  }

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      for (final stmt in initialSchemaStatements) {
        await customStatement(stmt);
      }
    },
    onUpgrade: (_, from, _) async {
      if (from < 2) {
        for (final stmt in expensesSchemaStatements) {
          await customStatement(stmt);
        }
      }
      if (from < 3) {
        for (final stmt in productGroupsSchemaStatements) {
          await customStatement(stmt);
        }
        await _addColumnIfMissing(
          'products',
          'group_id',
          'TEXT REFERENCES product_groups(id)',
        );
        await _addColumnIfMissing('products', 'size', "TEXT DEFAULT ''");
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_products_group ON products(group_id)',
        );
      }
      if (from < 4) {
        for (final stmt in v4SchemaStatements) {
          await customStatement(stmt);
        }
        for (final col in const <String, String>{
          'city': "TEXT DEFAULT ''",
          'pin_code': "TEXT DEFAULT ''",
          'country': "TEXT DEFAULT 'India'",
          'email': "TEXT DEFAULT ''",
          'pan_no': "TEXT DEFAULT ''",
          'contact_person': "TEXT DEFAULT ''",
          'contact_no': "TEXT DEFAULT ''",
          'bank_name': "TEXT DEFAULT ''",
          'bank_account_no': "TEXT DEFAULT ''",
          'ifsc_code': "TEXT DEFAULT ''",
          'opening_balance_paise': 'INTEGER NOT NULL DEFAULT 0',
          'opening_balance_type': "TEXT NOT NULL DEFAULT 'credit'",
          'notes': "TEXT DEFAULT ''",
        }.entries) {
          await _addColumnIfMissing('suppliers', col.key, col.value);
        }
        await _addColumnIfMissing(
          'products',
          'supplier_id',
          'TEXT REFERENCES suppliers(id)',
        );
        await _addColumnIfMissing(
          'products',
          'margin_bps',
          'INTEGER NOT NULL DEFAULT 0',
        );
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_products_supplier ON products(supplier_id)',
        );
        await _addColumnIfMissing('expenses', 'paid_to', "TEXT DEFAULT ''");
        await _addColumnIfMissing('expenses', 'paid_by', "TEXT DEFAULT ''");
        await _addColumnIfMissing(
          'expenses',
          'payment_ref_no',
          "TEXT DEFAULT ''",
        );
      }
      if (from < 5) {
        await _addColumnIfMissing('products', 'brand', "TEXT DEFAULT ''");
        await _addColumnIfMissing('products', 'print_name', "TEXT DEFAULT ''");
        await customStatement(
          'CREATE INDEX IF NOT EXISTS idx_products_brand ON products(brand)',
        );
      }
    },
    beforeOpen: (_) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}
