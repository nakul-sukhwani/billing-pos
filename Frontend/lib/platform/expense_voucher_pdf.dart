/// Printable A5 expense voucher PDF generated cleanly offline via `pdf` + `printing`.
library;

import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

class ExpenseVoucherPdf {
  const ExpenseVoucherPdf._();

  static Future<Uint8List> buildVoucherPdf({
    required Shop shop,
    required Expense expense,
  }) async {
    final doc = pw.Document();
    final amt = formatRupees(expense.amountPaise, includeSymbol: false);

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a5.landscape,
        margin: const pw.EdgeInsets.all(24),
        build: (_) => pw.Container(
          padding: const pw.EdgeInsets.all(16),
          decoration: pw.BoxDecoration(
            border: pw.Border.all(color: PdfColors.grey700, width: 1.2),
            borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
          ),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        shop.name.toUpperCase(),
                        style: pw.TextStyle(
                          fontSize: 15,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      if (shop.address.isNotEmpty)
                        pw.Text(
                          shop.address,
                          style: const pw.TextStyle(fontSize: 9),
                        ),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Text(
                        'PAYMENT VOUCHER',
                        style: pw.TextStyle(
                          fontSize: 13,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.Text(
                        'Date: ${expense.expenseDate}',
                        style: const pw.TextStyle(fontSize: 9),
                      ),
                    ],
                  ),
                ],
              ),
              pw.Divider(height: 18),
              _row('Expense Type:', expense.category),
              _row('Paid To:', expense.paidTo.isEmpty ? '-' : expense.paidTo),
              _row('Payment Mode:', expense.paymentMethod.name.toUpperCase()),
              if (expense.paymentRefNo.isNotEmpty)
                _row('Reference No:', expense.paymentRefNo),
              if (expense.paidBy.isNotEmpty) _row('Paid By:', expense.paidBy),
              _row(
                'Remarks:',
                expense.description.isEmpty ? '-' : expense.description,
              ),
              pw.SizedBox(height: 12),
              pw.Container(
                padding: const pw.EdgeInsets.all(10),
                color: PdfColors.grey200,
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text(
                      'AMOUNT PAID (INR)',
                      style: pw.TextStyle(
                        fontWeight: pw.FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                    pw.Text(
                      'Rs $amt',
                      style: pw.TextStyle(
                        fontWeight: pw.FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
              pw.SizedBox(height: 6),
              pw.Text(
                amountInWords(expense.amountPaise),
                style: const pw.TextStyle(fontSize: 9),
              ),
              pw.Spacer(),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(
                    'Prepared By: ____________',
                    style: const pw.TextStyle(fontSize: 9),
                  ),
                  pw.Text(
                    'Receiver Signature: ____________',
                    style: const pw.TextStyle(fontSize: 9),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    return doc.save();
  }

  static pw.Widget _row(String label, String value) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 3),
    child: pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.SizedBox(
          width: 110,
          child: pw.Text(
            label,
            style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10),
          ),
        ),
        pw.Expanded(
          child: pw.Text(value, style: const pw.TextStyle(fontSize: 10)),
        ),
      ],
    ),
  );

  static Future<void> printVoucher({
    required Shop shop,
    required Expense expense,
  }) async {
    await Printing.layoutPdf(
      name: 'voucher-${expense.expenseDate}.pdf',
      onLayout: (_) => buildVoucherPdf(shop: shop, expense: expense),
    );
  }
}
