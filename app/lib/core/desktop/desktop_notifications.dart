import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../data/core_events.dart';
import '../../data/models.dart';

/// Maximum length of the optional task/file name embedded in the body.
const int kDesktopNotificationMaxNameLength = 80;

/// Maximum length of an error message embedded in the body.
const int kDesktopNotificationMaxErrorLength = 160;

/// Hard upper bound for the whole notification body (in UTF-16 code units).
const int kDesktopNotificationMaxBodyLength = 200;

/// Short-window de-duplication for terminal events (the same completion /
/// failure can be re-delivered after a reconnect or with a new sequence).
const Duration kDesktopNotificationDedupeWindow = Duration(minutes: 2);

/// Capacity bound for the sequence and key caches of the deduplicator.
const int kDesktopNotificationDedupeCapacity = 512;

/// Fallback title text used when an error event carries no message.
const String kDesktopNotificationUnknownError = '未知错误';

/// Immutable, platform-independent notification payload built from one
/// terminal [CoreEvent].
@immutable
class DesktopNotification {
  const DesktopNotification({
    required this.title,
    required this.body,
    required this.category,
    required this.eventType,
    required this.taskId,
  });

  final String title;
  final String body;
  final String category;
  final String eventType;
  final String taskId;

  @override
  bool operator ==(Object other) =>
      other is DesktopNotification &&
      other.title == title &&
      other.body == body &&
      other.category == category &&
      other.eventType == eventType &&
      other.taskId == taskId;

  @override
  int get hashCode => Object.hash(title, body, category, eventType, taskId);

  @override
  String toString() =>
      'DesktopNotification($category/$eventType, "$title", "$body")';
}

/// Pure terminal-event mapping used by desktop notifications.
///
/// Only *terminal* events become notifications. Progress, status changes,
/// pause/resume, deletions, per-item share-sync events and synthetic
/// heartbeat / lagged / resync signals always return `null`.
///
/// The real Rust `payload_json` is a `{category, event}` envelope whose inner
/// `event` carries the fields of the concrete event enum (see
/// `backend/src/server/events/types.rs` and the `ShareSyncEvent` in
/// `backend/src/share_sync/events.rs`). Mapping is keyed on the outer
/// category + event type, so unknown or malformed payloads never throw; they
/// simply fall back to the task id for the name and to a generic error.
class DesktopNotificationBuilder {
  const DesktopNotificationBuilder();

