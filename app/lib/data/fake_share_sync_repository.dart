import 'dart:async';

import 'models.dart';
import 'repositories.dart';

const String demoShareSyncAnimeId = 'ss-anime';
const String demoShareSyncLocalId = 'ss-local';
const String demoShareSyncInvalidId = 'ss-invalid';

const int _mib = 1024 * 1024;

ShareSyncTarget _netdiskTarget(String remotePath) => ShareSyncTarget(
  kind: ShareSyncTargetKind.netdisk,
  rawKind: 'netdisk',
  remotePath: remotePath,
);

ShareSyncTarget _localTarget(String localPath, {ShareSyncLocalMode? mode}) {
  final ShareSyncLocalMode resolved = mode ?? ShareSyncLocalMode.shareDirect;
  return ShareSyncTarget(
    kind: ShareSyncTargetKind.local,
    rawKind: 'local',
    localPath: localPath,
    mode: resolved,
    rawMode: resolved.wireValue,
  );
}

ShareSyncSubscription _demoSubscription({
  required String id,
  required String name,
  required String shareUrl,
  String? password,
  required List<ShareSyncTarget> targets,
  required ShareSyncConflictStrategy conflict,
  required bool deleteMissing,
  required ShareSyncPollConfig poll,
  required bool enabled,
  required DateTime createdAt,
  required DateTime updatedAt,
  List<String> includePaths = const <String>[],
  List<String> includePatterns = const <String>[],
  List<String> includeRegexPatterns = const <String>[],
  List<String> excludePatterns = const <String>[],
  List<String> excludeRegexPatterns = const <String>[],
  List<String> excludePaths = const <String>[],
  bool linkInvalid = false,
  String? linkInvalidReason,
  int consecutiveLinkFailures = 0,
}) {
  return ShareSyncSubscription(
    id: id,
    ownerUid: 10001,
    name: name,
    shareUrl: shareUrl,
    password: password,
    includePaths: includePaths,
    includePatterns: includePatterns,
    includeRegexPatterns: includeRegexPatterns,
    excludePatterns: excludePatterns,
    excludeRegexPatterns: excludeRegexPatterns,
    excludePaths: excludePaths,
    targets: targets,
    conflictStrategy: conflict,
    rawConflictStrategy: conflict.wireValue,
    deleteMissing: deleteMissing,
    pollConfig: poll,
    enabled: enabled,
    consecutiveLinkFailures: consecutiveLinkFailures,
    linkInvalid: linkInvalid,
    linkInvalidReason: linkInvalidReason,
    createdAt: createdAt,
    updatedAt: updatedAt,
    rawMap: Map<String, dynamic>.unmodifiable(<String, dynamic>{
      'id': id,
      'name': name,
      'share_url': shareUrl,
      'enabled': enabled,
      'link_invalid': linkInvalid,
      'owner_uid': 10001,
    }),
  );
}

/// Three demo subscriptions: enabled netdisk subscription with passcode,
/// enabled netdisk+local subscription, and a disabled subscription whose link
/// is invalid with consecutive failures.
List<ShareSyncSubscription> demoShareSyncSubscriptions() {
  return <ShareSyncSubscription>[
    _demoSubscription(
      id: demoShareSyncAnimeId,
      name: '追番合集同步',
      shareUrl: 'https://pan.baidu.com/s/1demoAnimeSync',
      password: 'ab12',
      targets: <ShareSyncTarget>[_netdiskTarget('/同步/追番')],
      conflict: ShareSyncConflictStrategy.versioned,
      deleteMissing: false,
      poll: const ShareSyncPollConfig(
        enabled: true,
        mode: ShareSyncPollMode.interval,
        rawMode: 'interval',
        intervalSecs: 1800,
      ),
      enabled: true,
      includePaths: const <String>['动画'],
      includePatterns: const <String>['*.mp4', '*.ass'],
      excludePatterns: const <String>['*.tmp', 'Thumbs.db'],
      excludeRegexPatterns: const <String>[r'^/广告/'],
      excludePaths: const <String>['花絮'],
      createdAt: DateTime.utc(2026, 12, 14, 8),
      updatedAt: DateTime.utc(2026, 12, 17, 22, 30),
    ),
    _demoSubscription(
      id: demoShareSyncLocalId,
      name: '设计素材到本地',
      shareUrl: 'https://pan.baidu.com/s/1demoLocalSync',
      targets: <ShareSyncTarget>[
        _netdiskTarget('/同步/设计素材'),
        _localTarget('D:/ShareSync/Design'),
      ],
      conflict: ShareSyncConflictStrategy.overwrite,
      deleteMissing: false,
      poll: const ShareSyncPollConfig(
        enabled: true,
        mode: ShareSyncPollMode.scheduled,
        rawMode: 'scheduled',
        intervalSecs: 86400,
        scheduleHour: 3,
        scheduleMinute: 30,
      ),
      enabled: true,
      excludePatterns: const <String>['*.psd'],
      excludePaths: const <String>['草稿'],
      createdAt: DateTime.utc(2026, 12, 13, 9),
      updatedAt: DateTime.utc(2026, 12, 17, 23),
    ),
    _demoSubscription(
      id: demoShareSyncInvalidId,
      name: '失效分享订阅',
      shareUrl: 'https://pan.baidu.com/s/1demoInvalidSync',
      targets: <ShareSyncTarget>[_localTarget('D:/ShareSync/Broken')],
      conflict: ShareSyncConflictStrategy.skip,
      deleteMissing: true,
      poll: const ShareSyncPollConfig(
        enabled: false,
        mode: ShareSyncPollMode.disabled,
        rawMode: 'disabled',
        intervalSecs: 3600,
      ),
      enabled: false,
      linkInvalid: true,
      linkInvalidReason: '分享链接已失效或分享者已取消分享',
      consecutiveLinkFailures: 5,
      createdAt: DateTime.utc(2026, 12, 10, 8),
      updatedAt: DateTime.utc(2026, 12, 17, 18),
    ),
  ];
}

