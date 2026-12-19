import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yalla_cash_admin/src/admin_app.dart';
import 'package:yalla_cash_admin/src/ui/admin_ui.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';

void main() {
  late AdminAppCubit cubit;
  var authenticated = 0;

  setUp(() {
    cubit = AdminAppCubit(InMemoryYallaCashRepository(YallaCashStore.demo()));
    authenticated = 0;
  });
  tearDown(() => cubit.close());

  Future<void> pump(WidgetTester tester, Size size,
      {Brightness brightness = Brightness.light}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: adminTheme(brightness),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: AdminLoginScreen(
        cubit: cubit,
        state: cubit.state,
        onAuthenticated: () => authenticated++,
      ),
    ));
    await tester.pumpAndSettle();
  }

  for (final size in const [
    Size(1440, 900),
    Size(1024, 700),
    Size(390, 844),
    Size(360, 640),
  ]) {
    testWidgets('shows the exact texts without overflow at $size',
        (tester) async {
      await pump(tester, size);
      expect(tester.takeException(), isNull);
      String shown(String key) => tester
          .widget<Text>(find.byKey(Key(key)))
          .data!
          .replaceAll('\u200D', '');
      expect(shown('login-basmala'), 'بسم الله الرحمن الرحيم');
      expect(
          shown('login-verse'), 'وما توفيقي إلا بالله عليه توكلت وإليه أنيب');
      expect(find.text('لوحة إدارة تطبيق يلا كاش'), findsOneWidget);
      expect(find.text('تطوير شركة Idea Teck', findRichText: true),
          findsOneWidget);
      expect(find.text('لمالكها المبرمج محي الدين عبدان'), findsOneWidget);
      expect(find.byType(YallaCashLogo), findsOneWidget);
      expect(
          find.text('كافة الحقوق محفوظة لشركة Idea Teck 2026'), findsOneWidget);
      // Logo: upper right, outside the form. Form: centred. Footer: below it.
      final logo = tester.getRect(find.byKey(const Key('login-logo')));
      final form = tester.getRect(find.byKey(const Key('login-form')));
      final footer = tester.getRect(find.byKey(const Key('login-footer')));
      expect(logo.right, greaterThan(size.width - 48));
      expect(logo.top, lessThan(40));
      expect(logo.overlaps(form), isFalse);
      expect((form.center.dx - size.width / 2).abs(), lessThan(1));
      expect(footer.top, greaterThan(form.bottom));
      expect(footer.bottom, greaterThan(size.height - 60));
      expect(find.textContaining('برنامج الولاء'), findsNothing);
      expect(find.byKey(const Key('admin-email')), findsOneWidget);
      expect(find.byKey(const Key('admin-password')), findsOneWidget);
      expect(find.byKey(const Key('admin-login')), findsOneWidget);
    });
  }

  testWidgets('dark mode renders without overflow', (tester) async {
    await pump(tester, const Size(1440, 900), brightness: Brightness.dark);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('login-basmala')), findsOneWidget);
  });

  test('the fixed texts carry no Arabic diacritics', () {
    const texts = [
      'بسم الله الرحمن الرحيم',
      'وما توفيقي إلا بالله عليه توكلت وإليه أنيب',
      'لوحة إدارة تطبيق يلا كاش',
      'لمالكها المبرمج محي الدين عبدان',
    ];
    final harakat = RegExp('[ً-ْٰ]');
    for (final t in texts) {
      expect(harakat.hasMatch(t), isFalse, reason: t);
    }
  });

  testWidgets('smallest phone: everything fits, also with the error open',
      (tester) async {
    await pump(tester, const Size(320, 568));
    expect(tester.takeException(), isNull);
    final button = tester.getRect(find.byKey(const Key('admin-login')));
    expect(button.bottom, lessThan(568));
    await tester.enterText(find.byKey(const Key('admin-password')), 'wrong');
    await tester.tap(find.byKey(const Key('admin-login')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(AdminBanner), findsOneWidget);
  });

  testWidgets('the entrance never blocks signing in', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: adminTheme(Brightness.light),
      home: AdminLoginScreen(
        cubit: cubit,
        state: cubit.state,
        onAuthenticated: () => authenticated++,
      ),
    ));
    // First frame: the animation has not moved yet.
    await tester.enterText(
        find.byKey(const Key('admin-email')), 'admin@yallacash.app');
    await tester.enterText(find.byKey(const Key('admin-password')), 'admin123');
    await tester.tap(find.byKey(const Key('admin-login')));
    for (var i = 0; i < 100 && authenticated == 0; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(authenticated, 1);
    // The app replaces the page here; the button keeps its spinner until then.
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reduced motion shows the final state with no animation',
      (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(MaterialApp(
      theme: adminTheme(Brightness.light),
      home: AdminLoginScreen(
        cubit: cubit,
        state: cubit.state,
        onAuthenticated: () {},
      ),
    ));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
    for (final o in tester.widgetList<Opacity>(find.descendant(
        of: find.byType(AdminLoginScreen), matching: find.byType(Opacity)))) {
      expect(o.opacity, 1);
    }
  });

  testWidgets('password visibility toggles', (tester) async {
    await pump(tester, const Size(1440, 900));
    TextField password() =>
        tester.widget<TextField>(find.byKey(const Key('admin-password')));
    expect(password().obscureText, isTrue);
    await tester.tap(find.byKey(const Key('admin-password-visibility')));
    await tester.pump();
    expect(password().obscureText, isFalse);
    await tester.tap(find.byKey(const Key('admin-password-visibility')));
    await tester.pump();
    expect(password().obscureText, isTrue);
  });

  testWidgets('a wrong password is refused and shown; nothing signs in',
      (tester) async {
    await pump(tester, const Size(1440, 900));
    await tester.enterText(
        find.byKey(const Key('admin-email')), 'admin@yallacash.app');
    await tester.enterText(
        find.byKey(const Key('admin-password')), 'wrong-password');
    await tester.tap(find.byKey(const Key('admin-login')));
    await tester.pumpAndSettle();
    expect(authenticated, 0);
    expect(cubit.state.isAuthenticated, isFalse);
    expect(find.byType(AdminBanner), findsOneWidget);
  });

  testWidgets('correct credentials sign in through the same cubit',
      (tester) async {
    await pump(tester, const Size(1440, 900));
    await tester.enterText(
        find.byKey(const Key('admin-email')), 'admin@yallacash.app');
    await tester.enterText(find.byKey(const Key('admin-password')), 'admin123');
    await tester.tap(find.byKey(const Key('admin-login')));
    for (var i = 0; i < 100 && authenticated == 0; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(cubit.state.isAuthenticated, isTrue);
    expect(authenticated, 1);
  });
}
