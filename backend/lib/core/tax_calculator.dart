/// Integer-only GST & Bill of Supply calculator.
library;

import 'money.dart';

enum SupplyType { intra, inter }

enum DiscountType { percent, amount }

enum DocMode { taxInvoice, billOfSupply }

/// One cart line passed into [calculateBill].
class LineInput {
  const LineInput({
    required this.unitPricePaise,
    required this.qtyMilli,
    this.gstRateBps = 0,
    this.taxInclusive = true,
    this.discountType = DiscountType.amount,
    this.discountValue = 0,
  });

  final int unitPricePaise;

  /// Quantity scaled by 1000 (`1 piece = 1000`, `1.5 kg = 1500`).
  final int qtyMilli;

  /// GST rate in basis points (`0`, `500`, `1200`, `1800`, `2800`).
  final int gstRateBps;
  final bool taxInclusive;
  final DiscountType discountType;

  /// Basis points when `percent`, or paise when `amount`.
  final int discountValue;
}

class LineResult {
  const LineResult({
    required this.grossPaise,
    required this.itemDiscountPaise,
    required this.billDiscountSharePaise,
    required this.taxablePaise,
    required this.cgstPaise,
    required this.sgstPaise,
    required this.igstPaise,
    required this.lineTotalPaise,
  });

  final int grossPaise;
  final int itemDiscountPaise;
  final int billDiscountSharePaise;
  final int taxablePaise;
  final int cgstPaise;
  final int sgstPaise;
  final int igstPaise;
  final int lineTotalPaise;

  int get totalTaxPaise => cgstPaise + sgstPaise + igstPaise;
}

class BillResult {
  const BillResult({
    required this.lines,
    required this.subtotalPaise,
    required this.itemDiscountPaise,
    required this.billDiscountPaise,
    required this.taxableTotalPaise,
    required this.cgstPaise,
    required this.sgstPaise,
    required this.igstPaise,
    required this.preRoundTotalPaise,
    required this.roundOffPaise,
    required this.grandTotalPaise,
  });

  final List<LineResult> lines;
  final int subtotalPaise;
  final int itemDiscountPaise;
  final int billDiscountPaise;
  final int taxableTotalPaise;
  final int cgstPaise;
  final int sgstPaise;
  final int igstPaise;
  final int preRoundTotalPaise;
  final int roundOffPaise;
  final int grandTotalPaise;

  int get totalTaxPaise => cgstPaise + sgstPaise + igstPaise;
}

/// Calculates every line and invoice total using integer paise only.
BillResult calculateBill({
  required List<LineInput> items,
  required SupplyType supplyType,
  required DocMode docMode,
  DiscountType billDiscountType = DiscountType.amount,
  int billDiscountValue = 0,
  bool roundGrandTotal = true,
}) {
  if (items.isEmpty) {
    return const BillResult(
      lines: [],
      subtotalPaise: 0,
      itemDiscountPaise: 0,
      billDiscountPaise: 0,
      taxableTotalPaise: 0,
      cgstPaise: 0,
      sgstPaise: 0,
      igstPaise: 0,
      preRoundTotalPaise: 0,
      roundOffPaise: 0,
      grandTotalPaise: 0,
    );
  }

  final grosses = <int>[];
  final itemDiscounts = <int>[];
  final afterItem = <int>[];

  for (final item in items) {
    if (item.qtyMilli <= 0) {
      throw ArgumentError.value(item.qtyMilli, 'qtyMilli', 'Must be > 0');
    }
    if (item.unitPricePaise < 0) {
      throw ArgumentError.value(
        item.unitPricePaise,
        'unitPricePaise',
        'Cannot be negative',
      );
    }
    final gross = roundDivHalfUp(item.unitPricePaise * item.qtyMilli, 1000);
    final rawDisc = item.discountType == DiscountType.percent
        ? applyBps(gross, item.discountValue.clamp(0, 10000))
        : item.discountValue;
    final clampedDisc = rawDisc.clamp(0, gross);
    grosses.add(gross);
    itemDiscounts.add(clampedDisc);
    afterItem.add(gross - clampedDisc);
  }

  final subtotal = grosses.fold<int>(0, (a, b) => a + b);
  final totalItemDisc = itemDiscounts.fold<int>(0, (a, b) => a + b);
  final netAfterItem = afterItem.fold<int>(0, (a, b) => a + b);

  final rawBillDisc = billDiscountType == DiscountType.percent
      ? applyBps(netAfterItem, billDiscountValue.clamp(0, 10000))
      : billDiscountValue;
  final billDisc = rawBillDisc.clamp(0, netAfterItem);

  // Proportionally distribute bill discount across lines; give rounding remainder to largest line.
  final shares = List<int>.filled(items.length, 0);
  if (billDisc > 0 && netAfterItem > 0) {
    var assigned = 0;
    var largestIdx = 0;
    for (var i = 0; i < items.length; i++) {
      if (afterItem[i] > afterItem[largestIdx]) {
        largestIdx = i;
      }
      final share = (afterItem[i] * billDisc) ~/ netAfterItem;
      shares[i] = share;
      assigned += share;
    }
    final rem = billDisc - assigned;
    shares[largestIdx] = (shares[largestIdx] + rem).clamp(
      0,
      afterItem[largestIdx],
    );
  }

  final lineResults = <LineResult>[];
  var taxableSum = 0;
  var cgstSum = 0;
  var sgstSum = 0;
  var igstSum = 0;
  var totalSum = 0;

  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    final netLine = afterItem[i] - shares[i];
    final rateBps = docMode == DocMode.billOfSupply ? 0 : item.gstRateBps;

    int taxable;
    int tax;
    int lineTotal;

    if (rateBps == 0) {
      taxable = netLine;
      tax = 0;
      lineTotal = netLine;
    } else if (item.taxInclusive) {
      taxable = roundDivHalfUp(netLine * 10000, 10000 + rateBps);
      tax = netLine - taxable;
      lineTotal = netLine;
    } else {
      taxable = netLine;
      tax = applyBps(netLine, rateBps);
      lineTotal = taxable + tax;
    }

    int cgst = 0;
    int sgst = 0;
    int igst = 0;
    if (tax > 0) {
      if (supplyType == SupplyType.inter) {
        igst = tax;
      } else {
        cgst = tax ~/ 2;
        sgst = tax - cgst;
      }
    }

    lineResults.add(
      LineResult(
        grossPaise: grosses[i],
        itemDiscountPaise: itemDiscounts[i],
        billDiscountSharePaise: shares[i],
        taxablePaise: taxable,
        cgstPaise: cgst,
        sgstPaise: sgst,
        igstPaise: igst,
        lineTotalPaise: lineTotal,
      ),
    );

    taxableSum += taxable;
    cgstSum += cgst;
    sgstSum += sgst;
    igstSum += igst;
    totalSum += lineTotal;
  }

  final rounded = roundGrandTotal
      ? roundToNearestRupee(totalSum)
      : (roundedPaise: totalSum, roundOffPaise: 0);

  return BillResult(
    lines: lineResults,
    subtotalPaise: subtotal,
    itemDiscountPaise: totalItemDisc,
    billDiscountPaise: billDisc,
    taxableTotalPaise: taxableSum,
    cgstPaise: cgstSum,
    sgstPaise: sgstSum,
    igstPaise: igstSum,
    preRoundTotalPaise: totalSum,
    roundOffPaise: rounded.roundOffPaise,
    grandTotalPaise: rounded.roundedPaise,
  );
}