ShareSyncRun _run({
  required String id,
  required ShareSyncRunStatus status,
  required DateTime? startedAt,
  DateTime? finishedAt,
  int total = 0,
  int added = 0,
  int modified = 0,
  int removed = 0,
  int unchanged = 0,
  int failed = 0,
  int skipped = 0,
  int overwritten = 0,
  int excluded = 0,
  bool excludedTruncated = false,
  String? error,
  String? phase,
}) {
  return ShareSyncRun(
    id: id,
    startedAt: startedAt,
    finishedAt: finishedAt,
    status: status,
    rawStatus: status.wireValue,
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
    rawMap: const <String, dynamic>{},
  );
}

/// Runs covering all six Core RunStatus values, phases, errors and counters.
Map<String, List<ShareSyncRun>> demoShareSyncRuns() {
  return <String, List<ShareSyncRun>>{
    demoShareSyncAnimeId: <ShareSyncRun>[
      _run(
        id: 'run-anime-running',
        status: ShareSyncRunStatus.running,
        phase: 'scanning',
        startedAt: DateTime.utc(2026, 12, 18, 1, 30),
      ),
      _run(
        id: 'run-anime-completed',
        status: ShareSyncRunStatus.completed,
        startedAt: DateTime.utc(2026, 12, 18, 1),
        finishedAt: DateTime.utc(2026, 12, 18, 1, 2),
        total: 12,
        added: 5,
        modified: 3,
        removed: 1,
        unchanged: 0,
        skipped: 2,
        overwritten: 1,
        excluded: 1,
      ),
      _run(
        id: 'run-anime-failed',
        status: ShareSyncRunStatus.failed,
        startedAt: DateTime.utc(2026, 12, 17, 23),
        finishedAt: DateTime.utc(2026, 12, 17, 23, 0, 10),
        error: '分享目录获取失败: 网络请求超时',
      ),
    ],
    demoShareSyncLocalId: <ShareSyncRun>[
      _run(
        id: 'run-local-partial',
        status: ShareSyncRunStatus.completedWithErrors,
        startedAt: DateTime.utc(2026, 12, 18, 0, 40),
        finishedAt: DateTime.utc(2026, 12, 18, 0, 45),
        total: 8,
        added: 5,
        modified: 1,
        unchanged: 1,
        failed: 2,
        skipped: 1,
        overwritten: 1,
        excluded: 2,
        excludedTruncated: true,
        error: '2 个文件执行失败: 目标磁盘空间不足',
      ),
      _run(
        id: 'run-local-completed',
        status: ShareSyncRunStatus.completed,
        startedAt: DateTime.utc(2026, 12, 17, 3, 30),
        finishedAt: DateTime.utc(2026, 12, 17, 3, 33),
        total: 10,
        added: 3,
        modified: 1,
        removed: 1,
        unchanged: 5,
        skipped: 2,
        overwritten: 1,
      ),
      _run(
        id: 'run-local-cancelled',
        status: ShareSyncRunStatus.cancelled,
        startedAt: DateTime.utc(2026, 12, 16, 21),
        finishedAt: DateTime.utc(2026, 12, 16, 21, 0, 5),
      ),
    ],
    demoShareSyncInvalidId: <ShareSyncRun>[
      _run(
        id: 'run-invalid-failed',
        status: ShareSyncRunStatus.failed,
        startedAt: DateTime.utc(2026, 12, 17, 18),
        finishedAt: DateTime.utc(2026, 12, 17, 18, 0, 2),
        error: '分享链接已失效，无法获取目录',
      ),
      _run(
        id: 'run-invalid-interrupted',
        status: ShareSyncRunStatus.interrupted,
        startedAt: DateTime.utc(2026, 12, 16, 12),
        finishedAt: DateTime.utc(2026, 12, 16, 12, 1),
        total: 3,
        added: 1,
        error: '应用退出导致运行中断，将在下次启动后重试',
      ),
    ],
  };
}

ShareSyncRunItem _item({
  required int id,
  required String path,
  required String action,
  required String status,
  String target = 'netdisk:/同步/追番',
  String? transferTaskId,
  String? downloadTaskId,
  String? versionedOldPath,
  String? error,
  String? reason,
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
    versionedOldPath: versionedOldPath,
    error: error,
    reason: reason,
    rawMap: const <String, dynamic>{},
  );
}

