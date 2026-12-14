import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/config/app_config.dart';
import '../../../core/i18n/locale_controller.dart';
import '../../../core/router/redirect.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_radii.dart';
import 'auth_scaffold.dart';

/// Three big tiles: Telugu, Hindi, English. One tap picks and continues.
class LanguageScreen extends ConsumerWidget {
  const LanguageScreen({super.key, this.isChange = false});

  /// True when opened from the app to switch language (shows a back arrow).
  final bool isChange;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final current = ref.watch(localeControllerProvider);
    return AuthScaffold(
      title: s.t('language.title_all'),
      onBack: isChange ? () => context.go(Routes.splash) : null,
      children: [
        for (final code in AppConfig.supportedLanguages) ...[
          _LanguageTile(
            label: s.t('language.name.$code'),
            selected: current.chosen && current.code == code,
            onTap: () async {
              await ref.read(localeControllerProvider.notifier).select(code);
              if (context.mounted && isChange) context.go(Routes.splash);
            },
          ),
          const SizedBox(height: 14),
        ],
      ],
    );
  }
}

class _LanguageTile extends StatelessWidget {
  const _LanguageTile(
      {required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AppColors.sand : AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadii.cardRadius,
        side: BorderSide(
          color: selected ? AppColors.primary : AppColors.border,
          width: selected ? 2 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: AppRadii.cardRadius,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 22),
          child: Row(
            children: [
              Expanded(
                child: Text(label,
                    style: Theme.of(context).textTheme.titleLarge),
              ),
              if (selected)
                const Icon(Icons.check_circle_rounded,
                    color: AppColors.primary, size: 28),
            ],
          ),
        ),
      ),
    );
  }
}
