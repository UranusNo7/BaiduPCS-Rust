import 'dart:async';
import 'dart:convert';

import 'models.dart';
import 'repositories.dart';

const String demoBackupUploadConfigId = 'backup-upload';
const String demoBackupSyncConfigId = 'backup-sync';
const String _demoFakeBackupKey = 'ZmFrZS1iYWNrdXAta2V5LWRlbW8=';

Map<String, dynamic> _baseRawConfig({
  required String id,
  required String name,
  required String localPath,
  required String remotePath,
  required BackupDirection direction,
  required bool enabled,
  required bool encryptEnabled,
  required DateTime createdAt,
  required DateTime updatedAt,
  int watchDebounceMs = 3000,
  int pollIntervalMinutes = 30,
  String? uploadConflictStrategy,
  String? downloadConflictStrategy,
  String? syncConflictStrategy,
  String? syncInitMode,
  bool needsFullSync = false,
}) {
  return <String, dynamic>{
    'id': id,
    'name': name,
    'local_path': localPath,
    'remote_path': remotePath,
    'direction': direction.wireValue,
    'watch_config': <String, dynamic>{
      'enabled': true,
      'debounce_ms': watchDebounceMs,
    },
    'poll_config': <String, dynamic>{
      'enabled': true,
      'mode': 'interval',
      'interval_minutes': pollIntervalMinutes,
      'schedule_hour': null,
      'schedule_minute': null,
    },
    'filter_config': <String, dynamic>{
      'include_extensions': <String>[],
      'exclude_extensions': <String>[],
      'exclude_directories': <String>[],
      'max_file_size': 0,
      'min_file_size': 0,
    },
    'encrypt_enabled': encryptEnabled,
    'upload_conflict_strategy': uploadConflictStrategy,
    'download_conflict_strategy': downloadConflictStrategy,
    'sync_conflict_strategy': syncConflictStrategy,
    'sync_init_mode': syncInitMode,
    'needs_full_sync': needsFullSync,
    'enabled': enabled,
    'created_at': createdAt.toUtc().toIso8601String(),
    'updated_at': updatedAt.toUtc().toIso8601String(),
    'owner_uid': 10001,
  };
}

/// Two demo configs covering upload and sync directions (sync disabled to
/// exercise the off state in demo mode).
List<BackupConfig> demoBackupConfigs() {
  final DateTime uploadCreated = DateTime.utc(2026, 12, 15, 1);
  final DateTime uploadUpdated = DateTime.utc(2026, 12, 17, 2);
  final DateTime syncCreated = DateTime.utc(2026, 12, 14, 8);
  final DateTime syncUpdated = DateTime.utc(2026, 12, 16, 23);
  final Map<String, dynamic> uploadRaw = _baseRawConfig(
    id: demoBackupUploadConfigId,
    name: '工作文档自动备份',
    localPath: r'D:\WorkDocs',
    remotePath: '/工作文档/自动备份',
    direction: BackupDirection.upload,
    enabled: true,
    encryptEnabled: true,
    createdAt: uploadCreated,
    updatedAt: uploadUpdated,
    uploadConflictStrategy: 'smart_dedup',
  );
  final Map<String, dynamic> syncRaw = _baseRawConfig(
    id: demoBackupSyncConfigId,
    name: '设计素材双向同步',
    localPath: r'D:\DesignAssets',
    remotePath: '/设计素材',
    direction: BackupDirection.sync,
    enabled: false,
    encryptEnabled: false,
    createdAt: syncCreated,
    updatedAt: syncUpdated,
    pollIntervalMinutes: 60,
    syncConflictStrategy: 'newer_wins',
    syncInitMode: 'auto_detect',
    needsFullSync: true,
  );
  return <BackupConfig>[
    BackupConfig(
      id: demoBackupUploadConfigId,
      name: '工作文档自动备份',
      localPath: r'D:\WorkDocs',
      remotePath: '/工作文档/自动备份',
      direction: BackupDirection.upload,
      rawDirection: 'upload',
      watchEnabled: true,
      watchDebounceMs: 3000,
      pollEnabled: true,
      pollMode: 'interval',
      pollIntervalMinutes: 30,
      encryptEnabled: true,
      uploadConflictStrategy: 'smart_dedup',
      enabled: true,
      createdAt: uploadCreated,
      updatedAt: uploadUpdated,
      ownerUid: 10001,
      rawMap: Map<String, dynamic>.unmodifiable(uploadRaw),
    ),
    BackupConfig(
      id: demoBackupSyncConfigId,
      name: '设计素材双向同步',
      localPath: r'D:\DesignAssets',
      remotePath: '/设计素材',
      direction: BackupDirection.sync,
      rawDirection: 'sync',
      watchEnabled: true,
      watchDebounceMs: 3000,
      pollEnabled: true,
      pollMode: 'interval',
      pollIntervalMinutes: 60,
      syncConflictStrategy: 'newer_wins',
      syncInitMode: 'auto_detect',
      needsFullSync: true,
      enabled: false,
      createdAt: syncCreated,
      updatedAt: syncUpdated,
      ownerUid: 10001,
      rawMap: Map<String, dynamic>.unmodifiable(syncRaw),
    ),
  ];
}

BackupTask _demoTask({
  required String id,
  required String configId,
  required BackupTaskStatus status,
  required BackupTriggerType triggerType,
  required DateTime createdAt,
  DateTime? startedAt,
  DateTime? completedAt,
  String? subPhase,
  int completed = 0,
  int failed = 0,
  int skipped = 0,
  int total = 0,
  int transferredBytes = 0,
  int totalBytes = 0,
  BackupScanProgress? scanProgress,
  String? errorMessage,
}) {
  return BackupTask(
    id: id,
    configId: configId,
    status: status,
    rawStatus: status.wireValue,
    subPhase: subPhase,
    triggerType: triggerType,
    rawTriggerType: triggerType.wireValue,
    completedCount: completed,
    failedCount: failed,
    skippedCount: skipped,
    totalCount: total,
    transferredBytes: transferredBytes,
    totalBytes: totalBytes,
    scanProgress: scanProgress,
    createdAt: createdAt,
    startedAt: startedAt,
    completedAt: completedAt,
    errorMessage: errorMessage,
    ownerUid: 10001,
  );
}

const int _mib = 1024 * 1024;

