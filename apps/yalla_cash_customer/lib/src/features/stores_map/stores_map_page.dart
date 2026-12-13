import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart' show TileProvider;
import 'package:yalla_cash_core/yalla_cash_core.dart' hide Banner;
import 'package:yalla_cash_customer/src/features/stores_map/place_picker.dart';
import 'package:yalla_cash_customer/src/features/stores_map/store_directions.dart';
import 'package:yalla_cash_customer/src/features/stores_map/stores_map_view.dart';
import 'package:yalla_cash_customer/src/ui/components.dart';
import 'package:yalla_cash_customer/src/ui/logo_plate.dart';
import 'package:yalla_cash_customer/src/ui/premium.dart';
import 'package:yalla_cash_customer/src/ui/tokens.dart';

/// Partner stores of a city, on a map and as a list.
///
/// * Browsing another city changes nothing in the account: the page has its
///   own [StoresMapCubit] and never touches the saved city.
/// * The list always holds every eligible store. The map is offered only when
///   its pictures are switched on and at least one shown store has a verified
///   position; otherwise the page opens on the list.
/// * Never asks for the customer's location.
class StoresMapPage extends StatefulWidget {
  const StoresMapPage({
    required this.repository,
    required this.onOpenStore,
    this.initialGovernorateId,
    this.initialCityId,
    this.firstStoreIds = const [],
    this.launch = launchExternally,
    this.tileProvider,
    super.key,
  });

  final YallaCashRepository repository;
  final void Function(BuildContext context, MapStore store) onOpenStore;
  final String? initialGovernorateId;
  final String? initialCityId;

  /// Announced by a notification: the page opens on the list with these on top.
  final List<String> firstStoreIds;

  /// Replaced in tests.
  final ExternalLauncher launch;
  final TileProvider Function()? tileProvider;

  @override
  State<StoresMapPage> createState() => _StoresMapPageState();
}

