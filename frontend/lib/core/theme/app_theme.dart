import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'app_colors.dart';
import 'app_radii.dart';

/// Single source of truth for Demandly's light and dark interface themes.
class AppTheme {
  AppTheme._();

  static TextTheme _textTheme(String languageCode, {required bool dark}) {
    final Color foreground = dark ? AppColors.darkText : AppColors.ink;
    final Color secondary = dark ? AppColors.darkMutedText : AppColors.slate600;
    final TextTheme base;
    TextStyle Function({TextStyle? textStyle, FontWeight? fontWeight}) heading;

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
        base = GoogleFonts.dmSansTextTheme();
        heading = GoogleFonts.dmSans;
    }

    TextStyle h(TextStyle? style) =>
        heading(textStyle: style, fontWeight: FontWeight.w700);
    return base.copyWith(
      displayLarge: h(base.displayLarge?.copyWith(fontSize: 48, height: 1.16)),
      displayMedium: h(base.displayMedium?.copyWith(fontSize: 40, height: 1.2)),
      displaySmall: h(base.displaySmall?.copyWith(fontSize: 32, height: 1.25)),
      headlineLarge: h(base.headlineLarge?.copyWith(fontSize: 28, height: 1.28)),
      headlineMedium: h(base.headlineMedium?.copyWith(fontSize: 24, height: 1.33)),
      headlineSmall: h(base.headlineSmall?.copyWith(fontSize: 20, height: 1.4)),
      titleLarge: h(base.titleLarge?.copyWith(fontSize: 18, height: 1.45)),
      titleMedium: base.titleMedium?.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
      titleSmall: base.titleSmall?.copyWith(fontSize: 14, fontWeight: FontWeight.w600),
      bodyLarge: base.bodyLarge?.copyWith(fontSize: 16, height: 1.5),
      bodyMedium: base.bodyMedium?.copyWith(fontSize: 14, height: 1.5),
      bodySmall: base.bodySmall?.copyWith(fontSize: 12, height: 1.45),
      labelLarge: base.labelLarge?.copyWith(fontSize: 14, fontWeight: FontWeight.w600),
      labelMedium: base.labelMedium?.copyWith(fontSize: 12, fontWeight: FontWeight.w600),
      labelSmall: base.labelSmall?.copyWith(fontSize: 11, fontWeight: FontWeight.w500),
    ).apply(bodyColor: foreground, displayColor: foreground).copyWith(
      bodyMedium: base.bodyMedium?.copyWith(fontSize: 14, height: 1.5, color: secondary),
    );
  }

  static ThemeData light(String languageCode) => _build(languageCode, dark: false);
  static ThemeData dark(String languageCode) => _build(languageCode, dark: true);

  static ThemeData _build(String languageCode, {required bool dark}) {
    final Color background = dark ? AppColors.darkBackground : AppColors.background;
    final Color surface = dark ? AppColors.darkSurface : AppColors.surface;
    final Color foreground = dark ? AppColors.darkText : AppColors.ink;
    final Color secondary = dark ? AppColors.darkMutedText : AppColors.slate600;
    final Color border = dark ? AppColors.darkBorder : AppColors.border;
    final Color primary = dark ? AppColors.tealBright : AppColors.teal;
    final text = _textTheme(languageCode, dark: dark);
    final scheme = dark
        ? const ColorScheme.dark(
            primary: AppColors.tealBright,
            onPrimary: AppColors.ink,
            secondary: AppColors.saffron,
            onSecondary: AppColors.ink,
            tertiary: AppColors.tealDeep,
            onTertiary: AppColors.white,
            error: AppColors.danger,
            onError: AppColors.white,
            surface: AppColors.deepInk,
            onSurface: AppColors.slate50,
          )
        : const ColorScheme.light(
            primary: AppColors.teal,
            onPrimary: AppColors.white,
            secondary: AppColors.saffron,
            onSecondary: AppColors.ink,
            tertiary: AppColors.tealDeep,
            onTertiary: AppColors.white,
            error: AppColors.danger,
            onError: AppColors.white,
            surface: AppColors.white,
            onSurface: AppColors.ink,
          );

    final normalBorder = OutlineInputBorder(
      borderRadius: AppRadii.inputRadius,
      borderSide: BorderSide(color: border, width: 1),
    );
    final focusBorder = normalBorder.copyWith(
      borderSide: BorderSide(color: primary, width: 2),
    );
    final errorBorder = normalBorder.copyWith(
      borderSide: const BorderSide(color: AppColors.danger, width: 1.5),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: dark ? Brightness.dark : Brightness.light,
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
      canvasColor: surface,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: FadeUpwardsPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.windows: FadeUpwardsPageTransitionsBuilder(),
          TargetPlatform.linux: FadeUpwardsPageTransitionsBuilder(),
        },
      ),
      textTheme: text,
      primaryTextTheme: text.apply(bodyColor: scheme.onPrimary, displayColor: scheme.onPrimary),
      appBarTheme: AppBarTheme(
        backgroundColor: surface,
        foregroundColor: foreground,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: text.titleLarge?.copyWith(color: foreground),
        iconTheme: IconThemeData(color: foreground, size: 24),
      ),
      cardTheme: CardThemeData(
        color: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadii.cardRadius,
          side: BorderSide(color: border),
        ),
      ),
      iconTheme: IconThemeData(color: secondary, size: 24),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 22, vertical: 14)),
          shape: const WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: AppRadii.buttonRadius)),
          textStyle: WidgetStatePropertyAll(text.labelLarge),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) return AppColors.slate300;
            if (states.contains(WidgetState.pressed)) return dark ? AppColors.tealDeep : AppColors.tealDeep;
            if (states.contains(WidgetState.hovered)) return AppColors.tealDeep;
            return primary;
          }),
          foregroundColor: WidgetStatePropertyAll(dark ? AppColors.ink : AppColors.white),
          elevation: const WidgetStatePropertyAll(0),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          foregroundColor: primary,
          side: BorderSide(color: primary, width: 1.25),
          shape: const RoundedRectangleBorder(borderRadius: AppRadii.buttonRadius),
          textStyle: text.labelLarge,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(44, 44),
          foregroundColor: primary,
          textStyle: text.labelLarge,
          shape: const RoundedRectangleBorder(borderRadius: AppRadii.buttonRadius),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: dark ? AppColors.darkElevated : AppColors.white,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        border: normalBorder,
        enabledBorder: normalBorder,
        focusedBorder: focusBorder,
        errorBorder: errorBorder,
        focusedErrorBorder: errorBorder,
        hintStyle: text.bodyMedium?.copyWith(color: secondary),
        labelStyle: text.bodyMedium?.copyWith(color: secondary),
        errorStyle: const TextStyle(color: AppColors.danger, fontSize: 12),
      ),
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.xs)),
        side: BorderSide(color: secondary, width: 1.5),
        fillColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected) ? primary : Colors.transparent),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected) ? AppColors.white : secondary),
        trackColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected) ? primary : border),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: dark ? AppColors.darkElevated : AppColors.slate100,
        selectedColor: dark ? AppColors.tealDeep : AppColors.teal.withValues(alpha: .12),
        disabledColor: dark ? AppColors.slate800 : AppColors.slate200,
        side: BorderSide(color: border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.pill)),
        labelStyle: text.labelMedium,
        secondaryLabelStyle: text.labelMedium,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.xl)),
        titleTextStyle: text.headlineSmall?.copyWith(color: foreground),
        contentTextStyle: text.bodyMedium?.copyWith(color: secondary),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: AppColors.ink,
        contentTextStyle: text.bodyMedium?.copyWith(color: AppColors.white),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.md)),
      ),
      dividerTheme: DividerThemeData(color: border, space: 1, thickness: 1),
      dataTableTheme: DataTableThemeData(
        headingTextStyle: text.labelLarge?.copyWith(color: foreground),
        dataTextStyle: text.bodyMedium?.copyWith(color: foreground),
        dividerThickness: 1,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        indicatorColor: dark ? AppColors.tealDeep : AppColors.teal.withValues(alpha: .12),
        labelTextStyle: WidgetStatePropertyAll(text.labelSmall),
        elevation: 0,
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: primary,
        foregroundColor: dark ? AppColors.ink : AppColors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.lg)),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: AppColors.ink,
          borderRadius: BorderRadius.circular(AppRadii.sm),
        ),
        textStyle: text.bodySmall?.copyWith(color: AppColors.white),
      ),
    );
  }
}