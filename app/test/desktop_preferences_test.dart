import 'package:baidupcs_app/core/desktop/desktop_platform.dart';
import 'package:baidupcs_app/core/desktop/desktop_tray_labels.dart';
import 'package:baidupcs_app/core/l10n/app_strings.dart';
import 'package:baidupcs_app/core/settings/app_preferences.dart';
import 'package:baidupcs_app/core/settings/preferences_controller.dart';
import 'package:baidupcs_app/core/settings/settings_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppPreferences desktop fields', () {
    test('close-to-tray defaults on, launch-at-startup defaults off', () {
      const AppPreferences prefs = AppPreferences();
      expect(prefs.closeToTray, isTrue);
      expect(prefs.launchAtStartup, isFalse);
      expect(prefs.toJson()['closeToTray'], isTrue);
      expect(prefs.toJson()['launchAtStartup'], isFalse);
    });

    test(
      'JSON round-trip keeps theme, locale and both desktop preferences',
      () {
        const AppPreferences prefs = AppPreferences(
          themeMode: ThemeMode.dark,
          locale: AppLocalePreference.en,
          closeToTray: false,
          launchAtStartup: true,
        );
        final AppPreferences decoded = AppPreferences.fromJson(prefs.toJson());
        expect(decoded, prefs);
        expect(decoded.hashCode, prefs.hashCode);
        expect(decoded.themeMode, ThemeMode.dark);
        expect(decoded.locale, AppLocalePreference.en);
        expect(decoded.closeToTray, isFalse);
        expect(decoded.launchAtStartup, isTrue);
      },
    );

    test('legacy JSON without desktop fields keeps the desktop defaults', () {
      final AppPreferences prefs = AppPreferences.fromJson(<String, dynamic>{
        'themeMode': 'light',
        'locale': 'en',
      });
      expect(prefs.themeMode, ThemeMode.light);
      expect(prefs.locale, AppLocalePreference.en);
      expect(prefs.closeToTray, isTrue);
      expect(prefs.launchAtStartup, isFalse);
    });

    test('non-boolean desktop values fall back to defaults', () {
      final AppPreferences prefs = AppPreferences.fromJson(<String, dynamic>{
        'closeToTray': 'no',
        'launchAtStartup': 1,
      });
      expect(prefs.closeToTray, isTrue);
      expect(prefs.launchAtStartup, isFalse);
    });

    test('copyWith changes one desktop field without touching the others', () {
      const AppPreferences prefs = AppPreferences(
        themeMode: ThemeMode.dark,
        locale: AppLocalePreference.en,
      );
      final AppPreferences next = prefs.copyWith(launchAtStartup: true);
      expect(next.launchAtStartup, isTrue);
      expect(next.closeToTray, isTrue);
      expect(next.themeMode, ThemeMode.dark);
      expect(next.locale, AppLocalePreference.en);
      expect(next, isNot(prefs));
      final AppPreferences back = next.copyWith(closeToTray: false);
      expect(back.closeToTray, isFalse);
      expect(back.launchAtStartup, isTrue);
    });
  });

  group('PreferencesController desktop persistence', () {
    test(
      'persists closeToTray and launchAtStartup alongside UI prefs',
      () async {
        final InMemorySettingsStore store = InMemorySettingsStore(
          const AppPreferences(
            themeMode: ThemeMode.dark,
            locale: AppLocalePreference.en,
          ),
        );
        final ProviderContainer container = ProviderContainer(
          overrides: [
            settingsStoreProvider.overrideWithValue(store),
            initialPreferencesProvider.overrideWithValue(store.value),
          ],
        );
        addTearDown(container.dispose);

        expect(container.read(closeToTrayProvider), isTrue);
        expect(container.read(launchAtStartupProvider), isFalse);

        final PreferencesController controller = container.read(
          preferencesControllerProvider.notifier,
        );
        await controller.setCloseToTray(false);
        expect(container.read(closeToTrayProvider), isFalse);
        expect(store.value.closeToTray, isFalse);
        expect(store.value.launchAtStartup, isFalse);
        expect(store.saved.last.closeToTray, isFalse);
        // Unrelated preferences are preserved.
        expect(
          container.read(preferencesControllerProvider).themeMode,
          ThemeMode.dark,
        );
        expect(
          container.read(preferencesControllerProvider).locale,
          AppLocalePreference.en,
        );

        await controller.setLaunchAtStartup(true);
        expect(container.read(launchAtStartupProvider), isTrue);
        expect(store.value.launchAtStartup, isTrue);
        expect(store.value.closeToTray, isFalse);
        expect(store.value.themeMode, ThemeMode.dark);
        expect(store.saved.last.launchAtStartup, isTrue);

        // Saving the same value again is a no-op.
        final int saves = store.saved.length;
        await controller.setCloseToTray(false);
        await controller.setLaunchAtStartup(true);
        expect(store.saved.length, saves);
      },
    );
  });

  group('desktop strings and tray labels', () {
    test('Chinese and English desktop strings are both provided', () {
      final AppStrings zh = AppStrings(const Locale('zh'));
      final AppStrings en = AppStrings(const Locale('en'));
      expect(zh.settingsDesktop, '桌面');
      expect(en.settingsDesktop, 'Desktop');
      expect(zh.desktopCloseToTray, '关闭窗口时最小化到托盘');
      expect(en.desktopCloseToTray, 'Minimize to tray on close');
      expect(zh.desktopLaunchAtStartup, '开机自启');
      expect(en.desktopLaunchAtStartup, 'Launch at startup');
      expect(
        zh.desktopCloseToTrayDescription,
        isNot(en.desktopCloseToTrayDescription),
      );
      expect(
        zh.desktopLaunchAtStartupDescription,
        isNot(en.desktopLaunchAtStartupDescription),
      );
      expect(zh.desktopSectionNote, isNot(en.desktopSectionNote));
      expect(zh.desktopAutoStartFailed, isNot(en.desktopAutoStartFailed));
      expect(zh.trayShowWindow, '显示主窗口');
      expect(zh.trayQuit, '退出应用');
      expect(en.trayShowWindow, 'Show main window');
      expect(en.trayQuit, 'Quit BaiduPCS');
      expect(zh.trayTooltip, contains('BaiduPCS'));
      expect(en.trayTooltip, contains('BaiduPCS'));
    });

    test(
      'tray labels follow the preference with Chinese-first system fallback',
      () {
        final DesktopTrayLabels zh = desktopTrayLabelsFor(
          AppLocalePreference.zh,
        );
        final DesktopTrayLabels en = desktopTrayLabelsFor(
          AppLocalePreference.en,
        );
        expect(zh.showWindow, '显示主窗口');
        expect(zh.quit, '退出应用');
        expect(en.showWindow, 'Show main window');
        expect(en.quit, 'Quit BaiduPCS');

        expect(
          desktopTrayLabelsFor(
            AppLocalePreference.system,
            systemLocale: const Locale('en', 'US'),
          ),
          en,
        );
        expect(
          desktopTrayLabelsFor(
            AppLocalePreference.system,
            systemLocale: const Locale('zh', 'CN'),
          ),
          zh,
        );
        // Unsupported system locales fall back to Chinese like the UI does.
        expect(
          desktopTrayLabelsFor(
            AppLocalePreference.system,
            systemLocale: const Locale('fr'),
          ),
          zh,
        );
        expect(desktopTrayLabelsFor(AppLocalePreference.system), zh);
        // An explicit preference always wins over the system locale.
        expect(
          desktopTrayLabelsFor(
            AppLocalePreference.en,
            systemLocale: const Locale('zh'),
          ),
          en,
        );
        expect(
          desktopTrayLabelsFor(
            AppLocalePreference.zh,
            systemLocale: const Locale('en'),
          ),
          zh,
        );
      },
    );
  });
}
