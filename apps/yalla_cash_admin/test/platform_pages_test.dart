import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:yalla_cash_admin/src/admin_app.dart';
import 'package:yalla_cash_admin/src/download/file_saver.dart';
import 'package:yalla_cash_admin/src/ui/admin_ui.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart' hide Banner;

typedef Handler = Object? Function(Map<String, Object?>? query, Map<String, Object?>? body);

/// The demo repository plus canned platform endpoints; records every call.
class _Repo extends InMemoryYallaCashRepository {
  _Repo(this.routes) : super(YallaCashStore.demo());

  final Map<String, Handler> routes;
  final calls = <(String, Map<String, Object?>?, Map<String, Object?>?)>[];
  final downloads = <String>[];

  @override
  Future<Object?> platformRequest(
    String method,
    String path, {
    Map<String, Object?>? query,
    Map<String, Object?>? body,
  }) async {
    calls.add(('$method $path', query, body));
    final handler = routes['$method $path'];
    if (handler == null) {
      throw const YallaCashFailure(statusCode: 404, code: 'not_found', message: 'Not Found');
    }
    return handler(query, body);
  }

  @override
  Future<DownloadedFile> platformDownload(String path, {Map<String, Object?>? query}) async {
    downloads.add('$path ${query?['report']}');
    return DownloadedFile(
      bytes: Uint8List.fromList([80, 75, 3, 4]),
      contentType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    );
  }

  List<(String, Map<String, Object?>?, Map<String, Object?>?)> called(String key) =>
      calls.where((c) => c.$1 == key).toList();
}

Map<String, Object?> _me(String role, List<String> permissions, {String id = 'me'}) => {
      'userId': id,
      'displayName': 'أنا',
      'email': 'me@example.com',
      'staffRole': role,
      'roleLabel': role,
      'permissions': permissions,
      'isOwner': false,
    };

Map<String, Object?> _segmentsJson() => {
      'thresholds': {
        'evaluationDays': 90,
        'highFrequencyMinPurchases': 4,
        'declineMinPreviousPurchases': 2,
        'declineDropPercent': 50,
      },
      'period': {'from': '2026-09-16T00:00:00.000Z', 'to': '2026-12-15T00:00:00.000Z'},
      'totalCustomers': 9,
      'segments': [
        {'key': 'never', 'count': 4, 'purchaseCount': 0, 'purchaseAmountSyp': 0},
        {'key': 'low', 'count': 3, 'purchaseCount': 5, 'purchaseAmountSyp': 250000},
        {'key': 'high', 'count': 2, 'purchaseCount': 12, 'purchaseAmountSyp': 1200000},
      ],
      'declining': {'count': 1, 'purchaseCount': 1, 'purchaseAmountSyp': 10000},
    };

Map<String, Object?> _campaignJson(String id, String status) => {
      'id': id,
      'title': 'عرض نهاية الأسبوع',
      'body': 'خصومات في المحلات المشاركة',
      'status': status,
      'audience': {'kind': 'SEGMENTS', 'segments': ['never']},
      'audienceLabel': 'لم يشترِ أبداً',
      'createdAt': '2026-12-15T08:00:00.000Z',
      'scheduledAt': status == 'SCHEDULED' ? '2026-12-20T09:00:00.000Z' : null,
      'recipientCount': 4,
      'pushAccepted': 3,
      'pushFailed': 1,
      'delivered': 4,
      'opened': 2,
      'finished': status != 'SCHEDULED',
      'openEvents': 1,
      'conversion': {
        'windowDays': 7,
        'method': 'purchase within the window after opening',
        'convertedCustomers': 1,
        'purchases': 2,
        'amountSyp': 30000,
        'recipientsWhoPurchased': 1,
      },
    };

