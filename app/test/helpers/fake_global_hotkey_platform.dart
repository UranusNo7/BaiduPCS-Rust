import 'dart:async';

import 'package:baidupcs_app/core/desktop/desktop_platform.dart';
import 'package:baidupcs_app/core/desktop/desktop_shell_controller.dart';
import 'package:baidupcs_app/core/desktop/global_hotkey.dart';
import 'package:baidupcs_app/core/desktop/window_state.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_desktop_platform.dart';

const DesktopTrayLabels testDesktopTrayLabels = DesktopTrayLabels(
  showWindow: '显示主窗口',
  quit: '退出应用',
  tooltip: 'BaiduPCS',
);

/// In-memory [GlobalHotkeyPlatform] for widget/controller tests. Records every
/// native-channel-level call and lets tests gate/throw/emit native callbacks.
class FakeGlobalHotkeyPlatform implements GlobalHotkeyPlatform {
  final StreamController<void> _hotkeys = StreamController<void>.broadcast(
    sync: true,
  );
  int registerCalls = 0;
  int unregisterCalls = 0;
  int disposeCalls = 0;
  Object? registerError;
  Object? unregisterError;
  Completer<void>? registerGate;
  bool disposed = false;
  final List<String> trace = <String>[];

  @override
  Stream<void> get onHotkey => _hotkeys.stream;

  @override
  Future<void> register() async {
    registerCalls++;
    trace.add('register');
    final Completer<void>? gate = registerGate;
    if (gate != null) await gate.future;
    final Object? error = registerError;
    if (error != null) throw error;
  }

  @override
  Future<void> unregister() async {
    unregisterCalls++;
    trace.add('unregister');
    final Object? error = unregisterError;
    if (error != null) throw error;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    trace.add('dispose');
    disposed = true;
    if (!_hotkeys.isClosed) await _hotkeys.close();
  }

  /// Simulates a native `onHotkey` callback while the stream is open.
  void press() {
    if (!_hotkeys.isClosed) _hotkeys.add(null);
  }
}

/// Builds and initializes a real [DesktopShellController] wired to an
/// in-memory [FakeDesktopPlatform]. Registers teardown for both.
Future<
  ({DesktopShellController controller, FakeDesktopPlatform desktopPlatform})
>
buildTestDesktopShell() async {
  final FakeDesktopPlatform platform = FakeDesktopPlatform();
  final DesktopShellController controller = DesktopShellController(
    desktopPlatform: platform,
    windowStateStore: InMemoryWindowStateStore(),
    log: (String _) {},
  );
  addTearDown(() async {
    await controller.dispose();
    await platform.close();
  });
  await controller.initialize(trayLabels: testDesktopTrayLabels);
  platform.calls.clear();
  return (controller: controller, desktopPlatform: platform);
}
