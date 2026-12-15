import 'package:flutter_test/flutter_test.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';

/// Serves canned platform responses and records every call.
class _PlatformRepo extends InMemoryYallaCashRepository {
  _PlatformRepo(super.store, this.routes, {this.forbidCustomers = false});

  final Map<String, Object? Function(Map<String, Object?>? query, Map<String, Object?>? body)> routes;
  final bool forbidCustomers;
  final calls = <String>[];

  @override
  Future<Object?> platformRequest(
    String method,
    String path, {
    Map<String, Object?>? query,
    Map<String, Object?>? body,
  }) async {
    calls.add('$method $path');
    final handler = routes['$method $path'];
    if (handler == null) {
      throw const YallaCashFailure(statusCode: 404, code: 'not_found', message: 'Not Found');
    }
    return handler(query, body);
  }

  @override
  Future<List<Customer>> listAdminCustomers() async {
    calls.add('listAdminCustomers');
    if (forbidCustomers) {
      throw const YallaCashFailure(statusCode: 403, code: 'forbidden', message: 'no');
    }
    return super.listAdminCustomers();
  }

  @override
  Future<List<MerchantSettlementSummary>> listSettlements({DateTime? periodStart, DateTime? periodEnd}) async {
    calls.add('listSettlements');
    return super.listSettlements(periodStart: periodStart, periodEnd: periodEnd);
  }
}

Map<String, Object?> _me(String role, List<String> permissions) => {
      'userId': 'u1',
      'displayName': 'Finance',
      'email': 'f@example.com',
      'staffRole': role,
      'roleLabel': 'مالية',
      'permissions': permissions,
      'isOwner': false,
    };