  /// Builds the localized notification for [event], or `null` when the event
  /// is not a user-visible terminal event.
  ///
  /// [resolvedName] is an optional display name looked up from loaded task
  /// snapshots (download/upload lists, transfer jobs). It takes precedence
  /// over names found in the payload and over the task-id fallback.
  DesktopNotification? build(CoreEvent event, {String? resolvedName}) {
    if (event.isHeartbeat || event.isLagged || event.isResync) return null;

    final String category = event.normalizedCategory;
    final String type = event.normalizedEventType;
    final Map<String, dynamic> payload = _payloadEvent(event.payloadJson);

    switch (category) {
      case 'download':
        // Auto-backup sub-downloads and folder-download child files are
        // aggregated by their own run/folder event; never toast them one by
        // one. This mirrors the server-side notification classifier.
        if (payload['is_backup'] == true) return null;
        if (_hasText(payload['group_id'])) return null;
        return _terminal(
          event,
          type,
          payload,
          resolvedName: resolvedName,
          successTitle: '下载完成',
          failureTitle: '下载失败',
        );
      case 'folder':
        return _terminal(
          event,
          type,
          payload,
          resolvedName: resolvedName,
          successTitle: '文件夹下载完成',
          failureTitle: '文件夹下载失败',
        );
      case 'upload':
        // Per-file backup uploads are represented by BackupEvent at run level.
        if (payload['is_backup'] == true) return null;
        return _terminal(
          event,
          type,
          payload,
          resolvedName: resolvedName,
          successTitle: '上传完成',
          failureTitle: '上传失败',
        );
      case 'backup':
        if (type == 'completed') {
          final int? successCount = _intField(payload, 'success_count');
          final int? failedCount = _intField(payload, 'failed_count');
          // A watch/poll run with no file activity at all is an empty round.
          // The Rust notification classifier suppresses it for the same
          // reason; only explicit zero counters trigger this rule.
          if (successCount == 0 && failedCount == 0) return null;
          final int? skippedCount = _intField(payload, 'skipped_count');
          final List<String> lines = <String>[
            _displayName(event, payload, resolvedName),
          ];
          if (successCount != null ||
              failedCount != null ||
              skippedCount != null) {
            lines.add(
              '成功 ${successCount ?? 0} 个，失败 ${failedCount ?? 0} 个，'
              '跳过 ${skippedCount ?? 0} 个',
            );
          }
          return _notification(event, title: '自动备份完成', lines: lines);
        }
        if (type == 'failed') {
          return _failure(
            event,
            payload,
            resolvedName: resolvedName,
            title: '自动备份失败',
          );
        }
        return null;
      case 'transfer':
        return _terminal(
          event,
          type,
          payload,
          resolvedName: resolvedName,
          successTitle: '转存完成',
          failureTitle: '转存失败',
        );
      case 'share_sync':
        // Only run-level terminal events: item_status_changed / item_progress
        // (even for failed/completed child items) must never toast.
        if (type == 'run_completed') {
          final List<String> lines = <String>[
            _displayName(event, payload, resolvedName),
          ];
          final String? detail = _shareSyncSummary(payload);
          if (detail != null) lines.add(detail);
          return _notification(event, title: '分享同步完成', lines: lines);
        }
        if (type == 'run_failed') {
          return _failure(
            event,
            payload,
            resolvedName: resolvedName,
            title: '分享同步失败',
          );
        }
        if (type == 'run_cancelled') {
          return _notification(
            event,
            title: '分享同步已取消',
            lines: <String>[
              _displayName(event, payload, resolvedName),
              '本次同步已取消',
            ],
          );
        }
        return null;
      default:
        return null;
    }
  }

  DesktopNotification? _terminal(
    CoreEvent event,
    String type,
    Map<String, dynamic> payload, {
    required String? resolvedName,
    required String successTitle,
    required String failureTitle,
  }) {
    if (type == 'completed') {
      return _notification(
        event,
        title: successTitle,
        lines: <String>[_displayName(event, payload, resolvedName)],
      );
    }
    if (type == 'failed') {
      return _failure(
        event,
        payload,
        resolvedName: resolvedName,
        title: failureTitle,
      );
    }
    return null;
  }

  DesktopNotification _failure(
    CoreEvent event,
    Map<String, dynamic> payload, {
    required String? resolvedName,
    required String title,
  }) {
    final String name = _displayName(event, payload, resolvedName);
    String raw = '';
    for (final String key in const <String>[
      'error',
      'error_message',
      'message',
    ]) {
      raw = _cleanText(payload[key]);
      if (raw.isNotEmpty) break;
    }
    final String error = raw.isEmpty
        ? kDesktopNotificationUnknownError
        : _truncate(raw, kDesktopNotificationMaxErrorLength);
    return _notification(
      event,
      title: title,
      lines: <String>[name, '错误：$error'],
    );
  }

  DesktopNotification _notification(
    CoreEvent event, {
    required String title,
    required List<String> lines,
  }) {
    return DesktopNotification(
      title: title,
      body: _truncate(lines.join('\n'), kDesktopNotificationMaxBodyLength),
      category: event.normalizedCategory,
      eventType: event.normalizedEventType,
      taskId: event.taskId,
    );
  }

