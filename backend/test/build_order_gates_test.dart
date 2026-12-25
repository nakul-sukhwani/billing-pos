import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show Variable;
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:shopbill_backend/shopbill_backend.dart';
import 'package:test/test.dart';

void main() {
  String todayIso() {
    final now = DateTime.now();
    return '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
  }

  group('Gate 2 — 17 sync-ready tables & FK enforcement', () {
    test(
      'initializes all 21 tables with required sync columns and FK checks',
      () async {
        final db = AppDatabase.inMemoryForTests();
        try {
          // Trigger migration onCreate
          await db.customSelect('SELECT 1').get();
          final rows = await db
              .customSelect(
                "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
              )
              .get();
          final names = rows.map((r) => r.read<String>('name')).toSet();
          expect(names.length, 21);
          for (final table in names) {
            final info = await db
                .customSelect('PRAGMA table_info($table)')
                .get();
            final cols = info.map((r) => r.read<String>('name')).toSet();
            expect(
              cols,
              containsAll([
                'id',
                'created_at',
                'updated_at',
                'deleted_at',
                'device_id',
              ]),
              reason: '$table missing sync column',
            );
          }
          final fk = await db.customSelect('PRAGMA foreign_keys').getSingle();
          expect(fk.read<int>('foreign_keys'), 1);
        } finally {
          await db.close();
        }
      },
    );
  });

  group('Gate 3 — ImageStore resize/EXIF & Backup Zip-Slip guard', () {
    test(
      'rejects invalid bytes, resizes logo <=400px and product <=800px',
      () async {
        final tmp = await Directory.systemTemp.createTemp('shopbill_img_');
        try {
          final store = ImageStore(tmp.path);
          expect(
            () => store.saveCompressed(
              inputBytes: Uint8List.fromList(utf8.encode('not-an-image-12345')),
              bucket: MediaBucket.logos,
            ),
            throwsFormatException,
          );

          final big = img.Image(width: 1200, height: 600);
          img.fill(big, color: img.ColorRgb8(15, 107, 78));
          final bigPng = Uint8List.fromList(img.encodePng(big));

          final logoRel = await store.saveCompressed(
            inputBytes: bigPng,
            bucket: MediaBucket.logos,
          );
          final logoOut = img.decodeImage(
            await File(p.join(tmp.path, logoRel)).readAsBytes(),
          )!;
          expect(logoOut.width, 400);
          expect(logoOut.height, 200);

          final prodRel = await store.saveCompressed(
            inputBytes: bigPng,
            bucket: MediaBucket.products,
          );
          final prodOut = img.decodeImage(
            await File(p.join(tmp.path, prodRel)).readAsBytes(),
          )!;
          expect(prodOut.width, 800);
          expect(prodOut.height, 400);
        } finally {
          await tmp.delete(recursive: true);
        }
      },
    );

    test('rejects Zip Slip path traversal entries during restore', () async {
      final tmp = await Directory.systemTemp.createTemp('shopbill_zip_');
      try {
        final archive = Archive()
          ..addFile(ArchiveFile('../../evil.txt', 4, utf8.encode('boom')));
        final zipBytes = ZipEncoder().encode(archive);
        final enc = await SecurityCrypto.encryptBackupBytes(
          plainBytes: zipBytes,
          password: 'ValidPassword#1',
        );
        final badBackup = File(p.join(tmp.path, 'evil.sbk'));
        await badBackup.writeAsBytes(enc);

        const svc = BackupService();
        expect(
          () => svc.restoreEncryptedBackup(
            backupFilePath: badBackup.path,
            password: 'ValidPassword#1',
            targetDbFilePath: p.join(tmp.path, 'db.sqlite'),
            targetMediaDirPath: p.join(tmp.path, 'media'),
            targetEncryptionKeyHex: SecurityCrypto.generateDatabaseKeyHex(),
          ),
          throwsFormatException,
        );
      } finally {
        await tmp.delete(recursive: true);
      }
    });
  });

  group(
    'Gates 4–13 — RBAC, lockout, purchase, FIFO dues, DPDP, notes, reports, CSV, zero-PII',
    () {
      test('verifies end-to-end shop lifecycle against build order invariants', () async {
        final db = AppDatabase.inMemoryForTests();
        final store = ShopBillStore(db: db, deviceId: 'gate-pc');
        try {
          // Gate 4: Admin setup, cashier RBAC, wrong-password lockout
          final admin = await store.registerInitialAdmin(
            shopName: 'Verma Kirana Store',
            username: 'owner',
            fullName: 'Rakesh Verma',
            password: 'OwnerPassword#1',
          );
          final cashier = await store.createUser(
            actor: admin,
            username: 'cashier1',
            fullName: 'Amit Kumar',
            role: UserRole.cashier,
            password: 'CashierPassword#1',
          );

          await expectLater(
            store.updateShop(
              actor: cashier,
              shop: (await store.getShop()).copyWith(name: 'Hacked'),
            ),
            throwsA(isA<UnauthorizedException>()),
          );
          await expectLater(
            store.createUser(
              actor: cashier,
              username: 'rogue',
              fullName: 'Rogue',
              role: UserRole.admin,
              password: 'RoguePassword#1',
            ),
            throwsA(isA<UnauthorizedException>()),
          );

          for (var i = 0; i < 5; i++) {
            await expectLater(
              store.login(username: 'cashier1', password: 'wrong'),
              throwsA(isA<UnauthorizedException>()),
            );
          }
          await expectLater(
            store.login(username: 'cashier1', password: 'CashierPassword#1'),
            throwsA(
              isA<UnauthorizedException>().having(
                (e) => e.message,
                'message',
                contains('locked'),
              ),
            ),
          );

          // Gate 5: Product + wholesaler purchase entry w/ margin updates stock & prices
          final oil = await store.upsertProduct(
            actor: admin,
            product: Product(
              id: '',
              shopId: admin.shopId,
              name: 'Mustard Oil 1L',
              barcode: '890999000001',
              hsnCode: '1514',
              gstRateBps: 500,
              mrpPaise: 20000,
              costPricePaise: 14000,
              sellingPricePaise: 16800,
              taxInclusive: false,
            ),
            openingStockMilli: 2000,
          );
          await store.recordPurchase(
            actor: admin,
            supplierName: 'Kanpur Wholesale',
            supplierInvoiceNo: 'KW-101',
            items: [
              PurchaseDraftItem(
                productId: oil.id,
                qtyMilli: 8000,
                costPricePaise: 15000,
                sellingPricePaise: sellingPriceFromMarginBps(15000, 2000),
                marginBps: 2000,
                gstRateBps: 500,
                hsnCode: '1514',
              ),
            ],
          );
          final oilAfterPurchase = (await store.findByBarcode('890999000001'))!;
          expect(oilAfterPurchase.stockMilli, 10000);
          expect(oilAfterPurchase.costPricePaise, 15000);
          expect(oilAfterPurchase.sellingPricePaise, 18000);

          // Gate 6 & 7: Customer, intra-state Tax Invoice (partial pay) + inter-state + Bill of Supply
          const secretName = 'Sunita Sharma';
          const secretPhone = '9876501234';
          const secretGstin = '09ABCDE1234F1Z5';
          final customer = await store.upsertCustomer(
            Customer(
              id: '',
              shopId: admin.shopId,
              name: secretName,
              phone: secretPhone,
              gstin: secretGstin,
              stateCode: '09',
              consentGiven: true,
            ),
          );

          // 2 units * 18000 = 36000 taxable + 5% (1800 = 900 CGST + 900 SGST) = 37800
          final inv1 = await store.saveInvoice(
            actor: admin,
            cart: [CartLineDraft(product: oilAfterPurchase, qtyMilli: 2000)],
            docMode: DocMode.taxInvoice,
            supplyType: SupplyType.intra,
            customer: customer,
            paidPaise: 10000,
          );
          expect(inv1.invoiceNumber.endsWith('-00001'), isTrue);
          expect(inv1.grandTotalPaise, 37800);
          expect(inv1.cgstPaise, 900);
          expect(inv1.sgstPaise, 900);
          expect(inv1.duePaise, 27800);

          // 1 unit * 18000 inter-state = 18000 + 900 IGST = 18900 (unpaid)
          final inv2 = await store.saveInvoice(
            actor: admin,
            cart: [CartLineDraft(product: oilAfterPurchase, qtyMilli: 1000)],
            docMode: DocMode.taxInvoice,
            supplyType: SupplyType.inter,
            placeOfSupply: '07-Delhi',
            customer: customer,
            paidPaise: 0,
          );
          expect(inv2.invoiceNumber.endsWith('-00002'), isTrue);
          expect(inv2.igstPaise, 900);
          expect(inv2.cgstPaise, 0);
          expect(inv2.grandTotalPaise, 18900);

          // Bill of Supply emits zero GST
          final bos = await store.saveInvoice(
            actor: admin,
            cart: [CartLineDraft(product: oilAfterPurchase, qtyMilli: 1000)],
            docMode: DocMode.billOfSupply,
            supplyType: SupplyType.intra,
            paidPaise: 18000,
          );
          expect(bos.cgstPaise + bos.sgstPaise + bos.igstPaise, 0);
          expect(bos.grandTotalPaise, 18000);

          // FIFO payment clears inv1 (27800) and reduces inv2 by 2200 -> 16700 due
          await store.recordPayment(
            actor: admin,
            customerId: customer.id,
            amountPaise: 30000,
            method: PaymentMethod.upi,
            referenceNo: 'UPI123456',
          );
          final updatedInv1 = (await store.getInvoiceById(inv1.id))!;
          final updatedInv2 = (await store.getInvoiceById(inv2.id))!;
          expect(updatedInv1.duePaise, 0);
          expect(updatedInv1.paymentStatus, 'paid');
          expect(updatedInv2.duePaise, 16700);
          expect(updatedInv2.paymentStatus, 'partial');

          // Gate 10: Partial credit note + debit note leave original invoice total intact
          final cn = await store.issueCreditNote(
            actor: admin,
            invoiceId: inv1.id,
            reason: 'Damaged cap',
            totalPaise: 2000,
            refundMethod: 'cash',
            restoreStock: false,
          );
          expect(cn.noteNumber.startsWith('CNA-'), isTrue);
          expect((await store.getInvoiceById(inv1.id))!.grandTotalPaise, 37800);

          final dn = await store.issueDebitNote(
            actor: admin,
            partyName: 'Kanpur Wholesale',
            reason: 'Rate difference',
            taxablePaise: 1000,
            gstPaise: 50,
          );
          expect(dn.noteNumber.startsWith('DNA-'), isTrue);
          expect(dn.totalPaise, 1050);

          // Gate 11: Hand-calculated Daily, Monthly & Profit report totals
          final today = todayIso();
          final daily = await store.getDailyReport(today);
          expect(daily.invoiceCount, 3);
          expect(daily.salesPaise, 37800 + 18900 + 18000);
          expect(daily.collectedPaise, 10000 + 18000 + 30000);
          expect(daily.duePaise, 16700);
          expect(daily.creditNotesPaise, 2000);
          expect(daily.debitNotesPaise, 1050);
          expect(daily.cgstPaise, 900);
          expect(daily.sgstPaise, 900);
          expect(daily.igstPaise, 900);

          final monthly = await store.getMonthlyReport(today.substring(0, 7));
          // 4 units sold @ taxable 18000 vs cost 15000 => 4 * 3000 = 12000 profit
          expect(monthly.estimatedProfitPaise, 12000);
          final profitRows = await store.getProfitReport(
            fromDate: today,
            toDate: today,
          );
          expect(profitRows.single.profitPaise, 12000);

          // Gate 9: GSTR-1 CSV export
          final csv = await store.exportGstr1Csv(
            fromDate: today,
            toDate: today,
          );
          expect(csv, contains('Invoice No,Date,Doc Type,Place of Supply'));
          expect(csv, contains(inv1.invoiceNumber));
          expect(csv, contains('378.00'));

          // Dashboard snapshot + expenses table (schema v2)
          await store.addExpense(
            actor: admin,
            category: 'Electricity',
            description: 'Shop power bill',
            amountPaise: 50000,
            paymentMethod: PaymentMethod.upi,
          );
          final snap = await store.getDashboardSnapshot(days: 7);
          expect(snap.series.length, 7);
          expect(snap.totalSalesPaise, 37800 + 18900 + 18000);
          expect(snap.totalPurchasesPaise, 120000);
          expect(snap.totalExpensesPaise, 50000);
          expect(snap.overdueTotalPaise, 16700);
          expect(snap.overdueInvoiceCount, 1);
          expect(snap.overdueCustomerCount, 1);
          expect(snap.paidInvoiceCount, 2);
          expect(snap.partialInvoiceCount, 1);

          // Product Groups (unique HSN) + multiple price points + auto-barcode + size
          final group = await store.createProductGroup(
            actor: admin,
            groupName: 'Silk Sarees',
            hsnCode: '5407',
            defaultGstRateBps: 500,
          );
          await expectLater(
            store.createProductGroup(
              actor: admin,
              groupName: 'Duplicate HSN',
              hsnCode: '5407',
              defaultGstRateBps: 500,
            ),
            throwsStateError,
          );
          final saree1 = await store.upsertProduct(
            actor: admin,
            product: Product(
              id: '',
              shopId: admin.shopId,
              groupId: group.id,
              name: 'Silk Saree Budget',
              size: '6.3m',
              hsnCode: group.hsnCode,
              gstRateBps: group.defaultGstRateBps,
              mrpPaise: 120000,
              costPricePaise: 65000,
              sellingPricePaise: 90000,
            ),
          );
          final saree2 = await store.upsertProduct(
            actor: admin,
            product: Product(
              id: '',
              shopId: admin.shopId,
              groupId: group.id,
              name: 'Silk Saree Bridal',
              size: 'Free',
              hsnCode: group.hsnCode,
              gstRateBps: group.defaultGstRateBps,
              mrpPaise: 320000,
              costPricePaise: 180000,
              sellingPricePaise: 280000,
            ),
          );
          expect(saree1.barcode, '5407001');
          expect(saree2.barcode, '5407002');
          expect(saree1.groupName, 'Silk Sarees');
          expect(saree2.size, 'Free');
          final byGroup = await store.listProducts(query: 'Silk Sarees');
          expect(byGroup.length, 2);
          final bySize = await store.listProducts(query: '6.3m');
          expect(bySize.single.id, saree1.id);
          final sareeInv = await store.saveInvoice(
            actor: admin,
            cart: [CartLineDraft(product: saree1, qtyMilli: 1000)],
            docMode: DocMode.taxInvoice,
            supplyType: SupplyType.intra,
          );
          expect(sareeInv.items.single.productName, 'Silk Saree Budget (6.3m)');

          // v4: Smart margin round-off (roundUp5: ₹1,062 -> ₹1,065), GSTIN & sequences
          expect(roundPricePaise(106200, PriceRoundMode.roundUp5), 106500);
          expect(roundPricePaise(106000, PriceRoundMode.roundUp5), 106000);
          expect(
            sellingPriceFromMarginBps(
              85000,
              2500,
              roundMode: PriceRoundMode.roundUp5,
            ),
            106500,
          );
          expect(roundPricePaise(106200, PriceRoundMode.nearest5), 106000);
          expect(isValidGstin('09ABCDE1234F1Z5'), isTrue);
          expect(isValidGstin('BADGSTIN'), isFalse);
          expect(gstinStateMismatch('27ABCDE1234F1Z5', '09'), isTrue);
          expect(
            formatDocumentSequence(
              pattern: 'PREFIX-FY-SEQ',
              prefix: 'GST',
              sequence: 380,
              date: DateTime(2026, 12, 21),
              minDigits: 4,
            ),
            'GST-2627-0380',
          );

          // v4: Full Supplier profile, Payment Out FIFO, Product link, Reports Hub
          final sup = await store.upsertSupplier(
            actor: admin,
            supplier: Supplier(
              id: '',
              shopId: admin.shopId,
              name: 'Matangi Wholesale Textiles',
              city: 'Surat',
              stateCode: '24',
              gstin: '24ABCDE1234F1Z5',
              contactPerson: 'Suresh Bhai',
              contactNo: '9825012345',
              openingBalancePaise: 50000,
              openingBalanceType: 'credit',
            ),
          );
          final linkedProd = await store.upsertProduct(
            actor: admin,
            product: Product(
              id: '',
              shopId: admin.shopId,
              supplierId: sup.id,
              name: 'Surat Organza Saree',
              hsnCode: '5407',
              gstRateBps: 500,
              mrpPaise: 150000,
              costPricePaise: 85000,
              sellingPricePaise: 106500,
              marginBps: 2500,
            ),
          );
          expect(linkedProd.supplierName, 'Matangi Wholesale Textiles');
          await store.recordPurchase(
            actor: admin,
            supplierId: sup.id,
            supplierName: sup.name,
            supplierInvoiceNo: 'MWT-55',
            items: [
              PurchaseDraftItem(
                productId: linkedProd.id,
                qtyMilli: 2000,
                costPricePaise: 85000,
                sellingPricePaise: 106500,
                marginBps: 2500,
                gstRateBps: 500,
                hsnCode: '5407',
              ),
            ],
            paidPaise: 70000,
            paymentMethod: PaymentMethod.bank,
          );
          // Opening Cr 50000 + Purchase 170000 - Paid 70000 = 150000 payable
          final supAfterBill = (await store.listSuppliers(
            query: 'Matangi',
          )).single;
          expect(supAfterBill.balancePayablePaise, 150000);
          await store.recordSupplierPayment(
            actor: admin,
            supplierId: sup.id,
            amountPaise: 50000,
            method: PaymentMethod.upi,
            referenceNo: 'UTROUT1',
          );
          final supAfterPay = (await store.listSuppliers(
            query: 'Matangi',
          )).single;
          expect(supAfterPay.balancePayablePaise, 100000);

          final cashBook = await store.getCashBook(
            fromDate: today,
            toDate: today,
          );
          expect(cashBook.isNotEmpty, isTrue);
          final taxSum = await store.getTaxSummary(
            fromDate: today,
            toDate: today,
          );
          expect(taxSum.outputTotalPaise, greaterThan(0));
          expect(taxSum.inputGstPaise, greaterThan(0));
          final pAging = await store.getPurchaseAging();
          expect(
            pAging.bucket0to30Paise,
            170000,
          ); // 120000 (KW-101 unpaid) + 50000 (MWT-55 remaining)
          final vel = await store.getStockVelocity(days: 30);
          expect(vel.isNotEmpty, isTrue);
          final purCsv = await store.exportPurchasesCsv(
            fromDate: today,
            toDate: today,
          );
          expect(purCsv, contains('Matangi Wholesale Textiles'));
          final seqs = await store.listDocumentSequences();
          expect(seqs.length, 9);

          // Split Payment 1 + Payment 2, line overrides, tag/description & charge line
          final splitBeforeStock = await db
              .customSelect(
                'SELECT COUNT(*) AS c FROM stock_movements WHERE product_id = ?',
                variables: [Variable.withString(saree1.id)],
              )
              .getSingle();
          final splitInv = await store.saveInvoice(
            actor: admin,
            cart: [
              CartLineDraft(
                product: saree1,
                qtyMilli: 1000,
                tag: 'TAG-09',
                description: 'Gift box',
                unitPricePaiseOverride: 100000,
                discountType: DiscountType.percent,
                discountValue: 1000, // 10% off -> 90000
              ),
              const CartLineDraft(
                product: Product(
                  id: 'shipping_charge',
                  shopId: 'shop',
                  name: 'Shipping Charge',
                  unit: 'JOB',
                  mrpPaise: 5000,
                  costPricePaise: 0,
                  sellingPricePaise: 5000,
                  taxInclusive: false,
                ),
                qtyMilli: 1000,
                isCharge: true,
              ),
            ],
            docMode: DocMode.billOfSupply,
            supplyType: SupplyType.intra,
            customInvoiceNumber: 'INV-SPLIT-1',
            invoiceDate: '2026-12-23',
            customerNameOverride: 'Cash Customer',
            termsOverride: 'No return',
            payments: const [
              InvoicePaymentDraft(
                paymentDate: '2026-12-23',
                method: PaymentMethod.cash,
                amountPaise: 50000,
              ),
              InvoicePaymentDraft(
                paymentDate: '2026-12-23',
                method: PaymentMethod.upi,
                amountPaise: 45000,
                referenceNo: 'UPI-SPLIT-2',
              ),
            ],
          );
          expect(splitInv.invoiceNumber, 'INV-SPLIT-1');
          expect(splitInv.invoiceDate, '2026-12-23');
          expect(splitInv.grandTotalPaise, 95000);
          expect(splitInv.paidPaise, 95000);
          expect(splitInv.duePaise, 0);
          expect(splitInv.items.first.barcode, 'TAG-09');
          expect(splitInv.items.first.productName, contains('Gift box'));
          expect(splitInv.items.last.productId, isNull);
          final splitPayRows = await db
              .customSelect(
                'SELECT COUNT(*) AS c FROM payments WHERE invoice_id = ?',
                variables: [Variable.withString(splitInv.id)],
              )
              .getSingle();
          expect(splitPayRows.read<int>('c'), 2);
          final splitAfterStock = await db
              .customSelect(
                'SELECT COUNT(*) AS c FROM stock_movements WHERE product_id = ?',
                variables: [Variable.withString(saree1.id)],
              )
              .getSingle();
          expect(
            splitAfterStock.read<int>('c'),
            splitBeforeStock.read<int>('c') + 1,
          );

          // Gate 6 & 13: DPDP anonymize wipes PII while preserving totals + zero PII in audit_log
          await store.anonymizeCustomer(actor: admin, customerId: customer.id);
          final erasedInv = (await store.getInvoiceById(inv1.id))!;
          expect(erasedInv.customerName, 'Deleted Customer');
          expect(erasedInv.customerPhone, isEmpty);
          expect(erasedInv.customerGstin, isEmpty);
          expect(erasedInv.grandTotalPaise, 37800);

          final auditRows = await db
              .customSelect('SELECT summary, entity_id FROM audit_log')
              .get();
          final allAudit = auditRows
              .map(
                (r) =>
                    '${r.read<String>('summary')} ${r.read<String>('entity_id')}',
              )
              .join('\n');
          expect(allAudit, isNot(contains(secretName)));
          expect(allAudit, isNot(contains(secretPhone)));
          expect(allAudit, isNot(contains(secretGstin)));
        } finally {
          await db.close();
        }
      });
    },
  );
}
