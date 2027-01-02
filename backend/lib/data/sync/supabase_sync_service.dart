/// Optional Supabase Free Tier delta sync service (pure Dart, zero extra deps).
/// Uses `dart:io` HttpClient against Supabase Auth + PostgREST with RLS isolation.
/// Offline-first: local encrypted SQLite remains primary; sync never blocks billing.
library;

import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Variable;

import '../database/app_database.dart';
import '../licensing/license_verifier.dart';

class SyncException implements Exception {
  const SyncException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;

  bool get isUnauthorized => statusCode == 401;
  bool get isForbidden => statusCode == 403;
  bool get isConflict => statusCode == 409;
  bool get isRetryable =>
      statusCode == null || statusCode! >= 500 || statusCode == 429;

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

class NegativeStockAlert {
  const NegativeStockAlert({
    required this.productId,
    required this.productName,
    required this.stockMilli,
    required this.invoiceNumbers,
  });

  final String productId;
  final String productName;
  final int stockMilli;
  final List<String> invoiceNumbers;
}

class SyncReport {
  const SyncReport({
    required this.shopId,
    required this.pushedCount,
    required this.pulledCount,
    required this.syncedAt,
    required this.tablesSynced,
    this.lastServerSeq = 0,
    this.negativeStockAlerts = const [],
    this.conflicts = const [],
  });

  final String shopId;
  final int pushedCount;
  final int pulledCount;
  final String syncedAt;
  final int tablesSynced;
  final int lastServerSeq;
  final List<NegativeStockAlert> negativeStockAlerts;
  final List<String> conflicts;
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
    key.startsWith('license_') ||
    key.startsWith('admin_recovery_') ||
    key == 'backup_folder';

class SupabaseSyncService {
  SupabaseSyncService({
    required this.projectUrl,
    this.anonKey = '',
    this.authBaseUrl = '',
    HttpClient? httpClient,
    this.retryBaseDelay = const Duration(milliseconds: 400),
  }) : _client = httpClient ?? HttpClient() {
    _client.connectionTimeout = const Duration(seconds: 15);
  }

  final String projectUrl;
  final String anonKey;
  final String authBaseUrl;
  final HttpClient _client;
  final Duration retryBaseDelay;

  String get _baseUrl {
    final trimmed = projectUrl.trim();
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  String get _resolvedAuthUrl {
    final explicit = authBaseUrl.trim();
    if (explicit.isNotEmpty) {
      return explicit.endsWith('/')
          ? explicit.substring(0, explicit.length - 1)
          : explicit;
    }
    if (_baseUrl.contains('.neon.tech')) return kDefaultNeonAuthUrl;
    return '';
  }

  bool get _isNeon => _resolvedAuthUrl.isNotEmpty;

  void close() => _client.close(force: false);

  Future<Map<String, dynamic>> _request({
    required String method,
    required String pathAndQuery,
    String? bearerToken,
    Object? body,
    Map<String, String> extraHeaders = const {},
  }) async {
    const maxAttempts = 3;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      try {
        final uri = Uri.parse('$_baseUrl$pathAndQuery');
        final req = await _client.openUrl(method, uri);
        if (anonKey.trim().isNotEmpty) {
          req.headers.set('apikey', anonKey.trim());
        }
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
          final err = SyncException(
            'Supabase HTTP ${res.statusCode}: $text',
            statusCode: res.statusCode,
          );
          if (err.isRetryable && attempt < maxAttempts - 1) {
            if (retryBaseDelay > Duration.zero) {
              await Future<void>.delayed(retryBaseDelay * (1 << attempt));
            }
            continue;
          }
          throw err;
        }
        if (text.trim().isEmpty) return <String, dynamic>{};
        final decoded = jsonDecode(text);
        if (decoded is Map<String, dynamic>) return decoded;
        return <String, dynamic>{'items': decoded};
      } on SyncException {
        rethrow;
      } on IOException catch (e) {
        if (attempt < maxAttempts - 1) {
          if (retryBaseDelay > Duration.zero) {
            await Future<void>.delayed(retryBaseDelay * (1 << attempt));
          }
          continue;
        }
        throw SyncException('Network error during sync: $e');
      }
    }
    throw const SyncException('Sync request failed after retries.');
  }

