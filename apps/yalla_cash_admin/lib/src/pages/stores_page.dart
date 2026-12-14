part of '../admin_app.dart';

class StoresAdmin extends StatefulWidget {
  const StoresAdmin({
    required this.cubit,
    required this.stores,
    required this.repository,
    super.key,
  });

  final AdminAppCubit cubit;
  final List<PartnerStore> stores;
  final YallaCashRepository repository;

  @override
  State<StoresAdmin> createState() => _StoresAdminState();
}

class _StoresAdminState extends State<StoresAdmin> {
  @override
  Widget build(BuildContext context) {
    // Store management shows the active roster only — a soft-deleted
    // (isActive: false) store disappears from here immediately, matching
    // "Delete", while it remains fully intact in the backend and still
    // shows up in Settlements/history (which lists every store regardless
    // of isActive) for audit purposes.
    final activeStores =
        widget.stores.where((store) => store.isActive).toList();
    final unpinned =
        activeStores.where((store) => store.coordinates == null).toList();
    final noCity = activeStores.where((store) => store.cityId == null).length;

    return AdminPage(children: [
      PageHeader(
        title: 'إدارة المحلات',
        subtitle: 'المحل الحصري ونسبة العمولة ومعلومات الظهور',
        actions: [
          FilledButton.icon(
            onPressed: () => _create(context),
            icon: const Icon(Icons.add_rounded, size: 20),
            label: const Text('إضافة محل'),
          ),
        ],
      ),
      StatGrid(maxColumns: 3, children: [
        StatCard(
          label: 'المحلات النشطة',
          value: formatNumber(activeStores.length),
          icon: Icons.storefront_outlined,
        ),
        StatCard(
          label: 'بدون مدينة',
          value: formatNumber(noCity),
          icon: Icons.location_city_outlined,
          tone: noCity > 0 ? AdminTone.danger : AdminTone.neutral,
          caption: 'لا تظهر للعملاء حتى تُعيَّن مدينة',
        ),
        StatCard(
          label: 'بدون إحداثيات',
          value: formatNumber(unpinned.length),
          icon: Icons.location_off_outlined,
          tone: unpinned.isNotEmpty ? AdminTone.warning : AdminTone.neutral,
          caption: 'لا تظهر على الخريطة',
        ),
      ]),
      const SizedBox(height: AdminSpace.lg),
      AdminDataTable<PartnerStore>(
        rows: activeStores,
        searchHint: 'بحث باسم المحل أو التصنيف أو الموقع',
        searchText: (s) => '${s.name} ${s.category} ${s.location} ${s.id}',
        emptyTitle: 'لا توجد محلات بعد',
        emptyIcon: Icons.storefront_outlined,
        rowKey: (s) => Key('store-row-${s.id}'),
        onRowTap: (s) => _openDetail(context, s),
        filters: [
          if (unpinned.isNotEmpty)
            AdminFilter('بدون إحداثيات (${unpinned.length})',
                (s) => s.coordinates == null,
                key: const Key('stores-without-coordinates')),
          if (noCity > 0)
            AdminFilter('بدون مدينة ($noCity)', (s) => s.cityId == null),
        ],
        columns: [
          AdminColumn(
            label: 'المحل',
            flex: 4,
            sortValue: (s) => s.name,
            cell: (context, s) => _StoreNameCell(store: s),
          ),
          AdminColumn(
            label: 'الموقع',
            flex: 4,
            sortValue: (s) => s.location,
            cell: (context, s) => _StoreLocationCell(store: s),
          ),
          AdminColumn(
            label: 'العمولة',
            flex: 2,
            numeric: true,
            sortValue: (s) => s.commissionRate,
            cell: (context, s) => CellText(
                '${_formatRate(s.commissionRate)}%',
                bold: true),
          ),
          AdminColumn(
            label: 'الترتيب',
            flex: 2,
            numeric: true,
            mobile: false,
            sortValue: (s) => s.displayOrder,
            cell: (context, s) => CellText(
                s.displayOrder > 0 ? '${s.displayOrder}' : '—',
                muted: s.displayOrder <= 0),
          ),
          AdminColumn(
            label: 'إجراءات',
            flex: 5,
            cell: (context, s) => _StoreActions(
              cubit: widget.cubit,
              partner: s,
              stores: activeStores,
              repository: widget.repository,
            ),
          ),
        ],
      ),
    ]);
  }

