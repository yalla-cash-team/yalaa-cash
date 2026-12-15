part of '../../customer_app.dart';

/// The wallet: an optional balance header, a segmented tab bar
/// (العمليات / سحب الكاش / المنتجات) and the selected tab's list only.
///
/// Each tab shows its own history and nothing else; switching tabs replaces
/// the list (each tab keeps its own scroll position).
class CustomerWalletPage extends StatefulWidget {
  const CustomerWalletPage({
    required this.transactions,
    required this.customer,
    this.productRedemptions = const [],
    this.cashRequests = const [],
    this.loading = false,
    this.failed = false,
    this.onRetry,
    this.points,
    super.key,
  });

  final List<LoyaltyTransaction> transactions;
  final Customer customer;

  /// Persistent history of the customer's own digital-product redemption
  /// requests. Every request — PENDING, FULFILLED, or REJECTED — stays
  /// visible here permanently; a FULFILLED entry is only visually dimmed,
  /// never removed.
  final List<ProductRedemption> productRedemptions;

  /// The customer's cash withdrawal requests, in the order they arrive.
  final List<CashRedemptionRequest> cashRequests;

  /// The wallet data has not arrived yet. Lists show quiet placeholders
  /// instead of a false "nothing here yet" message.
  final bool loading;

  /// Loading the wallet data failed; shows a retry state.
  final bool failed;
  final VoidCallback? onRetry;

  /// The real points summary for the balance header, shown when known.
  final PointsSummary? points;

  /// Segment labels, in section order.
  static const sectionLabels = ['العمليات', 'سحب الكاش', 'المنتجات'];

  @override
  State<CustomerWalletPage> createState() => _CustomerWalletPageState();
}

class _CustomerWalletPageState extends State<CustomerWalletPage> {
  int _section = 0;

  @override
  Widget build(BuildContext context) {
    final retry = widget.onRetry;
    if (widget.failed) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(
          YcSpace.gutter,
          YcSpace.sm,
          YcSpace.gutter,
          YcSpace.xl,
        ),
        children: [
          YcErrorState(
            title: 'تعذر تحميل السجل',
            description: 'تحقق من اتصالك ثم حاول مرة أخرى.',
            onRetry: retry,
          ),
        ],
      );
    }
    final points = widget.points;

    return Column(
      children: [
        if (points != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              YcSpace.gutter,
              YcSpace.sm,
              YcSpace.gutter,
              0,
            ),
            child: YcBalanceHero(
              label: 'رصيد النقاط',
              value: points.pointsBalance,
              unit: 'نقطة',
              compact: true,
              stats: [
                YcHeroStat(
                  icon: Icons.check_circle_outline_rounded,
                  label: 'المتاح',
                  value: points.availablePoints,
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            YcSpace.gutter,
            YcSpace.sm,
            YcSpace.gutter,
            YcSpace.sm,
          ),
          child: YcSegmentedTabs(
            labels: CustomerWalletPage.sectionLabels,
            selectedIndex: _section,
            onChanged: (index) => setState(() => _section = index),
          ),
        ),
        Expanded(child: _selectedList()),
      ],
    );
  }

  /// Only the selected tab's list is built.
  Widget _selectedList() => switch (_section) {
        0 => _list<LoyaltyTransaction>(
            index: 0,
            items: widget.transactions,
            skeletonRows: 3,
            empty: const YcEmptyState(
              compact: true,
              icon: Icons.receipt_long_outlined,
              title: 'لا توجد عمليات حتى الآن',
              description: 'ستظهر هنا النقاط التي تكسبها من مشترياتك.',
            ),
            tile: (t) => _TransactionTile(transaction: t),
          ),
        1 => _list<CashRedemptionRequest>(
            index: 1,
            items: widget.cashRequests,
            skeletonRows: 2,
            empty: const YcEmptyState(
              compact: true,
              icon: Icons.payments_outlined,
              title: 'لا توجد طلبات سحب بعد',
              description: 'يمكنك طلب سحب الكاش من تبويب المتجر.',
            ),
            tile: (r) => _CashRequestTile(request: r),
          ),
        _ => _list<ProductRedemption>(
            index: 2,
            items: widget.productRedemptions,
            skeletonRows: 2,
            empty: const YcEmptyState(
              compact: true,
              icon: Icons.redeem_outlined,
              title: 'لا توجد طلبات استبدال بعد',
              description: 'يمكنك استبدال نقاطك بمنتجات رقمية من تبويب المتجر.',
            ),
            tile: (r) => _RedemptionTile(redemption: r),
          ),
      };

  /// One tab's list: placeholders while loading, a compact empty card, or
  /// the entries, built lazily.
  Widget _list<T>({
    required int index,
    required List<T> items,
    required int skeletonRows,
    required YcEmptyState empty,
    required Widget Function(T item) tile,
  }) {
    const padding = EdgeInsets.fromLTRB(
      YcSpace.gutter,
      YcSpace.xxs,
      YcSpace.gutter,
      YcSpace.xl,
    );
    final key = PageStorageKey<String>('wallet-section-$index');
    if (widget.loading || items.isEmpty) {
      return ListView(
        key: key,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: padding,
        children: [
          if (widget.loading) YcSkeleton(rows: skeletonRows) else empty,
        ],
      );
    }
    return ListView.builder(
      key: key,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: padding,
      itemCount: items.length,
      itemBuilder: (context, i) => Padding(
        padding: const EdgeInsets.only(bottom: YcSpace.xs),
        child: tile(items[i]),
      ),
    );
  }
}