  Future<({int status, String body, HttpHeaders headers})> _authHttp({
    required String method,
    required String url,
    String? cookieHeader,
    Object? body,
  }) async {
    final req = await _client.openUrl(method, Uri.parse(url));
    req.headers.set('Content-Type', 'application/json');
    req.headers.set('Accept', 'application/json');
    req.headers.set('Origin', 'http://localhost:3000');
    if (cookieHeader != null && cookieHeader.isNotEmpty) {
      req.headers.set('Cookie', cookieHeader);
    }
    if (body != null) req.write(jsonEncode(body));
    final res = await req.close();
    return (
      status: res.statusCode,
      body: await utf8.decodeStream(res),
      headers: res.headers,
    );
  }

  Future<SupabaseSession> _neonAuthSession({
    required String path,
    required Map<String, dynamic> body,
    required String fallbackEmail,
  }) async {
    final res = await _authHttp(
      method: 'POST',
      url: '$_resolvedAuthUrl$path',
      body: body,
    );
    if (res.status < 200 || res.status >= 300) {
      throw SyncException(
        'Neon Auth HTTP ${res.status}: ${res.body}',
        statusCode: res.status,
      );
    }
    final data = res.body.trim().isEmpty
        ? <String, dynamic>{}
        : jsonDecode(res.body) as Map<String, dynamic>;
    final user = (data['user'] as Map<String, dynamic>?) ?? const {};
    final cookies = (res.headers[HttpHeaders.setCookieHeader] ?? const [])
        .map((c) => c.split(';').first.trim())
        .where((c) => c.isNotEmpty)
        .join('; ');
    var jwt = res.headers.value('set-auth-jwt') ?? '';
    if (jwt.isEmpty && cookies.isNotEmpty) {
      final tokRes = await _authHttp(
        method: 'GET',
        url: '$_resolvedAuthUrl/token',
        cookieHeader: cookies,
      );
      if (tokRes.status >= 200 && tokRes.status < 300) {
        final tokJson = jsonDecode(tokRes.body) as Map<String, dynamic>;
        jwt = (tokJson['token'] as String?) ?? '';
      }
    }
    if (jwt.isEmpty) {
      throw const SyncException(
        'Account created! Verify your email first, then Sign In.',
      );
    }
    return SupabaseSession(
      accessToken: jwt,
      refreshToken: cookies,
      userId: (user['id'] as String?) ?? '',
      email: (user['email'] as String?) ?? fallbackEmail,
    );
  }

  Future<SupabaseSession> signUp({
    required String email,
    required String password,
  }) async {
    if (_isNeon) {
      final clean = email.trim();
      return _neonAuthSession(
        path: '/sign-up/email',
        body: {
          'name': clean.split('@').first,
          'email': clean,
          'password': password,
        },
        fallbackEmail: clean,
      );
    }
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
    if (_isNeon) {
      final clean = email.trim();
      return _neonAuthSession(
        path: '/sign-in/email',
        body: {'email': clean, 'password': password},
        fallbackEmail: clean,
      );
    }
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
    if (_isNeon) {
      final tokRes = await _authHttp(
        method: 'GET',
        url: '$_resolvedAuthUrl/token',
        cookieHeader: current.refreshToken,
      );
      if (tokRes.status < 200 || tokRes.status >= 300) {
        throw SyncException(
          'Session expired (${tokRes.status}). Please sign in again.',
          statusCode: tokRes.status,
        );
      }
      final tokJson = jsonDecode(tokRes.body) as Map<String, dynamic>;
      final jwt = (tokJson['token'] as String?) ?? '';
      if (jwt.isEmpty) {
        throw const SyncException('Session expired. Please sign in again.');
      }
      return SupabaseSession(
        accessToken: jwt,
        refreshToken: current.refreshToken,
        userId: current.userId,
        email: current.email,
      );
    }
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
      pathAndQuery: '/rest/v1/rpc/claim_shop',
      bearerToken: session.accessToken,
      body: {'target_shop_id': localShopId},
    );
    return localShopId;
  }

