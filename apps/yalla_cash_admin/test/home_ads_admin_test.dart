import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yalla_cash_admin/src/admin_app.dart';
import 'package:yalla_cash_admin/src/home_ads_admin.dart';
import 'package:yalla_cash_admin/src/store_coordinates_field.dart';
import 'package:yalla_cash_admin/src/store_offers_admin.dart'
    show OfferImagePicker;
import 'package:yalla_cash_core/yalla_cash_core.dart' hide Banner;
import 'package:yalla_cash_core/yalla_cash_core.dart' as core show Banner;

/// A valid 1x1 PNG.
final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');
final _upload = StoreLogoUpload(bytes: _png, contentType: 'image/png');

class _Repo extends InMemoryYallaCashRepository {
  _Repo(super.store);

  var created = 0;
  var bannerCalls = 0;
  YallaCashFailure? imageFailure;
  YallaCashFailure? listFailure;
  YallaCashFailure? coordinatesFailure;

  @override
  Future<PartnerStore> setStoreCoordinates(
      String storeId, StoreCoordinates? coordinates) async {
    if (coordinatesFailure != null) throw coordinatesFailure!;
    return super.setStoreCoordinates(storeId, coordinates);
  }

  @override
  Future<List<AdminHomeAd>> listAdminHomeAds() async {
    if (listFailure != null) throw listFailure!;
    return super.listAdminHomeAds();
  }

  @override
  Future<AdminHomeAd> createHomeAd(HomeAdDraft draft) {
    created += 1;
    return super.createHomeAd(draft);
  }

  @override
  Future<AdminHomeAd> setHomeAdImage(String adId, StoreLogoUpload image) async {
    if (imageFailure != null) throw imageFailure!;
    return super.setHomeAdImage(adId, image);
  }

  @override
  Future<List<core.Banner>> listAdminBanners({String? placement}) {
    bannerCalls += 1;
    return super.listAdminBanners(placement: placement);
  }
}

