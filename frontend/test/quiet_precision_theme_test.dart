import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import '../lib/core/theme/app_colors.dart';
import '../lib/core/theme/app_theme.dart';
import '../lib/core/widgets/demandly_logo.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  test('Quiet Precision light theme uses warm ivory and mineral teal', () {
    final theme = AppTheme.light('en');
    expect(theme.scaffoldBackgroundColor, AppColors.ivory);
    expect(theme.colorScheme.primary, AppColors.teal);
    expect(theme.colorScheme.surface, AppColors.white);
    expect(theme.dividerTheme.color, AppColors.border);
    expect(theme.pageTransitionsTheme.builders[TargetPlatform.android],
        isA<FadeUpwardsPageTransitionsBuilder>());
  });

  test('Quiet Precision dark theme retains accessible semantic surfaces', () {
    final theme = AppTheme.dark('en');
    expect(theme.brightness, Brightness.dark);
    expect(theme.scaffoldBackgroundColor, AppColors.darkBackground);
    expect(theme.colorScheme.primary, AppColors.tealBright);
  });

  test('secondary mark is a single lowercase d silhouette, not a node network', () {
    final svg = demandlyMarkSvg(AppColors.teal);
    expect(svg, contains('M79 15V105'));
    expect(svg, contains('M79 48C70 36'));
    expect(svg, isNot(contains('<circle')));
    expect(svg, isNot(contains('stroke-width="7"')));
  });
}