class _StoresMapPageState extends State<StoresMapPage> {
  late final _cubit = StoresMapCubit(widget.repository);
  late var _showList = widget.firstStoreIds.isNotEmpty;
  String? _selectedId;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    unawaited(_cubit.close());
    super.dispose();
  }

  /// First load and every retry or refresh: once a place is known, it is kept.
  Future<void> _load() => _cubit.state.governorates.isEmpty
      ? _cubit.start(
          governorateId: widget.initialGovernorateId,
          cityId: widget.initialCityId,
        )
      : _cubit.start();

  Future<void> _choosePlace(StoresMapState state) async {
    final place = await showPlacePicker(
      context,
      governorates: state.governorates,
      governorateId: state.governorateId,
      city: state.city,
      listCities: _cubit.listCities,
    );
    if (place == null || !mounted) return;
    setState(() => _selectedId = null);
    await _cubit.browse(place.governorateId, place.city);
  }

  Future<void> _openDirections(MapStore store) async {
    final messenger = ScaffoldMessenger.of(context);
    final opened = await openStoreDirections(store.coordinates!, store.name,
        launch: widget.launch);
    if (opened || !mounted) return;
    messenger.showSnackBar(const SnackBar(
        content: Text('تعذر فتح تطبيق الخرائط على هذا الجهاز.')));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('المحلات القريبة')),
        body: SafeArea(
          child: StreamBuilder<StoresMapState>(
            stream: _cubit.stream,
            initialData: _cubit.state,
            builder: (context, _) => _body(_cubit.state),
          ),
        ),
      );

  Widget _body(StoresMapState state) {
    final loading = state.status == LoadStatus.loading ||
        state.status == LoadStatus.initial;
    final failed = state.status == LoadStatus.failure;
    if (state.governorates.isEmpty) {
      if (loading) return _scroll(const [YcSkeleton.card()]);
      if (failed) return _scroll([_error(state)]);
      if (!state.settings.enabled) {
        return _scroll(const [
          YcEmptyState(
            key: Key('map-unavailable'),
            icon: Icons.map_outlined,
            title: 'خريطة المحلات غير متاحة حالياً',
            description: 'يمكنك تصفح محلات مدينتك من الصفحة الرئيسية.',
          ),
        ]);
      }
    }
    final pinned = state.pinnedStores;
    final tiles = state.settings.tiles;
    final canMap = tiles != null && pinned.isNotEmpty;
    final onMap = canMap && !_showList;
    final listOnly = state.visibleStores.length - pinned.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
              YcSpace.gutter, YcSpace.xs, YcSpace.gutter, 0),
          child: _PlaceButton(
            label: [state.governorateName, state.city?.nameAr]
                .nonNulls
                .join(' · '),
            onTap: () => _choosePlace(state),
          ),
        ),
        if (state.categories.length > 1) _categories(state),
        if (canMap)
          Padding(
            padding: const EdgeInsets.fromLTRB(
                YcSpace.gutter, YcSpace.xs, YcSpace.gutter, 0),
            child: YcSegmentedTabs(
              labels: const ['الخريطة', 'القائمة'],
              selectedIndex: onMap ? 0 : 1,
              onChanged: (index) => setState(() => _showList = index == 1),
            ),
          ),
        if (onMap && listOnly > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(
                YcSpace.gutter, YcSpace.xs, YcSpace.gutter, 0),
            child: Text(
              'بعض المحلات بلا موقع محدد، وتظهر في القائمة فقط.',
              style: YcType.meta(context),
            ),
          ),
        const SizedBox(height: YcSpace.xs),
        Expanded(
          child: onMap
              ? _map(state, tiles, pinned)
              : _list(state, loading: loading, failed: failed),
        ),
      ],
    );
  }

  Widget _scroll(List<Widget> children) => ListView(
        padding: const EdgeInsets.all(YcSpace.gutter),
        children: children,
      );

  Widget _error(StoresMapState state) => YcErrorState(
        title: 'تعذر تحميل المحلات',
        description: state.failure?.message ?? 'تحقق من اتصالك ثم حاول مرة أخرى.',
        onRetry: _load,
      );

  Widget _categories(StoresMapState state) => SingleChildScrollView(
        key: const Key('map-categories'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(
            YcSpace.gutter, YcSpace.xs, YcSpace.gutter, 0),
        child: Row(
          children: [
            for (final category in [null, ...state.categories])
              Padding(
                padding: const EdgeInsetsDirectional.only(end: YcSpace.xs),
                child: ChoiceChip(
                  label: Text(category ?? 'الكل'),
                  selected: state.category == category,
                  onSelected: (_) {
                    setState(() => _selectedId = null);
                    _cubit.selectCategory(category);
                  },
                ),
              ),
          ],
        ),
      );

  Widget _map(StoresMapState state, MapTiles tiles, List<MapStore> pinned) {
    final selected = pinned.where((s) => s.id == _selectedId).firstOrNull;
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: StoresMapView(
              // Another place or category frames its own stores.
              key: ValueKey(
                  (state.governorateId, state.city?.id, state.category)),
              tiles: tiles,
              stores: pinned,
              selectedId: selected?.id,
              onSelected: (store) => setState(() => _selectedId = store?.id),
              onShowList: () => setState(() => _showList = true),
              launch: widget.launch,
              tileProvider: widget.tileProvider ?? networkMapTiles,
            ),
          ),
          // Under the map, never over it, so the credit line stays visible.
          if (selected != null)
            ConstrainedBox(
              constraints:
                  BoxConstraints(maxHeight: constraints.maxHeight * .6),
              child: SingleChildScrollView(
                key: const Key('map-selected-store'),
                padding: const EdgeInsets.all(YcSpace.sm),
                child: _StoreTile(
                  store: selected,
                  onOpen: () => widget.onOpenStore(context, selected),
                  onDirections: () => _openDirections(selected),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _list(
    StoresMapState state, {
    required bool loading,
    required bool failed,
  }) {
    bool first(MapStore store) => widget.firstStoreIds.contains(store.id);
    final stores = [
      ...state.visibleStores.where(first),
      ...state.visibleStores.where((store) => !first(store)),
    ];
    if (stores.isEmpty) {
      if (loading) return _scroll(const [YcSkeleton.card()]);
      if (failed) return _scroll([_error(state)]);
      return _scroll([
        YcEmptyState(
          icon: Icons.storefront_outlined,
          title: 'لا توجد محلات هنا حالياً',
          actionLabel: 'اختيار مدينة أخرى',
          onAction: () => _choosePlace(state),
        ),
      ]);
    }
    final note = failed
        ? YcInlineBanner(
            message: 'تعذر تحديث القائمة.',
            tone: YcTone.danger,
            actionLabel: 'إعادة المحاولة',
            onAction: _load,
          )
        : state.settings.tiles == null
            ? const YcInlineBanner(
                key: Key('map-list-only'),
                message: 'عرض الخريطة غير متاح حالياً. هذه قائمة المحلات.',
              )
            : state.pinnedStores.isEmpty
                ? const YcInlineBanner(
                    key: Key('map-no-positions'),
                    message: 'لم تُحدد مواقع هذه المحلات على الخريطة بعد.',
                  )
                : null;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        key: const Key('map-store-list'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(
            YcSpace.gutter, YcSpace.xs, YcSpace.gutter, YcSpace.xl),
        itemCount: stores.length + (note == null ? 0 : 1),
        separatorBuilder: (_, __) => const SizedBox(height: YcSpace.sm),
        itemBuilder: (context, index) {
          if (note != null && index == 0) return note;
          final store = stores[index - (note == null ? 0 : 1)];
          return _StoreTile(
            key: ValueKey('map-store-${store.id}'),
            store: store,
            onOpen: () => widget.onOpenStore(context, store),
            onDirections:
                store.coordinates == null ? null : () => _openDirections(store),
          );
        },
      ),
    );
  }
}

class _PlaceButton extends StatelessWidget {
  const _PlaceButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => YcCard(
        key: const Key('map-place'),
        onTap: onTap,
        padding: const EdgeInsets.symmetric(
            horizontal: YcSpace.md, vertical: YcSpace.sm),
        child: Row(
          children: [
            Icon(Icons.place_outlined,
                color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: YcSpace.xs),
            Expanded(
              child: Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: YcType.item(context),
              ),
            ),
            const SizedBox(width: YcSpace.xs),
            Icon(Icons.keyboard_arrow_down_rounded,
                semanticLabel: 'تغيير المدينة المعروضة',
                color: Theme.of(context).colorScheme.onSurfaceVariant),
          ],
        ),
      );
}

/// Offer count in correct Arabic number agreement.
String offerCountLabel(int count) => switch (count) {
      <= 0 => 'لا توجد عروض حالياً',
      1 => 'عرض واحد متاح',
      2 => 'عرضان متاحان',
      _ when count % 100 >= 3 && count % 100 <= 10 => '$count عروض متاحة',
      _ when count % 100 < 3 => '$count عرض متاح',
      _ => '$count عرضاً متاحاً',
    };

/// One store: in the list, and under the map for the tapped pin.
class _StoreTile extends StatelessWidget {
  const _StoreTile({
    required this.store,
    required this.onOpen,
    required this.onDirections,
    super.key,
  });

  final MapStore store;
  final VoidCallback onOpen;

  /// Null for a store without a verified position.
  final VoidCallback? onDirections;

  @override
  Widget build(BuildContext context) {
    final location = store.location.trim().isEmpty
        ? store.city.trim()
        : store.location.trim();
    final hasOffers = store.activeOfferCount > 0;
    return YcCard(
      padding: const EdgeInsets.all(YcSpace.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(
                child: YcLogoPlate(url: store.logoUrl, raised: false),
              ),
              const SizedBox(width: YcSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      store.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: YcType.item(context),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [store.category, location]
                          .where((part) => part.isNotEmpty)
                          .join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: YcType.meta(context),
                    ),
                    const SizedBox(height: YcSpace.xs),
                    YcChip(
                      label: offerCountLabel(store.activeOfferCount),
                      tone: hasOffers ? YcTone.warning : YcTone.neutral,
                      icon: hasOffers ? Icons.local_offer_rounded : null,
                      maxLines: 2,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: YcSpace.xs),
          // Large text: the buttons go under each other instead of squeezing.
          OverflowBar(
            spacing: YcSpace.xs,
            overflowSpacing: YcSpace.xxs,
            alignment: MainAxisAlignment.start,
            overflowAlignment: OverflowBarAlignment.start,
            children: [
              FilledButton.tonal(
                onPressed: onOpen,
                // The theme's buttons fill the width; these sit side by side.
                style: FilledButton.styleFrom(minimumSize: const Size(96, 44)),
                child: const Text('التفاصيل'),
              ),
              if (onDirections != null)
                TextButton.icon(
                  onPressed: onDirections,
                  style: TextButton.styleFrom(minimumSize: const Size(96, 44)),
                  icon: const Icon(Icons.directions_outlined),
                  label: const Text('الاتجاهات'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
