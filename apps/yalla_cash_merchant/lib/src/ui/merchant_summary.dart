import 'package:flutter/material.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';

// Shared figures of the Merchant app, in one quiet panel: what the numbers
// cover, the commission due as the single large figure, then the secondary
// numbers in one row separated by hairlines. No nested boxes, no gradients.

/// "6.7%" / "5%" (no trailing ".0").
String formatRate(double rate) {
  final fixed = rate.toStringAsFixed(2);
  final trimmed = fixed.replaceFirst(RegExp(r'\.?0+$'), '');
  return '$trimmed%';
}

const _tabular = [FontFeature.tabularFigures()];

/// The summary panel: context line, primary figure, metric row.
class MerchantSummaryPanel extends StatelessWidget {
  const MerchantSummaryPanel({
    required this.title,
    required this.label,
    required this.amountSyp,
    required this.metrics,
    this.detail,
    super.key,
  });

  /// What the figures cover ("العمليات غير المسوّاة").
  final String title;
  final String? detail;

  /// Label of the primary figure ("العمولة المستحقة").
  final String label;
  final int amountSyp;
  final List<MetricTile> metrics;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final muted = dark ? Colors.white70 : YcBrand.inkMuted;
    return Container(
      key: const Key('merchant-summary'),
      decoration: BoxDecoration(
        color: dark ? YcBrand.darkSurface : Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: dark ? YcBrand.darkLine : YcBrand.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // One line when both fit, otherwise the date goes below.
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 16,
                    runSpacing: 2,
                    children: [
                      Text(
                        title,
                        key: const Key('summary-context'),
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: muted,
                        ),
                      ),
                      if (detail != null)
                        Text(
                          detail!,
                          key: const Key('summary-context-detail'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: muted,
                            fontFeatures: _tabular,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        formatNumber(amountSyp),
                        key: const Key('summary-commission'),
                        style: TextStyle(
                          color: accentColor(context),
                          fontSize: 40,
                          height: 1.15,
                          fontWeight: FontWeight.w800,
                          fontFeatures: _tabular,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'ل.س',
                        style: TextStyle(
                          color: accentColor(context),
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: dark ? YcBrand.darkLine : YcBrand.line),
          // 10 + the cells' own 10 lines the numbers up with the heading.
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, metric) in metrics.indexed) ...[
                      if (i > 0)
                        VerticalDivider(
                          width: 1,
                          indent: 14,
                          endIndent: 14,
                          color: dark ? YcBrand.darkLine : YcBrand.line,
                        ),
                      Expanded(child: metric),
                    ],
                  ],
                ),
              )),
        ],
      ),
    );
  }
}

/// One secondary figure inside [MerchantSummaryPanel]'s bottom row.
class MetricTile extends StatelessWidget {
  const MetricTile({
    required this.label,
    required this.value,
    this.unit,
    super.key,
  });

  final String label;
  final String value;
  final String? unit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final muted = dark ? Colors.white70 : YcBrand.inkMuted;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              label,
              maxLines: 1,
              style: theme.textTheme.labelMedium?.copyWith(
                color: muted,
                fontWeight: FontWeight.w400,
              ),
            ),
          ),
          const SizedBox(height: 4),
          // Fixed line height: every cell is the same height even when a
          // long value is scaled down to fit.
          SizedBox(
            height: 24,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(
                    text: value,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: theme.colorScheme.onSurface,
                      fontFeatures: _tabular,
                    ),
                  ),
                  if (unit != null)
                    TextSpan(
                      text: ' $unit',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w400,
                        color: muted,
                      ),
                    ),
                ]),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Brand blue readable on the current background (deep blue on light,
/// bright blue on dark).
Color accentColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? YallaColors.primary
        : YallaColors.primaryStrong;
