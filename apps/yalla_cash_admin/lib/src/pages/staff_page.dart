part of '../admin_app.dart';

// ---------------------------------------------------------------------------
// Admin staff, roles and permissions (Super Admin only) and the audit log.
// The server enforces every rule: the owner is protected, nobody changes
// their own access, and the last active Super Admin cannot be removed.
// ---------------------------------------------------------------------------

class StaffAdmin extends StatefulWidget {
  const StaffAdmin({super.key});

  @override
  State<StaffAdmin> createState() => _StaffAdminState();
}

class _StaffAdminState extends State<StaffAdmin> {
  var _version = 0;

  @override
  Widget build(BuildContext context) {
    final me = AdminScope.of(context).state.access;
    return AdminPage(spacing: AdminSpace.lg, children: [
      PageHeader(
        title: 'فريق الإدارة والصلاحيات',
        subtitle: 'أدوار الموظفين وصلاحياتهم. كل تغيير يُسجَّل في سجل التدقيق.',
        actions: [
          FilledButton.icon(
            key: const Key('staff-add'),
            onPressed: () async {
              final created = await showDialog<bool>(context: context, builder: (_) => const _StaffEditorDialog());
              if (created == true) setState(() => _version++);
            },
            icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
            label: const Text('إضافة موظف'),
          ),
        ],
      ),
      const AdminBanner(
        icon: Icons.shield_outlined,
        message: 'حساب المالك (أقدم حساب إدارة) محمي ويبقى مديراً عاماً دائماً. '
            'لا يمكنك تعديل دورك أو صلاحياتك بنفسك، ولا إلغاء آخر مدير عام نشط.',
      ),
      PlatformLoader<(List<StaffMember>, StaffCatalog)>(
        key: const Key('staff-list'),
        reloadKey: _version,
        load: (api) async => (await api.staff(), await api.staffCatalog()),
        builder: (context, data, _) {
          final (members, catalog) = data;
          return AdminDataTable<StaffMember>(
            rows: members,
            rowKey: (m) => Key('staff-${m.id}'),
            searchText: (m) => '${m.displayName} ${m.email ?? ''}',
            searchHint: 'بحث بالاسم أو البريد',
            filters: [
              AdminFilter('نشط', (m) => m.isActive),
              AdminFilter('موقوف', (m) => !m.isActive),
            ],
            columns: [
              AdminColumn(
                label: 'الموظف',
                flex: 3,
                cell: (c, m) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Flexible(child: CellText(m.displayName, bold: true)),
                    if (m.isOwner) ...[const SizedBox(width: 6), const StatusBadge('المالك', tone: AdminTone.info)],
                    if (m.id == me?.userId) ...[const SizedBox(width: 6), const StatusBadge('أنت')],
                  ]),
                  if (m.email != null) Text(m.email!, textDirection: TextDirection.ltr, style: c.text.bodySmall),
                ]),
              ),
              AdminColumn(label: 'الدور', flex: 2, cell: (c, m) => CellText(m.roleLabel)),
              AdminColumn(
                label: 'صلاحيات إضافية',
                flex: 3,
                mobile: false,
                cell: (c, m) => CellText(
                  m.extraPermissions.isEmpty ? '—' : m.extraPermissions.map(catalog.permissionLabel).join('، '),
                  muted: m.extraPermissions.isEmpty,
                ),
              ),
              AdminColumn(
                label: 'الحالة',
                cell: (c, m) => StatusBadge(m.isActive ? 'نشط' : 'موقوف',
                    tone: m.isActive ? AdminTone.success : AdminTone.neutral),
              ),
              AdminColumn(
                label: '',
                flex: 2,
                cell: (c, m) => Wrap(spacing: 4, children: [
                  if (!m.isOwner && m.id != me?.userId)
                    IconButton(
                      key: Key('staff-edit-${m.id}'),
                      tooltip: 'تعديل الدور والصلاحيات',
                      onPressed: () async {
                        final saved = await showDialog<bool>(
                          context: context,
                          builder: (_) => _StaffEditorDialog(member: m, catalog: catalog),
                        );
                        if (saved == true) setState(() => _version++);
                      },
                      icon: const Icon(Icons.edit_outlined, size: 20),
                    ),
                  if (!m.isOwner || m.id == me?.userId)
                    IconButton(
                      key: Key('staff-password-${m.id}'),
                      tooltip: 'تعيين كلمة مرور جديدة',
                      onPressed: () => _resetPassword(context, m),
                      icon: const Icon(Icons.key_outlined, size: 20),
                    ),
                ]),
              ),
            ],
          );
        },
      ),
    ]);
  }

  Future<void> _resetPassword(BuildContext context, StaffMember m) async {
    final password = await showDialog<String>(context: context, builder: (_) => _NewPasswordDialog(name: m.displayName));
    if (password == null || !context.mounted) return;
    await runAdminAction(
      context,
      () => platformApiOf(context).resetStaffPassword(m.id, password),
      success: 'تم تعيين كلمة المرور. سُجّل خروج ${m.displayName} من جميع الأجهزة.',
    );
  }
}

