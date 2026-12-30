import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';

import '../theme/app_colors.dart';

String _hex(Color c) =>
    '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// D-shaped delivery route with a lime stop marker and return arrow.
String demandlyMarkSvg(Color color) => '''
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 120 120" fill="none">
  <path d="M24 100V34C24 21 34 12 48 12H63C91 12 108 31 108 60C108 89 91 108 63 108H42"
    stroke="${_hex(color)}" stroke-width="8" stroke-linecap="round" stroke-linejoin="round"/>
  <path d="M42 31H62C80 31 94 43 94 60C94 77 80 89 62 89H42"
    stroke="${_hex(color)}" stroke-width="6" stroke-linecap="round" stroke-linejoin="round" opacity=".32"/>
  <path d="M42 108C27 108 17 101 17 89C17 78 25 70 36 70"
    stroke="${_hex(color)}" stroke-width="7" stroke-linecap="round"/>
  <path d="M28 61L38 70L28 79" stroke="${_hex(color)}" stroke-width="7" stroke-linecap="round" stroke-linejoin="round"/>
  <circle cx="24" cy="34" r="8" fill="#C8E86B"/>
</svg>''';

class DemoraMark extends StatelessWidget {
  const DemoraMark({super.key, this.size = 48, this.color = AppColors.primary});
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => SvgPicture.string(
        demandlyMarkSvg(color),
        width: size,
        height: size,
        semanticsLabel: 'Demora delivery route mark',
      );
}

class DemoraLogo extends StatelessWidget {
  const DemoraLogo({super.key, this.size = 44, this.onDark = false});
  final double size;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final color = onDark ? AppColors.sand : AppColors.primary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        DemoraMark(size: size, color: color),
        SizedBox(width: size * .18),
        Text(
          'demora',
          style: GoogleFonts.anton(
            fontSize: size * .78,
            color: color,
            height: 1,
            letterSpacing: .2,
          ),
        ),
      ],
    );
  }
}

class DemoraAppIcon extends StatelessWidget {
  const DemoraAppIcon({super.key, this.size = 72});
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        padding: EdgeInsets.all(size * .14),
        decoration: BoxDecoration(
          color: AppColors.primary,
          borderRadius: BorderRadius.circular(size * .24),
        ),
        child: DemoraMark(size: size * .72, color: AppColors.sand),
      );
}
