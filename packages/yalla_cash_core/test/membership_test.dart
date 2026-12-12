import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';

/// The exact JSON shape returned by the backend's GET /customer/loyalty/status.
Map<String, Object?> statusJson() => {
      'enabled': true,
      'rulesVersion': 1,
      'evaluatedAt': '2026-12-12T12:00:00.000Z',
      'currentLevel': {
        'key': 'SILVER',
        'rank': 1,
        'nameAr': 'فضي',
        'benefits': ['أولوية في العروض'],
      },
      'levelSince': '2026-12-01T09:00:00.000Z',
      'nextLevel': {'key': 'GOLD', 'rank': 2, 'nameAr': 'ذهبي'},
      'progress': {
        'levelKey': 'GOLD',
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
          'current': 2,
          'remaining': 2,
          'percent': 50
        },
        'percent': 48,
        'limitingMeasure': 'valueSyp',
      },
      'metrics': {
        'purchaseCount': 4,
        'purchaseValueSyp': 24000,
        'activeWeeks': 2,
        'ignoredSmallInvoices': 3,
      },
      'window': {
        'startDate': '2026-09-14',
        'endDate': '2026-12-12',
        'windowDays': 90,
        'activityBlockDays': 7,
        'activityBlockCount': 13,
        'countsFrom': '2026-09-30T21:00:00.000Z',
      },
      'eligibleAmountAboveSyp': 100,
      'oldestEligibleLeavesAt': '2027-03-01T22:00:00.000Z',
      'daysUntilOldestEligibleLeaves': 81,
    };

class _Tokens implements AuthTokenStore {
  AuthTokens? t;
  @override
  Future<void> clear() async => t = null;
  @override
  Future<AuthTokens?> read() async => t;
  @override
  Future<void> write(AuthTokens tokens) async => t = tokens;
}

class _Repo extends InMemoryYallaCashRepository {
  _Repo(super.store);

  MembershipStatus status = MembershipStatus.disabled;
  Object? error;
  var rulesCalls = 0;

  @override
  Future<MembershipStatus> getMembershipStatus() async {
    if (error != null) throw error!;
    return status;
  }

  @override
  Future<MembershipRulesInfo> getMembershipRules() async {
    rulesCalls++;
    return const MembershipRulesInfo(
        enabled: true, windowDays: 90, eligibleAmountAboveSyp: 100);
  }
}