class _NewPasswordDialog extends StatefulWidget {
  const _NewPasswordDialog({required this.name});

  final String name;

  @override
  State<_NewPasswordDialog> createState() => _NewPasswordDialogState();
}

class _NewPasswordDialogState extends State<_NewPasswordDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AdminThemed(
        child: AlertDialog(
          title: Text('كلمة مرور جديدة: ${widget.name}'),
          content: SizedBox(
            width: 400,
            child: TextField(
              key: const Key('staff-new-password'),
              controller: _controller,
              obscureText: true,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'كلمة المرور (10 أحرف على الأقل)'),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
            FilledButton(
              onPressed: _controller.text.length < 10 ? null : () => Navigator.pop(context, _controller.text),
              child: const Text('حفظ'),
            ),
          ],
        ),
      );
}

class _StaffEditorDialog extends StatefulWidget {
  const _StaffEditorDialog({this.member, this.catalog});

  final StaffMember? member;
  final StaffCatalog? catalog;

  @override
  State<_StaffEditorDialog> createState() => _StaffEditorDialogState();
}

class _StaffEditorDialogState extends State<_StaffEditorDialog> {
  late final _name = TextEditingController(text: widget.member?.displayName ?? '');
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _reason = TextEditingController();
  late String _role = widget.member?.staffRole ?? 'READ_ONLY';
  late final Set<String> _extra = {...?widget.member?.extraPermissions};
  late bool _active = widget.member?.isActive ?? true;
  StaffCatalog? _catalog;
  var _saving = false;
  Object? _error;

  bool get _isNew => widget.member == null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _catalog ??= widget.catalog;
    if (_catalog == null) {
      unawaited(platformApiOf(context).staffCatalog().then((c) {
        if (mounted) setState(() => _catalog = c);
      }, onError: (Object e) {
        if (mounted) setState(() => _error = e);
      }));
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _reason.dispose();
    super.dispose();
  }