/// An earned-points entry: store, date, invoice amount and the points
/// earned. Transactions carry no other status, so each one is a credit,
/// marked with the success tone and a "+" amount.
class _TransactionTile extends StatelessWidget {
  const _TransactionTile({required this.transaction});

  final LoyaltyTransaction transaction;

  @override
  Widget build(BuildContext context) => YcCard(
        padding: EdgeInsets.zero,
        child: YcListRow(
          icon: Icons.receipt_long_rounded,
          iconTone: YcTone.success,
          title: transaction.storeName,
          subtitle: '${formatDate(transaction.createdAt)} · فاتورة '
              '${formatNumber(transaction.amountSyp)} ل.س',
          // Value and unit on one line; the "+" stays before the digits in
          // right-to-left text.
          trailing: YcAmount(
            transaction.customerPointsEarned,
            unit: 'نقطة',
            signed: true,
            color: YcToneColors.of(context, YcTone.success).foreground,
          ),
        ),
      );
}

/// A cash withdrawal request: the cash amount, its date and points, and the
/// real status from the data (pending, settled or rejected).
class _CashRequestTile extends StatelessWidget {
  const _CashRequestTile({required this.request});

  final CashRedemptionRequest request;

  @override
  Widget build(BuildContext context) => YcCard(
        padding: EdgeInsets.zero,
        child: YcListRow(
          icon: Icons.payments_outlined,
          title: YcAmount.format(request.cashValueSyp, unit: 'ل.س'),
          subtitle: '${formatDate(request.createdAt)} · '
              '${formatNumber(request.pointsRequested)} نقطة',
          trailing: _cashRequestStatusChip(request.status),
        ),
      );
}

YcStatusChip _cashRequestStatusChip(CashRequestStatus status) {
  switch (status) {
    case CashRequestStatus.pending:
      return const YcStatusChip.pending('قيد المعالجة');
    case CashRequestStatus.settled:
      return const YcStatusChip.completed('تم الصرف');
    case CashRequestStatus.rejected:
      return const YcStatusChip.rejected('تم رفض الطلب');
  }
}

/// A digital-product redemption request with its status chip.
class _RedemptionTile extends StatelessWidget {
  const _RedemptionTile({required this.redemption});

  final ProductRedemption redemption;

  @override
  Widget build(BuildContext context) {
    final phone = redemption.phoneNumber;
    final tile = YcCard(
      padding: EdgeInsets.zero,
      child: YcListRow(
        icon: Icons.redeem_rounded,
        title: redemption.productName ?? 'منتج رقمي',
        subtitle: [
          formatDate(redemption.createdAt),
          if (phone != null && phone.isNotEmpty) phone,
        ].join(' · '),
        trailing: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            YcAmount(redemption.pointsCostSnapshot, unit: 'نقطة'),
            const SizedBox(height: YcSpace.xxs),
            _redemptionStatusChip(redemption.status),
          ],
        ),
      ),
    );
    // Only the completed (FULFILLED) history entry is dimmed — the
    // request is kept permanently, never removed, just visually
    // muted. PENDING/REJECTED entries render at full opacity.
    return redemption.status == RedemptionStatus.fulfilled
        ? Opacity(opacity: 0.55, child: tile)
        : tile;
  }
}

YcStatusChip _redemptionStatusChip(RedemptionStatus status) {
  final label = _productRedemptionStatusLabel(status);
  switch (status) {
    case RedemptionStatus.pending:
      return YcStatusChip.pending(label);
    case RedemptionStatus.fulfilled:
      return YcStatusChip.completed(label);
    case RedemptionStatus.rejected:
      return YcStatusChip.rejected(label);
  }
}

String _productRedemptionStatusLabel(RedemptionStatus status) {
  switch (status) {
    case RedemptionStatus.pending:
      return 'طلبك قيد المراجعة';
    case RedemptionStatus.fulfilled:
      return 'تم الاستبدال';
    case RedemptionStatus.rejected:
      return 'تم رفض الطلب';
  }
}
