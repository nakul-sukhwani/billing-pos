import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopbill_app/core/theme/app_theme.dart';
import 'package:shopbill_app/features/billing/billing_screen.dart';
import 'package:shopbill_app/state/app_providers.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

void main() {
  HeldBill makeHeld({
    required String id,
    required String customerName,
    required String contact,
    required String itemName,
    required String barcode,
    required int totalPaise,
  }) {
    final now = DateTime(2027, 1, 1, 13, 30);
    return HeldBill(
      id: id,
      label: '$customerName · 1 item(s)',
      heldAt: now,
      cart: [
        CartLineDraft(
          product: Product(
            id: 'p-$id',
            shopId: 'shop-1',
            name: itemName,
            barcode: barcode,
            costPricePaise: 0,
            sellingPricePaise: totalPaise,
            mrpPaise: totalPaise,
            gstRateBps: 500,
          ),
          qtyMilli: 1000,
        ),
      ],
      customer: null,
      isCustomerAc: false,
      docMode: DocMode.taxInvoice,
      invoiceDate: now,
      dueDate: now,
      posCode: '09',
      priceTier: 'Retail',
      soldByName: 'Owner',
      invNo: '',
      customerName: customerName,
      contact: contact,
      address: '',
      shippingAddr: '',
      gstin: '',
      billDiscountType: DiscountType.amount,
      billDiscText: '0',
      showAddlDiscount: false,
      shippingChargeText: '0',
      showShippingCharge: false,
      refText: '',
      deliveryTerms: '',
      privateRemarks: '',
      showNotes: false,
      showSplitPay: false,
      payModes: [PaymentMethod.cash, PaymentMethod.upi],
      payAmtTexts: ['', ''],
      payTxnTexts: ['', ''],
      payDates: [now, now],
      totalPaise: totalPaise,
    );
  }

  test('HeldBillsNotifier stores, matches query, and removes in memory', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final notifier = container.read(heldBillsProvider.notifier);
    final b1 = makeHeld(
      id: notifier.nextId(),
      customerName: 'Asha Textiles',
      contact: '9876543210',
      itemName: 'Silk Saree',
      barcode: 'SR-101',
      totalPaise: 150000,
    );
    final b2 = makeHeld(
      id: notifier.nextId(),
      customerName: 'Ravi Kumar',
      contact: '9123456789',
      itemName: 'Cotton Kurti',
      barcode: 'KT-202',
      totalPaise: 85000,
    );
    notifier.add(b1);
    notifier.add(b2);

    final held = container.read(heldBillsProvider);
    expect(held.length, 2);
    expect(held.where((b) => b.matchesQuery('asha')).map((b) => b.id), [b1.id]);
    expect(held.where((b) => b.matchesQuery('91234')).map((b) => b.id), [
      b2.id,
    ]);
    expect(held.where((b) => b.matchesQuery('sr-101')).map((b) => b.id), [
      b1.id,
    ]);
    expect(held.where((b) => b.matchesQuery('850')).map((b) => b.id), [b2.id]);

    final removed = notifier.removeById(b1.id);
    expect(removed?.id, b1.id);
    expect(container.read(heldBillsProvider).map((b) => b.id), [b2.id]);
  });

  testWidgets(
    'Held bill survives tab switch, is searchable, opens, and prompts to save',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = AppDatabase.inMemoryForTests();
      addTearDown(db.close);
      final store = ShopBillStore(db: db, deviceId: 'test-pc');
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
        deviceId: 'test-pc',
        seriesCode: 'A',
        seriesPendingRegistration: false,
      );

      final container = ProviderContainer();
      addTearDown(container.dispose);

      // Seed a held bill while "on another tab" (BillingScreen not mounted).
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildShopBillTheme(),
            home: const Scaffold(body: Text('Other Tab')),
          ),
        ),
      );
      final notifier = container.read(heldBillsProvider.notifier);
      final held = makeHeld(
        id: notifier.nextId(),
        customerName: 'Meera Boutique',
        contact: '9000011111',
        itemName: 'Banarasi Saree',
        barcode: 'BN-777',
        totalPaise: 240000,
      );
      notifier.add(held);

      // Switch back to BillingScreen (simulates changing tabs).
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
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

      // Open the new magnifying-glass Search Held Bills button beside Hold.
      final searchBtn = find.byTooltip('Search Held Bills (1)');
      expect(searchBtn, findsOneWidget);
      await tester.tap(searchBtn);
      await tester.pumpAndSettle();

      expect(find.text('Search Held Bills (1)'), findsOneWidget);
      expect(find.text('Meera Boutique'), findsOneWidget);

      // Filter by item name.
      await tester.enterText(find.byType(TextField).last, 'Banarasi');
      await tester.pumpAndSettle();
      expect(find.text('Meera Boutique'), findsOneWidget);

      // Select the held bill -> opens on screen & prompts whether to save.
      await tester.tap(find.text('Meera Boutique'));
      await tester.pumpAndSettle();

      final prompt = find.byType(AlertDialog);
      expect(find.text('Save this held bill?'), findsOneWidget);
      expect(
        find.descendant(of: prompt, matching: find.text('Save Bill')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: prompt, matching: find.text('Save & Print')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: prompt, matching: find.text('Not now')),
        findsOneWidget,
      );
      expect(container.read(heldBillsProvider), isEmpty);

      // Dismissing "Not now" leaves the bill open on screen for editing.
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(find.text('Banarasi Saree'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
}
