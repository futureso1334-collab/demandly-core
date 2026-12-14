import 'package:flutter/material.dart';

/// One place to map functional icons (design.png: rounded, 2px stroke).
/// Material rounded/outlined glyphs are the closest built-in match; swap the
/// values here for a 2px-stroke icon font (for example Lucide) without
/// touching any screen.
class AppIcons {
  AppIcons._();

  static const IconData home = Icons.home_outlined;
  static const IconData stock = Icons.inventory_2_outlined;
  static const IconData scan = Icons.qr_code_scanner_rounded;
  static const IconData wallet = Icons.account_balance_wallet_outlined;
  static const IconData route = Icons.alt_route_rounded;
  static const IconData alert = Icons.notifications_none_rounded;
  static const IconData support = Icons.headset_mic_outlined;
  static const IconData language = Icons.translate_rounded;
  static const IconData phone = Icons.phone_iphone_rounded;
  static const IconData store = Icons.storefront_outlined;
  static const IconData brand = Icons.local_offer_outlined;
  static const IconData pending = Icons.hourglass_top_rounded;
  static const IconData offline = Icons.wifi_off_rounded;
  static const IconData error = Icons.error_outline_rounded;
  static const IconData empty = Icons.inbox_outlined;
  static const IconData check = Icons.check_circle_outline_rounded;
  static const IconData logout = Icons.logout_rounded;
}