/// Demo tasks for both configs. The upload config has 12 tasks (for pagination
/// by 10) covering all eight Core statuses; the sync config adds 3 history
/// tasks. The list is ordered newest first per config.
Map<String, List<BackupTask>> demoBackupTasks() {
  final List<BackupTask> upload = <BackupTask>[
    _demoTask(
      id: 'bt-upload-transferring',
      configId: demoBackupUploadConfigId,
      status: BackupTaskStatus.transferring,
      triggerType: BackupTriggerType.manual,
      subPhase: 'uploading',
      createdAt: DateTime.utc(2026, 12, 17, 3),
      startedAt: DateTime.utc(2026, 12, 17, 3, 0, 5),
      completed: 3,
      failed: 1,
      skipped: 2,
      total: 10,
      transferredBytes: 3 * _mib ~/ 2,
      totalBytes: 5 * _mib,
    ),
    _demoTask(
      id: 'bt-upload-preparing',
      configId: demoBackupUploadConfigId,
      status: BackupTaskStatus.preparing,
      triggerType: BackupTriggerType.watch,
      subPhase: 'dedup_checking',
      createdAt: DateTime.utc(2026, 12, 17, 3, 5),
      startedAt: DateTime.utc(2026, 12, 17, 3, 5, 2),
      total: 8,
      scanProgress: BackupScanProgress(
        scannedDirs: 4,
        scannedFiles: 37,
        currentDir: r'D:\WorkDocs\设计',
        lastScanAt: DateTime.utc(2026, 12, 17, 3, 5, 10),
      ),
    ),
    _demoTask(
      id: 'bt-upload-queued',
      configId: demoBackupUploadConfigId,
      status: BackupTaskStatus.queued,
      triggerType: BackupTriggerType.poll,
      createdAt: DateTime.utc(2026, 12, 17, 3, 6),
    ),
    _demoTask(
      id: 'bt-upload-paused',
      configId: demoBackupUploadConfigId,
      status: BackupTaskStatus.paused,
      triggerType: BackupTriggerType.manual,
      subPhase: 'preempted',
      createdAt: DateTime.utc(2026, 12, 17, 2, 40),
      startedAt: DateTime.utc(2026, 12, 17, 2, 40, 5),
      completed: 2,
      skipped: 1,
      total: 5,
      transferredBytes: _mib,
      totalBytes: 3 * _mib,
    ),
    _demoTask(
      id: 'bt-upload-completed',
      configId: demoBackupUploadConfigId,
      status: BackupTaskStatus.completed,
      triggerType: BackupTriggerType.watch,
      createdAt: DateTime.utc(2026, 12, 17, 2, 20),
      startedAt: DateTime.utc(2026, 12, 17, 2, 20, 2),
      completedAt: DateTime.utc(2026, 12, 17, 2, 22),
      completed: 12,
      skipped: 3,
      total: 12,
      transferredBytes: 12 * _mib,
      totalBytes: 12 * _mib,
    ),
    _demoTask(
      id: 'bt-upload-failed',
      configId: demoBackupUploadConfigId,
      status: BackupTaskStatus.failed,
      triggerType: BackupTriggerType.manual,
      createdAt: DateTime.utc(2026, 12, 17, 2, 10),
      startedAt: DateTime.utc(2026, 12, 17, 2, 10, 1),
      completedAt: DateTime.utc(2026, 12, 17, 2, 10, 30),
      completed: 1,
      failed: 3,
      total: 4,
      transferredBytes: 512 * 1024,
      totalBytes: 2 * _mib,
      errorMessage: '扫描本地目录失败: 拒绝访问',
    ),
    _demoTask(
      id: 'bt-upload-partial',
      configId: demoBackupUploadConfigId,
      status: BackupTaskStatus.partiallyCompleted,
      triggerType: BackupTriggerType.poll,
      createdAt: DateTime.utc(2026, 12, 17, 1, 50),
      startedAt: DateTime.utc(2026, 12, 17, 1, 50, 3),
      completedAt: DateTime.utc(2026, 12, 17, 1, 55),
      completed: 8,
      failed: 2,
      skipped: 1,
      total: 10,
      transferredBytes: 8 * _mib,
      totalBytes: 10 * _mib,
      errorMessage: '部分文件上传失败',
    ),
    _demoTask(
      id: 'bt-upload-cancelled',
      configId: demoBackupUploadConfigId,
      status: BackupTaskStatus.cancelled,
      triggerType: BackupTriggerType.manual,
      createdAt: DateTime.utc(2026, 12, 17, 1, 30),
      startedAt: DateTime.utc(2026, 12, 17, 1, 30, 2),
      completedAt: DateTime.utc(2026, 12, 17, 1, 32),
      completed: 1,
      total: 5,
      transferredBytes: 256 * 1024,
      totalBytes: 5 * _mib,
    ),
    _demoTask(
      id: 'bt-upload-completed-2',
      configId: demoBackupUploadConfigId,
      status: BackupTaskStatus.completed,
      triggerType: BackupTriggerType.watch,
      createdAt: DateTime.utc(2026, 12, 16, 23, 40),
      completedAt: DateTime.utc(2026, 12, 16, 23, 42),
      completed: 4,
      total: 4,
      transferredBytes: 4 * _mib,
      totalBytes: 4 * _mib,
    ),
    _demoTask(
      id: 'bt-upload-completed-3',
      configId: demoBackupUploadConfigId,
      status: BackupTaskStatus.completed,
      triggerType: BackupTriggerType.poll,
      createdAt: DateTime.utc(2026, 12, 16, 22, 30),
      completedAt: DateTime.utc(2026, 12, 16, 22, 31),
      completed: 2,
      skipped: 5,
      total: 2,
      transferredBytes: 2 * _mib,
      totalBytes: 2 * _mib,
    ),
    _demoTask(
      id: 'bt-upload-completed-4',
      configId: demoBackupUploadConfigId,
      status: BackupTaskStatus.completed,
      triggerType: BackupTriggerType.watch,
      createdAt: DateTime.utc(2026, 12, 16, 21, 10),
      completedAt: DateTime.utc(2026, 12, 16, 21, 12),
      completed: 6,
      total: 6,
      transferredBytes: 6 * _mib,
      totalBytes: 6 * _mib,
    ),
    _demoTask(
      id: 'bt-upload-completed-5',
      configId: demoBackupUploadConfigId,
      status: BackupTaskStatus.completed,
      triggerType: BackupTriggerType.poll,
      createdAt: DateTime.utc(2026, 12, 16, 20, 0),
      completedAt: DateTime.utc(2026, 12, 16, 20, 1),
      completed: 1,
      total: 1,
      transferredBytes: _mib ~/ 2,
      totalBytes: _mib ~/ 2,
    ),
  ];
  final List<BackupTask> sync = <BackupTask>[
    _demoTask(
      id: 'bt-sync-partial',
      configId: demoBackupSyncConfigId,
      status: BackupTaskStatus.partiallyCompleted,
      triggerType: BackupTriggerType.manual,
      subPhase: 'sync_downloading',
      createdAt: DateTime.utc(2026, 12, 16, 22),
      startedAt: DateTime.utc(2026, 12, 16, 22, 0, 5),
      completedAt: DateTime.utc(2026, 12, 16, 22, 8),
      completed: 6,
      failed: 2,
      skipped: 1,
      total: 8,
      transferredBytes: 6 * _mib,
      totalBytes: 8 * _mib,
      errorMessage: '双向同步: 2 个文件冲突已跳过',
    ),
    _demoTask(
      id: 'bt-sync-completed',
      configId: demoBackupSyncConfigId,
      status: BackupTaskStatus.completed,
      triggerType: BackupTriggerType.poll,
      createdAt: DateTime.utc(2026, 12, 16, 21),
      completedAt: DateTime.utc(2026, 12, 16, 21, 3),
      completed: 5,
      total: 5,
      transferredBytes: 5 * _mib,
      totalBytes: 5 * _mib,
    ),
    _demoTask(
      id: 'bt-sync-failed',
      configId: demoBackupSyncConfigId,
      status: BackupTaskStatus.failed,
      triggerType: BackupTriggerType.manual,
      createdAt: DateTime.utc(2026, 12, 16, 20),
      completedAt: DateTime.utc(2026, 12, 16, 20, 1),
      total: 3,
      totalBytes: _mib,
      errorMessage: '首次完整同步失败: 云端目录不存在',
    ),
  ];
  return <String, List<BackupTask>>{
    demoBackupUploadConfigId: upload,
    demoBackupSyncConfigId: sync,
  };
}

