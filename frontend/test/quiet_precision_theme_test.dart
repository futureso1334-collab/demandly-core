import 'dart:ui' show Color;

import 'package:flutter_test/flutter_test.dart';

import '../lib/core/theme/app_colors.dart';
import '../lib/core/widgets/demandly_logo.dart';

void main() {
  test('Quiet Precision light palette uses warm ivory and mineral teal', () {
    expect(AppColors.background, const Color(0xFFF5F3EE));
    expect(AppColors.primary, const Color(0xFF2E7773));
    expect(AppColors.surface, const Color(0xFFFFFEFC));
    expect(AppColors.border, const Color(0xFFE3DED4));
  });

  test('Quiet Precision dark palette retains accessible semantic surfaces', () {
    expect(AppColors.darkBackground, const Color(0xFF171C19));
    expect(AppColors.darkSurface, const Color(0xFF222925));
    expect(AppColors.tealBright, const Color(0xFF55A49C));
  });

  test('secondary mark is a single lowercase d silhouette, not a node network', () {
    final svg = demandlyMarkSvg(AppColors.teal);
    expect(svg, contains('M79 15V105'));
    expect(svg, contains('M79 48C70 36'));
    expect(svg, isNot(contains('<circle')));
  });
}
