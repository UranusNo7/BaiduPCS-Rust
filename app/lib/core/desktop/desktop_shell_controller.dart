import 'dart:async';
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';

import 'desktop_notifications.dart';
import 'desktop_platform.dart';
import 'taskbar_progress.dart';
import 'window_state.dart';

/// Testable orchestration of the Windows desktop shell:
///
/// * remembers and restores window size / position / maximized state,
/// * hides to the tray instead of exiting when "close to tray" is on,
/// * shows and foregrounds the window on a tray click or second launch,
/// * exits for real only through the tray "Quit" item (or when close-to-tray
///   is off / the tray is unavailable).
///
/// All native work is delegated to the injected [DesktopPlatform]; timers and
/// close/quit decisions stay pure Dart and are covered by unit tests.
class DesktopShellController {
  DesktopShellController({
    required DesktopPlatform desktopPlatform,
    required WindowStateStore windowStateStore,
    bool initialCloseToTray = true,
    Duration saveDelay = const Duration(milliseconds: 450),
    DesktopLog? log,
  }) : _platform = desktopPlatform,
       _store = windowStateStore,
       _closeToTray = initialCloseToTray,
       _geometrySaveDelay = saveDelay,
       _log = log ?? _debugLog;

  static void _debugLog(String message) => debugPrint('[desktop] $message');

  final DesktopPlatform _platform;
  final WindowStateStore _store;
  final Duration _geometrySaveDelay;
  final DesktopLog _log;

  bool _closeToTray;
  bool _initialized = false;
  bool _trayAvailable = false;
  bool _quitting = false;
  bool _pendingActivate = false;
  bool _disposed = false;
  StreamSubscription<DesktopShellEvent>? _events;
  Timer? _saveTimer;
  Future<void> _flushChain = Future<void>.value();
  TaskbarProgressController? _taskbarProgress;
  DesktopNotificationController? _desktopNotifications;
  Future<void> Function()? _globalHotkeyCleanup;
  Future<void> _hotkeyToggleChain = Future<void>.value();

  /// Attaches the process-wide taskbar progress controller so a real exit
  /// clears any overlay before the window/taskbar button is destroyed.
  void attachTaskbarProgress(TaskbarProgressController? controller) {
    _taskbarProgress = controller;
  }

  /// Attaches the currently active desktop notification listener so a real
  /// exit cancels its Core event subscription and drops queued toasts before
  /// the window is destroyed. The notification bridge replaces this when the
  /// user toggles the setting (which rebuilds the controller).
  void attachDesktopNotifications(DesktopNotificationController? controller) {
    _desktopNotifications = controller;
  }

  /// Detaches [controller] only if it is still the attached listener, so a
  /// late disposal of a replaced controller cannot clear the newer one.
  void detachDesktopNotifications(DesktopNotificationController controller) {
    if (identical(_desktopNotifications, controller)) {
      _desktopNotifications = null;
    }
  }

  /// Registers the process-wide global hotkey controller's shutdown callback
  /// so a real exit unregisters the OS hotkey and removes its channel callback
  /// before the window is destroyed.
  void attachGlobalHotkeyCleanup(Future<void> Function() cleanup) {
    _globalHotkeyCleanup = cleanup;
  }

  /// Clears the hotkey shutdown callback only when it is still [cleanup], so
  /// a late provider disposal cannot detach a newer controller.
  void detachGlobalHotkeyCleanup(Future<void> Function() cleanup) {
    if (identical(_globalHotkeyCleanup, cleanup)) {
      _globalHotkeyCleanup = null;
    }
  }

  /// Whether the close button hides to the tray (true) or exits (false).
  /// Changes take effect immediately, no restart required.
  bool get closeToTray => _closeToTray;

  bool get isInitialized => _initialized;

  /// False when the tray could not be created; in that case closing the
  /// window exits normally so the user can never end up with a hidden window.
  bool get isTrayAvailable => _trayAvailable;

  bool get isQuitting => _quitting;

  bool get isDisposed => _disposed;

