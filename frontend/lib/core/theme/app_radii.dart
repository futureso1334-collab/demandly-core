import 'package:flutter/material.dart';

class AppRadii {
  AppRadii._();

  static const double card = 20;
  static const double button = 999;
  static const double field = 16;

  static const BorderRadius cardRadius = BorderRadius.all(Radius.circular(card));
  static const BorderRadius buttonRadius = BorderRadius.all(Radius.circular(button));
  static const BorderRadius fieldRadius = BorderRadius.all(Radius.circular(field));
}