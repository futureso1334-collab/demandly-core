import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_radii.dart';

enum AppButtonKind { primary, accent, outline }

/// Large, full-width button (56 px high, radius 8). Accent uses charcoal text.
class AppButton extends StatelessWidget {
  const AppButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.kind = AppButtonKind.primary,
    this.icon,
    this.loading = false,
  });

  const AppButton.accent({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.loading = false,
  }) : kind = AppButtonKind.accent;

  const AppButton.outline({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.loading = false,
  }) : kind = AppButtonKind.outline;

  final String label;
  final VoidCallback? onPressed;
  final AppButtonKind kind;
  final IconData? icon;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final Color bg;
    final Color fg;
    BorderSide side = BorderSide.none;
    switch (kind) {
      case AppButtonKind.primary:
        bg = AppColors.primary;
        fg = Colors.white;
        break;
      case AppButtonKind.accent:
        bg = AppColors.accent;
        fg = AppColors.charcoal;
        break;
      case AppButtonKind.outline:
        bg = Colors.transparent;
        fg = AppColors.primary;
        side = const BorderSide(color: AppColors.primary, width: 2);
        break;
    }
    final style = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(double.infinity, 56)),
      padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 20, vertical: 14)),
      backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled) ? bg.withValues(alpha: 0.45) : bg),
      foregroundColor: WidgetStatePropertyAll(fg),
      side: WidgetStatePropertyAll(side),
      elevation: const WidgetStatePropertyAll(0),
      shape: const WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: AppRadii.buttonRadius)),
      textStyle: const WidgetStatePropertyAll(
          TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
    );
    final child = loading
        ? SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 3, color: fg),
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[Icon(icon, size: 24, color: fg), const SizedBox(width: 10)],
              Flexible(child: Text(label, textAlign: TextAlign.center)),
            ],
          );
    return ElevatedButton(
      onPressed: loading ? null : onPressed,
      style: style,
      child: child,
    );
  }
}
