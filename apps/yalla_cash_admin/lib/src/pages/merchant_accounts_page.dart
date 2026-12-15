part of '../admin_app.dart';

/// Store login accounts: one table of every account, a store filter, and the
/// stores that still have none.
class MerchantAccountsAdmin extends StatefulWidget {
  const MerchantAccountsAdmin({
    required this.cubit,
    required this.stores,
    required this.accounts,
    super.key,
  });

  final AdminAppCubit cubit;
  final List<PartnerStore> stores;
  final List<MerchantAccount> accounts;

  @override
  State<MerchantAccountsAdmin> createState() => _MerchantAccountsAdminState();
}

class _MerchantAccountsAdminState extends State<MerchantAccountsAdmin> {
  String? _storeId;

  @override
  Widget build(BuildContext context) {
    final storesById = {for (final s in widget.stores) s.id: s};
    final withAccounts = widget.accounts.map((a) => a.storeId).toSet();
    final withoutAccounts = widget.stores
        .where((s) => s.isActive && !withAccounts.contains(s.id))
        .toList();
    final devices =
        widget.accounts.fold<int>(0, (sum, a) => sum + a.deviceCount);
    final rows = _storeId == null
        ? widget.accounts
        : widget.accounts.where((a) => a.storeId == _storeId).toList();
    String storeName(MerchantAccount a) =>
        storesById[a.storeId]?.name ?? 'محل غير معروف';
    final canManage = AdminScope.maybeOf(context)
            ?.state
            .access
            ?.can(AdminPermissions.storesManage) ??
        true;

    return AdminPage(children: [
      PageHeader(
        title: 'حسابات دخول المحلات',
        subtitle: 'كل محل يمكن أن يمتلك أكثر من حساب أو جهاز',
        actions: [
          FilledButton.icon(
            key: const Key('merchant-add-account'),
            onPressed: widget.stores.isEmpty ? null : () => _pickAndIssue(),
            icon: const Icon(Icons.add_rounded, size: 20),
            label: const Text('توليد حساب'),
          ),
        ],
      ),
      StatGrid(children: [
        StatCard(
          label: 'الحسابات',
          value: formatNumber(widget.accounts.length),
          icon: Icons.badge_outlined,
        ),
        StatCard(
          label: 'محلات لديها حساب',
          value: formatNumber(withAccounts.length),
          icon: Icons.storefront_outlined,
          tone: AdminTone.neutral,
        ),
        StatCard(
          label: 'محلات نشطة بلا حساب',
          value: formatNumber(withoutAccounts.length),
          icon: Icons.no_accounts_outlined,
          tone: withoutAccounts.isEmpty ? AdminTone.neutral : AdminTone.warning,
        ),
        StatCard(
          label: 'الأجهزة المسجلة',
          value: formatNumber(devices),
          icon: Icons.devices_outlined,
          tone: AdminTone.neutral,
        ),
      ]),
      const SizedBox(height: AdminSpace.xl),
      AdminDataTable<MerchantAccount>(
        title: 'الحسابات',
        subtitle: 'كلمة المرور تظهر مرة واحدة عند الإنشاء.',
        rows: rows,
        searchKey: const Key('merchant-accounts-search'),
        searchHint: 'بحث بالبريد أو اسم المحل',
        searchText: (a) => '${a.email} ${storeName(a)}',
        rowKey: (a) => Key('merchant-account-${a.id}'),
        initialSort: 1,
        initialAscending: true,
        emptyTitle: 'لا توجد حسابات',
        emptyIcon: Icons.badge_outlined,
        toolbar: [
          SizedBox(
            width: 220,
            child: DropdownButtonFormField<String?>(
              key: const Key('merchant-accounts-store'),
              initialValue: _storeId,
              isExpanded: true,
              decoration: const InputDecoration(
                  labelText: 'المحل', isDense: true),
              items: [
                const DropdownMenuItem(value: null, child: Text('كل المحلات')),
                for (final s in widget.stores)
                  DropdownMenuItem(
                      value: s.id,
                      child: Text(s.name, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (value) => setState(() => _storeId = value),
            ),
          ),
        ],
        onRowTap: (a) => openAdminLocation(context, '/stores/${a.storeId}',
            fallback: (_) => const SizedBox.shrink()),
        columns: [
          AdminColumn(
            label: 'البريد',
            flex: 5,
            sortValue: (a) => a.email,
            cell: (context, a) => Directionality(
              textDirection: TextDirection.ltr,
              child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: CellText(a.email, bold: true)),
            ),
          ),
          AdminColumn(
            label: 'المحل',
            flex: 4,
            sortValue: (a) => storeName(a),
            cell: (context, a) => CellText(storeName(a)),
          ),
          AdminColumn(
            label: 'الدور',
            flex: 3,
            sortValue: (a) => a.role,
            cell: (context, a) => Wrap(spacing: 4, runSpacing: 4, children: [
              StatusBadge(MerchantTeamRole.label(a.role),
                  tone: a.role == MerchantTeamRole.owner
                      ? AdminTone.info
                      : AdminTone.neutral),
              if (!a.isActive)
                const StatusBadge('موقوف', tone: AdminTone.warning),
              if (a.displayLabel != null && a.displayLabel!.isNotEmpty)
                CellText(a.displayLabel!, muted: true),
            ]),
          ),
          AdminColumn(
            label: 'الأجهزة',
            flex: 2,
            numeric: true,
            sortValue: (a) => a.deviceCount,
            cell: (context, a) => CellText(formatNumber(a.deviceCount)),
          ),
          AdminColumn(
            label: 'إجراءات',
            flex: 4,
            cell: (context, a) {
              final store = storesById[a.storeId];
              return store == null
                  ? const SizedBox.shrink()
                  : Wrap(
                      spacing: 2,
                      children: [
                        IconButton(
                          tooltip: 'توليد حساب مالك آخر لهذا المحل',
                          onPressed: () => _issueMerchantAccount(
                              context, widget.cubit, store),
                          icon: const Icon(Icons.person_add_alt_outlined,
                              size: 20),
                        ),
                        if (canManage) ...[
                          IconButton(
                            key: Key('merchant-team-add-${a.id}'),
                            tooltip: 'إضافة كاشير أو موظف لهذا المحل',
                            onPressed: () =>
                                _addTeamMember(context, widget.cubit, store),
                            icon: const Icon(Icons.group_add_outlined,
                                size: 20),
                          ),
                          IconButton(
                            key: Key('merchant-account-edit-${a.id}'),
                            tooltip: 'تعديل الحساب',
                            onPressed: () =>
                                _editMerchantAccount(context, widget.cubit, a),
                            icon: const Icon(Icons.edit_outlined, size: 20),
                          ),
                          IconButton(
                            key: Key('merchant-account-password-${a.id}'),
                            tooltip: 'كلمة مرور مؤقتة جديدة',
                            onPressed: () =>
                                _resetMerchantPassword(context, widget.cubit, a),
                            icon: const Icon(Icons.key_outlined, size: 20),
                          ),
                        ],
                      ],
                    );
            },
          ),
        ],
      ),
      if (withoutAccounts.isNotEmpty) ...[
        const SizedBox(height: AdminSpace.xl),
        SectionCard(
          key: const Key('stores-without-accounts'),
          title: 'محلات نشطة بلا حساب دخول (${withoutAccounts.length})',
          subtitle: 'لا يستطيع المحل مسح رموز الزبائن قبل توليد حساب له.',
          child: Column(children: [
            for (final store in withoutAccounts)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: _StoreLogo(store: store),
                title: Text(store.name),
                trailing: TextButton.icon(
                  onPressed: () =>
                      _issueMerchantAccount(context, widget.cubit, store),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('توليد حساب'),
                ),
              ),
          ]),
        ),
      ],
    ]);
  }

  Future<void> _pickAndIssue() async {
    final initial = _storeId == null
        ? null
        : widget.stores.where((s) => s.id == _storeId).firstOrNull;
    final store = initial ??
        await showDialog<PartnerStore>(
          context: context,
          builder: (dialogContext) => AdminThemed(
            child: SimpleDialog(
              title: const Text('اختر المحل'),
              children: [
                SizedBox(
                  width: 360,
                  height: 360,
                  child: ListView(children: [
                    for (final s in widget.stores)
                      ListTile(
                        leading: _StoreLogo(store: s, size: 32),
                        title: Text(s.name),
                        subtitle: s.isActive ? null : const Text('غير نشط'),
                        onTap: () => Navigator.pop(dialogContext, s),
                      ),
                  ]),
                ),
              ],
            ),
          ),
        );
    if (store == null || !mounted) return;
    await _issueMerchantAccount(context, widget.cubit, store);
  }
}


/// Adds a cashier or employee account to [store]. Owner accounts keep the
/// existing "توليد حساب" flow. The temporary password is shown once.
Future<void> _addTeamMember(
    BuildContext context, AdminAppCubit cubit, PartnerStore store) async {
  final input = await showDialog<(String, String, String)>(
    context: context,
    builder: (_) => _TeamMemberDialog(storeName: store.name),
  );
  if (input == null || !context.mounted) return;
  CreatedTeamAccount? created;
  final ok = await runAdminAction(
    context,
    () async => created = await platformApiOf(context).adminCreateMerchantAccount(
      storeId: store.id,
      displayLabel: input.$1,
      email: input.$2,
      role: input.$3,
    ),
    success: 'تم إنشاء الحساب.',
  );
  if (!ok || !context.mounted) return;
  await showTemporaryPassword(context,
      title: 'حساب ${created!.account.displayLabel}',
      password: created!.temporaryPassword);
  await cubit.refresh();
}

Future<void> _editMerchantAccount(
    BuildContext context, AdminAppCubit cubit, MerchantAccount account) async {
  final result = await showDialog<(String, String, bool, String)>(
    context: context,
    builder: (_) => _MerchantAccountEditDialog(account: account),
  );
  if (result == null || !context.mounted) return;
  final ok = await runAdminAction(
    context,
    () => platformApiOf(context).adminUpdateMerchantAccount(
      account.id,
      displayLabel: result.$1.isEmpty ? null : result.$1,
      role: result.$2,
      isActive: result.$3,
      reason: result.$4,
    ),
    success: 'تم تحديث الحساب.',
  );
  if (ok) await cubit.refresh();
}

Future<void> _resetMerchantPassword(
    BuildContext context, AdminAppCubit cubit, MerchantAccount account) async {
  final reason = await askAdminReason(
    context,
    title: 'كلمة مرور مؤقتة جديدة',
    message: 'ستُلغى كلمة المرور الحالية لـ ${account.email} '
        'ويُسجَّل خروجه من جميع الأجهزة.',
    confirmLabel: 'إنشاء كلمة مرور',
    danger: true,
  );
  if (reason == null || !context.mounted) return;
  String? password;
  final ok = await runAdminAction(
    context,
    () async => password =
        await platformApiOf(context).adminResetMerchantPassword(account.id),
    success: 'تم إنشاء كلمة مرور مؤقتة.',
  );
  if (!ok || !context.mounted) return;
  await showTemporaryPassword(context,
      title: 'كلمة مرور ${account.email}', password: password!);
}

class _TeamMemberDialog extends StatefulWidget {
  const _TeamMemberDialog({required this.storeName});