typedef FakeCreateBackupCall = ({
  String name,
  String localPath,
  String remotePath,
  BackupDirection direction,
  bool encryptEnabled,
  Map<String, dynamic>? watchConfig,
  Map<String, dynamic>? pollConfig,
  Map<String, dynamic>? filterConfig,
  String? uploadConflictStrategy,
  String? downloadConflictStrategy,
  String? syncConflictStrategy,
  String? syncInitMode,
});

typedef FakeListBackupTasksCall = ({String configId, int page, int pageSize});
typedef FakeUpdateBackupCall = ({String id, BackupConfigPatch patch});

/// In-memory auto-backup repository for widget tests and demo mode. Records
/// every call/argument, supports scripted errors/latency and mutates configs
/// and tasks on operations. State-transition guards mirror Core's manager:
/// pause active only, resume paused only, cancel active/paused, delete
/// terminal only. Task ids/config ids are stable deterministic strings.
class FakeBackupRepository implements BackupRepository {
  FakeBackupRepository({
    bool seedDemo = true,
    List<BackupConfig>? initialConfigs,
    Map<String, List<BackupTask>>? initialTasks,
    this.latency = Duration.zero,
  }) : _configs = initialConfigs != null
           ? List<BackupConfig>.of(initialConfigs)
           : (seedDemo ? demoBackupConfigs() : <BackupConfig>[]),
       _tasks = initialTasks != null
           ? <String, List<BackupTask>>{
               for (final MapEntry<String, List<BackupTask>> entry
                   in initialTasks.entries)
                 entry.key: List<BackupTask>.of(entry.value),
             }
           : (initialConfigs != null || !seedDemo
                 ? <String, List<BackupTask>>{}
                 : demoBackupTasks()) {
    if (encryptionHasKey) currentKey = _demoFakeBackupKey;
  }

  Duration latency;

  BackupManagerStatus? managerStatusOverride;
  BackupEncryptionStatus? encryptionStatusOverride;
  /// When set, [getRecordStats] returns this override and cleanup applies
  /// deletions to it while it remains set. Defaults to 12 uploads, 5 downloads
  /// and 3 encryption snapshots (2 completed + 1 incomplete).
  BackupRecordStats? recordStatsOverride;
  /// Fixed result returned by a successful cleanup (takes precedence over
  /// [cleanupDefaultResult] and the built-in days-based fake policy). Deleted
  /// counts are subtracted from the fake record stats (never below zero).
  BackupCleanupResult? cleanupResultOverride;
  /// Alternative configurable cleanup result used when
  /// [cleanupResultOverride] is null.
  BackupCleanupResult? cleanupDefaultResult;
  bool encryptionEnabled = true;
  bool encryptionHasKey = true;
  String encryptionAlgorithm = 'Aes256Gcm';
  DateTime? encryptionKeyCreatedAt = DateTime.utc(2026, 12, 10, 8);
  /// In-memory current plaintext key for the fake state machine. Never logged.
  String? currentKey;

  /// Simulated historical keys (current keys archived by generate/import/
  /// delete). Kept for decryption semantics until force-delete clears them.
  final List<String> deprecatedKeys = <String>[];
  int get historyKeyCount => deprecatedKeys.length;

  Object? managerStatusError;
  Object? encryptionStatusError;
  Object? recordStatsError;
  Object? cleanupError;
  Object? listConfigsError;
  Object? createError;
  /// Optional test gate awaited by [createConfig] after latency and before
  /// throwing [createError] or appending the created config.
  Completer<void>? createGate;
  Object? updateError;
  Object? enableError;
  Object? disableError;
  Object? deleteConfigError;
  Object? triggerError;
  Object? listTasksError;
  Object? pauseTaskError;
  Object? resumeTaskError;
  Object? cancelTaskError;
  Object? deleteTaskError;
  Object? generateError;
  Object? importError;
  Object? exportError;
  Object? deleteError;
  Object? forceDeleteError;

  /// Deterministic plaintext overrides for generated/exported key material.
  String? generateKeyOverride;
  String? exportKeyOverride;

  /// Warnings returned by the next create calls.
  List<String> createWarnings = <String>[];

  int managerStatusCalls = 0;
  int encryptionStatusCalls = 0;
  int statsCalls = 0;
  int cleanupCalls = 0;
  int listConfigsCalls = 0;
  int createConfigCalls = 0;
  int updateConfigCalls = 0;
  int enableCalls = 0;
  int disableCalls = 0;
  int deleteConfigCalls = 0;
  int triggerCalls = 0;
  int listTasksCalls = 0;
  int pauseTaskCalls = 0;
  int resumeTaskCalls = 0;
  int cancelTaskCalls = 0;
  int deleteTaskCalls = 0;
  final List<String?> generateCalls = <String?>[];
  final List<({String key, String? algorithm})> importCalls =
      <({String key, String? algorithm})>[];
  int exportCalls = 0;
  int deleteCalls = 0;
  int forceDeleteCalls = 0;
  final List<FakeCreateBackupCall> createHistory = <FakeCreateBackupCall>[];
  final List<FakeUpdateBackupCall> updateHistory = <FakeUpdateBackupCall>[];
  /// Raw `days` argument passed to each successful/allowed cleanup call
  /// (`null` preserved when omitted). Invalid non-positive days are rejected
  /// locally before recording.
  final List<int?> cleanupDays = <int?>[];
  List<int?> get cleanupDaysHistory => List<int?>.unmodifiable(cleanupDays);
  final List<String> enableIds = <String>[];
  final List<String> disableIds = <String>[];
  final List<String> deleteConfigIds = <String>[];
  final List<String> triggerIds = <String>[];
  final List<FakeListBackupTasksCall> listTasksHistory =
      <FakeListBackupTasksCall>[];
  final List<String> pauseTaskIds = <String>[];
  final List<String> resumeTaskIds = <String>[];
  final List<String> cancelTaskIds = <String>[];
  final List<String> deleteTaskIds = <String>[];

  /// Optional test gate awaited by [updateConfig] after latency and before
  /// applying the patch or throwing [updateError].
  Completer<void>? updateGate;
  Completer<void>? statsGate;
  Completer<void>? cleanupGate;

  /// Optional gates for key operations, awaited after recording the call and
  /// latency, before applying state changes or throwing the scripted error.
  /// Specific gates take precedence over the shared [keyOperationGate].
  Completer<void>? keyOperationGate;
  Completer<void>? generateGate;
  Completer<void>? importGate;
  Completer<void>? exportGate;
  Completer<void>? deleteGate;
  Completer<void>? forceDeleteGate;

