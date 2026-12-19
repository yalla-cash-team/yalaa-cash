import 'package:flutter/material.dart' hide Banner;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';
import 'package:yalla_cash_customer/src/customer_app.dart';
import 'package:yalla_cash_customer/src/ui/notifications_inbox.dart';
import 'package:yalla_cash_customer/src/ui/shell.dart';

/// Android's back button and back gesture, through the whole app.

const _exitQuestion = 'هل تريد الخروج من التطبيق؟';

void _ignoreImageFailures(WidgetTester tester) {
  Object? e = tester.takeException();
  while (e != null) {
    expect(e, isA<NetworkImageLoadException>());
    e = tester.takeException();
  }
}

/// A page may keep a loader running, so frames are pumped for a second.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  _ignoreImageFailures(tester);
}

/// Calls the app sends to Android: leaving, and who handles back.
List<MethodCall> _systemCalls(WidgetTester tester) {
  final calls = <MethodCall>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    calls.add(call);
    return null;
  });
  addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
  return calls;
}

bool _left(List<MethodCall> calls) =>
    calls.any((call) => call.method == 'SystemNavigator.pop');

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await _settle(tester);
}

Future<void> _demoSignIn(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(const Key('demo-customer-login')));
  await tester.tap(find.byKey(const Key('demo-customer-login')));
  await _settle(tester);
  await tester.tap(find.byKey(const Key('city-city-idlib')));
  await _settle(tester);
}

Future<void> _start(WidgetTester tester, {bool signIn = true}) async {
  tester.view.physicalSize = const Size(824, 2000);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final store = YallaCashStore.demo();
  addTearDown(store.dispose);
  await tester.pumpWidget(YallaCashCustomerApp(store: store));
  await tester.pumpAndSettle();
  if (!signIn) return;
  await _demoSignIn(tester);
  expect(find.byType(CustomerNavBar), findsOneWidget);
}

Future<void> _tab(WidgetTester tester, String label) async {
  await tester.tap(find.descendant(
      of: find.byType(CustomerNavBar), matching: find.text(label)));
  await _settle(tester);
}

int _selectedTab(WidgetTester tester) =>
    tester.widget<CustomerNavBar>(find.byType(CustomerNavBar)).selectedIndex;

NavigatorState _navigator(WidgetTester tester) =>
    tester.state<NavigatorState>(find.byType(Navigator).first);

Future<void> _gesture(WidgetTester tester, String method,
    [Map<String, dynamic>? arguments]) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/backgesture',
    const StandardMethodCodec().encodeMethodCall(MethodCall(method, arguments)),
    (_) {},
  );
  await tester.pump();
}

Map<String, dynamic> _at(double x, double progress) => {
      'touchOffset': <double>[x, 300],
      'progress': progress,
      'swipeEdge': 0,
    };

