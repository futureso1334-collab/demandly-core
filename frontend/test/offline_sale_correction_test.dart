import 'dart:convert';

import 'package:demandly/core/api/api_client.dart';
import 'package:demandly/core/api/mock_transport.dart';
import 'package:demandly/core/api/token_store.dart';
import 'package:demandly/features/retailer/data/offline_sale_queue.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('correcting a rejected sale preserves original and creates a new id', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final api = ApiClient(MockTransport(latency: Duration.zero), MemoryTokenStore());
    final queue = OfflineSaleQueue(prefs, api);
    final original = await queue.enqueue(qrCode: 'QR-REJECTED', pricePaise: 149900,
        soldAt: DateTime.utc(2026, 12, 10, 9));
    final entries = queue.all;
    entries[0] = {...entries[0], 'status': 'rejected', 'error': 'BAD_PRICE'};
    await prefs.setString(OfflineSaleQueue.storageKey, jsonEncode(entries));
    final before = queue.all.first['payload'] as Map;

    await queue.createCorrectedSale(rejectedIndex: 0, pricePaise: 129900);
    final after = queue.all;
    expect(after.first['status'], 'rejected');
    expect(after.first['payload'], before);
    expect(after.last['status'], 'pending');
    expect((after.last['payload'] as Map)['client_sale_id'], isNot((original['payload'] as Map)['client_sale_id']));
    expect((after.last['payload'] as Map)['sold_at'], (before)['sold_at']);
  });
}

