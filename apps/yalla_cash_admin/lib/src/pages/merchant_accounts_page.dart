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
            label: 'الأجهزة',
            flex: 2,
            numeric: true,
            sortValue: (a) => a.deviceCount,
            cell: (context, a) => CellText(formatNumber(a.deviceCount)),
          ),
          AdminColumn(
            label: 'إجراءات',
            flex: 2,
            cell: (context, a) {
              final store = storesById[a.storeId];
              return store == null
                  ? const SizedBox.shrink()
                  : Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: IconButton(
                        tooltip: 'توليد حساب آخر لهذا المحل',
                        onPressed: () => _issueMerchantAccount(
                            context, widget.cubit, store),
                        icon: const Icon(Icons.person_add_alt_outlined,
                            size: 20),
                      ),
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