Map<String, List<ShareSyncRunItem>> demoShareSyncItems() {
  final List<ShareSyncRunItem> completed = <ShareSyncRunItem>[
    for (int i = 1; i <= 5; i++)
      _item(
        id: i,
        path: '/动画/第${i.toString().padLeft(2, '0')}话.mp4',
        action: 'added',
        status: 'completed',
        transferTaskId: 'ut-anime-$i',
      ),
    for (int i = 1; i <= 3; i++)
      _item(
        id: 5 + i,
        path: '/动画/主题曲$i.mp3',
        action: 'modified',
        status: 'completed',
        downloadTaskId: 'dl-anime-$i',
        versionedOldPath: '/同步/追番/旧版/主题曲$i.mp3',
      ),
    _item(id: 9, path: '/动画/旧预告.mp4', action: 'removed', status: 'completed'),
    _item(
      id: 10,
      path: '/动画/未变化.txt',
      action: 'skipped',
      status: 'skipped',
      reason: 'already_exists',
    ),
    _item(
      id: 11,
      path: '/动画/未变化2.txt',
      action: 'skipped',
      status: 'skipped',
      reason: 'unchanged',
    ),
    _item(
      id: 12,
      path: '/动画/缓存.tmp',
      action: 'excluded',
      status: 'excluded',
      reason: 'pattern:*.tmp',
    ),
  ];
  return <String, List<ShareSyncRunItem>>{
    'run-anime-running': <ShareSyncRunItem>[
      _item(
        id: 1,
        path: '/动画/第13话.mp4',
        action: 'added',
        status: 'transferring',
        transferTaskId: 'ut-running-1',
      ),
      _item(id: 2, path: '/动画/第14话.mp4', action: 'added', status: 'pending'),
    ],
    'run-anime-completed': completed,
    'run-anime-failed': const <ShareSyncRunItem>[],
    'run-local-partial': <ShareSyncRunItem>[
      _item(
        id: 101,
        path: '/设计/首页.psd',
        action: 'added',
        status: 'completed',
        target: 'local:D:/ShareSync/Design',
        downloadTaskId: 'dl-local-1',
      ),
      _item(
        id: 102,
        path: '/设计/图标.svg',
        action: 'added',
        status: 'completed',
        target: 'local:D:/ShareSync/Design',
        downloadTaskId: 'dl-local-2',
      ),
      _item(
        id: 103,
        path: '/设计/规范.pdf',
        action: 'modified',
        status: 'failed',
        target: 'local:D:/ShareSync/Design',
        downloadTaskId: 'dl-local-3',
        error: 'download failed: quota_full',
        reason: 'quota_full',
      ),
      _item(
        id: 104,
        path: '/设计/字体.zip',
        action: 'added',
        status: 'failed',
        target: 'local:D:/ShareSync/Design',
        error: 'local_disk_full',
        reason: 'local_disk_full',
      ),
    ],
    'run-local-completed': <ShareSyncRunItem>[
      _item(
        id: 201,
        path: '/设计/年度报告.pdf',
        action: 'added',
        status: 'completed',
        target: 'local:D:/ShareSync/Design',
        downloadTaskId: 'dl-local-10',
      ),
      _item(
        id: 202,
        path: '/设计/品牌手册.pdf',
        action: 'modified',
        status: 'completed',
        target: 'local:D:/ShareSync/Design',
        downloadTaskId: 'dl-local-11',
        versionedOldPath: 'D:/ShareSync/Design/旧版/品牌手册.pdf',
      ),
      _item(
        id: 203,
        path: '/设计/备注.txt',
        action: 'skipped',
        status: 'skipped',
        target: 'local:D:/ShareSync/Design',
        reason: 'unchanged',
      ),
    ],
    'run-local-cancelled': const <ShareSyncRunItem>[],
    'run-invalid-failed': const <ShareSyncRunItem>[],
    'run-invalid-interrupted': <ShareSyncRunItem>[
      _item(
        id: 301,
        path: '/文档/计划.docx',
        action: 'added',
        status: 'pending',
        target: 'local:D:/ShareSync/Broken',
      ),
    ],
  };
}

