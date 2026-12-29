import 'package:flutter/animation.dart';
import 'package:flutter/widgets.dart';

/// Shared motion language for Demandly. Keep movement calm and purposeful.
class AppMotion {
  AppMotion._();

  static const Duration instant = Duration(milliseconds: 100);
  static const Duration fast = Duration(milliseconds: 160);
  static const Duration standard = Duration(milliseconds: 220);
  static const Duration deliberate = Duration(milliseconds: 320);

  static const Curve standardCurve = Curves.easeInOutCubic;
  static const Curve enterCurve = Curves.easeOutCubic;
  static const Curve exitCurve = Curves.easeInCubic;

  static const Duration pageTransition = Duration(milliseconds: 240);
  static const Duration feedback = Duration(milliseconds: 180);
}