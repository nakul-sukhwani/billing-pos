/// Pure Dart Excel (`.xlsx`) and CSV bulk product import parser & validator.
///
/// Zero new dependencies: reuses `package:archive` (for `.xlsx` zip entries)
/// and `package:csv` (for `.csv`). Handles HiTech Bill Software "Item Import"
/// exports directly as well as standard ShopBill column names.
/// Money is ALWAYS parsed to integer paise via [parseRupeesToPaise].
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:csv/csv.dart';

import 'money.dart';
import 'stock_rules.dart';

const int _maxXmlEntryBytes = 50 * 1024 * 1024;
const Set<int> _allowedGstBps = {0, 500, 1200, 1800, 2800};

enum ProductImportStatus { create, update, skip, error }

class ProductImportRow {
  const ProductImportRow({
    required this.rowNumber,
    required this.itemType,
    required this.group,
    required this.brand,
    required this.sku,
    required this.name,
    required this.printName,
    required this.unit,
    required this.hsnCode,
    required this.gstRateBps,
    required this.costPricePaise,
    required this.sellingPricePaise,
    required this.mrpPaise,
    required this.openingQtyMilli,
    required this.lowStockThreshold,
    required this.taxInclusive,
    required this.barcode,
    this.error,
  });

  final int rowNumber;
  final String itemType;
  final String group;
  final String brand;
  final String sku;
  final String name;
  final String printName;
  final String unit;
  final String hsnCode;
  final int gstRateBps;
  final int costPricePaise;
  final int sellingPricePaise;
  final int mrpPaise;
  final int openingQtyMilli;
  final int lowStockThreshold;
  final bool taxInclusive;
  final String barcode;
  final String? error;

  bool get isValid => error == null;
}

class ProductImportSheet {
  const ProductImportSheet({
    required this.fileName,
    required this.sheetName,
    required this.rows,
  });

  final String fileName;
  final String sheetName;
  final List<ProductImportRow> rows;
}

class ProductImportPreviewItem {
  const ProductImportPreviewItem({
    required this.row,
    required this.status,
    this.existingProductId,
    this.reason,
  });

  final ProductImportRow row;
  final ProductImportStatus status;
  final String? existingProductId;
  final String? reason;
}

class ProductImportSummary {
  ProductImportSummary({
    required this.fileName,
    required this.sheetName,
    required this.items,
  });

  final String fileName;
  final String sheetName;
  final List<ProductImportPreviewItem> items;

  int get totalRows => items.length;
  late final int newCount = items
      .where((i) => i.status == ProductImportStatus.create)
      .length;
  late final int updateCount = items
      .where((i) => i.status == ProductImportStatus.update)
      .length;
  late final int skipCount = items
      .where((i) => i.status == ProductImportStatus.skip)
      .length;
  late final int errorCount = items
      .where((i) => i.status == ProductImportStatus.error)
      .length;
}

class ProductImportResult {
  const ProductImportResult({
    required this.createdCount,
    required this.updatedCount,
    required this.skippedCount,
    required this.errorCount,
  });

  final int createdCount;
  final int updatedCount;
  final int skippedCount;
  final int errorCount;
}

/// Parses an `.xlsx` or `.csv` file into validated [ProductImportRow] records.
ProductImportSheet parseProductImportFile({
  required Uint8List bytes,
  required String fileName,
}) {
  final lower = fileName.trim().toLowerCase();
  final looksZip =
      bytes.length >= 4 &&
      bytes[0] == 0x50 &&
      bytes[1] == 0x4B &&
      bytes[2] == 0x03 &&
      bytes[3] == 0x04;
  if (lower.endsWith('.xlsx') || looksZip) {
    return _parseXlsx(bytes, fileName: fileName);
  }
  if (lower.endsWith('.csv')) {
    return _parseCsv(bytes, fileName: fileName);
  }
  throw FormatException(
    'Unsupported file "$fileName". Please choose an .xlsx or .csv file.',
  );
}

ProductImportSheet _parseCsv(Uint8List bytes, {required String fileName}) {
  var text = utf8.decode(bytes, allowMalformed: true);
  if (text.startsWith('\uFEFF')) text = text.substring(1);
  final rawRows = const CsvDecoder().convert(text);
  if (rawRows.isEmpty) {
    throw const FormatException('The CSV file is empty.');
  }
  final parsedRows = <({int rowNumber, List<String> cells})>[
    for (var i = 0; i < rawRows.length; i++)
      (rowNumber: i + 1, cells: rawRows[i].map((c) => '$c').toList()),
  ];
  return _buildSheet(fileName: fileName, sheetName: 'CSV', rawRows: parsedRows);
}

