import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';

class CustomerDeliveryScene extends StatefulWidget {
  const CustomerDeliveryScene({super.key, required this.isTelugu});
  final bool isTelugu;
  @override
  State<CustomerDeliveryScene> createState() => _CustomerDeliverySceneState();
}
class _CustomerDeliverySceneState extends State<CustomerDeliveryScene> with SingleTickerProviderStateMixin {
  late final AnimationController _loop = AnimationController(vsync: this, duration: const Duration(seconds: 7))..repeat();
  @override
  void dispose() { _loop.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _loop,
    builder: (context, _) {
      final t = _loop.value;
      return Container(
        height: 154,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: AppColors.primary, borderRadius: BorderRadius.circular(24)),
        child: Stack(children: [
          Positioned.fill(child: CustomPaint(painter: _HomeRoutePainter())),
          Align(alignment: Alignment.topLeft, child: SizedBox(width: 235,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(widget.isTelugu ? 'మీ ఇంటి దారి మీదే' : 'Your daily essentials, delivered',
                maxLines: 2, style: Theme.of(context).textTheme.titleLarge?.copyWith(color: AppColors.sand)),
              const SizedBox(height: 6),
              Text(widget.isTelugu ? 'స్థానిక దుకాణాల నుంచి మీ ఇంటికి' : 'From trusted local stores to your door',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppColors.sand.withValues(alpha: .82))),
            ]))),
          Positioned(right: 8, bottom: 0,
            child: Icon(Icons.home_rounded, color: AppColors.lime, size: 42)),
          Positioned(left: 0, top: 0,
            child: Transform.translate(
              offset: Offset(72 + t * 150, 82 + math.sin(t * math.pi * 2) * 7),
              child: Transform.rotate(angle: math.sin(t * math.pi * 2) * .05,
                child: Container(width: 25, height: 25,
                  decoration: BoxDecoration(color: AppColors.lime, borderRadius: BorderRadius.circular(7)),
                  child: const Icon(Icons.inventory_2_rounded, size: 15, color: AppColors.primary))))),
        ]),
      );
    },
  );
}
class _HomeRoutePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Path()..moveTo(size.width * .46, size.height * .72)
      ..cubicTo(size.width * .62, size.height * .32, size.width * .72, size.height * .95, size.width * .93, size.height * .62);
    canvas.drawPath(p, Paint()..color = AppColors.lime.withValues(alpha: .28)
      ..style = PaintingStyle.stroke..strokeWidth = 2);
    for (final x in [.55, .7, .84]) {
      canvas.drawCircle(Offset(size.width * x, size.height * .62), 3,
        Paint()..color = AppColors.lime.withValues(alpha: .7));
    }
  }
  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
