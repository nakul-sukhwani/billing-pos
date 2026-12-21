import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shopbill_app/platform/barcode_sheet_pdf.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

void main() {
  test('65-label Oddy ST-65 / Avery L7651 geometry sums to exact A4 mm', () {
    const cfg = BarcodeSheetConfig();
    final totalW =
        cfg.marginLeftMm * 2 +
        cfg.cols * cfg.labelWidthMm +
        (cfg.cols - 1) * cfg.hGapMm;
    final totalH =
        cfg.marginTopMm * 2 +
        cfg.rows * cfg.labelHeightMm +
        (cfg.rows - 1) * cfg.vGapMm;
    expect(cfg.labelsPerPage, 65);
    expect(totalW, closeTo(210.0, 0.001));
    expect(totalH, closeTo(297.0, 0.001));
  });

  test('renders multi-product A4 Code 128 sheet with skip offset and page 2 overflow', () async {
    const p1 = Product(
      id: 'p1',
      shopId: 's1',
      groupName: 'Silk Sarees',
      name: 'Silk Saree A',
      barcode: '5407001',
      size: 'Free',
      hsnCode: '5407',
      gstRateBps: 500,
      mrpPaise: 149900,
      costPricePaise: 90000,
      sellingPricePaise: 129900,
    );
    const p2 = Product(
      id: 'p2',
      shopId: 's1',
      groupName: 'Cotton Kurtis',
      name: 'Kurti B',
      barcode: '5208004',
      size: '',
      hsnCode: '5208',
      gstRateBps: 500,
      mrpPaise: 79900,
      costPricePaise: 45000,
      sellingPricePaise: 69900,
    );

    final bytes = await BarcodeSheetPdfBuilder.buildA4SheetPdf(
      shopName: 'Sri Gouri Saree',
      queue: const [
        BarcodeLabelItem(product: p1, quantity: 35, sizeOverride: '6.3m'),
        BarcodeLabelItem(product: p2, quantity: 30),
      ],
      // Skip 10 slots -> 10 + 65 = 75 slots -> must overflow onto 2 PDF pages!
      config: const BarcodeSheetConfig(skipLabels: 10),
      showCutGuides: true,
    );
    expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
    expect(bytes.length, greaterThan(1500));
    final pdfText = latin1.decode(bytes);
    expect(RegExp(r'/Type\s*/Page(?!s)').allMatches(pdfText).length, 2);
  });
}