ShareSyncSubtask _subtask({
  required String taskId,
  required String name,
  required String kind,
  required String status,
  int downloaded = 0,
  int total = 0,
  double progress = 0,
  int speed = 0,
  int? etaSeconds,
  String? parentTaskId,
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

Map<String, List<ShareSyncSubtask>> demoShareSyncSubtasks() {
  return <String, List<ShareSyncSubtask>>{
    demoShareSyncAnimeId: <ShareSyncSubtask>[
      _subtask(
        taskId: 'sub-dl-anime-03',
        name: '下载 第03话.mp4',
        kind: 'download',
        status: 'downloading',
        downloaded: 2 * _mib,
        total: 8 * _mib,
        progress: 25,
        speed: 512 * 1024,
        etaSeconds: 12,
        parentTaskId: 'ut-active',
      ),
      _subtask(
        taskId: 'sub-ut-anime-04',
        name: '转存 第04话.mp4',
        kind: 'transfer',
        status: 'transferring',
        downloaded: 1,
        total: 3,
        progress: 33.3,
      ),
    ],
    demoShareSyncLocalId: <ShareSyncSubtask>[
      _subtask(
        taskId: 'sub-dl-local-01',
        name: '下载 年度报告.pdf',
        kind: 'download',
        status: 'running',
        downloaded: 1024 * 1024,
        total: 4 * _mib,
        progress: 25,
        speed: 256 * 1024,
        etaSeconds: 30,
      ),
    ],
    demoShareSyncInvalidId: const <ShareSyncSubtask>[],
  };
}

typedef FakeCreateShareSyncCall = ({
  String name,
  String shareUrl,
  String? password,
  ShareSyncTarget target,
  ShareSyncConflictStrategy conflictStrategy,
  bool deleteMissing,
  int? pollIntervalSecs,
  ShareSyncPollConfig? pollConfig,
  List<String>? includePaths,
  List<String>? excludePatterns,
  List<String>? excludeRegexPatterns,
  List<String>? includePatterns,
  List<String>? includeRegexPatterns,
  List<String>? excludePaths,
});

typedef FakeShareSyncSetEnabledCall = ({String id, bool enabled});
typedef FakeShareSyncCancelCall = ({String id, String? runId});
typedef FakeShareSyncPagingCall = ({String id, int page, int pageSize});
typedef FakeShareSyncRunItemsCall = ({
  String id,
  int page,
  int pageSize,
  String? status,
  String? action,
  String? q,
});
typedef FakeShareSyncCronCall = ({String expr, int? count});

/// In-memory share-sync repository for widget tests and demo mode. Records
/// every call/argument, supports scripted errors/latency/overrides and mutates
/// subscriptions/runs/subtasks on operations. `cancelScan` mirrors Core's
/// running-run requirement; `resume` clears link-invalid state and starts a
/// running run; `trigger` rejects link-invalid subscriptions unless an override
/// is supplied.
class FakeShareSyncRepository implements ShareSyncRepository {
  FakeShareSyncRepository({
    bool seedDemo = true,
    List<ShareSyncSubscription>? initialSubscriptions,
    Map<String, List<ShareSyncRun>>? initialRuns,
    Map<String, List<ShareSyncRunItem>>? initialItems,
    Map<String, List<ShareSyncSubtask>>? initialSubtasks,
    this.latency = Duration.zero,
  }) : _subscriptions = initialSubscriptions != null
           ? List<ShareSyncSubscription>.of(initialSubscriptions)
           : (seedDemo
                 ? demoShareSyncSubscriptions()
                 : <ShareSyncSubscription>[]),
       _runs = initialRuns != null
           ? <String, List<ShareSyncRun>>{
               for (final MapEntry<String, List<ShareSyncRun>> entry
                   in initialRuns.entries)
                 entry.key: List<ShareSyncRun>.of(entry.value),
             }
           : (initialSubscriptions != null || !seedDemo
                 ? <String, List<ShareSyncRun>>{}
                 : demoShareSyncRuns()),
       _items = initialItems != null
           ? <String, List<ShareSyncRunItem>>{
               for (final MapEntry<String, List<ShareSyncRunItem>> entry
                   in initialItems.entries)
                 entry.key: List<ShareSyncRunItem>.of(entry.value),
             }
           : (initialSubscriptions != null || !seedDemo
                 ? <String, List<ShareSyncRunItem>>{}
                 : demoShareSyncItems()),
       _subtasks = initialSubtasks != null
           ? <String, List<ShareSyncSubtask>>{
               for (final MapEntry<String, List<ShareSyncSubtask>> entry
                   in initialSubtasks.entries)
                 entry.key: List<ShareSyncSubtask>.of(entry.value),
             }
           : (initialSubscriptions != null || !seedDemo
                 ? <String, List<ShareSyncSubtask>>{}
                 : demoShareSyncSubtasks());

  Duration latency;

  Object? listSubscriptionsError;
  Object? createError;
  /// Optional test gate awaited by [createSubscription] after latency and
  /// before applying the create or throwing [createError].
  Completer<void>? createGate;
  Object? updateError;
  /// Optional test gate awaited by [updateSubscription] after latency and
  /// before applying the patch or throwing [updateError].
  Completer<void>? updateGate;
  Completer<void>? previewCronGate;
  Object? setEnabledError;
  Object? resumeError;
  Object? triggerError;
  Object? cancelError;
  Object? deleteError;
  Object? listRunsError;
  Object? getRunError;
  Object? listRunItemsError;
  Object? listSubtasksError;
  Object? previewCronError;

  ShareSyncTriggerResult? triggerResultOverride;
  ShareSyncCronPreview? cronPreviewOverride;
  /// Optional FIFO of scripted preview responses consumed before
  /// [cronPreviewOverride] and the built-in heuristic.
  final List<ShareSyncCronPreview> cronPreviewResults =
      <ShareSyncCronPreview>[];

  int listSubscriptionsCalls = 0;
  int createCalls = 0;
  int updateCalls = 0;
  int setEnabledCalls = 0;
  int resumeCalls = 0;
  int triggerCalls = 0;
  int cancelCalls = 0;
  int deleteCalls = 0;
  int listRunsCalls = 0;
  int getRunCalls = 0;
  int listRunItemsCalls = 0;
  int listSubtasksCalls = 0;
  int previewCronCalls = 0;
  final List<FakeCreateShareSyncCall> createHistory =
      <FakeCreateShareSyncCall>[];
  final List<({String id, ShareSyncSubscriptionPatch patch})> updateHistory =
      <({String id, ShareSyncSubscriptionPatch patch})>[];
  final List<FakeShareSyncSetEnabledCall> setEnabledHistory =
      <FakeShareSyncSetEnabledCall>[];
  final List<String> resumeIds = <String>[];
  final List<String> triggerIds = <String>[];
  final List<FakeShareSyncCancelCall> cancelHistory =
      <FakeShareSyncCancelCall>[];
  final List<String> deleteIds = <String>[];
  final List<FakeShareSyncPagingCall> listRunsHistory =
      <FakeShareSyncPagingCall>[];
  final List<FakeShareSyncRunItemsCall> getRunHistory =
      <FakeShareSyncRunItemsCall>[];
  final List<FakeShareSyncRunItemsCall> listRunItemsHistory =
      <FakeShareSyncRunItemsCall>[];
  final List<String> listSubtasksIds = <String>[];
  final List<FakeShareSyncCronCall> previewCronHistory =
      <FakeShareSyncCronCall>[];

  final List<ShareSyncSubscription> _subscriptions;
  final Map<String, List<ShareSyncRun>> _runs;
  final Map<String, List<ShareSyncRunItem>> _items;
  final Map<String, List<ShareSyncSubtask>> _subtasks;
  int _nextSubscriptionId = 97001;
  int _nextRunId = 98001;

  List<ShareSyncSubscription> get subscriptions =>
      List<ShareSyncSubscription>.unmodifiable(_subscriptions);

  List<ShareSyncRun> runsOf(String id) =>
      List<ShareSyncRun>.unmodifiable(_runs[id] ?? const <ShareSyncRun>[]);

  List<ShareSyncRunItem> itemsOf(String runId) =>
      List<ShareSyncRunItem>.unmodifiable(
        _items[runId] ?? const <ShareSyncRunItem>[],
      );

  List<ShareSyncSubtask> subtasksOf(String id) =>
      List<ShareSyncSubtask>.unmodifiable(
        _subtasks[id] ?? const <ShareSyncSubtask>[],
      );

  void replaceSubscriptions(List<ShareSyncSubscription> subscriptions) {
    _subscriptions
      ..clear()
      ..addAll(subscriptions);
  }

  void setRunsForSubscription(String id, List<ShareSyncRun> runs) {
    _runs[id] = List<ShareSyncRun>.of(runs);
  }

  void setItemsForRun(String runId, List<ShareSyncRunItem> items) {
    _items[runId] = List<ShareSyncRunItem>.of(items);
  }

  void setSubtasksForSubscription(String id, List<ShareSyncSubtask> subtasks) {
    _subtasks[id] = List<ShareSyncSubtask>.of(subtasks);
  }

  Future<void> _wait() async {
    // Avoid a zero-duration timer: `testWidgets` runs in FakeAsync, where
    // directly awaiting a Future.delayed(Duration.zero) without a pump hangs.
    if (latency > Duration.zero) await Future<void>.delayed(latency);
  }

  CoreException _invalid(String message) => CoreException(
    code: 'invalid_argument',
    message: message,
    retryable: false,
  );

  List<String>? _copyOptionalList(List<String>? values) =>
      values == null ? null : List<String>.of(values);

  /// Mirrors Core's `ShareSubscription::validate` poll-field checks (cron
  /// syntax/min-gap itself is previewed separately by `previewCron`).
  void _validatePollConfig(ShareSyncPollConfig poll) {
    if (poll.mode == ShareSyncPollMode.interval &&
        poll.intervalSecs < 600) {
      throw _invalid('轮询间隔不能小于 600 秒');
    }
    if (poll.mode == ShareSyncPollMode.scheduled) {
      final int? hour = poll.scheduleHour;
      if (hour != null && (hour < 0 || hour > 23)) {
        throw _invalid('schedule_hour 必须在 0-23');
      }
      final int? minute = poll.scheduleMinute;
      if (minute != null && (minute < 0 || minute > 59)) {
        throw _invalid('schedule_minute 必须在 0-59');
      }
    }
    if (poll.mode == ShareSyncPollMode.cron &&
        (poll.cronExpr == null || poll.cronExpr!.trim().isEmpty)) {
      throw _invalid('Cron 模式下必须填写 cron 表达式');
    }
  }

  List<String> _unmodifiableCopy(List<String>? values) =>
      List<String>.unmodifiable(values ?? const <String>[]);

  CoreException _notFound(String message) =>
      CoreException(code: 'not_found', message: message, retryable: false);

  ShareSyncSubscription _requireSubscription(String id) {
    for (final ShareSyncSubscription sub in _subscriptions) {
      if (sub.id == id) return sub;
    }
    throw _notFound('分享同步订阅不存在: $id');
  }

  int _subscriptionIndex(String id) =>
      _subscriptions.indexWhere((ShareSyncSubscription s) => s.id == id);

  void _replaceSubscription(ShareSyncSubscription updated) {
    final int index = _subscriptionIndex(updated.id);
    if (index >= 0) _subscriptions[index] = updated;
  }

  ShareSyncRun _newRunningRun() {
    return ShareSyncRun(
      id: 'run-${_nextRunId++}',
      startedAt: DateTime.now().toUtc(),
      status: ShareSyncRunStatus.running,
      rawStatus: 'running',
      phase: 'scanning',
      rawMap: const <String, dynamic>{},
    );
  }

  void _validatePaging(int page, int pageSize) {
    if (page < 1) throw _invalid('分页页码必须大于等于 1');
    if (pageSize < 1) throw _invalid('每页数量必须大于等于 1');
  }

  Map<String, dynamic> _targetMap(ShareSyncTarget target) {
    switch (target.kind) {
      case ShareSyncTargetKind.netdisk:
        final String remote = target.remotePath.trim();
        if (remote.isEmpty) throw _invalid('网盘目标路径不能为空');
        if (!remote.startsWith('/')) throw _invalid('网盘目标路径必须以 / 开头');
        return <String, dynamic>{'kind': 'netdisk', 'remote_path': remote};
      case ShareSyncTargetKind.local:
        final String local = target.localPath.trim();
        if (local.isEmpty) throw _invalid('本地目标路径不能为空');
        if (!RegExp(r'^(/|[A-Za-z]:[\\/]|\\\\)').hasMatch(local)) {
          throw _invalid('本地目标路径必须为绝对路径（以 / 或盘符开头）');
        }
        return <String, dynamic>{
          'kind': 'local',
          'local_path': local,
          'mode': target.mode == ShareSyncLocalMode.unknown
              ? target.rawMode
              : target.mode.wireValue,
        };
      case ShareSyncTargetKind.unknown:
        throw _invalid('不支持的同步目标类型');
    }
  }

  @override
  Future<List<ShareSyncSubscription>> listSubscriptions() async {
    listSubscriptionsCalls++;
    await _wait();
    final Object? error = listSubscriptionsError;
    if (error != null) throw error;
    return List<ShareSyncSubscription>.unmodifiable(_subscriptions);
  }

  @override
  Future<ShareSyncSubscription> createSubscription({
    required String name,
    required String shareUrl,
    String? password,
    required ShareSyncTarget target,
    required ShareSyncConflictStrategy conflictStrategy,
    required bool deleteMissing,
    int? pollIntervalSecs,
    ShareSyncPollConfig? pollConfig,
    List<String>? includePaths,
    List<String>? excludePatterns,
    List<String>? excludeRegexPatterns,
    List<String>? includePatterns,
    List<String>? includeRegexPatterns,
    List<String>? excludePaths,
  }) async {
    createCalls++;
    createHistory.add((
      name: name,
      shareUrl: shareUrl,
      password: password,
      target: target,
      conflictStrategy: conflictStrategy,
      deleteMissing: deleteMissing,
      pollIntervalSecs: pollIntervalSecs,
      pollConfig: pollConfig,
      includePaths: _copyOptionalList(includePaths),
      excludePatterns: _copyOptionalList(excludePatterns),
      excludeRegexPatterns: _copyOptionalList(excludeRegexPatterns),
      includePatterns: _copyOptionalList(includePatterns),
      includeRegexPatterns: _copyOptionalList(includeRegexPatterns),
      excludePaths: _copyOptionalList(excludePaths),
    ));
    await _wait();
    final Completer<void>? gate = createGate;
    if (gate != null) await gate.future;
    final Object? error = createError;
    if (error != null) throw error;
    final String normalizedName = name.trim();
    final String normalizedUrl = shareUrl.trim();
    if (normalizedName.isEmpty) throw _invalid('订阅名称不能为空');
    if (normalizedUrl.isEmpty) throw _invalid('分享链接不能为空');
    if (!conflictStrategy.isKnown) throw _invalid('不支持的冲突策略');
    if (pollIntervalSecs != null && pollIntervalSecs < 600) {
      throw _invalid('轮询间隔不能小于 600 秒');
    }
    if (pollConfig != null) _validatePollConfig(pollConfig);
    final Map<String, dynamic> targetRaw = _targetMap(target);
    final String normalizedPassword = (password ?? '').trim();
    final DateTime now = DateTime.now().toUtc();
    final String id = 'share-sync-${_nextSubscriptionId++}';
    final ShareSyncTarget normalizedTarget =
        target.kind == ShareSyncTargetKind.netdisk
        ? ShareSyncTarget(
            kind: target.kind,
            rawKind: 'netdisk',
            remotePath: targetRaw['remote_path'] as String,
            saveFsId: target.saveFsId,
            accountUid: target.accountUid,
          )
        : ShareSyncTarget(
            kind: target.kind,
            rawKind: 'local',
            localPath: targetRaw['local_path'] as String,
            mode: target.mode,
            rawMode: target.rawMode,
            downloadUid: target.downloadUid,
            useDefaultDownloadAccount: target.useDefaultDownloadAccount,
          );
    final ShareSyncPollConfig poll = pollConfig ??
        (pollIntervalSecs == null
            ? const ShareSyncPollConfig()
            : ShareSyncPollConfig(
            enabled: true,
            mode: ShareSyncPollMode.interval,
            rawMode: 'interval',
            intervalSecs: pollIntervalSecs,
          ));
    final List<String> nextIncludePaths = _unmodifiableCopy(includePaths);
    final List<String> nextExcludePatterns = _unmodifiableCopy(
      excludePatterns,
    );
    final List<String> nextExcludeRegexPatterns = _unmodifiableCopy(
      excludeRegexPatterns,
    );
    final List<String> nextIncludePatterns = _unmodifiableCopy(
      includePatterns,
    );
    final List<String> nextIncludeRegexPatterns = _unmodifiableCopy(
      includeRegexPatterns,
    );
    final List<String> nextExcludePaths = _unmodifiableCopy(excludePaths);
    final ShareSyncSubscription created = ShareSyncSubscription(
      id: id,
      ownerUid: 10001,
      name: normalizedName,
      shareUrl: normalizedUrl,
      password: normalizedPassword.isEmpty ? null : normalizedPassword,
      includePaths: nextIncludePaths,
      excludePatterns: nextExcludePatterns,
      excludeRegexPatterns: nextExcludeRegexPatterns,
      includePatterns: nextIncludePatterns,
      includeRegexPatterns: nextIncludeRegexPatterns,
      excludePaths: nextExcludePaths,
      targets: <ShareSyncTarget>[normalizedTarget],
      conflictStrategy: conflictStrategy,
      rawConflictStrategy: conflictStrategy.wireValue,
      deleteMissing: deleteMissing,
      pollConfig: poll,
      enabled: true,
      consecutiveLinkFailures: 0,
      linkInvalid: false,
      createdAt: now,
      updatedAt: now,
      rawMap: Map<String, dynamic>.unmodifiable(<String, dynamic>{
        'id': id,
        'name': normalizedName,
        'share_url': normalizedUrl,
        'targets': <Map<String, dynamic>>[targetRaw],
        'enabled': true,
        'conflict_strategy': conflictStrategy.wireValue,
        'delete_missing': deleteMissing,
        'include_paths': nextIncludePaths,
        'exclude_patterns': nextExcludePatterns,
        'exclude_regex_patterns': nextExcludeRegexPatterns,
        'include_patterns': nextIncludePatterns,
        'include_regex_patterns': nextIncludeRegexPatterns,
        'exclude_paths': nextExcludePaths,
      }),
    );
    _subscriptions.add(created);
    _runs[id] = <ShareSyncRun>[];
    _subtasks[id] = <ShareSyncSubtask>[];
    return created;
  }

  @override
  Future<ShareSyncSubscription> updateSubscription(
    String id,
    ShareSyncSubscriptionPatch patch,
  ) async {
      updateCalls++;
      updateHistory.add((id: id, patch: patch));
      await _wait();
      final Completer<void>? gate = updateGate;
      if (gate != null) await gate.future;
      final Object? error = updateError;
    if (error != null) throw error;
    final ShareSyncSubscription current = _requireSubscription(id);
    if (patch.targets != null && patch.targets!.isEmpty) {
      throw _invalid('至少需要一个同步目标');
    }
    if (patch.pollConfig != null) _validatePollConfig(patch.pollConfig!);
    final String? nextPassword = patch.clearPassword
        ? null
        : (patch.password == null
              ? current.password
              : ((patch.password!.trim().isEmpty)
                    ? null
                    : patch.password!.trim()));
    final ShareSyncSubscription updated = current.copyWith(
      name: patch.name?.trim(),
      shareUrl: patch.shareUrl?.trim(),
      password: nextPassword,
      includePaths: _copyOptionalList(patch.includePaths),
      excludePatterns: _copyOptionalList(patch.excludePatterns),
      excludeRegexPatterns: _copyOptionalList(patch.excludeRegexPatterns),
      includePatterns: _copyOptionalList(patch.includePatterns),
      includeRegexPatterns: _copyOptionalList(patch.includeRegexPatterns),
      excludePaths: _copyOptionalList(patch.excludePaths),
      targets: patch.targets,
      conflictStrategy: patch.conflictStrategy,
      rawConflictStrategy: patch.conflictStrategy?.wireValue,
      deleteMissing: patch.deleteMissing,
      pollConfig: patch.pollConfig,
      enabled: patch.enabled,
      updatedAt: DateTime.now().toUtc(),
    );
    _replaceSubscription(updated);
    return updated;
  }

  @override
  Future<bool> setEnabled(String id, bool enabled) async {
    setEnabledCalls++;
    setEnabledHistory.add((id: id, enabled: enabled));
    await _wait();
    final Object? error = setEnabledError;
    if (error != null) throw error;
    final ShareSyncSubscription current = _requireSubscription(id);
    _replaceSubscription(
      current.copyWith(enabled: enabled, updatedAt: DateTime.now().toUtc()),
    );
    return enabled;
  }

  @override
  Future<ShareSyncResumeResult> resume(String id) async {
    resumeCalls++;
    resumeIds.add(id);
    await _wait();
    final Object? error = resumeError;
    if (error != null) throw error;
    final ShareSyncSubscription current = _requireSubscription(id);
    _replaceSubscription(
      current.copyWith(
        linkInvalid: false,
        linkInvalidReason: null,
        consecutiveLinkFailures: 0,
        updatedAt: DateTime.now().toUtc(),
      ),
    );
    final ShareSyncRun run = _newRunningRun();
    _runs.putIfAbsent(id, () => <ShareSyncRun>[]).insert(0, run);
    _items[run.id] = <ShareSyncRunItem>[];
    return ShareSyncResumeResult(subscriptionId: id, resumed: true);
  }

  @override
  Future<ShareSyncTriggerResult> trigger(String id) async {
    triggerCalls++;
    triggerIds.add(id);
    await _wait();
    final Object? error = triggerError;
    if (error != null) throw error;
    final ShareSyncSubscription current = _requireSubscription(id);
    final ShareSyncTriggerResult? override = triggerResultOverride;
    if (override != null) return override;
    if (current.linkInvalid) {
      throw _invalid(
        current.linkInvalidReason?.trim().isNotEmpty == true
            ? '分享链接已失效，请先恢复订阅: ${current.linkInvalidReason}'
            : '分享链接已失效，请先恢复订阅',
      );
    }
    final ShareSyncRun run = _newRunningRun();
    _runs.putIfAbsent(id, () => <ShareSyncRun>[]).insert(0, run);
    _items[run.id] = <ShareSyncRunItem>[];
    return ShareSyncTriggerResult(
      subscriptionId: id,
      triggered: true,
      runId: run.id,
      resumedExisting: false,
      pendingResume: false,
    );
  }

  @override
  Future<ShareSyncCancelResult> cancelScan(String id, {String? runId}) async {
    cancelCalls++;
    cancelHistory.add((id: id, runId: runId));
    await _wait();
    final Object? error = cancelError;
    if (error != null) throw error;
    _requireSubscription(id);
    final List<ShareSyncRun> runs = _runs[id] ?? <ShareSyncRun>[];
    int targetIndex = -1;
    if (runId != null && runId.trim().isNotEmpty) {
      targetIndex = runs.indexWhere(
        (ShareSyncRun run) => run.id == runId.trim(),
      );
      if (targetIndex < 0 || !runs[targetIndex].isActive) {
        throw const CoreException(
          code: 'conflict',
          message: '无法取消扫描：指定的运行不存在或不在可取消阶段',
          retryable: false,
        );
      }
    } else {
      targetIndex = runs.indexWhere((ShareSyncRun run) => run.isActive);
      if (targetIndex < 0) {
        throw const CoreException(
          code: 'conflict',
          message: '缺少 run_id：无法确认要取消哪一轮扫描',
          retryable: false,
        );
      }
    }
    final ShareSyncRun target = runs[targetIndex];
    final DateTime now = DateTime.now().toUtc();
    runs[targetIndex] = ShareSyncRun(
      id: target.id,
      startedAt: target.startedAt,
      finishedAt: now,
      status: ShareSyncRunStatus.cancelled,
      rawStatus: 'cancelled',
      totalCount: target.totalCount,
      addedCount: target.addedCount,
      modifiedCount: target.modifiedCount,
      removedCount: target.removedCount,
      unchangedCount: target.unchangedCount,
      failedCount: target.failedCount,
      skippedCount: target.skippedCount,
      overwrittenCount: target.overwrittenCount,
      excludedCount: target.excludedCount,
      excludedTruncated: target.excludedTruncated,
      error: target.error,
      phase: target.phase,
      rawMap: target.rawMap,
    );
    _subtasks[id] = <ShareSyncSubtask>[];
    return ShareSyncCancelResult(
      subscriptionId: id,
      runId: target.id,
      cancelled: true,
    );
  }

  @override
  Future<ShareSyncDeleteResult> deleteSubscription(String id) async {
    deleteCalls++;
    deleteIds.add(id);
    await _wait();
    final Object? error = deleteError;
    if (error != null) throw error;
    _requireSubscription(id);
    final List<String> runIds = <String>[
      for (final ShareSyncRun run in _runs[id] ?? const <ShareSyncRun>[])
        run.id,
    ];
    _subscriptions.removeAt(_subscriptionIndex(id));
    _runs.remove(id);
    _subtasks.remove(id);
    for (final String runId in runIds) {
      _items.remove(runId);
    }
    return ShareSyncDeleteResult(deleted: id);
  }

  @override
  Future<List<ShareSyncRun>> listRuns(
    String id, {
    int page = 1,
    int pageSize = 10,
  }) async {
    listRunsCalls++;
    listRunsHistory.add((id: id, page: page, pageSize: pageSize));
    await _wait();
    final Object? error = listRunsError;
    if (error != null) throw error;
    _requireSubscription(id);
    _validatePaging(page, pageSize);
    final List<ShareSyncRun> all = _runs[id] ?? const <ShareSyncRun>[];
    final int start = (page - 1) * pageSize;
    if (start >= all.length) return const <ShareSyncRun>[];
    final int end = start + pageSize > all.length
        ? all.length
        : start + pageSize;
    return List<ShareSyncRun>.unmodifiable(all.sublist(start, end));
  }

  ShareSyncRun? _findRun(String runId) {
    for (final List<ShareSyncRun> runs in _runs.values) {
      for (final ShareSyncRun run in runs) {
        if (run.id == runId) return run;
      }
    }
    return null;
  }

  List<ShareSyncRunItem> _filteredItems(
    String runId, {
    String? status,
    String? action,
    String? q,
  }) {
    final String? statusFilter = status?.trim().toLowerCase();
    final String? actionFilter = action?.trim().toLowerCase();
    final String? keyword = q?.trim().toLowerCase();
    Iterable<ShareSyncRunItem> items =
        _items[runId] ?? const <ShareSyncRunItem>[];
    if (statusFilter != null &&
        statusFilter.isNotEmpty &&
        statusFilter != 'all') {
      items = items.where(
        (ShareSyncRunItem item) => item.rawStatus.toLowerCase() == statusFilter,
      );
    }
    if (actionFilter != null &&
        actionFilter.isNotEmpty &&
        actionFilter != 'all') {
      items = items.where(
        (ShareSyncRunItem item) => item.rawAction.toLowerCase() == actionFilter,
      );
    }
    if (keyword != null && keyword.isNotEmpty) {
      items = items.where(
        (ShareSyncRunItem item) => item.path.toLowerCase().contains(keyword),
      );
    }
    return items.toList(growable: false);
  }

  ShareSyncRunFacets _facetsFor(String runId) {
    final Map<String, int> statusCounts = <String, int>{};
    final Map<String, int> actionCounts = <String, int>{};
    for (final ShareSyncRunItem item
        in _items[runId] ?? const <ShareSyncRunItem>[]) {
      statusCounts[item.rawStatus] = (statusCounts[item.rawStatus] ?? 0) + 1;
      actionCounts[item.rawAction] = (actionCounts[item.rawAction] ?? 0) + 1;
    }
    return ShareSyncRunFacets(
      statusCounts: Map<String, int>.unmodifiable(statusCounts),
      actionCounts: Map<String, int>.unmodifiable(actionCounts),
    );
  }

  @override
  Future<ShareSyncRunDetail> getRun(
    String runId, {
    int page = 1,
    int pageSize = 10,
    String? status,
    String? action,
    String? q,
  }) async {
    getRunCalls++;
    getRunHistory.add((
      id: runId,
      page: page,
      pageSize: pageSize,
      status: status,
      action: action,
      q: q,
    ));
    await _wait();
    final Object? error = getRunError;
    if (error != null) throw error;
    _validatePaging(page, pageSize);
    final ShareSyncRun? run = _findRun(runId);
    if (run == null) throw _notFound('运行记录不存在: $runId');
    final List<ShareSyncRunItem> filtered = _filteredItems(
      runId,
      status: status,
      action: action,
      q: q,
    );
    final int start = (page - 1) * pageSize;
    final List<ShareSyncRunItem> slice = start >= filtered.length
        ? const <ShareSyncRunItem>[]
        : filtered.sublist(
            start,
            start + pageSize > filtered.length
                ? filtered.length
                : start + pageSize,
          );
    return ShareSyncRunDetail(
      run: run,
      items: List<ShareSyncRunItem>.unmodifiable(slice),
      itemTotalCount: filtered.length,
      itemPage: page,
      itemPageSize: pageSize,
      facets: _facetsFor(runId),
    );
  }

  @override
  Future<ShareSyncRunItemsPage> listRunItems(
    String runId, {
    int page = 1,
    int pageSize = 10,
    String? status,
    String? action,
    String? q,
  }) async {
    listRunItemsCalls++;
    listRunItemsHistory.add((
      id: runId,
      page: page,
      pageSize: pageSize,
      status: status,
      action: action,
      q: q,
    ));
    await _wait();
    final Object? error = listRunItemsError;
    if (error != null) throw error;
    _validatePaging(page, pageSize);
    if (_findRun(runId) == null) throw _notFound('运行记录不存在: $runId');
    final List<ShareSyncRunItem> filtered = _filteredItems(
      runId,
      status: status,
      action: action,
      q: q,
    );
    final int start = (page - 1) * pageSize;
    final List<ShareSyncRunItem> slice = start >= filtered.length
        ? const <ShareSyncRunItem>[]
        : filtered.sublist(
            start,
            start + pageSize > filtered.length
                ? filtered.length
                : start + pageSize,
          );
    return ShareSyncRunItemsPage(
      items: List<ShareSyncRunItem>.unmodifiable(slice),
      total: filtered.length,
      page: page,
      pageSize: pageSize,
      facets: _facetsFor(runId),
    );
  }

  @override
  Future<List<ShareSyncSubtask>> listSubtasks(String id) async {
    listSubtasksCalls++;
    listSubtasksIds.add(id);
    await _wait();
    final Object? error = listSubtasksError;
    if (error != null) throw error;
    _requireSubscription(id);
    return List<ShareSyncSubtask>.unmodifiable(
      _subtasks[id] ?? const <ShareSyncSubtask>[],
    );
  }

  @override
  Future<ShareSyncCronPreview> previewCron(String expr, {int? count}) async {
    previewCronCalls++;
    previewCronHistory.add((expr: expr, count: count));
    await _wait();
    final Completer<void>? gate = previewCronGate;
    if (gate != null) await gate.future;
    final Object? error = previewCronError;
    if (error != null) throw error;
    if (cronPreviewResults.isNotEmpty) {
      return cronPreviewResults.removeAt(0);
    }
    final ShareSyncCronPreview? override = cronPreviewOverride;
    if (override != null) return override;
    final String normalized = expr.trim();
    final int requested = (count ?? 5).clamp(1, 10);
    if (normalized.isEmpty || normalized == 'bad') {
      return const ShareSyncCronPreview(valid: false, error: '无效的 cron 表达式');
    }
    if (normalized == '* * * * *') {
      return const ShareSyncCronPreview(
        valid: false,
        description: '每分钟',
        error: '触发过于频繁：相邻两次执行至少需要 10 分钟（600 秒）',
      );
    }
    return ShareSyncCronPreview(
      valid: true,
      description: normalized == '*/10 * * * *' ? '每 10 分钟' : normalized,
      nextRuns: <String>[
        for (int i = 0; i < requested; i++)
          '2026-12-18 03:${(i * 10).toString().padLeft(2, '0')}',
      ],
      utcOffsetMinutes: 0,
    );
  }
}
