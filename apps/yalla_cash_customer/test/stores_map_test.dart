import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:url_launcher/url_launcher.dart' show LaunchMode;
import 'package:yalla_cash_core/yalla_cash_core.dart' hide Banner;
import 'package:yalla_cash_customer/src/features/stores_map/store_directions.dart';
import 'package:yalla_cash_customer/src/features/stores_map/stores_map_page.dart';
import 'package:yalla_cash_customer/src/features/stores_map/stores_map_view.dart';
import 'package:yalla_cash_customer/src/ui/customer_theme.dart';

/// The nearby stores page: map and list, browsing other cities, stores
/// without a position, missing map pictures and external directions. The
/// positions below are test values, not real stores.

const _tiles = StoreMapSettings(
  enabled: true,
  tiles: MapTiles(
    urlTemplate: 'https://tiles.example/{z}/{x}/{y}.png?apiKey=secret',
    attribution: [
      MapAttribution('© OpenStreetMap contributors',
          'https://www.openstreetmap.org/copyright'),
      MapAttribution('Powered by Example', 'https://tiles.example/'),
    ],
  ),
);
const _noTiles = StoreMapSettings(enabled: true);

MapStore _shop(
  String id, {
  String category = 'مطاعم',
  String cityId = 'city-damascus',
  StoreCoordinates? at,
  int offers = 0,
}) =>
    MapStore(
      id: id,
      name: 'محل $id',
      category: category,
      governorateId: cityId == 'city-damascus' ? 'gov-damascus' : 'gov-idlib',
      cityId: cityId,
      location: 'شارع $id',
      coordinates: at,
      activeOfferCount: offers,
    );

final _a = _shop('a', at: StoreCoordinates.fromPair(33.51, 36.29), offers: 2);
final _b = _shop('b',
    category: 'كافيهات', at: StoreCoordinates.fromPair(33.52, 36.31));
final _c = _shop('c', offers: 12);
final _d = _shop('d',
    cityId: 'city-idlib', at: StoreCoordinates.fromPair(35.93, 36.63));

class _Repo extends InMemoryYallaCashRepository {
  _Repo(super.store);

  StoreMapSettings settings = _tiles;
  List<MapStore> shops = [_a, _b, _c, _d];
  Object? settingsFailure;
  Object? storesFailure;
  final browsed = <(String?, String?)>[];

  @override
  Future<StoreMapSettings> getStoreMapSettings() async {
    if (settingsFailure case final error?) throw error;
    return settings;
  }

  @override
  Future<List<MapStore>> listMapStores({
    String? governorateId,
    String? cityId,
    String? category,
  }) async {
    browsed.add((governorateId, cityId));
    if (storesFailure case final error?) throw error;
    return [
      for (final s in shops)
        if (s.governorateId == governorateId &&
            (cityId == null || s.cityId == cityId))
          s,
    ];
  }
}

/// Serves every tile from memory, or fails every one.
class _Tiles extends TileProvider {
  _Tiles({required this.fail});

  final bool fail;

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) =>
      fail ? const _BrokenImage() : MemoryImage(TileProvider.transparentImage);
}

class _BrokenImage extends ImageProvider<_BrokenImage> {
  const _BrokenImage();

  @override
  Future<_BrokenImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_BrokenImage key, ImageDecoderCallback _) =>
      OneFrameImageStreamCompleter(
          Future.error(Exception('no connection'), StackTrace.empty));
}

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    for (var j = 0; j < 3; j++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }
}

Finder _pin(String id) => find.byWidgetPredicate(
    (w) => w is Semantics && (w.properties.label ?? '').startsWith('محل $id،'));

