import 'package:demandly/core/router/redirect.dart';
import 'package:demandly/features/auth/data/app_user.dart';
import 'package:demandly/features/auth/state/auth_state.dart';
import 'package:flutter_test/flutter_test.dart';

String? r(String loc, AuthStatus st,
        {bool lang = true, UserStatus? us, bool phone = false, bool change = false}) =>
    resolveRedirect(
      location: loc,
      status: st,
      languageChosen: lang,
      userStatus: us,
      hasPendingPhone: phone,
      languageChangeRequested: change,
    );

void main() {
  test('unknown stays on splash', () {
    expect(r(Routes.splash, AuthStatus.unknown), isNull);
    expect(r(Routes.login, AuthStatus.unknown), Routes.splash);
  });
  test('language first', () {
    expect(r(Routes.splash, AuthStatus.unauthenticated, lang: false),
        Routes.language);
    expect(r(Routes.language, AuthStatus.unauthenticated, lang: false), isNull);
  });
  test('signed out goes to login; otp needs a pending phone', () {
    expect(r(Routes.splash, AuthStatus.unauthenticated), Routes.login);
    expect(r(Routes.otp, AuthStatus.unauthenticated), Routes.login);
    expect(r(Routes.otp, AuthStatus.unauthenticated, phone: true), isNull);
  });
  test('new user goes to register', () {
    expect(r(Routes.otp, AuthStatus.needsRegistration, phone: true),
        Routes.register);
  });
  test('pending/suspended go to pending, approved goes home', () {
    expect(r(Routes.login, AuthStatus.authenticated, us: UserStatus.pending),
        Routes.pending);
    expect(r(Routes.home, AuthStatus.authenticated, us: UserStatus.suspended),
        Routes.pending);
    expect(r(Routes.pending, AuthStatus.authenticated, us: UserStatus.approved),
        Routes.home);
    expect(r(Routes.home, AuthStatus.authenticated, us: UserStatus.approved),
        isNull);
  });
  test('language change screen is reachable after choosing', () {
    expect(r(Routes.language, AuthStatus.authenticated,
        us: UserStatus.approved, change: true), isNull);
    expect(r(Routes.language, AuthStatus.authenticated, us: UserStatus.approved),
        Routes.home);
  });
}
