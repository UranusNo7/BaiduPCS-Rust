import 'dart:convert';

import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;

import '../models.dart';
import '../repositories.dart';
import 'ffi_errors.dart';

typedef ListBackupConfigsJsonCall = Future<String> Function();
typedef CreateBackupConfigJsonCall =
    Future<String> Function({required String requestJson});
typedef UpdateBackupConfigJsonCall =
    Future<String> Function({
      required String configId,
      required String requestJson,
    });
typedef BackupConfigIdJsonCall =
    Future<String> Function({required String configId});
typedef DeleteBackupConfigCall =
    Future<void> Function({required String configId});
typedef TriggerBackupCall =
    Future<rust.TriggerBackupResultDto> Function({required String configId});
typedef ListBackupTasksJsonCall =
    Future<String> Function({
      required String configId,
      int? page,
      int? pageSize,
    });
typedef BackupTaskIdCall = Future<void> Function({required String taskId});
typedef GetBackupManagerStatusCall =
    Future<rust.BackupManagerStatusDto> Function();
typedef GetBackupEncryptionStatusCall =
    Future<rust.BackupEncryptionStatusDto> Function();
typedef GetBackupRecordStatsCall =
    Future<rust.BackupRecordStatsDto> Function();
typedef CleanupBackupRecordsCall =
    Future<rust.BackupCleanupResultDto> Function({int? days});
typedef GenerateBackupEncryptionKeyCall =
    Future<rust.BackupKeyMaterialDto> Function({String? algorithm});
typedef ImportBackupEncryptionKeyCall =
    Future<void> Function({required String key, String? algorithm});
typedef ExportBackupEncryptionKeyCall =
    Future<rust.BackupKeyMaterialDto> Function();
typedef BackupEncryptionKeyVoidCall = Future<void> Function();

/// Injectable generated FFI bindings for auto backup.
class FfiBackupApi {
  const FfiBackupApi({
    this.listConfigs = rust.listBackupConfigsJson,
    this.createConfig = rust.createBackupConfigJson,
    this.updateConfig = rust.updateBackupConfigJson,
    this.enableConfig = rust.enableBackupConfigJson,
    this.disableConfig = rust.disableBackupConfigJson,
    this.deleteConfig = rust.deleteBackupConfig,
    this.trigger = rust.triggerBackup,
    this.listTasks = rust.listBackupTasksJson,
    this.pauseTask = rust.pauseBackupTask,
    this.resumeTask = rust.resumeBackupTask,
    this.cancelTask = rust.cancelBackupTask,
    this.deleteTask = rust.deleteBackupTask,
    this.managerStatus = rust.getBackupManagerStatus,
    this.encryptionStatus = rust.getBackupEncryptionStatus,
    this.getRecordStats = rust.getBackupRecordStats,
    this.cleanupRecords = rust.cleanupBackupRecords,
    this.generateEncryptionKey = rust.generateBackupEncryptionKey,
    this.importEncryptionKey = rust.importBackupEncryptionKey,
    this.exportEncryptionKey = rust.exportBackupEncryptionKey,
    this.deleteEncryptionKey = rust.deleteBackupEncryptionKey,
    this.forceDeleteEncryptionKey = rust.forceDeleteBackupEncryptionKey,
  });

  final ListBackupConfigsJsonCall listConfigs;
  final CreateBackupConfigJsonCall createConfig;
  final UpdateBackupConfigJsonCall updateConfig;
  final BackupConfigIdJsonCall enableConfig;
  final BackupConfigIdJsonCall disableConfig;
  final DeleteBackupConfigCall deleteConfig;
  final TriggerBackupCall trigger;
  final ListBackupTasksJsonCall listTasks;
  final BackupTaskIdCall pauseTask;
  final BackupTaskIdCall resumeTask;
  final BackupTaskIdCall cancelTask;
  final BackupTaskIdCall deleteTask;
  final GetBackupManagerStatusCall managerStatus;
  final GetBackupEncryptionStatusCall encryptionStatus;
  final GetBackupRecordStatsCall getRecordStats;
  final CleanupBackupRecordsCall cleanupRecords;
  final GenerateBackupEncryptionKeyCall generateEncryptionKey;
  final ImportBackupEncryptionKeyCall importEncryptionKey;
  final ExportBackupEncryptionKeyCall exportEncryptionKey;
  final BackupEncryptionKeyVoidCall deleteEncryptionKey;
  final BackupEncryptionKeyVoidCall forceDeleteEncryptionKey;
}

