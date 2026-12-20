import 'package:baidupcs_app/core/desktop/desktop_platform.dart';
import 'package:baidupcs_app/core/desktop/desktop_providers.dart';
import 'package:baidupcs_app/core/desktop/desktop_shell_controller.dart';
import 'package:baidupcs_app/core/desktop/window_state.dart';
import 'package:baidupcs_app/core/settings/app_preferences.dart';
import 'package:baidupcs_app/core/settings/preferences_controller.dart';
import 'package:baidupcs_app/core/settings/settings_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/fake_desktop_platform.dart';
import 'helpers/test_app.dart';

const DesktopTrayLabels _labels = DesktopTrayLabels(
  showWindow: '显示主窗口',
  quit: '退出应用',
  tooltip: 'BaiduPCS',
);

typedef _DesktopHarness = ({
  DesktopShellController controller,
  FakeDesktopPlatform platform,
});

Future<_DesktopHarness> _buildDesktop() async {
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

bool _switchValue(WidgetTester tester, String key) {
  return tester.widget<Switch>(find.byKey(ValueKey<String>(key))).value;
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
}

/// In-memory store whose save fails; used to exercise the save-warning path
/// without touching the real file system.
class _FailingSaveStore extends InMemorySettingsStore {
  _FailingSaveStore();

  @override
  Future<void> save(AppPreferences preferences) async {
    throw StateError('disk full');
  }
}

const String _switchKey = 'settings-desktop-notifications';

void main() {
  testWidgets('notification switch is hidden without a desktop controller', (
    tester,
  ) async {
    // Default app/test environment: no desktop controller injected (same as
    // Android/web or a test that did not opt into the desktop shell).
    final AppHarness plain = await pumpTestApp(
      tester,
      size: const Size(1440, 900),
    );
    await goTo(tester, plain, '/settings');
    expect(find.byKey(const ValueKey(_switchKey)), findsNothing);
    expect(find.text('任务完成或失败时显示系统通知'), findsNothing);
    expect(find.text('桌面'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'notification switch defaults on when a desktop controller is injected',
    (tester) async {
      final _DesktopHarness desktop = await _buildDesktop();
      final AppHarness desktopApp = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        overrides: [
          desktopShellControllerProvider.overrideWithValue(desktop.controller),
        ],
      );
      await goTo(tester, desktopApp, '/settings');
      expect(find.text('桌面'), findsOneWidget);
      expect(find.byKey(const ValueKey(_switchKey)), findsOneWidget);
      expect(find.text('任务完成或失败时显示系统通知'), findsOneWidget);
      expect(
        find.textContaining('下载、上传、文件夹下载、自动备份、转存或分享同步结束时会发送 Windows 通知'),
        findsOneWidget,
      );
      expect(_switchValue(tester, _switchKey), isTrue);
      // Existing desktop switches are untouched by the new row.
      expect(_switchValue(tester, 'settings-close-to-tray'), isTrue);
      expect(_switchValue(tester, 'settings-launch-at-startup'), isFalse);
    },
  );

  testWidgets(
    'toggling the notification switch persists off/on and updates preferences immediately',
    (tester) async {
      final _DesktopHarness desktop = await _buildDesktop();
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        overrides: [
          desktopShellControllerProvider.overrideWithValue(desktop.controller),
        ],
      );
      await goTo(tester, harness, '/settings');
      expect(harness.store.value.desktopNotificationsEnabled, isTrue);
      expect(
        harness.container.read(desktopNotificationsEnabledProvider),
        isTrue,
      );
      expect(_switchValue(tester, _switchKey), isTrue);

      await _tapVisible(tester, find.byKey(const ValueKey(_switchKey)));
      await tester.pumpAndSettle();

      expect(_switchValue(tester, _switchKey), isFalse);
      expect(harness.store.value.desktopNotificationsEnabled, isFalse);
      expect(harness.store.saved.last.desktopNotificationsEnabled, isFalse);
      expect(
        harness.container.read(desktopNotificationsEnabledProvider),
        isFalse,
      );
      // Other persisted preferences survive.
      expect(harness.store.value.closeToTray, isTrue);
      expect(harness.store.value.launchAtStartup, isFalse);
      expect(harness.store.value.themeMode, ThemeMode.system);
      expect(harness.container.read(closeToTrayProvider), isTrue);
      // No native autostart call is made by the notification row.
      expect(
        desktop.platform.calls.where(
          (String call) => call.startsWith('setAutoStart'),
        ),
        isEmpty,
      );

      await _tapVisible(tester, find.byKey(const ValueKey(_switchKey)));
      await tester.pumpAndSettle();

      expect(_switchValue(tester, _switchKey), isTrue);
      expect(harness.store.value.desktopNotificationsEnabled, isTrue);
      expect(harness.store.saved.last.desktopNotificationsEnabled, isTrue);
      expect(
        harness.container.read(desktopNotificationsEnabledProvider),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a persisted off value is restored and the desktop notification row is localized in English',
    (tester) async {
      final _DesktopHarness desktop = await _buildDesktop();
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        preferences: const AppPreferences(
          locale: AppLocalePreference.en,
          desktopNotificationsEnabled: false,
        ),
        overrides: [
          desktopShellControllerProvider.overrideWithValue(desktop.controller),
        ],
      );
      await goTo(tester, harness, '/settings');

      expect(find.text('Desktop'), findsOneWidget);
      expect(
        find.text('Show system notifications when tasks finish or fail'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Turning this off stops reminders immediately'),
        findsOneWidget,
      );
      expect(find.text('任务完成或失败时显示系统通知'), findsNothing);
      expect(_switchValue(tester, _switchKey), isFalse);
      expect(
        harness.container.read(desktopNotificationsEnabledProvider),
        isFalse,
      );
      expect(harness.store.value.desktopNotificationsEnabled, isFalse);

      // Re-enable in English and ensure the stored value flips back.
      await _tapVisible(tester, find.byKey(const ValueKey(_switchKey)));
      await tester.pumpAndSettle();
      expect(_switchValue(tester, _switchKey), isTrue);
      expect(harness.store.value.desktopNotificationsEnabled, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a failing store keeps the new switch value in memory and shows a save warning',
    (tester) async {
      final _DesktopHarness desktop = await _buildDesktop();
      final _FailingSaveStore store = _FailingSaveStore();
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        store: store,
        overrides: [
          desktopShellControllerProvider.overrideWithValue(desktop.controller),
        ],
      );
      await goTo(tester, harness, '/settings');
      expect(_switchValue(tester, _switchKey), isTrue);

      await _tapVisible(tester, find.byKey(const ValueKey(_switchKey)));
      await tester.pumpAndSettle();

      // The choice applies immediately in memory even though saving failed.
      expect(_switchValue(tester, _switchKey), isFalse);
      expect(
        harness.container.read(desktopNotificationsEnabledProvider),
        isFalse,
      );
      expect(
        harness.container
            .read(preferencesControllerProvider)
            .desktopNotificationsEnabled,
        isFalse,
      );
      // The failed save never overwrote the persisted snapshot.
      expect(store.value.desktopNotificationsEnabled, isTrue);
      expect(store.saved, isEmpty);
      expect(find.text('系统通知设置已在本次运行中生效，但无法保存，重启后可能需要重新设置。'), findsOneWidget);
      // The switch remains interactive; turning it back on works in memory.
      await tester.tap(find.byKey(const ValueKey(_switchKey)));
      await tester.pumpAndSettle();
      expect(_switchValue(tester, _switchKey), isTrue);
      expect(
        harness.container.read(desktopNotificationsEnabledProvider),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'notification switch is reachable on a narrow 420x820 window with the desktop card',
    (tester) async {
      final _DesktopHarness desktop = await _buildDesktop();
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(420, 820),
        overrides: [
          desktopShellControllerProvider.overrideWithValue(desktop.controller),
        ],
      );
      await goTo(tester, harness, '/settings');
      final Finder notificationSwitch = find.byKey(const ValueKey(_switchKey));
      await _tapVisible(tester, notificationSwitch);
      await tester.pumpAndSettle();

      expect(harness.store.value.desktopNotificationsEnabled, isFalse);
      expect(_switchValue(tester, _switchKey), isFalse);
      expect(tester.takeException(), isNull);
    },
  );
}
