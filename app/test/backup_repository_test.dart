import 'dart:convert';

import 'package:baidupcs_app/data/fake_backup_repository.dart';
import 'package:baidupcs_app/data/ffi/ffi_backup_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _configMap({
  String id = 'cfg-1',
  String name = '工作文档自动备份',
  String localPath = r'D:\WorkDocs',
  String remotePath = '/工作文档/自动备份',
  String direction = 'upload',
  bool enabled = true,
  bool encrypt = true,
  String? ownerUid = '10001',
  Object? createdAt = '2026-12-15T01:00:00Z',
  Object? updatedAt = '2026-12-17T02:00:00Z',
}) {
  return <String, dynamic>{
    'id': id,
    'name': name,
    'local_path': localPath,
    'remote_path': remotePath,
    'direction': direction,
    'watch_config': <String, dynamic>{'enabled': true, 'debounce_ms': 3000},
    'poll_config': <String, dynamic>{
      'enabled': true,
      'mode': 'interval',
      'interval_minutes': 30,
      'schedule_hour': null,
      'schedule_minute': null,
    },
    'filter_config': <String, dynamic>{
      'include_extensions': <String>['pdf', 'docx'],
      'exclude_extensions': <String>['tmp'],
      'exclude_directories': <String>['.git'],
      'max_file_size': 104857600,
      'min_file_size': 1,
    },
    'encrypt_enabled': encrypt,
    'upload_conflict_strategy': 'smart_dedup',
    'download_conflict_strategy': null,
    'sync_conflict_strategy': null,
    'sync_init_mode': null,
    'needs_full_sync': false,
    'enabled': enabled,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'owner_uid': ownerUid,
    'unknown_future_field': <String, dynamic>{'keep': true},
  };
}

Map<String, dynamic> _taskMap({
  String id = 'task-1',
  String configId = 'cfg-1',
  String status = 'transferring',
  String trigger = 'manual',
  Object? subPhase = 'uploading',
  Object? scanProgress,
  int completed = 3,
  int failed = 1,
  int skipped = 2,
  int total = 10,
  int transferredBytes = 1572864,
  int totalBytes = 5242880,
  Object? createdAt = '2026-12-17T03:00:00Z',
  Object? startedAt = '2026-12-17T03:00:05Z',
  Object? completedAt,
  Object? errorMessage,
  Object? ownerUid = '10001',
}) {
  return <String, dynamic>{
    'id': id,
    'config_id': configId,
    'status': status,
    'sub_phase': subPhase,
    'trigger_type': trigger,
    'pending_files': <dynamic>[],
    'completed_count': completed,
    'failed_count': failed,
    'skipped_count': skipped,
    'total_count': total,
    'transferred_bytes': transferredBytes,
    'total_bytes': totalBytes,
    'scan_progress': scanProgress,
    'created_at': createdAt,
    'started_at': startedAt,
    'completed_at': completedAt,
    'error_message': errorMessage,
    'owner_uid': ownerUid,
  };
}

Matcher _backupInvalid([Object? messageMatcher]) {
  return throwsA(
    isA<CoreException>()
        .having((CoreException e) => e.code, 'code', 'backup_invalid')
        .having((CoreException e) => e.retryable, 'retryable', isFalse)
        .having(
          (CoreException e) => e.message,
          'message',
          messageMatcher ?? isNotEmpty,
        ),
  );
}

Matcher _invalidArgument() {
  return throwsA(
    isA<CoreException>().having(
      (CoreException e) => e.code,
      'code',
      'invalid_argument',
    ),
  );
}

FfiBackupRepository _repo(FfiBackupApi api) => FfiBackupRepository(api: api);

