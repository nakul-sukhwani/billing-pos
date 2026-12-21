/// WhatsApp (`wa.me`) and native file share helpers using `share_plus` 13.x.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shopbill_backend/shopbill_backend.dart';
import 'package:url_launcher/url_launcher.dart';

class ShareService {
  const ShareService._();

  static Uri buildWhatsAppUri({required Shop shop, required Invoice invoice}) {
    final digits = invoice.customerPhone.replaceAll(RegExp(r'[^0-9]'), '');
    final phone = digits.length == 10 ? '91$digits' : digits;
    final msg =
        'Namaste ${invoice.customerName},\n'
        'Bill from ${shop.name}\n'
        'Invoice No: ${invoice.invoiceNumber}\n'
        'Date: ${invoice.invoiceDate}\n'
        'Total: ${formatRupees(invoice.grandTotalPaise)}\n'
        'Paid: ${formatRupees(invoice.paidPaise)} | Due: ${formatRupees(invoice.duePaise)}\n'
        'Thank you!';
    final encoded = Uri.encodeComponent(msg);
    return Uri.parse(
      phone.isNotEmpty
          ? 'https://wa.me/$phone?text=$encoded'
          : 'https://wa.me/?text=$encoded',
    );
  }

  static Future<void> openWhatsAppBill({
    required Shop shop,
    required Invoice invoice,
  }) async {
    await launchUrl(
      buildWhatsAppUri(shop: shop, invoice: invoice),
      mode: LaunchMode.externalApplication,
    );
  }

  static Future<String> shareCsvFile({
    required String csvContent,
    required String fileName,
  }) async {
    final dir = await getApplicationDocumentsDirectory();
    final exportsDir = Directory(p.join(dir.path, 'ShopBill', 'exports'));
    await exportsDir.create(recursive: true);
    final file = File(p.join(exportsDir.path, fileName));
    await file.writeAsString(csvContent, flush: true);
    await SharePlus.instance.share(
      ShareParams(
        text: 'ShopBill Export: $fileName',
        files: [XFile(file.path)],
      ),
    );
    return file.path;
  }
}
