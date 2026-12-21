/// Zero-dependency pure Flutter CustomPainter charts for the ShopBill Dashboard.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

import '../../core/theme/app_theme.dart';

String compactRupees(int paise) {
  final r = paise / 100.0;
  if (r >= 100000) return '₹${(r / 100000).toStringAsFixed(1)}L';
  if (r >= 1000) return '₹${(r / 1000).toStringAsFixed(r >= 10000 ? 0 : 1)}k';
  return '₹${r.toStringAsFixed(0)}';
}

class DailyGroupedBarChart extends StatelessWidget {
  const DailyGroupedBarChart({super.key, required this.series});
  final List<DailySeriesPoint> series;

  @override
  Widget build(BuildContext context) {
    final hasAny = series.any(
      (pt) =>
          pt.salesPaise > 0 || pt.purchasesPaise > 0 || pt.expensesPaise > 0,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Wrap(
          spacing: 14,
          runSpacing: 6,
          children: [
            _LegendDot(color: ShopBillColors.primary, label: 'Sales'),
            _LegendDot(color: ShopBillColors.secondary, label: 'Purchase'),
            _LegendDot(color: ShopBillColors.cta, label: 'Expense'),
          ],
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 210,
          child: hasAny
              ? CustomPaint(
                  painter: _GroupedBarPainter(series),
                  child: const SizedBox.expand(),
                )
              : Stack(
                  alignment: Alignment.center,
                  children: [
                    CustomPaint(
                      painter: _GroupedBarPainter(series),
                      child: const SizedBox.expand(),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: ShopBillColors.subtleRow,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: ShopBillColors.ledgerBorder),
                      ),
                      child: const Text(
                        'No sales, purchases, or expenses in this range yet',
                        style: TextStyle(
                          color: ShopBillColors.muted,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _GroupedBarPainter extends CustomPainter {
  _GroupedBarPainter(this.series);
  final List<DailySeriesPoint> series;

  @override
  void paint(Canvas canvas, Size size) {
    const leftPad = 46.0;
    const bottomPad = 24.0;
    const topPad = 10.0;
    const rightPad = 8.0;
    final chartW = math.max(10.0, size.width - leftPad - rightPad);
    final chartH = math.max(10.0, size.height - topPad - bottomPad);

    var maxVal = 10000; // ₹100 floor for clean grid when empty
    for (final pt in series) {
      maxVal = math.max(maxVal, pt.salesPaise);
      maxVal = math.max(maxVal, pt.purchasesPaise);
      maxVal = math.max(maxVal, pt.expensesPaise);
    }
    // Round ceiling nicely to keep Y-axis crisp.
    final stepBase = maxVal / 4;
    final niceMax =
        (stepBase <= 10000 ? 10000 : (stepBase / 10000).ceil() * 10000) * 4;

    final gridPaint = Paint()
      ..color = ShopBillColors.ledgerBorder
      ..strokeWidth = 0.8;

    for (var i = 0; i <= 4; i++) {
      final y = topPad + chartH - (chartH * i / 4);
      canvas.drawLine(
        Offset(leftPad, y),
        Offset(size.width - rightPad, y),
        gridPaint,
      );
      final labelVal = (niceMax * i / 4).round();
      final tp = TextPainter(
        text: TextSpan(
          text: compactRupees(labelVal),
          style: const TextStyle(
            color: ShopBillColors.muted,
            fontSize: 10,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: leftPad - 4);
      tp.paint(canvas, Offset(leftPad - tp.width - 6, y - tp.height / 2));
    }

    if (series.isEmpty) return;
    final groupW = chartW / series.length;
    final barGap = series.length > 14 ? 1.0 : 2.0;
    final innerPad = series.length > 14 ? 2.0 : 8.0;
    final barW = math.max(
      2.0,
      math.min(14.0, (groupW - innerPad - barGap * 2) / 3),
    );

    final paints = [
      Paint()..color = ShopBillColors.primary,
      Paint()..color = ShopBillColors.secondary,
      Paint()..color = ShopBillColors.cta,
    ];

    final showEvery = series.length <= 10 ? 1 : (series.length <= 16 ? 2 : 5);

    for (var i = 0; i < series.length; i++) {
      final pt = series[i];
      final values = [pt.salesPaise, pt.purchasesPaise, pt.expensesPaise];
      final totalBarsW = barW * 3 + barGap * 2;
      final groupStart = leftPad + i * groupW + (groupW - totalBarsW) / 2;

      for (var b = 0; b < 3; b++) {
        final v = values[b];
        if (v <= 0) continue;
        final h = math.max(2.0, (v / niceMax) * chartH);
        final rect = RRect.fromRectAndCorners(
          Rect.fromLTWH(
            groupStart + b * (barW + barGap),
            topPad + chartH - h,
            barW,
            h,
          ),
          topLeft: const Radius.circular(3),
          topRight: const Radius.circular(3),
        );
        canvas.drawRRect(rect, paints[b]);
      }

      if (i % showEvery == 0 || i == series.length - 1) {
        final parts = pt.date.split('-');
        final shortDate = parts.length == 3
            ? '${parts[2]}/${parts[1]}'
            : pt.date;
        final tp = TextPainter(
          text: TextSpan(
            text: shortDate,
            style: const TextStyle(
              color: ShopBillColors.muted,
              fontSize: 10,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(
          canvas,
          Offset(
            leftPad + i * groupW + (groupW - tp.width) / 2,
            topPad + chartH + 6,
          ),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _GroupedBarPainter oldDelegate) =>
      oldDelegate.series != series;
}

class SalesPurchaseDonutChart extends StatelessWidget {
  const SalesPurchaseDonutChart({
    super.key,
    required this.salesPaise,
    required this.purchasesPaise,
    required this.expensesPaise,
  });

  final int salesPaise;
  final int purchasesPaise;
  final int expensesPaise;

  @override
  Widget build(BuildContext context) {
    final total = salesPaise + purchasesPaise + expensesPaise;
    String pct(int v) =>
        total == 0 ? '0%' : '${((v * 100) / total).toStringAsFixed(0)}%';

    return LayoutBuilder(
      builder: (_, c) {
        final ring = SizedBox(
          width: 156,
          height: 156,
          child: Stack(
            alignment: Alignment.center,
            children: [
              CustomPaint(
                size: const Size(156, 156),
                painter: _DonutPainter(
                  salesPaise: salesPaise,
                  purchasesPaise: purchasesPaise,
                  expensesPaise: expensesPaise,
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Total Flow',
                    style: TextStyle(fontSize: 11, color: ShopBillColors.muted),
                  ),
                  Text(
                    compactRupees(total),
                    style: tabularNumberStyle.copyWith(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: ShopBillColors.ink,
                    ),
                  ),
                ],
              ),
            ],
          ),
        );

        final legend = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _DonutLegendRow(
              color: ShopBillColors.primary,
              label: 'Sales',
              value: formatRupees(salesPaise),
              percent: pct(salesPaise),
            ),
            const SizedBox(height: 10),
            _DonutLegendRow(
              color: ShopBillColors.secondary,
              label: 'Purchase',
              value: formatRupees(purchasesPaise),
              percent: pct(purchasesPaise),
            ),
            const SizedBox(height: 10),
            _DonutLegendRow(
              color: ShopBillColors.cta,
              label: 'Expense',
              value: formatRupees(expensesPaise),
              percent: pct(expensesPaise),
            ),
          ],
        );

        if (c.maxWidth < 330) {
          return Column(children: [ring, const SizedBox(height: 14), legend]);
        }
        return Row(
          children: [
            ring,
            const SizedBox(width: 20),
            Expanded(child: legend),
          ],
        );
      },
    );
  }
}

class _DonutPainter extends CustomPainter {
  _DonutPainter({
    required this.salesPaise,
    required this.purchasesPaise,
    required this.expensesPaise,
  });

  final int salesPaise;
  final int purchasesPaise;
  final int expensesPaise;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 24.0;
    final rect = Rect.fromLTWH(
      stroke / 2,
      stroke / 2,
      size.width - stroke,
      size.height - stroke,
    );
    final total = salesPaise + purchasesPaise + expensesPaise;
    if (total <= 0) {
      final emptyPaint = Paint()
        ..color = ShopBillColors.ledgerBorder
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke;
      canvas.drawOval(rect, emptyPaint);
      return;
    }

    final segments = <(int, Color)>[
      (salesPaise, ShopBillColors.primary),
      (purchasesPaise, ShopBillColors.secondary),
      (expensesPaise, ShopBillColors.cta),
    ].where((s) => s.$1 > 0).toList();

    final gap = segments.length > 1 ? 0.04 : 0.0;
    var start = -math.pi / 2;
    for (final seg in segments) {
      final sweep = math.max(0.02, (seg.$1 / total) * math.pi * 2 - gap);
      final paint = Paint()
        ..color = seg.$2
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.butt;
      canvas.drawArc(rect, start + gap / 2, sweep, false, paint);
      start += sweep + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter oldDelegate) =>
      oldDelegate.salesPaise != salesPaise ||
      oldDelegate.purchasesPaise != purchasesPaise ||
      oldDelegate.expensesPaise != expensesPaise;
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(3),
        ),
      ),
      const SizedBox(width: 6),
      Text(
        label,
        style: const TextStyle(fontSize: 12, color: ShopBillColors.muted),
      ),
    ],
  );
}

class _DonutLegendRow extends StatelessWidget {
  const _DonutLegendRow({
    required this.color,
    required this.label,
    required this.value,
    required this.percent,
  });

  final Color color;
  final String label;
  final String value;
  final String percent;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(3),
        ),
      ),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          label,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
        ),
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            value,
            style: tabularNumberStyle.copyWith(
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
          Text(
            percent,
            style: tabularNumberStyle.copyWith(
              fontSize: 11,
              color: ShopBillColors.muted,
            ),
          ),
        ],
      ),
    ],
  );
}
