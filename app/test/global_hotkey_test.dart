import 'dart:async';

import 'package:baidupcs_app/core/desktop/desktop_platform.dart';
import 'package:baidupcs_app/core/desktop/desktop_shell_controller.dart';
import 'package:baidupcs_app/core/desktop/global_hotkey.dart';
import 'package:baidupcs_app/core/desktop/window_state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/fake_desktop_platform.dart';

const DesktopTrayLabels _labels = DesktopTrayLabels(
  showWindow: '显示主窗口',
  quit: '退出应用',
  tooltip: 'BaiduPCS',
);

class _FakeGlobalHotkeyPlatform implements GlobalHotkeyPlatform {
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

  @override
  Stream<void> get onHotkey => _hotkeys.stream;

  @override
  Future<void> register() async {
    registerCalls++;
    final Completer<void>? gate = registerGate;
    if (gate != null) await gate.future;
    final Object? error = registerError;
    if (error != null) throw error;
  }

  @override
  Future<void> unregister() async {
    unregisterCalls++;
    final Object? error = unregisterError;
    if (error != null) throw error;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    disposed = true;
    if (!_hotkeys.isClosed) await _hotkeys.close();
  }

  void press() {
    if (!_hotkeys.isClosed) _hotkeys.add(null);
  }
}

GlobalHotkeyController _controller(
  _FakeGlobalHotkeyPlatform platform, {
  bool initialPreference = false,
  List<bool>? persisted,
  List<String>? logs,
  Future<void> Function()? toggler,
  Future<void> Function(bool enabled)? persister,
}) {
  return GlobalHotkeyController(
    platform: platform,
    windowToggler: toggler ?? () async {},
    preferencePersister:
        persister ?? (bool enabled) async => persisted?.add(enabled),
    initialPreferenceEnabled: initialPreference,
    onLog: logs?.add ?? (String _) {},
  );
}

