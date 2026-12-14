part of '../admin_app.dart';

String _syp(int value) => '${formatNumber(value)} ل.س';

String _monthKey(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}';

String _monthLabel(String key) {
  final parts = key.split('-');
  return '${parts[1]}/${parts[0]}';
}

/// The last [count] calendar months ending with the month of [now].
List<String> _recentMonths(DateTime now, int count) => [
      for (var i = count - 1; i >= 0; i--)
        _monthKey(DateTime(now.year, now.month - i, 1)),
    ];

class AdminOverview extends StatefulWidget {
  const AdminOverview({required this.state, this.cubit, super.key});

  final AdminAppState state;

  /// Used for the monthly settlement history chart; optional so the page
  /// can be shown without it.
  final AdminAppCubit? cubit;

  @override
  State<AdminOverview> createState() => _AdminOverviewState();
}

class _AdminOverviewState extends State<AdminOverview> {
  Future<List<MonthlySettlementRecord>>? _history;

  AdminAppCubit? get _cubit =>
      widget.cubit ?? AdminScope.maybeOf(context)?.cubit;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _history ??= _cubit?.listMonthlySettlementHistory();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final overview = state.overview;
    final header = const PageHeader(
        title: 'نظرة عامة', subtitle: 'ملخص أداء منصة يلا كاش');

    if (overview == null) {
      final failed = state.status == LoadStatus.failure;
      return AdminPage(
        key: const ValueKey('admin-overview'),
        children: [
          header,
          if (failed)
            SectionCard(
              child: AdminErrorState(
                message: state.failure?.message ?? 'حدث خطأ غير متوقع.',
                onRetry: _cubit == null ? null : () => _cubit!.refresh(),
              ),
            )
          else ...[
            StatGrid(children: [
              for (var i = 0; i < 4; i++)
                const Card(child: SizedBox(height: 128, child: AdminSkeleton(rows: 2))),
            ]),
            const SizedBox(height: AdminSpace.lg),
            const SectionCard(child: AdminSkeleton(rows: 6)),
          ],
        ],
      );
    }

    final pendingProducts = state.productRedemptions
        .where((r) => r.status == RedemptionStatus.pending)
        .length;
    void go(AdminSection section) {
      if (GoRouter.maybeOf(context) != null) context.go(section.path);
    }

    return AdminPage(
      key: const ValueKey('admin-overview'),
      children: [
        header,
        StatGrid(children: [
          StatCard(
            label: 'المستخدمون',
            value: formatNumber(overview.customers),
            icon: Icons.people_alt_outlined,
            caption: 'حسابات الزبائن المسجلة',
            onTap: () => go(AdminSection.customers),
          ),
          StatCard(
            label: 'المبيعات المسجلة',
            value: _syp(overview.totalSalesSyp),
            icon: Icons.receipt_long_outlined,
            caption: '${formatNumber(overview.transactions)} عملية مسجلة',
          ),
          StatCard(
            label: 'دخل المنصة',
            value: _syp(overview.platformRevenueSyp),
            icon: Icons.trending_up_rounded,
            tone: AdminTone.success,
            caption: 'من كل العمليات المسجلة',
          ),
          StatCard(
            label: 'طلبات كاش معلقة',
            value: formatNumber(overview.pendingCashRequests),
            icon: Icons.payments_outlined,
            tone: overview.pendingCashRequests > 0
                ? AdminTone.warning
                : AdminTone.neutral,
            caption: 'بانتظار التسليم أو الرفض',
            onTap: () => go(AdminSection.cashRequests),
          ),
        ]),
        const SizedBox(height: AdminSpace.lg),
        StatGrid(children: [
          StatCard(
            label: 'المحلات النشطة',
            value: formatNumber(overview.activeStores),
            icon: Icons.storefront_outlined,
            tone: AdminTone.neutral,
            onTap: () => go(AdminSection.stores),
          ),
          StatCard(
            label: 'إجمالي العمولات',
            value: _syp(overview.commissionDueSyp),
            icon: Icons.percent_rounded,
            tone: AdminTone.neutral,
            caption: 'مجموع عمولات العمليات المسجلة',
          ),
          StatCard(
            label: 'طلبات منتجات معلقة',
            value: formatNumber(pendingProducts),
            icon: Icons.card_giftcard_outlined,
            tone: pendingProducts > 0 ? AdminTone.warning : AdminTone.neutral,
            onTap: () => go(AdminSection.productRedemptions),
          ),
          StatCard(
            label: 'طلبات حذف الحساب',
            value: formatNumber(state.deletionRequests.length),
            icon: Icons.person_remove_outlined,
            tone: state.deletionRequests.isNotEmpty
                ? AdminTone.warning
                : AdminTone.neutral,
            caption: 'تُنفَّذ خلال 30 يوماً',
            onTap: () => go(AdminSection.customers),
          ),
        ]),
        const SizedBox(height: AdminSpace.xl),
        _ChartsRow(state: state, history: _history),
        const SizedBox(height: AdminSpace.xl),
        AdminDataTable<LoyaltyTransaction>(
          title: 'آخر العمليات',
          subtitle: 'أحدث ${state.recentTransactions.length} عمليات مسجلة',
          rows: state.recentTransactions,
          emptyTitle: 'لا توجد عمليات بعد',
          emptyIcon: Icons.receipt_long_outlined,
          pageSize: 10,
          initialSort: 4,
          onRowTap: (tx) => openAdminLocation(context, '/customers/${tx.customerId}'),
          columns: [
            AdminColumn(
              label: 'المحل',
              flex: 3,
              sortValue: (tx) => tx.storeName,
              cell: (context, tx) => CellText(tx.storeName, bold: true),
            ),
            AdminColumn(
              label: 'الزبون',
              flex: 3,
              cell: (context, tx) => CellText(
                  _customerName(state, tx.customerId, tx.customerName)),
            ),
            AdminColumn(
              label: 'الفاتورة',
              flex: 2,
              numeric: true,
              sortValue: (tx) => tx.amountSyp,
              cell: (context, tx) => CellText(_syp(tx.amountSyp)),
            ),
            AdminColumn(
              label: 'النقاط',
              flex: 2,
              numeric: true,
              sortValue: (tx) => tx.customerPointsEarned,
              cell: (context, tx) =>
                  CellText('+${formatNumber(tx.customerPointsEarned)}'),
            ),
            AdminColumn(
              label: 'التاريخ',
              flex: 2,
              sortValue: (tx) => tx.createdAt,
              cell: (context, tx) =>
                  CellText(formatDate(tx.createdAt), muted: true),
            ),
          ],
        ),
      ],
    );
  }
}

