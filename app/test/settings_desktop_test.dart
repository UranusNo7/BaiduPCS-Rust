import 'package:baidupcs_app/core/desktop/desktop_platform.dart';
import 'package:baidupcs_app/core/desktop/desktop_providers.dart';
import 'package:baidupcs_app/core/desktop/desktop_shell_controller.dart';
import 'package:baidupcs_app/core/desktop/window_state.dart';
import 'package:baidupcs_app/core/settings/app_preferences.dart';
import 'package:baidupcs_app/core/settings/preferences_controller.dart';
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
  InMemoryWindowStateStore windowStore,
});

/// Builds a real [DesktopShellController] wired to the in-memory fake platform.
/// It is initialized before use so close/hide decisions behave like production,
/// without touching window_manager, tray_manager or the registry.
Future<_DesktopHarness> _buildDesktop({bool closeToTray = true}) async {
  final FakeDesktopPlatform platform = FakeDesktopPlatform();
  final InMemoryWindowStateStore windowStore = InMemoryWindowStateStore();
  final DesktopShellController controller = DesktopShellController(
    desktopPlatform: platform,
    windowStateStore: windowStore,
    initialCloseToTray: closeToTray,
    log: (String _) {},
  );
  addTearDown(() async {
    await controller.dispose();
    await platform.close();
  });
  await controller.initialize(trayLabels: _labels);
  platform.calls.clear();
  return (controller: controller, platform: platform, windowStore: windowStore);
}

bool _switchValue(WidgetTester tester, String key) {
  return tester.widget<Switch>(find.byKey(ValueKey<String>(key))).value;
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
}

