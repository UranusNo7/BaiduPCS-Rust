import 'package:baidupcs_app/app/shell/app_sidebar.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/features/transfers/transfers_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

void main() {
  group('desktop shell', () {
    testWidgets('sidebar reaches every functional domain', (tester) async {
      await pumpTestApp(tester, size: const Size(1440, 900));

      // Brand, status banner and sidebar are present; no mobile nav bar.
      expect(find.text('BaiduPCS'), findsOneWidget);
      expect(find.text('Core 已连接'), findsOneWidget);
      expect(find.byType(AppSidebar), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(
        find.byKey(const ValueKey('file-row-folder-resources')),
        findsOneWidget,
      );

      // Transfers
      await tester.tap(find.byKey(const ValueKey('nav-sidebar-transfers')));
      await tester.pumpAndSettle();
      expect(find.text('下载与上传任务，实时掌握进度'), findsOneWidget);
      expect(find.byKey(const ValueKey('transfer-task-dl-1')), findsOneWidget);

      // Shares is now a real issued-shares page.
      await tester.tap(find.byKey(const ValueKey('nav-sidebar-shares')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('shares-page')), findsOneWidget);
      expect(find.text('我的分享'), findsOneWidget);
      expect(find.byKey(const ValueKey('share-card-10001')), findsOneWidget);

      // Auto backup is now a real page (demo data).
      await tester.tap(find.byKey(const ValueKey('nav-sidebar-backup')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('backup-page')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('backup-config-card-backup-upload')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('backup-new-button')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('backup-refresh-button')),
        findsOneWidget,
      );

      // Share sync is now a real page backed by demo subscriptions.
      await tester.tap(find.byKey(const ValueKey('nav-sidebar-shareSync')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('share-sync-page')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('share-sync-subscription-card-ss-anime')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('share-sync-new-button')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('share-sync-refresh-button')),
        findsOneWidget,
      );

      // Offline download is now a real CloudDl page (no longer a placeholder).
      await tester.tap(find.byKey(const ValueKey('nav-sidebar-offline')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('offline-page')), findsOneWidget);
      expect(find.text('离线下载'), findsWidgets);
      expect(find.byKey(const ValueKey('offline-task-90001')), findsOneWidget);
      expect(find.byKey(const ValueKey('offline-add-button')), findsOneWidget);

      // Settings
      await tester.tap(find.byKey(const ValueKey('nav-sidebar-settings')));
      await tester.pumpAndSettle();
      expect(find.text('按你的习惯定制客户端'), findsOneWidget);
      expect(find.byKey(const ValueKey('settings-theme-mode')), findsOneWidget);
    });

    testWidgets('medium width collapses the sidebar to an icon rail', (
      tester,
    ) async {
      await pumpTestApp(tester, size: const Size(960, 800));

      expect(find.byType(AppSidebar), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(
        find.byKey(const ValueKey('nav-sidebar-transfers')),
        findsOneWidget,
      );
      // Sidebar labels are hidden in rail mode, so "文件" only comes from the page.
      expect(find.text('文件'), findsOneWidget);
      expect(find.text('转存与分享'), findsNothing);

      final double railWidth = tester.getSize(find.byType(AppSidebar)).width;
      expect(railWidth, 76);

      await tester.tap(find.byKey(const ValueKey('nav-sidebar-transfers')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('transfer-task-dl-1')), findsOneWidget);
    });

    testWidgets('every route is addressable, including tabs and redirects', (
      tester,
    ) async {
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
      );

      await goTo(tester, harness, '/transfers');
      expect(
        tester.widget<TransfersPage>(find.byType(TransfersPage)).kind,
        TransferKind.download,
      );

      await goTo(tester, harness, '/transfers/uploads');
      expect(
        tester.widget<TransfersPage>(find.byType(TransfersPage)).kind,
        TransferKind.upload,
      );
      expect(find.byKey(const ValueKey('transfer-task-up-1')), findsOneWidget);

      // Unknown transfer tab redirects to downloads.
      await goTo(tester, harness, '/transfers/unknown-tab');
      expect(
        tester.widget<TransfersPage>(find.byType(TransfersPage)).kind,
        TransferKind.download,
      );
      expect(find.byKey(const ValueKey('transfer-task-dl-1')), findsOneWidget);

      // Other automation routes.
      await goTo(tester, harness, '/shares');
      expect(find.byKey(const ValueKey('shares-page')), findsOneWidget);
      expect(find.byKey(const ValueKey('share-card-10001')), findsOneWidget);
      await goTo(tester, harness, '/share-sync');
      expect(find.byKey(const ValueKey('share-sync-page')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('share-sync-subscription-card-ss-anime')),
        findsOneWidget,
      );
      await goTo(tester, harness, '/offline');
      expect(find.byKey(const ValueKey('offline-page')), findsOneWidget);
      expect(find.byKey(const ValueKey('offline-task-90001')), findsOneWidget);
      await goTo(tester, harness, '/more');
      expect(find.byKey(const ValueKey('hub-backup')), findsOneWidget);

      // Unknown routes show the friendly not-found page.
      await goTo(tester, harness, '/definitely-not-a-route');
      expect(find.text('页面不存在'), findsOneWidget);
      await tester.tap(find.text('浏览文件'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('file-row-folder-resources')),
        findsOneWidget,
      );
    });
  });

  group('compact shell', () {
    testWidgets('bottom NavigationBar + More hub expose automation domains', (
      tester,
    ) async {
      await pumpTestApp(tester, size: const Size(400, 860));

      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(AppSidebar), findsNothing);
      expect(
        find.byKey(const ValueKey('file-row-folder-resources')),
        findsOneWidget,
      );
      expect(find.text('更多'), findsOneWidget);

      // Bottom nav → Transfers
      await tester.tap(
        find.byKey(const ValueKey('nav-mobile-transfers-unselected')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('transfer-task-dl-1')), findsOneWidget);

      // Bottom nav → More hub
      await tester.tap(
        find.byKey(const ValueKey('nav-mobile-more-unselected')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('hub-shares')), findsOneWidget);
      expect(find.byKey(const ValueKey('hub-backup')), findsOneWidget);
      expect(find.byKey(const ValueKey('hub-shareSync')), findsOneWidget);
      expect(find.byKey(const ValueKey('hub-offline')), findsOneWidget);

      // Hub → real backup page, shell and bottom bar remain visible.
      await tester.tap(find.byKey(const ValueKey('hub-backup')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('backup-page')), findsOneWidget);
      // The compact backup page now places the records card above configs;
      // scroll the backup list lazily to the first config card.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('backup-config-card-backup-upload')),
        220,
        scrollable: find.descendant(
          of: find.byKey(const ValueKey('backup-list')),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('backup-config-card-backup-upload')),
        findsOneWidget,
      );
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        2,
      );

      // Hub → real share sync page; shell and bottom bar remain visible.
      await tester.tap(find.byKey(const ValueKey('nav-mobile-more-selected')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('hub-shareSync')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('share-sync-page')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('share-sync-subscription-card-ss-anime')),
        findsOneWidget,
      );
      expect(find.byType(NavigationBar), findsOneWidget);

      // Back to files via the bottom bar.
      await tester.tap(
        find.byKey(const ValueKey('nav-mobile-files-unselected')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('file-row-folder-resources')),
        findsOneWidget,
      );

      // Settings tab.
      await tester.tap(
        find.byKey(const ValueKey('nav-mobile-settings-unselected')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('settings-theme-mode')), findsOneWidget);
      expect(find.text('按你的习惯定制客户端'), findsNothing);
    });
  });

  group('core status banner', () {
    testWidgets('initializing → connected → reconnect shows the lifecycle', (
      tester,
    ) async {
      await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        statusDelay: const Duration(milliseconds: 600),
        settle: false,
      );

      await tester.pump();
      expect(find.text('Core 初始化中'), findsOneWidget);
      expect(find.text('Core 已连接'), findsNothing);

      // Let the fake Core finish initializing and data load.
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Core 已连接'), findsOneWidget);
      expect(find.textContaining('v2.4.2'), findsOneWidget);

      // Manual reconnect goes back through "initializing".
      await tester.tap(find.byKey(const ValueKey('core-reconnect')));
      await tester.pump();
      expect(find.text('Core 初始化中'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Core 已连接'), findsOneWidget);
    });
  });
}
