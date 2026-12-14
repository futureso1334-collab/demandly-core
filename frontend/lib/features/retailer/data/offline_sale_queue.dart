import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_exception.dart';

/// Durable outbox. A queued payload is immutable: retries resend the exact
/// qr_code, UUID, integer paise price and device timestamp originally saved.
class OfflineSaleQueue {
  OfflineSaleQueue(this._prefs, this._api);
  static const storageKey = 'retailer_offline_sales_v1';
  final SharedPreferences _prefs;
  final ApiClient _api;
  static const _uuid = Uuid();

  List<Map<String, dynamic>> get all {
    final raw = _prefs.getString(storageKey);
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List)
          .map((e) => Map<String, dynamic>.from(e as Map)).toList();
    } catch (_) { return []; }
  }

  Future<Map<String, dynamic>> enqueue({required String qrCode, required int pricePaise, DateTime? soldAt}) async {
    if (qrCode.trim().isEmpty || pricePaise < 1) {
      throw const ApiException('BAD_REQUEST', 'QR and positive price required');
    }
    final payload = <String, dynamic>{
      'qr_code': qrCode.trim(),
      'client_sale_id': _uuid.v4(),
      'price_paise': pricePaise,
      'sold_at': (soldAt ?? DateTime.now()).toUtc().toIso8601String(),
    };
    final entry = {'payload': payload, 'status': 'pending', 'error': null};
    await _save([...all, entry]);
    return entry;
  }


  /// Creates a corrected replacement for a rejected sale. The rejected
  /// payload is never edited; the replacement gets a fresh client_sale_id.
  Future<Map<String, dynamic>> createCorrectedSale({
    required int rejectedIndex,
    required int pricePaise,
  }) async {
    final entries = all;
    if (rejectedIndex < 0 || rejectedIndex >= entries.length ||
        entries[rejectedIndex]['status'] != 'rejected' || pricePaise < 1) {
      throw const ApiException('BAD_REQUEST', 'Cannot correct this sale');
    }
    final original = Map<String, dynamic>.from(entries[rejectedIndex]['payload'] as Map);
    final replacement = <String, dynamic>{
      'qr_code': original['qr_code'],
      'client_sale_id': _uuid.v4(),
      'price_paise': pricePaise,
      'sold_at': original['sold_at'],
    };
    final entry = {'payload': replacement, 'status': 'pending', 'error': null, 'corrected_from': original['client_sale_id']};
    await _save([...entries, entry]);
    return entry;
  }

  Future<void> sync() async {
    final entries = all;
    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      if (entry['status'] != 'pending') continue;
      try {
        await _api.post('/sales', body: entry['payload']);
        entries[i] = {...entry, 'status': 'synced', 'error': null};
        await _save(entries);
      } on ApiException catch (e) {
        if (e.isNetwork) return; // Keep pending and retry unchanged later.
        entries[i] = {...entry, 'status': 'rejected', 'error': e.code};
        await _save(entries);
      }
    }
  }

  Future<void> _save(List<Map<String, dynamic>> entries) =>
      _prefs.setString(storageKey, jsonEncode(entries));
}
