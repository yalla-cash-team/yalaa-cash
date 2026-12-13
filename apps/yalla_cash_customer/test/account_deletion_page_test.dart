import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';
import 'package:yalla_cash_customer/src/customer_app.dart';
import 'package:yalla_cash_customer/src/ui/customer_theme.dart';
import 'package:yalla_cash_customer/src/ui/shell.dart';

/// Counts calls and can fail on demand; otherwise behaves like the in-memory
/// repository.
class _Repo extends InMemoryYallaCashRepository {
  _Repo(super.store);

  int statusCalls = 0;
  int requestCalls = 0;
  bool failStatus = false;

  @override
  Future<AccountDeletionStatus> getAccountDeletionStatus() {
    statusCalls++;
    if (failStatus) {
      throw const YallaCashFailure(message: 'down', code: 'network_error');
    }
    return super.getAccountDeletionStatus();
  }

  @override
  Future<AccountDeletionStatus> requestAccountDeletion() {
    requestCalls++;
    return super.requestAccountDeletion();
  }
}

Future<void> reveal(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(finder, 200,
      scrollable: find.byType(Scrollable).first);
  await tester.pumpAndSettle();
}

void main() {
  late YallaCashStore store;
  late _Repo repo;

  setUp(() {
    store = YallaCashStore.demo()..loginDemoCustomer();
    repo = _Repo(store);
  });

  Future<void> pump(WidgetTester tester,
      {int points = 1250,
      double width = 390,
      Brightness brightness = Brightness.light,
      List<Uri>? opened}) async {
    tester.view.physicalSize = Size(width * 2, 900 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildCustomerTheme(brightness),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: AccountDeletionPage(
        repository: repo,
        pointsBalance: points,
        openLink: (uri) async => opened?.add(uri),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('explains what is deleted, kept, the balance and 30 days',
      (tester) async {
    await pump(tester);
    expect(find.text('ما الذي يُحذف'), findsOneWidget);
    expect(find.text('ما الذي يُحفظ دون اسمك'), findsOneWidget);
    expect(
        find.text('رصيدك الحالي: ${formatNumber(1250)} نقطة.'), findsOneWidget);
    await reveal(tester, find.text('المدة'));
    expect(find.textContaining('خلال 30 يوماً'), findsWidgets);
    expect(find.byKey(const Key('account-deletion-requested')), findsNothing);
    expect(repo.statusCalls, 1);
  });

  testWidgets('cancelling the confirmation sends nothing', (tester) async {
    await pump(tester);
    await reveal(tester, find.byKey(const Key('account-deletion-request')));
    await tester.tap(find.byKey(const Key('account-deletion-request')));
    await tester.pumpAndSettle();
    expect(find.textContaining('${formatNumber(1250)} نقطة لن يكون قابلاً'),
        findsOneWidget);
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(repo.requestCalls, 0);
  });

  testWidgets('confirming sends one request and shows it as in progress',
      (tester) async {
    await pump(tester);
    await reveal(tester, find.byKey(const Key('account-deletion-request')));
    await tester.tap(find.byKey(const Key('account-deletion-request')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('account-deletion-confirm')));
    await tester.pumpAndSettle();
    expect(repo.requestCalls, 1);
    await tester.scrollUntilVisible(
        find.byKey(const Key('account-deletion-requested')), -200,
        scrollable: find.byType(Scrollable).first);
    expect(find.byKey(const Key('account-deletion-requested')), findsOneWidget);
    expect(find.textContaining('طلب الحذف قيد المعالجة'), findsOneWidget);
    expect(find.byKey(const Key('account-deletion-request')), findsNothing);
  });

  testWidgets('an existing request is shown on open, without the button',
      (tester) async {
    await repo.requestAccountDeletion();
    await pump(tester);
    expect(find.byKey(const Key('account-deletion-requested')), findsOneWidget);
    expect(find.byKey(const Key('account-deletion-request')), findsNothing);
  });

  testWidgets('a load failure offers a retry and no request button',
      (tester) async {
    repo.failStatus = true;
    await pump(tester);
    expect(find.byKey(const Key('account-deletion-error')), findsOneWidget);
    expect(find.byKey(const Key('account-deletion-request')), findsNothing);
    repo.failStatus = false;
    await tester.tap(find.text('إعادة المحاولة'));
    await tester.pumpAndSettle();
    expect(repo.statusCalls, 2);
    await reveal(tester, find.byKey(const Key('account-deletion-request')));
    expect(find.byKey(const Key('account-deletion-request')), findsOneWidget);
  });

  testWidgets('links to the public deletion page', (tester) async {
    final opened = <Uri>[];
    await pump(tester, opened: opened);
    await reveal(tester, find.byKey(const Key('account-deletion-web-page')));
    await tester.tap(find.byKey(const Key('account-deletion-web-page')));
    await tester.pump();
    expect(opened, [Uri.parse(accountDeletionPageUrl)]);
    expect(accountDeletionPageUrl,
        'https://yalla-cash-team.github.io/yalaa-cash/account-deletion/');
  });

  testWidgets('no overflow on a narrow phone with large text, and in dark mode',
      (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pump(tester, width: 320, points: 0);
    expect(tester.takeException(), isNull);
    await pump(tester, width: 360, brightness: Brightness.dark);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the drawer opens "حذف الحساب" with the current balance',
      (tester) async {
    final cubit = CustomerAppCubit(repo);
    addTearDown(cubit.close);
    tester.view.physicalSize = const Size(390 * 2, 900 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildCustomerTheme(Brightness.light),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: CustomerShell(
        cubit: cubit,
        state: cubit.state.copyWith(customer: store.currentCustomer),
        repository: repo,
        darkMode: false,
        onDarkModeChanged: (_) {},
      ),
    ));
    await tester.pump();
    tester.firstState<ScaffoldState>(find.byType(Scaffold)).openDrawer();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final row = find.byKey(const Key('drawer-delete-account'));
    await tester.ensureVisible(row);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(row);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byType(AccountDeletionPage), findsOneWidget);
    final balance = store.currentCustomer!.pointsBalance;
    expect(find.text('رصيدك الحالي: ${formatNumber(balance)} نقطة.'),
        findsOneWidget);
  });
}
