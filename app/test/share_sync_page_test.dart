import 'package:baidupcs_app/app/router.dart';
import 'package:baidupcs_app/core/utils/app_formatters.dart';
import 'package:baidupcs_app/data/fake_auth_repository.dart';
import 'package:baidupcs_app/data/fake_share_sync_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/features/auth/auth_controller.dart';
import 'package:baidupcs_app/features/auth/login_page.dart';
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

ShareSyncTarget _netdisk(String path) => ShareSyncTarget(
  kind: ShareSyncTargetKind.netdisk,
  rawKind: 'netdisk',
  remotePath: path,
);

ShareSyncTarget _local(
  String path, {
  ShareSyncLocalMode mode = ShareSyncLocalMode.shareDirect,
  String? rawMode,
}) => ShareSyncTarget(
  kind: ShareSyncTargetKind.local,
  rawKind: 'local',
  localPath: path,
  mode: mode,
  rawMode: rawMode ?? mode.wireValue,
);

ShareSyncSubscription _sub({
  String id = 'sub',
  String name = '测试订阅',
  String shareUrl = 'https://pan.baidu.com/s/1testSub',
  String? password,
  bool enabled = true,
  List<ShareSyncTarget>? targets,
  ShareSyncConflictStrategy conflict = ShareSyncConflictStrategy.versioned,
  String? rawConflict,
  bool deleteMissing = false,
  ShareSyncPollConfig poll = const ShareSyncPollConfig(),
  bool linkInvalid = false,
  String? linkInvalidReason,
  int consecutiveFailures = 0,
  List<String> includePaths = const <String>[],
  List<String> includePatterns = const <String>[],
  List<String> excludePatterns = const <String>[],
  List<String> excludePaths = const <String>[],
}) {
  return ShareSyncSubscription(
    id: id,
    ownerUid: 10001,
    name: name,
    shareUrl: shareUrl,
    password: password,
    includePaths: includePaths,
    includePatterns: includePatterns,
    excludePatterns: excludePatterns,
    excludePaths: excludePaths,
    targets: targets ?? <ShareSyncTarget>[_netdisk('/同步/测试')],
    conflictStrategy: conflict,
    rawConflictStrategy: rawConflict ?? conflict.wireValue,
    deleteMissing: deleteMissing,
    pollConfig: poll,
    enabled: enabled,
    consecutiveLinkFailures: consecutiveFailures,
    linkInvalid: linkInvalid,
    linkInvalidReason: linkInvalidReason,
    createdAt: DateTime.utc(2026, 12, 14, 8),
    updatedAt: DateTime.utc(2026, 12, 17, 22, 30),
    rawMap: <String, dynamic>{'id': id, 'name': name, 'enabled': enabled},
  );
}

ShareSyncRun _run({
  required String id,
  ShareSyncRunStatus status = ShareSyncRunStatus.completed,
  String? rawStatus,
  String? phase,
  String? error,
  DateTime? startedAt,
  DateTime? finishedAt,
  int total = 12,
  int added = 5,
  int modified = 3,
  int removed = 1,
  int unchanged = 0,
  int failed = 0,
  int skipped = 2,
  int overwritten = 1,
  int excluded = 1,
  bool excludedTruncated = false,
}) {
  return ShareSyncRun(
    id: id,
    startedAt: startedAt ?? DateTime.utc(2026, 12, 18, 1),
    finishedAt: finishedAt,
    status: status,
    rawStatus: rawStatus ?? status.wireValue,
    totalCount: total,
    addedCount: added,
    modifiedCount: modified,
    removedCount: removed,
    unchangedCount: unchanged,
    failedCount: failed,
    skippedCount: skipped,
    overwrittenCount: overwritten,
    excludedCount: excluded,
    excludedTruncated: excludedTruncated,
    error: error,
    phase: phase,
  );
}

ShareSyncRunItem _item({
  required int id,
  String path = '/动画/第01话.mp4',
  String action = 'added',
  String? rawAction,
  String target = 'netdisk:/同步/追番',
  String status = 'completed',
  String? rawStatus,
  String? transferTaskId,
  String? downloadTaskId,
  String? versionedOldPath,
  String? error,
  String? reason,
}) {
  return ShareSyncRunItem(
    id: id,
    path: path,
    action: ShareSyncAction.fromWire(rawAction ?? action),
    rawAction: rawAction ?? action,
    target: target,
    status: ShareSyncItemStatus.fromWire(rawStatus ?? status),
    rawStatus: rawStatus ?? status,
    transferTaskId: transferTaskId,
    downloadTaskId: downloadTaskId,
    versionedOldPath: versionedOldPath,
    error: error,
    reason: reason,
  );
}

ShareSyncSubtask _subtask({
  String taskId = 'task-1',
  String name = '下载 第03话.mp4',
  String kind = 'download',
  String status = 'downloading',
  int downloaded = 2 * 1024 * 1024,
  int total = 8 * 1024 * 1024,
  double progress = 25,
  int speed = 512 * 1024,
  int? etaSeconds = 12,
}) {
  return ShareSyncSubtask(
    taskId: taskId,
    name: name,
    kind: kind,
    status: status,
    downloaded: downloaded,
    total: total,
    progress: progress,
    speed: speed,
    etaSeconds: etaSeconds,
    parentTaskId: 'ut-active',
    ownerUid: 10001,
  );
}

Future<AppHarness> _open(
  WidgetTester tester,
  FakeShareSyncRepository repo, {
  Size size = const Size(1440, 1400),
  bool settle = true,
}) async {
  // Unmount any previous app tree so a second repo in the same test starts
  // with fresh page state/providers instead of reusing expanded subscriptions.
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  final AppHarness harness = await pumpTestApp(
    tester,
    size: size,
    settle: settle,
    overrides: <Override>[shareSyncRepositoryProvider.overrideWithValue(repo)],
  );
  await goTo(tester, harness, '/share-sync');
  return harness;
}

Finder _key(String key) => find.byKey(ValueKey<String>(key));

String _textOfKey(WidgetTester tester, String key) {
  return tester.widget<Text>(_key(key)).data ?? '';
}

bool _enabled(WidgetTester tester, String key) {
  final Widget widget = tester.widget(_key(key));
  if (widget is TextButton) return widget.onPressed != null;
  if (widget is OutlinedButton) return widget.onPressed != null;
  if (widget is FilledButton) return widget.onPressed != null;
  if (widget is IconButton) return widget.onPressed != null;
  if (widget is Switch) return widget.onChanged != null;
  throw StateError('unsupported widget $widget for $key');
}

Future<void> _tapKey(
  WidgetTester tester,
  String key, {
  bool warnIfMissed = true,
}) async {
  final Finder finder = _key(key);
  final Iterable<Element> elements = finder.evaluate();
  if (elements.isNotEmpty) {
    // Center the target in the scrollable dialog/list so the tap is not
    // clipped at the dialog header when the form grows taller.
    await Scrollable.ensureVisible(
      elements.single,
      alignment: 0.4,
      duration: Duration.zero,
    );
  } else {
    await tester.ensureVisible(finder);
  }
  await tester.pump();
  await tester.tap(finder, warnIfMissed: warnIfMissed);
}

Future<void> _tapAndSettle(WidgetTester tester, String key) async {
  await _tapKey(tester, key);
  await tester.pumpAndSettle();
}

String _buttonText(WidgetTester tester, String key) {
  final Finder text = find.descendant(
    of: _key(key),
    matching: find.byType(Text),
  );
  return tester.widget<Text>(text.first).data ?? '';
}

String _fieldText(WidgetTester tester, String key) {
  return tester.widget<TextField>(_key(key)).controller?.text ?? '';
}

String? _fieldError(WidgetTester tester, String key) {
  return tester.widget<TextField>(_key(key)).decoration?.errorText;
}

bool _chipSelected(WidgetTester tester, String key) {
  return tester.widget<ChoiceChip>(_key(key)).selected;
}

/// The overview sits at the top of the lazy ListView. After scrolling down to
/// expand a card/load more, jump back so the overview is mounted again.
Future<void> _scrollToTop(WidgetTester tester) async {
  final Finder scrollable = find.descendant(
    of: _key('share-sync-list'),
    matching: find.byType(Scrollable),
  );
  tester.state<ScrollableState>(scrollable.first).position.jumpTo(0);
  await tester.pump();
}

class _PagedRunsFake extends FakeShareSyncRepository {
  _PagedRunsFake({required this.pages}) : super();

  final Map<int, List<ShareSyncRun>> pages;

  @override
  Future<List<ShareSyncRun>> listRuns(
    String id, {
    int page = 1,
    int pageSize = 10,
  }) async {
    listRunsCalls++;
    listRunsHistory.add((id: id, page: page, pageSize: pageSize));
    await Future<void>.delayed(latency);
    final Object? error = listRunsError;
    if (error != null) throw error;
    return pages[page] ?? const <ShareSyncRun>[];
  }
}

