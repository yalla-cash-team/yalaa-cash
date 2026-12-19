import 'package:flutter/material.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';
import 'package:yalla_cash_merchant/src/ui/merchant_summary.dart';

/// The merchant home, in the order of the daily work:
/// 1. the figures (one panel), 2. a new sale (one large button),
/// 3. recent sales (one quiet list). Linked accounts and notifications live
/// in the header menu and bell.
class MerchantDashboard extends StatelessWidget {
  const MerchantDashboard({
    required this.snapshot,
    required this.onScan,
    required this.onRefresh,
    required this.isRefreshing,
    this.errorMessage,
    this.ownOnly = false,
    super.key,
  });

  /// Cashier or employee: the server sends this account's own figures.
  final bool ownOnly;
  final MerchantWorkspaceSnapshot snapshot;
  final VoidCallback onScan;
  final VoidCallback onRefresh;
  final bool isRefreshing;
  final String? errorMessage;

  @override
  Widget build(BuildContext context) {
    final transactions = snapshot.recentTransactions;
    final summary = snapshot.summary;
    final since = summary.unsettledSince;
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final muted = dark ? Colors.white70 : YcBrand.inkMuted;

    return RefreshIndicator(
      onRefresh: () async => onRefresh(),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            key: const ValueKey('merchant-dashboard'),
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            children: [
              if (errorMessage != null) ...[
                MerchantInlineError(message: errorMessage!),
                const SizedBox(height: 12),
              ],
              MerchantSummaryPanel(
                title:
                    ownOnly ? 'عملياتك غير المسوّاة' : 'العمليات غير المسوّاة',
                detail: since == null
                    ? 'لا توجد تسوية سابقة'
                    : 'منذ آخر تسوية ${formatDate(since.toLocal())}',
                label: ownOnly ? 'عمولة عملياتك' : 'العمولة المستحقة',
                amountSyp: summary.commissionDueSyp,
                metrics: [
                  MetricTile(
                    key: const Key('metric-count'),
                    label: 'عدد العمليات',
                    value: formatNumber(summary.transactionCount),
                  ),
                  MetricTile(
                    key: const Key('metric-sales'),
                    label: 'قيمة المبيعات',
                    value: formatNumber(summary.totalSalesSyp),
                    unit: 'ل.س',
                  ),
                  MetricTile(
                    key: const Key('metric-rate'),
                    label: 'نسبة العمولة',
                    value: formatRate(snapshot.store.commissionRate),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              NewSaleButton(onPressed: onScan),
              if (ownOnly) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Icon(Icons.person_outline_rounded, size: 16, color: muted),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'تعرض هذه الصفحة العمليات التي سجّلتها بحسابك فقط.',
                        key: const Key('own-scope-note'),
                        style:
                            theme.textTheme.bodySmall?.copyWith(color: muted),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 28),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 40),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'آخر العمليات',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'تحديث',
                      onPressed: isRefreshing ? null : onRefresh,
                      icon: isRefreshing
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Icon(Icons.refresh_rounded, color: muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              if (transactions.isEmpty)
                _EmptyRecent(muted: muted)
              else
                DecoratedBox(
                  key: const Key('recent-transactions'),
                  decoration: BoxDecoration(
                    color: dark ? YcBrand.darkSurface : Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                        color: dark ? YcBrand.darkLine : YcBrand.line),
                  ),
                  child: Column(
                    children: [
                      for (final (i, transaction) in transactions.indexed) ...[
                        if (i > 0)
                          const Divider(height: 1, indent: 16, endIndent: 16),
                        _RecentTransactionRow(transaction: transaction),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The main action: large, right under the figures.
class NewSaleButton extends StatelessWidget {
  const NewSaleButton({required this.onPressed, super.key});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final background = dark ? YcBrand.sky : YcBrand.signal;
    final foreground = dark ? YcBrand.ink : Colors.white;
    return FilledButton(
      key: const Key('merchant-new-sale'),
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: background,
        foregroundColor: foreground,
        minimumSize: const Size.fromHeight(72),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: foreground.withValues(alpha: .14),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(Icons.qr_code_scanner_rounded,
                size: 24, color: foreground),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'عملية جديدة',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 2),
                Text(
                  'امسح رمز الزبون وسجّل الفاتورة',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w400,
                    color: foreground.withValues(alpha: .82),
                  ),
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_left_rounded,
              color: foreground.withValues(alpha: .8)),
        ],
      ),
    );
  }
}

class _EmptyRecent extends StatelessWidget {
  const _EmptyRecent({required this.muted});

  final Color muted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: dark ? YcBrand.darkLine : YcBrand.line),
      ),
      child: Column(
        children: [
          Icon(Icons.receipt_long_outlined, size: 30, color: muted),
          const SizedBox(height: 10),
          Text(
            'لا توجد عمليات بعد',
            style: theme.textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            'تظهر هنا كل عملية تسجّلها من زر «عملية جديدة».',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: muted),
          ),
        ],
      ),
    );
  }
}

class _RecentTransactionRow extends StatelessWidget {
  const _RecentTransactionRow({required this.transaction});

  final LoyaltyTransaction transaction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final muted = dark ? Colors.white70 : YcBrand.inkMuted;
    final name = transaction.customerName;
    final local = transaction.createdAt.toLocal();
    final time =
        '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
    const tabular = [FontFeature.tabularFigures()];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: dark ? YcBrand.darkRaised : YcBrand.mist,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(Icons.receipt_outlined,
                size: 19, color: dark ? YcBrand.sky : YcBrand.signal),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${formatNumber(transaction.amountSyp)} ل.س',
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    fontFeatures: tabular,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    '${formatDate(local)} · $time',
                    if (name != null && name.isNotEmpty) name,
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          // Large amounts or large text shrink here instead of overflowing.
          ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 112),
              child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerEnd,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        'العمولة',
                        style:
                            theme.textTheme.labelSmall?.copyWith(color: muted),
                      ),
                      Text(
                        '${formatNumber(transaction.commissionAmountSyp)} ل.س',
                        style: TextStyle(
                          color: accentColor(context),
                          fontWeight: FontWeight.w700,
                          fontFeatures: tabular,
                        ),
                      ),
                    ],
                  ))),
        ],
      ),
    );
  }
}

/// A calm inline error with an icon (used on the home and the sale steps).
class MerchantInlineError extends StatelessWidget {
  const MerchantInlineError({required this.message, super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: scheme.error.withValues(alpha: .08),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, size: 20, color: scheme.error),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: scheme.error,
                fontWeight: FontWeight.w700,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
