import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';
import 'package:yalla_cash_customer/src/customer_app.dart';
import 'package:yalla_cash_customer/src/ui/customer_theme.dart';
import 'package:yalla_cash_customer/src/ui/shell.dart';

/// The floating assistant button inside the real customer shell.

const _whatsApp = 'https://wa.me/963998111295';
final _button = find.byKey(const ValueKey('assistant-button'));
final _hint = find.byKey(const ValueKey('assistant-hint'));

/// Frames for about [ms]; the shell has animations that never settle.
Future<void> _frames(WidgetTester tester, [int ms = 1000]) async {
  for (var i = 0; i < ms / 100; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late YallaCashStore store;
  late InMemoryYallaCashRepository repo;
  late InMemoryAssistantHintStore hints;

  setUp(() {
    store = YallaCashStore.demo()..loginDemoCustomer();
    repo = InMemoryYallaCashRepository(store);
    hints = InMemoryAssistantHintStore();
  });

  Future<void> pumpShell(WidgetTester tester,
      {double width = 390,
      double height = 700,
      double scale = 1,
      Brightness brightness = Brightness.light}) async {
    tester.view.physicalSize = Size(width * 2, height * 2);
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(() {
      tester.view.reset();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    final cubit = CustomerAppCubit(repo);
    addTearDown(cubit.close);
    final stores = [
      for (var i = 0; i < 12; i++)
        PartnerStore(
          id: 's-$i',
          name: 'متجر $i',
          category: 'مطاعم',
          commissionRate: 0.1,
          description: '',
          location: 'دمشق',
          iconSeed: i,
          governorateId: 'g',
        ),
    ];
    await tester.pumpWidget(MaterialApp(
      theme: buildCustomerTheme(brightness),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: CustomerShell(
        cubit: cubit,
        state: cubit.state
            .copyWith(customer: store.currentCustomer, stores: stores),
        repository: repo,
        darkMode: false,
        onDarkModeChanged: (_) {},
        assistantHintStore: hints,
      ),
    ));
    await _frames(tester);
  }

  double opacity(WidgetTester tester) => tester
      .widget<AnimatedOpacity>(find
          .ancestor(of: _button, matching: find.byType(AnimatedOpacity))
          .first)
      .opacity;

  testWidgets('52dp circle on the left, above the navigation bar',
      (tester) async {
    await pumpShell(tester);
    final rect = tester.getRect(_button);
    expect(rect.width, closeTo(52, .01));
    expect(rect.height, closeTo(52, .01));
    expect(rect.left, lessThan(24));
    expect(
        rect.bottom, lessThan(tester.getRect(find.byType(CustomerNavBar)).top));
    expect(
        find.descendant(
            of: _button, matching: find.byIcon(Icons.smart_toy_rounded)),
        findsOneWidget);
    expect(find.bySemanticsLabel('مساعد يلا كاش'), findsOneWidget);
  });

  testWidgets('Home tab only', (tester) async {
    await pumpShell(tester);
    for (final tab in ['المحفظة', 'المتجر']) {
      await tester.tap(find.descendant(
          of: find.byType(CustomerNavBar), matching: find.text(tab)));
      await _frames(tester);
      expect(_button, findsNothing);
    }
    await tester.tap(find.descendant(
        of: find.byType(CustomerNavBar), matching: find.text('الرئيسية')));
    await _frames(tester);
    expect(_button, findsOneWidget);
  });

  testWidgets('hides when scrolling down, returns when scrolling up',
      (tester) async {
    await pumpShell(tester);
    final list = find.byKey(const PageStorageKey('customer-home'));
    expect(opacity(tester), 1);
    await tester.drag(list, const Offset(0, -300));
    await _frames(tester);
    expect(opacity(tester), 0);
    // Hidden means not tappable either.
    expect(_button.hitTestable(), findsNothing);
    await tester.drag(list, const Offset(0, 120));
    await _frames(tester);
    expect(opacity(tester), 1);
    expect(_button.hitTestable(), findsOneWidget);
  });

  testWidgets('sideways scrolling never hides it', (tester) async {
    final controller = AssistantButtonController(hints);
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      home: NotificationListener<UserScrollNotification>(
        onNotification: controller.onScroll,
        child: PageView(children: const [Text('1'), Text('2')]),
      ),
    ));
    await tester.drag(find.byType(PageView), const Offset(-300, 0));
    await tester.pump();
    expect(controller.visible.value, isTrue);
    await tester.pumpAndSettle();
  });

  testWidgets('first-use label: once, gone for good after opening',
      (tester) async {
    await pumpShell(tester);
    expect(find.text('اسأل مساعد يلا كاش'), findsOneWidget);
    // The label sits beside the button, which stays leftmost.
    expect(tester.getRect(_button).right,
        lessThanOrEqualTo(tester.getRect(_hint).left));
    expect(hints.seen, isFalse);
    await tester.tap(_hint);
    await _frames(tester);
    expect(find.byType(CustomerAssistantPage), findsOneWidget);
    expect(hints.seen, isTrue);
    await tester.pumpWidget(const SizedBox());
    await pumpShell(tester);
    expect(_hint, findsNothing);
    expect(_button, findsOneWidget);
  });

  testWidgets('first-use label also ends with the first scroll',
      (tester) async {
    await pumpShell(tester);
    await tester.drag(find.byKey(const PageStorageKey('customer-home')),
        const Offset(0, -200));
    await _frames(tester);
    expect(_hint, findsNothing);
    expect(hints.seen, isTrue);
  });

  testWidgets(
      'drawer and button open the same conversation; WhatsApp gets only the '
      'existing Contact Us link', (tester) async {
    final launched = <String>[];
    void handle(String channel) {
      final c = MethodChannel(channel);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(c,
          (call) async {
        if (call.method == 'launch') {
          launched.add((call.arguments as Map)['url'] as String);
        }
        return true;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(c, null));
    }

    handle('plugins.flutter.io/url_launcher');

    hints.seen = true;
    await pumpShell(tester);
    await tester.tap(_button);
    await _frames(tester);
    await tester.enterText(
        find.byKey(const ValueKey('assistant-input')), 'سؤالي السري');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('assistant-send')));
    await _frames(tester);
    expect(find.text('سؤالي السري'), findsOneWidget);

    await tester.tap(find.text('تواصل مع الدعم عبر واتساب'));
    await _frames(tester);
    expect(launched, [_whatsApp]);

    await tester.pageBack();
    await _frames(tester);
    expect(find.byType(CustomerAssistantPage), findsNothing);

    tester.firstState<ScaffoldState>(find.byType(Scaffold)).openDrawer();
    await _frames(tester);
    await tester.tap(find.descendant(
        of: find.byType(CustomerDrawer), matching: find.text('مساعد يلا كاش')));
    await _frames(tester);
    expect(find.byType(CustomerAssistantPage), findsOneWidget);
    expect(find.text('سؤالي السري'), findsOneWidget);
  });

  testWidgets('another account never sees the previous conversation',
      (tester) async {
    hints.seen = true;
    final cubit = CustomerAppCubit(repo);
    addTearDown(cubit.close);
    Widget app(Customer customer) => MaterialApp(
          theme: buildCustomerTheme(Brightness.light),
          builder: (context, child) =>
              Directionality(textDirection: TextDirection.rtl, child: child!),
          home: CustomerShell(
            cubit: cubit,
            state: cubit.state.copyWith(customer: customer),
            repository: repo,
            darkMode: false,
            onDarkModeChanged: (_) {},
            assistantHintStore: hints,
          ),
        );
    final first = store.currentCustomer!;
    await tester.pumpWidget(app(first));
    await _frames(tester);
    await tester.tap(_button);
    await _frames(tester);
    await tester.enterText(
        find.byKey(const ValueKey('assistant-input')), 'سؤالي السري');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('assistant-send')));
    await _frames(tester);
    await tester.pageBack();
    await _frames(tester);

    await tester.pumpWidget(app(Customer(
      id: 'someone-else',
      name: 'ريم',
      governorate: first.governorate,
      pointsBalance: 0,
      createdAt: first.createdAt,
    )));
    await _frames(tester);
    await tester.tap(_button);
    await _frames(tester);
    expect(find.byType(CustomerAssistantPage), findsOneWidget);
    expect(find.text('سؤالي السري'), findsNothing);
  });

  testWidgets('no overflow: 320dp with large text, and dark mode',
      (tester) async {
    await pumpShell(tester, width: 320, scale: 1.6);
    expect(_hint, findsOneWidget);
    expect(tester.getRect(_hint).right, lessThanOrEqualTo(320));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await pumpShell(tester, width: 360, brightness: Brightness.dark);
    expect(tester.takeException(), isNull);
  });

  test('the WhatsApp destination exists exactly once in the app', () {
    final hits = [
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File && f.path.endsWith('.dart'))
          ...RegExp(r'wa\.me|api\.whatsapp|whatsapp://')
              .allMatches(f.readAsStringSync())
              .map((_) => f.path),
    ];
    expect(hits, hasLength(1));
    expect(hits.single, contains('customer_shell.dart'));
  });
}
