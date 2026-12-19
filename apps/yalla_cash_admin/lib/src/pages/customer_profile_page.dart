part of '../admin_app.dart';

/// `/customers/:id`: resolves the customer from the loaded list.
class CustomerProfileRoute extends StatelessWidget {
  const CustomerProfileRoute({required this.customerId, this.tab, super.key});

  final String customerId;
  final String? tab;

  @override
  Widget build(BuildContext context) {
    final scope = AdminScope.of(context);
    final state = scope.state;
    final customer =
        state.customers.where((c) => c.id == customerId).firstOrNull;
    if (customer == null) {
      return _MissingEntity(
        loading: state.status == LoadStatus.loading ||
            state.status == LoadStatus.initial,
        title: 'الزبون غير موجود',
        backTo: AdminSection.customers.path,
        backLabel: AdminSection.customers.label,
      );
    }
    return CustomerProfilePage(
      key: ValueKey('customer-profile-$customerId'),
      cubit: scope.cubit,
      repository: scope.repository,
      customer: customer,
      deletionRequest: state.deletionRequests
          .where((r) => r.customerId == customerId)
          .firstOrNull,
      initialTab: CustomerProfileTab.values
              .where((t) => t.name == tab)
              .firstOrNull ??
          CustomerProfileTab.info,
    );
  }
}

/// Tabs of the customer profile (also accepted as `?tab=` in the URL).
enum CustomerProfileTab {
  info('الملف والملخص'),
  purchases('المشتريات'),
  points('حركات النقاط'),
  adjustments('التعديلات الإدارية'),
  cash('طلبات الكاش'),
  products('المنتجات الرقمية'),
  stores('المحلات'),
  notes('ملاحظات الإدارة'),
  account('الحساب والحذف');

  const CustomerProfileTab(this.label);
  final String label;
}

/// A 404 from a route the running server does not have yet (the profile
/// endpoints are new). A missing customer is caught before this page opens.
bool _endpointMissing(Object? error) =>
    error is YallaCashFailure && error.statusCode == 404;

String _dateTime(DateTime d) =>
    '${formatDate(d)}  ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

String _points(int value) => '${formatNumber(value)} نقطة';

String _signedPoints(int value) =>
    value > 0 ? '+${formatNumber(value)}' : formatNumber(value);

String _activityLabel(CustomerActivitySource? source) => switch (source) {
      CustomerActivitySource.purchase => 'عملية شراء',
      CustomerActivitySource.points => 'حركة نقاط',
      CustomerActivitySource.cashRequest => 'طلب كاش',
      CustomerActivitySource.productRequest => 'طلب منتج رقمي',
      CustomerActivitySource.session => 'تسجيل دخول أو تجديد جلسة التطبيق',
      _ => 'غير معروف',
    };

String _ledgerKindLabel(PointsEntryKind kind) => switch (kind) {
      PointsEntryKind.invoiceEarn => 'نقاط شراء',
      PointsEntryKind.shareReward => 'مكافأة مشاركة',
      PointsEntryKind.adminGrant => 'منح إداري',
      PointsEntryKind.adminDeduct => 'خصم إداري',
      PointsEntryKind.cashReserve => 'طلب كاش',
      PointsEntryKind.cashRelease => 'رفض طلب كاش',
      PointsEntryKind.cashSettle => 'تسليم كاش',
      PointsEntryKind.productReserve => 'طلب منتج',
      PointsEntryKind.productRelease => 'رفض طلب منتج',
      PointsEntryKind.productRedeem => 'تسليم منتج',
      PointsEntryKind.pointConversion => 'تعديل قيمة النقطة',
      PointsEntryKind.unknown => 'حركة أخرى',
    };

AdminTone _ledgerTone(PointsEntryItemTone t) => switch (t) {
      PointsEntryItemTone.gain => AdminTone.success,
      PointsEntryItemTone.spend => AdminTone.info,
      PointsEntryItemTone.admin => AdminTone.warning,
      PointsEntryItemTone.neutral => AdminTone.neutral,
    };

enum PointsEntryItemTone { gain, spend, admin, neutral }

PointsEntryItemTone _toneOf(PointsEntryKind kind) => switch (kind) {
      PointsEntryKind.invoiceEarn ||
      PointsEntryKind.shareReward =>
        PointsEntryItemTone.gain,
      PointsEntryKind.cashSettle ||
      PointsEntryKind.productRedeem =>
        PointsEntryItemTone.spend,
      PointsEntryKind.adminGrant ||
      PointsEntryKind.adminDeduct =>
        PointsEntryItemTone.admin,
      _ => PointsEntryItemTone.neutral,
    };

/// Points tab filter groups (sent to the server as entry types).
enum _LedgerGroup {
  all('كل الحركات', []),
  earned('المكتسبة', [PointsEntryKind.invoiceEarn, PointsEntryKind.shareReward]),
  redeemed(
      'المستبدلة', [PointsEntryKind.cashSettle, PointsEntryKind.productRedeem]),
  admin('التعديلات الإدارية',
      [PointsEntryKind.adminGrant, PointsEntryKind.adminDeduct]),
  other('أخرى', [
    PointsEntryKind.cashReserve,
    PointsEntryKind.cashRelease,
    PointsEntryKind.productReserve,
    PointsEntryKind.productRelease,
    PointsEntryKind.pointConversion,
  ]);

  const _LedgerGroup(this.label, this.kinds);
  final String label;
  final List<PointsEntryKind> kinds;
}

/// Customer profile: identity, balances and the complete history, read from
/// the Admin API only. Data the server does not return is shown as
/// unavailable, never estimated.
class CustomerProfilePage extends StatefulWidget {
  const CustomerProfilePage({
    required this.cubit,
    required this.customer,
    this.repository,
    this.deletionRequest,
    this.initialTab = CustomerProfileTab.info,
    super.key,
  });

