import 'dart:convert';

import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;

import '../models.dart';
import '../repositories.dart';
import 'ffi_errors.dart';

typedef ListShareSyncSubscriptionsJsonCall =
    Future<String> Function({BigInt? uid});
typedef GetShareSyncSubscriptionJsonCall =
    Future<String> Function({required String id});
typedef CreateShareSyncSubscriptionJsonCall =
    Future<String> Function({required String requestJson});
typedef UpdateShareSyncSubscriptionJsonCall =
    Future<String> Function({required String id, required String requestJson});
typedef DeleteShareSyncSubscriptionJsonCall =
    Future<String> Function({required String id});
typedef SetShareSyncSubscriptionEnabledCall =
    Future<bool> Function({required String id, required bool enabled});
typedef ResumeShareSyncSubscriptionJsonCall =
    Future<String> Function({required String id});
typedef TriggerShareSyncSubscriptionJsonCall =
    Future<String> Function({required String id});
typedef CancelShareSyncScanJsonCall =
    Future<String> Function({required String id, String? runId});
typedef ListShareSyncRunsJsonCall =
    Future<String> Function({required String id, int? page, int? pageSize});
typedef GetShareSyncRunJsonCall =
    Future<String> Function({
      required String id,
      int? page,
      int? pageSize,
      String? status,
      String? action,
      String? q,
    });
typedef ListShareSyncRunItemsJsonCall =
    Future<String> Function({
      required String id,
      int? page,
      int? pageSize,
      String? status,
      String? action,
      String? q,
    });
typedef ListShareSyncSubtasksJsonCall =
    Future<String> Function({required String id});
typedef PreviewShareSyncCronJsonCall =
    Future<String> Function({required String expr, int? count});

/// Injectable generated FFI bindings for share sync.
class FfiShareSyncApi {
  const FfiShareSyncApi({
    this.listSubscriptions = rust.listShareSyncSubscriptionsJson,
    this.getSubscription = rust.getShareSyncSubscriptionJson,
    this.createSubscription = rust.createShareSyncSubscriptionJson,
    this.updateSubscription = rust.updateShareSyncSubscriptionJson,
    this.deleteSubscription = rust.deleteShareSyncSubscriptionJson,
    this.setEnabled = rust.setShareSyncSubscriptionEnabled,
    this.resume = rust.resumeShareSyncSubscriptionJson,
    this.trigger = rust.triggerShareSyncSubscriptionJson,
    this.cancelScan = rust.cancelShareSyncScanJson,
    this.listRuns = rust.listShareSyncRunsJson,
    this.getRun = rust.getShareSyncRunJson,
    this.listRunItems = rust.listShareSyncRunItemsJson,
    this.listSubtasks = rust.listShareSyncSubtasksJson,
    this.previewCron = rust.previewShareSyncCronJson,
  });

  final ListShareSyncSubscriptionsJsonCall listSubscriptions;
  final GetShareSyncSubscriptionJsonCall getSubscription;
  final CreateShareSyncSubscriptionJsonCall createSubscription;
  final UpdateShareSyncSubscriptionJsonCall updateSubscription;
  final DeleteShareSyncSubscriptionJsonCall deleteSubscription;
  final SetShareSyncSubscriptionEnabledCall setEnabled;
  final ResumeShareSyncSubscriptionJsonCall resume;
  final TriggerShareSyncSubscriptionJsonCall trigger;
  final CancelShareSyncScanJsonCall cancelScan;
  final ListShareSyncRunsJsonCall listRuns;
  final GetShareSyncRunJsonCall getRun;
  final ListShareSyncRunItemsJsonCall listRunItems;
  final ListShareSyncSubtasksJsonCall listSubtasks;
  final PreviewShareSyncCronJsonCall previewCron;
}

// -----------------------------------------------------------------------------
// Tolerant JSON parsing helpers
// -----------------------------------------------------------------------------

CoreException _invalidJson(String message) => CoreException(
  code: 'share_sync_invalid',
  message: message,
  retryable: false,
);

CoreException _invalidArgument(String message) =>
    CoreException(code: 'invalid_argument', message: message, retryable: false);

Map<String, dynamic> _decodeObject(String raw, String label) {
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException catch (error) {
    throw _invalidJson('解析$label失败：不是有效的 JSON（${error.message}）');
  } catch (error) {
    throw _invalidJson('解析$label失败：$error');
  }
  if (decoded is! Map) {
    throw _invalidJson('解析$label失败：期望 JSON 对象');
  }
  return Map<String, dynamic>.from(decoded);
}

List<dynamic> _decodeList(String raw, String label) {
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException catch (error) {
    throw _invalidJson('解析$label失败：不是有效的 JSON（${error.message}）');
  } catch (error) {
    throw _invalidJson('解析$label失败：$error');
  }
  if (decoded is! List) {
    throw _invalidJson('解析$label失败：期望 JSON 数组');
  }
  return decoded;
}

