import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';
import 'package:yalla_cash_merchant/src/merchant_app.dart';

typedef Handler = Object? Function(
    Map<String, Object?>? query, Map<String, Object?>? body);

/// Demo repository plus scripted platform routes; [role] changes the
/// signed-in account the workspace reports.
class _OfflineRepo extends InMemoryYallaCashRepository {
  _OfflineRepo(super.store);

  int requests = 0;

  @override
  Future<bool> hasSavedSession() async => true;

  @override
  Future<MerchantWorkspaceSnapshot> getMerchantWorkspace() async {
    requests++;
    throw const YallaCashFailure(code: 'network_error', message: 'offline');
  }
}

class _Repo extends InMemoryYallaCashRepository {
  _Repo(this.routes, {this.role = MerchantTeamRole.owner})
      : super(YallaCashStore.demo());

  final Map<String, Handler> routes;
  final String role;
  final calls = <String>[];
  final bodies = <String, Map<String, Object?>?>{};

  @override
  Future<MerchantWorkspaceSnapshot> getMerchantWorkspace() async {
    final s = await super.getMerchantWorkspace();
    final a = s.account;
    return MerchantWorkspaceSnapshot(
      account: MerchantAccount(
        id: a.id,
        storeId: a.storeId,
        email: a.email,
        demoPassword: a.demoPassword,
        role: role,
        displayLabel: role == MerchantTeamRole.owner ? null : 'كاشير الصباح',
      ),
      store: s.store,
      summary: s.summary,
      recentTransactions: s.recentTransactions,
    );
  }

  @override
  Future<Object?> platformRequest(
    String method,
    String path, {
    Map<String, Object?>? query,
    Map<String, Object?>? body,
  }) async {
    final key = '$method $path';
    calls.add(key);
    bodies[key] = body;
    final handler = routes[key];
    if (handler == null) {
      throw const YallaCashFailure(
          statusCode: 404, code: 'not_found', message: 'Not Found');
    }
    return handler(query, body);
  }
}

Map<String, Object?> _account(String id, String label, String role,
        {bool active = true}) =>
    {
      'id': id,
      'storeId': 's1',
      'displayLabel': label,
      'role': role,
      'isActive': active,
      'email': '$id@store.test',
    };

/// Scripted server. Notifications: n1 and n2 unread, n0 already read;
/// marking one read lowers the count like the real endpoint.
Map<String, Handler> _routes({bool teams = true, bool openEmpty = false}) {
  final unread = <String>{'n1', 'n2'};
  Map<String, Object?> note(String id, String title) => {
        'id': id,
        'kind': 'store_settled',
        'title': title,
        'body': 'نص $title',
        'readAt': unread.contains(id) ? null : '2026-12-14T08:00:00Z',
        'createdAt': '2026-12-14T07:00:00Z',
      };
  return {
    'GET /app/features': (_, __) => {'merchantTeams': teams},
    'GET /merchant/notifications': (_, __) => {
          'unreadCount': unread.length,
          'items': [
            note('n2', 'إشعار ثان'),
            note('n1', 'تمت تسوية حساب المتجر'),
            note('n0', 'إشعار قديم مقروء'),
          ],
        },
    'POST /merchant/notifications/n1/read': (_, __) {
      unread.remove('n1');
      return {'updated': 1, 'unreadCount': unread.length};
    },
    'POST /merchant/notifications/n2/read': (_, __) {
      unread.remove('n2');
      return {'updated': 1, 'unreadCount': unread.length};
    },
    'GET /merchant/team': (_, __) => {
          'items': [
            _account('a-owner', 'وسيم', 'owner'),
            _account('a-cash', 'كاشير الصباح', 'cashier'),
            _account('a-emp', 'سامر', 'employee', active: false),
          ],
        },
    'POST /merchant/team': (_, body) => {
          'account': _account('a-new', '${body?['displayLabel']}', 'cashier'),
          'temporaryPassword': '12345678',
        },
    'GET /merchant/team/a-cash/open-transactions': (_, __) => {
          'account': {
            'id': 'a-cash',
            'displayLabel': 'كاشير الصباح',
            'role': 'cashier',
          },
          'from': '2026-11-30T21:00:00Z',
          'totals': openEmpty
              ? {'transactionCount': 0, 'salesSyp': 0, 'commissionSyp': 0}
              : {
                  'transactionCount': 2,
                  'salesSyp': 30000,
                  'commissionSyp': 3000,
                },
          'items': openEmpty
              ? <Object?>[]
              : [
                  {
                    'id': 't2',
                    'createdAt': '2026-12-14T11:05:00Z',
                    'amountSyp': 20000,
                    'commissionSyp': 2000,
                  },
                  {
                    'id': 't1',
                    'createdAt': '2026-12-02T09:30:00Z',
                    'amountSyp': 10000,
                    'commissionSyp': 1000,
                  },
                ],
        },
  };
}