ProductImportSheet _parseXlsx(Uint8List bytes, {required String fileName}) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes, verify: false);
  } catch (e) {
    throw FormatException('Could not read Excel (.xlsx) archive: $e');
  }

  ArchiveFile? findEntry(String path) {
    final target = path.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
    for (final f in archive.files) {
      if (f.name.replaceAll('\\', '/') == target) return f;
    }
    return null;
  }

  String readXml(ArchiveFile f) {
    if (f.size > _maxXmlEntryBytes) {
      throw const FormatException('Excel worksheet is too large to import.');
    }
    final content = f.readBytes();
    if (content == null) {
      throw FormatException('Could not decompress "${f.name}".');
    }
    if (content.length > _maxXmlEntryBytes) {
      throw const FormatException('Excel worksheet is too large to import.');
    }
    return utf8.decode(content, allowMalformed: true);
  }

  // Locate first worksheet name and path via workbook.xml + rels.
  var sheetName = 'Sheet1';
  var sheetPath = 'xl/worksheets/sheet1.xml';
  final wbFile = findEntry('xl/workbook.xml');
  if (wbFile != null) {
    final wbXml = readXml(wbFile);
    final sheetTag = RegExp(r'<sheet\b([^>]+)/?>').firstMatch(wbXml);
    if (sheetTag != null) {
      final attrs = sheetTag.group(1)!;
      final nameAttr = _xmlAttr(attrs, 'name');
      final rIdAttr = _xmlAttr(attrs, 'r:id');
      if (nameAttr != null && nameAttr.isNotEmpty) {
        sheetName = _unescapeXml(nameAttr);
      }
      if (rIdAttr != null && rIdAttr.isNotEmpty) {
        final relsFile = findEntry('xl/_rels/workbook.xml.rels');
        if (relsFile != null) {
          final relsXml = readXml(relsFile);
          for (final m in RegExp(
            r'<Relationship\b([^>]+)/?>',
          ).allMatches(relsXml)) {
            final ra = m.group(1)!;
            if (_xmlAttr(ra, 'Id') == rIdAttr) {
              final target = _xmlAttr(ra, 'Target');
              if (target != null && target.isNotEmpty) {
                sheetPath = target.startsWith('/')
                    ? target.substring(1)
                    : (target.startsWith('xl/') ? target : 'xl/$target');
              }
              break;
            }
          }
        }
      }
    }
  }

  final sheetFile =
      findEntry(sheetPath) ?? findEntry('xl/worksheets/sheet1.xml');
  if (sheetFile == null) {
    throw const FormatException('No worksheet found inside this .xlsx file.');
  }

  final sharedStrings = <String>[];
  final sstFile = findEntry('xl/sharedStrings.xml');
  if (sstFile != null) {
    final sstXml = readXml(sstFile);
    _parseSharedStrings(sstXml, sharedStrings);
  }

  final sheetXml = readXml(sheetFile);
  final rawRows = _parseSheetRows(sheetXml, sharedStrings);
  if (rawRows.isEmpty) {
    throw const FormatException('The Excel worksheet is empty.');
  }
  return _buildSheet(
    fileName: fileName,
    sheetName: sheetName,
    rawRows: rawRows,
  );
}

void _parseSharedStrings(String xml, List<String> out) {
  var pos = 0;
  while (true) {
    final start = xml.indexOf('<si', pos);
    if (start == -1) break;
    final tagEnd = xml.indexOf('>', start + 3);
    if (tagEnd == -1) break;
    if (xml[tagEnd - 1] == '/') {
      out.add('');
      pos = tagEnd + 1;
      continue;
    }
    final end = xml.indexOf('</si>', tagEnd + 1);
    if (end == -1) break;
    out.add(_extractTextRuns(xml, tagEnd + 1, end));
    pos = end + 5;
  }
}

String _extractTextRuns(String xml, int from, int to) {
  final sb = StringBuffer();
  var pos = from;
  while (pos < to) {
    final tStart = xml.indexOf('<t', pos);
    if (tStart == -1 || tStart >= to) break;
    // Ensure tag name is strictly <t> or <t ...>, not <tab> etc.
    final nextCh = xml[tStart + 2];
    if (nextCh != '>' && nextCh != ' ' && nextCh != '\t' && nextCh != '/') {
      pos = tStart + 2;
      continue;
    }
    // Skip phonetic reading blocks (<rPh ...>...</rPh>) if present.
    final phClose = xml.lastIndexOf('</rPh>', tStart);
    final phOpen = xml.lastIndexOf('<rPh', tStart);
    if (phOpen >= from && phOpen > phClose) {
      final skipTo = xml.indexOf('</rPh>', phOpen);
      if (skipTo != -1 && skipTo < to) {
        pos = skipTo + 6;
        continue;
      }
    }
    final tEnd = xml.indexOf('>', tStart + 2);
    if (tEnd == -1 || tEnd >= to) break;
    if (xml[tEnd - 1] == '/') {
      pos = tEnd + 1;
      continue;
    }
    final close = xml.indexOf('</t>', tEnd + 1);
    if (close == -1 || close > to) break;
    sb.write(_unescapeXml(xml.substring(tEnd + 1, close)));
    pos = close + 4;
  }
  return sb.toString();
}

