import 'package:flutter/material.dart';

/// Brand palette from design.png. Do not add colours without updating the spec.
class AppColors {
  AppColors._();

  static const Color primary = Color(0xFF0F766E); // Deep Teal
  static const Color sand = Color(0xFFF5E9DA); // Warm Sand
  static const Color accent = Color(0xFFF59E0B); // Accent orange
  static const Color charcoal = Color(0xFF1F2937); // Text / dark
  static const Color background = Color(0xFFFAFAF9); // Off white
  static const Color success = Color(0xFF16A34A);
  static const Color warning = Color(0xFFD97706); // Amber
  static const Color danger = Color(0xFFDC2626);
  static const Color surface = Color(0xFFFFFFFF);

  /// Neutral lines are charcoal at low opacity, so no extra palette colour.
  static const Color border = Color(0x261F2937);
  static const Color mutedText = Color(0xB31F2937);
}
