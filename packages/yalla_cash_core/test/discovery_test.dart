import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';

http.Response _json(Object body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status,
        headers: {'content-type': 'application/json'});

Map<String, Object?> _store({Object? lat = 35.93, Object? lng = 36.63}) => {
      'id': 's1',
      'name': 'محل',
      'category': 'مطعم',
      'city': 'إدلب',
      'cityId': 'c1',
      'governorateId': 'g1',
      'location': '',
      'logoUrl': '/stores/s1/logo?v=2',
      'latitude': lat,
      'longitude': lng,
      'activeOfferCount': 3,
    };

class _NoTokens implements AuthTokenStore {
  @override
  Future<void> clear() async {}
  @override
  Future<AuthTokens?> read() async =>
      AuthTokens(
          accessToken: 'a', refreshToken: 'r', expiresAt: DateTime(2100));
  @override
  Future<void> write(AuthTokens tokens) async {}
}

/// Answers with whatever the test sets; counts and holds requests.
class _FakeRepo extends InMemoryYallaCashRepository {
  _FakeRepo() : super(YallaCashStore.demo());

  Future<List<HomeAd>> Function(String? governorateId) ads = (_) async => [];
  Future<StoreMapSettings> Function() settings =
      () async => const StoreMapSettings(enabled: true);
  Future<List<MapStore>> Function(String? governorateId, String? cityId)
      mapStores = (_, __) async => [];

  @override
  Future<List<HomeAd>> listHomeAds({String? governorateId}) =>
      ads(governorateId);

  @override
  Future<StoreMapSettings> getStoreMapSettings() => settings();

  @override
  Future<List<MapStore>> listMapStores(
          {String? governorateId, String? cityId, String? category}) =>
      mapStores(governorateId, cityId);
}

MapStore _mapStore(String id, {String category = 'مطعم', bool pinned = true}) =>
    MapStore(
      id: id,
      name: id,
      category: category,
      governorateId: 'g1',
      coordinates: pinned ? const StoreCoordinates(35.93, 36.63) : null,
    );

HomeAd _ad(String id) =>
    HomeAd(id: id, title: id, imageUrl: 'https://x/$id.png');