  void _openDetail(BuildContext context, PartnerStore store) =>
      openAdminLocation(context, '/stores/${store.id}',
          fallback: (_) => Scaffold(
                body: StoreDetailPage(
                  cubit: widget.cubit,
                  repository: widget.repository,
                  store: store,
                  stores: widget.stores,
                ),
              ));

  Future<void> _create(BuildContext context) async {
    final created = await _showStoreEditor(context,
        repository: widget.repository, stores: widget.stores);
    if (created == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final saved = await widget.cubit.createStore(created.store,
        logo: created.logo, coordinates: created.coordinates?.value);
    if (!saved) _showStoreFailure(messenger, widget.cubit);
  }
}

String _formatRate(double rate) =>
    rate == rate.roundToDouble() ? rate.toInt().toString() : '$rate';

void _showStoreFailure(ScaffoldMessengerState messenger, AdminAppCubit cubit) {
  final message = cubit.state.failure?.message;
  messenger.showSnackBar(SnackBar(
      content: Text(message == null || message.isEmpty
          ? 'تعذر حفظ المتجر.'
          : message)));
}

class _StoreNameCell extends StatelessWidget {
  const _StoreNameCell({required this.store});

  final PartnerStore store;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _StoreLogo(store: store),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              CellText(store.name, bold: true),
              Text(store.category,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodySmall),
            ],
          ),
        ),
      ],
    );
  }
}

class _StoreLocationCell extends StatelessWidget {
  const _StoreLocationCell({required this.store});

  final PartnerStore store;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        CellText(store.location.isEmpty ? '—' : store.location,
            muted: store.location.isEmpty),
        const SizedBox(height: 2),
        if (store.isActive && store.cityId == null)
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.warning_amber_rounded, size: 14, color: p.danger),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                key: const Key('store-needs-city'),
                'بدون مدينة — لن يظهر للعملاء حتى تعيّن مدينة',
                maxLines: 2,
                style: TextStyle(fontSize: 12, color: p.danger),
              ),
            ),
          ])
        else
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(
                store.coordinates == null
                    ? Icons.location_off_outlined
                    : Icons.location_on_outlined,
                size: 14,
                color: p.textMuted),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                store.coordinates == null
                    ? 'بدون إحداثيات — لا يظهر على الخريطة'
                    : 'له موقع على الخريطة',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.text.bodySmall,
              ),
            ),
          ]),
      ],
    );
  }
}

/// Offers / proximity / edit / delete for one store. Same flows as the old
/// store card, reused by the table and the store page.
class _StoreActions extends StatefulWidget {
  const _StoreActions({
    required this.cubit,
    required this.partner,
    required this.stores,
    required this.repository,
    this.large = false,
    this.onDeleted,
    this.onProximitySaved,
  });

  final AdminAppCubit cubit;
  final PartnerStore partner;

  /// All active stores, to check a new position against the same city.
  final List<PartnerStore> stores;
  final YallaCashRepository repository;

  /// Labelled buttons (store page) instead of compact icons (table).
  final bool large;
  final VoidCallback? onDeleted;
  final VoidCallback? onProximitySaved;

  @override
  State<_StoreActions> createState() => _StoreActionsState();
}