  /// Loads the remembered placement, initializes the window and tray, then
  /// drains any activation request that arrived while startup was in flight.
  Future<void> initialize({required DesktopTrayLabels trayLabels}) async {
    if (_initialized || _disposed) return;

    final DesktopWindowState? saved = await _store.load();
    List<Rect> workAreas = const <Rect>[];
    try {
      workAreas = await _platform.getDisplayWorkAreas();
    } catch (error) {
      _log('display lookup failed: $error');
    }
    final WindowLaunchPlacement placement = resolveWindowPlacement(
      saved: saved,
      workAreas: workAreas,
    );

    _events = _platform.events.listen(_handleEvent);
    try {
      await _platform.initializeWindow(
        title: kWindowTitle,
        placement: placement,
        preventClose: true,
      );
    } catch (_) {
      await _events?.cancel();
      _events = null;
      rethrow;
    }

    try {
      await _platform.initializeTray(labels: trayLabels);
      _trayAvailable = true;
    } catch (error) {
      // No tray means no way back from a hidden window: keep the close
      // button working by letting closes fall through to a real exit.
      _trayAvailable = false;
      _log('tray unavailable; closing the window will exit: $error');
      try {
        await _platform.setPreventClose(false);
      } catch (_) {
        // Best effort only.
      }
    }

    _initialized = true;
    if (_pendingActivate) {
      _pendingActivate = false;
      await showMainWindow();
    }
  }

  /// Applies the "close to tray" preference. Effective immediately.
  void setCloseToTray(bool enabled) {
    _closeToTray = enabled;
  }

  /// Restores/shows and foregrounds the main window. Requests that arrive
  /// before startup finishes are remembered and replayed once ready.
  Future<void> showMainWindow() async {
    if (_disposed || _quitting) return;
    if (!_initialized) {
      _pendingActivate = true;
      return;
    }
    try {
      await _platform.showAndFocus();
    } catch (error) {
      _log('failed to show main window: $error');
    }
  }

  /// Called when a second launch hands its arguments to this primary instance.
  void handleSecondInstance(List<String> arguments) {
    unawaited(showMainWindow());
  }

  /// Toggles the main window in response to the registered global hotkey:
  /// a visible, non-minimized window is hidden to the tray (same placement
  /// flush + hide path as close-to-tray, never exits); a hidden-to-tray or
  /// minimized window is restored, shown and focused. Calls are serialized so
  /// rapid hotkey presses cannot race the visibility read with the toggle.
  Future<void> toggleMainWindowFromHotkey() {
    final Future<void> run = _hotkeyToggleChain.then(
      (_) => _toggleMainWindowFromHotkeyNow(),
    );
    _hotkeyToggleChain = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  Future<void> _toggleMainWindowFromHotkeyNow() async {
    if (_disposed || _quitting) return;
    if (!_initialized) {
      _pendingActivate = true;
      return;
    }
    final bool visible;
    final bool minimized;
    try {
      visible = await _platform.isWindowVisible();
      minimized = visible && await _platform.isWindowMinimized();
    } catch (error) {
      _log('failed to read main window visibility: $error');
      return;
    }
    if (_disposed || _quitting) return;
    if (visible && !minimized) {
      await _hideMainWindowToTray();
    } else {
      await showMainWindow();
    }
  }

  /// Flushes placement and hides the main window. A quit/dispose racing the
  /// flush suppresses the hide so the window is never hidden during teardown.
  Future<void> _hideMainWindowToTray() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    await _flushWindowState();
    if (_disposed || _quitting) return;
    try {
      await _platform.hideToTray();
    } catch (error) {
      _log('failed to hide to tray: $error');
    }
  }

  /// Handles the native close request (close button / Alt+F4).
  Future<void> handleCloseRequested() async {
    if (_disposed || _quitting) return;
    if (_closeToTray && _trayAvailable) {
      await _hideMainWindowToTray();
      return;
    }
    await exitApplication();
  }

