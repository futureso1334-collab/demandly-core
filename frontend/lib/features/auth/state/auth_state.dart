import '../data/app_user.dart';

enum AuthStatus {
  /// Start-up, token not checked yet.
  unknown,
  unauthenticated,

  /// OTP verified but the phone has no account yet.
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

  /// Phone the OTP was sent to (E.164).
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
