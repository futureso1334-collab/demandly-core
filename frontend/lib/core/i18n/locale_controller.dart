import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/app_config.dart';
import '../providers.dart';
import 'app_strings.dart';

class LocaleState {
  const LocaleState({required this.code, required this.chosen});
  final String code;

  /// False until the person has picked a language on the language screen.
  final bool chosen;
}

class LocaleController extends Notifier<LocaleState> {
  static const _codeKey = 'language_code';

  @override
  LocaleState build() {
    final prefs = ref.read(sharedPrefsProvider);
    final saved = prefs.getString(_codeKey);
    if (saved != null && AppConfig.supportedLanguages.contains(saved)) {
      return LocaleState(code: saved, chosen: true);
    }
    return const LocaleState(code: AppConfig.defaultLanguage, chosen: false);
  }

  Future<void> select(String code) async {
    if (!AppConfig.supportedLanguages.contains(code)) return;
    state = LocaleState(code: code, chosen: true);
    await ref.read(sharedPrefsProvider).setString(_codeKey, code);
  }
}

final localeControllerProvider =
    NotifierProvider<LocaleController, LocaleState>(LocaleController.new);

/// Watch this in every widget that shows text.
final stringsProvider = Provider<AppStrings>((ref) {
  final code = ref.watch(localeControllerProvider).code;
  return AppStrings.forLanguage(ref.watch(allStringsProvider), code);
});