void main() {
  testWidgets('back walks the visited tabs, each once, down to Home',
      (tester) async {
    final calls = _systemCalls(tester);
    await _start(tester);

    await _tab(tester, 'المحفظة');
    await _tab(tester, 'المتجر');
    await _tab(tester, 'المحفظة');
    expect(_selectedTab(tester), 2);

    await _back(tester);
    expect(_selectedTab(tester), 3);
    await _back(tester);
    expect(_selectedTab(tester), 0);
    expect(find.text(_exitQuestion), findsNothing);
    expect(_left(calls), isFalse);

    // Home chosen by hand is the root again: nothing is left behind it.
    await _tab(tester, 'كودي');
    await _tab(tester, 'الرئيسية');
    await _back(tester);
    expect(_selectedTab(tester), 0);
    expect(find.text(_exitQuestion), findsOneWidget);
  });

  testWidgets('only Home leaves the app, and only after "خروج"',
      (tester) async {
    final calls = _systemCalls(tester);
    await _start(tester);

    await _back(tester);
    expect(find.text(_exitQuestion), findsOneWidget);
    await tester.tap(find.text('إلغاء'));
    await _settle(tester);
    expect(find.text(_exitQuestion), findsNothing);

    // A second back closes the question; it does not leave or ask twice.
    await _back(tester);
    await _back(tester);
    expect(find.text(_exitQuestion), findsNothing);
    expect(_left(calls), isFalse);

    await _back(tester);
    await tester.tap(find.text('خروج'));
    await _settle(tester);
    expect(_left(calls), isTrue);
  });

  testWidgets('back closes the drawer first and stays on the tab',
      (tester) async {
    await _start(tester);
    await _tab(tester, 'المحفظة');
    final scaffold = tester.state<ScaffoldState>(find
        .ancestor(
            of: find.byType(CustomerNavBar), matching: find.byType(Scaffold))
        .first);
    scaffold.openDrawer();
    await _settle(tester);
    expect(scaffold.isDrawerOpen, isTrue);

    await _back(tester);
    expect(scaffold.isDrawerOpen, isFalse);
    expect(_selectedTab(tester), 2);
    await _back(tester);
    expect(_selectedTab(tester), 0);
  });

  testWidgets(
      'a pushed page and its sheet close one by one; Home keeps its '
      'scroll position', (tester) async {
    await _start(tester);
    // A short screen, so that Home has something to scroll.
    tester.view.physicalSize = const Size(824, 1200);
    await _settle(tester);
    final list = find.byKey(const PageStorageKey('customer-home'));
    ScrollPosition position() => tester
        .state<ScrollableState>(
            find.descendant(of: list, matching: find.byType(Scrollable)).first)
        .position;
    position().jumpTo(position().maxScrollExtent);
    await _settle(tester);
    final offset = position().pixels;
    expect(offset, greaterThan(0));

    await tester.tap(find.byTooltip('الإشعارات'));
    await _settle(tester);
    final page = find.byType(CustomerNotificationsPage);
    expect(page, findsOneWidget);
    showModalBottomSheet<void>(
        context: tester.element(page),
        builder: (_) => const SizedBox(height: 200, child: Text('sheet')));
    await _settle(tester);
    expect(find.text('sheet'), findsOneWidget);

    await _back(tester);
    expect(find.text('sheet'), findsNothing);
    expect(page, findsOneWidget);
    await _back(tester);
    expect(page, findsNothing);
    expect(find.text(_exitQuestion), findsNothing);
    expect(position().pixels, offset);
  });

  testWidgets('the predictive back gesture pops a page or leaves it open',
      (tester) async {
    await _start(tester);
    await tester.tap(find.byTooltip('الإشعارات'));
    await _settle(tester);
    final page = find.byType(CustomerNotificationsPage);

    await _gesture(tester, 'startBackGesture', _at(5, 0));
    await _gesture(tester, 'updateBackGestureProgress', _at(100, .4));
    expect(_navigator(tester).userGestureInProgress, isTrue);
    await _gesture(tester, 'cancelBackGesture');
    await _settle(tester);
    expect(page, findsOneWidget);

    await _gesture(tester, 'startBackGesture', _at(5, 0));
    await _gesture(tester, 'updateBackGestureProgress', _at(100, .4));
    await _gesture(tester, 'commitBackGesture');
    await _settle(tester);
    expect(page, findsNothing);
    expect(_selectedTab(tester), 0);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('Android is told that the app handles back, again on resume',
      (tester) async {
    final calls = _systemCalls(tester);
    Object? last() => calls
        .where((c) => c.method == 'SystemNavigator.setFrameworkHandlesBack')
        .lastOrNull
        ?.arguments;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _start(tester);
    expect(last(), isTrue);

    calls.clear();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _settle(tester);
    expect(last(), isTrue);
  });

  testWidgets('sign-in steps go back one step; never reached after sign-in',
      (tester) async {
    final calls = _systemCalls(tester);
    await _start(tester, signIn: false);
    await tester.tap(find.byKey(const Key('auth-phone')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '0933123456');
    await tester.tap(find.text('إرسال رمز التحقق'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('otp-boxes')), findsOneWidget);

    await _back(tester);
    expect(find.text('إرسال رمز التحقق'), findsOneWidget);
    await _back(tester);
    expect(find.byKey(const Key('auth-google')), findsOneWidget);
    expect(_left(calls), isFalse);

    await _demoSignIn(tester);
    await _back(tester);
    expect(find.byKey(const Key('auth-google')), findsNothing);
    expect(find.text(_exitQuestion), findsOneWidget);
  });
}
