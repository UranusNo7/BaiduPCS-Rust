import 'package:baidupcs_app/app/router.dart';
import 'package:baidupcs_app/core/utils/app_formatters.dart';
import 'package:baidupcs_app/data/core_events.dart';
import 'package:baidupcs_app/data/fake_auth_repository.dart';
import 'package:baidupcs_app/data/fake_core_events_source.dart';
import 'package:baidupcs_app/data/fake_transfer_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/features/auth/auth_controller.dart';
import 'package:baidupcs_app/features/auth/login_page.dart';
import 'package:baidupcs_app/features/transfers/transfer_jobs_controller.dart';
import 'package:baidupcs_app/features/transfers/transfers_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Ref;
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

const AuthUser _secondUser = AuthUser(
  uid: '200002',
  username: 'second_account',
  nickname: '二号账号',
);

TransferJob _job({
  required String id,
  TransferJobStatus status = TransferJobStatus.transferring,
  String? rawStatus,
  String? fileName,
  String shareUrl = 'https://pan.baidu.com/s/1demoTransfer',
  String savePath = '/我的资源/接收',
  String? error,
  int transferred = 0,
  int total = 0,
  List<String> downloadTaskIds = const <String>[],
  List<String> failedDownloadIds = const <String>[],
  List<String> completedDownloadIds = const <String>[],
  List<SharePreviewItem>? files,
  int? createdAt = 1797472800,
  bool autoDownload = false,
}) {
  return TransferJob(
    id: id,
    shareUrl: shareUrl,
    savePath: savePath,
    status: status,
    rawStatus: rawStatus ?? status.wireValue,
    autoDownload: autoDownload,
    error: error,
    fileName: fileName,
    transferredCount: transferred,
    totalCount: total,
    downloadTaskIds: downloadTaskIds,
    failedDownloadIds: failedDownloadIds,
    completedDownloadIds: completedDownloadIds,
    files:
        files ??
        <SharePreviewItem>[
          SharePreviewItem(
            fsId: 601,
            isDir: false,
            path: '/共享资料/示例文件 1.pdf',
            size: 1048576,
            name: '示例文件 1.pdf',
          ),
        ],
    createdAtSeconds: createdAt,
    updatedAtSeconds: createdAt,
    ownerUid: 10001,
  );
}

CoreEvent _event({
  int seq = 1,
  required String category,
  required String eventType,
  String taskId = '',
}) {
  return CoreEvent(
    seq: seq,
    category: category,
    eventType: eventType,
    taskId: taskId,
    isActive: true,
    payloadJson: '{}',
  );
}

Future<AppHarness> _openJobs(
  WidgetTester tester,
  FakeTransferRepository repo, {
  Size size = const Size(1440, 1100),
  FakeCoreEventsSource? source,
  String location = '/transfers/transfer',
}) async {
  final AppHarness harness = await pumpTestApp(
    tester,
    size: size,
    overrides: <Override>[
      transferRepositoryProvider.overrideWithValue(repo),
      if (source != null) coreEventsSourceProvider.overrideWithValue(source),
    ],
  );
  await goTo(tester, harness, location);
  return harness;
}

Finder _card(String id) =>
    find.byKey(ValueKey<String>('transfer-job-card-$id'));

String _textOfKey(WidgetTester tester, String key) {
  return tester.widget<Text>(find.byKey(ValueKey<String>(key))).data ?? '';
}

String _statusText(WidgetTester tester, String id) {
  final Finder text = find.descendant(
    of: find.byKey(ValueKey<String>('transfer-job-status-$id')),
    matching: find.byType(Text),
  );
  return tester.widget<Text>(text.first).data ?? '';
}

bool _enabled(WidgetTester tester, String key) {
  final Widget widget = tester.widget(find.byKey(ValueKey<String>(key)));
  if (widget is TextButton) return widget.onPressed != null;
  if (widget is OutlinedButton) return widget.onPressed != null;
  if (widget is FilledButton) return widget.onPressed != null;
  if (widget is IconButton) return widget.onPressed != null;
  throw StateError('unsupported $widget');
}

Future<void> _scrollToJob(WidgetTester tester, String id) async {
  final Finder target = _card(id);
  if (target.evaluate().isNotEmpty) {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    return;
  }
  final Finder scrollable = find.descendant(
    of: find.byKey(const ValueKey<String>('transfer-jobs-list')),
    matching: find.byType(Scrollable),
  );
  await tester.scrollUntilVisible(target, 280, scrollable: scrollable.first);
  await tester.pumpAndSettle();
}

