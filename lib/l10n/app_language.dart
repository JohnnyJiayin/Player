import 'package:flutter/widgets.dart';

import 'translations.dart';

const appLocales = [
  Locale('en'),
  Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
  Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
  Locale('ja'),
  Locale('ko'),
  Locale('fr'),
  Locale('de'),
  Locale('es'),
  Locale('pt'),
  Locale('ru'),
];

// Use the primary system language. Explicit script takes priority over region.
Locale resolveAppLocale(List<Locale>? locales, Iterable<Locale> supported) {
  final primary = locales?.firstOrNull;
  if (primary?.languageCode == 'zh') {
    final traditional = primary!.scriptCode == 'Hant' ||
        (primary.scriptCode == null && const {'TW', 'HK', 'MO'}.contains(primary.countryCode));
    return Locale.fromSubtags(languageCode: 'zh', scriptCode: traditional ? 'Hant' : 'Hans');
  }
  return supported.firstWhere((l) => l.languageCode == primary?.languageCode,
      orElse: () => const Locale('en'));
}

extension AppLanguage on BuildContext {
  String tr(String source, [int? number]) {
    final language = Localizations.localeOf(this).toLanguageTag();
    final text = translations[language]?[source] ?? source;
    return number == null ? text : text.replaceFirst('{}', number.toString());
  }
}
