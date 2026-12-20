import 'dart:convert';
import 'dart:io';

import 'package:baidupcs_app/core/l10n/app_strings.dart';
import 'package:baidupcs_app/core/settings/app_preferences.dart';
import 'package:baidupcs_app/core/settings/preferences_controller.dart';
import 'package:baidupcs_app/core/settings/settings_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _FailingSaveStore extends InMemorySettingsStore {
  _FailingSaveStore([super.value]);

  @override
  Future<void> save(AppPreferences preferences) async {
    throw StateError('disk full');
  }
}

void main() {
  group('AppPreferences.desktopGlobalShortcutEnabled', () {
    test('defaults to false (opt-in) and is included in JSON', () {
      const AppPreferences prefs = AppPreferences();
      expect(prefs.desktopGlobalShortcutEnabled, isFalse);
      expect(prefs.toJson()['desktopGlobalShortcutEnabled'], isFalse);
      // Existing notification opt-out default stays on and independent.
      expect(prefs.desktopNotificationsEnabled, isTrue);
    });

    test(
      'JSON round-trip preserves notifications on and shortcut on independently',
      () {
        const AppPreferences prefs = AppPreferences(
          themeMode: ThemeMode.dark,
          locale: AppLocalePreference.en,
          closeToTray: false,
          launchAtStartup: true,
          desktopNotificationsEnabled: false,
          desktopGlobalShortcutEnabled: true,
        );
        final AppPreferences decoded = AppPreferences.fromJson(prefs.toJson());
        expect(decoded, prefs);
        expect(decoded.hashCode, prefs.hashCode);
        expect(decoded.desktopNotificationsEnabled, isFalse);
        expect(decoded.desktopGlobalShortcutEnabled, isTrue);
        expect(decoded.closeToTray, isFalse);
        expect(decoded.launchAtStartup, isTrue);
        expect(decoded.themeMode, ThemeMode.dark);
        expect(decoded.locale, AppLocalePreference.en);
      },
    );

    test('legacy JSON without the field keeps shortcuts off', () {
      final AppPreferences prefs = AppPreferences.fromJson(<String, dynamic>{
        'themeMode': 'light',
        'locale': 'en',
        'closeToTray': false,
        'launchAtStartup': true,
        'desktopNotificationsEnabled': false,
      });
      expect(prefs.desktopGlobalShortcutEnabled, isFalse);
      expect(prefs.desktopNotificationsEnabled, isFalse);
      expect(prefs.themeMode, ThemeMode.light);
      expect(prefs.launchAtStartup, isTrue);
    });

    test('non-boolean shortcut values fall back to false', () {
      for (final Object? invalid in <Object?>[
        'true',
        1,
        0,
        null,
        <String>[],
        <String, Object?>{},
      ]) {
        final AppPreferences prefs = AppPreferences.fromJson(<String, dynamic>{
          'desktopGlobalShortcutEnabled': invalid,
          'themeMode': 'dark',
        });
        expect(
          prefs.desktopGlobalShortcutEnabled,
          isFalse,
          reason: 'invalid=$invalid',
        );
        expect(prefs.themeMode, ThemeMode.dark);
      }
    });

    test('copyWith toggles shortcut without changing other fields', () {
      const AppPreferences prefs = AppPreferences(
        themeMode: ThemeMode.dark,
        locale: AppLocalePreference.en,
        closeToTray: false,
        launchAtStartup: true,
        desktopNotificationsEnabled: false,
      );
      final AppPreferences on = prefs.copyWith(
        desktopGlobalShortcutEnabled: true,
      );
      expect(on.desktopGlobalShortcutEnabled, isTrue);
      expect(on.desktopNotificationsEnabled, isFalse);
      expect(on.themeMode, ThemeMode.dark);
      expect(on.locale, AppLocalePreference.en);
      expect(on.closeToTray, isFalse);
      expect(on.launchAtStartup, isTrue);
      expect(on, isNot(prefs));
      final AppPreferences back = on.copyWith(
        desktopNotificationsEnabled: true,
      );
      expect(back.desktopGlobalShortcutEnabled, isTrue);
      expect(back.desktopNotificationsEnabled, isTrue);
    });

    test('equality and hashCode include the shortcut preference', () {
      const AppPreferences off = AppPreferences();
      final AppPreferences on = off.copyWith(
        desktopGlobalShortcutEnabled: true,
      );
      expect(on == off, isFalse);
      expect(off == off.copyWith(desktopGlobalShortcutEnabled: false), isTrue);
      expect(
        off.hashCode,
        off.copyWith(desktopGlobalShortcutEnabled: false).hashCode,
      );
      expect(
        on.hashCode,
        on.copyWith(desktopGlobalShortcutEnabled: true).hashCode,
      );
    });
  });

  group('PreferencesController global shortcut persistence', () {
    test(
      'default false; set true/false updates provider, state and store while preserving other prefs',
      () async {
        final InMemorySettingsStore store = InMemorySettingsStore(
          const AppPreferences(
            themeMode: ThemeMode.dark,
            locale: AppLocalePreference.en,
            closeToTray: false,
            launchAtStartup: true,
            desktopNotificationsEnabled: false,
          ),
        );
        final ProviderContainer container = ProviderContainer(
          overrides: [
            settingsStoreProvider.overrideWithValue(store),
            initialPreferencesProvider.overrideWithValue(store.value),
          ],
        );
        addTearDown(container.dispose);
        expect(container.read(desktopGlobalShortcutEnabledProvider), isFalse);

        final PreferencesController controller = container.read(
          preferencesControllerProvider.notifier,
        );
        await controller.setDesktopGlobalShortcutEnabled(true);
        expect(container.read(desktopGlobalShortcutEnabledProvider), isTrue);
        expect(store.value.desktopGlobalShortcutEnabled, isTrue);
        expect(store.saved.last.desktopGlobalShortcutEnabled, isTrue);
        expect(store.value.themeMode, ThemeMode.dark);
        expect(store.value.locale, AppLocalePreference.en);
        expect(store.value.closeToTray, isFalse);
        expect(store.value.launchAtStartup, isTrue);
        expect(store.value.desktopNotificationsEnabled, isFalse);

        final int saves = store.saved.length;
        await controller.setDesktopGlobalShortcutEnabled(true);
        expect(store.saved.length, saves);

        await controller.setDesktopGlobalShortcutEnabled(false);
        expect(container.read(desktopGlobalShortcutEnabledProvider), isFalse);
        expect(store.value.desktopGlobalShortcutEnabled, isFalse);
        expect(store.saved.length, saves + 1);
        expect(store.saved.last.desktopGlobalShortcutEnabled, isFalse);
        expect(store.value.desktopNotificationsEnabled, isFalse);
        expect(store.value.closeToTray, isFalse);

        // Subsequent unrelated modifications preserve the shortcut preference.
        await controller.setDesktopGlobalShortcutEnabled(true);
        await controller.setCloseToTray(true);
        expect(store.value.desktopGlobalShortcutEnabled, isTrue);
        expect(store.value.closeToTray, isTrue);
        expect(store.value.themeMode, ThemeMode.dark);
      },
    );

    test('a persisted true is restored as on', () {
      final InMemorySettingsStore store = InMemorySettingsStore(
        const AppPreferences(desktopGlobalShortcutEnabled: true),
      );
      final ProviderContainer container = ProviderContainer(
        overrides: [
          settingsStoreProvider.overrideWithValue(store),
          initialPreferencesProvider.overrideWithValue(store.value),
        ],
      );
      addTearDown(container.dispose);
      expect(container.read(desktopGlobalShortcutEnabledProvider), isTrue);
      expect(
        container
            .read(preferencesControllerProvider)
            .desktopGlobalShortcutEnabled,
        isTrue,
      );
    });

    test(
      'failing store keeps the new value in memory and propagates the error for the UI warning',
      () async {
        final _FailingSaveStore store = _FailingSaveStore(
          const AppPreferences(themeMode: ThemeMode.dark),
        );
        final ProviderContainer container = ProviderContainer(
          overrides: [
            settingsStoreProvider.overrideWithValue(store),
            initialPreferencesProvider.overrideWithValue(store.value),
          ],
        );
        addTearDown(container.dispose);
        final PreferencesController controller = container.read(
          preferencesControllerProvider.notifier,
        );
        await expectLater(
          controller.setDesktopGlobalShortcutEnabled(true),
          throwsA(isA<StateError>()),
        );
        expect(container.read(desktopGlobalShortcutEnabledProvider), isTrue);
        expect(controller.state.desktopGlobalShortcutEnabled, isTrue);
        expect(controller.state.themeMode, ThemeMode.dark);
        expect(store.value.desktopGlobalShortcutEnabled, isFalse);
        expect(store.saved, isEmpty);

        await expectLater(
          controller.setDesktopGlobalShortcutEnabled(false),
          throwsA(isA<StateError>()),
        );
        expect(container.read(desktopGlobalShortcutEnabledProvider), isFalse);
        expect(controller.state.themeMode, ThemeMode.dark);
      },
    );
  });

  group('FileSettingsStore global shortcut preference', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('baidupcs_hotkey_prefs_');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    FileSettingsStore storeIn(Directory directory) {
      return FileSettingsStore(directoryProvider: () async => directory);
    }

    test('missing file loads shortcut off', () async {
      final AppPreferences prefs = await storeIn(tempDir).load();
      expect(prefs.desktopGlobalShortcutEnabled, isFalse);
    });

    test(
      'saving true writes the JSON field and a fresh store restores it',
      () async {
        final FileSettingsStore store = storeIn(tempDir);
        await store.save(
          const AppPreferences(
            themeMode: ThemeMode.dark,
            desktopGlobalShortcutEnabled: true,
          ),
        );
        final File file = File(p.join(tempDir.path, 'ui_preferences.json'));
        final Map<String, dynamic> json =
            jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        expect(json['desktopGlobalShortcutEnabled'], isTrue);
        expect(json['desktopNotificationsEnabled'], isTrue);

        final AppPreferences loaded = await storeIn(tempDir).load();
        expect(loaded.desktopGlobalShortcutEnabled, isTrue);
        expect(loaded.themeMode, ThemeMode.dark);

        await storeIn(
          tempDir,
        ).save(loaded.copyWith(desktopGlobalShortcutEnabled: false));
        final AppPreferences reopened = await storeIn(tempDir).load();
        expect(reopened.desktopGlobalShortcutEnabled, isFalse);
      },
    );

    test(
      'corrupt JSON, non-map JSON and wrong field type fall back to false',
      () async {
        final File file = File(p.join(tempDir.path, 'ui_preferences.json'));
        await file.writeAsString('{ not json');
        AppPreferences prefs = await storeIn(tempDir).load();
        expect(prefs.desktopGlobalShortcutEnabled, isFalse);
        expect(prefs, const AppPreferences());

        await file.writeAsString('[true]');
        prefs = await storeIn(tempDir).load();
        expect(prefs.desktopGlobalShortcutEnabled, isFalse);

        await file.writeAsString(
          '{"themeMode":"dark","desktopGlobalShortcutEnabled":"yes"}',
        );
        prefs = await storeIn(tempDir).load();
        expect(prefs.desktopGlobalShortcutEnabled, isFalse);
        expect(prefs.themeMode, ThemeMode.dark);
      },
    );

    test(
      'unwritable destination is swallowed and load still falls back to defaults',
      () async {
        final File blocker = File(p.join(tempDir.path, 'blocker'));
        await blocker.writeAsString('x');
        final FileSettingsStore store = storeIn(
          Directory(p.join(blocker.path, 'cannot-create')),
        );
        await expectLater(
          store.save(const AppPreferences(desktopGlobalShortcutEnabled: true)),
          completes,
        );
        await expectLater(store.load(), completion(const AppPreferences()));
      },
    );
  });

  group('global shortcut desktop strings', () {
    test(
      'Chinese and English titles, descriptions, status and errors are provided',
      () {
        final AppStrings zh = AppStrings(const Locale('zh'));
        final AppStrings en = AppStrings(const Locale('en'));
        expect(zh.desktopGlobalShortcut, '全局快捷键（Ctrl+Alt+Shift+B）显示/隐藏主窗口');
        expect(
          en.desktopGlobalShortcut,
          'Global shortcut (Ctrl+Alt+Shift+B) to show or hide the main window',
        );
        expect(
          zh.desktopGlobalShortcutDescription,
          contains('Ctrl+Alt+Shift+B'),
        );
        expect(zh.desktopGlobalShortcutDescription, contains('隐藏到托盘'));
        expect(
          en.desktopGlobalShortcutDescription,
          contains('hidden to the tray'),
        );
        expect(
          zh.desktopGlobalShortcutDescription,
          isNot(en.desktopGlobalShortcutDescription),
        );
        expect(zh.desktopGlobalShortcutActive, contains('Ctrl+Alt+Shift+B'));
        expect(en.desktopGlobalShortcutActive, contains('Ctrl+Alt+Shift+B'));
        expect(
          zh.desktopGlobalShortcutBusy,
          isNot(en.desktopGlobalShortcutBusy),
        );
        expect(
          zh.desktopGlobalShortcutUnavailable,
          isNot(en.desktopGlobalShortcutUnavailable),
        );
        expect(
          zh.desktopGlobalShortcutUnsupported,
          isNot(en.desktopGlobalShortcutUnsupported),
        );
        expect(zh.desktopGlobalShortcutChannelUnavailable, contains('原生通道'));
        expect(en.desktopGlobalShortcutChannelUnavailable, contains('native'));
        expect(
          zh.desktopGlobalShortcutFailedWithCode(1409, '已占用'),
          contains('1409'),
        );
        expect(
          en.desktopGlobalShortcutFailedWithCode(1409, 'Already registered.'),
          allOf(contains('1409'), contains('Already registered.')),
        );
        expect(zh.desktopGlobalShortcutFailed('boom'), contains('boom'));
        expect(en.desktopGlobalShortcutFailed('boom'), contains('boom'));
        expect(zh.desktopGlobalShortcutSaveFailed, contains('无法保存'));
        expect(
          en.desktopGlobalShortcutSaveFailed,
          contains('couldn’t be saved'),
        );
        expect(zh.desktopGlobalShortcutRetry, '重试');
        expect(en.desktopGlobalShortcutRetry, 'Retry');
      },
    );
  });
}