void main() {
  group('PlatformApi parsing', () {
    test('CRM segments, customers page and duplicates', () async {
      final repo = _PlatformRepo(YallaCashStore.demo(), {
        'GET /admin/crm/segments': (_, __) => {
              'thresholds': {'evaluationDays': 90, 'highFrequencyMinPurchases': 4, 'largePurchaseSyp': null},
              'period': {'from': '2026-09-01T00:00:00.000Z', 'to': '2026-12-01T00:00:00.000Z'},
              'totalCustomers': 7,
              'segments': [
                {'key': 'never', 'count': 3, 'purchaseCount': 0, 'purchaseAmountSyp': 0},
                {'key': 'low', 'count': 2, 'purchaseCount': 2, 'purchaseAmountSyp': '150000'},
                {'key': 'high', 'count': 2, 'purchaseCount': 9, 'purchaseAmountSyp': 900000},
              ],
              'declining': {'count': 1, 'purchaseCount': 1},
            },
        'GET /admin/crm/customers': (q, _) => {
              'total': 51,
              'page': q!['page'],
              'pageSize': q['pageSize'],
              'items': [
                {
                  'id': 'c1',
                  'name': 'سامر',
                  'phone': '+963900000001',
                  'segment': 'high',
                  'declining': true,
                  'totalAmountSyp': 900000,
                  'lastPurchaseAt': null,
                },
              ],
            },
        'GET /admin/crm/duplicates': (_, __) => {
              'items': [
                {
                  'reason': 'same_phone_digits',
                  'customers': [
                    {'id': 'a', 'name': 'x', 'purchaseCount': 1},
                    {'id': 'b', 'name': 'x', 'purchaseCount': 0},
                  ],
                },
              ],
            },
      });
      final api = PlatformApi(repo);

      final segments = await api.crmSegments();
      expect(segments.totalCustomers, 7);
      expect(segments.segments.map((s) => s.key), ['never', 'low', 'high']);
      expect(segments.segments[1].purchaseAmountSyp, 150000, reason: 'numeric strings are accepted');
      expect(segments.thresholds.largePurchaseSyp, isNull);
      expect(segments.withDeclining.last.key, 'declining');

      final page = await api.crmCustomers(segment: 'high', page: 3, pageSize: 25, q: '  ');
      expect(page.total, 51);
      expect(page.pageCount, 3);
      expect(page.items.single.declining, isTrue);
      expect(page.items.single.lastPurchaseAt, isNull);

      final dupes = await api.crmDuplicates();
      expect(dupes.single.customers, hasLength(2));
      expect(dupes.single.reasonLabel, contains('الهاتف'));
    });

    test('finance figures are taken as stored, never recalculated', () async {
      final repo = _PlatformRepo(YallaCashStore.demo(), {
        'GET /admin/finance/summary': (_, __) => {
              'from': null,
              'to': null,
              'transactionCount': 3,
              'salesSyp': 1000,
              // Deliberately inconsistent with any formula: shown as given.
              'commissionSyp': 77,
              'customerRewardsSyp': 11,
              'platformIncomeSyp': 66,
              'settlementsCompletedInRange': {'count': 1, 'commissionSyp': 50, 'salesSyp': 500},
              'outstandingReceivableSyp': 27,
            },
        'GET /admin/finance/reconciliation': (_, __) => {
              'checkedAt': '2026-12-15T10:00:00.000Z',
              'transactionsChecked': 3,
              'customersWithBalanceMismatch': 1,
              'transactionFormulaMismatches': 0,
              'transactionLedgerMismatches': 0,
              'settlementMismatches': 0,
              'doubleSettledStores': 0,
              'issues': [
                {'kind': 'BALANCE_MISMATCH', 'customerId': 'c1', 'details': {'stored': 5, 'ledger': 4}},
              ],
              'truncated': false,
              'totalIssues': 1,
            },
      });
      final api = PlatformApi(repo);
      final summary = await api.financeSummary();
      expect(summary.totals.commissionSyp, 77);
      expect(summary.totals.platformIncomeSyp, 66);
      expect(summary.outstandingReceivableSyp, 27);
      expect(summary.settlementsCompletedCount, 1);

      final rec = await api.reconciliation();
      expect(rec.isClean, isFalse);
      expect(rec.counts['BALANCE_MISMATCH'], 1);
      expect(financeKindLabel(rec.issues.single.kind), isNot('BALANCE_MISMATCH'));
    });

    test('campaign create sends audience, key and UTC schedule', () async {
      Map<String, Object?>? sent;
      final repo = _PlatformRepo(YallaCashStore.demo(), {
        'POST /admin/campaigns': (_, body) {
          sent = body;
          return {
            'id': 'k1',
            'title': body!['title'],
            'body': body['body'],
            'status': 'SCHEDULED',
            'audience': body['audience'],
            'audienceLabel': 'لم يشترِ أبداً',
            'recipientCount': 0,
            'delivered': 0,
            'opened': 0,
            'finished': false,
          };
        },
      });
      final campaign = await PlatformApi(repo).createCampaign(
        audience: const CampaignAudience.segments(['never', 'declining']),
        title: 'عرض',
        body: 'تفاصيل',
        idempotencyKey: 'abcdefghijklmnop',
        scheduledAt: DateTime.utc(2026, 12, 20, 9),
      );
      expect(sent!['audience'], {'kind': 'SEGMENTS', 'segments': ['never', 'declining']});
      expect(sent!['scheduledAt'], '2026-12-20T09:00:00.000Z');
      expect(campaign.canCancel, isTrue);
      expect(campaign.statusLabel, 'مجدولة');
    });

    test('features: an older server without the route means everything off', () async {
      final repo = _PlatformRepo(YallaCashStore.demo(), {});
      final flags = await PlatformApi(repo).features();
      expect(flags.analytics, isFalse);
      expect(flags.merchantTeams, isFalse);
    });

    test('the demo repository reports platform features as not available', () async {
      final repo = InMemoryYallaCashRepository(YallaCashStore.demo());
      await expectLater(
        PlatformApi(repo).crmSegments(),
        throwsA(isA<YallaCashFailure>().having((f) => f.statusCode, 'statusCode', 501)),
      );
    });

    test('merchant team report and settlements', () async {
      final repo = _PlatformRepo(YallaCashStore.demo(), {
        'GET /merchant/team/report': (_, __) => {
              'items': [
                {
                  'accountId': 'a1',
                  'displayLabel': 'المالك',
                  'role': 'owner',
                  'current': {'transactionCount': 2, 'salesSyp': 2000, 'commissionSyp': 100},
                  'previous': {'transactionCount': 1, 'salesSyp': 500, 'commissionSyp': 25},
                },
              ],
              'totals': {
                'current': {'transactionCount': 2, 'salesSyp': 2000, 'commissionSyp': 100},
                'previous': {'transactionCount': 1, 'salesSyp': 500, 'commissionSyp': 25},
              },
            },
        'GET /merchant/settlements': (_, __) => {
              'outstanding': {'since': null, 'transactionCount': 4, 'salesSyp': 4000, 'commissionSyp': 200},
              'pendingRequest': {'id': 'r1', 'createdAt': '2026-12-14T10:00:00.000Z'},
              'items': [
                {'id': 's1', 'kind': 'cycle', 'status': 'settled', 'totalSalesSyp': 900, 'commissionDueSyp': 45},
              ],
            },
      });
      final api = PlatformApi(repo);
      final report = await api.teamReport(from: DateTime(2026, 12), to: DateTime(2026, 12, 15));
      expect(report.items.single.current.salesSyp, 2000);
      expect(report.current.salesSyp, report.items.fold<int>(0, (s, r) => s + r.current.salesSyp));
      final settlements = await api.merchantSettlements();
      expect(settlements.pendingRequestId, 'r1');
      expect(settlements.items.single.isSettled, isTrue);
      expect(settlements.items.single.commissionSyp, 45);
    });
  });

  group('AdminAppCubit with staff roles', () {
    test('loads only what the role may see; a restricted list never fails refresh', () async {
      final repo = _PlatformRepo(
        YallaCashStore.demo(),
        {'GET /admin/me': (_, __) => _me('FINANCE', ['dashboard.view', 'finance.view'])},
        forbidCustomers: true,
      );
      final cubit = AdminAppCubit(repo);
      addTearDown(cubit.close);
      await cubit.refresh();
      expect(cubit.state.status, LoadStatus.success);
      expect(cubit.state.failure, isNull);
      expect(repo.calls, isNot(contains('listAdminCustomers')));
      expect(repo.calls, contains('listSettlements'));
      expect(cubit.state.customers, isEmpty);
      expect(cubit.state.can(AdminPermissions.financeView), isTrue);
      expect(cubit.state.can(AdminPermissions.customersView), isFalse);
    });

    test('an older server without /admin/me keeps full access as before', () async {
      final repo = _PlatformRepo(YallaCashStore.demo(), {});
      final cubit = AdminAppCubit(repo);
      addTearDown(cubit.close);
      await cubit.refresh();
      expect(cubit.state.status, LoadStatus.success);
      expect(repo.calls, contains('listAdminCustomers'));
      expect(cubit.state.customers, isNotEmpty);
      expect(cubit.state.access!.isSuperAdmin, isTrue);
    });

    test('logout forgets the access of the previous staff member', () async {
      final repo = _PlatformRepo(
        YallaCashStore.demo(),
        {'GET /admin/me': (_, __) => _me('READ_ONLY', ['dashboard.view'])},
      );
      final cubit = AdminAppCubit(repo);
      addTearDown(cubit.close);
      await cubit.refresh();
      expect(cubit.state.access, isNotNull);
      await cubit.logout();
      expect(cubit.state.access, isNull);
      expect(cubit.state.can(AdminPermissions.dashboardView), isFalse);
    });
  });
}