Map<String, dynamic> _asMap(Object? value) {
  if (value is Map) return Map<String, dynamic>.from(value);
  return const <String, dynamic>{};
}

String _asString(Object? value, [String fallback = '']) =>
    value is String ? value : fallback;

String? _asNullableTrimmed(Object? value) {
  if (value is! String) return null;
  final String trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

bool _asBool(Object? value, {required bool fallback}) =>
    value is bool ? value : fallback;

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
  return parsed < 0 ? 0 : parsed;
}

int? _nonNegativeIntOrNull(Object? value) {
  final int? parsed = _asNullableInt(value);
  if (parsed == null || parsed < 0) return null;
  return parsed;
}

double _nonNegativeDouble(Object? value) {
  if (value is num) {
    if (!value.isFinite || value < 0) return 0;
    return value.toDouble();
  }
  if (value is String) {
    final double? parsed = double.tryParse(value.trim());
    if (parsed == null || !parsed.isFinite || parsed < 0) return 0;
    return parsed;
  }
  return 0;
}

List<String> _stringList(Object? value, {bool trim = true}) {
  if (value is! List) return const <String>[];
  final List<String> result = <String>[];
  for (final Object? item in value) {
    if (item is! String) continue;
    final String text = trim ? item.trim() : item;
    if (text.isNotEmpty) result.add(text);
  }
  return List<String>.unmodifiable(result);
}

/// Tolerant RFC3339 / numeric timestamp parser. Numeric values greater than
/// `1e12` are treated as milliseconds, otherwise seconds. Malformed,
/// out-of-calendar-range and non-finite values yield null (never throw).
DateTime? parseShareSyncDateTime(Object? raw) {
  try {
    if (raw == null) return null;
    if (raw is DateTime) return raw;
    if (raw is String) {
      final String value = raw.trim();
      if (value.isEmpty) return null;
      final int? numeric = int.tryParse(value);
      if (numeric != null) return parseShareSyncDateTime(numeric);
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
      return DateTime.tryParse(value);
    }
    if (raw is num) {
      if (!raw.isFinite) return null;
      final int value = raw.toInt();
      if (value <= 0) return null;
      final int millis = value > 1000000000000 ? value : value * 1000;
      if (millis > 8640000000000000) return null;
      return DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);
    }
  } catch (_) {
    return null;
  }
  return null;
}

ShareSyncTarget _parseTarget(Object? raw) {
  final Map<String, dynamic> map = _asMap(raw);
  final String rawKind = _asString(map['kind']).trim();
  final String rawMode = map.containsKey('mode')
      ? _asString(map['mode']).trim()
      : 'share_direct';
  final String effectiveMode = rawMode.isEmpty ? 'share_direct' : rawMode;
  return ShareSyncTarget(
    kind: ShareSyncTargetKind.fromWire(rawKind),
    rawKind: rawKind,
    remotePath: _asString(map['remote_path']),
    localPath: _asString(map['local_path']),
    saveFsId: _nonNegativeInt(map['save_fs_id']),
    accountUid: _nonNegativeIntOrNull(map['account_uid']),
    conflictStrategyRaw: _asNullableTrimmed(map['conflict_strategy']),
    downloadUid: _nonNegativeIntOrNull(map['download_uid']),
    useDefaultDownloadAccount: _asBool(
      map['use_default_download_account'],
      fallback: false,
    ),
    mode: ShareSyncLocalMode.fromWire(effectiveMode),
    rawMode: effectiveMode,
    rawMap: Map<String, dynamic>.unmodifiable(map),
  );
}

ShareSyncPollConfig _parsePollConfig(Object? raw) {
  if (raw is! Map) return const ShareSyncPollConfig();
  final Map<String, dynamic> map = Map<String, dynamic>.from(raw);
  final String rawMode = _asString(map['mode'], 'interval').trim();
  final String effectiveMode = rawMode.isEmpty ? 'interval' : rawMode;
  final int? rawInterval = _asNullableInt(map['interval_secs']);
  return ShareSyncPollConfig(
    enabled: _asBool(map['enabled'], fallback: true),
    mode: ShareSyncPollMode.fromWire(effectiveMode),
    rawMode: effectiveMode,
    intervalSecs: rawInterval == null || rawInterval < 0 ? 1800 : rawInterval,
      scheduleHour: _nonNegativeIntOrNull(map['schedule_hour']),
      scheduleMinute: _nonNegativeIntOrNull(map['schedule_minute']),
      cronExpr: _asNullableTrimmed(map['cron_expr']),
      rawMap: Map<String, dynamic>.unmodifiable(map),
    );
}

