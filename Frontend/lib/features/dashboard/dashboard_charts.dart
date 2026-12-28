/// Zero-dependency pure Flutter CustomPainter charts for the ShopBill Dashboard.
/// Includes hover/tap dark tooltips and compact real-data sparklines.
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

String _formatShortDate(String isoDate) {
  final parts = isoDate.split('-');
  return parts.length == 3 ? '${parts[2]}/${parts[1]}' : isoDate;
}

class MiniSparkline extends StatelessWidget {
  const MiniSparkline({
    super.key,
    required this.values,
    required this.color,
    this.height = 28,
    this.width = 72,
  });

  final List<int> values;
  final Color color;
  final double height;
  final double width;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        painter: _SparklinePainter(values: values, color: color),
      ),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  _SparklinePainter({required this.values, required this.color});
  final List<int> values;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    final maxV = values.fold<int>(0, math.max);
    final linePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    if (maxV <= 0 || values.length == 1) {
      final y = size.height * 0.72;
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        linePaint..color = color.withValues(alpha: 0.35),
      );
      return;
    }

    const topPad = 3.0;
    const botPad = 3.0;
    final h = math.max(1.0, size.height - topPad - botPad);
    final dx = size.width / (values.length - 1);

    final path = Path();
    final fillPath = Path();
    for (var i = 0; i < values.length; i++) {
      final x = i * dx;
      final y = topPad + h - (values[i] / maxV) * h;
      if (i == 0) {
        path.moveTo(x, y);
        fillPath.moveTo(x, size.height);
        fillPath.lineTo(x, y);
      } else {
        path.lineTo(x, y);
        fillPath.lineTo(x, y);
      }
    }
    fillPath.lineTo(size.width, size.height);
    fillPath.close();

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [color.withValues(alpha: 0.18), color.withValues(alpha: 0.0)],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    canvas.drawPath(fillPath, fillPaint);
    canvas.drawPath(path, linePaint);

    final lastY = topPad + h - (values.last / maxV) * h;
    canvas.drawCircle(Offset(size.width, lastY), 2.6, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter old) =>
      old.values != values || old.color != color;
}

class DailyGroupedBarChart extends StatefulWidget {
  const DailyGroupedBarChart({super.key, required this.series});
  final List<DailySeriesPoint> series;

  @override
  State<DailyGroupedBarChart> createState() => _DailyGroupedBarChartState();
}

class _DailyGroupedBarChartState extends State<DailyGroupedBarChart> {
  static const _leftPad = 46.0;
  static const _rightPad = 8.0;
  int? _activeIndex;

  void _updateIndex(Offset localPos, double width) {
    final len = widget.series.length;
    if (len == 0) return;
    final chartW = math.max(10.0, width - _leftPad - _rightPad);
    final relX = localPos.dx - _leftPad;
    if (relX < 0 || relX > chartW) {
      if (_activeIndex != null) setState(() => _activeIndex = null);
      return;
    }
    final idx = (relX / (chartW / len)).floor().clamp(0, len - 1);
    if (_activeIndex != idx) setState(() => _activeIndex = idx);
  }

