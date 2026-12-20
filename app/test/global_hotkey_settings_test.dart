import 'dart:async';

import 'package:baidupcs_app/core/desktop/desktop_providers.dart';
import 'package:baidupcs_app/core/desktop/global_hotkey.dart';
import 'package:baidupcs_app/core/desktop/global_hotkey_bridge.dart';
import 'package:baidupcs_app/core/settings/app_preferences.dart';
import 'package:baidupcs_app/core/settings/preferences_controller.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/fake_global_hotkey_platform.dart';
import 'helpers/test_app.dart';

const ValueKey<String> _hotkeySwitch = ValueKey<String>(
  'settings-global-shortcut',
);
const ValueKey<String> _notificationsSwitch = ValueKey<String>(
  'settings-desktop-notifications',
);

bool _switchValue(WidgetTester tester, ValueKey<String> key) {
  return tester.widget<Switch>(find.byKey(key)).value;
}

bool _switchEnabled(WidgetTester tester, ValueKey<String> key) {
  return tester.widget<Switch>(find.byKey(key)).onChanged != null;
}

Future<void> _ensureVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await _ensureVisible(tester, finder);
  await tester.tap(finder);
}

Future<void> _pumpShort(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 40));
  await tester.pump(const Duration(milliseconds: 40));
}

