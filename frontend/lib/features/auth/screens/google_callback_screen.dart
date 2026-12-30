import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/demora_logo.dart';
import '../../../core/router/redirect.dart';
import '../state/auth_controller.dart';
import '../state/auth_state.dart';

class GoogleCallbackScreen extends ConsumerStatefulWidget {
  const GoogleCallbackScreen({super.key});

  @override
  ConsumerState<GoogleCallbackScreen> createState() => _GoogleCallbackScreenState();
}

class _GoogleCallbackScreenState extends ConsumerState<GoogleCallbackScreen> {
  String? _error;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _complete());
  }

  Future<void> _complete() async {
    final uri = Uri.base;
    final providerError = uri.queryParameters['error'];
    if (providerError != null) {
      if (mounted) {
        setState(() => _error = uri.queryParameters['error_description'] ??
            'Google sign-in was cancelled or could not be completed.');
      }
      return;
    }

    final code = uri.queryParameters['code'];
    final state = uri.queryParameters['state'];
    if (code == null || code.isEmpty || state == null || state.isEmpty) {
      if (mounted) {
        setState(() => _error =
            'Google did not return the sign-in code. Please try again.');
      }
      return;
    }

    try {
      await ref.read(authControllerProvider.notifier).completeGoogleSignIn(
        code: code,
        oauthState: state,
        redirectUri: '${uri.origin}${Routes.googleCallback}',
      );
      if (!mounted) return;

      final auth = ref.read(authControllerProvider);
      if (auth.status == AuthStatus.needsRegistration) {
        context.go(Routes.register);
      } else if (auth.status == AuthStatus.authenticated) {
        context.go(Routes.home);
      } else {
        setState(() => _error =
            'Google sign-in did not create a session. Please try again.');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error =
            'Google sign-in could not be completed. ${e.toString()}');
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppColors.background,
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const DemoraLogo(size: 54),
              const SizedBox(height: 24),
              if (_error == null) ...[
                const CircularProgressIndicator(color: AppColors.primary),
                const SizedBox(height: 16),
                const Text('Verifying your Google account and creating your session…'),
              ] else ...[
                const Icon(Icons.error_outline, size: 48, color: AppColors.danger),
                const SizedBox(height: 12),
                Text(_error!, textAlign: TextAlign.center),
                const SizedBox(height: 18),
                AppButton(
                  label: 'Return to sign in',
                  onPressed: () => context.go(Routes.login),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}
