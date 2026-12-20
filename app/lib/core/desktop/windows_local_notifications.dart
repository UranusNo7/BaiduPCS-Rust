import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:local_notifier/local_notifier.dart';

import 'desktop_notifications.dart';

/// AppUserModelId / display name handed to `LocalNotifier.setup`.
const String kDesktopNotificationAppName = 'BaiduPCS';

/// Test seam for `localNotifier.setup`.
typedef WindowsNotificationSetup = Future<void> Function();

/// Test seam for creating + showing one `LocalNotification`.
typedef WindowsNotificationShow =
    Future<void> Function({required String title, required String body});

/// Real Windows Toast implementation backed by `local_notifier` (WinToast).
///
/// `localNotifier.setup(appName: 'BaiduPCS')` is invoked lazily on the first
/// [show] and exactly once after it succeeds. Concurrent first shows share one
/// setup attempt; a failed setup is retried by a later show. The plugin uses
/// WinToast's default shortcut policy, so on Windows the first successful
/// setup registers a per-user Start Menu shortcut named `BaiduPCS.lnk` (needed
/// for a Win32 app to own a toast identity) and sets the process AUMID.
///
/// This class never checks or touches a platform channel in its constructor;
/// unit tests inject [setup] and [show], and production only constructs it on
/// a real Windows desktop launch with the real Core available.
class WindowsLocalNotificationPlatform implements DesktopNotificationPlatform {
  WindowsLocalNotificationPlatform({
    String appName = kDesktopNotificationAppName,
    WindowsNotificationSetup? setup,
    WindowsNotificationShow? show,
    bool Function()? isWindows,
  }) : _setup = setup ?? (() => localNotifier.setup(appName: appName)),
       _show = show ?? _showLocalNotification,
       _isWindows = isWindows ?? _defaultIsWindows;

  final WindowsNotificationSetup _setup;
  final WindowsNotificationShow _show;
  final bool Function() _isWindows;

  bool _initialized = false;
  Future<void>? _initializing;

  static bool _defaultIsWindows() => !kIsWeb && Platform.isWindows;

  static Future<void> _showLocalNotification({
    required String title,
    required String body,
  }) {
    return LocalNotification(title: title, body: body).show();
  }

  /// Whether setup has completed successfully at least once.
  bool get isInitialized => _initialized;

  @override
  Future<void> show({required String title, required String body}) async {
    await _ensureInitialized();
    await _show(title: title, body: body);
  }

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    final Future<void>? inFlight = _initializing;
    if (inFlight != null) {
      await inFlight;
      if (_initialized) return;
    }
    final Future<void> attempt = _initialize();
    _initializing = attempt;
    try {
      await attempt;
    } finally {
      if (identical(_initializing, attempt)) _initializing = null;
    }
  }

  Future<void> _initialize() async {
    if (!_isWindows()) {
      throw UnsupportedError(
        'Windows local notifications are only available on Windows desktop.',
      );
    }
    await _setup();
    _initialized = true;
  }
}