void main() {
  testWidgets(
    'global shortcut row is hidden when no desktop controller is injected',
    (tester) async {
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
      );
      await goTo(tester, harness, '/settings');
      expect(find.byKey(_hotkeySwitch), findsNothing);
      expect(find.textContaining('Ctrl+Alt+Shift+B'), findsNothing);
      expect(find.text('桌面'), findsNothing);
    },
  );

  testWidgets(
    'with a desktop controller but no hotkey platform the row is visible, disabled and explains unavailability',
    (tester) async {
      final desktop = await buildTestDesktopShell();
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        overrides: <Override>[
          desktopShellControllerProvider.overrideWithValue(desktop.controller),
        ],
      );
      await goTo(tester, harness, '/settings');
      final Finder hotkeySwitch = find.byKey(_hotkeySwitch);
      await _ensureVisible(tester, hotkeySwitch);
      expect(hotkeySwitch, findsOneWidget);
      expect(find.text('全局快捷键（Ctrl+Alt+Shift+B）显示/隐藏主窗口'), findsOneWidget);
      expect(find.textContaining('仅在 Windows 桌面版有效，默认关闭'), findsOneWidget);
      expect(_switchValue(tester, _hotkeySwitch), isFalse);
      expect(_switchEnabled(tester, _hotkeySwitch), isFalse);
      expect(harness.container.read(globalHotkeyControllerProvider), isNull);
      expect(
        find.byKey(const ValueKey('settings-global-shortcut-unavailable')),
        findsOneWidget,
      );
      expect(find.textContaining('当前环境未提供全局快捷键服务'), findsOneWidget);
      // Existing desktop rows remain present and enabled in the same section.
      expect(
        find.byKey(const ValueKey('settings-close-to-tray')),
        findsOneWidget,
      );
      expect(find.byKey(_notificationsSwitch), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'user enable failure keeps switch/preference off, shows inline + SnackBar system error and retries successfully',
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
        overrides: <Override>[
          desktopShellControllerProvider.overrideWithValue(desktop.controller),
          globalHotkeyPlatformProvider.overrideWithValue(platform),
          demoDataEnabledProvider.overrideWithValue(false),
        ],
      );
      await goTo(tester, harness, '/settings');
      final Finder hotkeySwitch = find.byKey(_hotkeySwitch);
      await _ensureVisible(tester, hotkeySwitch);
      expect(_switchValue(tester, _hotkeySwitch), isFalse);

      await _tapVisible(tester, hotkeySwitch);
      await tester.pumpAndSettle();

      final GlobalHotkeyController controller = harness.container.read(
        globalHotkeyControllerProvider,
      )!;
      expect(platform.registerCalls, 1);
      expect(harness.store.value.desktopGlobalShortcutEnabled, isFalse);
      expect(harness.store.saved, isEmpty);
      expect(
        harness.container.read(desktopGlobalShortcutEnabledProvider),
        isFalse,
      );
      expect(controller.preferenceEnabled, isFalse);
      expect(controller.isRegistered, isFalse);
      expect(controller.status.failure!.windowsErrorCode, 1409);
      expect(_switchValue(tester, _hotkeySwitch), isFalse);
      expect(_switchEnabled(tester, _hotkeySwitch), isTrue);

      final Finder errorRow = find.byKey(
        const ValueKey('settings-global-shortcut-error'),
      );
      expect(errorRow, findsOneWidget);
      expect(
        find.descendant(
          of: errorRow,
          matching: find.textContaining('全局快捷键注册失败（系统错误 1409）'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: errorRow,
          matching: find.textContaining('Hot key is already registered.'),
        ),
        findsOneWidget,
      );
      expect(find.byType(SnackBar), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.textContaining('Hot key is already registered.'),
        ),
        findsOneWidget,
      );

      // Retry with the conflict cleared: persists true only now.
      platform.registerError = null;
      final Finder retry = find.byKey(
        const ValueKey('settings-global-shortcut-retry'),
      );
      expect(retry, findsOneWidget);
      await _tapVisible(tester, retry);
      await tester.pumpAndSettle();

      expect(platform.registerCalls, 2);
      expect(harness.store.value.desktopGlobalShortcutEnabled, isTrue);
      expect(harness.store.saved.last.desktopGlobalShortcutEnabled, isTrue);
      expect(
        harness.container.read(desktopGlobalShortcutEnabledProvider),
        isTrue,
      );
      expect(controller.preferenceEnabled, isTrue);
      expect(controller.isRegistered, isTrue);
      expect(controller.status.failure, isNull);
      expect(_switchValue(tester, _hotkeySwitch), isTrue);
      expect(errorRow, findsNothing);
      expect(
        find.byKey(const ValueKey('settings-global-shortcut-retry')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('settings-global-shortcut-status')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'busy registration disables the switch and suppresses duplicate taps and retries',
    (tester) async {
      final desktop = await buildTestDesktopShell();
      final Completer<void> gate = Completer<void>();
      final FakeGlobalHotkeyPlatform platform = FakeGlobalHotkeyPlatform()
        ..registerGate = gate;
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        overrides: <Override>[
          desktopShellControllerProvider.overrideWithValue(desktop.controller),
          globalHotkeyPlatformProvider.overrideWithValue(platform),
          demoDataEnabledProvider.overrideWithValue(false),
        ],
      );
      await goTo(tester, harness, '/settings');
      final Finder hotkeySwitch = find.byKey(_hotkeySwitch);
      await _ensureVisible(tester, hotkeySwitch);

      await tester.tap(hotkeySwitch);
      await _pumpShort(tester);
      final GlobalHotkeyController controller = harness.container.read(
        globalHotkeyControllerProvider,
      )!;
      expect(controller.status.busy, isTrue);
      expect(platform.registerCalls, 1);
      expect(_switchEnabled(tester, _hotkeySwitch), isFalse);
      expect(_switchValue(tester, _hotkeySwitch), isFalse);
      expect(
        find.byKey(const ValueKey('settings-global-shortcut-spinner')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('settings-global-shortcut-busy')),
        findsOneWidget,
      );
      expect(find.text('正在更新全局快捷键…'), findsOneWidget);

      // A tap while busy must be ignored (disabled Switch) and direct calls are
      // ignored by the controller too.
      await tester.tap(hotkeySwitch, warnIfMissed: false);
      await _pumpShort(tester);
      expect((await controller.setEnabled(false)).ignored, isTrue);
      expect((await controller.retry()).ignored, isTrue);
      expect(platform.registerCalls, 1);
      expect(platform.unregisterCalls, 0);
      expect(harness.store.saved, isEmpty);

      gate.complete();
      await tester.pumpAndSettle();
      expect(controller.status.busy, isFalse);
      expect(controller.status.registered, isTrue);
      expect(platform.registerCalls, 1);
      expect(_switchEnabled(tester, _hotkeySwitch), isTrue);
      expect(_switchValue(tester, _hotkeySwitch), isTrue);
      expect(harness.store.value.desktopGlobalShortcutEnabled, isTrue);
      expect(
        find.byKey(const ValueKey('settings-global-shortcut-spinner')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('settings-global-shortcut-status')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'notification and global shortcut switches are independent and persist their own fields',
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
      await goTo(tester, harness, '/settings');
      expect(_switchValue(tester, _notificationsSwitch), isTrue);
      expect(_switchValue(tester, _hotkeySwitch), isFalse);

      await _tapVisible(tester, find.byKey(_notificationsSwitch));
      await tester.pumpAndSettle();
      expect(harness.store.value.desktopNotificationsEnabled, isFalse);
      expect(harness.store.value.desktopGlobalShortcutEnabled, isFalse);
      expect(platform.registerCalls, 0);
      expect(_switchValue(tester, _notificationsSwitch), isFalse);
      expect(_switchValue(tester, _hotkeySwitch), isFalse);

      await _tapVisible(tester, find.byKey(_hotkeySwitch));
      await tester.pumpAndSettle();
      expect(platform.registerCalls, 1);
      expect(harness.store.value.desktopGlobalShortcutEnabled, isTrue);
      expect(harness.store.value.desktopNotificationsEnabled, isFalse);
      expect(_switchValue(tester, _hotkeySwitch), isTrue);
      expect(_switchValue(tester, _notificationsSwitch), isFalse);

      await _tapVisible(tester, find.byKey(_notificationsSwitch));
      await tester.pumpAndSettle();
      expect(harness.store.value.desktopNotificationsEnabled, isTrue);
      expect(harness.store.value.desktopGlobalShortcutEnabled, isTrue);
      expect(platform.registerCalls, 1);
      expect(platform.unregisterCalls, 0);

      await _tapVisible(tester, find.byKey(_hotkeySwitch));
      await tester.pumpAndSettle();
      expect(platform.unregisterCalls, 1);
      expect(harness.store.value.desktopGlobalShortcutEnabled, isFalse);
      expect(harness.store.value.desktopNotificationsEnabled, isTrue);
      expect(_switchValue(tester, _notificationsSwitch), isTrue);
      expect(_switchValue(tester, _hotkeySwitch), isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'global shortcut row and its inline error are localized in English',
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
        preferences: const AppPreferences(locale: AppLocalePreference.en),
        overrides: <Override>[
          desktopShellControllerProvider.overrideWithValue(desktop.controller),
          globalHotkeyPlatformProvider.overrideWithValue(platform),
          demoDataEnabledProvider.overrideWithValue(false),
        ],
      );
      await goTo(tester, harness, '/settings');
      final Finder hotkeySwitch = find.byKey(_hotkeySwitch);
      await _ensureVisible(tester, hotkeySwitch);
      expect(
        find.text(
          'Global shortcut (Ctrl+Alt+Shift+B) to show or hide the main window',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('Windows desktop only and off by default'),
        findsOneWidget,
      );
      expect(find.textContaining('全局快捷键（Ctrl+Alt+Shift+B）'), findsNothing);

      await _tapVisible(tester, hotkeySwitch);
      await tester.pumpAndSettle();
      expect(_switchValue(tester, _hotkeySwitch), isFalse);
      expect(
        find.textContaining(
          'Couldn’t register the global shortcut (system error 1409)',
        ),
        findsWidgets,
      );
      expect(find.text('Retry'), findsOneWidget);
      expect(find.textContaining('系统错误 1409'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'global shortcut controls fit and work on a narrow 420x820 settings viewport',
    (tester) async {
      final desktop = await buildTestDesktopShell();
      final FakeGlobalHotkeyPlatform platform = FakeGlobalHotkeyPlatform();
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(420, 820),
        overrides: <Override>[
          desktopShellControllerProvider.overrideWithValue(desktop.controller),
          globalHotkeyPlatformProvider.overrideWithValue(platform),
          demoDataEnabledProvider.overrideWithValue(false),
        ],
      );
      await goTo(tester, harness, '/settings');
      final Finder hotkeySwitch = find.byKey(_hotkeySwitch);
      await _tapVisible(tester, hotkeySwitch);
      await tester.pumpAndSettle();
      expect(platform.registerCalls, 1);
      expect(_switchValue(tester, _hotkeySwitch), isTrue);
      expect(harness.store.value.desktopGlobalShortcutEnabled, isTrue);
      expect(
        find.byKey(const ValueKey('settings-global-shortcut-status')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