/// Lets the controller's chained async close/exit work (capture → save →
/// destroy tray/window) run to completion on the real event loop, then
/// rebuilds the widget tree.
Future<void> _pumpPlatform(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (int i = 0; i < 5; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  });
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'desktop section is hidden when no desktop controller is injected',
    (tester) async {
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
      );
      await goTo(tester, harness, '/settings');

      expect(find.text('外观'), findsOneWidget);
      expect(find.text('桌面'), findsNothing);
      expect(
        find.byKey(const ValueKey('settings-close-to-tray')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('settings-launch-at-startup')),
        findsNothing,
      );
      expect(find.text('关闭窗口时最小化到托盘'), findsNothing);
      expect(find.text('开机自启'), findsNothing);
    },
  );

  testWidgets(
    'desktop section sits between appearance and about with both switches',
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

      expect(find.text('桌面'), findsOneWidget);
      expect(find.text('关闭窗口时最小化到托盘'), findsOneWidget);
      expect(find.text('开机自启'), findsOneWidget);
      expect(find.text('再次启动应用时会激活已有窗口；窗口大小、位置与最大化状态会自动记忆。'), findsOneWidget);

      final Finder closeToTraySwitch = find.byKey(
        const ValueKey('settings-close-to-tray'),
      );
      final Finder startupSwitch = find.byKey(
        const ValueKey('settings-launch-at-startup'),
      );
      expect(closeToTraySwitch, findsOneWidget);
      expect(startupSwitch, findsOneWidget);
      expect(_switchValue(tester, 'settings-close-to-tray'), isTrue);
      expect(_switchValue(tester, 'settings-launch-at-startup'), isFalse);

      final double appearanceY = tester.getTopLeft(find.text('外观')).dy;
      final double desktopY = tester.getTopLeft(find.text('桌面')).dy;
      final double aboutY = tester.getTopLeft(find.text('关于')).dy;
      expect(appearanceY, lessThan(desktopY));
      expect(desktopY, lessThan(aboutY));
    },
  );

  testWidgets('close-to-tray switch persists and takes effect immediately', (
    tester,
  ) async {
    final _DesktopHarness desktop = await _buildDesktop();
    final AppHarness harness = await pumpTestApp(
      tester,
      size: const Size(1440, 900),
      overrides: [
        desktopShellControllerProvider.overrideWithValue(desktop.controller),
      ],
    );
    await goTo(tester, harness, '/settings');
    expect(harness.store.value.closeToTray, isTrue);
    expect(desktop.controller.closeToTray, isTrue);

    await _tapVisible(
      tester,
      find.byKey(const ValueKey('settings-close-to-tray')),
    );
    await tester.pumpAndSettle();

    expect(_switchValue(tester, 'settings-close-to-tray'), isFalse);
    expect(harness.store.value.closeToTray, isFalse);
    expect(harness.store.saved.last.closeToTray, isFalse);
    expect(harness.store.value.launchAtStartup, isFalse);
    expect(desktop.controller.closeToTray, isFalse);

    // No restart needed: the next close request exits instead of hiding.
    desktop.platform.emit(DesktopShellEvent.closeRequested);
    await _pumpPlatform(tester);
    expect(desktop.platform.hideCalls, 0);
    expect(desktop.platform.calls, contains('destroyTray'));
    expect(desktop.platform.calls, contains('destroyWindow'));
    expect(desktop.controller.isQuitting, isTrue);
  });

  testWidgets(
    'a persisted close-to-tray=false is restored and can be re-enabled',
    (tester) async {
      final _DesktopHarness desktop = await _buildDesktop(closeToTray: false);
      const AppPreferences preferences = AppPreferences(closeToTray: false);
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        preferences: preferences,
        overrides: [
          desktopShellControllerProvider.overrideWithValue(desktop.controller),
        ],
      );
      await goTo(tester, harness, '/settings');
      expect(_switchValue(tester, 'settings-close-to-tray'), isFalse);

      await _tapVisible(
        tester,
        find.byKey(const ValueKey('settings-close-to-tray')),
      );
      await tester.pumpAndSettle();

      expect(_switchValue(tester, 'settings-close-to-tray'), isTrue);
      expect(harness.store.value.closeToTray, isTrue);
      expect(desktop.controller.closeToTray, isTrue);

      // Enabled again: the next close hides to the tray.
      desktop.platform.emit(DesktopShellEvent.closeRequested);
      await _pumpPlatform(tester);
      expect(desktop.platform.hideCalls, 1);
      expect(desktop.platform.calls, isNot(contains('destroyWindow')));
      expect(desktop.controller.isQuitting, isFalse);
    },
  );

  testWidgets(
    'launch-at-startup switch invokes the platform, persists and updates UI',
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
      expect(_switchValue(tester, 'settings-launch-at-startup'), isFalse);
      expect(harness.store.value.launchAtStartup, isFalse);

      final Finder startupSwitch = find.byKey(
        const ValueKey('settings-launch-at-startup'),
      );
      await _tapVisible(tester, startupSwitch);
      await tester.pumpAndSettle();

      expect(desktop.platform.calls, contains('setAutoStart:true'));
      expect(_switchValue(tester, 'settings-launch-at-startup'), isTrue);
      expect(harness.store.value.launchAtStartup, isTrue);
      expect(harness.store.saved.last.launchAtStartup, isTrue);
      expect(harness.store.value.closeToTray, isTrue);
      expect(harness.store.value.themeMode, ThemeMode.system);

      await _tapVisible(tester, startupSwitch);
      await tester.pumpAndSettle();

      expect(desktop.platform.calls, contains('setAutoStart:false'));
      expect(_switchValue(tester, 'settings-launch-at-startup'), isFalse);
      expect(harness.store.value.launchAtStartup, isFalse);
      expect(harness.store.saved.last.launchAtStartup, isFalse);
      expect(
        desktop.platform.calls.where(
          (String c) => c.startsWith('setAutoStart'),
        ),
        <String>['setAutoStart:true', 'setAutoStart:false'],
      );
    },
  );

  testWidgets(
    'failed launch-at-startup write keeps the switch off, shows an error and can retry',
    (tester) async {
      final _DesktopHarness desktop = await _buildDesktop();
      desktop.platform.autoStartResult = false;
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        overrides: [
          desktopShellControllerProvider.overrideWithValue(desktop.controller),
        ],
      );
      await goTo(tester, harness, '/settings');
      final Finder startupSwitch = find.byKey(
        const ValueKey('settings-launch-at-startup'),
      );

      await _tapVisible(tester, startupSwitch);
      await tester.pumpAndSettle();

      expect(desktop.platform.calls, contains('setAutoStart:true'));
      // The preference is not flipped on failure, so the switch stays off.
      expect(_switchValue(tester, 'settings-launch-at-startup'), isFalse);
      expect(harness.store.value.launchAtStartup, isFalse);
      expect(harness.store.saved, isEmpty);
      expect(find.text('无法更新开机自启设置，请检查系统权限后重试。'), findsOneWidget);
      // Busy state is cleared after the failure and the switch stays interactive.
      expect(tester.widget<Switch>(startupSwitch).onChanged, isNotNull);

      // Let the SnackBar time out, then retry once the platform accepts again.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('无法更新开机自启设置，请检查系统权限后重试。'), findsNothing);
      desktop.platform.autoStartResult = true;
      await _tapVisible(tester, startupSwitch);
      await tester.pumpAndSettle();

      expect(_switchValue(tester, 'settings-launch-at-startup'), isTrue);
      expect(harness.store.value.launchAtStartup, isTrue);
      expect(harness.store.saved.last.launchAtStartup, isTrue);
    },
  );

  testWidgets(
    'desktop section and tray-facing strings are localized in English',
    (tester) async {
      final _DesktopHarness desktop = await _buildDesktop();
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        preferences: const AppPreferences(locale: AppLocalePreference.en),
        overrides: [
          desktopShellControllerProvider.overrideWithValue(desktop.controller),
        ],
      );
      await goTo(tester, harness, '/settings');

      expect(find.text('Desktop'), findsOneWidget);
      expect(find.text('Minimize to tray on close'), findsOneWidget);
      expect(find.text('Launch at startup'), findsOneWidget);
      expect(
        find.textContaining('hides the window to the system tray'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Start BaiduPCS automatically when you sign in'),
        findsOneWidget,
      );
      expect(find.text('关闭窗口时最小化到托盘'), findsNothing);
      expect(find.text('开机自启'), findsNothing);
      expect(_switchValue(tester, 'settings-close-to-tray'), isTrue);
      expect(_switchValue(tester, 'settings-launch-at-startup'), isFalse);

      // Switching the interface language updates the tray menu labels through
      // the app-level listener (fake platform records the call).
      desktop.platform.calls.clear();
      await harness.container
          .read(preferencesControllerProvider.notifier)
          .setLocale(AppLocalePreference.zh);
      await tester.pumpAndSettle();

      expect(desktop.platform.updatedTrayLabels, isNotEmpty);
      final DesktopTrayLabels labels = desktop.platform.updatedTrayLabels.last;
      expect(labels.showWindow, '显示主窗口');
      expect(labels.quit, '退出应用');
      expect(find.text('桌面'), findsOneWidget);
    },
  );

  testWidgets(
    'settings page still scrolls on a narrow window with the desktop card',
    (tester) async {
      final _DesktopHarness desktop = await _buildDesktop();
      // Chinese (the default locale here) keeps the pre-existing status banner
      // within the narrow viewport; the desktop card itself is language-neutral.
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(420, 820),
        overrides: [
          desktopShellControllerProvider.overrideWithValue(desktop.controller),
        ],
      );
      await goTo(tester, harness, '/settings');

      final Finder startupSwitch = find.byKey(
        const ValueKey('settings-launch-at-startup'),
      );
      await _tapVisible(tester, startupSwitch);
      await tester.pumpAndSettle();

      expect(harness.store.value.launchAtStartup, isTrue);
      expect(desktop.platform.calls, contains('setAutoStart:true'));
    },
  );
}