  bool get _valid =>
      _name.text.trim().length >= 2 &&
      (!_isNew || (_email.text.contains('@') && _password.text.length >= 10));

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    final api = platformApiOf(context);
    try {
      if (_isNew) {
        await api.createStaff(
          email: _email.text.trim(),
          password: _password.text,
          displayName: _name.text.trim(),
          staffRole: _role,
        );
      } else {
        await api.updateStaff(
          widget.member!.id,
          displayName: _name.text.trim(),
          staffRole: _role,
          extraPermissions: _role == 'SUPER_ADMIN' ? const [] : _extra.toList(),
          isActive: _active,
          reason: _reason.text.trim(),
        );
      }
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
  Widget build(BuildContext context) {
    final catalog = _catalog;
    final rolePermissions = catalog?.roles.where((r) => r.key == _role).firstOrNull?.permissions ?? const <String>[];
    return AdminThemed(
      child: AlertDialog(
        key: const Key('staff-editor'),
        title: Text(_isNew ? 'إضافة موظف' : 'تعديل ${widget.member!.displayName}'),
        content: SizedBox(
          width: 520,
          child: catalog == null && _error == null
              ? const AdminSkeleton(rows: 6)
              : SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_error != null) ...[
                        AdminBanner(tone: AdminTone.danger, message: platformErrorMessage(_error!)),
                        const SizedBox(height: AdminSpace.md),
                      ],
                      TextField(
                        key: const Key('staff-name'),
                        controller: _name,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'الاسم الظاهر'),
                      ),
                      if (_isNew) ...[
                        const SizedBox(height: AdminSpace.md),
                        TextField(
                          key: const Key('staff-email'),
                          controller: _email,
                          textDirection: TextDirection.ltr,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(labelText: 'البريد الإلكتروني'),
                        ),
                        const SizedBox(height: AdminSpace.md),
                        TextField(
                          key: const Key('staff-password'),
                          controller: _password,
                          obscureText: true,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(labelText: 'كلمة المرور الأولى (10 أحرف على الأقل)'),
                        ),
                      ],
                      const SizedBox(height: AdminSpace.md),
                      if (catalog != null)
                        DropdownButtonFormField<String>(
                          key: const Key('staff-role'),
                          initialValue: _role,
                          decoration: const InputDecoration(labelText: 'الدور'),
                          items: [for (final r in catalog.roles) DropdownMenuItem(value: r.key, child: Text(r.label))],
                          onChanged: (v) => setState(() => _role = v ?? _role),
                        ),
                      if (catalog != null) ...[
                        const SizedBox(height: AdminSpace.md),
                        Text('صلاحيات الدور', style: context.text.titleSmall),
                        const SizedBox(height: AdminSpace.xs),
                        Text(rolePermissions.map(catalog.permissionLabel).join('، '), style: context.text.bodySmall),
                      ],
                      if (!_isNew && catalog != null && _role != 'SUPER_ADMIN') ...[
                        const SizedBox(height: AdminSpace.md),
                        Text('صلاحيات إضافية', style: context.text.titleSmall),
                        Wrap(spacing: 6, runSpacing: 6, children: [
                          for (final p in catalog.permissions)
                            if (!rolePermissions.contains(p.key) && p.key != AdminPermissions.staffManage)
                              FilterChip(
                                key: Key('staff-extra-${p.key}'),
                                label: Text(p.label),
                                selected: _extra.contains(p.key),
                                onSelected: (on) => setState(() => on ? _extra.add(p.key) : _extra.remove(p.key)),
                              ),
                        ]),
                      ],
                      if (!_isNew) ...[
                        SwitchListTile(
                          key: const Key('staff-active'),
                          contentPadding: EdgeInsets.zero,
                          title: const Text('الحساب نشط'),
                          subtitle: const Text('إيقاف الحساب يسجّل خروجه من جميع الأجهزة.'),
                          value: _active,
                          onChanged: (v) => setState(() => _active = v),
                        ),
                        TextField(
                          controller: _reason,
                          maxLength: 500,
                          decoration: const InputDecoration(labelText: 'سبب التغيير (يُحفظ في سجل التدقيق)'),
                        ),
                      ],
                    ],
                  ),
                ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
          FilledButton(
            key: const Key('staff-save'),
            onPressed: _saving || !_valid || catalog == null ? null : _save,
            child: Text(_saving ? 'جارٍ الحفظ...' : 'حفظ'),
          ),
        ],
      ),
    );
  }
}

// ---- audit log ----

String _auditResultLabel(String result) => switch (result) {
      'SUCCESS' => 'ناجح',
      'FAILURE' => 'فشل',
      'DENIED' => 'مرفوض (صلاحية)',
      _ => result,
    };

class AuditLogAdmin extends StatefulWidget {
  const AuditLogAdmin({super.key});

  @override
  State<AuditLogAdmin> createState() => _AuditLogAdminState();
}

