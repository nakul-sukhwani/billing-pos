import 'package:shopbill_backend/shopbill_backend.dart';
import 'package:test/test.dart';

void main() {
  group('money helpers', () {
    test('formats Indian currency grouping accurately', () {
      expect(formatRupees(0), '₹0.00');
      expect(formatRupees(12550), '₹125.50');
      expect(formatRupees(12345678), '₹1,23,456.78');
      expect(formatRupees(-50000), '-₹500.00');
    });

    test(
      'parses rupee inputs to integer paise without floating point drift',
      () {
        expect(parseRupeesToPaise('19.99'), 1999);
        expect(parseRupeesToPaise('₹1,200.5'), 120050);
        expect(parseRupeesToPaise('42'), 4200);
        expect(() => parseRupeesToPaise('10.999'), throwsFormatException);
      },
    );

    test('rounds grand total to nearest rupee half-up', () {
      expect(roundToNearestRupee(1049), (
        roundedPaise: 1000,
        roundOffPaise: -49,
      ));
      expect(roundToNearestRupee(1050), (
        roundedPaise: 1100,
        roundOffPaise: 50,
      ));
    });

    test('converts integer paise to Indian words', () {
      expect(amountInWords(1200000), 'Rupees Twelve Thousand Only');
      expect(
        amountInWords(125050),
        'Rupees One Thousand Two Hundred Fifty and Fifty Paise Only',
      );
      expect(amountInWords(10000000), 'Rupees One Lakh Only');
    });
  });

  group('calculateBill GST & discounts', () {
    test(
      'splits intra-state tax-inclusive GST evenly (with odd paise on SGST)',
      () {
        final bill = calculateBill(
          items: const [
            LineInput(
              unitPricePaise: 10000,
              qtyMilli: 1000,
              gstRateBps: 1800,
              taxInclusive: true,
            ),
          ],
          supplyType: SupplyType.intra,
          docMode: DocMode.taxInvoice,
        );
        expect(bill.taxableTotalPaise + bill.cgstPaise + bill.sgstPaise, 10000);
        expect(bill.igstPaise, 0);
        expect(bill.grandTotalPaise, 10000);
      },
    );

    test('applies inter-state IGST on tax-exclusive lines', () {
      final bill = calculateBill(
        items: const [
          LineInput(
            unitPricePaise: 100000,
            qtyMilli: 2000,
            gstRateBps: 1200,
            taxInclusive: false,
          ),
        ],
        supplyType: SupplyType.inter,
        docMode: DocMode.taxInvoice,
      );
      expect(bill.taxableTotalPaise, 200000);
      expect(bill.igstPaise, 24000);
      expect(bill.cgstPaise, 0);
      expect(bill.sgstPaise, 0);
      expect(bill.grandTotalPaise, 224000);
    });

    test('emits zero GST on Bill of Supply mode', () {
      final bill = calculateBill(
        items: const [
          LineInput(
            unitPricePaise: 50000,
            qtyMilli: 1000,
            gstRateBps: 1800,
            taxInclusive: false,
          ),
        ],
        supplyType: SupplyType.intra,
        docMode: DocMode.billOfSupply,
      );
      expect(bill.totalTaxPaise, 0);
      expect(bill.grandTotalPaise, 50000);
    });

    test('apportions bill discount across lines without losing a paise', () {
      final bill = calculateBill(
        items: const [
          LineInput(unitPricePaise: 10000, qtyMilli: 1000, gstRateBps: 0),
          LineInput(unitPricePaise: 10000, qtyMilli: 1000, gstRateBps: 0),
          LineInput(unitPricePaise: 10000, qtyMilli: 1000, gstRateBps: 0),
        ],
        supplyType: SupplyType.intra,
        docMode: DocMode.taxInvoice,
        billDiscountType: DiscountType.amount,
        billDiscountValue: 100,
        roundGrandTotal: false,
      );
      final assigned = bill.lines.fold<int>(
        0,
        (s, l) => s + l.billDiscountSharePaise,
      );
      expect(assigned, 100);
      expect(bill.grandTotalPaise, 29900);
    });
  });
}
