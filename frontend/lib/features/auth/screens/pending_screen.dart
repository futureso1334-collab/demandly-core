import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/i18n/locale_controller.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/state_views.dart';
import '../data/app_user.dart';
import '../state/auth_controller.dart';
import 'auth_scaffold.dart';

/// Shown while the account is pending, and for rejected/suspended accounts.
class PendingScreen extends ConsumerStatefulWidget {
  const PendingScreen({super.key});

  @override
  ConsumerState<PendingScreen> createState() => _PendingScreenState();
}

class _PendingScreenState extends ConsumerState<PendingScreen> {
  bool _busy = false;
  String? _message;
  bool _messageIsError = false;

  Future<void> _check() async {
    final s = ref.read(stringsProvider);
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await ref.read(authControllerProvider.notifier).refreshMe();
      // If now approved, the router moves to home. Otherwise tell them.
      if (mounted) {
        setState(() {
          _message = s.t('pending.still');
          _messageIsError = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _message = errorMessage(s, e);
          _messageIsError = true;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    final status = ref.watch(authControllerProvider).user?.status;
    final blocked =
        status == UserStatus.suspended;
    final color = blocked ? AppColors.danger : AppColors.warning;
    return AuthScaffold(
      title: blocked ? s.t('pending.rejected.title') : s.t('pending.title'),
      children: [
        Center(
          child: Container(
            width: 96,
            height: 96,
            decoration:
                BoxDecoration(color: AppColors.sand, shape: BoxShape.circle),
            child: Icon(blocked ? AppIcons.error : AppIcons.pending,
                size: 48, color: color),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          blocked ? s.t('pending.rejected.message') : s.t('pending.message'),
          style: Theme.of(context).textTheme.bodyLarge,
          textAlign: TextAlign.center,
        ),
        if (_message != null) ...[
          const SizedBox(height: 12),
          Text(
            _message!,
            textAlign: TextAlign.center,
            style: TextStyle(
                color: _messageIsError ? AppColors.danger : AppColors.mutedText),
          ),
        ],
        const SizedBox(height: 28),
        AppButton(label: s.t('pending.check'), loading: _busy, onPressed: _check),
        const SizedBox(height: 12),
        AppButton.outline(
          label: s.t('common.sign_out'),
          icon: AppIcons.logout,
          onPressed: () => ref.read(authControllerProvider.notifier).signOut(),
        ),
      ],
    );
  }
}
