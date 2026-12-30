import '../../features/auth/data/app_user.dart';
import '../../features/auth/state/auth_state.dart';

class Routes {
  Routes._();
  static const splash = '/splash';
  static const language = '/language';
  static const login = '/login';
  static const otp = '/otp';
  static const register = '/register';
  static const pending = '/pending';
  static const googleCallback = '/auth/google/callback';
  static const home = '/';
}

/// Pure function so it can be unit tested. Returns null to stay on [location].
String? resolveRedirect({
  required String location,
  required AuthStatus status,
  required bool languageChosen,
  UserStatus? userStatus,
  required bool hasPendingPhone,
  bool languageChangeRequested = false,
}) {
  // OAuth provider returns here before a local session exists.
  if (location == Routes.googleCallback) return null;
  // Still checking the stored token: show the splash screen.
  if (status == AuthStatus.unknown) {
    return location == Routes.splash ? null : Routes.splash;
  }
  // Reached from Settings/landing via /language?change=1, so allow it.
  if (languageChosen && languageChangeRequested && location == Routes.language) {
    return null;
  }
  if (!languageChosen) {
    return location == Routes.language ? null : Routes.language;
  }
  switch (status) {
    case AuthStatus.unknown:
      return Routes.splash;
    case AuthStatus.unauthenticated:
      if (location == Routes.login) return null;
      if (location == Routes.otp && hasPendingPhone) return null;
      return Routes.login;
    case AuthStatus.needsRegistration:
      return location == Routes.register ? null : Routes.register;
    case AuthStatus.authenticated:
      if (userStatus == UserStatus.approved) {
        return location == Routes.home ? null : Routes.home;
      }
      return location == Routes.pending ? null : Routes.pending;
  }
}
