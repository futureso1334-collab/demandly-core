import 'api_exception.dart';
import 'api_transport.dart';
import 'token_store.dart';

/// The one API client used by every repository. It attaches the bearer token
/// from secure storage and never accepts brand_id / retailer_id parameters:
/// the server derives identity from the token.
class ApiClient {
  ApiClient(this._transport, this._tokens, {this.onUnauthorized});

  final ApiTransport _transport;
  final TokenStore _tokens;

  /// Called after a 401 once the stored token has been cleared.
  final void Function()? onUnauthorized;

  Future<Map<String, dynamic>> get(String path,
          {Map<String, String>? query, bool auth = true}) =>
      _call('GET', path, query: query, auth: auth);

  Future<Map<String, dynamic>> post(String path,
          {Object? body, bool auth = true, String? idempotencyKey}) =>
      _call('POST', path, body: body, auth: auth, headers: {
        if (idempotencyKey != null) 'Idempotency-Key': idempotencyKey,
      });

  Future<Map<String, dynamic>> patch(String path,
          {Object? body, bool auth = true}) =>
      _call('PATCH', path, body: body, auth: auth);

  Future<Map<String, dynamic>> delete(String path, {bool auth = true}) =>
      _call('DELETE', path, auth: auth);

  Future<Map<String, dynamic>> _call(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
    required bool auth,
    Map<String, String>? headers,
  }) async {
    final token = auth ? await _tokens.read() : null;
    try {
      final result = await _transport.send(method, path,
          body: body, query: query, bearerToken: token, headers: headers);
      if (result is Map<String, dynamic>) return result;
      if (result is Map) return Map<String, dynamic>.from(result);
      return <String, dynamic>{};
    } on ApiException catch (e) {
      if (auth && token != null && e.isUnauthorized) {
        await _tokens.clear();
        onUnauthorized?.call();
      }
      rethrow;
    }
  }
}
