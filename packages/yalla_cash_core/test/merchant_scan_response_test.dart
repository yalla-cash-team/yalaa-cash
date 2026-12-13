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

/// The Merchant app in the field runs this code. The backend now answers a QR
/// scan with only what the scan screen shows, so these tests feed the new
/// answer (and the unchanged invoice answer) through the real client.
void main() {
  late List<http.Request> requests;
  late Map<String, Object?> answer;
  late RemoteYallaCashRepository repository;

  // Exactly the JSON POST /merchant/qr/resolve returns after the change.
  const minimalScan = {
    'id': '33333333-3333-4333-8333-333333333333',
    'name': 'سارة',
    'governorate': 'دمشق',
    'pointsBalance': 0,
    'createdAt': '1970-01-01T00:00:00.000Z',
  };

  setUp(() {
    requests = [];
    repository = RemoteYallaCashRepository(YallaCashApiClient(
      environment: YallaCashEnvironment(
          apiBaseUrl: Uri.parse('https://api.test'), useRemoteBackend: true),
      tokenStore: _Tokens(),
      httpClient: MockClient((request) async {
        requests.add(request);
        return http.Response.bytes(utf8.encode(jsonEncode(answer)), 200,
            headers: {'content-type': 'application/json'});
      }),
    ));
  });

  test('the installed client reads the minimal scan answer', () async {
    answer = {...minimalScan};
    final customer = await repository.resolveCustomerQr('qr-payload');
    expect(requests.single.url.path, '/merchant/qr/resolve');
    expect(customer.id, minimalScan['id']);
    expect(customer.name, 'سارة');
    expect(customer.governorate, 'دمشق');
    // Nothing else is known to the merchant's device.
    expect(customer.phone, isNull);
    expect(customer.governorateId, isNull);
    expect(customer.cityId, isNull);
  });

  test('the scan cubit shows the customer and keeps the sale flow going',
      () async {
    answer = {...minimalScan};
    final cubit = MerchantAppCubit(repository);
    addTearDown(cubit.close);
    await cubit.resolveQr('qr-payload');
    expect(cubit.state.failure, isNull);
    expect(cubit.state.scannedCustomer?.name, 'سارة');
    expect(cubit.state.scannedCustomer?.governorate, 'دمشق');
    expect(cubit.state.scannedCustomer?.phone, isNull);
  });

  test('the invoice answer is unchanged and still parses', () async {
    answer = {
      'id': 't1',
      'storeId': 's1',
      'storeName': 'متجر',
      'customerId': minimalScan['id'],
      'customerName': '',
      'amountSyp': 100000,
      'commissionRateSnapshot': 0.05,
      'commissionAmountSyp': 5000,
      'platformRevenueSyp': 2500,
      'customerShareSyp': 2500,
      'pointValueSypSnapshot': 100,
      'customerPointsEarned': 25,
      'createdAt': '2026-12-14T10:00:00.000Z',
    };
    final transaction = await repository.registerInvoice(
        customerQrPayload: 'qr-payload',
        amountSyp: 100000,
        idempotencyKey: 'key-1');
    expect(requests.single.url.path, '/merchant/invoices');
    expect(transaction.customerId, minimalScan['id']);
    expect(transaction.amountSyp, 100000);
  });

  test('an older, fuller scan answer still parses (rollback safe)', () async {
    answer = {
      ...minimalScan,
      'phone': '+963900000001',
      'authMethod': 'google',
      'governorateId': 'g1',
      'cityId': 'c1',
      'pointsBalance': 1500,
      'createdAt': '2026-01-01T00:00:00.000Z',
    };
    final customer = await repository.resolveCustomerQr('qr-payload');
    expect(customer.name, 'سارة');
    expect(customer.pointsBalance, 1500);
  });
}