// -----------------------------------------------------------------------------
// Tolerant JSON parsing helpers (public so repository unit tests can target the
// exact wire shapes independently from generated bindings).
// -----------------------------------------------------------------------------

CoreException _backupInvalid(String message) =>
    CoreException(code: 'backup_invalid', message: message, retryable: false);

Map<String, dynamic> _decodeObject(String raw, String label) {
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException catch (error) {
    throw _backupInvalid('解析$label失败：不是有效的 JSON（${error.message}）');
  } catch (error) {
    throw _backupInvalid('解析$label失败：$error');
  }
  if (decoded is! Map) {
    throw _backupInvalid('解析$label失败：期望 JSON 对象');
  }
  return Map<String, dynamic>.from(decoded);
}

Map<String, dynamic> _asMap(Object? value) {
  if (value is Map) return Map<String, dynamic>.from(value);
  return const <String, dynamic>{};
}

String _asString(Object? value, [String fallback = '']) {
  return value is String ? value : fallback;
}

String? _asNullableTrimmed(Object? value) {
  if (value is! String) return null;
  final String trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

bool _asBool(Object? value, {required bool fallback}) {
  return value is bool ? value : fallback;
}

int? _asNullableInt(Object? value) {
  if (value is int) return value;
  if (value is num) {
    if (!value.isFinite) return null;
    return value.toInt();
  }
  if (value is String) return int.tryParse(value.trim());
  return null;
}

int _nonNegativeInt(Object? value, {int fallback = 0}) {
  final int? parsed = _asNullableInt(value);
  if (parsed == null) return fallback;
  if (parsed < 0) return 0;
  return parsed;
}

int? _nonNegativeIntOrNull(Object? value) {
  final int? parsed = _asNullableInt(value);
  if (parsed == null || parsed < 0) return null;
  return parsed;
}

List<String> _asStringList(Object? value) {
  if (value is! List) return const <String>[];
  return List<String>.unmodifiable(
    value
        .whereType<String>()
        .map((String item) => item.trim())
        .where((String item) => item.isNotEmpty),
  );
}

/// Parses Core RFC3339 date strings with tolerance for millisecond/second
/// numeric timestamps and malformed values (which yield `null`).
DateTime? parseBackupDateTime(Object? raw) {
  try {
    if (raw == null) return null;
    if (raw is DateTime) return raw;
    if (raw is String) {
      final String value = raw.trim();
      if (value.isEmpty) return null;
      final int? numeric = int.tryParse(value);
      if (numeric != null) return parseBackupDateTime(numeric);
      final Match? iso = RegExp(
        r'^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2})(?::(\d{2}))?(?:\.\d+)?(?:Z|[+-]\d{2}:?\d{2})?)?$',
      ).firstMatch(value);
      if (iso != null) {
        final int year = int.parse(iso.group(1)!);
        final int month = int.parse(iso.group(2)!);
        final int day = int.parse(iso.group(3)!);
        if (month < 1 || month > 12 || day < 1) return null;
        if (day > DateTime.utc(year, month + 1, 0).day) return null;
        if (iso.group(4) != null) {
          final int hour = int.parse(iso.group(4)!);
          final int minute = int.parse(iso.group(5)!);
          final int second = iso.group(6) == null
              ? 0
              : int.parse(iso.group(6)!);
          if (hour > 23 || minute > 59 || second > 59) return null;
        }
      }
      final DateTime? parsed = DateTime.tryParse(value);
      if (parsed != null) return parsed;
      return null;
    }
    if (raw is num) {
      if (!raw.isFinite) return null;
      final int value = raw.toInt();
      if (value <= 0) return null;
      final int millis = value > 100000000000 ? value : value * 1000;
      if (millis > 8640000000000000) return null;
      return DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);
    }
  } catch (_) {
    return null;
  }
  return null;
}