Future<void> _flush() async {
  for (int i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Future<({DesktopShellController controller, FakeDesktopPlatform platform})>
_buildShell() async {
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
  await controller.initialize(trayLabels: _labels);
  platform.calls.clear();
  return (controller: controller, platform: platform);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MethodChannelGlobalHotkeyPlatform', () {
    const MethodChannel channel = MethodChannel('test/global_hotkey');
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
    });

    test(
      'register/unregister invoke the runner channel and honor ok maps',
      () async {
        final List<String> methods = <String>[];
        messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
          methods.add(call.method);
          if (call.method == 'register') {
            return <String, Object?>{
              'ok': true,
              'registered': true,
              'hotkey': 'Ctrl+Alt+Shift+B',
            };
          }
          return <String, Object?>{
            'ok': true,
            'registered': false,
            'wasRegistered': true,
          };
        });
        final MethodChannelGlobalHotkeyPlatform platform =
            MethodChannelGlobalHotkeyPlatform(
              nativeChannel: channel,
              isWindows: () => true,
            );
        await platform.register();
        await platform.register();
        await platform.unregister();
        expect(methods, <String>['register', 'register', 'unregister']);
        await platform.dispose();
        expect(platform.onHotkey.isBroadcast, isTrue);
      },
    );

    test(
      'native failure maps become GlobalHotkeyException with code and Windows error code',
      () async {
        final List<String> methods = <String>[];
        messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
          methods.add(call.method);
          if (call.method == 'register') {
            return <String, Object?>{
              'ok': false,
              'registered': false,
              'errorCode': 1409,
              'error': 'Hot key is already registered.',
            };
          }
          return <String, Object?>{
            'ok': false,
            'registered': true,
            'errorCode': 5,
            'error': 'Access is denied.',
          };
        });
        final MethodChannelGlobalHotkeyPlatform platform =
            MethodChannelGlobalHotkeyPlatform(
              nativeChannel: channel,
              isWindows: () => true,
            );

        await expectLater(
          platform.register(),
          throwsA(
            isA<GlobalHotkeyException>()
                .having(
                  (GlobalHotkeyException e) => e.code,
                  'code',
                  'windows_error_1409',
                )
                .having(
                  (GlobalHotkeyException e) => e.windowsErrorCode,
                  'win32',
                  1409,
                )
                .having(
                  (GlobalHotkeyException e) => e.message,
                  'message',
                  'Hot key is already registered.',
                ),
          ),
        );
        await expectLater(
          platform.unregister(),
          throwsA(
            isA<GlobalHotkeyException>()
                .having(
                  (GlobalHotkeyException e) => e.code,
                  'code',
                  'windows_error_5',
                )
                .having(
                  (GlobalHotkeyException e) => e.windowsErrorCode,
                  'win32',
                  5,
                ),
          ),
        );
        expect(methods, <String>['register', 'unregister']);
        await platform.dispose();
      },
    );

    test(
      'PlatformException and malformed responses are converted, never escaping raw',
      () async {
        messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
          throw PlatformException(
            code: 'runner_error',
            message: 'channel failed',
          );
        });
        final MethodChannelGlobalHotkeyPlatform platform =
            MethodChannelGlobalHotkeyPlatform(
              nativeChannel: channel,
              isWindows: () => true,
            );
        await expectLater(
          platform.register(),
          throwsA(
            isA<GlobalHotkeyException>()
                .having(
                  (GlobalHotkeyException e) => e.code,
                  'code',
                  'runner_error',
                )
                .having(
                  (GlobalHotkeyException e) => e.message,
                  'message',
                  'channel failed',
                )
                .having(
                  (GlobalHotkeyException e) => e.windowsErrorCode,
                  'win32',
                  isNull,
                ),
          ),
        );
        await expectLater(
          platform.unregister(),
          throwsA(
            isA<GlobalHotkeyException>().having(
              (GlobalHotkeyException e) => e.code,
              'code',
              'runner_error',
            ),
          ),
        );

        messenger.setMockMethodCallHandler(
          channel,
          (MethodCall call) async => null,
        );
        await expectLater(
          platform.register(),
          throwsA(
            isA<GlobalHotkeyException>()
                .having(
                  (GlobalHotkeyException e) => e.code,
                  'code',
                  'register_failed',
                )
                .having(
                  (GlobalHotkeyException e) => e.windowsErrorCode,
                  'win32',
                  isNull,
                ),
          ),
        );
        await platform.dispose();
      },
    );

    test(
      'missing native channel reports missing_plugin on register and safely no-ops unregister',
      () async {
        final MethodChannelGlobalHotkeyPlatform platform =
            MethodChannelGlobalHotkeyPlatform(
              nativeChannel: channel,
              isWindows: () => true,
            );
        await expectLater(
          platform.register(),
          throwsA(
            isA<GlobalHotkeyException>()
                .having(
                  (GlobalHotkeyException e) => e.code,
                  'code',
                  'missing_plugin',
                )
                .having(
                  (GlobalHotkeyException e) => e.isMissingPlugin,
                  'isMissingPlugin',
                  isTrue,
                ),
          ),
        );
        await expectLater(platform.unregister(), completes);
        await platform.dispose();
      },
    );

    test('non-Windows refuses without touching the channel', () async {
      int calls = 0;
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        calls++;
        return <String, Object?>{'ok': true};
      });
      final MethodChannelGlobalHotkeyPlatform platform =
          MethodChannelGlobalHotkeyPlatform(
            nativeChannel: channel,
            isWindows: () => false,
          );
      await expectLater(
        platform.register(),
        throwsA(
          isA<GlobalHotkeyException>()
              .having(
                (GlobalHotkeyException e) => e.code,
                'code',
                'unsupported',
              )
              .having(
                (GlobalHotkeyException e) => e.isUnsupported,
                'isUnsupported',
                isTrue,
              ),
        ),
      );
      await expectLater(platform.unregister(), completes);
      expect(calls, 0);
      await platform.dispose();
    });

    test(
      'incoming onHotkey method call emits onHotkey; dispose removes the handler and is idempotent',
      () async {
        final MethodChannelGlobalHotkeyPlatform platform =
            MethodChannelGlobalHotkeyPlatform(
              nativeChannel: channel,
              isWindows: () => true,
            );
        final List<void> events = <void>[];
        final StreamSubscription<void> subscription = platform.onHotkey.listen(
          events.add,
        );
        final ByteData message = const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onHotkey', <String, Object?>{
            'hotkey': 'Ctrl+Alt+Shift+B',
          }),
        );
        await messenger.handlePlatformMessage(
          channel.name,
          message,
          (ByteData? _) {},
        );
        expect(events.length, 1);

        // A second native press is delivered independently.
        await messenger.handlePlatformMessage(
          channel.name,
          message,
          (ByteData? _) {},
        );
        expect(events.length, 2);

        await platform.dispose();
        await platform.dispose();
        // The method-call handler is removed, so a late native callback is not
        // delivered to the closed stream or a stale controller.
        try {
          await messenger.handlePlatformMessage(
            channel.name,
            message,
            (ByteData? _) {},
          );
        } catch (_) {
          // No handler: the test messenger may report MissingPluginException.
        }
        expect(events.length, 2);
        await subscription.cancel();

        await expectLater(
          platform.register(),
          throwsA(
            isA<GlobalHotkeyException>().having(
              (GlobalHotkeyException e) => e.code,
              'code',
              'disposed',
            ),
          ),
        );
        await expectLater(platform.unregister(), completes);
      },
    );
  });

  group('GlobalHotkeyController', () {
    test(
      'default-off initialize does not register; hotkey events are ignored',
      () async {
        final _FakeGlobalHotkeyPlatform platform = _FakeGlobalHotkeyPlatform();
        final List<bool> persisted = <bool>[];
        int toggles = 0;
        final GlobalHotkeyController controller = _controller(
          platform,
          persisted: persisted,
          toggler: () async => toggles++,
        );
        await controller.initialize();
        await controller.initialize(); // idempotent
        expect(platform.registerCalls, 0);
        expect(persisted, isEmpty);
        expect(controller.status, const GlobalHotkeyStatus());
        platform.press();
        await _flush();
        expect(toggles, 0);
        await controller.dispose();
      },
    );

    test(
      'startup true registers once without rewriting the preference; each press toggles',
      () async {
        final _FakeGlobalHotkeyPlatform platform = _FakeGlobalHotkeyPlatform();
        final List<bool> persisted = <bool>[];
        int toggles = 0;
        final GlobalHotkeyController controller = _controller(
          platform,
          initialPreference: true,
          persisted: persisted,
          toggler: () async => toggles++,
        );
        await controller.initialize();
        expect(platform.registerCalls, 1);
        expect(persisted, isEmpty);
        expect(controller.isRegistered, isTrue);
        expect(controller.status.registered, isTrue);
        expect(controller.status.busy, isFalse);
        expect(controller.status.failure, isNull);

        platform.press();
        platform.press();
        await _flush();
        expect(toggles, 2);
        await controller.dispose();
      },
    );

    test(
      'enabling from off registers first, then persists true; duplicate enable is idempotent',
      () async {
        final _FakeGlobalHotkeyPlatform platform = _FakeGlobalHotkeyPlatform();
        final List<bool> persisted = <bool>[];
        int toggles = 0;
        final GlobalHotkeyController controller = _controller(
          platform,
          persisted: persisted,
          toggler: () async => toggles++,
        );
        await controller.initialize();
        platform.press();
        await _flush();
        expect(toggles, 0);

        final GlobalHotkeyOperationResult result = await controller.setEnabled(
          true,
        );
        expect(result.succeeded, isTrue);
        expect(result.registered, isTrue);
        expect(result.preferenceEnabled, isTrue);
        expect(platform.registerCalls, 1);
        expect(persisted, <bool>[true]);
        expect(controller.status.registered, isTrue);

        final GlobalHotkeyOperationResult again = await controller.setEnabled(
          true,
        );
        expect(again.succeeded, isTrue);
        expect(platform.registerCalls, 1);
        expect(persisted, <bool>[true]);
        final GlobalHotkeyOperationResult retried = await controller.retry();
        expect(retried.succeeded, isTrue);
        expect(platform.registerCalls, 1);

        platform.press();
        await _flush();
        expect(toggles, 1);
        await controller.dispose();
      },
    );

    test(
      'register failure keeps preference off, exposes Win32 code/message and retry succeeds',
      () async {
        final _FakeGlobalHotkeyPlatform platform = _FakeGlobalHotkeyPlatform()
          ..registerError = const GlobalHotkeyException(
            code: 'windows_error_1409',
            message: 'Hot key is already registered.',
            windowsErrorCode: 1409,
          );
        final List<bool> persisted = <bool>[];
        final List<String> logs = <String>[];
        int toggles = 0;
        final GlobalHotkeyController controller = _controller(
          platform,
          persisted: persisted,
          logs: logs,
          toggler: () async => toggles++,
        );
        await controller.initialize();

        final GlobalHotkeyOperationResult failed = await controller.setEnabled(
          true,
        );
        expect(failed.failure, isNotNull);
        expect(failed.failure!.code, 'windows_error_1409');
        expect(failed.failure!.windowsErrorCode, 1409);
        expect(failed.failure!.message, 'Hot key is already registered.');
        expect(failed.preferenceEnabled, isFalse);
        expect(failed.registered, isFalse);
        expect(controller.preferenceEnabled, isFalse);
        expect(controller.isRegistered, isFalse);
        expect(controller.status.failure, failed.failure);
        expect(controller.status.busy, isFalse);
        expect(persisted, isEmpty);
        expect(logs.single, contains('1409'));
        platform.press();
        await _flush();
        expect(toggles, 0);

        platform.registerError = null;
        final GlobalHotkeyOperationResult retried = await controller.retry();
        expect(retried.succeeded, isTrue);
        expect(retried.failure, isNull);
        expect(retried.registered, isTrue);
        expect(retried.preferenceEnabled, isTrue);
        expect(platform.registerCalls, 2);
        expect(persisted, <bool>[true]);
        expect(controller.status, const GlobalHotkeyStatus(registered: true));
        platform.press();
        await _flush();
        expect(toggles, 1);
        await controller.dispose();
      },
    );

    test(
      'unexpected register exceptions are converted to a failure state',
      () async {
        final _FakeGlobalHotkeyPlatform platform = _FakeGlobalHotkeyPlatform()
          ..registerError = StateError('native bridge exploded');
        final List<bool> persisted = <bool>[];
        final GlobalHotkeyController controller = _controller(
          platform,
          persisted: persisted,
        );
        final GlobalHotkeyOperationResult result = await controller.setEnabled(
          true,
        );
        expect(result.failure, isNotNull);
        expect(result.failure!.code, 'exception');
        expect(result.failure!.message, contains('native bridge exploded'));
        expect(result.preferenceEnabled, isFalse);
        expect(persisted, isEmpty);
        expect(controller.isRegistered, isFalse);
        await controller.dispose();
      },
    );

    test(
      'disabling unregisters, persists false, ignores hotkey events and can re-enable',
      () async {
        final _FakeGlobalHotkeyPlatform platform = _FakeGlobalHotkeyPlatform();
        final List<bool> persisted = <bool>[];
        int toggles = 0;
        final GlobalHotkeyController controller = _controller(
          platform,
          persisted: persisted,
          toggler: () async => toggles++,
        );
        await controller.setEnabled(true);
        expect(platform.registerCalls, 1);

        final GlobalHotkeyOperationResult disabled = await controller
            .setEnabled(false);
        expect(disabled.succeeded, isTrue);
        expect(disabled.registered, isFalse);
        expect(disabled.preferenceEnabled, isFalse);
        expect(platform.unregisterCalls, 1);
        expect(persisted, <bool>[true, false]);
        expect(controller.preferenceEnabled, isFalse);
        expect(controller.status, const GlobalHotkeyStatus());
        platform.press();
        await _flush();
        expect(toggles, 0);

        final GlobalHotkeyOperationResult enabledAgain = await controller
            .setEnabled(true);
        expect(enabledAgain.succeeded, isTrue);
        expect(platform.registerCalls, 2);
        expect(persisted, <bool>[true, false, true]);
        platform.press();
        await _flush();
        expect(toggles, 1);
        await controller.dispose();
        expect(platform.unregisterCalls, 2);
      },
    );

    test(
      'disabling while startup registration failed clears the error and persists false',
      () async {
        final _FakeGlobalHotkeyPlatform platform = _FakeGlobalHotkeyPlatform()
          ..registerError = const GlobalHotkeyException(
            code: 'windows_error_1409',
            message: 'Hot key is already registered.',
            windowsErrorCode: 1409,
          );
        final List<bool> persisted = <bool>[];
        final GlobalHotkeyController controller = _controller(
          platform,
          initialPreference: true,
          persisted: persisted,
        );
        await controller.initialize();
        expect(controller.status.failure, isNotNull);
        expect(controller.preferenceEnabled, isTrue);

        final GlobalHotkeyOperationResult disabled = await controller
            .setEnabled(false);
        expect(disabled.succeeded, isTrue);
        expect(platform.unregisterCalls, 0);
        expect(persisted, <bool>[false]);
        expect(controller.preferenceEnabled, isFalse);
        expect(controller.status, const GlobalHotkeyStatus());
        await controller.dispose();
      },
    );

    test(
      'startup registration failure keeps pref true and retry succeeds without a persistence write',
      () async {
        final _FakeGlobalHotkeyPlatform platform = _FakeGlobalHotkeyPlatform()
          ..registerError = const GlobalHotkeyException(
            code: 'windows_error_1409',
            message: 'Hot key is already registered.',
            windowsErrorCode: 1409,
          );
        final List<bool> persisted = <bool>[];
        int toggles = 0;
        final GlobalHotkeyController controller = _controller(
          platform,
          initialPreference: true,
          persisted: persisted,
          toggler: () async => toggles++,
        );
        await controller.initialize();
        expect(controller.status.failure!.windowsErrorCode, 1409);
        expect(controller.preferenceEnabled, isTrue);
        expect(platform.registerCalls, 1);
        expect(persisted, isEmpty);
        platform.press();
        await _flush();
        expect(toggles, 0);

        platform.registerError = null;
        final GlobalHotkeyOperationResult retried = await controller.retry();
        expect(retried.succeeded, isTrue);
        expect(retried.saveFailed, isFalse);
        expect(platform.registerCalls, 2);
        expect(persisted, isEmpty);
        expect(controller.status, const GlobalHotkeyStatus(registered: true));
        platform.press();
        await _flush();
        expect(toggles, 1);
        await controller.dispose();
      },
    );

    test(
      'unregister failure is logged and still disables; shutdown retries unregister',
      () async {
        final _FakeGlobalHotkeyPlatform platform = _FakeGlobalHotkeyPlatform();
        final List<bool> persisted = <bool>[];
        final List<String> logs = <String>[];
        int toggles = 0;
        final GlobalHotkeyController controller = _controller(
          platform,
          initialPreference: true,
          persisted: persisted,
          logs: logs,
          toggler: () async => toggles++,
        );
        await controller.initialize();
        platform.unregisterError = const GlobalHotkeyException(
          code: 'windows_error_5',
          message: 'Access is denied.',
          windowsErrorCode: 5,
        );
        final GlobalHotkeyOperationResult disabled = await controller
            .setEnabled(false);
        expect(disabled.succeeded, isTrue);
        expect(disabled.preferenceEnabled, isFalse);
        expect(disabled.registered, isFalse);
        expect(persisted, <bool>[false]);
        expect(controller.status, const GlobalHotkeyStatus());
        expect(logs.any((String l) => l.contains('unregister failed')), isTrue);
        expect(platform.unregisterCalls, 1);
        platform.press();
        await _flush();
        expect(toggles, 0);

        await controller.dispose();
        // Native cleanup was retried during shutdown even though the hotkey was
        // already logically disabled and ignored callbacks.
        expect(platform.unregisterCalls, 2);
        expect(platform.disposeCalls, 1);
      },
    );

    test(
      'busy state disables concurrent calls and queued callbacks stay ignored',
      () async {
        final _FakeGlobalHotkeyPlatform platform = _FakeGlobalHotkeyPlatform()
          ..registerGate = Completer<void>();
        final List<bool> persisted = <bool>[];
        int toggles = 0;
        final GlobalHotkeyController controller = _controller(
          platform,
          persisted: persisted,
          toggler: () async => toggles++,
        );
        final Future<GlobalHotkeyOperationResult> first = controller.setEnabled(
          true,
        );
        expect(controller.status.busy, isTrue);
        expect(platform.registerCalls, 1);
        final GlobalHotkeyOperationResult busyEnable = await controller
            .setEnabled(true);
        expect(busyEnable.ignored, isTrue);
        final GlobalHotkeyOperationResult busyDisable = await controller
            .setEnabled(false);
        expect(busyDisable.ignored, isTrue);
        final GlobalHotkeyOperationResult busyRetry = await controller.retry();
        expect(busyRetry.ignored, isTrue);
        expect(platform.registerCalls, 1);
        expect(platform.unregisterCalls, 0);
        expect(persisted, isEmpty);
        // Not registered yet, so a press during registration is ignored.
        platform.press();
        await _flush();
        expect(toggles, 0);

        platform.registerGate!.complete();
        final GlobalHotkeyOperationResult result = await first;
        expect(result.succeeded, isTrue);
        expect(controller.status.busy, isFalse);
        expect(controller.status.registered, isTrue);
        expect(persisted, <bool>[true]);
        platform.press();
        await _flush();
        expect(toggles, 1);
        await controller.dispose();
      },
    );

    test(
      'persistence write failure is reported while registration and in-memory preference remain consistent',
      () async {
        final _FakeGlobalHotkeyPlatform platform = _FakeGlobalHotkeyPlatform();
        final List<bool> attempts = <bool>[];
        int toggles = 0;
        final GlobalHotkeyController controller = _controller(
          platform,
          persisted: attempts,
          toggler: () async => toggles++,
          persister: (bool enabled) async {
            attempts.add(enabled);
            throw StateError('disk full');
          },
        );
        final GlobalHotkeyOperationResult enable = await controller.setEnabled(
          true,
        );
        expect(enable.registered, isTrue);
        expect(enable.preferenceEnabled, isTrue);
        expect(enable.saveFailed, isTrue);
        expect(enable.failure, isNull);
        expect(enable.succeeded, isFalse);
        expect(attempts, <bool>[true]);
        expect(controller.status, const GlobalHotkeyStatus(registered: true));
        expect(controller.preferenceEnabled, isTrue);
        platform.press();
        await _flush();
        expect(toggles, 1);

        final GlobalHotkeyOperationResult disable = await controller.setEnabled(
          false,
        );
        expect(disable.registered, isFalse);
        expect(disable.preferenceEnabled, isFalse);
        expect(disable.saveFailed, isTrue);
        expect(disable.failure, isNull);
        expect(attempts, <bool>[true, false]);
        expect(controller.preferenceEnabled, isFalse);
        expect(controller.status, const GlobalHotkeyStatus());
        expect(platform.unregisterCalls, 1);
        await controller.dispose();
      },
    );

    test(
      'dispose cancels callbacks, unregisters and disposes the platform exactly once',
      () async {
        final _FakeGlobalHotkeyPlatform platform = _FakeGlobalHotkeyPlatform();
        int toggles = 0;
        final List<String> logs = <String>[];
        final GlobalHotkeyController controller = _controller(
          platform,
          initialPreference: true,
          logs: logs,
          toggler: () async => toggles++,
        );
        await controller.initialize();
        platform.press();
        await _flush();
        expect(toggles, 1);

        final Future<void> firstDispose = controller.dispose();
        final Future<void> secondDispose = controller.dispose();
        await Future.wait(<Future<void>>[firstDispose, secondDispose]);
        await controller.dispose(); // idempotent after completion
        expect(platform.unregisterCalls, 1);
        expect(platform.disposeCalls, 1);
        expect(platform.disposed, isTrue);
        expect(controller.isDisposed, isTrue);
        expect(controller.isRegistered, isFalse);
        expect(controller.status, const GlobalHotkeyStatus());
        await _flush();
        expect(toggles, 1);
        // Status remains readable after disposal.
        expect(controller.preferenceEnabled, isTrue);
        final GlobalHotkeyOperationResult ignored = await controller.setEnabled(
          true,
        );
        expect(ignored.ignored, isTrue);
        expect(platform.registerCalls, 1);
      },
    );

    test(
      'dispose during an in-flight register waits, then unregisters without persisting',
      () async {
        final _FakeGlobalHotkeyPlatform platform = _FakeGlobalHotkeyPlatform()
          ..registerGate = Completer<void>();
        final List<bool> persisted = <bool>[];
        int toggles = 0;
        final GlobalHotkeyController controller = _controller(
          platform,
          persisted: persisted,
          toggler: () async => toggles++,
        );
        final Future<GlobalHotkeyOperationResult> enabling = controller
            .setEnabled(true);
        bool disposed = false;
        final Future<void> disposing = controller.dispose().then(
          (_) => disposed = true,
        );
        await _flush();
        expect(disposed, isFalse);
        expect(platform.unregisterCalls, 0);
        platform.registerGate!.complete();
        await disposing;
        final GlobalHotkeyOperationResult result = await enabling;
        expect(result.ignored, isTrue);
        expect(disposed, isTrue);
        expect(platform.registerCalls, 1);
        expect(platform.unregisterCalls, 1);
        expect(platform.disposeCalls, 1);
        expect(persisted, isEmpty);
        platform.press();
        await _flush();
        expect(toggles, 0);
      },
    );

    test(
      'a throwing window toggler is logged and does not break later hotkey presses',
      () async {
        final _FakeGlobalHotkeyPlatform platform = _FakeGlobalHotkeyPlatform();
        final List<String> logs = <String>[];
        int calls = 0;
        final GlobalHotkeyController controller = _controller(
          platform,
          initialPreference: true,
          logs: logs,
          toggler: () async {
            calls++;
            throw StateError('window backend busy');
          },
        );
        await controller.initialize();
        platform.press();
        await _flush();
        expect(calls, 1);
        expect(
          logs.any((String l) => l.contains('global hotkey toggle failed')),
          isTrue,
        );
        platform.press();
        await _flush();
        expect(calls, 2);
        await controller.dispose();
      },
    );
  });

  group('DesktopShellController.toggleMainWindowFromHotkey', () {
    test(
      'visible window hides to tray (flush + hide), next press restores and focuses',
      () async {
        final ({
          DesktopShellController controller,
          FakeDesktopPlatform platform,
        })
        shell = await _buildShell();
        expect(shell.platform.windowVisible, isTrue);
        expect(shell.platform.windowMinimized, isFalse);

        await shell.controller.toggleMainWindowFromHotkey();
        expect(shell.platform.hideCalls, 1);
        expect(shell.platform.showAndFocusCalls, 0);
        expect(shell.platform.windowVisible, isFalse);
        expect(shell.platform.captureCalls, 1);
        expect(shell.platform.calls, contains('captureWindowState'));
        expect(shell.platform.calls, contains('hideToTray'));
        expect(shell.controller.isQuitting, isFalse);

        await shell.controller.toggleMainWindowFromHotkey();
        expect(shell.platform.showAndFocusCalls, 1);
        expect(shell.platform.windowVisible, isTrue);
        expect(shell.platform.hideCalls, 1);
        expect(shell.controller.isQuitting, isFalse);

        await shell.controller.toggleMainWindowFromHotkey();
        expect(shell.platform.hideCalls, 2);
        expect(shell.platform.showAndFocusCalls, 1);
      },
    );

    test(
      'minimized window is restored/shown/focused rather than hidden again',
      () async {
        final ({
          DesktopShellController controller,
          FakeDesktopPlatform platform,
        })
        shell = await _buildShell();
        shell.platform.windowVisible = true;
        shell.platform.windowMinimized = true;

        await shell.controller.toggleMainWindowFromHotkey();
        expect(shell.platform.showAndFocusCalls, 1);
        expect(shell.platform.hideCalls, 0);
        expect(shell.platform.windowMinimized, isFalse);
        expect(shell.platform.windowVisible, isTrue);
      },
    );

    test(
      'hidden-to-tray window shows and focuses; close-to-tray=false still hides via hotkey',
      () async {
        final ({
          DesktopShellController controller,
          FakeDesktopPlatform platform,
        })
        shell = await _buildShell();
        shell.platform.windowVisible = false;
        await shell.controller.toggleMainWindowFromHotkey();
        expect(shell.platform.showAndFocusCalls, 1);
        expect(shell.platform.hideCalls, 0);

        // The hotkey is independent from the close-button close-to-tray choice.
        shell.controller.setCloseToTray(false);
        await shell.controller.toggleMainWindowFromHotkey();
        expect(shell.platform.hideCalls, 1);
        expect(shell.controller.isQuitting, isFalse);
        expect(shell.platform.calls, isNot(contains('destroyWindow')));
      },
    );

    test(
      'rapid toggles are serialized so visibility checks and actions never interleave',
      () async {
        final ({
          DesktopShellController controller,
          FakeDesktopPlatform platform,
        })
        shell = await _buildShell();
        await Future.wait(<Future<void>>[
          shell.controller.toggleMainWindowFromHotkey(),
          shell.controller.toggleMainWindowFromHotkey(),
        ]);
        expect(shell.platform.hideCalls, 1);
        expect(shell.platform.showAndFocusCalls, 1);
        expect(shell.platform.windowVisible, isTrue);
      },
    );

    test('quitting or disposed shell ignores further hotkey toggles', () async {
      final ({DesktopShellController controller, FakeDesktopPlatform platform})
      shell = await _buildShell();
      await shell.controller.exitApplication();
      final int visibilityCalls = shell.platform.calls
          .where((String c) => c == 'isWindowVisible')
          .length;
      final int callsAfterExit = shell.platform.calls.length;
      await shell.controller.toggleMainWindowFromHotkey();
      expect(shell.platform.calls.length, callsAfterExit);
      expect(
        shell.platform.calls.where((String c) => c == 'isWindowVisible').length,
        visibilityCalls,
      );
      expect(shell.controller.isQuitting, isTrue);

      final ({DesktopShellController controller, FakeDesktopPlatform platform})
      disposed = await _buildShell();
      await disposed.controller.dispose();
      final int disposedCalls = disposed.platform.calls.length;
      await disposed.controller.toggleMainWindowFromHotkey();
      expect(disposed.platform.calls.length, disposedCalls);
    });

    test(
      'visibility query and hide/show platform errors are swallowed and logged',
      () async {
        final ({
          DesktopShellController controller,
          FakeDesktopPlatform platform,
        })
        shell = await _buildShell();
        shell.platform.visibilityError = StateError('probe failed');
        await expectLater(
          shell.controller.toggleMainWindowFromHotkey(),
          completes,
        );
        expect(shell.platform.hideCalls, 0);
        expect(shell.platform.showAndFocusCalls, 0);

        shell.platform.visibilityError = null;
        shell.platform.minimizedError = StateError('minimize probe failed');
        await expectLater(
          shell.controller.toggleMainWindowFromHotkey(),
          completes,
        );
        expect(shell.platform.hideCalls, 0);
        expect(shell.platform.showAndFocusCalls, 0);

        shell.platform.minimizedError = null;
        shell.platform.hideError = StateError('hide failed');
        await expectLater(
          shell.controller.toggleMainWindowFromHotkey(),
          completes,
        );
        expect(shell.platform.hideCalls, 1);
        expect(shell.platform.showAndFocusCalls, 0);
        expect(shell.controller.isQuitting, isFalse);

        shell.platform.hideError = null;
        shell.platform.windowVisible = false;
        shell.platform.showError = StateError('show failed');
        await expectLater(
          shell.controller.toggleMainWindowFromHotkey(),
          completes,
        );
        expect(shell.platform.showAndFocusCalls, 1);
        expect(shell.controller.isQuitting, isFalse);
      },
    );

    test(
      'toggle before initialization requests activation once initialization completes',
      () async {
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
        await controller.toggleMainWindowFromHotkey();
        expect(platform.calls, isEmpty);
        await controller.initialize(trayLabels: _labels);
        expect(platform.showAndFocusCalls, 1);
        expect(platform.hideCalls, 0);
      },
    );
  });
}
