import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart' show LaunchMode;
import 'package:yalla_cash_core/yalla_cash_core.dart' hide Banner;
import 'package:yalla_cash_customer/src/features/stores_map/store_directions.dart';
import 'package:yalla_cash_customer/src/ui/components.dart';
import 'package:yalla_cash_customer/src/ui/premium.dart';
import 'package:yalla_cash_customer/src/ui/tokens.dart';

const int _tileCacheBytes = 100 * 1000 * 1000;

/// Cache name of a tile: its URL without the provider key, so changing the
/// key keeps the cached map and the key is never stored with it.
String mapTileCacheKey(String url) {
  final uri = Uri.parse(url);
  return BuiltInMapCachingProvider.uuidTileKeyGenerator(uri.replace(
    queryParameters: {
      for (final MapEntry(:key, :value) in uri.queryParameters.entries)
        if (!_isSecret(key)) key: value,
    },
  ).toString());
}

bool _isSecret(String parameter) {
  final name = parameter.toLowerCase();
  return name.contains('key') || name.contains('token');
}

TileProvider networkMapTiles() => NetworkTileProvider(
      // Failures show our own message instead of one error per tile.
      attemptDecodeOfHttpErrorResponses: false,
      cachingProvider: BuiltInMapCachingProvider.getOrCreateInstance(
        maxCacheSize: _tileCacheBytes,
        tileKeyGenerator: mapTileCacheKey,
      ),
    );

/// The map itself: tiles, one pin per store, and the required credit line.
///
/// The camera only ever frames real store positions; there are no built-in
/// city centres. If the pictures cannot be loaded the pins stay, with a
/// message that offers the list.
class StoresMapView extends StatefulWidget {
  const StoresMapView({
    required this.tiles,
    required this.stores,
    required this.selectedId,
    required this.onSelected,
    required this.onShowList,
    this.launch = launchExternally,
    this.tileProvider = networkMapTiles,
    super.key,
  });

  final MapTiles tiles;

  /// Stores with coordinates only; never empty.
  final List<MapStore> stores;
  final String? selectedId;
  final ValueChanged<MapStore?> onSelected;
  final VoidCallback onShowList;
  final ExternalLauncher launch;

  /// Replaced in tests.
  final TileProvider Function() tileProvider;

  @override
  State<StoresMapView> createState() => _StoresMapViewState();
}

class _StoresMapViewState extends State<StoresMapView> {
  final _controller = MapController();
  late TileProvider _provider = widget.tileProvider();
  var _attempt = 0;
  var _anyTileShown = false;
  var _tilesFailed = false;