BackupConfig _mapBackupConfig(Map<String, dynamic> map) {
  final Map<String, dynamic> watch = _asMap(map['watch_config']);
  final Map<String, dynamic> poll = _asMap(map['poll_config']);
  final Map<String, dynamic> filter = _asMap(map['filter_config']);
  final String rawDirection = _asString(map['direction']).trim();
  return BackupConfig(
    id: _asString(map['id']).trim(),
    name: _asString(map['name']),
    localPath: _asString(map['local_path']),
    remotePath: _asString(map['remote_path']),
    direction: BackupDirection.fromWire(rawDirection),
    rawDirection: rawDirection,
    watchEnabled: _asBool(watch['enabled'], fallback: true),
    watchDebounceMs: _nonNegativeInt(watch['debounce_ms'], fallback: 3000),
    pollEnabled: _asBool(poll['enabled'], fallback: true),
    pollMode: _asString(poll['mode'], 'interval').trim().isEmpty
        ? 'interval'
        : _asString(poll['mode'], 'interval').trim(),
    pollIntervalMinutes: _nonNegativeInt(
      poll['interval_minutes'],
      fallback: 30,
    ),
    pollScheduleHour: _nonNegativeIntOrNull(poll['schedule_hour']),
    pollScheduleMinute: _nonNegativeIntOrNull(poll['schedule_minute']),
    filterIncludeExtensions: _asStringList(filter['include_extensions']),
    filterExcludeExtensions: _asStringList(filter['exclude_extensions']),
    filterExcludeDirectories: _asStringList(filter['exclude_directories']),
    maxFileSizeBytes: _nonNegativeInt(filter['max_file_size']),
    minFileSizeBytes: _nonNegativeInt(filter['min_file_size']),
    encryptEnabled: _asBool(map['encrypt_enabled'], fallback: false),
    uploadConflictStrategy: _asNullableTrimmed(map['upload_conflict_strategy']),
    downloadConflictStrategy: _asNullableTrimmed(
      map['download_conflict_strategy'],
    ),
    syncConflictStrategy: _asNullableTrimmed(map['sync_conflict_strategy']),
    syncInitMode: _asNullableTrimmed(map['sync_init_mode']),
    needsFullSync: _asBool(map['needs_full_sync'], fallback: false),
    enabled: _asBool(map['enabled'], fallback: true),
    createdAt: parseBackupDateTime(map['created_at']),
    updatedAt: parseBackupDateTime(map['updated_at']),
    ownerUid: _nonNegativeIntOrNull(map['owner_uid']),
    rawMap: Map<String, dynamic>.unmodifiable(map),
  );
}

/// Parses one `BackupConfig` JSON object. Missing optional fields use Core's
/// serde defaults; malformed JSON / non-object top level throws
/// [CoreException] with code `backup_invalid`.
BackupConfig parseBackupConfigJson(String raw) {
  try {
    return _mapBackupConfig(_decodeObject(raw, '备份配置'));
  } on CoreException {
    rethrow;
  } catch (error) {
    throw _backupInvalid('解析备份配置失败：$error');
  }
}

/// Parses a JSON array of `BackupConfig` objects.
List<BackupConfig> parseBackupConfigListJson(String raw) {
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException catch (error) {
    throw _backupInvalid('解析备份配置列表失败：不是有效的 JSON（${error.message}）');
  } catch (error) {
    throw _backupInvalid('解析备份配置列表失败：$error');
  }
  if (decoded is! List) {
    throw _backupInvalid('解析备份配置列表失败：期望 JSON 数组');
  }
  try {
    final List<BackupConfig> configs = <BackupConfig>[];
    for (final Object? item in decoded) {
      if (item is! Map) {
        throw _backupInvalid('解析备份配置列表失败：数组元素必须是对象');
      }
      configs.add(_mapBackupConfig(Map<String, dynamic>.from(item)));
    }
    return List<BackupConfig>.unmodifiable(configs);
  } on CoreException {
    rethrow;
  } catch (error) {
    throw _backupInvalid('解析备份配置列表失败：$error');
  }
}

