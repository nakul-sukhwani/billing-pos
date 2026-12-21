/// Exact millimeter A4 65-label (Oddy ST-65 / Avery L7651) Code 128 PDF generator.
/// Supports skip offset (1–65 start position), multi-page overflow, and custom label mm.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:shopbill_backend/shopbill_backend.dart';

class BarcodeLabelItem {
  const BarcodeLabelItem({
    required this.product,
    required this.quantity,
    this.sizeOverride,
  });

  final Product product;
  final int quantity;
  final String? sizeOverride;

  BarcodeLabelItem copyWith({int? quantity, String? sizeOverride}) =>
      BarcodeLabelItem(
        product: product,
        quantity: quantity ?? this.quantity,
        sizeOverride: sizeOverride ?? this.sizeOverride,
      );

  String get effectiveSize {
    final s = (sizeOverride ?? product.size).trim();
    return s;
  }
}

class BarcodeSheetConfig {
  const BarcodeSheetConfig({
    this.skipLabels = 0,
    this.useCustomSize = false,
    this.customWidthMm = 38.1,
    this.customHeightMm = 21.2,
  });

  /// Number of leading empty slots to skip (0 = start at position 1).
  final int skipLabels;
  final bool useCustomSize;
  final double customWidthMm;
  final double customHeightMm;

  // Exact Oddy ST-65 / Avery L7651 A4 sheet geometry (mm):
  // Width:  4.75*2 + 5*38.1 + 4*2.5 = 210.0 mm
  // Height: 10.7*2 + 13*21.2        = 297.0 mm
  static const double stdLabelWidthMm = 38.1;
  static const double stdLabelHeightMm = 21.2;
  static const double stdTopMarginMm = 10.7;
  static const double stdLeftMarginMm = 4.75;
  static const double stdHGapMm = 2.5;
  static const double stdVGapMm = 0.0;
  static const int stdCols = 5;
  static const int stdRows = 13;

  double get labelWidthMm =>
      useCustomSize ? customWidthMm.clamp(20.0, 100.0) : stdLabelWidthMm;
  double get labelHeightMm =>
      useCustomSize ? customHeightMm.clamp(12.0, 60.0) : stdLabelHeightMm;
  double get hGapMm => useCustomSize ? 2.5 : stdHGapMm;
  double get vGapMm => useCustomSize ? 0.0 : stdVGapMm;
  double get marginLeftMm => useCustomSize
      ? math.max(4.0, (210.0 - (cols * labelWidthMm + (cols - 1) * hGapMm)) / 2)
      : stdLeftMarginMm;
  double get marginTopMm => useCustomSize
      ? math.max(
          4.0,
          (297.0 - (rows * labelHeightMm + (rows - 1) * vGapMm)) / 2,
        )
      : stdTopMarginMm;

  int get cols => useCustomSize
      ? math.max(1, ((210.0 - 8.0 + hGapMm) / (labelWidthMm + hGapMm)).floor())
      : stdCols;
  int get rows => useCustomSize
      ? math.max(1, ((297.0 - 8.0 + vGapMm) / (labelHeightMm + vGapMm)).floor())
      : stdRows;
  int get labelsPerPage => cols * rows;
}

class BarcodeSheetPdfBuilder {
  const BarcodeSheetPdfBuilder._();

  static const double _mm = PdfPageFormat.mm;