void main() {
  group('parsing', () {
    test('parses the full status', () {
      final s = MembershipStatus.fromJson(statusJson());
      expect(s.enabled, isTrue);
      expect(s.currentLevel,
          const MembershipLevel(key: 'SILVER', rank: 1, nameAr: 'فضي'));
      expect(s.benefits, ['أولوية في العروض']);
      expect(s.nextLevel!.nameAr, 'ذهبي');
      expect(s.progress!.purchases.remaining, 4);
      expect(s.progress!.valueSyp.remaining, 26000);
      expect(s.progress!.activeWeeks.required, 4);
      expect(s.progress!.percent, 48);
      expect(s.ignoredSmallInvoices, 3);
      expect(s.windowDays, 90);
      expect(s.activityBlockCount, 13);
      expect(s.eligibleAmountAboveSyp, 100);
      expect(s.daysUntilOldestEligibleLeaves, 81);
      expect(s.levelSince, DateTime.utc(2026, 12, 1, 9));
    });

    test('no level yet, and the top level (no next level)', () {
      final none = MembershipStatus.fromJson(
          {...statusJson(), 'currentLevel': null, 'levelSince': null});
      expect(none.currentLevel, isNull);
      expect(none.benefits, isEmpty);
      final top = MembershipStatus.fromJson(
          {...statusJson(), 'nextLevel': null, 'progress': null});
      expect(top.nextLevel, isNull);
      expect(top.progress, isNull);
    });

    test('membership start date: present, or null before the first purchase', () {
      final started = MembershipStatus.fromJson(
          {...statusJson(), 'membershipStartDate': '2026-05-26'});
      expect(started.membershipStartDate, '2026-05-26');
      final waiting = MembershipStatus.fromJson(
          {...statusJson(), 'membershipStartDate': null});
      expect(waiting.membershipStartDate, isNull);
      expect(waiting, isNot(started));
    });

    test('disabled program and malformed responses', () {
      expect(MembershipStatus.fromJson({'enabled': false}),
          MembershipStatus.disabled);
      expect(() => MembershipStatus.fromJson({'enabled': true}),
          throwsA(isA<YallaCashFailure>()));
      expect(
        () => MembershipStatus.fromJson({
          ...statusJson(),
          'metrics': {'purchaseCount': 'x'}
        }),
        throwsA(isA<YallaCashFailure>()),
      );
    });

    test('rules and history', () {
      final rules = MembershipRulesInfo.fromJson({
        'enabled': true,
        'windowDays': 90,
        'eligibleAmountAboveSyp': 100,
        'levels': [
          {
            'key': 'SILVER',
            'rank': 1,
            'nameAr': 'فضي',
            'minPurchaseCount': 4,
            'minActiveWeeks': 2,
            'minPurchaseValueSyp': 20000,
            'benefits': []
          },
        ],
      });
      expect(rules.levels.single.minPurchaseValueSyp, 20000);
      final history = membershipHistoryFromJson({
        'enabled': true,
        'items': [
          {
            'id': 'h1',
            'fromLevel': null,
            'toLevel': {'key': 'SILVER', 'rank': 1, 'nameAr': 'فضي'},
            'direction': 'UP',
            'reason': 'EVALUATION',
            'createdAt': '2026-12-01T09:00:00.000Z'
          },
        ],
      });
      expect(history.single.upgrade, isTrue);
      expect(history.single.fromLevel, isNull);
      expect(
          membershipHistoryFromJson({'enabled': false, 'items': []}), isEmpty);
    });
  });

  test('remote repository calls the customer endpoints with the token only',
      () async {
    final paths = <String>[];
    final client = YallaCashApiClient(
      environment: YallaCashEnvironment(
          apiBaseUrl: Uri.parse('https://api.test'), useRemoteBackend: true),
      tokenStore: _Tokens(),
      httpClient: MockClient((request) async {
        paths.add(
            '${request.method} ${request.url.path}${request.url.query.isEmpty ? '' : '?${request.url.query}'}');
        expect(request.headers['authorization'], 'Bearer customer-access');
        final body = switch (request.url.path) {
          '/customer/loyalty/status' => statusJson(),
          '/customer/loyalty/rules' => {'enabled': false},
          _ => {'enabled': true, 'items': []},
        };
        return http.Response(jsonEncode(body), 200,
            headers: {'content-type': 'application/json'});
      }),
    );
    await client.saveTokens(AuthTokens(
        accessToken: 'customer-access',
        refreshToken: 'r',
        expiresAt: DateTime.utc(2030)));
    final repository = RemoteYallaCashRepository(client);
    expect(
        (await repository.getMembershipStatus()).currentLevel!.key, 'SILVER');
    expect((await repository.getMembershipRules()).enabled, isFalse);
    expect(await repository.getMembershipHistory(), isEmpty);
    expect(paths, [
      'GET /customer/loyalty/status',
      'GET /customer/loyalty/rules',
      'GET /customer/loyalty/history'
    ]);
  });

  group('cubit', () {
    late YallaCashStore store;
    setUp(() {
      store = YallaCashStore.demo()..loginDemoCustomer();
    });

    test('in-memory demo never fabricates membership data', () async {
      final repo = InMemoryYallaCashRepository(store);
      expect(await repo.getMembershipStatus(), MembershipStatus.disabled);
      expect(await repo.getMembershipHistory(), isEmpty);
    });

    test('disabled program: ready without loading rules or history', () async {
      final repo = _Repo(store);
      final cubit = MembershipCubit(repo);
      await cubit.load();
      expect(cubit.state.load, MembershipLoad.ready);
      expect(cubit.state.status, MembershipStatus.disabled);
      expect(repo.rulesCalls, 0);
      await cubit.close();
    });

    test(
        'enabled: loads status, rules and history; failures keep the last data',
        () async {
      final repo = _Repo(store)
        ..status = MembershipStatus.fromJson(statusJson());
      final cubit = MembershipCubit(repo);
      await cubit.load();
      expect(cubit.state.load, MembershipLoad.ready);
      expect(cubit.state.status!.currentLevel!.key, 'SILVER');
      expect(cubit.state.rules!.enabled, isTrue);

      repo.error =
          const YallaCashFailure(code: 'network_error', message: 'offline');
      await cubit.load();
      expect(cubit.state.load, MembershipLoad.failure);
      expect(cubit.state.failure!.code, 'network_error');
      expect(cubit.state.status!.currentLevel!.key, 'SILVER');
      await cubit.close();
    });
  });
}
