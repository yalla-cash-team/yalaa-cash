part of '../admin_app.dart';

// ---------------------------------------------------------------------------
// Notification campaigns: audience (everyone, one customer, a place, one or
// more segments), preview with a count, send now or schedule, history with
// delivery and conversion statistics, and cancellation of scheduled sends.
// The existing "send to everyone" notifications page stays unchanged.
// ---------------------------------------------------------------------------

AdminTone _campaignTone(String status) => switch (status) {
      'SENT' => AdminTone.success,
      'PARTIAL' || 'SCHEDULED' || 'SENDING' || 'PENDING' => AdminTone.warning,
      'FAILED' => AdminTone.danger,
      _ => AdminTone.neutral,
    };

String _newIdempotencyKey() {
  final random = Random.secure();
  return List.generate(32, (_) => random.nextInt(16).toRadixString(16)).join();
}

/// `?segments=never,low` on the campaigns location (CRM "notify segment").
List<String> _presetSegments(BuildContext context) {
  final router = GoRouter.maybeOf(context);
  final raw = router?.routeInformationProvider.value.uri.queryParameters['segments'];
  if (raw == null || raw.isEmpty) return const [];
  return [for (final s in raw.split(',')) if (CrmSegment.all.contains(s)) s];
}

class CampaignsAdmin extends StatefulWidget {
  const CampaignsAdmin({super.key});

  @override
  State<CampaignsAdmin> createState() => _CampaignsAdminState();
}

class _CampaignsAdminState extends State<CampaignsAdmin> {
  String? _status;
  var _page = 1;
  var _version = 0;

  @override
  Widget build(BuildContext context) {
    final access = AdminScope.of(context).state.access;
    final canSend = access?.can(AdminPermissions.notificationsSend) ?? true;
    final canView = access?.can(AdminPermissions.notificationsView) ?? true;
    return AdminPage(spacing: AdminSpace.lg, children: [
      const PageHeader(
        title: 'حملات الإشعارات',
        subtitle: 'إشعارات موجهة لجمهور محدد، فوراً أو في موعد مجدول',
      ),
      if (canSend)
        _CampaignComposer(
          initialSegments: _presetSegments(context),
          onCreated: () => setState(() {
            _page = 1;
            _version++;
          }),
        ),
      if (canView) ...[
        Row(children: [
          Text('سجل الحملات', style: context.text.titleMedium),
          const Spacer(),
          DropdownButton<String?>(
            key: const Key('campaign-status-filter'),
            value: _status,
            items: [
              const DropdownMenuItem(value: null, child: Text('كل الحالات')),
              for (final s in ['SCHEDULED', 'SENDING', 'SENT', 'PARTIAL', 'FAILED', 'CANCELLED'])
                DropdownMenuItem(value: s, child: Text(campaignStatusLabel(s))),
            ],
            onChanged: (v) => setState(() {
              _status = v;
              _page = 1;
            }),
          ),
        ]),
        PlatformLoader<PlatformPage<Campaign>>(
          key: const Key('campaign-history'),
          reloadKey: (_status, _page, _version),
          load: (api) => api.campaigns(status: _status, page: _page),
          builder: (context, page, _) => AdminDataTable<Campaign>(
            rows: page.items,
            rowKey: (c) => Key('campaign-${c.id}'),
            emptyTitle: 'لا توجد حملات بعد',
            emptyIcon: Icons.forward_to_inbox_outlined,
            serverPaging: (
              page: page.page,
              pageCount: page.pageCount,
              total: page.total,
              onPage: (p) => setState(() => _page = p),
            ),
            onRowTap: (c) => _openDetail(context, c, canSend),
            columns: [
              AdminColumn(
                label: 'الحملة',
                flex: 4,
                cell: (context, c) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CellText(c.title, bold: true),
                    Text(c.audienceLabel, style: context.text.bodySmall),
                  ],
                ),
              ),
              AdminColumn(
                label: 'الحالة',
                cell: (context, c) => StatusBadge(c.statusLabel, tone: _campaignTone(c.status)),
              ),
              AdminColumn(
                label: 'الموعد',
                flex: 2,
                mobile: false,
                cell: (context, c) => CellText(dateTimeLabel(c.scheduledAt ?? c.createdAt)),
              ),
              AdminColumn(label: 'المستلمون', numeric: true, cell: (context, c) => CellText(formatNumber(c.delivered))),
              AdminColumn(label: 'فُتحت', numeric: true, cell: (context, c) => CellText(formatNumber(c.opened))),
            ],
          ),
        ),
      ],
    ]);
  }

  Future<void> _openDetail(BuildContext context, Campaign c, bool canSend) async {
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => _CampaignDetailDialog(campaignId: c.id, canCancel: canSend),
    );
    if (changed == true && mounted) setState(() => _version++);
  }
}