  final List<BackupConfig> _configs;
  final Map<String, List<BackupTask>> _tasks;
  // Default fake age tables (days old). Cleanup deletes records older than the
  // requested days. Snapshot [20] is an incomplete snapshot and is never
  // removed by default cleanup; completed snapshots [120, 500] are eligible.
  final List<int> _uploadAges = <int>[
    1,
    5,
    10,
    20,
    40,
    60,
    90,
    120,
    200,
    365,
    500,
    1000,
  ];
  final List<int> _downloadAges = <int>[10, 40, 100, 400, 1000];
  final List<int> _completedSnapshotAges = <int>[120, 500];
  final List<int> _incompleteSnapshotAges = <int>[20];
  BackupRecordStats _backingRecordStats = const BackupRecordStats(
    uploadCount: 12,
    downloadCount: 5,
    snapshotCount: 3,
  );
  int _nextConfigId = 90001;
  int _nextTaskId = 95001;
  int _nextFakeKeyId = 0;

  List<BackupConfig> get configs => List<BackupConfig>.unmodifiable(_configs);

  /// Current fake record stats (override when set, otherwise the mutable
  /// default/backing stats reduced by successful cleanup calls).
  BackupRecordStats get recordStats =>
      recordStatsOverride ?? _backingRecordStats;

  List<BackupTask> tasksOf(String configId) =>
      List<BackupTask>.unmodifiable(_tasks[configId] ?? const <BackupTask>[]);

  void setTasksForConfig(String configId, List<BackupTask> tasks) {
    _tasks[configId] = List<BackupTask>.of(tasks);
  }

  void replaceConfigs(List<BackupConfig> configs) {
    _configs
      ..clear()
      ..addAll(configs);
  }

  Future<void> _wait() async {
    // Avoid creating a Timer when latency is zero (widget tests run in fake
    // async and must not hang on un-pumped timers).
    if (latency > Duration.zero) await Future<void>.delayed(latency);
  }

  Future<void> _awaitKeyGate(Completer<void>? specific) async {
    final Completer<void>? gate = specific ?? keyOperationGate;
    if (gate != null) await gate.future;
  }

  String _nextFakeKey() {
    _nextFakeKeyId++;
    return base64Encode(
      utf8.encode('fake-backup-key-$_nextFakeKeyId-32-bytes-minimum'),
    );
  }

  DateTime _nextKeyCreatedAt() {
    final DateTime now = DateTime.now().toUtc();
    final DateTime? previous = encryptionKeyCreatedAt;
    if (previous != null && !now.isAfter(previous)) {
      return previous.add(const Duration(milliseconds: 1));
    }
    return now;
  }

  String _fakeAlgorithmName(String? algorithm) {
    return normalizeBackupKeyAlgorithm(algorithm) ==
            kBackupKeyAlgorithmChaCha
        ? 'ChaCha20Poly1305'
        : 'Aes256Gcm';
  }

  CoreException _invalid(String message) => CoreException(
    code: 'invalid_argument',
    message: message,
    retryable: false,
  );

  int _configIndex(String id) =>
      _configs.indexWhere((BackupConfig config) => config.id == id);

  BackupConfig _requireConfig(String id) {
    final int index = _configIndex(id);
    if (index < 0) throw _invalid('配置不存在: $id');
    return _configs[index];
  }

  BackupTask _withStatus(
    BackupTask task,
    BackupTaskStatus status, {
    DateTime? completedAt,
    bool replaceCompletedAt = false,
  }) {
    return BackupTask(
      id: task.id,
      configId: task.configId,
      status: status,
      rawStatus: status.wireValue,
      subPhase: task.subPhase,
      triggerType: task.triggerType,
      rawTriggerType: task.rawTriggerType,
      completedCount: task.completedCount,
      failedCount: task.failedCount,
      skippedCount: task.skippedCount,
      totalCount: task.totalCount,
      transferredBytes: task.transferredBytes,
      totalBytes: task.totalBytes,
      scanProgress: task.scanProgress,
      createdAt: task.createdAt,
      startedAt: task.startedAt,
      completedAt: replaceCompletedAt ? completedAt : task.completedAt,
      errorMessage: task.errorMessage,
      ownerUid: task.ownerUid,
    );
  }

  (String, int, BackupTask) _requireTask(String id) {
    for (final MapEntry<String, List<BackupTask>> entry in _tasks.entries) {
      final int index = entry.value.indexWhere(
        (BackupTask task) => task.id == id,
      );
      if (index >= 0) return (entry.key, index, entry.value[index]);
    }
    throw _invalid('任务不存在: $id');
  }

  int _activeTaskCount() {
    return _tasks.values
        .expand((List<BackupTask> list) => list)
        .where(
          (BackupTask task) => task.status.isActive || task.status.isPaused,
        )
        .length;
  }

  @override
  Future<BackupManagerStatus> managerStatus() async {
    managerStatusCalls++;
    await _wait();
    final Object? error = managerStatusError;
    if (error != null) throw error;
    final BackupManagerStatus? override = managerStatusOverride;
    if (override != null) return override;
    return BackupManagerStatus(
      configCount: _configs.length,
      activeTaskCount: _activeTaskCount(),
      watcherRunning: _configs.any(
        (BackupConfig config) => config.enabled && config.watchEnabled,
      ),
      watchedPathCount: _configs
          .where((BackupConfig config) => config.enabled && config.watchEnabled)
          .length,
      pollScheduleCount: _configs
          .where(
            (BackupConfig config) =>
                config.enabled &&
                config.pollEnabled &&
                config.pollMode != 'disabled',
          )
          .length,
      encryptionEnabled: encryptionEnabled,
    );
  }

  @override
  Future<BackupEncryptionStatus> encryptionStatus() async {
    encryptionStatusCalls++;
    await _wait();
    final Object? error = encryptionStatusError;
    if (error != null) throw error;
    return encryptionStatusOverride ??
        BackupEncryptionStatus(
          enabled: encryptionEnabled,
          hasKey: encryptionHasKey,
          algorithm: encryptionAlgorithm,
          keyCreatedAt: encryptionKeyCreatedAt,
        );
  }

  static int _fakeDeletedFromCount(
    int count,
    int days, {
    bool keepOneIncomplete = false,
  }) {
    final int eligible = keepOneIncomplete && count > 0 ? count - 1 : count;
    if (eligible <= 0 || days >= 1000) return 0;
    final int clamped = days < 1 ? 1 : days;
    final int deleted = (eligible * (1000 - clamped) + 999) ~/ 1000;
    return deleted > eligible ? eligible : deleted;
  }

  static void _trimOldestAges(List<int> ages, int count) {
    if (count <= 0 || ages.isEmpty) return;
    ages.sort();
    final int remove = count > ages.length ? ages.length : count;
    ages.removeRange(ages.length - remove, ages.length);
  }

  @override
  Future<BackupRecordStats> getRecordStats() async {
    statsCalls++;
    await _wait();
    final Completer<void>? gate = statsGate;
    if (gate != null) await gate.future;
    final Object? error = recordStatsError;
    if (error != null) throw error;
    return recordStats;
  }

