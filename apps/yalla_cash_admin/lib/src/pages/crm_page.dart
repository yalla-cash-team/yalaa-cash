part of '../admin_app.dart';

// ---------------------------------------------------------------------------
// CRM: purchase segments, a server-paged customer list, possible duplicate
// accounts (report only) and the segment thresholds.
// ---------------------------------------------------------------------------

AdminTone _segmentTone(String key) => switch (key) {
      CrmSegment.high => AdminTone.success,
      CrmSegment.low => AdminTone.info,
      CrmSegment.declining => AdminTone.warning,
      _ => AdminTone.neutral,
    };

IconData _segmentIcon(String key) => switch (key) {
      CrmSegment.high => Icons.trending_up_rounded,
      CrmSegment.low => Icons.shopping_bag_outlined,
      CrmSegment.declining => Icons.trending_down_rounded,
      _ => Icons.person_off_outlined,
    };

String _authLabel(String method) => switch (method) {
      'google' => 'Google',
      'facebook' => 'Facebook',
      'phone' => 'الهاتف',
      _ => method,
    };

/// Opens the campaign composer with [segments] as the audience.
void openSegmentCampaign(BuildContext context, List<String> segments) {
  final location = '${AdminSection.campaigns.path}?segments=${segments.join(',')}';
  final router = GoRouter.maybeOf(context);
  if (router != null) {
    router.go(location);
  }
}

class CrmAdmin extends StatefulWidget {
  const CrmAdmin({super.key});

  @override
  State<CrmAdmin> createState() => _CrmAdminState();
}

class _CrmAdminState extends State<CrmAdmin> {
  var _tab = 0;
  String? _segment;
  String? _authMethod;
  var _query = '';
  var _sort = 'createdAt';
  var _ascending = false;
  var _page = 1;
  var _segmentsVersion = 0;
  final _search = TextEditingController();

  static const _sorts = {
    'createdAt': 'تاريخ التسجيل',
    'lastPurchaseAt': 'آخر عملية شراء',
    'totalAmountSyp': 'إجمالي المشتريات',
    'totalCount': 'عدد العمليات',
    'pointsBalance': 'رصيد النقاط',
    'name': 'الاسم',
  };

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _setSegment(String? key) => setState(() {
        _segment = key;
        _page = 1;
      });

