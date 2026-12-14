import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/token_store.dart';
import 'app_user.dart';

class VerifyResult {
  const VerifyResult({this.user, this.signupToken});
  final AppUser? user;
  final String? signupToken;
}

/// Auth calls from the contract: /auth/otp, /auth/verify, /auth/register, /me.
class AuthRepository {
  AuthRepository(this._api, this._tokens, this._prefs);

  final ApiClient _api;
  final TokenStore _tokens;
  final SharedPreferences _prefs;

  static const _cachedUserKey = 'cached_user';

  Future<void> requestOtp(String phone) async {
    await _api.post('/auth/otp', body: {'phone': phone}, auth: false);
  }

  Future<VerifyResult> verifyOtp(String phone, String otp) async {
    final res = await _api.post('/auth/verify',
        body: {'phone': phone, 'otp': otp}, auth: false);
    final token = res['token'] as String?;
    final userJson = res['user'];
    if (userJson is Map && token != null) {
      final user = AppUser.fromJson(Map<String, dynamic>.from(userJson));
      await _tokens.write(token);
      await _cacheUser(user);
      return VerifyResult(user: user);
    }
    return VerifyResult(signupToken: res['signup_token'] as String?);
  }

  Future<AppUser> register({
    required String signupToken,
    required String name,
    required String role,
    required String language,
    required Map<String, dynamic> profile,
  }) async {
    final res = await _api.post('/auth/register',
        body: {
          'signup_token': signupToken,
          'name': name,
          'role': role,
          'language': language,
          'profile': profile,
        },
        auth: false);
    final user =
        AppUser.fromJson(Map<String, dynamic>.from(res['user'] as Map));
    await _tokens.write(res['token'] as String);
    await _cacheUser(user);
    return user;
  }

  Future<AppUser> fetchMe() async {
    final res = await _api.get('/me');
    final user =
        AppUser.fromJson(Map<String, dynamic>.from(res['user'] as Map));
    await _cacheUser(user);
    return user;
  }

  Future<bool> hasToken() async => (await _tokens.read()) != null;

  /// Last known user, so a shop can open the app with no internet.
  AppUser? cachedUser() {
    final raw = _prefs.getString(_cachedUserKey);
    if (raw == null) return null;
    try {
      return AppUser.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> _cacheUser(AppUser user) =>
      _prefs.setString(_cachedUserKey, jsonEncode(user.toJson()));

  Future<void> signOut() async {
    await _tokens.clear();
    await _prefs.remove(_cachedUserKey);
  }
}