  @override
  Future<BackupCleanupResult> cleanupRecords({int? days}) async {
    if (days != null && days < 1) {
      throw _invalid('清理天数必须至少为 1 天');
    }
    cleanupCalls++;
    cleanupDays.add(days);
    await _wait();
    final Completer<void>? gate = cleanupGate;
    if (gate != null) await gate.future;
    final Object? error = cleanupError;
    if (error != null) throw error;

    final int effectiveDays = days ?? 30;
    final BackupCleanupResult result;
    bool usedAgePolicy = false;
    if (cleanupResultOverride != null) {
      result = cleanupResultOverride!;
    } else if (cleanupDefaultResult != null) {
      result = cleanupDefaultResult!;
    } else if (recordStatsOverride != null) {
      final BackupRecordStats current = recordStatsOverride!;
      result = BackupCleanupResult(
        uploadDeleted: _fakeDeletedFromCount(current.uploadCount, effectiveDays),
        downloadDeleted: _fakeDeletedFromCount(
          current.downloadCount,
          effectiveDays,
        ),
        snapshotDeleted: _fakeDeletedFromCount(
          current.snapshotCount,
          effectiveDays,
          keepOneIncomplete: true,
        ),
      );
    } else {
      // Default age policy: delete records older than N days; the incomplete
      // snapshot entry is retained while completed snapshot entries may go.
      final int uploadBefore = _uploadAges.length;
      final int downloadBefore = _downloadAges.length;
      final int snapshotBefore =
          _completedSnapshotAges.length + _incompleteSnapshotAges.length;
      _uploadAges.removeWhere((int age) => age > effectiveDays);
      _downloadAges.removeWhere((int age) => age > effectiveDays);
      _completedSnapshotAges.removeWhere((int age) => age > effectiveDays);
      result = BackupCleanupResult(
        uploadDeleted: uploadBefore - _uploadAges.length,
        downloadDeleted: downloadBefore - _downloadAges.length,
        snapshotDeleted: snapshotBefore -
            (_completedSnapshotAges.length + _incompleteSnapshotAges.length),
      );
      _backingRecordStats = BackupRecordStats(
        uploadCount: _uploadAges.length,
        downloadCount: _downloadAges.length,
        snapshotCount:
            _completedSnapshotAges.length + _incompleteSnapshotAges.length,
      );
      usedAgePolicy = true;
    }

    if (!usedAgePolicy) {
      final BackupRecordStats current = recordStats;
      final BackupRecordStats next = BackupRecordStats(
        uploadCount: current.uploadCount - result.uploadDeleted,
        downloadCount: current.downloadCount - result.downloadDeleted,
        snapshotCount: current.snapshotCount - result.snapshotDeleted,
      );
      if (recordStatsOverride != null) recordStatsOverride = next;
      _backingRecordStats = next;
      _trimOldestAges(_uploadAges, result.uploadDeleted);
      _trimOldestAges(_downloadAges, result.downloadDeleted);
      final int snapshotDeleted = result.snapshotDeleted;
      final int fromCompleted = snapshotDeleted < _completedSnapshotAges.length
          ? snapshotDeleted
          : _completedSnapshotAges.length;
      _trimOldestAges(_completedSnapshotAges, fromCompleted);
      _trimOldestAges(
        _incompleteSnapshotAges,
        snapshotDeleted - fromCompleted,
      );
    }
    return result;
  }

  @override
  Future<BackupKeyMaterial> generateEncryptionKey({String? algorithm}) async {
    generateCalls.add(algorithm);
    await _wait();
    await _awaitKeyGate(generateGate);
    final Object? error = generateError;
    if (error != null) throw error;
    final String key = generateKeyOverride ?? _nextFakeKey();
    if (encryptionHasKey &&
        currentKey != null &&
        currentKey!.trim().isNotEmpty) {
      deprecatedKeys.add(currentKey!);
    }
    currentKey = key;
    encryptionHasKey = true;
    encryptionEnabled = true;
    encryptionAlgorithm = _fakeAlgorithmName(algorithm);
    encryptionKeyCreatedAt = _nextKeyCreatedAt();
    return BackupKeyMaterial(key: key);
  }

  @override
  Future<void> importEncryptionKey({
    required String key,
    String? algorithm,
  }) async {
    final String trimmed = key.trim();
    if (trimmed.isEmpty) {
      throw _invalid('请输入要导入的加密密钥');
    }
    importCalls.add((key: trimmed, algorithm: algorithm));
    await _wait();
    await _awaitKeyGate(importGate);
    final Object? error = importError;
    if (error != null) throw error;
    if (encryptionHasKey &&
        currentKey != null &&
        currentKey!.trim().isNotEmpty) {
      deprecatedKeys.add(currentKey!);
    }
    currentKey = trimmed;
    encryptionHasKey = true;
    encryptionEnabled = true;
    encryptionAlgorithm = _fakeAlgorithmName(algorithm);
    encryptionKeyCreatedAt = _nextKeyCreatedAt();
  }

  @override
  Future<BackupKeyMaterial> exportEncryptionKey() async {
    exportCalls++;
    await _wait();
    await _awaitKeyGate(exportGate);
    final Object? error = exportError;
    if (error != null) throw error;
    final String? override = exportKeyOverride;
    if (!encryptionHasKey) {
      if (override != null && override.trim().isNotEmpty) {
        return BackupKeyMaterial(key: override);
      }
      throw _invalid('加密密钥未配置');
    }
    final String? key = override ?? currentKey;
    if (key == null || key.trim().isEmpty) {
      throw _invalid('加密密钥未配置');
    }
    return BackupKeyMaterial(key: key);
  }

  @override
  Future<void> deleteEncryptionKey() async {
    deleteCalls++;
    await _wait();
    await _awaitKeyGate(deleteGate);
    final Object? error = deleteError;
    if (error != null) throw error;
    if (encryptionHasKey &&
        currentKey != null &&
        currentKey!.trim().isNotEmpty) {
      deprecatedKeys.add(currentKey!);
    }
    currentKey = null;
    encryptionHasKey = false;
    encryptionEnabled = false;
    encryptionKeyCreatedAt = null;
  }

  @override
  Future<void> forceDeleteEncryptionKey() async {
    forceDeleteCalls++;
    await _wait();
    await _awaitKeyGate(forceDeleteGate);
    final Object? error = forceDeleteError;
    if (error != null) throw error;
    deprecatedKeys.clear();
    currentKey = null;
    encryptionHasKey = false;
    encryptionEnabled = false;
    encryptionKeyCreatedAt = null;
  }

  @override
  Future<List<BackupConfig>> listConfigs() async {
    listConfigsCalls++;
    await _wait();
    final Object? error = listConfigsError;
    if (error != null) throw error;
    return List<BackupConfig>.unmodifiable(_configs);
  }

