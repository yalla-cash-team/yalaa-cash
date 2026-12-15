import 'dart:typed_data';

import 'package:flutter/material.dart' hide Banner;
import 'package:flutter/painting.dart' as painting;
import 'package:flutter_test/flutter_test.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';
import 'package:yalla_cash_customer/src/customer_app.dart';
import 'package:yalla_cash_customer/src/features/home/secondary_ad_carousel.dart';
import 'package:yalla_cash_customer/src/features/stores_map/stores_map_page.dart';
import 'package:yalla_cash_customer/src/ui/customer_theme.dart';
import 'package:yalla_cash_customer/src/ui/premium.dart';

import 'support/fake_image_http.dart';

/// The secondary carousel under the main Home banner: its own data, its own
/// 120-second timer, and a destination chosen by the admin for every ad.

String _url(String id) => 'https://cdn.example/ads/$id.png';

const _mapStore = MapStore(
  id: 'store-x',
  name: 'محل بعيد',
  category: 'مطاعم',
  governorateId: 'gov-idlib',
  location: 'إدلب',
);

HomeAd _ad(
  String id, {
  HomeAdDestination destination = HomeAdDestination.none,
  MapStore? store,
  String? offerId,
}) =>
    HomeAd(
      id: id,
      title: 'إعلان $id',
      imageUrl: _url(id),
      destination: destination,
      store: store,
      offerId: offerId,
    );

class _Repo extends InMemoryYallaCashRepository {
  _Repo(super.store, this.ads);

  List<HomeAd> ads;
  Object? failure;
  final requested = <String?>[];

  @override
  Future<List<HomeAd>> listHomeAds({String? governorateId}) async {
    requested.add(governorateId);
    if (failure case final error?) throw error;
    return ads;
  }
}

final _pager = find.byKey(const Key('secondary-ads'));

PageController _controller(WidgetTester tester) =>
    tester.widget<PageView>(_pager).controller!;

int _shown(WidgetTester tester, int count) =>
    _controller(tester).page!.round() % count;

Future<void> _frames(WidgetTester tester, [int count = 12]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Real time for image loading, without moving the test clock.
Future<void> _load(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump();
  }
}

/// Loads the next picture, then plays the slide.
Future<void> _slide(WidgetTester tester) async {
  await _load(tester);
  await _frames(tester);
}

void _expectOnlyImageFailures(WidgetTester tester) {
  var error = tester.takeException() as Object?;
  while (error != null) {
    expect(error, isA<NetworkImageLoadException>());
    error = tester.takeException() as Object?;
  }
}

