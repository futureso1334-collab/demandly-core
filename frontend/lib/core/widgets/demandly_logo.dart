import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:google_fonts/google_fonts.dart';

import '../theme/app_colors.dart';

String _hex(Color c) =>
    '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// The Demandly mark: three connected flowing lines forming a 'D', with a
/// small loop at the tail for continuous replenishment. Same geometry as
/// assets/logo/demandly_mark.svg.
String demandlyMarkSvg(Color color) => '''
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 120 120" fill="none" stroke="${_hex(color)}" stroke-width="7" stroke-linecap="round" stroke-linejoin="round">
<path d="M12 104 C12 96 22 94 25 100 C27 105 22 109 18 107"/>
<path d="M25 100 V38 C25 26 32 17 44 17 H62 C92 17 108 36 108 60 C108 84 92 103 62 103 H40"/>
<path d="M38 36 C38 33.5 40 31 43 31 H62 C82 31 94 43 94 60 C94 77 82 89 62 89 H44"/>
<path d="M50 48 H62 C71 48 80 53 80 60 C80 67 71 72 62 72 H50"/>
</svg>''';

class DemandlyMark extends StatelessWidget {
  const DemandlyMark({super.key, this.size = 48, this.color = AppColors.primary});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.string(
      demandlyMarkSvg(color),
      width: size,
      height: size,
      semanticsLabel: 'Demandly',
    );
  }
}

/// Mark + "Demandly" wordmark (Poppins SemiBold). Use [onDark] on teal.
class DemandlyLogo extends StatelessWidget {
  const DemandlyLogo({super.key, this.size = 44, this.onDark = false});

  final double size;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final color = onDark ? Colors.white : AppColors.primary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        DemandlyMark(size: size, color: color),
        SizedBox(width: size * 0.25),
        Text(
          'Demandly',
          style: GoogleFonts.poppins(
            fontSize: size * 0.8,
            fontWeight: FontWeight.w600,
            color: onDark ? Colors.white : AppColors.charcoal,
            height: 1.1,
          ),
        ),
      ],
    );
  }
}

/// Orange rounded tile with the white mark, as in the app-icon tile of design.png.
class DemandlyAppIcon extends StatelessWidget {
  const DemandlyAppIcon({super.key, this.size = 72});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * 0.16),
      decoration: BoxDecoration(
        color: AppColors.accent,
        borderRadius: BorderRadius.circular(size * 0.22),
      ),
      child: DemandlyMark(size: size * 0.68, color: Colors.white),
    );
  }
}
