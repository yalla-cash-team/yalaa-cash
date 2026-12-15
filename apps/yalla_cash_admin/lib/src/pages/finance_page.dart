part of '../admin_app.dart';

// ---------------------------------------------------------------------------
// Finance: reports, store ranking, monthly comparison, settlements, XLSX
// exports, reconciliation, review alerts and merchant settlement requests.
// Every amount is a sum of values stored on each purchase; nothing here
// recalculates commissions or changes a record.
// ---------------------------------------------------------------------------

const _reportKinds = <String, String>{
  'daily': 'تقرير يومي',
  'weekly': 'تقرير أسبوعي',
  'stores': 'ترتيب المحلات',
  'monthly': 'مقارنة شهرية',
  'settlements': 'التسويات',
  'transactions': 'كل العمليات',
  'alerts': 'التنبيهات المالية',
};

String _shortDay(String isoDay) {
  final parts = isoDay.split('-');
  return parts.length == 3 ? '${parts[2]}/${parts[1]}' : isoDay;
}

String _financeMonthLabel(String key) {
  const names = [
    'كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران',
    'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول',
  ];
  final parts = key.split('-');
  final m = parts.length == 2 ? int.tryParse(parts[1]) : null;
  return m == null || m < 1 || m > 12 ? key : '${names[m - 1]} ${parts[0]}';
}

class FinanceReportsAdmin extends StatefulWidget {
  const FinanceReportsAdmin({super.key});

  @override
  State<FinanceReportsAdmin> createState() => _FinanceReportsAdminState();
}

class _FinanceReportsAdminState extends State<FinanceReportsAdmin> {
  ReportPeriod _period = ReportPeriod.lastDays(30);
  var _weekly = false;
  String? _settlementStatus;
  var _months = 6;