void main() {
  late Map<String, Uint8List> images;

  setUp(() => images = {});

  void ads(
    String name,
    Future<void> Function(WidgetTester tester) body,
  ) =>
      testWidgets(name, (tester) async {
        final png = (await tester.runAsync(() => drawPng(1200, 360, (c, s) {
              c.drawRect(Offset.zero & s, Paint()..color = Colors.teal);
            })))!;
        for (final id in ['a', 'b', 'c']) {
          images[_url(id)] = png;
        }
        painting.imageCache.clear();
        painting.imageCache.clearLiveImages();
        painting.debugNetworkImageHttpClientProvider =
            () => FakeImageHttpClient(images);
        try {
          await body(tester);
        } finally {
          painting.debugNetworkImageHttpClientProvider = null;
        }
      });

  void viewport(WidgetTester tester, double width, [double height = 900]) {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<void> pumpCarousel(
    WidgetTester tester,
    List<HomeAd> list, {
    double width = 375,
    Brightness brightness = Brightness.light,
    ValueChanged<HomeAd>? onOpen,
  }) async {
    viewport(tester, width);
    final store = YallaCashStore.demo();
    addTearDown(store.dispose);
    final cubit = HomeAdsCubit(_Repo(store, list));
    addTearDown(cubit.close);
    await cubit.load(null);
    await tester.pumpWidget(MaterialApp(
      theme: buildCustomerTheme(brightness),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: Scaffold(
        body: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          children: [
            SecondaryAdCarousel(cubit: cubit, onOpen: onOpen ?? (_) {}),
          ],
        ),
      ),
    ));
    await _load(tester);
  }

  group('autoplay', () {
    ads('waits 120 seconds, then moves', (tester) async {
      expect(secondaryAdInterval, const Duration(seconds: 120));
      await pumpCarousel(tester, [_ad('a'), _ad('b')]);
      await tester.pump(const Duration(seconds: 119, milliseconds: 900));
      await _load(tester);
      expect(_controller(tester).page! % 2, 0);
      await tester.pump(const Duration(milliseconds: 100));
      await _slide(tester);
      expect(_shown(tester, 2), 1);
    });

    ads('moves every 120 seconds and loops', (tester) async {
      await pumpCarousel(tester, [_ad('a'), _ad('b'), _ad('c')]);
      for (final next in [1, 2, 0, 1]) {
        await tester.pump(const Duration(seconds: 118));
        await _load(tester);
        expect(_shown(tester, 3), isNot(next));
        await tester.pump(const Duration(seconds: 2));
        await _slide(tester);
        expect(_shown(tester, 3), next);
      }
    });

    ads('slides smoothly, without a jump', (tester) async {
      await pumpCarousel(tester, [_ad('a'), _ad('b')]);
      final start = _controller(tester).page!;
      await tester.pump(secondaryAdInterval);
      await _load(tester);
      var previous = start;
      var between = 0;
      for (var i = 0; i < 50; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final page = _controller(tester).page!;
        expect(page, greaterThanOrEqualTo(previous));
        expect(page - previous, lessThan(.1));
        if (page > start && page < start + 1) between++;
        previous = page;
      }
      expect(previous, start + 1);
      expect(between, greaterThan(30));
    });

    ads('reduced motion changes the ad at once', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await pumpCarousel(tester, [_ad('a'), _ad('b')]);
      final start = _controller(tester).page!;
      await tester.pump(secondaryAdInterval);
      await _load(tester);
      expect(_controller(tester).page, start + 1);
    });

    ads('skips an ad whose picture fails; swiping to it shows its title',
        (tester) async {
      images.remove(_url('b'));
      await pumpCarousel(tester, [_ad('a'), _ad('b'), _ad('c')]);
      await tester.pump(secondaryAdInterval);
      await _slide(tester);
      expect(_shown(tester, 3), 2);
      await tester.fling(_pager, const Offset(-250, 0), 900);
      await _slide(tester);
      expect(_shown(tester, 3), 1);
      expect(find.text('إعلان b'), findsOneWidget);
      _expectOnlyImageFailures(tester);
    });
  });

  group('swiping', () {
    ads('RTL: dragging right goes on, dragging left goes back', (tester) async {
      await pumpCarousel(tester, [_ad('a'), _ad('b'), _ad('c')]);
      await tester.fling(_pager, const Offset(250, 0), 900);
      await _frames(tester);
      expect(_shown(tester, 3), 1);
      await tester.fling(_pager, const Offset(-250, 0), 900);
      await _frames(tester);
      await tester.fling(_pager, const Offset(-250, 0), 900);
      await _frames(tester);
      expect(_shown(tester, 3), 2, reason: 'endless in both directions');
    });

    ads('a swipe starts a full new 120 seconds', (tester) async {
      await pumpCarousel(tester, [_ad('a'), _ad('b'), _ad('c')]);
      await tester.pump(const Duration(seconds: 100));
      await tester.fling(_pager, const Offset(250, 0), 900);
      await _frames(tester);
      expect(_shown(tester, 3), 1);
      await tester.pump(const Duration(seconds: 110));
      await _load(tester);
      expect(_shown(tester, 3), 1);
      await tester.pump(const Duration(seconds: 12));
      await _slide(tester);
      expect(_shown(tester, 3), 2);
    });

    ads('never moves under a finger', (tester) async {
      await pumpCarousel(tester, [_ad('a'), _ad('b')]);
      final gesture = await tester.startGesture(tester.getCenter(_pager));
      await gesture.moveBy(const Offset(40, 0));
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump();
      final held = _controller(tester).page;
      await tester.pump(const Duration(seconds: 130));
      await _load(tester);
      expect(_controller(tester).page, held);
      await gesture.up();
      await _frames(tester);
    });

    ads('the dots follow the shown ad', (tester) async {
      await pumpCarousel(tester, [_ad('a'), _ad('b'), _ad('c')]);
      YcPageDots dots() => tester.widget(find.byType(YcPageDots));
      expect((dots().count, dots().index), (3, 0));
      await tester.fling(_pager, const Offset(250, 0), 900);
      await _frames(tester);
      expect(dots().index, 1);
    });
  });

  group('zero and one ad', () {
    ads('no ads take no space', (tester) async {
      await pumpCarousel(tester, const []);
      final carousel = find.byType(SecondaryAdCarousel, skipOffstage: false);
      expect(tester.getSize(carousel).height, 0);
    });

    ads('one ad: no pager, no dots, still tappable', (tester) async {
      final opened = <String>[];
      await pumpCarousel(
        tester,
        [_ad('a', destination: HomeAdDestination.storesMap)],
        onOpen: (ad) => opened.add(ad.id),
      );
      expect(_pager, findsNothing);
      expect(find.byType(YcPageDots), findsNothing);
      expect(find.byType(RawImage), findsOneWidget);
      await tester.tap(find.byType(InkWell));
      expect(opened, ['a']);
    });

    ads('an ad without a destination cannot be tapped', (tester) async {
      await pumpCarousel(tester, [_ad('a')],
          onOpen: (_) => fail('nothing to open'));
      expect(find.byType(InkWell), findsNothing);
      await tester.tap(find.byType(SecondaryAdCarousel));
    });
  });

  group('size', () {
    for (final (width, brightness) in [
      (320.0, Brightness.light),
      (360.0, Brightness.dark),
      (412.0, Brightness.light),
      (800.0, Brightness.dark),
    ]) {
      ads('${width}dp $brightness: 90-110dp high and on the page grid',
          (tester) async {
        await pumpCarousel(tester, [_ad('a'), _ad('b')],
            width: width, brightness: brightness);
        final card = tester.getRect(find.byType(YcNetworkImage).first);
        expect(card.height, inInclusiveRange(90, 110));
        expect(card.width, width >= 800 ? 440 : width - 36);
        expect(card.center.dx, closeTo(width / 2, .01));
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('on Home', () {
    late YallaCashStore store;
    late _Repo repo;

    Future<void> pumpShell(
      WidgetTester tester,
      List<HomeAd> list, {
      List<Banner> banners = const [],
      Object? failure,
    }) async {
      viewport(tester, 400);
      store = YallaCashStore.demo()..loginDemoCustomer();
      addTearDown(store.dispose);
      repo = _Repo(store, list)..failure = failure;
      final cubit = CustomerAppCubit(repo);
      addTearDown(cubit.close);
      await tester.pumpWidget(MaterialApp(
        theme: buildCustomerTheme(Brightness.light),
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        // The shell keeps the given state, so nothing but the tested widget
        // moves between frames.
        home: CustomerShell(
          cubit: cubit,
          state: cubit.state.copyWith(
            customer: store.currentCustomer,
            stores: store.stores.toList(),
            banners: banners,
          ),
          repository: repo,
          darkMode: false,
          onDarkModeChanged: (_) {},
        ),
      ));
      await _slide(tester);
    }

    Banner banner(String id) => Banner(
          id: id,
          title: id,
          imageUrl: _url(id),
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
        );

    ads('sits right under the main carousel, which keeps its 3 seconds',
        (tester) async {
      await pumpShell(tester, [_ad('a'), _ad('b')],
          banners: [banner('a'), banner('c')]);
      final main = find.byWidgetPredicate(
          (w) => w is PageView && w.key != const Key('secondary-ads'));
      expect(main, findsOneWidget);
      final gap = tester.getTopLeft(_pager).dy - tester.getBottomLeft(main).dy;
      expect(gap, inInclusiveRange(1, 32));
      expect(tester.getBottomLeft(_pager).dy,
          lessThan(tester.getTopLeft(find.text('المحلات الحصرية في مدينتك')).dy));
      final controller = tester.widget<PageView>(main).controller!;
      final page = controller.page!.round();
      await tester.pump(const Duration(seconds: 3));
      await _slide(tester);
      expect(controller.page!.round(), greaterThan(page));
      expect(_shown(tester, 2), 0, reason: 'the timers are independent');
    });

    ads('another tab stops the timer; coming back starts a full new 120s',
        (tester) async {
      await pumpShell(tester, [_ad('a'), _ad('b')]);
      await tester.pump(const Duration(seconds: 100));
      await tester.tap(find.text('كودي').last);
      await _frames(tester, 3);
      await tester.pump(const Duration(seconds: 500));
      await tester.tap(find.text('الرئيسية').last);
      await _frames(tester, 3);
      expect(_shown(tester, 2), 0);
      await tester.pump(const Duration(seconds: 110));
      await _load(tester);
      expect(_shown(tester, 2), 0);
      await tester.pump(const Duration(seconds: 12));
      await _slide(tester);
      expect(_shown(tester, 2), 1);
    });

    ads('a page over Home stops the timer too', (tester) async {
      await pumpShell(tester, [_ad('a'), _ad('b')]);
      final navigator =
          tester.state<NavigatorState>(find.byType(Navigator).first)
            ..push(MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('page')))).ignore();
      await _frames(tester);
      await tester.pump(const Duration(seconds: 500));
      navigator.pop();
      await _frames(tester);
      expect(_shown(tester, 2), 0);
      await tester.pump(const Duration(seconds: 110));
      await _load(tester);
      expect(_shown(tester, 2), 0);
      await tester.pump(const Duration(seconds: 12));
      await _slide(tester);
      expect(_shown(tester, 2), 1);
    });

    ads('the background stops the timer', (tester) async {
      await pumpShell(tester, [_ad('a'), _ad('b')]);
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.pump(const Duration(seconds: 500));
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.pump(const Duration(seconds: 100));
      await _load(tester);
      expect(_shown(tester, 2), 0);
      await tester.pump(const Duration(seconds: 20));
      await _slide(tester);
      expect(_shown(tester, 2), 1);
    });

    // A timer left behind fails the test by itself ("Timer still pending").
    ads('leaving Home for good leaves no timer', (tester) async {
      await pumpShell(tester, [_ad('a'), _ad('b')]);
      await tester.pumpWidget(const SizedBox());
    });

    ads('an older server without ads leaves Home as it was', (tester) async {
      await pumpShell(tester, const [],
          failure: const YallaCashFailure(
              code: 'not_found', message: 'x', statusCode: 404));
      expect(tester.getSize(find.byType(SecondaryAdCarousel)).height, 0);
      expect(find.text('المحلات الحصرية في مدينتك'), findsOneWidget);
      expect(find.text('x'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    ads('asks once for the ads of the customer governorate', (tester) async {
      await pumpShell(tester, [_ad('a')]);
      expect(repo.requested, [store.currentCustomer!.governorateId]);
    });

    ads('a map ad opens the stores map', (tester) async {
      await pumpShell(
          tester, [_ad('a', destination: HomeAdDestination.storesMap)]);
      await tester.tap(find.byType(YcNetworkImage).first);
      await _frames(tester);
      expect(find.byType(StoresMapPage), findsOneWidget);
    });

    for (final destination in [
      HomeAdDestination.store,
      HomeAdDestination.offer,
    ]) {
      ads('a ${destination.name} ad opens that store, even in another city',
          (tester) async {
        await pumpShell(tester, [
          _ad('a', destination: destination, store: _mapStore, offerId: 'o'),
        ]);
        await tester.tap(find.byType(YcNetworkImage).first);
        await _frames(tester);
        expect(find.byType(StoreDetailsPage), findsOneWidget);
        expect(find.text('محل بعيد'), findsOneWidget);
      });
    }
  });
}