List<({int rowNumber, List<String> cells})> _parseSheetRows(
  String xml,
  List<String> sharedStrings,
) {
  final rows = <({int rowNumber, List<String> cells})>[];
  var pos = 0;
  var fallbackRowNum = 0;
  while (true) {
    final rStart = xml.indexOf('<row', pos);
    if (rStart == -1) break;
    final nextCh = xml[rStart + 4];
    if (nextCh != '>' && nextCh != ' ' && nextCh != '\t' && nextCh != '/') {
      pos = rStart + 4;
      continue;
    }
    final rTagEnd = xml.indexOf('>', rStart + 4);
    if (rTagEnd == -1) break;
    final rAttrs = xml.substring(rStart + 4, rTagEnd);
    final rNumAttr = _xmlAttr(rAttrs, 'r');
    fallbackRowNum = rNumAttr != null
        ? (int.tryParse(rNumAttr) ?? (fallbackRowNum + 1))
        : (fallbackRowNum + 1);
    if (xml[rTagEnd - 1] == '/') {
      pos = rTagEnd + 1;
      continue;
    }
    final rEnd = xml.indexOf('</row>', rTagEnd + 1);
    if (rEnd == -1) break;

    final cells = <String>[];
    var cPos = rTagEnd + 1;
    while (cPos < rEnd) {
      final cStart = xml.indexOf('<c', cPos);
      if (cStart == -1 || cStart >= rEnd) break;
      final cNext = xml[cStart + 2];
      if (cNext != '>' && cNext != ' ' && cNext != '\t' && cNext != '/') {
        cPos = cStart + 2;
        continue;
      }
      final cTagEnd = xml.indexOf('>', cStart + 2);
      if (cTagEnd == -1 || cTagEnd >= rEnd) break;
      final cAttrs = xml.substring(cStart + 2, cTagEnd);
      final ref = _xmlAttr(cAttrs, 'r');
      final idx = ref != null ? _colRefToIndex(ref) : cells.length;
      if (xml[cTagEnd - 1] == '/') {
        cPos = cTagEnd + 1;
        continue;
      }
      final cEnd = xml.indexOf('</c>', cTagEnd + 1);
      if (cEnd == -1 || cEnd > rEnd) break;

      final type = _xmlAttr(cAttrs, 't') ?? '';
      String value = '';
      if (type == 'inlineStr') {
        value = _extractTextRuns(xml, cTagEnd + 1, cEnd);
      } else {
        final vStart = xml.indexOf('<v', cTagEnd + 1);
        if (vStart != -1 && vStart < cEnd) {
          final vTagEnd = xml.indexOf('>', vStart + 2);
          if (vTagEnd != -1 && vTagEnd < cEnd && xml[vTagEnd - 1] != '/') {
            final vClose = xml.indexOf('</v>', vTagEnd + 1);
            if (vClose != -1 && vClose <= cEnd) {
              final rawV = _unescapeXml(xml.substring(vTagEnd + 1, vClose));
              if (type == 's') {
                final ssIdx = int.tryParse(rawV.trim());
                value =
                    (ssIdx != null &&
                        ssIdx >= 0 &&
                        ssIdx < sharedStrings.length)
                    ? sharedStrings[ssIdx]
                    : '';
              } else if (type == 'b') {
                value = rawV.trim() == '1' ? 'true' : 'false';
              } else {
                value = rawV;
              }
            }
          }
        }
      }
      while (cells.length <= idx) {
        cells.add('');
      }
      cells[idx] = value;
      cPos = cEnd + 4;
    }

    if (cells.any((c) => c.trim().isNotEmpty)) {
      rows.add((rowNumber: fallbackRowNum, cells: cells));
    }
    pos = rEnd + 6;
  }
  return rows;
}

int _colRefToIndex(String ref) {
  var col = 0;
  for (var i = 0; i < ref.length; i++) {
    final code = ref.codeUnitAt(i);
    if (code >= 65 && code <= 90) {
      col = col * 26 + (code - 64);
    } else if (code >= 97 && code <= 122) {
      col = col * 26 + (code - 96);
    } else {
      break;
    }
  }
  return col > 0 ? col - 1 : 0;
}

