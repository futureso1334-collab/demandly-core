import '../data/app_user.dart';

enum AuthStatus {
  /// Start-up, token not checked yet.
  unknown,
  unauthenticated,

  /// OTP verified but the email has no account yet.
  needsRegistration,
  authenticated,
}

class AuthState {
  const AuthState({
    required this.status,
    this.user,
    this.pendingEmail,
    this.signupToken,
  });

  const AuthState.unknown() : this(status: AuthStatus.unknown);

  final AuthStatus status;
  final AppUser? user;

  /// Email address the OTP was sent to.
  final String? pendingEmail;
  final String? signupToken;

  AuthState copyWith({
    AuthStatus? status,
    AppUser? user,
    String? pendingEmail,
    String? signupToken,
  }) =>
      AuthState(
        status: status ?? this.status,
        user: user ?? this.user,
        pendingEmail: pendingEmail ?? this.pendingEmail,
        signupToken: signupToken ?? this.signupToken,
      );
}
