import 'dart:async';
import 'dart:convert';

import 'package:baidupcs_app/core/utils/app_formatters.dart';
import 'package:baidupcs_app/data/core_events.dart';
import 'package:baidupcs_app/data/fake_auth_repository.dart';
import 'package:baidupcs_app/data/fake_backup_repository.dart';
import 'package:baidupcs_app/data/fake_core_events_source.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/features/auth/auth_controller.dart';
import 'package:baidupcs_app/features/backup/backup_controller.dart';
import 'package:baidupcs_app/features/backup/backup_page.dart';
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

BackupConfig _config({
  required String id,
  String name = '文档备份',
  String localPath = r'D:\Docs',
  String remotePath = '/备份/文档',
  bool enabled = true,
}) {
  return BackupConfig(
    id: id,
    name: name,
    localPath: localPath,
    remotePath: remotePath,
    direction: BackupDirection.upload,
    rawDirection: 'upload',
    enabled: enabled,
    encryptEnabled: false,
    createdAt: DateTime.utc(2026, 12, 15, 1),
    updatedAt: DateTime.utc(2026, 12, 17, 2, 5),
    ownerUid: 10001,
    rawMap: <String, dynamic>{
      'id': id,
      'name': name,
      'enabled': enabled,
      'encrypt_enabled': false,
    },
  );
}

BackupTask _task({
  required String id,
  String configId = 'cfg-a',
  BackupTaskStatus status = BackupTaskStatus.queued,
  int completed = 0,
  int failed = 0,
  int skipped = 0,
  int total = 0,
  int transferredBytes = 0,
  int totalBytes = 0,
  String? subPhase,
  BackupScanProgress? scanProgress,
  String? errorMessage,
  DateTime? createdAt,
}) {
  return BackupTask(
    id: id,
    configId: configId,
    status: status,
    rawStatus: status.wireValue,
    subPhase: subPhase,
    triggerType: BackupTriggerType.manual,
    rawTriggerType: 'manual',
    completedCount: completed,
    failedCount: failed,
    skippedCount: skipped,
    totalCount: total,
    transferredBytes: transferredBytes,
    totalBytes: totalBytes,
    scanProgress: scanProgress,
    createdAt: createdAt ?? DateTime.utc(2026, 12, 17, 3),
    errorMessage: errorMessage,
    ownerUid: 10001,
  );
}

/// Delegates to the fake repository, optionally holding the snapshot returned
/// by a read call at a Completer so tests can control in-flight timing.
class _GatedBackupRepository extends FakeBackupRepository {
  _GatedBackupRepository({
    required List<BackupConfig> configs,
    required Map<String, List<BackupTask>> tasks,
  }) : super(seedDemo: false, initialConfigs: configs, initialTasks: tasks);

  final Set<String> _holdNext = <String>{};
  final Map<String, Completer<void>> _gates = <String, Completer<void>>{};
  final Map<String, int> heldStarts = <String, int>{};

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
  Future<BackupManagerStatus> managerStatus() async =>
      _maybeHold('managerStatus', await super.managerStatus());

  @override
  Future<BackupEncryptionStatus> encryptionStatus() async =>
      _maybeHold('encryptionStatus', await super.encryptionStatus());

  @override
  Future<List<BackupConfig>> listConfigs() async =>
      _maybeHold('listConfigs', await super.listConfigs());

  @override
  Future<BackupTaskPage> listTasks(
    String configId, {
    int page = 1,
    int pageSize = 10,
  }) async => _maybeHold(
    'listTasks',
    await super.listTasks(configId, page: page, pageSize: pageSize),
  );
}

class _BackupLiveHarness {
  _BackupLiveHarness({
    required this.app,
    required this.repo,
    required this.source,
  });

  final AppHarness app;
  final _GatedBackupRepository repo;
  final FakeCoreEventsSource source;
}

Future<_BackupLiveHarness> _open(
  WidgetTester tester, {
  List<BackupConfig>? configs,
  Map<String, List<BackupTask>>? tasks,
  Size size = const Size(1440, 1400),
  _GatedBackupRepository? repo,
  FakeCoreEventsSource? source,
}) async {
  final FakeCoreEventsSource events = source ?? FakeCoreEventsSource();
  final _GatedBackupRepository repository =
      repo ??
      _GatedBackupRepository(
        configs: configs ?? <BackupConfig>[_config(id: 'cfg-a')],
        tasks:
            tasks ??
            <String, List<BackupTask>>{
              'cfg-a': <BackupTask>[_task(id: 'bt-a')],
            },
      );
  final AppHarness app = await pumpTestApp(
    tester,
    size: size,
    overrides: <Override>[
      backupRepositoryProvider.overrideWithValue(repository),
      coreEventsSourceProvider.overrideWithValue(events),
    ],
  );
  await goTo(tester, app, '/backup');
  return _BackupLiveHarness(app: app, repo: repository, source: events);
}

Finder _key(String key) => find.byKey(ValueKey<String>(key));

String _textOfKey(WidgetTester tester, String key) {
  return tester.widget<Text>(_key(key)).data ?? '';
}

int _taskCalls(_GatedBackupRepository repo, String configId) => repo
    .listTasksHistory
    .where((FakeListBackupTasksCall c) => c.configId == configId)
    .length;

