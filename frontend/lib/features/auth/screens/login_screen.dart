import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/i18n/locale_controller.dart';
import '../../../core/router/redirect.dart';
import '../../../core/theme/app_colors.dart';
import '../state/auth_controller.dart';
import '../../../core/providers.dart';
import '../widgets/demora_login_art.dart';
import '../widgets/google_logo.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});
  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _email = TextEditingController();
  final _emailFocus = FocusNode();
  bool _busy = false;
  bool _googleBusy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _emailFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || _googleBusy) return;
    final email = _email.text.trim();
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
      setState(() => _error = 'Enter a valid email address.');
      _emailFocus.requestFocus();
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
    if (_busy || _googleBusy) return;
    setState(() { _googleBusy = true; _error = null; });
    try {
      final redirectUri = '${Uri.base.origin}/auth/google/callback';
      final url = await ref.read(authRepositoryProvider).googleAuthorizationUrl(redirectUri);
      final launched = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      if (!launched && mounted) {
        setState(() => _error = 'Could not open Google sign-in.');
      }
    } catch (e) {
      if (mounted) setState(() => _error = errorMessage(ref.read(stringsProvider), e));
    } finally {
      if (mounted) setState(() => _googleBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    final busy = _busy || _googleBusy;
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final minHeight = constraints.maxHeight;
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: minHeight - 32),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Center(child: DemoraLoginLogo()),
                        const SizedBox(height: 14),
                        SizedBox(
                          height: (minHeight - 400).clamp(240.0, 360.0),
                          child: const DemoraLoginArt(),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'Brand to doorstep,\nall in one place',
                          style: GoogleFonts.poppins(
                            color: AppColors.primary,
                            fontSize: 32,
                            height: 1.2,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 14),
                        SizedBox(
                          height: 54,
                          child: ElevatedButton.icon(
                            onPressed: busy ? null : _google,
                            icon: _googleBusy
                                ? const SizedBox(width: 19, height: 19,
                                    child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.sand))
                                : const GoogleLogo(size: 20),
                            label: Text(
                              _googleBusy ? 'Connecting…' : 'Continue with Google',
                              style: GoogleFonts.poppins(fontWeight: FontWeight.w600, fontSize: 15),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.primary,
                              foregroundColor: AppColors.sand,
                              disabledBackgroundColor: AppColors.primary.withValues(alpha: .72),
                              shape: const StadiumBorder(),
                              elevation: 0,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text('OR',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.poppins(color: const Color(0xFF516158), fontSize: 14)),
                        const SizedBox(height: 10),
                        SizedBox(
                          height: 54,
                          child: TextField(
                            controller: _email,
                            focusNode: _emailFocus,
                            keyboardType: TextInputType.emailAddress,
                            textInputAction: TextInputAction.go,
                            autocorrect: false,
                            enableSuggestions: false,
                            onSubmitted: (_) => _submit(),
                            onChanged: (_) { if (_error != null) setState(() => _error = null); },
                            style: GoogleFonts.poppins(color: AppColors.primary, fontSize: 15),
                            decoration: InputDecoration(
                              hintText: 'Enter your email',
                              hintStyle: GoogleFonts.poppins(color: const Color(0xFF78857D), fontSize: 14, fontWeight: FontWeight.w400),
                              contentPadding: const EdgeInsets.only(left: 22, right: 62),
                              filled: true,
                              fillColor: Colors.white,
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(30),
                                borderSide: const BorderSide(color: Color(0xFF8A988F), width: 1.5),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(30),
                                borderSide: const BorderSide(color: AppColors.primary, width: 2),
                              ),
                              errorBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(30),
                                borderSide: const BorderSide(color: AppColors.danger, width: 1.5),
                              ),
                              focusedErrorBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(30),
                                borderSide: const BorderSide(color: AppColors.danger, width: 2),
                              ),
                              suffixIconConstraints: const BoxConstraints(minWidth: 52, minHeight: 52),
                              suffixIcon: Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: IconButton.filled(
                                  tooltip: 'Continue with email',
                                  onPressed: busy ? null : _submit,
                                  style: IconButton.styleFrom(
                                    backgroundColor: AppColors.lime,
                                    foregroundColor: AppColors.primary,
                                    disabledBackgroundColor: AppColors.lime.withValues(alpha: .65),
                                    fixedSize: const Size(42, 42),
                                  ),
                                  icon: _busy
                                      ? const SizedBox(width: 17, height: 17,
                                          child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primary))
                                      : const Icon(Icons.arrow_forward_rounded, size: 23),
                                ),
                              ),
                              errorText: _error,
                            ),
                          ),
                        ),
                        if (_error != null) ...[
                          const SizedBox(height: 8),
                          Text(_error!, textAlign: TextAlign.center,
                            style: GoogleFonts.poppins(color: AppColors.danger, fontSize: 12)),
                        ],
                        const SizedBox(height: 14),
                        Text.rich(
                          TextSpan(
                            style: GoogleFonts.poppins(color: const Color(0xFF516158), fontSize: 11.5, height: 1.5),
                            children: const [
                              TextSpan(text: 'By continuing, you agree to Demora’s '),
                              TextSpan(text: 'Terms', style: TextStyle(decoration: TextDecoration.underline, fontWeight: FontWeight.w600)),
                              TextSpan(text: ' and '),
                              TextSpan(text: 'Privacy Policy', style: TextStyle(decoration: TextDecoration.underline, fontWeight: FontWeight.w600)),
                              TextSpan(text: '.'),
                            ],
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 6),
                        TextButton(
                          onPressed: () => context.go('${Routes.language}?change=1'),
                          child: Text(s.t('common.change_language'),
                            style: GoogleFonts.poppins(color: AppColors.primary, fontSize: 12)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
