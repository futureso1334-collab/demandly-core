import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

class LoginMotionBackground extends StatefulWidget {
  const LoginMotionBackground({super.key});
  @override
  State<LoginMotionBackground> createState() => _LoginMotionBackgroundState();
}
class _LoginMotionBackgroundState extends State<LoginMotionBackground> with SingleTickerProviderStateMixin {
  late final AnimationController _loop = AnimationController(vsync: this, duration: const Duration(seconds: 9))..repeat();
  @override
  void dispose() { _loop.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
    final width = box.maxWidth, height = box.maxHeight;
    return AnimatedBuilder(
      animation: _loop,
      builder: (context, _) {
        final t = _loop.value;
        return Stack(clipBehavior: Clip.hardEdge, children: [
          const Positioned.fill(child: CustomPaint(painter: _RoutePainter())),
          Positioned(left: 0, top: height * .12,
            child: Transform.translate(
              offset: Offset(math.sin(t * math.pi * 2) * 12, 0),
              child: Opacity(opacity: .055, child: Text('DEMAND IN MOTION',
                style: TextStyle(fontSize: width < 500 ? 42 : 76, fontWeight: FontWeight.w900,
                  color: AppColors.sand, letterSpacing: 2))),
            )),
          for (final phase in [0.0, .34, .68])
            _Parcel(t: (t + phase) % 1, width: width, height: height),
          for (var i = 0; i < 5; i++)
            Positioned(left: width * (.12 + i * .19), top: height * (.48 + math.sin(i * 1.1) * .15),
              child: Opacity(opacity: .42 + .42 * (math.sin((t * math.pi * 2) + i) + 1) / 2,
                child: Container(width: 10, height: 10,
                  decoration: const BoxDecoration(color: AppColors.lime, shape: BoxShape.circle)))),
        ]);
      },
    );
  });
}

class _Parcel extends StatelessWidget {
  const _Parcel({required this.t, required this.width, required this.height});
  final double t, width, height;
  @override
  Widget build(BuildContext context) {
    final x = t * (width + 72) - 36;
    final y = height * .40 + math.sin(t * math.pi * 2) * height * .07;
    return Positioned(left: 0, top: 0,
      child: Transform.translate(offset: Offset(x, y),
        child: Transform.rotate(angle: math.sin(t * math.pi * 2) * .05,
          child: Container(width: 34, height: 34,
            decoration: BoxDecoration(color: AppColors.lime, borderRadius: BorderRadius.circular(10),
              boxShadow: [BoxShadow(color: AppColors.lime.withValues(alpha: .18), blurRadius: 22)]),
            child: const Icon(Icons.inventory_2_rounded, size: 19, color: AppColors.primary)))));
  }
}

class _RoutePainter extends CustomPainter {
  const _RoutePainter();
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(-20, size.height * .55)
      ..cubicTo(size.width * .18, size.height * .18, size.width * .32, size.height * .78, size.width * .50, size.height * .50)
      ..cubicTo(size.width * .70, size.height * .20, size.width * .82, size.height * .82, size.width + 20, size.height * .42);
    final route = Paint()..color = AppColors.lime.withValues(alpha: .22)..style = PaintingStyle.stroke..strokeWidth = 2;
    canvas.drawPath(path, route);
  }
  @override
  bool shouldRepaint(covariant _RoutePainter oldDelegate) => false;
}
