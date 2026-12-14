import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import '../config/app_config.dart';

/// All user-visible text comes from assets/i18n/<lang>.json.
/// Missing keys fall back to English, then to the key itself.
class AppStrings {
  AppStrings(this.languageCode, this._primary, this._fallback);

  final String languageCode;
  final Map<String, String> _primary;
  final Map<String, String> _fallback;

  String t(String key, {Map<String, String>? args}) {
    var text = _primary[key] ?? _fallback[key] ?? key;
    if (args != null) {
      args.forEach((k, v) => text = text.replaceAll('{$k}', v));
    }
    return text;
  }

  bool has(String key) => _primary.containsKey(key);

  static AppStrings forLanguage(
      Map<String, Map<String, String>> all, String code) {
    final fallback = all[AppConfig.defaultLanguage] ?? const {};
    return AppStrings(code, all[code] ?? fallback, fallback);
  }

  /// Loads every supported language from the asset bundle.
  static Future<Map<String, Map<String, String>>> loadAll() async {
    final result = <String, Map<String, String>>{};
    for (final code in AppConfig.supportedLanguages) {
      final raw = await rootBundle.loadString('assets/i18n/$code.json');
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      result[code] = decoded.map((k, v) => MapEntry(k, v.toString()));
    }
    return result;
  }
}
