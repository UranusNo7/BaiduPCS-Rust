import 'package:baidupcs_app/core/desktop/desktop_platform.dart';
import 'package:baidupcs_app/core/desktop/desktop_providers.dart';
import 'package:baidupcs_app/core/desktop/desktop_shell_controller.dart';
import 'package:baidupcs_app/core/desktop/global_hotkey.dart';
import 'package:baidupcs_app/core/desktop/global_hotkey_bridge.dart';
import 'package:baidupcs_app/core/settings/app_preferences.dart';
import 'package:baidupcs_app/core/settings/preferences_controller.dart';
import 'package:baidupcs_app/core/settings/settings_store.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/features/auth/auth_controller.dart';
import 'package:baidupcs_app/features/auth/login_page.dart';
import 'package:baidupcs_app/features/files/files_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/fake_global_hotkey_platform.dart';
import 'helpers/test_app.dart';

class _FailingSaveStore extends InMemorySettingsStore {
  _FailingSaveStore();

  @override
  Future<void> save(AppPreferences preferences) async {
    throw StateError('disk full');
  }
}

Future<void> _drain(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 20));
  await tester.pumpAndSettle();
}

Future<void> _pumpControllerWork(WidgetTester tester) async {
  // Exit performs a chain of real async platform/store awaits (flush state,
  // unregister/dispose hotkey cleanup, destroy tray/window). Alternate real
  // event-loop turns with frame pumps so every continuation gets to run.
  for (int round = 0; round < 4; round++) {
    await tester.runAsync(() async {
      for (int i = 0; i < 8; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
}

const ValueKey<String> _hotkeySwitchKey = ValueKey<String>(
  'settings-global-shortcut',
);

void main() {
  testWidgets(
    'default test environment has no hotkey platform/controller and never registers',
    (tester) async {
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
      );
      expect(harness.container.read(globalHotkeyPlatformProvider), isNull);
      expect(harness.container.read(globalHotkeyControllerProvider), isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'demo/offline fallback never creates the hotkey controller or calls register even with pref true',
    (tester) async {
      final ({DesktopShellController controller, dynamic desktopPlatform})
      desktop = await buildTestDesktopShell();
      final FakeGlobalHotkeyPlatform platform = FakeGlobalHotkeyPlatform();
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        preferences: const AppPreferences(desktopGlobalShortcutEnabled: true),
        overrides: <Override>[
          desktopShellControllerProvider.overrideWithValue(desktop.controller),
          globalHotkeyPlatformProvider.overrideWithValue(platform),
          // demoDataEnabledProvider remains its default (true).
        ],
      );
      await _drain(tester);
      expect(harness.container.read(demoDataEnabledProvider), isTrue);
      expect(harness.container.read(globalHotkeyControllerProvider), isNull);
      expect(platform.registerCalls, 0);
      expect(platform.trace, isEmpty);
      expect(harness.store.saved, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'real desktop with default-off preference creates the controller but does not register until enabled',
    (tester) async {
      final desktop = await buildTestDesktopShell();
      final FakeGlobalHotkeyPlatform platform = FakeGlobalHotkeyPlatform();
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        overrides: <Override>[
          desktopShellControllerProvider.overrideWithValue(desktop.controller),
          globalHotkeyPlatformProvider.overrideWithValue(platform),
          demoDataEnabledProvider.overrideWithValue(false),
        ],
      );
      await _drain(tester);
      final GlobalHotkeyController? controller = harness.container.read(
        globalHotkeyControllerProvider,
      );
      expect(controller, isNotNull);
      expect(controller!.status, const GlobalHotkeyStatus());
      expect(platform.registerCalls, 0);
      expect(platform.unregisterCalls, 0);
      expect(controller.preferenceEnabled, isFalse);
      expect(
        harness.container.read(desktopGlobalShortcutEnabledProvider),
        isFalse,
      );
      expect(harness.store.saved, isEmpty);

      // A native callback before registration is ignored, even if one were
      // injected by a fake/routed channel.
      platform.press();
      await _drain(tester);
      expect(desktop.desktopPlatform.hideCalls, 0);
      expect(desktop.desktopPlatform.showAndFocusCalls, 0);
    },
  );

  testWidgets(
    'settings switch enables registration, persists true, toggles the window on hotkey presses and disables cleanly',
    (tester) async {
      final desktop = await buildTestDesktopShell();
      final FakeGlobalHotkeyPlatform platform = FakeGlobalHotkeyPlatform();
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        overrides: <Override>[
          desktopShellControllerProvider.overrideWithValue(desktop.controller),
          globalHotkeyPlatformProvider.overrideWithValue(platform),
          demoDataEnabledProvider.overrideWithValue(false),
        ],
      );
      await _drain(tester);
      await goTo(tester, harness, '/settings');
      final Finder hotkeySwitch = find.byKey(_hotkeySwitchKey);
      await tester.ensureVisible(hotkeySwitch);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(hotkeySwitch).value, isFalse);
      expect(tester.widget<Switch>(hotkeySwitch).onChanged, isNotNull);
      expect(platform.registerCalls, 0);

      await tester.tap(hotkeySwitch);
      await tester.pumpAndSettle();

      expect(platform.registerCalls, 1);
      expect(platform.unregisterCalls, 0);
      expect(harness.store.value.desktopGlobalShortcutEnabled, isTrue);
      expect(harness.store.saved.last.desktopGlobalShortcutEnabled, isTrue);
      expect(
        harness.container.read(desktopGlobalShortcutEnabledProvider),
        isTrue,
      );
      expect(tester.widget<Switch>(hotkeySwitch).value, isTrue);
      final GlobalHotkeyController controller = harness.container.read(
        globalHotkeyControllerProvider,
      )!;
      expect(controller.status.registered, isTrue);
      expect(controller.status.failure, isNull);
      expect(
        find.byKey(const ValueKey('settings-global-shortcut-status')),
        findsOneWidget,
      );
      expect(find.text('已启用：Ctrl+Alt+Shift+B'), findsOneWidget);

      // Real callback wiring: visible window hides to tray; second press brings
      // it back. The settings page being on screen does not affect this.
      platform.press();
      await _drain(tester);
      expect(desktop.desktopPlatform.hideCalls, 1);
      expect(desktop.desktopPlatform.showAndFocusCalls, 0);
      expect(desktop.desktopPlatform.windowVisible, isFalse);

      platform.press();
      await _drain(tester);
      expect(desktop.desktopPlatform.hideCalls, 1);
      expect(desktop.desktopPlatform.showAndFocusCalls, 1);
      expect(desktop.desktopPlatform.windowVisible, isTrue);

      // Disable through the same switch: unregisters and persists false.
      await tester.tap(hotkeySwitch);
      await tester.pumpAndSettle();
      expect(platform.unregisterCalls, 1);
      expect(platform.registerCalls, 1);
      expect(harness.store.value.desktopGlobalShortcutEnabled, isFalse);
      expect(harness.store.saved.last.desktopGlobalShortcutEnabled, isFalse);
      expect(
        harness.container.read(desktopGlobalShortcutEnabledProvider),
        isFalse,
      );
      expect(tester.widget<Switch>(hotkeySwitch).value, isFalse);
      expect(controller.status, const GlobalHotkeyStatus());
      expect(
        find.byKey(const ValueKey('settings-global-shortcut-status')),
        findsNothing,
      );
      platform.press();
      await _drain(tester);
      expect(desktop.desktopPlatform.hideCalls, 1);
      expect(desktop.desktopPlatform.showAndFocusCalls, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'startup preference true auto-registers; registration failure keeps the switch on with inline error and retry succeeds',
    (tester) async {
      final desktop = await buildTestDesktopShell();
      final FakeGlobalHotkeyPlatform platform = FakeGlobalHotkeyPlatform()
        ..registerError = const GlobalHotkeyException(
          code: 'windows_error_1409',
          message: 'Hot key is already registered.',
          windowsErrorCode: 1409,
        );
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        preferences: const AppPreferences(desktopGlobalShortcutEnabled: true),
        overrides: <Override>[
          desktopShellControllerProvider.overrideWithValue(desktop.controller),
          globalHotkeyPlatformProvider.overrideWithValue(platform),
          demoDataEnabledProvider.overrideWithValue(false),
        ],
      );
      await _drain(tester);
      final GlobalHotkeyController controller = harness.container.read(
        globalHotkeyControllerProvider,
      )!;
      expect(platform.registerCalls, 1);
      expect(controller.status.busy, isFalse);
      expect(controller.status.registered, isFalse);
      expect(controller.status.failure!.windowsErrorCode, 1409);
      expect(controller.preferenceEnabled, isTrue);
      expect(harness.store.saved, isEmpty);

      await goTo(tester, harness, '/settings');
      final Finder hotkeySwitch = find.byKey(_hotkeySwitchKey);
      await tester.ensureVisible(hotkeySwitch);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(hotkeySwitch).value, isTrue);
      expect(
        find.byKey(const ValueKey('settings-global-shortcut-error')),
        findsOneWidget,
      );
      expect(find.textContaining('全局快捷键注册失败（系统错误 1409）'), findsWidgets);
      expect(
        find.textContaining('Hot key is already registered.'),
        findsWidgets,
      );
      final Finder retryButton = find.byKey(
        const ValueKey('settings-global-shortcut-retry'),
      );
      expect(retryButton, findsOneWidget);

      // While failed registration persists, hotkey events do nothing.
      platform.press();
      await _drain(tester);
      expect(desktop.desktopPlatform.hideCalls, 0);

      platform.registerError = null;
      await _tapVisible(tester, retryButton);
      await tester.pumpAndSettle();
      expect(platform.registerCalls, 2);
      expect(controller.status.registered, isTrue);
      expect(controller.status.failure, isNull);
      expect(
        harness.store.saved,
        isEmpty,
        reason: 'preference was already true',
      );
      expect(
        find.byKey(const ValueKey('settings-global-shortcut-error')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('settings-global-shortcut-status')),
        findsOneWidget,
      );
      expect(tester.widget<Switch>(hotkeySwitch).value, isTrue);

      platform.press();
      await _drain(tester);
      expect(desktop.desktopPlatform.hideCalls, 1);

      // Turning the switch off while pref=true unregisters and persists false.
      await tester.tap(hotkeySwitch);
      await tester.pumpAndSettle();
      expect(platform.unregisterCalls, 1);
      expect(harness.store.value.desktopGlobalShortcutEnabled, isFalse);
      expect(harness.store.saved.last.desktopGlobalShortcutEnabled, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'startup preference true with working registration restores without rewriting the preference',
    (tester) async {
      final desktop = await buildTestDesktopShell();
      final FakeGlobalHotkeyPlatform platform = FakeGlobalHotkeyPlatform();
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        preferences: const AppPreferences(desktopGlobalShortcutEnabled: true),
        overrides: <Override>[
          desktopShellControllerProvider.overrideWithValue(desktop.controller),
          globalHotkeyPlatformProvider.overrideWithValue(platform),
          demoDataEnabledProvider.overrideWithValue(false),
        ],
      );
      await _drain(tester);
      final GlobalHotkeyController controller = harness.container.read(
        globalHotkeyControllerProvider,
      )!;
      expect(platform.registerCalls, 1);
      expect(controller.status, const GlobalHotkeyStatus(registered: true));
      expect(harness.store.value.desktopGlobalShortcutEnabled, isTrue);
      expect(harness.store.saved, isEmpty);

      await goTo(tester, harness, '/settings');
      final Finder hotkeySwitch = find.byKey(_hotkeySwitchKey);
      await tester.ensureVisible(hotkeySwitch);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(hotkeySwitch).value, isTrue);
      expect(find.text('已启用：Ctrl+Alt+Shift+B'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'hotkey remains registered after logout, still toggles the main window, and does not auto-login',
    (tester) async {
      final desktop = await buildTestDesktopShell();
      final FakeGlobalHotkeyPlatform platform = FakeGlobalHotkeyPlatform();
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        preferences: const AppPreferences(desktopGlobalShortcutEnabled: true),
        overrides: <Override>[
          desktopShellControllerProvider.overrideWithValue(desktop.controller),
          globalHotkeyPlatformProvider.overrideWithValue(platform),
          demoDataEnabledProvider.overrideWithValue(false),
        ],
      );
      await _drain(tester);
      expect(platform.registerCalls, 1);
      final GlobalHotkeyController controller = harness.container.read(
        globalHotkeyControllerProvider,
      )!;
      expect(controller.status.registered, isTrue);

      await harness.container.read(authControllerProvider.notifier).logout();
      await tester.pumpAndSettle();
      expect(find.byType(LoginPage), findsOneWidget);
      expect(find.byType(FilesPage), findsNothing);
      // Logout must not unregister or clear the preference.
      expect(platform.unregisterCalls, 0);
      expect(platform.disposeCalls, 0);
      expect(controller.isRegistered, isTrue);
      expect(controller.status.registered, isTrue);
      expect(harness.store.value.desktopGlobalShortcutEnabled, isTrue);
      expect(
        harness.container.read(globalHotkeyControllerProvider),
        same(controller),
      );

      // Hotkey still controls the window on the login page and does not log in.
      platform.press();
      await _drain(tester);
      expect(desktop.desktopPlatform.hideCalls, 1);
      expect(desktop.desktopPlatform.windowVisible, isFalse);
      expect(find.byType(LoginPage), findsOneWidget);
      platform.press();
      await _drain(tester);
      expect(desktop.desktopPlatform.showAndFocusCalls, 1);
      expect(desktop.desktopPlatform.windowVisible, isTrue);
      expect(find.byType(LoginPage), findsOneWidget);
      expect(platform.unregisterCalls, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'tray quit waits for unregister + channel disposal before destroying the window',
    (tester) async {
      final desktop = await buildTestDesktopShell();
      final FakeGlobalHotkeyPlatform platform = FakeGlobalHotkeyPlatform();
      await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        preferences: const AppPreferences(desktopGlobalShortcutEnabled: true),
        overrides: <Override>[
          desktopShellControllerProvider.overrideWithValue(desktop.controller),
          globalHotkeyPlatformProvider.overrideWithValue(platform),
          demoDataEnabledProvider.overrideWithValue(false),
        ],
      );
      await _drain(tester);
      expect(platform.registerCalls, 1);
      final GlobalHotkeyController controller = ProviderScope.containerOf(
        tester.element(find.byType(FilesPage)),
      ).read(globalHotkeyControllerProvider)!;
      expect(controller.status.registered, isTrue);

      desktop.desktopPlatform.emit(DesktopShellEvent.quitRequested);
      await _pumpControllerWork(tester);

      expect(desktop.controller.isQuitting, isTrue);
      expect(desktop.desktopPlatform.calls, contains('destroyWindow'));
      expect(platform.unregisterCalls, 1);
      expect(platform.disposeCalls, 1);
      expect(platform.disposed, isTrue);
      expect(controller.isDisposed, isTrue);
      expect(controller.isRegistered, isFalse);
      expect(controller.status, const GlobalHotkeyStatus());
      // Teardown/provider disposal must not repeat native cleanup.
      await controller.dispose();
      expect(platform.unregisterCalls, 1);
      expect(platform.disposeCalls, 1);
      platform.press();
      await _drain(tester);
      expect(desktop.desktopPlatform.hideCalls, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'persistence failure after successful registration keeps memory state and registration aligned and shows a save warning',
    (tester) async {
      final desktop = await buildTestDesktopShell();
      final FakeGlobalHotkeyPlatform platform = FakeGlobalHotkeyPlatform();
      final _FailingSaveStore store = _FailingSaveStore();
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        store: store,
        overrides: <Override>[
          desktopShellControllerProvider.overrideWithValue(desktop.controller),
          globalHotkeyPlatformProvider.overrideWithValue(platform),
          demoDataEnabledProvider.overrideWithValue(false),
        ],
      );
      await _drain(tester);
      await goTo(tester, harness, '/settings');
      final Finder hotkeySwitch = find.byKey(_hotkeySwitchKey);
      await tester.ensureVisible(hotkeySwitch);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(hotkeySwitch).value, isFalse);

      await tester.tap(hotkeySwitch);
      await tester.pumpAndSettle();

      // Registration succeeded, so the preference flips in memory and the live
      // hotkey is active even though writing the file failed.
      final GlobalHotkeyController controller = harness.container.read(
        globalHotkeyControllerProvider,
      )!;
      expect(platform.registerCalls, 1);
      expect(controller.status.registered, isTrue);
      expect(controller.preferenceEnabled, isTrue);
      expect(
        harness.container.read(desktopGlobalShortcutEnabledProvider),
        isTrue,
      );
      expect(tester.widget<Switch>(hotkeySwitch).value, isTrue);
      expect(store.value.desktopGlobalShortcutEnabled, isFalse);
      expect(store.saved, isEmpty);
      expect(find.text('全局快捷键设置已在本次运行中生效，但无法保存，重启后可能需要重新设置。'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('settings-global-shortcut-status')),
        findsOneWidget,
      );
      platform.press();
      await _drain(tester);
      expect(desktop.desktopPlatform.hideCalls, 1);

      // Disabling unregisters and flips memory back even though saving fails.
      await tester.tap(hotkeySwitch);
      await tester.pumpAndSettle();
      expect(platform.unregisterCalls, 1);
      expect(controller.status, const GlobalHotkeyStatus());
      expect(controller.preferenceEnabled, isFalse);
      expect(
        harness.container.read(desktopGlobalShortcutEnabledProvider),
        isFalse,
      );
      expect(tester.widget<Switch>(hotkeySwitch).value, isFalse);
      expect(tester.takeException(), isNull);
    },
  );
}