  @override
  Widget build(BuildContext context) {
    final period = _period;
    return AdminPage(spacing: AdminSpace.lg, children: [
      PageHeader(
        title: 'التقارير المالية',
        subtitle: 'المبيعات والعمولات والتسويات من القيم المخزنة في كل عملية',
        actions: [
          PopupMenuButton<String>(
            key: const Key('finance-export'),
            tooltip: 'تصدير Excel',
            onSelected: (report) => downloadAdminReport(
              context,
              () => platformApiOf(context).financeExport(report, from: period.from, to: period.to),
            ),
            itemBuilder: (_) => [
              for (final e in _reportKinds.entries)
                PopupMenuItem(value: e.key, key: Key('export-${e.key}'), child: Text(e.value)),
            ],
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.download_rounded, size: 18),
                SizedBox(width: 6),
                Text('تصدير Excel'),
              ]),
            ),
          ),
        ],
      ),
      PeriodSelector(value: period, onChanged: (p) => setState(() => _period = p)),
      PlatformLoader<FinanceSummary>(
        key: const Key('finance-summary'),
        reloadKey: period,
        load: (api) => api.financeSummary(from: period.from, to: period.to),
        builder: (context, s, _) => StatGrid(children: [
          StatCard(
            label: 'المبيعات',
            value: sypLabel(s.totals.salesSyp),
            icon: Icons.point_of_sale_outlined,
            caption: '${formatNumber(s.totals.transactionCount)} عملية',
          ),
          StatCard(
            label: 'العمولات',
            value: sypLabel(s.totals.commissionSyp),
            icon: Icons.percent_rounded,
            caption: 'مسوّاة ${sypLabel(s.totals.settledCommissionSyp)}',
          ),
          StatCard(
            label: 'مكافآت العملاء',
            value: sypLabel(s.totals.customerRewardsSyp),
            icon: Icons.card_giftcard_outlined,
            tone: AdminTone.neutral,
            caption: '${formatNumber(s.totals.pointsIssued)} نقطة صادرة',
          ),
          StatCard(
            label: 'دخل المنصة',
            value: sypLabel(s.totals.platformIncomeSyp),
            icon: Icons.account_balance_wallet_outlined,
            tone: AdminTone.success,
          ),
          StatCard(
            label: 'مستحقات غير مسوّاة (كل الفترات)',
            value: sypLabel(s.outstandingReceivableSyp),
            icon: Icons.pending_actions_outlined,
            tone: s.outstandingReceivableSyp > 0 ? AdminTone.warning : AdminTone.neutral,
          ),
          StatCard(
            label: 'تسويات مكتملة في الفترة',
            value: formatNumber(s.settlementsCompletedCount),
            icon: Icons.task_alt_rounded,
            tone: AdminTone.neutral,
            caption: 'عمولة ${sypLabel(s.settlementsCompletedCommissionSyp)}',
          ),
        ]),
      ),
      Row(children: [
        const Spacer(),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('يومي')),
            ButtonSegment(value: true, label: Text('أسبوعي')),
          ],
          selected: {_weekly},
          onSelectionChanged: (v) => setState(() => _weekly = v.first),
        ),
      ]),
      PlatformLoader<List<FinancePoint>>(
        key: const Key('finance-timeseries'),
        reloadKey: (period, _weekly),
        load: (api) => api.financeTimeseries(from: period.from, to: period.to, weekly: _weekly),
        builder: (context, items, _) {
          final points = [
            for (final i in items) (label: _shortDay(i.date), value: i.totals.salesSyp),
          ];
          return ChartCard(
            title: _weekly ? 'المبيعات الأسبوعية' : 'المبيعات اليومية',
            subtitle: 'بتوقيت دمشق',
            valueLabel: 'المبيعات',
            points: points,
            format: (v) => sypLabel(v.round()),
            emptyMessage: 'لا توجد عمليات في هذه الفترة.',
            chart: AdminColumnChart(points: points, format: (v) => compactNumber(v)),
          );
        },
      ),
      PlatformLoader<List<StoreFinanceRow>>(
        key: const Key('finance-stores'),
        reloadKey: period,
        load: (api) => api.financeStores(from: period.from, to: period.to),
        builder: (context, rows, _) => AdminDataTable<StoreFinanceRow>(
          title: 'ترتيب المحلات',
          subtitle: 'حسب المبيعات في الفترة المحددة',
          rows: rows,
          searchText: (r) => r.storeName,
          searchHint: 'بحث باسم المحل',
          pageSize: 10,
          onRowTap: (r) => openAdminLocation(context, '/stores/${r.storeId}'),
          columns: [
            AdminColumn(label: '#', flex: 1, numeric: true, cell: (c, r) => CellText('${r.rank}')),
            AdminColumn(
              label: 'المحل',
              flex: 3,
              cell: (c, r) => Row(children: [
                Flexible(child: CellText(r.storeName, bold: true)),
                if (!r.isActive) ...[const SizedBox(width: 6), const StatusBadge('غير نشط')],
              ]),
            ),
            AdminColumn(
                label: 'العمليات',
                numeric: true,
                sortValue: (r) => r.totals.transactionCount,
                cell: (c, r) => CellText(formatNumber(r.totals.transactionCount))),
            AdminColumn(
                label: 'المبيعات',
                numeric: true,
                sortValue: (r) => r.totals.salesSyp,
                cell: (c, r) => CellText(sypLabel(r.totals.salesSyp))),
            AdminColumn(
                label: 'العمولة',
                numeric: true,
                sortValue: (r) => r.totals.commissionSyp,
                cell: (c, r) => CellText(sypLabel(r.totals.commissionSyp))),
            AdminColumn(
                label: 'غير مسوّى',
                numeric: true,
                mobile: false,
                sortValue: (r) => r.outstandingReceivableSyp,
                cell: (c, r) => CellText(sypLabel(r.outstandingReceivableSyp))),
          ],
        ),
      ),
      Row(children: [
        Text('المقارنة الشهرية', style: context.text.titleMedium),
        const Spacer(),
        DropdownButton<int>(
          value: _months,
          items: const [
            DropdownMenuItem(value: 3, child: Text('3 أشهر')),
            DropdownMenuItem(value: 6, child: Text('6 أشهر')),
            DropdownMenuItem(value: 12, child: Text('12 شهراً')),
          ],
          onChanged: (v) => setState(() => _months = v ?? 6),
        ),
      ]),
      PlatformLoader<MonthlyComparison>(
        key: const Key('finance-monthly'),
        reloadKey: _months,
        load: (api) => api.financeMonthly(months: _months),
        builder: (context, data, _) => _MonthlyTable(data: data),
      ),
      Row(children: [
        Text('التسويات', style: context.text.titleMedium),
        const Spacer(),
        SegmentedButton<String?>(
          segments: const [
            ButtonSegment(value: null, label: Text('الكل')),
            ButtonSegment(value: 'SETTLED', label: Text('مكتملة')),
            ButtonSegment(value: 'OPEN', label: Text('مفتوحة')),
          ],
          selected: {_settlementStatus},
          onSelectionChanged: (v) => setState(() => _settlementStatus = v.first),
        ),
      ]),
      PlatformLoader<SettlementsReport>(
        key: const Key('finance-settlements'),
        reloadKey: (period, _settlementStatus),
        load: (api) => api.financeSettlements(status: _settlementStatus, from: period.from, to: period.to),
        builder: (context, report, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AdminDataTable<SettlementRow>(
              title: 'سجل التسويات',
              subtitle: 'حسب نهاية فترة التسوية',
              rows: report.items,
              searchText: (r) => r.storeName,
              pageSize: 10,
              emptyTitle: 'لا توجد تسويات في هذه الفترة',
              columns: [
                AdminColumn(label: 'المحل', flex: 3, cell: (c, r) => CellText(r.storeName, bold: true)),
                AdminColumn(
                    label: 'النوع',
                    cell: (c, r) => CellText(r.kind == 'MONTHLY' ? 'شهرية' : 'دورية')),
                AdminColumn(
                  label: 'الحالة',
                  cell: (c, r) => StatusBadge(r.isSettled ? 'مكتملة' : 'مفتوحة',
                      tone: r.isSettled ? AdminTone.success : AdminTone.warning),
                ),
                AdminColumn(
                    label: 'الفترة',
                    flex: 3,
                    mobile: false,
                    cell: (c, r) => CellText('${dateLabel(r.periodStart)} – ${dateLabel(r.periodEnd)}')),
                AdminColumn(
                    label: 'المبيعات', numeric: true, cell: (c, r) => CellText(sypLabel(r.salesSyp))),
                AdminColumn(
                    label: 'العمولة', numeric: true, cell: (c, r) => CellText(sypLabel(r.commissionSyp))),
                AdminColumn(label: 'تاريخ التسوية', mobile: false, cell: (c, r) => CellText(dateLabel(r.settledAt))),
              ],
            ),
            const SizedBox(height: AdminSpace.lg),
            AdminDataTable<OutstandingStore>(
              title: 'مستحقات غير مسوّاة حسب المحل',
              subtitle: 'كل العمليات غير المشمولة بتسوية مكتملة',
              rows: report.outstandingByStore,
              pageSize: 10,
              emptyTitle: 'لا توجد مستحقات غير مسوّاة',
              emptyIcon: Icons.verified_outlined,
              columns: [
                AdminColumn(label: 'المحل', flex: 3, cell: (c, r) => CellText(r.storeName, bold: true)),
                AdminColumn(
                    label: 'العمولة المستحقة',
                    numeric: true,
                    sortValue: (r) => r.outstandingReceivableSyp,
                    cell: (c, r) => CellText(sypLabel(r.outstandingReceivableSyp))),
              ],
            ),
          ],
        ),
      ),
    ]);
  }
}

