import 'package:demandly/core/api/api_client.dart';
import 'package:demandly/core/api/api_exception.dart';
import 'package:demandly/core/api/mock_transport.dart';
import 'package:demandly/core/api/token_store.dart';
import 'package:demandly/features/auth/data/app_user.dart';
import 'package:flutter_test/flutter_test.dart';

ApiClient _client(MemoryTokenStore tokens) =>
    ApiClient(MockTransport(latency: Duration.zero), tokens);

void main() {
  test('existing user: otp -> verify -> /me', () async {
    final tokens = MemoryTokenStore();
    final api = _client(tokens);
    await api.post('/auth/otp', body: {'phone': '+919000000001'}, auth: false);
    final v = await api.post('/auth/verify',
        body: {'phone': '+919000000001', 'otp': '123456'}, auth: false);
    expect(v['token'], isNotNull);
    await tokens.write(v['token'] as String);
    final me = await api.get('/me');
    final user = AppUser.fromJson(Map<String, dynamic>.from(me['user'] as Map));
    expect(user.role, UserRole.retailer);
    expect(user.status, UserStatus.approved);
  });

  test('wrong OTP gives INVALID_OTP', () async {
    final api = _client(MemoryTokenStore());
    expect(
      () => api.post('/auth/verify',
          body: {'phone': '+919000000001', 'otp': '000000'}, auth: false),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 'INVALID_OTP')),
    );
  });

  test('new phone gets a signup token, registers as pending', () async {
    final tokens = MemoryTokenStore();
    final api = _client(tokens);
    final v = await api.post('/auth/verify',
        body: {'phone': '+919111111111', 'otp': '123456'}, auth: false);
    expect(v['user'], isNull);
    final reg = await api.post('/auth/register',
        body: {
          'signup_token': v['signup_token'],
          'name': 'Test',
          'role': 'retailer',
          'language': 'te',
          'profile': {'shop_name': 'Shop', 'category': 'Kirana', 'address': 'Hyderabad', 'pincode': '500001'},
        },
        auth: false);
    final user = AppUser.fromJson(Map<String, dynamic>.from(reg['user'] as Map));
    expect(user.status, UserStatus.pending);
  });


  test('retailer can look up a QR unit and read its product MRP', () async {
    final tokens = MemoryTokenStore();
    final api = _client(tokens);
    await api.post('/auth/otp', body: {'phone': '+919000000001'}, auth: false);
    final verified = await api.post('/auth/verify', body: {'phone': '+919000000001', 'otp': '123456'}, auth: false);
    await tokens.write(verified['token'] as String);
    final unit = await api.get('/units/DEMO-QR-1');
    expect(unit['status'], 'at_retailer');
    expect((unit['product'] as Map)['mrp_paise'], 149900);
  });

  test('retailer can load settlement history and receive dispatched stock', () async {
    final tokens = MemoryTokenStore();
    final api = _client(tokens);
    await api.post('/auth/otp', body: {'phone': '+919000000001'}, auth: false);
    final verified = await api.post('/auth/verify', body: {'phone': '+919000000001', 'otp': '123456'}, auth: false);
    await tokens.write(verified['token'] as String);
    final history = await api.get('/settlements', query: {'limit':'50'});
    expect(history['items'], isA<List>());
    final received = await api.post('/stock/receive', body: {'qr_codes':['DEMO-QR-1']});
    expect(received['status'], 'at_retailer');
  });

  test('retailer mock tools cover history, returns, disputes, KYC, capacity, score, offers and reports', () async {
    final tokens = MemoryTokenStore();
    final api = _client(tokens);
    await api.post('/auth/otp', body: {'phone': '+919000000001'}, auth: false);
    final verified = await api.post('/auth/verify', body: {'phone': '+919000000001', 'otp': '123456'}, auth: false);
    await tokens.write(verified['token'] as String);
    expect((await api.get('/units/DEMO-QR-1/history'))['items'], isA<List>());
    expect((await api.get('/returns'))['items'], isA<List>());
    expect((await api.post('/returns', body: {'qr_code':'DEMO-QR-1','reason':'Damaged'}))['status'], 'requested');
    expect((await api.post('/disputes', body: {'qr_code':'DEMO-QR-1','reason':'Missing item'}))['status'], 'open');
    expect((await api.get('/disputes'))['items'], isA<List>());
    expect((await api.post('/retailer/kyc', body: {'document_type':'GSTIN','document_reference':'TEST'}))['status'], 'submitted');
    expect((await api.get('/retailer/capacity'))['shelf_capacity_units'], 80);
    expect((await api.post('/retailer/capacity', body: {'shelf_capacity_units':100}))['shelf_capacity_units'], 100);
    expect((await api.get('/retailer/score'))['trust_score'], 86);
    expect((await api.get('/promotions'))['items'], isA<List>());
    expect((await api.get('/reports/retailer'))['units_sold'], 18);
  });

  test('rate-limit phone returns OTP_RATE_LIMIT', () async {
    final api = _client(MemoryTokenStore());
    expect(
      () => api.post('/auth/otp', body: {'phone': '+919000000099'}, auth: false),
      throwsA(isA<ApiException>()
          .having((e) => e.code, 'code', 'OTP_RATE_LIMIT')),
    );
  });

  test('/me with a bad token clears it and reports UNAUTHORIZED', () async {
    final tokens = MemoryTokenStore();
    await tokens.write('garbage');
    var signedOut = false;
    final api = ApiClient(MockTransport(latency: Duration.zero), tokens,
        onUnauthorized: () => signedOut = true);
    await expectLater(api.get('/me'), throwsA(isA<ApiException>()));
    expect(await tokens.read(), isNull);
    expect(signedOut, isTrue);
  });
}
