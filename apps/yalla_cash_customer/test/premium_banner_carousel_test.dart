import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart' hide Banner;
import 'package:flutter/painting.dart' as painting;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';
import 'package:yalla_cash_customer/src/customer_app.dart';
import 'package:yalla_cash_customer/src/ui/customer_theme.dart';
import 'package:yalla_cash_customer/src/ui/premium.dart';
import 'package:yalla_cash_customer/src/ui/tokens.dart';

import 'support/fake_image_http.dart';

/// Tests for the Home banner carousel: a center-focused pager (the active
/// banner on the page grid, a sliver of its neighbours in the gutter) that
/// slides to the next banner every 3 seconds. Rotation must never show a blank
/// or half-loaded frame: the next banner is precached while the current one
/// stays, slow downloads are waited for and failed ones are skipped.

const _a = 'https://cdn.example/banners/a.png';
const _b = 'https://cdn.example/banners/b.png';
const _c = 'https://cdn.example/banners/c.png';

/// The carousel loops: it starts this many laps in (see `_bannerLoopLaps`).
int _base(int count) => count * 500;

/// Serves banner images, counting requests, and can hold a URL's response
/// until [release]d (a slow connection). A URL without bytes answers 404.
class _Server extends FakeImageHttpClient {
  _Server(super.images);

  final requests = <String, int>{};
  final _gates = <String, Completer<void>>{};

  void hold(String url) => _gates[url] = Completer<void>();
  void release(String url) => _gates[url]?.complete();

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    final key = url.toString();
    requests[key] = (requests[key] ?? 0) + 1;
    await _gates[key]?.future;
    return super.getUrl(url);
  }
}

