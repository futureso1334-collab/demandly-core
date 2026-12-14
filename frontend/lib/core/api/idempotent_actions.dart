import 'api_client.dart';
import 'idempotency_keys.dart';

/// Contract-specific writes that require Idempotency-Key. The caller supplies
/// a stable actionId and retains it until success; retries reuse the same key.
class IdempotentActions {
  IdempotentActions(this._api, this._keys);
  final ApiClient _api;
  final IdempotencyKeys _keys;

  Future<Map<String,dynamic>> dispatch({required String actionId, required String retailerId, required List<String> qrCodes}) =>
      _run(actionId, '/admin/dispatch', {'retailer_id':retailerId,'qr_codes':qrCodes});
  Future<Map<String,dynamic>> receive({required String actionId, required List<String> qrCodes}) =>
      _run(actionId, '/stock/receive', {'qr_codes':qrCodes});
  Future<Map<String,dynamic>> createBatch({required String actionId, required String productId, required Map<String,dynamic> body}) =>
      _run(actionId, '/products/$productId/batches', body);
  Future<Map<String,dynamic>> settle({required String actionId, required int amountPaise}) =>
      _run(actionId, '/settlements', {'amount_paise':amountPaise});

  Future<Map<String,dynamic>> _run(String actionId,String path,Object body) async {
    final key=await _keys.keyFor(actionId);
    final result=await _api.post(path,body:body,idempotencyKey:key);
    await _keys.complete(actionId);
    return result;
  }
}