  String? _shareSyncSummary(Map<String, dynamic> payload) {
    final List<String> parts = <String>[];
    final int? added = _intField(payload, 'added');
    final int? modified = _intField(payload, 'modified');
    final int? removed = _intField(payload, 'removed');
    final int? failed = _intField(payload, 'failed');
    if (added != null) parts.add('新增 $added 个');
    if (modified != null) parts.add('修改 $modified 个');
    if (removed != null) parts.add('删除 $removed 个');
    if (failed != null && failed > 0) parts.add('失败 $failed 个');
    return parts.isEmpty ? null : parts.join('，');
  }

  String _displayName(
    CoreEvent event,
    Map<String, dynamic> payload,
    String? resolvedName,
  ) {
    String candidate = _cleanText(resolvedName);
    if (candidate.isEmpty) {
      for (final String key in const <String>[
        'fileName',
        'file_name',
        'name',
        'config_name',
        'subscription_name',
        'subscriptionName',
        'original_filename',
        'remote_path',
        'remotePath',
        'local_path',
        'localPath',
        'path',
      ]) {
        candidate = _cleanText(payload[key]);
        if (candidate.isNotEmpty) break;
      }
    }
    if (candidate.isEmpty) {
      String id = _cleanText(event.taskId);
      if (id.isEmpty) {
        for (final String key in const <String>[
          'task_id',
          'folder_id',
          'subscription_id',
          'run_id',
        ]) {
          id = _cleanText(payload[key]);
          if (id.isNotEmpty) break;
        }
      }
      if (id.isEmpty) return '任务';
      final String short = id.length > 8 ? id.substring(0, 8) : id;
      return '任务 $short';
    }
    return _truncate(candidate, kDesktopNotificationMaxNameLength);
  }
}

/// Top-level convenience wrapper around [DesktopNotificationBuilder].
DesktopNotification? buildDesktopNotification(
  CoreEvent event, {
  String? resolvedName,
}) {
  return const DesktopNotificationBuilder().build(
    event,
    resolvedName: resolvedName,
  );
}

/// Resolves a display name for [event] from the already-loaded task snapshots.
///
/// Terminal download/folder/upload/transfer events from Core do not contain a
/// file name (only ids, counts and error strings), so the app passes the
/// current list snapshots here. Pure so it can be unit-tested without
/// providers; unknown categories or missing ids return `null` and let the
/// builder fall back to the task id.
String? resolveDesktopNotificationName(
  CoreEvent event, {
  List<TransferTask> downloads = const <TransferTask>[],
  List<TransferTask> uploads = const <TransferTask>[],
  List<TransferJob> jobs = const <TransferJob>[],
}) {
  final String id = event.taskId.trim();
  if (id.isEmpty) return null;
  switch (event.normalizedCategory) {
    case 'download':
    case 'folder':
      for (final TransferTask task in downloads) {
        if (task.id == id) {
          final String name = task.name.trim();
          return name.isEmpty ? null : name;
        }
      }
      return null;
    case 'upload':
      for (final TransferTask task in uploads) {
        if (task.id == id) {
          final String name = task.name.trim();
          return name.isEmpty ? null : name;
        }
      }
      return null;
    case 'transfer':
      for (final TransferJob job in jobs) {
        if (job.id == id) {
          final String name = job.displayName.trim();
          return name.isEmpty ? null : name;
        }
      }
      return null;
    default:
      return null;
  }
}