  /// Revokes a staff member's cloud access immediately on the server (keeps old bills).
  Future<void> revokeShopMember({
    required SupabaseSession session,
    required String shopId,
    required String userId,
  }) async {
    await _request(
      method: 'POST',
      pathAndQuery: '/rest/v1/rpc/revoke_shop_member',
      bearerToken: session.accessToken,
      body: {'target_shop_id': shopId, 'target_user_id': userId},
    );
  }

  /// Two-way delta sync: pushes local outbox first, then pulls remote rows
  /// ordered by monotonic `server_seq > lastServerSeq` (never device clocks).
  Future<SyncReport> syncNow({
    required AppDatabase db,
    required SupabaseSession session,
    required String localShopId,
    required String? lastSyncedAt,
    int lastServerSeq = 0,
  }) async {
    final cloudShopId = await ensureShopMembership(
      session: session,
      localShopId: localShopId,
    );
    final startedAt = DateTime.now().toUtc().toIso8601String();
    var pushed = 0;
    var pulled = 0;
    final conflicts = <String>[];

    await _ensureOutboxTable(db);
    await _enqueuePendingChanges(db, lastSyncedAt);

    // 1a. PUSH parent tables from outbox, removing each batch only after server confirms.
    const pushParents = [
      'shops',
      'product_groups',
      'suppliers',
      'products',
      'customers',
      'templates',
    ];
    for (final name in pushParents) {
      final table = _syncTables.firstWhere((t) => t.name == name);
      final rows = await _selectPendingOutboxRows(db, table);
      if (rows.isEmpty) continue;
      for (var i = 0; i < rows.length; i += 100) {
        final end = (i + 100) < rows.length ? i + 100 : rows.length;
        final chunk = rows.sublist(i, end);
        await _request(
          method: 'POST',
          pathAndQuery: '/rest/v1/${table.name}?on_conflict=id',
          bearerToken: session.accessToken,
          body: chunk,
          extraHeaders: const {
            'Prefer': 'resolution=merge-duplicates,return=minimal',
          },
        );
        await _deleteOutboxIds(
          db,
          table.name,
          chunk.map((r) => r['id'] as String),
        );
        pushed += chunk.length;
      }
    }

    // 1b. PUSH each pending sale as one atomic RPC bundle (invoice + items + payments + stock_movements).
    // On 409 conflict, quarantine ONLY that sale and continue syncing unrelated records.
    final invTable = _syncTables.firstWhere((t) => t.name == 'invoices');
    final pendingInvoices = await _selectPendingOutboxRows(db, invTable);
    final quarantinedInvoiceIds = <String>{};
    for (final inv in pendingInvoices) {
      final invId = inv['id'] as String;
      final invNo = (inv['invoice_number'] as String?) ?? invId;
      final items = await db
          .customSelect(
            'SELECT * FROM invoice_items WHERE invoice_id = ?',
            variables: [Variable.withString(invId)],
          )
          .get();
      final payments = await db
          .customSelect(
            'SELECT * FROM payments WHERE invoice_id = ?',
            variables: [Variable.withString(invId)],
          )
          .get();
      final movements = await db
          .customSelect(
            "SELECT * FROM stock_movements WHERE ref_type = 'invoice' AND ref_id = ?",
            variables: [Variable.withString(invId)],
          )
          .get();
      final itemMaps = items
          .map((r) => Map<String, dynamic>.from(r.data))
          .toList();
      final payMaps = payments
          .map((r) => Map<String, dynamic>.from(r.data))
          .toList();
      final moveMaps = movements
          .map((r) => Map<String, dynamic>.from(r.data))
          .toList();

      try {
        await _request(
          method: 'POST',
          pathAndQuery: '/rest/v1/rpc/push_invoice_bundle',
          bearerToken: session.accessToken,
          body: {
            'p_invoice': inv,
            'p_items': itemMaps,
            'p_payments': payMaps,
            'p_movements': moveMaps,
          },
        );
        await _deleteOutboxIds(db, 'invoices', [invId]);
        await _deleteOutboxIds(
          db,
          'invoice_items',
          itemMaps.map((r) => r['id'] as String),
        );
        await _deleteOutboxIds(
          db,
          'payments',
          payMaps.map((r) => r['id'] as String),
        );
        await _deleteOutboxIds(
          db,
          'stock_movements',
          moveMaps.map((r) => r['id'] as String),
        );
        pushed += 1 + itemMaps.length + payMaps.length + moveMaps.length;
      } on SyncException catch (e) {
        if (!e.isConflict) rethrow;
        quarantinedInvoiceIds.add(invId);
        final reason =
            'Sync conflict on $invNo: duplicate invoice number already exists in cloud. '
            'Original bill kept locally; ask your CA how to correct a duplicate GST number.';
        await _quarantineOutboxEntry(
          db,
          entityType: 'invoices',
          entityId: invId,
          invoiceNumber: invNo,
          reason: reason,
        );
        for (final r in itemMaps) {
          await _quarantineOutboxEntry(
            db,
            entityType: 'invoice_items',
            entityId: r['id'] as String,
            invoiceNumber: invNo,
            reason: reason,
          );
        }
        for (final r in payMaps) {
          await _quarantineOutboxEntry(
            db,
            entityType: 'payments',
            entityId: r['id'] as String,
            invoiceNumber: invNo,
            reason: reason,
          );
        }
        for (final r in moveMaps) {
          await _quarantineOutboxEntry(
            db,
            entityType: 'stock_movements',
            entityId: r['id'] as String,
            invoiceNumber: invNo,
            reason: reason,
          );
        }
      }
    }

    // 1c. PUSH remaining non-invoice outbox tables.
    const pushTail = [
      'invoice_items',
      'payments',
      'purchases',
      'purchase_items',
      'stock_movements',
      'credit_notes',
      'debit_notes',
      'supplier_payments',
      'expenses',
      'settings',
    ];
    for (final name in pushTail) {
      final table = _syncTables.firstWhere((t) => t.name == name);
      final rows = await _selectPendingOutboxRows(db, table);
      if (rows.isEmpty) continue;
      for (var i = 0; i < rows.length; i += 100) {
        final end = (i + 100) < rows.length ? i + 100 : rows.length;
        final chunk = rows.sublist(i, end);
        await _request(
          method: 'POST',
          pathAndQuery: '/rest/v1/${table.name}?on_conflict=id',
          bearerToken: session.accessToken,
          body: chunk,
          extraHeaders: {
            'Prefer': table.appendOnly
                ? 'resolution=ignore-duplicates,return=minimal'
                : 'resolution=merge-duplicates,return=minimal',
          },
        );
        await _deleteOutboxIds(
          db,
          table.name,
          chunk.map((r) => r['id'] as String),
        );
        pushed += chunk.length;
      }
    }

    // 2. PULL remote rows with server_seq > lastServerSeq in ascending order, page by page.
    const pageSize = 200;
    var maxServerSeq = lastServerSeq;
    final remoteBatches = <(_SyncTable, List<Map<String, dynamic>>)>[];
    for (final t in _syncTables) {
      var pageCursor = lastServerSeq;
      final collected = <Map<String, dynamic>>[];
      while (true) {
        final res = await _request(
          method: 'GET',
          pathAndQuery:
              '/rest/v1/${t.name}?select=*&server_seq=gt.$pageCursor&order=server_seq.asc&limit=$pageSize',
          bearerToken: session.accessToken,
        );
        final page = ((res['items'] as List?) ?? const [])
            .cast<Map<String, dynamic>>();
        if (page.isEmpty) break;
        for (final r in page) {
          final seq = (r['server_seq'] as num?)?.toInt() ?? 0;
          if (seq > pageCursor) pageCursor = seq;
          if (seq > maxServerSeq) maxServerSeq = seq;
        }
        collected.addAll(
          page.where(
            (r) =>
                !t.isSettings ||
                !_isLocalOnlySettingKey((r['key'] as String?) ?? ''),
          ),
        );
        if (page.length < pageSize) break;
      }
      if (collected.isNotEmpty) {
        remoteBatches.add((t, collected));
      }
    }

    final byTable = <String, List<Map<String, dynamic>>>{
      for (final (table, rows) in remoteBatches) table.name: rows,
    };

    // 2a. Parent tables first
    const parentOrder = [
      'shops',
      'product_groups',
      'suppliers',
      'products',
      'customers',
      'templates',
    ];
    await db.transaction(() async {
      for (final name in parentOrder) {
        final rows = byTable[name];
        if (rows == null || rows.isEmpty) continue;
        final table = _syncTables.firstWhere((t) => t.name == name);
        for (final row in rows) {
          if (await _mergeRemoteRow(db, table, row)) pulled++;
        }
      }
    });

    // 2b. Sync each invoice with its items, payments, and stock movements atomically.
    final remoteInvoices = byTable['invoices'] ?? const [];
    final remoteItems = byTable['invoice_items'] ?? const [];
    final remotePayments = byTable['payments'] ?? const [];
    final remoteMoves = byTable['stock_movements'] ?? const [];
    final handledInvoiceIds = <String>{};
    final handledMoveIds = <String>{};

    final itemTable = _syncTables.firstWhere((t) => t.name == 'invoice_items');
    final payTable = _syncTables.firstWhere((t) => t.name == 'payments');
    final moveTable = _syncTables.firstWhere(
      (t) => t.name == 'stock_movements',
    );

    for (final inv in remoteInvoices) {
      final invId = (inv['id'] as String?) ?? '';
      if (invId.isEmpty) continue;
      handledInvoiceIds.add(invId);
      final items = remoteItems
          .where((r) => r['invoice_id'] == invId)
          .toList(growable: false);
      final pays = remotePayments
          .where((r) => r['invoice_id'] == invId)
          .toList(growable: false);
      final moves = remoteMoves
          .where((r) => r['ref_type'] == 'invoice' && r['ref_id'] == invId)
          .toList(growable: false);
      for (final m in moves) {
        final mid = m['id'] as String?;
        if (mid != null) handledMoveIds.add(mid);
      }

      try {
        var appliedInTx = 0;
        await db.transaction(() async {
          if (await _mergeRemoteRow(db, invTable, inv)) appliedInTx++;
          for (final r in items) {
            if (await _mergeRemoteRow(db, itemTable, r)) appliedInTx++;
          }
          for (final r in pays) {
            if (await _mergeRemoteRow(db, payTable, r)) appliedInTx++;
          }
          for (final r in moves) {
            if (await _mergeRemoteRow(db, moveTable, r)) appliedInTx++;
          }
        });
        pulled += appliedInTx;
      } catch (e) {
        final invNo = (inv['invoice_number'] as String?) ?? invId;
        conflicts.add(
          'Invoice $invNo conflict (rolled back invoice, items, payments & stock): $e',
        );
      }
    }

    // 2c. Remaining rows (leftover children for already-synced invoices, purchases, notes, etc.)
    const tailOrder = [
      'invoice_items',
      'payments',
      'purchases',
      'purchase_items',
      'stock_movements',
      'credit_notes',
      'debit_notes',
      'supplier_payments',
      'expenses',
      'settings',
    ];
    await db.transaction(() async {
      for (final name in tailOrder) {
        final rows = byTable[name];
        if (rows == null || rows.isEmpty) continue;
        final table = _syncTables.firstWhere((t) => t.name == name);
        for (final row in rows) {
          if ((name == 'invoice_items' || name == 'payments') &&
              handledInvoiceIds.contains(row['invoice_id'])) {
            continue;
          }
          if (name == 'stock_movements' && handledMoveIds.contains(row['id'])) {
            continue;
          }
          if (await _mergeRemoteRow(db, table, row)) pulled++;
        }
      }
    });

    final negativeAlerts = await _findNegativeStockAlerts(db);
    final quarantined = await listQuarantinedSales(db);
    for (final q in quarantined) {
      if (!conflicts.contains(q.conflictReason)) {
        conflicts.add(q.conflictReason);
      }
    }

    return SyncReport(
      shopId: cloudShopId,
      pushedCount: pushed,
      pulledCount: pulled,
      syncedAt: startedAt,
      tablesSynced: _syncTables.length,
      lastServerSeq: maxServerSeq,
      negativeStockAlerts: negativeAlerts,
      conflicts: conflicts,
    );
  }