void main() {
  late YallaCashStore store;
  late _Repo repo;

  setUp(() => repo = _Repo(store = YallaCashStore.demo()));

  void screen(WidgetTester tester, [Size size = const Size(1400, 1400)]) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Widget app(Widget body, {Brightness brightness = Brightness.light}) =>
      MaterialApp(
        theme: buildYallaTheme(brightness),
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: Scaffold(body: body),
      );

  Future<void> pump(
    WidgetTester tester, {
    OfferImagePicker? pickImage,
    Size size = const Size(1400, 1400),
    Brightness brightness = Brightness.light,
  }) async {
    screen(tester, size);
    await tester.pumpWidget(app(
      HomeAdsAdmin(
        repository: repo,
        pickImage: pickImage ?? () async => (image: _upload, error: null),
      ),
      brightness: brightness,
    ));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, Finder field, String text) async {
    await tap(tester, field);
    await tester.tap(find.text(text).last);
    await tester.pumpAndSettle();
  }

  Future<AdminHomeAd> only() async => (await repo.listAdminHomeAds()).single;

  PartnerStore partner() =>
      store.stores.firstWhere((s) => s.isActive && s.cityId != null);

  testWidgets('creates a map advertisement with its image and shows it',
      (tester) async {
    await pump(tester);
    await tap(tester, find.byKey(const Key('add-home-ad')));
    await tester.enterText(find.byKey(const Key('home-ad-title')), 'اكتشف');

    // No image yet: an active ad cannot be saved.
    await tap(tester, find.byKey(const Key('save-home-ad')));
    expect(find.text('اختر صورة قبل تفعيل الإعلان.'), findsOneWidget);
    expect(repo.created, 0);

    await tap(tester, find.byKey(const Key('pick-home-ad-image')));
    await tap(tester, find.byKey(const Key('save-home-ad')));
    final ad = await only();
    expect(ad.title, 'اكتشف');
    expect(ad.destination, HomeAdDestination.storesMap);
    expect(ad.isActive, isTrue);
    expect(find.byType(HomeAdEditorDialog), findsNothing);
    // The map is off, so the list says why customers do not see it.
    expect(find.text('مخفي: خريطة المحلات متوقفة'), findsOneWidget);
    expect(repo.bannerCalls, 0);
  });

  testWidgets('an offer ad lists only offers that can still be shown',
      (tester) async {
    final target = partner();
    await repo.createOffer(target.id, const StoreOfferDraft(title: 'عرض قائم'));
    await repo.createOffer(
        target.id, const StoreOfferDraft(title: 'عرض متوقف', isActive: false));
    await repo.createOffer(
        target.id,
        StoreOfferDraft(
            title: 'عرض منته', endDate: OfferCalendarDate(2020, 1, 1)));
    await pump(tester);
    await tap(tester, find.byKey(const Key('add-home-ad')));
    await tester.enterText(find.byKey(const Key('home-ad-title')), 'إعلان');
    await tap(tester, find.byKey(const Key('pick-home-ad-image')));
    await choose(tester, find.byKey(const Key('home-ad-destination')),
        HomeAdDestination.offer.labelAr);
    await tap(tester, find.byKey(const Key('save-home-ad')));
    expect(find.text('اختر عرضاً قائماً للمحل.'), findsOneWidget);

    await choose(tester, find.byKey(const Key('home-ad-store')),
        '${target.name} — ${target.category}');
    await tap(tester, find.byKey(ValueKey('home-ad-offer-${target.id}')));
    expect(find.text('عرض متوقف'), findsNothing);
    expect(find.text('عرض منته'), findsNothing);
    await tester.tap(find.text('عرض قائم').last);
    await tester.pumpAndSettle();
    await tap(tester, find.byKey(const Key('save-home-ad')));
    expect((await only()).offerTitle, 'عرض قائم');
    expect(find.text('ظاهر للعملاء'), findsOneWidget);
  });

  testWidgets('a failed image upload can be retried without a duplicate ad',
      (tester) async {
    repo.imageFailure = const YallaCashFailure(
        statusCode: 400, code: 'bad_request', message: 'الصورة مرفوضة');
    await pump(tester);
    await tap(tester, find.byKey(const Key('add-home-ad')));
    await tester.enterText(find.byKey(const Key('home-ad-title')), 'إعلان');
    await tap(tester, find.byKey(const Key('pick-home-ad-image')));
    await tap(tester, find.byKey(const Key('save-home-ad')));
    expect(find.text('الصورة مرفوضة'), findsOneWidget);
    repo.imageFailure = null;
    await tap(tester, find.byKey(const Key('save-home-ad')));
    expect(repo.created, 1);
    expect((await only()).isActive, isTrue);
  });

  testWidgets('edits, switches off and deletes an existing ad', (tester) async {
    final ad = await repo.createHomeAd(const HomeAdDraft(
        title: 'قديم', destination: HomeAdDestination.none));
    await repo.setHomeAdImage(ad.id, _upload);
    await repo.setHomeAdActive(ad.id, active: true);
    await pump(tester);

    await tap(tester, find.byTooltip('تعديل'));
    await tester.enterText(find.byKey(const Key('home-ad-title')), 'جديد');
    await tester.enterText(find.byKey(const Key('home-ad-order')), '7');
    await tap(tester, find.byKey(const Key('save-home-ad')));
    expect((await only()).title, 'جديد');
    expect((await only()).displayOrder, 7);
    expect((await only()).isActive, isTrue);

    await tap(
        tester,
        find.descendant(
            of: find.byKey(ValueKey(ad.id)), matching: find.byType(Switch)));
    expect((await only()).isActive, isFalse);
    expect(find.text('متوقف'), findsOneWidget);

    await tap(tester, find.byTooltip('حذف'));
    await tester.tap(find.text('حذف').last);
    await tester.pumpAndSettle();
    expect(await repo.listAdminHomeAds(), isEmpty);
  });

  testWidgets('the switches are independent and tiles need a provider',
      (tester) async {
    await pump(tester);
    SwitchListTile toggle(String key) =>
        tester.widget(find.byKey(Key(key))) as SwitchListTile;
    expect(toggle('switch-home-ads').value, isTrue);
    expect(toggle('switch-map').value, isFalse);
    expect(toggle('switch-tiles').value, isFalse);
    expect(toggle('switch-tiles').onChanged, isNull);

    await tap(tester, find.byKey(const Key('switch-map')));
    final saved = await repo.getDiscoverySettings();
    expect((saved.mapEnabled, saved.homeAdsEnabled, saved.tilesEnabled),
        (true, true, false));

    await tap(tester, find.byKey(const Key('edit-map-provider')));
    await tester.enterText(
        find.byKey(const Key('tile-url')), 'http://maps.test/tile.png');
    await tap(tester, find.text('حفظ'));
    expect(find.textContaining('https://'), findsWidgets);
    expect((await repo.getDiscoverySettings()).tileUrlTemplate, isEmpty);
    await tap(tester, find.text('تعبئة إعدادات Geoapify'));
    await tap(tester, find.text('حفظ'));
    final provider = await repo.getDiscoverySettings();
    expect(provider.tileUrlTemplate, contains('apiKey={apiKey}'));
    expect(provider.tileAttribution, contains('Geoapify'));
    // Choosing a provider never switches the pictures on by itself.
    expect(provider.tilesEnabled, isFalse);
    expect(toggle('switch-tiles').onChanged, isNotNull);
  });

  testWidgets('a server without the feature says so and changes nothing',
      (tester) async {
    repo.listFailure = const YallaCashFailure(
        statusCode: 404, code: 'not_found', message: 'Cannot GET');
    await pump(tester);
    expect(find.text('هذه الميزة غير متوفرة على الخادم بعد.'), findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('add-home-ad')))
            .onPressed,
        isNull);
  });

  testWidgets('fits a phone in dark mode, list and editor', (tester) async {
    await repo.createHomeAd(const HomeAdDraft(
        title: 'إعلان', destination: HomeAdDestination.none));
    await pump(tester,
        size: const Size(360, 740), brightness: Brightness.dark);
    await tap(tester, find.byTooltip('تعديل'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('image size: real pixels are checked', (tester) async {
    expect(homeAdImageSizeError(1200, 360), isNull);
    expect(homeAdImageSizeError(1200, 500), isNotNull);
    expect(homeAdImageSizeError(400, 120), isNotNull);
    expect(homeAdImageSizeError(3000, 500), isNotNull);

    Future<StoreLogoUpload> image(int width, int height) async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(Colors.blue, BlendMode.src);
      final picture = await recorder.endRecording().toImage(width, height);
      final bytes = await picture.toByteData(format: ui.ImageByteFormat.png);
      return StoreLogoUpload(
          bytes: bytes!.buffer.asUint8List(), contentType: 'image/png');
    }

    await tester.runAsync(() async {
      final good = (image: await image(1200, 360), error: null);
      expect((await checkHomeAdImage(good)).image, same(good.image));
      final bad = (image: await image(600, 600), error: null);
      final rejected = await checkHomeAdImage(bad);
      expect(rejected.image, isNull);
      expect(rejected.error, contains('600×600'));
      const broken = StoreLogoUpload(
          bytes: [0x89, 0x50, 0x4E, 0x47], contentType: 'image/png');
      expect((await checkHomeAdImage((image: broken, error: null))).error,
          isNotNull);
    });
  });

  group('store coordinates', () {
    Future<void> openStore(WidgetTester tester, {bool create = false}) async {
      screen(tester);
      final cubit = AdminAppCubit(repo);
      addTearDown(cubit.close);
      await tester.pumpWidget(app(
          StoresAdmin(cubit: cubit, stores: store.stores, repository: repo)));
      await tap(
          tester, create ? find.text('إضافة محل') : find.text('تعديل').first);
    }

    final field = find.byKey(const Key('store-coordinates'));

    testWidgets('sets, keeps and clears the position as a pair',
        (tester) async {
      final first = store.stores.firstWhere((s) => s.isActive);
      await openStore(tester);
      await tester.enterText(field, '35.93');
      await tap(tester, find.text('حفظ'));
      expect(find.textContaining('اكتب خط العرض ثم خط الطول'), findsOneWidget);
      await tester.enterText(field, '35.93, 36.63');
      await tap(tester, find.text('حفظ'));
      PartnerStore now() => store.stores.firstWhere((s) => s.id == first.id);
      expect(now().coordinates, const StoreCoordinates(35.93, 36.63));

      await openStore(tester);
      expect(tester.widget<TextField>(field).controller!.text, '35.93, 36.63');
      await tap(tester, find.text('حفظ'));
      expect(now().coordinates, const StoreCoordinates(35.93, 36.63));

      await openStore(tester);
      await tester.enterText(field, '');
      await tap(tester, find.text('حفظ'));
      expect(now().coordinates, isNull);
    });

    testWidgets('an older server: the store is saved and the message says so',
        (tester) async {
      repo.coordinatesFailure = const YallaCashFailure(
          statusCode: 400,
          code: 'bad_request',
          message: 'property latitude should not exist');
      await openStore(tester);
      await tester.enterText(field, '35.93, 36.63');
      await tap(tester, find.text('حفظ'));
      expect(find.textContaining('تم حفظ المحل، لكن تعذر حفظ إحداثياته'),
          findsOneWidget);
      expect(find.textContaining('latitude'), findsNothing);
    });

    test('warns about a place that is probably swapped', () {
      const idlib = StoreCoordinates(35.93, 36.63);
      expect(storeCoordinatesWarning(idlib, const []), isNull);
      expect(
          storeCoordinatesWarning(const StoreCoordinates(35.94, 36.64), [idlib]),
          isNull);
      // Swapped, still "inside" Syria's range: caught by the city's stores.
      expect(
          storeCoordinatesWarning(const StoreCoordinates(36.63, 35.93), [idlib]),
          contains('كم'));
      expect(storeCoordinatesWarning(const StoreCoordinates(48, 2), const []),
          contains('خارج سوريا'));
    });

    testWidgets('the filter lists stores that still need a position',
        (tester) async {
      final active = store.stores.where((s) => s.isActive).toList();
      await repo.setStoreCoordinates(
          active.first.id, const StoreCoordinates(35.93, 36.63));
      screen(tester);
      final cubit = AdminAppCubit(repo);
      addTearDown(cubit.close);
      await tester.pumpWidget(app(
          StoresAdmin(cubit: cubit, stores: store.stores, repository: repo)));
      expect(find.text(active.first.name), findsOneWidget);
      await tap(tester, find.byKey(const Key('stores-without-coordinates')));
      expect(find.text(active.first.name), findsNothing);
      expect(find.text(active.last.name), findsOneWidget);
    });
  });
}
