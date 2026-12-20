import 'package:baidupcs_app/app/router.dart';
import 'package:baidupcs_app/data/core_events.dart';
import 'package:baidupcs_app/data/fake_auth_repository.dart';
import 'package:baidupcs_app/data/fake_core_events_source.dart';
import 'package:baidupcs_app/data/fake_offline_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/features/auth/auth_controller.dart';
import 'package:baidupcs_app/features/auth/login_page.dart';
import 'package:baidupcs_app/features/offline/offline_controller.dart';
import 'package:baidupcs_app/features/offline/offline_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

const AuthUser _secondUser = AuthUser(
  uid: '200002',
  username: 'second_account',
  nickname: '二号账号',
);

CloudDlTask _customTask({
  required int taskId,
  required String name,
  OfflineTaskStatus status = OfflineTaskStatus.running,
  String statusText = '下载进行中',
  int fileSize = 1000,
  int finishedSize = 250,
  String savePath = '/离线下载',
  String sourceUrl = 'https://example.com/new-task.zip',
}) {
  return CloudDlTask(
    taskId: taskId,
    status: status,
    statusText: statusText,
    fileSize: fileSize,
    finishedSize: finishedSize,
    createTimeSeconds: 1765800000,
    savePath: savePath,
    sourceUrl: sourceUrl,
    taskName: name,
  );
}

Future<AppHarness> _openOffline(
  WidgetTester tester,
  FakeOfflineRepository repository, {
  Size size = const Size(1440, 1100),
  List<Override> extraOverrides = const <Override>[],
}) async {
  final AppHarness harness = await pumpTestApp(
    tester,
    size: size,
    overrides: <Override>[
      offlineRepositoryProvider.overrideWithValue(repository),
      ...extraOverrides,
    ],
  );
  await goTo(tester, harness, '/offline');
  return harness;
}

Future<void> _openAddDialog(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey<String>('offline-add-button')));
  await tester.pumpAndSettle();
  expect(
    find.byKey(const ValueKey<String>('offline-add-dialog')),
    findsOneWidget,
  );
}

Future<void> _submitAddDialog(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey<String>('offline-add-submit')));
  await tester.pumpAndSettle();
}

Future<void> _confirmDelete(WidgetTester tester, int taskId) async {
  await tester.tap(find.byKey(ValueKey<String>('offline-delete-$taskId')));
  await tester.pumpAndSettle();
  expect(find.text('删除离线下载任务？'), findsOneWidget);
  await tester.tap(
    find.byKey(const ValueKey<String>('offline-delete-confirm')),
  );
  await tester.pumpAndSettle();
}

String _fieldText(WidgetTester tester, String key) {
  return tester
          .widget<TextField>(find.byKey(ValueKey<String>(key)))
          .controller
          ?.text ??
      '';
}

