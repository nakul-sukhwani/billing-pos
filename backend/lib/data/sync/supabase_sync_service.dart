/// Optional Supabase Free Tier delta sync service (pure Dart, zero extra deps).
/// Uses `dart:io` HttpClient against Supabase Auth + PostgREST with RLS isolation.
/// Offline-first: local encrypted SQLite remains primary; sync never blocks billing.
library;

import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Variable;

import '../database/app_database.dart';

class SyncException implements Exception {
  const SyncException(this.message);
  final String message;

  @override
  String toString() => message;
}

class SupabaseSession {
  const SupabaseSession({
    required this.accessToken,
    required this.refreshToken,
    required this.userId,
    required this.email,
  });

  final String accessToken;
  final String refreshToken;
  final String userId;
  final String email;

  Map<String, dynamic> toJson() => {
    'access_token': accessToken,
    'refresh_token': refreshToken,
    'user_id': userId,
    'email': email,
  };

  factory SupabaseSession.fromJson(Map<String, dynamic> j) => SupabaseSession(
    accessToken: (j['access_token'] as String?) ?? '',
    refreshToken: (j['refresh_token'] as String?) ?? '',
    userId: (j['user_id'] as String?) ?? '',
    email: (j['email'] as String?) ?? '',
  );
}

class SyncReport {
  const SyncReport({
    required this.shopId,
    required this.pushedCount,
    required this.pulledCount,
    required this.syncedAt,
    required this.tablesSynced,
  });

  final String shopId;
  final int pushedCount;
  final int pulledCount;
  final String syncedAt;
  final int tablesSynced;
}

class _SyncTable {
  const _SyncTable(
    this.name, {
    this.appendOnly = false,
    this.isSettings = false,
  });
  final String name;
  final bool appendOnly;
  final bool isSettings;
}

/// Ordered parent -> child so Postgres and SQLite foreign keys always resolve cleanly.
const List<_SyncTable> _syncTables = [
  _SyncTable('shops'),
  _SyncTable('product_groups'),
  _SyncTable('suppliers'),
  _SyncTable('products'),
  _SyncTable('customers'),
  _SyncTable('templates'),
  _SyncTable('document_sequences'),
  _SyncTable('invoices', appendOnly: true),
  _SyncTable('invoice_items', appendOnly: true),
  _SyncTable('payments', appendOnly: true),
  _SyncTable('purchases', appendOnly: true),
  _SyncTable('purchase_items', appendOnly: true),
  _SyncTable('stock_movements', appendOnly: true),
  _SyncTable('credit_notes', appendOnly: true),
  _SyncTable('debit_notes', appendOnly: true),
  _SyncTable('supplier_payments', appendOnly: true),
  _SyncTable('expenses'),
  _SyncTable('settings', isSettings: true),
];

bool _isLocalOnlySettingKey(String key) =>
    key.startsWith('supabase_') ||
    key.startsWith('sync_') ||
    key == 'backup_folder';

class SupabaseSyncService {
  SupabaseSyncService({
    required this.projectUrl,
    required this.anonKey,
    HttpClient? httpClient,
  }) : _client = httpClient ?? HttpClient() {
    _client.connectionTimeout = const Duration(seconds: 15);
  }

  final String projectUrl;
  final String anonKey;
  final HttpClient _client;

  String get _baseUrl {
    final trimmed = projectUrl.trim();
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  void close() => _client.close(force: false);

  Future<Map<String, dynamic>> _request({
    required String method,
    required String pathAndQuery,
    String? bearerToken,
    Object? body,
    Map<String, String> extraHeaders = const {},
  }) async {
    final uri = Uri.parse('$_baseUrl$pathAndQuery');
    final req = await _client.openUrl(method, uri);
    req.headers.set('apikey', anonKey.trim());
    req.headers.set('Content-Type', 'application/json');
    req.headers.set('Accept', 'application/json');
    if (bearerToken != null && bearerToken.isNotEmpty) {
      req.headers.set('Authorization', 'Bearer $bearerToken');
    }
    extraHeaders.forEach(req.headers.set);
    if (body != null) {
      req.write(jsonEncode(body));
    }
    final res = await req.close();
    final text = await utf8.decodeStream(res);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw SyncException('Supabase HTTP ${res.statusCode}: $text');
    }
    if (text.trim().isEmpty) return <String, dynamic>{};
    final decoded = jsonDecode(text);
    if (decoded is Map<String, dynamic>) return decoded;
    return <String, dynamic>{'items': decoded};
  }