String _customerName(AdminAppState state, String id, String? name) {
  if (name != null && name.trim().isNotEmpty) return name;
  return state.customers.where((c) => c.id == id).firstOrNull?.name ??
      'زبون غير مُدرج';
}

class _ChartsRow extends StatelessWidget {
  const _ChartsRow({required this.state, required this.history});

  final AdminAppState state;
  final Future<List<MonthlySettlementRecord>>? history;

  @override
  Widget build(BuildContext context) {
    final storeSales = [
      for (final s in state.settlements)
        (label: s.storeName, value: s.totalSalesSyp),
    ];
    final now = DateTime.now();
    final months = _recentMonths(now, 12);
    final joined = {for (final m in months) m: 0};
    for (final customer in state.customers) {
      final key = _monthKey(customer.createdAt);
      if (joined.containsKey(key)) joined[key] = joined[key]! + 1;
    }
    final joinedPoints = [
      for (final m in months) (label: _monthLabel(m), value: joined[m]!),
    ];

    final sales = ChartCard(
      title: 'المبيعات غير المسوّاة حسب المحل',
      subtitle: 'منذ آخر تسوية لكل محل',
      valueLabel: 'المبيعات',
      points: storeSales,
      format: (v) => _syp(v.round()),
      height: 300,
      chart: AdminRankedBars(points: storeSales, format: (v) => _syp(v.round())),
    );
    final customers = ChartCard(
      title: 'الزبائن الحاليون حسب شهر التسجيل',
      subtitle: 'آخر 12 شهراً، دون الحسابات المحذوفة',
      valueLabel: 'عدد الزبائن',
      points: joinedPoints,
      chart: AdminColumnChart(points: joinedPoints),
    );
    final commission = FutureBuilder<List<MonthlySettlementRecord>>(
      future: history,
      builder: (context, snapshot) {
        if (history == null) return const SizedBox.shrink();
        if (snapshot.connectionState != ConnectionState.done) {
          return const SectionCard(
              title: 'العمولات المسوّاة شهرياً', child: AdminSkeleton(rows: 4));
        }
        final totals = <String, int>{};
        for (final record in snapshot.data ?? const <MonthlySettlementRecord>[]) {
          totals.update(record.month, (v) => v + record.commissionDueSyp,
              ifAbsent: () => record.commissionDueSyp);
        }
        final keys = totals.keys.toList()..sort();
        final recent = keys.length > 12 ? keys.sublist(keys.length - 12) : keys;
        final points = [
          for (final k in recent) (label: _monthLabel(k), value: totals[k]!),
        ];
        return ChartCard(
          title: 'العمولات المسوّاة شهرياً',
          subtitle: 'من سجل التسويات الشهرية',
          valueLabel: 'العمولة',
          points: points,
          format: (v) => _syp(v.round()),
          emptyMessage: 'لا توجد تسويات شهرية مسجلة بعد.',
          chart: AdminColumnChart(
              points: points, format: (v) => _syp(v.round())),
        );
      },
    );

    return LayoutBuilder(builder: (context, constraints) {
      if (constraints.maxWidth < 980) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            sales,
            const SizedBox(height: AdminSpace.lg),
            customers,
            const SizedBox(height: AdminSpace.lg),
            commission,
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 5, child: sales),
              const SizedBox(width: AdminSpace.lg),
              Expanded(flex: 6, child: customers),
            ],
          ),
          const SizedBox(height: AdminSpace.lg),
          commission,
        ],
      );
    });
  }
}