  /// Really exits: flushes the window placement, then removes the tray icon
  /// and destroys the window. Idempotent.
  Future<void> exitApplication() async {
    if (_quitting || _disposed) return;
    _quitting = true;
    _saveTimer?.cancel();
    _saveTimer = null;

    await _flushWindowState();
    // Hide the taskbar overlay before the taskbar button disappears and stop
    // accepting further progress updates while the window is being destroyed.
    try {
      await _taskbarProgress?.dispose();
    } catch (error) {
      _log('taskbar progress cleanup failed: $error');
    }
    // Stop native desktop notifications while the window is being torn down;
    // the listener is already gone from the tray, so no further toast should
    // appear for events arriving during shutdown.
    final DesktopNotificationController? notifications = _desktopNotifications;
    _desktopNotifications = null;
    try {
      notifications?.dispose();
    } catch (error) {
      _log('desktop notification cleanup failed: $error');
    }
    // Unregister the global hotkey and remove its channel callback while the
    // window (and Flutter engine) still exist.
    final Future<void> Function()? hotkeyCleanup = _globalHotkeyCleanup;
    _globalHotkeyCleanup = null;
    if (hotkeyCleanup != null) {
      try {
        await hotkeyCleanup();
      } catch (error) {
        _log('global hotkey cleanup failed: $error');
      }
    }
    final StreamSubscription<DesktopShellEvent>? events = _events;
    _events = null;
    await events?.cancel();

    try {
      await _platform.destroyTray();
    } catch (error) {
      _log('tray cleanup failed: $error');
    }
    _trayAvailable = false;
    try {
      await _platform.destroyWindow();
    } catch (error) {
      _log('window destroy failed: $error');
    }
  }

  /// Updates the tray menu/tooltip labels after a language change.
  Future<void> updateTrayLabels(DesktopTrayLabels labels) async {
    if (_disposed || _quitting || !_trayAvailable) return;
    try {
      await _platform.updateTrayLabels(labels);
    } catch (error) {
      _log('failed to update tray labels: $error');
    }
  }

  /// Enables/disables the current-user startup entry. Returns `false` when the
  /// native side could not apply it; callers should then keep the previous
  /// preference value and tell the user.
  Future<bool> setAutoStart(bool enabled) async {
    if (_disposed) return false;
    try {
      return await _platform.setAutoStart(enabled);
    } catch (error) {
      _log('failed to update launch at startup: $error');
      return false;
    }
  }

  /// Applies the persisted startup preference during launch without making
  /// startup fail when the registry cannot be written.
  Future<void> syncAutoStart(bool enabled) async {
    final bool applied = await setAutoStart(enabled);
    if (!applied) {
      _log('could not apply launch-at-startup=$enabled');
    }
  }

  /// Stops timers and event subscriptions. Does not destroy the window or the
  /// tray (use [exitApplication] for a real quit).
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _saveTimer?.cancel();
    _saveTimer = null;
    final StreamSubscription<DesktopShellEvent>? events = _events;
    _events = null;
    await events?.cancel();
  }

  void _handleEvent(DesktopShellEvent event) {
    switch (event) {
      case DesktopShellEvent.closeRequested:
        unawaited(handleCloseRequested());
      case DesktopShellEvent.windowMoved:
      case DesktopShellEvent.windowResized:
      case DesktopShellEvent.windowMaximized:
      case DesktopShellEvent.windowUnmaximized:
        _scheduleGeometrySave();
      case DesktopShellEvent.showWindowRequested:
        unawaited(showMainWindow());
      case DesktopShellEvent.quitRequested:
        unawaited(exitApplication());
    }
  }

  void _scheduleGeometrySave() {
    if (_disposed || _quitting || !_initialized) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(_geometrySaveDelay, () {
      _saveTimer = null;
      unawaited(_flushWindowState());
    });
  }

  /// Serialises captures so a debounced save and the quit flush can never
  /// overwrite a newer placement with an older one.
  Future<void> _flushWindowState() {
    final Future<void> run = _flushChain.then((_) => _captureAndSave());
    _flushChain = run;
    return run;
  }

  Future<void> _captureAndSave() async {
    try {
      final DesktopWindowState state = await _platform.captureWindowState();
      await _store.save(state);
    } catch (error) {
      _log('window state save skipped: $error');
    }
  }
}

/// Log sink for non-fatal desktop shell problems.
typedef DesktopLog = void Function(String message);
