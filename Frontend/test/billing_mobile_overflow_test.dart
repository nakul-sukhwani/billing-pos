import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopbill_app/core/theme/app_theme.dart';
import 'package:shopbill_app/features/billing/billing_screen.dart';
import 'package:shopbill_app/state/app_providers.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

void main() {
  testWidgets(
    'BillingScreen renders without overflow on 360px phone viewport',
    (tester) async {
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = AppDatabase.inMemoryForTests();
      addTearDown(db.close);
      final store = ShopBillStore(db: db, deviceId: 'test-phone');
      final admin = (await tester.runAsync(
        () => store.registerInitialAdmin(
          shopName: 'Test Shop',
          username: 'owner',
          fullName: 'Owner',
          password: 'OwnerPassword#1',
        ),
      ))!;
      final env = AppEnv(
        store: store,
        dbPath: ':memory:',
        mediaDir: '.',
        backupsDir: '.',
        deviceId: 'test-phone',
        seriesCode: 'A',
        seriesPendingRegistration: false,
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: buildShopBillTheme(),
            home: Scaffold(
              body: BillingScreen(env: env, user: admin),
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Expand every collapsible section and confirm zero overflow.
      for (final label in [
        'Details',
        'Unit · MRP · Tag / Note · Calculators',
        '+ Split payment',
        '+ Discount',
        '+ Shipping',
        '+ Notes / Terms',
      ]) {
        final finder = find.text(label);
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'Overflow after $label');
      }
    },
  );
}
