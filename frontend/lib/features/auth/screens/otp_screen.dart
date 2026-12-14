import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';
import '../../../core/i18n/locale_controller.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_radii.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../core/widgets/state_views.dart';
import '../state/auth_controller.dart';
import 'auth_scaffold.dart';

class OtpScreen extends ConsumerStatefulWidget {
  const OtpScreen({super.key});

  @override
  ConsumerState<OtpScreen> createState() => _OtpScreenState();
}

class _OtpScreenState extends ConsumerState<OtpScreen> {
  static const _resendSeconds = 30;

  final _otp = TextEditingController();
  Timer? _timer;
  int _secondsLeft = _resendSeconds;
  bool _busy = false;
  bool _resending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _startTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _otp.dispose();
    super.dispose();
  }

  void _startTimer() {
    _timer?.cancel();
    setState(() => _secondsLeft = _resendSeconds);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (_secondsLeft <= 1) {
        t.cancel();
      }
      if (mounted) setState(() => _secondsLeft = _secondsLeft - 1);
    });
  }

  Future<void> _verify() async {
    final s = ref.read(stringsProvider);
    final code = _otp.text.trim();
    if (code.length != AppConfig.otpDigits) {
      setState(() => _error = s.t('otp.invalid'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // On success the auth state changes and the router moves us on.
      await ref.read(authControllerProvider.notifier).verifyOtp(code);
    } catch (e) {
      if (mounted) setState(() => _error = errorMessage(s, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resend() async {
    final s = ref.read(stringsProvider);
    setState(() {
      _resending = true;
      _error = null;
    });
    try {
      await ref.read(authControllerProvider.notifier).resendOtp();
      if (mounted) _startTimer();
    } catch (e) {
      if (mounted) setState(() => _error = errorMessage(s, e));
    } finally {
      if (mounted) setState(() => _resending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    final phone = ref.watch(authControllerProvider).pendingPhone ?? '';
    final canResend = _secondsLeft <= 0 && !_resending;
    return AuthScaffold(
      title: s.t('otp.title'),
      onBack: () => ref.read(authControllerProvider.notifier).cancelPending(),
      children: [
        Text(
          s.t('otp.sent_to', args: {'phone': phone}),
          style: Theme.of(context).textTheme.bodyLarge,
        ),
        const SizedBox(height: 20),
        AppTextField(
          label: s.t('otp.label'),
          controller: _otp,
          keyboardType: TextInputType.number,
          maxLength: AppConfig.otpDigits,
          digitsOnly: true,
          autofocus: true,
          letterSpacing: 8,
          errorText: _error,
          textInputAction: TextInputAction.done,
          onChanged: (v) {
            if (_error != null) setState(() => _error = null);
          },
          onSubmitted: (_) => _verify(),
        ),
        const SizedBox(height: 24),
        AppButton(label: s.t('otp.verify'), loading: _busy, onPressed: _verify),
        const SizedBox(height: 12),
        TextButton(
          onPressed: canResend ? _resend : null,
          child: Text(
            canResend
                ? s.t('otp.resend')
                : s.t('otp.resend_in',
                    args: {'seconds': '${_secondsLeft < 0 ? 0 : _secondsLeft}'}),
          ),
        ),
        TextButton(
          onPressed: () =>
              ref.read(authControllerProvider.notifier).cancelPending(),
          child: Text(s.t('otp.change_number')),
        ),
      ],
    );
  }
}
