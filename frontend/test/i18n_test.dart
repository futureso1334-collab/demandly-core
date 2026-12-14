import 'dart:convert';
import 'dart:io';

import 'package:demandly/core/i18n/app_strings.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, String> _load(String code) {
  final raw = File('assets/i18n/$code.json').readAsStringSync();
  return (jsonDecode(raw) as Map<String, dynamic>)
      .map((k, v) => MapEntry(k, v.toString()));
}

void main() {
  final all = {for (final c in ['en', 'hi', 'te']) c: _load(c)};

  test('every language has exactly the same keys as English', () {
    final en = all['en']!.keys.toSet();
    for (final code in ['hi', 'te']) {
      final keys = all[code]!.keys.toSet();
      expect(en.difference(keys), isEmpty, reason: '$code is missing keys');
      expect(keys.difference(en), isEmpty, reason: '$code has extra keys');
    }
  });

  test('placeholders match across languages', () {
    final re = RegExp(r'\{(\w+)\}');
    for (final key in all['en']!.keys) {
      final base = re.allMatches(all['en']![key]!).map((m) => m.group(1)).toSet();
      for (final code in ['hi', 'te']) {
        final other =
            re.allMatches(all[code]![key]!).map((m) => m.group(1)).toSet();
        expect(other, base, reason: '$code placeholder mismatch in $key');
      }
    }
  });

  test('no empty values', () {
    for (final entry in all.entries) {
      for (final kv in entry.value.entries) {
        expect(kv.value.trim(), isNotEmpty, reason: '${entry.key}:${kv.key}');
      }
    }
  });

  test('t() substitutes args and falls back to English then key', () {
    final s = AppStrings.forLanguage(all, 'hi');
    expect(s.t('otp.sent_to', args: {'phone': '+919000000001'}),
        contains('+919000000001'));
    final partial = AppStrings('te', {'a': 'x'}, {'a': 'y', 'b': 'z'});
    expect(partial.t('a'), 'x');
    expect(partial.t('b'), 'z');
    expect(partial.t('missing'), 'missing');
  });
}
