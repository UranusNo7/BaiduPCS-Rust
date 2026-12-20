import 'package:baidupcs_app/app/app.dart';
import 'package:baidupcs_app/app/router.dart';
import 'package:baidupcs_app/core/settings/app_preferences.dart';
import 'package:baidupcs_app/core/settings/preferences_controller.dart';
import 'package:baidupcs_app/core/settings/settings_store.dart';
import 'package:baidupcs_app/data/demo_scenario.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

typedef AppHarness = ({
  ProviderContainer container,
  InMemorySettingsStore store,
});

/// Pumps the real application with deterministic fakes:
/// * repositories respond immediately ([latency] defaults to zero),
/// * the Core status connects immediately ([statusDelay] defaults to zero),
/// * preferences live in an [InMemorySettingsStore] exposed to the test.
Future<AppHarness> pumpTestApp(
  WidgetTester tester, {
  Size size = const Size(1440, 900),
  AppPreferences preferences = const AppPreferences(),
  Duration latency = Duration.zero,
  Duration statusDelay = Duration.zero,
  bool settle = true,
  InMemorySettingsStore? store,
  List<Override> overrides = const <Override>[],
}) async {
  // Drive the test view directly so both the layout constraints and the
  // MediaQuery seen by the app reflect the requested logical window size.
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  // Simulate a Chinese-first device so the default "system" locale resolves
  // to Simplified Chinese. English is exercised through explicit preferences.
  tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
  tester.platformDispatcher.localesTestValue = const <Locale>[
    Locale('zh', 'CN'),
  ];
  addTearDown(tester.platformDispatcher.clearLocaleTestValue);
  addTearDown(tester.platformDispatcher.clearLocalesTestValue);

  final InMemorySettingsStore settingsStore =
      store ?? InMemorySettingsStore(preferences);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsStoreProvider.overrideWithValue(settingsStore),
        initialPreferencesProvider.overrideWithValue(preferences),
        fakeLatencyProvider.overrideWithValue(latency),
        fakeStatusDelayProvider.overrideWithValue(statusDelay),
        ...overrides,
      ],
      child: const BaiduPcsApp(),
    ),
  );

  final ProviderContainer container = ProviderScope.containerOf(
    tester.element(find.byType(BaiduPcsApp)),
    listen: false,
  );
  if (settle) await tester.pumpAndSettle();
  return (container: container, store: settingsStore);
}

/// Navigates through the real GoRouter (useful for deep links and tabs).
Future<void> goTo(
  WidgetTester tester,
  AppHarness harness,
  String location,
) async {
  harness.container.read(routerProvider).go(location);
  await tester.pumpAndSettle();
}

/// Opens the demo-scenario menu in the Core status banner and selects the
/// scenario whose localized [label] is given (e.g. `空数据`).
Future<void> pickDemoScenario(WidgetTester tester, String label) async {
  await tester.tap(find.byKey(const ValueKey<String>('demo-scenario-menu')));
  await tester.pumpAndSettle();
  final Finder item = find.ancestor(
    of: find.text(label),
    matching: find.byWidgetPredicate(
      (Widget widget) => widget is CheckedPopupMenuItem<DemoScenario>,
    ),
  );
  expect(item, findsOneWidget);
  await tester.tapAt(tester.getCenter(item));
  await tester.pumpAndSettle();
}