  @override
  Future<BackupCreateOutcome> createConfig({
    required String name,
    required String localPath,
    required String remotePath,
    required BackupDirection direction,
    required bool encryptEnabled,
    Map<String, dynamic>? watchConfig,
    Map<String, dynamic>? pollConfig,
    Map<String, dynamic>? filterConfig,
    String? uploadConflictStrategy,
    String? downloadConflictStrategy,
    String? syncConflictStrategy,
    String? syncInitMode,
  }) async {
    createConfigCalls++;
    createHistory.add((
      name: name,
      localPath: localPath,
      remotePath: remotePath,
      direction: direction,
      encryptEnabled: encryptEnabled,
      watchConfig: watchConfig == null
          ? null
          : Map<String, dynamic>.of(watchConfig),
      pollConfig: pollConfig == null
          ? null
          : Map<String, dynamic>.of(pollConfig),
      filterConfig: filterConfig == null
          ? null
          : Map<String, dynamic>.of(filterConfig),
      uploadConflictStrategy: uploadConflictStrategy,
      downloadConflictStrategy: downloadConflictStrategy,
      syncConflictStrategy: syncConflictStrategy,
      syncInitMode: syncInitMode,
    ));
    await _wait();
    final Completer<void>? gate = createGate;
    if (gate != null) await gate.future;
    final Object? error = createError;
    if (error != null) throw error;
    final String normalizedName = name.trim();
    final String normalizedLocal = localPath.trim();
    final String normalizedRemote = remotePath.trim();
    if (normalizedName.isEmpty) throw _invalid('配置名称不能为空');
    if (normalizedLocal.isEmpty) throw _invalid('本地路径不能为空');
    if (normalizedRemote.isEmpty) throw _invalid('云端路径不能为空');
    if (!direction.isKnown) throw _invalid('不支持的备份方向');
    final String id = 'backup-${_nextConfigId++}';
    final DateTime now = DateTime.now().toUtc();

    // Watch: defaults enabled=true / 3000ms; unknown nested raw keys stay in
    // rawMap while known keys are normalized.
    final Map<String, dynamic> watchInput = watchConfig == null
        ? const <String, dynamic>{}
        : Map<String, dynamic>.of(watchConfig);
    final bool watchEnabled = _updateBool(watchInput['enabled'], true);
    final int watchDebounceMs = _updateInt(watchInput['debounce_ms'], 3000);
    final Map<String, dynamic> rawWatch = <String, dynamic>{
      ...watchInput,
      'enabled': watchEnabled,
      'debounce_ms': watchDebounceMs,
    };

    // Poll: defaults enabled=true / interval / 30min; optional schedule fields
    // default null; unknown mode/raw extras are retained as received.
    final Map<String, dynamic> pollInput = pollConfig == null
        ? const <String, dynamic>{}
        : Map<String, dynamic>.of(pollConfig);
    final bool pollEnabled = _updateBool(pollInput['enabled'], true);
    final Object? rawModeValue = pollInput['mode'];
    final String pollMode = rawModeValue is String &&
            rawModeValue.trim().isNotEmpty
        ? rawModeValue.trim()
        : 'interval';
    final int pollIntervalMinutes = _updateInt(
      pollInput['interval_minutes'] ?? pollInput['interval_secs'],
      30,
    );
    final int? pollScheduleHour = pollInput.containsKey('schedule_hour')
        ? _updateNullableInt(pollInput['schedule_hour'])
        : null;
    final int? pollScheduleMinute = pollInput.containsKey('schedule_minute')
        ? _updateNullableInt(pollInput['schedule_minute'])
        : null;
    final Map<String, dynamic> rawPoll = <String, dynamic>{
      ...pollInput,
      'enabled': pollEnabled,
      'mode': pollMode,
      'interval_minutes': pollIntervalMinutes,
      'schedule_hour': pollScheduleHour,
      'schedule_minute': pollScheduleMinute,
    };

    // Filter: defaults empty lists / 0 sizes; unknown extras retained.
    final Map<String, dynamic> filterInput = filterConfig == null
        ? const <String, dynamic>{}
        : Map<String, dynamic>.of(filterConfig);
    final List<String> includeExtensions = _updateStringList(
      filterInput['include_extensions'],
      const <String>[],
    );
    final List<String> excludeExtensions = _updateStringList(
      filterInput['exclude_extensions'],
      const <String>[],
    );
    final List<String> excludeDirectories = _updateStringList(
      filterInput['exclude_directories'],
      const <String>[],
    );
    final int maxFileSize = _updateInt(filterInput['max_file_size'], 0);
    final int minFileSize = _updateInt(filterInput['min_file_size'], 0);
    final Map<String, dynamic> rawFilter = <String, dynamic>{
      ...filterInput,
      'include_extensions': includeExtensions,
      'exclude_extensions': excludeExtensions,
      'exclude_directories': excludeDirectories,
      'max_file_size': maxFileSize,
      'min_file_size': minFileSize,
    };

    final String? nextUploadStrategy = uploadConflictStrategy ??
        (direction == BackupDirection.upload ? 'smart_dedup' : null);
    final String? nextDownloadStrategy = downloadConflictStrategy ??
        (direction == BackupDirection.download ? 'overwrite' : null);
    final String? nextSyncStrategy = syncConflictStrategy ??
        (direction == BackupDirection.sync ? 'newer_wins' : null);
    final String? nextSyncInitMode = syncInitMode ??
        (direction == BackupDirection.sync ? 'auto_detect' : null);

    final Map<String, dynamic> raw = _baseRawConfig(
      id: id,
      name: normalizedName,
      localPath: normalizedLocal,
      remotePath: normalizedRemote,
      direction: direction,
      enabled: true,
      encryptEnabled: encryptEnabled,
      createdAt: now,
      updatedAt: now,
      watchDebounceMs: watchDebounceMs,
      pollIntervalMinutes: pollIntervalMinutes,
      uploadConflictStrategy: nextUploadStrategy,
      downloadConflictStrategy: nextDownloadStrategy,
      syncConflictStrategy: nextSyncStrategy,
      syncInitMode: nextSyncInitMode,
      needsFullSync: direction == BackupDirection.sync,
    );
    raw['watch_config'] = rawWatch;
    raw['poll_config'] = rawPoll;
    raw['filter_config'] = rawFilter;
    final BackupConfig config = BackupConfig(
      id: id,
      name: normalizedName,
      localPath: normalizedLocal,
      remotePath: normalizedRemote,
      direction: direction,
      rawDirection: direction.wireValue,
      watchEnabled: watchEnabled,
      watchDebounceMs: watchDebounceMs,
      pollEnabled: pollEnabled,
      pollMode: pollMode,
      pollIntervalMinutes: pollIntervalMinutes,
      pollScheduleHour: pollScheduleHour,
      pollScheduleMinute: pollScheduleMinute,
      filterIncludeExtensions: List<String>.unmodifiable(includeExtensions),
      filterExcludeExtensions: List<String>.unmodifiable(excludeExtensions),
      filterExcludeDirectories: List<String>.unmodifiable(excludeDirectories),
      maxFileSizeBytes: maxFileSize,
      minFileSizeBytes: minFileSize,
      encryptEnabled: encryptEnabled,
      uploadConflictStrategy: nextUploadStrategy,
      downloadConflictStrategy: nextDownloadStrategy,
      syncConflictStrategy: nextSyncStrategy,
      syncInitMode: nextSyncInitMode,
      needsFullSync: direction == BackupDirection.sync,
      enabled: true,
      createdAt: now,
      updatedAt: now,
      ownerUid: 10001,
      rawMap: Map<String, dynamic>.unmodifiable(raw),
    );
    _configs.add(config);
    _tasks[id] = <BackupTask>[];
    return BackupCreateOutcome(
      config: config,
      warnings: List<String>.unmodifiable(createWarnings),
    );
  }