/// Parses `{config, warnings}` returned by `createBackupConfigJson`.
BackupCreateOutcome parseBackupCreateOutcomeJson(String raw) {
  try {
    final Map<String, dynamic> map = _decodeObject(raw, '创建备份配置结果');
    final Object? configValue = map['config'];
    if (configValue is! Map) {
      throw _backupInvalid('解析创建备份配置结果失败：缺少 config 对象');
    }
    final List<String> warnings = _asStringList(map['warnings']);
    return BackupCreateOutcome(
      config: _mapBackupConfig(Map<String, dynamic>.from(configValue)),
      warnings: warnings,
    );
  } on CoreException {
    rethrow;
  } catch (error) {
    throw _backupInvalid('解析创建备份配置结果失败：$error');
  }
}

BackupTask _mapBackupTask(Map<String, dynamic> map) {
  final String rawStatus = _asString(map['status']).trim();
  final String rawTrigger = _asString(map['trigger_type']).trim();
  BackupScanProgress? scanProgress;
  final Object? scanValue = map['scan_progress'];
  if (scanValue is Map) {
    final Map<String, dynamic> scan = Map<String, dynamic>.from(scanValue);
    scanProgress = BackupScanProgress(
      scannedDirs: _nonNegativeInt(scan['scanned_dirs']),
      scannedFiles: _nonNegativeInt(scan['scanned_files']),
      currentDir: _asNullableTrimmed(scan['current_dir']),
      lastScanAt: parseBackupDateTime(scan['last_scan_at']),
    );
  }
  return BackupTask(
    id: _asString(map['id']).trim(),
    configId: _asString(map['config_id']).trim(),
    status: BackupTaskStatus.fromWire(rawStatus),
    rawStatus: rawStatus,
    subPhase: _asNullableTrimmed(map['sub_phase']),
    triggerType: BackupTriggerType.fromWire(rawTrigger),
    rawTriggerType: rawTrigger,
    completedCount: _nonNegativeInt(map['completed_count']),
    failedCount: _nonNegativeInt(map['failed_count']),
    skippedCount: _nonNegativeInt(map['skipped_count']),
    totalCount: _nonNegativeInt(map['total_count']),
    transferredBytes: _nonNegativeInt(map['transferred_bytes']),
    totalBytes: _nonNegativeInt(map['total_bytes']),
    scanProgress: scanProgress,
    createdAt: parseBackupDateTime(map['created_at']),
    startedAt: parseBackupDateTime(map['started_at']),
    completedAt: parseBackupDateTime(map['completed_at']),
    errorMessage: _asNullableTrimmed(map['error_message']),
    ownerUid: _nonNegativeIntOrNull(map['owner_uid']),
  );
}

/// Parses one `BackupTask` JSON object.
BackupTask parseBackupTaskJson(String raw) {
  try {
    return _mapBackupTask(_decodeObject(raw, '备份任务'));
  } on CoreException {
    rethrow;
  } catch (error) {
    throw _backupInvalid('解析备份任务失败：$error');
  }
}

/// Parses `{tasks,total,page,page_size}` into [BackupTaskPage].
BackupTaskPage parseBackupTaskPageJson(String raw) {
  try {
    final Map<String, dynamic> map = _decodeObject(raw, '备份任务列表');
    final List<BackupTask> tasks = <BackupTask>[];
    final Object? rawTasks = map['tasks'];
    if (rawTasks != null && rawTasks is! List) {
      throw _backupInvalid('解析备份任务列表失败：tasks 字段不是数组');
    }
    if (rawTasks is List) {
      for (final Object? item in rawTasks) {
        if (item is! Map) {
          throw _backupInvalid('解析备份任务列表失败：任务项格式无效');
        }
        tasks.add(_mapBackupTask(Map<String, dynamic>.from(item)));
      }
    }
    final int total = map.containsKey('total')
        ? _nonNegativeInt(map['total'])
        : tasks.length;
    final int parsedPage = _nonNegativeInt(map['page'], fallback: 1);
    final int parsedPageSize = _nonNegativeInt(map['page_size'], fallback: 20);
    return BackupTaskPage(
      tasks: List<BackupTask>.unmodifiable(tasks),
      total: total < tasks.length ? tasks.length : total,
      page: parsedPage < 1 ? 1 : parsedPage,
      pageSize: parsedPageSize < 1 ? 20 : parsedPageSize,
    );
  } on CoreException {
    rethrow;
  } catch (error) {
    throw _backupInvalid('解析备份任务列表失败：$error');
  }
}

