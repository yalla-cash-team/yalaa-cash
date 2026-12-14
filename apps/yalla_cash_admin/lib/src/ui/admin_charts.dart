import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:yalla_cash_admin/src/ui/admin_components.dart';
import 'package:yalla_cash_admin/src/ui/admin_theme.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart' show formatNumber;

/// One data point. Values always come from loaded API data.
typedef ChartPoint = ({String label, num value});

/// Short axis label: 1.2 مليون / 350 ألف / 900.
String compactNumber(num value) {
  final v = value.abs();
  if (v >= 1000000000) {
    return '${_trim(value / 1000000000)} مليار';
  }
  if (v >= 1000000) return '${_trim(value / 1000000)} مليون';
  if (v >= 10000) return '${(value / 1000).round()} ألف';
  return formatNumber(value.round());
}

String _trim(num v) {
  final s = v.toStringAsFixed(1);
  return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
}

/// A round axis step (1, 2 or 5 × 10^k), never below 1 (counts and SYP
/// amounts are whole numbers).
num _niceStep(num raw) {
  if (raw <= 1) return 1;
  final exp = math.pow(10, (math.log(raw) / math.ln10).floor());
  final f = raw / exp;
  final nice = f <= 1 ? 1 : (f <= 2 ? 2 : (f <= 5 ? 5 : 10));
  return nice * exp;
}

/// Card that hosts a chart, with a switch to an accessible table view of
/// exactly the same points.
class ChartCard extends StatefulWidget {
  const ChartCard({
    required this.title,
    required this.points,
    required this.chart,
    this.subtitle,
    this.valueLabel = 'القيمة',
    this.format,
    this.emptyMessage = 'لا توجد بيانات كافية لعرض الرسم بعد.',
    this.height = 260,
    super.key,
  });

  final String title;
  final String? subtitle;
  final List<ChartPoint> points;
  final Widget chart;
  final String valueLabel;
  final String Function(num value)? format;
  final String emptyMessage;
  final double height;

  @override
  State<ChartCard> createState() => _ChartCardState();
}

class _ChartCardState extends State<ChartCard> {
  var _table = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fmt = widget.format ?? (v) => formatNumber(v.round());
    final empty = widget.points.isEmpty ||
        widget.points.every((point) => point.value == 0);
    return SectionCard(
      title: widget.title,
      subtitle: widget.subtitle,
      trailing: empty
          ? null
          : IconButton(
              tooltip: _table ? 'عرض كرسم' : 'عرض كجدول',
              onPressed: () => setState(() => _table = !_table),
              icon: Icon(
                  _table ? Icons.bar_chart_rounded : Icons.table_rows_outlined,
                  size: 20),
            ),
      padding: const EdgeInsets.fromLTRB(
          AdminSpace.lg, AdminSpace.xl, AdminSpace.xl, AdminSpace.lg),
      child: empty
          ? AdminEmptyState(
              title: 'لا بيانات',
              message: widget.emptyMessage,
              icon: Icons.insert_chart_outlined_rounded,
              compact: true)
          : _table
              ? Column(
                  children: [
                    Row(children: [
                      Expanded(
                          child:
                              Text('البند', style: context.text.labelMedium)),
                      Text(widget.valueLabel, style: context.text.labelMedium),
                    ]),
                    const SizedBox(height: 6),
                    for (final point in widget.points)
                      Container(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(
                            border: Border(top: BorderSide(color: p.border))),
                        child: Row(children: [
                          Expanded(child: Text(point.label)),
                          Text(fmt(point.value),
                              style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: [
                                    FontFeature.tabularFigures()
                                  ])),
                        ]),
                      ),
                  ],
                )
              : SizedBox(height: widget.height, child: widget.chart),
    );
  }
}

/// Vertical columns for an ordered series (e.g. months). In RTL the first
/// point sits on the right, so time reads in the same direction as text.
class AdminColumnChart extends StatelessWidget {
  const AdminColumnChart({
    required this.points,
    this.format,
    super.key,
  });

  final List<ChartPoint> points;
  final String Function(num value)? format;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final data = rtl ? points.reversed.toList() : points;
    final maxValue = data.fold<num>(0, (m, e) => math.max(m, e.value));
    final step = _niceStep(maxValue / 4);
    final top = maxValue <= 0
        ? 4.0
        : (step * ((maxValue / step).floor() + 1)).toDouble();
    final fmt = format ?? (v) => formatNumber(v.round());
    final axisStyle = TextStyle(
        fontSize: 11, color: p.textMuted, fontFamily: adminFontFamily);
    final barWidth = data.length > 10 ? 14.0 : 22.0;

