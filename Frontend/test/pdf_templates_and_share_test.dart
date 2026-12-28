import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shopbill_app/platform/invoice_pdf_renderer.dart';
import 'package:shopbill_app/platform/share_service.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

void main() {
  test(
    'Gate 8: all 14 JSON invoice templates render valid PDF bytes',
    () async {
      final raw = await File('../database/seeds/default_templates.json')
          .readAsString();
      final seeds = (jsonDecode(raw) as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(seeds.length, 14);

      const shop = Shop(
        id: 's1',
        name: 'Verma General Store',
        address: 'Ghatampur, Kanpur Nagar',
        phone: '9876543210',
        gstin: '09ABCDE1234F1Z5',
        upiId: 'verma@upi',
        bankDetails: 'SBI A/c 1234567890',
      );
      const invoice = Invoice(
        id: 'inv1',
        shopId: 's1',
        invoiceNumber: 'PC-2627-00001',
        invoiceSeq: 1,
        financialYear: '2627',
        docMode: DocMode.taxInvoice,
        supplyType: SupplyType.intra,
        placeOfSupply: '09-Uttar Pradesh',
        invoiceDate: '2026-12-20',
        customerName: 'Test Buyer',
        customerPhone: '9876500001',
        subtotalPaise: 100000,
        itemDiscountPaise: 0,
        billDiscountType: DiscountType.amount,
        billDiscountValue: 0,
        billDiscountPaise: 0,
        taxableTotalPaise: 95238,
        cgstPaise: 2381,
        sgstPaise: 2381,
        igstPaise: 0,
        roundOffPaise: 0,
        grandTotalPaise: 100000,
        paidPaise: 100000,
        duePaise: 0,
        paymentStatus: 'paid',
        status: InvoiceStatus.active,
        termsSnapshot: 'Goods once sold will not be returned.',
        items: [
          InvoiceItem(
            id: 'i1',
            productName: 'Cotton Printed Saree',
            hsnCode: '5208',
            unit: 'PCS',
            qtyMilli: 1000,
            mrpPaise: 120000,
            costPricePaise: 65000,
            unitPricePaise: 100000,
            discountPaise: 0,
            taxablePaise: 95238,
            gstRateBps: 500,
            cgstPaise: 2381,
            sgstPaise: 2381,
            igstPaise: 0,
            lineTotalPaise: 100000,
          ),
        ],
      );

      for (var i = 0; i < seeds.length; i++) {
        final seed = seeds[i];
        final tpl = InvoiceTemplate(
          id: 't$i',
          shopId: 's1',
          name: seed['name'] as String,
          paperSize: seed['paper_size'] as String,
          docType: seed['doc_type'] as String,
          version: 1,
          isDefault: seed['is_default'] as bool,
          config: (seed['config'] as Map<String, dynamic>),
        );
        final bytes = await InvoicePdfRenderer.buildInvoicePdf(
          shop: shop,
          invoice: invoice,
          template: tpl,
          mediaRootDir: '/tmp/nonexistent-shopbill-media',
        );
        expect(bytes.length, greaterThan(500), reason: tpl.name);
        expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-', reason: tpl.name);
      }
    },
  );

  test('Gate 9: WhatsApp wa.me URI normalizes 10-digit Indian phone & encodes text', () {
    const shop = Shop(id: 's1', name: 'Verma Store');
    const invoice = Invoice(
      id: 'inv1',
      shopId: 's1',
      invoiceNumber: 'PC-2627-00009',
      invoiceSeq: 9,
      financialYear: '2627',
      docMode: DocMode.billOfSupply,
      supplyType: SupplyType.intra,
      placeOfSupply: '09-Uttar Pradesh',
      invoiceDate: '2026-12-20',
      customerName: 'Asha Devi',
      customerPhone: '98765-43210',
      subtotalPaise: 50000,
      itemDiscountPaise: 0,
      billDiscountType: DiscountType.amount,
      billDiscountValue: 0,
      billDiscountPaise: 0,
      taxableTotalPaise: 50000,
      cgstPaise: 0,
      sgstPaise: 0,
      igstPaise: 0,
      roundOffPaise: 0,
      grandTotalPaise: 50000,
      paidPaise: 20000,
      duePaise: 30000,
      paymentStatus: 'partial',
      status: InvoiceStatus.active,
    );

    final uri = ShareService.buildWhatsAppUri(shop: shop, invoice: invoice);
    expect(uri.scheme, 'https');
    expect(uri.host, 'wa.me');
    expect(uri.path, '/919876543210');
    expect(uri.queryParameters['text'], contains('PC-2627-00009'));
    expect(uri.queryParameters['text'], contains('Due: ₹300.00'));
  });
}
