import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'app_colors.dart';
import 'app_radii.dart';

/// Poppins SemiBold for headings, Inter for body and numbers.
/// Telugu and Hindi have no glyphs in Poppins/Inter, so for those languages
/// the matching Noto Sans family is used for everything.
class AppTheme {
  AppTheme._();

  static TextTheme _textTheme(String languageCode) {
    TextTheme base;
    TextStyle Function({TextStyle? textStyle, FontWeight? fontWeight})
        heading;
    switch (languageCode) {
      case 'te':
        base = GoogleFonts.notoSansTeluguTextTheme();
        heading = GoogleFonts.notoSansTelugu;
        break;
      case 'hi':
        base = GoogleFonts.notoSansDevanagariTextTheme();
        heading = GoogleFonts.notoSansDevanagari;
        break;
      default:
        base = GoogleFonts.interTextTheme();
        heading = GoogleFonts.poppins;
    }
    TextStyle h(TextStyle? s) =>
        heading(textStyle: s, fontWeight: FontWeight.w600);
    return base
        .copyWith(
          displayLarge: h(base.displayLarge),
          displayMedium: h(base.displayMedium),
          displaySmall: h(base.displaySmall),
          headlineLarge: h(base.headlineLarge),
          headlineMedium: h(base.headlineMedium),
          headlineSmall: h(base.headlineSmall),
          titleLarge: h(base.titleLarge),
          titleMedium: h(base.titleMedium),
        )
        .apply(bodyColor: AppColors.charcoal, displayColor: AppColors.charcoal);
  }

  static ThemeData light(String languageCode) {
    final text = _textTheme(languageCode);
    const scheme = ColorScheme.light(
      primary: AppColors.primary,
      onPrimary: Colors.white,
      secondary: AppColors.accent,
      onSecondary: AppColors.charcoal, // charcoal on orange, not white
      tertiary: AppColors.sand,
      onTertiary: AppColors.charcoal,
      error: AppColors.danger,
      onError: Colors.white,
      surface: AppColors.surface,
      onSurface: AppColors.charcoal,
    );
    final inputBorder = OutlineInputBorder(
      borderRadius: AppRadii.buttonRadius,
      borderSide: const BorderSide(color: AppColors.border, width: 1.5),
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: AppColors.background,
      textTheme: text,
      appBarTheme: AppBarTheme(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: text.titleLarge?.copyWith(color: Colors.white),
        iconTheme: const IconThemeData(color: Colors.white, size: 26),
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
      iconTheme: const IconThemeData(color: AppColors.charcoal, size: 26),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.surface,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
        border: inputBorder,
        enabledBorder: inputBorder,
        focusedBorder: inputBorder.copyWith(
          borderSide: const BorderSide(color: AppColors.primary, width: 2),
        ),
        errorBorder: inputBorder.copyWith(
          borderSide: const BorderSide(color: AppColors.danger, width: 1.5),
        ),
        focusedErrorBorder: inputBorder.copyWith(
          borderSide: const BorderSide(color: AppColors.danger, width: 2),
        ),
        errorStyle: const TextStyle(color: AppColors.danger, fontSize: 14),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: AppColors.charcoal,
        contentTextStyle: text.bodyLarge?.copyWith(color: Colors.white),
        behavior: SnackBarBehavior.floating,
        shape: const RoundedRectangleBorder(borderRadius: AppRadii.buttonRadius),
      ),
      dividerTheme: const DividerThemeData(color: AppColors.border, space: 1),
    );
  }
}
