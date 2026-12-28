/// Deterministic A4, A5, 80mm, and 58mm invoice PDF generator from JSON templates.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

class InvoicePdfRenderer {
  const InvoicePdfRenderer._();

  static PdfPageFormat _formatForPaper(
    String paperSize, {
    bool landscape = false,
  }) => switch (paperSize) {
    'A5' => landscape ? PdfPageFormat.a5.landscape : PdfPageFormat.a5,
    '80mm' => PdfPageFormat.roll80,
    '58mm' => PdfPageFormat.roll57,
    _ => landscape ? PdfPageFormat.a4.landscape : PdfPageFormat.a4,
  };

  static PdfColor _parseHexColor(String hex) {
    final clean = hex.replaceAll('#', '').trim();
    if (clean.length == 6) {
      final value = int.tryParse(clean, radix: 16);
      if (value != null) return PdfColor.fromInt(0xFF000000 | value);
    }
    return PdfColor.fromHex('#0F6B4E');
  }

  static Future<Uint8List> buildInvoicePdf({
    required Shop shop,
    required Invoice invoice,
    required InvoiceTemplate template,
    required String mediaRootDir,
  }) async {
    final doc = pw.Document();
    final isThermal =
        template.paperSize == '80mm' || template.paperSize == '58mm';
    final paper = _formatForPaper(
      template.paperSize,
      landscape: !isThermal && template.isLandscape,
    );
    final accent = _parseHexColor(template.accentHex);

    pw.MemoryImage? logoImg;
    if (shop.logoPath.isNotEmpty) {
      final f = File(p.join(mediaRootDir, shop.logoPath));
      if (await f.exists()) {
        logoImg = pw.MemoryImage(await f.readAsBytes());
      }
    }

    pw.MemoryImage? sigImg;
    if (template.showSignature && shop.signaturePath.isNotEmpty) {
      final f = File(p.join(mediaRootDir, shop.signaturePath));
      if (await f.exists()) {
        sigImg = pw.MemoryImage(await f.readAsBytes());
      }
    }

    final headerTitle = invoice.docMode == DocMode.billOfSupply
        ? 'BILL OF SUPPLY'
        : template.headerTitle;

    final baseSize = isThermal
        ? (template.paperSize == '58mm' ? 7.5 : 8.5)
        : (template.paperSize == 'A5' ? 8.5 : 9.5);

    doc.addPage(
      pw.Page(
        pageFormat: paper,
        margin: pw.EdgeInsets.all(isThermal ? 8 : 24),
        build: (_) {
          if (isThermal) {
            return _buildThermalLayout(
              shop: shop,
              invoice: invoice,
              template: template,
              headerTitle: headerTitle,
              baseSize: baseSize,
              logoImg: logoImg,
            );
          }
          if (template.theme == 'editorial') {
            return _buildEditorialLayout(
              shop: shop,
              invoice: invoice,
              template: template,
              headerTitle: headerTitle,
              accent: accent,
              baseSize: baseSize,
              logoImg: logoImg,
              sigImg: sigImg,
            );
          }
          return _buildSheetLayout(
            shop: shop,
            invoice: invoice,
            template: template,
            headerTitle: headerTitle,
            accent: accent,
            baseSize: baseSize,
            logoImg: logoImg,
            sigImg: sigImg,
          );
        },
      ),
    );

    return doc.save();
  }