class _AuditLogAdminState extends State<AuditLogAdmin> {
  var _action = '';
  String? _result;
  ReportPeriod _period = ReportPeriod.lastDays(30);
  var _page = 1;
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AdminPage(spacing: AdminSpace.lg, children: [
        const PageHeader(
          title: 'سجل التدقيق',
          subtitle: 'كل تغيير يجريه فريق الإدارة: من، ماذا، متى، القيم قبل وبعد، السبب والنتيجة',
        ),
        PeriodSelector(value: _period, onChanged: (p) => setState(() {
              _period = p;
              _page = 1;
            })),
        Wrap(spacing: AdminSpace.md, runSpacing: AdminSpace.sm, crossAxisAlignment: WrapCrossAlignment.center, children: [
          SizedBox(
            width: 280,
            child: TextField(
              key: const Key('audit-action'),
              controller: _search,
              textDirection: TextDirection.ltr,
              onSubmitted: (v) => setState(() {
                _action = v.trim();
                _page = 1;
              }),
              decoration: const InputDecoration(
                hintText: 'الإجراء، مثل store أو campaign (Enter)',
                prefixIcon: Icon(Icons.search_rounded, size: 20),
              ),
            ),
          ),
          DropdownButton<String?>(
            value: _result,
            items: [
              const DropdownMenuItem(value: null, child: Text('كل النتائج')),
              for (final r in ['SUCCESS', 'FAILURE', 'DENIED'])
                DropdownMenuItem(value: r, child: Text(_auditResultLabel(r))),
            ],
            onChanged: (v) => setState(() {
              _result = v;
              _page = 1;
            }),
          ),
        ]),
        PlatformLoader<PlatformPage<AuditLogEntry>>(
          key: const Key('audit-log'),
          reloadKey: (_action, _result, _period, _page),
          load: (api) => api.auditLogs(
            action: _action,
            result: _result,
            from: _period.from,
            to: _period.to,
            page: _page,
          ),
          builder: (context, page, _) => AdminDataTable<AuditLogEntry>(
            rows: page.items,
            emptyTitle: 'لا توجد سجلات في هذه الفترة',
            emptyIcon: Icons.history_rounded,
            serverPaging: (
              page: page.page,
              pageCount: page.pageCount,
              total: page.total,
              onPage: (p) => setState(() => _page = p),
            ),
            onRowTap: (e) => showDialog<void>(context: context, builder: (_) => _AuditEntryDialog(entry: e)),
            columns: [
              AdminColumn(label: 'الوقت', flex: 2, cell: (c, e) => CellText(dateTimeLabel(e.createdAt))),
              AdminColumn(
                label: 'المنفّذ',
                flex: 2,
                cell: (c, e) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  CellText(e.actorName, bold: true),
                  Text(e.actorRole, style: c.text.bodySmall),
                ]),
              ),
              AdminColumn(label: 'الإجراء', flex: 3, cell: (c, e) => CellText(e.action, ltr: true)),
              AdminColumn(
                label: 'الكيان',
                flex: 2,
                mobile: false,
                cell: (c, e) => CellText(
                    [e.entityType, if (e.entityId != null) e.entityId!.substring(0, min(8, e.entityId!.length))]
                        .whereType<String>()
                        .join(' '),
                    ltr: true),
              ),
              AdminColumn(
                label: 'النتيجة',
                cell: (c, e) => StatusBadge(_auditResultLabel(e.result),
                    tone: switch (e.result) {
                      'SUCCESS' => AdminTone.success,
                      'DENIED' => AdminTone.warning,
                      _ => AdminTone.danger,
                    }),
              ),
            ],
          ),
        ),
      ]);
}

class _AuditEntryDialog extends StatelessWidget {
  const _AuditEntryDialog({required this.entry});

  final AuditLogEntry entry;

  static String _pretty(Object? value) {
    if (value == null) return '—';
    try {
      return const JsonEncoder.withIndent('  ').convert(value);
    } on Object {
      return '$value';
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = entry;
    Widget block(String title, Object? value) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: AdminSpace.md),
            Text(title, style: context.text.titleSmall),
            const SizedBox(height: AdminSpace.xs),
            Container(
              padding: const EdgeInsets.all(AdminSpace.md),
              decoration: BoxDecoration(
                color: context.palette.surfaceMuted,
                borderRadius: BorderRadius.circular(AdminRadius.sm),
              ),
              child: SelectableText(
                _pretty(value),
                textDirection: TextDirection.ltr,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
          ],
        );
    return AdminThemed(
      child: AlertDialog(
        key: const Key('audit-entry'),
        title: Text(e.action, textDirection: TextDirection.ltr),
        content: SizedBox(
          width: 620,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InfoGrid(items: [
                  InfoItem('المنفّذ', '${e.actorName} (${e.actorRole})'),
                  InfoItem('الوقت', dateTimeLabel(e.createdAt)),
                  InfoItem('النتيجة', '${_auditResultLabel(e.result)}${e.statusCode == null ? '' : ' • ${e.statusCode}'}'),
                  InfoItem('الطلب', '${e.method} ${e.path}'),
                  if (e.entityType != null) InfoItem('الكيان', '${e.entityType} ${e.entityId ?? ''}'),
                  if (e.reason != null && e.reason!.isNotEmpty) InfoItem('السبب', e.reason!),
                ]),
                block('قبل', e.before),
                block('بعد', e.after),
                block('المدخلات (دون كلمات المرور أو الرموز)', e.input),
              ],
            ),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('إغلاق'))],
      ),
    );
  }
}
