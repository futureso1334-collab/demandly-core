import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/config/app_config.dart';
import '../../../core/providers.dart';

/// Development-only local store for contract modules that have no OpenAPI path.
/// Real mode never silently substitutes mock records.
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

  Future<Map<String, dynamic>> get(String path, {Map<String, String>? query, required Map<String, dynamic> mock}) async {
    if (!AppConfig.useMock && !_documented('GET', path)) throw ApiException('NOT_AVAILABLE', 'GET $path is not defined in backend/openapi.yaml');
    try { return await ref.read(apiClientProvider).get(path, query: query); }
    on ApiException catch (e) {
      if (AppConfig.useMock && _missing(e)) return mock;
      rethrow;
    }
  }

  Future<Map<String, dynamic>> post(String path, Map<String, dynamic> body, {required Map<String, dynamic> mock}) async {
    if (!AppConfig.useMock && !_documented('POST', path)) throw ApiException('NOT_AVAILABLE', 'POST $path is not defined in backend/openapi.yaml');
    try { return await ref.read(apiClientProvider).post(path, body: body); }
    on ApiException catch (e) {
      if (AppConfig.useMock && _missing(e)) return mock;
      rethrow;
    }
  }

  Future<Map<String, dynamic>> patch(String path, Map<String, dynamic> body, {required Map<String, dynamic> mock}) async {
    if (!AppConfig.useMock && !_documented('PATCH', path)) throw ApiException('NOT_AVAILABLE', 'PATCH $path is not defined in backend/openapi.yaml');
    try { return await ref.read(apiClientProvider).patch(path, body: body); }
    on ApiException catch (e) {
      if (AppConfig.useMock && _missing(e)) return mock;
      rethrow;
    }
  }


  bool _documented(String method, String path) {
    if (path == '/brand/dashboard' && method == 'GET') return true;
    if (path == '/products' && (method == 'GET' || method == 'POST')) return true;
    if (RegExp(r'^/products/[^/]+/batches$').hasMatch(path) && method == 'POST') return true;
    if (path == '/wallet' && method == 'GET') return true;
    if (path == '/settlements' && method == 'GET') return true;
    return false;
  }

  bool _missing(ApiException e) => ['NOT_AVAILABLE', 'NOT_FOUND'].contains(e.code);
}