  final String storeName;

  @override
  State<_TeamMemberDialog> createState() => _TeamMemberDialogState();
}

class _TeamMemberDialogState extends State<_TeamMemberDialog> {
  final _label = TextEditingController();
  final _email = TextEditingController();
  var _role = MerchantTeamRole.cashier;

  @override
  void dispose() {
    _label.dispose();
    _email.dispose();
    super.dispose();
  }

  bool get _valid =>
      _label.text.trim().length >= 2 && _email.text.trim().contains('@');

  @override
  Widget build(BuildContext context) => AdminThemed(
        child: AlertDialog(
          key: const Key('team-member-dialog'),
          title: Text('حساب فريق جديد: ${widget.storeName}'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const Key('team-member-label'),
                  controller: _label,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: 'الاسم الظاهر'),
                ),
                const SizedBox(height: AdminSpace.md),
                TextField(
                  key: const Key('team-member-email'),
                  controller: _email,
                  textDirection: TextDirection.ltr,
                  onChanged: (_) => setState(() {}),
                  decoration:
                      const InputDecoration(labelText: 'البريد الإلكتروني'),
                ),
                const SizedBox(height: AdminSpace.md),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(
                        value: MerchantTeamRole.cashier, label: Text('كاشير')),
                    ButtonSegment(
                        value: MerchantTeamRole.employee, label: Text('موظف')),
                  ],
                  selected: {_role},
                  onSelectionChanged: (v) => setState(() => _role = v.first),
                ),
                const SizedBox(height: AdminSpace.md),
                Text(
                  'يرى الكاشير والموظف عملياتهما فقط، وتُنسب كل عملية للحساب الذي سجّلها.',
                  style: context.text.bodySmall,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('إلغاء')),
            FilledButton(
              key: const Key('team-member-save'),
              onPressed: !_valid
                  ? null
                  : () => Navigator.pop(context,
                      (_label.text.trim(), _email.text.trim(), _role)),
              child: const Text('إنشاء'),
            ),
          ],
        ),
      );
}

