import 'package:flutter_test/flutter_test.dart';
import 'package:demandly/core/api/mock_transport.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('brand catalog and idempotent batch creation follow documented shapes', () async {
    final api = MockTransport(latency: Duration.zero);
    await api.send('POST', '/auth/otp', body: {'phone': '+919000000002'});
    final auth = await api.send('POST', '/auth/verify', body: {'phone': '+919000000002', 'otp': '123456'}) as Map;
    final token = auth['token'] as String;
    final catalog = await api.send('GET', '/products', bearerToken: token) as Map;
    expect((catalog['items'] as List).isNotEmpty, isTrue);
    final created = await api.send('POST', '/products', bearerToken: token, body: {
      'sku':'TEST-01','name':'Test product','mrp_paise':1000,
      'retailer_margin_bps':1000,'platform_fee_bps':500,
    }) as Map;
    final path = '/products/${created['id']}/batches';
    final body = {'batch_no':'TEST-BATCH-01','mfg_date':'2026-12-10','quantity':3};
    final first = await api.send('POST', path, bearerToken: token, body: body, headers: {'Idempotency-Key':'batch-key-1'}) as Map;
    final retry = await api.send('POST', path, bearerToken: token, body: body, headers: {'Idempotency-Key':'batch-key-1'}) as Map;
    expect(first['qr_codes'], hasLength(3));
    expect(retry['qr_codes'], first['qr_codes']);
  });
}