Banner _banner(String id, String url, {String? target}) => Banner(
      id: id,
      title: 'ad $id',
      imageUrl: url,
      targetUrl: target,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

Future<Uint8List> _png(
  WidgetTester tester,
  Color color, {
  int w = 1200,
  int h = 500,
}) async =>
    (await tester.runAsync(() => drawPng(w, h, (c, s) {
          c.drawRect(Offset.zero & s, Paint()..color = color);
        })))!;

/// Real time for image I/O and decoding, interleaved with frames.
Future<void> _load(WidgetTester tester, {int rounds = 8}) async {
  for (var i = 0; i < rounds; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Failed images are reported by the pages that show them; nothing else may be.
void _expectOnlyImageFailures(WidgetTester tester) {
  Object? e = tester.takeException();
  while (e != null) {
    expect(e, isA<NetworkImageLoadException>());
    e = tester.takeException();
  }
}

final _pageView = find.byType(PageView);

PageController _controller(WidgetTester tester) =>
    tester.widget<PageView>(_pageView).controller!;

ScrollPosition _position(WidgetTester tester) => tester
    .state<ScrollableState>(
        find.descendant(of: _pageView, matching: find.byType(Scrollable)))
    .position;

/// The page the pager is on, in the looping virtual range.
double _page(WidgetTester tester) => _controller(tester).page!;

/// Which banner is showing, at rest.
int _shownPage(WidgetTester tester, int count) =>
    _page(tester).round() % count;

/// The carousel slot: exactly where the active banner sits (the page grid).
Rect _slot(WidgetTester tester) => tester.getRect(find
    .byWidgetPredicate((w) => w is AspectRatio && w.aspectRatio == 1200 / 500));

/// Every banner card currently built (the active one and the peeking ones).
List<Rect> _cards(WidgetTester tester) {
  final finder = find.descendant(of: _pageView, matching: find.byType(ClipRRect));
  return [
    for (var i = 0; i < finder.evaluate().length; i++)
      tester.getRect(finder.at(i)),
  ];
}

/// The shown pictures are really painted: every image that is visible in the
/// slot is decoded and not faded out by anything above it. A blank or
/// half-loaded banner fails here (nothing mounted, or an opacity below 1).
void _expectPagePainted(
  WidgetTester tester,
  String when, {
  bool failedMayShow = false,
}) {
  final slot = _slot(tester);
  final raw = find.descendant(of: _pageView, matching: find.byType(RawImage));
  var visible = 0;
  for (var i = 0; i < raw.evaluate().length; i++) {
    final finder = raw.at(i);
    if (!tester.getRect(finder).overlaps(slot)) continue;
    visible++;
    expect(tester.widget<RawImage>(finder).image, isNotNull,
        reason: '$when: a visible image is decoded');
    for (final o in find
        .ancestor(of: finder, matching: find.byType(Opacity))
        .evaluate()
        .map((e) => e.widget as Opacity)) {
      expect(o.opacity, 1, reason: '$when: the picture is not faded');
    }
  }
  if (visible == 0 && failedMayShow) {
    // Sliding past a banner whose image failed shows its quiet icon, whole.
    final icon = find.byIcon(Icons.image_not_supported_outlined);
    expect(
      [
        for (var i = 0; i < icon.evaluate().length; i++)
          slot.contains(tester.getCenter(icon.at(i))),
      ],
      contains(true),
      reason: '$when: a failed banner passes by with its icon',
    );
    return;
  }
  expect(visible, greaterThan(0), reason: '$when: a picture is in the slot');
}

int _dotsIndex(WidgetTester tester) =>
    tester.widget<YcPageDots>(find.byType(YcPageDots)).index;

Future<_Server> _pumpHome(
  WidgetTester tester,
  List<Banner> banners, {
  Map<String, Color> images = const {},
  Map<String, Uint8List> rawImages = const {},
  Set<String> held = const {},
  double width = 412,
  Brightness brightness = Brightness.light,
  _Server? server,
}) async {
  PaintingBinding.instance.imageCache
    ..clear()
    ..clearLiveImages();
  final bytes = <String, Uint8List>{
    for (final e in images.entries) e.key: await _png(tester, e.value),
    ...rawImages,
  };
  final http = server ?? _Server(bytes);
  for (final url in held) {
    http.hold(url);
  }
  painting.debugNetworkImageHttpClientProvider = () => http;
  tester.view.physicalSize = Size(width * 2, 1800);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final store = YallaCashStore.demo()..loginDemoCustomer();
  addTearDown(store.dispose);
  final cubit = CustomerAppCubit(InMemoryYallaCashRepository(store));
  addTearDown(cubit.close);
  await tester.pumpWidget(MaterialApp(
    theme: customerLightTheme,
    darkTheme: customerDarkTheme,
    themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
    builder: (context, child) =>
        Directionality(textDirection: TextDirection.rtl, child: child!),
    home: Scaffold(
      body: CustomerHomePage(
        cubit: cubit,
        state: CustomerAppState(
          customer: store.currentCustomer,
          points: const PointsSummary(
              pointsBalance: 1, heldPoints: 0, availablePoints: 1),
          banners: banners,
        ),
        customer: store.currentCustomer!,
      ),
    ),
  ));
  // The first banner loads and finishes its own fade-in (about 0.8s).
  await _load(tester);
  return http;
}

/// Runs the first 3s rotation tick (the carousel started about 0.8s ago, so
/// this lands at 3.1s).
Future<void> _tick(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 2300));
}

/// Steps frames until the pager is at rest exactly on page [to], checking the
/// no-blank-frame invariant on every frame. Returns the in-between pages.
Future<List<double>> _watchSlide(
  WidgetTester tester, {
  required int to,
  bool failedMayShow = false,
  int maxFrames = 90,
}) async {
  final seen = <double>[];
  for (var i = 0; i < maxFrames; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 16));
    _expectPagePainted(tester, 'frame $i', failedMayShow: failedMayShow);
    final page = _page(tester);
    if ((page - to).abs() < 1e-6) return seen;
    seen.add(page);
  }
  fail('the banner never slid to page $to');
}

