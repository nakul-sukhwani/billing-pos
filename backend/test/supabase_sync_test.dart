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
        } else if (path == '/rest/v1/shop_members') {
          if (req.method == 'GET') {
            req.response.write(jsonEncode(members));
          } else {
            members.add(jsonDecode(bodyText) as Map<String, dynamic>);
            req.response.statusCode = 201;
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
}
