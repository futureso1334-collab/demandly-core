import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_button.dart';
import '../../../core/widgets/demandly_logo.dart';
import '../../auth/state/auth_controller.dart';

class PortalAccessDeniedScreen extends ConsumerWidget {
  const PortalAccessDeniedScreen({super.key, required this.role});
  final String role;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    backgroundColor: AppColors.background,
    body: Center(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: Padding(padding: const EdgeInsets.all(28), child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const DemoraLogo(size: 54),
          const SizedBox(height: 28),
          const Icon(Icons.lock_outline_rounded, size: 54, color: AppColors.primary),
          const SizedBox(height: 16),
          Text('This account does not have access to the customer portal.',
            textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text('Signed-in role: $role', style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 22),
          AppButton(label: 'Sign out', onPressed: () => ref.read(authControllerProvider.notifier).signOut()),
        ],
      )),
    )),
  );
}