void main() {
  group('StoreCoordinates', () {
    test('reads a pasted pair and rejects anything else', () {
      for (final text in [
        '35.93, 36.63',
        ' 35.93,36.63 ',
        '(35.93, 36.63)',
        '35.93 36.63',
        '35.93، 36.63',
      ]) {
        expect(StoreCoordinates.tryParse(text),
            const StoreCoordinates(35.93, 36.63),
            reason: text);
      }
      for (final text in [
        '',
        '35.93',
        '35.93,',
        '95, 36.63',
        '35.93, 181',
        '0, 0',
        'إدلب',
        '35.93, 36.63, 12',
      ]) {
        expect(StoreCoordinates.tryParse(text), isNull, reason: text);
      }
    });

    test('a half pair is no position', () {
      expect(StoreCoordinates.fromPair(35.9, null), isNull);
      expect(StoreCoordinates.fromPair(null, 36.6), isNull);
    });

    test('distance', () {
      const idlib = StoreCoordinates(35.93, 36.63);
      expect(idlib.distanceKmTo(idlib), 0);
      // One degree of latitude is about 111 km.
      expect(idlib.distanceKmTo(const StoreCoordinates(36.93, 36.63)),
          closeTo(111, 1));
    });
  });

  group('remote contract', () {
    late List<http.Request> requests;
    late Future<http.Response> Function(http.Request) handler;
    late RemoteYallaCashRepository repository;

    setUp(() {
      requests = [];
      repository = RemoteYallaCashRepository(YallaCashApiClient(
        environment: YallaCashEnvironment(
            apiBaseUrl: Uri.parse('https://api.test/v1'),
            useRemoteBackend: true),
        tokenStore: _NoTokens(),
        httpClient: MockClient((request) {
          requests.add(request);
          return handler(request);
        }),
      ));
    });

    test('map stores: filters, absolute logo, optional position', () async {
      handler = (_) async => _json({
            'items': [_store(), _store(lat: null, lng: null)]
          });
      final stores =
          await repository.listMapStores(governorateId: 'g1', cityId: 'c1');
      final uri = requests.single.url;
      expect(uri.path, '/v1/stores/map');
      expect(uri.queryParameters, {'governorateId': 'g1', 'cityId': 'c1'});
      expect(requests.single.headers.containsKey('authorization'), isFalse);
      expect(stores.first.coordinates, const StoreCoordinates(35.93, 36.63));
      expect(stores.first.logoUrl, 'https://api.test/v1/stores/s1/logo?v=2');
      expect(stores.first.activeOfferCount, 3);
      expect(stores.last.coordinates, isNull);
    });

    test('map settings: tiles only with an https URL and a credit line', () {
      StoreMapSettings parse(Object? tiles, {bool enabled = true}) =>
          StoreMapSettings.fromJson({'enabled': enabled, 'tiles': tiles});
      const credit = [
        {'text': '© OpenStreetMap contributors', 'url': 'https://osm'}
      ];
      const url = 'https://maps.test/{z}/{x}/{y}.png';
      expect(parse(null, enabled: false), StoreMapSettings.disabled);
      expect(parse(null).tiles, isNull);
      expect(parse({'urlTemplate': url}).tiles, isNull);
      expect(
          parse({'urlTemplate': 'http://x/{z}', 'attribution': credit}).tiles,
          isNull);
      final tiles = parse(
          {'urlTemplate': url, 'maxZoom': 19, 'attribution': credit}).tiles!;
      expect(tiles.maxZoom, 19);
      expect(tiles.attribution.single.text, '© OpenStreetMap contributors');
    });

    test('ads: destinations are explicit and unknown ones do nothing', () {
      HomeAd parse(Map<String, Object?> extra) => HomeAd.fromJson(
            {
              'id': 'a',
              'title': 't',
              'imageUrl': '/home-ads/a/image?v=1',
              ...extra
            },
            (v) => v == null ? null : 'https://api.test$v',
          );
      expect(parse({'destination': 'stores_map'}).destination,
          HomeAdDestination.storesMap);
      final offer = parse(
          {'destination': 'offer', 'offerId': 'o1', 'store': _store()});
      expect(offer.destination, HomeAdDestination.offer);
      expect(offer.store!.id, 's1');
      expect(parse({'destination': 'something_new'}).isTappable, isFalse);
      expect(parse({'destination': 'store', 'store': null}).isTappable, isFalse);
      expect(parse({'destination': 'none'}).imageUrl,
          'https://api.test/home-ads/a/image?v=1');
    });

    test('admin ad requests send only what each action changes', () async {
      handler = (_) async => _json({
            'id': 'a1',
            'title': 't',
            'destination': 'store',
            'storeId': 's1',
            'isActive': false,
            'displayOrder': 2,
            'hiddenReason': 'inactive',
          });
      await repository.createHomeAd(const HomeAdDraft(
          title: 't', destination: HomeAdDestination.store, storeId: 's1'));
      await repository.setHomeAdActive('a1', active: true);
      await repository.setHomeAdImage('a1',
          const StoreLogoUpload(bytes: [1, 2, 3], contentType: 'image/png'));
      Object? body(int i) => jsonDecode(requests[i].body);
      expect(requests[0].method, 'POST');
      expect(requests[0].url.path, '/v1/admin/home-ads');
      expect(body(0), {
        'title': 't',
        'destination': 'STORE',
        'storeId': 's1',
        'governorateId': null,
        'displayOrder': 0,
      });
      expect(requests[1].method, 'PATCH');
      expect(body(1), {'isActive': true});
      expect(requests[2].url.path, '/v1/admin/home-ads/a1/image');
      expect(body(2), {'contentType': 'image/png', 'dataBase64': 'AQID'});
    });

    test('coordinates travel alone, and never in a normal store update',
        () async {
      handler = (_) async => _json({
            ..._store(),
            'commissionRate': 5,
            'description': '',
            'createdAt': '2026-01-01T00:00:00Z'
          });
      final saved = await repository.setStoreCoordinates(
          's1', const StoreCoordinates(35.93, 36.63));
      expect(saved.coordinates, const StoreCoordinates(35.93, 36.63));
      expect(jsonDecode(requests[0].body),
          {'latitude': 35.93, 'longitude': 36.63});
      await repository.setStoreCoordinates('s1', null);
      expect(jsonDecode(requests[1].body),
          {'latitude': null, 'longitude': null});
      // An older server rejects unknown fields, so these must stay out.
      await repository.updateStore(saved);
      await repository.createStore(saved);
      for (final request in requests.skip(2)) {
        final body = jsonDecode(request.body) as Map;
        expect(body.keys, isNot(contains('latitude')));
        expect(body.keys, isNot(contains('longitude')));
      }
    });

    test('a store list without coordinates (older server) still loads',
        () async {
      final old = {..._store(), 'commissionRate': 5}
        ..remove('latitude')
        ..remove('longitude');
      handler = (_) async => _json({
            'items': [old]
          });
      expect((await repository.listActiveStores()).single.coordinates, isNull);
    });
  });

  group('HomeAdsCubit', () {
    late _FakeRepo repo;
    late HomeAdsCubit cubit;
    setUp(() => cubit = HomeAdsCubit(repo = _FakeRepo()));
    tearDown(() => cubit.close());

    test('an older server (404) or a lost connection only means no ads',
        () async {
      repo.ads = (_) async => throw const YallaCashFailure(
          statusCode: 404, code: 'not_found', message: '');
      await cubit.load('g1');
      expect(cubit.state, isEmpty);
      repo.ads = (_) async => [_ad('a')];
      await cubit.load('g1');
      repo.ads = (_) async => throw StateError('offline');
      await cubit.load('g1');
      expect(cubit.state, [_ad('a')]); // kept
    });

    test('an unchanged list is not emitted again', () async {
      repo.ads = (_) async => [_ad('a')];
      final emitted = <List<HomeAd>>[];
      final sub = cubit.stream.listen(emitted.add);
      await cubit.load('g1');
      await cubit.load('g1');
      await pumpEventQueue();
      expect(emitted, hasLength(1));
      await sub.cancel();
    });

    test('another governorate never shows the previous one\'s ads', () async {
      repo.ads = (_) async => [_ad('a')];
      await cubit.load('g1');
      final slow = Completer<List<HomeAd>>();
      repo.ads = (g) => g == 'g1' ? slow.future : Future.value([_ad('b')]);
      final late = cubit.load('g1');
      await cubit.load('g2');
      slow.complete([_ad('late')]);
      await late;
      expect(cubit.state, [_ad('b')]);
    });
  });

  group('StoresMapCubit', () {
    late _FakeRepo repo;
    late StoresMapCubit cubit;
    setUp(() => cubit = StoresMapCubit(repo = _FakeRepo()));
    tearDown(() => cubit.close());

    test('a switched-off map or a server without it loads no stores', () async {
      repo.mapStores = (_, __) => fail('must not load stores');
      repo.settings = () async => StoreMapSettings.disabled;
      await cubit.start();
      expect(cubit.state.settings.enabled, isFalse);
      repo.settings = () async => throw const YallaCashFailure(
          statusCode: 404, code: 'not_found', message: '');
      await cubit.start();
      expect(cubit.state.status, LoadStatus.success);
      expect(cubit.state.settings.enabled, isFalse);
    });

    test('opens on the customer\'s city, then browses another one', () async {
      final governorate = (await repo.listActiveGovernorates()).first;
      final city = City(id: 'x', governorateId: governorate.id, nameAr: 'x');
      final asked = <(String?, String?)>[];
      repo.mapStores = (g, c) async {
        asked.add((g, c));
        return [
          _mapStore('a'),
          _mapStore('b', category: 'حلويات', pinned: false),
        ];
      };
      await cubit.start(governorateId: governorate.id);
      expect(cubit.state.governorateId, governorate.id);
      expect(cubit.state.visibleStores, hasLength(2));
      expect(cubit.state.pinnedStores.single.id, 'a');
      expect(cubit.state.categories, ['مطعم', 'حلويات']);

      cubit.selectCategory('حلويات');
      expect(cubit.state.visibleStores.single.id, 'b');
      expect(cubit.state.pinnedStores, isEmpty);

      repo.mapStores = (g, c) async {
        asked.add((g, c));
        return [_mapStore('c')];
      };
      await cubit.browse(governorate.id, city);
      expect(asked, [(governorate.id, null), (governorate.id, 'x')]);
      expect(cubit.state.city, same(city));
      // The chosen category does not exist there: back to all.
      expect(cubit.state.category, isNull);
      expect(cubit.state.visibleStores.single.id, 'c');
    });

    test('a late answer for the previous city is dropped', () async {
      await cubit.start();
      final slow = Completer<List<MapStore>>();
      repo.mapStores = (_, c) =>
          c == 'slow' ? slow.future : Future.value([_mapStore('now')]);
      City city(String id) => City(id: id, governorateId: 'g1', nameAr: id);
      final late = cubit.browse('g1', city('slow'));
      expect(cubit.state.stores, isEmpty);
      await cubit.browse('g1', city('fast'));
      slow.complete([_mapStore('old')]);
      await late;
      expect(cubit.state.stores.single.id, 'now');
    });

    test('a failure can be retried in the same place', () async {
      await cubit.start();
      repo.mapStores = (_, __) async => throw const YallaCashFailure(
          code: 'network_error', message: 'لا يوجد اتصال');
      const city = City(id: 'c', governorateId: 'g1', nameAr: 'c');
      await cubit.browse('g1', city);
      expect(cubit.state.status, LoadStatus.failure);
      expect(cubit.state.failure!.message, 'لا يوجد اتصال');
      repo.mapStores = (_, c) async => [_mapStore(c!)];
      await cubit.browse('g1', city);
      expect(cubit.state.stores.single.id, 'c');
    });

    test('a city of another governorate is never shown with it', () async {
      final governorate = (await repo.listActiveGovernorates()).first;
      final asked = <(String?, String?)>[];
      repo.mapStores = (g, c) async {
        asked.add((g, c));
        return [_mapStore('a')];
      };
      const foreign = City(id: 'far', governorateId: 'other', nameAr: 'دمشق');
      await cubit.browse(governorate.id, foreign);
      expect(cubit.state.governorateId, governorate.id);
      expect(cubit.state.city, isNull); // whole governorate instead
      expect(asked.single, (governorate.id, null));
    });
  });

  group('admin, on a server without coordinates', () {
    test('the store is saved once, shown, and the message says so', () async {
      final store = YallaCashStore.demo();
      final cubit = AdminAppCubit(_OldServerRepo(store));
      final draft = store.stores.first;
      const position = StoreCoordinates(35.93, 36.63);
      final count = store.stores.length;
      for (final (saved, stores) in [
        (
          await cubit.createStore(
              PartnerStore(
                id: 'new',
                name: 'محل جديد',
                category: 'فئة جديدة',
                commissionRate: 5,
                description: '',
                location: '',
                iconSeed: 0,
                governorateId: draft.governorateId,
                cityId: draft.cityId,
              ),
              coordinates: position),
          count + 1
        ),
        (
          await cubit.updateStore(draft.copyWith(name: 'اسم جديد'),
              coordinates: (value: position)),
          count + 1
        ),
      ]) {
        expect(saved, isFalse);
        expect(cubit.state.failure!.code, 'coordinates_not_saved');
        expect(cubit.state.failure!.message, contains('تم حفظ المحل'));
        expect(cubit.state.stores, hasLength(stores));
      }
      expect(cubit.state.stores.map((s) => s.name),
          containsAll(['محل جديد', 'اسم جديد']));
      await cubit.close();
    });
  });

  group('in-memory rules mirror the server', () {
    test('a store update keeps the position; clearing is explicit', () async {
      final repo = InMemoryYallaCashRepository(YallaCashStore.demo());
      final store = (await repo.listAdminStores()).first;
      expect(store.coordinates, isNull); // nothing is fabricated
      const position = StoreCoordinates(35.93, 36.63);
      await repo.setStoreCoordinates(store.id, position);
      final renamed = await repo.updateStore(store.copyWith(name: 'جديد'));
      expect(renamed.name, 'جديد');
      expect(renamed.coordinates, position);
      expect((await repo.setStoreCoordinates(store.id, null)).coordinates,
          isNull);
    });

    test('an ad needs an image to go live and follows its offer', () async {
      var now = DateTime.utc(2026, 12, 13);
      final repo = InMemoryYallaCashRepository(YallaCashStore.demo(),
          clock: () => now);
      final store = (await repo.listActiveStores())
          .firstWhere((s) => s.cityId != null);
      final offer = await repo.createOffer(
          store.id,
          StoreOfferDraft(
              title: 'عرض', endDate: OfferCalendarDate(2026, 12, 14)));
      final ad = await repo.createHomeAd(HomeAdDraft(
          title: 'إعلان',
          destination: HomeAdDestination.offer,
          offerId: offer.id));
      await expectLater(repo.setHomeAdActive(ad.id, active: true),
          throwsA(isA<YallaCashFailure>()));
      await repo.setHomeAdImage(ad.id,
          const StoreLogoUpload(bytes: [1], contentType: 'image/png'));
      await repo.setHomeAdActive(ad.id, active: true);
      final live = (await repo.listHomeAds()).single;
      expect(live.store!.id, store.id);
      expect(live.store!.activeOfferCount, 1);
      now = DateTime.utc(2026, 12, 20);
      expect(await repo.listHomeAds(), isEmpty);
      expect((await repo.listAdminHomeAds()).single.hiddenReason,
          'offer_unavailable');
    });
  });
}

/// The currently deployed backend rejects the two new fields.
class _OldServerRepo extends InMemoryYallaCashRepository {
  _OldServerRepo(super.store);

  @override
  Future<PartnerStore> setStoreCoordinates(
          String storeId, StoreCoordinates? coordinates) async =>
      throw const YallaCashFailure(
          statusCode: 400,
          code: 'bad_request',
          message: 'property latitude should not exist');
}