  final AdminAppCubit cubit;
  final Customer customer;

  /// For the profile and history. Without it (some tests) those sections
  /// show as unavailable.
  final YallaCashRepository? repository;
  final AdminAccountDeletionRequest? deletionRequest;
  final CustomerProfileTab initialTab;

  @override
  State<CustomerProfilePage> createState() => _CustomerProfilePageState();
}

typedef _Requests = ({
  List<CashRedemptionRequest> cash,
  List<ProductRedemption> products,
});

class _CustomerProfilePageState extends State<CustomerProfilePage> {
  late CustomerProfileTab _tab = widget.initialTab;
  Future<AdminCustomerProfile>? _profile;
  Future<_Requests>? _requests;
  _LedgerGroup _ledgerGroup = _LedgerGroup.all;
  String? _purchaseStoreId;

  /// Bumped after a points change so the history lists load again.
  int _revision = 0;

  Customer get customer => widget.customer;

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  void _loadAll() {
    final repository = widget.repository;
    if (repository == null) return;
    _profile =
        Future.sync(() => repository.getAdminCustomerProfile(customer.id));
    _requests = () async {
      final results = await Future.wait<Object>([
        repository.listAdminCashRequests(),
        repository.listAdminProductRedemptions(),
      ]);
      return (
        cash: (results[0] as List<CashRedemptionRequest>)
            .where((r) => r.customerId == customer.id)
            .toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
        products: (results[1] as List<ProductRedemption>)
            .where((r) => r.customerId == customer.id)
            .toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
      );
    }();
  }

  void _reload() => setState(() {
        _revision++;
        _loadAll();
      });