ShareSyncSubscription _mapSubscription(Map<String, dynamic> map) {
  List<ShareSyncTarget> targets = const <ShareSyncTarget>[];
  final Object? rawTargets = map['targets'];
  if (rawTargets is List) {
    targets = List<ShareSyncTarget>.unmodifiable(rawTargets.map(_parseTarget));
  }
  final String rawConflict = _asString(
    map['conflict_strategy'],
    'overwrite',
  ).trim();
  final String effectiveConflict = rawConflict.isEmpty
      ? 'overwrite'
      : rawConflict;
  return ShareSyncSubscription(
    id: _asString(map['id']).trim(),
    ownerUid: _nonNegativeInt(map['owner_uid']),
    name: _asString(map['name']),
    shareUrl: _asString(map['share_url']),
    password: _asNullableTrimmed(map['password']),
    includePaths: _stringList(map['include_paths']),
    excludePatterns: _stringList(map['exclude_patterns'], trim: false),
    excludeRegexPatterns: _stringList(
      map['exclude_regex_patterns'],
      trim: false,
    ),
    includePatterns: _stringList(map['include_patterns'], trim: false),
    includeRegexPatterns: _stringList(
      map['include_regex_patterns'],
      trim: false,
    ),
    excludePaths: _stringList(map['exclude_paths'], trim: false),
    targets: targets,
    conflictStrategy: ShareSyncConflictStrategy.fromWire(effectiveConflict),
    rawConflictStrategy: effectiveConflict,
    deleteMissing: _asBool(map['delete_missing'], fallback: false),
    pollConfig: _parsePollConfig(map['poll_config']),
    enabled: _asBool(map['enabled'], fallback: true),
    maxConcurrentTransfers: _nonNegativeIntOrNull(
      map['max_concurrent_transfers'],
    ),
    consecutiveLinkFailures: _nonNegativeInt(map['consecutive_link_failures']),
    linkInvalid: _asBool(map['link_invalid'], fallback: false),
    linkInvalidReason: _asNullableTrimmed(map['link_invalid_reason']),
    createdAt: parseShareSyncDateTime(map['created_at']),
    updatedAt: parseShareSyncDateTime(map['updated_at']),
    rawMap: Map<String, dynamic>.unmodifiable(map),
  );
}

/// Parses one `ShareSubscription` JSON object.
ShareSyncSubscription parseShareSyncSubscriptionJson(String raw) {
  try {
    return _mapSubscription(_decodeObject(raw, '分享同步订阅'));
  } on CoreException {
    rethrow;
  } catch (error) {
    throw _invalidJson('解析分享同步订阅失败：$error');
  }
}

/// Parses a JSON array of `ShareSubscription` objects.
List<ShareSyncSubscription> parseShareSyncSubscriptionListJson(String raw) {
  final List<dynamic> decoded = _decodeList(raw, '分享同步订阅列表');
  try {
    final List<ShareSyncSubscription> result = <ShareSyncSubscription>[];
    for (final Object? item in decoded) {
      if (item is! Map) {
        throw _invalidJson('解析分享同步订阅列表失败：数组元素必须是对象');
      }
      result.add(_mapSubscription(Map<String, dynamic>.from(item)));
    }
    return List<ShareSyncSubscription>.unmodifiable(result);
  } on CoreException {
    rethrow;
  } catch (error) {
    throw _invalidJson('解析分享同步订阅列表失败：$error');
  }
}

ShareSyncRun _mapRun(Map<String, dynamic> map) {
  final String rawStatus = _asString(map['status']).trim();
  return ShareSyncRun(
    id: _asString(map['id']).trim(),
    startedAt: parseShareSyncDateTime(map['started_at']),
    finishedAt: parseShareSyncDateTime(map['finished_at']),
    status: ShareSyncRunStatus.fromWire(rawStatus),
    rawStatus: rawStatus,
    totalCount: _nonNegativeInt(map['total_count']),
    addedCount: _nonNegativeInt(map['added_count']),
    modifiedCount: _nonNegativeInt(map['modified_count']),
    removedCount: _nonNegativeInt(map['removed_count']),
    unchangedCount: _nonNegativeInt(map['unchanged_count']),
    failedCount: _nonNegativeInt(map['failed_count']),
    skippedCount: _nonNegativeInt(map['skipped_count']),
    overwrittenCount: _nonNegativeInt(map['overwritten_count']),
    excludedCount: _nonNegativeInt(map['excluded_count']),
    excludedTruncated: _asBool(map['excluded_truncated'], fallback: false),
    error: _asNullableTrimmed(map['error']),
    phase: _asNullableTrimmed(map['phase']),
    rawMap: Map<String, dynamic>.unmodifiable(map),
  );
}

/// Parses one `RunRecord` JSON object.
ShareSyncRun parseShareSyncRunJson(String raw) {
  try {
    return _mapRun(_decodeObject(raw, '分享同步运行记录'));
  } on CoreException {
    rethrow;
  } catch (error) {
    throw _invalidJson('解析分享同步运行记录失败：$error');
  }
}