// -----------------------------------------------------------------------------
// Repository
// -----------------------------------------------------------------------------

/// Real auto-backup repository. All calls use [guardFfi], preserving Core
/// business codes/messages/retryable (for example `invalid_argument` with
/// validation or state-transition messages, `not_found`, `readonly`,
/// `internal` "自动备份管理器未初始化"). JSON decode/shape failures are
/// wrapped as [CoreException] with code `backup_invalid`.
class FfiBackupRepository implements BackupRepository {
  FfiBackupRepository({FfiBackupApi? api}) : _api = api ?? const FfiBackupApi();

  final FfiBackupApi _api;

  CoreException _invalid(String message) => CoreException(
    code: 'invalid_argument',
    message: message,
    retryable: false,
  );

  String _requiredId(String raw, String label) {
    final String id = raw.trim();
    if (id.isEmpty) throw _invalid('$label不能为空');
    return id;
  }

  @override
  Future<BackupManagerStatus> managerStatus() async {
    final rust.BackupManagerStatusDto dto = await guardFfi(
      () => _api.managerStatus(),
    );
    return BackupManagerStatus(
      configCount: dto.configCount < 0 ? 0 : dto.configCount,
      activeTaskCount: dto.activeTaskCount < 0 ? 0 : dto.activeTaskCount,
      watcherRunning: dto.watcherRunning,
      watchedPathCount: dto.watchedPathCount < 0 ? 0 : dto.watchedPathCount,
      pollScheduleCount: dto.pollScheduleCount < 0 ? 0 : dto.pollScheduleCount,
      encryptionEnabled: dto.encryptionEnabled,
    );
  }

  @override
  Future<BackupEncryptionStatus> encryptionStatus() async {
    final rust.BackupEncryptionStatusDto dto = await guardFfi(
      () => _api.encryptionStatus(),
    );
    return BackupEncryptionStatus(
      enabled: dto.enabled,
      hasKey: dto.hasKey,
      algorithm: dto.algorithm,
      keyCreatedAt: parseBackupDateTime(dto.keyCreatedAt),
    );
  }

  @override
  Future<BackupRecordStats> getRecordStats() async {
    final rust.BackupRecordStatsDto dto = await guardFfi(
      () => _api.getRecordStats(),
    );
    return BackupRecordStats(
      uploadCount: dto.uploadCount < 0 ? 0 : dto.uploadCount,
      downloadCount: dto.downloadCount < 0 ? 0 : dto.downloadCount,
      snapshotCount: dto.snapshotCount < 0 ? 0 : dto.snapshotCount,
    );
  }

  @override
  Future<BackupCleanupResult> cleanupRecords({int? days}) async {
    // Core's bridge rejects Some(0); the client also guards every non-positive
    // explicit value locally so no FFI/database cleanup is attempted.
    if (days != null && days < 1) {
      throw _invalid('清理天数必须至少为 1 天');
    }
    final rust.BackupCleanupResultDto dto = await guardFfi(
      () => _api.cleanupRecords(days: days),
    );
    return BackupCleanupResult(
      uploadDeleted: dto.uploadDeleted < 0 ? 0 : dto.uploadDeleted,
      downloadDeleted: dto.downloadDeleted < 0 ? 0 : dto.downloadDeleted,
      snapshotDeleted: dto.snapshotDeleted < 0 ? 0 : dto.snapshotDeleted,
    );
  }

