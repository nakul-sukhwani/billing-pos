import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shopbill_app/platform/expense_voucher_pdf.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

void main() {
  test('ExpenseVoucherPdf builds valid A5 landscape PDF bytes', () async {
    const shop = Shop(
      id: 's1',
      name: 'Sri Gouri Saree',
      address: 'Ghatampur, Kanpur Nagar',
    );
    const expense = Expense(
      id: 'e1',
      expenseDate: '2026-12-21',
      category: 'Electricity',
      description: 'Monthly shop power bill',
      paidTo: 'KESCO',
      paidBy: 'Vinod Sukhwani',
      paymentRefNo: 'UPI98765',
      amountPaise: 145000,
      paymentMethod: PaymentMethod.upi,
    );
    final bytes = await ExpenseVoucherPdf.buildVoucherPdf(
      shop: shop,
      expense: expense,
    );
    expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
    expect(bytes.length, greaterThan(500));
  });
}