List<ShareSyncRun> parseShareSyncRunListJson(String raw) {
  final List<dynamic> decoded = _decodeList(raw, '分享同步运行历史');
  try {
    final List<ShareSyncRun> result = <ShareSyncRun>[];
    for (final Object? item in decoded) {
      if (item is! Map) {
        throw _invalidJson('解析分享同步运行历史失败：数组元素必须是对象');
      }
      result.add(_mapRun(Map<String, dynamic>.from(item)));
    }
    return List<ShareSyncRun>.unmodifiable(result);
  } on CoreException {
    rethrow;
  } catch (error) {
    throw _invalidJson('解析分享同步运行历史失败：$error');
  }
}

ShareSyncRunItem _mapRunItem(Map<String, dynamic> map) {
  final String rawAction = _asString(map['action']).trim();
  final String rawStatus = _asString(map['status']).trim();
  return ShareSyncRunItem(
    id: _nonNegativeInt(map['id']),
    path: _asString(map['path']),
    action: ShareSyncAction.fromWire(rawAction),
    rawAction: rawAction,
    target: _asString(map['target']),
    status: ShareSyncItemStatus.fromWire(rawStatus),
    rawStatus: rawStatus,
    transferTaskId: _asNullableTrimmed(map['transfer_task_id']),
    downloadTaskId: _asNullableTrimmed(map['download_task_id']),
    versionedOldPath: _asNullableTrimmed(map['versioned_old_path']),
    error: _asNullableTrimmed(map['error']),
    reason: _asNullableTrimmed(map['reason']),
    rawMap: Map<String, dynamic>.unmodifiable(map),
  );
}

List<ShareSyncRunItem> _parseItems(Object? raw, String label) {
  if (raw == null) return const <ShareSyncRunItem>[];
  if (raw is! List) {
    throw _invalidJson('解析$label失败：items 字段不是数组');
  }
  final List<ShareSyncRunItem> items = <ShareSyncRunItem>[];
  for (final Object? item in raw) {
    if (item is! Map) {
      throw _invalidJson('解析$label失败：明细条目必须是对象');
    }
    items.add(_mapRunItem(Map<String, dynamic>.from(item)));
  }
  return List<ShareSyncRunItem>.unmodifiable(items);
}

Map<String, int> _parseCountMap(Object? raw) {
  if (raw is! Map) return const <String, int>{};
  final Map<String, int> result = <String, int>{};
  raw.forEach((Object? key, Object? value) {
    final String name = key.toString();
    if (name.isEmpty) return;
    result[name] = _nonNegativeInt(value);
  });
  return Map<String, int>.unmodifiable(result);
}

ShareSyncRunFacets _parseFacets(Object? raw) {
  final Map<String, dynamic> map = _asMap(raw);
  return ShareSyncRunFacets(
    statusCounts: _parseCountMap(map['status_counts']),
    actionCounts: _parseCountMap(map['action_counts']),
  );
}

/// Parses `RunDetailDto`. Core serializes `RunRecord` flattened at top level
/// (`id/started_at/status/...` + `items/item_total_count/...`); a nested `run`
/// object is also accepted for forward/backward compatibility.
ShareSyncRunDetail parseShareSyncRunDetailJson(String raw) {
  try {
    final Map<String, dynamic> map = _decodeObject(raw, '分享同步运行详情');
    final Map<String, dynamic> runMap = map['run'] is Map
        ? Map<String, dynamic>.from(map['run'] as Map)
        : map;
    final List<ShareSyncRunItem> items = _parseItems(map['items'], '分享同步运行详情');
    final Object? rawFacets = map['item_facets'] ?? map['facets'];
    final int total = map.containsKey('item_total_count')
        ? _nonNegativeInt(map['item_total_count'])
        : items.length;
    final int page = _nonNegativeInt(map['item_page'], fallback: 1);
    final int pageSize = _nonNegativeInt(map['item_page_size'], fallback: 10);
    return ShareSyncRunDetail(
      run: _mapRun(runMap),
      items: items,
      itemTotalCount: total < items.length ? items.length : total,
      itemPage: page < 1 ? 1 : page,
      itemPageSize: pageSize < 1 ? 10 : pageSize,
      facets: _parseFacets(rawFacets),
    );
  } on CoreException {
    rethrow;
  } catch (error) {
    throw _invalidJson('解析分享同步运行详情失败：$error');
  }
}

