import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';
import 'package:yalla_cash_customer/src/customer_app.dart';
import 'package:yalla_cash_customer/src/features/membership/membership_page.dart';
import 'package:yalla_cash_customer/src/ui/customer_theme.dart';

/// Backend-shaped status JSON (GET /customer/loyalty/status).
Map<String, Object?> _status(
        {bool level = true, bool top = false, int ignored = 3}) =>
    {
      'enabled': true,
      'membershipStartDate': '2026-05-26',
      'currentLevel': level
          ? {
              'key': 'SILVER',
              'rank': 1,
              'nameAr': 'فضي',
              'benefits': ['أولوية في العروض']
            }
          : null,
      'levelSince': level ? '2026-12-01T09:00:00.000Z' : null,
      'nextLevel': top ? null : {'key': 'GOLD', 'rank': 2, 'nameAr': 'ذهبي'},
      'progress': top
          ? null
          : {
              'purchases': {
                'required': 8,
                'current': 4,
                'remaining': 4,
                'percent': 50
              },
              'valueSyp': {
                'required': 50000,
                'current': 24000,
                'remaining': 26000,
                'percent': 48
              },
              'activeWeeks': {
                'required': 4,
                'current': 4,
                'remaining': 0,
                'percent': 100
              },
              'percent': 48,
            },
      'metrics': {
        'purchaseCount': 4,
        'purchaseValueSyp': 24000,
        'activeWeeks': 4,
        'ignoredSmallInvoices': ignored
      },
      'window': {
        'startDate': '2026-09-14',
        'endDate': '2026-12-12',
        'windowDays': 90,
        'activityBlockCount': 13
      },
      'eligibleAmountAboveSyp': 100,
      'oldestEligibleLeavesAt': '2027-03-01T22:00:00.000Z',
      'daysUntilOldestEligibleLeaves': 81,
    };

class _Repo extends InMemoryYallaCashRepository {
  _Repo(super.store);

  MembershipStatus status = MembershipStatus.disabled;
  Object? error;
  var statusCalls = 0;

  @override
  Future<MembershipStatus> getMembershipStatus() async {
    statusCalls++;
    if (error != null) throw error!;
    return status;
  }

  @override
  Future<MembershipRulesInfo> getMembershipRules() async =>
      MembershipRulesInfo.fromJson({
        'enabled': true,
        'windowDays': 90,
        'eligibleAmountAboveSyp': 100,
        'levels': [
          for (final (key, name, count, weeks, value) in [
            ('SILVER', 'فضي', 4, 2, 320000),
            ('GOLD', 'ذهبي', 8, 4, 800000),
            ('PLATINUM', 'بلاتيني', 15, 8, 1600000),
            ('DIAMOND', 'ماسي', 25, 10, 3200000),
          ])
            {
              'key': key,
              'rank': 1,
              'nameAr': name,
              'minPurchaseCount': count,
              'minActiveWeeks': weeks,
              'minPurchaseValueSyp': value
            },
        ],
      });

  @override
  Future<List<MembershipHistoryEntry>> getMembershipHistory() async =>
      membershipHistoryFromJson({
        'enabled': true,
        'items': [
          {
            'id': 'h1',
            'fromLevel': null,
            'toLevel': {'key': 'SILVER', 'rank': 1, 'nameAr': 'فضي'},
            'direction': 'UP',
            'createdAt': '2026-12-01T09:00:00.000Z',
          },
        ],
      });
}

