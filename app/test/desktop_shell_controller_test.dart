import 'dart:async';
import 'dart:ui' show Offset, Size;

import 'package:baidupcs_app/core/desktop/desktop_platform.dart';
import 'package:baidupcs_app/core/desktop/desktop_shell_controller.dart';
import 'package:baidupcs_app/core/desktop/window_state.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/fake_desktop_platform.dart';

const DesktopTrayLabels _labels = DesktopTrayLabels(
  showWindow: '显示主窗口',
  quit: '退出应用',
  tooltip: 'BaiduPCS · 点击显示主窗口',
);

DesktopShellController _build(
  FakeDesktopPlatform platform,
  WindowStateStore store, {
  bool closeToTray = true,
  Duration saveDelay = const Duration(milliseconds: 30),
  DesktopLog? log,
}) {
  final DesktopShellController controller = DesktopShellController(
    desktopPlatform: platform,
    windowStateStore: store,
    initialCloseToTray: closeToTray,
    saveDelay: saveDelay,
    log: log ?? (String _) {},
  );
  addTearDown(() async {
    await controller.dispose();
    await platform.close();
  });
  return controller;
}

void main() {
  group('startup', () {
    test(
      'restores placement, arms close interception and creates the tray',
      () async {
        final FakeDesktopPlatform platform = FakeDesktopPlatform();
        final InMemoryWindowStateStore store = InMemoryWindowStateStore(
          const DesktopWindowState(
            normalBounds: WindowBounds(
              left: 100,
              top: 90,
              width: 1300,
              height: 860,
            ),
            maximized: true,
          ),
        );
        final DesktopShellController controller = _build(platform, store);
        expect(controller.isInitialized, isFalse);

        await controller.initialize(trayLabels: _labels);

        expect(controller.isInitialized, isTrue);
        expect(controller.isTrayAvailable, isTrue);
        expect(controller.closeToTray, isTrue);
        expect(controller.isQuitting, isFalse);
        expect(platform.windowTitle, 'BaiduPCS');
        expect(
          platform.placement,
          const WindowLaunchPlacement(
            size: Size(1300, 860),
            position: Offset(100, 90),
            maximized: true,
          ),
        );
        expect(platform.preventCloseAtInit, isTrue);
        expect(platform.trayLabels, _labels);
        expect(platform.calls, <String>[
          'getDisplayWorkAreas',
          'initializeWindow',
          'initializeTray',
        ]);
      },
    );

    test(
      'first launch centers the default window on the primary work area',
      () async {
        final FakeDesktopPlatform platform = FakeDesktopPlatform();
        final InMemoryWindowStateStore store = InMemoryWindowStateStore();
        final DesktopShellController controller = _build(platform, store);

        await controller.initialize(trayLabels: _labels);

        expect(
          platform.placement,
          const WindowLaunchPlacement(
            size: Size(1280, 820),
            position: Offset(320, 110),
            maximized: false,
          ),
        );
      },
    );

    test('display lookup failure falls back to native centering', () async {
      final List<String> logs = <String>[];
      final FakeDesktopPlatform platform = FakeDesktopPlatform(
        workAreaError: StateError('screen retriever missing'),
      );
      final DesktopShellController controller = _build(
        platform,
        InMemoryWindowStateStore(),
        log: logs.add,
      );

      await controller.initialize(trayLabels: _labels);

      expect(
        platform.placement,
        const WindowLaunchPlacement(size: Size(1280, 820)),
      );
      expect(platform.placement!.position, isNull);
      expect(controller.isInitialized, isTrue);
      expect(
        logs.any((String m) => m.contains('display lookup failed')),
        isTrue,
      );
    });

    test(
      'window initialization failure propagates and stops listening',
      () async {
        final FakeDesktopPlatform platform = FakeDesktopPlatform(
          windowError: StateError('no window'),
        );
        final DesktopShellController controller = _build(
          platform,
          InMemoryWindowStateStore(),
        );

        await expectLater(
          controller.initialize(trayLabels: _labels),
          throwsA(isA<StateError>()),
        );
        expect(controller.isInitialized, isFalse);
        expect(controller.isTrayAvailable, isFalse);
        expect(platform.calls, isNot(contains('initializeTray')));

        // The event subscription was cancelled: later native events are ignored.
        final int callsAfterFailure = platform.calls.length;
        platform.emit(DesktopShellEvent.quitRequested);
        await pumpDesktopEvents();
        expect(platform.calls.length, callsAfterFailure);
        expect(platform.calls, isNot(contains('destroyWindow')));
      },
    );
  });

  group('close-to-tray and exit', () {
    test(
      'close request hides to tray, saves placement and keeps running',
      () async {
        final FakeDesktopPlatform platform = FakeDesktopPlatform();
        final InMemoryWindowStateStore store = InMemoryWindowStateStore();
        final DesktopShellController controller = _build(platform, store);
        await controller.initialize(trayLabels: _labels);

        platform.emit(DesktopShellEvent.closeRequested);
        await pumpDesktopEvents();

        expect(platform.hideCalls, 1);
        expect(platform.calls, contains('hideToTray'));
        expect(platform.calls, isNot(contains('destroyTray')));
        expect(platform.calls, isNot(contains('destroyWindow')));
        expect(controller.isQuitting, isFalse);
        expect(store.saved, <DesktopWindowState>[platform.capturedState]);
        expect(
          platform.calls.indexOf('captureWindowState'),
          lessThan(platform.calls.indexOf('hideToTray')),
        );
      },
    );

    test(
      'turning close-to-tray off takes effect immediately without restart',
      () async {
        final FakeDesktopPlatform platform = FakeDesktopPlatform();
        final InMemoryWindowStateStore store = InMemoryWindowStateStore();
        final DesktopShellController controller = _build(platform, store);
        await controller.initialize(trayLabels: _labels);

        controller.setCloseToTray(false);
        expect(controller.closeToTray, isFalse);
        platform.emit(DesktopShellEvent.closeRequested);
        await pumpDesktopEvents();

        expect(platform.hideCalls, 0);
        expect(controller.isQuitting, isTrue);
        expect(platform.calls, contains('destroyTray'));
        expect(platform.calls, contains('destroyWindow'));
        final int capture = platform.calls.indexOf('captureWindowState');
        final int tray = platform.calls.indexOf('destroyTray');
        final int window = platform.calls.indexOf('destroyWindow');
        expect(capture, greaterThanOrEqualTo(0));
        expect(capture, lessThan(tray));
        expect(tray, lessThan(window));
        expect(store.saved, <DesktopWindowState>[platform.capturedState]);
      },
    );

    test('tray quit exits even when close-to-tray is enabled', () async {
      final FakeDesktopPlatform platform = FakeDesktopPlatform();
      final InMemoryWindowStateStore store = InMemoryWindowStateStore();
      final DesktopShellController controller = _build(platform, store);
      await controller.initialize(trayLabels: _labels);

      platform.emit(DesktopShellEvent.quitRequested);
      await pumpDesktopEvents();

      expect(controller.isQuitting, isTrue);
      expect(platform.hideCalls, 0);
      expect(platform.calls, contains('destroyTray'));
      expect(platform.calls, contains('destroyWindow'));
      expect(store.saved.length, 1);

      final int callsAfterQuit = platform.calls.length;
      platform.emit(DesktopShellEvent.closeRequested);
      platform.emit(DesktopShellEvent.quitRequested);
      platform.emit(DesktopShellEvent.showWindowRequested);
      await pumpDesktopEvents();
      expect(platform.calls.length, callsAfterQuit);
      expect(platform.hideCalls, 0);
      expect(platform.showAndFocusCalls, 0);
    });

    test(
      'when the tray is unavailable closing exits and releases interception',
      () async {
        final List<String> logs = <String>[];
        final FakeDesktopPlatform platform = FakeDesktopPlatform(
          trayError: StateError('tray icon failed'),
        );
        final InMemoryWindowStateStore store = InMemoryWindowStateStore();
        final DesktopShellController controller = _build(
          platform,
          store,
          log: logs.add,
        );

        await controller.initialize(trayLabels: _labels);

        expect(controller.isInitialized, isTrue);
        expect(controller.isTrayAvailable, isFalse);
        expect(platform.calls, contains('setPreventClose:false'));
        expect(logs.any((String m) => m.contains('tray unavailable')), isTrue);

        platform.emit(DesktopShellEvent.closeRequested);
        await pumpDesktopEvents();

        expect(platform.hideCalls, 0);
        expect(controller.isQuitting, isTrue);
        expect(platform.calls, contains('destroyWindow'));
        expect(store.saved.length, 1);
      },
    );

    test(
      'tray icon creation happens after window setup so it cannot leak',
      () async {
        final FakeDesktopPlatform platform = FakeDesktopPlatform(
          trayError: StateError('tray icon failed'),
        );
        final DesktopShellController controller = _build(
          platform,
          InMemoryWindowStateStore(),
        );
        await controller.initialize(trayLabels: _labels);
        expect(platform.calls.indexOf('initializeWindow'), 1);
        expect(platform.calls.indexOf('initializeTray'), 2);
        expect(platform.showAndFocusCalls, 0);
      },
    );
  });

  group('restoring the window', () {
    test('tray click shows and focuses; second launch does the same', () async {
      final FakeDesktopPlatform platform = FakeDesktopPlatform();
      final InMemoryWindowStateStore store = InMemoryWindowStateStore();
      final DesktopShellController controller = _build(platform, store);
      await controller.initialize(trayLabels: _labels);

      platform.emit(DesktopShellEvent.showWindowRequested);
      await pumpDesktopEvents();
      expect(platform.showAndFocusCalls, 1);

      platform.emit(DesktopShellEvent.closeRequested);
      await pumpDesktopEvents();
      expect(platform.hideCalls, 1);

      controller.handleSecondInstance(const <String>['--from-test']);
      await pumpDesktopEvents();
      expect(platform.showAndFocusCalls, 2);
      expect(controller.isQuitting, isFalse);
    });

    test(
      'second-launch activation during startup is replayed after the tray is ready',
      () async {
        final FakeDesktopPlatform platform = FakeDesktopPlatform();
        platform.initializeTrayGate = Completer<void>();
        final DesktopShellController controller = _build(
          platform,
          InMemoryWindowStateStore(),
        );

        final Future<void> init = controller.initialize(trayLabels: _labels);
        await pumpDesktopEvents();
        expect(controller.isInitialized, isFalse);
        expect(platform.calls, <String>[
          'getDisplayWorkAreas',
          'initializeWindow',
          'initializeTray',
        ]);
        expect(platform.calls, isNot(contains('showAndFocus')));

        controller.handleSecondInstance(const <String>[]);
        await pumpDesktopEvents();
        expect(platform.showAndFocusCalls, 0);

        platform.initializeTrayGate!.complete();
        platform.initializeTrayGate = null;
        await init;

        expect(controller.isInitialized, isTrue);
        expect(platform.calls, <String>[
          'getDisplayWorkAreas',
          'initializeWindow',
          'initializeTray',
          'showAndFocus',
        ]);
        expect(platform.showAndFocusCalls, 1);
      },
    );

    test(
      'activation before initialize is remembered and shown once ready',
      () async {
        final FakeDesktopPlatform platform = FakeDesktopPlatform();
        final DesktopShellController controller = _build(
          platform,
          InMemoryWindowStateStore(),
        );

        controller.handleSecondInstance(const <String>[]);
        await pumpDesktopEvents();
        expect(platform.calls, isEmpty);

        await controller.initialize(trayLabels: _labels);
        expect(platform.showAndFocusCalls, 1);
        expect(platform.calls.last, 'showAndFocus');
      },
    );

    test('show failures are logged and do not crash the shell', () async {
      final List<String> logs = <String>[];
      final FakeDesktopPlatform platform = FakeDesktopPlatform(
        showError: StateError('window gone'),
      );
      final DesktopShellController controller = _build(
        platform,
        InMemoryWindowStateStore(),
        log: logs.add,
      );
      await controller.initialize(trayLabels: _labels);

      await controller.showMainWindow();
      controller.handleSecondInstance(const <String>[]);
      await pumpDesktopEvents();

      expect(
        logs.any((String m) => m.contains('failed to show main window')),
        isTrue,
      );
      expect(controller.isQuitting, isFalse);
    });

    test('hide failures are logged and leave the app running', () async {
      final List<String> logs = <String>[];
      final FakeDesktopPlatform platform = FakeDesktopPlatform(
        hideError: StateError('hide failed'),
      );
      final DesktopShellController controller = _build(
        platform,
        InMemoryWindowStateStore(),
        log: logs.add,
      );
      await controller.initialize(trayLabels: _labels);

      platform.emit(DesktopShellEvent.closeRequested);
      await pumpDesktopEvents();

      expect(
        logs.any((String m) => m.contains('failed to hide to tray')),
        isTrue,
      );
      expect(controller.isQuitting, isFalse);
      expect(platform.calls, isNot(contains('destroyWindow')));
    });
  });

  group('window placement persistence', () {
    test('move/resize/maximize events are debounced into one save', () async {
      final FakeDesktopPlatform platform = FakeDesktopPlatform();
      final InMemoryWindowStateStore store = InMemoryWindowStateStore();
      final DesktopShellController controller = _build(
        platform,
        store,
        saveDelay: const Duration(milliseconds: 25),
      );
      await controller.initialize(trayLabels: _labels);
      expect(store.saved, isEmpty);

      platform.emit(DesktopShellEvent.windowMoved);
      platform.emit(DesktopShellEvent.windowResized);
      platform.emit(DesktopShellEvent.windowMaximized);
      await pumpDesktopEvents();
      expect(store.saved, isEmpty);
      expect(platform.captureCalls, 0);

      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(store.saved.length, 1);
      expect(platform.captureCalls, 1);
      expect(store.saved.single, platform.capturedState);

      platform.capturedState = const DesktopWindowState(
        normalBounds: WindowBounds(left: 50, top: 60, width: 1100, height: 700),
      );
      platform.emit(DesktopShellEvent.windowUnmaximized);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(store.saved.length, 2);
      expect(store.saved.last, platform.capturedState);
    });

    test(
      'quit flushes the latest placement at once and cancels the debounce',
      () async {
        final FakeDesktopPlatform platform = FakeDesktopPlatform();
        final InMemoryWindowStateStore store = InMemoryWindowStateStore();
        final DesktopShellController controller = _build(
          platform,
          store,
          saveDelay: const Duration(milliseconds: 200),
        );
        await controller.initialize(trayLabels: _labels);

        const DesktopWindowState updated = DesktopWindowState(
          normalBounds: WindowBounds(
            left: 10,
            top: 20,
            width: 1100,
            height: 700,
          ),
          maximized: true,
        );
        platform.capturedState = updated;
        platform.emit(DesktopShellEvent.windowMoved);
        platform.emit(DesktopShellEvent.windowResized);
        controller.setCloseToTray(false);
        platform.emit(DesktopShellEvent.closeRequested);
        await pumpDesktopEvents();

        expect(controller.isQuitting, isTrue);
        expect(store.saved, <DesktopWindowState>[updated]);
        expect(platform.captureCalls, 1);

        // The cancelled debounce must not fire a second capture/save.
        await Future<void>.delayed(const Duration(milliseconds: 280));
        expect(store.saved, <DesktopWindowState>[updated]);
        expect(platform.captureCalls, 1);
      },
    );

    test('dispose stops pending saves and ignores later events', () async {
      final FakeDesktopPlatform platform = FakeDesktopPlatform();
      final InMemoryWindowStateStore store = InMemoryWindowStateStore();
      final DesktopShellController controller = _build(
        platform,
        store,
        saveDelay: const Duration(milliseconds: 20),
      );
      await controller.initialize(trayLabels: _labels);

      platform.emit(DesktopShellEvent.windowMoved);
      await controller.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(store.saved, isEmpty);

      platform.emit(DesktopShellEvent.closeRequested);
      platform.emit(DesktopShellEvent.quitRequested);
      await pumpDesktopEvents();
      expect(platform.hideCalls, 0);
      expect(platform.calls, isNot(contains('destroyWindow')));
      expect(controller.isDisposed, isTrue);
    });

    test('failed placement capture is logged and never crashes', () async {
      final List<String> logs = <String>[];
      final FakeDesktopPlatform platform = FakeDesktopPlatform();
      final DesktopShellController controller = _build(
        platform,
        _FailingWindowStateStore(),
        closeToTray: false,
        log: logs.add,
      );
      await controller.initialize(trayLabels: _labels);
      await controller.handleCloseRequested();

      expect(
        logs.any((String m) => m.contains('window state save skipped')),
        isTrue,
      );
      expect(controller.isQuitting, isTrue);
      expect(platform.calls, contains('destroyWindow'));
    });
  });

  group('launch at startup and tray labels', () {
    test('auto-start requests reach the platform and report failure', () async {
      final FakeDesktopPlatform platform = FakeDesktopPlatform();
      final DesktopShellController controller = _build(
        platform,
        InMemoryWindowStateStore(),
      );
      await controller.initialize(trayLabels: _labels);

      expect(await controller.setAutoStart(true), isTrue);
      expect(await controller.setAutoStart(false), isTrue);
      expect(
        platform.calls.where((String c) => c.startsWith('setAutoStart')),
        <String>['setAutoStart:true', 'setAutoStart:false'],
      );

      platform.autoStartResult = false;
      expect(await controller.setAutoStart(true), isFalse);

      platform.autoStartThrows = true;
      expect(await controller.setAutoStart(true), isFalse);
      await expectLater(controller.syncAutoStart(false), completes);
    });

    test('tray labels update only while the tray exists', () async {
      final FakeDesktopPlatform platform = FakeDesktopPlatform();
      final DesktopShellController controller = _build(
        platform,
        InMemoryWindowStateStore(),
      );
      const DesktopTrayLabels english = DesktopTrayLabels(
        showWindow: 'Show main window',
        quit: 'Quit BaiduPCS',
        tooltip: 'BaiduPCS · click to show the window',
      );

      await controller.updateTrayLabels(english);
      expect(platform.updatedTrayLabels, isEmpty);

      await controller.initialize(trayLabels: _labels);
      await controller.updateTrayLabels(english);
      expect(platform.updatedTrayLabels, <DesktopTrayLabels>[english]);
      expect(
        platform.calls.where((String c) => c == 'updateTrayLabels').length,
        1,
      );

      final FakeDesktopPlatform noTray = FakeDesktopPlatform(
        trayError: StateError('no tray'),
      );
      final DesktopShellController noTrayController = _build(
        noTray,
        InMemoryWindowStateStore(),
      );
      await noTrayController.initialize(trayLabels: _labels);
      await noTrayController.updateTrayLabels(english);
      expect(noTray.updatedTrayLabels, isEmpty);
    });
  });
}

class _FailingWindowStateStore implements WindowStateStore {
  @override
  Future<DesktopWindowState?> load() async => null;

  @override
  Future<void> save(DesktopWindowState state) async {
    throw StateError('disk full');
  }
}
