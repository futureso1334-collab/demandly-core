import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/config/app_config.dart';
import '../../../core/providers.dart';

/// In-memory data is available only in explicit mock builds.
class BrandMockStore {
  BrandMockStore._();
  static final BrandMockStore instance = BrandMockStore._();
  final Map<String, List<Map<String, dynamic>>> lists = {};
  int _sequence = 1;

  List<Map<String, dynamic>> list(String key, List<Map<String, dynamic>> seed) =>
      lists.putIfAbsent(key, () => seed.map((e) => Map<String, dynamic>.from(e)).toList());

  Map<String, dynamic> add(String key, Map<String, dynamic> item) {
    final value = {'id': 'DEMO-${_sequence++}', ...item};
    (lists[key] ??= []).insert(0, value);
    return value;
  }
}

class BrandRepository {
  BrandRepository(this.ref);
  final WidgetRef ref;
  final store = BrandMockStore.instance;

  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, String>? query,
    Map<String, dynamic> mock = const {},
  }) async {
    _ensureDocumented('GET', path);
    try {
      return await ref.read(apiClientProvider).get(path, query: query);
    } on ApiException catch (e) {
      if (AppConfig.useMock && _missing(e)) return mock;
      rethrow;
    }
  }

  Future<Map<String, dynamic>> post(
    String path,
    Map<String, dynamic> body, {
    Map<String, dynamic> mock = const {},
  }) async {
    _ensureDocumented('POST', path);
    try {
      return await ref.read(apiClientProvider).post(path, body: body);
    } on ApiException catch (e) {
      if (AppConfig.useMock && _missing(e)) return mock;
      rethrow;
    }
  }

  Future<Map<String, dynamic>> patch(
    String path,
    Map<String, dynamic> body, {
    Map<String, dynamic> mock = const {},
  }) async {
    _ensureDocumented('PATCH', path);
    try {
      return await ref.read(apiClientProvider).patch(path, body: body);
    } on ApiException catch (e) {
      if (AppConfig.useMock && _missing(e)) return mock;
      rethrow;
    }
  }

  Future<Map<String, dynamic>> delete(String path) async {
    _ensureDocumented('DELETE', path);
    return ref.read(apiClientProvider).delete(path);
  }

  void _ensureDocumented(String method, String path) {
    final parts = path.split('/')..removeWhere((part) => part.isEmpty);
    final productItem = parts.length == 2 && parts.first == 'products';
    final batchPath = parts.length == 3 && parts[0] == 'products' && parts[2] == 'batches';
    final keyItem = parts.length == 2 && parts.first == 'api-keys';
    final supported =
        (path == '/brand/dashboard' && method == 'GET') ||
        (path == '/products' && (method == 'GET' || method == 'POST')) ||
        (productItem && method == 'PATCH') ||
        (batchPath && method == 'POST') ||
        (path == '/wallet' && method == 'GET') ||
        (path == '/settlements' && method == 'GET') ||
        (path == '/api-keys' && (method == 'GET' || method == 'POST')) ||
        (keyItem && method == 'DELETE') ||
        (path == '/brand/documents' && (method == 'GET' || method == 'POST'));
    if (!AppConfig.useMock && !supported) {
      throw ApiException('NOT_AVAILABLE', '$method $path is not enabled for the production brand workspace.');
    }
  }

  bool _missing(ApiException e) =>
      e.code == 'NOT_AVAILABLE' || e.code == 'NOT_FOUND';
}
