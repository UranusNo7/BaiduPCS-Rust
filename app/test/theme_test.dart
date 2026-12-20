import 'package:baidupcs_app/core/settings/app_preferences.dart';
import 'package:baidupcs_app/core/theme/app_palette.dart';
import 'package:baidupcs_app/features/files/files_page.dart';
import 'package:baidupcs_app/features/settings/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

void main() {
  testWidgets('settings switches light/dark/system and persists each change', (
    tester,
  ) async {
    final AppHarness harness = await pumpTestApp(
      tester,
      size: const Size(1440, 900),
    );
    expect(
      Theme.of(tester.element(find.byType(FilesPage))).brightness,
      Brightness.light,
    );
    expect(harness.store.value.themeMode, ThemeMode.system);

    await tester.tap(find.byKey(const ValueKey('nav-sidebar-settings')));
    await tester.pumpAndSettle();
    final Finder selector = find.byKey(const ValueKey('settings-theme-mode'));
    expect(selector, findsOneWidget);

    await tester.tap(find.descendant(of: selector, matching: find.text('深色')));
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.byType(SettingsPage))).brightness,
      Brightness.dark,
    );
    expect(harness.store.value.themeMode, ThemeMode.dark);
    expect(harness.store.saved.last.themeMode, ThemeMode.dark);

    await tester.tap(find.descendant(of: selector, matching: find.text('浅色')));
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.byType(SettingsPage))).brightness,
      Brightness.light,
    );
    expect(harness.store.value.themeMode, ThemeMode.light);

    await tester.tap(
      find.descendant(of: selector, matching: find.text('跟随系统')),
    );
    await tester.pumpAndSettle();
    expect(harness.store.value.themeMode, ThemeMode.system);
  });

  testWidgets(
    'persisted dark theme + English locale are applied on first frame',
    (tester) async {
      await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        preferences: const AppPreferences(
          themeMode: ThemeMode.dark,
          locale: AppLocalePreference.en,
        ),
      );

      final BuildContext context = tester.element(find.byType(FilesPage));
      expect(Theme.of(context).brightness, Brightness.dark);
      expect(find.text('Core connected'), findsOneWidget);
      expect(find.text('Files'), findsWidgets);
      expect(find.text('All files'), findsOneWidget);
      expect(find.text('Search files and folders'), findsOneWidget);
      expect(find.text('Transfers'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);
      // Dark palette extension is wired up as well.
      final AppPalette? palette = Theme.of(context).extension<AppPalette>();
      expect(palette, isNotNull);
      expect(palette!.canvas, AppPalette.dark.canvas);
      expect(palette.textPrimary, AppPalette.dark.textPrimary);
    },
  );

  testWidgets('language switch applies immediately and persists', (
    tester,
  ) async {
    final AppHarness harness = await pumpTestApp(
      tester,
      size: const Size(1440, 900),
    );

    await tester.tap(find.byKey(const ValueKey('nav-sidebar-settings')));
    await tester.pumpAndSettle();
    final Finder selector = find.byKey(const ValueKey('settings-locale-mode'));
    expect(selector, findsOneWidget);

    await tester.tap(
      find.descendant(of: selector, matching: find.text('English')),
    );
    await tester.pumpAndSettle();
    expect(harness.store.value.locale, AppLocalePreference.en);
    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('Core connected'), findsOneWidget);
    expect(find.text('Transfers'), findsOneWidget);
    expect(find.text('Files'), findsWidgets);

    await tester.tap(
      find.descendant(of: selector, matching: find.text('简体中文')),
    );
    await tester.pumpAndSettle();
    expect(harness.store.value.locale, AppLocalePreference.zh);
    expect(find.text('外观'), findsOneWidget);
    expect(find.text('Core 已连接'), findsOneWidget);
  });
}