/// Parses `RunItemsPageDto` (`{items,total,page,page_size,facets}`).
ShareSyncRunItemsPage parseShareSyncRunItemsPageJson(String raw) {
  try {
    final Map<String, dynamic> map = _decodeObject(raw, '分享同步运行明细');
    final List<ShareSyncRunItem> items = _parseItems(map['items'], '分享同步运行明细');
    final int total = map.containsKey('total')
        ? _nonNegativeInt(map['total'])
        : items.length;
    final int page = _nonNegativeInt(map['page'], fallback: 1);
    final int pageSize = _nonNegativeInt(map['page_size'], fallback: 10);
    return ShareSyncRunItemsPage(
      items: items,
      total: total < items.length ? items.length : total,
      page: page < 1 ? 1 : page,
      pageSize: pageSize < 1 ? 10 : pageSize,
      facets: _parseFacets(map['facets']),
    );
  } on CoreException {
    rethrow;
  } catch (error) {
    throw _invalidJson('解析分享同步运行明细失败：$error');
  }
}

ShareSyncSubtask _mapSubtask(Map<String, dynamic> map) {
  final double rawProgress = _nonNegativeDouble(map['progress']);
  return ShareSyncSubtask(
    taskId: _asString(map['task_id']).trim(),
    name: _asString(map['name']),
    kind: _asString(map['kind']).trim(),
    status: _asString(map['status']).trim(),
    downloaded: _nonNegativeInt(map['downloaded']),
    total: _nonNegativeInt(map['total']),
    progress: rawProgress > 100 ? 100 : rawProgress,
    speed: _nonNegativeInt(map['speed']),
    etaSeconds: _nonNegativeIntOrNull(map['eta_seconds']),
    parentTaskId: _asNullableTrimmed(map['parent_task_id']),
    ownerUid: _nonNegativeInt(map['owner_uid']),
  );
}

List<ShareSyncSubtask> parseShareSyncSubtaskListJson(String raw) {
  final List<dynamic> decoded = _decodeList(raw, '分享同步活动子任务');
  try {
    final List<ShareSyncSubtask> result = <ShareSyncSubtask>[];
    for (final Object? item in decoded) {
      if (item is! Map) {
        throw _invalidJson('解析分享同步活动子任务失败：数组元素必须是对象');
      }
      result.add(_mapSubtask(Map<String, dynamic>.from(item)));
    }
    return List<ShareSyncSubtask>.unmodifiable(result);
  } on CoreException {
    rethrow;
  } catch (error) {
    throw _invalidJson('解析分享同步活动子任务失败：$error');
  }
}

ShareSyncDeleteResult parseShareSyncDeleteResultJson(String raw) {
  final Map<String, dynamic> map = _decodeObject(raw, '删除分享同步订阅结果');
  return ShareSyncDeleteResult(deleted: _asString(map['deleted']).trim());
}

ShareSyncResumeResult parseShareSyncResumeResultJson(String raw) {
  final Map<String, dynamic> map = _decodeObject(raw, '恢复分享同步订阅结果');
  return ShareSyncResumeResult(
    subscriptionId: _asString(map['subscription_id']).trim(),
    resumed: _asBool(map['resumed'], fallback: false),
  );
}

ShareSyncTriggerResult parseShareSyncTriggerResultJson(String raw) {
  final Map<String, dynamic> map = _decodeObject(raw, '触发分享同步结果');
  return ShareSyncTriggerResult(
    subscriptionId: _asString(map['subscription_id']).trim(),
    triggered: _asBool(map['triggered'], fallback: false),
    runId: _asNullableTrimmed(map['run_id']),
    resumedExisting: _asBool(map['resumed_existing'], fallback: false),
    pendingResume: _asBool(map['pending_resume'], fallback: false),
  );
}

ShareSyncCancelResult parseShareSyncCancelResultJson(String raw) {
  final Map<String, dynamic> map = _decodeObject(raw, '取消分享同步扫描结果');
  return ShareSyncCancelResult(
    subscriptionId: _asString(map['subscription_id']).trim(),
    runId: _asString(map['run_id']).trim(),
    cancelled: _asBool(map['cancelled'], fallback: false),
  );
}

ShareSyncCronPreview parseShareSyncCronPreviewJson(String raw) {
  final Map<String, dynamic> map = _decodeObject(raw, 'Cron 预览结果');
  return ShareSyncCronPreview(
    valid: _asBool(map['valid'], fallback: false),
    description: _asNullableTrimmed(map['description']),
    error: _asNullableTrimmed(map['error']),
    nextRuns: _stringList(map['next_runs']),
    utcOffsetMinutes: _asNullableInt(map['utc_offset_minutes']) ?? 0,
  );
}

// -----------------------------------------------------------------------------
// Repository
// -----------------------------------------------------------------------------

/// Real share-sync repository. Every call goes through [guardFfi], preserving
/// Core business error code/message/retryable. JSON decode/shape failures are
/// wrapped as [CoreException(code: 'share_sync_invalid')]. Local request
/// validation (missing name/link/target, invalid paths, unknown strategy,
/// poll interval < 600s, invalid pagination) throws `invalid_argument` before
/// calling FFI.
class FfiShareSyncRepository implements ShareSyncRepository {
  FfiShareSyncRepository({FfiShareSyncApi? api})
    : _api = api ?? const FfiShareSyncApi();

