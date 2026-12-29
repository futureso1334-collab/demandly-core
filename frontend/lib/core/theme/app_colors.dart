import 'package:flutter/material.dart';

/// Demandly's original semantic palette. Screens should consume these tokens,
/// never introduce ad-hoc brand colours.
class AppColors {
  AppColors._();

  // Brand primitives
  static const Color ink = Color(0xFF101820);
  static const Color deepInk = Color(0xFF17212B);
  static const Color teal = Color(0xFF0D9488);
  static const Color tealBright = Color(0xFF17B8A7);
  static const Color tealDeep = Color(0xFF0B766F);
  static const Color saffron = Color(0xFFF4B544);
  static const Color saffronDeep = Color(0xFFD89419);

  // Status
  static const Color success = Color(0xFF16845B);
  static const Color successSubtle = Color(0xFFDDF5E9);
  static const Color warning = Color(0xFFB86A08);
  static const Color warningSubtle = Color(0xFFFFF0D6);
  static const Color danger = Color(0xFFC83E4D);
  static const Color dangerSubtle = Color(0xFFFCE7EA);

  // Neutrals
  static const Color slate950 = Color(0xFF101820);
  static const Color slate800 = Color(0xFF263541);
  static const Color slate700 = Color(0xFF3D4E5B);
  static const Color slate600 = Color(0xFF596A77);
  static const Color slate500 = Color(0xFF71808B);
  static const Color slate400 = Color(0xFF9AA6AF);
  static const Color slate300 = Color(0xFFC7D0D6);
  static const Color slate200 = Color(0xFFDFE5E9);
  static const Color slate100 = Color(0xFFEEF2F4);
  static const Color slate50 = Color(0xFFF7F9FA);
  static const Color white = Color(0xFFFFFFFF);

  // Light semantic aliases
  static const Color primary = teal;
  static const Color accent = saffron;
  static const Color charcoal = ink;
  static const Color background = slate50;
  static const Color surface = white;
  static const Color border = slate200;
  static const Color mutedText = slate600;
  static const Color sand = Color(0xFFFFF2D5);

  // Dark semantic aliases
  static const Color darkBackground = ink;
  static const Color darkSurface = deepInk;
  static const Color darkElevated = slate800;
  static const Color darkText = slate50;
  static const Color darkMutedText = slate300;
  static const Color darkBorder = slate700;
}