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
    });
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