class _MonthlyTable extends StatelessWidget {
  const _MonthlyTable({required this.data});

  final MonthlyComparison data;

  @override
  Widget build(BuildContext context) {
    final months = data.months;
    final last = months.isEmpty ? null : months.last;
    final prev = months.length < 2 ? null : months[months.length - 2];
    String change(MonthlyStoreRow row) {
      if (last == null || prev == null) return '—';
      final a = row.month(prev).salesSyp;
      final b = row.month(last).salesSyp;
      if (a == 0) return b == 0 ? '—' : 'جديد';
      final pct = ((b - a) * 100 / a).round();
      return '${pct > 0 ? '+' : ''}$pct%';
    }

    final totals = [for (final m in months) (label: _financeMonthLabel(m), value: data.total(m).salesSyp)];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ChartCard(
          title: 'مبيعات كل المحلات شهرياً',
          valueLabel: 'المبيعات',
          points: totals,
          format: (v) => sypLabel(v.round()),
          height: 220,
          chart: AdminColumnChart(points: totals, format: (v) => compactNumber(v)),
        ),
        const SizedBox(height: AdminSpace.lg),
        AdminDataTable<MonthlyStoreRow>(
          title: 'مبيعات المحلات شهرياً',
          subtitle: last == null ? null : 'التغيير: ${prev == null ? '' : _financeMonthLabel(prev)} ← ${_financeMonthLabel(last)}',
          rows: data.items,
          searchText: (r) => r.storeName,
          pageSize: 10,
          emptyTitle: 'لا توجد مبيعات في هذه الأشهر',
          columns: [
            AdminColumn(label: 'المحل', flex: 3, cell: (c, r) => CellText(r.storeName, bold: true)),
            for (final m in months.reversed.take(4).toList().reversed)
              AdminColumn(
                label: _financeMonthLabel(m),
                numeric: true,
                mobile: m == last,
                sortValue: (r) => r.month(m).salesSyp,
                cell: (c, r) => CellText(compactNumber(r.month(m).salesSyp)),
              ),
            AdminColumn(label: 'التغيير', numeric: true, cell: (c, r) => CellText(change(r))),
          ],
        ),
      ],
    );
  }
}