void main() {
  late YallaCashStore store;
  late _Repo repo;
  late List<(Uri, LaunchMode)> launched;
  late List<String> opened;
  late bool Function(Uri uri, LaunchMode mode) canLaunch;

  Future<bool> launch(Uri uri, LaunchMode mode) async {
    launched.add((uri, mode));
    return canLaunch(uri, mode);
  }

  setUp(() {
    store = YallaCashStore.demo()..loginDemoCustomer();
    repo = _Repo(store);
    launched = [];
    opened = [];
    canLaunch = (_, __) => true;
  });
  tearDown(() => store.dispose());

  Future<void> pump(
    WidgetTester tester, {
    bool tilesFail = false,
    double width = 400,
    double height = 800,
    double textScale = 1,
    Brightness brightness = Brightness.light,
    String? governorateId = 'gov-damascus',
    String? cityId = 'city-damascus',
  }) async {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(MaterialApp(
      theme: buildCustomerTheme(brightness),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: StoresMapPage(
        repository: repo,
        initialGovernorateId: governorateId,
        initialCityId: cityId,
        onOpenStore: (_, s) => opened.add(s.id),
        tileProvider: () => _Tiles(fail: tilesFail),
        launch: launch,
      ),
    ));
    await _frames(tester);
  }

  group('map', () {
    testWidgets('one pin per store with a position, none for the others',
        (tester) async {
      await pump(tester);
      expect(find.byType(FlutterMap), findsOneWidget);
      final layer = tester.widget<MarkerLayer>(find.byType(MarkerLayer));
      expect(layer.markers.map((m) => m.point.latitude), [33.51, 33.52]);
      // Both are framed inside the map.
      final map = tester.getRect(find.byType(FlutterMap));
      for (final id in ['a', 'b']) {
        expect(map.contains(tester.getCenter(_pin(id))), isTrue);
      }
      expect(find.textContaining('وتظهر في القائمة فقط'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a tapped pin shows the store, its offers and the buttons',
        (tester) async {
      await pump(tester);
      expect(find.text('التفاصيل'), findsNothing);
      await tester.tap(_pin('a'));
      await _frames(tester);
      expect(find.text('محل a'), findsOneWidget);
      expect(find.text('مطاعم · شارع a'), findsOneWidget);
      expect(find.text('عرضان متاحان'), findsOneWidget);
      await tester.tap(find.text('التفاصيل'));
      expect(opened, ['a']);
      // The credit line is still on screen, above the store card.
      expect(
        tester.getBottomLeft(find.byKey(const Key('map-attribution'))).dy,
        lessThanOrEqualTo(tester
            .getTopLeft(find.byKey(const Key('map-selected-store')))
            .dy),
      );
      // The tapped pin was centred; pan to the other one.
      await tester.timedDrag(find.byType(FlutterMap), const Offset(-160, 180),
          const Duration(milliseconds: 400));
      await _frames(tester);
      await tester.tap(_pin('b'));
      await _frames(tester);
      expect(find.text('محل b'), findsOneWidget);
      expect(find.text('محل a'), findsNothing);
    });

    testWidgets('provider and OpenStreetMap credit, with working links',
        (tester) async {
      await pump(tester);
      expect(find.text('Powered by Example').hitTestable(), findsOneWidget);
      await tester.tap(find.text('© OpenStreetMap contributors'));
      expect(launched.single.$1.toString(),
          'https://www.openstreetmap.org/copyright');
    });

    testWidgets('failed map pictures: a message; the pins and the list stay',
        (tester) async {
      await pump(tester, tilesFail: true);
      expect(find.byKey(const Key('map-tiles-failed')), findsOneWidget);
      expect(_pin('a'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('عرض المحلات كقائمة'));
      await _frames(tester);
      expect(find.byKey(const Key('map-store-list')), findsOneWidget);
    });

    testWidgets('no message while the pictures load normally', (tester) async {
      await pump(tester);
      expect(find.byKey(const Key('map-tiles-failed')), findsNothing);
    });

    for (final (width, height, scale, brightness) in [
      (320.0, 568.0, 1.0, Brightness.light),
      (320.0, 568.0, 2.0, Brightness.dark),
      (412.0, 900.0, 1.3, Brightness.dark),
    ]) {
      for (final fail in [false, true]) {
        testWidgets(
            'fits ${width}x$height text x$scale $brightness '
            'tilesFail=$fail', (tester) async {
          await pump(tester,
              width: width,
              height: height,
              textScale: scale,
              brightness: brightness,
              tilesFail: fail);
          expect(tester.takeException(), isNull);
          if (!fail) {
            await tester.tap(_pin('a'));
            await _frames(tester);
            expect(tester.takeException(), isNull);
          }
          await tester.tap(find.text('القائمة'));
          await _frames(tester);
          await tester.drag(
              find.byKey(const Key('map-store-list')), const Offset(0, -400));
          await _frames(tester);
          expect(tester.takeException(), isNull);
          await tester.tap(find.byKey(const Key('map-place')));
          await _frames(tester);
          expect(tester.takeException(), isNull);
        });
      }
    }

    test('the cached tile name does not depend on the provider key', () {
      const url = 'https://tiles.example/1/2/3.png?style=a&apiKey=';
      expect(mapTileCacheKey('${url}one'), mapTileCacheKey('${url}two'));
      expect(mapTileCacheKey('${url}one'),
          isNot(mapTileCacheKey('https://tiles.example/1/2/4.png?style=a')));
      expect(mapTileCacheKey('${url}one'),
          isNot(mapTileCacheKey('https://tiles.example/1/2/3.png?style=b')));
    });
  });

  group('list', () {
    testWidgets('holds every store, with directions only for known positions',
        (tester) async {
      await pump(tester, height: 1200);
      await tester.tap(find.text('القائمة'));
      await _frames(tester);
      for (final id in ['a', 'b', 'c']) {
        expect(find.text('محل $id'), findsOneWidget);
      }
      expect(find.text('12 عرضاً متاحاً'), findsOneWidget);
      expect(find.text('لا توجد عروض حالياً'), findsOneWidget);
      expect(find.text('التفاصيل'), findsNWidgets(3));
      expect(find.text('الاتجاهات'), findsNWidgets(2));
    });

    testWidgets('comes first when no store has a position', (tester) async {
      repo.shops = [_c];
      await pump(tester);
      expect(find.byType(FlutterMap), findsNothing);
      expect(find.byKey(const Key('map-no-positions')), findsOneWidget);
      expect(find.text('محل c'), findsOneWidget);
    });

    testWidgets('is all there is while map pictures are switched off',
        (tester) async {
      repo.settings = _noTiles;
      await pump(tester);
      expect(find.byType(FlutterMap), findsNothing);
      expect(find.text('الخريطة'), findsNothing);
      expect(find.byKey(const Key('map-list-only')), findsOneWidget);
      expect(find.text('محل a'), findsOneWidget);
    });

    test('offer counts in correct Arabic', () {
      expect([0, 1, 2, 3, 10, 11, 100, 103].map(offerCountLabel), [
        'لا توجد عروض حالياً',
        'عرض واحد متاح',
        'عرضان متاحان',
        '3 عروض متاحة',
        '10 عروض متاحة',
        '11 عرضاً متاحاً',
        '100 عرض متاح',
        '103 عروض متاحة',
      ]);
    });
  });

  group('browsing', () {
    testWidgets('opens on the saved city; another one is only shown',
        (tester) async {
      await pump(tester);
      expect(repo.browsed, [('gov-damascus', 'city-damascus')]);
      final saved = store.currentCustomer!;
      await tester.tap(find.byKey(const Key('map-place')));
      await _frames(tester);
      await tester.tap(find.widgetWithText(ChoiceChip, 'إدلب'));
      await _frames(tester);
      expect(find.text('أريحا'), findsOneWidget);
      await tester.tap(find.widgetWithText(ListTile, 'إدلب'));
      await _frames(tester);
      expect(repo.browsed.last, ('gov-idlib', 'city-idlib'));
      expect(find.text('إدلب · إدلب'), findsOneWidget);
      expect(_pin('d'), findsOneWidget);
      expect(_pin('a'), findsNothing);
      expect(store.currentCustomer!.governorateId, saved.governorateId);
      expect(store.currentCustomer!.cityId, saved.cityId);
    });

    testWidgets('a city without stores says so and offers another',
        (tester) async {
      await pump(tester, governorateId: 'gov-idlib', cityId: 'city-ariha');
      expect(find.text('لا توجد محلات هنا حالياً'), findsOneWidget);
      expect(find.text('اختيار مدينة أخرى'), findsOneWidget);
    });

    testWidgets('a category filters the pins and the list', (tester) async {
      await pump(tester);
      await tester.tap(find.widgetWithText(ChoiceChip, 'كافيهات'));
      await _frames(tester);
      expect(_pin('a'), findsNothing);
      expect(_pin('b'), findsOneWidget);
      await tester.tap(find.text('القائمة'));
      await _frames(tester);
      expect(find.text('محل b'), findsOneWidget);
      expect(find.text('محل c'), findsNothing);
    });
  });

  group('unavailable', () {
    testWidgets('switched off', (tester) async {
      repo.settings = StoreMapSettings.disabled;
      await pump(tester);
      expect(find.byKey(const Key('map-unavailable')), findsOneWidget);
      expect(repo.browsed, isEmpty);
    });

    testWidgets('an older server without the map', (tester) async {
      repo.settingsFailure = const YallaCashFailure(
          code: 'not_found', message: 'x', statusCode: 404);
      await pump(tester);
      expect(find.byKey(const Key('map-unavailable')), findsOneWidget);
    });

    testWidgets('an error can be retried', (tester) async {
      repo.storesFailure =
          const YallaCashFailure(code: 'network', message: 'لا يوجد اتصال');
      await pump(tester);
      expect(find.text('تعذر تحميل المحلات'), findsOneWidget);
      repo.storesFailure = null;
      await tester.tap(find.text('إعادة المحاولة'));
      await _frames(tester);
      expect(find.byType(FlutterMap), findsOneWidget);
    });
  });

  group('directions', () {
    final at = StoreCoordinates.fromPair(33.5, 36.25)!;

    test('a maps app first, with only the store position', () async {
      expect(await openStoreDirections(at, 'محل', launch: launch), isTrue);
      expect(launched.single.$1.toString(),
          'https://www.google.com/maps/dir/?api=1&destination=33.5%2C36.25');
      expect(launched.single.$2, LaunchMode.externalNonBrowserApplication);
    });

    test('then any other maps app, then the browser', () async {
      canLaunch = (uri, mode) =>
          mode == LaunchMode.externalApplication && uri.scheme == 'https'
              ? true
              : throw Exception('no app');
      expect(
          await openStoreDirections(at, 'محل (1) & شركاه', launch: launch),
          isTrue);
      expect(launched.map((l) => l.$1.scheme), ['https', 'geo', 'https']);
      final geo = launched[1].$1.toString();
      expect(geo, startsWith('geo:33.5,36.25?q=33.5,36.25('));
      expect(geo, isNot(contains('&')));
    });

    test('nothing available', () async {
      canLaunch = (_, __) => false;
      expect(await openStoreDirections(at, 'محل', launch: launch), isFalse);
      expect(launched, hasLength(3));
    });

    testWidgets('tells the customer when nothing can open it', (tester) async {
      canLaunch = (_, __) => false;
      await pump(tester);
      await tester.tap(_pin('a'));
      await _frames(tester);
      await tester.tap(find.text('الاتجاهات'));
      await _frames(tester);
      expect(find.text('تعذر فتح تطبيق الخرائط على هذا الجهاز.'),
          findsOneWidget);
    });
  });
}