/// Short-window / last-N de-duplication for desktop notifications.
///
/// * A positive [CoreEvent.seq] is remembered for the lifetime of the cache
///   (bounded to [maxEntries]); replaying the same sequence is always ignored.
/// * Independently, `category|taskId|eventType` is remembered for [window] so
///   a reconnect that re-delivers the same completion with a new sequence
///   still produces only one toast. A different task or event type is not
///   suppressed.
class DesktopNotificationDeduplicator {
  DesktopNotificationDeduplicator({
    this.window = kDesktopNotificationDedupeWindow,
    this.maxEntries = kDesktopNotificationDedupeCapacity,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final Duration window;
  final int maxEntries;
  final DateTime Function() _now;
  final LinkedHashSet<int> _recentSeqs = LinkedHashSet<int>();
  final Map<String, DateTime> _recentKeys = <String, DateTime>{};

  /// Returns `true` when this terminal event should notify and records it;
  /// returns `false` for a duplicate sequence or a recent duplicate key.
  bool shouldNotify(CoreEvent event) {
    final DateTime current = _now();
    _recentKeys.removeWhere(
      (String _, DateTime seen) => current.difference(seen) >= window,
    );
    if (event.seq > 0 && _recentSeqs.contains(event.seq)) return false;
    final String key =
        '${event.normalizedCategory}|${event.taskId.trim()}|'
        '${event.normalizedEventType}';
    if (_recentKeys.containsKey(key)) return false;

    if (event.seq > 0) {
      _recentSeqs.add(event.seq);
      while (_recentSeqs.length > maxEntries) {
        _recentSeqs.remove(_recentSeqs.first);
      }
    }
    _recentKeys[key] = current;
    while (_recentKeys.length > maxEntries) {
      _recentKeys.remove(_recentKeys.keys.first);
    }
    return true;
  }

  /// Forgets every remembered sequence/key (used by tests; production keeps
  /// the window across preference toggles within one controller).
  void reset() {
    _recentSeqs.clear();
    _recentKeys.clear();
  }
}

/// Boundary for showing a desktop (Windows Toast) notification.
///
/// Implementations must complete normally when the notification is accepted
/// and may throw on failure; [DesktopNotificationController] catches and logs
/// every error so a missing/failed notification never affects the UI or a
/// transfer.
abstract interface class DesktopNotificationPlatform {
  /// Shows one notification. The real Windows implementation lazily performs
  /// `LocalNotifier.setup(appName: 'BaiduPCS')` once before the first show.
  Future<void> show({required String title, required String body});
}

/// Resolves an optional display name for a terminal event. Must be synchronous
/// and non-blocking; [DesktopNotificationController] treats a missing name or
/// an exception as "no resolved name" and falls back to the task id.
typedef DesktopNotificationNameResolver = String? Function(CoreEvent event);

/// Log sink for non-fatal notification errors.
typedef DesktopNotificationLog = void Function(String message);

/// Subscribes to the shared Core event stream, maps terminal events through
/// [DesktopNotificationBuilder], de-duplicates them and delivers them one at
/// a time to the injected [DesktopNotificationPlatform].
///
/// * Only [enabled] notifications are delivered; [setEnabled] takes effect
///   immediately, including for events still queued behind an in-flight show.
/// * Platform errors (setup or show) are swallowed and logged once until a
///   later successful show, so a broken toast stack never crashes or spams.
/// * [dispose] cancels the stream subscription and drops queued events.
class DesktopNotificationController {
  DesktopNotificationController({
    required DesktopNotificationPlatform notificationPlatform,
    required Stream<CoreEvent> events,
    DesktopNotificationBuilder eventBuilder =
        const DesktopNotificationBuilder(),
    DesktopNotificationNameResolver? resolvedNameResolver,
    DesktopNotificationDeduplicator? deduplicator,
    bool startEnabled = true,
    DesktopNotificationLog? onLog,
  }) : _platform = notificationPlatform,
       _builder = eventBuilder,
       _nameResolver = resolvedNameResolver,
       _dedupe = deduplicator ?? DesktopNotificationDeduplicator(),
       _enabled = startEnabled,
       _log = onLog ?? _defaultLog {
    _subscription = events.listen(
      _handleEvent,
      onError: (Object error, StackTrace _) {
        _logOnce('desktop notification event stream error: $error');
      },
    );
  }

  final DesktopNotificationPlatform _platform;
  final DesktopNotificationBuilder _builder;
  final DesktopNotificationNameResolver? _nameResolver;
  final DesktopNotificationDeduplicator _dedupe;
  final DesktopNotificationLog _log;

  late final StreamSubscription<CoreEvent> _subscription;
  Future<void> _chain = Future<void>.value();
  bool _enabled;
  bool _disposed = false;
  bool _errorLogged = false;

  bool get isEnabled => _enabled;
  bool get isDisposed => _disposed;

  static void _defaultLog(String message) =>
      debugPrint('[notifications] $message');

  /// Enables/disables future deliveries. Pending notifications check this
  /// flag again right before calling the platform, so turning the setting off
  /// stops them immediately; turning it back on lets later events through.
  void setEnabled(bool enabled) {
    if (_disposed || _enabled == enabled) return;
    _enabled = enabled;
  }

  void _handleEvent(CoreEvent event) {
    if (_disposed || !_enabled) return;
    if (event.isHeartbeat || event.isLagged || event.isResync) return;

    String? resolvedName;
    final DesktopNotificationNameResolver? resolver = _nameResolver;
    if (resolver != null) {
      try {
        resolvedName = resolver(event);
      } catch (_) {
        // Name lookup is best-effort only; fall back to the task id.
        resolvedName = null;
      }
    }
    final DesktopNotification? notification = _builder.build(
      event,
      resolvedName: resolvedName,
    );
    if (notification == null) return;
    if (!_dedupe.shouldNotify(event)) return;

    // `_deliver` catches all platform errors, so the chain never rejects and
    // notifications preserve event order even when a show call is slow.
    _chain = _chain.then((_) => _deliver(notification));
  }

  Future<void> _deliver(DesktopNotification notification) async {
    if (_disposed || !_enabled) return;
    try {
      await _platform.show(title: notification.title, body: notification.body);
      _errorLogged = false;
    } catch (error) {
      _logOnce('failed to show desktop notification: $error');
    }
  }

  void _logOnce(String message) {
    if (_errorLogged) return;
    _errorLogged = true;
    _log(message);
  }

  /// Cancels the event subscription and drops any queued deliveries. An
  /// already in-flight `show` may finish, but no further notification is sent
  /// after this returns. Synchronous so Riverpod `onDispose` can call it
  /// directly; the cancellation future is fire-and-forget.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(
      _subscription.cancel().then<void>((_) {}, onError: (Object _) {}),
    );
  }
}

