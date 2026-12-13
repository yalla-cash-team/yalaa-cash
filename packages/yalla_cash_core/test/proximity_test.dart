import 'dart:convert';
import 'dart:typed_data';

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

const _bannerJson = {
  'isActive': true,
  'title': 'عنوان',
  'description': 'وصف',
  'buttonLabel': 'فعّل',
  'imageUrl': '/proximity-alerts/banner/image?v=2',
  'hiddenReason': null,
};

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

    test('the public configuration is asked without an account', () async {
      answer = {'enabled': true, 'banner': _bannerJson, 'stores': []};
      final config = await repository.getProximityConfig();
      expect(requests.single.url.toString(),
          'https://api.test/v1/proximity-alerts');
      expect(requests.single.headers.containsKey('authorization'), isFalse);
      expect(config.banner!.title, 'عنوان');
      expect(config.banner!.imageUrl,
          'https://api.test/v1/proximity-alerts/banner/image?v=2');
    });

    test('the text for several stores: read, save, back to the default',
        () async {
      answer = {
        'title': '{count} هون',
        'body': '{stores}',
        'isDefault': false,
        'defaults': {'title': 'x', 'body': 'y'},
      };
      final text = await repository.getProximityCombined();
      expect(text,
          const AdminProximityCombined(title: '{count} هون', body: '{stores}'));
      await repository.updateProximityCombined(text);
      expect(jsonDecode(requests.last.body),
          {'title': '{count} هون', 'body': '{stores}'});
      await repository.resetProximityCombined();
      expect(requests.map((r) => '${r.method} ${r.url.path}'), [
        'GET /v1/admin/proximity-combined',
        'PUT /v1/admin/proximity-combined',
        'DELETE /v1/admin/proximity-combined',
      ]);
    });

    test('a switched-off answer never carries a banner', () async {
      answer = {'enabled': false, 'banner': _bannerJson, 'stores': []};
      expect(await repository.getProximityConfig(), ProximityConfig.disabled);
    });

    test('admin calls send only the editable fields', () async {
      answer = _bannerJson;
      final banner = await repository.getProximityBanner();
      await repository.updateProximityBanner(banner);
      expect(requests.last.method, 'PUT');
      expect(requests.last.url.path, '/v1/admin/proximity-banner');
      expect(jsonDecode(requests.last.body), {
        'isActive': true,
        'title': 'عنوان',
        'description': 'وصف',
        'buttonLabel': 'فعّل',
      });
      await repository.removeProximityBannerImage();
      expect(requests.last.method, 'DELETE');

      answer = {'storeId': 's1', 'isEnabled': true, 'title': 't', 'body': 'b'};
      final alert = await repository.getStoreProximityAlert('s1');
      await repository.updateStoreProximityAlert(alert);
      expect(requests.last.url.path, '/v1/admin/stores/s1/proximity-alert');
      expect(jsonDecode(requests.last.body), {
        'isEnabled': true,
        'title': 't',
        'body': 'b',
        // Null removes the link to an offer.
        'offerId': null,
      });
    });
  });

  test('the demo backend follows the same rules', () async {
    final repository = InMemoryYallaCashRepository(YallaCashStore.demo());
    expect(await repository.getProximityConfig(), ProximityConfig.disabled);
    expect((await repository.getProximityBanner()).hiddenReason, 'inactive');

    await repository
        .updateDiscoverySettings(const DiscoverySettings(mapEnabled: true));
    expect((await repository.getProximityConfig()).banner, isNull);
    await repository.updateProximityBanner(const AdminProximityBanner(
        isActive: true, title: 't', description: 'd', buttonLabel: 'b'));
    await repository.setProximityBannerImage(StoreLogoUpload(
        bytes: Uint8List.fromList([1]), contentType: 'image/png'));
    final config = await repository.getProximityConfig();
    expect(config.banner!.title, 't');
    expect(config.banner!.imageUrl, isNotNull);

    final store = (await repository.listActiveStores()).first;
    final alert = StoreProximityAlert(
        storeId: store.id, isEnabled: true, title: 't', body: 'b');
    await expectLater(repository.updateStoreProximityAlert(alert),
        throwsA(isA<YallaCashFailure>()));
    await repository.setStoreCoordinates(
        store.id, const StoreCoordinates(35.93, 36.63));
    expect((await repository.updateStoreProximityAlert(alert)).hiddenReason,
        isNull);
  });

  group('text for several stores', () {
    const defaults = AdminProximityCombined.defaults;
    List<String> names(int n) => [for (var i = 1; i <= n; i++) 'محل $i'];

    test('renders exactly like the phone (ProximityRules.kt)', () {
      expect(renderProximityCombined(defaults, names(2)), (
        title: 'متجران بالقرب منك',
        body: 'محل 1، محل 2. اضغط لتشوف المتاجر والعروض القريبة.',
      ));
      const text = AdminProximityCombined(
          title: 'عروض في {count}', body: '{stores} — مرّ علينا ({count})');
      expect(renderProximityCombined(text, names(3)).title, 'عروض في 3 متاجر');
      expect(renderProximityCombined(text, names(6)).body,
          'محل 1، محل 2، محل 3، محل 4 وغيرها — مرّ علينا (6 متاجر)');
      expect(proximityCountLabel(11), '11 متجراً');
    });

    test('a store name is never read as a placeholder or pattern', () {
      expect(
          renderProximityCombined(defaults, [r'{count} $1 \n', '{stores}'])
              .body,
          r'{count} $1 \n، {stores}. اضغط لتشوف المتاجر والعروض القريبة.');
    });

    test('the same rules as the server', () {
      expect(proximityCombinedProblem(defaults.title, defaults.body), isNull);
      expect(proximityCombinedProblem('{stores}', 'نص'), isNull);
      for (final (title, body) in [
        ('{name} قريب', '{stores}'),
        ('{count}', '{ stores }'),
        ('{count}', '{stores} }'),
        ('عروض { قريبة', '{stores}'),
        ('{count} بالقرب منك', 'بدون أسماء'),
        ('x', '{stores}'),
        ('x' * 81, '{stores}'),
        ('{count}', '{stores}${'x' * 233}'),
      ]) {
        expect(proximityCombinedProblem(title, body), isNotNull,
            reason: '$title | $body');
      }
    });

    test('in memory: starts with the default, refuses what the server would',
        () async {
      final repository = InMemoryYallaCashRepository(YallaCashStore.demo());
      expect(await repository.getProximityCombined(), defaults);
      await expectLater(
          repository.updateProximityCombined(
              const AdminProximityCombined(title: '{x}', body: '{stores}')),
          throwsA(isA<YallaCashFailure>()));
      final saved = await repository.updateProximityCombined(
          const AdminProximityCombined(
              title: ' {count} \n هون ', body: '{stores}'));
      expect(saved.title, '{count} هون');
      expect(saved.isDefault, isFalse);
      expect(await repository.resetProximityCombined(), defaults);
    });
  });
}