class _CampaignComposer extends StatefulWidget {
  const _CampaignComposer({required this.initialSegments, required this.onCreated});

  final List<String> initialSegments;
  final VoidCallback onCreated;

  @override
  State<_CampaignComposer> createState() => _CampaignComposerState();
}

class _CampaignComposerState extends State<_CampaignComposer> {
  late String _kind = widget.initialSegments.isEmpty ? 'ALL' : 'SEGMENTS';
  late final Set<String> _segments = {...widget.initialSegments};
  Customer? _customer;
  String? _governorateId;
  String? _cityId;
  List<Governorate> _governorates = const [];
  List<City> _cities = const [];
  final _title = TextEditingController();
  final _body = TextEditingController();
  DateTime? _scheduledAt;
  CampaignPreview? _preview;
  Object? _previewError;
  var _busy = false;
  var _key = _newIdempotencyKey();

  @override
  void initState() {
    super.initState();
    _title.addListener(_changed);
    _body.addListener(_changed);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_governorates.isEmpty) unawaited(_loadGovernorates());
  }

  Future<void> _loadGovernorates() async {
    try {
      final list = await AdminScope.of(context).repository.listAdminGovernorates();
      if (mounted) setState(() => _governorates = list.where((g) => g.isActive).toList());
    } on Object {
      // Optional filter: without the list the campaign targets every place.
    }
  }

  Future<void> _loadCities(String governorateId) async {
    try {
      final list = await AdminScope.of(context).repository.listAdminCities(governorateId: governorateId);
      if (mounted && _governorateId == governorateId) setState(() => _cities = list.where((c) => c.isActive).toList());
    } on Object {
      if (mounted) setState(() => _cities = const []);
    }
  }

  void _changed() => setState(() {});

  void _audienceChanged(VoidCallback change) => setState(() {
        change();
        _preview = null;
        _previewError = null;
      });

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  CampaignAudience? get _audience => switch (_kind) {
        'CUSTOMER' => _customer == null ? null : CampaignAudience.customer(_customer!.id),
        'SEGMENTS' => _segments.isEmpty
            ? null
            : CampaignAudience.segments(
                [for (final s in CrmSegment.all) if (_segments.contains(s)) s],
                governorateId: _governorateId,
                cityId: _cityId,
              ),
        _ => CampaignAudience.all(governorateId: _governorateId, cityId: _cityId),
      };

  String? get _problem {
    if (_audience == null) return _kind == 'CUSTOMER' ? 'اختر العميل.' : 'اختر شريحة واحدة على الأقل.';
    final title = _title.text.trim();
    final body = _body.text.trim();
    if (title.length < 2 || title.length > 80) return 'العنوان من 2 إلى 80 حرفاً.';
    if (body.length < 2 || body.length > 500) return 'النص من 2 إلى 500 حرف.';
    final at = _scheduledAt;
    if (at != null) {
      final now = DateTime.now();
      if (at.isBefore(now.add(const Duration(minutes: 1)))) return 'اختر موعداً بعد دقيقة واحدة على الأقل من الآن.';
      if (at.isAfter(now.add(const Duration(days: 60)))) return 'يمكن الجدولة حتى 60 يوماً مقدماً فقط.';
    }
    return null;
  }

  Future<CampaignPreview?> _runPreview() async {
    final audience = _audience;
    if (audience == null) return null;
    setState(() {
      _busy = true;
      _previewError = null;
    });
    try {
      final preview = await platformApiOf(context).previewCampaign(audience);
      if (mounted) setState(() => _preview = preview);
      return preview;
    } on Object catch (e) {
      if (mounted) setState(() => _previewError = e);
      return null;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickSchedule() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 60)),
      initialDate: _scheduledAt ?? now,
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_scheduledAt ?? now.add(const Duration(hours: 1))),
    );
    if (time == null) return;
    setState(() => _scheduledAt = DateTime(date.year, date.month, date.day, time.hour, time.minute));
  }

  Future<void> _submit() async {
    final problem = _problem;
    if (problem != null) {
      showAdminMessage(context, problem, error: true);
      return;
    }
    final preview = await _runPreview();
    if (preview == null || !mounted) return;
    if (preview.recipients == 0) {
      showAdminMessage(context, 'لا يوجد عملاء ضمن هذا الجمهور.', error: true);
      return;
    }
    final scheduled = _scheduledAt;
    final confirmed = await confirmAdminAction(
      context,
      title: scheduled == null ? 'إرسال الحملة الآن' : 'جدولة الحملة',
      message: scheduled == null
          ? 'سيصل الإشعار إلى صندوق إشعارات كل مستلم، ويُرسل تنبيه فوري للأجهزة المسجلة.'
          : 'ستُرسل الحملة تلقائياً في الموعد المحدد، ويمكن إلغاؤها قبل ذلك.',
      confirmLabel: scheduled == null ? 'إرسال' : 'جدولة',
      details: [
        (label: 'الجمهور', value: preview.label),
        (label: 'عدد المستلمين', value: formatNumber(preview.recipients)),
        (label: 'لديهم أجهزة مسجلة', value: formatNumber(preview.withDevice)),
        (label: 'العنوان', value: _title.text.trim()),
        if (scheduled != null) (label: 'الموعد', value: dateTimeLabel(scheduled)),
      ],
      warning: 'تنتهي صلاحية الإشعارات التسويقية في صندوق العميل بعد 24 ساعة من وصولها.',
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    final ok = await runAdminAction(
      context,
      () => platformApiOf(context).createCampaign(
        audience: _audience!,
        title: _title.text.trim(),
        body: _body.text.trim(),
        idempotencyKey: _key,
        scheduledAt: scheduled,
      ),
      success: scheduled == null ? 'بدأ إرسال الحملة.' : 'تمت جدولة الحملة.',
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      setState(() {
        _title.clear();
        _body.clear();
        _scheduledAt = null;
        _preview = null;
        _key = _newIdempotencyKey();
      });
      widget.onCreated();
    }
  }

  @override
  Widget build(BuildContext context) {
    final customers = AdminScope.of(context).state.customers;
    final problem = _problem;
    return SectionCard(
      title: 'حملة جديدة',
      subtitle: 'يُستبعد التكرار تلقائياً: يصل الإشعار مرة واحدة لكل عميل.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<String>(
            key: const Key('campaign-audience-kind'),
            segments: const [
              ButtonSegment(value: 'ALL', icon: Icon(Icons.groups_outlined), label: Text('كل العملاء')),
              ButtonSegment(value: 'SEGMENTS', icon: Icon(Icons.insights_outlined), label: Text('شرائح')),
              ButtonSegment(value: 'CUSTOMER', icon: Icon(Icons.person_outline), label: Text('عميل واحد')),
            ],
            selected: {_kind},
            onSelectionChanged: (v) => _audienceChanged(() => _kind = v.first),
          ),
          const SizedBox(height: AdminSpace.md),
          if (_kind == 'SEGMENTS')
            Wrap(spacing: AdminSpace.sm, runSpacing: AdminSpace.sm, children: [
              for (final s in CrmSegment.all)
                FilterChip(
                  key: Key('campaign-segment-$s'),
                  label: Text(CrmSegment.label(s)),
                  selected: _segments.contains(s),
                  onSelected: (on) => _audienceChanged(() => on ? _segments.add(s) : _segments.remove(s)),
                ),
            ]),
          if (_kind == 'CUSTOMER')
            customers.isEmpty
                ? const Text('قائمة العملاء غير محملة. افتح صفحة المستخدمين أو تحقق من صلاحية عرض العملاء.')
                : Autocomplete<Customer>(
                    displayStringForOption: (c) => '${c.name} ${c.phone ?? ''}',
                    optionsBuilder: (value) {
                      final q = value.text.trim();
                      if (q.length < 2) return const Iterable<Customer>.empty();
                      return customers.where((c) => adminSearchMatches('${c.name} ${c.phone ?? ''}', q)).take(20);
                    },
                    onSelected: (c) => _audienceChanged(() => _customer = c),
                    fieldViewBuilder: (context, controller, focus, onSubmit) => TextField(
                      key: const Key('campaign-customer'),
                      controller: controller,
                      focusNode: focus,
                      decoration: InputDecoration(
                        labelText: 'العميل (الاسم أو الهاتف)',
                        helperText: _customer == null ? null : 'المختار: ${_customer!.name}',
                      ),
                    ),
                  ),
          if (_kind != 'CUSTOMER' && _governorates.isNotEmpty) ...[
            const SizedBox(height: AdminSpace.md),
            Wrap(spacing: AdminSpace.md, runSpacing: AdminSpace.sm, children: [
              DropdownButton<String?>(
                key: const Key('campaign-governorate'),
                value: _governorateId,
                items: [
                  const DropdownMenuItem(value: null, child: Text('كل المحافظات')),
                  for (final g in _governorates) DropdownMenuItem(value: g.id, child: Text(g.nameAr)),
                ],
                onChanged: (v) {
                  _audienceChanged(() {
                    _governorateId = v;
                    _cityId = null;
                    _cities = const [];
                  });
                  if (v != null) unawaited(_loadCities(v));
                },
              ),
              if (_cities.isNotEmpty)
                DropdownButton<String?>(
                  value: _cityId,
                  items: [
                    const DropdownMenuItem(value: null, child: Text('كل المدن')),
                    for (final c in _cities) DropdownMenuItem(value: c.id, child: Text(c.nameAr)),
                  ],
                  onChanged: (v) => _audienceChanged(() => _cityId = v),
                ),
            ]),
          ],
          const SizedBox(height: AdminSpace.lg),
          TextField(
            key: const Key('campaign-title'),
            controller: _title,
            maxLength: 80,
            decoration: const InputDecoration(labelText: 'عنوان الإشعار'),
          ),
          TextField(
            key: const Key('campaign-body'),
            controller: _body,
            maxLength: 500,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'نص الإشعار'),
          ),
          Wrap(
            spacing: AdminSpace.md,
            runSpacing: AdminSpace.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ChoiceChip(
                label: const Text('إرسال فوري'),
                selected: _scheduledAt == null,
                onSelected: (_) => setState(() => _scheduledAt = null),
              ),
              ChoiceChip(
                key: const Key('campaign-schedule'),
                label: Text(_scheduledAt == null ? 'جدولة' : 'مجدولة: ${dateTimeLabel(_scheduledAt)}'),
                selected: _scheduledAt != null,
                onSelected: (_) => _pickSchedule(),
              ),
            ],
          ),
          const SizedBox(height: AdminSpace.lg),
          if (_preview != null)
            AdminBanner(
              key: const Key('campaign-preview'),
              icon: Icons.people_outline,
              message: '${_preview!.label}: ${formatNumber(_preview!.recipients)} عميل، '
                  'منهم ${formatNumber(_preview!.withDevice)} لديهم أجهزة مسجلة للتنبيه الفوري.',
            ),
          if (_previewError != null)
            AdminBanner(tone: AdminTone.danger, message: platformErrorMessage(_previewError!)),
          if (_preview != null || _previewError != null) const SizedBox(height: AdminSpace.md),
          Wrap(spacing: AdminSpace.md, runSpacing: AdminSpace.sm, children: [
            OutlinedButton.icon(
              key: const Key('campaign-preview-button'),
              onPressed: _busy || _audience == null ? null : _runPreview,
              icon: const Icon(Icons.visibility_outlined, size: 18),
              label: const Text('معاينة الجمهور'),
            ),
            FilledButton.icon(
              key: const Key('campaign-send'),
              onPressed: _busy || problem != null ? null : _submit,
              icon: const Icon(Icons.send_rounded, size: 18),
              label: Text(_scheduledAt == null ? 'إرسال الحملة' : 'جدولة الحملة'),
            ),
          ]),
          if (problem != null && (_title.text.isNotEmpty || _body.text.isNotEmpty)) ...[
            const SizedBox(height: AdminSpace.sm),
            Text(problem, style: context.text.bodySmall?.copyWith(color: context.palette.danger)),
          ],
        ],
      ),
    );
  }
}

