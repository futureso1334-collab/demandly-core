import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/token_store.dart';
import 'app_user.dart';

class VerifyResult {
  const VerifyResult({this.user, this.signupToken, this.email});
  final AppUser? user;
  final String? signupToken;
  final String? email;
}

/// Email OTP and Google OAuth use the existing backend auth contract.
class AuthRepository {
  AuthRepository(this._api, this._tokens, this._prefs);

  final ApiClient _api;
  final TokenStore _tokens;
  final SharedPreferences _prefs;
  static const _cachedUserKey = 'cached_user';

  Future<void> requestOtp(String email) async {
    await _api.post('/auth/email/otp', body: {'email': email}, auth: false);
  }

  Future<VerifyResult> verifyOtp(String email, String otp) async {
    final res = await _api.post('/auth/email/verify',
      body: {'email': email, 'otp': otp, 'expected_role': 'customer'}, auth: false);
    final token = res['token'] as String?;
    final userJson = res['user'];
    if (userJson is Map && token != null) {
      final user = AppUser.fromJson(Map<String, dynamic>.from(userJson));
      await _tokens.write(token);
      await _cacheUser(user);
      return VerifyResult(user: user, email: email);
    }
    return VerifyResult(signupToken: res['signup_token'] as String?, email: email);
  }

  Future<String> googleAuthorizationUrl(String redirectUri) async {
    final res = await _api.get('/auth/google/start',
      query: {'redirect_uri': redirectUri}, auth: false);
    return res['authorization_url'] as String;
  }

  Future<VerifyResult> completeGoogleSignIn({
    required String code,
    required String redirectUri,
    required String state,
  }) async {
    final res = await _api.post('/auth/google', auth: false, body: {
      'code': code,
      'redirect_uri': redirectUri,
      'state': state,
      'expected_role': 'customer',
    });
    final token = res['token'] as String?;
    final userJson = res['user'];
    if (userJson is Map && token != null) {
      final user = AppUser.fromJson(Map<String, dynamic>.from(userJson));
      await _tokens.write(token);
      await _cacheUser(user);
      return VerifyResult(user: user, email: user.email);
    }
    return VerifyResult(
      signupToken: res['signup_token'] as String?,
      email: res['email']?.toString(),
    );
  }

  Future<AppUser> register({
    required String signupToken,
    required String name,
    required String role,
    required String language,
    required Map<String, dynamic> profile,
  }) async {
    final res = await _api.post('/auth/register', body: {
      'signup_token': signupToken,
      'name': name,
      'role': role,
      'language': language,
      'profile': profile,
    }, auth: false);
    final user = AppUser.fromJson(Map<String, dynamic>.from(res['user'] as Map));
    await _tokens.write(res['token'] as String);
    await _cacheUser(user);
    return user;
  }

  Future<AppUser> fetchMe() async {
    final res = await _api.get('/me');
    final user = AppUser.fromJson(Map<String, dynamic>.from(res['user'] as Map));
    await _cacheUser(user);
    return user;
  }

  Future<bool> hasToken() async => (await _tokens.read()) != null;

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
