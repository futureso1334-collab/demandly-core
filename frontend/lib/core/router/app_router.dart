import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/auth/screens/landing_screen.dart';
import '../../features/auth/screens/language_screen.dart';
import '../../features/auth/screens/login_screen.dart';
import '../../features/auth/screens/google_callback_screen.dart';
import '../../features/auth/screens/otp_screen.dart';
import '../../features/auth/screens/pending_screen.dart';
import '../../features/auth/screens/register_screen.dart';
import '../../features/auth/screens/splash_screen.dart';
import '../../features/retailer/screens/retailer_shell.dart';
import '../../features/brand/screens/brand_workspace_screen.dart';
import '../../features/roles/screens/role_portal.dart';
import '../../features/customer/customer_store_screen.dart';
import '../../features/customer/customer_access_denied_screen.dart';
import '../../features/roles/screens/role_workspace_screen.dart';
import '../../features/auth/state/auth_controller.dart';
import '../i18n/locale_controller.dart';
import 'redirect.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier<int>(0);
  ref.listen(authControllerProvider, (_, __) => refresh.value++);
  ref.listen(localeControllerProvider, (_, __) => refresh.value++);
  ref.onDispose(refresh.dispose);

  final router = GoRouter(
    initialLocation: Routes.splash,
    refreshListenable: refresh,
    redirect: (context, state) {
      final auth = ref.read(authControllerProvider);
      final locale = ref.read(localeControllerProvider);
      return resolveRedirect(
        location: state.matchedLocation,
        status: auth.status,
        languageChosen: locale.chosen,
        userStatus: auth.user?.status,
        hasPendingPhone: auth.pendingEmail != null,
        languageChangeRequested: state.uri.queryParameters['change'] == '1',
      );
    },
    routes: [
      GoRoute(path: Routes.splash, builder: (_, __) => const SplashScreen()),
      GoRoute(
        path: Routes.language,
        builder: (_, state) => LanguageScreen(
            isChange: state.uri.queryParameters['change'] == '1'),
      ),
      GoRoute(path: Routes.login, builder: (_, __) => const LoginScreen()),
      GoRoute(path: Routes.googleCallback, builder: (_, __) => const GoogleCallbackScreen()),
      GoRoute(path: Routes.otp, builder: (_, __) => const OtpScreen()),
      GoRoute(path: Routes.register, builder: (_, __) => const RegisterScreen()),
      GoRoute(path: Routes.pending, builder: (_, __) => const PendingScreen()),
      GoRoute(path: Routes.home, builder: (_, __) {
        final user = ref.read(authControllerProvider).user;
        if (user?.role.name == 'retailer') return const RetailerShell();
        if (user?.role.name == 'brand') return const BrandWorkspaceScreen();
        if (user?.role.name == 'customer') return const CustomerStoreScreen();
        if (user != null) return PortalAccessDeniedScreen(role: user.role.name);
        return const LandingScreen();
      }),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