  @override
  Widget build(BuildContext context) {
    final series = widget.series;
    final hasAny = series.any(
      (pt) =>
          pt.salesPaise > 0 || pt.purchasesPaise > 0 || pt.expensesPaise > 0,
    );
    final activeIdx = (_activeIndex != null && _activeIndex! < series.length)
        ? _activeIndex
        : null;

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
          child: LayoutBuilder(
            builder: (_, c) {
              final width = c.maxWidth;
              final activePt = activeIdx != null ? series[activeIdx] : null;
              final chartW = math.max(10.0, width - _leftPad - _rightPad);
              final groupW = series.isEmpty ? chartW : chartW / series.length;
              final rawLeft = activeIdx != null
                  ? _leftPad + activeIdx * groupW + groupW / 2 - 76
                  : 0.0;
              final tooltipLeft = rawLeft
                  .clamp(_leftPad, math.max(_leftPad, width - 160))
                  .toDouble();

              return MouseRegion(
                onHover: (e) => _updateIndex(e.localPosition, width),
                onExit: (_) {
                  if (_activeIndex != null) setState(() => _activeIndex = null);
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) => _updateIndex(d.localPosition, width),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      CustomPaint(
                        painter: _GroupedBarPainter(
                          series,
                          activeIndex: activeIdx,
                        ),
                        child: const SizedBox.expand(),
                      ),
                      if (!hasAny)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: ShopBillColors.subtleRow,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: ShopBillColors.ledgerBorder,
                            ),
                          ),
                          child: const Text(
                            'No sales, purchases, or expenses in this range yet',
                            style: TextStyle(
                              color: ShopBillColors.muted,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      if (hasAny && activePt != null)
                        Positioned(
                          left: tooltipLeft,
                          top: 4,
                          child: IgnorePointer(
                            child: _DarkTooltipCard(
                              title: _formatShortDate(activePt.date),
                              rows: [
                                (
                                  'Sales',
                                  formatRupees(activePt.salesPaise),
                                  ShopBillColors.sidebarActive,
                                ),
                                (
                                  'Purchase',
                                  formatRupees(activePt.purchasesPaise),
                                  const Color(0xFF8CC4F0),
                                ),
                                (
                                  'Expense',
                                  formatRupees(activePt.expensesPaise),
                                  const Color(0xFFF6B099),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _DarkTooltipCard extends StatelessWidget {
  const _DarkTooltipCard({required this.title, required this.rows});

  final String title;
  final List<(String, String, Color)> rows;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 156,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: ShopBillColors.ink,
        borderRadius: BorderRadius.circular(8),
        boxShadow: [
          BoxShadow(
            color: ShopBillColors.ink.withValues(alpha: 0.18),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            style: tabularNumberStyle.copyWith(
              color: ShopBillColors.sidebarMuted,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          ...rows.map(
            (r) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 1),
              child: Row(
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: r.$3,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      r.$1,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                      ),
                    ),
                  ),
                  Text(
                    r.$2,
                    style: tabularNumberStyle.copyWith(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GroupedBarPainter extends CustomPainter {
  _GroupedBarPainter(this.series, {this.activeIndex});
  final List<DailySeriesPoint> series;
  final int? activeIndex;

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

    if (activeIndex != null && activeIndex! < series.length) {
      final bandRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(leftPad + activeIndex! * groupW, topPad, groupW, chartH),
        const Radius.circular(6),
      );
      canvas.drawRRect(
        bandRect,
        Paint()..color = ShopBillColors.sidebar.withValues(alpha: 0.06),
      );
    }

    final baseColors = [
      ShopBillColors.primary,
      ShopBillColors.secondary,
      ShopBillColors.cta,
    ];

    final showEvery = series.length <= 10 ? 1 : (series.length <= 16 ? 2 : 5);

    for (var i = 0; i < series.length; i++) {
      final pt = series[i];
      final values = [pt.salesPaise, pt.purchasesPaise, pt.expensesPaise];
      final totalBarsW = barW * 3 + barGap * 2;
      final groupStart = leftPad + i * groupW + (groupW - totalBarsW) / 2;
      final dimmed = activeIndex != null && activeIndex != i;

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
        final paint = Paint()
          ..color = dimmed
              ? baseColors[b].withValues(alpha: 0.35)
              : baseColors[b];
        canvas.drawRRect(rect, paint);
      }

      if (i % showEvery == 0 || i == series.length - 1 || activeIndex == i) {
        final tp = TextPainter(
          text: TextSpan(
            text: _formatShortDate(pt.date),
            style: TextStyle(
              color: activeIndex == i
                  ? ShopBillColors.ink
                  : ShopBillColors.muted,
              fontSize: 10,
              fontWeight: activeIndex == i ? FontWeight.w700 : FontWeight.w400,
              fontFeatures: const [FontFeature.tabularFigures()],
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
      oldDelegate.series != series || oldDelegate.activeIndex != activeIndex;
}

class SalesPurchaseDonutChart extends StatefulWidget {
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
  State<SalesPurchaseDonutChart> createState() =>
      _SalesPurchaseDonutChartState();
}

class _SalesPurchaseDonutChartState extends State<SalesPurchaseDonutChart> {
  int? _activeSegment; // 0=sales, 1=purchase, 2=expense

  void _hitTest(Offset pos, double size) {
    final total =
        widget.salesPaise + widget.purchasesPaise + widget.expensesPaise;
    if (total <= 0) return;
    final center = Offset(size / 2, size / 2);
    final v = pos - center;
    final dist = v.distance;
    if (dist < size * 0.24 || dist > size * 0.52) {
      if (_activeSegment != null) setState(() => _activeSegment = null);
      return;
    }
    var angle = math.atan2(v.dy, v.dx) + math.pi / 2;
    if (angle < 0) angle += math.pi * 2;

    final entries = <(int, int)>[
      (0, widget.salesPaise),
      (1, widget.purchasesPaise),
      (2, widget.expensesPaise),
    ].where((e) => e.$2 > 0).toList();

    var cursor = 0.0;
    int? hit;
    for (final e in entries) {
      final sweep = (e.$2 / total) * math.pi * 2;
      if (angle >= cursor && angle <= cursor + sweep) {
        hit = e.$1;
        break;
      }
      cursor += sweep;
    }
    if (_activeSegment != hit) setState(() => _activeSegment = hit);
  }

  @override
  Widget build(BuildContext context) {
    final salesPaise = widget.salesPaise;
    final purchasesPaise = widget.purchasesPaise;
    final expensesPaise = widget.expensesPaise;
    final total = salesPaise + purchasesPaise + expensesPaise;
    String pct(int v) =>
        total == 0 ? '0%' : '${((v * 100) / total).toStringAsFixed(0)}%';

    final (centerLabel, centerValue, centerColor) = switch (_activeSegment) {
      0 => ('Sales', pct(salesPaise), ShopBillColors.primary),
      1 => ('Purchase', pct(purchasesPaise), ShopBillColors.secondary),
      2 => ('Expense', pct(expensesPaise), ShopBillColors.cta),
      _ => ('Total Flow', compactRupees(total), ShopBillColors.ink),
    };

    return LayoutBuilder(
      builder: (_, c) {
        const ringSize = 156.0;
        final ring = MouseRegion(
          onHover: (e) => _hitTest(e.localPosition, ringSize),
          onExit: (_) {
            if (_activeSegment != null) setState(() => _activeSegment = null);
          },
          child: GestureDetector(
            onTapDown: (d) => _hitTest(d.localPosition, ringSize),
            child: SizedBox(
              width: ringSize,
              height: ringSize,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CustomPaint(
                    size: const Size(ringSize, ringSize),
                    painter: _DonutPainter(
                      salesPaise: salesPaise,
                      purchasesPaise: purchasesPaise,
                      expensesPaise: expensesPaise,
                      activeSegment: _activeSegment,
                    ),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        centerLabel,
                        style: const TextStyle(
                          fontSize: 11,
                          color: ShopBillColors.muted,
                        ),
                      ),
                      Text(
                        centerValue,
                        style: tabularNumberStyle.copyWith(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: centerColor,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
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
              highlighted: _activeSegment == 0,
              onTap: () => setState(
                () => _activeSegment = _activeSegment == 0 ? null : 0,
              ),
            ),
            const SizedBox(height: 6),
            _DonutLegendRow(
              color: ShopBillColors.secondary,
              label: 'Purchase',
              value: formatRupees(purchasesPaise),
              percent: pct(purchasesPaise),
              highlighted: _activeSegment == 1,
              onTap: () => setState(
                () => _activeSegment = _activeSegment == 1 ? null : 1,
              ),
            ),
            const SizedBox(height: 6),
            _DonutLegendRow(
              color: ShopBillColors.cta,
              label: 'Expense',
              value: formatRupees(expensesPaise),
              percent: pct(expensesPaise),
              highlighted: _activeSegment == 2,
              onTap: () => setState(
                () => _activeSegment = _activeSegment == 2 ? null : 2,
              ),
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
    this.activeSegment,
  });

  final int salesPaise;
  final int purchasesPaise;
  final int expensesPaise;
  final int? activeSegment;

  @override
  void paint(Canvas canvas, Size size) {
    const baseStroke = 24.0;
    const activeStroke = 28.0;
    final rect = Rect.fromLTWH(
      activeStroke / 2,
      activeStroke / 2,
      size.width - activeStroke,
      size.height - activeStroke,
    );
    final total = salesPaise + purchasesPaise + expensesPaise;
    if (total <= 0) {
      final emptyPaint = Paint()
        ..color = ShopBillColors.ledgerBorder
        ..style = PaintingStyle.stroke
        ..strokeWidth = baseStroke;
      canvas.drawOval(rect, emptyPaint);
      return;
    }

    final segments = <(int, int, Color)>[
      (0, salesPaise, ShopBillColors.primary),
      (1, purchasesPaise, ShopBillColors.secondary),
      (2, expensesPaise, ShopBillColors.cta),
    ].where((s) => s.$2 > 0).toList();

    final gap = segments.length > 1 ? 0.04 : 0.0;
    var start = -math.pi / 2;
    for (final seg in segments) {
      final isActive = activeSegment == seg.$1;
      final isDimmed = activeSegment != null && !isActive;
      final sweep = math.max(0.02, (seg.$2 / total) * math.pi * 2 - gap);
      final paint = Paint()
        ..color = isDimmed ? seg.$3.withValues(alpha: 0.35) : seg.$3
        ..style = PaintingStyle.stroke
        ..strokeWidth = isActive ? activeStroke : baseStroke
        ..strokeCap = StrokeCap.butt;
      canvas.drawArc(rect, start + gap / 2, sweep, false, paint);
      start += sweep + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter oldDelegate) =>
      oldDelegate.salesPaise != salesPaise ||
      oldDelegate.purchasesPaise != purchasesPaise ||
      oldDelegate.expensesPaise != expensesPaise ||
      oldDelegate.activeSegment != activeSegment;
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
    this.highlighted = false,
    this.onTap,
  });

  final Color color;
  final String label;
  final String value;
  final String percent;
  final bool highlighted;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(6),
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: highlighted ? color.withValues(alpha: 0.08) : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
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
              style: TextStyle(
                fontSize: 13,
                fontWeight: highlighted ? FontWeight.w700 : FontWeight.w500,
              ),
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
      ),
    ),
  );
}