String _cleanText(Object? value) {
  if (value is! String) return '';
  return value.replaceAll(RegExp(r'\s+'), ' ').trim();
}

bool _hasText(Object? value) => _cleanText(value).isNotEmpty;

int? _intField(Map<String, dynamic> payload, String key) {
  final Object? value = payload[key];
  if (value is int) return value;
  if (value is num && value.isFinite) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}

String _truncate(String value, int maxLength) {
  if (value.length <= maxLength) return value;
  if (maxLength <= 1) return value.isEmpty ? '' : '…';
  return '${value.substring(0, maxLength - 1)}…';
}

/// Decodes the inner `event` object of the `{category, event}` payload, or the
/// whole object when it is already a flat map. Malformed/absent payloads are
/// treated as empty so the terminal mapping still works with safe fallbacks.
Map<String, dynamic> _payloadEvent(String raw) {
  final String trimmed = raw.trim();
  if (trimmed.isEmpty) return const <String, dynamic>{};
  try {
    final Object? decoded = jsonDecode(trimmed);
    if (decoded is! Map) return const <String, dynamic>{};
    final Object? inner = decoded['event'];
    if (inner is Map) {
      return <String, dynamic>{
        for (final MapEntry<Object?, Object?> entry in inner.entries)
          if (entry.key is String) entry.key! as String: entry.value,
      };
    }
    return <String, dynamic>{
      for (final MapEntry<Object?, Object?> entry in decoded.entries)
        if (entry.key is String) entry.key! as String: entry.value,
    };
  } catch (_) {
    return const <String, dynamic>{};
  }
}