Future<void> _signIn(WidgetTester tester, _Repo repo,
    {Size size = const Size(1080, 2400)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(YallaCashMerchantApp(repository: repo));
  await tester.enterText(
      find.byKey(const Key('merchant-email')), 'wasim@yallacash.app');
  await tester.enterText(find.byKey(const Key('merchant-password')), '123456');
  await tester.tap(find.byKey(const Key('merchant-login')));
  await tester.pumpAndSettle();
}

Future<void> _openAccounts(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('merchant-menu')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('menu-linked-accounts')));
  await tester.pumpAndSettle();
}

const _removed = [
  'أداء الفريق',
  'التسويات',
  'طلب تسوية',
  'تصدير العمليات',
  'تصدير عملياتي',
  'تنزيل ملف Excel',
  'فريق المحل',
];

void main() {
  testWidgets('owner home: summary hierarchy, big new-sale button above '
      'recent activity, no accounts and no removed sections', (tester) async {
    final repo = _Repo(_routes());
    await _signIn(tester, repo);

    // Header: store name, bell, menu.
    expect(find.byKey(const Key('merchant-store-name')), findsOneWidget);
    expect(find.byKey(const Key('merchant-bell')), findsOneWidget);
    expect(find.byKey(const Key('merchant-menu')), findsOneWidget);

    // Summary: context, one primary figure, three metric tiles.
    expect(find.text('العمليات غير المسوّاة'), findsOneWidget);
    expect(find.text('لا توجد تسوية سابقة'), findsOneWidget);
    expect(find.byKey(const Key('merchant-summary')), findsOneWidget);
    expect(find.text('العمولة المستحقة'), findsOneWidget);
    for (final k in ['metric-count', 'metric-sales', 'metric-rate']) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: k);
    }
    expect(find.text('عدد العمليات'), findsOneWidget);
    expect(find.text('قيمة المبيعات'), findsOneWidget);
    expect(find.text('نسبة العمولة'), findsOneWidget);
    expect(
        tester.getTopLeft(find.byKey(const Key('merchant-summary'))).dy,
        lessThan(tester.getTopLeft(find.byKey(const Key('metric-count'))).dy));

    final newSale = find.byKey(const Key('merchant-new-sale'));
    expect(newSale, findsOneWidget);
    expect(tester.getSize(newSale).height, greaterThanOrEqualTo(64));
    expect(tester.getTopLeft(newSale).dy,
        lessThan(tester.getTopLeft(find.text('آخر العمليات')).dy));
    expect(tester.getBottomLeft(newSale).dy,
        lessThan(tester.view.physicalSize.height / tester.view.devicePixelRatio));

    // Linked accounts are not on the home screen.
    expect(find.byKey(const Key('linked-accounts')), findsNothing);
    expect(find.text('الحسابات المرتبطة بالمحل'), findsNothing);
    expect(repo.calls, isNot(contains('GET /merchant/team')));
    for (final text in _removed) {
      expect(find.text(text), findsNothing, reason: text);
    }
    expect(repo.calls, isNot(contains('GET /merchant/settlements')));
  });

  testWidgets('owner menu opens linked accounts; staff show as "موظف"',
      (tester) async {
    final repo = _Repo(_routes());
    await _signIn(tester, repo);
    await _openAccounts(tester);

    expect(find.byKey(const Key('linked-accounts')), findsOneWidget);
    expect(find.byKey(const Key('linked-account-a-cash')), findsOneWidget);
    expect(find.text('مالك'), findsOneWidget);
    expect(find.text('موظف'), findsOneWidget); // the cashier
    expect(find.text('موظف · موقوف'), findsOneWidget); // the employee
    expect(find.text('كاشير'), findsNothing);
    expect(find.byKey(const Key('team-member-menu-a-owner')), findsNothing);
    expect(find.byKey(const Key('team-member-menu-a-cash')), findsOneWidget);
  });

  testWidgets('tapping an account shows its unsettled sales of this month',
      (tester) async {
    final repo = _Repo(_routes());
    await _signIn(tester, repo);
    await _openAccounts(tester);

    await tester.tap(find.byKey(const Key('linked-account-a-cash')));
    await tester.pumpAndSettle();

    expect(repo.calls, contains('GET /merchant/team/a-cash/open-transactions'));
    expect(find.text('غير المسوّاة هذا الشهر'), findsOneWidget);
    expect(find.byKey(const Key('merchant-summary')), findsOneWidget);
    expect(find.byKey(const Key('summary-commission')), findsOneWidget);
    expect(
        tester.widget<Text>(find.byKey(const Key('summary-commission'))).data,
        '3,000');
    expect(find.descendant(
            of: find.byKey(const Key('account-open-sales')),
            matching: find.textContaining('30,000')),
        findsOneWidget);
    expect(find.descendant(
            of: find.byKey(const Key('account-open-count')),
            matching: find.text('2')),
        findsOneWidget);
    expect(find.byKey(const Key('open-transaction-t2')), findsOneWidget);
    expect(find.byKey(const Key('open-transaction-t1')), findsOneWidget);
    expect(find.text('20,000 ل.س'), findsOneWidget);
    // Date and time of each sale (local time).
    final local = DateTime.parse('2026-12-14T11:05:00Z').toLocal();
    final hm =
        '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
    expect(find.textContaining(hm), findsOneWidget);
  });

  testWidgets('an account with everything settled shows the empty state',
      (tester) async {
    final repo = _Repo(_routes(openEmpty: true));
    await _signIn(tester, repo);
    await _openAccounts(tester);

    await tester.tap(find.byKey(const Key('linked-account-a-cash')));
    await tester.pumpAndSettle();

    expect(find.text('لا توجد عمليات غير مسوّاة هذا الشهر'), findsOneWidget);
    expect(find.byKey(const Key('open-transaction-t1')), findsNothing);
  });

  testWidgets('owner adds a "موظف" account from the accounts page',
      (tester) async {
    final repo = _Repo(_routes());
    await _signIn(tester, repo);
    await _openAccounts(tester);

    await tester.tap(find.byKey(const Key('team-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('team-member-label')), 'رامي');
    await tester.enterText(
        find.byKey(const Key('team-member-email')), 'rami@store.test');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('team-member-save')));
    await tester.pumpAndSettle();

    expect(repo.bodies['POST /merchant/team'],
        containsPair('displayLabel', 'رامي'));
    expect(repo.bodies['POST /merchant/team'], containsPair('role', 'EMPLOYEE'));
    expect(find.byKey(const Key('team-temporary-password')), findsOneWidget);
    expect(find.text('12345678'), findsOneWidget);
  });

  testWidgets('bell: unread dot, unread list only, opening hides the item '
      'and clears the dot', (tester) async {
    final repo = _Repo(_routes());
    await _signIn(tester, repo);

    expect(find.byKey(const Key('merchant-bell')), findsOneWidget);
    expect(find.byKey(const Key('merchant-unread-dot')), findsOneWidget);

    await tester.tap(find.byKey(const Key('merchant-bell')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('merchant-inbox-n1')), findsOneWidget);
    expect(find.byKey(const Key('merchant-inbox-n2')), findsOneWidget);
    expect(find.byKey(const Key('merchant-inbox-n0')), findsNothing);

    for (final id in ['n1', 'n2']) {
      await tester.tap(find.byKey(Key('merchant-inbox-$id')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('merchant-notification-detail')),
          findsOneWidget);
      expect(repo.calls, contains('POST /merchant/notifications/$id/read'));
      Navigator.of(tester.element(
              find.byKey(const Key('merchant-notification-detail'))))
          .pop();
      await tester.pumpAndSettle();
      expect(find.byKey(Key('merchant-inbox-$id')), findsNothing);
    }
    expect(find.text('لا توجد إشعارات جديدة'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('merchant-bell')), findsOneWidget);
    expect(find.byKey(const Key('merchant-unread-dot')), findsNothing);
  });

  testWidgets('cashier: own figures, own inbox, no store accounts',
      (tester) async {
    final repo = _Repo(_routes(), role: MerchantTeamRole.cashier);
    await _signIn(tester, repo);

    expect(find.byKey(const Key('own-scope-note')), findsOneWidget);
    expect(find.text('عملياتك غير المسوّاة'), findsOneWidget);
    expect(find.text('عمولة عملياتك'), findsOneWidget);
    expect(find.text('كاشير الصباح · موظف'), findsOneWidget);
    expect(find.byKey(const Key('merchant-new-sale')), findsOneWidget);
    expect(find.byKey(const Key('linked-accounts')), findsNothing);
    expect(find.byKey(const Key('merchant-bell')), findsOneWidget);
    // The menu has sign-out only.
    await tester.tap(find.byKey(const Key('merchant-menu')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('menu-logout')), findsOneWidget);
    expect(find.byKey(const Key('menu-linked-accounts')), findsNothing);
    expect(repo.calls, isNot(contains('GET /merchant/team')));
    for (final text in _removed) {
      expect(find.text(text), findsNothing, reason: text);
    }
  });

  testWidgets('flag off: no linked accounts in the menu',
      (tester) async {
    final repo = _Repo(_routes(teams: false));
    await _signIn(tester, repo);

    expect(find.textContaining('العمولة المستحقة'), findsOneWidget);
    await tester.tap(find.byKey(const Key('merchant-menu')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('menu-linked-accounts')), findsNothing);
    expect(repo.calls, isNot(contains('GET /merchant/team')));
    expect(find.byKey(const Key('merchant-new-sale')), findsOneWidget);
  });

  testWidgets('older server without these endpoints: no bell, no accounts',
      (tester) async {
    final repo = _Repo({});
    await _signIn(tester, repo);

    expect(find.textContaining('العمولة المستحقة'), findsOneWidget);
    expect(find.byKey(const Key('merchant-bell')), findsNothing);
    expect(find.byKey(const Key('linked-accounts')), findsNothing);
    expect(find.byKey(const Key('merchant-new-sale')), findsOneWidget);
  });

  testWidgets('startup: plain logo, retry when the server is unreachable',
      (tester) async {
    final repo = _OfflineRepo(YallaCashStore.demo());
    final cubit = MerchantAppCubit(repo);
    addTearDown(cubit.close);
    await tester.pumpWidget(YallaCashMerchantApp(cubit: cubit));
    expect(find.byKey(const Key('startup-logo')), findsOneWidget);
    expect(find.byType(YallaRings), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text('تعذّر الاتصال بالخادم'), findsOneWidget);
    await tester.tap(find.byKey(const Key('startup-retry')));
    await tester.pumpAndSettle();
    expect(repo.requests, 2);
    await tester.tap(find.byKey(const Key('startup-sign-in')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('merchant-login')), findsOneWidget);
    expect(find.byType(YallaRings), findsNothing);
  });

  testWidgets('login: password toggle, refused sign-in shows its reason',
      (tester) async {
    await tester.pumpWidget(YallaCashMerchantApp(repository: _Repo(_routes())));
    await tester.pumpAndSettle();
    TextField password() =>
        tester.widget<TextField>(find.byKey(const Key('merchant-password')));
    expect(password().obscureText, isTrue);
    await tester.tap(find.byKey(const Key('merchant-password-visibility')));
    await tester.pump();
    expect(password().obscureText, isFalse);

    await tester.enterText(
        find.byKey(const Key('merchant-email')), 'wasim@yallacash.app');
    await tester.enterText(
        find.byKey(const Key('merchant-password')), 'wrong');
    await tester.tap(find.byKey(const Key('merchant-login')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('merchant-login-error')), findsOneWidget);
    expect(find.byKey(const Key('merchant-summary')), findsNothing);
  });

  for (final dark in [false, true]) {
    testWidgets('login and home fit a 320dp phone with 1.5x text (dark=$dark)',
        (tester) async {
      tester.platformDispatcher
        ..platformBrightnessTestValue = dark ? Brightness.dark : Brightness.light
        ..textScaleFactorTestValue = 1.5;
      addTearDown(() => tester.platformDispatcher
        ..clearPlatformBrightnessTestValue()
        ..clearTextScaleFactorTestValue());
      tester.view.physicalSize = const Size(640, 1600);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester
          .pumpWidget(YallaCashMerchantApp(repository: _Repo(_routes())));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.enterText(
          find.byKey(const Key('merchant-email')), 'wasim@yallacash.app');
      await tester.enterText(
          find.byKey(const Key('merchant-password')), '123456');
      await tester.ensureVisible(find.byKey(const Key('merchant-login')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('merchant-login')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('merchant-summary')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('small phone: no overflow and the new-sale button is visible',
      (tester) async {
    final repo = _Repo(_routes());
    await _signIn(tester, repo, size: const Size(720, 1280));

    expect(tester.takeException(), isNull);
    final newSale = find.byKey(const Key('merchant-new-sale'));
    expect(tester.getBottomLeft(newSale).dy, lessThan(1280 / 2.5));
  });
}
