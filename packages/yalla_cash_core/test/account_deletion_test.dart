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
  group('remote contract', () {
    late List<http.Request> requests;
    late Object answer;
    late RemoteYallaCashRepository repository;

    setUp(() {
      requests = [];
      repository = RemoteYallaCashRepository(YallaCashApiClient(
        environment: YallaCashEnvironment(
            apiBaseUrl: Uri.parse('https://api.test/v1'),
            useRemoteBackend: true),
        tokenStore: _Tokens(),
        httpClient: MockClient((request) async {
          requests.add(request);
          return http.Response.bytes(utf8.encode(jsonEncode(answer)), 200,
              headers: {'content-type': 'application/json'});
        }),
      ));
    });

    test('the customer reads and sends their own request', () async {
      answer = {'status': 'NONE', 'requestedAt': null};
      final none = await repository.getAccountDeletionStatus();
      expect(none.requested, isFalse);
      expect(requests.last.method, 'GET');
      expect(requests.last.url.toString(),
          'https://api.test/v1/customer/account-deletion');

      answer = {
        'status': 'REQUESTED',
        'requestedAt': '2026-12-15T10:00:00.000Z'
      };
      final asked = await repository.requestAccountDeletion();
      expect(requests.last.method, 'POST');
      expect(asked.requested, isTrue);
      expect(asked.requestedAt, DateTime.utc(2026, 12, 15, 10));
    });

    test('the admin queue and the deletion, with the balance confirmation',
        () async {
      answer = {
        'items': [
          {
            'id': 'r1',
            'customerId': 'c1',
            'name': 'سارة',
            'phone': '+963991234567',
            'email': null,
            'pointsBalance': 120,
            'pendingCashRequests': 1,
            'pendingProductRedemptions': 0,
            'requestedAt': '2026-12-15T10:00:00.000Z',
          }
        ]
      };
      final [request] = await repository.listAccountDeletionRequests();
      expect(requests.last.url.path, '/v1/admin/account-deletion-requests');
      expect(request.name, 'سارة');
      expect(request.pointsBalance, 120);
      expect(request.hasPendingRequests, isTrue);

      answer = {
        'customerId': 'c1',
        'mode': 'ANONYMISED',
        'pointsBalanceAtDeletion': 120,
        'firebaseAuth': 'FAILED',
      };
      final result =
          await repository.deleteCustomer('c1', confirmBalance: true);
      expect(requests.last.method, 'DELETE');
      expect(requests.last.url.path, '/v1/admin/customers/c1');
      expect(requests.last.url.queryParameters, {'confirmBalance': 'true'});
      expect(result.anonymised, isTrue);
      expect(result.pointsBalanceAtDeletion, 120);
      expect(result.needsManualFirebaseRemoval, isTrue);

      answer = {'mode': 'ERASED', 'firebaseAuth': 'NOT_APPLICABLE'};
      final erased = await repository.deleteCustomer('c2');
      expect(requests.last.url.query, isEmpty);
      expect(erased.anonymised, isFalse);
      expect(erased.needsManualFirebaseRemoval, isFalse);
    });
  });

  group('in memory', () {
    test('a request is kept once, listed, and carried out with confirmation',
        () async {
      final store = YallaCashStore.demo()..loginDemoCustomer();
      final repository = InMemoryYallaCashRepository(store);
      final customer = store.currentCustomer!;
      expect((await repository.getAccountDeletionStatus()).requested, isFalse);

      final first = await repository.requestAccountDeletion();
      final again = await repository.requestAccountDeletion();
      expect(again.requestedAt, first.requestedAt);
      final [listed] = await repository.listAccountDeletionRequests();
      expect(listed.customerId, customer.id);

      if (customer.pointsBalance > 0) {
        await expectLater(repository.deleteCustomer(customer.id),
            throwsA(isA<YallaCashFailure>()));
      }
      final result =
          await repository.deleteCustomer(customer.id, confirmBalance: true);
      expect(result.pointsBalanceAtDeletion, customer.pointsBalance);
      expect(await repository.listAccountDeletionRequests(), isEmpty);
      expect(store.customers.any((c) => c.id == customer.id), isFalse);
    });
  });

  group('admin cubit', () {
    test('loads the queue and reports a refusal without deleting', () async {
      final store = YallaCashStore.demo()..loginDemoCustomer();
      final repository = InMemoryYallaCashRepository(store);
      final customer = store.currentCustomer!;
      await repository.requestAccountDeletion();
      final cubit = AdminAppCubit(repository);
      addTearDown(cubit.close);

      await cubit.refresh();
      expect(cubit.state.deletionRequests.single.customerId, customer.id);

      if (customer.pointsBalance > 0) {
        expect(await cubit.deleteCustomer(customer.id), isNull);
        expect(cubit.state.failure, isNotNull);
        expect(cubit.state.deletionRequests, hasLength(1));
      }

      final result =
          await cubit.deleteCustomer(customer.id, confirmBalance: true);
      expect(result, isNotNull);
      expect(cubit.state.deletionRequests, isEmpty);
      expect(cubit.state.customers.any((c) => c.id == customer.id), isFalse);
    });
  });
}