  Future<SupabaseSession> signUp({
    required String email,
    required String password,
  }) async {
    final data = await _request(
      method: 'POST',
      pathAndQuery: '/auth/v1/signup',
      body: {'email': email.trim(), 'password': password},
    );
    final token = data['access_token'] as String?;
    final refresh = data['refresh_token'] as String?;
    final user = (data['user'] as Map<String, dynamic>?) ?? data;
    if (token == null || token.isEmpty) {
      throw const SyncException(
        'Account created! Verify your email in Supabase (or disable email confirm) and then Sign In.',
      );
    }
    return SupabaseSession(
      accessToken: token,
      refreshToken: refresh ?? '',
      userId: (user['id'] as String?) ?? '',
      email: (user['email'] as String?) ?? email.trim(),
    );
  }

  Future<SupabaseSession> signIn({
    required String email,
    required String password,
  }) async {
    final data = await _request(
      method: 'POST',
      pathAndQuery: '/auth/v1/token?grant_type=password',
      body: {'email': email.trim(), 'password': password},
    );
    final user = (data['user'] as Map<String, dynamic>?) ?? const {};
    return SupabaseSession(
      accessToken: (data['access_token'] as String?) ?? '',
      refreshToken: (data['refresh_token'] as String?) ?? '',
      userId: (user['id'] as String?) ?? '',
      email: (user['email'] as String?) ?? email.trim(),
    );
  }

  Future<SupabaseSession> refreshSession(SupabaseSession current) async {
    final data = await _request(
      method: 'POST',
      pathAndQuery: '/auth/v1/token?grant_type=refresh_token',
      body: {'refresh_token': current.refreshToken},
    );
    final user = (data['user'] as Map<String, dynamic>?) ?? const {};
    return SupabaseSession(
      accessToken: (data['access_token'] as String?) ?? current.accessToken,
      refreshToken: (data['refresh_token'] as String?) ?? current.refreshToken,
      userId: (user['id'] as String?) ?? current.userId,
      email: (user['email'] as String?) ?? current.email,
    );
  }

  /// Returns the cloud `shop_id` linked to this user, claiming [localShopId] if none exists.
  Future<String> ensureShopMembership({
    required SupabaseSession session,
    required String localShopId,
  }) async {
    final res = await _request(
      method: 'GET',
      pathAndQuery: '/rest/v1/shop_members?select=shop_id&limit=1',
      bearerToken: session.accessToken,
    );
    final items = (res['items'] as List?) ?? const [];
    if (items.isNotEmpty) {
      final first = items.first as Map<String, dynamic>;
      final existing = (first['shop_id'] as String?) ?? '';
      if (existing.isNotEmpty) return existing;
    }
    await _request(
      method: 'POST',
      pathAndQuery: '/rest/v1/shop_members',
      bearerToken: session.accessToken,
      body: {'user_id': session.userId, 'shop_id': localShopId},
      extraHeaders: {'Prefer': 'return=minimal'},
    );
    return localShopId;
  }