  static pw.Widget _buildThermalLayout({
    required Shop shop,
    required Invoice invoice,
    required InvoiceTemplate template,
    required String headerTitle,
    required double baseSize,
    pw.MemoryImage? logoImg,
  }) {
    final upiPayload = shop.upiId.isNotEmpty
        ? 'upi://pay?pa=${shop.upiId}&pn=${Uri.encodeComponent(shop.name)}'
              '&am=${(invoice.grandTotalPaise / 100).toStringAsFixed(2)}&cu=INR'
              '&tn=${Uri.encodeComponent(invoice.invoiceNumber)}'
        : '';

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        if (logoImg != null)
          pw.Center(child: pw.Image(logoImg, width: 38, height: 38)),
        pw.Center(
          child: pw.Text(
            shop.name,
            style: pw.TextStyle(
              fontSize: baseSize + 3,
              fontWeight: pw.FontWeight.bold,
            ),
            textAlign: pw.TextAlign.center,
          ),
        ),
        if (shop.address.isNotEmpty)
          pw.Text(
            shop.address,
            style: pw.TextStyle(fontSize: baseSize - 0.5),
            textAlign: pw.TextAlign.center,
          ),
        if (shop.gstin.isNotEmpty)
          pw.Text(
            'GSTIN: ${shop.gstin}',
            style: pw.TextStyle(fontSize: baseSize - 0.5),
            textAlign: pw.TextAlign.center,
          ),
        pw.Divider(thickness: 0.7),
        pw.Center(
          child: pw.Text(
            headerTitle,
            style: pw.TextStyle(
              fontSize: baseSize + 0.5,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
        ),
        pw.Text(
          'No: ${invoice.invoiceNumber}  Date: ${invoice.invoiceDate}',
          style: pw.TextStyle(fontSize: baseSize - 0.5),
        ),
        pw.Text(
          'Customer: ${invoice.customerName}',
          style: pw.TextStyle(fontSize: baseSize - 0.5),
        ),
        pw.Divider(thickness: 0.7),
        ...invoice.items.map(
          (item) => pw.Padding(
            padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: pw.Text(
                    '${item.productName}'
                    '${template.showHsn && item.hsnCode.isNotEmpty ? ' (HSN ${item.hsnCode})' : ''}'
                    '\n${formatQtyMilli(item.qtyMilli)} x ${formatRupees(item.unitPricePaise, includeSymbol: false)}'
                    '${template.showDiscount && item.discountPaise > 0 ? ' (-${formatRupees(item.discountPaise, includeSymbol: false)})' : ''}',
                    style: pw.TextStyle(fontSize: baseSize),
                  ),
                ),
                pw.Text(
                  formatRupees(item.lineTotalPaise, includeSymbol: false),
                  style: pw.TextStyle(
                    fontSize: baseSize,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ),
        pw.Divider(thickness: 0.7),
        if (template.showTaxSplit && invoice.docMode == DocMode.taxInvoice) ...[
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text('Taxable', style: pw.TextStyle(fontSize: baseSize)),
              pw.Text(
                formatRupees(invoice.taxableTotalPaise, includeSymbol: false),
                style: pw.TextStyle(fontSize: baseSize),
              ),
            ],
          ),
          if (invoice.igstPaise > 0)
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text('IGST', style: pw.TextStyle(fontSize: baseSize)),
                pw.Text(
                  formatRupees(invoice.igstPaise, includeSymbol: false),
                  style: pw.TextStyle(fontSize: baseSize),
                ),
              ],
            )
          else ...[
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text('CGST', style: pw.TextStyle(fontSize: baseSize)),
                pw.Text(
                  formatRupees(invoice.cgstPaise, includeSymbol: false),
                  style: pw.TextStyle(fontSize: baseSize),
                ),
              ],
            ),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text('SGST', style: pw.TextStyle(fontSize: baseSize)),
                pw.Text(
                  formatRupees(invoice.sgstPaise, includeSymbol: false),
                  style: pw.TextStyle(fontSize: baseSize),
                ),
              ],
            ),
          ],
        ],
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'TOTAL',
              style: pw.TextStyle(
                fontSize: baseSize + 2,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.Text(
              'Rs ${formatRupees(invoice.grandTotalPaise, includeSymbol: false)}',
              style: pw.TextStyle(
                fontSize: baseSize + 2,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
          ],
        ),
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'Paid: Rs ${formatRupees(invoice.paidPaise, includeSymbol: false)}',
              style: pw.TextStyle(fontSize: baseSize - 0.5),
            ),
            pw.Text(
              'Due: Rs ${formatRupees(invoice.duePaise, includeSymbol: false)}',
              style: pw.TextStyle(fontSize: baseSize - 0.5),
            ),
          ],
        ),
        if (template.showAmountWords) ...[
          pw.SizedBox(height: 4),
          pw.Text(
            amountInWords(invoice.grandTotalPaise),
            style: pw.TextStyle(fontSize: baseSize - 1),
            textAlign: pw.TextAlign.center,
          ),
        ],
        if (template.showUpiQr && upiPayload.isNotEmpty) ...[
          pw.SizedBox(height: 6),
          pw.Center(
            child: pw.BarcodeWidget(
              barcode: pw.Barcode.qrCode(),
              data: upiPayload,
              width: 56,
              height: 56,
            ),
          ),
          pw.Center(
            child: pw.Text(
              'Scan to Pay (UPI)',
              style: pw.TextStyle(fontSize: baseSize - 1),
            ),
          ),
        ],
        if (template.showTerms && shop.footerNote.isNotEmpty) ...[
          pw.SizedBox(height: 6),
          pw.Center(
            child: pw.Text(
              shop.footerNote,
              style: pw.TextStyle(fontSize: baseSize - 0.5),
            ),
          ),
        ],
      ],
    );
  }

  static pw.Widget _buildSheetLayout({
    required Shop shop,
    required Invoice invoice,
    required InvoiceTemplate template,
    required String headerTitle,
    required PdfColor accent,
    required double baseSize,
    pw.MemoryImage? logoImg,
    pw.MemoryImage? sigImg,
  }) {
    final upiPayload = shop.upiId.isNotEmpty
        ? 'upi://pay?pa=${shop.upiId}&pn=${Uri.encodeComponent(shop.name)}'
              '&am=${(invoice.grandTotalPaise / 100).toStringAsFixed(2)}&cu=INR'
              '&tn=${Uri.encodeComponent(invoice.invoiceNumber)}'
        : '';

    final theme = template.theme;
    final isBanner = theme == 'banner';
    final isMinimal = theme == 'minimal';
    final isBordered = theme == 'bordered';
    final isModern = theme == 'modern';
    final isGrid = theme == 'grid' || theme == 'compact';

    final softTint = PdfColor(
      accent.red * 0.08 + 0.92,
      accent.green * 0.08 + 0.92,
      accent.blue * 0.08 + 0.92,
    );
    final headerTextColor = isBanner ? PdfColors.white : accent;
    final metaTextColor = isBanner ? PdfColors.white : PdfColors.black;

    final shopBlock = pw.Column(
      crossAxisAlignment: isBordered
          ? pw.CrossAxisAlignment.center
          : pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          shop.name,
          style: pw.TextStyle(
            fontSize: baseSize + (isBordered ? 8 : 6),
            fontWeight: pw.FontWeight.bold,
            color: isMinimal ? PdfColors.black : headerTextColor,
          ),
          textAlign: isBordered ? pw.TextAlign.center : pw.TextAlign.left,
        ),
        if (shop.address.isNotEmpty)
          pw.Text(
            shop.address,
            style: pw.TextStyle(fontSize: baseSize, color: metaTextColor),
            textAlign: isBordered ? pw.TextAlign.center : pw.TextAlign.left,
          ),
        if (shop.phone.isNotEmpty)
          pw.Text(
            'Phone: ${shop.phone}',
            style: pw.TextStyle(fontSize: baseSize, color: metaTextColor),
          ),
        if (shop.gstin.isNotEmpty)
          pw.Text(
            'GSTIN: ${shop.gstin}',
            style: pw.TextStyle(
              fontSize: baseSize,
              fontWeight: pw.FontWeight.bold,
              color: metaTextColor,
            ),
          ),
        pw.Text(
          'State: ${shop.stateCode}-${shop.stateName}',
          style: pw.TextStyle(fontSize: baseSize, color: metaTextColor),
        ),
      ],
    );

    final invoiceMetaBlock = pw.Column(
      crossAxisAlignment: isBordered
          ? pw.CrossAxisAlignment.center
          : pw.CrossAxisAlignment.end,
      children: [
        pw.Text(
          headerTitle,
          style: pw.TextStyle(
            fontSize: baseSize + 5,
            fontWeight: pw.FontWeight.bold,
            color: isMinimal ? PdfColors.black : headerTextColor,
          ),
        ),
        pw.SizedBox(height: 3),
        pw.Text(
          'Invoice No: ${invoice.invoiceNumber}',
          style: pw.TextStyle(
            fontSize: baseSize,
            fontWeight: pw.FontWeight.bold,
            color: metaTextColor,
          ),
        ),
        pw.Text(
          'Date: ${invoice.invoiceDate}',
          style: pw.TextStyle(fontSize: baseSize, color: metaTextColor),
        ),
        pw.Text(
          'Place of Supply: ${invoice.placeOfSupply}',
          style: pw.TextStyle(fontSize: baseSize, color: metaTextColor),
        ),
      ],
    );

    final headerWidget = isBordered
        ? pw.Container(
            padding: const pw.EdgeInsets.only(bottom: 10),
            decoration: pw.BoxDecoration(
              border: pw.Border(
                bottom: pw.BorderSide(color: accent, width: 1.5),
              ),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                if (logoImg != null) ...[
                  pw.Image(logoImg, width: 48, height: 48),
                  pw.SizedBox(height: 6),
                ],
                shopBlock,
                pw.SizedBox(height: 6),
                pw.Container(
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  decoration: pw.BoxDecoration(
                    color: softTint,
                    border: pw.Border.all(color: accent, width: 0.7),
                    borderRadius: const pw.BorderRadius.all(
                      pw.Radius.circular(3),
                    ),
                  ),
                  child: invoiceMetaBlock,
                ),
              ],
            ),
          )
        : pw.Container(
            padding: isBanner || isModern
                ? const pw.EdgeInsets.all(12)
                : const pw.EdgeInsets.only(bottom: 10),
            decoration: isBanner
                ? pw.BoxDecoration(
                    color: accent,
                    borderRadius: const pw.BorderRadius.all(
                      pw.Radius.circular(4),
                    ),
                  )
                : isModern
                ? pw.BoxDecoration(
                    color: softTint,
                    border: pw.Border(
                      left: pw.BorderSide(color: accent, width: 4),
                    ),
                  )
                : pw.BoxDecoration(
                    border: pw.Border(
                      bottom: pw.BorderSide(
                        color: isMinimal ? PdfColors.black : accent,
                        width: isMinimal ? 0.9 : 1.8,
                      ),
                    ),
                  ),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                if (template.logoPosition == 'left' && logoImg != null) ...[
                  pw.Image(logoImg, width: 52, height: 52),
                  pw.SizedBox(width: 12),
                ],
                pw.Expanded(child: shopBlock),
                if (template.logoPosition == 'right' && logoImg != null) ...[
                  pw.SizedBox(width: 12),
                  pw.Image(logoImg, width: 52, height: 52),
                ],
                pw.SizedBox(width: 10),
                invoiceMetaBlock,
              ],
            ),
          );

    final headers = <String>[
      '#',
      'Item',
      if (template.showHsn) 'HSN',
      'Qty',
      if (template.showMrp) 'MRP',
      'Rate',
      if (template.showDiscount) 'Disc',
      'Taxable',
      if (template.showTaxSplit && invoice.docMode == DocMode.taxInvoice)
        'GST%',
      'Total',
    ];

    final rows = <List<String>>[];
    for (var i = 0; i < invoice.items.length; i++) {
      final item = invoice.items[i];
      rows.add([
        '${i + 1}',
        item.productName,
        if (template.showHsn) item.hsnCode,
        '${formatQtyMilli(item.qtyMilli)} ${item.unit}',
        if (template.showMrp) formatRupees(item.mrpPaise, includeSymbol: false),
        formatRupees(item.unitPricePaise, includeSymbol: false),
        if (template.showDiscount)
          formatRupees(item.discountPaise, includeSymbol: false),
        formatRupees(item.taxablePaise, includeSymbol: false),
        if (template.showTaxSplit && invoice.docMode == DocMode.taxInvoice)
          '${(item.gstRateBps / 100).toStringAsFixed(0)}%',
        formatRupees(item.lineTotalPaise, includeSymbol: false),
      ]);
    }

    final body = pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        headerWidget,
        pw.SizedBox(height: isGrid ? 7 : 10),
        pw.Container(
          padding: pw.EdgeInsets.all(isGrid ? 6 : 8),
          decoration: pw.BoxDecoration(
            color: isModern ? softTint : null,
            border: pw.Border.all(
              color: isBordered ? accent : PdfColors.grey400,
              width: isMinimal ? 0.5 : 0.7,
            ),
            borderRadius: const pw.BorderRadius.all(pw.Radius.circular(3)),
          ),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                'Bill To: ${invoice.customerName}',
                style: pw.TextStyle(
                  fontSize: baseSize + 0.5,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              if (invoice.customerPhone.isNotEmpty)
                pw.Text(
                  'Phone: ${invoice.customerPhone}',
                  style: pw.TextStyle(fontSize: baseSize),
                ),
              if (invoice.customerGstin.isNotEmpty)
                pw.Text(
                  'GSTIN: ${invoice.customerGstin}',
                  style: pw.TextStyle(fontSize: baseSize),
                ),
            ],
          ),
        ),
        pw.SizedBox(height: isGrid ? 7 : 10),
        pw.TableHelper.fromTextArray(
          headers: headers,
          data: rows,
          headerStyle: pw.TextStyle(
            color: isMinimal ? PdfColors.black : PdfColors.white,
            fontWeight: pw.FontWeight.bold,
            fontSize: baseSize - 0.5,
          ),
          headerDecoration: pw.BoxDecoration(
            color: isMinimal ? PdfColors.grey200 : accent,
          ),
          oddRowDecoration: isModern ? pw.BoxDecoration(color: softTint) : null,
          cellStyle: pw.TextStyle(fontSize: baseSize - 0.5),
          cellPadding: pw.EdgeInsets.symmetric(
            horizontal: isGrid ? 3 : 4,
            vertical: isGrid ? 3.5 : 5,
          ),
          border: pw.TableBorder.all(
            color: isBordered ? accent : PdfColors.grey300,
            width: isGrid ? 0.7 : 0.5,
          ),
        ),
        pw.SizedBox(height: 10),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              flex: 3,
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  if (template.showAmountWords) ...[
                    pw.Text(
                      'Amount in Words:',
                      style: pw.TextStyle(
                        fontSize: baseSize - 0.5,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    pw.Text(
                      amountInWords(invoice.grandTotalPaise),
                      style: pw.TextStyle(fontSize: baseSize),
                    ),
                    pw.SizedBox(height: 6),
                  ],
                  if (template.showBankDetails &&
                      shop.bankDetails.isNotEmpty) ...[
                    pw.Text(
                      'Bank Details:',
                      style: pw.TextStyle(
                        fontSize: baseSize - 0.5,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    pw.Text(
                      shop.bankDetails,
                      style: pw.TextStyle(fontSize: baseSize - 0.5),
                    ),
                  ],
                  if (template.showUpiQr && upiPayload.isNotEmpty) ...[
                    pw.SizedBox(height: 6),
                    pw.Row(
                      children: [
                        pw.BarcodeWidget(
                          barcode: pw.Barcode.qrCode(),
                          data: upiPayload,
                          width: 56,
                          height: 56,
                        ),
                        pw.SizedBox(width: 8),
                        pw.Text(
                          'Scan UPI QR to Pay\n${shop.upiId}',
                          style: pw.TextStyle(fontSize: baseSize - 1),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            pw.SizedBox(width: 16),
            pw.Expanded(
              flex: 2,
              child: pw.Container(
                padding: const pw.EdgeInsets.all(8),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.grey400, width: 0.6),
                ),
                child: pw.Column(
                  children: [
                    _sumRow(
                      'Subtotal',
                      formatRupees(invoice.subtotalPaise, includeSymbol: false),
                      baseSize,
                    ),
                    if (invoice.itemDiscountPaise + invoice.billDiscountPaise >
                        0)
                      _sumRow(
                        'Discount',
                        '-${formatRupees(invoice.itemDiscountPaise + invoice.billDiscountPaise, includeSymbol: false)}',
                        baseSize,
                      ),
                    _sumRow(
                      'Taxable',
                      formatRupees(
                        invoice.taxableTotalPaise,
                        includeSymbol: false,
                      ),
                      baseSize,
                    ),
                    if (template.showTaxSplit &&
                        invoice.docMode == DocMode.taxInvoice)
                      if (invoice.igstPaise > 0)
                        _sumRow(
                          'IGST',
                          formatRupees(invoice.igstPaise, includeSymbol: false),
                          baseSize,
                        )
                      else ...[
                        _sumRow(
                          'CGST',
                          formatRupees(invoice.cgstPaise, includeSymbol: false),
                          baseSize,
                        ),
                        _sumRow(
                          'SGST',
                          formatRupees(invoice.sgstPaise, includeSymbol: false),
                          baseSize,
                        ),
                      ],
                    if (invoice.roundOffPaise != 0)
                      _sumRow(
                        'Round Off',
                        formatRupees(
                          invoice.roundOffPaise,
                          includeSymbol: false,
                        ),
                        baseSize,
                      ),
                    pw.Divider(thickness: 0.8),
                    _sumRow(
                      'Grand Total (INR)',
                      formatRupees(
                        invoice.grandTotalPaise,
                        includeSymbol: false,
                      ),
                      baseSize + 1.5,
                      bold: true,
                    ),
                    _sumRow(
                      'Paid',
                      formatRupees(invoice.paidPaise, includeSymbol: false),
                      baseSize,
                    ),
                    _sumRow(
                      'Balance Due',
                      formatRupees(invoice.duePaise, includeSymbol: false),
                      baseSize,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        pw.Spacer(),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Expanded(
              child: template.showTerms
                  ? pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          'Terms & Conditions:',
                          style: pw.TextStyle(
                            fontSize: baseSize - 1,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                        pw.Text(
                          invoice.termsSnapshot,
                          style: pw.TextStyle(fontSize: baseSize - 1.5),
                        ),
                      ],
                    )
                  : pw.SizedBox(),
            ),
            pw.Column(
              children: [
                if (sigImg != null) pw.Image(sigImg, width: 90, height: 34),
                pw.Text(
                  'For ${shop.name}',
                  style: pw.TextStyle(
                    fontSize: baseSize - 0.5,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.Text(
                  'Authorised Signatory',
                  style: pw.TextStyle(fontSize: baseSize - 1.5),
                ),
              ],
            ),
          ],
        ),
      ],
    );

    if (isBordered) {
      return pw.Container(
        padding: const pw.EdgeInsets.all(12),
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: accent, width: 1.5),
          borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
        ),
        child: body,
      );
    }
    return body;
  }

  /// Ink-saving editorial layout: pure white paper, thin accent horizontal rules,
  /// wide letter-spaced title, vertical divider before Grand Total, zero heavy fills.
  static pw.Widget _buildEditorialLayout({
    required Shop shop,
    required Invoice invoice,
    required InvoiceTemplate template,
    required String headerTitle,
    required PdfColor accent,
    required double baseSize,
    pw.MemoryImage? logoImg,
    pw.MemoryImage? sigImg,
  }) {
    final isLandscape = template.isLandscape;
    final isTax =
        template.showTaxSplit && invoice.docMode == DocMode.taxInvoice;
    final subtleStripe = PdfColor.fromHex('#F6F6F4');
    final upiPayload = shop.upiId.isNotEmpty
        ? 'upi://pay?pa=${shop.upiId}&pn=${Uri.encodeComponent(shop.name)}'
              '&am=${(invoice.grandTotalPaise / 100).toStringAsFixed(2)}&cu=INR'
              '&tn=${Uri.encodeComponent(invoice.invoiceNumber)}'
        : '';

    final spacedTitle = headerTitle.toUpperCase().split('').join(' ');
    final discTotal = invoice.itemDiscountPaise + invoice.billDiscountPaise;

    // Wide letter-spaced editorial title
    final titleWidget = pw.Text(
      spacedTitle,
      style: pw.TextStyle(
        fontSize: isLandscape
            ? (template.paperSize == 'A5' ? 14 : 21)
            : (template.paperSize == 'A5' ? 14 : 18),
        fontWeight: pw.FontWeight.normal,
        color: PdfColors.grey900,
        letterSpacing: isLandscape ? 2.8 : 2.0,
      ),
      textAlign: pw.TextAlign.right,
    );

    final shopIdentity = pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        if (logoImg != null) ...[
          pw.Image(
            logoImg,
            width: template.paperSize == 'A5' ? 32 : 42,
            height: template.paperSize == 'A5' ? 32 : 42,
          ),
          pw.SizedBox(height: 5),
        ],
        pw.Text(
          shop.name.toUpperCase(),
          style: pw.TextStyle(
            fontSize: baseSize + (isLandscape ? 3.5 : 4.5),
            fontWeight: pw.FontWeight.bold,
            color: accent,
          ),
        ),
        if (shop.address.isNotEmpty)
          pw.Text(
            shop.address,
            style: pw.TextStyle(
              fontSize: baseSize - 1,
              color: PdfColors.grey700,
            ),
          ),
        if (shop.phone.isNotEmpty)
          pw.Text(
            'P: ${shop.phone}',
            style: pw.TextStyle(
              fontSize: baseSize - 1,
              color: PdfColors.grey700,
            ),
          ),
        if (shop.gstin.isNotEmpty)
          pw.Text(
            'GSTIN: ${shop.gstin}',
            style: pw.TextStyle(
              fontSize: baseSize - 1,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.grey900,
            ),
          ),
        pw.Text(
          'State: ${shop.stateCode}-${shop.stateName}',
          style: pw.TextStyle(
            fontSize: baseSize - 1.2,
            color: PdfColors.grey700,
          ),
        ),
      ],
    );

    final metaRows = pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        _edMetaLine('Invoice Date', invoice.invoiceDate, baseSize - 0.8),
        _edMetaLine('Invoice No', invoice.invoiceNumber, baseSize - 0.8),
        _edMetaLine('Supply', invoice.placeOfSupply, baseSize - 0.8),
      ],
    );

    final billToBlock = pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          'Invoice To,',
          style: pw.TextStyle(fontSize: baseSize - 1, color: PdfColors.grey700),
        ),
        pw.SizedBox(height: 2),
        pw.Text(
          invoice.customerName,
          style: pw.TextStyle(
            fontSize: baseSize + 1.5,
            fontWeight: pw.FontWeight.bold,
            color: PdfColors.black,
          ),
        ),
        if (invoice.customerPhone.isNotEmpty)
          pw.Text(
            'P: ${invoice.customerPhone}',
            style: pw.TextStyle(
              fontSize: baseSize - 1,
              color: PdfColors.grey700,
            ),
          ),
        if (invoice.customerGstin.isNotEmpty)
          pw.Text(
            'GSTIN: ${invoice.customerGstin}',
            style: pw.TextStyle(
              fontSize: baseSize - 1,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.grey900,
            ),
          ),
      ],
    );

    final paymentBlock =
        ((template.showBankDetails && shop.bankDetails.isNotEmpty) ||
            (template.showUpiQr && upiPayload.isNotEmpty))
        ? pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                'Payment Method',
                style: pw.TextStyle(
                  fontSize: baseSize - 0.5,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.black,
                ),
              ),
              pw.SizedBox(height: 3),
              if (template.showBankDetails && shop.bankDetails.isNotEmpty)
                pw.Text(
                  shop.bankDetails,
                  style: pw.TextStyle(
                    fontSize: baseSize - 1.2,
                    color: PdfColors.grey800,
                  ),
                ),
              if (template.showUpiQr && upiPayload.isNotEmpty) ...[
                pw.SizedBox(height: 5),
                pw.Row(
                  children: [
                    pw.BarcodeWidget(
                      barcode: pw.Barcode.qrCode(),
                      data: upiPayload,
                      width: template.paperSize == 'A5' ? 40 : 48,
                      height: template.paperSize == 'A5' ? 40 : 48,
                    ),
                    pw.SizedBox(width: 6),
                    pw.Expanded(
                      child: pw.Text(
                        'Scan to Pay (UPI)\n${shop.upiId}',
                        style: pw.TextStyle(
                          fontSize: baseSize - 1.6,
                          color: PdfColors.grey700,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          )
        : pw.SizedBox();

    final termsBlock = template.showTerms && invoice.termsSnapshot.isNotEmpty
        ? pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                'Terms & Conditions',
                style: pw.TextStyle(
                  fontSize: baseSize - 0.5,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.black,
                ),
              ),
              pw.SizedBox(height: 2),
              pw.Text(
                invoice.termsSnapshot,
                style: pw.TextStyle(
                  fontSize: baseSize - 1.5,
                  color: PdfColors.grey700,
                ),
              ),
            ],
          )
        : pw.SizedBox();

    // Editorial borderless table with thin accent top/bottom rules and ultra-light stripes
    final colHeaders = <({String label, int flex, pw.TextAlign align})>[
      (label: 'Item Description', flex: 5, align: pw.TextAlign.left),
      if (template.showHsn) (label: 'HSN', flex: 2, align: pw.TextAlign.center),
      if (template.showMrp) (label: 'MRP', flex: 2, align: pw.TextAlign.right),
      (label: 'Rate', flex: 2, align: pw.TextAlign.right),
      (label: 'QTY', flex: 2, align: pw.TextAlign.center),
      if (template.showDiscount)
        (label: 'Disc', flex: 2, align: pw.TextAlign.right),
      if (isTax) (label: 'GST', flex: 1, align: pw.TextAlign.center),
      (label: 'Total', flex: 2, align: pw.TextAlign.right),
    ];

    final tableWidget = pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 5),
          child: pw.Row(
            children: colHeaders
                .map(
                  (c) => pw.Expanded(
                    flex: c.flex,
                    child: pw.Text(
                      c.label,
                      textAlign: c.align,
                      style: pw.TextStyle(
                        fontSize: baseSize - 0.6,
                        fontWeight: pw.FontWeight.bold,
                        color: accent,
                      ),
                    ),
                  ),
                )
                .toList(),
          ),
        ),
        pw.Container(height: 1.2, color: accent),
        pw.SizedBox(height: 4),
        for (var i = 0; i < invoice.items.length; i++)
          () {
            final item = invoice.items[i];
            final vals = <String>[
              item.productName,
              if (template.showHsn) item.hsnCode,
              if (template.showMrp)
                formatRupees(item.mrpPaise, includeSymbol: false),
              formatRupees(item.unitPricePaise, includeSymbol: false),
              '${formatQtyMilli(item.qtyMilli)} ${item.unit}',
              if (template.showDiscount)
                formatRupees(item.discountPaise, includeSymbol: false),
              if (isTax) '${(item.gstRateBps / 100).toStringAsFixed(0)}%',
              formatRupees(item.lineTotalPaise, includeSymbol: false),
            ];
            return pw.Container(
              color: i.isEven ? subtleStripe : PdfColors.white,
              padding: pw.EdgeInsets.symmetric(
                horizontal: 5,
                vertical: template.paperSize == 'A5' ? 4.5 : 7,
              ),
              child: pw.Row(
                children: [
                  for (var j = 0; j < colHeaders.length; j++)
                    pw.Expanded(
                      flex: colHeaders[j].flex,
                      child: pw.Text(
                        vals[j],
                        textAlign: colHeaders[j].align,
                        style: pw.TextStyle(
                          fontSize: baseSize - 0.6,
                          fontWeight: j == 0 || j == colHeaders.length - 1
                              ? pw.FontWeight.bold
                              : pw.FontWeight.normal,
                          color: PdfColors.grey900,
                        ),
                      ),
                    ),
                ],
              ),
            );
          }(),
        pw.SizedBox(height: 4),
        pw.Container(height: 1.2, color: accent),
      ],
    );

    // Reference-style totals: breakdown | vertical divider | bold Grand Total
    final totalsBlock = pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: [
        pw.Expanded(
          flex: 5,
          child: pw.Column(
            children: [
              _sumRow(
                'Sub Total',
                formatRupees(invoice.subtotalPaise, includeSymbol: false),
                baseSize - 0.6,
              ),
              if (discTotal > 0)
                _sumRow(
                  'Discount',
                  '-${formatRupees(discTotal, includeSymbol: false)}',
                  baseSize - 0.6,
                ),
              _sumRow(
                'Taxable',
                formatRupees(invoice.taxableTotalPaise, includeSymbol: false),
                baseSize - 0.6,
              ),
              if (isTax)
                if (invoice.igstPaise > 0)
                  _sumRow(
                    'IGST',
                    formatRupees(invoice.igstPaise, includeSymbol: false),
                    baseSize - 0.6,
                  )
                else ...[
                  _sumRow(
                    'CGST',
                    formatRupees(invoice.cgstPaise, includeSymbol: false),
                    baseSize - 0.6,
                  ),
                  _sumRow(
                    'SGST',
                    formatRupees(invoice.sgstPaise, includeSymbol: false),
                    baseSize - 0.6,
                  ),
                ],
              if (invoice.roundOffPaise != 0)
                _sumRow(
                  'Round Off',
                  formatRupees(invoice.roundOffPaise, includeSymbol: false),
                  baseSize - 0.6,
                ),
              _sumRow(
                'Paid',
                formatRupees(invoice.paidPaise, includeSymbol: false),
                baseSize - 0.6,
              ),
              if (invoice.duePaise > 0)
                _sumRow(
                  'Balance Due',
                  formatRupees(invoice.duePaise, includeSymbol: false),
                  baseSize - 0.6,
                ),
            ],
          ),
        ),
        pw.SizedBox(width: 14),
        pw.Container(width: 1.0, height: 48, color: PdfColors.grey800),
        pw.SizedBox(width: 14),
        pw.Expanded(
          flex: 5,
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.end,
                crossAxisAlignment: pw.CrossAxisAlignment.center,
                children: [
                  pw.Text(
                    'Grand Total',
                    style: pw.TextStyle(
                      fontSize: baseSize + 0.5,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.grey900,
                    ),
                  ),
                  pw.SizedBox(width: 10),
                  pw.Text(
                    'Rs ${formatRupees(invoice.grandTotalPaise, includeSymbol: false)}',
                    style: pw.TextStyle(
                      fontSize: template.paperSize == 'A5'
                          ? baseSize + 5
                          : baseSize + 9,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.black,
                    ),
                  ),
                ],
              ),
              if (template.showAmountWords) ...[
                pw.SizedBox(height: 3),
                pw.Text(
                  amountInWords(invoice.grandTotalPaise),
                  textAlign: pw.TextAlign.right,
                  style: pw.TextStyle(
                    fontSize: baseSize - 1.5,
                    color: PdfColors.grey700,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );

    final footerRow = pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.end,
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text(
          'THANK YOU FOR YOUR BUSINESS!',
          style: pw.TextStyle(
            fontSize: baseSize - 0.5,
            color: accent,
            letterSpacing: 1.6,
          ),
        ),
        pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            if (sigImg != null) pw.Image(sigImg, width: 76, height: 28),
            pw.Text(
              'For ${shop.name}',
              style: pw.TextStyle(
                fontSize: baseSize - 1,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.Text(
              'Authorised Signatory',
              style: pw.TextStyle(
                fontSize: baseSize - 1.5,
                color: PdfColors.grey700,
              ),
            ),
          ],
        ),
      ],
    );

    if (isLandscape) {
      // Exact 2-column landscape layout matching user's reference image
      return pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Expanded(
            flex: 3,
            child: pw.Padding(
              padding: const pw.EdgeInsets.only(right: 16),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  shopIdentity,
                  pw.SizedBox(height: 10),
                  metaRows,
                  pw.SizedBox(height: 12),
                  billToBlock,
                  pw.SizedBox(height: 12),
                  paymentBlock,
                  pw.Spacer(),
                  termsBlock,
                ],
              ),
            ),
          ),
          pw.Expanded(
            flex: 7,
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                pw.Align(
                  alignment: pw.Alignment.centerRight,
                  child: titleWidget,
                ),
                pw.SizedBox(height: template.paperSize == 'A5' ? 12 : 18),
                tableWidget,
                pw.SizedBox(height: template.paperSize == 'A5' ? 10 : 16),
                totalsBlock,
                pw.Spacer(),
                footerRow,
              ],
            ),
          ),
        ],
      );
    }

    // Airy portrait variant keeping the exact same minimal ink-saving design
    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Expanded(child: shopIdentity),
            pw.SizedBox(width: 12),
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [titleWidget, pw.SizedBox(height: 8), metaRows],
            ),
          ],
        ),
        pw.SizedBox(height: 12),
        billToBlock,
        pw.SizedBox(height: 12),
        tableWidget,
        pw.SizedBox(height: 12),
        totalsBlock,
        pw.Spacer(),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(child: paymentBlock),
            pw.SizedBox(width: 16),
            pw.Expanded(child: termsBlock),
          ],
        ),
        pw.SizedBox(height: 10),
        footerRow,
      ],
    );
  }

  static pw.Widget _edMetaLine(String label, String value, double size) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1),
      child: pw.Row(
        mainAxisSize: pw.MainAxisSize.min,
        children: [
          pw.SizedBox(
            width: 60,
            child: pw.Text(
              label,
              style: pw.TextStyle(fontSize: size, color: PdfColors.grey700),
            ),
          ),
          pw.Text(
            ': $value',
            style: pw.TextStyle(
              fontSize: size,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.grey900,
            ),
          ),
        ],
      ),
    );
  }

  static pw.Widget _sumRow(
    String label,
    String val,
    double size, {
    bool bold = false,
  }) {
    final style = pw.TextStyle(
      fontSize: size,
      fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
    );
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(label, style: style),
          pw.Text(val, style: style),
        ],
      ),
    );
  }

  static Future<void> printInvoice({
    required Shop shop,
    required Invoice invoice,
    required InvoiceTemplate template,
    required String mediaRootDir,
  }) async {
    await Printing.layoutPdf(
      name: '${invoice.invoiceNumber}.pdf',
      onLayout: (_) => buildInvoicePdf(
        shop: shop,
        invoice: invoice,
        template: template,
        mediaRootDir: mediaRootDir,
      ),
    );
  }
}
