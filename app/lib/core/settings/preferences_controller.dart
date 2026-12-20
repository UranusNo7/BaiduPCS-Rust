import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_preferences.dart';
import 'settings_store.dart';

/// Overridden in `main()` after loading persisted preferences; tests can
/// override it with an [InMemorySettingsStore].
final settingsStoreProvider = Provider<SettingsStore>(
  (Ref ref) => InMemorySettingsStore(),
);

/// Preferences available synchronously on the very first frame.
final initialPreferencesProvider = Provider<AppPreferences>(
  (Ref ref) => const AppPreferences(),
);

final preferencesControllerProvider =
    NotifierProvider<PreferencesController, AppPreferences>(
      PreferencesController.new,
    );

final themeModeProvider = Provider<ThemeMode>(
  (Ref ref) => ref.watch(
    preferencesControllerProvider.select(
      (AppPreferences preferences) => preferences.themeMode,
    ),
  ),
);

final localePreferenceProvider = Provider<AppLocalePreference>(
  (Ref ref) => ref.watch(
    preferencesControllerProvider.select(
      (AppPreferences preferences) => preferences.locale,
    ),
  ),
);

/// Whether closing the main window should hide it to the tray. Persisted with
/// the other UI preferences; the desktop shell reads it when a close arrives.
final closeToTrayProvider = Provider<bool>(
  (Ref ref) => ref.watch(
    preferencesControllerProvider.select(
      (AppPreferences preferences) => preferences.closeToTray,
    ),
  ),
);

/// Whether the app should launch automatically at Windows sign-in.
final launchAtStartupProvider = Provider<bool>(
  (Ref ref) => ref.watch(
    preferencesControllerProvider.select(
      (AppPreferences preferences) => preferences.launchAtStartup,
    ),
  ),
);

/// Whether terminal task events should raise native Windows Toast
/// notifications. Persisted with the other UI preferences (default on); the
/// desktop notification controller watches this value so switches take effect
/// immediately without a restart.
final desktopNotificationsEnabledProvider = Provider<bool>(
  (Ref ref) => ref.watch(
    preferencesControllerProvider.select(
      (AppPreferences preferences) => preferences.desktopNotificationsEnabled,
    ),
  ),
);

/// Whether the opt-in Windows global shortcut (Ctrl+Alt+Shift+B show/hide)
/// is enabled in the persisted preferences. Defaults to false. The
/// [GlobalHotkeyController] writes this only after native registration
/// succeeds, or sets it back to false after disabling/unregistering.
final desktopGlobalShortcutEnabledProvider = Provider<bool>(
  (Ref ref) => ref.watch(
    preferencesControllerProvider.select(
      (AppPreferences preferences) => preferences.desktopGlobalShortcutEnabled,
    ),
  ),
);

/// Single source of truth for theme mode + language + desktop preferences.
/// Updates are applied immediately and persisted asynchronously through
/// [SettingsStore].
class PreferencesController extends Notifier<AppPreferences> {
  @override
  AppPreferences build() => ref.watch(initialPreferencesProvider);

  Future<void> setThemeMode(ThemeMode mode) =>
      _persist(state.copyWith(themeMode: mode));

  Future<void> setLocale(AppLocalePreference locale) =>
      _persist(state.copyWith(locale: locale));

  /// Takes effect immediately (the next close request is handled by
  /// `DesktopShellController` with the new value) and is persisted.
  Future<void> setCloseToTray(bool value) =>
      _persist(state.copyWith(closeToTray: value));

  /// Persists the preference. The Windows registry entry is updated by the
  /// settings page before calling this, so a failed native write never flips
  /// the switch.
  Future<void> setLaunchAtStartup(bool value) =>
      _persist(state.copyWith(launchAtStartup: value));

  /// Takes effect immediately (the desktop notification controller watches
  /// this preference) and is persisted with the other UI preferences. If the
  /// injected store fails the in-memory state still reflects [value]; settings
  /// UI catches the error and shows a save warning while keeping the switch.
  Future<void> setDesktopNotificationsEnabled(bool value) =>
      _persist(state.copyWith(desktopNotificationsEnabled: value));

  /// Persists the global shortcut choice. The settings flow calls this only
  /// after the native `register()` succeeded (enable) or after the disable
  /// path unregistered (best effort); a failed save still keeps the new value
  /// in memory so the switch and the live native registration cannot diverge
  /// during this session. Callers catch the error and show a save warning.
  Future<void> setDesktopGlobalShortcutEnabled(bool value) =>
      _persist(state.copyWith(desktopGlobalShortcutEnabled: value));

  Future<void> _persist(AppPreferences next) async {
    if (next == state) return;
    state = next;
    await ref.read(settingsStoreProvider).save(next);
  }
}
