import 'package:flutter/material.dart';

/// Quiet Precision semantic palette. All product surfaces resolve through
/// these tokens so role workspaces remain visually consistent.
class AppColors {
  AppColors._();

  static const Color ink = Color(0xFF202523);
  static const Color deepInk = Color(0xFF252C29);
  static const Color teal = Color(0xFF2E7773);
  static const Color tealBright = Color(0xFF55A49C);
  static const Color tealDeep = Color(0xFF245F5B);
  static const Color saffron = Color(0xFFE0A34A);
  static const Color saffronDeep = Color(0xFFB87927);

  static const Color success = Color(0xFF287A57);
  static const Color successSubtle = Color(0xFFE2F1E8);
  static const Color warning = Color(0xFF9A641C);
  static const Color warningSubtle = Color(0xFFF8EEDC);
  static const Color danger = Color(0xFFB94C52);
  static const Color dangerSubtle = Color(0xFFF7E6E5);

  static const Color slate950 = Color(0xFF202523);
  static const Color slate800 = Color(0xFF343D38);
  static const Color slate700 = Color(0xFF515B55);
  static const Color slate600 = Color(0xFF68716B);
  static const Color slate500 = Color(0xFF828A84);
  static const Color slate400 = Color(0xFFA7ADA7);
  static const Color slate300 = Color(0xFFC9CDC6);
  static const Color slate200 = Color(0xFFE3DED4);
  static const Color slate100 = Color(0xFFECE9E1);
  static const Color slate50 = Color(0xFFF5F3EE);
  static const Color ivory = Color(0xFFF5F3EE);
  static const Color white = Color(0xFFFFFEFC);

  static const Color primary = teal;
  static const Color accent = saffron;
  static const Color charcoal = ink;
  static const Color background = ivory;
  static const Color surface = white;
  static const Color border = slate200;
  static const Color mutedText = slate600;
  static const Color sand = Color(0xFFF0E8D8);

  static const Color darkBackground = Color(0xFF171C19);
  static const Color darkSurface = Color(0xFF222925);
  static const Color darkElevated = Color(0xFF303A34);
  static const Color darkText = Color(0xFFF5F3EE);
  static const Color darkMutedText = Color(0xFFC9CDC6);
  static const Color darkBorder = Color(0xFF465149);
}