  void _selectTab(CustomerProfileTab tab) {
    setState(() => _tab = tab);
    // Keep the tab in the address bar so reload and Back return to it.
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.replace('/customers/${customer.id}?tab=${tab.name}');
    }
  }

  Future<void> _adjust(bool grant) async {
    final ok =
        await _adjustCustomerPoints(context, widget.cubit, customer, grant);
    if (ok && mounted) _reload();
  }

  Future<void> _delete() async {
    final deleted = await _deleteCustomerFlow(context, widget.cubit,
        _DeletionTarget.fromState(widget.cubit.state, customer));
    if (deleted && mounted) {
      if (GoRouter.maybeOf(context) != null) {
        context.go(AdminSection.customers.path);
      } else {
        Navigator.of(context).maybePop();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<AdminCustomerProfile>(
      future: _profile,
      builder: (context, snapshot) {
        final profile = snapshot.data;
        final loading = _profile != null &&
            snapshot.connectionState != ConnectionState.done;
        final error = snapshot.error;
        return AdminPage(
          key: const Key('customer-profile'),
          children: [
            _header(profile),
            _badges(profile),
            const SizedBox(height: AdminSpace.xl),
            _financialCards(profile, loading),
            const SizedBox(height: AdminSpace.xl),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: AdminSpace.lg),
                child: _endpointMissing(error)
                    ? const AdminBanner(
                        key: Key('profile-endpoint-missing'),
                        tone: AdminTone.warning,
                        icon: Icons.cloud_off_outlined,
                        message: 'الخادم الحالي لا يوفّر ملف الزبون الكامل بعد '
                            '(واجهة قراءة جديدة لم تُنشر). تُعرض هنا البيانات '
                            'المتاحة فقط، دون أي أرقام تقديرية.',
                      )
                    : AdminBanner(
                        tone: AdminTone.danger,
                        message: 'تعذر تحميل ملف الزبون.',
                        action: TextButton(
                            onPressed: _reload,
                            child: const Text('إعادة المحاولة')),
                      ),
              ),
            Card(
              clipBehavior: Clip.antiAlias,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DefaultTabController(
                    length: CustomerProfileTab.values.length,
                    initialIndex: _tab.index,
                    child: TabBar(
                      key: const Key('profile-tabs'),
                      isScrollable: true,
                      tabAlignment: TabAlignment.start,
                      onTap: (i) => _selectTab(CustomerProfileTab.values[i]),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      tabs: [
                        for (final tab in CustomerProfileTab.values)
                          Tab(text: _tabLabel(tab, profile)),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: context.palette.border),
                  Padding(
                    padding: const EdgeInsets.all(AdminSpace.xl),
                    child: _tabBody(profile, loading, error),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  String _tabLabel(CustomerProfileTab tab, AdminCustomerProfile? profile) {
    if (profile == null) return tab.label;
    final count = switch (tab) {
      CustomerProfileTab.purchases => profile.purchaseCount,
      CustomerProfileTab.points => profile.ledgerEntryCount,
      CustomerProfileTab.adjustments =>
        profile.adminGrantCount + profile.adminDeductCount,
      CustomerProfileTab.cash => profile.pendingCashRequests +
          profile.settledCashRequests +
          profile.rejectedCashRequests,
      CustomerProfileTab.products => profile.pendingProductRedemptions +
          profile.fulfilledProductRedemptions +
          profile.rejectedProductRedemptions,
      CustomerProfileTab.stores => profile.stores.length,
      _ => null,
    };
    return count == null ? tab.label : '${tab.label} (${formatNumber(count)})';
  }

  Widget _header(AdminCustomerProfile? profile) {
    final p = context.palette;
    final name = profile?.name ?? customer.name;
    final initial = name.trim().isEmpty ? '؟' : name.trim().characters.first;
    return PageHeader(
      backTo: AdminSection.customers.path,
      backLabel: AdminSection.customers.label,
      leading: CircleAvatar(
        radius: 26,
        backgroundColor: p.infoSoft,
        child: Text(initial,
            style: TextStyle(
                color: p.info, fontWeight: FontWeight.w800, fontSize: 20)),
      ),
      title: name,
      subtitle: 'زبون منذ ${formatDate(customer.createdAt)}',
      actions: [
        OutlinedButton.icon(
          key: const Key('profile-grant-points'),
          onPressed: () => _adjust(true),
          icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
          label: const Text('منح نقاط'),
        ),
        OutlinedButton.icon(
          key: const Key('profile-deduct-points'),
          onPressed: () => _adjust(false),
          icon: const Icon(Icons.remove_circle_outline_rounded, size: 18),
          label: const Text('خصم نقاط'),
        ),
      ],
    );
  }

  Widget _badges(AdminCustomerProfile? profile) {
    final open = profile?.openDeletionRequest;
    final requestedAt = open?.requestedAt ?? widget.deletionRequest?.requestedAt;
    return Wrap(spacing: AdminSpace.sm, runSpacing: AdminSpace.sm, children: [
      if (profile == null || (profile.isActive && profile.deletedAt == null))
        const StatusBadge('الحساب نشط',
            tone: AdminTone.success, icon: Icons.verified_outlined)
      else
        const StatusBadge('الحساب غير نشط',
            tone: AdminTone.danger, icon: Icons.block_outlined),
      StatusBadge('الدخول: ${_authMethodLabel(customer.authMethod)}',
          icon: Icons.login_rounded),
      if (requestedAt != null)
        StatusBadge('طلب حذف منذ ${formatDate(requestedAt)}',
            tone: AdminTone.warning, icon: Icons.person_remove_outlined),
      if (profile != null && !profile.ledgerMatchesBalance)
        const StatusBadge('سجل النقاط لا يطابق الرصيد',
            tone: AdminTone.warning, icon: Icons.rule_outlined),
    ]);
  }

  Widget _financialCards(AdminCustomerProfile? profile, bool loading) {
    final missing = profile == null;
    final balance = profile?.pointsBalance ?? customer.pointsBalance;
    final cashValue = profile?.balanceCashValueSyp;
    return StatGrid(children: [
      StatCard(
        label: 'رصيد النقاط',
        value: _points(balance),
        icon: Icons.stars_outlined,
        caption: cashValue == null
            ? null
            : 'تعادل ${_syp(cashValue)} بقيمة النقطة الحالية',
      ),
      StatCard(
        label: 'إجمالي المشتريات',
        value: missing ? (loading ? '…' : '') : _syp(profile.totalPurchasesSyp),
        unavailable: missing && !loading,
        icon: Icons.shopping_bag_outlined,
        tone: AdminTone.neutral,
        caption: missing
            ? null
            : '${formatNumber(profile.purchaseCount)} عملية شراء',
      ),
      StatCard(
        label: 'النقاط المكتسبة',
        value: missing ? (loading ? '…' : '') : _points(profile.totalEarnedPoints),
        unavailable: missing && !loading,
        icon: Icons.trending_up_rounded,
        tone: AdminTone.success,
        caption: missing
            ? null
            : 'مشتريات ${formatNumber(profile.pointsEarnedFromPurchases)} · مشاركة ${formatNumber(profile.shareRewardPoints)}',
      ),
      StatCard(
        label: 'النقاط المستبدلة',
        value:
            missing ? (loading ? '…' : '') : _points(profile.totalRedeemedPoints),
        unavailable: missing && !loading,
        icon: Icons.redeem_outlined,
        tone: AdminTone.info,
        caption: missing
            ? null
            : 'كاش ${formatNumber(profile.redeemedCashPoints)} · منتجات ${formatNumber(profile.redeemedProductPoints)}',
      ),
    ]);
  }

  Widget _tabBody(
      AdminCustomerProfile? profile, bool loading, Object? profileError) {
    final repository = widget.repository;
    if (repository == null && _tab != CustomerProfileTab.account) {
      return _tab == CustomerProfileTab.info
          ? _infoTab(null, false)
          : _unavailable();
    }
    return switch (_tab) {
      CustomerProfileTab.info => _infoTab(profile, loading),
      CustomerProfileTab.purchases => _purchasesTab(repository!, profile),
      CustomerProfileTab.points => _ledgerTab(repository!, adminOnly: false),
      CustomerProfileTab.adjustments => _ledgerTab(repository!, adminOnly: true),
      CustomerProfileTab.cash => _requestsBuilder(_cashTable),
      CustomerProfileTab.products => _requestsBuilder(_productsTable),
      CustomerProfileTab.stores => _storesTab(profile, loading, profileError),
      CustomerProfileTab.notes =>
        CustomerNotesTab(customerId: customer.id, repository: repository!),
      CustomerProfileTab.account => _accountTab(profile),
    };
  }

  // ---- Info

  Widget _infoTab(AdminCustomerProfile? profile, bool loading) {
    String pending(String? value, {String none = 'غير متاح'}) =>
        value ?? (loading ? '…' : none);
    final email = profile?.email ?? widget.deletionRequest?.email;
    final contactPhone = profile?.contactPhone ?? customer.contactPhone;
    final cityName = profile?.cityName;
    final governorate = profile?.governorateName ??
        (customer.governorate.isEmpty ? null : customer.governorate);
    final lastAt = profile?.lastActivityAt;
    final status = profile == null
        ? 'نشط'
        : profile.deletedAt != null
            ? 'محذوف (بلا بيانات شخصية)'
            : profile.isActive
                ? 'نشط'
                : 'موقوف';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('البيانات الشخصية', style: context.text.titleMedium),
      const SizedBox(height: AdminSpace.md),
      InfoGrid(items: [
        InfoItem('الاسم الكامل', profile?.name ?? customer.name),
        InfoItem('معرّف الزبون', customer.id, ltr: true),
        InfoItem('رقم الهاتف', profile?.phone ?? customer.phone ?? 'غير مسجل',
            ltr: (profile?.phone ?? customer.phone) != null),
        InfoItem(
          'رقم الواتساب',
          contactPhone ?? (profile == null ? pending(null) : 'لم يضفه الزبون'),
          ltr: contactPhone != null,
          unavailable: contactPhone == null && profile == null && !loading,
          child: contactPhone == null
              ? null
              : _WhatsAppContact(number: contactPhone),
          note: contactPhone == null ? null : 'رقم للتواصل فقط، غير موثّق برمز',
        ),
        InfoItem(
          'البريد الإلكتروني',
          email ?? (profile == null ? pending(null) : 'غير مسجل'),
          ltr: email != null,
          unavailable: email == null && profile == null && !loading,
        ),
        InfoItem('المحافظة', governorate ?? 'غير محددة'),
        InfoItem(
          'المدينة',
          customer.cityId == null
              ? 'لم يحددها الزبون'
              : pending(cityName, none: 'غير متاحة'),
          unavailable: customer.cityId != null && cityName == null && !loading,
        ),
        InfoItem('تاريخ التسجيل', formatDate(customer.createdAt)),
        InfoItem(
          'آخر نشاط مسجّل',
          lastAt == null
              ? (profile == null ? pending(null) : 'لا يوجد نشاط مسجّل')
              : _dateTime(lastAt),
          unavailable: profile == null && !loading,
          note: lastAt == null ? null : _activityLabel(profile?.lastActivitySource),
        ),
        InfoItem('طريقة التسجيل', _authMethodLabel(customer.authMethod)),
        InfoItem('حالة الحساب', status),
      ]),
      const SizedBox(height: AdminSpace.xxl),
      Text('الملخص المالي', style: context.text.titleMedium),
      const SizedBox(height: AdminSpace.md),
      if (profile == null)
        loading
            ? const AdminSkeleton(rows: 3)
            : const AdminEmptyState(
                compact: true,
                icon: Icons.cloud_off_outlined,
                title: 'الملخص المالي غير متاح',
                message: 'يتطلب واجهة ملف الزبون على الخادم.',
              )
      else ...[
        InfoGrid(items: [
          InfoItem('رصيد النقاط', _points(profile.pointsBalance),
              note: profile.balanceCashValueSyp == null
                  ? null
                  : '≈ ${_syp(profile.balanceCashValueSyp!)}'),
          InfoItem('إجمالي المشتريات', _syp(profile.totalPurchasesSyp)),
          InfoItem('عدد عمليات الشراء', formatNumber(profile.purchaseCount)),
          InfoItem(
              'أول / آخر شراء',
              profile.firstPurchaseAt == null
                  ? 'لا توجد مشتريات'
                  : '${formatDate(profile.firstPurchaseAt!)} — ${formatDate(profile.lastPurchaseAt!)}'),
          InfoItem('نقاط من المشتريات',
              _points(profile.pointsEarnedFromPurchases)),
          InfoItem('مكافآت المشاركة', _points(profile.shareRewardPoints)),
          InfoItem('منح إداري',
              '${_points(profile.adminGrantedPoints)} (${profile.adminGrantCount})'),
          InfoItem('خصم إداري',
              '${_points(profile.adminDeductedPoints)} (${profile.adminDeductCount})'),
          InfoItem('مستبدلة كاش', _points(profile.redeemedCashPoints),
              note: 'كاش مُسلَّم ${_syp(profile.settledCashSyp)}'),
          InfoItem('مستبدلة منتجات', _points(profile.redeemedProductPoints)),
          if (profile.pointValueChangePoints != 0)
            InfoItem('تعديل قيمة النقطة',
                _signedPoints(profile.pointValueChangePoints)),
          InfoItem(
              'طلبات معلقة',
              formatNumber(profile.pendingCashRequests +
                  profile.pendingProductRedemptions)),
        ]),
        if (!profile.ledgerMatchesBalance) ...[
          const SizedBox(height: AdminSpace.lg),
          AdminBanner(
            tone: AdminTone.warning,
            message: 'مجموع حركات النقاط المسجلة (${_signedPoints(profile.ledgerNet)}) '
                'لا يساوي الرصيد الحالي (${formatNumber(profile.pointsBalance)}). '
                'غالباً لأن جزءاً من الرصيد أقدم من سجل الحركات. الرصيد المعروض '
                'هو الرصيد الفعلي المخزّن.',
          ),
        ],
      ],
    ]);
  }

  // ---- Purchases

  Widget _purchasesTab(
      YallaCashRepository repository, AdminCustomerProfile? profile) {
    final stores = profile?.stores ?? const <CustomerStoreSummary>[];
    return _HistoryTable<CustomerPurchase>(
      key: ValueKey('purchases-$_purchaseStoreId-$_revision'),
      load: (cursor, range) => repository.listCustomerPurchases(customer.id,
          cursor: cursor, range: range, storeId: _purchaseStoreId, limit: 50),
      searchHint: 'بحث باسم المحل في السجلات المحمّلة',
      searchText: (t) => '${t.storeName} ${t.id}',
      emptyTitle: 'لا توجد مشتريات',
      emptyIcon: Icons.receipt_long_outlined,
      toolbar: [
        if (stores.isNotEmpty)
          SizedBox(
            width: 220,
            child: DropdownButtonFormField<String?>(
              key: const Key('purchases-store'),
              initialValue: _purchaseStoreId,
              isExpanded: true,
              decoration:
                  const InputDecoration(labelText: 'المحل', isDense: true),
              items: [
                const DropdownMenuItem(value: null, child: Text('كل المحلات')),
                for (final s in stores)
                  DropdownMenuItem(
                      value: s.storeId,
                      child: Text(s.storeName, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setState(() => _purchaseStoreId = v),
            ),
          ),
      ],
      columns: [
        AdminColumn(
          label: 'التاريخ',
          flex: 3,
          sortValue: (t) => t.createdAt,
          cell: (context, t) => CellText(_dateTime(t.createdAt)),
        ),
        AdminColumn(
          label: 'المحل',
          flex: 4,
          sortValue: (t) => t.storeName,
          cell: (context, t) => CellText(
              t.storeName.isEmpty ? 'محل محذوف' : t.storeName,
              bold: true),
        ),
        AdminColumn(
          label: 'المبلغ',
          flex: 3,
          numeric: true,
          sortValue: (t) => t.amountSyp,
          cell: (context, t) => CellText(_syp(t.amountSyp)),
        ),
        AdminColumn(
          label: 'النقاط المكتسبة',
          flex: 2,
          numeric: true,
          sortValue: (t) => t.pointsEarned,
          cell: (context, t) =>
              CellText('+${formatNumber(t.pointsEarned)}', bold: true),
        ),
      ],
    );
  }

  // ---- Points ledger

  Widget _ledgerTab(YallaCashRepository repository, {required bool adminOnly}) {
    final group = adminOnly ? _LedgerGroup.admin : _ledgerGroup;
    return _HistoryTable<PointsLedgerItem>(
      key: ValueKey('ledger-$adminOnly-${group.name}-$_revision'),
      load: (cursor, range) => repository.listCustomerPointsLedger(customer.id,
          cursor: cursor, range: range, kinds: group.kinds, limit: 50),
      searchHint: adminOnly
          ? 'بحث في الملاحظات'
          : 'بحث بالنوع أو المحل أو الملاحظة',
      searchText: (e) =>
          '${_ledgerKindLabel(e.kind)} ${e.storeName ?? ''} ${e.note ?? ''}',
      emptyTitle:
          adminOnly ? 'لا توجد تعديلات إدارية' : 'لا توجد حركات نقاط',
      emptyIcon: adminOnly ? Icons.tune_rounded : Icons.swap_vert_rounded,
      note: adminOnly
          ? 'لا يسجّل الخادم اسم المسؤول الذي نفّذ التعديل؛ تُعرض الملاحظة المكتوبة عند التنفيذ.'
          : null,
      toolbar: [
        if (!adminOnly)
          SizedBox(
            width: 200,
            child: DropdownButtonFormField<_LedgerGroup>(
              key: const Key('ledger-group'),
              initialValue: _ledgerGroup,
              isExpanded: true,
              decoration:
                  const InputDecoration(labelText: 'النوع', isDense: true),
              items: [
                for (final g in _LedgerGroup.values)
                  DropdownMenuItem(value: g, child: Text(g.label)),
              ],
              onChanged: (g) => setState(() => _ledgerGroup = g!),
            ),
          ),
      ],
      columns: [
        AdminColumn(
          label: 'التاريخ',
          flex: 3,
          sortValue: (e) => e.createdAt,
          cell: (context, e) => CellText(_dateTime(e.createdAt)),
        ),
        AdminColumn(
          label: 'النوع',
          flex: 3,
          sortValue: (e) => e.kind.index,
          cell: (context, e) => Align(
            alignment: AlignmentDirectional.centerStart,
            child: StatusBadge(_ledgerKindLabel(e.kind),
                tone: _ledgerTone(_toneOf(e.kind))),
          ),
        ),
        AdminColumn(
          label: 'النقاط',
          flex: 2,
          numeric: true,
          sortValue: (e) => e.pointsDelta,
          cell: (context, e) => CellText(_signedPoints(e.pointsDelta),
              bold: true, muted: e.pointsDelta == 0),
        ),
        AdminColumn(
          label: 'الرصيد بعدها',
          flex: 2,
          numeric: true,
          mobile: false,
          sortValue: (e) => e.balanceAfter,
          cell: (context, e) => CellText(formatNumber(e.balanceAfter)),
        ),
        AdminColumn(
          label: adminOnly ? 'الملاحظة' : 'التفاصيل',
          flex: 4,
          cell: (context, e) {
            final detail = e.note ?? e.storeName;
            return detail == null
                ? const CellText('—', muted: true)
                : CellText(detail);
          },
        ),
      ],
    );
  }

  // ---- Cash and product requests (existing endpoints)

  Widget _requestsBuilder(Widget Function(_Requests?, bool, bool) table) =>
      FutureBuilder<_Requests>(
        future: _requests,
        builder: (context, snapshot) => table(
          snapshot.data,
          snapshot.connectionState != ConnectionState.done,
          snapshot.hasError,
        ),
      );

  Widget _cashTable(_Requests? requests, bool loading, bool failed) =>
      AdminDataTable<CashRedemptionRequest>(
        rows: requests?.cash ?? const [],
        loading: loading,
        error: failed ? 'تعذر تحميل طلبات الكاش.' : null,
        onRetry: _reload,
        initialSort: 0,
        pageSize: 10,
        emptyTitle: 'لا توجد طلبات كاش لهذا الزبون',
        emptyIcon: Icons.payments_outlined,
        filters: [
          for (final status in CashRequestStatus.values)
            AdminFilter(_cashStatusLabel(status), (r) => r.status == status),
        ],
        columns: [
          AdminColumn(
            label: 'التاريخ',
            sortValue: (r) => r.createdAt,
            cell: (context, r) => CellText(_dateTime(r.createdAt)),
          ),
          AdminColumn(
            label: 'النقاط',
            numeric: true,
            sortValue: (r) => r.pointsRequested,
            cell: (context, r) => CellText(_points(r.pointsRequested), bold: true),
          ),
          AdminColumn(
            label: 'المبلغ',
            numeric: true,
            sortValue: (r) => r.cashValueSyp,
            cell: (context, r) => CellText(_syp(r.cashValueSyp)),
          ),
          AdminColumn(
            label: 'الحالة',
            cell: (context, r) => StatusBadge(_cashStatusLabel(r.status),
                tone: _cashStatusTone(r.status)),
          ),
          AdminColumn(
            label: 'تاريخ الإنهاء',
            sortValue: (r) => r.settledAt,
            cell: (context, r) => CellText(
                r.settledAt == null ? '—' : formatDate(r.settledAt!),
                muted: true),
          ),
        ],
      );

  Widget _productsTable(_Requests? requests, bool loading, bool failed) =>
      AdminDataTable<ProductRedemption>(
        rows: requests?.products ?? const [],
        loading: loading,
        error: failed ? 'تعذر تحميل طلبات المنتجات.' : null,
        onRetry: _reload,
        initialSort: 0,
        pageSize: 10,
        emptyTitle: 'لا توجد طلبات منتجات لهذا الزبون',
        emptyIcon: Icons.card_giftcard_outlined,
        filters: [
          for (final status in RedemptionStatus.values)
            AdminFilter(
                _redemptionStatusLabel(status), (r) => r.status == status),
        ],
        columns: [
          AdminColumn(
            label: 'التاريخ',
            sortValue: (r) => r.createdAt,
            cell: (context, r) => CellText(_dateTime(r.createdAt)),
          ),
          AdminColumn(
            label: 'المنتج',
            flex: 3,
            sortValue: (r) => r.productName ?? r.productId,
            cell: (context, r) =>
                CellText(r.productName ?? r.productId, bold: true),
          ),
          AdminColumn(
            label: 'النقاط',
            numeric: true,
            sortValue: (r) => r.pointsCostSnapshot,
            cell: (context, r) => CellText(_points(r.pointsCostSnapshot)),
          ),
          AdminColumn(
            label: 'رقم الاستلام',
            cell: (context, r) => (r.phoneNumber ?? '').isEmpty
                ? const CellText('—', muted: true)
                : CellText(r.phoneNumber!, ltr: true),
          ),
          AdminColumn(
            label: 'الحالة',
            cell: (context, r) => StatusBadge(
                _redemptionStatusLabel(r.status),
                tone: _redemptionStatusTone(r.status)),
          ),
        ],
      );

  // ---- Stores

  Widget _storesTab(
      AdminCustomerProfile? profile, bool loading, Object? error) {
    if (profile == null) {
      if (loading) return const AdminSkeleton(rows: 4);
      return _endpointMissing(error)
          ? _serverMissing()
          : AdminErrorState(
              message: 'تعذر تحميل المحلات.', onRetry: _reload);
    }
    return AdminDataTable<CustomerStoreSummary>(
      rows: profile.stores,
      subtitle: 'من عمليات الشراء المسجلة فقط؛ لا يُسجَّل الموقع.',
      searchHint: 'بحث باسم المحل',
      searchText: (s) => s.storeName,
      emptyTitle: 'لم يشترِ من أي محل بعد',
      emptyIcon: Icons.storefront_outlined,
      pageSize: 10,
      onRowTap: (s) {
        setState(() => _purchaseStoreId = s.storeId);
        _selectTab(CustomerProfileTab.purchases);
      },
      columns: [
        AdminColumn(
          label: 'المحل',
          flex: 4,
          sortValue: (s) => s.storeName,
          cell: (context, s) => CellText(
              s.storeName.isEmpty ? 'محل محذوف' : s.storeName,
              bold: true),
        ),
        AdminColumn(
          label: 'العمليات',
          flex: 2,
          numeric: true,
          sortValue: (s) => s.transactionCount,
          cell: (context, s) => CellText(formatNumber(s.transactionCount)),
        ),
        AdminColumn(
          label: 'المشتريات',
          flex: 3,
          numeric: true,
          sortValue: (s) => s.totalAmountSyp,
          cell: (context, s) => CellText(_syp(s.totalAmountSyp)),
        ),
        AdminColumn(
          label: 'النقاط',
          flex: 2,
          numeric: true,
          mobile: false,
          sortValue: (s) => s.pointsEarned,
          cell: (context, s) => CellText(formatNumber(s.pointsEarned)),
        ),
        AdminColumn(
          label: 'آخر شراء',
          flex: 3,
          sortValue: (s) => s.lastPurchaseAt,
          cell: (context, s) => CellText(
              s.lastPurchaseAt == null ? '—' : formatDate(s.lastPurchaseAt!),
              muted: true),
        ),
      ],
    );
  }

  Widget _unavailable() => const AdminEmptyState(
      icon: Icons.cloud_off_outlined,
      title: 'غير متاح هنا',
      message: 'افتح ملف الزبون من لوحة التحكم لعرض السجل.');

  // ---- Account

  Widget _accountTab(AdminCustomerProfile? profile) {
    final p = context.palette;
    final request = widget.deletionRequest;
    final records = profile?.deletionRequests ?? const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('طلبات حذف الحساب', style: context.text.titleMedium),
        const SizedBox(height: AdminSpace.sm),
        if (records.isEmpty && request == null)
          Text('لا يوجد طلب حذف لهذا الزبون.',
              style:
                  context.text.bodyMedium?.copyWith(color: p.textSecondary))
        else ...[
          if (request != null)
            InfoGrid(items: [
              InfoItem('تاريخ الطلب المفتوح', formatDate(request.requestedAt)),
              InfoItem('الرصيد عند المراجعة', _points(request.pointsBalance)),
              InfoItem('طلبات معلقة',
                  '${request.pendingCashRequests + request.pendingProductRedemptions}'),
            ]),
          for (final r in records.where((r) => !r.isOpen))
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.history_rounded),
              title: Text('طلب ${r.source == 'ADMIN' ? 'إداري' : 'من التطبيق'} '
                  'بتاريخ ${formatDate(r.requestedAt)}'),
              subtitle: Text(r.completedAt == null
                  ? 'مكتمل'
                  : 'نُفّذ بتاريخ ${formatDate(r.completedAt!)}'),
            ),
        ],
        const SizedBox(height: AdminSpace.xl),
        Divider(color: p.border),
        const SizedBox(height: AdminSpace.lg),
        Text('حذف الحساب', style: context.text.titleMedium),
        const SizedBox(height: 4),
        Text(
            'تُحذف البيانات الشخصية وبيانات الدخول نهائياً، وتبقى سجلات '
            'المشتريات والتسويات والعمولات دون اسم الزبون. لا يمكن التراجع.',
            style: context.text.bodySmall),
        const SizedBox(height: AdminSpace.lg),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton.icon(
            key: const Key('profile-delete-account'),
            style: FilledButton.styleFrom(
                backgroundColor: p.danger, foregroundColor: Colors.white),
            onPressed: _delete,
            icon: const Icon(Icons.person_remove_outlined, size: 18),
            label: const Text('حذف الحساب'),
          ),
        ),
      ],
    );
  }
}

Widget _serverMissing() => const AdminEmptyState(
      key: Key('history-endpoint-missing'),
      icon: Icons.cloud_off_outlined,
      title: 'السجل غير متاح على الخادم الحالي',
      message: 'يتطلب نشر واجهة القراءة الجديدة لملف الزبون. لا تُعرض أرقام '
          'تقديرية.',
    );

/// Date presets for the history lists. [custom] opens a date range picker.
enum _RangePreset {
  all('كل الفترات'),
  days30('آخر 30 يوماً'),
  days90('آخر 90 يوماً'),
  thisYear('هذه السنة'),
  custom('فترة محددة');

  const _RangePreset(this.label);
  final String label;
}

/// A server-paged history list: date filter, "load more", and the table's
/// own search, sort and pages over what has been loaded.
class _HistoryTable<T> extends StatefulWidget {
  const _HistoryTable({
    required this.load,
    required this.columns,
    required this.searchText,
    required this.searchHint,
    required this.emptyTitle,
    required this.emptyIcon,
    this.toolbar = const [],
    this.note,
    super.key,
  });

  final Future<HistoryPage<T>> Function(String? cursor, HistoryRange range)
      load;
  final List<AdminColumn<T>> columns;
  final String Function(T row) searchText;
  final String searchHint;
  final String emptyTitle;
  final IconData emptyIcon;
  final List<Widget> toolbar;
  final String? note;

  @override
  State<_HistoryTable<T>> createState() => _HistoryTableState<T>();
}

class _HistoryTableState<T> extends State<_HistoryTable<T>> {
  final List<T> _rows = [];
  String? _cursor;
  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;
  _RangePreset _preset = _RangePreset.all;
  HistoryRange _range = HistoryRange.all;

  /// Drops results of a request that a newer filter replaced.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _fetch(reset: true);
  }

  Future<void> _fetch({required bool reset}) async {
    final generation = reset ? ++_generation : _generation;
    setState(() {
      if (reset) {
        _loading = true;
        _error = null;
      } else {
        _loadingMore = true;
      }
    });
    try {
      final page = await widget.load(reset ? null : _cursor, _range);
      if (!mounted || generation != _generation) return;
      setState(() {
        if (reset) _rows.clear();
        _rows.addAll(page.items);
        _cursor = page.nextCursor;
      });
    } catch (e) {
      if (!mounted || generation != _generation) return;
      if (reset) {
        setState(() => _error = e);
      } else {
        showAdminSnack(context, 'تعذر تحميل المزيد.', error: true);
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  Future<void> _choose(_RangePreset preset) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    HistoryRange? range;
    switch (preset) {
      case _RangePreset.all:
        range = HistoryRange.all;
      case _RangePreset.days30:
        range = HistoryRange(from: today.subtract(const Duration(days: 29)));
      case _RangePreset.days90:
        range = HistoryRange(from: today.subtract(const Duration(days: 89)));
      case _RangePreset.thisYear:
        range = HistoryRange(from: DateTime(now.year));
      case _RangePreset.custom:
        final picked = await showDateRangePicker(
          context: context,
          firstDate: DateTime(2024),
          lastDate: today,
          initialDateRange: _range.from == null
              ? null
              : DateTimeRange(
                  start: _range.from!,
                  end: (_range.to ?? today.add(const Duration(days: 1)))
                      .subtract(const Duration(days: 1))),
        );
        if (picked == null) return;
        range = HistoryRange(
            from: picked.start, to: picked.end.add(const Duration(days: 1)));
    }
    setState(() {
      _preset = preset;
      _range = range!;
    });
    await _fetch(reset: true);
  }

  String get _rangeCaption {
    if (_preset != _RangePreset.custom) return _preset.label;
    final end = _range.to!.subtract(const Duration(days: 1));
    return '${formatDate(_range.from!)} — ${formatDate(end)}';
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null && _endpointMissing(_error)) return _serverMissing();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: AdminSpace.sm, runSpacing: AdminSpace.sm, children: [
        for (final preset in _RangePreset.values)
          ChoiceChip(
            key: Key('history-range-${preset.name}'),
            label: Text(preset == _preset && preset == _RangePreset.custom
                ? _rangeCaption
                : preset.label),
            selected: preset == _preset,
            onSelected: (_) => _choose(preset),
          ),
      ]),
      if (widget.note != null) ...[
        const SizedBox(height: AdminSpace.md),
        AdminBanner(message: widget.note!, icon: Icons.info_outline_rounded),
      ],
      const SizedBox(height: AdminSpace.lg),
      AdminDataTable<T>(
        rows: List.unmodifiable(_rows),
        loading: _loading,
        error: _error == null ? null : 'تعذر تحميل السجل.',
        onRetry: () => _fetch(reset: true),
        searchHint: widget.searchHint,
        searchText: widget.searchText,
        toolbar: widget.toolbar,
        pageSize: 25,
        emptyTitle: _range.isAll ? widget.emptyTitle : 'لا توجد سجلات في هذه الفترة',
        emptyIcon: widget.emptyIcon,
        columns: widget.columns,
      ),
      if (!_loading && _error == null) ...[
        const SizedBox(height: AdminSpace.md),
        Row(children: [
          Expanded(
            child: Text(
              _cursor == null
                  ? 'تم تحميل كل السجلات (${formatNumber(_rows.length)})'
                  : 'محمّل ${formatNumber(_rows.length)} سجل',
              style: context.text.bodySmall
                  ?.copyWith(color: context.palette.textMuted),
            ),
          ),
          if (_cursor != null)
            OutlinedButton.icon(
              key: const Key('history-load-more'),
              onPressed: _loadingMore ? null : () => _fetch(reset: false),
              icon: _loadingMore
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.expand_more_rounded, size: 18),
              label: const Text('تحميل المزيد'),
            ),
        ]),
      ],
    ]);
  }
}


