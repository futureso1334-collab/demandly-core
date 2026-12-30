import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/config/app_config.dart';
import '../../../core/providers.dart';
import '../data/app_user.dart';
import 'auth_state.dart';

class AuthController extends Notifier<AuthState> {
  @override
  AuthState build() {
    // A 401 from any call signs the person out.
    Future.microtask(() {
      ref.read(unauthorizedCallbackProvider.notifier).state = () {
        state = const AuthState(status: AuthStatus.unauthenticated);
      };
    });
    return const AuthState.unknown();
  }

  /// Called once from the splash screen.
  Future<void> bootstrap() async {
    final repo = ref.read(authRepositoryProvider);
    if (!await repo.hasToken()) {
      state = const AuthState(status: AuthStatus.unauthenticated);
      return;
    }
    try {
      final user = await repo.fetchMe();
      state = AuthState(status: AuthStatus.authenticated, user: user);
    } on ApiException catch (e) {
      if (e.isNetwork) {
        // Offline start: trust the last known user until we can check again.
        final cached = repo.cachedUser();
        if (cached != null) {
          state = AuthState(status: AuthStatus.authenticated, user: cached);
          return;
        }
      }
      state = const AuthState(status: AuthStatus.unauthenticated);
    }
  }

  /// Throws [ApiException] for the screen to show.
  Future<void> requestOtp(String email) async {
    final normalized = email.trim().toLowerCase();
    await ref.read(authRepositoryProvider).requestOtp(normalized);
    state = AuthState(status: AuthStatus.unauthenticated, pendingEmail: normalized);
  }

  Future<void> resendOtp() async {
    final email = state.pendingEmail;
    if (email == null) return;
    await ref.read(authRepositoryProvider).requestOtp(email);
  }

  Future<void> verifyOtp(String otp) async {
    final email = state.pendingEmail;
    if (email == null) {
      throw const ApiException('BAD_REQUEST', 'No email');
    }
    final result = await ref.read(authRepositoryProvider).verifyOtp(email, otp);
    if (result.user != null) {
      state = AuthState(status: AuthStatus.authenticated, user: result.user);
    } else {
      state = AuthState(
        status: AuthStatus.needsRegistration,
        pendingEmail: email,
        signupToken: result.signupToken,
      );
    }
  }

  Future<void> completeGoogleSignIn({
    required String code,
    required String redirectUri,
    required String oauthState,
  }) async {
    final result = await ref.read(authRepositoryProvider).completeGoogleSignIn(
      code: code, redirectUri: redirectUri, state: oauthState);
    if (result.user != null) {
      state = AuthState(status: AuthStatus.authenticated, user: result.user);
    } else {
      state = AuthState(status: AuthStatus.needsRegistration,
        pendingEmail: result.email, signupToken: result.signupToken);
    }
  }

  Future<void> register({
    required String name,
    required UserRole role,
    required String language,
    required Map<String, dynamic> profile,
  }) async {
    final token = state.signupToken;
    if (token == null) {
      throw const ApiException('BAD_REQUEST', 'No signup token');
    }
    final user = await ref.read(authRepositoryProvider).register(
          signupToken: token,
          name: name,
          role: role.name,
          language: language,
          profile: profile,
        );
    state = AuthState(status: AuthStatus.authenticated, user: user);
  }

  /// Re-reads /me, used by the pending-approval screen.
  Future<void> refreshMe() async {
    final user = await ref.read(authRepositoryProvider).fetchMe();
    state = AuthState(status: AuthStatus.authenticated, user: user);
  }

  /// Back to the phone screen from OTP or registration.
  void cancelPending() {
    state = const AuthState(status: AuthStatus.unauthenticated);
  }

  Future<void> signOut() async {
    await ref.read(authRepositoryProvider).signOut();
    state = const AuthState(status: AuthStatus.unauthenticated);
  }
}

final authControllerProvider =
    NotifierProvider<AuthController, AuthState>(AuthController.new);
