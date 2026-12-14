import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';

class _Tokens implements AuthTokenStore {
  @override
  Future<void> clear() async {}

  @override
  Future<AuthTokens?> read() async => AuthTokens(
      accessToken: 'a', refreshToken: 'r', expiresAt: DateTime(2100));

  @override
  Future<void> write(AuthTokens tokens) async {}
}

void main() {
  group('remote contract (read-only GETs)', () {
    late List<http.Request> requests;
    late Object answer;
    late int status;
    late RemoteYallaCashRepository repository;

    setUp(() {
      requests = [];
      status = 200;
      repository = RemoteYallaCashRepository(YallaCashApiClient(
        environment: YallaCashEnvironment(
            apiBaseUrl: Uri.parse('https://api.test/v1'),
            useRemoteBackend: true),
        tokenStore: _Tokens(),
        httpClient: MockClient((request) async {
          requests.add(request);
          return http.Response.bytes(utf8.encode(jsonEncode(answer)), status,
              headers: {'content-type': 'application/json'});
        }),
      ));
    });

    test('reads the profile and keeps missing values missing', () async {
      answer = {
        'customer': {
          'id': 'c1',
          'name': 'سارة',
          'phone': '+963991234567',
          'email': null,
          'authMethod': 'google',
          'isActive': true,
          'deletedAt': null,
          'governorate': 'إدلب',
          'governorateName': 'إدلب',
          'cityId': 'city-1',
          'cityName': 'سرمدا',
          'createdAt': '2026-01-02T10:00:00.000Z',
        },
        'balance': {
          'points': 95,
          'cashValueSyp': 9500,
          'pointValueSyp': 100,
          'pointRemainderSyp': 12.5,
        },
        'lastActivity': {'at': '2026-12-01T08:00:00.000Z', 'source': 'session'},
        'purchases': {
          'count': 3,
          'totalAmountSyp': 180000,
          'totalPointsEarned': 90,
          'firstAt': '2026-02-01T00:00:00.000Z',
          'lastAt': '2026-11-01T00:00:00.000Z',
        },
        'points': {
          'earnedFromPurchases': 90,
          'shareReward': 0,
          'adminGranted': 20,
          'adminGrantCount': 1,
          'adminDeducted': 5,
          'adminDeductCount': 1,
          'redeemedCash': 10,
          'redeemedProducts': 0,
          'pointValueChanges': 0,
          'ledgerEntries': 6,
          'ledgerNet': 95,
          'ledgerMatchesBalance': true,
        },
        'stores': [
          {
            'storeId': 's1',
            'storeName': 'متجر أ',
            'transactionCount': 2,
            'totalAmountSyp': 150000,
            'pointsEarned': 75,
            'lastPurchaseAt': '2026-11-01T00:00:00.000Z',
          }
        ],
        'cashRequests': {
          'pending': 1,
          'settled': 1,
          'rejected': 0,
          'settledCashSyp': 1000
        },
        'productRedemptions': {'pending': 0, 'fulfilled': 0, 'rejected': 0},
        'deletionRequests': [
          {
            'id': 'd1',
            'status': 'REQUESTED',
            'source': 'IN_APP',
            'requestedAt': '2026-12-10T00:00:00.000Z',
            'completedAt': null,
          }
        ],
      };
      final profile = await repository.getAdminCustomerProfile('c1');

      expect(requests.single.method, 'GET');
      expect(requests.single.url.toString(),
          'https://api.test/v1/admin/customers/c1');
      expect(profile.email, isNull);
      expect(profile.authMethod, AuthMethod.gmail);
      expect(profile.cityName, 'سرمدا');
      expect(profile.balanceCashValueSyp, 9500);
      expect(profile.lastActivitySource, CustomerActivitySource.session);
      expect(profile.totalEarnedPoints, 90);
      expect(profile.totalRedeemedPoints, 10);
      expect(profile.stores.single.storeName, 'متجر أ');
      expect(profile.openDeletionRequest?.source, 'IN_APP');
    });

    test('an empty profile has no invented activity or dates', () async {
      answer = {
        'customer': {'id': 'c1', 'name': 'x', 'createdAt': '2026-01-01T00:00:00Z'},
        'balance': {'points': 0, 'cashValueSyp': null},
        'lastActivity': null,
        'purchases': {'count': 0, 'firstAt': null, 'lastAt': null},
        'points': {},
        'stores': [],
        'cashRequests': {},
        'productRedemptions': {},
        'deletionRequests': [],
      };
      final profile = await repository.getAdminCustomerProfile('c1');
      expect(profile.lastActivityAt, isNull);
      expect(profile.lastActivitySource, isNull);
      expect(profile.balanceCashValueSyp, isNull);
      expect(profile.firstPurchaseAt, isNull);
      expect(profile.openDeletionRequest, isNull);
    });

    test('pages purchases and ledger with date, store and type filters',
        () async {
      answer = {
        'items': [
          {
            'id': 't1',
            'storeId': 's1',
            'storeName': 'متجر أ',
            'amountSyp': 10000,
            'customerPointsEarned': 5,
            'customerShareSyp': 500,
            'createdAt': '2026-11-01T00:00:00.000Z',
          }
        ],
        'nextCursor': 'abc',
      };
      final range = HistoryRange(
          from: DateTime.utc(2026, 11, 1), to: DateTime.utc(2026, 12, 1));
      final page = await repository.listCustomerPurchases('c1',
          cursor: 'prev', limit: 50, range: range, storeId: 's1');
      expect(page.items.single.pointsEarned, 5);
      expect(page.hasMore, isTrue);
      final url = requests.last.url;
      expect(url.path, '/v1/admin/customers/c1/transactions');
      expect(url.queryParameters, {
        'cursor': 'prev',
        'limit': '50',
        'storeId': 's1',
        'from': '2026-11-01T00:00:00.000Z',
        'to': '2026-12-01T00:00:00.000Z',
      });

      answer = {
        'items': [
          {
            'id': 'e1',
            'type': 'ADMIN_GRANT',
            'pointsDelta': 20,
            'balanceAfter': 40,
            'note': 'تعويض',
            'storeName': null,
            'createdAt': '2026-11-02T00:00:00.000Z',
          }
        ],
        'nextCursor': null,
      };
      final ledger = await repository.listCustomerPointsLedger('c1',
          kinds: [PointsEntryKind.adminGrant, PointsEntryKind.adminDeduct]);
      expect(requests.last.url.path, '/v1/admin/customers/c1/points-ledger');
      expect(requests.last.url.queryParameters,
          {'limit': '25', 'type': 'ADMIN_GRANT,ADMIN_DEDUCT'});
      expect(ledger.items.single.kind, PointsEntryKind.adminGrant);
      expect(ledger.items.single.note, 'تعويض');
      expect(ledger.hasMore, isFalse);
      expect(requests.every((r) => r.method == 'GET'), isTrue);
    });

    test('a server without the endpoint reports a 404 failure', () async {
      status = 404;
      answer = {'statusCode': 404, 'message': 'Cannot GET /admin/customers/c1'};
      await expectLater(
        repository.getAdminCustomerProfile('c1'),
        throwsA(isA<YallaCashFailure>()
            .having((f) => f.statusCode, 'statusCode', 404)),
      );
    });
  });

  group('in-memory (tests only)', () {
    test('profile, purchases and ledger agree with the store', () async {
      final store = YallaCashStore.demo();
      final repository = InMemoryYallaCashRepository(store);
      final customer = store.customers.first;
      await repository.grantCustomerPoints(
          customerId: customer.id, points: 7, note: 'هدية');

      final profile = await repository.getAdminCustomerProfile(customer.id);
      final purchases = await repository.listCustomerPurchases(customer.id,
          limit: 1000);
      final adjustments = await repository.listCustomerPointsLedger(
          customer.id,
          kinds: [PointsEntryKind.adminGrant]);

      expect(profile.purchaseCount, purchases.items.length);
      expect(profile.totalPurchasesSyp,
          purchases.items.fold<int>(0, (s, t) => s + t.amountSyp));
      expect(profile.adminGrantedPoints, 7);
      expect(adjustments.items.single.note, 'هدية');
    });
  });
}
