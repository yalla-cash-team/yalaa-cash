import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:yalla_cash_core/yalla_cash_core.dart';

/// A saved session survives everything except the server refusing it; signing
/// in never creates an account; contact numbers are normalized.

http.Response _json(Object body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status);

const _profile = {
  'id': 'c1',
  'name': 'زبون',
  'phone': null,
  'authMethod': 'google',
  'governorate': '',
  'pointsBalance': 40,
  'createdAt': '2026-01-01T00:00:00.000Z',
};

Map<String, Object?> _auth(Map<String, Object?> profile) => {
      'accessToken': 'new-access',
      'refreshToken': 'new-refresh',
      'expiresInSeconds': 900,
      'user': {'id': 'c1', 'role': 'customer'},
      'profile': profile,
    };

Future<(RemoteYallaCashRepository, InMemoryAuthTokenStore)> _repo(
  Future<http.Response> Function(http.Request) handler, {
  bool saved = true,
}) async {
  final store = InMemoryAuthTokenStore();
  if (saved) {
    await store.write(AuthTokens(
      accessToken: 'old-access',
      refreshToken: 'old-refresh',
      expiresAt: DateTime(2020),
    ));
  }
  return (
    RemoteYallaCashRepository(YallaCashApiClient(
      environment: YallaCashEnvironment(
        apiBaseUrl: Uri.parse('https://api.test'),
      ),
      tokenStore: store,
      httpClient: MockClient(handler),
    )),
    store,
  );
}

void main() {
  group('refresh', () {
    for (final (label, answer) in <(String, Future<http.Response> Function())>[
      ('no connection', () async => throw const SocketException('offline')),
      ('server restarting', () async => http.Response('<html>502</html>', 502)),
      ('rate limit', () async => _json({'message': 'Too many'}, 429)),
      ('captive portal', () async => http.Response('<html>wifi</html>', 200)),
    ]) {
      test('$label keeps the saved session', () async {
        final (repo, store) = await _repo((r) =>
            r.url.path == '/auth/refresh'
                ? answer()
                : Future.value(_json({'message': 'expired'}, 401)));
        final cubit = CustomerAppCubit(repo);
        addTearDown(cubit.close);
        await cubit.restoreSession();
        expect(cubit.state.status, LoadStatus.failure);
        expect(cubit.state.failure?.statusCode, isNot(401));
        expect((await store.read())?.refreshToken, 'old-refresh');
      });
    }

    test('a refused session is cleared and asks to sign in', () async {
      final (repo, store) =
          await _repo((r) async => _json({'message': 'invalid'}, 401));
      final cubit = CustomerAppCubit(repo);
      addTearDown(cubit.close);
      await cubit.restoreSession();
      expect(cubit.state, const CustomerAppState());
      expect(await store.read(), isNull);
    });
  });

  test('merchant without a saved session never waits for the server', () async {
    var requests = 0;
    final (repo, _) = await _repo((r) async {
      requests++;
      return _json({}, 500);
    }, saved: false);
    final cubit = MerchantAppCubit(repo);
    addTearDown(cubit.close);
    await cubit.restoreSession();
    expect(requests, 0);
    expect(cubit.state, const MerchantAppState());
  });

  group('sign-in of an existing customer', () {
    Future<(CustomerSignInOutcome, CustomerAppCubit, List<http.Request>)> login(
        http.Response answer,
        {bool phone = false}) async {
      final seen = <http.Request>[];
      final (repo, _) = await _repo((r) async {
        seen.add(r);
        return r.url.path.startsWith('/auth/') ? answer : _json({}, 500);
      }, saved: false);
      final cubit = CustomerAppCubit(repo);
      addTearDown(cubit.close);
      final outcome = phone
          ? await cubit.loginWithPhoneOtp(
              challengeId: 'x', phone: '0933123456', code: '123456')
          : await cubit.loginWithOAuth(
              provider: AuthMethod.gmail, firebaseIdToken: 'token');
      return (outcome, cubit, seen);
    }

    test('restores the account and sends no name', () async {
      final (outcome, cubit, seen) =
          await login(_json(_auth({..._profile, 'contactPhone': null})));
      expect(outcome, CustomerSignInOutcome.signedIn);
      expect(cubit.state.customer?.pointsBalance, 40);
      expect(cubit.state.customer?.needsContactPhone, isTrue);
      expect(seen.first.url.path, '/auth/customer/oauth/login');
      expect(jsonDecode(seen.first.body),
          {'provider': 'GOOGLE', 'firebaseIdToken': 'token'});
    });

    test('an older server never asks for a contact number', () async {
      final (_, cubit, _) = await login(_json(_auth(_profile)));
      expect(cubit.state.customer?.needsContactPhone, isFalse);
    });

    final noAccount = _json({
      'code': 'not_found',
      'message': 'none',
      'details': {'reason': 'account_not_found'},
    }, 404);
    for (final phone in [false, true]) {
      test('no account / old server / wrong code (phone: $phone)', () async {
        expect((await login(noAccount, phone: phone)).$1,
            CustomerSignInOutcome.noAccount);
        final old = phone
            ? _json({'message': 'name must be a string'}, 400)
            : _json({'message': 'Cannot POST'}, 404);
        expect((await login(old, phone: phone)).$1,
            CustomerSignInOutcome.notSupported);
        final (outcome, cubit, _) =
            await login(_json({'message': 'no'}, 401), phone: phone);
        expect(outcome, CustomerSignInOutcome.failed);
        expect(cubit.state.customer, isNull);
      });
    }
  });

  test('contact numbers are normalized like the server does', () {
    for (final (raw, expected) in const [
      ('0933123456', '+963933123456'),
      ('933 123 456', '+963933123456'),
      ('+963 0933-123-456', '+963933123456'),
      ('00963933123456', '+963933123456'),
      ('٠٩٣٣١٢٣٤٥٦', '+963933123456'),
      ('+49 151 23456789', '+4915123456789'),
      ('0112345678', null),
      ('12345678', null),
      ('+963112345678', null),
      ('', null),
    ]) {
      expect(normalizeContactPhone(raw), expected, reason: raw);
    }
    expect(whatsAppChatUri('+963933123456').toString(),
        'https://wa.me/963933123456');
  });
}