void main() {
  late YallaCashStore store;
  late _Repo repo;

  setUp(() {
    store = YallaCashStore.demo()..loginDemoCustomer();
    repo = _Repo(store);
  });

  Future<void> pump(WidgetTester tester,
      {double width = 390, Brightness brightness = Brightness.light}) async {
    tester.view.physicalSize = Size(width * 2, 2400 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildCustomerTheme(brightness),
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.rtl, child: child!),
      home: CustomerMembershipPage(repository: repo),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('program not active: a neutral message, no invented level',
      (tester) async {
    await pump(tester);
    expect(find.text('برنامج مستويات العضوية غير متاح حالياً'), findsOneWidget);
    expect(find.text('فضي'), findsNothing);
    expect(find.byKey(const ValueKey('membership-hero')), findsNothing);
  });

  testWidgets(
      'shows level, next level, remaining targets, period and ignored small purchases',
      (tester) async {
    repo.status = MembershipStatus.fromJson(_status());
    await pump(tester);
    expect(find.text('مستواي'), findsOneWidget);
    expect(find.text('مستواك الحالي'), findsOneWidget);
    expect(find.text('للوصول إلى مستوى ذهبي'), findsOneWidget);
    expect(find.text('4 من 8'), findsOneWidget);
    expect(find.text('باقي 4'), findsOneWidget);
    expect(find.text('24,000 ل.س من 50,000 ل.س'), findsOneWidget);
    expect(find.text('باقي 26,000 ل.س'), findsOneWidget);
    expect(find.text('مكتمل'), findsOneWidget); // active weeks done
    expect(find.textContaining('آخر 90 يوماً (من 14/09/2026 إلى 12/12/2026)'),
        findsOneWidget);
    expect(find.textContaining('تزيد قيمتها عن 100 ل.س'), findsOneWidget);
    expect(find.textContaining('بعد 81 يوم'), findsOneWidget);
    expect(
        find.text('3 عملية شراء بقيمة 100 ل.س أو أقل لم تُحتسب ضمن المستوى.'),
        findsOneWidget);
    expect(find.text('أولوية في العروض'), findsOneWidget);
    expect(find.text('فضي (مستواك)'), findsOneWidget);
    expect(find.text('وصلت إلى مستوى فضي'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no level yet, no ignored note when nothing was ignored',
      (tester) async {
    repo.status = MembershipStatus.fromJson(_status(level: false, ignored: 0));
    await pump(tester);
    expect(find.text('لم تصل إلى مستوى بعد'), findsOneWidget);
    expect(find.byKey(const ValueKey('membership-ignored')), findsNothing);
    expect(find.byKey(const ValueKey('membership-benefits')), findsNothing);
  });

  testWidgets(
      'lists the required purchases, total and weeks of every level, and '
      'promises no benefits when there are none', (tester) async {
    repo.status = MembershipStatus.fromJson(_status(level: false, ignored: 0));
    await pump(tester);
    for (final line in [
      '4 عمليات شراء · 320,000 ل.س · أسبوعا نشاط',
      '8 عمليات شراء · 800,000 ل.س · 4 أسابيع نشاط',
      '15 عملية شراء · 1,600,000 ل.س · 8 أسابيع نشاط',
      '25 عملية شراء · 3,200,000 ل.س · 10 أسابيع نشاط',
    ]) {
      expect(find.text(line), findsOneWidget);
    }
    for (final word in ['مزايا', 'حصري', 'امتياز', 'عروض']) {
      expect(find.textContaining(word), findsNothing, reason: word);
    }
  });

  testWidgets('shows the membership start date', (tester) async {
    repo.status = MembershipStatus.fromJson(
        {..._status(), 'membershipStartDate': '2026-05-26'});
    await pump(tester);
    expect(find.text('تاريخ بدء عضويتك: 26/05/2026'), findsOneWidget);
    expect(find.textContaining('تبدأ عضويتك'), findsNothing);
  });

  testWidgets('before the first eligible purchase there is no start date',
      (tester) async {
    repo.status = MembershipStatus.fromJson(
        {..._status(level: false), 'membershipStartDate': null});
    await pump(tester, width: 320);
    expect(
        find.text(
            'تبدأ عضويتك تلقائياً عند أول عملية شراء تتجاوز 100 ليرة سورية.'),
        findsOneWidget);
    expect(find.textContaining('تاريخ بدء عضويتك'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('top level shows no next-level targets', (tester) async {
    repo.status = MembershipStatus.fromJson(_status(top: true));
    await pump(tester);
    expect(find.text('وصلت إلى أعلى مستوى'), findsOneWidget);
    expect(find.byKey(const ValueKey('membership-next')), findsNothing);
  });

  testWidgets('error with retry', (tester) async {
    repo.error = const YallaCashFailure(code: 'network_error', message: 'x');
    await pump(tester);
    expect(find.text('تعذر تحميل مستواك'), findsOneWidget);
    repo
      ..error = null
      ..status = MembershipStatus.fromJson(_status());
    await tester.tap(find.text('إعادة المحاولة'));
    await tester.pumpAndSettle();
    expect(find.text('مستواك الحالي'), findsOneWidget);
    expect(repo.statusCalls, 2);
  });

  testWidgets('no overflow on a narrow phone with large text, and in dark mode',
      (tester) async {
    repo.status = MembershipStatus.fromJson(_status());
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pump(tester, width: 320);
    expect(tester.takeException(), isNull);
    await pump(tester, width: 360, brightness: Brightness.dark);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the drawer opens "مستواي"', (tester) async {
    repo.status = MembershipStatus.fromJson(_status());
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
    final scaffold = tester.firstState<ScaffoldState>(find.byType(Scaffold));
    scaffold.openDrawer();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('مستواي'), findsOneWidget);
    await tester.tap(find.text('مستواي'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byType(CustomerMembershipPage), findsOneWidget);
    expect(find.text('مستواك الحالي'), findsOneWidget);
  });
}