/// A widget test that always restores the global image HTTP client before
/// the test body ends (the framework checks this before `tearDown` runs).
void _testBanner(String name, Future<void> Function(WidgetTester) body) =>
    testWidgets(name, (tester) async {
      try {
        await body(tester);
      } finally {
        painting.debugNetworkImageHttpClientProvider = null;
      }
    });

const _colors = {
  _a: Color(0xFF1B4965),
  _b: Color(0xFFBF4342),
  _c: Color(0xFF2A9D8F),
};

void main() {
  group('precache provider', () {
    test('is exactly the provider Image.network(cacheWidth) builds', () async {
      const config = ImageConfiguration(devicePixelRatio: 2);
      final precached =
          await YcNetworkImage.provider(_a, cacheWidth: 824).obtainKey(config);
      final shown =
          await Image.network(_a, cacheWidth: 824).image.obtainKey(config);
      // Same cache key: a precached image is the very one the page paints.
      expect(precached, shown);
    });
  });

  group('center-focused layout', () {
    for (final width in [320.0, 360.0, 412.0, 600.0]) {
      _testBanner('${width.toInt()}dp: the active banner sits on the page grid '
          'with a sliver of both neighbours', (tester) async {
        await _pumpHome(
          tester,
          [_banner('a', _a), _banner('b', _b), _banner('c', _c)],
          images: _colors,
          width: width,
        );
        final slot = _slot(tester);
        expect(slot.left, YcSpace.gutter);
        expect(slot.right, width - YcSpace.gutter);
        final cards = _cards(tester);
        final active = cards.singleWhere((r) => r.contains(slot.center));
        // The active banner is as wide as the cards around it: 88-94% of the
        // screen at every width.
        expect(active.left, closeTo(slot.left, .5));
        expect(active.right, closeTo(slot.right, .5));
        expect(active.width / width, inInclusiveRange(.88, .945));
        // Banner height follows the 2.4:1 artwork ratio.
        expect(active.width / active.height, closeTo(1200 / 500, .02));
        // A small sliver of the previous and next banners shows on each side.
        final previous = cards.singleWhere((r) => r.center.dx < slot.left);
        final next = cards.singleWhere((r) => r.center.dx > slot.right);
        final leftSliver = previous.right;
        final rightSliver = width - next.left;
        expect(leftSliver, inInclusiveRange(6, YcSpace.gutter - 2));
        expect(rightSliver, inInclusiveRange(6, YcSpace.gutter - 2));
        _expectPagePainted(tester, 'at rest');
        await tester.pumpWidget(const SizedBox());
      });
    }

    _testBanner('the page indicator sits below the banner, never over it',
        (tester) async {
      await _pumpHome(
        tester,
        [_banner('a', _a), _banner('b', _b), _banner('c', _c)],
        images: _colors,
      );
      final slot = _slot(tester);
      final dots = tester.getRect(find.byType(YcPageDots));
      expect(dots.top, greaterThanOrEqualTo(slot.bottom + 7.9));
      expect(dots.center.dx, closeTo(slot.center.dx, 1));
      for (final card in _cards(tester)) {
        expect(dots.overlaps(card), isFalse,
            reason: 'the dots do not cover any banner');
      }
      // A small blue pill for the active banner, subtle gray dots otherwise.
      final widget = tester.widget<YcPageDots>(find.byType(YcPageDots));
      final scheme = Theme.of(tester.element(find.byType(YcPageDots))).colorScheme;
      expect(widget.activeColor, scheme.primary);
      expect(widget.inactiveColor, scheme.onSurface.withValues(alpha: .2));
      expect(widget.index, 0);
      expect(widget.count, 3);
      await tester.pumpWidget(const SizedBox());
    });

    _testBanner('RTL: the pager runs right-to-left, forwards means leftwards',
        (tester) async {
      await _pumpHome(
        tester,
        [_banner('a', _a), _banner('b', _b)],
        images: _colors,
      );
      expect(_position(tester).axisDirection, AxisDirection.left);
      expect(_page(tester), _base(2).toDouble());
      await tester.pumpWidget(const SizedBox());
    });

    _testBanner('a 1200x500 banner fills its card; other ratios are shown '
        'whole, never cropped or stretched', (tester) async {
      await _pumpHome(
        tester,
        [_banner('a', _a), _banner('b', _b)],
        rawImages: {
          _a: await _png(tester, _colors[_a]!),
          _b: await _png(tester, _colors[_b]!, w: 800, h: 800),
        },
      );
      final slot = _slot(tester);
      final raw = find.descendant(of: _pageView, matching: find.byType(RawImage));

      // The active 1200x500 banner: the image fills the card exactly.
      var active = -1;
      for (var i = 0; i < raw.evaluate().length; i++) {
        if (tester.getRect(raw.at(i)).contains(slot.center)) active = i;
      }
      expect(active, isNonNegative);
      final art = tester.widget<RawImage>(raw.at(active));
      final card = tester.getRect(raw.at(active));
      expect(art.fit, BoxFit.contain, reason: 'whole picture, no cover/fill');
      var fitted = applyBoxFit(
        art.fit!,
        Size(art.image!.width.toDouble(), art.image!.height.toDouble()),
        card.size,
      ).destination;
      expect(fitted.width, closeTo(card.width, 1));
      expect(fitted.height, closeTo(card.height, 1));

      // A square banner: contain keeps it square, whole, centred.
      final squareIndex = [
        for (var i = 0; i < raw.evaluate().length; i++)
          if (tester.widget<RawImage>(raw.at(i)).image!.width ==
              tester.widget<RawImage>(raw.at(i)).image!.height)
            i
      ].first;
      final square = tester.widget<RawImage>(raw.at(squareIndex));
      final squareBox = tester.getRect(raw.at(squareIndex));
      fitted = applyBoxFit(
        square.fit!,
        Size(square.image!.width.toDouble(), square.image!.height.toDouble()),
        squareBox.size,
      ).destination;
      expect(square.fit, BoxFit.contain);
      expect(fitted.width / fitted.height, closeTo(1, .01),
          reason: 'a square stays square');
      expect(fitted.height, closeTo(squareBox.height, 1),
          reason: 'the full height is shown');
      expect(fitted.width, lessThan(squareBox.width),
          reason: 'the rest is background, not a crop');
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('single banner', () {
    _testBanner('is a static card on the page grid: no pager, dots or motion',
        (tester) async {
      final server = await _pumpHome(
        tester,
        [_banner('a', _a)],
        images: _colors,
      );
      expect(_pageView, findsNothing);
      expect(find.byType(YcPageDots), findsNothing);
      final slot = _slot(tester);
      expect(slot.left, YcSpace.gutter);
      expect(slot.right, 412 - YcSpace.gutter);
      expect(slot.width / slot.height, closeTo(1200 / 500, .02));
      final raw = find.descendant(
          of: find.byWidgetPredicate(
              (w) => w is AspectRatio && w.aspectRatio == 1200 / 500),
          matching: find.byType(RawImage));
      expect(raw, findsOneWidget);
      expect(tester.widget<RawImage>(raw).image, isNotNull);
      // Nothing rotates and a swipe goes nowhere.
      await tester.pump(const Duration(seconds: 12));
      await tester.drag(raw, const Offset(300, 0));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.getRect(raw), slot);
      expect(server.requests[_a], 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('slow connection', () {
    _testBanner(
        'the current banner stays until the next is fully decoded, then '
        'slides in with no blank frame', (tester) async {
      final server = await _pumpHome(
        tester,
        [_banner('a', _a), _banner('b', _b), _banner('c', _c)],
        images: _colors,
        held: {_b},
      );
      _expectPagePainted(tester, 'first banner');
      expect(server.requests[_a], 1);

      await _tick(tester);
      await tester.pump();
      // The next banner is being fetched (held) while the current stays. Its
      // own peeking page and the precache share one request.
      expect(server.requests[_b], 1, reason: 'next banner requested once');
      expect(_shownPage(tester, 3), 0);
      expect(_page(tester), _base(3).toDouble());
      _expectPagePainted(tester, 'while the next image is still loading');

      // Several more ticks pass on the slow connection: still waiting, never
      // a second request, the current banner never goes blank.
      await tester.pump(const Duration(seconds: 12));
      expect(server.requests[_b], 1,
          reason: 'a slow image is not re-requested');
      expect(_shownPage(tester, 3), 0);
      expect(_dotsIndex(tester), 0);
      _expectPagePainted(tester, 'after 12s on a slow connection');

      // The connection delivers the image: the banner slides, frame by frame.
      server.release(_b);
      final pages = await _watchSlide(tester, to: _base(3) + 1);
      expect(_dotsIndex(tester), 1);
      expect(pages.where((p) => p > _base(3) && p < _base(3) + 1),
          hasLength(greaterThan(5)),
          reason: 'a real slide, not a jump');
      for (var i = 1; i < pages.length; i++) {
        expect(pages[i], greaterThanOrEqualTo(pages[i - 1]),
            reason: 'the slide only moves forwards');
      }
      _expectPagePainted(tester, 'after the slide');
      await tester.pumpWidget(const SizedBox());
    });

    _testBanner('a banner that arrives late still gets a full interval before '
        'the next change', (tester) async {
      final server = await _pumpHome(
        tester,
        [_banner('a', _a), _banner('b', _b), _banner('c', _c)],
        images: _colors,
        held: {_b},
      );
      await _tick(tester); // 3.1s: the first change is waiting for b
      await tester.pump(const Duration(milliseconds: 2500)); // 5.6s
      expect(_page(tester), _base(3).toDouble());
      // b arrives just before the 6s tick and slides in at once.
      server.release(_b);
      await _watchSlide(tester, to: _base(3) + 1);
      // A timer that kept its old 6s beat would change again right away.
      await tester.pump(const Duration(milliseconds: 1500));
      expect(_page(tester), _base(3) + 1,
          reason: 'b stays for its own full interval');
      // The next change comes 3s after b appeared.
      await _watchSlide(tester, to: _base(3) + 2, maxFrames: 200);
      await tester.pumpWidget(const SizedBox());
    });

    _testBanner('the slide takes about half a second and lands exactly on '
        'the next banner', (tester) async {
      await _pumpHome(
        tester,
        [_banner('a', _a), _banner('b', _b)],
        images: _colors,
      );
      await _tick(tester);
      // Let the precache finish and the slide start.
      var started = false;
      for (var i = 0; i < 40 && !started; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 16));
        started = _page(tester) > _base(2);
      }
      expect(started, isTrue);
      var frames = 1;
      while (_page(tester) != _base(2) + 1 && frames < 120) {
        await tester.pump(const Duration(milliseconds: 16));
        frames++;
      }
      expect(frames * 16, inInclusiveRange(450, 650));
      expect(_page(tester), _base(2) + 1);
      expect(_shownPage(tester, 2), 1);
      await tester.pumpWidget(const SizedBox());
    });

    _testBanner('rotation uses a 3-second interval and keeps that cadence',
        (tester) async {
      await _pumpHome(
        tester,
        [_banner('a', _a), _banner('b', _b), _banner('c', _c)],
        images: _colors,
      );
      // 0.8s in. Nothing moves before the first 3s tick (2.8s)...
      await tester.pump(const Duration(milliseconds: 2000));
      expect(_page(tester), _base(3));
      // ...and the first slide starts right after it (the old 5s interval
      // would still be waiting at this point).
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 400)); // 3.2s
      await _load(tester, rounds: 6); // slide done by about 3.8s
      expect(_page(tester), _base(3) + 1);
      // The second tick comes 3s after the first (6s), not sooner.
      await tester.pump(const Duration(milliseconds: 2000)); // about 5.8s
      expect(_page(tester), _base(3) + 1);
      await _watchSlide(tester, to: _base(3) + 2);
      await tester.pumpWidget(const SizedBox());
    });

    _testBanner('the carousel loops forwards: after the last banner comes the '
        'first, sliding on, never rewinding', (tester) async {
      await _pumpHome(
        tester,
        [_banner('a', _a), _banner('b', _b), _banner('c', _c)],
        images: _colors,
      );
      await _tick(tester);
      await _watchSlide(tester, to: _base(3) + 1);
      await tester.pump(const Duration(seconds: 2));
      await _watchSlide(tester, to: _base(3) + 2);
      await tester.pump(const Duration(seconds: 2));
      await _watchSlide(tester, to: _base(3) + 3);
      expect(_shownPage(tester, 3), 0, reason: 'a -> b -> c -> a');
      expect(_dotsIndex(tester), 0);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('disposal and navigation', () {
    _testBanner('leaving the page while a slow image is still loading throws '
        'nothing and moves nothing', (tester) async {
      final server = await _pumpHome(
        tester,
        [_banner('a', _a), _banner('b', _b), _banner('c', _c)],
        images: _colors,
        held: {_b},
      );
      await _tick(tester);
      await tester.pump();
      expect(server.requests[_b], 1, reason: 'the next banner is loading');
      // The user leaves (the page is disposed) while the advance is waiting.
      await tester.pumpWidget(const SizedBox());
      // The connection delivers the image afterwards: nothing may react.
      server.release(_b);
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(seconds: 12));
      expect(tester.takeException(), isNull);
    });

    _testBanner('leaving the page in the middle of a slide is clean',
        (tester) async {
      await _pumpHome(
        tester,
        [_banner('a', _a), _banner('b', _b)],
        images: _colors,
      );
      await _tick(tester);
      var started = false;
      for (var i = 0; i < 40 && !started; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 16));
        started = _page(tester) > _base(2) + .05;
      }
      expect(started, isTrue, reason: 'a slide is under way');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 12));
      expect(tester.takeException(), isNull);
    });
  });

  group('failed downloads', () {
    _testBanner(
        'a banner that fails to load is skipped and not hammered; the '
        'rotation goes on without a blank frame', (tester) async {
      // b is not served (404).
      final server = await _pumpHome(
        tester,
        [_banner('a', _a), _banner('b', _b), _banner('c', _c)],
        images: {_a: _colors[_a]!, _c: _colors[_c]!},
      );
      await _tick(tester);
      // b fails, so the rotation skips straight to c.
      await _watchSlide(tester, to: _base(3) + 2, failedMayShow: true);
      expect(server.requests[_b], 1,
          reason: 'the peeking page and the precache share one request');
      expect(_dotsIndex(tester), 2);

      // Next tick: c -> a (b is not next). Then a -> c: b is skipped again,
      // without asking the network a second time.
      await tester.pump(const Duration(seconds: 2));
      await _watchSlide(tester, to: _base(3) + 3);
      expect(_shownPage(tester, 3), 0);
      await tester.pump(const Duration(seconds: 2));
      await _watchSlide(tester, to: _base(3) + 5, failedMayShow: true);
      expect(_shownPage(tester, 3), 2);
      expect(server.requests[_b], 1,
          reason: 'a recently failed banner is not requested every tick');
      _expectOnlyImageFailures(tester);
      await tester.pumpWidget(const SizedBox());
    });

    _testBanner('when no other banner can load, the current one stays',
        (tester) async {
      // Only a is served; b and c fail.
      final server = await _pumpHome(
        tester,
        [_banner('a', _a), _banner('b', _b), _banner('c', _c)],
        images: {_a: _colors[_a]!},
      );
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 3));
        await _load(tester, rounds: 3);
        expect(_page(tester), _base(3).toDouble());
        _expectPagePainted(tester, 'tick $i with nothing else to show');
      }
      expect(server.requests[_b], 1);
      expect(server.requests[_c], 1);
      _expectOnlyImageFailures(tester);
      await tester.pumpWidget(const SizedBox());
    });

    _testBanner('a failed banner is still reachable by swiping, with its icon',
        (tester) async {
      await _pumpHome(
        tester,
        [_banner('a', _a), _banner('b', _b)],
        images: {_a: _colors[_a]!},
      );
      final slot = _slot(tester);
      final icon = find.byIcon(Icons.image_not_supported_outlined);
      // Beside the active banner its icon is not in the slot.
      for (var i = 0; i < icon.evaluate().length; i++) {
        expect(slot.contains(tester.getCenter(icon.at(i))), isFalse);
      }
      // RTL: the next ad is reached by swiping to the right.
      await tester.drag(_pageView, const Offset(300, 0));
      await _load(tester, rounds: 6);
      expect(_shownPage(tester, 2), 1);
      var inSlot = 0;
      for (var i = 0; i < icon.evaluate().length; i++) {
        if (slot.contains(tester.getCenter(icon.at(i)))) inSlot++;
      }
      expect(inSlot, 1, reason: 'the failed banner shows its icon, whole');
      _expectOnlyImageFailures(tester);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('manual swiping, reduced motion, links', () {
    _testBanner('swiping works, also in the middle of an automatic slide',
        (tester) async {
      await _pumpHome(
        tester,
        [_banner('a', _a), _banner('b', _b), _banner('c', _c)],
        images: _colors,
      );
      await _tick(tester);
      var started = false;
      for (var i = 0; i < 40 && !started; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 16));
        started = _page(tester) > _base(3) + .05;
      }
      expect(started, isTrue);
      expect(_page(tester), lessThan(_base(3) + 1));
      // Grab and swipe while the automatic slide is still running.
      await tester.drag(_pageView, const Offset(300, 0));
      await tester.pumpAndSettle(const Duration(milliseconds: 50));
      final page = _page(tester);
      expect(page, closeTo(page.roundToDouble(), 1e-6), reason: 'at rest');
      expect(page, greaterThan(_base(3)));
      expect(_dotsIndex(tester), page.round() % 3);
      _expectPagePainted(tester, 'after the swipe');
      await tester.pumpWidget(const SizedBox());
    });

    _testBanner('rapid back-and-forth swipes stay smooth and land on a banner',
        (tester) async {
      await _pumpHome(
        tester,
        [_banner('a', _a), _banner('b', _b), _banner('c', _c)],
        images: _colors,
      );
      for (var i = 0; i < 8; i++) {
        await tester.fling(
          _pageView,
          Offset(i.isEven ? 350 : -350, 0),
          1500,
        );
        await tester.pump(const Duration(milliseconds: 40));
        _expectPagePainted(tester, 'fling $i');
      }
      await tester.pumpAndSettle(const Duration(milliseconds: 50));
      final page = _page(tester);
      expect(page, closeTo(page.roundToDouble(), 1e-6));
      expect(_dotsIndex(tester), page.round() % 3);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    _testBanner('a manual swipe pauses the rotation, which resumes a full '
        'interval after the swipe settles', (tester) async {
      await _pumpHome(
        tester,
        [_banner('a', _a), _banner('b', _b), _banner('c', _c)],
        images: _colors,
      );
      // 2.3s in: the automatic change is 0.7s away. The user swipes first.
      await tester.pump(const Duration(milliseconds: 1500));
      await tester.drag(_pageView, const Offset(300, 0));
      await tester.pumpAndSettle(const Duration(milliseconds: 50));
      final settled = _page(tester);
      expect(settled, greaterThan(_base(3)));
      // The 3s timer starts over when the swipe settles. The old one would
      // have fired by now, but nothing moves on its own for 2.4s...
      await tester.pump(const Duration(milliseconds: 2400));
      expect(_page(tester), settled, reason: 'still waiting after the swipe');
      // ...until a full 3s have passed since the swipe settled.
      await tester.pump(const Duration(milliseconds: 900));
      await _load(tester, rounds: 8);
      expect(_page(tester), greaterThan(settled), reason: 'rotation resumed');
      await tester.pumpWidget(const SizedBox());
    });

    _testBanner('reduced motion: the ad changes at once, without sliding',
        (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await _pumpHome(
        tester,
        [_banner('a', _a), _banner('b', _b)],
        images: _colors,
      );
      await _tick(tester);
      var switched = false;
      for (var i = 0; i < 40 && !switched; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 16));
        // Never a half-way state: exactly the old page or exactly the next.
        expect(_page(tester) == _base(2) || _page(tester) == _base(2) + 1,
            isTrue);
        switched = _page(tester) == _base(2) + 1;
      }
      expect(switched, isTrue);
      _expectPagePainted(tester, 'right after the instant change');
      await tester.pumpWidget(const SizedBox());
    });

    _testBanner('replacing the banner list goes back to the first banner',
        (tester) async {
      final images = {
        _a: await _png(tester, _colors[_a]!),
        _b: await _png(tester, _colors[_b]!),
        _c: await _png(tester, _colors[_c]!),
      };
      final server = await _pumpHome(
        tester,
        [_banner('a', _a), _banner('b', _b), _banner('c', _c)],
        rawImages: images,
      );
      await tester.drag(_pageView, const Offset(300, 0));
      await tester.pumpAndSettle(const Duration(milliseconds: 50));
      expect(_page(tester), greaterThan(_base(3)));
      // A different list (e.g. another governorate): same widget, new banners.
      await _pumpHome(
        tester,
        [_banner('x', _a), _banner('y', _b)],
        rawImages: images,
        server: server,
      );
      expect(_page(tester), _base(2).toDouble());
      expect(_dotsIndex(tester), 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    group('tapping a banner', () {
      final launched = <String>[];

      void mockLauncher(WidgetTester tester) {
        launched.clear();
        const channel = MethodChannel('plugins.flutter.io/url_launcher');
        tester.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'launch') {
            launched.add((call.arguments as Map)['url'] as String);
          }
          return true;
        });
        addTearDown(() => tester.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null));
      }

      Future<void> tapActive(WidgetTester tester) async {
        await tester.tapAt(_slot(tester).center);
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)));
        await tester.pump();
      }

      _testBanner('opens only the active banner\'s own external link',
          (tester) async {
        mockLauncher(tester);
        await _pumpHome(
          tester,
          [
            _banner('a', _a, target: 'https://example.com/promo-a'),
            _banner('b', _b, target: 'https://example.com/promo-b'),
          ],
          images: _colors,
        );
        await tapActive(tester);
        expect(launched, ['https://example.com/promo-a']);
        // After swiping to the next banner, a tap opens THAT banner's link.
        await tester.drag(_pageView, const Offset(300, 0));
        await tester.pumpAndSettle(const Duration(milliseconds: 50));
        await tapActive(tester);
        expect(launched.last, 'https://example.com/promo-b');
        await tester.pumpWidget(const SizedBox());
      });

      _testBanner('ignores internal routes, other schemes and missing links',
          (tester) async {
        mockLauncher(tester);
        await _pumpHome(
          tester,
          [
            _banner('a', _a, target: '/stores?category=food'),
            _banner('b', _b, target: 'tel:123'),
            _banner('c', _c),
          ],
          images: _colors,
        );
        await tapActive(tester);
        expect(launched, isEmpty);
        await tester.pumpWidget(const SizedBox());
      });

      _testBanner('a single banner is tappable too', (tester) async {
        mockLauncher(tester);
        await _pumpHome(
          tester,
          [_banner('a', _a, target: 'https://example.com/solo')],
          images: _colors,
        );
        await tapActive(tester);
        expect(launched, ['https://example.com/solo']);
        await tester.pumpWidget(const SizedBox());
      });
    });
  });
}
