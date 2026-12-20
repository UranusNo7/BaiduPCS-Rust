import 'dart:async';
import 'dart:convert';

import 'package:baidupcs_app/core/utils/app_formatters.dart';
import 'package:baidupcs_app/data/core_events.dart';
import 'package:baidupcs_app/data/fake_auth_repository.dart';
import 'package:baidupcs_app/data/fake_core_events_source.dart';
import 'package:baidupcs_app/data/fake_share_sync_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/features/auth/auth_controller.dart';
import 'package:baidupcs_app/features/share_sync/share_sync_controller.dart';
import 'package:baidupcs_app/features/share_sync/share_sync_page.dart';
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

ShareSyncTarget _netdisk(String path) => ShareSyncTarget(
  kind: ShareSyncTargetKind.netdisk,
  rawKind: 'netdisk',
  remotePath: path,
);

ShareSyncSubscription _sub({
  required String id,
  String name = '动画订阅',
  String shareUrl = 'https://pan.baidu.com/s/1testSub',
  bool enabled = true,
  bool linkInvalid = false,
}) {
  return ShareSyncSubscription(
    id: id,
    ownerUid: 10001,
    name: name,
    shareUrl: shareUrl,
    targets: <ShareSyncTarget>[_netdisk('/同步/追番')],
    conflictStrategy: ShareSyncConflictStrategy.versioned,
    rawConflictStrategy: 'versioned',
    enabled: enabled,
    linkInvalid: linkInvalid,
    createdAt: DateTime.utc(2026, 12, 14, 8),
    updatedAt: DateTime.utc(2026, 12, 17, 22, 30),
    rawMap: <String, dynamic>{'id': id, 'name': name, 'enabled': enabled},
  );
}

ShareSyncRun _run({
  required String id,
  ShareSyncRunStatus status = ShareSyncRunStatus.completed,
  String? phase,
  String? error,
  int total = 12,
  int added = 5,
  int modified = 3,
  int removed = 1,
  int failed = 0,
  DateTime? finishedAt,
}) {
  return ShareSyncRun(
    id: id,
    startedAt: DateTime.utc(2026, 12, 18, 1),
    finishedAt:
        finishedAt ??
        (status.isActive ? null : DateTime.utc(2026, 12, 18, 1, 5)),
    status: status,
    rawStatus: status.wireValue,
    totalCount: total,
    addedCount: added,
    modifiedCount: modified,
    removedCount: removed,
    failedCount: failed,
    error: error,
    phase: phase,
  );
}

ShareSyncRunItem _item({
  required int id,
  String path = '/动画/第01话.mp4',
  String action = 'added',
  String target = 'netdisk:/同步/追番',
  String status = 'completed',
  String? transferTaskId,
  String? downloadTaskId,
  String? error,
}) {
  return ShareSyncRunItem(
    id: id,
    path: path,
    action: ShareSyncAction.fromWire(action),
    rawAction: action,
    target: target,
    status: ShareSyncItemStatus.fromWire(status),
    rawStatus: status,
    transferTaskId: transferTaskId,
    downloadTaskId: downloadTaskId,
    error: error,
  );
}

ShareSyncSubtask _subtask({
  required String taskId,
  String name = '下载 第01话.mp4',
  String kind = 'download',
  String status = 'downloading',
  int downloaded = 2 * 1024 * 1024,
  int total = 8 * 1024 * 1024,
  double progress = 25,
  int speed = 512 * 1024,
  int? etaSeconds = 12,
  String? parentTaskId = 'run-active',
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
    parentTaskId: parentTaskId,
    ownerUid: 10001,
  );
}

/// Delegates to the fake share-sync repository, optionally holding a read
/// snapshot at a Completer, plus an optional gate for cancelScan.
class _GatedShareSyncRepository extends FakeShareSyncRepository {
  _GatedShareSyncRepository({
    required super.initialSubscriptions,
    super.initialRuns,
    super.initialItems,
    super.initialSubtasks,
  }) : super(seedDemo: false);

  final Set<String> _holdNext = <String>{};
  final Map<String, Completer<void>> _gates = <String, Completer<void>>{};
  final Map<String, int> heldStarts = <String, int>{};
  Completer<void>? cancelGate;

  void holdNext(String operation, {Completer<void>? gate}) {
    _holdNext.add(operation);
    if (gate != null) _gates[operation] = gate;
  }

  Future<T> _maybeHold<T>(String operation, T snapshot) async {
    if (!_holdNext.remove(operation)) return snapshot;
    heldStarts[operation] = (heldStarts[operation] ?? 0) + 1;
    final Completer<void>? gate = _gates.remove(operation);
    if (gate != null) await gate.future;
    return snapshot;
  }

  @override
  Future<List<ShareSyncSubscription>> listSubscriptions() async =>
      _maybeHold('listSubscriptions', await super.listSubscriptions());

  @override
  Future<List<ShareSyncRun>> listRuns(
    String id, {
    int page = 1,
    int pageSize = 10,
  }) async => _maybeHold(
    'listRuns',
    await super.listRuns(id, page: page, pageSize: pageSize),
  );

  @override
  Future<ShareSyncRunDetail> getRun(
    String runId, {
    int page = 1,
    int pageSize = 10,
    String? status,
    String? action,
    String? q,
  }) async => _maybeHold(
    'getRun',
    await super.getRun(
      runId,
      page: page,
      pageSize: pageSize,
      status: status,
      action: action,
      q: q,
    ),
  );

  @override
  Future<ShareSyncRunItemsPage> listRunItems(
    String runId, {
    int page = 1,
    int pageSize = 10,
    String? status,
    String? action,
    String? q,
  }) async => _maybeHold(
    'listRunItems',
    await super.listRunItems(
      runId,
      page: page,
      pageSize: pageSize,
      status: status,
      action: action,
      q: q,
    ),
  );

  @override
  Future<List<ShareSyncSubtask>> listSubtasks(String id) async =>
      _maybeHold('listSubtasks', await super.listSubtasks(id));

  @override
  Future<ShareSyncCancelResult> cancelScan(String id, {String? runId}) async {
    final Completer<void>? gate = cancelGate;
    if (gate != null) {
      heldStarts['cancelScan'] = (heldStarts['cancelScan'] ?? 0) + 1;
      await gate.future;
    }
    return super.cancelScan(id, runId: runId);
  }
}

class _ShareLiveHarness {
  _ShareLiveHarness({
    required this.app,
    required this.repo,
    required this.source,
  });

  final AppHarness app;
  final _GatedShareSyncRepository repo;
  final FakeCoreEventsSource source;
}

Future<_ShareLiveHarness> _open(
  WidgetTester tester, {
  required List<ShareSyncSubscription> subscriptions,
  Map<String, List<ShareSyncRun>>? runs,
  Map<String, List<ShareSyncRunItem>>? items,
  Map<String, List<ShareSyncSubtask>>? subtasks,
  Size size = const Size(1440, 1600),
  _GatedShareSyncRepository? repo,
  FakeCoreEventsSource? source,
}) async {
  final FakeCoreEventsSource events = source ?? FakeCoreEventsSource();
  final _GatedShareSyncRepository repository =
      repo ??
      _GatedShareSyncRepository(
        initialSubscriptions: subscriptions,
        initialRuns: runs ?? const <String, List<ShareSyncRun>>{},
        initialItems: items ?? const <String, List<ShareSyncRunItem>>{},
        initialSubtasks: subtasks ?? const <String, List<ShareSyncSubtask>>{},
      );
  final AppHarness app = await pumpTestApp(
    tester,
    size: size,
    overrides: <Override>[
      shareSyncRepositoryProvider.overrideWithValue(repository),
      coreEventsSourceProvider.overrideWithValue(events),
    ],
  );
  await goTo(tester, app, '/share-sync');
  return _ShareLiveHarness(app: app, repo: repository, source: events);
}

Finder _key(String key) => find.byKey(ValueKey<String>(key));

String _textOfKey(WidgetTester tester, String key) {
  return tester.widget<Text>(_key(key)).data ?? '';
}

Future<void> _tapKey(
  WidgetTester tester,
  String key, {
  bool settle = true,
}) async {
  await tester.ensureVisible(_key(key));
  await tester.pump();
  await tester.tap(_key(key));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

Future<void> _expandSub(WidgetTester tester, String subId) async {
  await _tapKey(tester, 'share-sync-toggle-runs-$subId');
}

Future<void> _openDetail(WidgetTester tester, String runId) async {
  await _tapKey(tester, 'share-sync-run-toggle-detail-$runId');
}

CoreEvent _shareEvent(
  String type, {
  String subId = 'sub-a',
  String? runId,
  int seq = 1,
  Map<String, Object?>? extra,
}) {
  return CoreEvent(
    seq: seq,
    category: 'share_sync',
    eventType: type,
    taskId: subId,
    isActive: true,
    payloadJson: jsonEncode(<String, Object?>{
      'category': 'share_sync',
      'event': <String, Object?>{
        'type': type,
        'subscription_id': subId,
        'run_id': ?runId,
        ...?extra,
      },
    }),
  );
}

CoreEvent _coreControlEvent(String type) {
  return CoreEvent(
    seq: 0,
    category: 'core',
    eventType: type,
    taskId: 'core',
    isActive: false,
    payloadJson: type == 'lagged' ? '{"skipped":5}' : '{}',
  );
}

CoreEvent _otherEvent(String category, String type) {
  return CoreEvent(
    seq: 99,
    category: category,
    eventType: type,
    taskId: 'other',
    isActive: true,
    payloadJson: '{}',
  );
}

Future<void> _deliver(
  WidgetTester tester,
  FakeCoreEventsSource source,
  CoreEvent event,
) async {
  source.emit(event);
  await tester.pump();
}

Future<void> _pumpWindow(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 470));
  await tester.pump();
  await tester.pumpAndSettle();
}

int _runCallsFor(_GatedShareSyncRepository repo, String id) => repo
    .listRunsHistory
    .where((FakeShareSyncPagingCall c) => c.id == id)
    .length;