  final FfiShareSyncApi _api;

  String _requiredId(String raw, String label) {
    final String id = raw.trim();
    if (id.isEmpty) throw _invalidArgument('$label不能为空');
    return id;
  }

  void _validatePaging(int page, int pageSize) {
    if (page < 1) throw _invalidArgument('分页页码必须大于等于 1');
    if (pageSize < 1) throw _invalidArgument('每页数量必须大于等于 1');
  }

  Map<String, dynamic> _targetToMap(ShareSyncTarget target) {
    const Set<String> knownKeys = <String>{
      'kind',
      'remote_path',
      'local_path',
      'save_fs_id',
      'account_uid',
      'conflict_strategy',
      'mode',
      'download_uid',
      'use_default_download_account',
    };
    Map<String, dynamic> baseMap() => <String, dynamic>{
      for (final MapEntry<String, dynamic> entry in target.rawMap.entries)
        if (!knownKeys.contains(entry.key)) entry.key: entry.value,
    };
    switch (target.kind) {
      case ShareSyncTargetKind.netdisk:
        final String remote = target.remotePath.trim();
        if (remote.isEmpty) throw _invalidArgument('网盘目标路径不能为空');
        if (!remote.startsWith('/')) {
          throw _invalidArgument('网盘目标路径必须以 / 开头');
        }
        final Map<String, dynamic> map = baseMap()
          ..addAll(<String, dynamic>{
          'kind': 'netdisk',
          'remote_path': remote,
          });
        if (target.saveFsId > 0) map['save_fs_id'] = target.saveFsId;
        final String? override = target.conflictStrategyRaw?.trim();
        if (override != null && override.isNotEmpty) {
          map['conflict_strategy'] = override;
        }
        if (target.accountUid != null && target.accountUid! > 0) {
          map['account_uid'] = target.accountUid;
        }
        return map;
      case ShareSyncTargetKind.local:
        final String local = target.localPath.trim();
        if (local.isEmpty) throw _invalidArgument('本地目标路径不能为空');
        if (!RegExp(r'^(/|[A-Za-z]:[\\/]|\\\\)').hasMatch(local)) {
          throw _invalidArgument('本地目标路径必须为绝对路径（以 / 或盘符开头）');
        }
        final Map<String, dynamic> map = baseMap()
          ..addAll(<String, dynamic>{
          'kind': 'local',
          'local_path': local,
          });
        if (target.mode == ShareSyncLocalMode.transferAndDownload) {
          map['mode'] = 'transfer_and_download';
        } else if (target.mode == ShareSyncLocalMode.unknown &&
            target.rawMode.trim().isNotEmpty &&
            target.rawMode.trim() != 'share_direct') {
          map['mode'] = target.rawMode.trim();
        }
        if (target.downloadUid != null && target.downloadUid! > 0) {
          map['download_uid'] = target.downloadUid;
        }
        if (target.useDefaultDownloadAccount) {
          map['use_default_download_account'] = true;
        }
        final String? override = target.conflictStrategyRaw?.trim();
        if (override != null && override.isNotEmpty) {
          map['conflict_strategy'] = override;
        }
        return map;
      case ShareSyncTargetKind.unknown:
        throw _invalidArgument('不支持的同步目标类型');
    }
  }

  Map<String, dynamic> _pollToMap(ShareSyncPollConfig poll) {
    const Set<String> knownKeys = <String>{
      'enabled',
      'mode',
      'interval_secs',
      'schedule_hour',
      'schedule_minute',
      'cron_expr',
    };
    final String mode = poll.mode == ShareSyncPollMode.unknown
        ? poll.rawMode
        : poll.mode.wireValue;
    final int intervalSecs = poll.intervalSecs;
    if (poll.mode == ShareSyncPollMode.interval &&
        intervalSecs < 600) {
      throw _invalidArgument('轮询间隔不能小于 600 秒');
    }
    if (poll.mode == ShareSyncPollMode.scheduled) {
      final int? hour = poll.scheduleHour;
      if (hour != null && (hour < 0 || hour > 23)) {
        throw _invalidArgument('schedule_hour 必须在 0-23');
      }
      final int? minute = poll.scheduleMinute;
      if (minute != null && (minute < 0 || minute > 59)) {
        throw _invalidArgument('schedule_minute 必须在 0-59');
      }
    }
    final String? cronExpr = poll.cronExpr?.trim();
    if (poll.mode == ShareSyncPollMode.cron &&
        (cronExpr == null || cronExpr.isEmpty)) {
      throw _invalidArgument('Cron 模式下必须填写 cron 表达式');
    }
    final Map<String, dynamic> map = <String, dynamic>{
      for (final MapEntry<String, dynamic> entry in poll.rawMap.entries)
        if (!knownKeys.contains(entry.key)) entry.key: entry.value,
      'enabled': poll.enabled,
      'mode': mode,
      'interval_secs': intervalSecs,
    };
    if (poll.scheduleHour != null) map['schedule_hour'] = poll.scheduleHour;
    if (poll.scheduleMinute != null) {
      map['schedule_minute'] = poll.scheduleMinute;
    }
    if (cronExpr != null && cronExpr.isNotEmpty) map['cron_expr'] = cronExpr;
    return map;
  }