  /// Two-way delta sync: pushes local changes first, then pulls remote changes.
  Future<SyncReport> syncNow({
    required AppDatabase db,
    required SupabaseSession session,
    required String localShopId,
    required String? lastSyncedAt,
  }) async {
    final cloudShopId = await ensureShopMembership(
      session: session,
      localShopId: localShopId,
    );
    final startedAt = DateTime.now().toUtc().toIso8601String();
    var pushed = 0;
    var pulled = 0;

    // 1. PUSH local rows modified since cursor (parent -> child order)
    for (final t in _syncTables) {
      final rows = await _selectChangedLocal(
        db: db,
        table: t,
        lastSyncedAt: lastSyncedAt,
      );
      if (rows.isEmpty) continue;
      // Chunk pushes to stay well within PostgREST payload limits on free tier.
      for (var i = 0; i < rows.length; i += 100) {
        final end = (i + 100) < rows.length ? i + 100 : rows.length;
        final chunk = rows.sublist(i, end);
        await _request(
          method: 'POST',
          pathAndQuery: '/rest/v1/${t.name}?on_conflict=id',
          bearerToken: session.accessToken,
          body: chunk,
          extraHeaders: {
            'Prefer': 'resolution=merge-duplicates,return=minimal',
          },
        );
        pushed += chunk.length;
      }
    }

    // 2. PULL remote rows modified since cursor (parent -> child order)
    final remoteBatches = <(_SyncTable, List<Map<String, dynamic>>)>[];
    for (final t in _syncTables) {
      final cursorQuery = (lastSyncedAt == null || lastSyncedAt.isEmpty)
          ? ''
          : '&updated_at=gt.${Uri.encodeQueryComponent(lastSyncedAt)}';
      final res = await _request(
        method: 'GET',
        pathAndQuery:
            '/rest/v1/${t.name}?select=*$cursorQuery&order=updated_at.asc',
        bearerToken: session.accessToken,
      );
      final items = ((res['items'] as List?) ?? const [])
          .cast<Map<String, dynamic>>()
          .where(
            (r) =>
                !t.isSettings ||
                !_isLocalOnlySettingKey((r['key'] as String?) ?? ''),
          )
          .toList();
      if (items.isNotEmpty) {
        remoteBatches.add((t, items));
      }
    }

    if (remoteBatches.isNotEmpty) {
      await db.transaction(() async {
        for (final (table, rows) in remoteBatches) {
          for (final row in rows) {
            final applied = await _mergeRemoteRow(db, table, row);
            if (applied) pulled++;
          }
        }
      });
    }

    return SyncReport(
      shopId: cloudShopId,
      pushedCount: pushed,
      pulledCount: pulled,
      syncedAt: startedAt,
      tablesSynced: _syncTables.length,
    );
  }

  Future<List<Map<String, dynamic>>> _selectChangedLocal({
    required AppDatabase db,
    required _SyncTable table,
    required String? lastSyncedAt,
  }) async {
    final hasCursor = lastSyncedAt != null && lastSyncedAt.isNotEmpty;
    final rows = hasCursor
        ? await db
              .customSelect(
                'SELECT * FROM ${table.name} WHERE updated_at > ? ORDER BY updated_at ASC',
                variables: [Variable.withString(lastSyncedAt)],
              )
              .get()
        : await db
              .customSelect(
                'SELECT * FROM ${table.name} ORDER BY updated_at ASC',
              )
              .get();
    return rows
        .map((r) => Map<String, dynamic>.from(r.data))
        .where(
          (m) =>
              !table.isSettings ||
              !_isLocalOnlySettingKey((m['key'] as String?) ?? ''),
        )
        .toList();
  }

  Future<bool> _mergeRemoteRow(
    AppDatabase db,
    _SyncTable table,
    Map<String, dynamic> row,
  ) async {
    final id = row['id'] as String?;
    if (id == null || id.isEmpty) return false;

    final existing = await db
        .customSelect(
          'SELECT updated_at FROM ${table.name} WHERE id = ? LIMIT 1',
          variables: [Variable.withString(id)],
        )
        .get();

    if (existing.isNotEmpty) {
      if (table.appendOnly) return false;
      final localUpdated = existing.first.read<String>('updated_at');
      final remoteUpdated = (row['updated_at'] as String?) ?? '';
      if (remoteUpdated.compareTo(localUpdated) <= 0) return false;
    }

    final cols = row.keys.toList();
    final placeholders = List.filled(cols.length, '?').join(', ');
    final args = cols.map((k) => row[k]).toList();
    final verb = table.appendOnly ? 'INSERT OR IGNORE' : 'INSERT OR REPLACE';
    await db.customStatement(
      '$verb INTO ${table.name} (${cols.join(', ')}) VALUES ($placeholders)',
      args,
    );
    return true;
  }
}
