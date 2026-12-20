import 'dart:async';
import 'dart:ui' show Rect;

import 'package:baidupcs_app/core/desktop/desktop_platform.dart';
import 'package:baidupcs_app/core/desktop/window_state.dart';

/// In-memory [DesktopPlatform] for controller and widget tests.
///
/// Records every native-side call in [calls], exposes the placement/labels it
/// received and lets tests push native events through [emit]. No window,
/// tray, screen, registry or platform channel is ever touched.
class FakeDesktopPlatform implements DesktopPlatform {
  FakeDesktopPlatform({
    this.workAreas = const <Rect>[Rect.fromLTWH(0, 0, 1920, 1040)],
    DesktopWindowState? capturedState,
    this.windowError,
    this.trayError,
    this.showError,
    this.hideError,
    this.workAreaError,
    this.autoStartResult = true,
    this.autoStartThrows = false,
  }) : capturedState =
           capturedState ??
           const DesktopWindowState(
             normalBounds: WindowBounds(
               left: 120,
               top: 80,
               width: 1280,
               height: 820,
             ),
           );

  final StreamController<DesktopShellEvent> _events =
      StreamController<DesktopShellEvent>.broadcast(sync: true);

  List<Rect> workAreas;
  DesktopWindowState capturedState;
  Object? windowError;
  Object? trayError;
  Object? showError;
  Object? hideError;
  Object? workAreaError;
  Object? visibilityError;
  Object? minimizedError;
  bool autoStartResult;
  bool autoStartThrows;

  /// Simulated main-window state used by [isWindowVisible] /
  /// [isWindowMinimized] and kept in sync by the lifecycle methods below.
  bool windowVisible = false;
  bool windowMinimized = false;

  /// When set, [initializeWindow] waits for this completer before continuing.
  Completer<void>? initializeWindowGate;

  /// When set, [initializeTray] waits for this completer before continuing.
  Completer<void>? initializeTrayGate;

  final List<String> calls = <String>[];
  String? windowTitle;
  WindowLaunchPlacement? placement;
  bool? preventCloseAtInit;
  DesktopTrayLabels? trayLabels;
  final List<DesktopTrayLabels> updatedTrayLabels = <DesktopTrayLabels>[];
  int showAndFocusCalls = 0;
  int hideCalls = 0;
  int captureCalls = 0;

  @override
  Stream<DesktopShellEvent> get events => _events.stream;

  void emit(DesktopShellEvent event) {
    _events.add(event);
  }

  Future<void> close() => _events.close();

  @override
  Future<List<Rect>> getDisplayWorkAreas() async {
    calls.add('getDisplayWorkAreas');
    if (workAreaError != null) throw workAreaError!;
    return List<Rect>.of(workAreas);
  }

  @override
  Future<void> initializeWindow({
    required String title,
    required WindowLaunchPlacement placement,
    required bool preventClose,
  }) async {
    calls.add('initializeWindow');
    windowTitle = title;
    this.placement = placement;
    preventCloseAtInit = preventClose;
    final Completer<void>? gate = initializeWindowGate;
    if (gate != null) await gate.future;
    if (windowError != null) throw windowError!;
    windowVisible = true;
    windowMinimized = false;
  }

  @override
  Future<void> initializeTray({required DesktopTrayLabels labels}) async {
    calls.add('initializeTray');
    trayLabels = labels;
    final Completer<void>? gate = initializeTrayGate;
    if (gate != null) await gate.future;
    if (trayError != null) throw trayError!;
  }

  @override
  Future<void> showAndFocus() async {
    calls.add('showAndFocus');
    showAndFocusCalls++;
    if (showError != null) throw showError!;
    windowVisible = true;
    windowMinimized = false;
  }

  @override
  Future<void> hideToTray() async {
    calls.add('hideToTray');
    hideCalls++;
    if (hideError != null) throw hideError!;
    windowVisible = false;
  }

  @override
  Future<bool> isWindowVisible() async {
    calls.add('isWindowVisible');
    if (visibilityError != null) throw visibilityError!;
    return windowVisible;
  }

  @override
  Future<bool> isWindowMinimized() async {
    calls.add('isWindowMinimized');
    if (minimizedError != null) throw minimizedError!;
    return windowMinimized;
  }

  @override
  Future<void> destroyWindow() async {
    calls.add('destroyWindow');
    windowVisible = false;
    windowMinimized = false;
  }

  @override
  Future<void> setPreventClose(bool preventClose) async {
    calls.add('setPreventClose:$preventClose');
  }

  @override
  Future<DesktopWindowState> captureWindowState() async {
    calls.add('captureWindowState');
    captureCalls++;
    return capturedState;
  }

  @override
  Future<void> updateTrayLabels(DesktopTrayLabels labels) async {
    calls.add('updateTrayLabels');
    updatedTrayLabels.add(labels);
  }

  @override
  Future<void> destroyTray() async {
    calls.add('destroyTray');
  }

  @override
  Future<bool> setAutoStart(bool enabled) async {
    calls.add('setAutoStart:$enabled');
    if (autoStartThrows) throw StateError('registry unavailable');
    return autoStartResult;
  }
}

/// Lets queued microtasks and zero-duration timers run.
Future<void> pumpDesktopEvents() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}
