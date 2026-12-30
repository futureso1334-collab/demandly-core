import 'package:flutter/material.dart';

/// Demora's single approved brand palette.
class AppColors {
  AppColors._();

  static const Color primary = Color(0xFF0F2A22); // Deep Green
  static const Color lime = Color(0xFFC8E86B);
  static const Color accent = lime; // Existing call sites use accent.
  static const Color amber = Color(0xFFF2A33A);
  static const Color sand = Color(0xFFF4F5E6); // Cream
  static const Color background = sand;
  static const Color surface = Colors.white;
  static const Color charcoal = primary;
  static const Color success = Color(0xFF286A4B);
  static const Color warning = amber;
  static const Color danger = Color(0xFFB42318);
  static const Color border = Color(0x260F2A22);
  static const Color mutedText = Color(0xB30F2A22);
}