/// Integer-only Indian currency helpers.
///
/// Invariant: money is ALWAYS stored and calculated as [int] paise
/// (`₹1.00 = 100 paise`). Never use `double` for money.
library;

/// Rounds `numerator / denominator` to the nearest integer (half-up).
int roundDivHalfUp(int numerator, int denominator) {
  if (denominator <= 0) {
    throw ArgumentError.value(denominator, 'denominator', 'Must be positive');
  }
  final negative = numerator < 0;
  final absNum = numerator.abs();
  final q = (absNum + (denominator ~/ 2)) ~/ denominator;
  return negative ? -q : q;
}

/// Applies basis points (`100 bps = 1%`, `10000 bps = 100%`) to [amountPaise].
int applyBps(int amountPaise, int bps) =>
    roundDivHalfUp(amountPaise * bps, 10000);

/// Formats integer paise using Indian grouping (`₹1,23,456.78`).
String formatRupees(int paise, {bool includeSymbol = true}) {
  final negative = paise < 0;
  final abs = paise.abs();
  final rupees = abs ~/ 100;
  final rem = (abs % 100).toString().padLeft(2, '0');
  final grouped = _formatIndianInt(rupees);
  final sign = negative ? '-' : '';
  final prefix = includeSymbol ? '₹' : '';
  return '$sign$prefix$grouped.$rem';
}

String _formatIndianInt(int value) {
  final s = value.toString();
  if (s.length <= 3) return s;
  final last3 = s.substring(s.length - 3);
  var rest = s.substring(0, s.length - 3);
  final parts = <String>[];
  while (rest.length > 2) {
    parts.insert(0, rest.substring(rest.length - 2));
    rest = rest.substring(0, rest.length - 2);
  }
  if (rest.isNotEmpty) {
    parts.insert(0, rest);
  }
  return '${parts.join(',')},$last3';
}

/// Parses a rupee input string like `"125.50"` or `"₹1,200"` into integer paise.
/// Throws [FormatException] on invalid or >2 decimal digit input.
int parseRupeesToPaise(String raw) {
  final cleaned = raw.trim().replaceAll('₹', '').replaceAll(',', '').trim();
  if (cleaned.isEmpty) {
    throw const FormatException('Amount cannot be empty');
  }
  final match = RegExp(r'^(-)?(\d+)(?:\.(\d{1,2}))?$').firstMatch(cleaned);
  if (match == null) {
    throw FormatException('Invalid rupee amount: "$raw"');
  }
  final negative = match.group(1) != null;
  final rupees = int.parse(match.group(2)!);
  final fracRaw = match.group(3) ?? '';
  final frac = fracRaw.isEmpty ? 0 : int.parse(fracRaw.padRight(2, '0'));
  final total = rupees * 100 + frac;
  return negative ? -total : total;
}

/// Parses a percentage string like `"5"`, `"12.5"`, `"2.75"` into basis points.
int parsePercentToBps(String raw) {
  final cleaned = raw.trim().replaceAll('%', '').trim();
  if (cleaned.isEmpty) return 0;
  final match = RegExp(r'^(\d+)(?:\.(\d{1,2}))?$').firstMatch(cleaned);
  if (match == null) {
    throw FormatException('Invalid percentage: "$raw"');
  }
  final whole = int.parse(match.group(1)!);
  final fracRaw = match.group(2) ?? '';
  final frac = fracRaw.isEmpty ? 0 : int.parse(fracRaw.padRight(2, '0'));
  return whole * 100 + frac;
}

/// Rounds [paise] to the nearest whole rupee (multiple of 100 paise).
/// Returns `(roundedPaise, roundOffDeltaPaise)`.
({int roundedPaise, int roundOffPaise}) roundToNearestRupee(int paise) {
  final negative = paise < 0;
  final abs = paise.abs();
  final rupees = abs ~/ 100;
  final rem = abs % 100;
  final roundedRupees = rem >= 50 ? rupees + 1 : rupees;
  final rounded = (negative ? -roundedRupees : roundedRupees) * 100;
  return (roundedPaise: rounded, roundOffPaise: rounded - paise);
}

const _ones = <String>[
  '',
  'One',
  'Two',
  'Three',
  'Four',
  'Five',
  'Six',
  'Seven',
  'Eight',
  'Nine',
  'Ten',
  'Eleven',
  'Twelve',
  'Thirteen',
  'Fourteen',
  'Fifteen',
  'Sixteen',
  'Seventeen',
  'Eighteen',
  'Nineteen',
];

const _tens = <String>[
  '',
  '',
  'Twenty',
  'Thirty',
  'Forty',
  'Fifty',
  'Sixty',
  'Seventy',
  'Eighty',
  'Ninety',
];

String _twoDigitWords(int n) {
  if (n < 20) return _ones[n];
  final t = _tens[n ~/ 10];
  final o = _ones[n % 10];
  return o.isEmpty ? t : '$t $o';
}

String _indianIntToWords(int n) {
  if (n == 0) return 'Zero';
  final parts = <String>[];
  var rem = n;

  final crore = rem ~/ 10000000;
  rem %= 10000000;
  if (crore > 0) {
    parts.add('${_indianIntToWords(crore)} Crore');
  }

  final lakh = rem ~/ 100000;
  rem %= 100000;
  if (lakh > 0) {
    parts.add('${_twoDigitWords(lakh)} Lakh');
  }

  final thousand = rem ~/ 1000;
  rem %= 1000;
  if (thousand > 0) {
    parts.add('${_twoDigitWords(thousand)} Thousand');
  }

  final hundred = rem ~/ 100;
  rem %= 100;
  if (hundred > 0) {
    parts.add('${_ones[hundred]} Hundred');
  }

  if (rem > 0) {
    parts.add(_twoDigitWords(rem));
  }

  return parts.join(' ');
}

/// Converts integer paise into Indian invoice words (e.g. `Rupees Twelve Thousand Only`).
String amountInWords(int paise) {
  final negative = paise < 0;
  final abs = paise.abs();
  final rupees = abs ~/ 100;
  final sub = abs % 100;
  final prefix = negative ? 'Minus ' : '';
  if (sub == 0) {
    return '${prefix}Rupees ${_indianIntToWords(rupees)} Only';
  }
  return '${prefix}Rupees ${_indianIntToWords(rupees)} and ${_twoDigitWords(sub)} Paise Only';
}