// ---- reconciliation and review alerts ----

class FinanceReviewAdmin extends StatefulWidget {
  const FinanceReviewAdmin({super.key});

  @override
  State<FinanceReviewAdmin> createState() => _FinanceReviewAdminState();
}

class _FinanceReviewAdminState extends State<FinanceReviewAdmin> {
  var _status = 'OPEN';
  var _page = 1;
  var _version = 0;
  var _reconcileVersion = 0;
  var _runReconcile = false;

  @override
  Widget build(BuildContext context) {
    final access = AdminScope.of(context).state.access;
    final canReview = access?.can(AdminPermissions.financeReview) ?? true;
    return AdminPage(spacing: AdminSpace.lg, children: [
      PageHeader(
        title: 'المطابقة والتنبيهات',
        subtitle: 'فحص القيم المخزنة وتنبيهات للمراجعة دون تعديل أي سجل',
        actions: [
          if (canReview)
            FilledButton.tonalIcon(
              key: const Key('alerts-scan'),
              onPressed: () async {
                AlertScanResult? result;
                final ok = await runAdminAction(
                  context,
                  () async => result = await platformApiOf(context).scanAlerts(),
                  success: 'اكتمل الفحص.',
                );
                if (!ok || !mounted) return;
                showAdminMessage(this.context,
                    'اكتمل الفحص: ${result!.findings} حالة، منها ${result!.newAlerts} تنبيه جديد.');
                setState(() => _version++);
              },
              icon: const Icon(Icons.radar_outlined, size: 18),
              label: const Text('فحص العمليات الآن'),
            ),
        ],
      ),
      SectionCard(
        title: 'المطابقة المالية',
        subtitle: 'تتحقق من أرصدة النقاط وسجلها، ومعادلة كل عملية بنسبتها المخزنة، وإجماليات التسويات.',
        trailing: FilledButton.icon(
          key: const Key('run-reconciliation'),
          onPressed: () => setState(() {
            _runReconcile = true;
            _reconcileVersion++;
          }),
          icon: const Icon(Icons.fact_check_outlined, size: 18),
          label: Text(_runReconcile ? 'إعادة الفحص' : 'تشغيل المطابقة'),
        ),
        child: !_runReconcile
            ? Text('لم يُشغَّل الفحص بعد. قد يستغرق بضع ثوانٍ مع كثرة العمليات.', style: context.text.bodySmall)
            : PlatformLoader<Reconciliation>(
                key: const Key('reconciliation'),
                reloadKey: _reconcileVersion,
                load: (api) => api.reconciliation(),
                builder: (context, r, _) => _ReconciliationView(result: r),
              ),
      ),
      Row(children: [
        Text('تنبيهات المراجعة', style: context.text.titleMedium),
        const Spacer(),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'OPEN', label: Text('مفتوحة')),
            ButtonSegment(value: 'CONFIRMED', label: Text('مؤكدة')),
            ButtonSegment(value: 'DISMISSED', label: Text('مستبعدة')),
          ],
          selected: {_status},
          onSelectionChanged: (v) => setState(() {
            _status = v.first;
            _page = 1;
          }),
        ),
      ]),
      PlatformLoader<AlertsPage>(
        key: const Key('alerts'),
        reloadKey: (_status, _page, _version),
        load: (api) => api.financialAlerts(status: _status, page: _page),
        builder: (context, data, reload) => AdminDataTable<FinancialAlert>(
          title: 'التنبيهات',
          subtitle: data.openTotal == 0 ? 'لا توجد تنبيهات مفتوحة' : '${data.openTotal} تنبيه مفتوح',
          rows: data.page.items,
          emptyTitle: 'لا توجد تنبيهات بهذه الحالة',
          emptyIcon: Icons.verified_outlined,
          serverPaging: (
            page: data.page.page,
            pageCount: data.page.pageCount,
            total: data.page.total,
            onPage: (p) => setState(() => _page = p),
          ),
          onRowTap: (a) => _review(context, a, canReview),
          columns: [
            AdminColumn(label: 'النوع', flex: 3, cell: (c, a) => CellText(financeKindLabel(a.kind), bold: true)),
            AdminColumn(
              label: 'الأهمية',
              cell: (c, a) => StatusBadge(
                  switch (a.severity) { 'high' => 'مرتفعة', 'warning' => 'متوسطة', _ => 'للعلم' },
                  tone: switch (a.severity) {
                    'high' => AdminTone.danger,
                    'warning' => AdminTone.warning,
                    _ => AdminTone.info,
                  }),
            ),
            AdminColumn(label: 'المحل', flex: 2, cell: (c, a) => CellText(a.storeName ?? '—')),
            AdminColumn(label: 'العميل', flex: 2, mobile: false, cell: (c, a) => CellText(a.customerName ?? '—')),
            AdminColumn(label: 'العمليات', numeric: true, cell: (c, a) => CellText('${a.transactionIds.length}')),
            AdminColumn(label: 'الاكتشاف', mobile: false, cell: (c, a) => CellText(dateTimeLabel(a.detectedAt))),
          ],
        ),
      ),
    ]);
  }

  Future<void> _review(BuildContext context, FinancialAlert alert, bool canReview) async {
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (_) => _AlertReviewDialog(alert: alert, canReview: canReview),
    );
    if (result == null || !context.mounted) return;
    final ok = await runAdminAction(
      context,
      () => platformApiOf(context).reviewAlert(alert.id, result.$1, note: result.$2),
      success: 'تم تحديث حالة التنبيه.',
    );
    if (ok && mounted) setState(() => _version++);
  }
}