  @override
  Widget build(BuildContext context) {
    final state = AdminScope.of(context).state;
    final canSettings = state.access?.can(AdminPermissions.settingsManage) ?? true;
    return AdminPage(spacing: AdminSpace.lg, children: [
      PageHeader(
        title: 'شرائح العملاء',
        subtitle: 'تصنيف العملاء حسب عمليات الشراء المسجلة خلال فترة التقييم',
        actions: [
          if (canSettings)
            OutlinedButton.icon(
              key: const Key('crm-settings'),
              onPressed: () async {
                final saved = await showDialog<bool>(
                  context: context,
                  builder: (_) => const _ThresholdsDialog(),
                );
                if (saved == true) setState(() => _segmentsVersion++);
              },
              icon: const Icon(Icons.tune_rounded, size: 18),
              label: const Text('معايير التصنيف'),
            ),
        ],
      ),
      const AdminBanner(
        icon: Icons.info_outline_rounded,
        message: 'تعتمد الشرائح على عمليات الشراء المسجلة فقط. '
            'الاقتراب الجغرافي من المتجر لا يُحتسب زيارة ولا شراء.',
      ),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 0, icon: Icon(Icons.groups_2_outlined), label: Text('الشرائح والعملاء')),
            ButtonSegment(value: 1, icon: Icon(Icons.content_copy_outlined), label: Text('حسابات مكررة محتملة')),
          ],
          selected: {_tab},
          onSelectionChanged: (v) => setState(() => _tab = v.first),
        ),
      ),
      if (_tab == 0) ...[
        PlatformLoader<CrmSegments>(
          key: const Key('crm-segments'),
          reloadKey: _segmentsVersion,
          load: (api) => api.crmSegments(),
          builder: (context, data, _) => _SegmentCards(
            data: data,
            selected: _segment,
            onSelect: _setSegment,
            canNotify: state.access?.can(AdminPermissions.notificationsSend) ?? true,
          ),
        ),
        _filters(context),
        PlatformLoader<PlatformPage<CrmCustomer>>(
          key: const Key('crm-customers'),
          reloadKey: (_segment, _authMethod, _query, _sort, _ascending, _page, _segmentsVersion),
          load: (api) => api.crmCustomers(
            segment: _segment,
            authMethod: _authMethod,
            q: _query,
            sort: _sort,
            ascending: _ascending,
            page: _page,
          ),
          builder: (context, page, _) => _customerTable(context, page),
        ),
      ] else
        const _DuplicatesView(),
    ]);
  }

  Widget _filters(BuildContext context) => Wrap(
        spacing: AdminSpace.md,
        runSpacing: AdminSpace.md,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 300,
            child: TextField(
              key: const Key('crm-search'),
              controller: _search,
              textInputAction: TextInputAction.search,
              onSubmitted: (v) => setState(() {
                _query = v.trim();
                _page = 1;
              }),
              decoration: InputDecoration(
                hintText: 'بحث بالاسم أو الهاتف (Enter)',
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'مسح',
                        icon: const Icon(Icons.close_rounded, size: 18),
                        onPressed: () => setState(() {
                          _search.clear();
                          _query = '';
                          _page = 1;
                        }),
                      ),
              ),
            ),
          ),
          DropdownButton<String?>(
            key: const Key('crm-segment-filter'),
            value: _segment,
            hint: const Text('كل الشرائح'),
            items: [
              const DropdownMenuItem(value: null, child: Text('كل الشرائح')),
              for (final key in CrmSegment.all) DropdownMenuItem(value: key, child: Text(CrmSegment.label(key))),
            ],
            onChanged: _setSegment,
          ),
          DropdownButton<String?>(
            value: _authMethod,
            hint: const Text('كل طرق الدخول'),
            items: const [
              DropdownMenuItem(value: null, child: Text('كل طرق الدخول')),
              DropdownMenuItem(value: 'phone', child: Text('الهاتف')),
              DropdownMenuItem(value: 'google', child: Text('Google')),
              DropdownMenuItem(value: 'facebook', child: Text('Facebook')),
            ],
            onChanged: (v) => setState(() {
              _authMethod = v;
              _page = 1;
            }),
          ),
          DropdownButton<String>(
            key: const Key('crm-sort'),
            value: _sort,
            items: [
              for (final e in _sorts.entries) DropdownMenuItem(value: e.key, child: Text('ترتيب: ${e.value}')),
            ],
            onChanged: (v) => setState(() {
              _sort = v ?? _sort;
              _page = 1;
            }),
          ),
          IconButton(
            tooltip: _ascending ? 'تصاعدي' : 'تنازلي',
            onPressed: () => setState(() {
              _ascending = !_ascending;
              _page = 1;
            }),
            icon: Icon(_ascending ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded),
          ),
        ],
      );

  Widget _customerTable(BuildContext context, PlatformPage<CrmCustomer> page) =>
      AdminDataTable<CrmCustomer>(
        title: 'العملاء',
        subtitle: _segment == null ? 'كل العملاء' : 'شريحة: ${CrmSegment.label(_segment!)}',
        rows: page.items,
        rowKey: (c) => Key('crm-row-${c.id}'),
        emptyTitle: 'لا يوجد عملاء مطابقون',
        emptyIcon: Icons.person_search_outlined,
        serverPaging: (
          page: page.page,
          pageCount: page.pageCount,
          total: page.total,
          onPage: (p) => setState(() => _page = p),
        ),
        onRowTap: (c) => openAdminLocation(context, '/customers/${c.id}'),
        columns: [
          AdminColumn(
            label: 'العميل',
            flex: 3,
            cell: (context, c) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CellText(c.name, bold: true),
                if (c.phone != null)
                  Text(c.phone!, textDirection: TextDirection.ltr, style: context.text.bodySmall),
              ],
            ),
          ),
          AdminColumn(
            label: 'الشريحة',
            cell: (context, c) => Wrap(spacing: 4, runSpacing: 4, children: [
              StatusBadge(CrmSegment.label(c.segment), tone: _segmentTone(c.segment)),
              if (c.declining) StatusBadge(CrmSegment.label(CrmSegment.declining), tone: AdminTone.warning),
            ]),
          ),
          AdminColumn(
            label: 'عمليات الفترة',
            numeric: true,
            cell: (context, c) => CellText('${formatNumber(c.currentCount)} (السابقة ${formatNumber(c.previousCount)})'),
          ),
          AdminColumn(
            label: 'إجمالي المشتريات',
            numeric: true,
            cell: (context, c) => CellText(sypLabel(c.totalAmountSyp)),
          ),
          AdminColumn(
            label: 'آخر شراء',
            mobile: false,
            cell: (context, c) => CellText(dateLabel(c.lastPurchaseAt)),
          ),
          AdminColumn(
            label: 'النقاط',
            numeric: true,
            cell: (context, c) => CellText(formatNumber(c.pointsBalance)),
          ),
          AdminColumn(
            label: 'الدخول',
            mobile: false,
            cell: (context, c) => CellText(_authLabel(c.authMethod)),
          ),
        ],
      );
}

