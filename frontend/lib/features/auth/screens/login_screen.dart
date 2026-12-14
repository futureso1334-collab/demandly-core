import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/config/app_config.dart';
import '../../../core/i18n/locale_controller.dart';
import '../../../core/router/redirect.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/app_text_field.dart';
import '../../../core/widgets/state_views.dart';
import '../../../core/theme/app_icons.dart';
import '../state/auth_controller.dart';
import 'auth_scaffold.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _phone = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final s = ref.read(stringsProvider);
    final digits = _phone.text.trim();
    if (digits.length != AppConfig.phoneDigits) {
      setState(() => _error = s.t('login.invalid_phone'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(authControllerProvider.notifier).requestOtp(digits);
      if (mounted) context.go(Routes.otp);
    } catch (e) {
      if (mounted) setState(() => _error = errorMessage(s, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    return AuthScaffold(
      title: s.t('login.title'),
      children: [
        AppTextField(
          label: s.t('login.phone_label'),
          hint: s.t('login.phone_hint'),
          controller: _phone,
          prefixText: '${AppConfig.defaultCountryCode}  ',
          keyboardType: TextInputType.phone,
          maxLength: AppConfig.phoneDigits,
          digitsOnly: true,
          autofocus: true,
          errorText: _error,
          textInputAction: TextInputAction.done,
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: 24),
        AppButton(
          label: s.t('login.send_otp'),
          loading: _busy,
          onPressed: _submit,
        ),
        const SizedBox(height: 16),
        TextButton.icon(
          onPressed: () => context.go('${Routes.language}?change=1'),
          icon: const Icon(AppIcons.language),
          label: Text(s.t('common.change_language')),
        ),
      ],
    );
  }
}
