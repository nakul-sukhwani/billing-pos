import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:shopbill_backend/shopbill_backend.dart';
import 'package:test/test.dart';

Uint8List _buildMinimalXlsx(List<List<String>> rows) {
  final archive = Archive();
  void add(String name, String xml) {
    final bytes = utf8.encode(xml);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }

  add(
    '[Content_Types].xml',
    '<?xml version="1.0" encoding="UTF-8"?>'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '</Types>',
  );
  add(
    'xl/workbook.xml',
    '<?xml version="1.0" encoding="UTF-8"?>'
        '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
        '<sheets><sheet name="Item Import" sheetId="1" r:id="rId1"/></sheets>'
        '</workbook>',
  );
  add(
    'xl/_rels/workbook.xml.rels',
    '<?xml version="1.0" encoding="UTF-8"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Target="worksheets/sheet1.xml"/>'
        '</Relationships>',
  );

  final sst = <String>[];
  final sstIdx = <String, int>{};
  int intern(String s) => sstIdx.putIfAbsent(s, () {
    sst.add(s);
    return sst.length - 1;
  });

  String colName(int idx) {
    var n = idx + 1;
    var s = '';
    while (n > 0) {
      final rem = (n - 1) % 26;
      s = String.fromCharCode(65 + rem) + s;
      n = (n - 1) ~/ 26;
    }
    return s;
  }

  final sheetBuf = StringBuffer(
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
    '<sheetData>',
  );
  for (var r = 0; r < rows.length; r++) {
    sheetBuf.write('<row r="${r + 1}">');
    for (var c = 0; c < rows[r].length; c++) {
      final v = rows[r][c];
      if (v.isEmpty) continue;
      final idx = intern(v);
      sheetBuf.write('<c r="${colName(c)}${r + 1}" t="s"><v>$idx</v></c>');
    }
    sheetBuf.write('</row>');
  }
  sheetBuf.write('</sheetData></worksheet>');

  String esc(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');
  final sstBuf = StringBuffer(
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">',
  );
  for (final s in sst) {
    sstBuf.write('<si><t>${esc(s)}</t></si>');
  }
  sstBuf.write('</sst>');

  add('xl/sharedStrings.xml', sstBuf.toString());
  add('xl/worksheets/sheet1.xml', sheetBuf.toString());
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  test(
    'parses HiTech XLSX headers, validates rows, avoids double stock, and preserves brand/print_name',
    () async {
      final xlsxBytes = _buildMinimalXlsx([
        [
          'Type*\n(Product / Service)',
          'Group*\n(Max. 50 Chars)',
          'Brand*\n(Max. 50 Chars)',
          'Item Code\n(Max. 50 Chars)',
          'Product Name*\n(Max. 50 Chars)',
          'Print Name\n(Max. 50 Chars)',
          'Unit\n(Max. 10 Chars)',
          'Opening Stock\n(Numeric)',
          'Purchase Price*\n(Numeric)',
          'Sale Price*\n(Numeric)',
          'M.R.P.\n(Numeric)',
          'HSN/SAC\n(Numeric)',
          'GST Rate (%)*\n(Numeric)',
          'Serial No / Barcode\n(Max. 20 Chars)',
        ],
        [
          'Product',
          'KURTI  SET',
          'MATANGI SAREES',
          '',
          'Suit PC/387292/TTY/1',
          'Suit PC',
          'PCS',
          '10',
          '1200.00',
          '2200.00',
          '2500.00',
          '621142',
          '5',
          '',
        ],
        [
          'Product',
          'SAREES',
          'Matangi Collections',
          '',
          'BAD-GST-ITEM',
          'BAD-GST-ITEM',
          '0',
          '',
          '500',
          '900',
          '900',
          '5407',
          '10',
          '',
        ],
        [
          'Product',
          'SAREES',
          'Matangi Collections',
          '',
          'DUP-BC-1',
          'DUP-BC-1',
          'PCS',
          '2',
          '400',
          '800',
          '800',
          '5407',
          '5',
          'BC100',
        ],
        [
          'Product',
          'SAREES',
          'Matangi Collections',
          '',
          'DUP-BC-2',
          'DUP-BC-2',
          'PCS',
          '2',
          '400',
          '800',
          '800',
          '5407',
          '5',
          'BC100',
        ],
      ]);

      final sheet = parseProductImportFile(
        bytes: xlsxBytes,
        fileName: 'hitech_export.xlsx',
      );
      expect(sheet.sheetName, 'Item Import');
      expect(sheet.rows.length, 4);
      expect(sheet.rows[0].group, 'KURTI SET');
      expect(sheet.rows[0].brand, 'MATANGI SAREES');
      expect(sheet.rows[0].printName, 'Suit PC');
      expect(sheet.rows[0].costPricePaise, 120000);
      expect(sheet.rows[0].sellingPricePaise, 220000);
      expect(sheet.rows[0].mrpPaise, 250000);
      expect(sheet.rows[0].gstRateBps, 500);
      expect(sheet.rows[0].openingQtyMilli, 10000);
      expect(sheet.rows[1].unit, 'PCS');
      expect(sheet.rows[1].error, contains('Invalid GST rate 10%'));
      expect(sheet.rows[3].error, contains('Duplicate barcode'));

      final db = AppDatabase.inMemoryForTests();
      final store = ShopBillStore(db: db, deviceId: 'DEV-IMP', seriesCode: 'A');
      try {
        final admin = await store.registerInitialAdmin(
          shopName: 'Matangi Sarees',
          username: 'admin',
          fullName: 'Owner',
          password: 'Password1',
        );
        final cashier = await store.createUser(
          actor: admin,
          username: 'cash',
          fullName: 'Cashier',
          role: UserRole.cashier,
          password: 'Password2',
        );

        // RBAC: cashier cannot bulk import.
        await expectLater(
          store.importProductsBatch(actor: cashier, sheet: sheet),
          throwsA(isA<UnauthorizedException>()),
        );

        final res1 = await store.importProductsBatch(
          actor: admin,
          sheet: sheet,
        );
        expect(res1.createdCount, 2);
        expect(res1.updatedCount, 0);
        expect(res1.errorCount, 2);

        // Search by brand and printName.
        final byBrand = await store.listProducts(query: 'MATANGI SAREES');
        expect(byBrand.length, 1);
        expect(byBrand.first.printName, 'Suit PC');
        expect(byBrand.first.category, 'KURTI SET');
        expect(byBrand.first.stockMilli, 10000);

        // Re-import with updateExisting=true: updates details without double-counting stock!
        final res2 = await store.importProductsBatch(
          actor: admin,
          sheet: sheet,
          updateExisting: true,
        );
        expect(res2.createdCount, 0);
        expect(res2.updatedCount, 2);
        expect(res2.errorCount, 2);
        final afterReimport = await store.listProducts(query: 'Suit PC');
        expect(afterReimport.length, 1);
        expect(afterReimport.first.stockMilli, 10000);

        // Re-import with updateExisting=false: skips existing rows cleanly.
        final res3 = await store.importProductsBatch(
          actor: admin,
          sheet: sheet,
          updateExisting: false,
        );
        expect(res3.createdCount, 0);
        expect(res3.updatedCount, 0);
        expect(res3.skippedCount, 2);
        expect(res3.errorCount, 2);
      } finally {
        await db.close();
      }
    },
  );

  test('parses CSV with standard headers and rejects negative prices', () {
    final csvBytes = Uint8List.fromList(
      utf8.encode(
        'name,group,brand,print_name,hsn_code,gst_percent,cost_price,selling_price,mrp\n'
        'Silk Saree,SAREES,Matangi,Silk Print,5407,5,1000,1999,2499\n'
        'Bad Price,SAREES,Matangi,Bad,5407,5,-10,100,100\n',
      ),
    );
    final sheet = parseProductImportFile(
      bytes: csvBytes,
      fileName: 'catalog.csv',
    );
    expect(sheet.rows.length, 2);
    expect(sheet.rows[0].isValid, isTrue);
    expect(sheet.rows[0].sellingPricePaise, 199900);
    expect(sheet.rows[1].isValid, isFalse);
    expect(sheet.rows[1].error, contains('negative'));
  });

  test(
    'imports real HiTech Product_Master_Data.xlsx cleanly if present',
    () async {
      final file = File('/home/nakul/Downloads/Product_Master_Data.xlsx');
      if (!file.existsSync()) return;

      final bytes = await file.readAsBytes();
      final sheet = parseProductImportFile(
        bytes: bytes,
        fileName: 'Product_Master_Data.xlsx',
      );
      expect(sheet.sheetName, 'Item Import');
      expect(sheet.rows.length, 6111);

      final errors = sheet.rows.where((r) => !r.isValid).toList();
      expect(errors.length, 2);
      expect(errors.map((e) => e.rowNumber).toList(), [157, 164]);

      final db = AppDatabase.inMemoryForTests();
      final store = ShopBillStore(
        db: db,
        deviceId: 'DEV-REAL',
        seriesCode: 'A',
      );
      try {
        final admin = await store.registerInitialAdmin(
          shopName: 'Matangi Sarees',
          username: 'admin',
          fullName: 'Owner',
          password: 'Password1',
        );
        final sw = Stopwatch()..start();
        final res = await store.importProductsBatch(actor: admin, sheet: sheet);
        sw.stop();
        expect(res.createdCount, 6109);
        expect(res.updatedCount, 0);
        expect(res.errorCount, 2);

        // Re-import updates all 6,109 without creating duplicates.
        final res2 = await store.importProductsBatch(
          actor: admin,
          sheet: sheet,
        );
        expect(res2.createdCount, 0);
        expect(res2.updatedCount, 6109);
        expect(res2.errorCount, 2);

        // Sanity-check preserved fields.
        final suitRows = await store.listProducts(
          query: 'Suit PC/387292/TTY/1',
        );
        expect(suitRows.length, 1);
        expect(suitRows.first.printName, 'Suit PC');
        expect(suitRows.first.brand, 'Matangi Collections');
        expect(suitRows.first.category, 'SUITPC');
        expect(suitRows.first.gstRateBps, 500);
        expect(sw.elapsedMilliseconds, lessThan(15000));
      } finally {
        await db.close();
      }
    },
  );
}
