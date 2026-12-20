import 'dart:ui' show PointerDeviceKind;

import 'package:baidupcs_app/features/files/widgets/file_row.dart';
import 'package:baidupcs_app/shared/widgets/state_views.dart';
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

void main() {
  group('files · desktop', () {
    testWidgets(
      'shows sample entries, opens folders and returns via breadcrumbs',
      (tester) async {
        await pumpTestApp(tester, size: const Size(1440, 900));

        expect(
          find.byKey(const ValueKey('file-row-folder-resources')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('file-row-file-plan')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('file-row-file-annual')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('breadcrumb-root')), findsOneWidget);
        // Wide windows show the secondary overview pane.
        expect(find.text('目录概览'), findsOneWidget);

        // Single click selects immediately; a second click opens the folder.
        final Finder workFolder = find.byKey(
          const ValueKey('file-row-folder-work'),
        );
        await tester.tap(workFolder);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(workFolder);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('breadcrumb-folder-work')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('breadcrumb-root')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('file-row-file-weekly')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('file-row-file-roadmap')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('file-row-file-budget')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('file-row-folder-work')),
          findsNothing,
        );

        // Breadcrumb back to the root.
        await tester.tap(find.byKey(const ValueKey('breadcrumb-root')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('file-row-folder-work')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('file-row-file-weekly')),
          findsNothing,
        );
      },
    );

    testWidgets('search runs across folders after a debounce and clears back', (
      tester,
    ) async {
      await pumpTestApp(tester, size: const Size(1440, 900));
      final Finder search = find.byKey(const ValueKey('files-search-field'));

      await tester.enterText(search, '路线图');
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('file-row-file-roadmap')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('file-row-file-plan')), findsNothing);
      expect(find.textContaining('搜索 “路线图”'), findsOneWidget);
      expect(find.text('1 个结果'), findsWidgets);

      // Clearing through the search field's suffix icon restores the folder.
      await tester.tap(find.byKey(const ValueKey('files-search-clear-icon')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('file-row-file-plan')), findsOneWidget);
      expect(find.text('全部文件'), findsOneWidget);

      // A query without matches shows the dedicated search empty state.
      await tester.enterText(search, '不存在的文件');
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();
      expect(find.text('没有找到匹配项'), findsOneWidget);
      expect(find.byKey(const ValueKey('files-clear-search')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('files-clear-search')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('file-row-folder-resources')),
        findsOneWidget,
      );
    });

    testWidgets(
      'hover checkbox multi-select and toolbar download feed the transfers list',
      (tester) async {
        await pumpTestApp(tester, size: const Size(1440, 900));

        final Finder firstRow = find.byKey(
          const ValueKey('file-row-file-plan'),
        );
        final Finder secondRow = find.byKey(
          const ValueKey('file-row-file-annual'),
        );

        // Hover reveals the row checkbox (and quick actions).
        final TestGesture mouse = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        addTearDown(mouse.removePointer);
        await mouse.addPointer(location: Offset.zero);
        await mouse.moveTo(tester.getCenter(firstRow));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('file-quick-download-file-plan')),
          findsOneWidget,
        );
        final Finder firstCheckbox = find.descendant(
          of: firstRow,
          matching: find.byType(Checkbox),
        );
        expect(firstCheckbox, findsOneWidget);
        await tester.tap(firstCheckbox);
        await tester.pumpAndSettle();

        expect(find.text('已选择 1 项'), findsOneWidget);
        // Once a selection exists, every row exposes its checkbox for multi-select.
        final Finder secondCheckbox = find.descendant(
          of: secondRow,
          matching: find.byType(Checkbox),
        );
        expect(secondCheckbox, findsOneWidget);
        await tester.tap(secondCheckbox);
        await tester.pumpAndSettle();
        expect(find.text('已选择 2 项'), findsOneWidget);
        expect(find.text('项目计划书.pdf'), findsWidgets); // row + details pane

        // Toolbar download creates two queued tasks in the fake Core.
        await tester.tap(find.byKey(const ValueKey('files-toolbar-download')));
        await tester.pumpAndSettle();
        expect(find.textContaining('已添加 2 个下载任务'), findsOneWidget);

        // The new tasks appear at the top of the Transfers → Downloads list.
        await tester.tap(find.byKey(const ValueKey('nav-sidebar-transfers')));
        await tester.pumpAndSettle();
        final Finder newTask = find.byKey(
          const ValueKey('transfer-task-dl-local-100'),
        );
        expect(newTask, findsOneWidget);
        expect(
          find.descendant(of: newTask, matching: find.text('项目计划书.pdf')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: newTask, matching: find.text('排队中')),
          findsOneWidget,
        );
        final Finder secondTask = find.byKey(
          const ValueKey('transfer-task-dl-local-101'),
        );
        expect(secondTask, findsOneWidget);
        expect(
          find.descendant(of: secondTask, matching: find.text('年度总结与规划.pptx')),
          findsOneWidget,
        );
      },
    );

    testWidgets('right-click menu renames an item through the dialog', (
      tester,
    ) async {
      await pumpTestApp(tester, size: const Size(1440, 900));
      final Finder row = find.byKey(const ValueKey('file-row-file-plan'));

      await tester.tapAt(tester.getCenter(row), buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();

      // Context menu is open: its items are rendered above the page.
      expect(find.text('打开'), findsNothing);
      expect(find.text('下载'), findsWidgets);
      expect(find.text('重命名'), findsWidgets);
      await tester.tap(find.text('重命名').last);
      await tester.pumpAndSettle();

      final Finder field = find.byKey(const ValueKey('name-dialog-field'));
      expect(field, findsOneWidget);
      await tester.enterText(field, '2027 项目计划书.pdf');
      await tester.tap(find.byKey(const ValueKey('name-dialog-confirm')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('file-row-file-plan')), findsOneWidget);
      expect(find.text('2027 项目计划书.pdf'), findsOneWidget);
      expect(find.text('项目计划书.pdf'), findsNothing);
      expect(find.textContaining('已重命名'), findsOneWidget);
      // Selection is cleared after the reload, so the overview pane returns.
      expect(find.text('目录概览'), findsOneWidget);
    });

    testWidgets('delete asks for confirmation and removes the entry', (
      tester,
    ) async {
      await pumpTestApp(tester, size: const Size(1440, 900));
      final Finder row = find.byKey(const ValueKey('file-row-file-expense'));

      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.text('已选择 1 项'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('files-toolbar-delete')));
      await tester.pumpAndSettle();
      expect(find.text('删除 1 个项目？'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, '删除'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('file-row-file-expense')), findsNothing);
      expect(find.text('已删除 1 个项目'), findsOneWidget);
      expect(find.text('目录概览'), findsOneWidget);
    });

    testWidgets('new folder creates a visible entry in the current folder', (
      tester,
    ) async {
      await pumpTestApp(tester, size: const Size(1440, 900));

      await tester.tap(find.byKey(const ValueKey('files-new-folder-button')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('name-dialog-field')),
        '验收资料',
      );
      await tester.tap(find.byKey(const ValueKey('name-dialog-confirm')));
      await tester.pumpAndSettle();

      expect(find.text('验收资料'), findsOneWidget);
      expect(find.textContaining('已创建文件夹'), findsOneWidget);
      expect(find.byType(FileRow), findsNWidgets(8));
    });

    testWidgets(
      'latency shows skeletons; demo menu switches empty, error and normal states',
      (tester) async {
        await pumpTestApp(
          tester,
          size: const Size(1440, 900),
          latency: const Duration(milliseconds: 250),
          settle: false,
        );
        await tester.pump();
        expect(find.byType(SkeletonBox), findsWidgets);
        expect(find.byType(FileRow), findsNothing);

        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('file-row-folder-resources')),
          findsOneWidget,
        );

        // Normal → empty.
        await pickDemoScenario(tester, '空数据');
        expect(find.text('这里还没有文件'), findsOneWidget);
        expect(find.byType(FileRow), findsNothing);

        // Empty → error.
        await pickDemoScenario(tester, '加载失败');
        expect(find.text('文件列表加载失败'), findsOneWidget);
        expect(find.text('重试'), findsOneWidget);
        // The error state and the secondary pane both explain the demo failure.
        expect(find.textContaining('示例 Core 暂时不可用'), findsWidgets);

        // Error → normal: data comes back.
        await pickDemoScenario(tester, '正常示例');
        expect(
          find.byKey(const ValueKey('file-row-folder-resources')),
          findsOneWidget,
        );
        expect(find.text('文件列表加载失败'), findsNothing);
      },
    );
  });

  group('files · mobile', () {
    testWidgets(
      'tap opens folders; long-press selects with a bottom action bar',
      (tester) async {
        await pumpTestApp(tester, size: const Size(400, 860));

        final Finder annualRow = find.byKey(
          const ValueKey('file-row-file-annual'),
        );
        expect(annualRow, findsOneWidget);

        // Long-press enters selection mode and reveals the sticky bottom bar.
        await tester.longPress(annualRow);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('files-mobile-action-bar')),
          findsOneWidget,
        );
        expect(find.text('已选择 1 项'), findsOneWidget);

        // In selection mode a tap toggles instead of opening.
        await tester.tap(find.byKey(const ValueKey('file-row-file-expense')));
        await tester.pumpAndSettle();
        expect(find.text('已选择 2 项'), findsOneWidget);

        // Bottom bar download adds the two selected files.
        await tester.tap(find.byKey(const ValueKey('files-mobile-download')));
        await tester.pumpAndSettle();
        expect(find.textContaining('已添加 2 个下载任务'), findsOneWidget);

        // Let the snack bar dismiss so it no longer overlaps the bottom bar.
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('files-mobile-clear')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('files-mobile-action-bar')),
          findsNothing,
        );

        // With no selection, tapping a folder opens it.
        await tester.tap(find.byKey(const ValueKey('file-row-folder-ingest')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('breadcrumb-folder-ingest')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('file-row-file-voice')),
          findsOneWidget,
        );
        // The desktop toolbar and secondary pane are not shown on phones.
        expect(
          find.byKey(const ValueKey('files-toolbar-download')),
          findsNothing,
        );
        expect(find.text('目录概览'), findsNothing);
      },
    );

    testWidgets('search and empty state render on a phone width', (
      tester,
    ) async {
      await pumpTestApp(tester, size: const Size(400, 860));

      final Finder search = find.byKey(const ValueKey('files-search-field'));
      await tester.enterText(search, '不存在的文件');
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();
      expect(find.text('没有找到匹配项'), findsOneWidget);
      expect(find.text('清除搜索'), findsWidgets);

      await tester.tap(find.byKey(const ValueKey('files-clear-search')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('file-row-folder-resources')),
        findsOneWidget,
      );
    });
  });
}
