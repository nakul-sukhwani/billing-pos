/// Stock quantity (milli-units), wholesale margin, smart price round-off, and offline GSTIN helpers.
library;

import 'money.dart';

enum PriceRoundMode {
  none('none', 'No Round-Off'),
  roundUp5('round_up_5', 'Round Up to ₹5 (₹1,062 → ₹1,065)'),
  nearest5('nearest_5', 'Nearest ₹5'),
  roundUp10('round_up_10', 'Round Up to ₹10'),
  nearest10('nearest_10', 'Nearest ₹10');

  const PriceRoundMode(this.storageKey, this.label);
  final String storageKey;
  final String label;

  static PriceRoundMode fromKey(String? key) =>
      PriceRoundMode.values.firstWhere(
        (m) => m.storageKey == key,
        orElse: () => PriceRoundMode.roundUp5,
      );
}

/// Applies retail integer-paise round-off (never uses `double`).
int roundPricePaise(int paise, PriceRoundMode mode) {
  if (paise <= 0 || mode == PriceRoundMode.none) return paise;
  return switch (mode) {
    PriceRoundMode.none => paise,
    PriceRoundMode.roundUp5 => ((paise + 499) ~/ 500) * 500,
    PriceRoundMode.nearest5 => ((paise + 250) ~/ 500) * 500,
    PriceRoundMode.roundUp10 => ((paise + 999) ~/ 1000) * 1000,
    PriceRoundMode.nearest10 => ((paise + 500) ~/ 1000) * 1000,
  };
}

/// Converts a display quantity string (e.g. `"2"` or `"1.5"`) into milli-units (`1000` = `1`).
int parseQtyToMilli(String raw) {
  final cleaned = raw.trim();
  final match = RegExp(r'^(\d+)(?:\.(\d{1,3}))?$').firstMatch(cleaned);
  if (match == null) {
    throw FormatException('Invalid quantity: "$raw"');
  }
  final whole = int.parse(match.group(1)!);
  final fracRaw = match.group(2) ?? '';
  final frac = fracRaw.isEmpty ? 0 : int.parse(fracRaw.padRight(3, '0'));
  final total = whole * 1000 + frac;
  if (total <= 0) {
    throw const FormatException('Quantity must be greater than zero');
  }
  return total;
}

/// Formats milli-units concisely (`2000` -> `'2'`, `1500` -> `'1.5'`).
String formatQtyMilli(int qtyMilli) {
  final negative = qtyMilli < 0;
  final abs = qtyMilli.abs();
  final whole = abs ~/ 1000;
  final frac = abs % 1000;
  final sign = negative ? '-' : '';
  if (frac == 0) return '$sign$whole';
  final fracStr = frac
      .toString()
      .padLeft(3, '0')
      .replaceFirst(RegExp(r'0+$'), '');
  return '$sign$whole.$fracStr';
}

/// Computes margin on cost in basis points (`(selling - cost) * 10000 / cost`).
int marginBpsOnCost(int costPricePaise, int sellingPricePaise) {
  if (costPricePaise <= 0) return 0;
  return roundDivHalfUp(
    (sellingPricePaise - costPricePaise) * 10000,
    costPricePaise,
  );
}

/// Computes selling price from cost price and desired markup margin in bps.
int sellingPriceFromMarginBps(
  int costPricePaise,
  int marginBps, {
  PriceRoundMode roundMode = PriceRoundMode.none,
}) {
  if (costPricePaise < 0) {
    throw ArgumentError.value(
      costPricePaise,
      'costPricePaise',
      'Cannot be negative',
    );
  }
  final raw = costPricePaise + applyBps(costPricePaise, marginBps);
  return roundPricePaise(raw, roundMode);
}

/// Offline GSTIN format validation (empty is allowed for unregistered parties).
bool isValidGstin(String raw) {
  final clean = raw.trim().toUpperCase();
  if (clean.isEmpty) return true;
  return RegExp(
    r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$',
  ).hasMatch(clean);
}

/// Returns true when a non-empty GSTIN's 2-digit prefix disagrees with [stateCode].
bool gstinStateMismatch(String rawGstin, String stateCode) {
  final clean = rawGstin.trim().toUpperCase();
  if (clean.length < 2 || stateCode.isEmpty) return false;
  return clean.substring(0, 2) != stateCode.padLeft(2, '0');
}

/// Sums signed stock deltas to determine current on-hand stock in milli-units.
int stockFromDeltas(Iterable<int> deltasMilli) =>
    deltasMilli.fold<int>(0, (sum, d) => sum + d);

/// Returns true when current stock is at or below the low-stock threshold.
bool isLowStock(int stockMilli, int thresholdUnits) =>
    stockMilli <= thresholdUnits * 1000;
