part of '../admin_app.dart';

/// `/stores/:id`: resolves the store from the loaded admin data.
class StoreDetailRoute extends StatelessWidget {
  const StoreDetailRoute({required this.storeId, super.key});

  final String storeId;

  @override
  Widget build(BuildContext context) {
    final scope = AdminScope.of(context);
    final state = scope.state;
    final store = state.stores.where((s) => s.id == storeId).firstOrNull;
    if (store == null) {
      return _MissingEntity(
        loading: state.status == LoadStatus.loading ||
            state.status == LoadStatus.initial,
        title: 'المحل غير موجود',
        backTo: AdminSection.stores.path,
        backLabel: AdminSection.stores.label,
      );
    }
    return StoreDetailPage(
      key: ValueKey('store-detail-$storeId'),
      cubit: scope.cubit,
      repository: scope.repository,
      store: store,
      stores: state.stores,
    );
  }
}

enum _StoreTab { info, offers, proximity, accounts, settlement }

/// One store: its details, offers, proximity alert, login accounts and the
/// current settlement cycle. Every value comes from the existing admin APIs.
class StoreDetailPage extends StatefulWidget {
  const StoreDetailPage({
    required this.cubit,
    required this.repository,
    required this.store,
    required this.stores,
    super.key,
  });

  final AdminAppCubit cubit;
  final YallaCashRepository repository;
  final PartnerStore store;
  final List<PartnerStore> stores;

  @override
  State<StoreDetailPage> createState() => _StoreDetailPageState();
}

class _StoreDetailPageState extends State<StoreDetailPage> {
  _StoreTab _tab = _StoreTab.info;
  String? _governorateName;
  String? _cityName;
  bool _placesFailed = false;
  StoreProximityAlert? _alert;
  bool _alertLoading = true;
  bool _alertFailed = false;

  PartnerStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    _loadPlaces();
    _loadAlert();
    widget.cubit.loadStoreOffers(store.id);
  }

  Future<void> _loadPlaces() async {
    try {
      final governorates = await widget.repository.listAdminGovernorates();
      final cities = await widget.repository
          .listAdminCities(governorateId: store.governorateId);
      if (!mounted) return;
      setState(() {
        _governorateName = governorates
            .where((g) => g.id == store.governorateId)
            .firstOrNull
            ?.nameAr;
        _cityName =
            cities.where((c) => c.id == store.cityId).firstOrNull?.nameAr;
      });
    } catch (_) {
      if (mounted) setState(() => _placesFailed = true);
    }
  }

  Future<void> _loadAlert() async {
    setState(() {
      _alertLoading = true;
      _alertFailed = false;
    });
    try {
      final alert = await widget.repository.getStoreProximityAlert(store.id);
      if (mounted) setState(() => _alert = alert);
    } catch (_) {
      if (mounted) setState(() => _alertFailed = true);
    } finally {
      if (mounted) setState(() => _alertLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AdminScope.maybeOf(context)?.state ?? widget.cubit.state;
    final offers = state.offersFor(store.id);
    final accounts =
        state.merchantAccounts.where((a) => a.storeId == store.id).toList();
    final settlement =
        state.settlements.where((s) => s.storeId == store.id).firstOrNull;
    final p = context.palette;

    return AdminPage(children: [
      PageHeader(
        title: store.name,
        subtitle: store.category.isEmpty ? null : store.category,
        backTo: AdminSection.stores.path,
        backLabel: AdminSection.stores.label,
        leading: _StoreLogo(store: store, size: 48),
        actions: [
          _StoreActions(
            cubit: widget.cubit,
            partner: store,
            stores: widget.stores.where((s) => s.isActive).toList(),
            repository: widget.repository,
            large: true,
            onDeleted: () => adminGoBack(context, AdminSection.stores.path),
            onProximitySaved: _loadAlert,
          ),
        ],
      ),
      Wrap(spacing: AdminSpace.sm, runSpacing: AdminSpace.sm, children: [
        store.isActive
            ? const StatusBadge('نشط', tone: AdminTone.success)
            : const StatusBadge('غير نشط'),
        if (store.cityId == null)
          const StatusBadge('بدون مدينة', tone: AdminTone.warning),
        if (store.coordinates == null)
          const StatusBadge('بدون إحداثيات', tone: AdminTone.warning),
      ]),
      const SizedBox(height: AdminSpace.lg),
      StatGrid(children: [
        StatCard(
          label: 'العمولة',
          value: '${_formatRate(store.commissionRate)}%',
          icon: Icons.percent_rounded,
        ),
        StatCard(
          label: 'مبيعات الدورة الحالية',
          value: settlement == null ? '' : _syp(settlement.totalSalesSyp),
          unavailable: settlement == null,
          icon: Icons.point_of_sale_outlined,
          tone: AdminTone.neutral,
          caption: settlement == null
              ? null
              : '${formatNumber(settlement.transactionCount)} عملية',
        ),
        StatCard(
          label: 'العمولة المستحقة',
          value: settlement == null ? '' : _syp(settlement.commissionDueSyp),
          unavailable: settlement == null,
          icon: Icons.account_balance_wallet_outlined,
          tone: AdminTone.warning,
        ),
        StatCard(
          label: 'حسابات الدخول',
          value: formatNumber(accounts.length),
          icon: Icons.badge_outlined,
          tone: AdminTone.neutral,
          caption:
              '${formatNumber(accounts.fold<int>(0, (s, a) => s + a.deviceCount))} جهاز',
        ),
      ]),
      const SizedBox(height: AdminSpace.xl),
      Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DefaultTabController(
              length: _StoreTab.values.length,
              initialIndex: _tab.index,
              child: TabBar(
                isScrollable: true,
                onTap: (i) => setState(() => _tab = _StoreTab.values[i]),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                tabs: [
                  const Tab(text: 'المعلومات'),
                  Tab(
                      text: offers.status == LoadStatus.success
                          ? 'العروض (${offers.offers.length})'
                          : 'العروض'),
                  const Tab(text: 'تنبيه القرب'),
                  Tab(text: 'حسابات الدخول (${accounts.length})'),
                  const Tab(text: 'التحاسب'),
                ],
              ),
            ),
            Divider(height: 1, color: p.border),
            Padding(
              padding: const EdgeInsets.all(AdminSpace.xl),
              child: switch (_tab) {
                _StoreTab.info => _infoTab(),
                _StoreTab.offers => _offersTab(offers),
                _StoreTab.proximity => _proximityTab(),
                _StoreTab.accounts => _accountsTab(accounts),
                _StoreTab.settlement => _settlementTab(settlement),
              },
            ),
          ],
        ),
      ),
    ]);
  }

  Widget _infoTab() {
    final c = store.coordinates;
    final placeLoading = _governorateName == null && !_placesFailed;
    return InfoGrid(items: [
      InfoItem('اسم المحل', store.name),
      InfoItem('معرّف المحل', store.id, ltr: true),
      InfoItem('التصنيف', store.category.isEmpty ? 'غير محدد' : store.category),
      InfoItem('المحافظة',
          _governorateName ?? (placeLoading ? '…' : 'غير معروفة')),
      InfoItem(
          'المدينة',
          store.cityId == null
              ? 'غير محددة'
              : (_cityName ?? (placeLoading ? '…' : 'غير معروفة'))),
      InfoItem('العنوان', store.location.isEmpty ? 'غير مسجل' : store.location),
      InfoItem(
        'الإحداثيات',
        c == null
            ? 'غير مسجلة'
            : '${c.latitude.toStringAsFixed(6)}, ${c.longitude.toStringAsFixed(6)}',
        ltr: c != null,
      ),
      InfoItem('نسبة العمولة', '${_formatRate(store.commissionRate)}%'),
      InfoItem('ترتيب العرض',
          store.displayOrder > 0 ? '${store.displayOrder}' : 'غير مرتب'),
      InfoItem('الوصف', store.description.isEmpty ? '—' : store.description),
    ]);
  }

  Widget _offersTab(StoreOffersState offers) {
    final openOffers = TextButton.icon(
      key: const Key('store-open-offers'),
      onPressed: () => openAdminLocation(context, '/stores/${store.id}/offers',
          fallback: (_) => StoreOffersAdminPage(
                cubit: widget.cubit,
                repository: widget.repository,
                store: store,
              )),
      icon: const Icon(Icons.local_offer_outlined, size: 18),
      label: const Text('إدارة العروض'),
    );
    if (offers.status == LoadStatus.loading ||
        offers.status == LoadStatus.initial) {
      return const AdminSkeleton(rows: 3);
    }
    if (offers.status == LoadStatus.failure) {
      return AdminErrorState(
        message: 'تعذر تحميل عروض المحل.',
        onRetry: () => widget.cubit.loadStoreOffers(store.id),
      );
    }
    final active = offers.offers.where((o) => o.isActive).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(
          child: Text(
            offers.offers.isEmpty
                ? 'لا توجد عروض لهذا المحل.'
                : '${formatNumber(offers.offers.length)} عرض، منها ${formatNumber(active)} مفعّل.',
            style: context.text.bodyMedium,
          ),
        ),
        openOffers,
      ]),
      for (final offer in offers.offers.take(5))
        ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(offer.title),
          subtitle: offer.discountLabel == null
              ? null
              : Text(offer.discountLabel!),
          trailing: offer.isActive
              ? const StatusBadge('مفعّل', tone: AdminTone.success)
              : const StatusBadge('موقوف'),
        ),
    ]);
  }

  Widget _proximityTab() {
    if (_alertLoading) return const AdminSkeleton(rows: 3);
    if (_alertFailed) {
      return AdminErrorState(
          message: 'تعذر تحميل تنبيه القرب.', onRetry: _loadAlert);
    }
    final alert = _alert!;
    final hidden = alert.hiddenReason;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      InfoGrid(items: [
        InfoItem('الحالة', alert.isEnabled ? 'مفعّل' : 'غير مفعّل'),
        InfoItem('العنوان', alert.title.isEmpty ? '—' : alert.title),
        InfoItem('النص', alert.body.isEmpty ? '—' : alert.body),
        InfoItem('العرض المرتبط', alert.offerTitle ?? 'بدون عرض'),
      ]),
      if (alert.isEnabled && hidden != null) ...[
        const SizedBox(height: AdminSpace.lg),
        AdminBanner(
          tone: AdminTone.warning,
          message: 'لا يصل التنبيه للزبائن حالياً: ${_hiddenReasonLabel(hidden)}',
        ),
      ],
      const SizedBox(height: AdminSpace.lg),
      OutlinedButton.icon(
        key: const Key('store-detail-proximity'),
        onPressed: () async {
          final saved =
              await _editStoreProximity(context, widget.repository, store);
          if (saved) _loadAlert();
        },
        icon: const Icon(Icons.near_me_outlined, size: 18),
        label: const Text('تعديل تنبيه القرب'),
      ),
    ]);
  }

  Widget _accountsTab(List<MerchantAccount> accounts) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text('كلمة المرور تظهر مرة واحدة عند الإنشاء.',
                style: context.text.bodySmall
                    ?.copyWith(color: context.palette.textMuted)),
          ),
          FilledButton.tonalIcon(
            key: const Key('store-add-account'),
            onPressed: () => _issueMerchantAccount(context, widget.cubit, store),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('توليد حساب'),
          ),
        ]),
        const SizedBox(height: AdminSpace.md),
        if (accounts.isEmpty)
          const AdminEmptyState(
            icon: Icons.badge_outlined,
            title: 'لا توجد حسابات لهذا المحل',
            message: 'ولّد حساباً ليتمكن المحل من تسجيل الدخول.',
          )
        else
          for (final account in accounts)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.badge_outlined),
              title: Text(account.email, textDirection: TextDirection.ltr),
              trailing: Text('${account.deviceCount} جهاز'),
            ),
      ]);

  Widget _settlementTab(MerchantSettlementSummary? s) {
    if (s == null) {
      return const AdminEmptyState(
        icon: Icons.receipt_long_outlined,
        title: 'لا توجد دورة تحاسب حالية',
        message: 'لا تُرجع واجهة التحاسب بيانات لهذا المحل حالياً.',
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      InfoGrid(items: [
        InfoItem('من', formatDate(s.periodStart)),
        InfoItem('إلى', formatDate(s.periodEnd)),
        InfoItem('عدد العمليات', formatNumber(s.transactionCount)),
        InfoItem('إجمالي المبيعات', _syp(s.totalSalesSyp)),
        InfoItem('العمولة المستحقة', _syp(s.commissionDueSyp)),
        InfoItem('الحالة', s.status == 'SETTLED' ? 'مسدد' : 'غير مسدد'),
      ]),
      const SizedBox(height: AdminSpace.lg),
      TextButton.icon(
        onPressed: () => context.go(AdminSection.settlements.path),
        icon: const Icon(Icons.open_in_new_rounded, size: 18),
        label: const Text('فتح التحاسب الشهري'),
      ),
    ]);
  }
}

String _hiddenReasonLabel(String reason) => switch (reason) {
      'inactive' => 'التنبيه غير مفعّل',
      'store_unavailable' => 'المحل غير متاح',
      'no_coordinates' => 'لا توجد إحداثيات للمحل',
      'offer_unavailable' => 'العرض المرتبط غير متاح',
      'feature_disabled' => 'ميزة تنبيهات القرب متوقفة',
      _ => reason,
    };

/// Shared by the merchant accounts page and the store page: generate an
/// account, then show the one-time password.
Future<void> _issueMerchantAccount(
    BuildContext context, AdminAppCubit cubit, PartnerStore partner) async {
  final issued = await _showMerchantAccountEditor(context, cubit, partner);
  if (issued == null || !context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (context) => AdminThemed(
      child: AlertDialog(
        title: const Text('تم إنشاء الحساب'),
        content: SelectableText(
            'البريد: ${issued.account.email}\nكلمة المرور المؤقتة: ${issued.temporaryPassword}',
            textDirection: TextDirection.ltr),
        actions: [
          FilledButton(
              onPressed: () => Navigator.pop(context), child: const Text('تم'))
        ],
      ),
    ),
  );
}