void main() {
  group('OfflinePage list / states', () {
    testWidgets(
      'renders page header, demo tasks with status chips, progress, size, path, source, created time and per-status actions',
      (tester) async {
        final FakeOfflineRepository repo = FakeOfflineRepository();
        await _openOffline(tester, repo);

        expect(find.byType(OfflinePage), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('offline-page')),
          findsOneWidget,
        );
        expect(find.text('离线下载'), findsWidgets);
        expect(find.text('管理当前账号的云端离线下载任务'), findsOneWidget);
        expect(find.text('4 个任务'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('offline-clear-button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('offline-refresh-button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('offline-add-button')),
          findsOneWidget,
        );
        expect(repo.listCalls, 1);
        expect(repo.refreshCalls, 0);

        for (final int id in <int>[90001, 90002, 90003, 90004]) {
          expect(
            find.byKey(ValueKey<String>('offline-task-$id')),
            findsOneWidget,
          );
        }
        expect(find.text('纪录片合集 4K.mkv'), findsOneWidget);
        expect(find.text('开源字体合集.zip'), findsOneWidget);
        expect(find.text('失效直链示例.bin'), findsOneWidget);
        expect(find.text('已取消的种子任务.iso'), findsOneWidget);

        // Core's statusText is preferred verbatim and colored by classification.
        expect(
          find.descendant(
            of: find.byKey(const ValueKey<String>('offline-status-90001')),
            matching: find.text('下载进行中'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey<String>('offline-status-90002')),
            matching: find.text('下载成功'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey<String>('offline-status-90003')),
            matching: find.text('下载失败'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey<String>('offline-status-90004')),
            matching: find.text('已取消'),
          ),
          findsOneWidget,
        );

        // Running task: 1.0 GiB / 4.0 GiB = 25%, determinate progress bar.
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey<String>('offline-task-size-90001')),
              )
              .data,
          '1.0 GB / 4.0 GB',
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(
                  const ValueKey<String>('offline-task-percent-90001'),
                ),
              )
              .data,
          '25%',
        );
        expect(
          tester
              .widget<LinearProgressIndicator>(
                find.byKey(
                  const ValueKey<String>('offline-task-progress-90001'),
                ),
              )
              .value,
          closeTo(0.25, 0.0001),
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey<String>('offline-task-path-90001')),
              )
              .data,
          '/离线下载/影视',
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey<String>('offline-task-source-90001')),
              )
              .data,
          'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=纪录片合集',
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(
                  const ValueKey<String>('offline-task-created-90001'),
                ),
              )
              .data,
          startsWith('创建于 '),
        );

        // Completed task shows 100% and full size.
        expect(
          tester
              .widget<Text>(
                find.byKey(
                  const ValueKey<String>('offline-task-percent-90002'),
                ),
              )
              .data,
          '100%',
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey<String>('offline-task-size-90002')),
              )
              .data,
          '500 MB / 500 MB',
        );
        // Failed task shows 0 B / 1.0 MB; cancelled task still has a ratio.
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey<String>('offline-task-size-90003')),
              )
              .data,
          '0 B / 1.0 MB',
        );
        expect(
          tester
              .widget<LinearProgressIndicator>(
                find.byKey(
                  const ValueKey<String>('offline-task-progress-90004'),
                ),
              )
              .value,
          closeTo(0.0488, 0.001),
        );

        // Only running tasks offer cancel; terminal tasks offer record delete.
        expect(
          find.byKey(const ValueKey<String>('offline-cancel-90001')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('offline-delete-90001')),
          findsNothing,
        );
        for (final int id in <int>[90002, 90003, 90004]) {
          expect(
            find.byKey(ValueKey<String>('offline-delete-$id')),
            findsOneWidget,
          );
          expect(
            find.byKey(ValueKey<String>('offline-cancel-$id')),
            findsNothing,
          );
        }
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'status fallback uses localized labels when statusText is empty and unknown status is safe (delete allowed, no cancel)',
      (tester) async {
        final FakeOfflineRepository repo = FakeOfflineRepository(
          initialTasks: <CloudDlTask>[
            _customTask(
              taskId: 1,
              name: '无文案进行中.iso',
              status: OfflineTaskStatus.running,
              statusText: '   ',
            ),
            _customTask(
              taskId: 2,
              name: '无文案完成.iso',
              status: OfflineTaskStatus.completed,
              statusText: '',
              finishedSize: 1000,
            ),
            _customTask(
              taskId: 3,
              name: '无文案失败.iso',
              status: OfflineTaskStatus.failed,
              statusText: '',
            ),
            _customTask(
              taskId: 4,
              name: '无文案取消.iso',
              status: OfflineTaskStatus.cancelled,
              statusText: '',
            ),
            _customTask(
              taskId: 5,
              name: '未来未知状态.iso',
              status: OfflineTaskStatus.unknown,
              statusText: '',
            ),
          ],
        );
        await _openOffline(tester, repo);
        final Map<int, String> expected = <int, String>{
          1: '进行中',
          2: '已完成',
          3: '失败',
          4: '已取消',
        };
        for (final MapEntry<int, String> entry in expected.entries) {
          expect(
            find.descendant(
              of: find.byKey(ValueKey<String>('offline-status-${entry.key}')),
              matching: find.text(entry.value),
            ),
            findsOneWidget,
          );
        }
        expect(
          find.byKey(const ValueKey<String>('offline-cancel-1')),
          findsOneWidget,
        );
        for (final int id in <int>[2, 3, 4]) {
          expect(
            find.byKey(ValueKey<String>('offline-delete-$id')),
            findsOneWidget,
          );
          expect(
            find.byKey(ValueKey<String>('offline-cancel-$id')),
            findsNothing,
          );
        }
        // The fifth card is below the fold: scroll it into the built range.
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey<String>('offline-task-5')),
          300,
          scrollable: find.descendant(
            of: find.byKey(const ValueKey<String>('offline-list')),
            matching: find.byType(Scrollable),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const ValueKey<String>('offline-status-5')),
            matching: find.text('未知状态'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('offline-delete-5')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('offline-cancel-5')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'shows skeleton during initial load and when invalidated, then renders the new list without leaking old tasks',
      (tester) async {
        final FakeOfflineRepository repo = FakeOfflineRepository();
        repo.latency = const Duration(milliseconds: 100);
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1100),
          overrides: <Override>[
            offlineRepositoryProvider.overrideWithValue(repo),
          ],
        );
        harness.container.read(routerProvider).go('/offline');
        await tester.pump();
        await tester.pump();
        expect(
          find.byKey(const ValueKey<String>('offline-skeleton')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('offline-task-90001')),
          findsNothing,
        );
        expect(find.text('纪录片合集 4K.mkv'), findsNothing);

        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('offline-skeleton')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('offline-task-90001')),
          findsOneWidget,
        );
        expect(repo.listCalls, 1);

        // Simulate a provider rebuild (e.g. account invalidation): the old
        // snapshot must be hidden behind the skeleton while the new list loads.
        repo.latency = const Duration(milliseconds: 100);
        repo.replaceTasks(<CloudDlTask>[
          _customTask(taskId: 77777, name: '重建后的新任务.iso'),
        ]);
        harness.container.invalidate(offlineTasksProvider);
        await tester.pump();
        expect(
          find.byKey(const ValueKey<String>('offline-skeleton')),
          findsOneWidget,
        );
        expect(find.text('纪录片合集 4K.mkv'), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('offline-task-90001')),
          findsNothing,
        );

        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('offline-skeleton')),
          findsNothing,
        );
        expect(find.text('重建后的新任务.iso'), findsOneWidget);
        expect(find.text('纪录片合集 4K.mkv'), findsNothing);
        expect(repo.listCalls, 2);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'empty state guides to add task; both empty CTA and header button open the add dialog',
      (tester) async {
        final FakeOfflineRepository repo = FakeOfflineRepository(
          initialTasks: const <CloudDlTask>[],
        );
        await _openOffline(tester, repo);
        expect(
          find.byKey(const ValueKey<String>('offline-empty-state')),
          findsOneWidget,
        );
        expect(find.text('还没有离线下载任务'), findsOneWidget);
        expect(
          find.textContaining('粘贴磁力、ed2k 或 HTTP/HTTPS 链接'),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('offline-clear-button')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('offline-task-count')),
          findsNothing,
        );
        // Header add + empty-state CTA both carry the label.
        expect(find.text('添加任务'), findsNWidgets(2));

        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey<String>('offline-empty-state')),
            matching: find.text('添加任务'),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('offline-add-dialog')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('offline-add-cancel')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('offline-add-dialog')),
          findsNothing,
        );

        await _openAddDialog(tester);
        await tester.tap(
          find.byKey(const ValueKey<String>('offline-add-cancel')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('offline-add-dialog')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'initial load failure shows Core message + retry, and retry reloads the list',
      (tester) async {
        final FakeOfflineRepository repo = FakeOfflineRepository()
          ..listError = const CoreException(
            code: 'internal',
            message: '离线下载任务列表读取失败: 上游不可用',
            retryable: true,
          );
        await _openOffline(tester, repo);
        expect(
          find.byKey(const ValueKey<String>('offline-error-state')),
          findsOneWidget,
        );
        expect(find.text('离线下载任务加载失败'), findsOneWidget);
        expect(find.text('离线下载任务列表读取失败: 上游不可用'), findsOneWidget);
        expect(find.text('重试'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('offline-task-90001')),
          findsNothing,
        );
        expect(repo.listCalls, 1);
        // Refresh is disabled without a usable snapshot; add remains possible.
        expect(
          tester
              .widget<OutlinedButton>(
                find.byKey(const ValueKey<String>('offline-refresh-button')),
              )
              .onPressed,
          isNull,
        );

        repo.listError = null;
        await tester.tap(find.text('重试'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('offline-error-state')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('offline-task-90001')),
          findsOneWidget,
        );
        expect(find.text('纪录片合集 4K.mkv'), findsOneWidget);
        expect(repo.listCalls, 2);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('OfflinePage refresh', () {
    testWidgets(
      'refresh button calls Core refresh semantics, disables while pending/duplicate taps ignored, and updates on success',
      (tester) async {
        final FakeOfflineRepository repo = FakeOfflineRepository();
        await _openOffline(tester, repo);
        expect(repo.listCalls, 1);
        expect(repo.refreshCalls, 0);
        final Finder refreshButton = find.byKey(
          const ValueKey<String>('offline-refresh-button'),
        );
        repo.latency = const Duration(milliseconds: 80);
        await tester.tap(refreshButton);
        await tester.pump();
        expect(repo.refreshCalls, 1);
        expect(repo.listCalls, 2);
        expect(tester.widget<OutlinedButton>(refreshButton).onPressed, isNull);
        expect(
          find.descendant(
            of: refreshButton,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        // Other task/action buttons are disabled while refreshing.
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey<String>('offline-cancel-90001')),
              )
              .onPressed,
          isNull,
        );
        await tester.tap(refreshButton, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 20));
        expect(repo.refreshCalls, 1);

        await tester.pump(const Duration(milliseconds: 60));
        await tester.pumpAndSettle();
        expect(repo.refreshCalls, 1);
        expect(repo.listCalls, 2);
        expect(
          tester.widget<OutlinedButton>(refreshButton).onPressed,
          isNotNull,
        );
        expect(
          find.byKey(const ValueKey<String>('offline-task-90001')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'pull-to-refresh calls refresh and new server tasks appear; refresh failure keeps old list and shows a snackbar',
      (tester) async {
        final FakeOfflineRepository repo = FakeOfflineRepository();
        await _openOffline(tester, repo);
        expect(repo.refreshCalls, 0);
        expect(find.text('下拉刷新出现.iso'), findsNothing);

        repo.replaceTasks(<CloudDlTask>[
          _customTask(taskId: 77777, name: '下拉刷新出现.iso'),
          ...repo.tasks,
        ]);
        await tester.drag(
          find.byKey(const ValueKey<String>('offline-list')),
          const Offset(0, 350),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(repo.refreshCalls, 1);
        expect(find.text('下拉刷新出现.iso'), findsOneWidget);

        // A failed manual refresh keeps the existing tasks and reports Core's
        // message in a snackbar instead of replacing the list with an error.
        repo.refreshError = const CoreException(
          code: 'internal',
          message: '手动刷新离线下载任务列表失败: 网络不可用',
          retryable: true,
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('offline-refresh-button')),
        );
        await tester.pumpAndSettle();
        expect(repo.refreshCalls, 2);
        expect(find.text('手动刷新离线下载任务列表失败: 网络不可用'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('offline-error-state')),
          findsNothing,
        );
        expect(find.text('下拉刷新出现.iso'), findsOneWidget);
        expect(find.text('纪录片合集 4K.mkv'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('OfflinePage add task', () {
    testWidgets(
      'add dialog validates empty / malformed source and relative save path before calling the repository',
      (tester) async {
        final FakeOfflineRepository repo = FakeOfflineRepository();
        await _openOffline(tester, repo);
        await _openAddDialog(tester);
        expect(find.text('添加离线下载任务'), findsOneWidget);
        expect(_fieldText(tester, 'offline-add-path-field'), '/');

        await _submitAddDialog(tester);
        expect(find.text('请输入源链接'), findsOneWidget);
        expect(repo.addCalls, 0);
        expect(
          find.byKey(const ValueKey<String>('offline-add-dialog')),
          findsOneWidget,
        );

        await tester.enterText(
          find.byKey(const ValueKey<String>('offline-add-url-field')),
          'not a url',
        );
        await _submitAddDialog(tester);
        expect(find.text('请输入源链接'), findsNothing);
        expect(
          find.text('请输入有效的 HTTP/HTTPS、磁力（magnet）或 ed2k 链接'),
          findsOneWidget,
        );
        expect(repo.addCalls, 0);

        // A syntactically invalid HTTP URL is rejected too.
        await tester.enterText(
          find.byKey(const ValueKey<String>('offline-add-url-field')),
          'https://',
        );
        await _submitAddDialog(tester);
        expect(
          find.text('请输入有效的 HTTP/HTTPS、磁力（magnet）或 ed2k 链接'),
          findsOneWidget,
        );
        expect(repo.addCalls, 0);

        await tester.enterText(
          find.byKey(const ValueKey<String>('offline-add-url-field')),
          'https://example.com/new.zip',
        );
        await tester.enterText(
          find.byKey(const ValueKey<String>('offline-add-path-field')),
          'relative/path',
        );
        await _submitAddDialog(tester);
        expect(find.text('保存路径必须以 / 开头'), findsOneWidget);
        expect(repo.addCalls, 0);
        expect(
          find.byKey(const ValueKey<String>('offline-add-dialog')),
          findsOneWidget,
        );

        // Fix the path: trailing slash is normalised before calling Core.
        await tester.enterText(
          find.byKey(const ValueKey<String>('offline-add-path-field')),
          '/离线下载/新的/',
        );
        await _submitAddDialog(tester);
        expect(repo.addCalls, 1);
        expect(repo.addedSourceUrls, <String>['https://example.com/new.zip']);
        expect(repo.addedSavePaths, <String>['/离线下载/新的']);
        expect(
          find.byKey(const ValueKey<String>('offline-add-dialog')),
          findsNothing,
        );
        expect(find.text('已添加离线下载任务'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('offline-task-91000')),
          findsOneWidget,
        );
        expect(find.text('new.zip'), findsOneWidget);
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey<String>('offline-task-path-91000')),
              )
              .data,
          '/离线下载/新的',
        );
        expect(repo.listCalls, 2);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'magnet and ed2k links are accepted, empty save path falls back to root, and fileSize unknown shows placeholder',
      (tester) async {
        final FakeOfflineRepository repo = FakeOfflineRepository();
        await _openOffline(tester, repo);

        await _openAddDialog(tester);
        await tester.enterText(
          find.byKey(const ValueKey<String>('offline-add-url-field')),
          'magnet:?xt=urn:btih:abcdef0123456789&dn=Linux镜像',
        );
        await tester.enterText(
          find.byKey(const ValueKey<String>('offline-add-path-field')),
          '   ',
        );
        await _submitAddDialog(tester);
        expect(repo.addCalls, 1);
        expect(
          repo.addedSourceUrls.last,
          'magnet:?xt=urn:btih:abcdef0123456789&dn=Linux镜像',
        );
        expect(repo.addedSavePaths.last, '/');
        expect(
          find.byKey(const ValueKey<String>('offline-task-91000')),
          findsOneWidget,
        );
        expect(find.text('Linux镜像'), findsOneWidget);
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey<String>('offline-task-size-91000')),
              )
              .data,
          '大小未知',
        );
        expect(
          find.byKey(const ValueKey<String>('offline-task-progress-91000')),
          findsNothing,
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey<String>('offline-task-path-91000')),
              )
              .data,
          '/',
        );

        await _openAddDialog(tester);
        await tester.enterText(
          find.byKey(const ValueKey<String>('offline-add-url-field')),
          'ed2k://|file|ubuntu.iso|4294967296|ABCDEF0123456789|/',
        );
        await _submitAddDialog(tester);
        expect(repo.addCalls, 2);
        expect(repo.addedSavePaths.last, '/');
        expect(
          find.byKey(const ValueKey<String>('offline-task-91001')),
          findsOneWidget,
        );
        expect(find.text('ubuntu.iso'), findsOneWidget);
        expect(find.text('已添加离线下载任务'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'add failure keeps the dialog open with inputs and shows Core message; retry succeeds',
      (tester) async {
        final FakeOfflineRepository repo = FakeOfflineRepository()
          ..addError = const CoreException(
            code: 'internal',
            message: '添加离线下载任务失败: 网络不可用',
            retryable: true,
          );
        await _openOffline(tester, repo);
        await _openAddDialog(tester);
        await tester.enterText(
          find.byKey(const ValueKey<String>('offline-add-url-field')),
          'https://example.com/retry.zip',
        );
        await tester.enterText(
          find.byKey(const ValueKey<String>('offline-add-path-field')),
          '/资料',
        );
        await _submitAddDialog(tester);
        expect(
          find.byKey(const ValueKey<String>('offline-add-dialog')),
          findsOneWidget,
        );
        final Finder error = find.byKey(
          const ValueKey<String>('offline-add-error'),
        );
        expect(error, findsOneWidget);
        expect(
          find.descendant(of: error, matching: find.text('添加离线下载任务失败: 网络不可用')),
          findsOneWidget,
        );
        expect(
          _fieldText(tester, 'offline-add-url-field'),
          'https://example.com/retry.zip',
        );
        expect(_fieldText(tester, 'offline-add-path-field'), '/资料');
        expect(repo.addCalls, 1);
        expect(
          find.byKey(const ValueKey<String>('offline-task-91000')),
          findsNothing,
        );

        repo.addError = null;
        // Editing clears the server error inline.
        await tester.enterText(
          find.byKey(const ValueKey<String>('offline-add-path-field')),
          '/资料/新目录',
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey<String>('offline-add-error')),
          findsNothing,
        );
        await _submitAddDialog(tester);
        expect(repo.addCalls, 2);
        expect(repo.addedSavePaths, <String>['/资料', '/资料/新目录']);
        expect(
          find.byKey(const ValueKey<String>('offline-add-dialog')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('offline-task-91000')),
          findsOneWidget,
        );
        expect(find.text('retry.zip'), findsOneWidget);
        expect(find.text('已添加离线下载任务'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'submit is disabled while add is pending and duplicate taps are ignored; success appears after reload',
      (tester) async {
        final FakeOfflineRepository repo = FakeOfflineRepository();
        await _openOffline(tester, repo);
        await _openAddDialog(tester);
        await tester.enterText(
          find.byKey(const ValueKey<String>('offline-add-url-field')),
          'https://example.com/slow.zip',
        );
        repo.latency = const Duration(milliseconds: 100);
        final Finder submit = find.byKey(
          const ValueKey<String>('offline-add-submit'),
        );
        await tester.tap(submit);
        await tester.pump();
        expect(repo.addCalls, 1);
        expect(tester.widget<FilledButton>(submit).onPressed, isNull);
        expect(find.text('正在添加…'), findsOneWidget);
        expect(
          find.descendant(
            of: submit,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        expect(
          tester
              .widget<TextField>(
                find.byKey(const ValueKey<String>('offline-add-url-field')),
              )
              .enabled,
          isFalse,
        );
        await tester.tap(submit, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 20));
        expect(repo.addCalls, 1);

        // finish add (100ms) then the post-success list reload (100ms)
        await tester.pump(const Duration(milliseconds: 80));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();
        expect(repo.addCalls, 1);
        expect(
          find.byKey(const ValueKey<String>('offline-add-dialog')),
          findsNothing,
        );
        expect(find.text('已添加离线下载任务'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('offline-task-91000')),
          findsOneWidget,
        );
        expect(find.text('slow.zip'), findsOneWidget);
        expect(repo.listCalls, 2);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'half-success Core error shows the exact message, keeps input, and refreshes the list so the created task appears',
      (tester) async {
        const String halfMessage =
            '离线下载任务创建成功 (task_id=91000)，但自动下载监控初始化失败，请稍后重试自动下载注册';
        final FakeOfflineRepository repo = FakeOfflineRepository()
          ..addAfterCreateError = const CoreException(
            code: 'internal',
            message: halfMessage,
            retryable: false,
          );
        await _openOffline(tester, repo);
        expect(repo.listCalls, 1);
        await _openAddDialog(tester);
        await tester.enterText(
          find.byKey(const ValueKey<String>('offline-add-url-field')),
          'https://example.com/half-success.zip',
        );
        await _submitAddDialog(tester);

        expect(
          find.byKey(const ValueKey<String>('offline-add-dialog')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey<String>('offline-add-error')),
            matching: find.text(halfMessage),
          ),
          findsOneWidget,
        );
        expect(
          _fieldText(tester, 'offline-add-url-field'),
          'https://example.com/half-success.zip',
        );
        expect(repo.addCalls, 1);
        expect(
          repo.listCalls,
          2,
          reason: 'list refreshed even though add threw',
        );
        // The created task is already in the refreshed list behind the dialog.
        expect(
          find.byKey(const ValueKey<String>('offline-task-91000')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey<String>('offline-add-cancel')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('offline-add-dialog')),
          findsNothing,
        );
        expect(find.text('half-success.zip'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('offline-task-91000')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('OfflinePage cancel / delete / clear', () {
    testWidgets(
      'cancel shows loading, disables duplicate taps, updates the task to cancelled after refresh and shows a snackbar',
      (tester) async {
        final FakeOfflineRepository repo = FakeOfflineRepository();
        await _openOffline(tester, repo);
        expect(repo.cancelCalls, 0);
        expect(
          find.byKey(const ValueKey<String>('offline-cancel-90001')),
          findsOneWidget,
        );
        final Finder cancel = find.byKey(
          const ValueKey<String>('offline-cancel-90001'),
        );
        repo.latency = const Duration(milliseconds: 80);
        await tester.tap(cancel);
        await tester.pump();
        expect(repo.cancelCalls, 1);
        expect(tester.widget<TextButton>(cancel).onPressed, isNull);
        expect(
          find.descendant(
            of: cancel,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey<String>('offline-delete-90002')),
              )
              .onPressed,
          isNull,
        );
        await tester.tap(cancel, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 20));
        expect(repo.cancelCalls, 1);

        // cancel (80ms) then post-success list reload (80ms)
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        await tester.pumpAndSettle();
        expect(repo.cancelCalls, 1);
        expect(repo.cancelledTaskIds, <int>[90001]);
        expect(repo.listCalls, 2);
        expect(
          find.byKey(const ValueKey<String>('offline-cancel-90001')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('offline-delete-90001')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey<String>('offline-status-90001')),
            matching: find.text('已取消'),
          ),
          findsOneWidget,
        );
        expect(find.text('已取消离线下载任务「纪录片合集 4K.mkv」'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'cancel success=false and cancel CoreException show their messages and leave the running task untouched',
      (tester) async {
        final FakeOfflineRepository repo = FakeOfflineRepository();
        await _openOffline(tester, repo);
        repo.cancelResultOverride = const OfflineOperationResult(
          success: false,
          message: '取消失败：任务已完成',
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('offline-cancel-90001')),
        );
        await tester.pumpAndSettle();
        expect(repo.cancelCalls, 1);
        expect(find.text('取消失败：任务已完成'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('offline-cancel-90001')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey<String>('offline-status-90001')),
            matching: find.text('下载进行中'),
          ),
          findsOneWidget,
        );
        expect(repo.listCalls, 1, reason: 'no list reload on success=false');

        repo.cancelError = const CoreException(
          code: 'internal',
          message: '取消离线下载任务失败: 上游超时',
          retryable: true,
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('offline-cancel-90001')),
        );
        await tester.pumpAndSettle();
        expect(repo.cancelCalls, 2);
        expect(find.text('取消离线下载任务失败: 上游超时'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('offline-task-90001')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('offline-cancel-90001')),
          findsOneWidget,
        );
        expect(repo.listCalls, 1);
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey<String>('offline-cancel-90001')),
              )
              .onPressed,
          isNotNull,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'delete asks for confirmation; cancel keeps the task, confirm deletes and refreshes; failure messages keep the task',
      (tester) async {
        final FakeOfflineRepository repo = FakeOfflineRepository();
        await _openOffline(tester, repo);
        await tester.tap(
          find.byKey(const ValueKey<String>('offline-delete-90002')),
        );
        await tester.pumpAndSettle();
        expect(find.text('删除离线下载任务？'), findsOneWidget);
        expect(
          find.text('将从离线下载列表移除「开源字体合集.zip」的任务记录，不会删除网盘中已保存的文件。'),
          findsOneWidget,
        );
        expect(find.textContaining('不会删除网盘中已保存的文件'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey<String>('offline-delete-cancel')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('offline-task-90002')),
          findsOneWidget,
        );
        expect(repo.deleteCalls, 0);
        expect(repo.listCalls, 1);

        await _confirmDelete(tester, 90002);
        expect(repo.deleteCalls, 1);
        expect(repo.deletedTaskIds, <int>[90002]);
        expect(repo.listCalls, 2);
        expect(
          find.byKey(const ValueKey<String>('offline-task-90002')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('offline-task-90001')),
          findsOneWidget,
        );
        expect(find.text('开源字体合集.zip'), findsNothing);
        expect(find.text('已删除离线下载任务记录「开源字体合集.zip」'), findsOneWidget);
        expect(find.text('3 个任务'), findsOneWidget);

        repo.deleteResultOverride = const OfflineOperationResult(
          success: false,
          message: '删除失败：任务被占用',
        );
        await _confirmDelete(tester, 90003);
        expect(repo.deleteCalls, 2);
        expect(find.text('删除失败：任务被占用'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('offline-task-90003')),
          findsOneWidget,
        );
        expect(repo.listCalls, 2);

        repo.deleteError = const CoreException(
          code: 'internal',
          message: '删除离线下载任务失败: 上游超时',
          retryable: true,
        );
        await _confirmDelete(tester, 90003);
        expect(repo.deleteCalls, 3);
        expect(find.text('删除离线下载任务失败: 上游超时'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('offline-task-90003')),
          findsOneWidget,
        );
        expect(repo.listCalls, 2);
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey<String>('offline-delete-90003')),
              )
              .onPressed,
          isNotNull,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'clear asks for confirmation, cancel keeps everything, confirm clears and shows count then empty state; clear error keeps the list',
      (tester) async {
        final FakeOfflineRepository repo = FakeOfflineRepository()
          ..clearError = const CoreException(
            code: 'internal',
            message: '清空离线下载任务记录失败: 上游超时',
            retryable: true,
          );
        await _openOffline(tester, repo);
        await tester.tap(
          find.byKey(const ValueKey<String>('offline-clear-button')),
        );
        await tester.pumpAndSettle();
        expect(find.text('清空离线下载记录？'), findsOneWidget);
        expect(find.textContaining('将清空当前账号的离线下载任务记录'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey<String>('offline-clear-cancel')),
        );
        await tester.pumpAndSettle();
        expect(repo.clearCalls, 0);
        expect(
          find.byKey(const ValueKey<String>('offline-task-90001')),
          findsOneWidget,
        );

        // Clear fails with Core message: list and tasks stay intact.
        await tester.tap(
          find.byKey(const ValueKey<String>('offline-clear-button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('offline-clear-confirm')),
        );
        await tester.pumpAndSettle();
        expect(repo.clearCalls, 1);
        expect(find.text('清空离线下载任务记录失败: 上游超时'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('offline-task-90001')),
          findsOneWidget,
        );
        expect(find.text('4 个任务'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('offline-empty-state')),
          findsNothing,
        );

        // Retry succeeds: cleared count snackbar and empty state.
        repo.clearError = null;
        await tester.tap(
          find.byKey(const ValueKey<String>('offline-clear-button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('offline-clear-confirm')),
        );
        await tester.pumpAndSettle();
        expect(repo.clearCalls, 2);
        expect(repo.tasks, isEmpty);
        expect(
          repo.listCalls,
          2,
          reason: 'initial load + reload after successful clear',
        );
        expect(find.text('已清空 4 条离线下载记录'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('offline-empty-state')),
          findsOneWidget,
        );
        expect(find.text('4 个任务'), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('offline-clear-button')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('OfflinePage layout, events and account isolation', () {
    testWidgets(
      'phone 400x860 layout and add dialog fit without overflow; added task is listed',
      (tester) async {
        final FakeOfflineRepository repo = FakeOfflineRepository();
        await _openOffline(tester, repo, size: const Size(400, 860));
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey<String>('offline-page')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('offline-task-90001')),
          findsOneWidget,
        );
        // Narrow header uses icon actions with tooltips.
        expect(find.byTooltip('添加任务'), findsOneWidget);
        expect(find.byTooltip('刷新'), findsOneWidget);
        expect(
          tester.widget(
            find.byKey(const ValueKey<String>('offline-add-button')),
          ),
          isA<IconButton>(),
        );

        await _openAddDialog(tester);
        expect(tester.takeException(), isNull);
        await tester.enterText(
          find.byKey(const ValueKey<String>('offline-add-url-field')),
          'https://example.com/mobile-note.txt',
        );
        await _submitAddDialog(tester);
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey<String>('offline-add-dialog')),
          findsNothing,
        );
        expect(find.text('mobile-note.txt'), findsOneWidget);
        expect(find.text('已添加离线下载任务'), findsOneWidget);
        expect(find.byType(NavigationBar), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'cloud_dl events coalesce in a 400ms window into one silent refresh; other categories ignored; subscription is cancelled on dispose',
      (tester) async {
        final FakeOfflineRepository repo = FakeOfflineRepository();
        final FakeCoreEventsSource source = FakeCoreEventsSource();
        addTearDown(source.dispose);
        final AppHarness harness = await _openOffline(
          tester,
          repo,
          extraOverrides: <Override>[
            coreEventsSourceProvider.overrideWithValue(source),
          ],
        );
        expect(source.isSubscribed, isTrue);
        expect(source.watchCalls, 1);
        expect(repo.listCalls, 1);

        repo.replaceTasks(<CloudDlTask>[
          _customTask(taskId: 88881, name: '事件刷新出现.iso'),
          ...repo.tasks,
        ]);
        // Six cloud_dl events inside the window: only one refresh at the end.
        for (int i = 0; i < 6; i++) {
          source.emit(
            CoreEvent(
              seq: i + 1,
              category: 'cloud_dl',
              eventType: i == 5 ? 'completed' : 'progress',
              taskId: '90001',
              isActive: i != 5,
              payloadJson: '{}',
            ),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(repo.listCalls, 1, reason: 'still inside the 400ms window');
        // Unrelated categories do not open/refresh anything.
        source.emit(
          const CoreEvent(
            seq: 10,
            category: 'download',
            eventType: 'progress',
            taskId: 'dl-1',
            isActive: true,
            payloadJson: '{}',
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        expect(repo.listCalls, 2);
        expect(repo.refreshCalls, 0, reason: 'event refresh uses plain list()');
        expect(find.text('事件刷新出现.iso'), findsOneWidget);

        source.emit(
          const CoreEvent(
            seq: 11,
            category: 'upload',
            eventType: 'progress',
            taskId: 'up-1',
            isActive: true,
            payloadJson: '{}',
          ),
        );
        source.emit(
          const CoreEvent(
            seq: 12,
            category: 'core',
            eventType: 'heartbeat',
            taskId: '',
            isActive: false,
            payloadJson: '{}',
          ),
        );
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump();
        expect(repo.listCalls, 2);

        // lagged / resync triggers an immediate silent refresh (same category
        // set as other event consumers) without waiting for the 400ms window.
        repo.replaceTasks(<CloudDlTask>[
          _customTask(taskId: 88882, name: '重同步后任务.iso'),
        ]);
        source.emit(
          const CoreEvent(
            seq: 0,
            category: 'core',
            eventType: 'lagged',
            taskId: '',
            isActive: false,
            payloadJson: '{"skipped":5}',
          ),
        );
        await tester.pump();
        await tester.pump();
        await tester.pump();
        expect(repo.listCalls, 3);
        expect(find.text('重同步后任务.iso'), findsOneWidget);

        // Unmounting the page disposes the auto-disposed controller and its
        // shared event feed subscription; no further refresh happens.
        await goTo(tester, harness, '/files');
        await tester.pumpAndSettle();
        // StatefulShellRoute keeps branches mounted, so explicitly tear down
        // the whole app to verify dispose cleanup.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(source.isSubscribed, isFalse);
        expect(source.cancelCalls, 1);
        final int callsAfterDispose = repo.listCalls;
        source.emit(
          const CoreEvent(
            seq: 20,
            category: 'cloud_dl',
            eventType: 'progress',
            taskId: '90001',
            isActive: true,
            payloadJson: '{}',
          ),
        );
        await tester.pump(const Duration(milliseconds: 600));
        expect(repo.listCalls, callsAfterDispose);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'switching accounts invalidates offline repository + controller and shows only the new account tasks',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          additionalAccounts: const <AuthUser>[_secondUser],
        );
        final List<FakeOfflineRepository> repos = <FakeOfflineRepository>[];
        final List<bool> disposed = <bool>[];
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1100),
          overrides: <Override>[
            authRepositoryProvider.overrideWithValue(auth),
            offlineRepositoryProvider.overrideWith((Ref ref) {
              final int index = repos.length;
              final FakeOfflineRepository repo = FakeOfflineRepository(
                initialTasks: <CloudDlTask>[
                  _customTask(
                    taskId: 50000 + index,
                    name: index == 0 ? '旧账号离线.iso' : '新账号离线.iso',
                  ),
                ],
              );
              repos.add(repo);
              disposed.add(false);
              ref.onDispose(() {
                disposed[index] = true;
              });
              return repo;
            }),
          ],
        );
        await goTo(tester, harness, '/offline');
        expect(find.text('旧账号离线.iso'), findsOneWidget);
        expect(find.text('新账号离线.iso'), findsNothing);
        expect(repos, hasLength(1));
        final FakeOfflineRepository oldRepo = repos.first;
        expect(oldRepo.listCalls, 1);

        await tester.tap(
          find.byKey(const ValueKey<String>('sidebar-account-card')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('account-switch-button-200002')),
        );
        await tester.pumpAndSettle();
        expect(harness.container.read(authUserProvider)?.uid, '200002');
        expect(harness.container.read(routerProvider).state.uri.path, '/files');
        expect(find.text('旧账号离线.iso'), findsNothing);
        expect(repos.length, greaterThanOrEqualTo(2));
        expect(disposed[0], isTrue);
        expect(oldRepo.listCalls, 1, reason: 'old repository not reused');

        await goTo(tester, harness, '/offline');
        expect(find.text('新账号离线.iso'), findsOneWidget);
        expect(find.text('旧账号离线.iso'), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('offline-task-50001')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('offline-task-50000')),
          findsNothing,
        );
        expect(repos[1].listCalls, greaterThanOrEqualTo(1));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'logout and re-login invalidate offline tasks, release the old repository and reload fresh data',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          cookieUser: demoAuthUser,
        );
        final List<FakeOfflineRepository> repos = <FakeOfflineRepository>[];
        final List<bool> disposed = <bool>[];
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1100),
          overrides: <Override>[
            authRepositoryProvider.overrideWithValue(auth),
            offlineRepositoryProvider.overrideWith((Ref ref) {
              final int index = repos.length;
              final FakeOfflineRepository repo = FakeOfflineRepository(
                initialTasks: <CloudDlTask>[
                  _customTask(
                    taskId: 60000 + index,
                    name: index == 0 ? '登出前离线.iso' : '重登后离线.iso',
                  ),
                ],
              );
              repos.add(repo);
              disposed.add(false);
              ref.onDispose(() {
                disposed[index] = true;
              });
              return repo;
            }),
          ],
        );
        await goTo(tester, harness, '/offline');
        expect(find.text('登出前离线.iso'), findsOneWidget);
        expect(repos, hasLength(1));

        await harness.container.read(authControllerProvider.notifier).logout();
        await tester.pumpAndSettle();
        expect(find.byType(LoginPage), findsOneWidget);
        expect(disposed[0], isTrue);
        expect(repos.first.listCalls, 1);

        await tester.tap(
          find.byKey(const ValueKey<String>('login-tab-cookie')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey<String>('login-cookie-field')),
          'BDUSS=relogin',
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('login-cookie-submit')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(LoginPage), findsNothing);
        expect(repos.length, greaterThan(1));
        await goTo(tester, harness, '/offline');
        expect(find.text('重登后离线.iso'), findsOneWidget);
        expect(find.text('登出前离线.iso'), findsNothing);
        final FakeOfflineRepository activeRepo =
            harness.container.read(offlineRepositoryProvider)
                as FakeOfflineRepository;
        expect(activeRepo.tasks.single.displayName, '重登后离线.iso');
        expect(
          find.byKey(
            ValueKey<String>('offline-task-${activeRepo.tasks.single.taskId}'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('offline-task-60000')),
          findsNothing,
        );
        expect(repos.first.listCalls, 1);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