  BackupKeyMaterial _keyMaterialFromDto(
    rust.BackupKeyMaterialDto dto, {
    required String emptyMessage,
  }) {
    // Keep the plaintext only in this transient return value; never include it
    // in exception messages, logs, snapshots or persisted state.
    final String key = dto.key;
    if (key.trim().isEmpty) throw _invalid(emptyMessage);
    return BackupKeyMaterial(key: key);
  }

  @override
  Future<BackupKeyMaterial> generateEncryptionKey({String? algorithm}) async {
    final String? normalized = normalizeBackupKeyAlgorithm(algorithm);
    final rust.BackupKeyMaterialDto dto = await guardFfi(
      () => _api.generateEncryptionKey(algorithm: normalized),
    );
    return _keyMaterialFromDto(dto, emptyMessage: '生成的加密密钥为空');
  }

  @override
  Future<void> importEncryptionKey({
    required String key,
    String? algorithm,
  }) async {
    final String trimmed = key.trim();
    if (trimmed.isEmpty) throw _invalid('请输入要导入的加密密钥');
    final String? normalized = normalizeBackupKeyAlgorithm(algorithm);
    await guardFfi(
      () => _api.importEncryptionKey(key: trimmed, algorithm: normalized),
    );
  }

  @override
  Future<BackupKeyMaterial> exportEncryptionKey() async {
    final rust.BackupKeyMaterialDto dto = await guardFfi(
      () => _api.exportEncryptionKey(),
    );
    return _keyMaterialFromDto(dto, emptyMessage: '导出的加密密钥为空');
  }

  @override
  Future<void> deleteEncryptionKey() async {
    await guardFfi(() => _api.deleteEncryptionKey());
  }

  @override
  Future<void> forceDeleteEncryptionKey() async {
    await guardFfi(() => _api.forceDeleteEncryptionKey());
  }

  @override
  Future<List<BackupConfig>> listConfigs() async {
    final String raw = await guardFfi(() => _api.listConfigs());
    return parseBackupConfigListJson(raw);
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
    final String normalizedName = name.trim();
    if (normalizedName.isEmpty) throw _invalid('配置名称不能为空');
    final String normalizedLocal = localPath.trim();
    if (normalizedLocal.isEmpty) throw _invalid('本地路径不能为空');
    final String normalizedRemote = remotePath.trim();
    if (normalizedRemote.isEmpty) throw _invalid('云端路径不能为空');
    if (!direction.isKnown) throw _invalid('不支持的备份方向');
    // Required fields + encrypt_enabled; optional advanced fields are sent
    // exactly when supplied so legacy/minimal callers keep Core serde defaults.
    final Map<String, Object?> request = <String, Object?>{
      'name': normalizedName,
      'local_path': normalizedLocal,
      'remote_path': normalizedRemote,
      'direction': direction.wireValue,
      'encrypt_enabled': encryptEnabled,
    };
    if (watchConfig != null) {
      request['watch_config'] = Map<String, dynamic>.of(watchConfig);
    }
    if (pollConfig != null) {
      request['poll_config'] = Map<String, dynamic>.of(pollConfig);
    }
    if (filterConfig != null) {
      request['filter_config'] = Map<String, dynamic>.of(filterConfig);
    }
    if (uploadConflictStrategy != null) {
      request['upload_conflict_strategy'] = uploadConflictStrategy;
    }
    if (downloadConflictStrategy != null) {
      request['download_conflict_strategy'] = downloadConflictStrategy;
    }
    if (syncConflictStrategy != null) {
      request['sync_conflict_strategy'] = syncConflictStrategy;
    }
    if (syncInitMode != null) request['sync_init_mode'] = syncInitMode;
    final String requestJson = jsonEncode(request);
    final String raw = await guardFfi(
      () => _api.createConfig(requestJson: requestJson),
    );
    return parseBackupCreateOutcomeJson(raw);
  }

