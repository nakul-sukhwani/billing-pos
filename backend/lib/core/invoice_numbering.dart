/// CGST Rule 46 sequential invoice/note numbering (max 16 chars).
library;

/// Returns Indian financial year code like `'2627'` for April 2026–March 2027.
String financialYearCode(DateTime date) {
  final startYear = date.month >= 4 ? date.year : date.year - 1;
  final endYear = startYear + 1;
  final a = (startYear % 100).toString().padLeft(2, '0');
  final b = (endYear % 100).toString().padLeft(2, '0');
  return '$a$b';
}

/// Sanitizes an invoice/document prefix to uppercase ASCII alphanumeric without truncating.
String sanitizePrefix(String raw, {String fallback = 'PC'}) {
  final clean = raw.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  return clean.isEmpty ? fallback : clean;
}

/// Validates and normalizes an invoice series prefix (1–4 ASCII alphanumeric chars).
/// Rejects prefixes > 4 chars with [ArgumentError] instead of truncating silently.
String normalizePrefix(String raw, {String fallback = 'PC'}) {
  final clean = sanitizePrefix(raw, fallback: fallback);
  if (clean.length > 4) {
    throw ArgumentError.value(
      raw,
      'prefix',
      'Prefix "$clean" exceeds 4 characters (CGST Rule 46 16-char limit).',
    );
  }
  return clean;
}

/// Formats a Rule 46 invoice number guaranteed to be `<= 16` chars,
/// e.g. `PC-2627-00001`.
String formatInvoiceNumber({
  required String prefix,
  required String fyCode,
  required int sequence,
}) {
  if (sequence <= 0) {
    throw ArgumentError.value(sequence, 'sequence', 'Must be >= 1');
  }
  final cleanPrefix = normalizePrefix(prefix);
  if (!RegExp(r'^\d{4}$').hasMatch(fyCode)) {
    throw ArgumentError.value(fyCode, 'fyCode', 'Expected 4 digits like 2627');
  }
  final seqStr = sequence.toString().padLeft(5, '0');
  final candidate = '$cleanPrefix-$fyCode-$seqStr';
  if (candidate.length > 16) {
    throw StateError(
      'Invoice number exceeds CGST Rule 46 16-char limit: $candidate',
    );
  }
  return candidate;
}

/// Formats Credit Note (`CN-2627-00001`) or Debit Note (`DN-2627-00001`).
String formatNoteNumber({
  required String prefix,
  required String fyCode,
  required int sequence,
}) => formatInvoiceNumber(prefix: prefix, fyCode: fyCode, sequence: sequence);

const _monthAbbr = [
  'JAN',
  'FEB',
  'MAR',
  'APR',
  'MAY',
  'JUN',
  'JUL',
  'AUG',
  'SEP',
  'OCT',
  'NOV',
  'DEC',
];

/// Generates the next local series code (`A` -> `B` -> ... -> `Z` -> `A1` -> ...).
String nextLocalSeriesCode(String current) {
  final c = current.trim().toUpperCase();
  if (c.isEmpty) return 'A';
  if (c.length == 1) {
    final code = c.codeUnitAt(0);
    if (code >= 65 && code < 90) {
      return String.fromCharCode(code + 1);
    }
    return 'A1';
  }
  final letter = c.codeUnitAt(0);
  final numPart = int.tryParse(c.substring(1)) ?? 0;
  if (numPart < 9) return '${String.fromCharCode(letter)}${numPart + 1}';
  final nextLetter = (letter >= 65 && letter < 90) ? letter + 1 : 65;
  return '${String.fromCharCode(nextLetter)}1';
}

/// Renders a HiTech-style sequence pattern supporting tokens:
/// `PREFIX`, `SEQ`, `FY`, `YYYY`, `YY`, `MMM`, `MM`.
/// Enforces CGST Rule 46 `<= 16` char cap when [enforceRule46Limit] is true.
String formatDocumentSequence({
  required String pattern,
  required String prefix,
  required int sequence,
  required DateTime date,
  int minDigits = 5,
  bool enforceRule46Limit = true,
}) {
  if (sequence <= 0) {
    throw ArgumentError.value(sequence, 'sequence', 'Must be >= 1');
  }
  final cleanPrefix = sanitizePrefix(prefix, fallback: 'DOC');
  final seqStr = sequence.toString().padLeft(minDigits.clamp(1, 8), '0');
  final fy = financialYearCode(date);
  final yyyy = date.year.toString().padLeft(4, '0');
  final yy = (date.year % 100).toString().padLeft(2, '0');
  final mm = date.month.toString().padLeft(2, '0');
  final mmm = _monthAbbr[date.month - 1];
  final base = pattern.trim().isEmpty
      ? 'PREFIX-FY-SEQ'
      : pattern.trim().toUpperCase();
  final rendered = base
      .replaceAll('PREFIX', cleanPrefix)
      .replaceAll('YYYY', yyyy)
      .replaceAll('YY', yy)
      .replaceAll('FY', fy)
      .replaceAll('MMM', mmm)
      .replaceAll('MM', mm)
      .replaceAll('SEQ', seqStr);
  if (enforceRule46Limit && rendered.length > 16) {
    throw StateError(
      'Document number exceeds CGST Rule 46 16-char limit ($rendered)',
    );
  }
  return rendered;
}
