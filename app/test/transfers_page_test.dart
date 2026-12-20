import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/features/transfers/transfers_controller.dart';
import 'package:baidupcs_app/features/transfers/transfers_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'helpers/test_app.dart';

void main() {
  testWidgets(
    'downloads tab: pause, resume, retry and remove update tasks and badge',
    (tester) async {
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 1100),
      );
      expect(harness.container.read(runningTransferCountProvider), 4);

      await tester.tap(find.byKey(const ValueKey('nav-sidebar-transfers')));
      await tester.pumpAndSettle();
      expect(
        GoRouterState.of(tester.element(find.byType(TransfersPage))).uri.path,
        '/transfers/downloads',
      );

      Finder card(String id) => find.byKey(ValueKey('transfer-task-$id'));
      expect(card('dl-1'), findsOneWidget);
      expect(card('dl-2'), findsOneWidget);
      expect(card('dl-3'), findsOneWidget);
      expect(card('dl-4'), findsOneWidget);
      expect(card('dl-5'), findsOneWidget);
      expect(card('dl-6'), findsOneWidget);
      expect(card('up-1'), findsNothing);

      double progressOf(String id) {
        final Finder bar = find.descendant(
          of: card(id),
          matching: find.byType(LinearProgressIndicator),
        );
        return tester.widget<LinearProgressIndicator>(bar).value ?? 0;
      }

      // Running task shows its progress, volume, speed and status pill.
      expect(progressOf('dl-1'), closeTo(29.9 / 48.2, 0.01));
      expect(
        find.descendant(of: card('dl-1'), matching: find.text('进行中')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card('dl-1'),
          matching: find.textContaining('MB/s'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card('dl-1'),
          matching: find.textContaining('/ 48.2 MB'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card('dl-1'), matching: find.text('62%')),
        findsOneWidget,
      );

      // Pause dl-1: status becomes paused, speed disappears, progress is kept.
      await tester.tap(find.byKey(const ValueKey('task-action-dl-1')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: card('dl-1'), matching: find.text('已暂停')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card('dl-1'),
          matching: find.textContaining('MB/s'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: card('dl-1'),
          matching: find.byIcon(Icons.play_arrow_rounded),
        ),
        findsOneWidget,
      );
      expect(progressOf('dl-1'), closeTo(29.9 / 48.2, 0.01));
      expect(harness.container.read(runningTransferCountProvider), 3);
      // Sidebar badge follows the running count.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('nav-sidebar-transfers')),
          matching: find.text('3'),
        ),
        findsOneWidget,
      );

      // Resume dl-1: back to running with a restored speed.
      await tester.tap(find.byKey(const ValueKey('task-action-dl-1')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: card('dl-1'), matching: find.text('进行中')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card('dl-1'),
          matching: find.textContaining('MB/s'),
        ),
        findsOneWidget,
      );
      expect(harness.container.read(runningTransferCountProvider), 4);

      // Failed dl-5 shows its error; retry resets it to a running task at 0%.
      expect(
        find.descendant(of: card('dl-5'), matching: find.text('失败')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card('dl-5'),
          matching: find.textContaining('下载链接已过期'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('task-action-dl-5')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: card('dl-5'), matching: find.text('进行中')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card('dl-5'),
          matching: find.textContaining('下载链接已过期'),
        ),
        findsNothing,
      );
      expect(progressOf('dl-5'), 0);
      expect(harness.container.read(runningTransferCountProvider), 5);

      // A paused task resumes when tapped.
      await tester.tap(find.byKey(const ValueKey('task-action-dl-3')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: card('dl-3'), matching: find.text('进行中')),
        findsOneWidget,
      );
      expect(harness.container.read(runningTransferCountProvider), 6);

      // Removing a completed task takes it out of the list and confirms via snack bar.
      await tester.tap(find.byKey(const ValueKey('task-remove-dl-4')));
      await tester.pumpAndSettle();
      expect(card('dl-4'), findsNothing);
      expect(find.textContaining('已移除'), findsOneWidget);

      // Overview pane totals stay in sync.
      expect(find.text('队列概览'), findsOneWidget);
      expect(find.text('当前速度'), findsOneWidget);
    },
  );

  testWidgets(
    'switching tabs navigates to /transfers/uploads and upload controls work',
    (tester) async {
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 1100),
      );
      await tester.tap(find.byKey(const ValueKey('nav-sidebar-transfers')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('transfer-tab-downloads')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('transfer-tab-uploads')));
      await tester.pumpAndSettle();

      expect(
        tester.widget<TransfersPage>(find.byType(TransfersPage)).kind,
        TransferKind.upload,
      );
      expect(
        GoRouterState.of(tester.element(find.byType(TransfersPage))).uri.path,
        '/transfers/uploads',
      );
      expect(find.byKey(const ValueKey('transfer-task-up-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('transfer-task-dl-1')), findsNothing);
      expect(find.text('上传至 · /我的资源/发布会'), findsOneWidget);
      expect(find.text('队列概览'), findsOneWidget);
      expect(find.text('正在传输'), findsOneWidget);

      // Tab counts reflect both providers.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('transfer-tab-downloads')),
          matching: find.text('6'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('transfer-tab-uploads')),
          matching: find.text('5'),
        ),
        findsOneWidget,
      );

      // Pause and resume an upload.
      final Finder upOne = find.byKey(const ValueKey('transfer-task-up-1'));
      await tester.tap(find.byKey(const ValueKey('task-action-up-1')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: upOne, matching: find.text('已暂停')),
        findsOneWidget,
      );
      expect(harness.container.read(runningTransferCountProvider), 3);
      await tester.tap(find.byKey(const ValueKey('task-action-up-1')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: upOne, matching: find.text('进行中')),
        findsOneWidget,
      );
      expect(harness.container.read(runningTransferCountProvider), 4);

      // Switching back to downloads restores the downloads tab.
      await tester.tap(find.byKey(const ValueKey('transfer-tab-downloads')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TransfersPage>(find.byType(TransfersPage)).kind,
        TransferKind.download,
      );
      expect(find.byKey(const ValueKey('transfer-task-dl-1')), findsOneWidget);
    },
  );

  testWidgets(
    'empty and error states are reachable through the demo scenario menu',
    (tester) async {
      await pumpTestApp(tester, size: const Size(1440, 1100));
      await tester.tap(find.byKey(const ValueKey('nav-sidebar-transfers')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('transfer-task-dl-1')), findsOneWidget);

      // Normal → empty.
      await pickDemoScenario(tester, '空数据');
      expect(find.text('暂无下载任务'), findsOneWidget);
      expect(find.textContaining('在文件页勾选文件并点击下载'), findsOneWidget);
      expect(find.byKey(const ValueKey('transfer-task-dl-1')), findsNothing);

      // The empty-state CTA routes to the files domain (also empty in this scenario).
      await tester.tap(find.text('浏览文件'));
      await tester.pumpAndSettle();
      expect(find.text('这里还没有文件'), findsOneWidget);

      // Back to transfers; the uploads tab has its own empty copy.
      await tester.tap(find.byKey(const ValueKey('nav-sidebar-transfers')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('transfer-tab-uploads')));
      await tester.pumpAndSettle();
      expect(find.text('暂无上传任务'), findsOneWidget);
      expect(find.text('从文件页点击「上传」，选择本地文件或文件夹，任务会出现在这里。'), findsOneWidget);

      // Empty → error: retryable error state with the demo Core message.
      await pickDemoScenario(tester, '加载失败');
      expect(find.text('任务列表加载失败'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      expect(find.textContaining('示例 Core 暂时不可用'), findsOneWidget);

      // Error → normal: still on uploads, real sample cards return.
      await pickDemoScenario(tester, '正常示例');
      expect(find.byKey(const ValueKey('transfer-task-up-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('transfer-task-dl-1')), findsNothing);
    },
  );

  testWidgets(
    'mobile transfers keep task controls usable with bottom navigation',
    (tester) async {
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(400, 860),
      );
      await tester.tap(
        find.byKey(const ValueKey('nav-mobile-transfers-unselected')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('transfer-task-dl-1')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('transfer-tab-uploads')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('transfer-tab-uploads')));
      await tester.pumpAndSettle();
      final Finder upTwo = find.byKey(const ValueKey('transfer-task-up-2'));
      expect(upTwo, findsOneWidget);
      // The queue overview is a desktop secondary pane; hidden on phones.
      expect(find.text('队列概览'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('task-action-up-2')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: upTwo, matching: find.text('已暂停')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('task-action-up-2')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: upTwo, matching: find.text('进行中')),
        findsOneWidget,
      );
      expect(harness.container.read(runningTransferCountProvider), 4);
      expect(find.byType(NavigationBar), findsOneWidget);
    },
  );
}