class _StoreActionsState extends State<_StoreActions> {
  // Guards against a double tap firing two delete requests while the first
  // is still in flight.
  bool _deleting = false;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final id = widget.partner.id;
    if (widget.large) {
      return Wrap(spacing: AdminSpace.sm, runSpacing: AdminSpace.sm, children: [
        OutlinedButton.icon(
          onPressed: _deleting ? null : () => _edit(context),
          icon: const Icon(Icons.edit_outlined, size: 18),
          label: const Text('تعديل'),
        ),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
              foregroundColor: p.danger,
              side: BorderSide(color: p.danger.withValues(alpha: .4))),
          onPressed: _deleting ? null : _delete,
          icon: _deleting
              ? SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: p.danger))
              : const Icon(Icons.delete_outline_rounded, size: 18),
          label: const Text('حذف'),
        ),
      ]);
    }
    return Wrap(
      spacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TextButton.icon(
          style: TextButton.styleFrom(
              minimumSize: const Size(0, 34),
              padding: const EdgeInsets.symmetric(horizontal: 10)),
          onPressed: _deleting ? null : () => _openOffers(context),
          icon: const Icon(Icons.local_offer_outlined, size: 18),
          label: const Text('العروض'),
        ),
        IconButton(
          key: Key('store-proximity-$id'),
          tooltip: 'إشعارات القرب',
          onPressed: _deleting ? null : () => _openProximity(context),
          icon: const Icon(Icons.notifications_active_outlined, size: 20),
        ),
        TextButton.icon(
          style: TextButton.styleFrom(
              minimumSize: const Size(0, 34),
              padding: const EdgeInsets.symmetric(horizontal: 10)),
          onPressed: _deleting ? null : () => _edit(context),
          icon: const Icon(Icons.edit_outlined, size: 18),
          label: const Text('تعديل'),
        ),
        IconButton(
          tooltip: 'حذف',
          onPressed: _deleting ? null : _delete,
          icon: _deleting
              ? SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: p.danger))
              : Icon(Icons.delete_outline_rounded, size: 20, color: p.danger),
        ),
      ],
    );
  }

  void _openOffers(BuildContext context) => openAdminLocation(
        context,
        '/stores/${widget.partner.id}/offers',
        fallback: (_) => StoreOffersAdminPage(
          cubit: widget.cubit,
          repository: widget.repository,
          store: widget.partner,
        ),
      );

  Future<void> _openProximity(BuildContext context) async {
    final saved = await _editStoreProximity(
        context, widget.repository, widget.partner);
    if (saved) widget.onProximitySaved?.call();
  }

  Future<void> _edit(BuildContext context) async {
    final updated = await _showStoreEditor(context,
        partner: widget.partner,
        repository: widget.repository,
        stores: widget.stores);
    if (updated == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final saved = await widget.cubit.updateStore(
      updated.store,
      logo: updated.logo,
      removeLogo: updated.removeLogo,
      coordinates: updated.coordinates,
    );
    if (!saved) _showStoreFailure(messenger, widget.cubit);
  }

  Future<void> _delete() async {
    final confirmed = await confirmAdminAction(
      context,
      title: 'حذف المتجر',
      message: 'هل أنت متأكد من حذف هذا المتجر؟ سيختفي من التطبيق ولن يتم '
          'حذف السجلات والعمليات السابقة.',
      confirmLabel: 'حذف المتجر',
      danger: true,
      details: [(label: 'المحل', value: widget.partner.name)],
    );
    if (!confirmed || !mounted) return;

    // No optimistic removal: the row stays exactly as-is until the backend
    // confirms success and the cubit's refresh() re-fetches the real store
    // list — only then does the (now-filtered) list stop showing it.
    setState(() => _deleting = true);
    final success = await widget.cubit.deleteStore(widget.partner);
    if (!mounted) return;
    setState(() => _deleting = false);

    if (!success) {
      final message = widget.cubit.state.failure?.message;
      showAdminSnack(
          context,
          message == null || message.isEmpty ? 'تعذر حذف المتجر.' : message,
          error: true);
    } else {
      widget.onDeleted?.call();
    }
  }
}

/// Opens the existing proximity dialog; true when something was saved.
Future<bool> _editStoreProximity(BuildContext context,
    YallaCashRepository repository, PartnerStore store) async {
  final messenger = ScaffoldMessenger.of(context);
  final saved = await showDialog<StoreProximityAlert>(
    context: context,
    barrierDismissible: false,
    builder: (_) => StoreProximityDialog(repository: repository, store: store),
  );
  if (saved == null) return false;
  messenger.showSnackBar(
      SnackBar(content: Text(proximityAlertStatus(saved.hiddenReason))));
  return true;
}

class _StoreLogo extends StatelessWidget {
  const _StoreLogo({required this.store, this.size = 36});

  final PartnerStore store;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final logo = store.logoUrl;
    final icon = Icon(Icons.storefront_outlined, size: size / 2, color: p.info);
    return ClipRRect(
      borderRadius: BorderRadius.circular(AdminRadius.md),
      child: Container(
        width: size,
        height: size,
        color: p.infoSoft,
        child: logo == null || logo.isEmpty
            ? icon
            : Image.network(logo,
                fit: BoxFit.cover, errorBuilder: (_, __, ___) => icon),
      ),
    );
  }
}
