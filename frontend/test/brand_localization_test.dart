import 'package:flutter_test/flutter_test.dart';
import 'package:demandly/core/i18n/app_strings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('brand screens have matching English, Hindi and Telugu translations', () async {
    final all = await AppStrings.loadAll();
    final en = all['en']!;
    for (final language in ['hi', 'te']) {
      final translated = all[language]!;
      for (final key in en.keys.where((key) => key.startsWith('brand.'))) {
        expect(translated.containsKey(key), isTrue, reason: '$language missing $key');
        expect(translated[key]!.isNotEmpty, isTrue, reason: '$language empty $key');
      }
    }
  });
}
