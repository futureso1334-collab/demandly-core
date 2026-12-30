import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Artwork translated from the approved demora-login-v2.html.
/// Original SVG coordinates and drawing geometry are retained.
class DemoraLoginLogo extends StatelessWidget {
  const DemoraLoginLogo({super.key});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 40,
          height: 40,
          child: CustomPaint(painter: _LoginMarkPainter()),
        ),
        const SizedBox(width: 10),
        Text(
          'demora',
          style: GoogleFonts.poppins(
            fontSize: 28,
            fontWeight: FontWeight.w700,
            height: 1,
            color: const Color(0xFF0F2A22),
          ),
        ),
      ],
    );
  }
}

class _LoginMarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 100, size.height / 100);
    canvas.drawRRect(
      RRect.fromRectAndRadius(const Rect.fromLTWH(0, 0, 100, 100), const Radius.circular(26)),
      Paint()..color = const Color(0xFFC8E86B),
    );
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = const Color(0xFF0F2A22);
    final route = Path()
      ..moveTo(30, 24)
      ..lineTo(48, 24)
      ..cubicTo(66, 24, 78, 35, 78, 50)
      ..cubicTo(78, 65, 66, 76, 48, 76)
      ..lineTo(30, 76)
      ..lineTo(30, 52);
    canvas.drawPath(route, p);
    final back = Path()
      ..moveTo(21, 59)
      ..lineTo(30, 48)
      ..lineTo(39, 59);
    canvas.drawPath(back, p);
    canvas.drawCircle(const Offset(30, 24), 8, Paint()..color = const Color(0xFF0F2A22));
    canvas.drawCircle(const Offset(78, 50), 10, Paint()..color = const Color(0xFFF2A33A));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class DemoraLoginArt extends StatefulWidget {
  const DemoraLoginArt({super.key});

  @override
  State<DemoraLoginArt> createState() => _DemoraLoginArtState();
}

class _DemoraLoginArtState extends State<DemoraLoginArt> with TickerProviderStateMixin {
  late final AnimationController _draw = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 7000),
  )..repeat();
  late final AnimationController _road = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
  )..repeat();
  late final AnimationController _ride = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);
  late final AnimationController _wheel = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1000),
  )..repeat();
  late final AnimationController _sun = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3000),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _draw.dispose();
    _road.dispose();
    _ride.dispose();
    _wheel.dispose();
    _sun.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(32),
      child: Semantics(
        label: 'Delivery scooter carrying a parcel to a home',
        child: ColoredBox(
          color: const Color(0xFFF4F5E6),
          child: SizedBox(
            width: double.infinity,
            child: AnimatedBuilder(
            animation: Listenable.merge([_draw, _road, _ride, _wheel, _sun]),
            builder: (context, _) => CustomPaint(
              painter: _ScooterPainter(
                drawProgress: _draw.value,
                roadProgress: _road.value,
                rideProgress: _ride.value,
                wheelProgress: _wheel.value,
                sunProgress: _sun.value,
              ),
              child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ScooterPainter extends CustomPainter {
  const _ScooterPainter({
    required this.drawProgress,
    required this.roadProgress,
    required this.rideProgress,
    required this.wheelProgress,
    required this.sunProgress,
  });

  final double drawProgress;
  final double roadProgress;
  final double rideProgress;
  final double wheelProgress;
  final double sunProgress;

  static const green = Color(0xFF0F2A22);
  static const lime = Color(0xFFC8E86B);
  static const amber = Color(0xFFF2A33A);
  static const cream = Color(0xFFF4F5E6);

  Paint _stroke(double width) => Paint()
    ..color = green
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(size.width / 360, size.height / 360).toDouble();
    canvas.save();
    canvas.translate((size.width - 360 * scale) / 2, (size.height - 360 * scale) / 2);
    canvas.scale(scale);

    final sunScale = 1 + .15 * Curves.easeInOut.transform(sunProgress);
    canvas.save();
    canvas.translate(180, 100);
    canvas.scale(sunScale);
    canvas.drawCircle(Offset.zero, 54, Paint()..color = amber);
    canvas.restore();

    final route = Path()
      ..moveTo(20, 130)
      ..cubicTo(70, 60, 90, 190, 140, 120)
      ..cubicTo(190, 50, 220, 40, 250, 110)
      ..lineTo(285, 85)
      ..lineTo(325, 115)
      ..lineTo(325, 165)
      ..lineTo(260, 165)
      ..lineTo(260, 118);
    final metric = route.computeMetrics().first;
    final normalizedOffset = _drawOffset(drawProgress);
    final factor = metric.length / 1000;
    final start = (-normalizedOffset * factor).clamp(0.0, metric.length).toDouble();
    final end = ((1000 - normalizedOffset) * factor).clamp(0.0, metric.length).toDouble();
    if (end > start) {
      canvas.drawPath(metric.extractPath(start, end), _stroke(7));
    }

    canvas.save();
    canvas.translate(0, -6 * Curves.easeInOut.transform(rideProgress));
    final parcel = RRect.fromRectAndRadius(const Rect.fromLTWH(62, 166, 66, 54), const Radius.circular(8));
    canvas.drawRRect(parcel, Paint()..color = lime);
    canvas.drawRRect(parcel, _stroke(7));
    final body = Path()
      ..moveTo(95, 166)..lineTo(95, 186)
      ..moveTo(62, 232)..lineTo(150, 232)
      ..cubicTo(165, 232, 168, 270, 195, 270)
      ..lineTo(232, 270)..lineTo(250, 195)..lineTo(275, 195)
      ..moveTo(150, 232)..lineTo(170, 205)..lineTo(200, 205)..lineTo(215, 250)
      ..moveTo(185, 205)..lineTo(198, 155)..lineTo(232, 180)..lineTo(252, 195);
    canvas.drawPath(body, _stroke(7));
    canvas.drawCircle(const Offset(200, 133), 18, Paint()..color = cream);
    canvas.drawCircle(const Offset(200, 133), 18, _stroke(7));
    canvas.restore();

    _drawWheel(canvas, const Offset(105, 270));
    _drawWheel(canvas, const Offset(262, 270));

    final roadY = 312.0;
    final shift = roadProgress * 40;
    final roadPaint = _stroke(5);
    for (double x = -40 - shift; x < 400; x += 40) {
      canvas.drawLine(Offset(x, roadY), Offset(x + 22, roadY), roadPaint);
    }
    canvas.restore();
  }

  double _drawOffset(double t) {
    if (t < .4) return 1000 * (1 - Curves.easeInOut.transform(t / .4));
    if (t < .8) return 0;
    return -1000 * Curves.easeInOut.transform((t - .8) / .2);
  }

  void _drawWheel(Canvas canvas, Offset center) {
    canvas.drawCircle(center, 28, _stroke(7));
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(wheelProgress * math.pi * 2);
    final spokes = _stroke(3);
    canvas.drawLine(const Offset(0, -24), const Offset(0, 24), spokes);
    canvas.drawLine(const Offset(-24, 0), const Offset(24, 0), spokes);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ScooterPainter oldDelegate) => true;
}
