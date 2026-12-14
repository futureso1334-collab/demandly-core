/// The single seam between the app and the backend. The real API and the mock
/// both implement this, so switching is a configuration change only.
abstract class ApiTransport {
  /// Returns the decoded JSON body (usually a Map). Throws [ApiException].
  Future<Object?> send(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
    String? bearerToken,
    Map<String, String>? headers,
  });
}