  Future<List<NegativeStockAlert>> _findNegativeStockAlerts(
    AppDatabase db,
  ) async {
    final negProducts = await db
        .customSelect(
          'SELECT p.id, p.name, COALESCE(SUM(sm.qty_delta_milli), 0) AS stock_milli '
          'FROM products p '
          'LEFT JOIN stock_movements sm ON sm.product_id = p.id AND sm.deleted_at IS NULL '
          'WHERE p.deleted_at IS NULL '
          'GROUP BY p.id, p.name '
          'HAVING COALESCE(SUM(sm.qty_delta_milli), 0) < 0 '
          'ORDER BY stock_milli ASC, p.name ASC',
        )
        .get();
    final alerts = <NegativeStockAlert>[];
    for (final r in negProducts) {
      final pid = r.read<String>('id');
      final invRows = await db
          .customSelect(
            'SELECT DISTINCT i.invoice_number, i.created_at '
            'FROM invoices i '
            'JOIN invoice_items ii ON ii.invoice_id = i.id AND ii.deleted_at IS NULL '
            "WHERE ii.product_id = ? AND i.deleted_at IS NULL AND i.status != 'cancelled' "
            'ORDER BY i.created_at DESC LIMIT 10',
            variables: [Variable.withString(pid)],
          )
          .get();
      alerts.add(
        NegativeStockAlert(
          productId: pid,
          productName: r.read<String>('name'),
          stockMilli: r.read<int>('stock_milli'),
          invoiceNumbers: invRows
              .map((ir) => ir.read<String>('invoice_number'))
              .toList(growable: false),
        ),
      );
    }
    return alerts;
  }

