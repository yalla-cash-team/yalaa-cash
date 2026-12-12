import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';
import 'package:yalla_cash_customer/src/features/membership/membership_page.dart';
import 'package:yalla_cash_customer/src/ui/customer_theme.dart';

/// "مستواي" against a REAL backend on this machine, through the app's own
/// repository and HTTP client. Skipped unless both values are given:
///
///   flutter test test/membership_live_test.dart \
///     --dart-define=MEMBERSHIP_LIVE_URL=http://127.0.0.1:3999 \
///     --dart-define=MEMBERSHIP_LIVE_TOKEN=(customer access token)
///
/// The customer is expected to be Silver with one approved Silver benefit
/// reading "ميزة اختبار".
const _url = String.fromEnvironment('MEMBERSHIP_LIVE_URL');
const _token = String.fromEnvironment('MEMBERSHIP_LIVE_TOKEN');

void main() {
  testWidgets('shows the level, progress, benefit and history from the backend',
      (tester) async {
    // Never point this at a remote service.
    expect(Uri.parse(_url).host, anyOf('127.0.0.1', 'localhost'));
    HttpOverrides.global = null; // flutter_test blocks real HTTP by default.
    tester.view.physicalSize = const Size(400, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final tokens = InMemoryAuthTokenStore();
    final repository = RemoteYallaCashRepository(YallaCashApiClient(
      environment: YallaCashEnvironment(
          apiBaseUrl: Uri.parse(_url), useRemoteBackend: true),
      tokenStore: tokens,
    ));

    await tester.runAsync(() async {
      await tokens.write(AuthTokens(
        accessToken: _token,
        refreshToken: 'unused',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
      ));
      await tester.pumpWidget(MaterialApp(
        theme: buildCustomerTheme(Brightness.light),
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: CustomerMembershipPage(repository: repository),
      ));
      for (var i = 0; i < 100; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
        if (find.text('سجل المستويات').evaluate().isNotEmpty) break;
      }
    });
    await tester.pumpAndSettle();

    expect(find.text('فضي'), findsWidgets);
    expect(find.textContaining('ذهبي'), findsWidgets);
    expect(find.text('ميزة اختبار'), findsOneWidget);
    expect(find.textContaining('800,000 ل.س'), findsWidgets);
    expect(find.textContaining('تاريخ بدء عضويتك: '), findsOneWidget);
    expect(find.text('فترة التقييم'), findsOneWidget);
    expect(find.text('مستويات العضوية'), findsOneWidget);
    expect(find.text('سجل المستويات'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, skip: _url.isEmpty || _token.isEmpty);
}
