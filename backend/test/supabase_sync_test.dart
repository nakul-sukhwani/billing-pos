import 'dart:convert';
import 'dart:io';

import 'package:shopbill_backend/shopbill_backend.dart';
import 'package:test/test.dart';

void main() {
  test(
    'SupabaseSyncService pushes deltas, skips local settings, and merges LWW/append-only',
    () async {
      final remoteTables = <String, List<Map<String, dynamic>>>{};
      final members = <Map<String, dynamic>>[];

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final path = req.uri.path;
        final bodyText = await utf8.decodeStream(req);
        req.response.headers.contentType = ContentType.json;

        if (path == '/auth/v1/token') {
          req.response.write(
            jsonEncode({
              'access_token': 'tok-123',
              'refresh_token': 'ref-456',
              'user': {'id': 'user-1', 'email': 'owner@shop.test'},
            }),
          );
        } else if (path == '/rest/v1/rpc/claim_shop') {
          final body = jsonDecode(bodyText) as Map<String, dynamic>;
          members.add({
            'user_id': 'user-1',
            'shop_id': body['target_shop_id'] as String,
          });
          req.response.statusCode = 200;
          req.response.write(jsonEncode(body['target_shop_id']));
        } else if (path == '/rest/v1/shop_members') {
          if (req.method == 'GET') {
            req.response.write(jsonEncode(members));
          } else {
            req.response.statusCode = 403;
            req.response.write(jsonEncode({'code': '42501'}));
          }
        } else if (path == '/rest/v1/rpc/push_invoice_bundle') {
          final payload = jsonDecode(bodyText) as Map<String, dynamic>;
          final inv = payload['p_invoice'] as Map<String, dynamic>;
          final invNo = inv['invoice_number'] as String;
          final invId = inv['id'] as String;
          final invList = remoteTables.putIfAbsent('invoices', () => []);
          final dup = invList.any(
            (e) => e['invoice_number'] == invNo && e['id'] != invId,
          );
          if (dup) {
            req.response.statusCode = 409;
            req.response.write(
              jsonEncode({
                'code': '23505',
                'message': 'duplicate invoice_number',
              }),
            );
          } else {
            if (!invList.any((e) => e['id'] == invId)) invList.add(inv);
            for (final tName in const [
              'invoice_items',
              'payments',
              'stock_movements',
            ]) {
              final key = tName == 'invoice_items'
                  ? 'p_items'
                  : (tName == 'payments' ? 'p_payments' : 'p_movements');
              final list = remoteTables.putIfAbsent(tName, () => []);
              for (final r
                  in ((payload[key] as List?) ?? const [])
                      .cast<Map<String, dynamic>>()) {
                if (!list.any((e) => e['id'] == r['id'])) list.add(r);
              }
            }
            req.response.statusCode = 200;
          }
        } else if (path.startsWith('/rest/v1/')) {
          final table = path.substring('/rest/v1/'.length);
          if (req.method == 'POST') {
            final rows = (jsonDecode(bodyText) as List)
                .cast<Map<String, dynamic>>();
            final list = remoteTables.putIfAbsent(table, () => []);
            for (final r in rows) {
              final idx = list.indexWhere((e) => e['id'] == r['id']);
              if (idx >= 0) {
                final existingTs = (list[idx]['updated_at'] as String?) ?? '';
                final incomingTs = (r['updated_at'] as String?) ?? '';
                if (existingTs.compareTo(incomingTs) > 0) continue;
                list[idx] = r;
              } else {
                list.add(r);
              }
            }
            req.response.statusCode = 201;
          } else {
            req.response.write(jsonEncode(remoteTables[table] ?? const []));
          }
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      final db = AppDatabase.inMemoryForTests();
      final store = ShopBillStore(db: db, deviceId: 'DEV-PC');
      final svc = SupabaseSyncService(
        projectUrl: 'http://127.0.0.1:${server.port}',
        anonKey: 'anon-test',
      );

      try {
        final admin = await store.registerInitialAdmin(
          shopName: 'Sync Shop',
          username: 'admin',
          fullName: 'Owner',
          password: 'StrongPassword123',
        );
        await store.setSetting(
          'supabase_url',
          'http://secret-local-should-not-push',
        );
        await store.setSetting('backup_folder', '/home/user/backups');
        await store.setSetting('price_round_mode', 'round_up_5');

        final prod = await store.upsertProduct(
          actor: admin,
          product: Product(
            id: '',
            shopId: admin.shopId,
            name: 'Cotton Kurta',
            hsnCode: '6204',
            gstRateBps: 500,
            mrpPaise: 90000,
            costPricePaise: 50000,
            sellingPricePaise: 70000,
          ),
        );

        // Seed a newer remote product update to verify LWW pull merge.
        remoteTables['products'] = [
          {
            'id': prod.id,
            'shop_id': admin.shopId,
            'group_id': null,
            'supplier_id': null,
            'name': 'Cotton Kurta Updated',
            'name_hi': '',
            'barcode': prod.barcode,
            'sku': '',
            'category': 'General',
            'unit': 'PCS',
            'size': '',
            'hsn_code': '6204',
            'gst_rate_bps': 500,
            'mrp_paise': 90000,
            'cost_price_paise': 50000,
            'selling_price_paise': 75000,
            'margin_bps': 5000,
            'tax_inclusive': 1,
            'low_stock_threshold': 5,
            'image_path': '',
            'is_active': 1,
            'created_at': '2026-01-01T00:00:00.000Z',
            'updated_at': '2099-01-01T00:00:00.000Z',
            'deleted_at': null,
            'device_id': 'DEV-MB',
          },
        ];

        final session = await svc.signIn(
          email: 'owner@shop.test',
          password: 'pw',
        );
        expect(session.accessToken, 'tok-123');

        final report = await svc.syncNow(
          db: db,
          session: session,
          localShopId: admin.shopId,
          lastSyncedAt: null,
        );
        expect(report.shopId, admin.shopId);
        expect(report.pushedCount, greaterThan(0));
        expect(report.pulledCount, greaterThanOrEqualTo(1));

        // Verify local-only settings never pushed
        final pushedKeys = (remoteTables['settings'] ?? const [])
            .map((e) => e['key'] as String)
            .toSet();
        expect(pushedKeys, contains('price_round_mode'));
        expect(pushedKeys, isNot(contains('supabase_url')));
        expect(pushedKeys, isNot(contains('backup_folder')));

        // Verify newer remote product won via LWW
        final after = (await store.listProducts(query: 'Cotton Kurta')).single;
        expect(after.name, 'Cotton Kurta Updated');
        expect(after.sellingPricePaise, 75000);
      } finally {
        svc.close();
        await db.close();
        await server.close(force: true);
      }
    },
  );

  test(
    'Two offline devices selling last item produce -1000 stock with NegativeStockAlert & both invoice numbers, and duplicate invoice_number rolls back atomically',
    () async {
      // 1. Setup Device A with 1 saree in stock (opening +1000) and sell it.
      final dbA = AppDatabase.inMemoryForTests();
      final dbB = AppDatabase.inMemoryForTests();
      final storeA = ShopBillStore(db: dbA, deviceId: 'DEV-A', seriesCode: 'A');
      final storeB = ShopBillStore(db: dbB, deviceId: 'DEV-B', seriesCode: 'B');

      final remoteTables = <String, List<Map<String, dynamic>>>{};
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final path = req.uri.path;
        final bodyText = await utf8.decodeStream(req);
        req.response.headers.contentType = ContentType.json;
        if (path == '/rest/v1/shop_members') {
          if (req.method == 'GET') {
            req.response.write(
              jsonEncode([
                {'shop_id': 'shop-1'},
              ]),
            );
          } else {
            req.response.statusCode = 201;
          }
        } else if (path == '/rest/v1/rpc/push_invoice_bundle') {
          final payload = jsonDecode(bodyText) as Map<String, dynamic>;
          final inv = payload['p_invoice'] as Map<String, dynamic>;
          final invNo = inv['invoice_number'] as String;
          final invId = inv['id'] as String;
          final invList = remoteTables.putIfAbsent('invoices', () => []);
          final dup = invList.any(
            (e) => e['invoice_number'] == invNo && e['id'] != invId,
          );
          if (dup) {
            req.response.statusCode = 409;
            req.response.write(
              jsonEncode({
                'code': '23505',
                'message': 'duplicate invoice_number',
              }),
            );
          } else {
            if (!invList.any((e) => e['id'] == invId)) invList.add(inv);
            for (final tName in const [
              'invoice_items',
              'payments',
              'stock_movements',
            ]) {
              final key = tName == 'invoice_items'
                  ? 'p_items'
                  : (tName == 'payments' ? 'p_payments' : 'p_movements');
              final list = remoteTables.putIfAbsent(tName, () => []);
              for (final r
                  in ((payload[key] as List?) ?? const [])
                      .cast<Map<String, dynamic>>()) {
                if (!list.any((e) => e['id'] == r['id'])) list.add(r);
              }
            }
            req.response.statusCode = 200;
          }
        } else if (path.startsWith('/rest/v1/')) {
          final table = path.substring('/rest/v1/'.length);
          if (req.method == 'POST') {
            final rows = (jsonDecode(bodyText) as List)
                .cast<Map<String, dynamic>>();
            final list = remoteTables.putIfAbsent(table, () => []);
            for (final r in rows) {
              if (!list.any((e) => e['id'] == r['id'])) {
                list.add(r);
              }
            }
            req.response.statusCode = 201;
          } else {
            req.response.write(jsonEncode(remoteTables[table] ?? const []));
          }
        }
        await req.response.close();
      });

      final svc = SupabaseSyncService(
        projectUrl: 'http://127.0.0.1:${server.port}',
        anonKey: 'anon-test',
      );
      const session = SupabaseSession(
        accessToken: 'tok-1',
        refreshToken: 'ref-1',
        userId: 'u-1',
        email: 'owner@shop.test',
      );

      try {
        final adminA = await storeA.registerInitialAdmin(
          shopName: 'Saree Palace',
          username: 'admin',
          fullName: 'Owner',
          password: 'StrongPassword123',
        );
        final saree = await storeA.upsertProduct(
          actor: adminA,
          product: Product(
            id: '',
            shopId: adminA.shopId,
            name: 'Banarasi Saree',
            hsnCode: '5007',
            gstRateBps: 500,
            mrpPaise: 500000,
            costPricePaise: 300000,
            sellingPricePaise: 450000,
          ),
          openingStockMilli: 1000,
        );
        // Sync initial state (shop + saree + opening +1000) to Device B.
        await svc.syncNow(
          db: dbA,
          session: session,
          localShopId: adminA.shopId,
          lastSyncedAt: null,
        );
        await svc.syncNow(
          db: dbB,
          session: session,
          localShopId: adminA.shopId,
          lastSyncedAt: null,
        );
        // Simulate restored/local admin user on Device B.
        await dbB.customStatement(
          'INSERT INTO users (id, shop_id, username, full_name, role, password_hash, password_salt, created_at, updated_at, device_id) '
          "VALUES (?, ?, 'admin_b', 'Owner B', 'admin', 'h', 's', '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z', 'DEV-B')",
          [adminA.id, adminA.shopId],
        );

        // Both devices go offline and each sells 1 saree.
        final invA = await storeA.saveInvoice(
          actor: adminA,
          cart: [CartLineDraft(product: saree, qtyMilli: 1000)],
          docMode: DocMode.taxInvoice,
          supplyType: SupplyType.intra,
          paidPaise: 450000,
        );
        final invB = await storeB.saveInvoice(
          actor: adminA,
          cart: [CartLineDraft(product: saree, qtyMilli: 1000)],
          docMode: DocMode.taxInvoice,
          supplyType: SupplyType.intra,
          paidPaise: 450000,
        );

        // Push A, then sync B, then sync A -> both devices see -1000 & alert with both invoices.
        await svc.syncNow(
          db: dbA,
          session: session,
          localShopId: adminA.shopId,
          lastSyncedAt: null,
        );
        final repB = await svc.syncNow(
          db: dbB,
          session: session,
          localShopId: adminA.shopId,
          lastSyncedAt: null,
        );
        final repA = await svc.syncNow(
          db: dbA,
          session: session,
          localShopId: adminA.shopId,
          lastSyncedAt: null,
        );

        final sareeA = (await storeA.listProducts(query: 'Banarasi')).single;
        final sareeB = (await storeB.listProducts(query: 'Banarasi')).single;
        expect(sareeA.stockMilli, -1000);
        expect(sareeB.stockMilli, -1000);
        expect(repA.negativeStockAlerts.length, 1);
        expect(repB.negativeStockAlerts.length, 1);
        expect(
          repA.negativeStockAlerts.first.invoiceNumbers,
          containsAll([invA.invoiceNumber, invB.invoiceNumber]),
        );

        // 2. Inject a duplicate invoice_number with a different UUID -> entire bundle rolls back!
        final conflictInvId = 'inv-conflict-1';
        remoteTables['invoices']!.add({
          ...remoteTables['invoices']!.first,
          'id': conflictInvId,
          'invoice_number': invA.invoiceNumber, // duplicate!
          'updated_at': '2099-01-01T00:00:00.000Z',
        });
        remoteTables['stock_movements']!.add({
          'id': 'sm-conflict-1',
          'shop_id': adminA.shopId,
          'product_id': saree.id,
          'variant_id': null,
          'movement_type': 'sale',
          'qty_delta_milli': -1000,
          'unit_cost_paise': 300000,
          'ref_type': 'invoice',
          'ref_id': conflictInvId,
          'note': 'Should roll back with invoice',
          'created_by': adminA.id,
          'created_at': '2099-01-01T00:00:00.000Z',
          'updated_at': '2099-01-01T00:00:00.000Z',
          'device_id': 'DEV-ROGUE',
        });

        final repConflict = await svc.syncNow(
          db: dbA,
          session: session,
          localShopId: adminA.shopId,
          lastSyncedAt: null,
        );
        expect(repConflict.conflicts, isNotEmpty);
        // Stock on Device A must NOT drop to -2000 because the conflict rolled back atomically!
        final afterConflict = (await storeA.listProducts(
          query: 'Banarasi',
        )).single;
        expect(afterConflict.stockMilli, -1000);
      } finally {
        svc.close();
        await dbA.close();
        await dbB.close();
        await server.close(force: true);
      }
    },
  );

  test(
    'Push quarantines only duplicate invoice (409), pushes normal bill, pulls other device data, and retries 500s',
    () async {
      final db = AppDatabase.inMemoryForTests();
      final store = ShopBillStore(db: db, deviceId: 'DEV-A', seriesCode: 'A');
      final remoteTables = <String, List<Map<String, dynamic>>>{};
      var rpcAttemptsForDup = 0;
      var getCustomersAttempts = 0;

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final path = req.uri.path;
        final bodyText = await utf8.decodeStream(req);
        req.response.headers.contentType = ContentType.json;

        if (path == '/rest/v1/shop_members') {
          if (req.method == 'GET') {
            req.response.write(
              jsonEncode([
                {'shop_id': 'shop-1'},
              ]),
            );
          } else {
            req.response.statusCode = 201;
          }
        } else if (path == '/rest/v1/rpc/push_invoice_bundle') {
          final payload = jsonDecode(bodyText) as Map<String, dynamic>;
          final inv = payload['p_invoice'] as Map<String, dynamic>;
          final invNo = inv['invoice_number'] as String;
          final invId = inv['id'] as String;
          final invList = remoteTables.putIfAbsent('invoices', () => []);
          if (invList.any(
            (e) => e['invoice_number'] == invNo && e['id'] != invId,
          )) {
            rpcAttemptsForDup++;
            req.response.statusCode = 409;
            req.response.write(jsonEncode({'code': '23505'}));
          } else {
            if (!invList.any((e) => e['id'] == invId)) invList.add(inv);
            req.response.statusCode = 200;
          }
        } else if (path.startsWith('/rest/v1/')) {
          final table = path.substring('/rest/v1/'.length);
          if (req.method == 'GET' &&
              table == 'customers' &&
              getCustomersAttempts++ == 0) {
            req.response.statusCode = 500;
            req.response.write('transient error');
          } else if (req.method == 'POST') {
            final rows = (jsonDecode(bodyText) as List)
                .cast<Map<String, dynamic>>();
            final list = remoteTables.putIfAbsent(table, () => []);
            for (final r in rows) {
              if (!list.any((e) => e['id'] == r['id'])) list.add(r);
            }
            req.response.statusCode = 201;
          } else {
            req.response.write(jsonEncode(remoteTables[table] ?? const []));
          }
        }
        await req.response.close();
      });

      final svc = SupabaseSyncService(
        projectUrl: 'http://127.0.0.1:${server.port}',
        anonKey: 'anon-test',
        retryBaseDelay: Duration.zero,
      );
      const session = SupabaseSession(
        accessToken: 'tok-1',
        refreshToken: 'ref-1',
        userId: 'u-1',
        email: 'owner@shop.test',
      );

      try {
        final admin = await store.registerInitialAdmin(
          shopName: 'Outbox Shop',
          username: 'admin',
          fullName: 'Owner',
          password: 'StrongPassword123',
        );
        final prod = await store.upsertProduct(
          actor: admin,
          product: Product(
            id: '',
            shopId: admin.shopId,
            name: 'Silk Dupatta',
            hsnCode: '5007',
            gstRateBps: 500,
            mrpPaise: 50000,
            costPricePaise: 30000,
            sellingPricePaise: 45000,
          ),
          openingStockMilli: 5000,
        );

        remoteTables['invoices'] = [
          {
            'id': 'remote-existing-1',
            'shop_id': admin.shopId,
            'invoice_number': 'PCA-2627-00001',
            'invoice_seq': 1,
            'financial_year': '2627',
            'doc_type': 'tax_invoice',
            'supply_type': 'intra',
            'place_of_supply': '09-Uttar Pradesh',
            'invoice_date': '2026-12-25',
            'customer_id': null,
            'customer_name_snapshot': 'Cloud Buyer',
            'customer_phone_snapshot': '',
            'customer_gstin_snapshot': '',
            'subtotal_paise': 45000,
            'item_discount_paise': 0,
            'bill_discount_type': 'amount',
            'bill_discount_value': 0,
            'bill_discount_paise': 0,
            'taxable_total_paise': 42857,
            'cgst_paise': 1071,
            'sgst_paise': 1072,
            'igst_paise': 0,
            'round_off_paise': 0,
            'grand_total_paise': 45000,
            'paid_paise': 45000,
            'due_paise': 0,
            'payment_status': 'paid',
            'status': 'active',
            'cancel_reason': '',
            'terms_snapshot': '',
            'notes': '',
            'template_id': null,
            'template_version': 1,
            'template_snapshot_json': '{}',
            'created_by': null,
            'created_at': '2026-12-25T00:00:00Z',
            'updated_at': '2026-12-25T00:00:00Z',
            'deleted_at': null,
            'device_id': 'DEV-OLD',
          },
        ];
        remoteTables['customers'] = [
          {
            'id': 'cust-remote-1',
            'shop_id': admin.shopId,
            'name': 'Other Device Customer',
            'phone': '9999999999',
            'gstin': '',
            'address': '',
            'state_code': '09',
            'consent_given': 0,
            'notes': '',
            'created_at': '2026-12-25T00:00:00Z',
            'updated_at': '2026-12-25T00:00:00Z',
            'deleted_at': null,
            'device_id': 'DEV-B',
          },
        ];

        final dupBill = await store.saveInvoice(
          actor: admin,
          cart: [CartLineDraft(product: prod, qtyMilli: 1000)],
          docMode: DocMode.taxInvoice,
          supplyType: SupplyType.intra,
          paidPaise: 45000,
        );
        final okBill = await store.saveInvoice(
          actor: admin,
          cart: [CartLineDraft(product: prod, qtyMilli: 1000)],
          docMode: DocMode.taxInvoice,
          supplyType: SupplyType.intra,
          paidPaise: 45000,
        );

        final report = await svc.syncNow(
          db: db,
          session: session,
          localShopId: admin.shopId,
          lastSyncedAt: null,
        );

        expect(
          remoteTables['invoices']!.any((e) => e['id'] == okBill.id),
          isTrue,
        );
        expect(
          remoteTables['invoices']!.any((e) => e['id'] == dupBill.id),
          isFalse,
        );
        expect(
          (await store.listCustomers()).any((c) => c.id == 'cust-remote-1'),
          isTrue,
        );

        expect(
          (await store.getInvoiceById(dupBill.id))?.invoiceNumber,
          dupBill.invoiceNumber,
        );
        final quarantined = await svc.listQuarantinedSales(db);
        expect(quarantined.length, 1);
        expect(quarantined.first.invoiceNumber, dupBill.invoiceNumber);
        expect(report.conflicts, isNotEmpty);
        expect(rpcAttemptsForDup, 1);

        await svc.syncNow(
          db: db,
          session: session,
          localShopId: admin.shopId,
          lastSyncedAt: report.syncedAt,
          lastServerSeq: report.lastServerSeq,
        );
        expect(rpcAttemptsForDup, 1);
      } finally {
        svc.close();
        await db.close();
        await server.close(force: true);
      }
    },
  );

  test(
    'server_seq pull cursor delivers 10:00 offline bill uploaded at 12:00 after B synced at 11:00, even with clock 1 day behind',
    () async {
      final dbA = AppDatabase.inMemoryForTests();
      final dbB = AppDatabase.inMemoryForTests();
      final storeA = ShopBillStore(db: dbA, deviceId: 'DEV-A', seriesCode: 'A');
      final storeB = ShopBillStore(db: dbB, deviceId: 'DEV-B', seriesCode: 'B');

      final remoteTables = <String, List<Map<String, dynamic>>>{};
      var serverSeq = 0;

      Map<String, dynamic> stamp(Map<String, dynamic> row) => {
        ...row,
        'server_seq': ++serverSeq,
      };

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final path = req.uri.path;
        final bodyText = await utf8.decodeStream(req);
        req.response.headers.contentType = ContentType.json;

        if (path == '/rest/v1/shop_members') {
          if (req.method == 'GET') {
            req.response.write(
              jsonEncode([
                {'shop_id': 'shop-1'},
              ]),
            );
          } else {
            req.response.statusCode = 201;
          }
        } else if (path == '/rest/v1/rpc/push_invoice_bundle') {
          final payload = jsonDecode(bodyText) as Map<String, dynamic>;
          final inv = payload['p_invoice'] as Map<String, dynamic>;
          final invId = inv['id'] as String;
          final invList = remoteTables.putIfAbsent('invoices', () => []);
          if (!invList.any((e) => e['id'] == invId)) invList.add(stamp(inv));
          for (final tName in const [
            'invoice_items',
            'payments',
            'stock_movements',
          ]) {
            final key = tName == 'invoice_items'
                ? 'p_items'
                : (tName == 'payments' ? 'p_payments' : 'p_movements');
            final list = remoteTables.putIfAbsent(tName, () => []);
            for (final r
                in ((payload[key] as List?) ?? const [])
                    .cast<Map<String, dynamic>>()) {
              if (!list.any((e) => e['id'] == r['id'])) list.add(stamp(r));
            }
          }
          req.response.statusCode = 200;
        } else if (path.startsWith('/rest/v1/')) {
          final table = path.substring('/rest/v1/'.length);
          if (req.method == 'POST') {
            final rows = (jsonDecode(bodyText) as List)
                .cast<Map<String, dynamic>>();
            final list = remoteTables.putIfAbsent(table, () => []);
            for (final r in rows) {
              if (!list.any((e) => e['id'] == r['id'])) list.add(stamp(r));
            }
            req.response.statusCode = 201;
          } else {
            final seqParam = req.uri.queryParameters['server_seq'] ?? 'gt.0';
            final gt = int.tryParse(seqParam.replaceFirst('gt.', '')) ?? 0;
            final rows =
                (remoteTables[table] ?? const [])
                    .where((r) => ((r['server_seq'] as int?) ?? 0) > gt)
                    .toList()
                  ..sort(
                    (a, b) => (a['server_seq'] as int).compareTo(
                      b['server_seq'] as int,
                    ),
                  );
            req.response.write(jsonEncode(rows));
          }
        }
        await req.response.close();
      });

      final svc = SupabaseSyncService(
        projectUrl: 'http://127.0.0.1:${server.port}',
        anonKey: 'anon-test',
        retryBaseDelay: Duration.zero,
      );
      const session = SupabaseSession(
        accessToken: 'tok-1',
        refreshToken: 'ref-1',
        userId: 'u-1',
        email: 'owner@shop.test',
      );

      try {
        final adminA = await storeA.registerInitialAdmin(
          shopName: 'Clock Skew Shop',
          username: 'admin',
          fullName: 'Owner',
          password: 'StrongPassword123',
        );
        final prod = await storeA.upsertProduct(
          actor: adminA,
          product: Product(
            id: '',
            shopId: adminA.shopId,
            name: 'Zari Saree',
            hsnCode: '5007',
            gstRateBps: 500,
            mrpPaise: 500000,
            costPricePaise: 300000,
            sellingPricePaise: 450000,
          ),
          openingStockMilli: 5000,
        );

        // Initial sync A -> B.
        final initA = await svc.syncNow(
          db: dbA,
          session: session,
          localShopId: adminA.shopId,
          lastSyncedAt: null,
          lastServerSeq: 0,
        );
        var bSeq = (await svc.syncNow(
          db: dbB,
          session: session,
          localShopId: adminA.shopId,
          lastSyncedAt: null,
          lastServerSeq: 0,
        )).lastServerSeq;

        // 10:00: Device A creates Bill 1 offline (set updated_at explicitly to 10:00).
        final bill10am = await storeA.saveInvoice(
          actor: adminA,
          cart: [CartLineDraft(product: prod, qtyMilli: 1000)],
          docMode: DocMode.taxInvoice,
          supplyType: SupplyType.intra,
          paidPaise: 450000,
        );
        await dbA.customStatement(
          "UPDATE invoices SET updated_at = '2026-12-25T10:00:00Z' WHERE id = ?",
          [bill10am.id],
        );

        // 11:00: Device B syncs (before A uploads) -> advances B's clock cursor to 11:00.
        final bSync11am = await svc.syncNow(
          db: dbB,
          session: session,
          localShopId: adminA.shopId,
          lastSyncedAt: '2026-12-25T11:00:00Z',
          lastServerSeq: bSeq,
        );
        bSeq = bSync11am.lastServerSeq;

        // 12:00: Device A uploads the 10:00 bill.
        await svc.syncNow(
          db: dbA,
          session: session,
          localShopId: adminA.shopId,
          lastSyncedAt: initA.syncedAt,
          lastServerSeq: initA.lastServerSeq,
        );

        // Device B syncs again -> MUST receive the 10:00 bill!
        final bAfter12 = await svc.syncNow(
          db: dbB,
          session: session,
          localShopId: adminA.shopId,
          lastSyncedAt: '2026-12-25T11:00:00Z',
          lastServerSeq: bSeq,
        );
        bSeq = bAfter12.lastServerSeq;
        expect(await storeB.getInvoiceById(bill10am.id), isNotNull);

        // Case 2: Device A's clock is 1 day behind (2026-12-24). Bill still arrives on B!
        final billDayBehind = await storeA.saveInvoice(
          actor: adminA,
          cart: [CartLineDraft(product: prod, qtyMilli: 1000)],
          docMode: DocMode.taxInvoice,
          supplyType: SupplyType.intra,
          paidPaise: 450000,
        );
        await dbA.customStatement(
          "UPDATE invoices SET updated_at = '2026-12-24T09:00:00Z' WHERE id = ?",
          [billDayBehind.id],
        );

        await svc.syncNow(
          db: dbA,
          session: session,
          localShopId: adminA.shopId,
          lastSyncedAt: '2026-12-24T08:00:00Z',
          lastServerSeq: initA.lastServerSeq,
        );
        await svc.syncNow(
          db: dbB,
          session: session,
          localShopId: adminA.shopId,
          lastSyncedAt: '2026-12-25T12:05:00Z',
          lastServerSeq: bSeq,
        );
        expect(await storeB.getInvoiceById(billDayBehind.id), isNotNull);
      } finally {
        svc.close();
        await dbA.close();
        await dbB.close();
        await server.close(force: true);
      }
    },
  );

  test(
    'deactivateUser blocks removed cashier login while keeping historical bill link, and revokeShopMember calls RPC',
    () async {
      final db = AppDatabase.inMemoryForTests();
      final store = ShopBillStore(db: db, deviceId: 'DEV-1');
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      String? revokedUser;
      String? revokedShop;
      server.listen((req) async {
        final body =
            jsonDecode(await utf8.decodeStream(req)) as Map<String, dynamic>;
        req.response.headers.contentType = ContentType.json;
        if (req.uri.path == '/rest/v1/rpc/revoke_shop_member') {
          revokedShop = body['target_shop_id'] as String?;
          revokedUser = body['target_user_id'] as String?;
          req.response.statusCode = 200;
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });
      final svc = SupabaseSyncService(
        projectUrl: 'http://127.0.0.1:${server.port}',
        anonKey: 'anon-test',
        retryBaseDelay: Duration.zero,
      );
      try {
        final admin = await store.registerInitialAdmin(
          shopName: 'Staff Shop',
          username: 'owner',
          fullName: 'Owner',
          password: 'OwnerPassword123',
        );
        final cashier = await store.createUser(
          actor: admin,
          username: 'raju',
          fullName: 'Raju Cashier',
          role: UserRole.cashier,
          password: 'CashierPassword123',
        );
        final prod = await store.upsertProduct(
          actor: admin,
          product: Product(
            id: '',
            shopId: admin.shopId,
            name: 'Shirt',
            hsnCode: '6205',
            gstRateBps: 500,
            mrpPaise: 50000,
            costPricePaise: 30000,
            sellingPricePaise: 45000,
          ),
          openingStockMilli: 2000,
        );
        final inv = await store.saveInvoice(
          actor: cashier,
          cart: [CartLineDraft(product: prod, qtyMilli: 1000)],
          docMode: DocMode.taxInvoice,
          supplyType: SupplyType.intra,
          paidPaise: 45000,
        );

        await expectLater(
          store.deactivateUser(actor: admin, userId: admin.id),
          throwsArgumentError,
        );
        await store.deactivateUser(actor: admin, userId: cashier.id);

        await expectLater(
          store.login(username: 'raju', password: 'CashierPassword123'),
          throwsA(isA<Object>()),
        );
        final users = await store.listUsers();
        final rajuRow = users.firstWhere((u) => u.id == cashier.id);
        expect(rajuRow.isActive, isFalse);
        expect(rajuRow.fullName, 'Raju Cashier');
        expect((await store.getInvoiceById(inv.id)), isNotNull);

        await svc.revokeShopMember(
          session: const SupabaseSession(
            accessToken: 'owner-jwt',
            refreshToken: 'ref',
            userId: 'owner-uid',
            email: 'owner@shop.test',
          ),
          shopId: admin.shopId,
          userId: 'cashier-uid',
        );
        expect(revokedShop, admin.shopId);
        expect(revokedUser, 'cashier-uid');
      } finally {
        svc.close();
        await db.close();
        await server.close(force: true);
      }
    },
  );
}