Future<void> _pumpApp(WidgetTester tester, _Repo repo, String location) async {
  tester.view.physicalSize = const Size(1600, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(YallaCashAdminApp(repository: repo, skipLogin: true));
  await tester.pumpAndSettle();
  GoRouter.of(tester.element(find.byType(Scaffold).first)).go(location);
  await tester.pumpAndSettle();
}

void main() {
  group('staff roles in the shell', () {
    testWidgets('the menu shows only what the role may open; a hidden page says so', (tester) async {
      final repo = _Repo({
        'GET /admin/me': (_, __) => _me('FINANCE', ['dashboard.view', 'finance.view']),
        'GET /admin/finance/summary': (_, __) => {'transactionCount': 0},
        'GET /admin/finance/timeseries': (_, __) => {'items': []},
        'GET /admin/finance/stores': (_, __) => {'items': []},
        'GET /admin/finance/stores/monthly': (_, __) => {'months': [], 'items': []},
        'GET /admin/finance/settlements': (_, __) => {'total': 0, 'items': [], 'outstandingByStore': []},
      });
      await _pumpApp(tester, repo, '/finance');
      expect(find.text('التقارير المالية'), findsWidgets);
      expect(find.text('شرائح العملاء'), findsNothing);
      expect(find.text('فريق الإدارة'), findsNothing);
      expect(find.text('المستخدمون'), findsNothing);

      GoRouter.of(tester.element(find.byType(Scaffold).first)).go('/crm');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('admin-no-access')), findsOneWidget);
      expect(repo.called('GET /admin/crm/segments'), isEmpty);
    });

    testWidgets('the demo repository explains that the page needs the server', (tester) async {
      final repo = _Repo({});
      await _pumpApp(tester, repo, '/crm');
      expect(find.byKey(const Key('platform-unavailable')), findsWidgets);
    });
  });

  group('CRM', () {
    testWidgets('segments, filtered server-paged list and notify-segment', (tester) async {
      final repo = _Repo({
        'GET /admin/crm/segments': (_, __) => _segmentsJson(),
        'GET /admin/crm/customers': (q, _) => {
              'total': 60,
              'page': q!['page'],
              'pageSize': 25,
              'items': [
                {
                  'id': 'c-1',
                  'name': 'رنا',
                  'phone': '+963933000111',
                  'segment': q['segment'] ?? 'high',
                  'declining': false,
                  'totalCount': 7,
                  'totalAmountSyp': 700000,
                  'currentCount': 5,
                  'previousCount': 2,
                  'pointsBalance': 120,
                  'authMethod': 'phone',
                },
              ],
            },
        'GET /admin/campaigns': (_, __) => {'total': 0, 'page': 1, 'pageSize': 25, 'items': []},
      });
      await _pumpApp(tester, repo, '/crm');

      expect(find.byKey(const Key('segment-never')), findsOneWidget);
      expect(find.text('رنا'), findsOneWidget);
      expect(find.textContaining('صفحة 1 من 3'), findsOneWidget);

      await tester.tap(find.byKey(const Key('segment-never')));
      await tester.pumpAndSettle();
      expect(repo.called('GET /admin/crm/customers').last.$2!['segment'], 'never');

      await tester.tap(find.byKey(const Key('server-page-next')));
      await tester.pumpAndSettle();
      expect(repo.called('GET /admin/crm/customers').last.$2!['page'], 2);

      await tester.tap(find.byKey(const Key('notify-segment-never')));
      await tester.pumpAndSettle();
      expect(find.text('حملات الإشعارات'), findsWidgets);
      final chip = tester.widget<FilterChip>(find.byKey(const Key('campaign-segment-never')));
      expect(chip.selected, isTrue);
    });

    testWidgets('duplicates are a report only', (tester) async {
      final repo = _Repo({
        'GET /admin/crm/segments': (_, __) => _segmentsJson(),
        'GET /admin/crm/customers': (_, __) => {'total': 0, 'page': 1, 'pageSize': 25, 'items': []},
        'GET /admin/crm/duplicates': (_, __) => {
              'items': [
                {
                  'reason': 'same_phone_digits',
                  'customers': [
                    {'id': 'a', 'name': 'سامي', 'phone': '+963944111222', 'purchaseCount': 1},
                    {'id': 'b', 'name': 'سامي ك', 'phone': '0944111222', 'purchaseCount': 0},
                  ],
                },
              ],
            },
      });
      await _pumpApp(tester, repo, '/crm');
      await tester.tap(find.text('حسابات مكررة محتملة'));
      await tester.pumpAndSettle();
      expect(find.textContaining('لا يُدمج أي حساب'), findsOneWidget);
      expect(find.text('سامي ك'), findsOneWidget);
      expect(repo.calls.where((c) => !c.$1.startsWith('GET ')), isEmpty);
    });
  });

  group('campaigns', () {
    testWidgets('preview, confirm and send with one idempotency key', (tester) async {
      final repo = _Repo({
        'GET /admin/campaigns': (_, __) => {'total': 0, 'page': 1, 'pageSize': 25, 'items': []},
        'POST /admin/campaigns/preview': (_, __) => {'recipients': 4, 'withDevice': 3, 'label': 'كل العملاء'},
        'POST /admin/campaigns': (_, body) => _campaignJson('k1', 'PENDING'),
      });
      await _pumpApp(tester, repo, '/campaigns');

      await tester.enterText(find.byKey(const Key('campaign-title')), 'عرض الجمعة');
      await tester.enterText(find.byKey(const Key('campaign-body')), 'خصم في كل المحلات');
      await tester.pump();
      await tester.tap(find.byKey(const Key('campaign-preview-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('campaign-preview')), findsOneWidget);

      await tester.tap(find.byKey(const Key('campaign-send')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('admin-confirm-dialog')), findsOneWidget);
      expect(find.textContaining('24 ساعة'), findsOneWidget);
      await tester.tap(find.byKey(const Key('admin-confirm-ok')));
      await tester.pumpAndSettle();

      final sent = repo.called('POST /admin/campaigns').single.$3!;
      expect(sent['audience'], {'kind': 'ALL'});
      expect(sent['title'], 'عرض الجمعة');
      expect((sent['idempotencyKey']! as String).length, greaterThanOrEqualTo(16));
      expect(sent.containsKey('scheduledAt'), isFalse);
      expect(repo.called('GET /admin/campaigns').length, greaterThan(1), reason: 'history reloads');
    });

    testWidgets('detail shows statistics with the conversion method; a scheduled one can be cancelled',
        (tester) async {
      final repo = _Repo({
        'GET /admin/campaigns': (_, __) => {
              'total': 1,
              'page': 1,
              'pageSize': 25,
              'items': [_campaignJson('k9', 'SCHEDULED')],
            },
        'GET /admin/campaigns/k9': (_, __) => _campaignJson('k9', 'SCHEDULED'),
        'POST /admin/campaigns/k9/cancel': (_, __) => _campaignJson('k9', 'CANCELLED'),
      });
      await _pumpApp(tester, repo, '/campaigns');
      await tester.tap(find.byKey(const Key('campaign-k9')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('campaign-detail')), findsOneWidget);
      expect(find.textContaining('طريقة الاحتساب'), findsOneWidget);
      expect(find.textContaining('7 أيام'), findsOneWidget);

      await tester.tap(find.byKey(const Key('campaign-cancel')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('admin-confirm-ok')));
      await tester.pumpAndSettle();
      expect(repo.called('POST /admin/campaigns/k9/cancel'), hasLength(1));
      expect(find.byKey(const Key('campaign-detail')), findsNothing);
    });

    testWidgets('without the send permission there is no composer', (tester) async {
      final repo = _Repo({
        'GET /admin/me': (_, __) => _me('READ_ONLY', ['dashboard.view', 'notifications.view']),
        'GET /admin/campaigns': (_, __) => {'total': 0, 'page': 1, 'pageSize': 25, 'items': []},
      });
      await _pumpApp(tester, repo, '/campaigns');
      expect(find.byKey(const Key('campaign-send')), findsNothing);
      expect(find.byKey(const Key('campaign-history')), findsOneWidget);
    });
  });

  group('finance', () {
    testWidgets('figures are shown as stored and exports download XLSX', (tester) async {
      final saved = <String>[];
      final original = adminFileSaver;
      adminFileSaver = (bytes, name, type) async {
        saved.add(name);
        return true;
      };
      addTearDown(() => adminFileSaver = original);
      final repo = _Repo({
        'GET /admin/finance/summary': (_, __) => {
              'transactionCount': 3,
              'salesSyp': 123456,
              'commissionSyp': 9876,
              'customerRewardsSyp': 1111,
              'platformIncomeSyp': 8765,
              'settledCommissionSyp': 0,
              'settlementsCompletedInRange': {'count': 0},
              'outstandingReceivableSyp': 9876,
            },
        'GET /admin/finance/timeseries': (_, __) => {'items': []},
        'GET /admin/finance/stores': (_, __) => {
              'items': [
                {'rank': 1, 'storeId': 's1', 'storeName': 'محل الشام', 'isActive': true, 'salesSyp': 123456, 'commissionSyp': 9876},
              ],
            },
        'GET /admin/finance/stores/monthly': (_, __) => {'months': ['2026-11', '2026-12'], 'items': []},
        'GET /admin/finance/settlements': (_, __) => {'total': 0, 'items': [], 'outstandingByStore': []},
      });
      await _pumpApp(tester, repo, '/finance');
      expect(find.text('123,456 ل.س'), findsWidgets);
      expect(find.text('8,765 ل.س'), findsOneWidget);
      expect(find.text('محل الشام'), findsOneWidget);

      await tester.tap(find.byKey(const Key('finance-export')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('export-transactions')));
      await tester.pumpAndSettle();
      expect(repo.downloads.single, startsWith('/admin/finance/export transactions'));
      expect(saved.single, endsWith('.xlsx'));
      expect(repo.calls.where((c) => !c.$1.startsWith('GET ')), isEmpty, reason: 'reports change nothing');
    });

    testWidgets('alert review records a decision; reconciliation only reads', (tester) async {
      final repo = _Repo({
        'GET /admin/finance/alerts': (_, __) => {
              'total': 1,
              'page': 1,
              'pageSize': 50,
              'openByKind': {'DUPLICATE_PURCHASE': 1},
              'items': [
                {
                  'id': 'al1',
                  'kind': 'DUPLICATE_PURCHASE',
                  'severity': 'warning',
                  'status': 'OPEN',
                  'storeName': 'محل الشام',
                  'transactionIds': ['t1', 't2'],
                  'details': {'amountSyp': 5000},
                  'detectedAt': '2026-12-15T09:00:00.000Z',
                },
              ],
            },
        'PATCH /admin/finance/alerts/al1': (_, __) => {'id': 'al1', 'before': 'OPEN', 'after': 'CONFIRMED'},
        'GET /admin/finance/reconciliation': (_, __) => {
              'transactionsChecked': 10,
              'totalIssues': 0,
              'issues': [],
              'truncated': false,
            },
      });
      await _pumpApp(tester, repo, '/finance-review');
      await tester.tap(find.byKey(const Key('run-reconciliation')));
      await tester.pumpAndSettle();
      expect(find.textContaining('لا توجد فروقات'), findsOneWidget);

      await tester.tap(find.text('محل الشام'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('alert-note')), 'عملية مكررة فعلاً');
      await tester.tap(find.byKey(const Key('alert-confirm')));
      await tester.pumpAndSettle();
      final body = repo.called('PATCH /admin/finance/alerts/al1').single.$3!;
      expect(body, {'status': 'CONFIRMED', 'note': 'عملية مكررة فعلاً'});
    });

    testWidgets('a settlement request is answered without paying anything', (tester) async {
      final repo = _Repo({
        'GET /admin/settlement-requests': (_, __) => {
              'items': [
                {
                  'id': 'r1',
                  'storeId': 's1',
                  'storeName': 'محل الشام',
                  'requestedByLabel': 'المالك',
                  'status': 'pending',
                  'outstandingCountAtRequest': 4,
                  'outstandingCommissionSypAtRequest': 2000,
                  'createdAt': '2026-12-14T10:00:00.000Z',
                },
              ],
            },
        'PATCH /admin/settlement-requests/r1': (_, body) => {
              'id': 'r1',
              'storeId': 's1',
              'status': (body!['status']! as String).toLowerCase(),
            },
      });
      await _pumpApp(tester, repo, '/settlement-requests');
      expect(find.textContaining('لا تسجّل أي دفعة'), findsOneWidget);
      await tester.tap(find.byKey(const Key('request-resolve-r1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('admin-reason-confirm')));
      await tester.pumpAndSettle();
      expect(repo.called('PATCH /admin/settlement-requests/r1').single.$3!['status'], 'RESOLVED');
      expect(repo.calls.where((c) => c.$1.contains('settle') && c.$1.startsWith('POST')), isEmpty);
    });
  });

  group('staff and audit', () {
    testWidgets('the owner and I cannot be edited; a new member is created', (tester) async {
      final repo = _Repo({
        'GET /admin/me': (_, __) => {..._me('SUPER_ADMIN', AdminPermissions.all, id: 'me'), 'isOwner': false},
        'GET /admin/staff': (_, __) => [
              {'id': 'own', 'displayName': 'المالك', 'staffRole': 'SUPER_ADMIN', 'roleLabel': 'مدير عام', 'isOwner': true, 'isActive': true},
              {'id': 'me', 'displayName': 'أنا', 'staffRole': 'SUPER_ADMIN', 'roleLabel': 'مدير عام', 'isActive': true},
              {'id': 'f1', 'displayName': 'محاسب', 'staffRole': 'FINANCE', 'roleLabel': 'مالية', 'isActive': true},
            ],
        'GET /admin/staff/catalog': (_, __) => {
              'roles': [
                {'key': 'FINANCE', 'label': 'مالية', 'permissions': ['finance.view']},
                {'key': 'READ_ONLY', 'label': 'قراءة فقط', 'permissions': ['dashboard.view']},
              ],
              'permissions': [
                {'key': 'finance.view', 'label': 'عرض التقارير المالية'},
                {'key': 'audit.view', 'label': 'عرض سجل التدقيق'},
              ],
            },
        'POST /admin/staff': (_, body) => {'id': 'n1', 'displayName': body!['displayName'], 'staffRole': body['staffRole']},
      });
      await _pumpApp(tester, repo, '/staff');
      expect(find.byKey(const Key('staff-edit-own')), findsNothing);
      expect(find.byKey(const Key('staff-edit-me')), findsNothing);
      expect(find.byKey(const Key('staff-edit-f1')), findsOneWidget);

      await tester.tap(find.byKey(const Key('staff-add')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('staff-name')), 'دعم');
      await tester.enterText(find.byKey(const Key('staff-email')), 'support@example.com');
      await tester.enterText(find.byKey(const Key('staff-password')), 'a-long-password');
      await tester.pump();
      await tester.tap(find.byKey(const Key('staff-save')));
      await tester.pumpAndSettle();
      final body = repo.called('POST /admin/staff').single.$3!;
      expect(body['staffRole'], 'READ_ONLY');
      expect(body['email'], 'support@example.com');
    });

    testWidgets('audit entries show before and after values', (tester) async {
      final repo = _Repo({
        'GET /admin/audit-logs': (_, __) => {
              'total': 1,
              'page': 1,
              'pageSize': 50,
              'items': [
                {
                  'id': 'e1',
                  'actorName': 'المالك',
                  'actorRole': 'SUPER_ADMIN',
                  'action': 'store.update',
                  'entityType': 'store',
                  'entityId': '12345678-aaaa',
                  'before': {'isActive': true},
                  'after': {'isActive': false},
                  'reason': 'إغلاق مؤقت',
                  'result': 'SUCCESS',
                  'statusCode': 200,
                  'method': 'PATCH',
                  'path': '/admin/stores/12345678-aaaa',
                  'createdAt': '2026-12-15T10:00:00.000Z',
                },
              ],
            },
      });
      await _pumpApp(tester, repo, '/audit');
      await tester.tap(find.text('store.update'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('audit-entry')), findsOneWidget);
      expect(find.textContaining('"isActive": false'), findsOneWidget);
      expect(find.text('إغلاق مؤقت'), findsOneWidget);
    });
  });

  group('features', () {
    testWidgets('a flag is switched with a reason', (tester) async {
      final repo = _Repo({
        'GET /admin/features': (_, __) => {'analytics': false, 'storeRatings': false},
        'PATCH /admin/features': (_, body) => {'analytics': true, 'storeRatings': false},
        'GET /admin/analytics/summary': (_, __) => {'appOpens': 0, 'daily': []},
        'GET /admin/ratings': (_, __) => {'items': []},
      });
      await _pumpApp(tester, repo, '/features');
      expect(find.textContaining('لا توجد أحداث'), findsWidgets);
      await tester.tap(find.byKey(const Key('flag-analytics')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('admin-reason-field')), 'تجربة');
      await tester.tap(find.byKey(const Key('admin-reason-confirm')));
      await tester.pumpAndSettle();
      expect(repo.called('PATCH /admin/features').single.$3, {'analytics': true, 'reason': 'تجربة'});
    });

    testWidgets('active customers are marked as a lower bound when archived days are included', (tester) async {
      final repo = _Repo({
        'GET /admin/features': (_, __) => {'analytics': true},
        'GET /admin/analytics/summary': (_, __) =>
            {'appOpens': 12, 'activeCustomers': 4, 'activeCustomersExact': false, 'daily': []},
        'GET /admin/ratings': (_, __) => {'items': []},
      });
      await _pumpApp(tester, repo, '/features');
      expect(find.textContaining('حد أدنى'), findsOneWidget);
    });
  });

  testWidgets('customer notes: add with author and date', (tester) async {
    final notes = <Map<String, Object?>>[];
    final repo = _Repo({
      'GET /admin/customers/c1/notes': (_, __) => {'items': notes},
      'POST /admin/customers/c1/notes': (_, body) {
        final note = {
          'id': 'n${notes.length}',
          'authorName': 'المالك',
          'body': body!['body'],
          'createdAt': '2026-12-15T10:00:00.000Z',
        };
        notes.insert(0, note);
        return note;
      },
    });
    await tester.pumpWidget(MaterialApp(
      theme: adminTheme(Brightness.light),
      home: Scaffold(body: SingleChildScrollView(child: CustomerNotesTab(customerId: 'c1', repository: repo))),
    ));
    await tester.pumpAndSettle();
    expect(find.text('لا توجد ملاحظات'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('customer-note-body')), 'اتصل يطلب تصحيح الاسم');
    await tester.pump();
    await tester.tap(find.byKey(const Key('customer-note-add')));
    await tester.pumpAndSettle();
    expect(find.text('اتصل يطلب تصحيح الاسم'), findsOneWidget);
    expect(find.textContaining('المالك •'), findsOneWidget);
  });
}
