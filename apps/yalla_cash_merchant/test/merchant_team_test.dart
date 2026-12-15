import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';
import 'package:yalla_cash_merchant/src/merchant_app.dart';
import 'package:yalla_cash_merchant/src/team/merchant_files.dart';

typedef Handler = Object? Function(Map<String, Object?>? query, Map<String, Object?>? body);

/// Demo repository plus scripted platform routes; [role] changes the
/// signed-in account the workspace reports.
class _Repo extends InMemoryYallaCashRepository {
  _Repo(this.routes, {this.role = MerchantTeamRole.owner}) : super(YallaCashStore.demo());

  final Map<String, Handler> routes;
  final String role;
  final calls = <String>[];
  final bodies = <String, Map<String, Object?>?>{};
  final downloads = <String>[];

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
      throw const YallaCashFailure(statusCode: 404, code: 'not_found', message: 'Not Found');
    }
    return handler(query, body);
  }

  @override
  Future<DownloadedFile> platformDownload(String path, {Map<String, Object?>? query}) async {
    downloads.add(path);
    return DownloadedFile(
      bytes: Uint8List.fromList([80, 75, 3, 4]),
      contentType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    );
  }
}

Map<String, Handler> _routes({bool teams = true, int unread = 2}) {
  var requested = false;
  return {
    'GET /app/features': (_, __) => {'merchantTeams': teams},
    'GET /merchant/notifications': (_, __) => {
          'unreadCount': unread,
          'items': [
            {'id': 'n1', 'kind': 'SETTLEMENT', 'title': 'تسوية', 'body': 'تمت', 'createdAt': '2026-12-10T10:00:00Z'},
          ],
        },
    'GET /merchant/settlements': (_, __) => {
          'outstanding': {'transactionCount': 3, 'salesSyp': 300000, 'commissionSyp': 15000, 'since': '2026-12-01T00:00:00Z'},
          'pendingRequest': requested ? {'id': 'r1', 'createdAt': '2026-12-15T09:00:00Z'} : null,
          'items': <Object?>[],
        },
    'GET /merchant/settlement-requests': (_, __) => {
          'items': [
            if (requested)
              {
                'id': 'r1',
                'storeId': 's1',
                'status': 'PENDING',
                'note': 'نهاية الأسبوع',
                'outstandingCountAtRequest': 3,
                'outstandingSalesSypAtRequest': 300000,
                'outstandingCommissionSypAtRequest': 15000,
                'createdAt': '2026-12-15T09:00:00Z',
              },
          ],
        },
    'POST /merchant/settlement-requests': (_, body) {
      requested = true;
      return {
        'id': 'r1',
        'storeId': 's1',
        'status': 'PENDING',
        'note': body?['note'],
        'outstandingCountAtRequest': 3,
        'outstandingSalesSypAtRequest': 300000,
        'outstandingCommissionSypAtRequest': 15000,
        'createdAt': '2026-12-15T09:00:00Z',
      };
    },
  };
}

Future<void> _signIn(WidgetTester tester, _Repo repo) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(YallaCashMerchantApp(repository: repo));
  await tester.enterText(find.byKey(const Key('merchant-email')), 'wasim@yallacash.app');
  await tester.enterText(find.byKey(const Key('merchant-password')), '123456');
  await tester.tap(find.byKey(const Key('merchant-login')));
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() {
    merchantFileSaver = (_) async => null;
  });

  testWidgets('flag off keeps the classic dashboard without team tiles', (tester) async {
    final repo = _Repo(_routes(teams: false));
    await _signIn(tester, repo);

    expect(find.textContaining('العمولة المستحقة'), findsOneWidget);
    expect(find.byKey(const Key('team-tile-export')), findsNothing);
    expect(repo.calls, isNot(contains('GET /merchant/notifications')));
  });

  testWidgets('older server without the features endpoint keeps the classic dashboard', (tester) async {
    final repo = _Repo({});
    await _signIn(tester, repo);

    expect(find.textContaining('العمولة المستحقة'), findsOneWidget);
    expect(find.byKey(const Key('team-tile-members')), findsNothing);
  });

  testWidgets('owner sees team tiles with the unread badge', (tester) async {
    final repo = _Repo(_routes(unread: 2));
    await _signIn(tester, repo);

    for (final key in ['members', 'report', 'settlements', 'inbox', 'export']) {
      expect(find.byKey(Key('team-tile-$key')), findsOneWidget, reason: key);
    }
    expect(find.text('2'), findsOneWidget);
    expect(find.byKey(const Key('own-scope-note')), findsNothing);
  });

  testWidgets('cashier sees only their own export and own-scope wording', (tester) async {
    final repo = _Repo(_routes(), role: MerchantTeamRole.cashier);
    await _signIn(tester, repo);

    expect(find.byKey(const Key('team-tile-export')), findsOneWidget);
    expect(find.text('تصدير عملياتي'), findsOneWidget);
    for (final key in ['members', 'report', 'settlements', 'inbox']) {
      expect(find.byKey(Key('team-tile-$key')), findsNothing, reason: key);
    }
    expect(find.byKey(const Key('own-scope-note')), findsOneWidget);
    expect(find.textContaining('عمولة عملياتك'), findsOneWidget);
    // A cashier never loads the store inbox.
    expect(repo.calls, isNot(contains('GET /merchant/notifications')));
  });

  testWidgets('settlement request is sent once and then shows as pending', (tester) async {
    final repo = _Repo(_routes());
    await _signIn(tester, repo);

    await tester.tap(find.byKey(const Key('team-tile-settlements')));
    await tester.pumpAndSettle();
    expect(find.text('15,000 ل.س'), findsWidgets);
    expect(find.textContaining('لا يعني أن المبلغ دُفع'), findsOneWidget);

    await tester.tap(find.byKey(const Key('request-settlement')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'نهاية الأسبوع');
    await tester.tap(find.byKey(const Key('settlement-request-send')));
    await tester.pumpAndSettle();

    expect(repo.calls.where((c) => c == 'POST /merchant/settlement-requests'), hasLength(1));
    expect(repo.bodies['POST /merchant/settlement-requests']?['note'], 'نهاية الأسبوع');
    expect(find.byKey(const Key('pending-request-note')), findsOneWidget);
    expect(find.byKey(const Key('request-settlement')), findsNothing);
    expect(find.byKey(const Key('my-request-r1')), findsOneWidget);
  });

  testWidgets('export downloads the server file and hands it to the saver', (tester) async {
    final saved = <DownloadedFile>[];
    merchantFileSaver = (file) async {
      saved.add(file);
      return 'Download/${file.fileName}';
    };
    final repo = _Repo(_routes(), role: MerchantTeamRole.employee);
    await _signIn(tester, repo);

    await tester.tap(find.byKey(const Key('team-tile-export')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('export-transactions')));
    await tester.pumpAndSettle();

    expect(repo.downloads, ['/merchant/transactions/export']);
    expect(saved, hasLength(1));
    expect(find.textContaining('حُفظ الملف في'), findsOneWidget);
  });

  testWidgets('a failed save on the device is reported honestly', (tester) async {
    merchantFileSaver = (_) async => null;
    final repo = _Repo(_routes());
    await _signIn(tester, repo);

    await tester.tap(find.byKey(const Key('team-tile-export')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('export-transactions')));
    await tester.pumpAndSettle();

    expect(find.text('تعذر حفظ الملف على هذا الجهاز.'), findsOneWidget);
  });
}
