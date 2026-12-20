import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';

import 'window_state.dart';

/// Events pushed by the native desktop boundary into the shell controller.
enum DesktopShellEvent {
  /// The user tried to close the main window (close button / Alt+F4).
  closeRequested,
  windowMoved,
  windowResized,
  windowMaximized,
  windowUnmaximized,

  /// The tray icon was clicked or "Show main window" was chosen.
  showWindowRequested,

  /// "Quit" was chosen from the tray menu.
  quitRequested,
}

/// Localised labels for the tray icon and its context menu.
@immutable
class DesktopTrayLabels {
  const DesktopTrayLabels({
    required this.showWindow,
    required this.quit,
    required this.tooltip,
  });

  final String showWindow;
  final String quit;
  final String tooltip;

  @override
  bool operator ==(Object other) =>
      other is DesktopTrayLabels &&
      other.showWindow == showWindow &&
      other.quit == quit &&
      other.tooltip == tooltip;

  @override
  int get hashCode => Object.hash(showWindow, quit, tooltip);

  @override
  String toString() =>
      'DesktopTrayLabels(show: $showWindow, quit: $quit, tooltip: $tooltip)';
}

/// Thin injectable boundary over the native desktop capabilities: window
/// management, tray icon/menu and the "launch at startup" entry.
///
/// The production implementation lives in `windows_desktop_platform.dart` and
/// is only constructed during a real Windows desktop launch. Unit and widget
/// tests inject a fake implementing this interface, so they never touch
/// window_manager / tray_manager platform channels or the registry.
abstract interface class DesktopPlatform {
  /// Native-originated events (close requests, move/resize, tray clicks).
  Stream<DesktopShellEvent> get events;

  /// Display work areas in logical pixels, primary display first.
  Future<List<Rect>> getDisplayWorkAreas();

  /// Creates/configures the main window with the resolved [placement], arms
  /// close interception when [preventClose] is true, shows and focuses it.
  Future<void> initializeWindow({
    required String title,
    required WindowLaunchPlacement placement,
    required bool preventClose,
  });

  /// Restores (if minimized/hidden), shows and foregrounds the main window.
  Future<void> showAndFocus();

  /// Hides the window without closing it (close-to-tray).
  Future<void> hideToTray();

  /// Whether the main window is currently visible to the user. A minimized
  /// window still reports visible on Windows, so callers that need to toggle
  /// visibility must also check [isWindowMinimized].
  Future<bool> isWindowVisible();

  /// Whether the main window is currently minimized.
  Future<bool> isWindowMinimized();

  /// Really exits the window/process (after tray cleanup).
  Future<void> destroyWindow();

  Future<void> setPreventClose(bool preventClose);

  /// Reads the current placement (normal bounds + maximized flag).
  Future<DesktopWindowState> captureWindowState();

  /// Creates the tray icon and context menu ("Show main window" / "Quit").
  Future<void> initializeTray({required DesktopTrayLabels labels});

  Future<void> updateTrayLabels(DesktopTrayLabels labels);

  Future<void> destroyTray();

  /// Enables/disables the current-user startup entry. Returns `true` when the
  /// desired state was applied, `false` on failure (never throws).
  Future<bool> setAutoStart(bool enabled);
}