class _ReconciliationView extends StatelessWidget {
  const _ReconciliationView({required this.result});

  final Reconciliation result;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AdminBanner(
            tone: result.isClean ? AdminTone.success : AdminTone.warning,
            icon: result.isClean ? Icons.verified_outlined : Icons.report_problem_outlined,
            message: result.isClean
                ? 'لا توجد فروقات. فُحصت ${formatNumber(result.transactionsChecked)} عملية في ${dateTimeLabel(result.checkedAt)}.'
                : 'وُجدت ${formatNumber(result.totalIssues)} حالة تحتاج مراجعة من أصل ${formatNumber(result.transactionsChecked)} عملية مفحوصة.'
                    '${result.truncated ? ' (تُعرض أول ${result.issues.length} حالة)' : ''}',
          ),
          const SizedBox(height: AdminSpace.md),
          Wrap(spacing: AdminSpace.sm, runSpacing: AdminSpace.sm, children: [
            for (final e in result.counts.entries)
              StatusBadge('${financeKindLabel(e.key)}: ${e.value}',
                  tone: e.value == 0 ? AdminTone.neutral : AdminTone.warning),
          ]),
          if (result.issues.isNotEmpty) ...[
            const SizedBox(height: AdminSpace.md),
            for (final issue in result.issues.take(50))
              ListTile(
                dense: true,
                leading: const Icon(Icons.error_outline_rounded),
                title: Text(financeKindLabel(issue.kind)),
                subtitle: Text(
                  [
                    if (issue.customerId != null) 'العميل ${issue.customerId!.substring(0, 8)}',
                    if (issue.storeId != null) 'المحل ${issue.storeId!.substring(0, 8)}',
                    if (issue.transactionIds.isNotEmpty) '${issue.transactionIds.length} عملية',
                    for (final d in issue.details.entries) '${d.key}: ${d.value}',
                  ].join(' • '),
                ),
              ),
          ],
        ],
      );
}

