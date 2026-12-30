import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'app_colors.dart';
import 'app_radii.dart';

/// Shared Demora theme: Anton display, Inter body, Noto Sans Telugu for Telugu.
class AppTheme {
  AppTheme._();

  static TextTheme _textTheme(String languageCode) {
    final body = languageCode == 'te'
        ? GoogleFonts.notoSansTeluguTextTheme()
        : languageCode == 'hi'
            ? GoogleFonts.notoSansDevanagariTextTheme()
            : GoogleFonts.interTextTheme();
    final display = languageCode == 'te'
        ? GoogleFonts.notoSansTelugu
        : languageCode == 'hi'
            ? GoogleFonts.notoSansDevanagari
            : GoogleFonts.anton;
    TextStyle d(TextStyle? style) =>
        display(textStyle: style, fontWeight: FontWeight.w400);
    return body.copyWith(
      displayLarge: d(body.displayLarge),
      displayMedium: d(body.displayMedium),
      displaySmall: d(body.displaySmall),
      headlineLarge: d(body.headlineLarge),
      headlineMedium: d(body.headlineMedium),
      headlineSmall: d(body.headlineSmall),
    ).apply(bodyColor: AppColors.primary, displayColor: AppColors.primary);
  }

  static ThemeData light(String languageCode) {
    final text = _textTheme(languageCode);
    const scheme = ColorScheme.light(
      primary: AppColors.primary,
      onPrimary: AppColors.sand,
      secondary: AppColors.lime,
      onSecondary: AppColors.primary,
      tertiary: AppColors.amber,
      onTertiary: AppColors.primary,
      error: AppColors.danger,
      onError: Colors.white,
      surface: AppColors.surface,
      onSurface: AppColors.primary,
    );
    final fieldBorder = OutlineInputBorder(
      borderRadius: AppRadii.fieldRadius,
      borderSide: const BorderSide(color: AppColors.border, width: 1.2),
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: AppColors.background,
      textTheme: text,
      appBarTheme: AppBarTheme(
        backgroundColor: AppColors.primary,
        foregroundColor: AppColors.sand,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: text.titleLarge?.copyWith(color: AppColors.sand),
        iconTheme: const IconThemeData(color: AppColors.sand, size: 25),
      ),
      cardTheme: const CardThemeData(
        color: AppColors.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.cardRadius,
          side: BorderSide(color: AppColors.border),
        ),
      ),
      iconTheme: const IconThemeData(color: AppColors.primary, size: 25),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.surface,
        contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
        border: fieldBorder,
        enabledBorder: fieldBorder,
        focusedBorder: fieldBorder.copyWith(
          borderSide: const BorderSide(color: AppColors.primary, width: 2),
        ),
        errorBorder: fieldBorder.copyWith(
          borderSide: const BorderSide(color: AppColors.danger, width: 1.5),
        ),
        focusedErrorBorder: fieldBorder.copyWith(
          borderSide: const BorderSide(color: AppColors.danger, width: 2),
        ),
        errorStyle: const TextStyle(color: AppColors.danger, fontSize: 14),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: AppColors.primary,
        contentTextStyle: text.bodyLarge?.copyWith(color: AppColors.sand),
        behavior: SnackBarBehavior.floating,
        shape: const RoundedRectangleBorder(borderRadius: AppRadii.cardRadius),
      ),
      dividerTheme: const DividerThemeData(color: AppColors.border, space: 1),
      focusColor: AppColors.lime.withValues(alpha: .24),
      splashColor: AppColors.lime.withValues(alpha: .12),
      highlightColor: AppColors.lime.withValues(alpha: .08),
    );
  }
}