void main() {
  group('Transfer tab routing & states', () {
    testWidgets(
      'third tab routes and aliases work; transfer tab renders with count, old download/upload tabs still work',
      (tester) async {
        final FakeTransferRepository repo = FakeTransferRepository(
          initialJobs: <TransferJob>[
            _job(
              id: 'job-a',
              status: TransferJobStatus.transferring,
              total: 2,
              transferred: 1,
            ),
            _job(
              id: 'job-b',
              status: TransferJobStatus.transferred,
              total: 1,
              transferred: 1,
            ),
          ],
        );
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1000),
          overrides: <Override>[
            transferRepositoryProvider.overrideWithValue(repo),
          ],
        );
        await goTo(tester, harness, '/transfers');
        expect(
          tester.widget<TransfersPage>(find.byType(TransfersPage)).tab,
          TransferTab.downloads,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-tab-downloads')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-tab-uploads')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-tab-transfer')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-task-dl-1')),
          findsOneWidget,
        );

        // Singular aliases canonicalize to the same download/upload pages.
        await goTo(tester, harness, '/transfers/download');
        expect(
          harness.container.read(routerProvider).state.uri.path,
          '/transfers/downloads',
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-task-dl-1')),
          findsOneWidget,
        );
        await goTo(tester, harness, '/transfers/upload');
        expect(
          harness.container.read(routerProvider).state.uri.path,
          '/transfers/uploads',
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-task-up-1')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-tab-uploads')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey<String>('transfer-tab-transfer')),
        );
        await tester.pumpAndSettle();
        expect(
          harness.container.read(routerProvider).state.uri.path,
          '/transfers/transfer',
        );
        expect(
          tester.widget<TransfersPage>(find.byType(TransfersPage)).tab,
          TransferTab.transfer,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-jobs-list')),
          findsOneWidget,
        );
        expect(_card('job-a'), findsOneWidget);
        expect(_card('job-b'), findsOneWidget);
        expect(_textOfKey(tester, 'transfer-jobs-count'), '共 2 个转存任务');
        expect(_statusText(tester, 'job-a'), '转存中');
        expect(_statusText(tester, 'job-b'), '已转存');
        // Transfer tab has no upload cleanup actions or queue overview.
        expect(
          find.byKey(const ValueKey<String>('upload-clear-completed-button')),
          findsNothing,
        );
        expect(find.text('队列概览'), findsNothing);
        // Unknown tab still falls back to downloads.
        await goTo(tester, harness, '/transfers/nope');
        expect(
          harness.container.read(routerProvider).state.uri.path,
          '/transfers/downloads',
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-task-dl-1')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('empty transfer tab guides to Files and refresh works', (
      tester,
    ) async {
      final FakeTransferRepository repo = FakeTransferRepository(
        initialJobs: const <TransferJob>[],
      );
      final AppHarness harness = await _openJobs(tester, repo);
      expect(repo.listCalls, 1);
      expect(
        find.byKey(const ValueKey<String>('transfer-jobs-empty-state')),
        findsOneWidget,
      );
      expect(find.text('暂无转存任务'), findsOneWidget);
      expect(find.textContaining('在文件页点击「转存」'), findsOneWidget);
      expect(_textOfKey(tester, 'transfer-jobs-count'), '共 0 个转存任务');
      final Finder refresh = find.byKey(
        const ValueKey<String>('transfer-jobs-refresh-button'),
      );
      expect(_enabled(tester, 'transfer-jobs-refresh-button'), isTrue);
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(repo.listCalls, 2);
      expect(
        find.byKey(const ValueKey<String>('transfer-jobs-empty-state')),
        findsOneWidget,
      );
      await tester.tap(find.text('去文件页转存'));
      await tester.pumpAndSettle();
      expect(harness.container.read(routerProvider).state.uri.path, '/files');
      expect(
        find.byKey(const ValueKey<String>('file-row-folder-resources')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'initial loading shows skeleton, load failure shows Core message + retry, retry restores list',
      (tester) async {
        final FakeTransferRepository repo = FakeTransferRepository(
          initialJobs: <TransferJob>[
            _job(id: 'job-load', total: 2, transferred: 1),
          ],
        );
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1000),
          overrides: <Override>[
            transferRepositoryProvider.overrideWithValue(repo),
          ],
        );
        repo.latency = const Duration(milliseconds: 100);
        harness.container.read(routerProvider).go('/transfers/transfer');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1));
        expect(
          find.byKey(const ValueKey<String>('transfer-jobs-skeleton')),
          findsOneWidget,
        );
        expect(_card('job-load'), findsNothing);
        expect(_enabled(tester, 'transfer-jobs-refresh-button'), isFalse);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();
        expect(repo.listCalls, 1);
        expect(
          find.byKey(const ValueKey<String>('transfer-jobs-skeleton')),
          findsNothing,
        );
        expect(_card('job-load'), findsOneWidget);

        repo
          ..latency = Duration.zero
          ..listError = const CoreException(
            code: 'internal',
            message: '读取转存任务失败: 转存管理器未初始化',
            retryable: true,
          );
        harness.container.invalidate(transferJobsProvider);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('transfer-jobs-error')),
          findsOneWidget,
        );
        expect(find.text('转存任务加载失败'), findsOneWidget);
        expect(find.text('读取转存任务失败: 转存管理器未初始化'), findsOneWidget);
        expect(find.text('重试'), findsOneWidget);
        expect(_card('job-load'), findsNothing);
        expect(_enabled(tester, 'transfer-jobs-refresh-button'), isFalse);

        repo
          ..listError = null
          ..latency = const Duration(milliseconds: 80)
          ..replaceJobs(<TransferJob>[
            _job(
              id: 'job-retry',
              status: TransferJobStatus.completed,
              total: 1,
              transferred: 1,
            ),
          ]);
        await tester.tap(find.text('重试'));
        await tester.pump();
        expect(
          find.byKey(const ValueKey<String>('transfer-jobs-skeleton')),
          findsOneWidget,
        );
        await tester.pump(const Duration(milliseconds: 80));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('transfer-jobs-error')),
          findsNothing,
        );
        expect(_card('job-retry'), findsOneWidget);
        expect(repo.listCalls, 3);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'cards render names, statuses, progress/percent, saved path, errors, created time, download hints and correct actions',
      (tester) async {
        final FakeTransferRepository repo = FakeTransferRepository(
          initialJobs: <TransferJob>[
            _job(
              id: 'job-progress',
              status: TransferJobStatus.transferring,
              savePath: '/工作文档/接收',
              total: 5,
              transferred: 2,
            ),
            _job(
              id: 'job-failed',
              status: TransferJobStatus.transferFailed,
              error: '转存失败: 分享已失效',
              total: 0,
              files: <SharePreviewItem>[
                const SharePreviewItem(
                  fsId: 1,
                  isDir: false,
                  path: '/a.pdf',
                  size: 100,
                  name: 'a.pdf',
                ),
                const SharePreviewItem(
                  fsId: 2,
                  isDir: false,
                  path: '/b.pdf',
                  size: 100,
                  name: 'b.pdf',
                ),
              ],
            ),
            _job(
              id: 'job-download-failed',
              status: TransferJobStatus.downloadFailed,
              error: '下载失败: 下载链接已过期，请重试',
              total: 2,
              transferred: 2,
              downloadTaskIds: const <String>['dl-derived-1', 'dl-derived-2'],
              failedDownloadIds: const <String>['dl-derived-2'],
              completedDownloadIds: const <String>['dl-derived-1'],
            ),
            _job(
              id: 'job-transferred',
              status: TransferJobStatus.transferred,
              fileName: '2027 产品路线图.pptx',
              autoDownload: false,
              total: 4,
              transferred: 4,
            ),
            _job(
              id: 'job-unknown',
              status: TransferJobStatus.unknown,
              rawStatus: 'future_state',
              total: 0,
            ),
          ],
        );
        await _openJobs(tester, repo, size: const Size(1440, 1400));
        expect(
          _textOfKey(tester, 'transfer-job-name-job-progress'),
          '示例文件 1.pdf',
        );
        expect(
          _textOfKey(tester, 'transfer-job-save-path-job-progress'),
          '保存至 · /工作文档/接收',
        );
        expect(_statusText(tester, 'job-progress'), '转存中');
        expect(_textOfKey(tester, 'transfer-job-percent-job-progress'), '40%');
        expect(
          _textOfKey(tester, 'transfer-job-progress-job-progress'),
          '已转存 2/5 个文件',
        );
        expect(
          _textOfKey(tester, 'transfer-job-created-job-progress'),
          '创建于 ${AppFormatters.shortDateTime(DateTime.fromMillisecondsSinceEpoch(1797472800 * 1000))}',
        );
        expect(
          find.byKey(
            const ValueKey<String>('transfer-job-cancel-job-progress'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(
            const ValueKey<String>('transfer-job-delete-job-progress'),
          ),
          findsNothing,
        );

        await _scrollToJob(tester, 'job-failed');
        expect(_statusText(tester, 'job-failed'), '转存失败');
        expect(
          _textOfKey(tester, 'transfer-job-error-text-job-failed'),
          '转存失败: 分享已失效',
        );
        expect(
          _textOfKey(tester, 'transfer-job-progress-job-failed'),
          '共 2 个文件',
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-job-percent-job-failed')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-job-delete-job-failed')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-job-cancel-job-failed')),
          findsNothing,
        );

        await _scrollToJob(tester, 'job-download-failed');
        expect(_statusText(tester, 'job-download-failed'), '下载失败');
        expect(
          _textOfKey(tester, 'transfer-job-percent-job-download-failed'),
          '100%',
        );
        expect(
          _textOfKey(tester, 'transfer-job-download-hint-job-download-failed'),
          '同时下载 2 项',
        );
        expect(
          _textOfKey(
            tester,
            'transfer-job-failed-downloads-job-download-failed',
          ),
          '下载失败 1 项',
        );
        expect(
          _textOfKey(tester, 'transfer-job-error-text-job-download-failed'),
          contains('下载链接已过期'),
        );
        expect(
          find.byKey(
            const ValueKey<String>('transfer-job-delete-job-download-failed'),
          ),
          findsOneWidget,
        );

        await _scrollToJob(tester, 'job-transferred');
        expect(_statusText(tester, 'job-transferred'), '已转存');
        expect(
          _textOfKey(tester, 'transfer-job-name-job-transferred'),
          '2027 产品路线图.pptx',
        );
        expect(
          _textOfKey(tester, 'transfer-job-percent-job-transferred'),
          '100%',
        );
        expect(
          find.byKey(
            const ValueKey<String>('transfer-job-delete-job-transferred'),
          ),
          findsOneWidget,
        );

        await _scrollToJob(tester, 'job-unknown');
        expect(_statusText(tester, 'job-unknown'), '未知状态（future_state）');
        expect(
          find.byKey(const ValueKey<String>('transfer-job-delete-job-unknown')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('every known status renders its localised label', (
      tester,
    ) async {
      final List<(String, TransferJobStatus, String)> cases =
          <(String, TransferJobStatus, String)>[
            ('s-queued', TransferJobStatus.queued, '排队中'),
            ('s-checking', TransferJobStatus.checkingShare, '解析分享中'),
            ('s-transferring', TransferJobStatus.transferring, '转存中'),
            ('s-transfer-failed', TransferJobStatus.transferFailed, '转存失败'),
            ('s-transferred', TransferJobStatus.transferred, '已转存'),
            ('s-downloading', TransferJobStatus.downloading, '下载中'),
            ('s-download-failed', TransferJobStatus.downloadFailed, '下载失败'),
            ('s-cleaning', TransferJobStatus.cleaning, '清理中'),
            ('s-completed', TransferJobStatus.completed, '已完成'),
            ('s-unknown', TransferJobStatus.unknown, '未知状态'),
          ];
      final FakeTransferRepository repo = FakeTransferRepository(
        initialJobs: <TransferJob>[
          for (final (String id, TransferJobStatus status, String _) in cases)
            _job(id: id, status: status, rawStatus: status.wireValue, total: 0),
        ],
      );
      await _openJobs(tester, repo, size: const Size(1440, 900));
      for (final (String id, TransferJobStatus _, String label) in cases) {
        await _scrollToJob(tester, id);
        expect(_statusText(tester, id), label, reason: id);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'refresh button shows pending/prevents duplicates, failure keeps old list + SnackBar, success updates; pull-to-refresh also works',
      (tester) async {
        final FakeTransferRepository repo = FakeTransferRepository(
          initialJobs: <TransferJob>[
            _job(id: 'job-old', total: 2, transferred: 1),
          ],
        );
        await _openJobs(tester, repo);
        expect(repo.listCalls, 1);
        final Finder refresh = find.byKey(
          const ValueKey<String>('transfer-jobs-refresh-button'),
        );
        repo
          ..latency = const Duration(milliseconds: 80)
          ..replaceJobs(<TransferJob>[
            _job(
              id: 'job-new',
              status: TransferJobStatus.completed,
              total: 1,
              transferred: 1,
            ),
          ]);
        await tester.tap(refresh);
        await tester.pump();
        expect(repo.listCalls, 2);
        expect(_enabled(tester, 'transfer-jobs-refresh-button'), isFalse);
        expect(
          find.descendant(
            of: refresh,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        // Old data stays rendered while refreshing (no skeleton).
        expect(_card('job-old'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('transfer-jobs-skeleton')),
          findsNothing,
        );
        await tester.tap(refresh, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 20));
        expect(repo.listCalls, 2);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pumpAndSettle();
        expect(_card('job-new'), findsOneWidget);
        expect(_card('job-old'), findsNothing);
        expect(_enabled(tester, 'transfer-jobs-refresh-button'), isTrue);

        repo.listError = const CoreException(
          code: 'internal',
          message: '刷新转存任务失败: 转存管理器未初始化',
          retryable: true,
        );
        await tester.tap(refresh);
        await tester.pumpAndSettle();
        expect(repo.listCalls, 3);
        expect(find.text('刷新转存任务失败: 转存管理器未初始化'), findsOneWidget);
        expect(_card('job-new'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('transfer-jobs-error')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-jobs-skeleton')),
          findsNothing,
        );

        repo
          ..listError = null
          ..latency = Duration.zero
          ..replaceJobs(<TransferJob>[
            _job(
              id: 'job-pull',
              status: TransferJobStatus.transferred,
              total: 1,
              transferred: 1,
            ),
          ]);
        await tester.drag(
          find.byKey(const ValueKey<String>('transfer-jobs-list')),
          const Offset(0, 350),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(repo.listCalls, 4);
        expect(_card('job-pull'), findsOneWidget);
        expect(_card('job-new'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Transfer job actions', () {
    testWidgets(
      'cancel asks confirm, dismiss keeps; confirm shows loading/prevents duplicates, calls cancel, refreshes to failed state; failure keeps active card and shows Core message',
      (tester) async {
        final FakeTransferRepository repo = FakeTransferRepository(
          initialJobs: <TransferJob>[
            _job(
              id: 'job-a',
              status: TransferJobStatus.transferring,
              total: 3,
              transferred: 1,
            ),
            _job(id: 'job-b', status: TransferJobStatus.queued, total: 2),
          ],
        );
        await _openJobs(tester, repo);
        expect(_statusText(tester, 'job-a'), '转存中');
        await tester.tap(
          find.byKey(const ValueKey<String>('transfer-job-cancel-job-a')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('transfer-job-cancel-dialog')),
          findsOneWidget,
        );
        expect(find.text('取消转存任务？'), findsOneWidget);
        expect(find.textContaining('已转存的内容不会被删除'), findsOneWidget);
        expect(find.text('保留任务'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey<String>('transfer-job-cancel-dismiss')),
        );
        await tester.pumpAndSettle();
        expect(repo.cancelCalls, 0);
        expect(_statusText(tester, 'job-a'), '转存中');

        repo.latency = const Duration(milliseconds: 80);
        final Finder cancelA = find.byKey(
          const ValueKey<String>('transfer-job-cancel-job-a'),
        );
        await tester.tap(cancelA);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('transfer-job-cancel-confirm')),
        );
        await tester.pump();
        expect(repo.cancelCalls, 1);
        expect(repo.cancelIds, <String>['job-a']);
        expect(tester.widget<TextButton>(cancelA).onPressed, isNull);
        expect(find.text('正在取消…'), findsOneWidget);
        expect(
          find.descendant(
            of: cancelA,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        await tester.tap(cancelA, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 20));
        expect(repo.cancelCalls, 1);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        await tester.pumpAndSettle();
        expect(repo.cancelCalls, 1);
        expect(find.text('已取消转存任务'), findsOneWidget);
        expect(_statusText(tester, 'job-a'), '转存失败');
        expect(_textOfKey(tester, 'transfer-job-error-text-job-a'), '用户取消');
        expect(
          find.byKey(const ValueKey<String>('transfer-job-cancel-job-a')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-job-delete-job-a')),
          findsOneWidget,
        );
        expect(repo.listCalls, 2);

        // Failure path: latency 0, CoreException keeps job-b active.
        repo
          ..latency = Duration.zero
          ..cancelError = const CoreException(
            code: 'transfer_failed',
            message: '取消转存失败: 任务状态已变化',
            retryable: false,
          );
        final Finder cancelB = find.byKey(
          const ValueKey<String>('transfer-job-cancel-job-b'),
        );
        await tester.tap(cancelB);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('transfer-job-cancel-confirm')),
        );
        await tester.pumpAndSettle();
        expect(repo.cancelCalls, 2);
        expect(find.text('取消转存失败: 任务状态已变化'), findsOneWidget);
        expect(_statusText(tester, 'job-b'), '排队中');
        expect(
          find.byKey(const ValueKey<String>('transfer-job-cancel-job-b')),
          findsOneWidget,
        );
        expect(tester.widget<TextButton>(cancelB).onPressed, isNotNull);
        expect(repo.listCalls, 2, reason: 'failed cancel does not refresh');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'delete asks confirm with record-only explanation, dismiss no call; confirm loading/prevents duplicates, calls delete, refreshes; failure keeps card + Core message',
      (tester) async {
        final FakeTransferRepository repo = FakeTransferRepository(
          initialJobs: <TransferJob>[
            _job(
              id: 'job-d',
              status: TransferJobStatus.transferred,
              fileName: '已转存路线图.pptx',
              total: 1,
              transferred: 1,
            ),
            _job(
              id: 'job-e',
              status: TransferJobStatus.completed,
              total: 1,
              transferred: 1,
            ),
          ],
        );
        await _openJobs(tester, repo);
        await tester.tap(
          find.byKey(const ValueKey<String>('transfer-job-delete-job-d')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('transfer-job-delete-dialog')),
          findsOneWidget,
        );
        expect(find.text('删除转存记录？'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(
              const ValueKey<String>('transfer-job-delete-dialog'),
            ),
            matching: find.textContaining('已转存路线图.pptx'),
          ),
          findsOneWidget,
        );
        expect(find.textContaining('不会删除已转存到网盘的文件'), findsOneWidget);
        expect(find.textContaining('不会删除本地已下载的文件'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey<String>('transfer-job-delete-dismiss')),
        );
        await tester.pumpAndSettle();
        expect(repo.deleteCalls, 0);
        expect(_card('job-d'), findsOneWidget);

        repo.latency = const Duration(milliseconds: 80);
        final Finder deleteD = find.byKey(
          const ValueKey<String>('transfer-job-delete-job-d'),
        );
        await tester.tap(deleteD);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('transfer-job-delete-confirm')),
        );
        await tester.pump();
        expect(repo.deleteCalls, 1);
        expect(repo.deleteIds, <String>['job-d']);
        expect(tester.widget<TextButton>(deleteD).onPressed, isNull);
        expect(find.text('正在删除…'), findsOneWidget);
        expect(
          find.descendant(
            of: deleteD,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        await tester.tap(deleteD, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 20));
        expect(repo.deleteCalls, 1);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        await tester.pumpAndSettle();
        expect(repo.deleteCalls, 1);
        expect(find.text('已删除转存记录'), findsOneWidget);
        expect(_card('job-d'), findsNothing);
        expect(_card('job-e'), findsOneWidget);
        expect(repo.listCalls, 2);

        repo
          ..latency = Duration.zero
          ..deleteError = const CoreException(
            code: 'not_found',
            message: '删除转存记录失败: 任务不存在',
            retryable: false,
          );
        final Finder deleteE = find.byKey(
          const ValueKey<String>('transfer-job-delete-job-e'),
        );
        await tester.tap(deleteE);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('transfer-job-delete-confirm')),
        );
        await tester.pumpAndSettle();
        expect(repo.deleteCalls, 2);
        expect(find.text('删除转存记录失败: 任务不存在'), findsOneWidget);
        expect(_card('job-e'), findsOneWidget);
        expect(tester.widget<TextButton>(deleteE).onPressed, isNotNull);
        expect(repo.listCalls, 2);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Transfer job event-driven silent refresh', () {
    testWidgets(
      'transfer events coalesce in a 400ms window into one silent refresh without skeleton; non-transfer/heartbeat ignored; failure keeps list',
      (tester) async {
        final FakeTransferRepository repo = FakeTransferRepository(
          initialJobs: <TransferJob>[
            _job(id: 'job-ev', total: 5, transferred: 1),
          ],
        );
        final FakeCoreEventsSource source = FakeCoreEventsSource();
        addTearDown(source.dispose);
        await _openJobs(tester, repo, source: source);
        expect(source.isSubscribed, isTrue);
        expect(repo.listCalls, 1);
        expect(
          _textOfKey(tester, 'transfer-job-progress-job-ev'),
          '已转存 1/5 个文件',
        );

        repo.replaceJobs(<TransferJob>[
          _job(id: 'job-ev', total: 5, transferred: 3),
        ]);
        source.emit(
          _event(
            seq: 1,
            category: 'transfer',
            eventType: 'progress',
            taskId: 'job-ev',
          ),
        );
        await tester.pump();
        expect(repo.listCalls, 1, reason: 'waiting for fixed window');
        await tester.pump(const Duration(milliseconds: 100));
        source.emit(
          _event(
            seq: 2,
            category: 'transfer',
            eventType: 'status_changed',
            taskId: 'job-ev',
          ),
        );
        await tester.pump(const Duration(milliseconds: 299));
        expect(repo.listCalls, 1);
        await tester.pump(const Duration(milliseconds: 1));
        await tester.pump();
        expect(
          repo.listCalls,
          2,
          reason: 'fixed 400ms window from first event, merged both',
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-jobs-skeleton')),
          findsNothing,
        );
        expect(_card('job-ev'), findsOneWidget);
        expect(
          _textOfKey(tester, 'transfer-job-progress-job-ev'),
          '已转存 3/5 个文件',
        );
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        expect(
          repo.listCalls,
          2,
          reason: 'no second refresh for merged events',
        );

        // Other categories and heartbeat are ignored.
        source.emit(_event(seq: 3, category: 'upload', eventType: 'progress'));
        source.emit(_event(seq: 4, category: 'core', eventType: 'heartbeat'));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        expect(repo.listCalls, 2);

        // Silent refresh failure: old card remains, no skeleton/error state.
        repo
          ..listError = const CoreException(code: 'internal', message: '静默刷新失败')
          ..replaceJobs(<TransferJob>[
            _job(id: 'job-ev', total: 5, transferred: 4),
          ]);
        source.emit(
          _event(
            seq: 5,
            category: 'transfer',
            eventType: 'progress',
            taskId: 'job-ev',
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        expect(repo.listCalls, 3);
        expect(_card('job-ev'), findsOneWidget);
        expect(
          _textOfKey(tester, 'transfer-job-progress-job-ev'),
          '已转存 3/5 个文件',
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-jobs-skeleton')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-jobs-error')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'lagged and resync events refresh immediately and cancel pending window; resync works after silent failure',
      (tester) async {
        final FakeTransferRepository repo = FakeTransferRepository(
          initialJobs: <TransferJob>[
            _job(id: 'job-lag', total: 3, transferred: 1),
          ],
        );
        final FakeCoreEventsSource source = FakeCoreEventsSource();
        addTearDown(source.dispose);
        await _openJobs(tester, repo, source: source);
        expect(repo.listCalls, 1);

        repo.replaceJobs(<TransferJob>[
          _job(id: 'job-lag', total: 3, transferred: 2),
        ]);
        source.emit(
          _event(
            seq: 1,
            category: 'transfer',
            eventType: 'progress',
            taskId: 'job-lag',
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(repo.listCalls, 1);
        source.emit(_event(seq: 2, category: 'core', eventType: 'lagged'));
        await tester.pump(const Duration(milliseconds: 1));
        await tester.pump();
        expect(
          repo.listCalls,
          2,
          reason: 'lagged refreshed without waiting for 400ms',
        );
        expect(
          _textOfKey(tester, 'transfer-job-progress-job-lag'),
          '已转存 2/3 个文件',
        );
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        expect(
          repo.listCalls,
          2,
          reason: 'pending transfer window was cancelled by lagged',
        );

        // Silent failure then resync recovers immediately.
        repo.listError = const CoreException(code: 'internal', message: '连接中断');
        source.emit(_event(seq: 3, category: 'core', eventType: 'resync'));
        await tester.pump(const Duration(milliseconds: 1));
        await tester.pump();
        expect(repo.listCalls, 3);
        expect(_card('job-lag'), findsOneWidget);
        expect(
          _textOfKey(tester, 'transfer-job-progress-job-lag'),
          '已转存 2/3 个文件',
        );
        repo
          ..listError = null
          ..replaceJobs(<TransferJob>[
            _job(
              id: 'job-lag',
              status: TransferJobStatus.completed,
              total: 3,
              transferred: 3,
            ),
          ]);
        source.emit(_event(seq: 4, category: 'core', eventType: 'resync'));
        await tester.pump(const Duration(milliseconds: 1));
        await tester.pump();
        expect(repo.listCalls, 4);
        expect(_statusText(tester, 'job-lag'), '已完成');
        expect(
          find.byKey(const ValueKey<String>('transfer-jobs-skeleton')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Transfer jobs layout & account isolation', () {
    testWidgets(
      'phone 400x860 transfer tab fits with long names/paths/errors, dialogs do not overflow and actions remain reachable',
      (tester) async {
        final FakeTransferRepository repo = FakeTransferRepository(
          initialJobs: <TransferJob>[
            _job(
              id: 'phone-active',
              status: TransferJobStatus.transferring,
              fileName: '一个名字特别长的正在转存的文件名称用于验证手机布局不会溢出.pdf',
              savePath: '/一个名字特别长的目标目录/另一个很长的子目录/最终的保存位置',
              total: 120,
              transferred: 45,
            ),
            _job(
              id: 'phone-failed',
              status: TransferJobStatus.transferFailed,
              fileName: '失败任务',
              error:
                  '转存失败: 这是一个非常长的错误消息，用于验证手机上的错误区域会自动换行而不会导致布局溢出，请检查分享链接是否仍然有效',
              total: 0,
            ),
          ],
        );
        await _openJobs(tester, repo, size: const Size(400, 860));
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey<String>('transfer-tab-transfer')),
          findsOneWidget,
        );
        expect(_card('phone-active'), findsOneWidget);
        expect(_textOfKey(tester, 'transfer-job-percent-phone-active'), '38%');
        expect(find.byType(NavigationBar), findsOneWidget);
        expect(_enabled(tester, 'transfer-jobs-refresh-button'), isTrue);
        expect(
          tester.widget(
            find.byKey(const ValueKey<String>('transfer-jobs-refresh-button')),
          ),
          isA<IconButton>(),
        );
        final Finder cancelButton = find.byKey(
          const ValueKey<String>('transfer-job-cancel-phone-active'),
        );
        await tester.ensureVisible(cancelButton);
        await tester.pumpAndSettle();
        await tester.tap(cancelButton);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey<String>('transfer-job-cancel-dialog')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('transfer-job-cancel-dismiss')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await _scrollToJob(tester, 'phone-failed');
        expect(tester.takeException(), isNull);
        expect(_statusText(tester, 'phone-failed'), '转存失败');
        final Finder deleteButton = find.byKey(
          const ValueKey<String>('transfer-job-delete-phone-failed'),
        );
        await tester.ensureVisible(deleteButton);
        await tester.tap(deleteButton);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey<String>('transfer-job-delete-dialog')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('transfer-job-delete-dismiss')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'switching accounts invalidates/disposes transfer repository + jobs and shows only new account jobs',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          additionalAccounts: const <AuthUser>[_secondUser],
        );
        final List<FakeTransferRepository> repos = <FakeTransferRepository>[];
        final List<bool> disposed = <bool>[];
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1000),
          overrides: <Override>[
            authRepositoryProvider.overrideWithValue(auth),
            transferRepositoryProvider.overrideWith((Ref ref) {
              final int index = repos.length;
              final FakeTransferRepository repo = FakeTransferRepository(
                initialJobs: <TransferJob>[
                  _job(
                    id: 'account-job-$index',
                    fileName: index == 0 ? '旧账号转存任务.pdf' : '新账号转存任务.pdf',
                    total: 1,
                    transferred: 1,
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
        await goTo(tester, harness, '/transfers/transfer');
        expect(find.text('旧账号转存任务.pdf'), findsOneWidget);
        expect(find.text('新账号转存任务.pdf'), findsNothing);
        expect(repos, hasLength(1));
        expect(repos.first.listCalls, 1);
        expect(disposed.first, isFalse);
        expect(tester.takeException(), isNull);

        await tester.tap(
          find.byKey(const ValueKey<String>('sidebar-account-card')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('account-switch-button-200002')),
        );
        await tester.pumpAndSettle();
        expect(harness.container.read(authUserProvider)?.uid, '200002');
        expect(disposed.first, isTrue);
        expect(repos.length, greaterThanOrEqualTo(2));
        expect(find.text('旧账号转存任务.pdf'), findsNothing);
        await goTo(tester, harness, '/transfers/transfer');
        expect(find.text('新账号转存任务.pdf'), findsOneWidget);
        expect(find.text('旧账号转存任务.pdf'), findsNothing);
        final FakeTransferRepository active =
            harness.container.read(transferRepositoryProvider)
                as FakeTransferRepository;
        expect(active, isNot(same(repos.first)));
        expect(_card(active.jobs.single.id), findsOneWidget);
        expect(
          repos.first.listCalls,
          1,
          reason: 'old repo is not reused after switch',
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'logout and re-login dispose transfer jobs and reload fresh data for the new session',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          cookieUser: demoAuthUser,
        );
        final List<FakeTransferRepository> repos = <FakeTransferRepository>[];
        final List<bool> disposed = <bool>[];
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1000),
          overrides: <Override>[
            authRepositoryProvider.overrideWithValue(auth),
            transferRepositoryProvider.overrideWith((Ref ref) {
              final int index = repos.length;
              final FakeTransferRepository repo = FakeTransferRepository(
                initialJobs: <TransferJob>[
                  _job(
                    id: 'logout-job-$index',
                    fileName: index == 0 ? '登出前转存.pdf' : '重登后转存.pdf',
                    total: 1,
                    transferred: 1,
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
        await goTo(tester, harness, '/transfers/transfer');
        expect(find.text('登出前转存.pdf'), findsOneWidget);
        expect(repos, hasLength(1));
        await harness.container.read(authControllerProvider.notifier).logout();
        await tester.pumpAndSettle();
        expect(find.byType(LoginPage), findsOneWidget);
        expect(disposed.first, isTrue);
        await tester.tap(
          find.byKey(const ValueKey<String>('login-tab-cookie')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey<String>('login-cookie-field')),
          'BDUSS=relogin-transfer',
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('login-cookie-submit')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(LoginPage), findsNothing);
        expect(repos.length, greaterThan(1));
        await goTo(tester, harness, '/transfers/transfer');
        expect(find.text('重登后转存.pdf'), findsOneWidget);
        expect(find.text('登出前转存.pdf'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