void main() {
  group('Backup JSON parsing', () {
    test(
      'parses a full BackupConfig including nested configs, dates, raw map and owner',
      () {
        final Map<String, dynamic> map = _configMap();
        final BackupConfig config = parseBackupConfigJson(jsonEncode(map));
        expect(config.id, 'cfg-1');
        expect(config.name, '工作文档自动备份');
        expect(config.localPath, r'D:\WorkDocs');
        expect(config.remotePath, '/工作文档/自动备份');
        expect(config.direction, BackupDirection.upload);
        expect(config.rawDirection, 'upload');
        expect(config.watchEnabled, isTrue);
        expect(config.watchDebounceMs, 3000);
        expect(config.pollEnabled, isTrue);
        expect(config.pollMode, 'interval');
        expect(config.pollIntervalMinutes, 30);
        expect(config.pollScheduleHour, isNull);
        expect(config.pollScheduleMinute, isNull);
        expect(config.filterIncludeExtensions, <String>['pdf', 'docx']);
        expect(config.filterExcludeExtensions, <String>['tmp']);
        expect(config.filterExcludeDirectories, <String>['.git']);
        expect(config.maxFileSizeBytes, 104857600);
        expect(config.minFileSizeBytes, 1);
        expect(config.encryptEnabled, isTrue);
        expect(config.uploadConflictStrategy, 'smart_dedup');
        expect(config.downloadConflictStrategy, isNull);
        expect(config.syncConflictStrategy, isNull);
        expect(config.syncInitMode, isNull);
        expect(config.needsFullSync, isFalse);
        expect(config.enabled, isTrue);
        expect(config.createdAt, DateTime.utc(2026, 12, 15, 1));
        expect(config.updatedAt, DateTime.utc(2026, 12, 17, 2));
        expect(config.ownerUid, 10001);
        expect(config.rawMap['unknown_future_field'], <String, dynamic>{
          'keep': true,
        });
        expect(config.displayName, '工作文档自动备份');
      },
    );

    test(
      'config direction/conflict unknown values and missing optional fields are tolerated with defaults',
      () {
        final Map<String, dynamic> minimal = <String, dynamic>{
          'id': 'cfg-min',
          'name': '',
          'local_path': '/tmp/docs',
          'remote_path': '/docs',
          'direction': 'future_direction',
          'sync_conflict_strategy': 'future_strategy',
          'created_at': 'not-a-date',
          'updated_at': 1797472800000,
          'owner_uid': 'invalid-uid',
        };
        final BackupConfig config = parseBackupConfigJson(jsonEncode(minimal));
        expect(config.direction, BackupDirection.unknown);
        expect(config.rawDirection, 'future_direction');
        expect(config.syncConflictStrategy, 'future_strategy');
        expect(config.watchEnabled, isTrue);
        expect(config.watchDebounceMs, 3000);
        expect(config.pollEnabled, isTrue);
        expect(config.pollMode, 'interval');
        expect(config.pollIntervalMinutes, 30);
        expect(config.filterIncludeExtensions, isEmpty);
        expect(config.filterExcludeExtensions, isEmpty);
        expect(config.filterExcludeDirectories, isEmpty);
        expect(config.maxFileSizeBytes, 0);
        expect(config.minFileSizeBytes, 0);
        expect(config.encryptEnabled, isFalse);
        expect(config.enabled, isTrue);
        expect(config.createdAt, isNull);
        expect(config.updatedAt, isNotNull);
        expect(config.ownerUid, isNull);
        expect(config.displayName, 'cfg-min');
        // Unknown direction survives a copyWith round-trip.
        final BackupConfig disabled = config.copyWith(
          enabled: false,
          encryptEnabled: true,
          updatedAt: DateTime.utc(2026, 12, 18),
        );
        expect(disabled.direction, BackupDirection.unknown);
        expect(disabled.rawDirection, 'future_direction');
        expect(disabled.enabled, isFalse);
        expect(disabled.encryptEnabled, isTrue);
        expect(disabled.rawMap['enabled'], isFalse);
        expect(disabled.rawMap['encrypt_enabled'], isTrue);
        // Bad nested config types fall back rather than crash.
        final BackupConfig weird = parseBackupConfigJson(
          jsonEncode(<String, dynamic>{
            'id': 'cfg-weird',
            'watch_config': 'oops',
            'poll_config': 42,
            'filter_config': <String, dynamic>{'include_extensions': 'pdf'},
          }),
        );
        expect(weird.watchEnabled, isTrue);
        expect(weird.pollMode, 'interval');
        expect(weird.filterIncludeExtensions, isEmpty);
      },
    );

    test(
      'malformed config JSON, wrong top-level types and invalid list shapes throw backup_invalid',
      () {
        expect(() => parseBackupConfigJson('{'), _backupInvalid());
        expect(() => parseBackupConfigJson('null'), _backupInvalid());
        expect(() => parseBackupConfigJson('[]'), _backupInvalid());
        expect(() => parseBackupConfigJson('"text"'), _backupInvalid());
        expect(() => parseBackupConfigJson('{"id":'), _backupInvalid());
        expect(() => parseBackupConfigListJson('{'), _backupInvalid());
        expect(() => parseBackupConfigListJson('{}'), _backupInvalid());
        expect(() => parseBackupConfigListJson('[1]'), _backupInvalid());
        expect(() => parseBackupTaskJson('[]'), _backupInvalid());
        expect(() => parseBackupTaskJson('{'), _backupInvalid());
        expect(() => parseBackupTaskPageJson('[]'), _backupInvalid());
        expect(
          () => parseBackupTaskPageJson('{"tasks":"no"}'),
          _backupInvalid(),
        );
        expect(
          () => parseBackupTaskPageJson('{"tasks":[1]}'),
          _backupInvalid(),
        );
        expect(() => parseBackupCreateOutcomeJson('{}'), _backupInvalid());
        expect(
          () => parseBackupCreateOutcomeJson('{"config":1}'),
          _backupInvalid(),
        );
        expect(() => parseBackupCreateOutcomeJson('bad'), _backupInvalid());
      },
    );

    test('config list preserves order and allows an empty list', () {
      final List<BackupConfig> configs = parseBackupConfigListJson(
        jsonEncode(<Map<String, dynamic>>[
          _configMap(id: 'upload', direction: 'upload'),
          _configMap(id: 'download', direction: 'download', encrypt: false),
          _configMap(id: 'sync', direction: 'sync', enabled: false),
        ]),
      );
      expect(configs.map((BackupConfig c) => c.id), <String>[
        'upload',
        'download',
        'sync',
      ]);
      expect(configs.map((BackupConfig c) => c.direction), <BackupDirection>[
        BackupDirection.upload,
        BackupDirection.download,
        BackupDirection.sync,
      ]);
      expect(configs[1].encryptEnabled, isFalse);
      expect(configs[2].enabled, isFalse);
      expect(parseBackupConfigListJson('[]'), isEmpty);
    });

    test(
      'parses full BackupTask, scan progress, error and byte/count progress',
      () {
        final Map<String, dynamic> map = _taskMap(
          scanProgress: <String, dynamic>{
            'scanned_dirs': 4,
            'scanned_files': 37,
            'current_dir': r'D:\WorkDocs\设计',
            'last_scan_at': '2026-12-17T03:05:10Z',
          },
          errorMessage: '  部分文件失败  ',
          completedAt: '2026-12-17T03:06:00Z',
        );
        final BackupTask task = parseBackupTaskJson(jsonEncode(map));
        expect(task.id, 'task-1');
        expect(task.configId, 'cfg-1');
        expect(task.status, BackupTaskStatus.transferring);
        expect(task.rawStatus, 'transferring');
        expect(task.subPhase, 'uploading');
        expect(task.triggerType, BackupTriggerType.manual);
        expect(task.rawTriggerType, 'manual');
        expect(task.completedCount, 3);
        expect(task.failedCount, 1);
        expect(task.skippedCount, 2);
        expect(task.totalCount, 10);
        expect(task.transferredBytes, 1572864);
        expect(task.totalBytes, 5242880);
        expect(task.scanProgress, isNotNull);
        expect(task.scanProgress!.scannedDirs, 4);
        expect(task.scanProgress!.scannedFiles, 37);
        expect(task.scanProgress!.currentDir, r'D:\WorkDocs\设计');
        expect(
          task.scanProgress!.lastScanAt,
          DateTime.utc(2026, 12, 17, 3, 5, 10),
        );
        expect(task.hasScanProgress, isTrue);
        expect(task.createdAt, DateTime.utc(2026, 12, 17, 3));
        expect(task.startedAt, DateTime.utc(2026, 12, 17, 3, 0, 5));
        expect(task.completedAt, DateTime.utc(2026, 12, 17, 3, 6));
        expect(task.errorMessage, '部分文件失败');
        expect(task.hasError, isTrue);
        expect(task.ownerUid, 10001);
        expect(task.progress, closeTo(1572864 / 5242880, 1e-9));
        expect(task.hasProgressTotals, isTrue);
      },
    );

    test(
      'all task statuses, unknown values, trigger types and operation helpers match Core semantics',
      () {
        final List<({String wire, BackupTaskStatus status})> cases =
            <({String wire, BackupTaskStatus status})>[
              (wire: 'queued', status: BackupTaskStatus.queued),
              (wire: 'preparing', status: BackupTaskStatus.preparing),
              (wire: 'transferring', status: BackupTaskStatus.transferring),
              (wire: 'completed', status: BackupTaskStatus.completed),
              (
                wire: 'partially_completed',
                status: BackupTaskStatus.partiallyCompleted,
              ),
              (wire: 'cancelled', status: BackupTaskStatus.cancelled),
              (wire: 'failed', status: BackupTaskStatus.failed),
              (wire: 'paused', status: BackupTaskStatus.paused),
              (wire: 'future_state', status: BackupTaskStatus.unknown),
            ];
        for (final ({String wire, BackupTaskStatus status}) c in cases) {
          final BackupTask task = parseBackupTaskJson(
            jsonEncode(_taskMap(status: c.wire, trigger: 'watch')),
          );
          expect(task.status, c.status, reason: c.wire);
          expect(task.rawStatus, c.wire);
          expect(task.triggerType, BackupTriggerType.watch);
        }
        expect(
          BackupTaskStatus.fromWire('  PREPARING '),
          BackupTaskStatus.preparing,
        );
        expect(BackupTaskStatus.fromWire(''), BackupTaskStatus.unknown);
        for (final BackupTaskStatus status in <BackupTaskStatus>[
          BackupTaskStatus.queued,
          BackupTaskStatus.preparing,
          BackupTaskStatus.transferring,
        ]) {
          expect(status.isActive, isTrue, reason: status.wireValue);
          expect(status.isTerminal, isFalse);
          expect(status.canPause, isTrue);
          expect(status.canResume, isFalse);
          expect(status.canCancel, isTrue);
          expect(status.canDelete, isFalse);
        }
        expect(BackupTaskStatus.paused.isActive, isFalse);
        expect(BackupTaskStatus.paused.canPause, isFalse);
        expect(BackupTaskStatus.paused.canResume, isTrue);
        expect(BackupTaskStatus.paused.canCancel, isTrue);
        expect(BackupTaskStatus.paused.canDelete, isFalse);
        for (final BackupTaskStatus status in <BackupTaskStatus>[
          BackupTaskStatus.completed,
          BackupTaskStatus.partiallyCompleted,
          BackupTaskStatus.cancelled,
          BackupTaskStatus.failed,
        ]) {
          expect(status.isTerminal, isTrue, reason: status.wireValue);
          expect(status.canPause, isFalse);
          expect(status.canResume, isFalse);
          expect(status.canCancel, isFalse);
          expect(status.canDelete, isTrue);
        }
        expect(BackupTaskStatus.unknown.isActive, isFalse);
        expect(BackupTaskStatus.unknown.isTerminal, isFalse);
        expect(BackupTaskStatus.unknown.canPause, isFalse);
        expect(BackupTaskStatus.unknown.canResume, isFalse);
        expect(BackupTaskStatus.unknown.canCancel, isFalse);
        expect(BackupTaskStatus.unknown.canDelete, isFalse);
        for (final ({String wire, BackupTriggerType type}) c
            in <({String wire, BackupTriggerType type})>[
              (wire: 'watch', type: BackupTriggerType.watch),
              (wire: 'poll', type: BackupTriggerType.poll),
              (wire: 'manual', type: BackupTriggerType.manual),
              (wire: 'future_trigger', type: BackupTriggerType.unknown),
            ]) {
          final BackupTask task = parseBackupTaskJson(
            jsonEncode(_taskMap(trigger: c.wire)),
          );
          expect(task.triggerType, c.type);
          expect(task.rawTriggerType, c.wire);
        }
      },
    );

    test(
      'task missing fields, negative counters and invalid dates are tolerated; progress fallbacks work',
      () {
        final BackupTask minimal = parseBackupTaskJson(
          jsonEncode(<String, dynamic>{'id': 'task-min'}),
        );
        expect(minimal.id, 'task-min');
        expect(minimal.status, BackupTaskStatus.unknown);
        expect(minimal.rawStatus, '');
        expect(minimal.triggerType, BackupTriggerType.unknown);
        expect(minimal.completedCount, 0);
        expect(minimal.failedCount, 0);
        expect(minimal.skippedCount, 0);
        expect(minimal.totalCount, 0);
        expect(minimal.transferredBytes, 0);
        expect(minimal.totalBytes, 0);
        expect(minimal.scanProgress, isNull);
        expect(minimal.hasScanProgress, isFalse);
        expect(minimal.createdAt, isNull);
        expect(minimal.completedAt, isNull);
        expect(minimal.errorMessage, isNull);
        expect(minimal.hasError, isFalse);
        expect(minimal.progress, 0);
        expect(minimal.hasProgressTotals, isFalse);

        final BackupTask negative = parseBackupTaskJson(
          jsonEncode(
            _taskMap(
              status: 'transferring',
              completed: -3,
              failed: -1,
              skipped: -2,
              total: -4,
              transferredBytes: -100,
              totalBytes: -200,
              createdAt: 'bad-date',
              errorMessage: '   ',
              scanProgress: 'not-a-map',
            ),
          ),
        );
        expect(negative.completedCount, 0);
        expect(negative.failedCount, 0);
        expect(negative.skippedCount, 0);
        expect(negative.totalCount, 0);
        expect(negative.transferredBytes, 0);
        expect(negative.totalBytes, 0);
        expect(negative.createdAt, isNull);
        expect(negative.errorMessage, isNull);
        expect(negative.hasError, isFalse);
        expect(negative.scanProgress, isNull);
        expect(negative.hasProgressTotals, isFalse);
        expect(negative.progress, 0);
        final BackupTask byCount = parseBackupTaskJson(
          jsonEncode(
            _taskMap(
              completed: 3,
              total: 4,
              totalBytes: 0,
              transferredBytes: 0,
              status: 'preparing',
            ),
          ),
        );
        expect(byCount.progress, closeTo(0.75, 1e-9));
        final BackupTask completed = parseBackupTaskJson(
          jsonEncode(
            _taskMap(
              status: 'completed',
              completed: 0,
              total: 0,
              totalBytes: 0,
              transferredBytes: 0,
            ),
          ),
        );
        expect(completed.progress, 1);
        expect(completed.hasProgressTotals, isFalse);
      },
    );

    test(
      'parses BackupTaskPage pagination fields, tolerates missing defaults and computes hasMore/nextPage',
      () {
        final String raw = jsonEncode(<String, dynamic>{
          'tasks': <Map<String, dynamic>>[
            _taskMap(id: 't1'),
            _taskMap(id: 't2'),
            _taskMap(id: 't3'),
          ],
          'total': 25,
          'page': 2,
          'page_size': 3,
        });
        final BackupTaskPage page = parseBackupTaskPageJson(raw);
        expect(page.tasks.map((BackupTask t) => t.id), <String>[
          't1',
          't2',
          't3',
        ]);
        expect(page.total, 25);
        expect(page.page, 2);
        expect(page.pageSize, 3);
        expect(page.hasMore, isTrue);
        expect(page.nextPage, 3);
        final BackupTaskPage last = parseBackupTaskPageJson(
          jsonEncode(<String, dynamic>{
            'tasks': <Map<String, dynamic>>[_taskMap(id: 't1')],
            'total': 1,
            'page': 1,
            'page_size': 10,
          }),
        );
        expect(last.hasMore, isFalse);
        expect(last.nextPage, 2);
        final BackupTaskPage defaults = parseBackupTaskPageJson(
          jsonEncode(<String, dynamic>{
            'tasks': <Map<String, dynamic>>[_taskMap(id: 'only')],
          }),
        );
        expect(defaults.total, 1);
        expect(defaults.page, 1);
        expect(defaults.pageSize, 20);
        expect(defaults.hasMore, isFalse);
        final BackupTaskPage noTasks = parseBackupTaskPageJson('{}');
        expect(noTasks.tasks, isEmpty);
        expect(noTasks.total, 0);
        expect(noTasks.page, 1);
        expect(noTasks.pageSize, 20);
        final BackupTaskPage weird = parseBackupTaskPageJson(
          jsonEncode(<String, dynamic>{
            'tasks': <dynamic>[],
            'total': -5,
            'page': 0,
            'page_size': 0,
          }),
        );
        expect(weird.total, 0);
        expect(weird.page, 1);
        expect(weird.pageSize, 20);
      },
    );

    test(
      'create outcome parses config + warnings, defaults missing warnings and filters non-strings',
      () {
        final BackupCreateOutcome outcome = parseBackupCreateOutcomeJson(
          jsonEncode(<String, dynamic>{
            'config': _configMap(
              id: 'cfg-created',
              direction: 'sync',
              createdAt: '2026-12-17T03:00:00Z',
            ),
            'warnings': <dynamic>[
              ' Watch 触发时使用隐式 LocalWins ',
              '',
              123,
              '另一条警告',
            ],
          }),
        );
        expect(outcome.config.id, 'cfg-created');
        expect(outcome.config.direction, BackupDirection.sync);
        expect(outcome.warnings, <String>['Watch 触发时使用隐式 LocalWins', '另一条警告']);
        final BackupCreateOutcome empty = parseBackupCreateOutcomeJson(
          jsonEncode(<String, dynamic>{'config': _configMap()}),
        );
        expect(empty.warnings, isEmpty);
        final BackupCreateOutcome weird = parseBackupCreateOutcomeJson(
          jsonEncode(<String, dynamic>{
            'config': _configMap(),
            'warnings': 'bad',
          }),
        );
        expect(weird.warnings, isEmpty);
      },
    );

    test(
      'date parser accepts RFC3339/numeric timestamps and tolerates malformed/out-of-range values',
      () {
        expect(
          parseBackupDateTime('2026-12-17T03:00:05Z'),
          DateTime.utc(2026, 12, 17, 3, 0, 5),
        );
        expect(
          parseBackupDateTime('2026-12-17T11:00:05+08:00'),
          DateTime.utc(2026, 12, 17, 3, 0, 5),
        );
        expect(
          parseBackupDateTime(1797472800),
          DateTime.fromMillisecondsSinceEpoch(1797472800000, isUtc: true),
        );
        expect(
          parseBackupDateTime(1797472800000),
          DateTime.fromMillisecondsSinceEpoch(1797472800000, isUtc: true),
        );
        expect(
          parseBackupDateTime('1797472800'),
          parseBackupDateTime(1797472800),
        );
        expect(parseBackupDateTime(null), isNull);
        expect(parseBackupDateTime(''), isNull);
        expect(parseBackupDateTime('  '), isNull);
        expect(parseBackupDateTime('not-a-date'), isNull);
        expect(parseBackupDateTime('2026-13-99T99:99:99Z'), isNull);
        expect(parseBackupDateTime(0), isNull);
        expect(parseBackupDateTime(-10), isNull);
        expect(parseBackupDateTime(8640000000000001), isNull);
        expect(parseBackupDateTime(double.nan), isNull);
        expect(parseBackupDateTime(<String, dynamic>{}), isNull);
      },
    );
  });

  group('FfiBackupRepository', () {
    test(
      'maps manager + encryption DTOs and clamps negative counts; preserves key timestamps',
      () async {
        final FfiBackupRepository repo = _repo(
          FfiBackupApi(
            managerStatus: () async => const rust.BackupManagerStatusDto(
              configCount: 3,
              activeTaskCount: 2,
              watcherRunning: true,
              watchedPathCount: 4,
              pollScheduleCount: 5,
              encryptionEnabled: true,
            ),
            encryptionStatus: () async => const rust.BackupEncryptionStatusDto(
              enabled: true,
              hasKey: true,
              algorithm: 'ChaCha20Poly1305',
              keyCreatedAt: '2026-12-10T08:00:00Z',
            ),
          ),
        );
        final BackupManagerStatus manager = await repo.managerStatus();
        expect(manager.configCount, 3);
        expect(manager.activeTaskCount, 2);
        expect(manager.watcherRunning, isTrue);
        expect(manager.watchedPathCount, 4);
        expect(manager.pollScheduleCount, 5);
        expect(manager.encryptionEnabled, isTrue);
        final BackupEncryptionStatus encryption = await repo.encryptionStatus();
        expect(encryption.enabled, isTrue);
        expect(encryption.hasKey, isTrue);
        expect(encryption.algorithm, 'ChaCha20Poly1305');
        expect(encryption.displayAlgorithm, 'ChaCha20-Poly1305');
        expect(encryption.keyCreatedAt, DateTime.utc(2026, 12, 10, 8));
        expect(
          BackupEncryptionStatus(algorithm: 'Aes256Gcm').displayAlgorithm,
          'AES-256-GCM',
        );
        expect(
          BackupEncryptionStatus(algorithm: 'future-algo').displayAlgorithm,
          'future-algo',
        );
        expect(
          BackupEncryptionStatus(algorithm: '  ').displayAlgorithm,
          isEmpty,
        );

        final FfiBackupRepository negative = _repo(
          FfiBackupApi(
            managerStatus: () async => const rust.BackupManagerStatusDto(
              configCount: -1,
              activeTaskCount: -2,
              watcherRunning: false,
              watchedPathCount: -3,
              pollScheduleCount: -4,
              encryptionEnabled: false,
            ),
            encryptionStatus: () async => const rust.BackupEncryptionStatusDto(
              enabled: false,
              hasKey: false,
              algorithm: '',
              keyCreatedAt: 'bad-date',
            ),
          ),
        );
        final BackupManagerStatus zeroed = await negative.managerStatus();
        expect(zeroed.configCount, 0);
        expect(zeroed.activeTaskCount, 0);
        expect(zeroed.watchedPathCount, 0);
        expect(zeroed.pollScheduleCount, 0);
        final BackupEncryptionStatus noKey = await negative.encryptionStatus();
        expect(noKey.keyCreatedAt, isNull);
        expect(noKey.displayAlgorithm, isEmpty);
      },
    );

    test(
      'listConfigs/enable/disable/delete/trigger/listTasks forward trimmed ids and params',
      () async {
        final List<String> calls = <String>[];
        final String cfgJson = jsonEncode(_configMap(id: 'cfg-1'));
        final FfiBackupRepository repo = _repo(
          FfiBackupApi(
            listConfigs: () async {
              calls.add('listConfigs');
              return jsonEncode(<Map<String, dynamic>>[
                _configMap(id: 'cfg-1'),
                _configMap(id: 'cfg-2'),
              ]);
            },
            enableConfig: ({required String configId}) async {
              calls.add('enable:$configId');
              return cfgJson;
            },
            disableConfig: ({required String configId}) async {
              calls.add('disable:$configId');
              return jsonEncode(_configMap(id: configId, enabled: false));
            },
            deleteConfig: ({required String configId}) async {
              calls.add('delete:$configId');
            },
            trigger: ({required String configId}) async {
              calls.add('trigger:$configId');
              return const rust.TriggerBackupResultDto(taskId: ' bt-new-1 ');
            },
            listTasks:
                ({required String configId, int? page, int? pageSize}) async {
                  calls.add('listTasks:$configId:$page:$pageSize');
                  return jsonEncode(<String, dynamic>{
                    'tasks': <Map<String, dynamic>>[_taskMap(id: 't1')],
                    'total': 25,
                    'page': page,
                    'page_size': pageSize,
                  });
                },
          ),
        );
        final List<BackupConfig> configs = await repo.listConfigs();
        expect(configs.map((BackupConfig c) => c.id), <String>[
          'cfg-1',
          'cfg-2',
        ]);
        expect((await repo.enableConfig(' cfg-1 ')).id, 'cfg-1');
        final BackupConfig disabled = await repo.disableConfig(' cfg-1 ');
        expect(disabled.id, 'cfg-1');
        expect(disabled.enabled, isFalse);
        await repo.deleteConfig(' cfg-1 ');
        expect(await repo.trigger(' cfg-1 '), 'bt-new-1');
        final BackupTaskPage page = await repo.listTasks(
          ' cfg-1 ',
          page: 2,
          pageSize: 7,
        );
        expect(page.page, 2);
        expect(page.pageSize, 7);
        expect(page.total, 25);
        expect(page.tasks.single.id, 't1');
        expect(page.hasMore, isTrue);
        expect(calls, <String>[
          'listConfigs',
          'enable:cfg-1',
          'disable:cfg-1',
          'delete:cfg-1',
          'trigger:cfg-1',
          'listTasks:cfg-1:2:7',
        ]);
        final BackupTaskPage defaultPage = await repo.listTasks('cfg-1');
        expect(calls.last, 'listTasks:cfg-1:1:10');
        expect(defaultPage.page, 1);
        expect(defaultPage.pageSize, 10);
      },
    );

    test(
      'createConfig sends minimal request JSON with required fields + encrypt_enabled and parses outcome',
      () async {
        final List<String> requests = <String>[];
        final FfiBackupRepository repo = _repo(
          FfiBackupApi(
            createConfig: ({required String requestJson}) async {
              requests.add(requestJson);
              final Map<String, dynamic> req =
                  jsonDecode(requestJson) as Map<String, dynamic>;
              return jsonEncode(<String, dynamic>{
                'config': _configMap(
                  id: 'new-${requests.length}',
                  name: req['name'] as String,
                  localPath: req['local_path'] as String,
                  remotePath: req['remote_path'] as String,
                  direction: req['direction'] as String,
                  encrypt: req['encrypt_enabled'] as bool,
                ),
                'warnings': <String>['同步提示一'],
              });
            },
          ),
        );
        final BackupCreateOutcome outcome = await repo.createConfig(
          name: '  我的备份  ',
          localPath: r'  D:\Docs  ',
          remotePath: '  /备份/文档  ',
          direction: BackupDirection.sync,
          encryptEnabled: true,
        );
        expect(requests, hasLength(1));
        final Map<String, dynamic> sent =
            jsonDecode(requests.single) as Map<String, dynamic>;
        expect(sent, <String, dynamic>{
          'name': '我的备份',
          'local_path': r'D:\Docs',
          'remote_path': '/备份/文档',
          'direction': 'sync',
          'encrypt_enabled': true,
        });
        expect(sent.keys.toSet(), <String>{
          'name',
          'local_path',
          'remote_path',
          'direction',
          'encrypt_enabled',
        });
        expect(outcome.config.id, 'new-1');
        expect(outcome.config.direction, BackupDirection.sync);
        expect(outcome.config.encryptEnabled, isTrue);
        expect(outcome.warnings, <String>['同步提示一']);

        await repo.createConfig(
          name: '上传',
          localPath: '/local',
          remotePath: '/remote',
          direction: BackupDirection.upload,
          encryptEnabled: false,
        );
        final Map<String, dynamic> second =
            jsonDecode(requests.last) as Map<String, dynamic>;
        expect(second['direction'], 'upload');
        expect(second['encrypt_enabled'], isFalse);
      },
    );

    test('createConfig validates locally without calling FFI', () async {
      int calls = 0;
      final FfiBackupRepository repo = _repo(
        FfiBackupApi(
          createConfig: ({required String requestJson}) async {
            calls++;
            return jsonEncode(<String, dynamic>{
              'config': _configMap(),
              'warnings': <String>[],
            });
          },
        ),
      );
      await expectLater(
        repo.createConfig(
          name: '  ',
          localPath: '/a',
          remotePath: '/b',
          direction: BackupDirection.upload,
          encryptEnabled: false,
        ),
        _invalidArgument(),
      );
      await expectLater(
        repo.createConfig(
          name: 'n',
          localPath: ' ',
          remotePath: '/b',
          direction: BackupDirection.upload,
          encryptEnabled: false,
        ),
        _invalidArgument(),
      );
      await expectLater(
        repo.createConfig(
          name: 'n',
          localPath: '/a',
          remotePath: '  ',
          direction: BackupDirection.upload,
          encryptEnabled: false,
        ),
        _invalidArgument(),
      );
      await expectLater(
        repo.createConfig(
          name: 'n',
          localPath: '/a',
          remotePath: '/b',
          direction: BackupDirection.unknown,
          encryptEnabled: false,
        ),
        _invalidArgument(),
      );
      expect(calls, 0);
    });

    test(
      'task controls forward trimmed task ids; empty ids/paging are rejected locally',
      () async {
        final List<String> calls = <String>[];
        final FfiBackupRepository repo = _repo(
          FfiBackupApi(
            pauseTask: ({required String taskId}) async =>
                calls.add('pause:$taskId'),
            resumeTask: ({required String taskId}) async =>
                calls.add('resume:$taskId'),
            cancelTask: ({required String taskId}) async =>
                calls.add('cancel:$taskId'),
            deleteTask: ({required String taskId}) async =>
                calls.add('delete:$taskId'),
          ),
        );
        await repo.pauseTask(' t1 ');
        await repo.resumeTask(' t2 ');
        await repo.cancelTask(' t3 ');
        await repo.deleteTask(' t4 ');
        expect(calls, <String>[
          'pause:t1',
          'resume:t2',
          'cancel:t3',
          'delete:t4',
        ]);
        for (final Future<void> Function() call in <Future<void> Function()>[
          () => repo.pauseTask('  '),
          () => repo.resumeTask(''),
          () => repo.cancelTask('   '),
          () => repo.deleteTask(''),
          () => repo.enableConfig(' '),
          () => repo.disableConfig(''),
          () => repo.deleteConfig('  '),
          () => repo.trigger('  '),
          () => repo.listTasks(' '),
          () => repo.listTasks('cfg', page: 0),
          () => repo.listTasks('cfg', pageSize: 0),
        ]) {
          await expectLater(call(), _invalidArgument());
        }
        expect(calls, hasLength(4));
      },
    );

    test(
      'JSON decode/shape failures from FFI calls map to backup_invalid',
      () async {
        final FfiBackupRepository bad = _repo(
          FfiBackupApi(
            listConfigs: () async => '{bad',
            createConfig: ({required String requestJson}) async => '[]',
            enableConfig: ({required String configId}) async =>
                '{"unterminated":',
            disableConfig: ({required String configId}) async => 'null',
            listTasks:
                ({required String configId, int? page, int? pageSize}) async =>
                    '{}',
          ),
        );
        await expectLater(bad.listConfigs(), _backupInvalid());
        await expectLater(
          bad.createConfig(
            name: 'n',
            localPath: '/a',
            remotePath: '/b',
            direction: BackupDirection.upload,
            encryptEnabled: false,
          ),
          _backupInvalid(),
        );
        await expectLater(bad.enableConfig('cfg'), _backupInvalid());
        await expectLater(bad.disableConfig('cfg'), _backupInvalid());
        // An object without tasks is a valid empty page; malformed tasks type fails.
        expect((await bad.listTasks('cfg')).tasks, isEmpty);
        final FfiBackupRepository badPage = _repo(
          FfiBackupApi(
            listTasks:
                ({required String configId, int? page, int? pageSize}) async =>
                    '{"tasks": 1}',
          ),
        );
        await expectLater(badPage.listTasks('cfg'), _backupInvalid());
      },
    );

    test(
      'preserves BridgeError code/message/retryable across all backup FFI calls',
      () async {
        const String message = '核心自动备份业务错误: 原位保留消息';
        rust.BridgeError custom(String code) =>
            rust.BridgeError(code: code, message: message, retryable: false);
        final FfiBackupRepository repo = _repo(
          FfiBackupApi(
            managerStatus: () async => throw custom('internal'),
            encryptionStatus: () async => throw custom('internal'),
            listConfigs: () async => throw custom('internal'),
            createConfig: ({required String requestJson}) async =>
                throw custom('invalid_argument'),
            enableConfig: ({required String configId}) async =>
                throw custom('invalid_argument'),
            disableConfig: ({required String configId}) async =>
                throw custom('readonly'),
            deleteConfig: ({required String configId}) async =>
                throw custom('invalid_argument'),
            trigger: ({required String configId}) async =>
                throw custom('invalid_argument'),
            listTasks:
                ({required String configId, int? page, int? pageSize}) async =>
                    throw custom('not_found'),
            pauseTask: ({required String taskId}) async =>
                throw custom('invalid_argument'),
            resumeTask: ({required String taskId}) async =>
                throw custom('invalid_argument'),
            cancelTask: ({required String taskId}) async =>
                throw custom('invalid_argument'),
            deleteTask: ({required String taskId}) async =>
                throw custom('invalid_argument'),
          ),
        );
        final List<Future<Object?> Function()> calls =
            <Future<Object?> Function()>[
              repo.managerStatus,
              repo.encryptionStatus,
              repo.listConfigs,
              () => repo.createConfig(
                name: 'n',
                localPath: '/a',
                remotePath: '/b',
                direction: BackupDirection.upload,
                encryptEnabled: false,
              ),
              () => repo.enableConfig('cfg'),
              () => repo.disableConfig('cfg'),
              () => repo.deleteConfig('cfg'),
              () => repo.trigger('cfg'),
              () => repo.listTasks('cfg'),
              () => repo.pauseTask('t'),
              () => repo.resumeTask('t'),
              () => repo.cancelTask('t'),
              () => repo.deleteTask('t'),
            ];
        final List<String> expectedCodes = <String>[
          'internal',
          'internal',
          'internal',
          'invalid_argument',
          'invalid_argument',
          'readonly',
          'invalid_argument',
          'invalid_argument',
          'not_found',
          'invalid_argument',
          'invalid_argument',
          'invalid_argument',
          'invalid_argument',
        ];
        for (int i = 0; i < calls.length; i++) {
          await expectLater(
            calls[i](),
            throwsA(
              isA<CoreException>()
                  .having((CoreException e) => e.code, 'code', expectedCodes[i])
                  .having((CoreException e) => e.message, 'message', message)
                  .having((CoreException e) => e.retryable, 'retryable', false),
            ),
            reason: 'call #$i',
          );
        }
      },
    );
  });

  group('FakeBackupRepository', () {
    test(
      'default demo data: two configs (upload/sync), all eight task states, pagination and computed status',
      () async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        final List<BackupConfig> configs = await repo.listConfigs();
        expect(repo.listConfigsCalls, 1);
        expect(configs.map((BackupConfig c) => c.id), <String>[
          demoBackupUploadConfigId,
          demoBackupSyncConfigId,
        ]);
        expect(configs.map((BackupConfig c) => c.direction), <BackupDirection>[
          BackupDirection.upload,
          BackupDirection.sync,
        ]);
        expect(configs.first.enabled, isTrue);
        expect(configs.first.encryptEnabled, isTrue);
        expect(configs.last.enabled, isFalse);
        expect(configs.last.localPath, isNot(equals(configs.first.localPath)));
        expect(configs.last.remotePath, '/设计素材');

        final BackupManagerStatus manager = await repo.managerStatus();
        expect(repo.managerStatusCalls, 1);
        expect(manager.configCount, 2);
        expect(
          manager.activeTaskCount,
          4,
        ); // transferring, preparing, queued, paused
        expect(manager.watcherRunning, isTrue);
        expect(manager.watchedPathCount, 1);
        expect(manager.pollScheduleCount, 1);
        expect(manager.encryptionEnabled, isTrue);

        final BackupEncryptionStatus encryption = await repo.encryptionStatus();
        expect(repo.encryptionStatusCalls, 1);
        expect(encryption.enabled, isTrue);
        expect(encryption.hasKey, isTrue);
        expect(encryption.algorithm, 'Aes256Gcm');
        expect(encryption.displayAlgorithm, 'AES-256-GCM');
        expect(encryption.keyCreatedAt, DateTime.utc(2026, 12, 10, 8));

        final BackupTaskPage first = await repo.listTasks(
          demoBackupUploadConfigId,
        );
        expect(repo.listTasksHistory.single, (
          configId: demoBackupUploadConfigId,
          page: 1,
          pageSize: 10,
        ));
        expect(first.total, 12);
        expect(first.tasks, hasLength(10));
        expect(first.page, 1);
        expect(first.pageSize, 10);
        expect(first.hasMore, isTrue);
        expect(
          first.tasks.map((BackupTask t) => t.status).toSet(),
          containsAll(<BackupTaskStatus>[
            BackupTaskStatus.transferring,
            BackupTaskStatus.preparing,
            BackupTaskStatus.queued,
            BackupTaskStatus.paused,
            BackupTaskStatus.completed,
            BackupTaskStatus.failed,
            BackupTaskStatus.partiallyCompleted,
            BackupTaskStatus.cancelled,
          ]),
        );
        final BackupTaskPage second = await repo.listTasks(
          demoBackupUploadConfigId,
          page: 2,
          pageSize: 10,
        );
        expect(second.tasks.map((BackupTask t) => t.id), <String>[
          'bt-upload-completed-4',
          'bt-upload-completed-5',
        ]);
        expect(second.page, 2);
        expect(second.total, 12);
        final BackupTaskPage beyond = await repo.listTasks(
          demoBackupUploadConfigId,
          page: 9,
          pageSize: 10,
        );
        expect(beyond.tasks, isEmpty);
        expect(beyond.total, 12);
        final BackupTaskPage unknownConfig = await repo.listTasks('missing');
        expect(unknownConfig.tasks, isEmpty);
        expect(unknownConfig.total, 0);
        final BackupTaskPage syncTasks = await repo.listTasks(
          demoBackupSyncConfigId,
          pageSize: 2,
        );
        expect(syncTasks.total, 3);
        expect(syncTasks.tasks, hasLength(2));
        expect(syncTasks.hasMore, isTrue);
        expect(
          repo.tasksOf(demoBackupUploadConfigId).first.id,
          'bt-upload-transferring',
        );
        expect(
          repo.tasksOf(demoBackupUploadConfigId).first.scanProgress,
          isNull,
        );
        expect(
          repo.tasksOf(demoBackupUploadConfigId)[1].scanProgress,
          isNotNull,
        );
      },
    );

    test(
      'create config records args, trims input, appends config with defaults/warnings, validates empties',
      () async {
        final FakeBackupRepository repo = FakeBackupRepository(
          seedDemo: false,
          latency: Duration.zero,
        );
        expect(repo.configs, isEmpty);
        repo.createWarnings = <String>['同步提示 A', '同步提示 B'];
        final BackupCreateOutcome outcome = await repo.createConfig(
          name: '  安全备份  ',
          localPath: r'  D:\Secure  ',
          remotePath: '  /安全备份  ',
          direction: BackupDirection.upload,
          encryptEnabled: true,
        );
        expect(repo.createConfigCalls, 1);
        expect(repo.createHistory.single, (
          name: '  安全备份  ',
          localPath: r'  D:\Secure  ',
          remotePath: '  /安全备份  ',
          direction: BackupDirection.upload,
          encryptEnabled: true,
          watchConfig: null,
          pollConfig: null,
          filterConfig: null,
          uploadConflictStrategy: null,
          downloadConflictStrategy: null,
          syncConflictStrategy: null,
          syncInitMode: null,
        ));
        expect(outcome.config.id, 'backup-90001');
        expect(outcome.config.name, '安全备份');
        expect(outcome.config.localPath, r'D:\Secure');
        expect(outcome.config.remotePath, '/安全备份');
        expect(outcome.config.enabled, isTrue);
        expect(outcome.config.encryptEnabled, isTrue);
        expect(outcome.config.createdAt, isNotNull);
        expect(outcome.config.updatedAt, isNotNull);
        expect(outcome.config.ownerUid, 10001);
        expect(outcome.warnings, <String>['同步提示 A', '同步提示 B']);
        expect(repo.configs, hasLength(1));
        expect(repo.tasksOf(outcome.config.id), isEmpty);
        // manager status reflects new config
        final BackupManagerStatus status = await repo.managerStatus();
        expect(status.configCount, 1);
        expect(status.watchedPathCount, 1);
        expect(status.pollScheduleCount, 1);
        // sync create flags needs_full_sync + strategies
        final BackupCreateOutcome sync = await repo.createConfig(
          name: '同步',
          localPath: '/local/sync',
          remotePath: '/remote/sync',
          direction: BackupDirection.sync,
          encryptEnabled: false,
        );
        expect(sync.config.direction, BackupDirection.sync);
        expect(sync.config.needsFullSync, isTrue);
        expect(sync.config.syncConflictStrategy, 'newer_wins');
        expect(sync.config.encryptEnabled, isFalse);
        expect(repo.configs, hasLength(2));
        // validation / errors
        await expectLater(
          repo.createConfig(
            name: ' ',
            localPath: '/a',
            remotePath: '/b',
            direction: BackupDirection.upload,
            encryptEnabled: false,
          ),
          _invalidArgument(),
        );
        await expectLater(
          repo.createConfig(
            name: 'n',
            localPath: ' ',
            remotePath: '/b',
            direction: BackupDirection.upload,
            encryptEnabled: false,
          ),
          _invalidArgument(),
        );
        await expectLater(
          repo.createConfig(
            name: 'n',
            localPath: '/a',
            remotePath: ' ',
            direction: BackupDirection.upload,
            encryptEnabled: false,
          ),
          _invalidArgument(),
        );
        await expectLater(
          repo.createConfig(
            name: 'n',
            localPath: '/a',
            remotePath: '/b',
            direction: BackupDirection.unknown,
            encryptEnabled: false,
          ),
          _invalidArgument(),
        );
        expect(repo.configs, hasLength(2));
        repo.createError = const CoreException(
          code: 'invalid_argument',
          message: '本地路径不存在',
          retryable: false,
        );
        await expectLater(
          repo.createConfig(
            name: 'n',
            localPath: '/none',
            remotePath: '/b',
            direction: BackupDirection.upload,
            encryptEnabled: false,
          ),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '本地路径不存在',
            ),
          ),
        );
        expect(repo.configs, hasLength(2));
      },
    );

    test(
      'enable/disable/deleteConfig/trigger mutate state, record ids and propagate scripted errors',
      () async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        final BackupConfig upload = repo.configs.first;
        final BackupConfig disabled = await repo.disableConfig(upload.id);
        expect(repo.disableCalls, 1);
        expect(repo.disableIds, <String>[upload.id]);
        expect(disabled.enabled, isFalse);
        expect(repo.configs.first.enabled, isFalse);
        expect((await repo.managerStatus()).watchedPathCount, 0);
        expect((await repo.managerStatus()).watcherRunning, isFalse);
        final BackupConfig enabled = await repo.enableConfig(upload.id);
        expect(repo.enableCalls, 1);
        expect(repo.enableIds, <String>[upload.id]);
        expect(enabled.enabled, isTrue);
        expect(repo.configs.first.enabled, isTrue);
        expect(enabled.updatedAt, isNotNull);

        final int activeBefore = (await repo.managerStatus()).activeTaskCount;
        final String taskId = await repo.trigger(upload.id);
        expect(repo.triggerCalls, 1);
        expect(repo.triggerIds, <String>[upload.id]);
        expect(taskId, 'bt-95001');
        final List<BackupTask> afterTrigger = repo.tasksOf(upload.id);
        expect(afterTrigger.first.id, 'bt-95001');
        expect(afterTrigger.first.status, BackupTaskStatus.queued);
        expect(afterTrigger.first.triggerType, BackupTriggerType.manual);
        expect(afterTrigger.first.configId, upload.id);
        expect((await repo.managerStatus()).activeTaskCount, activeBefore + 1);

        final int beforeDelete = repo.configs.length;
        await repo.deleteConfig(demoBackupSyncConfigId);
        expect(repo.deleteConfigCalls, 1);
        expect(repo.deleteConfigIds, <String>[demoBackupSyncConfigId]);
        expect(repo.configs, hasLength(beforeDelete - 1));
        expect(repo.tasksOf(demoBackupSyncConfigId), isEmpty);

        for (final String missingOp in <String>[
          'enable',
          'disable',
          'delete',
          'trigger',
        ]) {
          final Future<Object?> Function() call = switch (missingOp) {
            'enable' => () => repo.enableConfig('missing'),
            'disable' => () => repo.disableConfig('missing'),
            'delete' => () => repo.deleteConfig('missing'),
            _ => () => repo.trigger('missing'),
          };
          await expectLater(call(), _invalidArgument());
        }

        repo
          ..enableError = const CoreException(
            code: 'readonly',
            message: '只读模式，无法启用',
            retryable: false,
          )
          ..disableError = const CoreException(
            code: 'readonly',
            message: '只读模式，无法停用',
            retryable: false,
          )
          ..deleteConfigError = const CoreException(
            code: 'invalid_argument',
            message: '配置正在运行，无法删除',
            retryable: false,
          )
          ..triggerError = const CoreException(
            code: 'invalid_argument',
            message: '该配置正在传输中，请等待传输完成或暂停后再试',
            retryable: false,
          )
          ..managerStatusError = const CoreException(
            code: 'internal',
            message: '自动备份管理器未初始化',
            retryable: false,
          )
          ..encryptionStatusError = const CoreException(
            code: 'internal',
            message: '加密状态不可用',
            retryable: false,
          )
          ..listConfigsError = const CoreException(
            code: 'internal',
            message: '配置列表不可用',
            retryable: false,
          )
          ..listTasksError = const CoreException(
            code: 'internal',
            message: '任务列表不可用',
            retryable: false,
          );
        await expectLater(
          repo.enableConfig(upload.id),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'readonly',
            ),
          ),
        );
        await expectLater(
          repo.disableConfig(upload.id),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '只读模式，无法停用',
            ),
          ),
        );
        await expectLater(
          repo.deleteConfig(upload.id),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '配置正在运行，无法删除',
            ),
          ),
        );
        await expectLater(
          repo.trigger(upload.id),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              contains('正在传输中'),
            ),
          ),
        );
        await expectLater(
          repo.managerStatus(),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '自动备份管理器未初始化',
            ),
          ),
        );
        await expectLater(
          repo.encryptionStatus(),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '加密状态不可用',
            ),
          ),
        );
        await expectLater(
          repo.listConfigs(),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '配置列表不可用',
            ),
          ),
        );
        await expectLater(
          repo.listTasks(upload.id),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '任务列表不可用',
            ),
          ),
        );
        expect(repo.configs.first.enabled, isTrue);
        expect(repo.tasksOf(upload.id).first.id, 'bt-95001');
      },
    );

    test(
      'task pause/resume/cancel/delete follow Core status restrictions, record calls and propagate errors',
      () async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        // transferring → pause → resume → cancel; paused → cancel; terminal → delete.
        await repo.pauseTask('bt-upload-transferring');
        expect(repo.pauseTaskCalls, 1);
        expect(repo.pauseTaskIds, <String>['bt-upload-transferring']);
        BackupTask task = repo
            .tasksOf(demoBackupUploadConfigId)
            .firstWhere((BackupTask t) => t.id == 'bt-upload-transferring');
        expect(task.status, BackupTaskStatus.paused);
        expect(task.rawStatus, 'paused');
        expect(task.completedCount, 3);
        await repo.resumeTask('bt-upload-transferring');
        expect(repo.resumeTaskCalls, 1);
        expect(repo.resumeTaskIds, <String>['bt-upload-transferring']);
        task = repo
            .tasksOf(demoBackupUploadConfigId)
            .firstWhere((BackupTask t) => t.id == 'bt-upload-transferring');
        expect(task.status, BackupTaskStatus.queued);
        expect(task.rawStatus, 'queued');
        await repo.cancelTask('bt-upload-transferring');
        expect(repo.cancelTaskCalls, 1);
        expect(repo.cancelTaskIds, <String>['bt-upload-transferring']);
        task = repo
            .tasksOf(demoBackupUploadConfigId)
            .firstWhere((BackupTask t) => t.id == 'bt-upload-transferring');
        expect(task.status, BackupTaskStatus.cancelled);
        expect(task.rawStatus, 'cancelled');
        expect(task.completedAt, isNotNull);
        // paused task can be cancelled directly
        await repo.cancelTask('bt-upload-paused');
        expect(
          repo
              .tasksOf(demoBackupUploadConfigId)
              .firstWhere((BackupTask t) => t.id == 'bt-upload-paused')
              .status,
          BackupTaskStatus.cancelled,
        );
        // queued/preparing/transferring can be paused; paused cannot be paused again
        await repo.pauseTask('bt-upload-queued');
        await repo.pauseTask('bt-upload-preparing');
        await expectLater(
          repo.pauseTask('bt-upload-queued'),
          _invalidArgument(),
        );
        await expectLater(
          repo.pauseTask('bt-upload-completed'),
          _invalidArgument(),
        );
        await expectLater(repo.pauseTask('missing'), _invalidArgument());
        // resume only paused
        await repo.resumeTask('bt-upload-queued');
        await expectLater(
          repo.resumeTask('bt-upload-queued'),
          _invalidArgument(),
        );
        await expectLater(
          repo.resumeTask('bt-upload-completed'),
          _invalidArgument(),
        );
        await expectLater(repo.resumeTask('missing'), _invalidArgument());
        // cancel only active/paused
        await expectLater(
          repo.cancelTask('bt-upload-completed'),
          _invalidArgument(),
        );
        await expectLater(
          repo.cancelTask('bt-upload-failed'),
          _invalidArgument(),
        );
        await expectLater(repo.cancelTask('missing'), _invalidArgument());
        // delete only terminal (completed/cancelled/failed/partial), never paused/active
        await repo.deleteTask('bt-upload-failed');
        expect(repo.deleteTaskCalls, 1);
        expect(repo.deleteTaskIds, <String>['bt-upload-failed']);
        expect(
          repo
              .tasksOf(demoBackupUploadConfigId)
              .where((BackupTask t) => t.id == 'bt-upload-failed'),
          isEmpty,
        );
        await expectLater(
          repo.deleteTask('bt-upload-preparing'),
          _invalidArgument(),
        );
        await expectLater(
          repo.deleteTask('bt-upload-queued'),
          _invalidArgument(),
        );
        await repo.deleteTask('bt-upload-completed');
        await repo.deleteTask('bt-upload-partial');
        await repo.deleteTask('bt-upload-cancelled');
        await expectLater(
          repo.deleteTask('bt-upload-cancelled'),
          _invalidArgument(),
        );
        final BackupTask terminalUnknown = BackupTask(
          id: 'unknown-task',
          configId: demoBackupUploadConfigId,
          status: BackupTaskStatus.unknown,
          rawStatus: 'future_status',
        );
        repo.setTasksForConfig(demoBackupUploadConfigId, <BackupTask>[
          terminalUnknown,
        ]);
        expect(
          repo.tasksOf(demoBackupUploadConfigId).single.id,
          'unknown-task',
        );
        for (final Future<void> Function() call in <Future<void> Function()>[
          () => repo.pauseTask('unknown-task'),
          () => repo.resumeTask('unknown-task'),
          () => repo.cancelTask('unknown-task'),
          () => repo.deleteTask('unknown-task'),
        ]) {
          await expectLater(call(), _invalidArgument());
        }

        repo
          ..pauseTaskError = const CoreException(
            code: 'invalid_argument',
            message: '暂停失败: 任务状态已变化',
            retryable: false,
          )
          ..resumeTaskError = const CoreException(
            code: 'invalid_argument',
            message: '恢复失败: 任务不存在',
            retryable: false,
          )
          ..cancelTaskError = const CoreException(
            code: 'invalid_argument',
            message: '取消失败: 任务已结束',
            retryable: false,
          )
          ..deleteTaskError = const CoreException(
            code: 'invalid_argument',
            message: '删除失败: 任务记录不存在',
            retryable: false,
          );
        await expectLater(
          repo.pauseTask('bt-upload-completed-2'),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '暂停失败: 任务状态已变化',
            ),
          ),
        );
        await expectLater(
          repo.resumeTask('bt-upload-completed-2'),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '恢复失败: 任务不存在',
            ),
          ),
        );
        await expectLater(
          repo.cancelTask('bt-upload-completed-2'),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '取消失败: 任务已结束',
            ),
          ),
        );
        await expectLater(
          repo.deleteTask('bt-upload-completed-2'),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '删除失败: 任务记录不存在',
            ),
          ),
        );
        expect(
          repo
              .tasksOf(demoBackupUploadConfigId)
              .where((BackupTask t) => t.id == 'unknown-task'),
          hasLength(1),
        );
      },
    );

    test(
      'custom initial configs/tasks and status overrides work; unknown task status is preserved',
      () async {
        final BackupConfig config = BackupConfig(
          id: 'custom',
          name: '自定义',
          localPath: '/local/custom',
          remotePath: '/remote/custom',
          direction: BackupDirection.download,
          rawDirection: 'download',
        );
        final BackupTask unknownTask = BackupTask(
          id: 'future-task',
          configId: 'custom',
          status: BackupTaskStatus.unknown,
          rawStatus: 'waiting_for_moon',
          triggerType: BackupTriggerType.unknown,
          rawTriggerType: 'cosmic',
          createdAt: DateTime.utc(2026, 12, 17),
        );
        final FakeBackupRepository repo = FakeBackupRepository(
          initialConfigs: <BackupConfig>[config],
          initialTasks: <String, List<BackupTask>>{
            'custom': <BackupTask>[unknownTask],
          },
          latency: Duration.zero,
        );
        expect(repo.configs.single.id, 'custom');
        final BackupTaskPage page = await repo.listTasks('custom');
        expect(page.tasks.single.status, BackupTaskStatus.unknown);
        expect(page.tasks.single.rawStatus, 'waiting_for_moon');
        expect((await repo.managerStatus()).configCount, 1);
        expect((await repo.managerStatus()).activeTaskCount, 0);
        repo
          ..managerStatusOverride = const BackupManagerStatus(
            configCount: 9,
            activeTaskCount: 8,
            watcherRunning: true,
            watchedPathCount: 7,
            pollScheduleCount: 6,
            encryptionEnabled: true,
          )
          ..encryptionStatusOverride = const BackupEncryptionStatus(
            enabled: false,
            hasKey: false,
            algorithm: 'FutureAlgo',
          );
        final BackupManagerStatus overridden = await repo.managerStatus();
        expect(overridden.configCount, 9);
        expect(overridden.activeTaskCount, 8);
        expect(overridden.pollScheduleCount, 6);
        final BackupEncryptionStatus enc = await repo.encryptionStatus();
        expect(enc.hasKey, isFalse);
        expect(enc.algorithm, 'FutureAlgo');
        // Empty fake with seedDemo false has no configs and zero overview values.
        final FakeBackupRepository empty = FakeBackupRepository(
          seedDemo: false,
          latency: Duration.zero,
        );
        expect(await empty.listConfigs(), isEmpty);
        final BackupManagerStatus zero = await empty.managerStatus();
        expect(zero.configCount, 0);
        expect(zero.activeTaskCount, 0);
        expect(zero.watcherRunning, isFalse);
      },
    );
  });
}
