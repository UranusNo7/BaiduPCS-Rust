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

/// Store whose save always fails; state must stay in memory and the failure
/// must be surfaced to callers so the settings UI can warn.
class _FailingSaveStore extends InMemorySettingsStore {
  _FailingSaveStore([super.value]);

  @override
  Future<void> save(AppPreferences preferences) async {
    throw StateError('disk full');
  }
}

void main() {
  group('AppPreferences.desktopNotificationsEnabled', () {
    test('defaults to true and is included in JSON', () {
      const AppPreferences prefs = AppPreferences();
      expect(prefs.desktopNotificationsEnabled, isTrue);
      expect(prefs.toJson()['desktopNotificationsEnabled'], isTrue);
    });

    test(
      'JSON round-trip keeps the notification preference with other prefs intact',
      () {
        const AppPreferences prefs = AppPreferences(
          themeMode: ThemeMode.dark,
          locale: AppLocalePreference.en,
          closeToTray: false,
          launchAtStartup: true,
          desktopNotificationsEnabled: false,
        );
        final AppPreferences decoded = AppPreferences.fromJson(prefs.toJson());
        expect(decoded, prefs);
        expect(decoded.hashCode, prefs.hashCode);
        expect(decoded.desktopNotificationsEnabled, isFalse);
        expect(decoded.themeMode, ThemeMode.dark);
        expect(decoded.locale, AppLocalePreference.en);
        expect(decoded.closeToTray, isFalse);
        expect(decoded.launchAtStartup, isTrue);
      },
    );

    test(
      'legacy JSON without the field keeps notifications enabled by default',
      () {
        final AppPreferences prefs = AppPreferences.fromJson(<String, dynamic>{
          'themeMode': 'light',
          'locale': 'en',
          'closeToTray': false,
          'launchAtStartup': true,
        });
        expect(prefs.desktopNotificationsEnabled, isTrue);
        expect(prefs.closeToTray, isFalse);
        expect(prefs.launchAtStartup, isTrue);
        expect(prefs.themeMode, ThemeMode.light);
      },
    );

    test('non-boolean notification values fall back to true', () {
      for (final Object? invalid in <Object?>[
        'false',
        0,
        1,
        null,
        <String>[],
        <String, Object?>{},
      ]) {
        final AppPreferences prefs = AppPreferences.fromJson(<String, dynamic>{
          'desktopNotificationsEnabled': invalid,
          'themeMode': 'dark',
        });
        expect(
          prefs.desktopNotificationsEnabled,
          isTrue,
          reason: 'invalid=$invalid',
        );
        expect(prefs.themeMode, ThemeMode.dark);
      }
    });

    test(
      'copyWith changes notifications without touching the other fields',
      () {
        const AppPreferences prefs = AppPreferences(
          themeMode: ThemeMode.dark,
          locale: AppLocalePreference.en,
          closeToTray: false,
          launchAtStartup: true,
        );
        final AppPreferences off = prefs.copyWith(
          desktopNotificationsEnabled: false,
        );
        expect(off.desktopNotificationsEnabled, isFalse);
        expect(off.themeMode, ThemeMode.dark);
        expect(off.locale, AppLocalePreference.en);
        expect(off.closeToTray, isFalse);
        expect(off.launchAtStartup, isTrue);
        expect(off, isNot(prefs));
        expect(off, isNot(prefs.copyWith()));
        final AppPreferences back = off.copyWith(themeMode: ThemeMode.light);
        expect(back.desktopNotificationsEnabled, isFalse);
      },
    );

    test('equality and hashCode include the notification preference', () {
      const AppPreferences on = AppPreferences();
      final AppPreferences off = on.copyWith(
        desktopNotificationsEnabled: false,
      );
      expect(on == off, isFalse);
      expect(on == on.copyWith(desktopNotificationsEnabled: true), isTrue);
      expect(
        on.copyWith(desktopNotificationsEnabled: true).hashCode,
        on.hashCode,
      );
    });
  });

  group('PreferencesController notification persistence', () {
    test(
      'defaults on; setting off/on updates the provider, state and store without touching others',
      () async {
        final InMemorySettingsStore store = InMemorySettingsStore(
          const AppPreferences(
            themeMode: ThemeMode.dark,
            locale: AppLocalePreference.en,
            closeToTray: false,
            launchAtStartup: true,
          ),
        );
        final ProviderContainer container = ProviderContainer(
          overrides: [
            settingsStoreProvider.overrideWithValue(store),
            initialPreferencesProvider.overrideWithValue(store.value),
          ],
        );
        addTearDown(container.dispose);

        expect(container.read(desktopNotificationsEnabledProvider), isTrue);

        final PreferencesController controller = container.read(
          preferencesControllerProvider.notifier,
        );
        await controller.setDesktopNotificationsEnabled(false);
        expect(container.read(desktopNotificationsEnabledProvider), isFalse);
        expect(store.value.desktopNotificationsEnabled, isFalse);
        expect(store.saved.last.desktopNotificationsEnabled, isFalse);
        // Unrelated prefs survive the update.
        expect(store.value.themeMode, ThemeMode.dark);
        expect(store.value.locale, AppLocalePreference.en);
        expect(store.value.closeToTray, isFalse);
        expect(store.value.launchAtStartup, isTrue);
        expect(container.read(closeToTrayProvider), isFalse);
        expect(container.read(launchAtStartupProvider), isTrue);

        // Saving the same value is a no-op.
        final int saves = store.saved.length;
        await controller.setDesktopNotificationsEnabled(false);
        expect(store.saved.length, saves);

        await controller.setDesktopNotificationsEnabled(true);
        expect(container.read(desktopNotificationsEnabledProvider), isTrue);
        expect(store.value.desktopNotificationsEnabled, isTrue);
        expect(store.saved.length, saves + 1);
        expect(store.saved.last.desktopNotificationsEnabled, isTrue);

        // Updating other prefs preserves the notification choice.
        await controller.setDesktopNotificationsEnabled(false);
        await controller.setCloseToTray(true);
        expect(store.value.desktopNotificationsEnabled, isFalse);
        expect(store.value.closeToTray, isTrue);
        await controller.setDesktopNotificationsEnabled(true);
        expect(store.value.closeToTray, isTrue);
        expect(store.value.themeMode, ThemeMode.dark);
      },
    );

    test('a persisted false is restored as off', () {
      final InMemorySettingsStore store = InMemorySettingsStore(
        const AppPreferences(desktopNotificationsEnabled: false),
      );
      final ProviderContainer container = ProviderContainer(
        overrides: [
          settingsStoreProvider.overrideWithValue(store),
          initialPreferencesProvider.overrideWithValue(store.value),
        ],
      );
      addTearDown(container.dispose);
      expect(container.read(desktopNotificationsEnabledProvider), isFalse);
      expect(
        container
            .read(preferencesControllerProvider)
            .desktopNotificationsEnabled,
        isFalse,
      );
    });

    test(
      'a failing store keeps the new value in memory and propagates the error for the UI warning',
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
          controller.setDesktopNotificationsEnabled(false),
          throwsA(isA<StateError>()),
        );
        // In-memory state reflects the user's choice immediately.
        expect(container.read(desktopNotificationsEnabledProvider), isFalse);
        expect(
          container
              .read(preferencesControllerProvider)
              .desktopNotificationsEnabled,
          isFalse,
        );
        // The failed save did not overwrite the store.
        expect(store.value.desktopNotificationsEnabled, isTrue);
        expect(store.saved, isEmpty);
        // Unrelated preferences remain intact in memory.
        expect(
          container.read(preferencesControllerProvider).themeMode,
          ThemeMode.dark,
        );

        await expectLater(
          controller.setDesktopNotificationsEnabled(true),
          throwsA(isA<StateError>()),
        );
        expect(container.read(desktopNotificationsEnabledProvider), isTrue);
      },
    );
  });

  group('FileSettingsStore notification preference', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('baidupcs_notif_prefs_');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    FileSettingsStore storeIn(Directory directory) {
      return FileSettingsStore(directoryProvider: () async => directory);
    }

    test('missing file loads the default (notifications on)', () async {
      final AppPreferences prefs = await storeIn(tempDir).load();
      expect(prefs.desktopNotificationsEnabled, isTrue);
    });

    test(
      'saving false writes the JSON field and a fresh store reads it back as false',
      () async {
        final FileSettingsStore store = storeIn(tempDir);
        await store.save(
          const AppPreferences(
            themeMode: ThemeMode.dark,
            locale: AppLocalePreference.en,
            closeToTray: false,
            launchAtStartup: true,
            desktopNotificationsEnabled: false,
          ),
        );
        final File file = File(p.join(tempDir.path, 'ui_preferences.json'));
        expect(file.existsSync(), isTrue);
        final Map<String, dynamic> json =
            jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        expect(json['desktopNotificationsEnabled'], isFalse);
        expect(json['closeToTray'], isFalse);
        expect(json['launchAtStartup'], isTrue);

        // Simulates a restart: new store instance, same directory.
        final AppPreferences loaded = await storeIn(tempDir).load();
        expect(loaded.desktopNotificationsEnabled, isFalse);
        expect(loaded.themeMode, ThemeMode.dark);
        expect(loaded.locale, AppLocalePreference.en);
        expect(loaded.closeToTray, isFalse);
        expect(loaded.launchAtStartup, isTrue);

        await storeIn(
          tempDir,
        ).save(loaded.copyWith(desktopNotificationsEnabled: true));
        final AppPreferences reopened = await storeIn(tempDir).load();
        expect(reopened.desktopNotificationsEnabled, isTrue);
      },
    );

    test('corrupt JSON falls back to defaults (notifications on)', () async {
      await File(
        p.join(tempDir.path, 'ui_preferences.json'),
      ).writeAsString('{ this is not valid json');
      final AppPreferences prefs = await storeIn(tempDir).load();
      expect(prefs.desktopNotificationsEnabled, isTrue);
      expect(prefs, const AppPreferences());
    });

    test('non-map JSON / wrong field type fall back safely to true', () async {
      final File file = File(p.join(tempDir.path, 'ui_preferences.json'));
      await file.writeAsString('[1, 2, 3]');
      expect(
        (await storeIn(tempDir).load()).desktopNotificationsEnabled,
        isTrue,
      );

      await file.writeAsString(
        '{"themeMode":"dark","desktopNotificationsEnabled":"off"}',
      );
      final AppPreferences prefs = await storeIn(tempDir).load();
      expect(prefs.desktopNotificationsEnabled, isTrue);
      expect(prefs.themeMode, ThemeMode.dark);
    });

    test(
      'an unwritable destination is swallowed (save completes, load falls back to defaults)',
      () async {
        // Use a regular file as the parent: creating the subdirectory / writing
        // the preferences file cannot succeed on Windows.
        final File blocker = File(p.join(tempDir.path, 'not-a-directory'));
        await blocker.writeAsString('block');
        final Directory impossible = Directory(p.join(blocker.path, 'prefs'));
        final FileSettingsStore store = storeIn(impossible);

        await expectLater(
          store.save(const AppPreferences(desktopNotificationsEnabled: false)),
          completes,
        );
        await expectLater(store.load(), completion(const AppPreferences()));
        expect(impossible.existsSync(), isFalse);
      },
    );
  });

  group('notification desktop strings', () {
    test('Chinese and English title/description/save warning are provided', () {
      final AppStrings zh = AppStrings(const Locale('zh'));
      final AppStrings en = AppStrings(const Locale('en'));
      expect(zh.desktopNotifications, '任务完成或失败时显示系统通知');
      expect(
        en.desktopNotifications,
        'Show system notifications when tasks finish or fail',
      );
      expect(zh.desktopNotificationsDescription, contains('Windows 通知'));
      expect(
        en.desktopNotificationsDescription,
        contains('Windows notification'),
      );
      expect(
        zh.desktopNotificationsDescription,
        isNot(en.desktopNotificationsDescription),
      );
      expect(zh.desktopNotificationsSaveFailed, contains('无法保存'));
      expect(en.desktopNotificationsSaveFailed, contains('couldn’t be saved'));
      expect(
        zh.desktopNotificationsSaveFailed,
        isNot(en.desktopNotificationsSaveFailed),
      );
    });
  });
}