class _AlertReviewDialog extends StatefulWidget {
  const _AlertReviewDialog({required this.alert, required this.canReview});

  final FinancialAlert alert;
  final bool canReview;

  @override
  State<_AlertReviewDialog> createState() => _AlertReviewDialogState();
}

class _AlertReviewDialogState extends State<_AlertReviewDialog> {
  late final _note = TextEditingController(text: widget.alert.reviewNote ?? '');

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.alert;
    return AdminThemed(
      child: AlertDialog(
        key: const Key('alert-review-dialog'),
        title: Text(financeKindLabel(a.kind)),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InfoGrid(items: [
                  InfoItem('المحل', a.storeName ?? '—'),
                  InfoItem('العميل', a.customerName ?? '—'),
                  InfoItem('الاكتشاف', dateTimeLabel(a.detectedAt)),
                  InfoItem('عدد العمليات', '${a.transactionIds.length}'),
                  for (final d in a.details.entries) InfoItem(d.key, '${d.value}'),
                ]),
                const SizedBox(height: AdminSpace.md),
                const Text('التنبيه للمراجعة فقط ولا يغيّر أي عملية أو رصيد.'),
                if (widget.canReview) ...[
                  const SizedBox(height: AdminSpace.md),
                  TextField(
                    key: const Key('alert-note'),
                    controller: _note,
                    maxLength: 500,
                    decoration: const InputDecoration(labelText: 'ملاحظة المراجعة'),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('إغلاق')),
          if (widget.canReview && a.status != 'OPEN')
            TextButton(
              onPressed: () => Navigator.pop(context, ('OPEN', _note.text)),
              child: const Text('إعادة فتح'),
            ),
          if (widget.canReview && a.status != 'DISMISSED')
            OutlinedButton(
              key: const Key('alert-dismiss'),
              onPressed: () => Navigator.pop(context, ('DISMISSED', _note.text)),
              child: const Text('استبعاد'),
            ),
          if (widget.canReview && a.status != 'CONFIRMED')
            FilledButton(
              key: const Key('alert-confirm'),
              onPressed: () => Navigator.pop(context, ('CONFIRMED', _note.text)),
              child: const Text('تأكيد المشكلة'),
            ),
        ],
      ),
    );
  }
}

// ---- merchant settlement requests ----

class SettlementRequestsAdmin extends StatefulWidget {
  const SettlementRequestsAdmin({super.key});

  @override
  State<SettlementRequestsAdmin> createState() => _SettlementRequestsAdminState();
}

class _SettlementRequestsAdminState extends State<SettlementRequestsAdmin> {
  String? _status = 'PENDING';
  var _version = 0;