String? _xmlAttr(String attrs, String name) {
  final m = RegExp('(?:^|\\s)$name="([^"]*)"').firstMatch(attrs);
  return m?.group(1);
}

String _unescapeXml(String input) {
  if (!input.contains('&')) return input;
  return input
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAllMapped(RegExp(r'&#x([0-9A-Fa-f]+);'), (m) {
        final cp = int.tryParse(m.group(1)!, radix: 16);
        return cp == null ? m.group(0)! : String.fromCharCode(cp);
      })
      .replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
        final cp = int.tryParse(m.group(1)!);
        return cp == null ? m.group(0)! : String.fromCharCode(cp);
      })
      .replaceAll('&amp;', '&');
}

String _normalizeHeader(String raw) {
  var s = raw.toLowerCase();
  // Remove parenthetical hints like "(Max. 50 Chars)", "(Numeric)", "(Y/N)".
  s = s.replaceAll(RegExp(r'\([^)]*\)'), ' ');
  s = s.replaceAll('*', ' ');
  s = s.replaceAll('.', '');
  s = s.replaceAll(RegExp(r'[\r\n_]+'), ' ');
  s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return s;
}

String _collapseSpaces(String raw) =>
    raw.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Maps normalized column names to canonical field keys.
String? _mapHeaderKey(String normalized) {
  switch (normalized) {
    case 'type':
    case 'item type':
      return 'type';
    case 'group':
    case 'product group':
    case 'category':
      return 'group';
    case 'brand':
    case 'brand name':
      return 'brand';
    case 'item code':
    case 'sku':
    case 'product code':
      return 'sku';
    case 'product name':
    case 'item name':
    case 'name':
      return 'name';
    case 'print name':
    case 'display name':
      return 'print_name';
    case 'unit':
    case 'uom':
      return 'unit';
    case 'opening stock':
    case 'opening qty':
    case 'stock':
      return 'opening_qty';
    case 'purchase price':
    case 'cost price':
    case 'cost':
      return 'cost_price';
    case 'sale price':
    case 'selling price':
    case 'rate':
      return 'selling_price';
    case 'mrp':
      return 'mrp';
    case 'hsn/sac':
    case 'hsn code':
    case 'hsn':
    case 'sac':
      return 'hsn';
    case 'gst rate':
    case 'gst percent':
    case 'gst %':
    case 'gst':
    case 'tax rate':
      return 'gst';
    case 'reorder level':
    case 'low stock threshold':
    case 'min stock':
      return 'low_stock';
    case 'tax inclusive':
      return 'tax_inclusive';
    case 'serial no / barcode':
    case 'serial no':
    case 'barcode':
      return 'barcode';
    default:
      return null;
  }
}

/// Strips trailing zeros past 2 decimals (e.g. `"525.000"` -> `"525.00"`)
/// before calling integer-only [parseRupeesToPaise].
int _parseExcelPaise(String raw) {
  var cleaned = raw.trim().replaceAll('₹', '').replaceAll(',', '').trim();
  if (cleaned.isEmpty) return 0;
  final dot = cleaned.indexOf('.');
  if (dot != -1 && cleaned.length - dot - 1 > 2) {
    final whole = cleaned.substring(0, dot);
    final frac = cleaned.substring(dot + 1).replaceFirst(RegExp(r'0+$'), '');
    cleaned = frac.isEmpty ? whole : '$whole.$frac';
  }
  return parseRupeesToPaise(cleaned);
}

int _parseGstBps(String raw) {
  final cleaned = raw.trim().replaceAll('%', '').trim();
  if (cleaned.isEmpty) return 0;
  final bps = parsePercentToBps(cleaned);
  if (!_allowedGstBps.contains(bps)) {
    final pct = bps % 100 == 0
        ? '${bps ~/ 100}'
        : (bps / 100).toStringAsFixed(2);
    throw FormatException(
      'Invalid GST rate $pct% (allowed: 0, 5, 12, 18, 28).',
    );
  }
  return bps;
}

bool _parseBool(String raw, {bool fallback = true}) {
  final v = raw.trim().toLowerCase();
  if (v.isEmpty) return fallback;
  if (v == 'true' || v == 'yes' || v == 'y' || v == '1') return true;
  if (v == 'false' || v == 'no' || v == 'n' || v == '0') return false;
  return fallback;
}

