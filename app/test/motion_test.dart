import 'package:baidupcs_app/core/theme/app_theme.dart';
import 'package:baidupcs_app/core/theme/app_tokens.dart';
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

void main() {
  group('AppMotion', () {
    test('overlay motion is short and menu dismissal is faster than entrance', () {
      expect(AppMotion.menu, const Duration(milliseconds: 110));
      expect(AppMotion.menuOut, const Duration(milliseconds: 70));
      expect(AppMotion.menuOut, lessThan(AppMotion.menu));
      expect(AppMotion.menu, lessThan(const Duration(milliseconds: 300)));
      expect(AppMotion.sheet, const Duration(milliseconds: 160));
      expect(AppMotion.sheetOut, lessThan(AppMotion.sheet));
      expect(AppMotion.popupMenu.duration, AppMotion.menu);
      expect(AppMotion.popupMenu.reverseDuration, AppMotion.menuOut);
      expect(AppMotion.popupMenu.curve, AppMotion.standard);
      expect(AppMotion.bottomSheet.duration, AppMotion.sheet);
      expect(AppMotion.bottomSheet.reverseDuration, AppMotion.sheetOut);
    });

    test('desktop page transitions use a short fade; mobile keeps defaults', () {
      final PageTransitionsTheme pageTransitions = AppTheme.light.pageTransitionsTheme;
      for (final TargetPlatform platform in <TargetPlatform>[
        TargetPlatform.windows,
        TargetPlatform.linux,
        TargetPlatform.macOS,
      ]) {
        final PageTransitionsBuilder builder =
            pageTransitions.builders[platform]!;
        expect(builder.transitionDuration, AppMotion.page);
        expect(builder.reverseTransitionDuration, AppMotion.sheetOut);
      }
      // Android and iOS are intentionally absent from the desktop-only map.
      expect(pageTransitions.builders.containsKey(TargetPlatform.android), isFalse);
      expect(pageTransitions.builders.containsKey(TargetPlatform.iOS), isFalse);
      final ThemeData dark = AppTheme.dark;
      expect(
        dark.pageTransitionsTheme.builders[TargetPlatform.windows]!.transitionDuration,
        AppMotion.page,
      );
    });
  });

  testWidgets('desktop context menu is ready to click after AppMotion.menu', (
    tester,
  ) async {
    await pumpTestApp(tester, size: const Size(1440, 900));
    final Finder row = find.byKey(const ValueKey('file-row-file-plan'));

    await tester.tapAt(tester.getCenter(row), buttons: kSecondaryMouseButton);
    await tester.pump();
    await tester.pump(AppMotion.menu);
    await tester.pump(const Duration(milliseconds: 1));

    // No pumpAndSettle: the menu must already be usable within ~110ms rather
    // than waiting for the framework's 300ms default popup animation.
    final Finder rename = find.text('重命名').last;
    expect(rename, findsOneWidget);
    await tester.tap(rename);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('name-dialog-field')), findsOneWidget);
  });

  testWidgets('mobile bottom navigation uses the shorter 220ms indicator sweep', (
    tester,
  ) async {
    await pumpTestApp(tester, size: const Size(400, 860));
    final NavigationBar bar = tester.widget<NavigationBar>(
      find.byType(NavigationBar),
    );
    expect(bar.animationDuration, AppMotion.normal);
    expect(bar.animationDuration, isNot(const Duration(milliseconds: 500)));
  });
}
