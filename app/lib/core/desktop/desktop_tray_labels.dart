import 'dart:ui' show Locale;

import '../l10n/app_strings.dart';
import '../settings/app_preferences.dart';
import 'desktop_platform.dart';

/// Resolves the tray menu labels for a language preference, mirroring the
/// app's Chinese-first fallback for unsupported system locales.
DesktopTrayLabels desktopTrayLabelsFor(
  AppLocalePreference preference, {
  Locale? systemLocale,
}) {
  final Locale locale;
  if (preference == AppLocalePreference.zh) {
    locale = const Locale('zh');
  } else if (preference == AppLocalePreference.en) {
    locale = const Locale('en');
  } else {
    locale = systemLocale?.languageCode == 'en'
        ? const Locale('en')
        : const Locale('zh');
  }
  final AppStrings strings = AppStrings(locale);
  return DesktopTrayLabels(
    showWindow: strings.trayShowWindow,
    quit: strings.trayQuit,
    tooltip: strings.trayTooltip,
  );
}
