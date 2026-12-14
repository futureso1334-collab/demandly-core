import 'package:dio/dio.dart';

import 'api_exception.dart';
import 'api_transport.dart';

/// Talks to the real backend at <baseUrl> (…/api/v1). JSON, snake_case.
class HttpTransport implements ApiTransport {
  HttpTransport(String baseUrl, {Dio? dio})
      : _dio = dio ??
            Dio(BaseOptions(
              baseUrl: baseUrl,
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 30),
              sendTimeout: const Duration(seconds: 30),
              contentType: 'application/json',
              responseType: ResponseType.json,
              validateStatus: (_) => true, // we map errors ourselves
            ));

  final Dio _dio;

  @override
  Future<Object?> send(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
    String? bearerToken,
    Map<String, String>? headers,
  }) async {
    try {
      final response = await _dio.request<Object?>(
        path,
        data: body,
        queryParameters: query,
        options: Options(
          method: method,
          headers: {
            if (bearerToken != null) 'Authorization': 'Bearer $bearerToken',
            ...?headers,
          },
        ),
      );
      final status = response.statusCode ?? 0;
      if (status >= 200 && status < 300) return response.data;
      throw ApiException.fromBody(response.data, status);
    } on DioException catch (e) {
      switch (e.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
        case DioExceptionType.connectionError:
          throw const ApiException('NETWORK', 'No connection');
        default:
          throw ApiException.fromBody(e.response?.data, e.response?.statusCode);
      }
    }
  }
}
