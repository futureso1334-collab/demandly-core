import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/i18n/locale_controller.dart';
import '../../../core/config/app_config.dart';
import '../../../core/config/app_config.dart';
import '../../../core/router/redirect.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/app_button.dart';
import '../state/auth_controller.dart';
import 'auth_scaffold.dart';
import '../../roles/screens/role_portal.dart';
import '../../brand/screens/brand_workspace_screen.dart';

/// Signed-in landing for Part 1. It proves login works end to end and is
/// replaced by the retailer shell (bottom nav) in Part 2 and the other role
/// shells in later parts.
class LandingScreen extends ConsumerWidget {
  const LandingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(authControllerProvider).user?.role.name ?? 'customer';
    if (role == 'brand' && AppConfig.brandScreensEnabled) {
      return const BrandWorkspaceScreen();
    }
    if (role != 'retailer') return RolePortalScreen(role: role);
    final s = ref.watch(stringsProvider);
    final user = ref.watch(authControllerProvider).user;
    return AuthScaffold(
      title: s.t('home.welcome', args: {'name': user?.name ?? ''}),
      children: [
        if (user != null)
          Align(
            alignment: Alignment.centerLeft,
            child: Chip(
              label: Text(s.t('role.${user.role.name}')),
              backgroundColor: AppColors.sand,
              side: BorderSide.none,
            ),
          ),
        const SizedBox(height: 12),
        Text(s.t('home.part1_note'),
            style: Theme.of(context).textTheme.bodyLarge),
        const SizedBox(height: 28),
        AppButton.outline(
          label: s.t('common.change_language'),
          icon: AppIcons.language,
          onPressed: () => context.go('${Routes.language}?change=1'),
        ),
        const SizedBox(height: 12),
        AppButton(
          label: s.t('common.sign_out'),
          icon: AppIcons.logout,
          onPressed: () => ref.read(authControllerProvider.notifier).signOut(),
        ),
      ],
    );
  }
}
