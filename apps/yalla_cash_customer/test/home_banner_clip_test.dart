import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart' hide Banner;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';
import 'package:yalla_cash_customer/src/customer_app.dart';
import 'package:yalla_cash_customer/src/ui/customer_theme.dart';

/// Regression tests for the home banner carousel's rounded corners.
///
/// The carousel is a center-focused pager: every banner is its own rounded
/// card (with a soft shadow), the active one on the page grid and its
/// neighbours beside it. A card must never show square corners, at rest or
/// while sliding, and nothing may clip the pager itself (that would cut the
/// neighbouring cards and the shadows).

Banner _banner(String id, String url) => Banner(
      id: id,
      title: 'ad $id',
      imageUrl: url,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

void _viewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(412, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _pumpHome(
  WidgetTester tester,
  List<Banner> banners, {
  Brightness brightness = Brightness.light,
}) async {
  _viewport(tester);
  final store = YallaCashStore.demo()..loginDemoCustomer();
  addTearDown(store.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildCustomerTheme(Brightness.light),
      darkTheme: buildCustomerTheme(Brightness.dark),
      themeMode:
          brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: Scaffold(
        body: CustomerHomePage(
          cubit: CustomerAppCubit(InMemoryYallaCashRepository(store)),
          state: CustomerAppState(
            customer: store.currentCustomer,
            points: const PointsSummary(
              pointsBalance: 10,
              heldPoints: 0,
              availablePoints: 10,
            ),
            banners: banners,
          ),
          customer: store.currentCustomer!,
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 50));
}

final _pageView = find.byType(PageView);

/// The carousel's 2.4:1 slot: exactly where the active banner sits.
final _slotFinder =
    find.ancestor(of: _pageView, matching: find.byType(AspectRatio));

/// The loop starts this many laps in (see `_bannerLoopLaps`).
int _base(int count) => count * 500;

PageController _controller(WidgetTester tester) =>
    tester.widget<PageView>(_pageView).controller!;

double _page(WidgetTester tester) => _controller(tester).page!;

/// Image of the nearest repaint boundary ABOVE the carousel box, i.e. the
/// carousel exactly as it is painted. The slot is its top-left; pixels outside
/// every card stay transparent (the shadows are faint, semi-transparent).
Future<({ui.Image image, ByteData bytes})> _captureCarousel(
  WidgetTester tester,
) async {
  RenderObject? node = tester.renderObject(_slotFinder.first);
  while (node != null && node is! RenderRepaintBoundary) {
    node = node.parent;
  }
  final boundary = node! as RenderRepaintBoundary;
  final image = (await tester.runAsync(() => boundary.toImage()))!;
  final bytes = (await tester.runAsync(() => image.toByteData()))!;
  return (image: image, bytes: bytes);
}

int _alpha(({ui.Image image, ByteData bytes}) c, int x, int y) =>
    c.bytes.getUint8((y * c.image.width + x) * 4 + 3);

/// Pixels just inside each corner of the active banner's slot that lie
/// OUTSIDE a 22px rounded rectangle: an unclipped (square) opaque banner would
/// paint them solid, a rounded one leaves them clear apart from the faint
/// shadow.
void _expectRoundedCorners(
  WidgetTester tester,
  ({ui.Image image, ByteData bytes}) c,
  String when,
) {
  final w = tester.getSize(_slotFinder.first).width.round();
  final h = tester.getSize(_slotFinder.first).height.round();
  for (final (x, y) in [
    (3, 1),
    (w - 4, 1),
    (3, h - 2),
    (w - 4, h - 2),
  ]) {
    expect(_alpha(c, x, y), lessThan(100),
        reason: '$when: corner ($x,$y) must be clipped');
  }
  expect(_alpha(c, w ~/ 2, h ~/ 2), 255, reason: '$when: centre is painted');
}

/// Every banner card has its own rounded antialiased clip, and the pager
/// itself is not clipped by anything.
void _expectCardsRounded(WidgetTester tester, String when) {
  final clips = find.descendant(of: _pageView, matching: find.byType(ClipRRect));
  expect(clips, findsAtLeastNWidgets(2), reason: '$when: cards are built');
  for (var i = 0; i < clips.evaluate().length; i++) {
    final clip = tester.widget<ClipRRect>(clips.at(i));
    expect(clip.borderRadius, BorderRadius.circular(22), reason: when);
    expect(clip.clipBehavior, Clip.antiAlias, reason: when);
  }
  expect(find.ancestor(of: _pageView, matching: find.byType(ClipRRect)),
      findsNothing,
      reason: '$when: nothing clips the pager and its neighbours');
}

void main() {
  for (final b in Brightness.values) {
    for (final (label, url) in [
      ('no image', ''),
      ('failed image', 'https://invalid.example/ad.png'),
    ]) {
      testWidgets('$b / $label: cards stay rounded at rest and mid-slide',
          (tester) async {
        await _pumpHome(
          tester,
          [_banner('a', url), _banner('b', url), _banner('c', url)],
          brightness: b,
        );
        // Failed network images throw in tests; nothing else may.
        Object? e = tester.takeException();
        while (e != null) {
          expect(e, isA<NetworkImageLoadException>());
          e = tester.takeException();
        }

        _expectRoundedCorners(tester, await _captureCarousel(tester), 'at rest');
        _expectCardsRounded(tester, 'at rest');

        // Rotation fires at 3s. The next ad is precached and then slides in.
        await tester.pump(const Duration(seconds: 3));
        await tester.pump(const Duration(milliseconds: 150));
        if (url.isEmpty) {
          // Nothing to load: the slide starts at once and is genuinely under
          // way. Every card stays rounded on every frame.
          expect(_page(tester), greaterThan(_base(3)));
          expect(_page(tester), lessThan(_base(3) + 1));
          for (var i = 0; i < 6; i++) {
            _expectCardsRounded(tester, 'mid-slide frame $i');
            await tester.pump(const Duration(milliseconds: 40));
          }
        } else {
          // A banner whose image fails to load is skipped: the current ad
          // stays (see premium_banner_carousel_test for the full cases).
          expect(_page(tester), _base(3).toDouble());
          _expectRoundedCorners(
              tester, await _captureCarousel(tester), 'skipped');
        }

        await tester.pumpAndSettle(const Duration(milliseconds: 50));
        _expectRoundedCorners(tester, await _captureCarousel(tester), 'settled');
        _expectCardsRounded(tester, 'settled');
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  testWidgets('each banner card has its own rounded clip; none wraps the pager',
      (tester) async {
    await _pumpHome(tester, [_banner('a', ''), _banner('b', '')]);
    _expectCardsRounded(tester, 'two banners');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('rotation timing: still at rest at 2.9s, moves at 3s (was 5s)',
      (tester) async {
    await _pumpHome(tester, [_banner('a', ''), _banner('b', '')]);
    await tester.pump(const Duration(milliseconds: 2900));
    expect(_page(tester), _base(2));
    await tester.pump(const Duration(milliseconds: 150)); // timer at 3s + frame
    await tester.pump(const Duration(milliseconds: 100));
    expect(_page(tester), greaterThan(_base(2)));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(_page(tester), _base(2) + 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('manual swipe still changes the page', (tester) async {
    await _pumpHome(tester, [_banner('a', ''), _banner('b', '')]);
    // RTL: the next ad is reached by swiping to the right.
    await tester.drag(_pageView, const Offset(300, 0));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(_page(tester), greaterThan(_base(2)));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reduced motion: ad changes instantly, no sliding frames',
      (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await _pumpHome(tester, [_banner('a', ''), _banner('b', '')]);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 16));
    // Exactly one full page, never an in-between offset.
    expect(_page(tester), _base(2) + 1);
    _expectRoundedCorners(tester, await _captureCarousel(tester), 'after jump');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('320dp: rounded at rest and mid-slide', (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = YallaCashStore.demo()..loginDemoCustomer();
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildCustomerTheme(Brightness.light),
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: Scaffold(
          body: CustomerHomePage(
            cubit: CustomerAppCubit(InMemoryYallaCashRepository(store)),
            state: CustomerAppState(
              customer: store.currentCustomer,
              points: const PointsSummary(
                  pointsBalance: 1, heldPoints: 0, availablePoints: 1),
              banners: [_banner('a', ''), _banner('b', '')],
            ),
            customer: store.currentCustomer!,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    _expectRoundedCorners(tester, await _captureCarousel(tester), '320dp rest');
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 150));
    expect(_page(tester), greaterThan(_base(2)));
    _expectCardsRounded(tester, '320dp mid-slide');
    await tester.pumpWidget(const SizedBox());
  });
}