  static LatLng _point(MapStore store) =>
      LatLng(store.coordinates!.latitude, store.coordinates!.longitude);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _setFailed(bool failed) {
    if (failed == _tilesFailed) return;
    // Reported while tiles are being built or painted.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // One tile that loaded is enough to show the map without a warning.
      final show = failed && !_anyTileShown;
      if (mounted && show != _tilesFailed) setState(() => _tilesFailed = show);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _retry() => setState(() {
        _attempt++;
        _provider = widget.tileProvider();
        _anyTileShown = false;
        _tilesFailed = false;
      });

  void _select(MapStore store) {
    widget.onSelected(store);
    _controller.move(_point(store), _controller.camera.zoom);
  }

  Widget _tile(BuildContext context, Widget child, TileImage tile) {
    if (tile.loadFinishedAt != null && !tile.loadError) {
      _anyTileShown = true;
      _setFailed(false);
    }
    return Theme.of(context).brightness == Brightness.dark
        ? darkModeTileBuilder(context, child, tile)
        : child;
  }

  @override
  Widget build(BuildContext context) {
    final points = widget.stores.map(_point).toList();
    final maxZoom = widget.tiles.maxZoom.toDouble();
    // The selected pin is drawn last, above its neighbours.
    final ordered = [
      ...widget.stores.where((s) => s.id != widget.selectedId),
      ...widget.stores.where((s) => s.id == widget.selectedId),
    ];
    return Stack(
      children: [
        Positioned.fill(
          child: FlutterMap(
            mapController: _controller,
            options: MapOptions(
              backgroundColor:
                  Theme.of(context).colorScheme.surfaceContainerHighest,
              initialCameraFit: CameraFit.coordinates(
                coordinates: points,
                padding: const EdgeInsets.fromLTRB(48, 72, 48, 48),
                maxZoom: 15,
              ),
              minZoom: 5,
              maxZoom: maxZoom,
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
              ),
              onTap: (_, __) => widget.onSelected(null),
            ),
            children: [
              TileLayer(
                key: ValueKey(_attempt),
                urlTemplate: widget.tiles.urlTemplate,
                maxNativeZoom: widget.tiles.maxZoom,
                userAgentPackageName: 'com.yallacash.app',
                retinaMode: widget.tiles.urlTemplate.contains('{r}') &&
                    RetinaMode.isHighDensity(context),
                tileProvider: _provider,
                tileBuilder: _tile,
                errorTileCallback: (_, __, ___) {
                  if (!_anyTileShown) _setFailed(true);
                },
              ),
              MarkerLayer(
                markers: [
                  for (final store in ordered)
                    Marker(
                      key: ValueKey('pin-${store.id}'),
                      point: _point(store),
                      width: 52,
                      height: 52,
                      // The tip of the pin, not its middle, is the store.
                      alignment: Alignment.topCenter,
                      child: _Pin(
                        store: store,
                        selected: store.id == widget.selectedId,
                        onTap: () => _select(store),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        if (_tilesFailed)
          Positioned(
            top: YcSpace.sm,
            left: YcSpace.sm,
            right: YcSpace.sm,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                YcInlineBanner(
                  key: const Key('map-tiles-failed'),
                  message: 'تعذر تحميل صورة الخريطة. تحقق من اتصالك.',
                  tone: YcTone.danger,
                  actionLabel: 'إعادة المحاولة',
                  onAction: _retry,
                ),
                const SizedBox(height: YcSpace.xs),
                FilledButton.tonal(
                  onPressed: widget.onShowList,
                  child: const Text('عرض المحلات كقائمة'),
                ),
              ],
            ),
          ),
        PositionedDirectional(
          bottom: 0,
          end: 0,
          start: 0,
          child: Align(
            alignment: AlignmentDirectional.bottomEnd,
            child: _Attribution(
              items: widget.tiles.attribution,
              launch: widget.launch,
            ),
          ),
        ),
      ],
    );
  }
}

class _Pin extends StatelessWidget {
  const _Pin({
    required this.store,
    required this.selected,
    required this.onTap,
  });

  final MapStore store;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = YcColors.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: '${store.name}، ${store.category}',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: AnimatedScale(
            scale: selected ? 1 : .82,
            alignment: Alignment.bottomCenter,
            duration: YcMotion.resolve(context, YcMotion.fast),
            child: Icon(
              Icons.location_on,
              size: 50,
              color: selected ? YallaColors.gold : colors.brand,
              shadows: const [
                Shadow(color: Colors.black38, blurRadius: 6, offset: Offset(0, 2)),
                Shadow(color: Colors.white, blurRadius: 2),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Required by OpenStreetMap and the tile provider: always visible on the
/// map, readable in both themes, each part a link.
class _Attribution extends StatelessWidget {
  const _Attribution({required this.items, required this.launch});

  final List<MapAttribution> items;
  final ExternalLauncher launch;

  @override
  Widget build(BuildContext context) => ColoredBox(
        key: const Key('map-attribution'),
        color: Colors.white.withValues(alpha: .86),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Wrap(
            spacing: 8,
            textDirection: TextDirection.ltr,
            children: [
              for (final item in items)
                GestureDetector(
                  onTap: () {
                    final uri = Uri.tryParse(item.url ?? '');
                    if (uri == null || !uri.isScheme('https')) return;
                    unawaited(launch(uri, LaunchMode.externalApplication)
                        .catchError((Object _) => false));
                  },
                  child: Text(
                    item.text,
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(
                      fontSize: 11,
                      color: Colors.black87,
                      height: 1.5,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
}
