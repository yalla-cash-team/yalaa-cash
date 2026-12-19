import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';
import 'package:yalla_cash_customer/src/customer_app.dart';
import 'package:yalla_cash_customer/src/features/auth/logo_reveal.dart';
import 'package:yalla_cash_customer/src/ui/customer_theme.dart';

/// The sign-in journey's layout and behaviour (the sign-up rules themselves
/// are covered by signup_governorate_test.dart).
void main() {
  late CustomerAppCubit cubit;
  GoogleIdentity? google;
  setUp(() => google = (idToken: 'firebase-token', displayName: 'محمد'));

  Future<void> pump(WidgetTester tester, Size size,
      {Brightness brightness = Brightness.light,
      double scale = 1,
      YallaCashRepository Function(YallaCashStore)? repository}) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(() {
      tester.view.reset();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });
    final store = YallaCashStore.demo();
    addTearDown(store.dispose);
    cubit = CustomerAppCubit(
        repository?.call(store) ?? InMemoryYallaCashRepository(store));
    addTearDown(cubit.close);
    await tester.pumpWidget(MaterialApp(
      theme: buildCustomerTheme(brightness),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: CustomerAuthScreen(
        cubit: cubit,
        state: cubit.state,
        pickGoogleAccount: () async => google,
      ),
    ));
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  for (final (size, scale, brightness) in const [
    (Size(390, 844), 1.0, Brightness.light),
    (Size(390, 844), 1.0, Brightness.dark),
    (Size(320, 568), 1.0, Brightness.light),
    (Size(320, 568), 2.0, Brightness.light),
    (Size(900, 1200), 1.0, Brightness.light),
  ]) {
    testWidgets('every step fits $size, text x$scale, $brightness',
        (tester) async {
      await pump(tester, size, brightness: brightness, scale: scale);
      await tester.pumpAndSettle();
      expect(find.text('اشتري وخليها ترجعلك'), findsOneWidget);
      expect(find.byKey(const Key('google-mark')), findsOneWidget);
      expect(tester.takeException(), isNull);
      // Brand at the top, actions centred in the rest; Google comes first.
      final hero = tester.getRect(find.byKey(const Key('auth-hero')));
      final actions = tester.getRect(find.byKey(const Key('auth-actions')));
      if (size.width < 520) {
        expect(hero.top, 0);
        // One seamless surface, edge to edge.
        expect(tester.getSize(find.byKey(const Key('auth-backdrop'))), size);
        expect(tester.getTopLeft(find.byKey(const Key('auth-slogan'))).dy,
            lessThan(200 * scale));
        if (actions.bottom <= size.height) {
          expect(
              actions.center.dy, closeTo((hero.bottom + size.height) / 2, 1));
        }
      } else {
        expect(actions.top, closeTo(hero.bottom + 32, 1));
      }
      expect(tester.getTopLeft(find.byKey(const Key('auth-google'))).dy,
          lessThan(tester.getTopLeft(find.byKey(const Key('auth-phone'))).dy));
      await tap(tester, find.byKey(const Key('auth-mode-register')));
      expect(find.text('التسجيل بحساب Google'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tap(tester, find.byKey(const Key('auth-phone')));
      await tester.enterText(find.byType(TextField), '09');
      await tap(tester, find.text('إرسال رمز التحقق'));
      expect(find.textContaining('أدخل رقم هاتف صحيحاً'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '0933123456');
      await tap(tester, find.text('إرسال رمز التحقق'));
      expect(find.byKey(const Key('otp-boxes')), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.enterText(find.byType(TextField), '000000');
      await tap(tester, find.text('تحقق ومتابعة'));
      expect(find.text('الاسم الكامل'), findsOneWidget);
      expect(find.text('رقم الواتساب'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
      'the code shows digit by digit, six at most, and never advances '
      'on its own', (tester) async {
    await pump(tester, const Size(390, 844));
    await tester.pumpAndSettle();
    await tap(tester, find.byKey(const Key('auth-phone')));
    await tester.enterText(find.byType(TextField), '0933123456');
    await tap(tester, find.text('إرسال رمز التحقق'));
    await tester.enterText(find.byType(TextField), '12a3456789');
    await tester.pumpAndSettle();
    for (final digit in ['1', '2', '3', '4', '5', '6']) {
      expect(find.text(digit), findsOneWidget, reason: digit);
    }
    expect(find.byKey(const Key('otp-boxes')), findsOneWidget);
  });

  testWidgets('back returns step by step', (tester) async {
    await pump(tester, const Size(390, 844));
    await tester.pumpAndSettle();
    await tap(tester, find.byKey(const Key('auth-phone')));
    await tester.enterText(find.byType(TextField), '0933123456');
    await tap(tester, find.text('إرسال رمز التحقق'));
    await tap(tester, find.byKey(const Key('auth-back')));
    expect(find.text('إرسال رمز التحقق'), findsOneWidget);
    expect(find.text('0933123456'), findsOneWidget);
    await tap(tester, find.byKey(const Key('auth-back')));
    expect(find.byKey(const Key('auth-slogan')), findsOneWidget);
  });

  testWidgets('buttons work on the very first frame of the entrance',
      (tester) async {
    await pump(tester, const Size(390, 844));
    await tester.tap(find.byKey(const Key('auth-phone')));
    await tester.pumpAndSettle();
    expect(find.text('إرسال رمز التحقق'), findsOneWidget);
  });

  testWidgets('the opening plays once, not again between login and sign-up',
      (tester) async {
    await pump(tester, const Size(390, 844));
    // The last control to arrive.
    double phone() => tester
        .widget<Opacity>(find
            .ancestor(
                of: find.byKey(const Key('auth-phone')),
                matching: find.byType(Opacity))
            .first)
        .opacity;
    expect(phone(), 0);
    await tester.pump(const Duration(milliseconds: 1500));
    expect(phone(), 0);
    await tester.pump(const Duration(milliseconds: 1500));
    expect(phone(), 1);
    await tester.pump(const Duration(milliseconds: 20));
    expect(tester.hasRunningAnimations, isFalse);
    await tester.tap(find.byKey(const Key('auth-mode-register')));
    await tester.pump(const Duration(milliseconds: 50));
    expect(phone(), 1);
    await tester.pumpAndSettle();
  });

  testWidgets('a touch finishes the opening early', (tester) async {
    await pump(tester, const Size(390, 844));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tapAt(const Offset(195, 60));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 280));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('the assembled parts are exactly the original logo',
      (tester) async {
    Future<Uint8List> paint(double at) async {
      final key = GlobalKey();
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.rtl,
        child: Center(
          child: RepaintBoundary(
            key: key,
            child: YallaLogoReveal(
                animation: AlwaysStoppedAnimation(at), height: 357.5),
          ),
        ),
      ));
      await tester.runAsync(() => precacheImage(
          const AssetImage('assets/images/yalla_cash_logo.png',
              package: 'yalla_cash_core'),
          key.currentContext!));
      await tester.pump();
      return (await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage();
        return (await image.toByteData())!.buffer.asUint8List();
      }))!;
    }

    final original = await paint(1);
    final assembled = await paint(.8399);
    final empty = await paint(0);
    var painted = 0, different = 0;
    for (var i = 3; i < original.length; i += 4) {
      if (original[i] > 0) painted++;
      if ((original[i] - assembled[i]).abs() > 8) different++;
      expect(empty[i], 0);
    }
    expect(painted, greaterThan(20000));
    expect(different, 0);
  });

  testWidgets('reduced motion: final state at once', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await pump(tester, const Size(390, 844));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
    await tester.tap(find.byKey(const Key('auth-phone')));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('auth-slogan')), findsNothing);
  });

  group('Google', () {
    final button = find.byKey(const Key('auth-google'));

    testWidgets('an existing customer is signed in with one tap',
        (tester) async {
      late _Repo repo;
      await pump(tester, const Size(390, 844),
          repository: (store) => repo = _Repo(store));
      await tester.pumpAndSettle();
      await tap(tester, button);
      expect(repo.logins, 1);
      expect(repo.signUps, isEmpty);
      expect(cubit.state.customer?.id, 'cust-existing');
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('closing the account selector is not an error', (tester) async {
      google = null;
      await pump(tester, const Size(390, 844));
      await tester.pumpAndSettle();
      await tap(tester, button);
      expect(find.byIcon(Icons.error_outline_rounded), findsNothing);
      expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
    });

    testWidgets('a new customer needs a valid WhatsApp number, no code',
        (tester) async {
      late _Repo repo;
      await pump(tester, const Size(390, 844),
          repository: (store) =>
              repo = _Repo(store, failure: accountNotFoundCode));
      await tester.pumpAndSettle();
      await tap(tester, button);
      expect(find.text('لا يوجد حساب بعد'), findsOneWidget);
      expect(
          find.text(
              'حط رقمك المسجّل عالواتساب حتى نقدر نتواصل معك عند الحاجة.'),
          findsOneWidget);
      expect(find.text('ما رح تحتاج رمز تحقق.'), findsOneWidget);

      final submit = find.widgetWithText(FilledButton, 'إنشاء الحساب');
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      await tester.enterText(find.byKey(const Key('contact-phone')), '0112');
      await tester.pump();
      await tap(tester, submit);
      expect(find.textContaining('رقم واتساب صحيحاً'), findsOneWidget);
      expect(repo.signUps, isEmpty);

      await tester.enterText(
          find.byKey(const Key('contact-phone')), '0933 123 456');
      await tester.pump();
      await tap(tester, submit);
      expect(repo.signUps, ['محمد|+963933123456']);
    });

    testWidgets('an older server: name only, no number it cannot save',
        (tester) async {
      late _Repo repo;
      await pump(tester, const Size(390, 844),
          repository: (store) =>
              repo = _Repo(store, failure: signInNotSupportedCode));
      await tester.pumpAndSettle();
      await tap(tester, button);
      expect(find.byKey(const Key('contact-phone')), findsNothing);
      await tap(tester, find.widgetWithText(FilledButton, 'إنشاء الحساب'));
      expect(repo.signUps, ['محمد|null']);
    });
  });

  testWidgets('a wrong code is explained on the code step', (tester) async {
    await pump(tester, const Size(390, 844),
        repository: (store) => _Repo(store, refuseCode: true));
    await tester.pumpAndSettle();
    await tap(tester, find.byKey(const Key('auth-phone')));
    await tester.enterText(find.byType(TextField), '0933123456');
    await tap(tester, find.text('إرسال رمز التحقق'));
    await tester.enterText(find.byType(TextField), '111111');
    await tap(tester, find.text('تحقق ودخول'));
    expect(find.textContaining('رمز التحقق غير صحيح'), findsOneWidget);
    expect(find.byKey(const Key('otp-boxes')), findsOneWidget);
  });

  group('contact number of an existing customer', () {
    Future<_Repo> ask(WidgetTester tester, {bool failSave = false}) async {
      final store = YallaCashStore.demo();
      addTearDown(store.dispose);
      final repo = _Repo(store, failSave: failSave);
      cubit = CustomerAppCubit(repo);
      addTearDown(cubit.close);
      await cubit.loginWithOAuth(
          provider: AuthMethod.gmail, firebaseIdToken: 'token');
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: ContactPhonePage(cubit: cubit, onSkip: () => repo.skipped = true),
      ));
      await tester.enterText(
          find.byKey(const Key('contact-phone')), '0933123456');
      await tap(tester, find.text('حفظ الرقم'));
      return repo;
    }

    testWidgets('is saved once and then no longer needed', (tester) async {
      await ask(tester);
      expect(cubit.state.customer?.contactPhone, '+963933123456');
      expect(cubit.state.customer?.needsContactPhone, isFalse);
    });

    testWidgets('a failed save never locks the customer out', (tester) async {
      final repo = await ask(tester, failSave: true);
      expect(find.textContaining('تعذر حفظ الرقم'), findsOneWidget);
      await tap(tester, find.byKey(const Key('contact-phone-later')));
      expect(repo.skipped, isTrue);
    });
  });

  testWidgets('startup: logo only, then a retry when the server is silent',
      (tester) async {
    var retries = 0;
    Widget app({bool failed = false}) => MaterialApp(
          home: YcStartupScreen(
              failed: failed, onRetry: () => retries++, onSignIn: () {}),
        );
    await tester.pumpWidget(app());
    expect(find.byKey(const Key('startup-logo')), findsOneWidget);
    expect(find.byKey(const Key('startup-retry')), findsNothing);
    await tester.pump(const Duration(seconds: 21));
    expect(find.text('الخادم يتأخر في الرد'), findsOneWidget);
    await tester.tap(find.byKey(const Key('startup-retry')));
    await tester.pump();
    expect(retries, 1);
    expect(find.byKey(const Key('startup-problem')), findsNothing);
    await tester.pumpWidget(app(failed: true));
    expect(find.text('تعذّر الاتصال بالخادم'), findsOneWidget);
    expect(find.byKey(const Key('startup-sign-in')), findsOneWidget);
  });
}

class _Repo extends InMemoryYallaCashRepository {
  _Repo(this.store,
      {this.failure, this.refuseCode = false, this.failSave = false})
      : super(store);

  final YallaCashStore store;
  final String? failure;
  final bool refuseCode;
  final bool failSave;
  int logins = 0;
  final List<String> signUps = [];
  bool skipped = false;

  Customer get _existing => Customer(
        id: 'cust-existing',
        name: 'زبون قديم',
        governorate: '',
        pointsBalance: 70,
        createdAt: DateTime(2026),
        needsContactPhone: true,
      );

  @override
  Future<AuthSession> loginCustomerWithOAuth({
    required AuthMethod provider,
    required String firebaseIdToken,
  }) async {
    logins++;
    if (failure case final code?) {
      throw YallaCashFailure(code: code, message: code);
    }
    store.currentCustomer = _existing;
    return AuthSession(
      userId: 'cust-existing',
      role: YallaUserRole.customer,
      tokens: AuthTokens(
          accessToken: 'a', refreshToken: 'r', expiresAt: DateTime(2030)),
      customer: _existing,
    );
  }

  @override
  Future<AuthSession> signInCustomerWithOAuth({
    required AuthMethod provider,
    required String firebaseIdToken,
    required String name,
    String? contactPhone,
    String? governorate,
  }) {
    signUps.add('$name|$contactPhone');
    return super.signInCustomerWithOAuth(
      provider: provider,
      firebaseIdToken: firebaseIdToken,
      name: name,
      contactPhone: contactPhone,
    );
  }

  @override
  Future<AuthSession> verifyCustomerPhoneOtp({
    required String challengeId,
    required String phone,
    required String code,
    String? name,
    String? contactPhone,
    String? governorate,
  }) {
    if (refuseCode) {
      throw const YallaCashFailure(
          code: 'unauthorized', statusCode: 401, message: 'no');
    }
    return super.verifyCustomerPhoneOtp(
      challengeId: challengeId,
      phone: phone,
      code: code,
      name: name,
      contactPhone: contactPhone,
    );
  }

  @override
  Future<Customer> updateCustomerContactPhone(String contactPhone) {
    if (failSave) throw const YallaCashFailure(message: 'offline');
    return super.updateCustomerContactPhone(contactPhone);
  }
}
