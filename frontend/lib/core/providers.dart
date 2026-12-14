import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api/api_client.dart';
import 'api/idempotency_keys.dart';
import 'api/idempotent_actions.dart';
import 'api/api_transport.dart';
import 'api/http_transport.dart';
import 'api/mock_transport.dart';
import 'api/token_store.dart';
import 'config/app_config.dart';
import 'i18n/app_strings.dart';
import '../features/auth/data/auth_repository.dart';

/// Overridden in main() after async start-up work.
final sharedPrefsProvider = Provider<SharedPreferences>(
    (ref) => throw UnimplementedError('sharedPrefsProvider not overridden'));

final allStringsProvider = Provider<Map<String, Map<String, String>>>(
    (ref) => throw UnimplementedError('allStringsProvider not overridden'));

final tokenStoreProvider = Provider<TokenStore>((ref) => SecureTokenStore());

/// ONE transport, chosen by configuration (API_MODE=mock|real).
final apiTransportProvider = Provider<ApiTransport>((ref) {
  if (AppConfig.useMock) return MockTransport();
  return HttpTransport(AppConfig.apiBaseUrl);
});

/// Set by the auth controller so a 401 signs the user out.
final unauthorizedCallbackProvider =
    StateProvider<void Function()?>((ref) => null);

final apiClientProvider = Provider<ApiClient>((ref) {
  return ApiClient(
    ref.watch(apiTransportProvider),
    ref.watch(tokenStoreProvider),
    onUnauthorized: () => ref.read(unauthorizedCallbackProvider)?.call(),
  );
});

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return AuthRepository(
    ref.watch(apiClientProvider),
    ref.watch(tokenStoreProvider),
    ref.watch(sharedPrefsProvider),
  );
});

final idempotencyKeysProvider = Provider<IdempotencyKeys>((ref) => IdempotencyKeys(ref.watch(sharedPrefsProvider)));

final idempotentActionsProvider = Provider<IdempotentActions>((ref) =>
    IdempotentActions(ref.watch(apiClientProvider), ref.watch(idempotencyKeysProvider)));