    return BarChart(
      BarChartData(
        maxY: top,
        minY: 0,
        alignment: BarChartAlignment.spaceAround,
        borderData: FlBorderData(show: false),
        gridData: FlGridData(
          drawVerticalLine: false,
          horizontalInterval: step.toDouble(),
          getDrawingHorizontalLine: (_) =>
              FlLine(color: p.border, strokeWidth: 1, dashArray: [3, 4]),
        ),
        titlesData: FlTitlesData(
          topTitles: const AxisTitles(),
          leftTitles:
              rtl ? const AxisTitles() : _valueAxis(top, step, axisStyle),
          rightTitles:
              rtl ? _valueAxis(top, step, axisStyle) : const AxisTitles(),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 28,
              getTitlesWidget: (value, meta) {
                final i = value.toInt();
                if (i < 0 || i >= data.length) return const SizedBox.shrink();
                // Thin out labels when crowded.
                final step = (data.length / 8).ceil();
                if (data.length > 8 && i % step != 0) {
                  return const SizedBox.shrink();
                }
                return SideTitleWidget(
                  meta: meta,
                  child: Text(data[i].label, style: axisStyle),
                );
              },
            ),
          ),
        ),
        barTouchData: BarTouchData(
          touchTooltipData: BarTouchTooltipData(
            getTooltipColor: (_) => const Color(0xFF0E2A3B),
            tooltipBorderRadius: BorderRadius.circular(6),
            tooltipPadding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            getTooltipItem: (group, groupIndex, rod, rodIndex) =>
                BarTooltipItem(
              '${data[group.x].label}\n',
              const TextStyle(
                  color: Colors.white70,
                  fontSize: 11,
                  fontFamily: adminFontFamily),
              children: [
                TextSpan(
                  text: fmt(data[group.x].value),
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      fontFamily: adminFontFamily),
                ),
              ],
            ),
          ),
        ),
        barGroups: [
          for (var i = 0; i < data.length; i++)
            BarChartGroupData(x: i, barRods: [
              BarChartRodData(
                toY: data[i].value.toDouble(),
                width: barWidth,
                color: p.chart,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(4)),
                backDrawRodData: BackgroundBarChartRodData(show: false),
              ),
            ]),
        ],
      ),
    );
  }

  AxisTitles _valueAxis(double top, num step, TextStyle style) => AxisTitles(
        sideTitles: SideTitles(
          showTitles: true,
          reservedSize: 56,
          interval: step.toDouble(),
          getTitlesWidget: (value, meta) {
            if (value == meta.max) return const SizedBox.shrink();
            return SideTitleWidget(
              meta: meta,
              child: Text(compactNumber(value), style: style),
            );
          },
        ),
      );
}

/// Ranked horizontal bars with direct labels (name and value on each row);
/// suited to long Arabic store names. Shows the top [limit] items.
class AdminRankedBars extends StatelessWidget {
  const AdminRankedBars({
    required this.points,
    this.format,
    this.limit = 8,
    super.key,
  });

  final List<ChartPoint> points;
  final String Function(num value)? format;
  final int limit;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fmt = format ?? (v) => formatNumber(v.round());
    final sorted = [...points]..sort((a, b) => b.value.compareTo(a.value));
    final shown = sorted.take(limit).toList();
    final maxValue = shown.isEmpty ? 1 : math.max(1, shown.first.value);
    return Column(
      mainAxisAlignment: MainAxisAlignment.start,
      children: [
        for (final point in shown)
          Tooltip(
            message: '${point.label}: ${fmt(point.value)}',
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    Expanded(
                      child: Text(point.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.text.bodyMedium),
                    ),
                    Text(fmt(point.value),
                        style: context.text.labelLarge?.copyWith(
                            fontFeatures: const [
                              FontFeature.tabularFigures()
                            ])),
                  ]),
                  const SizedBox(height: 6),
                  LayoutBuilder(builder: (context, constraints) {
                    final fraction = (point.value / maxValue).clamp(0, 1);
                    return Stack(children: [
                      Container(
                        height: 8,
                        decoration: BoxDecoration(
                          color: p.neutralSoft,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      Container(
                        height: 8,
                        width: math.max(point.value > 0 ? 4 : 0,
                            constraints.maxWidth * fraction.toDouble()),
                        decoration: BoxDecoration(
                          color: p.chart,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ]);
                  }),
                ],
              ),
            ),
          ),
        if (sorted.length > shown.length)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('و${sorted.length - shown.length} أخرى',
                style: context.text.bodySmall),
          ),
      ],
    );
  }
}