  @override
  Future<BackupConfig> updateConfig(
    String id,
    BackupConfigPatch patch,
  ) async {
    updateConfigCalls++;
    updateHistory.add((id: id, patch: patch));
    await _wait();
    final Completer<void>? gate = updateGate;
    if (gate != null) await gate.future;
    final Object? error = updateError;
    if (error != null) throw error;
    if (patch.isEmpty) throw _invalid('没有需要更新的字段');
    if (patch.name != null && patch.name!.trim().isEmpty) {
      throw _invalid('配置名称不能为空');
    }
    if (patch.localPath != null && patch.localPath!.trim().isEmpty) {
      throw _invalid('本地路径不能为空');
    }
    if (patch.remotePath != null && patch.remotePath!.trim().isEmpty) {
      throw _invalid('云端路径不能为空');
    }
    final int index = _configIndex(id);
    if (index < 0) throw _invalid('配置不存在: $id');
    final BackupConfig updated = _applyUpdate(_configs[index], patch);
    _configs[index] = updated;
    return updated;
  }

  static bool _updateBool(Object? value, bool fallback) =>
      value is bool ? value : fallback;

  static int _updateInt(Object? value, int fallback) {
    if (value is int) return value;
    if (value is num && value.isFinite) return value.toInt();
    if (value is String) return int.tryParse(value.trim()) ?? fallback;
    return fallback;
  }

