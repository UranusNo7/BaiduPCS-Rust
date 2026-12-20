import 'package:flutter/material.dart';

/// Supported interface languages. [system] follows the OS locale, falling back
/// to Simplified Chinese for unsupported locales.
enum AppLocalePreference {
  system(null),
  zh(Locale('zh')),
  en(Locale('en'));

  const AppLocalePreference(this.locale);

  final Locale? locale;

  static AppLocalePreference fromName(Object? name) {
    for (final AppLocalePreference value in AppLocalePreference.values) {
      if (value.name == name) return value;
    }
    return AppLocalePreference.system;
  }
}

/// Rebuildable UI preferences owned by the client (never business data).
///
/// Includes the Windows desktop preferences ([closeToTray], default on,
/// [launchAtStartup], default off, [desktopNotificationsEnabled], default on,
/// and [desktopGlobalShortcutEnabled], default off / opt-in). The native side
/// effects (tray/window, registry Run entry, global hotkey registration) are
/// applied by the desktop shell controllers only during a real Windows desktop
/// launch; these fields are plain persisted state.
@immutable
class AppPreferences {
  const AppPreferences({
    this.themeMode = ThemeMode.system,
    this.locale = AppLocalePreference.system,
    this.closeToTray = true,
    this.launchAtStartup = false,
    this.desktopNotificationsEnabled = true,
    this.desktopGlobalShortcutEnabled = false,
  });

  final ThemeMode themeMode;
  final AppLocalePreference locale;

  /// Hide the main window to the system tray instead of exiting when the
  /// close button is pressed. Enabled by default.
  final bool closeToTray;

  /// Start the app automatically after the user signs in to Windows.
  final bool launchAtStartup;

  /// Show native Windows Toast notifications when a download, upload, folder
  /// download, auto-backup, share transfer or share-sync run reaches a terminal
  /// state (completed/failed; share-sync also cancelled). Enabled by default;
  /// only the real Windows desktop shell consumes it.
  final bool desktopNotificationsEnabled;

  /// Opt-in system-wide hotkey Ctrl+Alt+Shift+B that shows/hides the main
  /// window even while it is hidden to the tray or minimized. Disabled by
  /// default; registration only succeeds on a real Windows desktop with the
  /// runner's `baidupcs/global_hotkey` channel and is persisted here.
  final bool desktopGlobalShortcutEnabled;

  AppPreferences copyWith({
    ThemeMode? themeMode,
    AppLocalePreference? locale,
    bool? closeToTray,
    bool? launchAtStartup,
    bool? desktopNotificationsEnabled,
    bool? desktopGlobalShortcutEnabled,
  }) {
    return AppPreferences(
      themeMode: themeMode ?? this.themeMode,
      locale: locale ?? this.locale,
      closeToTray: closeToTray ?? this.closeToTray,
      launchAtStartup: launchAtStartup ?? this.launchAtStartup,
      desktopNotificationsEnabled:
          desktopNotificationsEnabled ?? this.desktopNotificationsEnabled,
      desktopGlobalShortcutEnabled:
          desktopGlobalShortcutEnabled ?? this.desktopGlobalShortcutEnabled,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'themeMode': themeMode.name,
    'locale': locale.name,
    'closeToTray': closeToTray,
    'launchAtStartup': launchAtStartup,
    'desktopNotificationsEnabled': desktopNotificationsEnabled,
    'desktopGlobalShortcutEnabled': desktopGlobalShortcutEnabled,
  };

  factory AppPreferences.fromJson(Map<String, dynamic> json) {
    return AppPreferences(
      themeMode: _themeModeFromName(json['themeMode']),
      locale: AppLocalePreference.fromName(json['locale']),
      closeToTray: json['closeToTray'] is bool
          ? json['closeToTray'] as bool
          : true,
      launchAtStartup: json['launchAtStartup'] is bool
          ? json['launchAtStartup'] as bool
          : false,
      desktopNotificationsEnabled: json['desktopNotificationsEnabled'] is bool
          ? json['desktopNotificationsEnabled'] as bool
          : true,
      desktopGlobalShortcutEnabled: json['desktopGlobalShortcutEnabled'] is bool
          ? json['desktopGlobalShortcutEnabled'] as bool
          : false,
    );
  }

  static ThemeMode _themeModeFromName(Object? name) {
    for (final ThemeMode mode in ThemeMode.values) {
      if (mode.name == name) return mode;
    }
    return ThemeMode.system;
  }

  @override
  bool operator ==(Object other) =>
      other is AppPreferences &&
      other.themeMode == themeMode &&
      other.locale == locale &&
      other.closeToTray == closeToTray &&
      other.launchAtStartup == launchAtStartup &&
      other.desktopNotificationsEnabled == desktopNotificationsEnabled &&
      other.desktopGlobalShortcutEnabled == desktopGlobalShortcutEnabled;

  @override
  int get hashCode => Object.hash(
    themeMode,
    locale,
    closeToTray,
    launchAtStartup,
    desktopNotificationsEnabled,
    desktopGlobalShortcutEnabled,
  );
}