ProductImportSheet _buildSheet({
  required String fileName,
  required String sheetName,
  required List<({int rowNumber, List<String> cells})> rawRows,
}) {
  final header = rawRows.first;
  final colMap = <String, int>{};
  for (var i = 0; i < header.cells.length; i++) {
    final key = _mapHeaderKey(_normalizeHeader(header.cells[i]));
    if (key != null && !colMap.containsKey(key)) {
      colMap[key] = i;
    }
  }
  if (!colMap.containsKey('name')) {
    throw const FormatException(
      'Missing required "Product Name" (or "name") column in the header row.',
    );
  }
  if (!colMap.containsKey('selling_price')) {
    throw const FormatException(
      'Missing required "Sale Price" (or "selling_price") column in the header row.',
    );
  }

  String cellAt(List<String> cells, String key) {
    final idx = colMap[key];
    if (idx == null || idx >= cells.length) return '';
    return cells[idx].trim();
  }

  final seenBarcodes = <String>{};
  final seenNames = <String>{};
  final out = <ProductImportRow>[];

  for (var r = 1; r < rawRows.length; r++) {
    final rec = rawRows[r];
    final cells = rec.cells;
    final rowNum = rec.rowNumber;

    final itemType = _collapseSpaces(cellAt(cells, 'type'));
    final rawGroup = _collapseSpaces(cellAt(cells, 'group'));
    final group = rawGroup.isEmpty ? 'General' : rawGroup;
    final brand = _collapseSpaces(cellAt(cells, 'brand'));
    final sku = _collapseSpaces(cellAt(cells, 'sku'));
    final name = _collapseSpaces(cellAt(cells, 'name'));
    final rawPrintName = _collapseSpaces(cellAt(cells, 'print_name'));
    final printName = rawPrintName.isEmpty ? name : rawPrintName;
    final rawUnit = _collapseSpaces(cellAt(cells, 'unit')).toUpperCase();
    final unit = (rawUnit.isEmpty || rawUnit == '0') ? 'PCS' : rawUnit;
    final hsnCode = cellAt(cells, 'hsn').replaceAll(' ', '').toUpperCase();
    final barcode = cellAt(cells, 'barcode');
    final taxInclusive = _parseBool(cellAt(cells, 'tax_inclusive'));

    var gstBps = 0;
    var costPaise = 0;
    var sellPaise = 0;
    var mrpPaise = 0;
    var openingMilli = 0;
    var lowStock = 5;
    String? error;

    if (name.isEmpty) {
      error = 'Product Name is blank.';
    } else {
      try {
        gstBps = _parseGstBps(cellAt(cells, 'gst'));
        costPaise = _parseExcelPaise(cellAt(cells, 'cost_price'));
        sellPaise = _parseExcelPaise(cellAt(cells, 'selling_price'));
        mrpPaise = _parseExcelPaise(cellAt(cells, 'mrp'));
        if (costPaise < 0 || sellPaise < 0 || mrpPaise < 0) {
          error = 'Prices cannot be negative.';
        }
        final stockRaw = cellAt(cells, 'opening_qty');
        if (error == null && stockRaw.isNotEmpty) {
          openingMilli = parseQtyToMilli(stockRaw);
          if (openingMilli < 0) error = 'Opening stock cannot be negative.';
        }
        final lowRaw = cellAt(cells, 'low_stock');
        if (error == null && lowRaw.isNotEmpty) {
          final parsedLow = int.tryParse(lowRaw.split('.').first);
          if (parsedLow == null || parsedLow < 0) {
            error = 'Invalid reorder level "$lowRaw".';
          } else {
            lowStock = parsedLow;
          }
        }
      } on FormatException catch (e) {
        error = e.message;
      }
    }

    if (error == null) {
      if (barcode.isNotEmpty && !seenBarcodes.add(barcode)) {
        error = 'Duplicate barcode "$barcode" inside this file.';
      } else if (!seenNames.add(name.toLowerCase())) {
        error = 'Duplicate product name "$name" inside this file.';
      }
    }

    out.add(
      ProductImportRow(
        rowNumber: rowNum,
        itemType: itemType.isEmpty ? 'Product' : itemType,
        group: group,
        brand: brand,
        sku: sku,
        name: name,
        printName: printName,
        unit: unit,
        hsnCode: hsnCode,
        gstRateBps: gstBps,
        costPricePaise: costPaise,
        sellingPricePaise: sellPaise,
        mrpPaise: mrpPaise,
        openingQtyMilli: openingMilli,
        lowStockThreshold: lowStock,
        taxInclusive: taxInclusive,
        barcode: barcode,
        error: error,
      ),
    );
  }

  return ProductImportSheet(
    fileName: fileName,
    sheetName: sheetName,
    rows: out,
  );
}