  Future<void> _ensureOutboxTable(AppDatabase db) async {
    await db.customStatement(
      'CREATE TABLE IF NOT EXISTS sync_outbox ('
      'entity_type TEXT NOT NULL, '
      'entity_id TEXT NOT NULL, '
      "status TEXT NOT NULL DEFAULT 'pending', "
      "conflict_reason TEXT NOT NULL DEFAULT '', "
      "invoice_number TEXT NOT NULL DEFAULT '', "
      'created_at TEXT NOT NULL, '
      'updated_at TEXT NOT NULL, '
      'PRIMARY KEY (entity_type, entity_id)'
      ')',
    );
  }

  Future<void> _enqueuePendingChanges(
    AppDatabase db,
    String? lastSyncedAt,
  ) async {
    final now = DateTime.now().toUtc().toIso8601String();
    for (final t in _syncTables) {
      final rows = await _selectChangedLocal(
        db: db,
        table: t,
        lastSyncedAt: lastSyncedAt,
      );
      for (final r in rows) {
        final id = r['id'] as String?;
        if (id == null || id.isEmpty) continue;
        final invNo = (r['invoice_number'] as String?) ?? '';
        await db.customStatement(
          'INSERT INTO sync_outbox (entity_type, entity_id, status, invoice_number, created_at, updated_at) '
          "VALUES (?, ?, 'pending', ?, ?, ?) ON CONFLICT(entity_type, entity_id) DO NOTHING",
          [t.name, id, invNo, now, now],
        );
        // Never orphan an invoice child if the parent invoice's clock skewed behind lastSyncedAt.
        if (t.name == 'invoice_items' || t.name == 'payments') {
          final parentInvId = r['invoice_id'] as String?;
          if (parentInvId != null && parentInvId.isNotEmpty) {
            await db.customStatement(
              'INSERT INTO sync_outbox (entity_type, entity_id, status, invoice_number, created_at, updated_at) '
              "VALUES ('invoices', ?, 'pending', '', ?, ?) ON CONFLICT(entity_type, entity_id) DO NOTHING",
              [parentInvId, now, now],
            );
          }
        }
      }
    }
  }