void main() {
  group('ShareSync page loading, overview & subscription cards', () {
    testWidgets(
      'initial loading shows skeletons and disabled header actions, then renders overview and all demo cards',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          latency: const Duration(milliseconds: 100),
        );
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1400),
          overrides: <Override>[
            shareSyncRepositoryProvider.overrideWithValue(repo),
          ],
        );
        harness.container.read(routerProvider).go('/share-sync');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1));
        expect(_key('share-sync-page'), findsOneWidget);
        expect(_key('share-sync-overview-skeleton'), findsOneWidget);
        expect(_key('share-sync-subscriptions-skeleton'), findsOneWidget);
        expect(_enabled(tester, 'share-sync-refresh-button'), isFalse);
        expect(_enabled(tester, 'share-sync-new-button'), isFalse);
        expect(
          tester.widget(_key('share-sync-refresh-button')),
          isA<OutlinedButton>(),
        );
        expect(
          tester.widget(_key('share-sync-new-button')),
          isA<FilledButton>(),
        );
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pumpAndSettle();
        expect(repo.listSubscriptionsCalls, 1);
        expect(_key('share-sync-overview-skeleton'), findsNothing);
        expect(_key('share-sync-subscriptions-skeleton'), findsNothing);
        expect(_key('share-sync-overview-panel'), findsOneWidget);
        expect(_textOfKey(tester, 'share-sync-overview-total'), '3');
        expect(_textOfKey(tester, 'share-sync-overview-enabled'), '2');
        expect(_textOfKey(tester, 'share-sync-overview-invalid'), '1');
        expect(_textOfKey(tester, 'share-sync-overview-running'), '0');
        expect(_textOfKey(tester, 'share-sync-overview-subtasks'), '0');
        expect(
          _textOfKey(tester, 'share-sync-subscriptions-title'),
          '分享同步订阅（3）',
        );
        expect(_key('share-sync-overview-note'), findsOneWidget);

        // Anime (netdisk, enabled, passcode set, versioned, interval).
        expect(
          _textOfKey(tester, 'share-sync-subscription-name-ss-anime'),
          '追番合集同步',
        );
        expect(
          _textOfKey(tester, 'share-sync-subscription-link-ss-anime'),
          'https://pan.baidu.com/s/1demoAnimeSync',
        );
        expect(_key('share-sync-password-badge-ss-anime'), findsOneWidget);
        expect(
          find.text('ab12'),
          findsNothing,
          reason: 'passcode is never shown in plaintext',
        );
        expect(_textOfKey(tester, 'share-sync-enabled-label-ss-anime'), '已启用');
        expect(
          _textOfKey(tester, 'share-sync-target-text-ss-anime-0'),
          '网盘 → /同步/追番',
        );
        expect(_key('share-sync-target-netdisk-ss-anime-0'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-conflict-text-ss-anime'),
          '冲突策略：版本化保留',
        );
        expect(
          _textOfKey(tester, 'share-sync-poll-summary-ss-anime'),
          '轮询：每 30 分钟',
        );
        expect(
          _textOfKey(tester, 'share-sync-rules-summary-ss-anime'),
          '包含规则 3 条 · 排除规则 4 条',
        );
        expect(_key('share-sync-delete-missing-ss-anime'), findsNothing);
        expect(_key('share-sync-link-warning-ss-anime'), findsNothing);
        expect(_key('share-sync-resume-ss-anime'), findsNothing);
        expect(_key('share-sync-updated-ss-anime'), findsOneWidget);
        expect(_key('share-sync-cancel-scan-ss-anime'), findsNothing);
        expect(
          tester
              .widget<Switch>(_key('share-sync-enabled-switch-ss-anime'))
              .value,
          isTrue,
        );

        // Local + netdisk targets, overwrite, daily schedule, rules.
        expect(
          _textOfKey(tester, 'share-sync-subscription-name-ss-local'),
          '设计素材到本地',
        );
        expect(_key('share-sync-password-badge-ss-local'), findsNothing);
        expect(
          _textOfKey(tester, 'share-sync-target-text-ss-local-0'),
          '网盘 → /同步/设计素材',
        );
        expect(
          _textOfKey(tester, 'share-sync-target-text-ss-local-1'),
          '本地 → D:/ShareSync/Design · 分享直下',
        );
        expect(_key('share-sync-target-local-ss-local-1'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-conflict-text-ss-local'),
          '冲突策略：覆盖',
        );
        expect(
          _textOfKey(tester, 'share-sync-poll-summary-ss-local'),
          '轮询：每天 03:30',
        );
        expect(
          _textOfKey(tester, 'share-sync-rules-summary-ss-local'),
          '包含规则 0 条 · 排除规则 2 条',
        );
        expect(_key('share-sync-delete-missing-ss-local'), findsNothing);

        // Invalid link, disabled, skip, delete-missing, resume available.
        expect(
          _textOfKey(tester, 'share-sync-subscription-name-ss-invalid'),
          '失效分享订阅',
        );
        expect(
          _textOfKey(tester, 'share-sync-enabled-label-ss-invalid'),
          '已停用',
        );
        expect(
          tester
              .widget<Switch>(_key('share-sync-enabled-switch-ss-invalid'))
              .value,
          isFalse,
        );
        expect(_key('share-sync-link-warning-ss-invalid'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-link-warning-text-ss-invalid'),
          '分享链接已失效或分享者已取消分享',
        );
        expect(
          _textOfKey(tester, 'share-sync-consecutive-failures-ss-invalid'),
          '连续失败 5 次',
        );
        expect(
          _textOfKey(tester, 'share-sync-target-text-ss-invalid-0'),
          '本地 → D:/ShareSync/Broken · 分享直下',
        );
        expect(
          _textOfKey(tester, 'share-sync-conflict-text-ss-invalid'),
          '冲突策略：跳过',
        );
        expect(
          _textOfKey(tester, 'share-sync-poll-summary-ss-invalid'),
          '轮询：已关闭',
        );
        expect(_key('share-sync-delete-missing-ss-invalid'), findsOneWidget);
        expect(_key('share-sync-resume-ss-invalid'), findsOneWidget);
        expect(_buttonText(tester, 'share-sync-resume-ss-invalid'), '恢复订阅');
        expect(_buttonText(tester, 'share-sync-trigger-ss-anime'), '立即同步');
        expect(_key('share-sync-trigger-ss-anime'), findsOneWidget);
        expect(_key('share-sync-delete-ss-anime'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'expanding loads runs and subtasks on demand; overview running/subtasks and cancel-scan update, subtask fields localized',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository();
        await _open(tester, repo);
        expect(repo.listRunsCalls, 0);
        expect(repo.listSubtasksCalls, 0);
        expect(_key('share-sync-history-section-ss-anime'), findsNothing);
        expect(_textOfKey(tester, 'share-sync-overview-running'), '0');
        expect(_textOfKey(tester, 'share-sync-overview-subtasks'), '0');
        expect(_key('share-sync-cancel-scan-ss-anime'), findsNothing);

        await tester.ensureVisible(_key('share-sync-toggle-runs-ss-anime'));
        await tester.pump();
        await tester.tap(_key('share-sync-toggle-runs-ss-anime'));
        await tester.pumpAndSettle();
        expect(repo.listRunsCalls, 1);
        expect(repo.listRunsHistory.single.page, 1);
        expect(repo.listRunsHistory.single.pageSize, 10);
        expect(repo.listSubtasksCalls, 1);
        expect(repo.listSubtasksIds, <String>[demoShareSyncAnimeId]);
        await _scrollToTop(tester);
        expect(_textOfKey(tester, 'share-sync-overview-running'), '1');
        expect(_textOfKey(tester, 'share-sync-overview-subtasks'), '2');
        expect(_key('share-sync-cancel-scan-ss-anime'), findsOneWidget);
        expect(
          _buttonText(tester, 'share-sync-toggle-runs-ss-anime'),
          '收起运行历史',
        );
        expect(_key('share-sync-subtasks-ss-anime'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-subtasks-title-ss-anime'),
          '活动子任务（2）',
        );
        expect(_key('share-sync-runs-section-ss-anime'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-runs-count-ss-anime'),
          '运行历史（已加载 3 条）',
        );

        // Active subtasks: download bytes/speed/ETA and transfer counts.
        expect(
          _textOfKey(tester, 'share-sync-subtask-name-sub-dl-anime-03'),
          '下载 第03话.mp4',
        );
        expect(
          _textOfKey(tester, 'share-sync-subtask-kind-sub-dl-anime-03'),
          '下载',
        );
        expect(
          _textOfKey(tester, 'share-sync-subtask-status-sub-dl-anime-03'),
          '下载中',
        );
        expect(
          _textOfKey(tester, 'share-sync-subtask-percent-sub-dl-anime-03'),
          '25%',
        );
        expect(
          _textOfKey(tester, 'share-sync-subtask-progress-sub-dl-anime-03'),
          '${AppFormatters.bytes(2 * 1024 * 1024)} / ${AppFormatters.bytes(8 * 1024 * 1024)}',
        );
        expect(
          _textOfKey(tester, 'share-sync-subtask-speed-sub-dl-anime-03'),
          '速度 ${AppFormatters.speed(512 * 1024)}',
        );
        expect(
          _textOfKey(tester, 'share-sync-subtask-eta-sub-dl-anime-03'),
          '预计剩余 12 秒',
        );
        expect(
          _textOfKey(tester, 'share-sync-subtask-kind-sub-ut-anime-04'),
          '转存',
        );
        expect(
          _textOfKey(tester, 'share-sync-subtask-status-sub-ut-anime-04'),
          '转存中',
        );
        expect(
          _textOfKey(tester, 'share-sync-subtask-progress-sub-ut-anime-04'),
          '1 / 3 项',
        );
        expect(
          _textOfKey(tester, 'share-sync-subtask-percent-sub-ut-anime-04'),
          '33%',
        );

        // Default runs: running (scanning) + completed + failed.
        expect(
          _textOfKey(tester, 'share-sync-run-status-run-anime-running'),
          '运行中',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-phase-run-anime-running'),
          '阶段：扫描中',
        );
        expect(_key('share-sync-run-finished-run-anime-running'), findsNothing);
        expect(
          _textOfKey(tester, 'share-sync-run-status-run-anime-completed'),
          '已完成',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-status-run-anime-failed'),
          '失败',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-started-run-anime-completed'),
          '开始于 ${AppFormatters.dateTime(DateTime.utc(2026, 12, 18, 1).toLocal())}',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-finished-run-anime-completed'),
          '结束于 ${AppFormatters.dateTime(DateTime.utc(2026, 12, 18, 1, 2).toLocal())}',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-total-run-anime-completed'),
          '总数 12',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-added-run-anime-completed'),
          '新增 5',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-modified-run-anime-completed'),
          '修改 3',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-removed-run-anime-completed'),
          '删除 1',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-unchanged-run-anime-completed'),
          '未变 0',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-failed-run-anime-completed'),
          '失败 0',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-skipped-run-anime-completed'),
          '跳过 2',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-overwritten-run-anime-completed'),
          '覆盖 1',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-excluded-run-anime-completed'),
          '排除 1',
        );
        expect(_key('share-sync-run-error-run-anime-failed'), findsOneWidget);
        expect(
          find.descendant(
            of: _key('share-sync-run-error-run-anime-failed'),
            matching: find.text('分享目录获取失败: 网络请求超时'),
          ),
          findsOneWidget,
        );

        // Expanding local adds its subtask count but no running run.
        await _tapAndSettle(tester, 'share-sync-toggle-runs-ss-local');
        await _scrollToTop(tester);
        expect(_textOfKey(tester, 'share-sync-overview-running'), '1');
        expect(_textOfKey(tester, 'share-sync-overview-subtasks'), '3');
        expect(
          _textOfKey(tester, 'share-sync-run-status-run-local-partial'),
          '部分完成（有失败）',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-status-run-local-cancelled'),
          '已取消',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-excluded-run-local-partial'),
          '排除 2（明细已截断）',
        );
        expect(_key('share-sync-cancel-scan-ss-local'), findsOneWidget);
        expect(
          _key('share-sync-subtask-percent-sub-dl-local-01'),
          findsOneWidget,
        );
        expect(
          _textOfKey(tester, 'share-sync-subtask-percent-sub-dl-local-01'),
          '25%',
        );

        // Invalid subscription: disabled, no subtasks; its interrupted/failed runs render.
        await _tapAndSettle(tester, 'share-sync-toggle-runs-ss-invalid');
        await _scrollToTop(tester);
        expect(_key('share-sync-subtasks-empty-ss-invalid'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-run-status-run-invalid-failed'),
          '失败',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-status-run-invalid-interrupted'),
          '已中断',
        );
        expect(_key('share-sync-cancel-scan-ss-invalid'), findsNothing);
        expect(_textOfKey(tester, 'share-sync-overview-running'), '1');
        expect(_textOfKey(tester, 'share-sync-overview-subtasks'), '3');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'all run statuses, phases, unknown enums, cron/interval poll summaries and target modes localize',
      (tester) async {
        final ShareSyncSubscription custom = _sub(
          id: 'sub-statuses',
          name: '状态与模式样例',
          conflict: ShareSyncConflictStrategy.unknown,
          rawConflict: 'future_strategy',
          deleteMissing: true,
          poll: const ShareSyncPollConfig(
            enabled: true,
            mode: ShareSyncPollMode.cron,
            rawMode: 'cron',
            cronExpr: '*/10 * * * *',
          ),
          linkInvalid: true,
          linkInvalidReason: '   ',
          targets: <ShareSyncTarget>[
            _local(
              'D:/TransferMode',
              mode: ShareSyncLocalMode.transferAndDownload,
            ),
            _local(
              'E:/RawMode',
              mode: ShareSyncLocalMode.unknown,
              rawMode: 'weird_mode',
            ),
            const ShareSyncTarget(
              kind: ShareSyncTargetKind.unknown,
              rawKind: 'ftp',
              remotePath: '/legacy',
            ),
          ],
        );
        final ShareSyncSubscription second = _sub(
          id: 'sub-statuses-2',
          name: '秒级轮询',
          conflict: ShareSyncConflictStrategy.skip,
          poll: const ShareSyncPollConfig(
            enabled: true,
            mode: ShareSyncPollMode.interval,
            rawMode: 'interval',
            intervalSecs: 90,
          ),
          targets: <ShareSyncTarget>[_netdisk('/x')],
        );
        final List<ShareSyncRun> runs = <ShareSyncRun>[
          _run(
            id: 'r-running',
            status: ShareSyncRunStatus.running,
            phase: 'diffing',
            finishedAt: null,
          ),
          _run(
            id: 'r-completed',
            status: ShareSyncRunStatus.completed,
            phase: 'executing',
            finishedAt: DateTime.utc(2026, 12, 18, 1, 2),
          ),
          _run(
            id: 'r-partial',
            status: ShareSyncRunStatus.completedWithErrors,
            finishedAt: DateTime.utc(2026, 12, 18, 1, 2),
          ),
          _run(
            id: 'r-failed',
            status: ShareSyncRunStatus.failed,
            finishedAt: DateTime.utc(2026, 12, 18, 1, 2),
            failed: 3,
          ),
          _run(
            id: 'r-interrupted',
            status: ShareSyncRunStatus.interrupted,
            finishedAt: DateTime.utc(2026, 12, 18, 1, 2),
          ),
          _run(
            id: 'r-cancelled',
            status: ShareSyncRunStatus.cancelled,
            finishedAt: DateTime.utc(2026, 12, 18, 1, 2),
          ),
          _run(
            id: 'r-unknown',
            status: ShareSyncRunStatus.unknown,
            rawStatus: 'mystery_status',
            phase: 'custom_phase',
            error: '  未知错误  ',
            finishedAt: DateTime.utc(2026, 12, 18, 1, 2),
          ),
        ];
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          initialSubscriptions: <ShareSyncSubscription>[custom, second],
          initialRuns: <String, List<ShareSyncRun>>{'sub-statuses': runs},
          initialItems: <String, List<ShareSyncRunItem>>{},
          initialSubtasks: <String, List<ShareSyncSubtask>>{},
        );
        await _open(tester, repo);
        expect(_key('share-sync-link-warning-sub-statuses'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-link-warning-text-sub-statuses'),
          '分享链接已失效，订阅轮询已暂停。请更新分享链接后恢复订阅。',
        );
        expect(
          _key('share-sync-consecutive-failures-sub-statuses'),
          findsNothing,
        );
        expect(
          _textOfKey(tester, 'share-sync-conflict-text-sub-statuses'),
          '冲突策略：未知策略（future_strategy）',
        );
        expect(
          _textOfKey(tester, 'share-sync-poll-summary-sub-statuses'),
          '轮询：Cron */10 * * * *',
        );
        expect(
          _textOfKey(tester, 'share-sync-target-text-sub-statuses-0'),
          '本地 → D:/TransferMode · 转存并下载',
        );
        expect(
          _textOfKey(tester, 'share-sync-target-text-sub-statuses-1'),
          '本地 → E:/RawMode · 未知模式（weird_mode）',
        );
        expect(
          _textOfKey(tester, 'share-sync-target-text-sub-statuses-2'),
          '未知目标（ftp）→ /legacy',
        );
        expect(
          _key('share-sync-target-unknown-sub-statuses-2'),
          findsOneWidget,
        );
        expect(_key('share-sync-delete-missing-sub-statuses'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-conflict-text-sub-statuses-2'),
          '冲突策略：跳过',
        );
        expect(
          _textOfKey(tester, 'share-sync-poll-summary-sub-statuses-2'),
          '轮询：每 90 秒',
        );
        // Link invalid with blank reason falls back to default text (above), resume visible.
        expect(_key('share-sync-resume-sub-statuses'), findsOneWidget);
        // Enabled label text uses "已启用"; just confirm both states exist.
        expect(
          _textOfKey(tester, 'share-sync-enabled-label-sub-statuses'),
          '已启用',
        );
        expect(_textOfKey(tester, 'share-sync-overview-invalid'), '1');
        expect(_textOfKey(tester, 'share-sync-overview-enabled'), '2');

        await _tapAndSettle(tester, 'share-sync-toggle-runs-sub-statuses');
        expect(_textOfKey(tester, 'share-sync-run-status-r-running'), '运行中');
        expect(
          _textOfKey(tester, 'share-sync-run-phase-r-running'),
          '阶段：计算差异中',
        );
        expect(_textOfKey(tester, 'share-sync-run-status-r-completed'), '已完成');
        expect(
          _textOfKey(tester, 'share-sync-run-phase-r-completed'),
          '阶段：执行中',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-status-r-partial'),
          '部分完成（有失败）',
        );
        expect(_textOfKey(tester, 'share-sync-run-status-r-failed'), '失败');
        expect(_textOfKey(tester, 'share-sync-run-failed-r-failed'), '失败 3');
        expect(
          _textOfKey(tester, 'share-sync-run-status-r-interrupted'),
          '已中断',
        );
        expect(_textOfKey(tester, 'share-sync-run-status-r-cancelled'), '已取消');
        expect(
          _textOfKey(tester, 'share-sync-run-status-r-unknown'),
          '未知状态（mystery_status）',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-phase-r-unknown'),
          '阶段：custom_phase',
        );
        expect(_key('share-sync-run-error-r-unknown'), findsOneWidget);
        expect(
          find.descendant(
            of: _key('share-sync-run-error-r-unknown'),
            matching: find.text('未知错误'),
          ),
          findsOneWidget,
        );
        expect(_key('share-sync-run-started-r-running'), findsOneWidget);
        expect(_key('share-sync-run-finished-r-running'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'initial list error shows inline retry and recovers; overview absent until data',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository();
        repo.listSubscriptionsError = const CoreException(
          code: 'internal',
          message: '订阅服务暂不可用',
          retryable: true,
        );
        await _open(tester, repo);
        expect(_key('share-sync-subscriptions-error'), findsOneWidget);
        expect(
          find.descendant(
            of: _key('share-sync-subscriptions-error'),
            matching: find.text('订阅服务暂不可用'),
          ),
          findsOneWidget,
        );
        expect(_key('share-sync-overview-panel'), findsNothing);
        expect(_key('share-sync-subscriptions-list'), findsNothing);
        expect(_key('share-sync-subscriptions-retry'), findsOneWidget);
        expect(_enabled(tester, 'share-sync-new-button'), isTrue);
        expect(_enabled(tester, 'share-sync-refresh-button'), isTrue);
        expect(repo.listSubscriptionsCalls, 1);
        repo.listSubscriptionsError = null;
        await _tapAndSettle(tester, 'share-sync-subscriptions-retry');
        expect(repo.listSubscriptionsCalls, 2);
        expect(_key('share-sync-subscriptions-error'), findsNothing);
        expect(_key('share-sync-overview-panel'), findsOneWidget);
        expect(_key('share-sync-subscription-card-ss-anime'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'empty state guides creation and opens the create dialog; cancel sends no request',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          seedDemo: false,
        );
        await _open(tester, repo);
        expect(_key('share-sync-empty'), findsOneWidget);
        expect(_key('share-sync-subscriptions-list'), findsNothing);
        expect(_textOfKey(tester, 'share-sync-overview-total'), '0');
        expect(_textOfKey(tester, 'share-sync-overview-enabled'), '0');
        expect(_key('share-sync-empty-create-button'), findsOneWidget);
        await _tapAndSettle(tester, 'share-sync-empty-create-button');
        expect(_key('share-sync-create-dialog'), findsOneWidget);
        await _tapAndSettle(tester, 'share-sync-create-cancel');
        expect(_key('share-sync-create-dialog'), findsNothing);
        expect(repo.createCalls, 0);
        expect(_key('share-sync-empty'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'manual refresh shows loading and ignores duplicate taps, then reloads list/runs/subtasks and keeps old data on failures',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository();
        await _open(tester, repo);
        expect(repo.listSubscriptionsCalls, 1);
        repo.latency = const Duration(milliseconds: 100);
        await tester.tap(_key('share-sync-refresh-button'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1));
        expect(_enabled(tester, 'share-sync-refresh-button'), isFalse);
        expect(
          find.descendant(
            of: _key('share-sync-refresh-button'),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        await tester.tap(
          _key('share-sync-refresh-button'),
          warnIfMissed: false,
        );
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pumpAndSettle();
        expect(repo.listSubscriptionsCalls, 2);
        expect(_enabled(tester, 'share-sync-refresh-button'), isTrue);
        repo.latency = Duration.zero;

        // Expand anime and load runs/subtasks.
        await _tapAndSettle(tester, 'share-sync-toggle-runs-ss-anime');
        expect(repo.listRunsCalls, 1);
        expect(repo.listSubtasksCalls, 1);
        // Create a new subscription directly in the fake, and replace runs/subtasks on the server side.
        final ShareSyncSubscription added = await repo.createSubscription(
          name: '刷新后新增订阅',
          shareUrl: 'https://pan.baidu.com/s/1refreshNew',
          target: _netdisk('/同步/新'),
          conflictStrategy: ShareSyncConflictStrategy.skip,
          deleteMissing: false,
        );
        repo.setRunsForSubscription(demoShareSyncAnimeId, <ShareSyncRun>[
          _run(
            id: 'run-after-refresh',
            status: ShareSyncRunStatus.completed,
            finishedAt: DateTime.utc(2026, 12, 18, 2, 5),
          ),
        ]);
        repo.setSubtasksForSubscription(
          demoShareSyncAnimeId,
          <ShareSyncSubtask>[],
        );
        await _tapAndSettle(tester, 'share-sync-refresh-button');
        expect(repo.listSubscriptionsCalls, 3);
        expect(repo.listRunsCalls, 2);
        expect(repo.listRunsHistory.last.page, 1);
        expect(repo.listSubtasksCalls, 2);
        expect(
          _key('share-sync-subscription-card-${added.id}'),
          findsOneWidget,
        );
        expect(find.text('刷新后新增订阅'), findsOneWidget);
        await _scrollToTop(tester);
        expect(_textOfKey(tester, 'share-sync-overview-total'), '4');
        expect(_textOfKey(tester, 'share-sync-overview-enabled'), '3');
        expect(_key('share-sync-run-card-run-after-refresh'), findsOneWidget);
        expect(_key('share-sync-run-card-run-anime-completed'), findsNothing);
        expect(_key('share-sync-subtasks-empty-ss-anime'), findsOneWidget);
        expect(_textOfKey(tester, 'share-sync-overview-running'), '0');
        expect(_textOfKey(tester, 'share-sync-overview-subtasks'), '0');
        expect(_key('share-sync-cancel-scan-ss-anime'), findsNothing);

        // Refresh subscription failure: SnackBar + old cards kept.
        repo.listSubscriptionsError = const CoreException(
          code: 'internal',
          message: '刷新订阅失败',
          retryable: true,
        );
        await _tapAndSettle(tester, 'share-sync-refresh-button');
        expect(find.text('刷新订阅失败'), findsOneWidget);
        expect(_key('share-sync-subscription-card-ss-anime'), findsOneWidget);
        expect(
          _key('share-sync-subscription-card-${added.id}'),
          findsOneWidget,
        );
        expect(_key('share-sync-subscriptions-error'), findsNothing);
        expect(_key('share-sync-subscriptions-skeleton'), findsNothing);
        repo.listSubscriptionsError = null;

        // Refresh run history failure: SnackBar + old run cards kept.
        repo.listRunsError = const CoreException(
          code: 'internal',
          message: '刷新历史失败',
          retryable: true,
        );
        await _tapAndSettle(tester, 'share-sync-refresh-button');
        expect(find.text('刷新历史失败'), findsOneWidget);
        expect(_key('share-sync-run-card-run-after-refresh'), findsOneWidget);
        expect(_key('share-sync-runs-error-ss-anime'), findsNothing);
        expect(_key('share-sync-runs-skeleton'), findsNothing);
        repo.listRunsError = null;
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('pull-to-refresh reloads the subscription list', (
      tester,
    ) async {
      final FakeShareSyncRepository repo = FakeShareSyncRepository();
      await _open(tester, repo);
      expect(repo.listSubscriptionsCalls, 1);
      final ShareSyncSubscription added = await repo.createSubscription(
        name: '下拉刷新新增',
        shareUrl: 'https://pan.baidu.com/s/1pullNew',
        target: _netdisk('/同步/下拉'),
        conflictStrategy: ShareSyncConflictStrategy.overwrite,
        deleteMissing: false,
      );
      await tester.drag(_key('share-sync-list'), const Offset(0, 350));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(repo.listSubscriptionsCalls, 2);
      expect(_key('share-sync-subscription-card-${added.id}'), findsOneWidget);
      expect(find.text('下拉刷新新增'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('ShareSync subscription actions', () {
    testWidgets(
      'enable switch shows spinner, blocks duplicates/actions, updates label+overview, rolls back on failure',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository();
        await _open(tester, repo);
        repo.latency = const Duration(milliseconds: 100);
        final Finder toggle = _key('share-sync-enabled-switch-ss-anime');
        await tester.ensureVisible(toggle);
        await tester.pump();
        await tester.tap(toggle);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1));
        expect(_key('share-sync-toggle-spinner-ss-anime'), findsOneWidget);
        expect(_enabled(tester, 'share-sync-enabled-switch-ss-anime'), isFalse);
        expect(_enabled(tester, 'share-sync-trigger-ss-anime'), isFalse);
        expect(_enabled(tester, 'share-sync-delete-ss-anime'), isFalse);
        expect(_enabled(tester, 'share-sync-toggle-runs-ss-anime'), isTrue);
        await tester.tap(toggle, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pumpAndSettle();
        expect(repo.setEnabledCalls, 1);
        expect(repo.setEnabledHistory.single, (
          id: demoShareSyncAnimeId,
          enabled: false,
        ));
        expect(repo.subscriptions.first.enabled, isFalse);
        expect(_key('share-sync-toggle-spinner-ss-anime'), findsNothing);
        expect(tester.widget<Switch>(toggle).value, isFalse);
        expect(_textOfKey(tester, 'share-sync-enabled-label-ss-anime'), '已停用');
        await _scrollToTop(tester);
        expect(_textOfKey(tester, 'share-sync-overview-enabled'), '1');
        expect(find.text('已停用订阅'), findsOneWidget);
        expect(_enabled(tester, 'share-sync-trigger-ss-anime'), isTrue);

        // Failure keeps state and shows Core message.
        repo.latency = Duration.zero;
        repo.setEnabledError = const CoreException(
          code: 'conflict',
          message: '无法启用：订阅配置无效',
          retryable: false,
        );
        await tester.ensureVisible(toggle);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(repo.setEnabledCalls, 2);
        expect(find.text('无法启用：订阅配置无效'), findsOneWidget);
        expect(tester.widget<Switch>(toggle).value, isFalse);
        expect(_textOfKey(tester, 'share-sync-enabled-label-ss-anime'), '已停用');
        await _scrollToTop(tester);
        expect(_textOfKey(tester, 'share-sync-overview-enabled'), '1');
        expect(repo.subscriptions.first.enabled, isFalse);
        expect(_key('share-sync-toggle-spinner-ss-anime'), findsNothing);
        expect(_enabled(tester, 'share-sync-trigger-ss-anime'), isTrue);
        // Retry succeeds.
        repo.setEnabledError = null;
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(repo.setEnabledCalls, 3);
        expect(tester.widget<Switch>(toggle).value, isTrue);
        expect(_textOfKey(tester, 'share-sync-enabled-label-ss-anime'), '已启用');
        await _scrollToTop(tester);
        expect(_textOfKey(tester, 'share-sync-overview-enabled'), '2');
        expect(find.text('已启用订阅'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'trigger shows loading, blocks duplicates, creates run, auto-expands, refreshes and toasts run_id',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository();
        await _open(tester, repo);
        repo.latency = const Duration(milliseconds: 100);
        await tester.ensureVisible(_key('share-sync-trigger-ss-anime'));
        await tester.pump();
        await tester.tap(_key('share-sync-trigger-ss-anime'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1));
        expect(_buttonText(tester, 'share-sync-trigger-ss-anime'), '正在触发…');
        expect(_enabled(tester, 'share-sync-trigger-ss-anime'), isFalse);
        expect(_enabled(tester, 'share-sync-enabled-switch-ss-anime'), isFalse);
        expect(_enabled(tester, 'share-sync-delete-ss-anime'), isFalse);
        expect(
          find.descendant(
            of: _key('share-sync-trigger-ss-anime'),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        await tester.tap(
          _key('share-sync-trigger-ss-anime'),
          warnIfMissed: false,
        );
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pumpAndSettle();
        expect(repo.triggerCalls, 1);
        expect(repo.triggerIds, <String>[demoShareSyncAnimeId]);
        expect(repo.runsOf(demoShareSyncAnimeId).first.id, 'run-98001');
        expect(_key('share-sync-runs-section-ss-anime'), findsOneWidget);
        expect(_key('share-sync-run-card-run-98001'), findsOneWidget);
        expect(_textOfKey(tester, 'share-sync-run-status-run-98001'), '运行中');
        expect(_textOfKey(tester, 'share-sync-run-phase-run-98001'), '阶段：扫描中');
        expect(find.text('已开始同步（run-98001）'), findsOneWidget);
        await _scrollToTop(tester);
        expect(_textOfKey(tester, 'share-sync-overview-running'), '2');
        expect(_textOfKey(tester, 'share-sync-overview-subtasks'), '2');
        expect(_key('share-sync-cancel-scan-ss-anime'), findsOneWidget);
        expect(_enabled(tester, 'share-sync-trigger-ss-anime'), isTrue);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'trigger on an already-expanded subscription refreshes runs/subtasks and failure shows Core message without changes',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository();
        await _open(tester, repo);
        await _tapAndSettle(tester, 'share-sync-toggle-runs-ss-anime');
        expect(_key('share-sync-runs-section-ss-anime'), findsOneWidget);
        final int runsCallsBefore = repo.listRunsCalls;
        final int subtasksCallsBefore = repo.listSubtasksCalls;
        // Override pending_resume result to exercise its toast/message (no new run).
        repo.triggerResultOverride = const ShareSyncTriggerResult(
          subscriptionId: demoShareSyncAnimeId,
          triggered: true,
          pendingResume: true,
        );
        await _tapAndSettle(tester, 'share-sync-trigger-ss-anime');
        expect(repo.triggerCalls, 1);
        expect(find.text('当前运行结束后将自动恢复同步'), findsOneWidget);
        expect(repo.listRunsCalls, runsCallsBefore + 1);
        expect(repo.listSubtasksCalls, subtasksCallsBefore + 1);
        expect(repo.runsOf(demoShareSyncAnimeId), hasLength(3));
        expect(_key('share-sync-runs-section-ss-anime'), findsOneWidget);

        // Override resumed_existing result with run id.
        repo.triggerResultOverride = const ShareSyncTriggerResult(
          subscriptionId: demoShareSyncAnimeId,
          triggered: true,
          resumedExisting: true,
          runId: 'run-anime-completed',
        );
        await _tapAndSettle(tester, 'share-sync-trigger-ss-anime');
        expect(repo.triggerCalls, 2);
        expect(find.text('已恢复已有运行（run-anime-completed）'), findsOneWidget);
        expect(repo.runsOf(demoShareSyncAnimeId), hasLength(3));

        // triggered=true without a run id.
        repo.triggerResultOverride = const ShareSyncTriggerResult(
          subscriptionId: demoShareSyncAnimeId,
          triggered: true,
        );
        await _tapAndSettle(tester, 'share-sync-trigger-ss-anime');
        expect(find.text('已触发同步'), findsOneWidget);

        // triggered=false without pending/resumed.
        repo.triggerResultOverride = const ShareSyncTriggerResult(
          subscriptionId: demoShareSyncAnimeId,
          triggered: false,
        );
        await _tapAndSettle(tester, 'share-sync-trigger-ss-anime');
        expect(find.text('同步未触发（可能已有运行）'), findsOneWidget);

        // Failure: Core message SnackBar, existing runs kept, no new run.
        repo.triggerResultOverride = null;
        final int runsBeforeFailure = repo.runsOf(demoShareSyncAnimeId).length;
        final int runsCallsBeforeFailure = repo.listRunsCalls;
        repo.triggerError = const CoreException(
          code: 'invalid_argument',
          message: '分享链接已失效，请先恢复订阅',
          retryable: false,
        );
        await _tapAndSettle(tester, 'share-sync-trigger-ss-anime');
        expect(repo.triggerCalls, 5);
        expect(find.text('分享链接已失效，请先恢复订阅'), findsOneWidget);
        expect(repo.runsOf(demoShareSyncAnimeId), hasLength(runsBeforeFailure));
        expect(repo.listRunsCalls, runsCallsBeforeFailure);
        expect(_key('share-sync-runs-section-ss-anime'), findsOneWidget);
        expect(_key('share-sync-run-card-run-98001'), findsNothing);
        expect(_enabled(tester, 'share-sync-trigger-ss-anime'), isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'cancel scan passes observed run id, shows loading, cancels, refreshes and hides the button',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository();
        await _open(tester, repo);
        await _tapAndSettle(tester, 'share-sync-toggle-runs-ss-anime');
        expect(_key('share-sync-cancel-scan-ss-anime'), findsOneWidget);
        expect(_key('share-sync-run-card-run-anime-running'), findsOneWidget);
        repo.latency = const Duration(milliseconds: 100);
        await tester.ensureVisible(_key('share-sync-cancel-scan-ss-anime'));
        await tester.pump();
        await tester.tap(_key('share-sync-cancel-scan-ss-anime'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1));
        expect(_buttonText(tester, 'share-sync-cancel-scan-ss-anime'), '正在取消…');
        expect(_enabled(tester, 'share-sync-cancel-scan-ss-anime'), isFalse);
        expect(_enabled(tester, 'share-sync-trigger-ss-anime'), isFalse);
        await tester.tap(
          _key('share-sync-cancel-scan-ss-anime'),
          warnIfMissed: false,
        );
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pumpAndSettle();
        expect(repo.cancelCalls, 1);
        expect(repo.cancelHistory.single, (
          id: demoShareSyncAnimeId,
          runId: 'run-anime-running',
        ));
        expect(
          repo.runsOf(demoShareSyncAnimeId).first.status,
          ShareSyncRunStatus.cancelled,
        );
        expect(repo.subtasksOf(demoShareSyncAnimeId), isEmpty);
        expect(find.text('已取消扫描（run-anime-running）'), findsOneWidget);
        expect(_key('share-sync-cancel-scan-ss-anime'), findsNothing);
        expect(
          _textOfKey(tester, 'share-sync-run-status-run-anime-running'),
          '已取消',
        );
        expect(_key('share-sync-subtasks-empty-ss-anime'), findsOneWidget);
        await _scrollToTop(tester);
        expect(_textOfKey(tester, 'share-sync-overview-running'), '0');
        expect(_textOfKey(tester, 'share-sync-overview-subtasks'), '0');
        expect(_enabled(tester, 'share-sync-trigger-ss-anime'), isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'cancel scan failure keeps active run/subtasks and shows Core message; subtask-only calls with null run id',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository();
        await _open(tester, repo);
        await _tapAndSettle(tester, 'share-sync-toggle-runs-ss-anime');
        repo.cancelError = const CoreException(
          code: 'conflict',
          message: '已进入执行阶段，无法取消扫描',
          retryable: false,
        );
        await _tapAndSettle(tester, 'share-sync-cancel-scan-ss-anime');
        expect(repo.cancelCalls, 1);
        expect(find.text('已进入执行阶段，无法取消扫描'), findsOneWidget);
        expect(_key('share-sync-cancel-scan-ss-anime'), findsOneWidget);
        expect(_enabled(tester, 'share-sync-cancel-scan-ss-anime'), isTrue);
        expect(repo.runsOf(demoShareSyncAnimeId).first.isActive, isTrue);
        expect(repo.subtasksOf(demoShareSyncAnimeId), hasLength(2));
        expect(_key('share-sync-run-card-run-anime-running'), findsOneWidget);
        await _scrollToTop(tester);
        expect(_textOfKey(tester, 'share-sync-overview-running'), '1');

        // No active run but subtasks exist: button is visible, passes null runId,
        // Fake/Core returns its missing-run-id conflict message (button stays).
        final ShareSyncSubscription sub = _sub(
          id: 'sub-subtask-only',
          name: '仅剩子任务',
        );
        final FakeShareSyncRepository repo2 = FakeShareSyncRepository(
          initialSubscriptions: <ShareSyncSubscription>[sub],
          initialRuns: <String, List<ShareSyncRun>>{
            'sub-subtask-only': <ShareSyncRun>[],
          },
          initialSubtasks: <String, List<ShareSyncSubtask>>{
            'sub-subtask-only': <ShareSyncSubtask>[
              _subtask(taskId: 'only-task'),
            ],
          },
        );
        await _open(tester, repo2);
        await _tapAndSettle(tester, 'share-sync-toggle-runs-sub-subtask-only');
        expect(_key('share-sync-cancel-scan-sub-subtask-only'), findsOneWidget);
        expect(_key('share-sync-runs-empty-sub-subtask-only'), findsOneWidget);
        expect(_key('share-sync-subtask-only-task'), findsOneWidget);
        await _tapAndSettle(tester, 'share-sync-cancel-scan-sub-subtask-only');
        expect(repo2.cancelCalls, 1);
        expect(repo2.cancelHistory.single, (
          id: 'sub-subtask-only',
          runId: null,
        ));
        expect(find.text('缺少 run_id：无法确认要取消哪一轮扫描'), findsOneWidget);
        expect(_key('share-sync-cancel-scan-sub-subtask-only'), findsOneWidget);
        expect(repo2.subtasksOf('sub-subtask-only'), hasLength(1));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'resume clears link-invalid warning/button, keeps enabled state and reloads new run; failure keeps state',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository();
        await _open(tester, repo);
        expect(_key('share-sync-link-warning-ss-invalid'), findsOneWidget);
        expect(_key('share-sync-resume-ss-invalid'), findsOneWidget);
        repo.latency = const Duration(milliseconds: 100);
        await tester.ensureVisible(_key('share-sync-resume-ss-invalid'));
        await tester.pump();
        await tester.tap(_key('share-sync-resume-ss-invalid'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1));
        expect(_buttonText(tester, 'share-sync-resume-ss-invalid'), '正在恢复…');
        expect(_enabled(tester, 'share-sync-resume-ss-invalid'), isFalse);
        expect(_enabled(tester, 'share-sync-trigger-ss-invalid'), isFalse);
        expect(
          _enabled(tester, 'share-sync-enabled-switch-ss-invalid'),
          isFalse,
        );
        await tester.tap(
          _key('share-sync-resume-ss-invalid'),
          warnIfMissed: false,
        );
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pumpAndSettle();
        expect(repo.resumeCalls, 1);
        expect(repo.resumeIds.single, demoShareSyncInvalidId);
        final ShareSyncSubscription resumed = repo.subscriptions[2];
        expect(resumed.linkInvalid, isFalse);
        expect(resumed.linkInvalidReason, isNull);
        expect(resumed.consecutiveLinkFailures, 0);
        expect(resumed.enabled, isFalse);
        expect(_key('share-sync-link-warning-ss-invalid'), findsNothing);
        expect(_key('share-sync-resume-ss-invalid'), findsNothing);
        expect(
          _textOfKey(tester, 'share-sync-enabled-label-ss-invalid'),
          '已停用',
        );
        expect(_key('share-sync-runs-section-ss-invalid'), findsOneWidget);
        expect(_key('share-sync-run-card-run-98001'), findsOneWidget);
        expect(find.text('已恢复订阅，将重新同步'), findsOneWidget);
        expect(_key('share-sync-cancel-scan-ss-invalid'), findsOneWidget);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();

        // Failure on a fresh repo keeps warning/resume and shows Core message.
        final FakeShareSyncRepository repo2 = FakeShareSyncRepository();
        repo2.resumeError = const CoreException(
          code: 'invalid_argument',
          message: '恢复失败：链接仍不可用',
          retryable: false,
        );
        await _open(tester, repo2);
        await _tapAndSettle(tester, 'share-sync-resume-ss-invalid');
        expect(repo2.resumeCalls, 1);
        expect(find.text('恢复失败：链接仍不可用'), findsOneWidget);
        expect(_key('share-sync-link-warning-ss-invalid'), findsOneWidget);
        expect(_key('share-sync-resume-ss-invalid'), findsOneWidget);
        expect(_enabled(tester, 'share-sync-resume-ss-invalid'), isTrue);
        expect(repo2.subscriptions[2].linkInvalid, isTrue);
        expect(
          repo2.runsOf(demoShareSyncInvalidId).first.id,
          'run-invalid-failed',
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'delete requires confirmation, blocks duplicates, removes card on success and keeps card on failure',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository();
        await _open(tester, repo);
        expect(_key('share-sync-subscription-card-ss-local'), findsOneWidget);
        await _tapAndSettle(tester, 'share-sync-delete-ss-local');
        expect(_key('share-sync-delete-dialog'), findsOneWidget);
        expect(
          find.descendant(
            of: _key('share-sync-delete-dialog'),
            matching: find.textContaining('设计素材到本地'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: _key('share-sync-delete-dialog'),
            matching: find.textContaining('已同步到网盘或本地的文件不会被删除'),
          ),
          findsOneWidget,
        );
        await _tapAndSettle(tester, 'share-sync-delete-dismiss');
        expect(_key('share-sync-delete-dialog'), findsNothing);
        expect(repo.deleteCalls, 0);
        expect(_key('share-sync-subscription-card-ss-local'), findsOneWidget);

        // Failure keeps the card and shows the Core message.
        repo.deleteError = const CoreException(
          code: 'conflict',
          message: '无法删除正在运行的订阅',
          retryable: false,
        );
        await _tapAndSettle(tester, 'share-sync-delete-ss-local');
        await _tapAndSettle(tester, 'share-sync-delete-confirm');
        expect(repo.deleteCalls, 1);
        expect(find.text('无法删除正在运行的订阅'), findsOneWidget);
        expect(_key('share-sync-subscription-card-ss-local'), findsOneWidget);
        expect(_enabled(tester, 'share-sync-delete-ss-local'), isTrue);
        await _scrollToTop(tester);
        expect(_textOfKey(tester, 'share-sync-overview-total'), '3');

        // Success with observable loading/duplicate guard.
        repo.deleteError = null;
        repo.latency = const Duration(milliseconds: 100);
        await _tapAndSettle(tester, 'share-sync-delete-ss-local');
        await tester.tap(_key('share-sync-delete-confirm'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1));
        expect(_key('share-sync-subscription-card-ss-local'), findsOneWidget);
        expect(_buttonText(tester, 'share-sync-delete-ss-local'), '正在删除…');
        expect(_enabled(tester, 'share-sync-delete-ss-local'), isFalse);
        expect(_enabled(tester, 'share-sync-trigger-ss-local'), isFalse);
        expect(_enabled(tester, 'share-sync-enabled-switch-ss-local'), isFalse);
        await tester.tap(
          _key('share-sync-delete-ss-local'),
          warnIfMissed: false,
        );
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pumpAndSettle();
        expect(repo.deleteCalls, 2);
        expect(_key('share-sync-subscription-card-ss-local'), findsNothing);
        expect(find.text('设计素材到本地'), findsNothing);
        await _scrollToTop(tester);
        expect(_textOfKey(tester, 'share-sync-overview-total'), '2');
        expect(_textOfKey(tester, 'share-sync-overview-enabled'), '1');
        expect(find.text('已删除分享同步订阅'), findsOneWidget);
        expect(
          repo.subscriptions.map((ShareSyncSubscription s) => s.id),
          <String>[demoShareSyncAnimeId, demoShareSyncInvalidId],
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('ShareSync run history, details & subtasks', () {
    testWidgets(
      'expanded history renders skeleton then runs/subtasks; history or subtask errors are independent with retry',
      (tester) async {
        // History fails, subtasks succeed.
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          latency: const Duration(milliseconds: 80),
        );
        repo.listRunsError = const CoreException(
          code: 'internal',
          message: '运行历史暂不可用',
          retryable: true,
        );
        await _open(tester, repo);
        await tester.ensureVisible(_key('share-sync-toggle-runs-ss-anime'));
        await tester.pump();
        await tester.tap(_key('share-sync-toggle-runs-ss-anime'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1));
        expect(_key('share-sync-runs-skeleton'), findsOneWidget);
        expect(_key('share-sync-subtasks-loading-ss-anime'), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();
        expect(_key('share-sync-runs-error-ss-anime'), findsOneWidget);
        expect(
          find.descendant(
            of: _key('share-sync-runs-error-ss-anime'),
            matching: find.text('运行历史暂不可用'),
          ),
          findsOneWidget,
        );
        expect(_key('share-sync-runs-retry-ss-anime'), findsOneWidget);
        // Subtasks still rendered even though runs failed.
        expect(_key('share-sync-subtasks-ss-anime'), findsOneWidget);
        expect(_key('share-sync-subtask-sub-dl-anime-03'), findsOneWidget);
        await _scrollToTop(tester);
        expect(_textOfKey(tester, 'share-sync-overview-running'), '0');
        expect(_textOfKey(tester, 'share-sync-overview-subtasks'), '2');
        repo.listRunsError = null;
        await _tapAndSettle(tester, 'share-sync-runs-retry-ss-anime');
        expect(repo.listRunsCalls, 2);
        expect(_key('share-sync-runs-error-ss-anime'), findsNothing);
        expect(_key('share-sync-run-card-run-anime-running'), findsOneWidget);
        await _scrollToTop(tester);
        expect(_textOfKey(tester, 'share-sync-overview-running'), '1');

        // Fresh repo: subtasks fail, history succeeds.
        final FakeShareSyncRepository repo2 = FakeShareSyncRepository(
          latency: const Duration(milliseconds: 80),
        );
        repo2.listSubtasksError = const CoreException(
          code: 'internal',
          message: '子任务接口异常',
          retryable: true,
        );
        await _open(tester, repo2);
        await tester.ensureVisible(_key('share-sync-toggle-runs-ss-anime'));
        await tester.pump();
        await tester.tap(_key('share-sync-toggle-runs-ss-anime'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1));
        expect(_key('share-sync-subtasks-loading-ss-anime'), findsOneWidget);
        expect(_key('share-sync-runs-skeleton'), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();
        expect(_key('share-sync-subtasks-error-ss-anime'), findsOneWidget);
        expect(
          find.descendant(
            of: _key('share-sync-subtasks-error-ss-anime'),
            matching: find.text('子任务接口异常'),
          ),
          findsOneWidget,
        );
        expect(_key('share-sync-subtasks-retry-ss-anime'), findsOneWidget);
        expect(_key('share-sync-run-card-run-anime-running'), findsOneWidget);
        expect(_key('share-sync-run-card-run-anime-completed'), findsOneWidget);
        await _scrollToTop(tester);
        expect(_textOfKey(tester, 'share-sync-overview-running'), '1');
        expect(_textOfKey(tester, 'share-sync-overview-subtasks'), '0');
        repo2.listSubtasksError = null;
        await _tapAndSettle(tester, 'share-sync-subtasks-retry-ss-anime');
        expect(repo2.listSubtasksCalls, 2);
        expect(_key('share-sync-subtasks-error-ss-anime'), findsNothing);
        expect(_key('share-sync-subtask-sub-dl-anime-03'), findsOneWidget);
        await _scrollToTop(tester);
        expect(_textOfKey(tester, 'share-sync-overview-subtasks'), '2');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'runs load-more shows loading guard, dedupes overlapping pages, handles error/retry and ends hasMore',
      (tester) async {
        List<ShareSyncRun> makeRuns(Iterable<int> numbers) => <ShareSyncRun>[
          for (final int n in numbers)
            _run(id: 'r$n', finishedAt: DateTime.utc(2026, 12, 18, 1)),
        ];
        final _PagedRunsFake repo = _PagedRunsFake(
          pages: <int, List<ShareSyncRun>>{
            1: makeRuns(<int>[1, 2, 3, 4, 5, 6, 7, 8, 9, 10]),
            2: makeRuns(<int>[9, 10, 11, 12, 13, 14, 15, 16, 17, 18]),
            3: makeRuns(<int>[19]),
          },
        );
        await _open(tester, repo);
        await _tapAndSettle(tester, 'share-sync-toggle-runs-ss-anime');
        expect(repo.listRunsCalls, 1);
        expect(_key('share-sync-run-card-r10'), findsOneWidget);
        expect(_key('share-sync-run-card-r11'), findsNothing);
        expect(_key('share-sync-runs-load-more-ss-anime'), findsOneWidget);
        expect(
          _buttonText(tester, 'share-sync-runs-load-more-ss-anime'),
          '加载更多运行记录',
        );

        repo.latency = const Duration(milliseconds: 100);
        await tester.ensureVisible(_key('share-sync-runs-load-more-ss-anime'));
        await tester.pump();
        await tester.tap(_key('share-sync-runs-load-more-ss-anime'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1));
        expect(_enabled(tester, 'share-sync-runs-load-more-ss-anime'), isFalse);
        expect(
          _buttonText(tester, 'share-sync-runs-load-more-ss-anime'),
          '正在加载更多…',
        );
        expect(
          find.descendant(
            of: _key('share-sync-runs-load-more-ss-anime'),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        await tester.tap(
          _key('share-sync-runs-load-more-ss-anime'),
          warnIfMissed: false,
        );
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pumpAndSettle();
        expect(repo.listRunsCalls, 2);
        expect(repo.listRunsHistory.last.page, 2);
        expect(repo.listRunsHistory.last.pageSize, 10);
        expect(_key('share-sync-run-card-r18'), findsOneWidget);
        expect(_key('share-sync-run-card-r19'), findsNothing);
        expect(
          _key('share-sync-run-card-r9'),
          findsOneWidget,
          reason: 'deduped by run id',
        );
        expect(
          _textOfKey(tester, 'share-sync-runs-count-ss-anime'),
          '运行历史（已加载 18 条）',
        );
        expect(_key('share-sync-runs-load-more-ss-anime'), findsOneWidget);

        repo.latency = Duration.zero;
        repo.listRunsError = const CoreException(
          code: 'internal',
          message: '加载更多运行失败',
          retryable: true,
        );
        await _tapAndSettle(tester, 'share-sync-runs-load-more-ss-anime');
        expect(repo.listRunsCalls, 3);
        expect(
          _key('share-sync-runs-load-more-error-ss-anime'),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: _key('share-sync-runs-load-more-error-ss-anime'),
            matching: find.textContaining('加载更多运行失败'),
          ),
          findsOneWidget,
        );
        expect(_key('share-sync-run-card-r18'), findsOneWidget);
        expect(_key('share-sync-run-card-r19'), findsNothing);
        expect(_key('share-sync-runs-load-more-ss-anime'), findsOneWidget);
        expect(
          _buttonText(tester, 'share-sync-runs-load-more-ss-anime'),
          '重试加载更多',
        );
        repo.listRunsError = null;
        await _tapAndSettle(tester, 'share-sync-runs-load-more-ss-anime');
        expect(repo.listRunsCalls, 4);
        expect(_key('share-sync-runs-load-more-error-ss-anime'), findsNothing);
        expect(_key('share-sync-run-card-r19'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-runs-count-ss-anime'),
          '运行历史（已加载 19 条）',
        );
        expect(_key('share-sync-runs-load-more-ss-anime'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'run detail loads on demand with loading/error/retry; renders all item labels, tasks, versioned path, error/reason and facets',
      (tester) async {
        final ShareSyncSubscription sub = _sub(id: 'sub-items', name: '明细样例');
        final ShareSyncRun run = ShareSyncRun(
          id: 'run-items',
          startedAt: DateTime.utc(2026, 12, 18, 1),
          finishedAt: DateTime.utc(2026, 12, 18, 1, 2),
          status: ShareSyncRunStatus.completedWithErrors,
          rawStatus: 'completed_with_errors',
          totalCount: 3,
          addedCount: 1,
          modifiedCount: 1,
          failedCount: 1,
          error: '1 item failed',
        );
        final List<ShareSyncRunItem> items = <ShareSyncRunItem>[
          _item(
            id: 501,
            path: '/动画/第01话.mp4',
            action: 'added',
            status: 'completed',
            transferTaskId: 'ut-501',
            downloadTaskId: 'dl-501',
          ),
          _item(
            id: 502,
            path: '/动画/主题曲.mp3',
            action: 'modified',
            status: 'failed',
            versionedOldPath: '/同步/追番/旧版/主题曲.mp3',
            error: 'download failed: quota_full',
            reason: 'quota_full',
          ),
          _item(
            id: 503,
            path: '/动画/神秘.tmp',
            action: 'mystery_action',
            rawAction: 'mystery_action',
            status: 'mystery_state',
            rawStatus: 'mystery_state',
            target: 'local:D:/Raw',
          ),
        ];
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          initialSubscriptions: <ShareSyncSubscription>[sub],
          initialRuns: <String, List<ShareSyncRun>>{
            'sub-items': <ShareSyncRun>[run],
          },
          initialItems: <String, List<ShareSyncRunItem>>{'run-items': items},
          initialSubtasks: <String, List<ShareSyncSubtask>>{
            'sub-items': const <ShareSyncSubtask>[],
          },
        );
        repo.getRunError = const CoreException(
          code: 'internal',
          message: '运行详情读取失败',
          retryable: true,
        );
        repo.latency = const Duration(milliseconds: 80);
        await _open(tester, repo);
        // Expand history; wait for it.
        await tester.ensureVisible(_key('share-sync-toggle-runs-sub-items'));
        await tester.pump();
        await tester.tap(_key('share-sync-toggle-runs-sub-items'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();
        expect(_key('share-sync-run-card-run-items'), findsOneWidget);
        expect(repo.getRunCalls, 0, reason: 'detail is lazy until expanded');

        await tester.ensureVisible(
          _key('share-sync-run-toggle-detail-run-items'),
        );
        await tester.pump();
        await tester.tap(_key('share-sync-run-toggle-detail-run-items'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1));
        expect(_key('share-sync-run-detail-loading-run-items'), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();
        expect(repo.getRunCalls, 1);
        expect(repo.getRunHistory.single.id, 'run-items');
        expect(repo.getRunHistory.single.page, 1);
        expect(repo.getRunHistory.single.pageSize, 10);
        expect(_key('share-sync-run-detail-error-run-items'), findsOneWidget);
        expect(
          find.descendant(
            of: _key('share-sync-run-detail-error-run-items'),
            matching: find.text('运行详情读取失败'),
          ),
          findsOneWidget,
        );
        expect(_key('share-sync-run-detail-retry-run-items'), findsOneWidget);
        repo.getRunError = null;
        repo.latency = Duration.zero;
        await _tapAndSettle(tester, 'share-sync-run-detail-retry-run-items');
        expect(repo.getRunCalls, 2);
        expect(_key('share-sync-run-detail-error-run-items'), findsNothing);
        expect(_key('share-sync-run-detail-run-items'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-run-items-count-run-items'),
          '已加载明细 3 / 共 3 条',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-facets-status-run-items'),
          '状态分布：已完成 1 · 失败 1 · 未知状态（mystery_state） 1',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-facets-action-run-items'),
          '动作分布：新增 1 · 修改 1 · 未知动作（mystery_action） 1',
        );
        expect(_key('share-sync-run-detail-load-more-run-items'), findsNothing);
        // Item 501.
        expect(_key('share-sync-run-item-501'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-run-item-path-501'),
          '/动画/第01话.mp4',
        );
        expect(_textOfKey(tester, 'share-sync-run-item-action-501'), '新增');
        expect(_textOfKey(tester, 'share-sync-run-item-status-501'), '已完成');
        expect(
          _textOfKey(tester, 'share-sync-run-item-target-501'),
          '目标：netdisk:/同步/追番',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-item-transfer-task-501'),
          '转存任务：ut-501',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-item-download-task-501'),
          '下载任务：dl-501',
        );
        expect(
          _key('share-sync-run-item-versioned-old-path-501'),
          findsNothing,
        );
        // Item 502.
        expect(_textOfKey(tester, 'share-sync-run-item-action-502'), '修改');
        expect(_textOfKey(tester, 'share-sync-run-item-status-502'), '失败');
        expect(
          _textOfKey(tester, 'share-sync-run-item-versioned-old-path-502'),
          '旧路径：/同步/追番/旧版/主题曲.mp3',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-item-error-502'),
          '错误：download failed: quota_full',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-item-reason-502'),
          '原因：quota_full',
        );
        expect(_key('share-sync-run-item-transfer-task-502'), findsNothing);
        expect(_key('share-sync-run-item-download-task-502'), findsNothing);
        // Item 503 unknown raw fallback.
        expect(
          _textOfKey(tester, 'share-sync-run-item-action-503'),
          '未知动作（mystery_action）',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-item-status-503'),
          '未知状态（mystery_state）',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-item-target-503'),
          '目标：local:D:/Raw',
        );
        expect(_key('share-sync-run-item-error-503'), findsNothing);
        expect(_key('share-sync-run-item-reason-503'), findsNothing);
        expect(_key('share-sync-run-facets-run-items'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'run detail load-more shows loading guard then appends remaining items; failure keeps items and retry recovers',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository();
        await _open(tester, repo);
        await _tapAndSettle(tester, 'share-sync-toggle-runs-ss-anime');
        expect(_key('share-sync-run-detail-run-anime-completed'), findsNothing);
        await tester.ensureVisible(
          _key('share-sync-run-toggle-detail-run-anime-completed'),
        );
        await tester.pump();
        await tester.tap(
          _key('share-sync-run-toggle-detail-run-anime-completed'),
        );
        await tester.pumpAndSettle();
        expect(
          _key('share-sync-run-detail-run-anime-completed'),
          findsOneWidget,
        );
        expect(
          _textOfKey(tester, 'share-sync-run-items-count-run-anime-completed'),
          '已加载明细 10 / 共 12 条',
        );
        expect(_key('share-sync-run-item-1'), findsOneWidget);
        expect(_key('share-sync-run-item-10'), findsOneWidget);
        expect(_key('share-sync-run-item-11'), findsNothing);
        expect(
          _key('share-sync-run-detail-load-more-run-anime-completed'),
          findsOneWidget,
        );
        expect(
          _buttonText(
            tester,
            'share-sync-run-detail-load-more-run-anime-completed',
          ),
          '加载更多明细',
        );
        repo.latency = const Duration(milliseconds: 100);
        await tester.ensureVisible(
          _key('share-sync-run-detail-load-more-run-anime-completed'),
        );
        await tester.pump();
        await tester.tap(
          _key('share-sync-run-detail-load-more-run-anime-completed'),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1));
        expect(
          _enabled(
            tester,
            'share-sync-run-detail-load-more-run-anime-completed',
          ),
          isFalse,
        );
        expect(
          _buttonText(
            tester,
            'share-sync-run-detail-load-more-run-anime-completed',
          ),
          '正在加载更多明细…',
        );
        await tester.tap(
          _key('share-sync-run-detail-load-more-run-anime-completed'),
          warnIfMissed: false,
        );
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pumpAndSettle();
        expect(repo.listRunItemsCalls, 1);
        expect(repo.listRunItemsHistory.single.id, 'run-anime-completed');
        expect(repo.listRunItemsHistory.single.page, 2);
        expect(repo.listRunItemsHistory.single.pageSize, 10);
        expect(repo.listRunItemsHistory.single.status, isNull);
        expect(repo.listRunItemsHistory.single.action, isNull);
        expect(repo.listRunItemsHistory.single.q, isNull);
        expect(_key('share-sync-run-item-11'), findsOneWidget);
        expect(_key('share-sync-run-item-12'), findsOneWidget);
        expect(
          _key('share-sync-run-item-10'),
          findsOneWidget,
          reason: 'existing items kept/deduped',
        );
        expect(_textOfKey(tester, 'share-sync-run-item-action-12'), '排除');
        expect(
          _textOfKey(tester, 'share-sync-run-item-reason-12'),
          '原因：pattern:*.tmp',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-items-count-run-anime-completed'),
          '已加载明细 12 / 共 12 条',
        );
        expect(
          _key('share-sync-run-detail-load-more-run-anime-completed'),
          findsNothing,
        );

        // Fresh repo for failure/retry path.
        final FakeShareSyncRepository repo2 = FakeShareSyncRepository();
        await _open(tester, repo2);
        await _tapAndSettle(tester, 'share-sync-toggle-runs-ss-anime');
        await tester.ensureVisible(
          _key('share-sync-run-toggle-detail-run-anime-completed'),
        );
        await tester.pump();
        await tester.tap(
          _key('share-sync-run-toggle-detail-run-anime-completed'),
        );
        await tester.pumpAndSettle();
        repo2.listRunItemsError = const CoreException(
          code: 'internal',
          message: '明细分页失败',
          retryable: true,
        );
        await _tapAndSettle(
          tester,
          'share-sync-run-detail-load-more-run-anime-completed',
        );
        expect(repo2.listRunItemsCalls, 1);
        expect(
          _key('share-sync-run-detail-load-more-error-run-anime-completed'),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: _key(
              'share-sync-run-detail-load-more-error-run-anime-completed',
            ),
            matching: find.textContaining('明细分页失败'),
          ),
          findsOneWidget,
        );
        expect(_key('share-sync-run-item-10'), findsOneWidget);
        expect(_key('share-sync-run-item-11'), findsNothing);
        expect(
          _buttonText(
            tester,
            'share-sync-run-detail-load-more-run-anime-completed',
          ),
          '重试加载更多明细',
        );
        expect(
          _enabled(
            tester,
            'share-sync-run-detail-load-more-run-anime-completed',
          ),
          isTrue,
        );
        repo2.listRunItemsError = null;
        await _tapAndSettle(
          tester,
          'share-sync-run-detail-load-more-run-anime-completed',
        );
        expect(repo2.listRunItemsCalls, 2);
        expect(
          _key('share-sync-run-detail-load-more-error-run-anime-completed'),
          findsNothing,
        );
        expect(_key('share-sync-run-item-11'), findsOneWidget);
        expect(_key('share-sync-run-item-12'), findsOneWidget);
        expect(
          _key('share-sync-run-detail-load-more-run-anime-completed'),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('ShareSync create dialog', () {
    testWidgets(
      'new button opens dialog with defaults; local target swaps path field; cancel sends no request',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository();
        await _open(tester, repo);
        await _tapAndSettle(tester, 'share-sync-new-button');
        expect(_key('share-sync-create-dialog'), findsOneWidget);
        expect(_fieldText(tester, 'share-sync-create-name-field'), '');
        expect(_fieldText(tester, 'share-sync-create-url-field'), '');
        expect(_fieldText(tester, 'share-sync-create-password-field'), '');
        expect(_fieldText(tester, 'share-sync-create-path-field'), '/');
        expect(
          _fieldText(tester, 'share-sync-create-poll-interval-field'),
          '1800',
        );
        expect(
          _chipSelected(tester, 'share-sync-create-poll-mode-interval'),
          isTrue,
        );
        expect(
          _chipSelected(tester, 'share-sync-create-target-netdisk'),
          isTrue,
        );
        expect(
          _chipSelected(tester, 'share-sync-create-target-local'),
          isFalse,
        );
        expect(
          _chipSelected(tester, 'share-sync-create-conflict-versioned'),
          isTrue,
        );
        expect(
          _chipSelected(tester, 'share-sync-create-conflict-overwrite'),
          isFalse,
        );
        expect(
          _chipSelected(tester, 'share-sync-create-conflict-skip'),
          isFalse,
        );
        expect(
          tester
              .widget<Switch>(_key('share-sync-create-delete-missing-switch'))
              .value,
          isFalse,
        );
        expect(_key('share-sync-create-delete-missing-risk'), findsOneWidget);
        expect(_key('share-sync-create-conflict-note'), findsOneWidget);
        expect(_key('share-sync-create-error'), findsNothing);
        await _tapAndSettle(tester, 'share-sync-create-target-local');
        expect(_chipSelected(tester, 'share-sync-create-target-local'), isTrue);
        expect(_fieldText(tester, 'share-sync-create-path-field'), '');
        await _tapAndSettle(tester, 'share-sync-create-cancel');
        expect(_key('share-sync-create-dialog'), findsNothing);
        expect(repo.createCalls, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'validation rejects missing name/url, bad link, non-absolute/relative paths and invalid/short poll without calls',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository();
        await _open(tester, repo);
        await _tapAndSettle(tester, 'share-sync-new-button');
        await tester.enterText(_key('share-sync-create-path-field'), '/valid');
        await _tapAndSettle(tester, 'share-sync-create-submit');
        expect(repo.createCalls, 0);
        expect(_fieldError(tester, 'share-sync-create-name-field'), '请输入订阅名称');
        expect(_fieldError(tester, 'share-sync-create-url-field'), '请输入分享链接');
        expect(_fieldError(tester, 'share-sync-create-path-field'), isNull);
        expect(
          _fieldError(tester, 'share-sync-create-poll-interval-field'),
          isNull,
        );
        expect(_key('share-sync-create-error'), findsNothing);

        await tester.enterText(_key('share-sync-create-name-field'), '校验订阅');
        await tester.enterText(
          _key('share-sync-create-url-field'),
          'not-a-link',
        );
        await tester.enterText(
          _key('share-sync-create-path-field'),
          'no-leading-slash',
        );
        await tester.enterText(
          _key('share-sync-create-poll-interval-field'),
          'abc',
        );
        await _tapAndSettle(tester, 'share-sync-create-submit');
        expect(repo.createCalls, 0);
        expect(_fieldError(tester, 'share-sync-create-name-field'), isNull);
        expect(
          _fieldError(tester, 'share-sync-create-url-field'),
          '请输入有效的百度网盘分享链接（http/https 或 pan.baidu.com）',
        );
        expect(
          _fieldError(tester, 'share-sync-create-path-field'),
          '网盘目标路径必须以 / 开头',
        );
        expect(
          _fieldError(tester, 'share-sync-create-poll-interval-field'),
          '请输入有效的轮询间隔（整数秒）',
        );

        // URL accepts http(s) or pan.baidu.com links; poll must be >= 600.
        await tester.enterText(
          _key('share-sync-create-url-field'),
          'pan.baidu.com/s/1good',
        );
        await tester.enterText(_key('share-sync-create-path-field'), '/ok');
        await tester.enterText(
          _key('share-sync-create-poll-interval-field'),
          '599',
        );
        await _tapAndSettle(tester, 'share-sync-create-submit');
        expect(repo.createCalls, 0);
        expect(_fieldError(tester, 'share-sync-create-url-field'), isNull);
        expect(_fieldError(tester, 'share-sync-create-path-field'), isNull);
        expect(
          _fieldError(tester, 'share-sync-create-poll-interval-field'),
          '轮询间隔不能小于 600 秒',
        );
        await tester.enterText(
          _key('share-sync-create-poll-interval-field'),
          '0',
        );
        await _tapAndSettle(tester, 'share-sync-create-submit');
        expect(
          _fieldError(tester, 'share-sync-create-poll-interval-field'),
          '请输入有效的轮询间隔（整数秒）',
        );
        await tester.enterText(
          _key('share-sync-create-poll-interval-field'),
          '600',
        );
        await _tapAndSettle(tester, 'share-sync-create-submit');
        expect(
          repo.createCalls,
          1,
          reason: 'valid form at boundary 600 succeeds',
        );
        expect(_key('share-sync-create-dialog'), findsNothing);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();

        // Local target validation: empty then relative path; absolute path accepted.
        await _tapAndSettle(tester, 'share-sync-new-button');
        await _tapAndSettle(tester, 'share-sync-create-target-local');
        await tester.enterText(_key('share-sync-create-name-field'), '本地校验');
        await tester.enterText(
          _key('share-sync-create-url-field'),
          'https://pan.baidu.com/s/1localValid',
        );
        await _tapAndSettle(tester, 'share-sync-create-submit');
        expect(repo.createCalls, 1);
        expect(
          _fieldError(tester, 'share-sync-create-path-field'),
          '请输入本地保存目录',
        );
        await tester.enterText(
          _key('share-sync-create-path-field'),
          'relative/path',
        );
        await _tapAndSettle(tester, 'share-sync-create-submit');
        expect(repo.createCalls, 1);
        expect(
          _fieldError(tester, 'share-sync-create-path-field'),
          '请输入本地绝对路径（以 / 或盘符开头）',
        );
        await tester.enterText(
          _key('share-sync-create-path-field'),
          r'D:\ShareSync\Valid',
        );
        await _tapAndSettle(tester, 'share-sync-create-submit');
        expect(repo.createCalls, 2);
        expect(_key('share-sync-create-dialog'), findsNothing);
        expect(repo.createHistory.last.target.kind, ShareSyncTargetKind.local);
        expect(repo.createHistory.last.target.localPath, r'D:\ShareSync\Valid');
        expect(
          repo.createHistory.last.conflictStrategy,
          ShareSyncConflictStrategy.versioned,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'successful netdisk create shows loading/prevents duplicates, sends args, closes, toasts and refreshes overview/list',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository();
        await _open(tester, repo);
        await _tapAndSettle(tester, 'share-sync-new-button');
        await tester.enterText(
          _key('share-sync-create-name-field'),
          '  新追番订阅  ',
        );
        await tester.enterText(
          _key('share-sync-create-url-field'),
          '  https://pan.baidu.com/s/1newShare  ',
        );
        await tester.enterText(
          _key('share-sync-create-password-field'),
          '  ab12  ',
        );
        await tester.enterText(
          _key('share-sync-create-path-field'),
          '  /同步/新追番  ',
        );
        await _tapAndSettle(tester, 'share-sync-create-delete-missing-switch');
        expect(
          tester
              .widget<Switch>(_key('share-sync-create-delete-missing-switch'))
              .value,
          isTrue,
        );
        await tester.enterText(
          _key('share-sync-create-poll-interval-field'),
          '900',
        );
        repo.latency = const Duration(milliseconds: 100);
        await tester.ensureVisible(_key('share-sync-create-submit'));
        await tester.pump();
        await tester.tap(_key('share-sync-create-submit'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1));
        expect(_key('share-sync-create-dialog'), findsOneWidget);
        expect(_enabled(tester, 'share-sync-create-submit'), isFalse);
        expect(_enabled(tester, 'share-sync-create-cancel'), isFalse);
        expect(_buttonText(tester, 'share-sync-create-submit'), '正在创建…');
        expect(
          tester
              .widget<TextField>(_key('share-sync-create-name-field'))
              .enabled,
          isFalse,
        );
        expect(
          tester
              .widget<ChoiceChip>(_key('share-sync-create-conflict-overwrite'))
              .onSelected,
          isNull,
        );
        expect(
          tester
              .widget<Switch>(_key('share-sync-create-delete-missing-switch'))
              .onChanged,
          isNull,
        );
        expect(
          find.descendant(
            of: _key('share-sync-create-submit'),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        await tester.tap(_key('share-sync-create-submit'), warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pumpAndSettle();
        expect(repo.createCalls, 1);
        final FakeCreateShareSyncCall call = repo.createHistory.single;
        expect(call.name, '新追番订阅');
        expect(call.shareUrl, 'https://pan.baidu.com/s/1newShare');
        expect(call.password, 'ab12');
        expect(call.target.kind, ShareSyncTargetKind.netdisk);
        expect(call.target.remotePath, '/同步/新追番');
        expect(call.conflictStrategy, ShareSyncConflictStrategy.versioned);
        expect(call.deleteMissing, isTrue);
        expect(call.pollIntervalSecs, isNull);
        expect(call.pollConfig, isNotNull);
        expect(call.pollConfig!.enabled, isTrue);
        expect(call.pollConfig!.mode, ShareSyncPollMode.interval);
        expect(call.pollConfig!.intervalSecs, 900);
        expect(_key('share-sync-create-dialog'), findsNothing);
        expect(find.text('分享同步订阅已创建'), findsOneWidget);
        await tester.ensureVisible(
          _key('share-sync-subscription-card-share-sync-97001'),
        );
        expect(
          _key('share-sync-subscription-card-share-sync-97001'),
          findsOneWidget,
        );
        expect(find.text('新追番订阅'), findsOneWidget);
        expect(
          _key('share-sync-password-badge-share-sync-97001'),
          findsOneWidget,
        );
        expect(find.text('ab12'), findsNothing);
        expect(
          _textOfKey(tester, 'share-sync-target-text-share-sync-97001-0'),
          '网盘 → /同步/新追番',
        );
        expect(
          _textOfKey(tester, 'share-sync-conflict-text-share-sync-97001'),
          '冲突策略：版本化保留',
        );
        expect(
          _textOfKey(tester, 'share-sync-poll-summary-share-sync-97001'),
          '轮询：每 15 分钟',
        );
        expect(
          _key('share-sync-delete-missing-share-sync-97001'),
          findsOneWidget,
        );
        await _scrollToTop(tester);
        expect(_textOfKey(tester, 'share-sync-overview-total'), '4');
        expect(_textOfKey(tester, 'share-sync-overview-enabled'), '3');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'local target create with overwrite, no password, no delete-missing and default interval poll sends 1800 seconds',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository();
        await _open(tester, repo);
        await _tapAndSettle(tester, 'share-sync-new-button');
        await tester.enterText(_key('share-sync-create-name-field'), '本地素材');
        await tester.enterText(
          _key('share-sync-create-url-field'),
          'https://pan.baidu.com/s/1localShare',
        );
        await _tapAndSettle(tester, 'share-sync-create-target-local');
        await tester.enterText(
          _key('share-sync-create-path-field'),
          r'D:\ShareSync\New',
        );
        await _tapAndSettle(tester, 'share-sync-create-conflict-overwrite');
        expect(
          _chipSelected(tester, 'share-sync-create-conflict-overwrite'),
          isTrue,
        );
        await _tapAndSettle(tester, 'share-sync-create-submit');
        expect(repo.createCalls, 1);
        final FakeCreateShareSyncCall call = repo.createHistory.single;
        expect(call.name, '本地素材');
        expect(call.password, isNull);
        expect(call.target.kind, ShareSyncTargetKind.local);
        expect(call.target.localPath, r'D:\ShareSync\New');
        expect(call.target.mode, ShareSyncLocalMode.shareDirect);
        expect(call.conflictStrategy, ShareSyncConflictStrategy.overwrite);
        expect(call.deleteMissing, isFalse);
        expect(call.pollIntervalSecs, isNull);
        expect(call.pollConfig, isNotNull);
        expect(call.pollConfig!.enabled, isTrue);
        expect(call.pollConfig!.mode, ShareSyncPollMode.interval);
        expect(call.pollConfig!.intervalSecs, 1800);
        expect(_key('share-sync-create-dialog'), findsNothing);
        final ShareSyncSubscription created = repo.subscriptions.last;
        expect(created.id, 'share-sync-97001');
        expect(created.password, isNull);
        expect(created.pollConfig.intervalSecs, 1800);
        expect(
          _key('share-sync-subscription-card-share-sync-97001'),
          findsOneWidget,
        );
        expect(
          _textOfKey(tester, 'share-sync-target-text-share-sync-97001-0'),
          r'本地 → D:\ShareSync\New · 分享直下',
        );
        expect(
          _textOfKey(tester, 'share-sync-conflict-text-share-sync-97001'),
          '冲突策略：覆盖',
        );
        expect(
          _textOfKey(tester, 'share-sync-poll-summary-share-sync-97001'),
          '轮询：每 30 分钟',
        );
        expect(
          _key('share-sync-password-badge-share-sync-97001'),
          findsNothing,
        );
        expect(
          _key('share-sync-delete-missing-share-sync-97001'),
          findsNothing,
        );
        await _scrollToTop(tester);
        expect(_textOfKey(tester, 'share-sync-overview-total'), '4');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'create failure keeps every input/selection and shows Core message inline, then retry succeeds',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository();
        await _open(tester, repo);
        repo.createError = const CoreException(
          code: 'invalid_argument',
          message: '分享链接无效或已失效，请检查后重试',
          retryable: false,
        );
        await _tapAndSettle(tester, 'share-sync-new-button');
        await tester.enterText(_key('share-sync-create-name-field'), '失败保留样例');
        await tester.enterText(
          _key('share-sync-create-url-field'),
          'https://pan.baidu.com/s/1failThenOk',
        );
        await tester.enterText(
          _key('share-sync-create-password-field'),
          'k9k9',
        );
        await _tapAndSettle(tester, 'share-sync-create-target-local');
        await tester.enterText(
          _key('share-sync-create-path-field'),
          r'E:\Sync\KeepInput',
        );
        await _tapAndSettle(tester, 'share-sync-create-conflict-skip');
        await _tapAndSettle(tester, 'share-sync-create-delete-missing-switch');
        await tester.enterText(
          _key('share-sync-create-poll-interval-field'),
          '800',
        );
        await _tapAndSettle(tester, 'share-sync-create-submit');
        expect(repo.createCalls, 1);
        expect(_key('share-sync-create-dialog'), findsOneWidget);
        expect(_key('share-sync-create-error'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-create-error-text'),
          '分享链接无效或已失效，请检查后重试',
        );
        expect(_fieldText(tester, 'share-sync-create-name-field'), '失败保留样例');
        expect(
          _fieldText(tester, 'share-sync-create-url-field'),
          'https://pan.baidu.com/s/1failThenOk',
        );
        expect(_fieldText(tester, 'share-sync-create-password-field'), 'k9k9');
        expect(
          _fieldText(tester, 'share-sync-create-path-field'),
          r'E:\Sync\KeepInput',
        );
        expect(
          _fieldText(tester, 'share-sync-create-poll-interval-field'),
          '800',
        );
        expect(_chipSelected(tester, 'share-sync-create-target-local'), isTrue);
        expect(
          _chipSelected(tester, 'share-sync-create-conflict-skip'),
          isTrue,
        );
        expect(
          tester
              .widget<Switch>(_key('share-sync-create-delete-missing-switch'))
              .value,
          isTrue,
        );
        expect(_enabled(tester, 'share-sync-create-submit'), isTrue);
        expect(_enabled(tester, 'share-sync-create-cancel'), isTrue);
        expect(
          tester
              .widget<TextField>(_key('share-sync-create-name-field'))
              .enabled,
          isTrue,
        );
        expect(
          repo.subscriptions,
          hasLength(3),
          reason: 'failed create adds nothing',
        );

        // Retry (after fixing the backend) sends the preserved inputs and succeeds.
        repo.createError = null;
        await _tapAndSettle(tester, 'share-sync-create-submit');
        expect(repo.createCalls, 2);
        final List<FakeCreateShareSyncCall> history = repo.createHistory;
        expect(history[0].name, history[1].name);
        expect(history[0].shareUrl, history[1].shareUrl);
        expect(history[0].password, history[1].password);
        expect(history[0].target.localPath, history[1].target.localPath);
        expect(history[0].conflictStrategy, history[1].conflictStrategy);
        expect(history[0].deleteMissing, history[1].deleteMissing);
        expect(
          history[0].pollConfig?.intervalSecs,
          history[1].pollConfig?.intervalSecs,
        );
        expect(history[1].password, 'k9k9');
        expect(history[1].target.localPath, r'E:\Sync\KeepInput');
        expect(history[1].conflictStrategy, ShareSyncConflictStrategy.skip);
        expect(history[1].deleteMissing, isTrue);
        expect(history[1].pollIntervalSecs, isNull);
        expect(history[1].pollConfig!.mode, ShareSyncPollMode.interval);
        expect(history[1].pollConfig!.intervalSecs, 800);
        expect(_key('share-sync-create-dialog'), findsNothing);
        expect(
          _key('share-sync-subscription-card-share-sync-97001'),
          findsOneWidget,
        );
        expect(find.text('分享同步订阅已创建'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-poll-summary-share-sync-97001'),
          '轮询：每 800 秒',
        );
        expect(
          _textOfKey(tester, 'share-sync-conflict-text-share-sync-97001'),
          '冲突策略：跳过',
        );
        expect(
          _key('share-sync-delete-missing-share-sync-97001'),
          findsOneWidget,
        );
        await _scrollToTop(tester);
        expect(_textOfKey(tester, 'share-sync-overview-total'), '4');
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('ShareSync layout & account isolation', () {
    testWidgets(
      'phone 400x860 renders cards, expanded runs/subtasks/details, load-more and scrollable create dialog without overflow',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository();
        await _open(tester, repo, size: const Size(400, 860));
        expect(_key('share-sync-page'), findsOneWidget);
        expect(tester.widget(_key('share-sync-new-button')), isA<IconButton>());
        expect(
          tester.widget(_key('share-sync-refresh-button')),
          isA<IconButton>(),
        );
        expect(_key('share-sync-overview-panel'), findsOneWidget);
        expect(_key('share-sync-subscription-card-ss-anime'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await _tapAndSettle(tester, 'share-sync-toggle-runs-ss-anime');
        expect(_key('share-sync-runs-section-ss-anime'), findsOneWidget);
        expect(_key('share-sync-subtask-sub-dl-anime-03'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(
          _key('share-sync-run-toggle-detail-run-anime-completed'),
        );
        await tester.pump();
        await tester.tap(
          _key('share-sync-run-toggle-detail-run-anime-completed'),
        );
        await tester.pumpAndSettle();
        expect(
          _key('share-sync-run-detail-run-anime-completed'),
          findsOneWidget,
        );
        expect(_key('share-sync-run-item-1'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(
          _key('share-sync-run-detail-load-more-run-anime-completed'),
        );
        await tester.pump();
        await tester.tap(
          _key('share-sync-run-detail-load-more-run-anime-completed'),
        );
        await tester.pumpAndSettle();
        expect(_key('share-sync-run-item-12'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Create dialog on phone: long values, local target, toggle switch, scroll, cancel.
        await _tapAndSettle(tester, 'share-sync-new-button');
        expect(_key('share-sync-create-dialog'), findsOneWidget);
        await tester.enterText(
          _key('share-sync-create-name-field'),
          '手机上的较长同步订阅名称用于验证布局不会溢出',
        );
        await tester.enterText(
          _key('share-sync-create-url-field'),
          'https://pan.baidu.com/s/1veryLongMobileShareLinkForLayout',
        );
        await tester.enterText(
          _key('share-sync-create-password-field'),
          'ab12',
        );
        await _tapAndSettle(tester, 'share-sync-create-target-local');
        await tester.enterText(
          _key('share-sync-create-path-field'),
          r'D:\VeryLongFolderName\Nested\ShareSync',
        );
        await _tapAndSettle(tester, 'share-sync-create-target-netdisk');
        await tester.enterText(
          _key('share-sync-create-path-field'),
          '/一个较长云端路径/嵌套目录/分享同步',
        );
        await _tapAndSettle(tester, 'share-sync-create-delete-missing-switch');
        await tester.enterText(
          _key('share-sync-create-poll-interval-field'),
          '1200',
        );
        expect(tester.takeException(), isNull);
        await _tapAndSettle(tester, 'share-sync-create-cancel');
        expect(_key('share-sync-create-dialog'), findsNothing);
        expect(repo.createCalls, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'desktop 1440x900 expands all demo subscriptions/runs and detail without overflow',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository();
        await _open(tester, repo, size: const Size(1440, 900));
        expect(_key('share-sync-page'), findsOneWidget);
        expect(_key('share-sync-overview-panel'), findsOneWidget);
        for (final String id in <String>[
          demoShareSyncAnimeId,
          demoShareSyncLocalId,
          demoShareSyncInvalidId,
        ]) {
          await _tapAndSettle(tester, 'share-sync-toggle-runs-$id');
          expect(_key('share-sync-runs-section-$id'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
        await tester.ensureVisible(
          _key('share-sync-run-toggle-detail-run-local-partial'),
        );
        await tester.pump();
        await tester.tap(
          _key('share-sync-run-toggle-detail-run-local-partial'),
        );
        await tester.pumpAndSettle();
        expect(_key('share-sync-run-detail-run-local-partial'), findsOneWidget);
        expect(_key('share-sync-run-item-103'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-run-item-error-103'),
          '错误：download failed: quota_full',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-item-reason-103'),
          '原因：quota_full',
        );
        expect(
          _textOfKey(tester, 'share-sync-run-item-download-task-103'),
          '下载任务：dl-local-3',
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'switching accounts disposes old share-sync repository/providers and shows only the new account subscription',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          additionalAccounts: const <AuthUser>[_secondUser],
        );
        final List<FakeShareSyncRepository> repos = <FakeShareSyncRepository>[];
        final List<bool> disposed = <bool>[];
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1100),
          overrides: <Override>[
            authRepositoryProvider.overrideWithValue(auth),
            shareSyncRepositoryProvider.overrideWith((Ref ref) {
              final int index = repos.length;
              final FakeShareSyncRepository repo = FakeShareSyncRepository(
                seedDemo: false,
                initialSubscriptions: <ShareSyncSubscription>[
                  _sub(
                    id: 'account-sub-$index',
                    name: index == 0 ? '旧账号同步订阅' : '新账号同步订阅',
                  ),
                ],
                initialRuns: <String, List<ShareSyncRun>>{
                  'account-sub-$index': <ShareSyncRun>[
                    _run(id: 'account-run-$index'),
                  ],
                },
                initialSubtasks: <String, List<ShareSyncSubtask>>{
                  'account-sub-$index': <ShareSyncSubtask>[
                    _subtask(taskId: 'account-task-$index'),
                  ],
                },
              );
              repos.add(repo);
              disposed.add(false);
              ref.onDispose(() => disposed[index] = true);
              return repo;
            }),
          ],
        );
        await goTo(tester, harness, '/share-sync');
        expect(find.text('旧账号同步订阅'), findsOneWidget);
        expect(find.text('新账号同步订阅'), findsNothing);
        expect(repos, hasLength(1));
        expect(repos.first.listSubscriptionsCalls, 1);
        expect(disposed.first, isFalse);
        // Expand old account data so runs/subtasks/detail providers are live.
        await _tapAndSettle(tester, 'share-sync-toggle-runs-account-sub-0');
        expect(_key('share-sync-run-card-account-run-0'), findsOneWidget);
        expect(_key('share-sync-subtask-account-task-0'), findsOneWidget);
        expect(repos.first.listRunsCalls, 1);
        expect(repos.first.listSubtasksCalls, 1);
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
        expect(find.text('旧账号同步订阅'), findsNothing);
        await goTo(tester, harness, '/share-sync');
        expect(find.text('新账号同步订阅'), findsOneWidget);
        expect(find.text('旧账号同步订阅'), findsNothing);
        final FakeShareSyncRepository active =
            harness.container.read(shareSyncRepositoryProvider)
                as FakeShareSyncRepository;
        expect(active, isNot(same(repos.first)));
        expect(
          repos.first.listSubscriptionsCalls,
          1,
          reason: 'old repo is not reused',
        );
        expect(_key('share-sync-subtask-account-task-0'), findsNothing);
        expect(
          _key(
            'share-sync-subscription-card-${active.subscriptions.single.id}',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'logout and re-login dispose share-sync state and reload fresh subscriptions for the new session',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          cookieUser: demoAuthUser,
        );
        final List<FakeShareSyncRepository> repos = <FakeShareSyncRepository>[];
        final List<bool> disposed = <bool>[];
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1100),
          overrides: <Override>[
            authRepositoryProvider.overrideWithValue(auth),
            shareSyncRepositoryProvider.overrideWith((Ref ref) {
              final int index = repos.length;
              final FakeShareSyncRepository repo = FakeShareSyncRepository(
                seedDemo: false,
                initialSubscriptions: <ShareSyncSubscription>[
                  _sub(
                    id: 'session-sub-$index',
                    name: index == 0 ? '登出前同步订阅' : '重登后同步订阅',
                  ),
                ],
                initialRuns: const <String, List<ShareSyncRun>>{},
                initialSubtasks: const <String, List<ShareSyncSubtask>>{},
              );
              repos.add(repo);
              disposed.add(false);
              ref.onDispose(() => disposed[index] = true);
              return repo;
            }),
          ],
        );
        await goTo(tester, harness, '/share-sync');
        expect(find.text('登出前同步订阅'), findsOneWidget);
        expect(repos, hasLength(1));
        await _tapAndSettle(tester, 'share-sync-toggle-runs-session-sub-0');
        expect(repos.first.listRunsCalls, 1);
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
          'BDUSS=relogin-share-sync',
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('login-cookie-submit')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(LoginPage), findsNothing);
        expect(repos.length, greaterThan(1));
        await goTo(tester, harness, '/share-sync');
        expect(find.text('重登后同步订阅'), findsOneWidget);
        expect(find.text('登出前同步订阅'), findsNothing);
        expect(repos.first.listSubscriptionsCalls, 1);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