int _subtaskCallsFor(_GatedShareSyncRepository repo, String id) =>
    repo.listSubtasksIds.where((String value) => value == id).length;

int _detailCallsFor(_GatedShareSyncRepository repo, String runId) => repo
    .getRunHistory
    .where((FakeShareSyncRunItemsCall c) => c.id == runId)
    .length;

void main() {
  group('Share sync live refresh · coalescing / scope / summary data', () {
    testWidgets(
      'progress burst merges into ONE silent refresh of subscriptions, loaded runs/subtasks for the target only; no detail prefetch; unexpanded subscription untouched; other families ignored; UI/summary update with no skeleton',
      (tester) async {
        final ShareSyncSubscription subA = _sub(id: 'sub-a', name: '动画订阅');
        final ShareSyncSubscription subB = _sub(id: 'sub-b', name: '资料订阅');
        final _ShareLiveHarness h = await _open(
          tester,
          subscriptions: <ShareSyncSubscription>[subA, subB],
          runs: <String, List<ShareSyncRun>>{
            'sub-a': <ShareSyncRun>[
              _run(
                id: 'r-active',
                status: ShareSyncRunStatus.running,
                phase: 'scanning',
              ),
              _run(id: 'r-old'),
            ],
            'sub-b': <ShareSyncRun>[
              _run(id: 'r-b', status: ShareSyncRunStatus.running),
            ],
          },
          items: <String, List<ShareSyncRunItem>>{
            'r-active': <ShareSyncRunItem>[_item(id: 1)],
          },
          subtasks: <String, List<ShareSyncSubtask>>{
            'sub-a': <ShareSyncSubtask>[
              _subtask(
                taskId: 'task-dl-1',
                name: '下载 第01话.mp4',
                parentTaskId: 'r-active',
              ),
            ],
            'sub-b': <ShareSyncSubtask>[
              _subtask(taskId: 'task-b', name: '下载 资料.zip'),
            ],
          },
        );
        await _expandSub(tester, 'sub-a');
        expect(_key('share-sync-runs-section-sub-a'), findsOneWidget);
        expect(_textOfKey(tester, 'share-sync-run-status-r-active'), '运行中');
        expect(
          _textOfKey(tester, 'share-sync-subtask-percent-task-dl-1'),
          '25%',
        );
        expect(_textOfKey(tester, 'share-sync-overview-running'), '1');

        final int subsBefore = h.repo.listSubscriptionsCalls;
        final int runsABefore = _runCallsFor(h.repo, 'sub-a');
        final int runsBBefore = _runCallsFor(h.repo, 'sub-b');
        final int subtasksABefore = _subtaskCallsFor(h.repo, 'sub-a');
        final int subtasksBBefore = _subtaskCallsFor(h.repo, 'sub-b');
        expect(runsABefore, 1);
        expect(runsBBefore, 0);
        expect(subtasksABefore, 1);
        expect(subtasksBBefore, 0);
        expect(h.repo.getRunCalls, 0);
        expect(h.repo.listRunItemsCalls, 0);

        // Other families + heartbeat never refresh share-sync data.
        for (final CoreEvent other in <CoreEvent>[
          _otherEvent('backup', 'progress'),
          _otherEvent('upload', 'progress'),
          const CoreEvent(
            seq: 8,
            category: 'core',
            eventType: 'heartbeat',
            taskId: 'core',
            isActive: false,
            payloadJson: '{}',
          ),
        ]) {
          await _deliver(tester, h.source, other);
        }
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pumpAndSettle();
        expect(h.repo.listSubscriptionsCalls, subsBefore);
        expect(_runCallsFor(h.repo, 'sub-a'), runsABefore);
        expect(_subtaskCallsFor(h.repo, 'sub-a'), subtasksABefore);

        // Server-side changes for the refresh to pick up.
        h.repo.replaceSubscriptions(<ShareSyncSubscription>[
          _sub(id: 'sub-a', name: '动画订阅·已更新', enabled: false),
          subB,
        ]);
        h.repo.setRunsForSubscription('sub-a', <ShareSyncRun>[
          _run(id: 'r-active'),
          _run(id: 'r-old'),
        ]);
        h.repo.setRunsForSubscription('sub-b', <ShareSyncRun>[_run(id: 'r-b')]);
        h.repo.setItemsForRun('r-active', <ShareSyncRunItem>[
          _item(id: 1, status: 'failed', error: '不应预取'),
        ]);
        h.repo.setSubtasksForSubscription('sub-a', <ShareSyncSubtask>[
          _subtask(
            taskId: 'task-dl-1',
            name: '下载 第01话.mp4',
            downloaded: 6 * 1024 * 1024,
            progress: 75,
            speed: 1024 * 1024,
            parentTaskId: 'r-active',
          ),
        ]);
        h.repo.setSubtasksForSubscription('sub-b', <ShareSyncSubtask>[
          _subtask(taskId: 'task-b', name: '不应刷新'),
        ]);

        for (int i = 0; i < 5; i++) {
          h.source.emit(
            _shareEvent(
              i.isEven ? 'scan_progress' : 'item_progress',
              subId: 'sub-a',
              runId: 'r-active',
              seq: i + 1,
              extra: <String, Object?>{'dirs_done': i, 'files_seen': i * 10},
            ),
          );
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(h.repo.listSubscriptionsCalls, subsBefore);
        expect(_runCallsFor(h.repo, 'sub-a'), runsABefore);
        expect(_textOfKey(tester, 'share-sync-run-status-r-active'), '运行中');
        await tester.pump(const Duration(milliseconds: 270));
        await tester.pump();
        await tester.pumpAndSettle();

        expect(h.repo.listSubscriptionsCalls, subsBefore + 1);
        expect(_runCallsFor(h.repo, 'sub-a'), runsABefore + 1);
        expect(_subtaskCallsFor(h.repo, 'sub-a'), subtasksABefore + 1);
        expect(_runCallsFor(h.repo, 'sub-b'), runsBBefore);
        expect(_subtaskCallsFor(h.repo, 'sub-b'), subtasksBBefore);
        expect(h.repo.getRunCalls, 0);
        expect(h.repo.listRunItemsCalls, 0);
        expect(h.repo.listRunsHistory.last.id, 'sub-a');
        expect(h.repo.listRunsHistory.last.page, 1);
        expect(h.repo.listRunsHistory.last.pageSize, 10);
        expect(h.repo.listSubtasksIds.last, 'sub-a');

        expect(
          find.descendant(
            of: _key('share-sync-subscription-card-sub-a'),
            matching: find.text('动画订阅·已更新'),
          ),
          findsOneWidget,
        );
        expect(_textOfKey(tester, 'share-sync-overview-enabled'), '1');
        expect(_textOfKey(tester, 'share-sync-overview-running'), '0');
        expect(_textOfKey(tester, 'share-sync-overview-subtasks'), '1');
        expect(_textOfKey(tester, 'share-sync-run-status-r-active'), '已完成');
        expect(
          _textOfKey(tester, 'share-sync-runs-count-sub-a'),
          '运行历史（已加载 2 条）',
        );
        expect(
          _textOfKey(tester, 'share-sync-subtask-percent-task-dl-1'),
          '75%',
        );
        expect(
          _textOfKey(tester, 'share-sync-subtask-progress-task-dl-1'),
          '${AppFormatters.bytes(6 * 1024 * 1024)} / ${AppFormatters.bytes(8 * 1024 * 1024)}',
        );
        expect(
          _textOfKey(tester, 'share-sync-subtask-speed-task-dl-1'),
          '速度 ${AppFormatters.speed(1024 * 1024)}',
        );

        expect(_key('share-sync-overview-skeleton'), findsNothing);
        expect(_key('share-sync-subscriptions-skeleton'), findsNothing);
        expect(_key('share-sync-subscriptions-error'), findsNothing);
        expect(_key('share-sync-runs-skeleton'), findsNothing);
        expect(_key('share-sync-runs-error-sub-a'), findsNothing);
        expect(_key('share-sync-subtasks-loading-sub-a'), findsNothing);
        expect(_key('share-sync-subtasks-error-sub-a'), findsNothing);
        expect(_key('share-sync-runs-section-sub-a'), findsOneWidget);
        expect(
          h.app.container.read(shareSyncSubscriptionsProvider).hasError,
          isFalse,
        );
        expect(
          h.app.container.read(shareSyncRunsProvider('sub-a')).hasError,
          isFalse,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'subscription_created/updated and subscription_deleted maintain list consistency and cleanup: target filtering avoids unloaded details, deleted subscription/runs/detail vanish and later events for it do nothing',
      (tester) async {
        final ShareSyncSubscription subA = _sub(id: 'sub-a', name: '动画订阅');
        final ShareSyncSubscription subB = _sub(id: 'sub-b', name: '资料订阅');
        final _ShareLiveHarness h = await _open(
          tester,
          subscriptions: <ShareSyncSubscription>[subA, subB],
          runs: <String, List<ShareSyncRun>>{
            'sub-a': <ShareSyncRun>[
              _run(id: 'r-a', status: ShareSyncRunStatus.running),
            ],
            'sub-b': <ShareSyncRun>[_run(id: 'r-b')],
          },
          items: <String, List<ShareSyncRunItem>>{
            'r-a': <ShareSyncRunItem>[_item(id: 11)],
          },
          subtasks: <String, List<ShareSyncSubtask>>{
            'sub-a': <ShareSyncSubtask>[_subtask(taskId: 'task-a')],
          },
        );
        await _expandSub(tester, 'sub-a');
        await _openDetail(tester, 'r-a');
        expect(_key('share-sync-run-detail-r-a'), findsOneWidget);
        expect(h.repo.getRunCalls, 1);

        // --- SubscriptionCreated for a not-expanded subscription: only the
        // subscription list refreshes; loaded sub-a/sub-b providers stay lazy.
        final ShareSyncSubscription subNew = _sub(id: 'sub-new', name: '新订阅');
        h.repo.replaceSubscriptions(<ShareSyncSubscription>[
          subA,
          subB,
          subNew,
        ]);
        int subsCalls = h.repo.listSubscriptionsCalls;
        int aRuns = _runCallsFor(h.repo, 'sub-a');
        int aSubtasks = _subtaskCallsFor(h.repo, 'sub-a');
        int detailCalls = h.repo.getRunCalls;
        await _deliver(
          tester,
          h.source,
          _shareEvent('subscription_created', subId: 'sub-new', seq: 1),
        );
        await _pumpWindow(tester);
        expect(h.repo.listSubscriptionsCalls, subsCalls + 1);
        expect(_key('share-sync-subscription-card-sub-new'), findsOneWidget);
        expect(_runCallsFor(h.repo, 'sub-a'), aRuns);
        expect(_subtaskCallsFor(h.repo, 'sub-a'), aSubtasks);
        expect(h.repo.getRunCalls, detailCalls);
        expect(_runCallsFor(h.repo, 'sub-new'), 0);
        expect(_subtaskCallsFor(h.repo, 'sub-new'), 0);
        expect(_textOfKey(tester, 'share-sync-overview-total'), '3');

        // --- SubscriptionUpdated (no run_id) for expanded sub-a: its loaded
        // runs/subtasks and open details refresh, other subscriptions do not.
        h.repo.replaceSubscriptions(<ShareSyncSubscription>[
          _sub(id: 'sub-a', name: '动画订阅·更新'),
          subB,
          subNew,
        ]);
        subsCalls = h.repo.listSubscriptionsCalls;
        aRuns = _runCallsFor(h.repo, 'sub-a');
        aSubtasks = _subtaskCallsFor(h.repo, 'sub-a');
        detailCalls = h.repo.getRunCalls;
        final int bRuns = _runCallsFor(h.repo, 'sub-b');
        await _deliver(
          tester,
          h.source,
          _shareEvent('subscription_updated', subId: 'sub-a', seq: 2),
        );
        await _pumpWindow(tester);
        expect(h.repo.listSubscriptionsCalls, subsCalls + 1);
        expect(_runCallsFor(h.repo, 'sub-a'), aRuns + 1);
        expect(_subtaskCallsFor(h.repo, 'sub-a'), aSubtasks + 1);
        expect(h.repo.getRunCalls, detailCalls + 1);
        expect(_runCallsFor(h.repo, 'sub-b'), bRuns);
        expect(
          find.descendant(
            of: _key('share-sync-subscription-card-sub-a'),
            matching: find.text('动画订阅·更新'),
          ),
          findsOneWidget,
        );
        expect(_key('share-sync-run-detail-r-a'), findsOneWidget);

        // --- SubscriptionDeleted: list drops it, page prunes expansions and
        // details, and stale runs/subtasks/detail responses cannot resurrect it.
        h.repo.replaceSubscriptions(<ShareSyncSubscription>[subB, subNew]);
        h.repo.setRunsForSubscription('sub-a', const <ShareSyncRun>[]);
        h.repo.setSubtasksForSubscription('sub-a', const <ShareSyncSubtask>[]);
        h.repo.setItemsForRun('r-a', const <ShareSyncRunItem>[]);
        subsCalls = h.repo.listSubscriptionsCalls;
        await _deliver(
          tester,
          h.source,
          _shareEvent('subscription_deleted', subId: 'sub-a', seq: 3),
        );
        await _pumpWindow(tester);
        expect(h.repo.listSubscriptionsCalls, subsCalls + 1);
        expect(_key('share-sync-subscription-card-sub-a'), findsNothing);
        expect(find.text('动画订阅·更新'), findsNothing);
        expect(_key('share-sync-runs-section-sub-a'), findsNothing);
        expect(_key('share-sync-run-detail-r-a'), findsNothing);
        expect(_key('share-sync-subtasks-sub-a'), findsNothing);
        expect(_key('share-sync-subscription-card-sub-b'), findsOneWidget);
        expect(_key('share-sync-subscription-card-sub-new'), findsOneWidget);
        expect(
          h.app.container
              .read(shareSyncSubscriptionsProvider)
              .value!
              .map((ShareSyncSubscription s) => s.id),
          <String>['sub-b', 'sub-new'],
        );
        expect(_textOfKey(tester, 'share-sync-overview-total'), '2');
        expect(_key('share-sync-subscriptions-skeleton'), findsNothing);
        expect(_key('share-sync-subscriptions-error'), findsNothing);

        // A late event for the deleted subscription only refreshes the list;
        // no ghost runs/subtasks/detail providers are recreated/refreshed.
        final int runsAfterDelete = h.repo.listRunsCalls;
        final int subtasksAfterDelete = h.repo.listSubtasksCalls;
        final int getRunAfterDelete = h.repo.getRunCalls;
        subsCalls = h.repo.listSubscriptionsCalls;
        await _deliver(
          tester,
          h.source,
          _shareEvent('item_progress', subId: 'sub-a', runId: 'r-a', seq: 4),
        );
        await _pumpWindow(tester);
        expect(h.repo.listSubscriptionsCalls, subsCalls + 1);
        expect(h.repo.listRunsCalls, runsAfterDelete);
        expect(h.repo.listSubtasksCalls, subtasksAfterDelete);
        expect(h.repo.getRunCalls, getRunAfterDelete);
        expect(_key('share-sync-subscription-card-sub-a'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'core/lagged and core/resync refresh all loaded subscriptions/runs/subtasks/open details immediately, ignore collapsed/unopened providers, cancel pending windows',
      (tester) async {
        final _ShareLiveHarness h = await _open(
          tester,
          subscriptions: <ShareSyncSubscription>[
            _sub(id: 'sub-a', name: 'A'),
            _sub(id: 'sub-b', name: 'B'),
            _sub(id: 'sub-c', name: 'C'),
          ],
          runs: <String, List<ShareSyncRun>>{
            'sub-a': <ShareSyncRun>[_run(id: 'r-a')],
            'sub-b': <ShareSyncRun>[_run(id: 'r-b')],
            'sub-c': <ShareSyncRun>[_run(id: 'r-c')],
          },
          items: <String, List<ShareSyncRunItem>>{
            'r-a': <ShareSyncRunItem>[_item(id: 1)],
            'r-b': <ShareSyncRunItem>[_item(id: 2)],
          },
          subtasks: <String, List<ShareSyncSubtask>>{
            'sub-a': <ShareSyncSubtask>[_subtask(taskId: 'task-a')],
            'sub-b': <ShareSyncSubtask>[_subtask(taskId: 'task-b')],
            'sub-c': <ShareSyncSubtask>[_subtask(taskId: 'task-c')],
          },
        );
        await _expandSub(tester, 'sub-a');
        await _openDetail(tester, 'r-a');
        await _expandSub(tester, 'sub-b');
        final int subsBefore = h.repo.listSubscriptionsCalls;
        final int aRuns = _runCallsFor(h.repo, 'sub-a');
        final int bRuns = _runCallsFor(h.repo, 'sub-b');
        final int aSubtasks = _subtaskCallsFor(h.repo, 'sub-a');
        final int bSubtasks = _subtaskCallsFor(h.repo, 'sub-b');
        final int detailBefore = h.repo.getRunCalls;
        expect(detailBefore, 1);
        expect(_runCallsFor(h.repo, 'sub-c'), 0);
        expect(_subtaskCallsFor(h.repo, 'sub-c'), 0);
        expect(_detailCallsFor(h.repo, 'r-b'), 0);

        await _deliver(
          tester,
          h.source,
          _shareEvent('scan_progress', subId: 'sub-a', runId: 'r-a', seq: 1),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(h.repo.listSubscriptionsCalls, subsBefore);
        await _deliver(tester, h.source, _coreControlEvent('lagged'));
        expect(h.repo.listSubscriptionsCalls, subsBefore + 1);
        expect(_runCallsFor(h.repo, 'sub-a'), aRuns + 1);
        expect(_runCallsFor(h.repo, 'sub-b'), bRuns + 1);
        expect(_subtaskCallsFor(h.repo, 'sub-a'), aSubtasks + 1);
        expect(_subtaskCallsFor(h.repo, 'sub-b'), bSubtasks + 1);
        expect(h.repo.getRunCalls, detailBefore + 1);
        expect(_detailCallsFor(h.repo, 'r-b'), 0);
        expect(_runCallsFor(h.repo, 'sub-c'), 0);
        expect(_subtaskCallsFor(h.repo, 'sub-c'), 0);
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pumpAndSettle();
        expect(h.repo.listSubscriptionsCalls, subsBefore + 1);
        expect(_runCallsFor(h.repo, 'sub-a'), aRuns + 1);

        await _deliver(tester, h.source, _coreControlEvent('resync'));
        expect(h.repo.listSubscriptionsCalls, subsBefore + 2);
        expect(_runCallsFor(h.repo, 'sub-a'), aRuns + 2);
        expect(_runCallsFor(h.repo, 'sub-b'), bRuns + 2);
        expect(_subtaskCallsFor(h.repo, 'sub-a'), aSubtasks + 2);
        expect(_subtaskCallsFor(h.repo, 'sub-b'), bSubtasks + 2);
        expect(h.repo.getRunCalls, detailBefore + 2);
        expect(_detailCallsFor(h.repo, 'r-b'), 0);
        expect(_runCallsFor(h.repo, 'sub-c'), 0);
        await tester.pump(const Duration(milliseconds: 600));
        expect(h.repo.listSubscriptionsCalls, subsBefore + 2);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'events during an in-flight silent refresh are queued: no concurrent fetch, then exactly one follow-up reads the newest runs/items/subtasks',
      (tester) async {
        final _ShareLiveHarness h = await _open(
          tester,
          subscriptions: <ShareSyncSubscription>[_sub(id: 'sub-a')],
          runs: <String, List<ShareSyncRun>>{
            'sub-a': <ShareSyncRun>[
              _run(id: 'r-a', status: ShareSyncRunStatus.running),
            ],
          },
          items: <String, List<ShareSyncRunItem>>{
            'r-a': <ShareSyncRunItem>[_item(id: 101, status: 'downloading')],
          },
          subtasks: <String, List<ShareSyncSubtask>>{
            'sub-a': <ShareSyncSubtask>[_subtask(taskId: 'task-a')],
          },
        );
        await _expandSub(tester, 'sub-a');
        await _openDetail(tester, 'r-a');
        final int subsBefore = h.repo.listSubscriptionsCalls;
        final int runsBefore = _runCallsFor(h.repo, 'sub-a');
        final int subtasksBefore = _subtaskCallsFor(h.repo, 'sub-a');
        final int getRunBefore = h.repo.getRunCalls;
        final Completer<void> gate = Completer<void>();
        h.repo.holdNext('getRun', gate: gate);

        h.repo.setRunsForSubscription('sub-a', <ShareSyncRun>[
          _run(id: 'r-a', status: ShareSyncRunStatus.completed),
        ]);
        h.repo.setItemsForRun('r-a', <ShareSyncRunItem>[
          _item(id: 101, status: 'completed'),
        ]);
        await _deliver(
          tester,
          h.source,
          _shareEvent('scan_progress', subId: 'sub-a', runId: 'r-a', seq: 1),
        );
        await tester.pump(const Duration(milliseconds: 460));
        await tester.pump();
        expect(h.repo.heldStarts['getRun'], 1);
        expect(h.repo.getRunCalls, getRunBefore + 1);
        expect(_runCallsFor(h.repo, 'sub-a'), runsBefore + 1);
        expect(_subtaskCallsFor(h.repo, 'sub-a'), subtasksBefore + 1);
        expect(h.repo.listSubscriptionsCalls, subsBefore + 1);

        // Events arrive while getRun is still held in flight.
        h.repo.setRunsForSubscription('sub-a', <ShareSyncRun>[
          _run(
            id: 'r-a',
            status: ShareSyncRunStatus.failed,
            error: '同步失败：网络中断',
          ),
        ]);
        h.repo.setItemsForRun('r-a', <ShareSyncRunItem>[
          _item(id: 101, status: 'failed', error: '下载失败：连接超时'),
          _item(id: 102, path: '/动画/第02话.mp4', status: 'completed'),
        ]);
        h.repo.setSubtasksForSubscription('sub-a', const <ShareSyncSubtask>[]);
        h.source.emit(
          _shareEvent('run_failed', subId: 'sub-a', runId: 'r-a', seq: 2),
        );
        h.source.emit(
          _shareEvent(
            'item_status_changed',
            subId: 'sub-a',
            runId: 'r-a',
            seq: 3,
          ),
        );
        h.source.emit(
          _shareEvent('item_progress', subId: 'sub-a', runId: 'r-a', seq: 4),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(h.repo.heldStarts['getRun'], 1);
        expect(h.repo.getRunCalls, getRunBefore + 1);
        expect(_runCallsFor(h.repo, 'sub-a'), runsBefore + 1);
        expect(h.repo.listSubscriptionsCalls, subsBefore + 1);
        // Runs/subtasks already refreshed with v2, while the gated detail
        // provider still holds its old value (no concurrent getRun).
        expect(_textOfKey(tester, 'share-sync-run-status-r-a'), '已完成');
        expect(
          h.app.container
              .read(shareSyncRunDetailProvider('r-a'))
              .value!
              .items
              .single
              .status,
          ShareSyncItemStatus.downloading,
        );

        gate.complete();
        await tester.pump();
        await tester.pump();
        await tester.pumpAndSettle();

        // Exactly one follow-up per provider, seeing the newest v3 snapshot.
        expect(h.repo.heldStarts['getRun'], 1);
        expect(h.repo.getRunCalls, getRunBefore + 2);
        expect(h.repo.listSubscriptionsCalls, subsBefore + 2);
        expect(_runCallsFor(h.repo, 'sub-a'), runsBefore + 2);
        expect(_subtaskCallsFor(h.repo, 'sub-a'), subtasksBefore + 2);
        expect(_textOfKey(tester, 'share-sync-run-status-r-a'), '失败');
        expect(
          find.descendant(
            of: _key('share-sync-run-error-r-a'),
            matching: find.textContaining('同步失败：网络中断'),
          ),
          findsOneWidget,
        );
        expect(_key('share-sync-subtasks-empty-sub-a'), findsOneWidget);
        expect(_textOfKey(tester, 'share-sync-run-item-status-101'), '失败');
        expect(
          _textOfKey(tester, 'share-sync-run-item-error-101'),
          contains('下载失败：连接超时'),
        );
        expect(_key('share-sync-run-item-102'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-run-items-count-r-a'),
          '已加载明细 2 / 共 2 条',
        );
        expect(_key('share-sync-runs-skeleton'), findsNothing);
        expect(_key('share-sync-runs-error-sub-a'), findsNothing);
        expect(_key('share-sync-subtasks-loading-sub-a'), findsNothing);
        expect(_key('share-sync-run-detail-loading-r-a'), findsNothing);
        expect(_key('share-sync-run-detail-error-r-a'), findsNothing);

        await tester.pump(const Duration(seconds: 1));
        expect(h.repo.getRunCalls, getRunBefore + 2);
        expect(_runCallsFor(h.repo, 'sub-a'), runsBefore + 2);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'silent refresh failure keeps old subscriptions/runs/subtasks/detail data with no skeleton or full-page error; next event after clearing errors recovers all',
      (tester) async {
        final _ShareLiveHarness h = await _open(
          tester,
          subscriptions: <ShareSyncSubscription>[
            _sub(id: 'sub-a', name: '旧订阅名'),
          ],
          runs: <String, List<ShareSyncRun>>{
            'sub-a': <ShareSyncRun>[
              _run(id: 'r-a', status: ShareSyncRunStatus.running),
            ],
          },
          items: <String, List<ShareSyncRunItem>>{
            'r-a': <ShareSyncRunItem>[_item(id: 201, status: 'completed')],
          },
          subtasks: <String, List<ShareSyncSubtask>>{
            'sub-a': <ShareSyncSubtask>[_subtask(taskId: 'task-a')],
          },
        );
        await _expandSub(tester, 'sub-a');
        await _openDetail(tester, 'r-a');
        expect(_textOfKey(tester, 'share-sync-run-status-r-a'), '运行中');
        expect(_textOfKey(tester, 'share-sync-subtask-percent-task-a'), '25%');
        expect(_textOfKey(tester, 'share-sync-run-item-status-201'), '已完成');

        // Server moved on while every read fails.
        h.repo.replaceSubscriptions(<ShareSyncSubscription>[
          _sub(id: 'sub-a', name: '新订阅名'),
        ]);
        h.repo.setRunsForSubscription('sub-a', <ShareSyncRun>[
          _run(id: 'r-a', status: ShareSyncRunStatus.completed),
        ]);
        h.repo.setItemsForRun('r-a', <ShareSyncRunItem>[
          _item(id: 201, status: 'failed', error: '新的失败'),
        ]);
        h.repo.setSubtasksForSubscription('sub-a', <ShareSyncSubtask>[
          _subtask(taskId: 'task-a', downloaded: 6 * 1024 * 1024, progress: 75),
        ]);
        final CoreException failure = const CoreException(
          code: 'internal',
          message: '分享同步状态暂时不可用',
          retryable: true,
        );
        h.repo.listSubscriptionsError = failure;
        h.repo.listRunsError = failure;
        h.repo.listSubtasksError = failure;
        h.repo.getRunError = failure;

        await _deliver(
          tester,
          h.source,
          _shareEvent('scan_progress', subId: 'sub-a', runId: 'r-a', seq: 1),
        );
        await _pumpWindow(tester);

        expect(
          find.descendant(
            of: _key('share-sync-subscription-card-sub-a'),
            matching: find.text('旧订阅名'),
          ),
          findsOneWidget,
        );
        expect(find.text('新订阅名'), findsNothing);
        expect(_textOfKey(tester, 'share-sync-run-status-r-a'), '运行中');
        expect(_textOfKey(tester, 'share-sync-subtask-percent-task-a'), '25%');
        expect(_textOfKey(tester, 'share-sync-run-item-status-201'), '已完成');
        expect(find.textContaining('分享同步状态暂时不可用'), findsNothing);
        for (final String key in <String>[
          'share-sync-overview-skeleton',
          'share-sync-subscriptions-skeleton',
          'share-sync-subscriptions-error',
          'share-sync-runs-skeleton',
          'share-sync-runs-error-sub-a',
          'share-sync-run-detail-loading-r-a',
          'share-sync-run-detail-error-r-a',
          'share-sync-subtasks-loading-sub-a',
          'share-sync-subtasks-error-sub-a',
        ]) {
          expect(_key(key), findsNothing, reason: key);
        }
        expect(_key('share-sync-run-detail-r-a'), findsOneWidget);
        expect(_key('share-sync-subtasks-sub-a'), findsOneWidget);
        for (final AsyncValue<Object> value in <AsyncValue<Object>>[
          h.app.container.read(shareSyncSubscriptionsProvider),
          h.app.container.read(shareSyncRunsProvider('sub-a')),
          h.app.container.read(shareSyncSubtasksProvider('sub-a')),
          h.app.container.read(shareSyncRunDetailProvider('r-a')),
        ]) {
          expect(value.hasError, isFalse);
          expect(value.isLoading, isFalse);
          expect(value.value, isNotNull);
        }
        expect(
          h.app.container
              .read(shareSyncSubscriptionsProvider)
              .value!
              .single
              .name,
          '旧订阅名',
        );
        expect(
          h.app.container
              .read(shareSyncRunsProvider('sub-a'))
              .value!
              .runs
              .single
              .status,
          ShareSyncRunStatus.running,
        );

        // Recovery on the next event after clearing errors.
        h.repo.listSubscriptionsError = null;
        h.repo.listRunsError = null;
        h.repo.listSubtasksError = null;
        h.repo.getRunError = null;
        await _deliver(
          tester,
          h.source,
          _shareEvent('scan_progress', subId: 'sub-a', runId: 'r-a', seq: 2),
        );
        await _pumpWindow(tester);
        expect(
          find.descendant(
            of: _key('share-sync-subscription-card-sub-a'),
            matching: find.text('新订阅名'),
          ),
          findsOneWidget,
        );
        expect(_textOfKey(tester, 'share-sync-run-status-r-a'), '已完成');
        expect(_textOfKey(tester, 'share-sync-subtask-percent-task-a'), '75%');
        expect(_textOfKey(tester, 'share-sync-run-item-status-201'), '失败');
        expect(
          _textOfKey(tester, 'share-sync-run-item-error-201'),
          contains('新的失败'),
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Share sync live refresh · pagination / detail scope / races', () {
    testWidgets(
      'preserves loaded run-history pages and loaded run-detail item pages: re-fetches pages 1..N with same page size, adds new runs/items, counts consistent, later load-more has no duplicates',
      (tester) async {
        final List<ShareSyncRun> initialRuns = <ShareSyncRun>[
          for (int i = 1; i <= 23; i++)
            _run(
              id: 'r-${i.toString().padLeft(2, '0')}',
              status: i == 1
                  ? ShareSyncRunStatus.running
                  : ShareSyncRunStatus.completed,
            ),
        ];
        final List<ShareSyncRunItem> initialItems = <ShareSyncRunItem>[
          for (int i = 1; i <= 23; i++)
            _item(
              id: i,
              path: '/动画/第${i.toString().padLeft(2, '0')}话.mp4',
              status: i == 1 ? 'downloading' : 'completed',
            ),
        ];
        final _ShareLiveHarness h = await _open(
          tester,
          subscriptions: <ShareSyncSubscription>[_sub(id: 'sub-a')],
          runs: <String, List<ShareSyncRun>>{'sub-a': initialRuns},
          items: <String, List<ShareSyncRunItem>>{'r-01': initialItems},
        );
        await _expandSub(tester, 'sub-a');
        ShareSyncRunsState runsState() =>
            h.app.container.read(shareSyncRunsProvider('sub-a')).value!;
        expect(runsState().runs, hasLength(10));
        expect(runsState().page, 1);
        expect(runsState().hasMore, isTrue);
        expect(
          _textOfKey(tester, 'share-sync-runs-count-sub-a'),
          '运行历史（已加载 10 条）',
        );
        await _tapKey(tester, 'share-sync-runs-load-more-sub-a');
        expect(runsState().runs, hasLength(20));
        expect(runsState().page, 2);
        expect(runsState().hasMore, isTrue);
        expect(
          _textOfKey(tester, 'share-sync-runs-count-sub-a'),
          '运行历史（已加载 20 条）',
        );

        // Open detail r-01 and load item page 2.
        await _openDetail(tester, 'r-01');
        ShareSyncRunDetailState detailState() =>
            h.app.container.read(shareSyncRunDetailProvider('r-01')).value!;
        expect(detailState().items, hasLength(10));
        expect(detailState().page, 1);
        expect(detailState().total, 23);
        expect(
          _textOfKey(tester, 'share-sync-run-items-count-r-01'),
          '已加载明细 10 / 共 23 条',
        );
        await _tapKey(tester, 'share-sync-run-detail-load-more-r-01');
        expect(detailState().items, hasLength(20));
        expect(detailState().page, 2);
        expect(detailState().total, 23);
        expect(detailState().hasMore, isTrue);
        expect(
          _textOfKey(tester, 'share-sync-run-items-count-r-01'),
          '已加载明细 20 / 共 23 条',
        );

        // New run and new item arrive at the top; an existing item changes.
        final List<ShareSyncRun> afterRuns = <ShareSyncRun>[
          _run(id: 'r-new', status: ShareSyncRunStatus.running),
          for (final ShareSyncRun run in initialRuns)
            run.id == 'r-01'
                ? _run(id: 'r-01', status: ShareSyncRunStatus.completed)
                : run,
        ];
        final List<ShareSyncRunItem> afterItems = <ShareSyncRunItem>[
          _item(id: 1000, path: '/动画/新文件.mp4', status: 'completed'),
          for (final ShareSyncRunItem item in initialItems)
            item.id == 1
                ? _item(
                    id: 1,
                    path: item.path,
                    status: 'failed',
                    error: '第一话失败',
                  )
                : item,
        ];
        h.repo.setRunsForSubscription('sub-a', afterRuns);
        h.repo.setItemsForRun('r-01', afterItems);
        final int runsHistoryBefore = h.repo.listRunsHistory.length;
        final int getRunHistoryBefore = h.repo.getRunHistory.length;
        final int listItemsHistoryBefore = h.repo.listRunItemsHistory.length;
        await _deliver(
          tester,
          h.source,
          _shareEvent(
            'item_status_changed',
            subId: 'sub-a',
            runId: 'r-01',
            seq: 1,
          ),
        );
        await _pumpWindow(tester);

        final List<FakeShareSyncPagingCall> newRunCalls = h.repo.listRunsHistory
            .sublist(runsHistoryBefore)
            .where((FakeShareSyncPagingCall c) => c.id == 'sub-a')
            .toList();
        expect(newRunCalls.map((FakeShareSyncPagingCall c) => c.page), <int>[
          1,
          2,
        ]);
        expect(
          newRunCalls.map((FakeShareSyncPagingCall c) => c.pageSize),
          <int>[10, 10],
        );
        expect(h.repo.getRunHistory.sublist(getRunHistoryBefore), hasLength(1));
        expect(h.repo.getRunHistory.last.id, 'r-01');
        expect(h.repo.getRunHistory.last.page, 1);
        final List<FakeShareSyncRunItemsCall> newItemCalls = h
            .repo
            .listRunItemsHistory
            .sublist(listItemsHistoryBefore);
        expect(newItemCalls, hasLength(1));
        expect(newItemCalls.single.id, 'r-01');
        expect(newItemCalls.single.page, 2);
        expect(newItemCalls.single.pageSize, 10);

        expect(runsState().runs, hasLength(20));
        expect(runsState().page, 2);
        expect(runsState().hasMore, isTrue);
        expect(runsState().runs.first.id, 'r-new');
        expect(
          runsState().runs.map((ShareSyncRun r) => r.id).toSet(),
          hasLength(20),
        );
        expect(
          _textOfKey(tester, 'share-sync-runs-count-sub-a'),
          '运行历史（已加载 20 条）',
        );
        expect(_key('share-sync-run-card-r-new'), findsOneWidget);
        expect(_textOfKey(tester, 'share-sync-run-status-r-01'), '已完成');

        expect(detailState().items, hasLength(20));
        expect(detailState().page, 2);
        expect(detailState().total, 24);
        expect(detailState().hasMore, isTrue);
        expect(detailState().items.first.id, 1000);
        expect(
          detailState().items.map((ShareSyncRunItem i) => i.id).toSet(),
          hasLength(20),
        );
        expect(detailState().run.status, ShareSyncRunStatus.completed);
        expect(
          _textOfKey(tester, 'share-sync-run-items-count-r-01'),
          '已加载明细 20 / 共 24 条',
        );
        expect(_key('share-sync-run-item-1000'), findsOneWidget);
        expect(_textOfKey(tester, 'share-sync-run-item-status-1'), '失败');
        expect(_key('share-sync-runs-skeleton'), findsNothing);
        expect(_key('share-sync-runs-error-sub-a'), findsNothing);
        expect(_key('share-sync-run-detail-loading-r-01'), findsNothing);
        expect(_key('share-sync-run-detail-error-r-01'), findsNothing);
        expect(
          _key('share-sync-run-detail-load-more-error-r-01'),
          findsNothing,
        );

        // Continue with next pages: page 3 for runs and items, unique totals.
        await _tapKey(tester, 'share-sync-runs-load-more-sub-a');
        expect(h.repo.listRunsHistory.last.id, 'sub-a');
        expect(h.repo.listRunsHistory.last.page, 3);
        expect(h.repo.listRunsHistory.last.pageSize, 10);
        expect(runsState().runs, hasLength(24));
        expect(runsState().page, 3);
        expect(runsState().hasMore, isFalse);
        expect(
          runsState().runs.map((ShareSyncRun r) => r.id).toSet(),
          hasLength(24),
        );
        expect(_key('share-sync-runs-load-more-sub-a'), findsNothing);

        await _tapKey(tester, 'share-sync-run-detail-load-more-r-01');
        expect(h.repo.listRunItemsHistory.last.id, 'r-01');
        expect(h.repo.listRunItemsHistory.last.page, 3);
        expect(h.repo.listRunItemsHistory.last.pageSize, 10);
        expect(detailState().items, hasLength(24));
        expect(detailState().page, 3);
        expect(detailState().total, 24);
        expect(detailState().hasMore, isFalse);
        expect(
          detailState().items.map((ShareSyncRunItem i) => i.id).toSet(),
          hasLength(24),
        );
        expect(
          _textOfKey(tester, 'share-sync-run-items-count-r-01'),
          '已加载明细 24 / 共 24 条',
        );
        expect(_key('share-sync-run-detail-load-more-r-01'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'in-flight run load-more: event silent refresh waits, load-more pages stay contiguous, queued refresh then re-fetches loaded pages with newest runs and no duplicates',
      (tester) async {
        final List<ShareSyncRun> initialRuns = <ShareSyncRun>[
          for (int i = 1; i <= 23; i++)
            _run(id: 'r-${i.toString().padLeft(2, '0')}'),
        ];
        final _ShareLiveHarness h = await _open(
          tester,
          subscriptions: <ShareSyncSubscription>[_sub(id: 'sub-a')],
          runs: <String, List<ShareSyncRun>>{'sub-a': initialRuns},
          subtasks: <String, List<ShareSyncSubtask>>{
            'sub-a': <ShareSyncSubtask>[_subtask(taskId: 'task-a')],
          },
        );
        await _expandSub(tester, 'sub-a');
        ShareSyncRunsState runsState() =>
            h.app.container.read(shareSyncRunsProvider('sub-a')).value!;
        final int runsHistoryBefore = h.repo.listRunsHistory.length;
        final Completer<void> gate = Completer<void>();
        h.repo.holdNext('listRuns', gate: gate);
        await _tapKey(tester, 'share-sync-runs-load-more-sub-a', settle: false);
        await tester.pump(const Duration(milliseconds: 10));
        expect(h.repo.heldStarts['listRuns'], 1);
        expect(runsState().loadingMore, isTrue);
        expect(h.repo.listRunsHistory.length, runsHistoryBefore + 1);

        // Event arrives while page 2 load-more is held: runs refresh defers.
        h.source.emit(
          _shareEvent('scan_progress', subId: 'sub-a', runId: 'r-01', seq: 1),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(h.repo.heldStarts['listRuns'], 1);
        expect(h.repo.listRunsHistory.length, runsHistoryBefore + 1);
        expect(runsState().loadingMore, isTrue);

        // Fake moves forward before old page-2 snapshot is released.
        h.repo.setRunsForSubscription('sub-a', <ShareSyncRun>[
          _run(id: 'r-new', status: ShareSyncRunStatus.running),
          ...initialRuns,
        ]);
        gate.complete();
        await tester.pump();
        await tester.pump();
        await tester.pumpAndSettle();
        final List<FakeShareSyncPagingCall> newCalls = h.repo.listRunsHistory
            .sublist(runsHistoryBefore)
            .where((FakeShareSyncPagingCall c) => c.id == 'sub-a')
            .toList();
        expect(newCalls.map((FakeShareSyncPagingCall c) => c.page), <int>[
          2,
          1,
          2,
        ]);
        expect(runsState().runs, hasLength(20));
        expect(runsState().page, 2);
        expect(runsState().hasMore, isTrue);
        expect(runsState().loadingMore, isFalse);
        expect(runsState().loadMoreError, isNull);
        expect(runsState().runs.first.id, 'r-new');
        expect(
          runsState().runs.map((ShareSyncRun r) => r.id).toSet(),
          hasLength(20),
        );
        expect(
          _textOfKey(tester, 'share-sync-runs-count-sub-a'),
          '运行历史（已加载 20 条）',
        );
        expect(_key('share-sync-run-card-r-new'), findsOneWidget);
        expect(_key('share-sync-runs-load-more-error-sub-a'), findsNothing);
        expect(_key('share-sync-runs-skeleton'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'in-flight detail items load-more: event deferred until append finishes, then one silent refresh preserves loaded pages with new items and no duplicates; getRun not double-fetched concurrently',
      (tester) async {
        final List<ShareSyncRunItem> initialItems = <ShareSyncRunItem>[
          for (int i = 1; i <= 23; i++)
            _item(id: i, path: '/动画/第${i.toString().padLeft(2, '0')}话.mp4'),
        ];
        final _ShareLiveHarness h = await _open(
          tester,
          subscriptions: <ShareSyncSubscription>[_sub(id: 'sub-a')],
          runs: <String, List<ShareSyncRun>>{
            'sub-a': <ShareSyncRun>[_run(id: 'r-01')],
          },
          items: <String, List<ShareSyncRunItem>>{'r-01': initialItems},
        );
        await _expandSub(tester, 'sub-a');
        await _openDetail(tester, 'r-01');
        ShareSyncRunDetailState detailState() =>
            h.app.container.read(shareSyncRunDetailProvider('r-01')).value!;
        final int getRunBefore = h.repo.getRunCalls;
        final int listItemsHistoryBefore = h.repo.listRunItemsHistory.length;
        final Completer<void> gate = Completer<void>();
        h.repo.holdNext('listRunItems', gate: gate);
        await _tapKey(
          tester,
          'share-sync-run-detail-load-more-r-01',
          settle: false,
        );
        await tester.pump(const Duration(milliseconds: 10));
        expect(h.repo.heldStarts['listRunItems'], 1);
        expect(detailState().loadingMore, isTrue);
        expect(h.repo.listRunItemsHistory.length, listItemsHistoryBefore + 1);

        h.source.emit(
          _shareEvent(
            'item_status_changed',
            subId: 'sub-a',
            runId: 'r-01',
            seq: 1,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(h.repo.heldStarts['listRunItems'], 1);
        expect(h.repo.getRunCalls, getRunBefore);
        expect(h.repo.listRunItemsHistory.length, listItemsHistoryBefore + 1);
        expect(detailState().loadingMore, isTrue);

        h.repo.setItemsForRun('r-01', <ShareSyncRunItem>[
          _item(id: 1000, path: '/动画/新文件.mp4'),
          ...initialItems,
        ]);
        gate.complete();
        await tester.pump();
        await tester.pump();
        await tester.pumpAndSettle();

        expect(h.repo.getRunCalls, getRunBefore + 1);
        final List<FakeShareSyncRunItemsCall> newCalls = h
            .repo
            .listRunItemsHistory
            .sublist(listItemsHistoryBefore);
        expect(newCalls.map((FakeShareSyncRunItemsCall c) => c.page), <int>[
          2,
          2,
        ]);
        expect(newCalls.map((FakeShareSyncRunItemsCall c) => c.pageSize), <int>[
          10,
          10,
        ]);
        expect(detailState().items, hasLength(20));
        expect(detailState().page, 2);
        expect(detailState().total, 24);
        expect(detailState().hasMore, isTrue);
        expect(detailState().loadingMore, isFalse);
        expect(detailState().items.first.id, 1000);
        expect(
          detailState().items.map((ShareSyncRunItem i) => i.id).toSet(),
          hasLength(20),
        );
        expect(
          _textOfKey(tester, 'share-sync-run-items-count-r-01'),
          '已加载明细 20 / 共 24 条',
        );
        expect(_key('share-sync-run-item-1000'), findsOneWidget);
        expect(
          _key('share-sync-run-detail-load-more-error-r-01'),
          findsNothing,
        );
        expect(_key('share-sync-run-detail-loading-r-01'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'cancel scan while an older silent detail snapshot is held in flight: authoritative cancellation/quiet refresh wins, old snapshot is discarded, detail stays cancelled, subtasks clear and never roll back',
      (tester) async {
        final _ShareLiveHarness h = await _open(
          tester,
          subscriptions: <ShareSyncSubscription>[_sub(id: 'sub-a')],
          runs: <String, List<ShareSyncRun>>{
            'sub-a': <ShareSyncRun>[
              _run(id: 'r-active', status: ShareSyncRunStatus.running),
            ],
          },
          items: <String, List<ShareSyncRunItem>>{
            'r-active': <ShareSyncRunItem>[
              _item(id: 301, status: 'downloading'),
            ],
          },
          subtasks: <String, List<ShareSyncSubtask>>{
            'sub-a': <ShareSyncSubtask>[
              _subtask(taskId: 'task-dl-active', parentTaskId: 'r-active'),
            ],
          },
        );
        await _expandSub(tester, 'sub-a');
        await _openDetail(tester, 'r-active');
        expect(_textOfKey(tester, 'share-sync-run-status-r-active'), '运行中');
        expect(
          _textOfKey(tester, 'share-sync-subtask-percent-task-dl-active'),
          '25%',
        );
        final int getRunBefore = h.repo.getRunCalls;
        final Completer<void> oldDetailGate = Completer<void>();
        h.repo.holdNext('getRun', gate: oldDetailGate);

        await _deliver(
          tester,
          h.source,
          _shareEvent(
            'scan_progress',
            subId: 'sub-a',
            runId: 'r-active',
            seq: 1,
          ),
        );
        await tester.pump(const Duration(milliseconds: 460));
        await tester.pump();
        expect(h.repo.heldStarts['getRun'], 1);
        expect(h.repo.getRunCalls, getRunBefore + 1);
        expect(_textOfKey(tester, 'share-sync-run-status-r-active'), '运行中');

        // User cancels while the old detail snapshot is still held.
        final Completer<void> cancelGate = Completer<void>();
        h.repo.cancelGate = cancelGate;
        await _tapKey(tester, 'share-sync-cancel-scan-sub-a', settle: false);
        await tester.pump(const Duration(milliseconds: 10));
        expect(h.repo.heldStarts['cancelScan'], 1);
        cancelGate.complete();
        h.repo.cancelGate = null;
        await tester.pump();
        await tester.pump();
        await tester.pumpAndSettle();

        expect(h.repo.cancelCalls, 1);
        expect(_textOfKey(tester, 'share-sync-run-status-r-active'), '已取消');
        expect(_key('share-sync-subtasks-empty-sub-a'), findsOneWidget);
        expect(_key('share-sync-subtask-task-dl-active'), findsNothing);
        expect(
          h.app.container
              .read(shareSyncRunDetailProvider('r-active'))
              .value!
              .run
              .status,
          ShareSyncRunStatus.cancelled,
        );
        final int getRunAfterCancel = h.repo.getRunCalls;

        // Releasing the old snapshot must not roll the run/detail/subtasks back.
        oldDetailGate.complete();
        await tester.pump();
        await tester.pump();
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 700));
        expect(h.repo.getRunCalls, getRunAfterCancel);
        expect(_textOfKey(tester, 'share-sync-run-status-r-active'), '已取消');
        expect(_key('share-sync-subtasks-empty-sub-a'), findsOneWidget);
        expect(_key('share-sync-subtask-task-dl-active'), findsNothing);
        expect(
          h.app.container
              .read(shareSyncRunsProvider('sub-a'))
              .value!
              .runs
              .single
              .status,
          ShareSyncRunStatus.cancelled,
        );
        expect(
          h.app.container
              .read(shareSyncRunDetailProvider('r-active'))
              .value!
              .run
              .status,
          ShareSyncRunStatus.cancelled,
        );
        expect(_key('share-sync-runs-skeleton'), findsNothing);
        expect(_key('share-sync-runs-error-sub-a'), findsNothing);
        expect(_key('share-sync-run-detail-error-r-active'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'detail providers are lazy and event run_id filtering is precise: collapsed details are not refreshed, an open detail for another run is untouched, matching events refresh it; collapsing disposes it',
      (tester) async {
        final _ShareLiveHarness h = await _open(
          tester,
          subscriptions: <ShareSyncSubscription>[_sub(id: 'sub-a')],
          runs: <String, List<ShareSyncRun>>{
            'sub-a': <ShareSyncRun>[
              _run(id: 'r1', status: ShareSyncRunStatus.running),
              _run(id: 'r2'),
            ],
          },
          items: <String, List<ShareSyncRunItem>>{
            'r1': <ShareSyncRunItem>[_item(id: 1)],
            'r2': <ShareSyncRunItem>[_item(id: 2)],
          },
          subtasks: <String, List<ShareSyncSubtask>>{
            'sub-a': <ShareSyncSubtask>[_subtask(taskId: 'task-a')],
          },
        );
        await _expandSub(tester, 'sub-a');
        expect(
          h.repo.getRunCalls,
          0,
          reason: 'opening a subscription does not fetch any detail',
        );
        await _openDetail(tester, 'r1');
        expect(h.repo.getRunCalls, 1);
        expect(_key('share-sync-run-detail-r1'), findsOneWidget);

        // Collapse r1 detail: its provider is disposed and no longer watched.
        await _openDetail(tester, 'r1');
        expect(_key('share-sync-run-detail-r1'), findsNothing);
        final int runsBefore = _runCallsFor(h.repo, 'sub-a');
        final int subtasksBefore = _subtaskCallsFor(h.repo, 'sub-a');
        await _deliver(
          tester,
          h.source,
          _shareEvent('scan_progress', subId: 'sub-a', runId: 'r1', seq: 1),
        );
        await _pumpWindow(tester);
        expect(_runCallsFor(h.repo, 'sub-a'), runsBefore + 1);
        expect(_subtaskCallsFor(h.repo, 'sub-a'), subtasksBefore + 1);
        expect(
          h.repo.getRunCalls,
          1,
          reason: 'collapsed detail not prefetched',
        );
        expect(_key('share-sync-run-detail-r1'), findsNothing);

        // Open r2; an event for r1 must not refresh r2's detail, while runs/
        // subtasks for sub-a still refresh as loaded subscription data.
        await _openDetail(tester, 'r2');
        expect(h.repo.getRunCalls, 2);
        final int runsBeforeR1 = _runCallsFor(h.repo, 'sub-a');
        await _deliver(
          tester,
          h.source,
          _shareEvent('item_progress', subId: 'sub-a', runId: 'r1', seq: 2),
        );
        await _pumpWindow(tester);
        expect(_runCallsFor(h.repo, 'sub-a'), runsBeforeR1 + 1);
        expect(h.repo.getRunCalls, 2);
        expect(_detailCallsFor(h.repo, 'r1'), 1);

        // A matching event for r2 refreshes only the open r2 detail.
        h.repo.setItemsForRun('r2', <ShareSyncRunItem>[
          _item(id: 2, status: 'failed', error: 'r2 新错误'),
        ]);
        await _deliver(
          tester,
          h.source,
          _shareEvent(
            'item_status_changed',
            subId: 'sub-a',
            runId: 'r2',
            seq: 3,
          ),
        );
        await _pumpWindow(tester);
        expect(h.repo.getRunCalls, 3);
        expect(_detailCallsFor(h.repo, 'r2'), 2);
        expect(_textOfKey(tester, 'share-sync-run-item-status-2'), '失败');
        expect(
          _textOfKey(tester, 'share-sync-run-item-error-2'),
          contains('r2 新错误'),
        );
        expect(h.repo.listRunItemsCalls, 0);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Share sync live refresh · manual refresh / lifecycle / phone', () {
    testWidgets(
      'successful manual refresh also refreshes open detail and absorbs already-queued events: every loaded provider fetched once, no redundant silent refresh after the window',
      (tester) async {
        final _ShareLiveHarness h = await _open(
          tester,
          subscriptions: <ShareSyncSubscription>[
            _sub(id: 'sub-a', name: '手动前名称'),
            _sub(id: 'sub-b', name: '未展开'),
          ],
          runs: <String, List<ShareSyncRun>>{
            'sub-a': <ShareSyncRun>[
              _run(id: 'r-a', status: ShareSyncRunStatus.running),
            ],
            'sub-b': <ShareSyncRun>[_run(id: 'r-b')],
          },
          items: <String, List<ShareSyncRunItem>>{
            'r-a': <ShareSyncRunItem>[_item(id: 5, status: 'downloading')],
          },
          subtasks: <String, List<ShareSyncSubtask>>{
            'sub-a': <ShareSyncSubtask>[_subtask(taskId: 'task-a')],
          },
        );
        await _expandSub(tester, 'sub-a');
        await _openDetail(tester, 'r-a');
        final int subsBefore = h.repo.listSubscriptionsCalls;
        final int runsABefore = _runCallsFor(h.repo, 'sub-a');
        final int runsBBefore = _runCallsFor(h.repo, 'sub-b');
        final int subtasksABefore = _subtaskCallsFor(h.repo, 'sub-a');
        final int detailsBefore = h.repo.getRunCalls;
        expect(detailsBefore, 1);

        h.repo.replaceSubscriptions(<ShareSyncSubscription>[
          _sub(id: 'sub-a', name: '手动后名称'),
          _sub(id: 'sub-b', name: '未展开'),
        ]);
        h.repo.setRunsForSubscription('sub-a', <ShareSyncRun>[
          _run(id: 'r-a', status: ShareSyncRunStatus.completed),
        ]);
        h.repo.setItemsForRun('r-a', <ShareSyncRunItem>[
          _item(id: 5, status: 'failed', error: '手动刷新后失败'),
        ]);
        h.repo.setSubtasksForSubscription('sub-a', <ShareSyncSubtask>[
          _subtask(taskId: 'task-a', progress: 75, downloaded: 6 * 1024 * 1024),
        ]);

        // Event opens a window; user refreshes before it fires.
        await _deliver(
          tester,
          h.source,
          _shareEvent('scan_progress', subId: 'sub-a', runId: 'r-a', seq: 1),
        );
        await _tapKey(tester, 'share-sync-refresh-button', settle: false);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
        await tester.pump();
        expect(_textOfKey(tester, 'share-sync-run-status-r-a'), '已完成');
        expect(_textOfKey(tester, 'share-sync-subtask-percent-task-a'), '75%');
        expect(_textOfKey(tester, 'share-sync-run-item-status-5'), '失败');
        expect(
          find.descendant(
            of: _key('share-sync-subscription-card-sub-a'),
            matching: find.text('手动后名称'),
          ),
          findsOneWidget,
        );
        expect(h.repo.listSubscriptionsCalls, subsBefore + 1);
        expect(_runCallsFor(h.repo, 'sub-a'), runsABefore + 1);
        expect(_subtaskCallsFor(h.repo, 'sub-a'), subtasksABefore + 1);
        expect(h.repo.getRunCalls, detailsBefore + 1);
        expect(_runCallsFor(h.repo, 'sub-b'), runsBBefore);

        // Waiting past the old window produces no redundant silent refresh.
        await tester.pump(const Duration(milliseconds: 700));
        await tester.pumpAndSettle();
        expect(h.repo.listSubscriptionsCalls, subsBefore + 1);
        expect(_runCallsFor(h.repo, 'sub-a'), runsABefore + 1);
        expect(_subtaskCallsFor(h.repo, 'sub-a'), subtasksABefore + 1);
        expect(h.repo.getRunCalls, detailsBefore + 1);
        expect(_runCallsFor(h.repo, 'sub-b'), runsBBefore);
        expect(_key('share-sync-subscriptions-skeleton'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'leaving the share-sync branch (offstage shell keeps pages mounted) cancels pending windows and in-flight follow-ups; returning reattaches live refresh',
      (tester) async {
        final _ShareLiveHarness h = await _open(
          tester,
          subscriptions: <ShareSyncSubscription>[_sub(id: 'sub-a')],
          runs: <String, List<ShareSyncRun>>{
            'sub-a': <ShareSyncRun>[
              _run(id: 'r-a', status: ShareSyncRunStatus.running),
            ],
          },
          items: <String, List<ShareSyncRunItem>>{
            'r-a': <ShareSyncRunItem>[_item(id: 1)],
          },
          subtasks: <String, List<ShareSyncSubtask>>{
            'sub-a': <ShareSyncSubtask>[_subtask(taskId: 'task-a')],
          },
        );
        await _expandSub(tester, 'sub-a');
        await _openDetail(tester, 'r-a');
        final int subsBefore = h.repo.listSubscriptionsCalls;
        final int runsBefore = _runCallsFor(h.repo, 'sub-a');
        final int getRunBefore = h.repo.getRunCalls;

        // Case 1: pending window is disposed when switching shell branches.
        await _deliver(
          tester,
          h.source,
          _shareEvent('scan_progress', subId: 'sub-a', runId: 'r-a', seq: 1),
        );
        await goTo(tester, h.app, '/backup');
        expect(find.byType(ShareSyncPage), findsNothing);
        await tester.pump(const Duration(milliseconds: 700));
        await tester.pumpAndSettle();
        expect(h.repo.listSubscriptionsCalls, subsBefore);
        expect(_runCallsFor(h.repo, 'sub-a'), runsBefore);
        expect(h.repo.getRunCalls, getRunBefore);

        // Return: the branch state is preserved, live refresh reattaches.
        await goTo(tester, h.app, '/share-sync');
        expect(_key('share-sync-runs-section-sub-a'), findsOneWidget);
        expect(_key('share-sync-run-detail-r-a'), findsOneWidget);
        await _deliver(
          tester,
          h.source,
          _shareEvent('scan_progress', subId: 'sub-a', runId: 'r-a', seq: 2),
        );
        await _pumpWindow(tester);
        expect(h.repo.listSubscriptionsCalls, subsBefore + 1);
        expect(_runCallsFor(h.repo, 'sub-a'), runsBefore + 1);
        expect(h.repo.getRunCalls, getRunBefore + 1);

        // Case 2: hold an in-flight getRun, leave branch, release it later.
        final int subsBefore2 = h.repo.listSubscriptionsCalls;
        final int runsBefore2 = _runCallsFor(h.repo, 'sub-a');
        final int getRunBefore2 = h.repo.getRunCalls;
        final Completer<void> gate = Completer<void>();
        h.repo.holdNext('getRun', gate: gate);
        await _deliver(
          tester,
          h.source,
          _shareEvent('item_progress', subId: 'sub-a', runId: 'r-a', seq: 3),
        );
        await tester.pump(const Duration(milliseconds: 460));
        await tester.pump();
        expect(h.repo.heldStarts['getRun'], 1);
        expect(h.repo.getRunCalls, getRunBefore2 + 1);
        await goTo(tester, h.app, '/backup');
        expect(find.byType(ShareSyncPage), findsNothing);
        gate.complete();
        await tester.pump();
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 700));
        expect(h.repo.listSubscriptionsCalls, subsBefore2 + 1);
        expect(_runCallsFor(h.repo, 'sub-a'), runsBefore2 + 1);
        expect(h.repo.getRunCalls, getRunBefore2 + 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'account switch resets live refresh/expanded state: old repo gets no post-switch timer calls; new account emits refresh its own new data; logout leaves no live timers',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          additionalAccounts: const <AuthUser>[_secondUser],
        );
        final FakeCoreEventsSource events = FakeCoreEventsSource();
        final List<_GatedShareSyncRepository> repos =
            <_GatedShareSyncRepository>[];
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1500),
          overrides: <Override>[
            authRepositoryProvider.overrideWithValue(auth),
            coreEventsSourceProvider.overrideWithValue(events),
            shareSyncRepositoryProvider.overrideWith((Ref ref) {
              final int index = repos.length;
              final String subId = 'acct-sub-$index';
              final String runId = 'acct-run-$index';
              final _GatedShareSyncRepository repo = _GatedShareSyncRepository(
                initialSubscriptions: <ShareSyncSubscription>[
                  _sub(id: subId, name: index == 0 ? '旧账号订阅' : '新账号订阅'),
                ],
                initialRuns: <String, List<ShareSyncRun>>{
                  subId: <ShareSyncRun>[
                    _run(id: runId, status: ShareSyncRunStatus.running),
                  ],
                },
                initialItems: <String, List<ShareSyncRunItem>>{
                  runId: <ShareSyncRunItem>[_item(id: index + 1)],
                },
                initialSubtasks: <String, List<ShareSyncSubtask>>{
                  subId: <ShareSyncSubtask>[
                    _subtask(taskId: 'acct-task-$index'),
                  ],
                },
              );
              repos.add(repo);
              return repo;
            }),
          ],
        );
        await goTo(tester, harness, '/share-sync');
        await _expandSub(tester, 'acct-sub-0');
        await _openDetail(tester, 'acct-run-0');
        final _GatedShareSyncRepository oldRepo = repos.first;
        final int oldSubs = oldRepo.listSubscriptionsCalls;

        events.emit(
          _shareEvent(
            'scan_progress',
            subId: 'acct-sub-0',
            runId: 'acct-run-0',
            seq: 1,
          ),
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey<String>('sidebar-account-card')),
        );
        await tester.pumpAndSettle();
        final int oldSubsBeforeSwitch = oldRepo.listSubscriptionsCalls;
        final int oldRunsBeforeSwitch = _runCallsFor(oldRepo, 'acct-sub-0');
        final int oldGetRunBeforeSwitch = oldRepo.getRunCalls;
        await tester.tap(
          find.byKey(const ValueKey<String>('account-switch-button-200002')),
        );
        await tester.pumpAndSettle();
        expect(harness.container.read(authUserProvider)?.uid, '200002');
        await tester.pump(const Duration(milliseconds: 700));
        await tester.pumpAndSettle();
        expect(oldRepo.listSubscriptionsCalls, oldSubsBeforeSwitch);
        expect(_runCallsFor(oldRepo, 'acct-sub-0'), oldRunsBeforeSwitch);
        expect(oldRepo.getRunCalls, oldGetRunBeforeSwitch);
        expect(oldRepo.listSubscriptionsCalls, greaterThanOrEqualTo(oldSubs));

        // Ensure the new account's share-sync page is visible and expand it.
        if (_key('share-sync-toggle-runs-acct-sub-1').evaluate().isEmpty) {
          await goTo(tester, harness, '/share-sync');
        }
        expect(find.text('新账号订阅'), findsOneWidget);
        expect(find.text('旧账号订阅'), findsNothing);
        await _expandSub(tester, 'acct-sub-1');
        final _GatedShareSyncRepository activeNewRepo =
            harness.container.read(shareSyncRepositoryProvider)
                as _GatedShareSyncRepository;
        final _GatedShareSyncRepository newRepo = activeNewRepo;
        final int newSubs = newRepo.listSubscriptionsCalls;
        final int newRuns = _runCallsFor(newRepo, 'acct-sub-1');
        final int newGetRun = newRepo.getRunCalls;
        expect(
          newGetRun,
          0,
          reason:
              'repos=${repos.length}, oldIsActive=${identical(activeNewRepo, oldRepo)}, history=${newRepo.getRunHistory.map((FakeShareSyncRunItemsCall c) => c.id).toList()}',
        );
        newRepo.setRunsForSubscription('acct-sub-1', <ShareSyncRun>[
          _run(id: 'acct-run-1', status: ShareSyncRunStatus.completed),
        ]);
        await _deliver(
          tester,
          events,
          _shareEvent(
            'run_completed',
            subId: 'acct-sub-1',
            runId: 'acct-run-1',
            seq: 2,
          ),
        );
        await _pumpWindow(tester);
        expect(newRepo.listSubscriptionsCalls, newSubs + 1);
        expect(_runCallsFor(newRepo, 'acct-sub-1'), newRuns + 1);
        expect(_textOfKey(tester, 'share-sync-run-status-acct-run-1'), '已完成');
        expect(_key('share-sync-run-card-acct-run-0'), findsNothing);
        expect(_key('share-sync-run-card-acct-run-1'), findsOneWidget);
        // Old repo untouched by new-account event.
        expect(oldRepo.listSubscriptionsCalls, oldSubsBeforeSwitch);
        expect(_runCallsFor(oldRepo, 'acct-sub-0'), oldRunsBeforeSwitch);
        expect(oldRepo.getRunCalls, oldGetRunBeforeSwitch);

        // Logout: no live timers touch either repo afterwards.
        final int newSubsAfter = newRepo.listSubscriptionsCalls;
        final int newRunsAfter = _runCallsFor(newRepo, 'acct-sub-1');
        await harness.container.read(authControllerProvider.notifier).logout();
        await tester.pumpAndSettle();
        expect(find.byType(ShareSyncPage), findsNothing);
        events.emit(
          _shareEvent(
            'scan_progress',
            subId: 'acct-sub-1',
            runId: 'acct-run-1',
            seq: 3,
          ),
        );
        await tester.pump(const Duration(milliseconds: 700));
        await tester.pumpAndSettle();
        expect(newRepo.listSubscriptionsCalls, newSubsAfter);
        expect(_runCallsFor(newRepo, 'acct-sub-1'), newRunsAfter);
        expect(oldRepo.listSubscriptionsCalls, oldSubsBeforeSwitch);
        expect(_runCallsFor(oldRepo, 'acct-sub-0'), oldRunsBeforeSwitch);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'phone 400x900: silent run/subtask/detail item updates keep layout intact, no overflow, no skeleton/error and detail remains open',
      (tester) async {
        final _ShareLiveHarness h = await _open(
          tester,
          size: const Size(400, 900),
          subscriptions: <ShareSyncSubscription>[_sub(id: 'sub-a')],
          runs: <String, List<ShareSyncRun>>{
            'sub-a': <ShareSyncRun>[
              _run(id: 'r-a', status: ShareSyncRunStatus.running),
            ],
          },
          items: <String, List<ShareSyncRunItem>>{
            'r-a': <ShareSyncRunItem>[_item(id: 1, status: 'downloading')],
          },
          subtasks: <String, List<ShareSyncSubtask>>{
            'sub-a': <ShareSyncSubtask>[_subtask(taskId: 'task-a')],
          },
        );
        await _expandSub(tester, 'sub-a');
        await _openDetail(tester, 'r-a');
        expect(tester.takeException(), isNull);

        h.repo.setRunsForSubscription('sub-a', <ShareSyncRun>[
          _run(id: 'r-a', status: ShareSyncRunStatus.completed),
        ]);
        h.repo.setItemsForRun('r-a', <ShareSyncRunItem>[
          _item(id: 1, status: 'failed', error: '手机宽度下的失败原因'),
        ]);
        h.repo.setSubtasksForSubscription('sub-a', <ShareSyncSubtask>[
          _subtask(
            taskId: 'task-a',
            progress: 75,
            downloaded: 6 * 1024 * 1024,
            speed: 1024 * 1024,
          ),
        ]);
        await _deliver(
          tester,
          h.source,
          _shareEvent('scan_progress', subId: 'sub-a', runId: 'r-a', seq: 1),
        );
        await _pumpWindow(tester);
        expect(_textOfKey(tester, 'share-sync-run-status-r-a'), '已完成');
        expect(_textOfKey(tester, 'share-sync-subtask-percent-task-a'), '75%');
        expect(_textOfKey(tester, 'share-sync-run-item-status-1'), '失败');
        expect(
          _textOfKey(tester, 'share-sync-run-item-error-1'),
          contains('手机宽度下的失败原因'),
        );
        expect(_key('share-sync-run-detail-r-a'), findsOneWidget);
        expect(_key('share-sync-runs-section-sub-a'), findsOneWidget);
        expect(_key('share-sync-subtasks-sub-a'), findsOneWidget);
        expect(_key('share-sync-overview-skeleton'), findsNothing);
        expect(_key('share-sync-subscriptions-skeleton'), findsNothing);
        expect(_key('share-sync-runs-skeleton'), findsNothing);
        expect(_key('share-sync-runs-error-sub-a'), findsNothing);
        expect(_key('share-sync-subtasks-loading-sub-a'), findsNothing);
        expect(_key('share-sync-subtasks-error-sub-a'), findsNothing);
        expect(_key('share-sync-run-detail-loading-r-a'), findsNothing);
        expect(_key('share-sync-run-detail-error-r-a'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
