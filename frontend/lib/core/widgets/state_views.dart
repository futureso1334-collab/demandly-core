import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_exception.dart';
import '../i18n/app_strings.dart';
import '../i18n/locale_controller.dart';
import '../theme/app_colors.dart';
import '../theme/app_icons.dart';
import 'app_button.dart';

class _Centered extends StatelessWidget {
  const _Centered({
    required this.icon,
    required this.iconColor,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 44, color: iconColor),
            ),
            const SizedBox(height: 20),
            Text(title, style: text.titleLarge, textAlign: TextAlign.center),
            if (message != null) ...[
              const SizedBox(height: 8),
              Text(message!,
                  style: text.bodyLarge?.copyWith(color: AppColors.mutedText),
                  textAlign: TextAlign.center),
            ],
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 24),
              SizedBox(
                width: 260,
                child: AppButton(label: actionLabel!, onPressed: onAction),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class LoadingView extends ConsumerWidget {
  const LoadingView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(color: AppColors.primary),
          const SizedBox(height: 16),
          Text(s.t('common.loading')),
        ],
      ),
    );
  }
}

class EmptyView extends ConsumerWidget {
  const EmptyView({super.key, this.title, this.message, this.icon});

  final String? title;
  final String? message;
  final IconData? icon;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    return _Centered(
      icon: icon ?? AppIcons.empty,
      iconColor: AppColors.primary,
      title: title ?? s.t('common.empty.title'),
      message: message ?? s.t('common.empty.message'),
    );
  }
}

class OfflineView extends ConsumerWidget {
  const OfflineView({super.key, this.onRetry});

  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    return _Centered(
      icon: AppIcons.offline,
      iconColor: AppColors.warning,
      title: s.t('common.offline.title'),
      message: s.t('common.offline.message'),
      actionLabel: onRetry == null ? null : s.t('common.retry'),
      onAction: onRetry,
    );
  }
}

/// Generic error. A NETWORK [ApiException] is shown as the offline state.
class ErrorView extends ConsumerWidget {
  const ErrorView({super.key, this.error, this.onRetry});

  final Object? error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final e = error;
    if (e is ApiException && e.isNetwork) return OfflineView(onRetry: onRetry);
    final s = ref.watch(stringsProvider);
    return _Centered(
      icon: AppIcons.error,
      iconColor: AppColors.danger,
      title: s.t('common.error.title'),
      message: e == null ? null : errorMessage(s, e),
      actionLabel: onRetry == null ? null : s.t('common.retry'),
      onAction: onRetry,
    );
  }
}

/// Wraps an [AsyncValue] with the four required states: loading, empty,
/// error and offline. Reuse for every list/detail screen.
class AsyncStateView<T> extends ConsumerWidget {
  const AsyncStateView({
    super.key,
    required this.value,
    required this.builder,
    this.isEmpty,
    this.onRetry,
    this.emptyTitle,
    this.emptyMessage,
    this.emptyIcon,
  });

  final AsyncValue<T> value;
  final Widget Function(BuildContext context, T data) builder;
  final bool Function(T data)? isEmpty;
  final VoidCallback? onRetry;
  final String? emptyTitle;
  final String? emptyMessage;
  final IconData? emptyIcon;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return value.when(
      loading: () => const LoadingView(),
      error: (e, _) => ErrorView(error: e, onRetry: onRetry),
      data: (data) {
        if (isEmpty != null && isEmpty!(data)) {
          return EmptyView(
              title: emptyTitle, message: emptyMessage, icon: emptyIcon);
        }
        return builder(context, data);
      },
    );
  }
}

/// Turns any error into translated text. Uses the contract error code
/// (error.<CODE>) and falls back to error.UNKNOWN.
String errorMessage(AppStrings strings, Object error) {
  final code = error is ApiException ? error.code : 'UNKNOWN';
  final key = 'error.$code';
  return strings.has(key) ? strings.t(key) : strings.t('error.UNKNOWN');
}