  static int? _updateNullableInt(Object? value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num && value.isFinite) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }

  static List<String> _updateStringList(Object? value, List<String> fallback) {
    if (value is! List) return fallback;
    return List<String>.unmodifiable(
      value
          .whereType<String>()
          .map((String item) => item.trim())
          .where((String item) => item.isNotEmpty),
    );
  }

  static Map<String, dynamic> _mergeNestedRaw(
    Object? currentRaw,
    Map<String, dynamic> incoming,
    Set<String> knownKeys,
  ) {
    final Map<String, dynamic> merged = <String, dynamic>{};
    if (currentRaw is Map) {
      for (final MapEntry<dynamic, dynamic> entry in currentRaw.entries) {
        final String key = entry.key.toString();
        if (!knownKeys.contains(key)) merged[key] = entry.value;
      }
    }
    merged.addAll(incoming);
    return Map<String, dynamic>.unmodifiable(merged);
  }

  BackupConfig _applyUpdate(BackupConfig current, BackupConfigPatch patch) {
    final DateTime now = DateTime.now().toUtc();
    final Map<String, dynamic> raw = Map<String, dynamic>.of(current.rawMap);
    String name = current.name;
    String localPath = current.localPath;
    String remotePath = current.remotePath;
    bool watchEnabled = current.watchEnabled;
    int watchDebounceMs = current.watchDebounceMs;
    bool pollEnabled = current.pollEnabled;
    String pollMode = current.pollMode;
    int pollIntervalMinutes = current.pollIntervalMinutes;
    int? pollScheduleHour = current.pollScheduleHour;
    int? pollScheduleMinute = current.pollScheduleMinute;
    List<String> includeExtensions = current.filterIncludeExtensions;
    List<String> excludeExtensions = current.filterExcludeExtensions;
    List<String> excludeDirectories = current.filterExcludeDirectories;
    int maxFileSize = current.maxFileSizeBytes;
    int minFileSize = current.minFileSizeBytes;
    String? uploadStrategy = current.uploadConflictStrategy;
    String? downloadStrategy = current.downloadConflictStrategy;
    String? syncStrategy = current.syncConflictStrategy;
    String? syncInitMode = current.syncInitMode;
    bool enabled = current.enabled;

    if (patch.name != null) {
      name = patch.name!.trim();
      raw['name'] = name;
    }
    if (patch.localPath != null) {
      localPath = patch.localPath!.trim();
      raw['local_path'] = localPath;
    }
    if (patch.remotePath != null) {
      remotePath = patch.remotePath!.trim();
      raw['remote_path'] = remotePath;
    }
    if (patch.watchConfig != null) {
      final Map<String, dynamic> watch = Map<String, dynamic>.of(
        patch.watchConfig!,
      );
      raw['watch_config'] = _mergeNestedRaw(
        raw['watch_config'],
        watch,
        const <String>{'enabled', 'debounce_ms'},
      );
      watchEnabled = _updateBool(watch['enabled'], watchEnabled);
      watchDebounceMs = _updateInt(watch['debounce_ms'], watchDebounceMs);
    }
    if (patch.pollConfig != null) {
      final Map<String, dynamic> poll = Map<String, dynamic>.of(
        patch.pollConfig!,
      );
      raw['poll_config'] = _mergeNestedRaw(
        raw['poll_config'],
        poll,
        const <String>{
          'enabled',
          'mode',
          'interval_minutes',
          'interval_secs',
          'schedule_hour',
          'schedule_minute',
        },
      );
      pollEnabled = _updateBool(poll['enabled'], pollEnabled);
      if (poll['mode'] is String && (poll['mode'] as String).trim().isNotEmpty) {
        pollMode = (poll['mode'] as String).trim();
      }
      pollIntervalMinutes = _updateInt(
        poll['interval_minutes'] ?? poll['interval_secs'],
        pollIntervalMinutes,
      );
      if (poll.containsKey('schedule_hour')) {
        pollScheduleHour = _updateNullableInt(poll['schedule_hour']);
      }
      if (poll.containsKey('schedule_minute')) {
        pollScheduleMinute = _updateNullableInt(poll['schedule_minute']);
      }
    }
    if (patch.filterConfig != null) {
      final Map<String, dynamic> filter = Map<String, dynamic>.of(
        patch.filterConfig!,
      );
      raw['filter_config'] = _mergeNestedRaw(
        raw['filter_config'],
        filter,
        const <String>{
          'include_extensions',
          'exclude_extensions',
          'exclude_directories',
          'max_file_size',
          'min_file_size',
        },
      );
      includeExtensions = _updateStringList(
        filter['include_extensions'],
        includeExtensions,
      );
      excludeExtensions = _updateStringList(
        filter['exclude_extensions'],
        excludeExtensions,
      );
      excludeDirectories = _updateStringList(
        filter['exclude_directories'],
        excludeDirectories,
      );
      maxFileSize = _updateInt(filter['max_file_size'], maxFileSize);
      minFileSize = _updateInt(filter['min_file_size'], minFileSize);
    }
    if (patch.uploadConflictStrategy != null) {
      uploadStrategy = patch.uploadConflictStrategy;
      raw['upload_conflict_strategy'] = uploadStrategy;
    }
    if (patch.downloadConflictStrategy != null) {
      downloadStrategy = patch.downloadConflictStrategy;
      raw['download_conflict_strategy'] = downloadStrategy;
    }
    if (patch.syncConflictStrategy != null) {
      syncStrategy = patch.syncConflictStrategy;
      raw['sync_conflict_strategy'] = syncStrategy;
    }
    if (patch.syncInitMode != null) {
      syncInitMode = patch.syncInitMode;
      raw['sync_init_mode'] = syncInitMode;
    }
    if (patch.enabled != null) {
      enabled = patch.enabled!;
      raw['enabled'] = enabled;
    }
    raw['updated_at'] = now.toIso8601String();
    return BackupConfig(
      id: current.id,
      name: name,
      localPath: localPath,
      remotePath: remotePath,
      direction: current.direction,
      rawDirection: current.rawDirection,
      watchEnabled: watchEnabled,
      watchDebounceMs: watchDebounceMs,
      pollEnabled: pollEnabled,
      pollMode: pollMode,
      pollIntervalMinutes: pollIntervalMinutes,
      pollScheduleHour: pollScheduleHour,
      pollScheduleMinute: pollScheduleMinute,
      filterIncludeExtensions: includeExtensions,
      filterExcludeExtensions: excludeExtensions,
      filterExcludeDirectories: excludeDirectories,
      maxFileSizeBytes: maxFileSize,
      minFileSizeBytes: minFileSize,
      encryptEnabled: current.encryptEnabled,
      uploadConflictStrategy: uploadStrategy,
      downloadConflictStrategy: downloadStrategy,
      syncConflictStrategy: syncStrategy,
      syncInitMode: syncInitMode,
      needsFullSync: current.needsFullSync,
      enabled: enabled,
      createdAt: current.createdAt,
      updatedAt: now,
      ownerUid: current.ownerUid,
      rawMap: Map<String, dynamic>.unmodifiable(raw),
    );
  }

  @override
  Future<BackupConfig> enableConfig(String id) async {
    enableCalls++;
    enableIds.add(id);
    await _wait();
    final Object? error = enableError;
    if (error != null) throw error;
    return _setEnabled(id, enabled: true);
  }

  @override
  Future<BackupConfig> disableConfig(String id) async {
    disableCalls++;
    disableIds.add(id);
    await _wait();
    final Object? error = disableError;
    if (error != null) throw error;
    return _setEnabled(id, enabled: false);
  }

  BackupConfig _setEnabled(String id, {required bool enabled}) {
    final BackupConfig current = _requireConfig(id);
    final BackupConfig updated = current.copyWith(
      enabled: enabled,
      updatedAt: DateTime.now().toUtc(),
    );
    _configs[_configIndex(id)] = updated;
    return updated;
  }

  @override
  Future<void> deleteConfig(String id) async {
    deleteConfigCalls++;
    deleteConfigIds.add(id);
    await _wait();
    final Object? error = deleteConfigError;
    if (error != null) throw error;
    _requireConfig(id);
    _configs.removeAt(_configIndex(id));
    _tasks.remove(id);
  }

  @override
  Future<String> trigger(String configId) async {
    triggerCalls++;
    triggerIds.add(configId);
    await _wait();
    final Object? error = triggerError;
    if (error != null) throw error;
    final BackupConfig config = _requireConfig(configId);
    final String taskId = 'bt-${_nextTaskId++}';
    final BackupTask task = BackupTask(
      id: taskId,
      configId: config.id,
      status: BackupTaskStatus.queued,
      rawStatus: 'queued',
      triggerType: BackupTriggerType.manual,
      rawTriggerType: 'manual',
      createdAt: DateTime.now().toUtc(),
      ownerUid: config.ownerUid,
    );
    _tasks.putIfAbsent(config.id, () => <BackupTask>[]).insert(0, task);
    return taskId;
  }

  @override
  Future<BackupTaskPage> listTasks(
    String configId, {
    int page = 1,
    int pageSize = 10,
  }) async {
    listTasksCalls++;
    listTasksHistory.add((configId: configId, page: page, pageSize: pageSize));
    await _wait();
    final Object? error = listTasksError;
    if (error != null) throw error;
    if (page < 1) throw _invalid('分页页码必须大于等于 1');
    if (pageSize < 1) throw _invalid('每页数量必须大于等于 1');
    final List<BackupTask> all = _tasks[configId] ?? const <BackupTask>[];
    final int total = all.length;
    final int start = (page - 1) * pageSize;
    final List<BackupTask> slice;
    if (start >= total) {
      slice = const <BackupTask>[];
    } else {
      final int end = (start + pageSize) > total ? total : start + pageSize;
      slice = all.sublist(start, end);
    }
    return BackupTaskPage(
      tasks: List<BackupTask>.unmodifiable(slice),
      total: total,
      page: page,
      pageSize: pageSize,
    );
  }

  @override
  Future<void> pauseTask(String id) async {
    pauseTaskCalls++;
    pauseTaskIds.add(id);
    await _wait();
    final Object? error = pauseTaskError;
    if (error != null) throw error;
    final (String configId, int index, BackupTask task) = _requireTask(id);
    if (task.status.isPaused) throw _invalid('任务已经处于暂停状态');
    if (!task.status.canPause) {
      throw _invalid('任务状态不允许暂停: ${task.rawStatus}');
    }
    _tasks[configId]![index] = _withStatus(task, BackupTaskStatus.paused);
  }

  @override
  Future<void> resumeTask(String id) async {
    resumeTaskCalls++;
    resumeTaskIds.add(id);
    await _wait();
    final Object? error = resumeTaskError;
    if (error != null) throw error;
    final (String configId, int index, BackupTask task) = _requireTask(id);
    if (!task.status.canResume) {
      throw _invalid('只有暂停状态的任务才能恢复: ${task.rawStatus}');
    }
    // Core returns to Transferring when child transfers are pending, otherwise
    // Queued; fake work has no child transfer map after JSON stripping, so it
    // resumes as Queued.
    _tasks[configId]![index] = _withStatus(task, BackupTaskStatus.queued);
  }

  @override
  Future<void> cancelTask(String id) async {
    cancelTaskCalls++;
    cancelTaskIds.add(id);
    await _wait();
    final Object? error = cancelTaskError;
    if (error != null) throw error;
    final (String configId, int index, BackupTask task) = _requireTask(id);
    if (!task.status.canCancel) {
      throw _invalid('任务已结束，无法取消: ${task.rawStatus}');
    }
    _tasks[configId]![index] = _withStatus(
      task,
      BackupTaskStatus.cancelled,
      completedAt: DateTime.now().toUtc(),
      replaceCompletedAt: true,
    );
  }

  @override
  Future<void> deleteTask(String id) async {
    deleteTaskCalls++;
    deleteTaskIds.add(id);
    await _wait();
    final Object? error = deleteTaskError;
    if (error != null) throw error;
    final (String configId, int index, BackupTask task) = _requireTask(id);
    if (!task.status.canDelete) {
      throw _invalid('只能删除已完成、已取消或已失败的任务');
    }
    _tasks[configId]!.removeAt(index);
  }
}