class _MerchantAccountEditDialog extends StatefulWidget {
  const _MerchantAccountEditDialog({required this.account});

  final MerchantAccount account;

  @override
  State<_MerchantAccountEditDialog> createState() =>
      _MerchantAccountEditDialogState();
}

class _MerchantAccountEditDialogState
    extends State<_MerchantAccountEditDialog> {
  late final _label =
      TextEditingController(text: widget.account.displayLabel ?? '');
  final _reason = TextEditingController();
  late var _role = widget.account.role;
  late var _active = widget.account.isActive;

  @override
  void dispose() {
    _label.dispose();
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AdminThemed(
        child: AlertDialog(
          key: const Key('merchant-account-edit-dialog'),
          title: Text(widget.account.email),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _label,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: 'الاسم الظاهر'),
                ),
                const SizedBox(height: AdminSpace.md),
                DropdownButtonFormField<String>(
                  key: const Key('merchant-account-role'),
                  initialValue: _role,
                  decoration: const InputDecoration(labelText: 'الدور'),
                  items: [
                    for (final r in [
                      MerchantTeamRole.owner,
                      MerchantTeamRole.cashier,
                      MerchantTeamRole.employee,
                    ])
                      DropdownMenuItem(
                          value: r, child: Text(MerchantTeamRole.label(r))),
                  ],
                  onChanged: (v) => setState(() => _role = v ?? _role),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('الحساب نشط'),
                  subtitle: const Text(
                      'يبقى للمحل مالك نشط واحد على الأقل. الإيقاف يسجّل الخروج من الأجهزة.'),
                  value: _active,
                  onChanged: (v) => setState(() => _active = v),
                ),
                TextField(
                  controller: _reason,
                  maxLength: 500,
                  decoration: const InputDecoration(
                      labelText: 'سبب التغيير (يُحفظ في سجل التدقيق)'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('إلغاء')),
            FilledButton(
              key: const Key('merchant-account-save'),
              onPressed: _label.text.trim().length == 1
                  ? null
                  : () => Navigator.pop(context,
                      (_label.text.trim(), _role, _active, _reason.text.trim())),
              child: const Text('حفظ'),
            ),
          ],
        ),
      );
}
