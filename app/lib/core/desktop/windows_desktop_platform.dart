import 'dart:async';
import 'dart:io';
import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter/foundation.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'desktop_platform.dart';
import 'window_state.dart';
import 'windows_auto_start.dart';

/// Real Windows implementation of [DesktopPlatform].
///
/// Wraps `window_manager` (window placement, close interception, hide/show),
/// `tray_manager` (tray icon + context menu), `screen_retriever` (work areas)
/// and the registry-backed startup entry. It is constructed only by `main()`
/// during a real Windows desktop launch; importing this file does not call any
/// platform channel. All calls happen inside asynchronous methods.
class WindowsDesktopPlatform
    with WindowListener, TrayListener
    implements DesktopPlatform {
  WindowsDesktopPlatform({
    AutoStartService? autoStart,
    this.trayIconAsset = 'assets/tray.ico',
    this.autoStartName = 'BaiduPCS',
  }) : _autoStart =
           autoStart ??
           WindowsRegistryAutoStart(
             valueName: autoStartName,
             executablePath: Platform.resolvedExecutable,
           );

  static const String _showWindowKey = 'show-main-window';
  static const String _quitKey = 'quit-app';

  final AutoStartService _autoStart;
  final String trayIconAsset;
  final String autoStartName;
  final StreamController<DesktopShellEvent> _events =
      StreamController<DesktopShellEvent>.broadcast();

  Rect? _lastNormalBounds;
  bool _windowListenersAttached = false;
  bool _trayListenersAttached = false;
  bool _trayCreated = false;

  @override
  Stream<DesktopShellEvent> get events => _events.stream;

  @override
  Future<List<Rect>> getDisplayWorkAreas() async {
    final List<Rect> areas = <Rect>[];
    Rect fromDisplay(Display display) {
      final Offset position = display.visiblePosition ?? Offset.zero;
      final Size size = display.visibleSize ?? display.size;
      return position & size;
    }

    bool sameRect(Rect a, Rect b) =>
        (a.left - b.left).abs() < 1 &&
        (a.top - b.top).abs() < 1 &&
        (a.width - b.width).abs() < 1 &&
        (a.height - b.height).abs() < 1;

    try {
      areas.add(fromDisplay(await screenRetriever.getPrimaryDisplay()));
    } catch (error) {
      debugPrint('[desktop] primary display lookup failed: $error');
    }
    try {
      for (final Display display in await screenRetriever.getAllDisplays()) {
        final Rect area = fromDisplay(display);
        if (!areas.any((Rect existing) => sameRect(existing, area))) {
          areas.add(area);
        }
      }
    } catch (error) {
      debugPrint('[desktop] display list lookup failed: $error');
    }
    return areas;
  }

  @override
  Future<void> initializeWindow({
    required String title,
    required WindowLaunchPlacement placement,
    required bool preventClose,
  }) async {
    await windowManager.ensureInitialized();
    windowManager.addListener(this);
    _windowListenersAttached = true;

    final WindowOptions options = WindowOptions(
      title: title,
      size: placement.size,
      minimumSize: kMinimumWindowSize,
      center: placement.position == null,
    );
    await windowManager.waitUntilReadyToShow(options, () {});

    final Offset? position = placement.position;
    if (position != null) {
      final Rect rect = Rect.fromLTWH(
        position.dx,
        position.dy,
        placement.size.width,
        placement.size.height,
      );
      await windowManager.setBounds(rect, animate: false);
      _lastNormalBounds = rect;
    }

    if (placement.maximized) {
      await windowManager.maximize();
    }
    await windowManager.setPreventClose(preventClose);
    await windowManager.show();
    await windowManager.focus();
  }

  @override
  Future<void> showAndFocus() async {
    // show() restores the window first when it is minimized, then makes it
    // visible; focus() raises it to the foreground.
    await windowManager.show();
    await windowManager.focus();
  }

  @override
  Future<void> hideToTray() async {
    await windowManager.hide();
  }

  @override
  Future<bool> isWindowVisible() => windowManager.isVisible();

  @override
  Future<bool> isWindowMinimized() => windowManager.isMinimized();

  @override
  Future<void> destroyWindow() async {
    if (_windowListenersAttached) {
      windowManager.removeListener(this);
      _windowListenersAttached = false;
    }
    try {
      await windowManager.setPreventClose(false);
    } catch (_) {
      // The window may already be gone.
    }
    // Let the window go through the normal WM_CLOSE path now that close
    // interception is off; the runner quits the message loop when the window
    // is destroyed.
    await windowManager.close();
  }

  @override
  Future<void> setPreventClose(bool preventClose) async {
    await windowManager.setPreventClose(preventClose);
  }

  @override
  Future<DesktopWindowState> captureWindowState() async {
    final bool maximized = await windowManager.isMaximized();
    final bool minimized = !maximized && await windowManager.isMinimized();
    final Rect bounds = await windowManager.getBounds();
    // While maximized `getBounds` reports the maximized rectangle and while
    // minimized it reports the off-screen icon rectangle; in both cases keep
    // the last known normal bounds so restoring later returns to the right
    // place and size.
    if (!maximized && !minimized) _lastNormalBounds = bounds;
    final Rect? normal = _lastNormalBounds;
    return DesktopWindowState(
      normalBounds: normal == null ? null : WindowBounds.fromRect(normal),
      maximized: maximized,
    );
  }

  @override
  Future<void> initializeTray({required DesktopTrayLabels labels}) async {
    trayManager.addListener(this);
    _trayListenersAttached = true;
    try {
      await trayManager.setIcon(trayIconAsset);
      await trayManager.setToolTip(labels.tooltip);
      await trayManager.setContextMenu(_buildMenu(labels));
      _trayCreated = true;
    } catch (_) {
      trayManager.removeListener(this);
      _trayListenersAttached = false;
      try {
        await trayManager.destroy();
      } catch (_) {
        // Best effort cleanup of a partially created icon.
      }
      rethrow;
    }
  }

  @override
  Future<void> updateTrayLabels(DesktopTrayLabels labels) async {
    if (!_trayCreated) return;
    await trayManager.setToolTip(labels.tooltip);
    await trayManager.setContextMenu(_buildMenu(labels));
  }

  @override
  Future<void> destroyTray() async {
    if (_trayListenersAttached) {
      trayManager.removeListener(this);
      _trayListenersAttached = false;
    }
    if (_trayCreated) {
      _trayCreated = false;
      try {
        await trayManager.destroy();
      } catch (error) {
        debugPrint('[desktop] tray destroy failed: $error');
      }
    }
  }

  @override
  Future<bool> setAutoStart(bool enabled) async {
    try {
      return enabled ? await _autoStart.enable() : await _autoStart.disable();
    } catch (error) {
      debugPrint('[desktop] launch at startup update failed: $error');
      return false;
    }
  }

  Menu _buildMenu(DesktopTrayLabels labels) {
    return Menu(
      items: <MenuItem>[
        MenuItem(
          key: _showWindowKey,
          label: labels.showWindow,
          onClick: (MenuItem _) => _emit(DesktopShellEvent.showWindowRequested),
        ),
        MenuItem.separator(),
        MenuItem(
          key: _quitKey,
          label: labels.quit,
          onClick: (MenuItem _) => _emit(DesktopShellEvent.quitRequested),
        ),
      ],
    );
  }

  void _emit(DesktopShellEvent event) {
    if (!_events.isClosed) _events.add(event);
  }

  // ---------------------------------------------------------------------------
  // WindowListener
  // ---------------------------------------------------------------------------

  @override
  void onWindowClose() => _emit(DesktopShellEvent.closeRequested);

  // window_manager emits "move"/"resize" while the user drags or resizes the
  // window (WM_MOVING / WM_SIZING) and "moved"/"resized" once the gesture ends
  // (WM_EXITSIZEMOVE). All of them feed the controller's debounce, so the
  // placement is saved shortly after the gesture stops. A programmatically
  // moved window (or an OS snap without those messages) is still captured
  // because close-to-tray, tray Quit and normal exit flush the current bounds.
  @override
  void onWindowMove() => _emit(DesktopShellEvent.windowMoved);

  @override
  void onWindowResize() => _emit(DesktopShellEvent.windowResized);

  @override
  void onWindowMoved() => _emit(DesktopShellEvent.windowMoved);

  @override
  void onWindowResized() => _emit(DesktopShellEvent.windowResized);

  @override
  void onWindowMaximize() => _emit(DesktopShellEvent.windowMaximized);

  @override
  void onWindowUnmaximize() => _emit(DesktopShellEvent.windowUnmaximized);

  // ---------------------------------------------------------------------------
  // TrayListener
  // ---------------------------------------------------------------------------

  @override
  void onTrayIconMouseDown() {
    // Left click: restore, show and focus the main window.
    _emit(DesktopShellEvent.showWindowRequested);
  }

  @override
  void onTrayIconRightMouseDown() {
    // Right click: show the context menu ("Show main window" / "Quit").
    unawaited(trayManager.popUpContextMenu());
  }
}