/// Internal notes about a customer, with author and date. Never shown to the
/// customer. Adding and removing needs the "customer notes" permission.
class CustomerNotesTab extends StatefulWidget {
  const CustomerNotesTab(
      {required this.customerId, required this.repository, super.key});

  final String customerId;
  final YallaCashRepository repository;

  @override
  State<CustomerNotesTab> createState() => _CustomerNotesTabState();
}

class _CustomerNotesTabState extends State<CustomerNotesTab> {
  final _body = TextEditingController();
  var _version = 0;
  var _saving = false;

  PlatformApi get _api => PlatformApi(widget.repository);

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final text = _body.text.trim();
    if (text.isEmpty) return;
    setState(() => _saving = true);
    final ok = await runAdminAction(
      context,
      () => _api.addCustomerNote(widget.customerId, text),
      success: 'أُضيفت الملاحظة.',
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (ok) {
        _body.clear();
        _version++;
      }
    });
  }

  Future<void> _delete(CustomerNote note) async {
    final sure = await confirmAdminAction(
      context,
      title: 'حذف الملاحظة',
      message: 'ستُحذف الملاحظة نهائياً، ويبقى الحذف مسجلاً في سجل التدقيق.',
      confirmLabel: 'حذف',
      danger: true,
    );
    if (!sure || !mounted) return;
    final ok = await runAdminAction(
      context,
      () => _api.deleteCustomerNote(widget.customerId, note.id),
      success: 'حُذفت الملاحظة.',
    );
    if (ok && mounted) setState(() => _version++);
  }

  @override
  Widget build(BuildContext context) {
    final canWrite = AdminScope.maybeOf(context)
            ?.state
            .access
            ?.can(AdminPermissions.customersNotes) ??
        true;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (canWrite)
          SectionCard(
            title: 'ملاحظة جديدة',
            subtitle: 'تظهر لفريق الإدارة فقط، مع اسمك وتاريخ الإضافة.',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const Key('customer-note-body'),
                  controller: _body,
                  maxLength: 2000,
                  maxLines: 3,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: 'نص الملاحظة'),
                ),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FilledButton.icon(
                    key: const Key('customer-note-add'),
                    onPressed:
                        _saving || _body.text.trim().isEmpty ? null : _add,
                    icon: const Icon(Icons.note_add_outlined, size: 18),
                    label: const Text('إضافة'),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: AdminSpace.lg),
        PlatformLoader<List<CustomerNote>>(
          key: const Key('customer-notes'),
          api: _api,
          reloadKey: _version,
          load: (api) => api.customerNotes(widget.customerId),
          builder: (context, notes, _) => notes.isEmpty
              ? const Card(
                  child: AdminEmptyState(
                    icon: Icons.sticky_note_2_outlined,
                    title: 'لا توجد ملاحظات',
                  ),
                )
              : Card(
                  child: Column(children: [
                    for (final note in notes)
                      ListTile(
                        key: Key('customer-note-${note.id}'),
                        leading: const Icon(Icons.sticky_note_2_outlined),
                        title: Text(note.body),
                        subtitle: Text(
                            '${note.authorName} • ${dateTimeLabel(note.createdAt)}'),
                        trailing: canWrite
                            ? IconButton(
                                tooltip: 'حذف',
                                onPressed: () => _delete(note),
                                icon: const Icon(Icons.delete_outline_rounded),
                              )
                            : null,
                      ),
                  ]),
                ),
        ),
      ],
    );
  }
}

/// The customer's unverified WhatsApp number with a button that opens the chat.
class _WhatsAppContact extends StatelessWidget {
  const _WhatsAppContact({required this.number});

  final String number;

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: AdminSpace.md,
        runSpacing: AdminSpace.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SelectableText(number,
              textDirection: TextDirection.ltr,
              style: context.text.bodyMedium),
          OutlinedButton.icon(
            key: const Key('customer-whatsapp'),
            onPressed: () => unawaited(_open(context)),
            icon: const Icon(Icons.chat_outlined, size: 18),
            label: const Text('مراسلة عبر واتساب'),
          ),
        ],
      );

  Future<void> _open(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    var opened = false;
    try {
      opened = await launchUrl(whatsAppChatUri(number),
          mode: LaunchMode.externalApplication);
    } on Object {
      opened = false;
    }
    if (!opened) {
      messenger.showSnackBar(
          const SnackBar(content: Text('تعذر فتح واتساب على هذا الجهاز.')));
    }
  }
}
