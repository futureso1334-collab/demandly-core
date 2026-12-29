import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';

import '../theme/app_colors.dart';

String _hex(Color c) =>
    '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// Restrained secondary mark: a single custom lowercase d, with no node or
/// connection motif. The same silhouette is used by the SVG favicon assets.
String demandlyMarkSvg(Color color) => '''
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 120 120" fill="none"
     stroke="${_hex(color)}" stroke-width="10" stroke-linecap="round" stroke-linejoin="round">
  <path d="M79 15V105"/>
  <path d="M79 48C70 36 57 30 43 32C24 35 12 50 12 69C12 88 26 103 45 103C60 103 72 95 79 82"/>
</svg>''';

class DemandlyMark extends StatelessWidget {
  const DemandlyMark({super.key, this.size = 48, this.color = AppColors.primary});
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => SvgPicture.string(
        demandlyMarkSvg(color),
        width: size,
        height: size,
        semanticsLabel: 'Demandly',
      );
}

/// Quiet Precision wordmark. The name is the primary brand asset; the mark
/// stays secondary and is reserved for compact placements.
class DemandlyLogo extends StatelessWidget {
  const DemandlyLogo({super.key, this.size = 44, this.onDark = false});
  final double size;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final foreground = onDark ? AppColors.white : AppColors.ink;
    final accent = onDark ? AppColors.tealBright : AppColors.teal;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Demandly',
          style: GoogleFonts.dmSans(
            fontSize: size * .8,
            fontWeight: FontWeight.w700,
            letterSpacing: -size * .035,
            color: foreground,
            height: 1.1,
          ),
        ),
        SizedBox(width: size * .035),
        Padding(
          padding: EdgeInsets.only(top: size * .2),
          child: Container(
            width: size * .11,
            height: size * .11,
            decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
          ),
        ),
      ],
    );
  }
}

class DemandlyAppIcon extends StatelessWidget {
  const DemandlyAppIcon({super.key, this.size = 72});
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        padding: EdgeInsets.all(size * .16),
        decoration: BoxDecoration(
          color: AppColors.ivory,
          borderRadius: BorderRadius.circular(size * .22),
          border: Border.all(color: AppColors.border),
        ),
        child: DemandlyMark(size: size * .68, color: AppColors.teal),
      );
}