  @override
  Widget build(BuildContext context) {
    final access = AdminScope.of(context).state.access;
    final canSettle = access?.can(AdminPermissions.financeSettle) ?? true;
    return AdminPage(spacing: AdminSpace.lg, children: [
      const PageHeader(
        title: 'طلبات التسوية',
        subtitle: 'طلبات أصحاب المحلات لتسوية مستحقاتهم',
      ),
      const AdminBanner(
        icon: Icons.info_outline_rounded,
        message: 'معالجة الطلب لا تسجّل أي دفعة ولا تنفذ التسوية. '
            'التسوية تبقى إجراءً منفصلاً من صفحة المحل أو التحاسب، ويُغلق الطلب المفتوح تلقائياً عند تنفيذها.',
      ),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: SegmentedButton<String?>(
          segments: const [
            ButtonSegment(value: 'PENDING', label: Text('قيد المراجعة')),
            ButtonSegment(value: 'RESOLVED', label: Text('تمت معالجتها')),
            ButtonSegment(value: 'DECLINED', label: Text('مرفوضة')),
            ButtonSegment(value: null, label: Text('الكل')),
          ],
          selected: {_status},
          onSelectionChanged: (v) => setState(() => _status = v.first),
        ),
      ),
      PlatformLoader<List<SettlementRequest>>(
        key: const Key('settlement-requests'),
        reloadKey: (_status, _version),
        load: (api) => api.adminSettlementRequests(status: _status),
        builder: (context, rows, _) => AdminDataTable<SettlementRequest>(
          rows: rows,
          searchText: (r) => '${r.storeName ?? ''} ${r.requestedByLabel ?? ''}',
          searchHint: 'بحث باسم المحل',
          emptyTitle: 'لا توجد طلبات',
          emptyIcon: Icons.request_quote_outlined,
          rowKey: (r) => Key('settlement-request-${r.id}'),
          columns: [
            AdminColumn(label: 'المحل', flex: 3, cell: (c, r) => CellText(r.storeName ?? '—', bold: true)),
            AdminColumn(label: 'مقدم الطلب', flex: 2, mobile: false, cell: (c, r) => CellText(r.requestedByLabel ?? '—')),
            AdminColumn(label: 'التاريخ', cell: (c, r) => CellText(dateTimeLabel(r.createdAt))),
            AdminColumn(
                label: 'العمليات عند الطلب',
                numeric: true,
                cell: (c, r) => CellText(formatNumber(r.outstandingCount))),
            AdminColumn(
                label: 'العمولة عند الطلب',
                numeric: true,
                cell: (c, r) => CellText(sypLabel(r.outstandingCommissionSyp))),
            AdminColumn(
              label: 'الحالة',
              cell: (c, r) => StatusBadge(r.statusLabel,
                  tone: r.isPending
                      ? AdminTone.warning
                      : r.status == 'resolved'
                          ? AdminTone.success
                          : AdminTone.neutral),
            ),
            AdminColumn(
              label: '',
              flex: 2,
              cell: (c, r) => !r.isPending || !canSettle
                  ? CellText(r.adminNote ?? '', muted: true)
                  : Wrap(spacing: 6, children: [
                      TextButton(
                        key: Key('request-resolve-${r.id}'),
                        onPressed: () => _answer(context, r, true),
                        child: const Text('تمت المعالجة'),
                      ),
                      TextButton(
                        key: Key('request-decline-${r.id}'),
                        onPressed: () => _answer(context, r, false),
                        child: const Text('رفض'),
                      ),
                    ]),
            ),
          ],
        ),
      ),
    ]);
  }

  Future<void> _answer(BuildContext context, SettlementRequest r, bool resolved) async {
    final note = await askAdminReason(
      context,
      title: resolved ? 'تأكيد معالجة الطلب' : 'رفض الطلب',
      message: resolved
          ? 'سيُبلَّغ صاحب المحل بأن طلبه عولج. لن تُسجَّل أي دفعة ولن تُنفَّذ تسوية بهذا الإجراء.'
          : 'سيُبلَّغ صاحب المحل برفض الطلب مع الملاحظة.',
      confirmLabel: resolved ? 'تأكيد' : 'رفض الطلب',
      hint: 'ملاحظة لصاحب المحل (اختيارية)',
      danger: !resolved,
    );
    if (note == null || !context.mounted) return;
    final ok = await runAdminAction(
      context,
      () => platformApiOf(context).answerSettlementRequest(r.id, resolved: resolved, adminNote: note),
      success: resolved ? 'تم تسجيل معالجة الطلب.' : 'تم رفض الطلب.',
    );
    if (ok && mounted) setState(() => _version++);
  }
}
