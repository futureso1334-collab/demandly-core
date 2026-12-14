/// Error shape from the contract: {"error":{"code":"...","message":"..."}}.
/// Client-side codes: NETWORK (no connection / timeout), UNKNOWN, UNAUTHORIZED.
class ApiException implements Exception {
  const ApiException(this.code, this.message, {this.statusCode});

  final String code;
  final String message;
  final int? statusCode;

  bool get isNetwork => code == 'NETWORK';
  bool get isUnauthorized => code == 'UNAUTHORIZED' || statusCode == 401;

  factory ApiException.fromBody(Object? body, int? statusCode) {
    if (body is Map && body['error'] is Map) {
      final e = body['error'] as Map;
      return ApiException(
        (e['code'] ?? 'UNKNOWN').toString(),
        (e['message'] ?? '').toString(),
        statusCode: statusCode,
      );
    }
    if (statusCode == 401) {
      return ApiException('UNAUTHORIZED', 'Unauthorized', statusCode: 401);
    }
    return ApiException('UNKNOWN', 'Request failed', statusCode: statusCode);
  }

  @override
  String toString() => 'ApiException($code, $message, $statusCode)';
}
