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

  static PdfPageFormat _formatForPaper(String paperSize) => switch (paperSize) {
    'A5' => PdfPageFormat.a5,
    '80mm' => PdfPageFormat.roll80,
    '58mm' => PdfPageFormat.roll57,
    _ => PdfPageFormat.a4,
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
    final paper = _formatForPaper(template.paperSize);
    final isThermal =
        template.paperSize == '80mm' || template.paperSize == '58mm';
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
                    '${item.productName}\n${formatQtyMilli(item.qtyMilli)} x ${formatRupees(item.unitPricePaise, includeSymbol: false)}',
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

    final shopBlock = pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          shop.name,
          style: pw.TextStyle(
            fontSize: baseSize + 6,
            fontWeight: pw.FontWeight.bold,
            color: accent,
          ),
        ),
        if (shop.address.isNotEmpty)
          pw.Text(shop.address, style: pw.TextStyle(fontSize: baseSize)),
        if (shop.phone.isNotEmpty)
          pw.Text(
            'Phone: ${shop.phone}',
            style: pw.TextStyle(fontSize: baseSize),
          ),
        if (shop.gstin.isNotEmpty)
          pw.Text(
            'GSTIN: ${shop.gstin}',
            style: pw.TextStyle(
              fontSize: baseSize,
              fontWeight: pw.FontWeight.bold,
            ),
          ),
        pw.Text(
          'State: ${shop.stateCode}-${shop.stateName}',
          style: pw.TextStyle(fontSize: baseSize),
        ),
      ],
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

    return pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Container(
          padding: const pw.EdgeInsets.only(bottom: 10),
          decoration: pw.BoxDecoration(
            border: pw.Border(bottom: pw.BorderSide(color: accent, width: 1.8)),
          ),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              if (template.logoPosition == 'left' && logoImg != null) ...[
                pw.Image(logoImg, width: 54, height: 54),
                pw.SizedBox(width: 12),
              ],
              pw.Expanded(child: shopBlock),
              if (template.logoPosition == 'right' && logoImg != null) ...[
                pw.SizedBox(width: 12),
                pw.Image(logoImg, width: 54, height: 54),
              ],
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    headerTitle,
                    style: pw.TextStyle(
                      fontSize: baseSize + 5,
                      fontWeight: pw.FontWeight.bold,
                      color: accent,
                    ),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Text(
                    'Invoice No: ${invoice.invoiceNumber}',
                    style: pw.TextStyle(
                      fontSize: baseSize,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.Text(
                    'Date: ${invoice.invoiceDate}',
                    style: pw.TextStyle(fontSize: baseSize),
                  ),
                  pw.Text(
                    'Place of Supply: ${invoice.placeOfSupply}',
                    style: pw.TextStyle(fontSize: baseSize),
                  ),
                ],
              ),
            ],
          ),
        ),
        pw.SizedBox(height: 10),
        pw.Container(
          padding: const pw.EdgeInsets.all(8),
          decoration: pw.BoxDecoration(
            border: pw.Border.all(color: PdfColors.grey400, width: 0.6),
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
        pw.SizedBox(height: 10),
        pw.TableHelper.fromTextArray(
          headers: headers,
          data: rows,
          headerStyle: pw.TextStyle(
            color: PdfColors.white,
            fontWeight: pw.FontWeight.bold,
            fontSize: baseSize - 0.5,
          ),
          headerDecoration: pw.BoxDecoration(color: accent),
          cellStyle: pw.TextStyle(fontSize: baseSize - 0.5),
          cellPadding: const pw.EdgeInsets.symmetric(
            horizontal: 4,
            vertical: 5,
          ),
          border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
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
