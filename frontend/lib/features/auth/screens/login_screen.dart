import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/i18n/locale_controller.dart';
import '../../../core/router/redirect.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../core/widgets/state_views.dart';
import '../state/auth_controller.dart';
import '../../../core/providers.dart';
import 'auth_scaffold.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});
  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _email = TextEditingController();
  bool _busy = false;
  bool _googleBusy = false;
  String? _error;

  @override
  void dispose() { _email.dispose(); super.dispose(); }

  Future<void> _submit() async {
    final email = _email.text.trim();
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
      setState(() => _error = 'Enter a valid email address.');
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      await ref.read(authControllerProvider.notifier).requestOtp(email);
      if (mounted) context.go(Routes.otp);
    } catch (e) {
      if (mounted) setState(() => _error = errorMessage(ref.read(stringsProvider), e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _google() async {
    setState(() { _googleBusy = true; _error = null; });
    try {
      final redirectUri = '${Uri.base.origin}/auth/google/callback';
      final url = await ref.read(authRepositoryProvider).googleAuthorizationUrl(redirectUri);
      final launched = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      if (!launched && mounted) setState(() => _error = 'Could not open Google sign-in.');
    } catch (e) {
      if (mounted) setState(() => _error = errorMessage(ref.read(stringsProvider), e));
    } finally {
      if (mounted) setState(() => _googleBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    return AuthScaffold(
      title: s.t('login.title'),
      children: [
        Text('Sign in to your Demora customer account.',
          style: Theme.of(context).textTheme.bodyLarge),
        const SizedBox(height: 20),
        AppTextField(
          label: 'Email address',
          hint: 'you@example.com',
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.done,
          errorText: _error,
          onChanged: (_) { if (_error != null) setState(() => _error = null); },
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: 18),
        AppButton(label: _busy ? 'Sending…' : 'Continue with email',
          loading: _busy, onPressed: _submit),
        const SizedBox(height: 12),
        AppButton.outline(label: _googleBusy ? 'Opening Google…' : 'Continue with Google',
          icon: Icons.g_mobiledata_rounded, loading: _googleBusy, onPressed: _google),
        const SizedBox(height: 14),
        Text('We will email you a one-time verification code.',
          textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 12),
        TextButton.icon(
          onPressed: () => context.go('${Routes.language}?change=1'),
          icon: const Icon(Icons.language_rounded),
          label: Text(s.t('common.change_language')),
        ),
      ],
    );
  }
}
