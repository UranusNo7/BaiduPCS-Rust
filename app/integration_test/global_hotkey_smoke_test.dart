import 'package:baidupcs_app/core/desktop/global_hotkey.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// Windows runner smoke for the real `baidupcs/global_hotkey` channel
/// (`windows/runner/global_hotkey.cpp`). Run separately on Windows:
///
///   cd app
///   flutter test integration_test/global_hotkey_smoke_test.dart -d windows --no-pub
///
/// It invokes the native `RegisterHotKey(hwnd, 0xB0B1, MOD_CONTROL | MOD_ALT |
/// MOD_SHIFT | MOD_NOREPEAT, 'B')` / `UnregisterHotKey` path and checks the
/// structured results: first register ok, repeated register ok with
/// `alreadyRegistered`, first unregister ok with `wasRegistered`, repeated
/// unregister ok/idempotent. If the combination is already owned by another
/// process on this machine, `register` returns `ok=false` with the real Win32
/// error code/text and this test fails with that actual error (never fakes
/// success).
///
/// No physical key combination or WM_HOTKEY is synthesized here. The native
/// `WM_HOTKEY -> onHotkey -> Dart toggle` path is covered by:
///   * unit/widget tests with a mocked method channel incoming `onHotkey` and
///     fake platform + fake desktop shell;
///   * manual desktop verification of the real shortcut (README).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'runner global_hotkey channel registers idempotently and unregisters',
    (tester) async {
      const MethodChannel raw = MethodChannel(kGlobalHotkeyChannelName);

      Future<Map<Object?, Object?>?> invoke(String method) {
        return raw.invokeMapMethod<Object?, Object?>(method);
      }

      String describe(Map<Object?, Object?>? result) {
        if (result == null) return '<null response>';
        return 'ok=${result['ok']} registered=${result['registered']} '
            'errorCode=${result['errorCode']} error=${result['error']}';
      }

      Map<Object?, Object?> requireOk(
        Map<Object?, Object?>? result,
        String operation,
      ) {
        if (result == null || result['ok'] != true) {
          fail(
            'Native $operation failed: ${describe(result)}. '
            'If errorCode is 1409 (ERROR_HOTKEY_ALREADY_REGISTERED), another '
            'process currently owns Ctrl+Alt+Shift+B.',
          );
        }
        return result;
      }

      try {
        final Map<Object?, Object?> first = requireOk(
          await invoke('register'),
          'register',
        );
        expect(first['registered'], isTrue);
        expect(first['hotkey'], kGlobalHotkeyLabel);
        expect(first['alreadyRegistered'], isNot(isTrue));

        final Map<Object?, Object?> second = requireOk(
          await invoke('register'),
          'second register',
        );
        expect(second['registered'], isTrue);
        expect(second['alreadyRegistered'], isTrue);

        final Map<Object?, Object?> firstUnregister = requireOk(
          await invoke('unregister'),
          'unregister',
        );
        expect(firstUnregister['registered'], isFalse);
        expect(firstUnregister['wasRegistered'], isTrue);

        // Repeated unregister is a successful no-op.
        final Map<Object?, Object?> secondUnregister = requireOk(
          await invoke('unregister'),
          'second unregister',
        );
        expect(secondUnregister['registered'], isFalse);
        expect(secondUnregister['wasRegistered'], isNot(isTrue));

        // The production Dart platform can register again through the same
        // runner channel after the raw calls above, proving the channel
        // handler path used by the app works end to end.
        final MethodChannelGlobalHotkeyPlatform platform =
            MethodChannelGlobalHotkeyPlatform();
        await platform.register();
        await platform.unregister();
        await platform.dispose();
      } finally {
        // Never leave the global hotkey registered, even if an assertion or
        // register failed midway.
        try {
          await invoke('unregister');
        } catch (_) {
          // Best effort; the runner also unregisters in OnWindowDestroy.
        }
        raw.setMethodCallHandler(null);
      }
    },
  );
}