class _SegmentCards extends StatelessWidget {
  const _SegmentCards({
    required this.data,
    required this.selected,
    required this.onSelect,
    required this.canNotify,
  });

  final CrmSegments data;
  final String? selected;
  final ValueChanged<String?> onSelect;
  final bool canNotify;

  @override
  Widget build(BuildContext context) {
    final t = data.thresholds;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StatGrid(children: [
          for (final s in data.withDeclining)
            StatCard(
              key: Key('segment-${s.key}'),
              label: CrmSegment.label(s.key),
              value: formatNumber(s.count),
              icon: _segmentIcon(s.key),
              tone: selected == s.key ? AdminTone.info : _segmentTone(s.key),
              caption: s.key == CrmSegment.never
                  ? 'من أصل ${formatNumber(data.totalCustomers)} عميل'
                  : '${formatNumber(s.purchaseCount)} عملية • ${sypLabel(s.purchaseAmountSyp)}',
              onTap: () => onSelect(selected == s.key ? null : s.key),
            ),
        ]),
        const SizedBox(height: AdminSpace.sm),
        Text(
          'فترة التقييم ${t.evaluationDays} يوماً'
          '${data.from == null ? '' : ' (${dateLabel(data.from)} – ${dateLabel(data.to)})'}. '
          'شراء مرتفع: ${t.highFrequencyMinPurchases} عمليات أو أكثر. '
          'متراجع: انخفاض ${t.declineDropPercent}% أو أكثر عن الفترة السابقة '
          '(بحد أدنى ${t.declineMinPreviousPurchases} عملية سابقة).',
          style: context.text.bodySmall?.copyWith(color: context.palette.textSecondary),
        ),
        if (canNotify) ...[
          const SizedBox(height: AdminSpace.md),
          Wrap(
            spacing: AdminSpace.sm,
            runSpacing: AdminSpace.sm,
            children: [
              for (final s in data.withDeclining)
                OutlinedButton.icon(
                  key: Key('notify-segment-${s.key}'),
                  onPressed: s.count == 0 ? null : () => openSegmentCampaign(context, [s.key]),
                  icon: const Icon(Icons.send_outlined, size: 16),
                  label: Text('إشعار: ${CrmSegment.label(s.key)}'),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _DuplicatesView extends StatelessWidget {
  const _DuplicatesView();

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AdminBanner(
            tone: AdminTone.warning,
            icon: Icons.report_outlined,
            message: 'تقرير للمراجعة فقط: لا يُدمج أي حساب ولا يُحذف تلقائياً. '
                'تحقق من كل حالة قبل أي إجراء.',
          ),
          const SizedBox(height: AdminSpace.lg),
          PlatformLoader<List<DuplicateGroup>>(
            key: const Key('crm-duplicates'),
            load: (api) => api.crmDuplicates(),
            builder: (context, groups, _) => groups.isEmpty
                ? const Card(
                    child: AdminEmptyState(
                      icon: Icons.verified_user_outlined,
                      title: 'لا توجد حسابات مكررة محتملة',
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final g in groups) ...[
                        AdminDataTable<DuplicateCustomer>(
                          title: g.reasonLabel,
                          subtitle: '${g.customers.length} حسابات',
                          rows: g.customers,
                          pageSize: 10,
                          onRowTap: (c) => openAdminLocation(context, '/customers/${c.id}'),
                          columns: [
                            AdminColumn(label: 'الاسم', flex: 3, cell: (context, c) => CellText(c.name, bold: true)),
                            AdminColumn(
                              label: 'الهاتف / البريد',
                              flex: 3,
                              cell: (context, c) => Text(c.phone ?? c.email ?? '—', textDirection: TextDirection.ltr),
                            ),
                            AdminColumn(label: 'الدخول', cell: (context, c) => CellText(_authLabel(c.authMethod))),
                            AdminColumn(label: 'التسجيل', mobile: false, cell: (context, c) => CellText(dateLabel(c.createdAt))),
                            AdminColumn(
                                label: 'العمليات', numeric: true, cell: (context, c) => CellText(formatNumber(c.purchaseCount))),
                            AdminColumn(
                                label: 'النقاط', numeric: true, cell: (context, c) => CellText(formatNumber(c.pointsBalance))),
                          ],
                        ),
                        const SizedBox(height: AdminSpace.lg),
                      ],
                    ],
                  ),
          ),
        ],
      );
}

class _ThresholdsDialog extends StatefulWidget {
  const _ThresholdsDialog();

  @override
  State<_ThresholdsDialog> createState() => _ThresholdsDialogState();
}

class _ThresholdsDialogState extends State<_ThresholdsDialog> {
  InsightThresholds? _value;
  Object? _error;
  var _saving = false;
  final _fields = <String, TextEditingController>{};

  static const _labels = <String, (String, int, int)>{
    'evaluationDays': ('فترة التقييم (أيام)', 7, 730),
    'highFrequencyMinPurchases': ('حد الشراء المرتفع (عمليات)', 2, 1000),
    'declineMinPreviousPurchases': ('حد أدنى لعمليات الفترة السابقة', 1, 1000),
    'declineDropPercent': ('نسبة التراجع (%)', 1, 100),
    'duplicateWindowMinutes': ('نافذة العمليات المكررة (دقائق)', 1, 1440),
    'burstCount': ('عدد العمليات المتتالية', 2, 1000),
    'burstWindowMinutes': ('نافذة العمليات المتتالية (دقائق)', 1, 10080),
    'conversionWindowDays': ('نافذة احتساب التحويل (أيام)', 1, 90),
    'largePurchaseSyp': ('تنبيه الشراء الكبير (ل.س، فارغ = متوقف)', 1, 1000000000000),
  };

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_value == null && _error == null) unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final value = await platformApiOf(context).insightSettings();
      final json = value.toJson();
      for (final key in _labels.keys) {
        _fields[key] = TextEditingController(text: json[key]?.toString() ?? '');
      }
      if (mounted) setState(() => _value = value);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  String? _invalid() {
    for (final e in _labels.entries) {
      final text = _fields[e.key]!.text.trim();
      if (e.key == 'largePurchaseSyp' && text.isEmpty) continue;
      final n = int.tryParse(text);
      if (n == null || n < e.value.$2 || n > e.value.$3) {
        return '${e.value.$1}: من ${e.value.$2} إلى ${e.value.$3}';
      }
    }
    return null;
  }

  Future<void> _save() async {
    final problem = _invalid();
    if (problem != null) {
      setState(() => _error = YallaCashFailure(message: problem, statusCode: 400));
      return;
    }
    int f(String k) => int.parse(_fields[k]!.text.trim());
    final large = _fields['largePurchaseSyp']!.text.trim();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await platformApiOf(context).updateInsightSettings(InsightThresholds(
        evaluationDays: f('evaluationDays'),
        highFrequencyMinPurchases: f('highFrequencyMinPurchases'),
        declineMinPreviousPurchases: f('declineMinPreviousPurchases'),
        declineDropPercent: f('declineDropPercent'),
        duplicateWindowMinutes: f('duplicateWindowMinutes'),
        burstCount: f('burstCount'),
        burstWindowMinutes: f('burstWindowMinutes'),
        conversionWindowDays: f('conversionWindowDays'),
        largePurchaseSyp: large.isEmpty ? null : int.parse(large),
      ));
      if (mounted) Navigator.pop(context, true);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AdminThemed(
        child: AlertDialog(
          key: const Key('thresholds-dialog'),
          title: const Text('معايير التصنيف والتنبيهات'),
          content: SizedBox(
            width: 460,
            child: _value == null && _error == null
                ? const AdminSkeleton(rows: 6)
                : SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: AdminSpace.md),
                            child: AdminBanner(
                              tone: AdminTone.danger,
                              message: _error is YallaCashFailure && (_error! as YallaCashFailure).statusCode == 400
                                  ? (_error! as YallaCashFailure).message
                                  : platformErrorMessage(_error!),
                            ),
                          ),
                        if (_value != null)
                          for (final e in _labels.entries)
                            Padding(
                              padding: const EdgeInsets.only(bottom: AdminSpace.md),
                              child: TextField(
                                key: Key('threshold-${e.key}'),
                                controller: _fields[e.key],
                                keyboardType: TextInputType.number,
                                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                                decoration: InputDecoration(labelText: e.value.$1),
                              ),
                            ),
                        Text(
                          'تُطبَّق المعايير على التقارير والشرائح فوراً، ولا تغيّر أي رصيد أو عملية.',
                          style: context.text.bodySmall,
                        ),
                      ],
                    ),
                  ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
            FilledButton(
              key: const Key('thresholds-save'),
              onPressed: _value == null || _saving ? null : _save,
              child: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ'),
            ),
          ],
        ),
      );
}