Future<void> _expand(WidgetTester tester, String configId) async {
  // The compact record-stats card above configs moves the first config card
  // below the initial phone viewport; scroll lazily until it is built.
  await tester.scrollUntilVisible(
    _key('backup-config-toggle-tasks-$configId'),
    220,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.ensureVisible(_key('backup-config-toggle-tasks-$configId'));
  await tester.pump();
  await tester.tap(_key('backup-config-toggle-tasks-$configId'));
  await tester.pumpAndSettle();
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

CoreEvent _backupEvent(
  String type, {
  String taskId = 'bt-a',
  int seq = 1,
  Map<String, Object?>? extra,
}) {
  return CoreEvent(
    seq: seq,
    category: 'backup',
    eventType: type,
    taskId: taskId,
    isActive: true,
    payloadJson: jsonEncode(<String, Object?>{
      'category': 'backup',
      'event': <String, Object?>{
        'event_type': type,
        'task_id': taskId,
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
    payloadJson: type == 'lagged' ? '{"skipped":4}' : '{}',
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

void main() {
  group('Backup live refresh · coalescing / scope / status', () {
    testWidgets(
      'backup progress burst merges into ONE silent refresh of configs, manager, encryption and only loaded expanded tasks; unexpanded config untouched; other event families ignored; no skeleton/error and UI updates',
      (tester) async {
        final BackupConfig cfgA = _config(id: 'cfg-a', name: '文档备份');
        final BackupConfig cfgB = _config(
          id: 'cfg-b',
          name: '照片备份',
          localPath: r'D:\Photos',
          remotePath: '/备份/照片',
          enabled: false,
        );
        final _BackupLiveHarness h = await _open(
          tester,
          configs: <BackupConfig>[cfgA, cfgB],
          tasks: <String, List<BackupTask>>{
            'cfg-a': <BackupTask>[
              _task(id: 'bt-a'),
              _task(
                id: 'bt-b',
                status: BackupTaskStatus.completed,
                completed: 2,
                total: 2,
              ),
            ],
            'cfg-b': <BackupTask>[_task(id: 'bt-b-only', configId: 'cfg-b')],
          },
        );
        await _expand(tester, 'cfg-a');
        expect(_textOfKey(tester, 'backup-task-status-bt-a'), '排队中');
        expect(_textOfKey(tester, 'backup-status-active-count'), '2');

        // Unrelated categories never trigger backup refreshes.
        final int configsBefore = h.repo.listConfigsCalls;
        final int managerBefore = h.repo.managerStatusCalls;
        final int encryptionBefore = h.repo.encryptionStatusCalls;
        final int tasksABefore = _taskCalls(h.repo, 'cfg-a');
        final int tasksBBefore = _taskCalls(h.repo, 'cfg-b');
        expect(tasksABefore, 1);
        expect(tasksBBefore, 0);

        for (final CoreEvent other in <CoreEvent>[
          _otherEvent('upload', 'progress'),
          _otherEvent('share_sync', 'scan_progress'),
          _otherEvent('download', 'progress'),
          const CoreEvent(
            seq: 5,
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
        expect(h.repo.listConfigsCalls, configsBefore);
        expect(h.repo.managerStatusCalls, managerBefore);
        expect(h.repo.encryptionStatusCalls, encryptionBefore);
        expect(_taskCalls(h.repo, 'cfg-a'), tasksABefore);
        expect(_taskCalls(h.repo, 'cfg-b'), tasksBBefore);

        // Server-side changes that the silent refresh should pick up.
        final BackupTask updatedA = _task(
          id: 'bt-a',
          status: BackupTaskStatus.transferring,
          subPhase: '上传中',
          completed: 3,
          failed: 1,
          skipped: 2,
          total: 10,
          transferredBytes: 524288,
          totalBytes: 1048576,
        );
        final BackupTask updatedB = _task(
          id: 'bt-b',
          status: BackupTaskStatus.completed,
          completed: 2,
          total: 2,
        );
        h.repo.replaceConfigs(<BackupConfig>[
          _config(id: 'cfg-a', name: '文档备份 · 已更新', enabled: false),
          cfgB,
        ]);
        h.repo.setTasksForConfig('cfg-a', <BackupTask>[updatedA, updatedB]);
        h.repo.setTasksForConfig('cfg-b', <BackupTask>[
          _task(
            id: 'bt-b-only',
            configId: 'cfg-b',
            status: BackupTaskStatus.failed,
            errorMessage: '不应刷新未展开配置',
          ),
        ]);
        h.repo.managerStatusOverride = const BackupManagerStatus(
          configCount: 2,
          activeTaskCount: 7,
          watcherRunning: true,
          watchedPathCount: 4,
          pollScheduleCount: 3,
          encryptionEnabled: true,
        );
        h.repo.encryptionStatusOverride = const BackupEncryptionStatus(
          enabled: true,
          hasKey: false,
          algorithm: 'Aes256Gcm',
        );

        // High-frequency sequential events in one window.
        for (int i = 0; i < 5; i++) {
          h.source.emit(
            _backupEvent(
              i.isEven ? 'progress' : 'file_progress',
              taskId: 'bt-a',
              seq: i + 1,
              extra: i.isEven
                  ? <String, Object?>{'completed_count': i, 'total_count': 10}
                  : <String, Object?>{'transferred_bytes': i * 1024},
            ),
          );
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(h.repo.listConfigsCalls, configsBefore);
        expect(_taskCalls(h.repo, 'cfg-a'), tasksABefore);
        expect(_textOfKey(tester, 'backup-task-status-bt-a'), '排队中');
        await tester.pump(const Duration(milliseconds: 270));
        await tester.pump();
        await tester.pumpAndSettle();

        expect(h.repo.listConfigsCalls, configsBefore + 1);
        expect(h.repo.managerStatusCalls, managerBefore + 1);
        expect(h.repo.encryptionStatusCalls, encryptionBefore + 1);
        expect(_taskCalls(h.repo, 'cfg-a'), tasksABefore + 1);
        expect(_taskCalls(h.repo, 'cfg-b'), tasksBBefore);
        expect(
          h.repo.listTasksHistory
              .where((FakeListBackupTasksCall c) => c.configId == 'cfg-a')
              .last
              .page,
          1,
        );

        // Task progress/state/bytes updated in place.
        expect(_textOfKey(tester, 'backup-task-status-bt-a'), '传输中');
        expect(_textOfKey(tester, 'backup-task-subphase-bt-a'), '阶段：上传中');
        expect(_textOfKey(tester, 'backup-task-counts-bt-a'), '已完成 3/10 个文件');
        expect(_textOfKey(tester, 'backup-task-failed-bt-a'), '失败 1');
        expect(_textOfKey(tester, 'backup-task-skipped-bt-a'), '跳过 2');
        expect(_textOfKey(tester, 'backup-task-percent-bt-a'), '50%');
        expect(
          _textOfKey(tester, 'backup-task-bytes-bt-a'),
          '已传输 ${AppFormatters.bytes(524288)} / ${AppFormatters.bytes(1048576)}',
        );

        // Configs/manager/encryption also refreshed silently.
        expect(_textOfKey(tester, 'backup-config-name-cfg-a'), '文档备份 · 已更新');
        expect(
          tester
              .widget<Switch>(_key('backup-config-enabled-switch-cfg-a'))
              .value,
          isFalse,
        );
        expect(_textOfKey(tester, 'backup-status-active-count'), '7');
        expect(_textOfKey(tester, 'backup-status-watcher'), '运行中');
        expect(_key('backup-encryption-no-key-hint'), findsOneWidget);

        // Silent: no loading skeleton, no error view, expansion preserved.
        expect(_key('backup-configs-skeleton'), findsNothing);
        expect(_key('backup-configs-error'), findsNothing);
        expect(_key('backup-tasks-loading-cfg-a'), findsNothing);
        expect(_key('backup-tasks-error-cfg-a'), findsNothing);
        expect(_key('backup-tasks-content-cfg-a'), findsOneWidget);
        expect(_key('backup-manager-status-loading'), findsNothing);
        expect(_key('backup-manager-status-error'), findsNothing);
        expect(_key('backup-encryption-status-loading'), findsNothing);
        expect(_key('backup-encryption-status-error'), findsNothing);
        expect(h.app.container.read(backupConfigsProvider).hasError, isFalse);
        expect(
          h.app.container.read(backupTasksProvider('cfg-a')).hasError,
          isFalse,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'core/lagged and core/resync are immediate, merge/cancel the pending window, and refresh all loaded expanded configs only (never collapsed configs)',
      (tester) async {
        final _BackupLiveHarness h = await _open(
          tester,
          configs: <BackupConfig>[
            _config(id: 'cfg-a', name: '配置 A'),
            _config(id: 'cfg-b', name: '配置 B'),
            _config(id: 'cfg-c', name: '配置 C'),
          ],
          tasks: <String, List<BackupTask>>{
            'cfg-a': <BackupTask>[_task(id: 'bt-a')],
            'cfg-b': <BackupTask>[_task(id: 'bt-b', configId: 'cfg-b')],
            'cfg-c': <BackupTask>[_task(id: 'bt-c', configId: 'cfg-c')],
          },
        );
        await _expand(tester, 'cfg-a');
        await _expand(tester, 'cfg-b');
        final int configsBefore = h.repo.listConfigsCalls;
        final int managerBefore = h.repo.managerStatusCalls;
        final int encryptionBefore = h.repo.encryptionStatusCalls;
        final int aBefore = _taskCalls(h.repo, 'cfg-a');
        final int bBefore = _taskCalls(h.repo, 'cfg-b');
        expect(_taskCalls(h.repo, 'cfg-c'), 0);

        // Ordinary progress opens the fixed window.
        await _deliver(
          tester,
          h.source,
          _backupEvent('progress', taskId: 'bt-a'),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(h.repo.listConfigsCalls, configsBefore);
        // Lagged jumps the queue immediately.
        await _deliver(tester, h.source, _coreControlEvent('lagged'));
        expect(h.repo.listConfigsCalls, configsBefore + 1);
        expect(h.repo.managerStatusCalls, managerBefore + 1);
        expect(h.repo.encryptionStatusCalls, encryptionBefore + 1);
        expect(_taskCalls(h.repo, 'cfg-a'), aBefore + 1);
        expect(_taskCalls(h.repo, 'cfg-b'), bBefore + 1);
        expect(_taskCalls(h.repo, 'cfg-c'), 0);
        // Pending ordinary window was cancelled by the immediate refresh.
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pumpAndSettle();
        expect(h.repo.listConfigsCalls, configsBefore + 1);
        expect(_taskCalls(h.repo, 'cfg-a'), aBefore + 1);

        // Resync also runs without waiting for the 450ms window.
        await _deliver(tester, h.source, _coreControlEvent('resync'));
        expect(h.repo.listConfigsCalls, configsBefore + 2);
        expect(h.repo.managerStatusCalls, managerBefore + 2);
        expect(h.repo.encryptionStatusCalls, encryptionBefore + 2);
        expect(_taskCalls(h.repo, 'cfg-a'), aBefore + 2);
        expect(_taskCalls(h.repo, 'cfg-b'), bBefore + 2);
        expect(_taskCalls(h.repo, 'cfg-c'), 0);
        await tester.pump(const Duration(milliseconds: 600));
        expect(h.repo.listConfigsCalls, configsBefore + 2);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'events during an in-flight silent refresh do not start concurrent requests; after it finishes exactly one follow-up fetch picks up the newest event/data',
      (tester) async {
        final _BackupLiveHarness h = await _open(
          tester,
          tasks: <String, List<BackupTask>>{
            'cfg-a': <BackupTask>[_task(id: 'bt-a')],
          },
        );
        await _expand(tester, 'cfg-a');
        final int initialCalls = h.repo.listTasksCalls;
        final int initialConfigs = h.repo.listConfigsCalls;
        final Completer<void> gate = Completer<void>();
        h.repo.holdNext('listTasks', gate: gate);

        h.repo.setTasksForConfig('cfg-a', <BackupTask>[
          _task(
            id: 'bt-a',
            status: BackupTaskStatus.transferring,
            completed: 2,
            total: 10,
            transferredBytes: 200,
            totalBytes: 1000,
          ),
        ]);
        await _deliver(tester, h.source, _backupEvent('progress', seq: 1));
        await tester.pump(const Duration(milliseconds: 460));
        await tester.pump();
        expect(h.repo.heldStarts['listTasks'], 1);
        expect(h.repo.listTasksCalls, initialCalls + 1);
        expect(h.repo.listConfigsCalls, initialConfigs + 1);

        // These arrive while the first silent refresh is held in flight.
        h.repo.setTasksForConfig('cfg-a', <BackupTask>[
          _task(
            id: 'bt-a',
            status: BackupTaskStatus.completed,
            completed: 10,
            total: 10,
            transferredBytes: 1000,
            totalBytes: 1000,
          ),
        ]);
        h.source.emit(_backupEvent('file_progress', seq: 2));
        h.source.emit(_backupEvent('progress', seq: 3));
        h.source.emit(_backupEvent('completed', seq: 4));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        // Batcher is in flight; no concurrent listTasks/config calls.
        expect(h.repo.heldStarts['listTasks'], 1);
        expect(h.repo.listTasksCalls, initialCalls + 1);
        expect(h.repo.listConfigsCalls, initialConfigs + 1);
        expect(_textOfKey(tester, 'backup-task-status-bt-a'), '排队中');

        gate.complete();
        await tester.pump();
        await tester.pump();
        await tester.pumpAndSettle();

        // One follow-up refresh, which reads the newest v3 data.
        expect(h.repo.heldStarts['listTasks'], 1);
        expect(h.repo.listTasksCalls, initialCalls + 2);
        expect(h.repo.listConfigsCalls, initialConfigs + 2);
        expect(_textOfKey(tester, 'backup-task-status-bt-a'), '已完成');
        expect(_textOfKey(tester, 'backup-task-percent-bt-a'), '100%');
        expect(_key('backup-tasks-loading-cfg-a'), findsNothing);
        expect(_key('backup-tasks-error-cfg-a'), findsNothing);

        // No trailing timers / extra refreshes.
        await tester.pump(const Duration(seconds: 1));
        expect(h.repo.listTasksCalls, initialCalls + 2);
        expect(h.repo.listConfigsCalls, initialConfigs + 2);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'silent refresh failures keep every previous snapshot with no loading skeleton/full-page error; clearing the error and emitting another event recovers',
      (tester) async {
        final _BackupLiveHarness h = await _open(
          tester,
          configs: <BackupConfig>[_config(id: 'cfg-a', name: '旧配置名')],
          tasks: <String, List<BackupTask>>{
            'cfg-a': <BackupTask>[_task(id: 'bt-a')],
          },
        );
        await _expand(tester, 'cfg-a');
        expect(_textOfKey(tester, 'backup-task-status-bt-a'), '排队中');
        expect(_textOfKey(tester, 'backup-status-active-count'), '1');

        // Server data changes while every read is failing.
        h.repo.replaceConfigs(<BackupConfig>[
          _config(id: 'cfg-a', name: '新配置名', enabled: false),
        ]);
        h.repo.setTasksForConfig('cfg-a', <BackupTask>[
          _task(id: 'bt-a', status: BackupTaskStatus.transferring, total: 10),
        ]);
        final CoreException failure = const CoreException(
          code: 'internal',
          message: '备份状态暂时不可用',
          retryable: true,
        );
        h.repo.listConfigsError = failure;
        h.repo.listTasksError = failure;
        h.repo.managerStatusError = failure;
        h.repo.encryptionStatusError = failure;
        await _deliver(tester, h.source, _backupEvent('progress'));
        await _pumpWindow(tester);

        expect(_textOfKey(tester, 'backup-config-name-cfg-a'), '旧配置名');
        expect(_textOfKey(tester, 'backup-task-status-bt-a'), '排队中');
        expect(_textOfKey(tester, 'backup-status-active-count'), '1');
        expect(_key('backup-encryption-no-key-hint'), findsNothing);
        expect(_key('backup-configs-skeleton'), findsNothing);
        expect(_key('backup-configs-error'), findsNothing);
        expect(_key('backup-tasks-loading-cfg-a'), findsNothing);
        expect(_key('backup-tasks-error-cfg-a'), findsNothing);
        expect(_key('backup-tasks-content-cfg-a'), findsOneWidget);
        expect(_key('backup-manager-status-loading'), findsNothing);
        expect(_key('backup-manager-status-error'), findsNothing);
        expect(_key('backup-encryption-status-loading'), findsNothing);
        expect(_key('backup-encryption-status-error'), findsNothing);
        expect(find.textContaining('备份状态暂时不可用'), findsNothing);

        for (final AsyncValue<Object> value in <AsyncValue<Object>>[
          h.app.container.read(backupConfigsProvider),
          h.app.container.read(backupTasksProvider('cfg-a')),
          h.app.container.read(backupManagerStatusProvider),
          h.app.container.read(backupEncryptionStatusProvider),
        ]) {
          expect(value.hasError, isFalse);
          expect(value.isLoading, isFalse);
          expect(value.value, isNotNull);
        }
        expect(
          h.app.container
              .read(backupTasksProvider('cfg-a'))
              .value!
              .tasks
              .first
              .status,
          BackupTaskStatus.queued,
        );

        // Recovery on the next event.
        h.repo.listConfigsError = null;
        h.repo.listTasksError = null;
        h.repo.managerStatusError = null;
        h.repo.encryptionStatusError = null;
        h.repo.encryptionStatusOverride = const BackupEncryptionStatus(
          enabled: true,
          hasKey: false,
          algorithm: 'Aes256Gcm',
        );
        await _deliver(tester, h.source, _backupEvent('progress', seq: 2));
        await _pumpWindow(tester);
        expect(_textOfKey(tester, 'backup-config-name-cfg-a'), '新配置名');
        expect(_textOfKey(tester, 'backup-task-status-bt-a'), '传输中');
        expect(_key('backup-encryption-no-key-hint'), findsOneWidget);
        expect(_key('backup-error'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Created event payload config_id targets only that loaded expanded config (new task appears); Created for an unexpanded config refreshes overview/configs but never fetches its tasks',
      (tester) async {
        final _BackupLiveHarness h = await _open(
          tester,
          configs: <BackupConfig>[
            _config(id: 'cfg-a', name: '配置 A'),
            _config(id: 'cfg-b', name: '配置 B'),
            _config(id: 'cfg-c', name: '配置 C'),
          ],
          tasks: <String, List<BackupTask>>{
            'cfg-a': <BackupTask>[_task(id: 'bt-a')],
            'cfg-b': <BackupTask>[_task(id: 'bt-b', configId: 'cfg-b')],
            'cfg-c': <BackupTask>[_task(id: 'bt-c', configId: 'cfg-c')],
          },
        );
        await _expand(tester, 'cfg-a');
        await _expand(tester, 'cfg-b');
        final int configsBefore = h.repo.listConfigsCalls;
        final int managerBefore = h.repo.managerStatusCalls;
        final int encryptionBefore = h.repo.encryptionStatusCalls;
        final int aBefore = _taskCalls(h.repo, 'cfg-a');
        final int bBefore = _taskCalls(h.repo, 'cfg-b');

        h.repo.setTasksForConfig('cfg-a', <BackupTask>[
          _task(
            id: 'bt-new-a',
            status: BackupTaskStatus.queued,
            createdAt: DateTime.utc(2026, 12, 19, 0),
          ),
          _task(id: 'bt-a'),
        ]);
        h.repo.setTasksForConfig('cfg-c', <BackupTask>[
          _task(id: 'bt-new-c', configId: 'cfg-c'),
          _task(id: 'bt-c', configId: 'cfg-c'),
        ]);
        await _deliver(
          tester,
          h.source,
          _backupEvent(
            'created',
            taskId: 'bt-new-a',
            seq: 1,
            extra: <String, Object?>{
              'config_id': 'cfg-a',
              'config_name': '配置 A',
              'direction': 'upload',
              'trigger_type': 'manual',
            },
          ),
        );
        await _pumpWindow(tester);
        expect(h.repo.listConfigsCalls, configsBefore + 1);
        expect(h.repo.managerStatusCalls, managerBefore + 1);
        expect(h.repo.encryptionStatusCalls, encryptionBefore + 1);
        expect(_taskCalls(h.repo, 'cfg-a'), aBefore + 1);
        expect(_taskCalls(h.repo, 'cfg-b'), bBefore);
        expect(_taskCalls(h.repo, 'cfg-c'), 0);
        expect(
          h.app.container
              .read(backupTasksProvider('cfg-a'))
              .value!
              .tasks
              .first
              .id,
          'bt-new-a',
        );
        expect(_key('backup-task-card-bt-new-a'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-tasks-count-cfg-a'), '任务记录（共 2 条）');

        // Created for cfg-c, which is not expanded: configs/status refresh,
        // but no task provider is created/refreshed for it (or for A/B).
        final int configsBeforeC = h.repo.listConfigsCalls;
        final int aBeforeC = _taskCalls(h.repo, 'cfg-a');
        final int bBeforeC = _taskCalls(h.repo, 'cfg-b');
        await _deliver(
          tester,
          h.source,
          _backupEvent(
            'created',
            taskId: 'bt-new-c',
            seq: 2,
            extra: <String, Object?>{
              'config_id': 'cfg-c',
              'config_name': '配置 C',
              'direction': 'upload',
              'trigger_type': 'manual',
            },
          ),
        );
        await _pumpWindow(tester);
        expect(h.repo.listConfigsCalls, configsBeforeC + 1);
        expect(_taskCalls(h.repo, 'cfg-a'), aBeforeC);
        expect(_taskCalls(h.repo, 'cfg-b'), bBeforeC);
        expect(_taskCalls(h.repo, 'cfg-c'), 0);
        expect(_key('backup-tasks-section-cfg-c'), findsNothing);
        expect(_key('backup-task-card-bt-new-c'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Backup live refresh · pagination / races / lifecycle', () {
    testWidgets(
      'preserves loaded pages: 2 loaded pages are re-fetched with the same page size, new tasks appear, loaded count/total stay consistent, load-more appends page 3 without duplicates',
      (tester) async {
        final List<BackupTask> initialTasks = <BackupTask>[
          for (int i = 1; i <= 23; i++)
            _task(
              id: 'bt-${i.toString().padLeft(2, '0')}',
              status: i == 1
                  ? BackupTaskStatus.transferring
                  : BackupTaskStatus.queued,
              total: 10,
              completed: i == 1 ? 1 : 0,
            ),
        ];
        final _BackupLiveHarness h = await _open(
          tester,
          tasks: <String, List<BackupTask>>{'cfg-a': initialTasks},
        );
        await _expand(tester, 'cfg-a');
        BackupTaskListState snapshot() =>
            h.app.container.read(backupTasksProvider('cfg-a')).value!;
        expect(snapshot().tasks, hasLength(10));
        expect(snapshot().total, 23);
        expect(snapshot().page, 1);
        expect(snapshot().hasMore, isTrue);
        expect(_textOfKey(tester, 'backup-tasks-count-cfg-a'), '任务记录（共 23 条）');

        await _tapKey(tester, 'backup-tasks-load-more-cfg-a');
        expect(snapshot().tasks, hasLength(20));
        expect(snapshot().page, 2);
        expect(snapshot().total, 23);
        expect(_key('backup-tasks-load-more-cfg-a'), findsOneWidget);

        // A new task arrives at the top and an existing loaded task changes.
        final List<BackupTask> after = <BackupTask>[
          _task(
            id: 'bt-new',
            status: BackupTaskStatus.queued,
            createdAt: DateTime.utc(2026, 12, 18, 1),
          ),
          for (final BackupTask task in initialTasks)
            task.id == 'bt-01'
                ? _task(
                    id: 'bt-01',
                    status: BackupTaskStatus.completed,
                    total: 10,
                    completed: 10,
                    transferredBytes: 1000,
                    totalBytes: 1000,
                  )
                : task,
        ];
        h.repo.setTasksForConfig('cfg-a', after);
        final int historyBefore = h.repo.listTasksHistory.length;
        await _deliver(
          tester,
          h.source,
          _backupEvent('progress', taskId: 'bt-01', seq: 1),
        );
        await _pumpWindow(tester);

        final List<FakeListBackupTasksCall> newCalls = h.repo.listTasksHistory
            .sublist(historyBefore);
        expect(newCalls, hasLength(2));
        expect(
          newCalls.map((FakeListBackupTasksCall c) => c.configId),
          <String>['cfg-a', 'cfg-a'],
        );
        expect(newCalls.map((FakeListBackupTasksCall c) => c.page), <int>[
          1,
          2,
        ]);
        expect(newCalls.map((FakeListBackupTasksCall c) => c.pageSize), <int>[
          10,
          10,
        ]);
        expect(snapshot().tasks, hasLength(20));
        expect(snapshot().total, 24);
        expect(snapshot().page, 2);
        expect(snapshot().hasMore, isTrue);
        expect(snapshot().tasks.first.id, 'bt-new');
        expect(
          snapshot().tasks.map((BackupTask t) => t.id).toSet(),
          hasLength(20),
        );
        expect(
          snapshot().tasks.firstWhere((BackupTask t) => t.id == 'bt-01').status,
          BackupTaskStatus.completed,
        );
        expect(_textOfKey(tester, 'backup-tasks-count-cfg-a'), '任务记录（共 24 条）');
        expect(_key('backup-task-card-bt-new'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-task-status-bt-01'), '已完成');
        expect(_key('backup-tasks-loading-cfg-a'), findsNothing);
        expect(_key('backup-tasks-error-cfg-a'), findsNothing);
        expect(
          h.app.container.read(backupTasksProvider('cfg-a')).hasError,
          isFalse,
        );

        // Loading more continues at page 3 and yields every task exactly once.
        await _tapKey(tester, 'backup-tasks-load-more-cfg-a');
        expect(h.repo.listTasksHistory.last.page, 3);
        expect(h.repo.listTasksHistory.last.pageSize, 10);
        expect(snapshot().tasks, hasLength(24));
        expect(snapshot().total, 24);
        expect(snapshot().page, 3);
        expect(snapshot().hasMore, isFalse);
        expect(
          snapshot().tasks.map((BackupTask t) => t.id).toSet(),
          hasLength(24),
        );
        expect(_key('backup-tasks-load-more-cfg-a'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'in-flight load-more is not clobbered by a silent event: event refresh waits, then the appended load-more pages are refreshed with loaded pages preserved and no duplicates',
      (tester) async {
        final List<BackupTask> initialTasks = <BackupTask>[
          for (int i = 1; i <= 23; i++)
            _task(id: 'bt-${i.toString().padLeft(2, '0')}'),
        ];
        final _BackupLiveHarness h = await _open(
          tester,
          tasks: <String, List<BackupTask>>{'cfg-a': initialTasks},
        );
        await _expand(tester, 'cfg-a');
        final int callsBeforeLoadMore = h.repo.listTasksCalls;
        final Completer<void> gate = Completer<void>();
        h.repo.holdNext('listTasks', gate: gate);

        await _tapKey(tester, 'backup-tasks-load-more-cfg-a', settle: false);
        await tester.pump(const Duration(milliseconds: 10));
        expect(h.repo.heldStarts['listTasks'], 1);
        expect(h.repo.listTasksCalls, callsBeforeLoadMore + 1);
        BackupTaskListState snapshot() =>
            h.app.container.read(backupTasksProvider('cfg-a')).value!;
        expect(snapshot().loadingMore, isTrue);

        // Event arrives while page 2 is in flight: it must wait, not start a
        // concurrent fetch or overwrite the appended pages.
        h.source.emit(_backupEvent('progress', taskId: 'bt-01', seq: 1));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(h.repo.listTasksCalls, callsBeforeLoadMore + 1);
        expect(snapshot().loadingMore, isTrue);

        // Server moves on before page 2's captured snapshot is released.
        final List<BackupTask> after = <BackupTask>[
          _task(id: 'bt-new', status: BackupTaskStatus.queued),
          for (final BackupTask task in initialTasks)
            task.id == 'bt-01'
                ? _task(id: 'bt-01', status: BackupTaskStatus.completed)
                : task,
        ];
        h.repo.setTasksForConfig('cfg-a', after);
        gate.complete();
        await tester.pump();
        await tester.pump();
        await tester.pumpAndSettle();

        expect(snapshot().tasks, hasLength(20));
        expect(snapshot().total, 24);
        expect(snapshot().page, 2);
        expect(snapshot().hasMore, isTrue);
        expect(snapshot().loadingMore, isFalse);
        expect(snapshot().loadMoreError, isNull);
        expect(snapshot().tasks.first.id, 'bt-new');
        expect(
          snapshot().tasks.map((BackupTask t) => t.id).toSet(),
          hasLength(20),
        );
        expect(
          snapshot().tasks.firstWhere((BackupTask t) => t.id == 'bt-01').status,
          BackupTaskStatus.completed,
        );
        final List<FakeListBackupTasksCall> newCalls = h.repo.listTasksHistory
            .sublist(callsBeforeLoadMore);
        expect(newCalls.map((FakeListBackupTasksCall c) => c.page), <int>[
          2,
          1,
          2,
        ]);
        expect(_textOfKey(tester, 'backup-task-status-bt-01'), '已完成');
        expect(_key('backup-task-card-bt-new'), findsOneWidget);
        expect(_key('backup-tasks-loading-cfg-a'), findsNothing);
        expect(_key('backup-tasks-error-cfg-a'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'a user pause during an older in-flight silent snapshot wins: the stale snapshot is discarded by sequence, paused state/UI never rolls back, and no follow-up clobbers it',
      (tester) async {
        final _BackupLiveHarness h = await _open(
          tester,
          tasks: <String, List<BackupTask>>{
            'cfg-a': <BackupTask>[
              _task(
                id: 'bt-a',
                status: BackupTaskStatus.transferring,
                completed: 1,
                total: 5,
              ),
            ],
          },
        );
        await _expand(tester, 'cfg-a');
        expect(_textOfKey(tester, 'backup-task-status-bt-a'), '传输中');
        final int initialCalls = h.repo.listTasksCalls;
        final Completer<void> gate = Completer<void>();
        h.repo.holdNext('listTasks', gate: gate);

        await _deliver(tester, h.source, _backupEvent('progress', seq: 1));
        await tester.pump(const Duration(milliseconds: 460));
        await tester.pump();
        expect(h.repo.heldStarts['listTasks'], 1);
        expect(h.repo.listTasksCalls, initialCalls + 1);

        // User pauses while the old silent refresh still awaits its gate.
        await _tapKey(tester, 'backup-task-pause-bt-a', settle: false);
        await tester.pump();
        await tester.pumpAndSettle();
        expect(h.repo.pauseTaskCalls, 1);
        expect(_textOfKey(tester, 'backup-task-status-bt-a'), '已暂停');
        expect(
          h.app.container
              .read(backupTasksProvider('cfg-a'))
              .value!
              .tasks
              .single
              .status,
          BackupTaskStatus.paused,
        );

        // Releasing the old snapshot (captured as transferring) must not win.
        gate.complete();
        await tester.pump();
        await tester.pump();
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 600));
        expect(_textOfKey(tester, 'backup-task-status-bt-a'), '已暂停');
        expect(
          h.app.container
              .read(backupTasksProvider('cfg-a'))
              .value!
              .tasks
              .single
              .status,
          BackupTaskStatus.paused,
        );
        expect(h.repo.pauseTaskCalls, 1);
        expect(_key('backup-task-pause-bt-a'), findsNothing);
        expect(_key('backup-task-resume-bt-a'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'successful manual refresh acknowledges/absorbs queued event windows: no redundant silent network call after manual refresh already fetched the latest backup data',
      (tester) async {
        final _BackupLiveHarness h = await _open(
          tester,
          tasks: <String, List<BackupTask>>{
            'cfg-a': <BackupTask>[_task(id: 'bt-a')],
          },
        );
        await _expand(tester, 'cfg-a');
        final int configsBefore = h.repo.listConfigsCalls;
        final int tasksBefore = h.repo.listTasksCalls;
        final int managerBefore = h.repo.managerStatusCalls;

        h.repo.setTasksForConfig('cfg-a', <BackupTask>[
          _task(
            id: 'bt-a',
            status: BackupTaskStatus.transferring,
            completed: 4,
            total: 10,
          ),
        ]);
        h.repo.replaceConfigs(<BackupConfig>[
          _config(id: 'cfg-a', name: '手动刷新后的名称'),
        ]);
        // Event opens a 450ms window, but user manually refreshes before it fires.
        await _deliver(tester, h.source, _backupEvent('progress', seq: 1));
        await _tapKey(tester, 'backup-refresh-button', settle: false);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
        expect(_textOfKey(tester, 'backup-task-status-bt-a'), '传输中');
        expect(_textOfKey(tester, 'backup-config-name-cfg-a'), '手动刷新后的名称');
        expect(h.repo.listConfigsCalls, configsBefore + 1);
        expect(h.repo.listTasksCalls, tasksBefore + 1);

        // The old window timer has been acknowledged: waiting past it adds nothing.
        await tester.pump(const Duration(milliseconds: 700));
        await tester.pumpAndSettle();
        expect(h.repo.listConfigsCalls, configsBefore + 1);
        expect(h.repo.listTasksCalls, tasksBefore + 1);
        expect(h.repo.managerStatusCalls, managerBefore + 1);
        expect(_key('backup-configs-skeleton'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'leaving the page cancels pending windows and in-flight refresh follow-ups; after dispose there are no late repository calls',
      (tester) async {
        final _BackupLiveHarness h = await _open(tester);
        await _expand(tester, 'cfg-a');
        final int configsBefore = h.repo.listConfigsCalls;
        final int tasksBefore = h.repo.listTasksCalls;

        // Case 1: pending window disposed on navigation.
        await _deliver(tester, h.source, _backupEvent('progress', seq: 1));
        await goTo(tester, h.app, '/transfers/uploads');
        expect(find.byType(BackupPage), findsNothing);
        await tester.pump(const Duration(milliseconds: 700));
        await tester.pumpAndSettle();
        expect(h.repo.listConfigsCalls, configsBefore);
        expect(h.repo.listTasksCalls, tasksBefore);

        // Case 2: re-open, hold an in-flight refresh, leave, then release it.
        await goTo(tester, h.app, '/backup');
        if (_key('backup-tasks-content-cfg-a').evaluate().isEmpty) {
          await _expand(tester, 'cfg-a');
        }
        final int configsReopened = h.repo.listConfigsCalls;
        final int tasksReopened = h.repo.listTasksCalls;
        final Completer<void> gate = Completer<void>();
        h.repo.holdNext('listTasks', gate: gate);
        await _deliver(tester, h.source, _backupEvent('progress', seq: 2));
        await tester.pump(const Duration(milliseconds: 460));
        await tester.pump();
        expect(h.repo.heldStarts['listTasks'], 1);
        expect(h.repo.listTasksCalls, tasksReopened + 1);
        await goTo(tester, h.app, '/transfers/uploads');
        expect(find.byType(BackupPage), findsNothing);
        gate.complete();
        await tester.pump();
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 700));
        expect(h.repo.listConfigsCalls, configsReopened + 1);
        expect(h.repo.listTasksCalls, tasksReopened + 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'account switch resets/drops old pending live refresh; old repository receives no late calls, and new account data refreshes from events independently',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          additionalAccounts: const <AuthUser>[_secondUser],
        );
        final FakeCoreEventsSource events = FakeCoreEventsSource();
        final List<_GatedBackupRepository> repos = <_GatedBackupRepository>[];
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1400),
          overrides: <Override>[
            authRepositoryProvider.overrideWithValue(auth),
            coreEventsSourceProvider.overrideWithValue(events),
            backupRepositoryProvider.overrideWith((Ref ref) {
              final int index = repos.length;
              final _GatedBackupRepository repo = _GatedBackupRepository(
                configs: <BackupConfig>[
                  _config(
                    id: 'acct-$index',
                    name: index == 0 ? '旧账号备份配置' : '新账号备份配置',
                  ),
                ],
                tasks: <String, List<BackupTask>>{
                  'acct-$index': <BackupTask>[
                    _task(id: 'acct-task-$index', configId: 'acct-$index'),
                  ],
                },
              );
              repos.add(repo);
              return repo;
            }),
          ],
        );
        await goTo(tester, harness, '/backup');
        await _expand(tester, 'acct-0');
        final _GatedBackupRepository oldRepo = repos.first;
        final int oldConfigs = oldRepo.listConfigsCalls;
        final int oldTasks = oldRepo.listTasksCalls;
        expect(oldTasks, 1);

        // Open an old-account event window, then switch accounts before it fires.
        events.emit(_backupEvent('progress', taskId: 'acct-task-0', seq: 1));
        await tester.pump();
        expect(oldRepo.listConfigsCalls, oldConfigs);
        await tester.tap(
          find.byKey(const ValueKey<String>('sidebar-account-card')),
        );
        await tester.pumpAndSettle();
        // The old account is still active while the switcher sheet is open;
        // any refresh before choosing the new account is legitimate old data.
        final int oldConfigsBeforeSwitch = oldRepo.listConfigsCalls;
        final int oldTasksBeforeSwitch = oldRepo.listTasksCalls;
        await tester.tap(
          find.byKey(const ValueKey<String>('account-switch-button-200002')),
        );
        await tester.pumpAndSettle();
        expect(harness.container.read(authUserProvider)?.uid, '200002');
        await tester.pump(const Duration(milliseconds: 700));
        await tester.pumpAndSettle();
        expect(oldRepo.listConfigsCalls, oldConfigsBeforeSwitch);
        expect(oldRepo.listTasksCalls, oldTasksBeforeSwitch);

        // Make sure we are on the new account's backup page and expand it.
        if (_key('backup-config-toggle-tasks-acct-1').evaluate().isEmpty) {
          await goTo(tester, harness, '/backup');
        }
        expect(find.text('新账号备份配置'), findsOneWidget);
        expect(find.text('旧账号备份配置'), findsNothing);
        await _expand(tester, 'acct-1');
        final _GatedBackupRepository newRepo = repos.last;
        final int newConfigs = newRepo.listConfigsCalls;
        final int newTasks = newRepo.listTasksCalls;
        newRepo.setTasksForConfig('acct-1', <BackupTask>[
          _task(
            id: 'acct-task-1',
            configId: 'acct-1',
            status: BackupTaskStatus.transferring,
            total: 5,
          ),
        ]);
        await _deliver(
          tester,
          events,
          _backupEvent('progress', taskId: 'acct-task-1', seq: 2),
        );
        await _pumpWindow(tester);
        expect(newRepo.listConfigsCalls, newConfigs + 1);
        expect(newRepo.listTasksCalls, newTasks + 1);
        expect(_textOfKey(tester, 'backup-task-status-acct-task-1'), '传输中');
        // Old account's repository was not touched by the new-account event.
        expect(oldRepo.listConfigsCalls, oldConfigsBeforeSwitch);
        expect(oldRepo.listTasksCalls, oldTasksBeforeSwitch);

        // Logout leaves no live timers touching either repository.
        final int newConfigsAfter = newRepo.listConfigsCalls;
        final int newTasksAfter = newRepo.listTasksCalls;
        await harness.container.read(authControllerProvider.notifier).logout();
        await tester.pumpAndSettle();
        expect(find.byType(BackupPage), findsNothing);
        events.emit(_backupEvent('progress', taskId: 'acct-task-1', seq: 3));
        await tester.pump(const Duration(milliseconds: 700));
        await tester.pumpAndSettle();
        expect(newRepo.listConfigsCalls, newConfigsAfter);
        expect(newRepo.listTasksCalls, newTasksAfter);
        expect(oldRepo.listConfigsCalls, oldConfigsBeforeSwitch);
        expect(oldRepo.listTasksCalls, oldTasksBeforeSwitch);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'phone 400x900: silent status/progress update keeps expanded content, shows no skeleton/overflow and remains interactive',
      (tester) async {
        final _BackupLiveHarness h = await _open(
          tester,
          size: const Size(400, 900),
          tasks: <String, List<BackupTask>>{
            'cfg-a': <BackupTask>[
              _task(
                id: 'bt-a',
                status: BackupTaskStatus.transferring,
                total: 10,
              ),
            ],
          },
        );
        await _expand(tester, 'cfg-a');
        expect(tester.takeException(), isNull);
        h.repo.setTasksForConfig('cfg-a', <BackupTask>[
          _task(
            id: 'bt-a',
            status: BackupTaskStatus.completed,
            completed: 10,
            total: 10,
            transferredBytes: 1024,
            totalBytes: 1024,
          ),
        ]);
        await _deliver(tester, h.source, _backupEvent('completed', seq: 1));
        await _pumpWindow(tester);
        expect(_textOfKey(tester, 'backup-task-status-bt-a'), '已完成');
        expect(_textOfKey(tester, 'backup-task-percent-bt-a'), '100%');
        expect(_key('backup-tasks-content-cfg-a'), findsOneWidget);
        expect(_key('backup-tasks-loading-cfg-a'), findsNothing);
        expect(_key('backup-tasks-error-cfg-a'), findsNothing);
        expect(_key('backup-configs-skeleton'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