class _CampaignDetailDialog extends StatelessWidget {
  const _CampaignDetailDialog({required this.campaignId, required this.canCancel});

  final String campaignId;
  final bool canCancel;

  @override
  Widget build(BuildContext context) => AdminThemed(
        child: AlertDialog(
          key: const Key('campaign-detail'),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: PlatformLoader<Campaign>(
                load: (api) => api.campaign(campaignId),
                builder: (context, c, _) {
                  final conversion = c.conversion;
                  final openRate = c.delivered == 0 ? 0 : (c.opened * 100 / c.delivered).round();
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(children: [
                        Expanded(child: Text(c.title, style: context.text.titleLarge)),
                        StatusBadge(c.statusLabel, tone: _campaignTone(c.status)),
                      ]),
                      const SizedBox(height: AdminSpace.sm),
                      Text(c.body),
                      const SizedBox(height: AdminSpace.lg),
                      InfoGrid(items: [
                        InfoItem('الجمهور', c.audienceLabel),
                        InfoItem('أُنشئت', dateTimeLabel(c.createdAt)),
                        if (c.scheduledAt != null) InfoItem('الموعد', dateTimeLabel(c.scheduledAt)),
                        if (c.completedAt != null) InfoItem('اكتملت', dateTimeLabel(c.completedAt)),
                        if (c.cancelledAt != null) InfoItem('أُلغيت', dateTimeLabel(c.cancelledAt)),
                        InfoItem('وصلت إلى صندوق الإشعارات', formatNumber(c.delivered)),
                        InfoItem('فُتحت', '${formatNumber(c.opened)} ($openRate%)'),
                        InfoItem('تنبيهات فورية مقبولة', formatNumber(c.pushAccepted)),
                        InfoItem('تنبيهات فورية فشلت', formatNumber(c.pushFailed)),
                        if (c.openEvents != null) InfoItem('ضغطات على التنبيه', formatNumber(c.openEvents!)),
                      ]),
                      if (conversion != null) ...[
                        const SizedBox(height: AdminSpace.lg),
                        Text('التحويل', style: context.text.titleMedium),
                        const SizedBox(height: AdminSpace.sm),
                        InfoGrid(items: [
                          InfoItem('عملاء اشتروا بعد فتح الإشعار', formatNumber(conversion.convertedCustomers)),
                          InfoItem('عدد عمليات الشراء', formatNumber(conversion.purchases)),
                          InfoItem('قيمة المشتريات', sypLabel(conversion.amountSyp)),
                          InfoItem('مستلمون اشتروا بعد الوصول', formatNumber(conversion.recipientsWhoPurchased)),
                        ]),
                        const SizedBox(height: AdminSpace.sm),
                        Text(
                          'طريقة الاحتساب: عميل فتح الإشعار ثم سُجلت له عملية شراء خلال '
                          '${conversion.windowDays} أيام من الفتح. هذا ارتباط زمني وليس دليلاً على أن الإشعار سبب الشراء.',
                          style: context.text.bodySmall,
                        ),
                      ],
                      if (c.errorMessage != null) ...[
                        const SizedBox(height: AdminSpace.md),
                        AdminBanner(tone: AdminTone.danger, message: c.errorMessage!),
                      ],
                      if (canCancel && c.canCancel) ...[
                        const SizedBox(height: AdminSpace.lg),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: OutlinedButton.icon(
                            key: const Key('campaign-cancel'),
                            style: OutlinedButton.styleFrom(foregroundColor: context.palette.danger),
                            onPressed: () async {
                              final sure = await confirmAdminAction(
                                context,
                                title: 'إلغاء الحملة',
                                message: 'لن تُرسل الحملة، ويبقى سجلها في التاريخ بحالة "أُلغيت".',
                                confirmLabel: 'إلغاء الحملة',
                                danger: true,
                              );
                              if (!sure || !context.mounted) return;
                              final ok = await runAdminAction(
                                context,
                                () => platformApiOf(context).cancelCampaign(c.id),
                                success: 'أُلغيت الحملة.',
                              );
                              if (ok && context.mounted) Navigator.pop(context, true);
                            },
                            icon: const Icon(Icons.cancel_schedule_send_outlined, size: 18),
                            label: const Text('إلغاء الحملة'),
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('إغلاق'))],
        ),
      );
}