  static Future<Uint8List> buildA4SheetPdf({
    required String shopName,
    required List<BarcodeLabelItem> queue,
    BarcodeSheetConfig config = const BarcodeSheetConfig(),
    bool showCutGuides = false,
  }) async {
    final doc = pw.Document();
    final perPage = config.labelsPerPage;
    final skip = config.skipLabels.clamp(0, perPage - 1);

    // Flatten queue into a slot list with leading null placeholders for skipped stickers.
    final slots = <BarcodeLabelItem?>[for (var i = 0; i < skip; i++) null];
    for (final entry in queue) {
      final qty = entry.quantity.clamp(0, 500);
      for (var i = 0; i < qty; i++) {
        slots.add(entry);
      }
    }
    if (slots.length == skip) {
      // Ensure preview always shows an empty sheet grid cleanly.
      while (slots.length < perPage) {
        slots.add(null);
      }
    }

    final totalPages = (slots.length / perPage).ceil();
    final labelW = config.labelWidthMm * _mm;
    final labelH = config.labelHeightMm * _mm;
    final hGap = config.hGapMm * _mm;
    final vGap = config.vGapMm * _mm;
    final upperShop = shopName.trim().isEmpty
        ? 'SHOPBILL'
        : shopName.trim().toUpperCase();

    for (var pageIdx = 0; pageIdx < totalPages; pageIdx++) {
      final start = pageIdx * perPage;
      final pageRows = <pw.Widget>[];

      for (var r = 0; r < config.rows; r++) {
        final rowCells = <pw.Widget>[];
        for (var c = 0; c < config.cols; c++) {
          final slotIndex = start + r * config.cols + c;
          final item = slotIndex < slots.length ? slots[slotIndex] : null;
          rowCells.add(
            _buildSticker(
              upperShop: upperShop,
              item: item,
              width: labelW,
              height: labelH,
              showCutGuide: showCutGuides,
            ),
          );
          if (c < config.cols - 1 && hGap > 0) {
            rowCells.add(pw.SizedBox(width: hGap));
          }
        }
        pageRows.add(pw.Row(children: rowCells));
        if (r < config.rows - 1 && vGap > 0) {
          pageRows.add(pw.SizedBox(height: vGap));
        }
      }

      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: pw.EdgeInsets.symmetric(
            horizontal: config.marginLeftMm * _mm,
            vertical: config.marginTopMm * _mm,
          ),
          build: (_) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: pageRows,
          ),
        ),
      );
    }

    return doc.save();
  }

  static pw.Widget _buildSticker({
    required String upperShop,
    required BarcodeLabelItem? item,
    required double width,
    required double height,
    required bool showCutGuide,
  }) {
    final border = showCutGuide
        ? pw.Border.all(color: PdfColors.grey300, width: 0.35)
        : null;
    if (item == null) {
      return pw.Container(
        width: width,
        height: height,
        decoration: pw.BoxDecoration(border: border),
      );
    }

    final p = item.product;
    final code = p.barcode.trim().isNotEmpty
        ? p.barcode.trim()
        : (p.hsnCode.trim().isNotEmpty ? '${p.hsnCode.trim()}001' : 'SB001');
    final sizeStr = item.effectiveSize;
    final metaLine = [
      if (p.hsnCode.trim().isNotEmpty) 'HSN: ${p.hsnCode.trim()}',
      if (sizeStr.isNotEmpty) 'Size: $sizeStr',
    ].join(' | ');
    final mrpRupees = (p.mrpPaise / 100).toStringAsFixed(
      p.mrpPaise % 100 == 0 ? 0 : 2,
    );

    return pw.Container(
      width: width,
      height: height,
      padding: const pw.EdgeInsets.symmetric(
        horizontal: 1.2 * _mm,
        vertical: 0.8 * _mm,
      ),
      decoration: pw.BoxDecoration(border: border),
      child: pw.Column(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          pw.Text(
            upperShop,
            maxLines: 1,
            overflow: pw.TextOverflow.clip,
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(fontSize: 6.2, fontWeight: pw.FontWeight.bold),
          ),
          // Minimum 2.2mm left/right quiet zone so budget 1D scanners read cleanly.
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(horizontal: 2.2 * _mm),
            child: pw.BarcodeWidget(
              barcode: pw.Barcode.code128(),
              data: code,
              width: width - 6.8 * _mm,
              height: math.max(7.5 * _mm, height - 12.2 * _mm),
              drawText: true,
              textStyle: const pw.TextStyle(fontSize: 4.5),
            ),
          ),
          pw.Column(
            mainAxisSize: pw.MainAxisSize.min,
            children: [
              if (metaLine.isNotEmpty)
                pw.Text(
                  metaLine,
                  maxLines: 1,
                  overflow: pw.TextOverflow.clip,
                  textAlign: pw.TextAlign.center,
                  style: const pw.TextStyle(fontSize: 5.2),
                ),
              pw.Text(
                'MRP: Rs $mrpRupees',
                maxLines: 1,
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  fontSize: 7.0,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