  @override
  Future<BackupConfig> updateConfig(
    String id,
    BackupConfigPatch patch,
  ) async {
    final String configId = _requiredId(id, '备份配置标识');
    final Map<String, Object?> body = <String, Object?>{};
    if (patch.name != null) {
      final String normalizedName = patch.name!.trim();
      if (normalizedName.isEmpty) throw _invalid('配置名称不能为空');
      body['name'] = normalizedName;
    }
    if (patch.localPath != null) {
      final String normalizedLocal = patch.localPath!.trim();
      if (normalizedLocal.isEmpty) throw _invalid('本地路径不能为空');
      body['local_path'] = normalizedLocal;
    }
    if (patch.remotePath != null) {
      final String normalizedRemote = patch.remotePath!.trim();
      if (normalizedRemote.isEmpty) throw _invalid('云端路径不能为空');
      body['remote_path'] = normalizedRemote;
    }
    if (patch.watchConfig != null) body['watch_config'] = patch.watchConfig;
    if (patch.pollConfig != null) body['poll_config'] = patch.pollConfig;
    if (patch.filterConfig != null) body['filter_config'] = patch.filterConfig;
    if (patch.uploadConflictStrategy != null) {
      body['upload_conflict_strategy'] = patch.uploadConflictStrategy;
    }
    if (patch.downloadConflictStrategy != null) {
      body['download_conflict_strategy'] = patch.downloadConflictStrategy;
    }
    if (patch.syncConflictStrategy != null) {
      body['sync_conflict_strategy'] = patch.syncConflictStrategy;
    }
    if (patch.syncInitMode != null) {
      body['sync_init_mode'] = patch.syncInitMode;
    }
    if (patch.enabled != null) body['enabled'] = patch.enabled;
    if (body.isEmpty) throw _invalid('没有需要更新的字段');
    final String raw = await guardFfi(
      () => _api.updateConfig(
        configId: configId,
        requestJson: jsonEncode(body),
      ),
    );
    return parseBackupConfigJson(raw);
  }

  @override
  Future<BackupConfig> enableConfig(String id) async {
    final String configId = _requiredId(id, '备份配置标识');
    final String raw = await guardFfi(
      () => _api.enableConfig(configId: configId),
    );
    return parseBackupConfigJson(raw);
  }

  @override
  Future<BackupConfig> disableConfig(String id) async {
    final String configId = _requiredId(id, '备份配置标识');
    final String raw = await guardFfi(
      () => _api.disableConfig(configId: configId),
    );
    return parseBackupConfigJson(raw);
  }

  @override
  Future<void> deleteConfig(String id) async {
    final String configId = _requiredId(id, '备份配置标识');
    await guardFfi(() => _api.deleteConfig(configId: configId));
  }

  @override
  Future<String> trigger(String configId) async {
    final String id = _requiredId(configId, '备份配置标识');
    final rust.TriggerBackupResultDto result = await guardFfi(
      () => _api.trigger(configId: id),
    );
    return result.taskId.trim();
  }

  @override
  Future<BackupTaskPage> listTasks(
    String configId, {
    int page = 1,
    int pageSize = 10,
  }) async {
    final String id = _requiredId(configId, '备份配置标识');
    if (page < 1) throw _invalid('分页页码必须大于等于 1');
    if (pageSize < 1) throw _invalid('每页数量必须大于等于 1');
    final String raw = await guardFfi(
      () => _api.listTasks(configId: id, page: page, pageSize: pageSize),
    );
    return parseBackupTaskPageJson(raw);
  }

  @override
  Future<void> pauseTask(String id) async {
    final String taskId = _requiredId(id, '备份任务标识');
    await guardFfi(() => _api.pauseTask(taskId: taskId));
  }

  @override
  Future<void> resumeTask(String id) async {
    final String taskId = _requiredId(id, '备份任务标识');
    await guardFfi(() => _api.resumeTask(taskId: taskId));
  }

  @override
  Future<void> cancelTask(String id) async {
    final String taskId = _requiredId(id, '备份任务标识');
    await guardFfi(() => _api.cancelTask(taskId: taskId));
  }

  @override
  Future<void> deleteTask(String id) async {
    final String taskId = _requiredId(id, '备份任务标识');
    await guardFfi(() => _api.deleteTask(taskId: taskId));
  }
}
