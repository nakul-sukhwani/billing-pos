import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopbill_app/features/products/product_import_dialog.dart';
import 'package:shopbill_app/state/app_providers.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

void main() {
  test(
    'compute(parseProductFileInIsolate) parses CSV in a separate isolate',
    () async {
      final tmp = Directory.systemTemp.createTempSync('sb_imp_iso_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final csv = File('${tmp.path}/sample.csv')
        ..writeAsStringSync(
          'name,group,brand,print_name,hsn_code,gst_percent,cost_price,selling_price,mrp\n'
          'Banarasi Saree,SAREES,MATANGI,Banarasi,5407,5,1000,1999,2499\n',
        );
      final sheet = await compute(parseProductFileInIsolate, (
        path: csv.path,
        name: 'sample.csv',
      ));
      expect(sheet.rows.length, 1);
      expect(sheet.rows.first.name, 'Banarasi Saree');
      expect(sheet.rows.first.brand, 'MATANGI');
      expect(sheet.rows.first.printName, 'Banarasi');
    },
  );

  testWidgets('ProductImportDialog handles very long error without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = AppDatabase.inMemoryForTests();
    addTearDown(db.close);
    final store = ShopBillStore(db: db, deviceId: 'DEV-UI', seriesCode: 'A');
    final admin = (await tester.runAsync(
      () => store.registerInitialAdmin(
        shopName: 'Test Shop',
        username: 'admin',
        fullName: 'Owner',
        password: 'Password1',
      ),
    ))!;
    final env = AppEnv(
      store: store,
      dbPath: ':memory:',
      mediaDir: '.',
      backupsDir: '.',
      deviceId: 'DEV-UI',
      seriesCode: 'A',
      seriesPendingRegistration: false,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ProductImportDialog(
            env: env,
            actor: admin,
            filePath: '/nonexistent/missing_${'x' * 500}.xlsx',
            fileName: 'missing.xlsx',
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump();
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
