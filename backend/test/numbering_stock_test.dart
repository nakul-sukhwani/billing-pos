import 'package:shopbill_backend/shopbill_backend.dart';
import 'package:test/test.dart';

void main() {
  group('invoice numbering (CGST Rule 46)', () {
    test('computes Indian financial year code', () {
      expect(financialYearCode(DateTime(2026, 3, 31)), '2526');
      expect(financialYearCode(DateTime(2026, 4, 1)), '2627');
      expect(financialYearCode(DateTime(2026, 12, 20)), '2627');
    });

    test('formats invoice number <= 16 chars', () {
      final num = formatInvoiceNumber(
        prefix: 'PC',
        fyCode: '2627',
        sequence: 1,
      );
      expect(num, 'PC-2627-00001');
      expect(num.length <= 16, isTrue);

      final cn = formatNoteNumber(prefix: 'CN', fyCode: '2627', sequence: 42);
      expect(cn, 'CN-2627-00042');

      final bosA = formatInvoiceNumber(
        prefix: 'BOSA',
        fyCode: '2627',
        sequence: 8,
      );
      expect(bosA, 'BOSA-2627-00008');
      expect(bosA.length, 15);
      expect(bosA.length <= 16, isTrue);

      expect(() => normalizePrefix('SHOP1'), throwsArgumentError);
      expect(
        () => formatDocumentSequence(
          pattern: 'PREFIX-FY-SEQ',
          prefix: 'SHOP1A',
          sequence: 1,
          date: DateTime(2026, 12, 20),
        ),
        throwsStateError,
      );
    });

    test(
      'assigns distinct per-device series codes and blocks unregistered second device',
      () async {
        final db = AppDatabase.inMemoryForTests();
        final storeA = ShopBillStore(
          db: db,
          deviceId: 'dev-a',
          seriesCode: 'A',
        );
        final storeB = ShopBillStore(
          db: db,
          deviceId: 'dev-b',
          seriesCode: 'B',
        );
        final storePending = ShopBillStore(
          db: db,
          deviceId: 'dev-c',
          seriesCode: 'C',
          seriesPendingRegistration: true,
        );
        try {
          final admin = await storeA.registerInitialAdmin(
            shopName: 'Kureel Store',
            username: 'owner',
            fullName: 'Owner',
            password: 'OwnerPassword1',
          );
          await storeA.seedSampleCatalogIfEmpty(admin);
          final item = (await storeA.listProducts()).first;

          final invA = await storeA.saveInvoice(
            actor: admin,
            cart: [CartLineDraft(product: item, qtyMilli: 1000)],
            docMode: DocMode.billOfSupply,
            supplyType: SupplyType.intra,
            paidPaise: 10000,
          );
          final invB = await storeB.saveInvoice(
            actor: admin,
            cart: [CartLineDraft(product: item, qtyMilli: 1000)],
            docMode: DocMode.billOfSupply,
            supplyType: SupplyType.intra,
            paidPaise: 10000,
          );
          expect(invA.invoiceNumber, startsWith('BOSA-'));
          expect(invB.invoiceNumber, startsWith('BOSB-'));
          expect(invA.invoiceNumber, isNot(invB.invoiceNumber));

          final cnA = await storeA.issueCreditNote(
            actor: admin,
            invoiceId: invA.id,
            reason: 'Return',
            totalPaise: 1000,
            refundMethod: 'cash',
          );
          final dnB = await storeB.issueDebitNote(
            actor: admin,
            partyName: 'Vendor',
            reason: 'Rate diff',
            taxablePaise: 1000,
            gstPaise: 180,
          );
          expect(cnA.noteNumber, startsWith('CNA-'));
          expect(dnB.noteNumber, startsWith('DNB-'));

          await expectLater(
            storePending.saveInvoice(
              actor: admin,
              cart: [CartLineDraft(product: item, qtyMilli: 1000)],
              docMode: DocMode.billOfSupply,
              supplyType: SupplyType.intra,
              paidPaise: 10000,
            ),
            throwsStateError,
          );
          await expectLater(
            storePending.issueDebitNote(
              actor: admin,
              partyName: 'Vendor',
              reason: 'Blocked',
              taxablePaise: 500,
              gstPaise: 90,
            ),
            throwsStateError,
          );
        } finally {
          await db.close();
        }
      },
    );

    test(
      'assigns distinct per-device series codes and blocks unregistered second device',
      () async {
        final db = AppDatabase.inMemoryForTests();
        final storeA = ShopBillStore(
          db: db,
          deviceId: 'dev-a',
          seriesCode: 'A',
        );
        final storeB = ShopBillStore(
          db: db,
          deviceId: 'dev-b',
          seriesCode: 'B',
        );
        final storePending = ShopBillStore(
          db: db,
          deviceId: 'dev-c',
          seriesCode: 'C',
          seriesPendingRegistration: true,
        );
        try {
          final admin = await storeA.registerInitialAdmin(
            shopName: 'Kureel Store',
            username: 'owner',
            fullName: 'Owner',
            password: 'OwnerPassword1',
          );
          await storeA.seedSampleCatalogIfEmpty(admin);
          final item = (await storeA.listProducts()).first;

          final invA = await storeA.saveInvoice(
            actor: admin,
            cart: [CartLineDraft(product: item, qtyMilli: 1000)],
            docMode: DocMode.billOfSupply,
            supplyType: SupplyType.intra,
            paidPaise: 10000,
          );
          final invB = await storeB.saveInvoice(
            actor: admin,
            cart: [CartLineDraft(product: item, qtyMilli: 1000)],
            docMode: DocMode.billOfSupply,
            supplyType: SupplyType.intra,
            paidPaise: 10000,
          );
          expect(invA.invoiceNumber, startsWith('BOSA-'));
          expect(invB.invoiceNumber, startsWith('BOSB-'));
          expect(invA.invoiceNumber, isNot(invB.invoiceNumber));

          final cnA = await storeA.issueCreditNote(
            actor: admin,
            invoiceId: invA.id,
            reason: 'Return',
            totalPaise: 1000,
            refundMethod: 'cash',
          );
          final dnB = await storeB.issueDebitNote(
            actor: admin,
            partyName: 'Vendor',
            reason: 'Rate diff',
            taxablePaise: 1000,
            gstPaise: 180,
          );
          expect(cnA.noteNumber, startsWith('CNA-'));
          expect(dnB.noteNumber, startsWith('DNB-'));

          await expectLater(
            storePending.saveInvoice(
              actor: admin,
              cart: [CartLineDraft(product: item, qtyMilli: 1000)],
              docMode: DocMode.billOfSupply,
              supplyType: SupplyType.intra,
              paidPaise: 10000,
            ),
            throwsStateError,
          );
          await expectLater(
            storePending.issueDebitNote(
              actor: admin,
              partyName: 'Vendor',
              reason: 'Blocked',
              taxablePaise: 500,
              gstPaise: 90,
            ),
            throwsStateError,
          );
        } finally {
          await db.close();
        }
      },
    );
  });

  group('stock & margin rules', () {
    test('parses and formats fractional milli-unit quantities', () {
      expect(parseQtyToMilli('2'), 2000);
      expect(parseQtyToMilli('1.5'), 1500);
      expect(formatQtyMilli(2000), '2');
      expect(formatQtyMilli(1500), '1.5');
    });

    test('calculates wholesale margin bps and selling price', () {
      expect(marginBpsOnCost(10000, 12500), 2500); // 25% markup
      expect(sellingPriceFromMarginBps(10000, 2500), 12500);
    });

    test('flags low stock accurately', () {
      expect(isLowStock(3000, 5), isTrue);
      expect(isLowStock(5000, 5), isTrue);
      expect(isLowStock(6000, 5), isFalse);
    });
  });
}
