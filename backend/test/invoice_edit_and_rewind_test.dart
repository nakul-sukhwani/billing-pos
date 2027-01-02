import 'package:shopbill_backend/shopbill_backend.dart';
import 'package:test/test.dart';

void main() {
  test(
    'cancel with rewindSequence reuses cancelled invoice number and handles repeat cancels',
    () async {
      final db = AppDatabase.inMemoryForTests();
      final store = ShopBillStore(db: db, deviceId: 'DEV-INV', seriesCode: 'A');
      try {
        final admin = await store.registerInitialAdmin(
          shopName: 'Test Sarees',
          username: 'admin',
          fullName: 'Owner',
          password: 'Password1',
        );
        final prod = await store.upsertProduct(
          actor: admin,
          product: const Product(
            id: '',
            shopId: '',
            name: 'Silk Saree',
            hsnCode: '5407',
            gstRateBps: 500,
            mrpPaise: 100000,
            costPricePaise: 50000,
            sellingPricePaise: 100000,
          ),
          openingStockMilli: 10000,
        );

        Future<Invoice> sellOne() => store.saveInvoice(
          actor: admin,
          cart: [CartLineDraft(product: prod, qtyMilli: 1000)],
          docMode: DocMode.taxInvoice,
          supplyType: SupplyType.intra,
          paidPaise: 100000,
        );

        final inv1 = await sellOne();
        final inv2 = await sellOne();
        final inv3 = await sellOne();
        expect(inv3.invoiceSeq, 3);
        final targetNo = inv3.invoiceNumber;

        // Older invoice (#1) cannot rewind while #3 exists.
        expect(await store.canRewindInvoiceSequence(inv1.id), isFalse);
        await expectLater(
          store.cancelInvoice(
            actor: admin,
            invoiceId: inv1.id,
            reason: 'Wrong',
            rewindSequence: true,
          ),
          throwsA(isA<StateError>()),
        );

        // Cancel latest (#3) with rewind -> renames to <=16-char -C suffix.
        expect(await store.canRewindInvoiceSequence(inv3.id), isTrue);
        await store.cancelInvoice(
          actor: admin,
          invoiceId: inv3.id,
          reason: 'Entry mistake',
          rewindSequence: true,
        );
        final cancelled3 = (await store.getInvoiceById(inv3.id))!;
        expect(cancelled3.status, InvoiceStatus.cancelled);
        expect(cancelled3.invoiceNumber, isNot(equals(targetNo)));
        expect(cancelled3.invoiceNumber.length, lessThanOrEqualTo(16));
        expect(cancelled3.invoiceNumber, endsWith('-C'));
        expect(cancelled3.invoiceSeq, 0);

        // Next new bill reuses exact invoice #3 and original number!
        final inv3Retry = await sellOne();
        expect(inv3Retry.invoiceSeq, 3);
        expect(inv3Retry.invoiceNumber, targetNo);

        // Cancel #3 WITHOUT rewind, then rewind post-cancel -> gets -C2, next bill gets #3 again.
        await store.cancelInvoice(
          actor: admin,
          invoiceId: inv3Retry.id,
          reason: 'Another mistake',
        );
        expect(await store.canRewindInvoiceSequence(inv3Retry.id), isTrue);
        final renamed2 = await store.rewindCancelledInvoiceSequence(
          actor: admin,
          invoiceId: inv3Retry.id,
        );
        expect(renamed2, endsWith('-C2'));
        expect(renamed2.length, lessThanOrEqualTo(16));

        final inv3Final = await sellOne();
        expect(inv3Final.invoiceSeq, 3);
        expect(inv3Final.invoiceNumber, targetNo);

        // Still-valid invoice #2 untouched.
        final check2 = (await store.getInvoiceById(inv2.id))!;
        expect(check2.status, InvoiceStatus.active);
      } finally {
        await db.close();
      }
    },
  );

  test(
    'updateInvoice edits items, totals, stock diff, dues, enforces RBAC and zero-PII audit',
    () async {
      final db = AppDatabase.inMemoryForTests();
      final store = ShopBillStore(db: db, deviceId: 'DEV-EDT', seriesCode: 'A');
      try {
        final admin = await store.registerInitialAdmin(
          shopName: 'Test Sarees',
          username: 'admin',
          fullName: 'Owner',
          password: 'Password1',
        );
        final cashier = await store.createUser(
          actor: admin,
          username: 'cash',
          fullName: 'Cashier',
          role: UserRole.cashier,
          password: 'Password2',
        );
        final prod = await store.upsertProduct(
          actor: admin,
          product: const Product(
            id: '',
            shopId: '',
            name: 'Cotton Kurti',
            hsnCode: '6211',
            gstRateBps: 500,
            mrpPaise: 50000,
            costPricePaise: 25000,
            sellingPricePaise: 50000,
          ),
          openingStockMilli: 10000,
        );

        final inv = await store.saveInvoice(
          actor: admin,
          cart: [CartLineDraft(product: prod, qtyMilli: 2000)],
          docMode: DocMode.taxInvoice,
          supplyType: SupplyType.intra,
          customerNameOverride: 'Secret Customer',
          customerPhoneOverride: '9876543210',
          paidPaise: 100000,
        );
        expect(inv.grandTotalPaise, 100000);
        expect(
          (await store.listProducts(query: 'Cotton Kurti')).first.stockMilli,
          8000,
        );

        // Cashier cannot edit a saved invoice.
        await expectLater(
          store.updateInvoice(
            actor: cashier,
            invoiceId: inv.id,
            items: [
              InvoiceItemEditDraft(
                productId: prod.id,
                productName: prod.name,
                qtyMilli: 1000,
                unitPricePaise: 50000,
                gstRateBps: 500,
              ),
            ],
            supplyType: SupplyType.intra,
            placeOfSupply: inv.placeOfSupply,
            invoiceDate: inv.invoiceDate,
            customerName: 'Secret Customer',
            paidPaise: 50000,
          ),
          throwsA(isA<UnauthorizedException>()),
        );

        // Admin edits qty 2 -> 3, rate 500 -> 600, paid 1000 -> 1000 (due 800).
        final updated = await store.updateInvoice(
          actor: admin,
          invoiceId: inv.id,
          items: [
            InvoiceItemEditDraft(
              productId: prod.id,
              productName: prod.name,
              hsnCode: prod.hsnCode,
              unit: prod.unit,
              barcode: prod.barcode,
              qtyMilli: 3000,
              mrpPaise: 60000,
              costPricePaise: 25000,
              unitPricePaise: 60000,
              gstRateBps: 500,
            ),
          ],
          supplyType: SupplyType.intra,
          placeOfSupply: inv.placeOfSupply,
          invoiceDate: inv.invoiceDate,
          customerName: 'Updated Buyer',
          customerPhone: '9999999999',
          paidPaise: 100000,
          notes: 'Qty corrected',
        );
        expect(updated.invoiceNumber, inv.invoiceNumber);
        expect(updated.grandTotalPaise, 180000);
        expect(updated.paidPaise, 100000);
        expect(updated.duePaise, 80000);
        expect(updated.paymentStatus, 'partial');
        expect(updated.items.length, 1);
        expect(updated.items.first.qtyMilli, 3000);
        expect(
          (await store.listProducts(query: 'Cotton Kurti')).first.stockMilli,
          7000,
        );

        // Zero-PII audit check.
        final audits = await db
            .customSelect(
              "SELECT summary FROM audit_log WHERE action = 'edit_invoice'",
            )
            .get();
        expect(audits.length, 1);
        expect(
          audits.first.read<String>('summary'),
          isNot(contains('Updated Buyer')),
        );
        expect(
          audits.first.read<String>('summary'),
          isNot(contains('9999999999')),
        );

        // Cancelled invoice cannot be edited.
        await store.cancelInvoice(
          actor: admin,
          invoiceId: inv.id,
          reason: 'Done',
        );
        await expectLater(
          store.updateInvoice(
            actor: admin,
            invoiceId: inv.id,
            items: [
              InvoiceItemEditDraft(
                productId: prod.id,
                productName: prod.name,
                qtyMilli: 1000,
                unitPricePaise: 50000,
                gstRateBps: 500,
              ),
            ],
            supplyType: SupplyType.intra,
            placeOfSupply: inv.placeOfSupply,
            invoiceDate: inv.invoiceDate,
            customerName: 'Updated Buyer',
            paidPaise: 50000,
          ),
          throwsA(isA<StateError>()),
        );
      } finally {
        await db.close();
      }
    },
  );
}