  Future<List<Map<String, dynamic>>> _selectPendingOutboxRows(
    AppDatabase db,
    _SyncTable table,
  ) async {
    final rows = await db
        .customSelect(
          'SELECT t.* FROM ${table.name} t '
          'JOIN sync_outbox o ON o.entity_type = ? AND o.entity_id = t.id '
          "WHERE o.status = 'pending' ORDER BY t.updated_at ASC",
          variables: [Variable.withString(table.name)],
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

  Future<void> _deleteOutboxIds(
    AppDatabase db,
    String entityType,
    Iterable<String> ids,
  ) async {
    for (final id in ids) {
      await db.customStatement(
        'DELETE FROM sync_outbox WHERE entity_type = ? AND entity_id = ?',
        [entityType, id],
      );
    }
  }

  Future<void> _quarantineOutboxEntry(
    AppDatabase db, {
    required String entityType,
    required String entityId,
    required String invoiceNumber,
    required String reason,
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await db.customStatement(
      "UPDATE sync_outbox SET status = 'quarantined', conflict_reason = ?, "
      'invoice_number = ?, updated_at = ? '
      'WHERE entity_type = ? AND entity_id = ?',
      [reason, invoiceNumber, now, entityType, entityId],
    );
  }

  Future<
    List<({String invoiceId, String invoiceNumber, String conflictReason})>
  >
  listQuarantinedSales(AppDatabase db) async {
    await _ensureOutboxTable(db);
    final rows = await db
        .customSelect(
          'SELECT entity_id, invoice_number, conflict_reason FROM sync_outbox '
          "WHERE entity_type = 'invoices' AND status = 'quarantined' "
          'ORDER BY updated_at DESC',
        )
        .get();
    return rows
        .map(
          (r) => (
            invoiceId: r.read<String>('entity_id'),
            invoiceNumber: r.read<String>('invoice_number'),
            conflictReason: r.read<String>('conflict_reason'),
          ),
        )
        .toList();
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

    final cols = row.keys.where((k) => k != 'server_seq').toList();
    final placeholders = List.filled(cols.length, '?').join(', ');
    final args = <dynamic>[];
    for (final k in cols) {
      var val = row[k];
      if (k == 'created_by' && val is String && val.isNotEmpty) {
        final u = await db
            .customSelect(
              'SELECT 1 FROM users WHERE id = ? LIMIT 1',
              variables: [Variable.withString(val)],
            )
            .get();
        if (u.isEmpty) val = null;
      }
      args.add(val);
    }
    if (table.appendOnly) {
      await db.customStatement(
        'INSERT INTO ${table.name} (${cols.join(', ')}) VALUES ($placeholders) '
        'ON CONFLICT(id) DO NOTHING',
        args,
      );
    } else {
      final updates = cols
          .where((c) => c != 'id')
          .map((c) => '$c = excluded.$c')
          .join(', ');
      await db.customStatement(
        'INSERT INTO ${table.name} (${cols.join(', ')}) VALUES ($placeholders) '
        'ON CONFLICT(id) DO UPDATE SET $updates',
        args,
      );
    }
    return true;
  }
}