  void _putCreateFilter(
    Map<String, dynamic> request,
    String field,
    List<String>? values,
  ) {
    // Creation omits empty rules so Core defaults apply; non-empty rules are
    // sent verbatim (already normalized by the UI draft, never rewritten here
    // to preserve regex/path semantics).
    if (values == null || values.isEmpty) return;
    request[field] = List<String>.of(values);
  }

  void _putPatchFilter(
    Map<String, dynamic> request,
    String field,
    List<String>? values,
  ) {
    // A null list means "not edited, preserve Core"; an explicit empty list is
    // an intentional clear and must be sent as [].
    if (values == null) return;
    request[field] = List<String>.of(values);
  }

  String? _normalizePassword(String? raw) {
    if (raw == null) return null;
    final String trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  @override
  Future<List<ShareSyncSubscription>> listSubscriptions() async {
    final String raw = await guardFfi(() => _api.listSubscriptions());
    return parseShareSyncSubscriptionListJson(raw);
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
    final String normalizedName = name.trim();
    if (normalizedName.isEmpty) throw _invalidArgument('订阅名称不能为空');
    final String normalizedUrl = shareUrl.trim();
    if (normalizedUrl.isEmpty) throw _invalidArgument('分享链接不能为空');
    if (!conflictStrategy.isKnown) throw _invalidArgument('不支持的冲突策略');
    if (pollIntervalSecs != null && pollIntervalSecs < 600) {
      throw _invalidArgument('轮询间隔不能小于 600 秒');
    }
    final String? normalizedPassword = _normalizePassword(password);
    final Map<String, dynamic> request = <String, dynamic>{
      'name': normalizedName,
      'share_url': normalizedUrl,
    };
    if (normalizedPassword != null) request['password'] = normalizedPassword;
    request['targets'] = <Map<String, dynamic>>[_targetToMap(target)];
    request['conflict_strategy'] = conflictStrategy.wireValue;
    request['delete_missing'] = deleteMissing;
    _putCreateFilter(request, 'include_paths', includePaths);
    _putCreateFilter(request, 'include_patterns', includePatterns);
    _putCreateFilter(request, 'include_regex_patterns', includeRegexPatterns);
    _putCreateFilter(request, 'exclude_patterns', excludePatterns);
    _putCreateFilter(request, 'exclude_regex_patterns', excludeRegexPatterns);
    _putCreateFilter(request, 'exclude_paths', excludePaths);
    if (pollConfig != null) {
      request['poll_config'] = _pollToMap(pollConfig);
    } else if (pollIntervalSecs != null) {
      request['poll_config'] = <String, dynamic>{
        'enabled': true,
        'mode': 'interval',
        'interval_secs': pollIntervalSecs,
      };
    }
    final String raw = await guardFfi(
      () => _api.createSubscription(requestJson: jsonEncode(request)),
    );
    return parseShareSyncSubscriptionJson(raw);
  }

  @override
  Future<ShareSyncSubscription> updateSubscription(
    String id,
    ShareSyncSubscriptionPatch patch,
  ) async {
    final String subscriptionId = _requiredId(id, '分享同步订阅标识');
    final Map<String, dynamic> request = <String, dynamic>{};
    if (patch.name != null) {
      final String name = patch.name!.trim();
      if (name.isEmpty) throw _invalidArgument('订阅名称不能为空');
      request['name'] = name;
    }
    if (patch.shareUrl != null) {
      final String url = patch.shareUrl!.trim();
      if (url.isEmpty) throw _invalidArgument('分享链接不能为空');
      request['share_url'] = url;
    }
    if (patch.clearPassword) {
      request['password'] = null;
    } else if (patch.password != null) {
      request['password'] = _normalizePassword(patch.password);
    }
    if (patch.targets != null) {
      if (patch.targets!.isEmpty) {
        throw _invalidArgument('至少需要一个同步目标');
      }
      request['targets'] = patch.targets!
          .map(_targetToMap)
          .toList(growable: false);
    }
    if (patch.conflictStrategy != null) {
      if (!patch.conflictStrategy!.isKnown) {
        throw _invalidArgument('不支持的冲突策略');
      }
      request['conflict_strategy'] = patch.conflictStrategy!.wireValue;
    }
    if (patch.deleteMissing != null) {
      request['delete_missing'] = patch.deleteMissing;
    }
    _putPatchFilter(request, 'include_paths', patch.includePaths);
    _putPatchFilter(request, 'include_patterns', patch.includePatterns);
    _putPatchFilter(
      request,
      'include_regex_patterns',
      patch.includeRegexPatterns,
    );
    _putPatchFilter(request, 'exclude_patterns', patch.excludePatterns);
    _putPatchFilter(
      request,
      'exclude_regex_patterns',
      patch.excludeRegexPatterns,
    );
    _putPatchFilter(request, 'exclude_paths', patch.excludePaths);
    if (patch.pollConfig != null) {
      request['poll_config'] = _pollToMap(patch.pollConfig!);
    }
    if (patch.enabled != null) request['enabled'] = patch.enabled;
    if (request.isEmpty) throw _invalidArgument('没有需要更新的字段');
    final String raw = await guardFfi(
      () => _api.updateSubscription(
        id: subscriptionId,
        requestJson: jsonEncode(request),
      ),
    );
    return parseShareSyncSubscriptionJson(raw);
  }

  @override
  Future<bool> setEnabled(String id, bool enabled) async {
    final String subscriptionId = _requiredId(id, '分享同步订阅标识');
    return guardFfi(
      () => _api.setEnabled(id: subscriptionId, enabled: enabled),
    );
  }

  @override
  Future<ShareSyncResumeResult> resume(String id) async {
    final String subscriptionId = _requiredId(id, '分享同步订阅标识');
    final String raw = await guardFfi(() => _api.resume(id: subscriptionId));
    return parseShareSyncResumeResultJson(raw);
  }

  @override
  Future<ShareSyncTriggerResult> trigger(String id) async {
    final String subscriptionId = _requiredId(id, '分享同步订阅标识');
    final String raw = await guardFfi(() => _api.trigger(id: subscriptionId));
    return parseShareSyncTriggerResultJson(raw);
  }

  @override
  Future<ShareSyncCancelResult> cancelScan(String id, {String? runId}) async {
    final String subscriptionId = _requiredId(id, '分享同步订阅标识');
    final String? normalizedRun = runId == null
        ? null
        : (runId.trim().isEmpty ? null : runId.trim());
    final String raw = await guardFfi(
      () => _api.cancelScan(id: subscriptionId, runId: normalizedRun),
    );
    return parseShareSyncCancelResultJson(raw);
  }

  @override
  Future<ShareSyncDeleteResult> deleteSubscription(String id) async {
    final String subscriptionId = _requiredId(id, '分享同步订阅标识');
    final String raw = await guardFfi(
      () => _api.deleteSubscription(id: subscriptionId),
    );
    return parseShareSyncDeleteResultJson(raw);
  }

  @override
  Future<List<ShareSyncRun>> listRuns(
    String id, {
    int page = 1,
    int pageSize = 10,
  }) async {
    final String subscriptionId = _requiredId(id, '分享同步订阅标识');
    _validatePaging(page, pageSize);
    final String raw = await guardFfi(
      () => _api.listRuns(id: subscriptionId, page: page, pageSize: pageSize),
    );
    return parseShareSyncRunListJson(raw);
  }

  String? _filterText(String? raw) {
    if (raw == null) return null;
    final String trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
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
    final String id = _requiredId(runId, '分享同步运行记录标识');
    _validatePaging(page, pageSize);
    final String raw = await guardFfi(
      () => _api.getRun(
        id: id,
        page: page,
        pageSize: pageSize,
        status: _filterText(status),
        action: _filterText(action),
        q: _filterText(q),
      ),
    );
    return parseShareSyncRunDetailJson(raw);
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
    final String id = _requiredId(runId, '分享同步运行记录标识');
    _validatePaging(page, pageSize);
    final String raw = await guardFfi(
      () => _api.listRunItems(
        id: id,
        page: page,
        pageSize: pageSize,
        status: _filterText(status),
        action: _filterText(action),
        q: _filterText(q),
      ),
    );
    return parseShareSyncRunItemsPageJson(raw);
  }

  @override
  Future<List<ShareSyncSubtask>> listSubtasks(String id) async {
    final String subscriptionId = _requiredId(id, '分享同步订阅标识');
    final String raw = await guardFfi(
      () => _api.listSubtasks(id: subscriptionId),
    );
    return parseShareSyncSubtaskListJson(raw);
  }

  @override
  Future<ShareSyncCronPreview> previewCron(String expr, {int? count}) async {
    final String normalizedExpr = expr.trim();
    final String raw = await guardFfi(
      () => _api.previewCron(expr: normalizedExpr, count: count),
    );
    return parseShareSyncCronPreviewJson(raw);
  }
}
