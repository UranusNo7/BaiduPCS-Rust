/// DTOs shared between the UI and the repository layer.
///
/// These shapes intentionally mirror the coarse-grained Core use cases that
/// the Rust engine will expose over FFI. Field names use Dart conventions;
/// the FFI adapter is responsible for mapping generated FRB types.
library;

import 'dart:convert';
import 'dart:typed_data';

/// Error surfaced by a repository. The FFI adapter will map `CoreError` onto
/// this type, keeping [code] stable and [message] ready for display.
class CoreException implements Exception {
  const CoreException({
    required this.code,
    required this.message,
    this.retryable = true,
    this.details,
  });

  final String code;
  final String message;
  final bool retryable;
  /// Optional bridge diagnostics (for example `status_code=<Core code>`).
  /// Never required for display; UI shows [message].
  final String? details;

  @override
  String toString() => 'CoreException($code): $message';
}

/// Host ability to reveal a local file/folder in the system file manager.
/// Mirrors Core's `OpenFolderCapabilityDto`; [reason] is Core's diagnostic
/// text when the host has no supported desktop file manager (Android,
/// headless Linux, containers, ...). It is not shown as a page error.
class OpenFolderCapability {
  const OpenFolderCapability({this.supported = false, this.reason});

  final bool supported;
  final String? reason;
}

// -----------------------------------------------------------------------------
// Core lifecycle
// -----------------------------------------------------------------------------

enum CoreConnectionState { initializing, connected, error }

/// Abstract health of the local Rust Core. It is deliberately independent of
/// account/login state so the shell can show it before anything else loads.
class CoreStatus {
  const CoreStatus({required this.state, this.version, this.message});

  final CoreConnectionState state;
  final String? version;
  final String? message;

  static const CoreStatus initializing = CoreStatus(
    state: CoreConnectionState.initializing,
  );

  bool get isConnected => state == CoreConnectionState.connected;

  @override
  bool operator ==(Object other) =>
      other is CoreStatus &&
      other.state == state &&
      other.version == version &&
      other.message == message;

  @override
  int get hashCode => Object.hash(state, version, message);
}

// -----------------------------------------------------------------------------
// Files
// -----------------------------------------------------------------------------

enum FileKind {
  folder,
  pdf,
  document,
  presentation,
  spreadsheet,
  image,
  video,
  audio,
  archive,
  other,
}

class FileEntry {
  const FileEntry({
    required this.id,
    required this.name,
    required this.kind,
    required this.size,
    required this.modifiedAt,
      required this.parentId,
      required this.path,
      required this.location,
      this.fsId = 0,
  });

  final String id;
  final String name;
  final FileKind kind;

  /// Bytes. Zero for folders.
  final int size;
  final DateTime modifiedAt;
  final String parentId;

  /// Full remote path, e.g. `/我的资源/设计稿/品牌视觉规范.fig`.
  final String path;

    /// Directory that contains this entry, e.g. `/我的资源/设计稿`.
    final String location;

    /// Numeric Core `fs_id` of this entry (0 when unknown/legacy test data).
    /// Real files repositories fill it from the Core DTO; folder targets can
    /// then be selected with their exact `fs_id`.
    final int fsId;

    bool get isFolder => kind == FileKind.folder;
}

/// User-facing conflict policy for cloud-internal copy/move operations.
///
/// Maps directly to Core's `ondup` parameter:
/// - [keepBoth] -> `newcopy` (auto-rename the incoming item)
/// - [skipExisting] -> `fail` (leave conflicting target items untouched)
/// - [overwrite] -> `overwrite` (replace conflicting target items)
enum CloudFileConflictPolicy {
  keepBoth('newcopy'),
  skipExisting('fail'),
  overwrite('overwrite');

  const CloudFileConflictPolicy(this.ondup);

  /// Raw Core `ondup` wire value.
  final String ondup;
}

enum CloudFileOperationKind { copy, move }

/// One failed item from Core's `FileOperationResultDto.failedItems`.
///
/// [errorCode] `-8` is Core's same-name conflict marker.
class CloudFileFailedItem {
  const CloudFileFailedItem({
    required this.from,
    required this.to,
    required this.errorCode,
    required this.isDir,
  });

  final String from;
  final String to;
  final int errorCode;
  final bool isDir;

  bool get isConflict => errorCode == -8;
}

/// One successful top-level item reference (`from` -> `to`) from Core.
class CloudFileOperationItem {
  const CloudFileOperationItem({required this.from, required this.to});

  final String from;
  final String to;
}

/// Domain result of a copy/move request. Core's raw `kind` is validated in the
/// repository; this shape always represents a completed response (full success
/// or partial with [failedItems]); hard failures throw [CoreException].
class CloudFileOperationResult {
  const CloudFileOperationResult({
    required this.total,
    required this.succeeded,
    required this.failedItems,
    this.items = const <CloudFileOperationItem>[],
    this.message,
    this.errno,
    this.taskErrno,
    this.stillRunning = false,
    this.policy = CloudFileConflictPolicy.keepBoth,
  });

  /// Effective total item count (Core total when positive, else input count).
  final int total;

  /// Items considered completed: all for a clean success, or
  /// `total - failedItems.length` clamped to `0..total` for partial results.
  final int succeeded;
  final List<CloudFileFailedItem> failedItems;
  final List<CloudFileOperationItem> items;
  final String? message;
  final int? errno;
  final int? taskErrno;
  final bool stillRunning;
  final CloudFileConflictPolicy policy;

  int get failedCount => failedItems.length;
  bool get hasFailures => failedItems.isNotEmpty;
  bool get hasConflict => failedItems.any((CloudFileFailedItem item) => item.isConflict);

  /// True when there is at least one failure and every failure is Core's
  /// same-name conflict (`errorCode == -8`).
  bool get isConflict =>
      failedItems.isNotEmpty &&
      failedItems.every((CloudFileFailedItem item) => item.isConflict);
}

/// One step in the breadcrumb trail. The root crumb is rendered by the UI.
class FolderCrumb {
  const FolderCrumb({required this.id, required this.name});

  final String id;
  final String name;
}

class DirectoryListing {
  // The optional public `total` parameter falls back to entries.length; a
  // private field is needed because Dart cannot use `this.total` with that
  // dependent default while keeping the constructor const.
  const DirectoryListing({
    required this.folderId,
    required this.breadcrumbs,
    required this.entries,
    this.fsId = 0,
    this.page = 1,
    int? total,
    this.hasMore = false,
  }) : _total = total; // ignore: prefer_initializing_formals

  final String folderId;

  /// Numeric Core fs_id of the listed directory (0 for the virtual root and
  /// for fake/unknown folders). Used as `createTransfer.saveFsId`.
  final int fsId;

  /// Ancestors from the top-level folder down to the current folder, excluding
  /// the virtual root.
  final List<FolderCrumb> breadcrumbs;
  final List<FileEntry> entries;

  /// 1-based page number this listing was requested with (legacy/fake
  /// repositories that do not expose pagination default to page 1).
  final int page;

  /// Total entries in the directory as reported by Core. When omitted by a
  /// legacy constructor/fake, falls back to the number of returned [entries].
  final int? _total;
  int get total => _total ?? entries.length;

  /// Whether Core reports at least one more page after [page].
  final bool hasMore;

  int get nextPage => page + 1;
}

/// One page of keyword search results. Core's `FileSearchDto` only exposes
/// `items` and `hasMore` (no total), so the page number is tracked client-side.
class FileSearchPage {
  const FileSearchPage({
    required this.entries,
    required this.hasMore,
    this.page = 1,
  });

  final List<FileEntry> entries;
  final bool hasMore;
  final int page;
  int get nextPage => page + 1;
}

// -----------------------------------------------------------------------------
// Transfers
// -----------------------------------------------------------------------------

enum TransferKind {
  download('downloads'),
  upload('uploads');

  const TransferKind(this.slug);

  /// URL segment used by `/transfers/:tab`.
  final String slug;

  static TransferKind? fromSlug(String? slug) {
    for (final TransferKind kind in TransferKind.values) {
      if (kind.slug == slug) return kind;
    }
    return null;
  }
}

enum TransferStatus { running, paused, queued, completed, failed }

class TransferTask {
  const TransferTask({
    required this.id,
    required this.name,
    required this.kind,
    required this.status,
    required this.bytesDone,
    required this.bytesTotal,
    required this.speedBytesPerSecond,
    required this.location,
    this.errorMessage,
    this.isFolder = false,
    this.completedFiles,
    this.totalFiles,
    this.createdCount,
    this.scanning = false,
    this.scanCompleted,
    this.scanProgress,
    this.failureReason,
    this.createdAtSeconds,
    this.completedAtSeconds,
    this.isRapidUpload = false,
    this.encryptEnabled = false,
  });

  final String id;
  final String name;
  final TransferKind kind;
  final TransferStatus status;
  final int bytesDone;
  final int bytesTotal;
  final double speedBytesPerSecond;

  /// Local destination for file downloads, remote folder path for folder
  /// downloads (mixed CloudDl list), and remote folder for uploads.
  final String location;
  final String? errorMessage;

  /// True for CloudDl folder-download tasks (false for file downloads and
  /// uploads; fake seeds default to false for backwards compatibility).
  final bool isFolder;

  /// Folder-download aggregate counters (null for plain file tasks).
  final int? completedFiles;
  final int? totalFiles;
  final int? createdCount;

  /// True when Core reports the raw folder status as `scanning` (which maps to
  /// [TransferStatus.running] for the shared UI state model).
  final bool scanning;
  final bool? scanCompleted;
  final String? scanProgress;

  /// Raw Core folder `failureReason` code (e.g. `account_deleted`), kept for
  /// localized display alongside [errorMessage] (which falls back to this).
  final String? failureReason;

  /// Unix seconds from Core's mixed download DTO (null for legacy/fake tasks).
  final int? createdAtSeconds;
  final int? completedAtSeconds;

  /// Core `UploadTaskDto.isRapidUpload` (or `rapid_upload_success` status):
  /// shown as a compact 「秒传」 badge on upload cards.
  final bool isRapidUpload;

  /// Core `UploadTaskDto.encryptEnabled`: shown as a compact 「加密」 badge on
  /// upload cards. Defaults false for legacy/fake file-download tasks.
  final bool encryptEnabled;

  /// Raw Core timestamps converted to local [DateTime] when valid.
  DateTime? get createdAt => _transferDateTimeFromSeconds(createdAtSeconds);
  DateTime? get completedAt => _transferDateTimeFromSeconds(completedAtSeconds);

  double get progress {
    if (status == TransferStatus.completed) return 1;
    if (bytesTotal <= 0) return 0;
    return (bytesDone / bytesTotal).clamp(0.0, 1.0).toDouble();
  }

  bool get isRunning => status == TransferStatus.running;
  bool get isPaused => status == TransferStatus.paused;
  bool get isActive => isRunning || isPaused || status == TransferStatus.queued;

  /// A folder that is still scanning (or whose scan is not complete) while
  /// running. Paused/failed/completed folders are never shown as scanning.
  bool get isScanning =>
      isFolder && isRunning && (scanning || scanCompleted == false);

  TransferTask copyWith({
    TransferStatus? status,
    int? bytesDone,
    int? bytesTotal,
    double? speedBytesPerSecond,
    String? location,
    String? errorMessage,
    bool clearError = false,
    bool? isFolder,
    int? completedFiles,
    int? totalFiles,
    int? createdCount,
    bool? scanning,
    bool? scanCompleted,
    String? scanProgress,
    String? failureReason,
    bool clearFailureReason = false,
    int? createdAtSeconds,
    int? completedAtSeconds,
    bool? isRapidUpload,
    bool? encryptEnabled,
  }) {
    return TransferTask(
      id: id,
      name: name,
      kind: kind,
      status: status ?? this.status,
      bytesDone: bytesDone ?? this.bytesDone,
      bytesTotal: bytesTotal ?? this.bytesTotal,
      speedBytesPerSecond: speedBytesPerSecond ?? this.speedBytesPerSecond,
      location: location ?? this.location,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      isFolder: isFolder ?? this.isFolder,
      completedFiles: completedFiles ?? this.completedFiles,
      totalFiles: totalFiles ?? this.totalFiles,
      createdCount: createdCount ?? this.createdCount,
      scanning: scanning ?? this.scanning,
      scanCompleted: scanCompleted ?? this.scanCompleted,
      scanProgress: scanProgress ?? this.scanProgress,
      failureReason: clearFailureReason
          ? null
          : (failureReason ?? this.failureReason),
      createdAtSeconds: createdAtSeconds ?? this.createdAtSeconds,
      completedAtSeconds: completedAtSeconds ?? this.completedAtSeconds,
      isRapidUpload: isRapidUpload ?? this.isRapidUpload,
      encryptEnabled: encryptEnabled ?? this.encryptEnabled,
    );
  }
}

/// Action for a batch operation over upload task records.
enum UploadBatchAction { pause, resume, delete }

/// Trims task ids, drops blank entries and de-duplicates while preserving the
/// first occurrence order. Shared by FFI/fake repositories and controllers so
/// local validation and request payloads agree.
List<String> normalizeUploadBatchTaskIds(Iterable<String> taskIds) {
  final Set<String> seen = <String>{};
  final List<String> normalized = <String>[];
  for (final String raw in taskIds) {
    final String id = raw.trim();
    if (id.isEmpty || !seen.add(id)) continue;
    normalized.add(id);
  }
  return List<String>.unmodifiable(normalized);
}

/// One per-task outcome returned by Core's `batch*Uploads` FFI.
class UploadBatchItem {
  const UploadBatchItem({
    required this.taskId,
    required this.success,
    this.error,
  });

  final String taskId;
  final bool success;

  /// Core's failure reason (`null` for success; may also be `null` for a
  /// failed item when Core/another backend provides no detail).
  final String? error;
}

/// Result of a upload batch pause/resume/delete call.
///
/// [total]/[successCount]/[failedCount] are Core's reported counts; [items]
/// preserves each task's `taskId/success/error` in Core's order (Core appends
/// owner/backup/missing denials after raw manager results). Items are matched
/// by [UploadBatchItem.taskId], never by position.
class UploadBatchResult {
  const UploadBatchResult({
    required this.total,
    required this.successCount,
    required this.failedCount,
    required this.items,
  });

  final int total;
  final int successCount;
  final int failedCount;
  final List<UploadBatchItem> items;

  bool get hasFailures =>
      failedCount > 0 || items.any((UploadBatchItem item) => !item.success);
  bool get isAllSuccess => !hasFailures;
  bool get isPartialFailure => successCount > 0 && hasFailures;
  bool get isTotalFailure => successCount == 0 && hasFailures;
  List<UploadBatchItem> get failedItems => List<UploadBatchItem>.unmodifiable(
    items.where((UploadBatchItem item) => !item.success),
  );
  List<String> get succeededTaskIds => List<String>.unmodifiable(
    items
        .where((UploadBatchItem item) => item.success)
        .map((UploadBatchItem item) => item.taskId),
  );
  List<String> get failedTaskIds => List<String>.unmodifiable(
    items
        .where((UploadBatchItem item) => !item.success)
        .map((UploadBatchItem item) => item.taskId),
  );
}

/// Action for a batch operation over file download task records.
typedef DownloadBatchAction = UploadBatchAction;

/// One per-task outcome returned by Core's `batch*Downloads` FFI.
///
/// Same wire shape as upload batch items; kept as an alias so both transfer
/// tabs share the normalization/matching logic without duplicating models.
typedef DownloadBatchItem = UploadBatchItem;

/// Result of a download batch pause/resume/delete call.
///
/// [items] preserves each task's `taskId/success/error` in Core's order (raw
/// manager results followed by owner/backup/missing denials); callers match by
/// [UploadBatchItem.taskId], never by position.
typedef DownloadBatchResult = UploadBatchResult;

/// Trims/deduplicates download batch task ids using the same rules as upload
/// batch ids. Empty/blank ids never reach FFI.
List<String> normalizeDownloadBatchTaskIds(Iterable<String> taskIds) =>
    normalizeUploadBatchTaskIds(taskIds);

/// Snapshot of Core's folder-upload scan (`getScanStatus`). [status] keeps the
/// raw Core string (`scanning` / `completed` / `failed` / `cancelled`, or an
/// unknown future value); the controller decides terminal vs non-terminal.
class UploadScanStatus {
  const UploadScanStatus({
    required this.scanTaskId,
    required this.status,
    this.scannedFiles = 0,
    this.createdTasks = 0,
    this.skippedDuplicates = 0,
    this.totalSize = 0,
    this.ownerUid,
  });

  final String scanTaskId;
  final String status;
  final int scannedFiles;
  final int createdTasks;
  final int skippedDuplicates;
  final int totalSize;
  final String? ownerUid;

  String get normalizedStatus => status.trim().toLowerCase();

  UploadScanStatus copyWith({
    String? status,
    int? scannedFiles,
    int? createdTasks,
    int? skippedDuplicates,
    int? totalSize,
    String? ownerUid,
  }) {
    return UploadScanStatus(
      scanTaskId: scanTaskId,
      status: status ?? this.status,
      scannedFiles: scannedFiles ?? this.scannedFiles,
      createdTasks: createdTasks ?? this.createdTasks,
      skippedDuplicates: skippedDuplicates ?? this.skippedDuplicates,
      totalSize: totalSize ?? this.totalSize,
      ownerUid: ownerUid ?? this.ownerUid,
    );
  }
}

DateTime? _transferDateTimeFromSeconds(int? seconds) {
  if (seconds == null || seconds <= 0 || seconds > 253402300799) return null;
  return DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
}

/// One local file that could not be turned into an upload task.
class UploadFailure {
  const UploadFailure({
    required this.fileName,
    required this.message,
    this.code,
  });

  final String fileName;

  /// Human-readable reason (Core's [CoreException.message] when available).
  final String message;
  final String? code;

  @override
  String toString() => 'UploadFailure($fileName: $message)';
}

/// Outcome of creating upload tasks for picked local files.
///
/// File uploads are created one by one so a single unreadable file does not
/// discard the rest: [createdTaskIds] lists the successful task ids and
/// [failures] carries the per-file reasons for the rest.
class UploadFilesResult {
  const UploadFilesResult({
    this.createdTaskIds = const <String>[],
    this.failures = const <UploadFailure>[],
  });

  final List<String> createdTaskIds;
  final List<UploadFailure> failures;

  int get createdCount => createdTaskIds.length;
  int get failedCount => failures.length;
  bool get hasFailures => failures.isNotEmpty;
  bool get allFailed => createdTaskIds.isEmpty && failures.isNotEmpty;
}

// -----------------------------------------------------------------------------
// Authentication
// -----------------------------------------------------------------------------

/// A signed-in Baidu Netdisk account.
///
/// Mirrors the account fields exposed by Core (`AccountInfoDto`). [uid] is a
/// decimal string so the UI never loses precision for 64-bit user ids.
class AuthUser {
  const AuthUser({
    required this.uid,
    required this.username,
    this.nickname,
    this.avatarUrl,
    this.vipType,
    this.vipLevel,
    this.totalSpace,
    this.usedSpace,
    this.loginTime = 0,
  });

  final String uid;
  final String username;
  final String? nickname;
  final String? avatarUrl;
  final int? vipType;
  final int? vipLevel;

  /// Total / used cloud storage in bytes, when Core reports it.
  final int? totalSpace;
  final int? usedSpace;

  /// Unix timestamp in seconds; `0` when unknown.
  final int loginTime;

  /// Preferred display name: non-empty nickname, otherwise username.
  String get displayName {
    final String? nick = nickname?.trim();
    if (nick != null && nick.isNotEmpty) return nick;
    return username;
  }

  /// First character of [displayName], used for the avatar fallback.
  String get initial {
    final String name = displayName.trim();
    if (name.isEmpty) return '?';
    return String.fromCharCode(name.runes.first).toUpperCase();
  }

  bool get isVip => (vipType ?? 0) > 0 || (vipLevel ?? 0) > 0;

  /// Short, language-neutral VIP badge e.g. `VIP 2`.
  String? get vipBadge {
    if (!isVip) return null;
    final int level = vipLevel ?? 0;
    return level > 0 ? 'VIP $level' : 'VIP';
  }

  /// Storage usage ratio in `0..1`, or null when Core did not provide space.
  double? get storageUsage {
    final int? total = totalSpace;
    final int? used = usedSpace;
    if (total == null || used == null || total <= 0) return null;
    return (used / total).clamp(0.0, 1.0).toDouble();
  }

  @override
  String toString() => 'AuthUser($uid, $username)';
}

enum QrLoginState { waiting, scanned, success, expired, failed }

/// Latest result of polling a QR login session.
class QrLoginStatus {
  const QrLoginStatus({required this.state, this.user, this.reason});

  final QrLoginState state;

  /// Present when [state] is [QrLoginState.success].
  final AuthUser? user;

  /// Backend-provided human-readable reason for expired / failed states.
  final String? reason;

  bool get isTerminal =>
      state == QrLoginState.success ||
      state == QrLoginState.expired ||
      state == QrLoginState.failed;

  @override
  String toString() => 'QrLoginStatus($state, reason: $reason)';
}

/// A freshly generated QR login session.
class QrLoginSession {
  const QrLoginSession({
    required this.sign,
    required this.imageBase64,
    required this.qrcodeUrl,
    required this.createdAt,
  });

  final String sign;

  /// QR image payload: raw base64 or a `data:image/...;base64,...` URL.
  final String imageBase64;
  final String qrcodeUrl;
  final DateTime createdAt;

  /// Decoded QR image bytes, or null when [imageBase64] is missing/invalid.
  ///
  /// Accepts both raw base64 and data URLs (`data:image/png;base64,...`).
  /// Whitespace/newlines inside the payload are ignored.
  Uint8List? decodeImageBytes() => decodeQrImageBytes(imageBase64);
}

/// Decodes a QR image payload that may be raw base64 or a data URL.
Uint8List? decodeQrImageBytes(String? payload) {
  if (payload == null) return null;
  String data = payload.trim();
  if (data.isEmpty) return null;
  if (data.startsWith('data:')) {
    final int comma = data.indexOf(',');
    if (comma < 0) return null;
    data = data.substring(comma + 1);
  }
  data = data.replaceAll(RegExp(r'\s+'), '');
  if (data.isEmpty) return null;
  try {
    return base64Decode(base64.normalize(data));
  } on FormatException {
    return null;
  }
}

/// Result of a successful Cookie login.
class CookieLoginResult {
  const CookieLoginResult({required this.user, this.message});

  final AuthUser user;

  /// Optional backend notice. Messages mentioning 「未预热」/「预热失败」 are
  /// surfaced as a warning bar after entering the workspace.
  final String? message;

  @override
  String toString() => 'CookieLoginResult($user, message: $message)';
}

// -----------------------------------------------------------------------------
// Offline download (cloud download)
// -----------------------------------------------------------------------------

/// Classification of Core's Baidu cloud-download status codes.
///
/// Mirrors `CloudDlTaskStatus` in the Rust backend:
/// * `0` → Success
/// * `1` → Running (the only non-finished / cancellable state)
/// * `2..6` → failures (SystemError / ResourceNotFound / Timeout /
///   DownloadFailed / InsufficientSpace)
/// * `7` → Cancelled
/// * anything else → [unknown] (treated as terminal for delete, never cancel).
enum OfflineTaskStatus {
  running,
  completed,
  failed,
  cancelled,
  unknown;

  static OfflineTaskStatus fromStatusCode(int code) {
    return switch (code) {
      0 => OfflineTaskStatus.completed,
      1 => OfflineTaskStatus.running,
      2 || 3 || 4 || 5 || 6 => OfflineTaskStatus.failed,
      7 => OfflineTaskStatus.cancelled,
      _ => OfflineTaskStatus.unknown,
    };
  }

  /// Whether Core considers this task still active and cancellable.
  bool get isActive => this == OfflineTaskStatus.running;

  /// Whether the task is finished (success, failed, cancelled or unknown).
  bool get isTerminal => !isActive;

  bool get canCancel => isActive;
  bool get canDelete => isTerminal;
}

/// Domain model for one offline-download task of the active account.
class CloudDlTask {
  const CloudDlTask({
    required this.taskId,
    required this.status,
    required this.statusText,
    required this.fileSize,
    required this.finishedSize,
    required this.createTimeSeconds,
    required this.savePath,
    required this.sourceUrl,
    required this.taskName,
    this.startTimeSeconds = 0,
    this.finishTimeSeconds = 0,
    this.odType = 0,
    this.result = 0,
    this.ownerUid,
  });

  /// Core task id (native i64, represented as Dart int on Windows/Android).
  final int taskId;
  final OfflineTaskStatus status;

  /// Display text supplied by Core (preferred over local fallbacks).
  final String statusText;

  /// Bytes; safely clamped from BigInt by the FFI mapper.
  final int fileSize;
  final int finishedSize;

  /// Unix timestamps in seconds; `0` (or out-of-range) means unknown.
  final int createTimeSeconds;
  final int startTimeSeconds;
  final int finishTimeSeconds;

  final String savePath;
  final String sourceUrl;
  final String taskName;
  final int odType;
  final int result;

  /// Owner account UID as a decimal string when Core reports it.
  final String? ownerUid;

  bool get isActive => status.canCancel;
  bool get canCancel => status.canCancel;
  bool get canDelete => status.canDelete;

  /// Progress ratio in `0..1` when [fileSize] is known, otherwise null
  /// (the page then omits the determinate progress bar).
  double? get progress {
    if (fileSize <= 0) return null;
    if (status == OfflineTaskStatus.completed) return 1;
    if (finishedSize <= 0) return 0;
    if (finishedSize >= fileSize) return 1;
    return finishedSize / fileSize;
  }

  /// Display name: Core [taskName] when non-empty, otherwise a filename
  /// inferred from the source URL (magnet `dn`, ed2k file name, HTTP path) or
  /// the save path's basename. Empty when nothing sensible can be inferred.
  String get displayName {
    final String trimmed = taskName.trim();
    if (trimmed.isNotEmpty) return trimmed;
    final String fromSource = _filenameFromOfflineSource(sourceUrl);
    if (fromSource.isNotEmpty) return fromSource;
    final List<String> segments = savePath
        .split('/')
        .where((String part) => part.trim().isNotEmpty)
        .toList(growable: false);
    if (segments.isNotEmpty) return segments.last.trim();
    return '';
  }

  /// Normalised save path for display; empty becomes the drive root.
  String get displaySavePath {
    final String trimmed = savePath.trim();
    return trimmed.isEmpty ? '/' : trimmed;
  }

  String get displaySourceUrl => sourceUrl.trim();

  DateTime? get createdAt => _offlineDateTimeFromSeconds(createTimeSeconds);
  DateTime? get startedAt => _offlineDateTimeFromSeconds(startTimeSeconds);
  DateTime? get finishedAt => _offlineDateTimeFromSeconds(finishTimeSeconds);

  @override
  String toString() =>
      'CloudDlTask($taskId, $status, name: ${displayName.isEmpty ? '-' : displayName})';
}

/// Result of a cancel / delete operation. `success == false` normally carries
/// Core's explanation in [message]; callers display it instead of throwing.
class OfflineOperationResult {
  const OfflineOperationResult({required this.success, this.message});

  final bool success;
  final String? message;

  @override
  String toString() =>
      'OfflineOperationResult(success: $success, message: $message)';
}

/// Latest Unix seconds accepted for conversion to [DateTime] (year 9999).
const int _maxOfflineUnixSeconds = 253402300799;

DateTime? _offlineDateTimeFromSeconds(int seconds) {
  if (seconds <= 0 || seconds > _maxOfflineUnixSeconds) return null;
  return DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
}

String _filenameFromOfflineSource(String raw) {
  final String value = raw.trim();
  if (value.isEmpty) return '';
  // ed2k://|file|<name>|<size>|<hash>|/ — Uri parsing is unreliable for '|'.
  if (value.toLowerCase().startsWith('ed2k://')) {
    final RegExpMatch? match = RegExp(
      r'\|file\|([^|]+)\|',
      caseSensitive: false,
    ).firstMatch(value);
    if (match != null) return Uri.decodeComponent(match.group(1)!.trim());
    return '';
  }
  final Uri? uri = Uri.tryParse(value);
  if (uri != null) {
    if (uri.scheme.toLowerCase() == 'magnet') {
      final String? dn = uri.queryParameters['dn']?.trim();
      if (dn != null && dn.isNotEmpty) return dn;
    }
    for (int i = uri.pathSegments.length - 1; i >= 0; i--) {
      final String segment = uri.pathSegments[i].trim();
      if (segment.isNotEmpty) return segment;
    }
  }
  final String withoutQuery = value.split('?').first.split('#').first.trim();
  final List<String> parts = withoutQuery
      .split('/')
      .where((String part) => part.trim().isNotEmpty)
      .toList(growable: false);
  return parts.isEmpty ? '' : parts.last.trim();
}

// -----------------------------------------------------------------------------
// Shares (issued by the active account)
// -----------------------------------------------------------------------------

/// Create-share validity options accepted by Core (`VALID_PERIODS`):
/// 0 permanent, 1 day, 7 days, 30 days.
const List<int> kShareCreatePeriods = <int>[0, 1, 7, 30];

/// Modify-expiry options following the old frontend `SHARE_EXPIRE_OPTIONS`
/// (Baidu `mexpire` rules): 1/3/7/30 days, or -1 for permanent.
const List<int> kShareModifyDays = <int>[1, 3, 7, 30, -1];

/// Normalizes a share short link into a full clickable URL.
///
/// Full `http(s)://` URLs are returned verbatim (trimmed); scheme-relative and
/// `pan.baidu.com/...` values get an `https://` prefix; root-relative `/s/...`
/// values are prefixed with `https://pan.baidu.com`; any other bare token is
/// treated as a share code and placed at `https://pan.baidu.com/s/<token>`.
String normalizeShareLink(String raw) {
  final String value = raw.trim();
  if (value.isEmpty) return '';
  final String lower = value.toLowerCase();
  if (lower.startsWith('http://') || lower.startsWith('https://')) {
    return value;
  }
  if (value.startsWith('//')) return 'https:$value';
  if (lower.startsWith('pan.baidu.com/')) return 'https://$value';
  if (value.startsWith('/')) return 'https://pan.baidu.com$value';
  return 'https://pan.baidu.com/s/$value';
}

/// Clipboard payload for "copy link + passcode".
String buildShareCopyText(String link, String pwd) {
  final String cleanLink = normalizeShareLink(link);
  final String cleanPwd = pwd.trim();
  if (cleanPwd.isEmpty) return cleanLink;
  return '$cleanLink 提取码：$cleanPwd';
}

/// One share record returned by Core's `getShareList`.
class ShareRecord {
  const ShareRecord({
    required this.shareId,
    this.fsIds = const <int>[],
    this.shortLink = '',
    this.status = 0,
    this.public = 0,
    this.typicalCategory = 0,
    this.typicalPath = '',
    this.expiredType = 0,
    this.expiredTimeSeconds = 0,
    this.viewCount = 0,
    this.downloadCount,
    this.transferCount,
  });

  /// Stable string form of Baidu's numeric share id (fits 64-bit unsigned in
  /// practice; kept as a string so it never loses precision in Dart/web).
  final String shareId;

  /// Underlying netdisk fs ids included in the share (`fsIds` Int64List).
  final List<int> fsIds;

  /// Raw short link from Core (may already be a full URL); see [displayUrl].
  final String shortLink;

  /// 0 = normal; anything else is an abnormal/unavailable share.
  final int status;

  /// 0 = private (needs passcode), 1 = public.
  final int public;
  final int typicalCategory;
  final String typicalPath;

  /// -1 expired, 0 limited (not yet expired), 1 permanent.
  final int expiredType;

  /// Unix seconds; 0 means permanent or already-expired (no future deadline).
  final int expiredTimeSeconds;
  final int viewCount;
  final int? downloadCount;
  final int? transferCount;

  bool get isNormal => status == 0;
  bool get isAbnormal => !isNormal;
  bool get isPublic => public == 1;
  bool get isPrivate => !isPublic;

  bool get isExpired => expiredType == -1;
  bool get isPermanent => !isExpired && expiredType == 1;

  /// Limited (not yet expired). Unknown future `expiredType` values are
  /// treated as limited fallbacks instead of being shown as permanent.
  bool get isLimited => !isExpired && !isPermanent;

  /// Full share URL derived from [shortLink] (empty when no link is known).
  String get displayUrl => normalizeShareLink(shortLink);

  /// Local expiry deadline when a valid positive Unix-seconds value exists.
  DateTime? get expiredAt => _shareDateTimeFromSeconds(expiredTimeSeconds);

  int get downloadCountValue => downloadCount ?? 0;
  int get transferCountValue => transferCount ?? 0;

  ShareRecord copyWith({
    int? expiredType,
    int? expiredTimeSeconds,
    int? status,
    String? shortLink,
  }) {
    return ShareRecord(
      shareId: shareId,
      fsIds: fsIds,
      shortLink: shortLink ?? this.shortLink,
      status: status ?? this.status,
      public: public,
      typicalCategory: typicalCategory,
      typicalPath: typicalPath,
      expiredType: expiredType ?? this.expiredType,
      expiredTimeSeconds: expiredTimeSeconds ?? this.expiredTimeSeconds,
      viewCount: viewCount,
      downloadCount: downloadCount,
      transferCount: transferCount,
    );
  }
}

DateTime? _shareDateTimeFromSeconds(int seconds) {
  if (seconds <= 0 || seconds > 253402300799) return null;
  return DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
}

/// One page of the active account's share list.
class SharePage {
  const SharePage({
    required this.items,
    required this.page,
    required this.hasMore,
    required this.nextPage,
  });

  final List<ShareRecord> items;
  final int page;
  final bool hasMore;
  final int nextPage;

  bool get canLoadMore => hasMore && nextPage > 0;
}

/// Result of creating a share.
class ShareCreated {
  const ShareCreated({
    required this.link,
    required this.pwd,
    required this.shareId,
  });

  final String link;
  final String pwd;
  final String shareId;

  String get displayLink => normalizeShareLink(link);
}

/// Result of `getShareDetail` (passcode + short URL).
class ShareDetail {
  const ShareDetail({required this.pwd, required this.shortUrl});

  final String pwd;
  final String shortUrl;
}

/// Per-share result of a batch modify-expiry request.
class ShareExpireItemResult {
  const ShareExpireItemResult({
    required this.shareId,
    required this.success,
    this.expiredType,
    this.expiredTimeSeconds,
    this.expireDate,
    this.error,
  });

  final String shareId;
  final bool success;
  final int? expiredType;
  final int? expiredTimeSeconds;
  final String? expireDate;
  final String? error;
}

/// Result of `modifyShareExpire` (partial failures are a successful call).
class ShareExpireResult {
  const ShareExpireResult({
    required this.results,
    required this.successCount,
    required this.failedCount,
  });

  final List<ShareExpireItemResult> results;
  final int successCount;
  final int failedCount;

  bool get hasFailures => failedCount > 0 || results.any((r) => !r.success);
  bool get allFailed =>
      results.isNotEmpty &&
      results.every((ShareExpireItemResult r) => !r.success);
}

// -----------------------------------------------------------------------------
// Transfer & storage configuration (settings)
// -----------------------------------------------------------------------------

/// Default download conflict strategy (`conflict_strategy.default_download_strategy`).
enum DownloadConflictStrategy {
  overwrite('overwrite'),
  skip('skip'),
  autoRename('auto_rename');

  const DownloadConflictStrategy(this.wireValue);

  final String wireValue;

  static DownloadConflictStrategy? tryParse(Object? raw) {
    if (raw is! String) return null;
    final String value = raw.trim();
    for (final DownloadConflictStrategy candidate in values) {
      if (candidate.wireValue == value) return candidate;
    }
    return null;
  }
}

/// Default upload conflict strategy (`conflict_strategy.default_upload_strategy`).
enum UploadConflictStrategy {
  smartDedupe('smart_dedup'),
  autoRename('auto_rename'),
  overwrite('overwrite');

  const UploadConflictStrategy(this.wireValue);

  final String wireValue;

  static UploadConflictStrategy? tryParse(Object? raw) {
    if (raw is! String) return null;
    final String value = raw.trim();
    for (final UploadConflictStrategy candidate in values) {
      if (candidate.wireValue == value) return candidate;
    }
    return null;
  }
}

Map<String, dynamic> _deepCopyJsonMap(Map<dynamic, dynamic> source) {
  return <String, dynamic>{
    for (final MapEntry<dynamic, dynamic> entry in source.entries)
      entry.key.toString(): _deepCopyJsonValue(entry.value),
  };
}

dynamic _deepCopyJsonValue(dynamic value) {
  if (value is Map) return _deepCopyJsonMap(value);
  if (value is List) {
    return <dynamic>[
      for (final dynamic item in value) _deepCopyJsonValue(item),
    ];
  }
  return value;
}

CoreException _configFormatError(String message) {
  return CoreException(
    code: 'config_invalid',
    message: message,
    retryable: false,
  );
}

/// Safe fallbacks used when an older/partial config omits one of the new
/// editable fields. Existing required fields keep their strict old behavior.
const int kDefaultDownloadMaxGlobalThreads = 15;
const int kDefaultDownloadChunkSizeMb = 5;
const int kDefaultDownloadMaxRetries = 3;
const int kDefaultUploadMaxGlobalThreads = 10;
const int kDefaultUploadChunkSizeMb = 4;
const int kDefaultUploadMaxRetries = 3;

/// UI-side conservative caps for the editable transfer parameters. Core's
/// `validate_required_limits` only rejects zero and relies on Rust unsigned
/// types for the upper bound; these caps prevent absurd values/formatter
/// overflow while keeping the common ranges (and every default/test fixture)
/// valid. `max_retries` allows 0 (no retries), matching Core's `u32` semantics.
abstract final class TransferStorageLimits {
  static const int threadsMin = 1;
  static const int threadsMax = 64;
  static const int downloadChunkMinMb = 1;
  static const int downloadChunkMaxMb = 32;
  static const int uploadChunkMinMb = 4;
  static const int uploadChunkMaxMb = 32;
  static const int retriesMin = 0;
  static const int retriesMax = 100;
}

/// The editable subset of Core's `AppConfig`: download directory, default
/// download/upload conflict strategies, concurrency limits, global threads,
/// chunk sizes, retry counts and upload skip switches.
///
/// [rawMap]/[rawJson] hold the complete original configuration. Saving never
/// mutates them in place: [buildUpdatedConfigMap]/[buildUpdatedConfigJson]
/// deep-copy the map and replace only the bound keys, so unknown sections and
/// unknown fields inside `download`/`upload`/`conflict_strategy` survive.
///
/// Strategy parsing is deliberately forgiving for unknown *string* values:
/// typed access falls back to Core defaults, but an unrelated settings save
/// must not turn a newer conflict policy into an implicit overwrite.
/// New numeric/boolean fields tolerate missing or invalid values on load by
/// falling back to safe defaults instead of failing the whole config parse.
class TransferStorageConfig {
  const TransferStorageConfig({
    required this.downloadDir,
    required this.downloadConflictStrategy,
    required this.uploadConflictStrategy,
    required this.downloadMaxConcurrentTasks,
    required this.uploadMaxConcurrentTasks,
    this.downloadMaxGlobalThreads = kDefaultDownloadMaxGlobalThreads,
    this.uploadMaxGlobalThreads = kDefaultUploadMaxGlobalThreads,
    this.downloadChunkSizeMb = kDefaultDownloadChunkSizeMb,
    this.uploadChunkSizeMb = kDefaultUploadChunkSizeMb,
    this.downloadMaxRetries = kDefaultDownloadMaxRetries,
    this.uploadMaxRetries = kDefaultUploadMaxRetries,
    this.uploadSkipHiddenFiles = false,
    this.uploadSkipRapidUpload = false,
    this.askEachTime,
    this.rawMap = const <String, dynamic>{},
    this.rawJson = '',
  });

  final String downloadDir;
  final DownloadConflictStrategy downloadConflictStrategy;
  final UploadConflictStrategy uploadConflictStrategy;
  final int downloadMaxConcurrentTasks;
  final int uploadMaxConcurrentTasks;

  /// Editable download limits (`download.*`).
  final int downloadMaxGlobalThreads;
  final int downloadChunkSizeMb;
  final int downloadMaxRetries;

  /// Editable upload limits/switches (`upload.*`).
  final int uploadMaxGlobalThreads;
  final int uploadChunkSizeMb;
  final int uploadMaxRetries;
  final bool uploadSkipHiddenFiles;
  final bool uploadSkipRapidUpload;

  /// Read-only extra from the raw config (not edited or serialized by save).
  final bool? askEachTime;

  /// Complete original config object (deep-copied on parse).
  final Map<String, dynamic> rawMap;

  /// Original JSON text returned by Core.
  final String rawJson;

  TransferStorageConfig copyWith({
    String? downloadDir,
    DownloadConflictStrategy? downloadConflictStrategy,
    UploadConflictStrategy? uploadConflictStrategy,
    int? downloadMaxConcurrentTasks,
    int? uploadMaxConcurrentTasks,
    int? downloadMaxGlobalThreads,
    int? uploadMaxGlobalThreads,
    int? downloadChunkSizeMb,
    int? uploadChunkSizeMb,
    int? downloadMaxRetries,
    int? uploadMaxRetries,
    bool? uploadSkipHiddenFiles,
    bool? uploadSkipRapidUpload,
  }) {
    return TransferStorageConfig(
      downloadDir: downloadDir ?? this.downloadDir,
      downloadConflictStrategy:
          downloadConflictStrategy ?? this.downloadConflictStrategy,
      uploadConflictStrategy:
          uploadConflictStrategy ?? this.uploadConflictStrategy,
      downloadMaxConcurrentTasks:
          downloadMaxConcurrentTasks ?? this.downloadMaxConcurrentTasks,
      uploadMaxConcurrentTasks:
          uploadMaxConcurrentTasks ?? this.uploadMaxConcurrentTasks,
      downloadMaxGlobalThreads:
          downloadMaxGlobalThreads ?? this.downloadMaxGlobalThreads,
      uploadMaxGlobalThreads:
          uploadMaxGlobalThreads ?? this.uploadMaxGlobalThreads,
      downloadChunkSizeMb: downloadChunkSizeMb ?? this.downloadChunkSizeMb,
      uploadChunkSizeMb: uploadChunkSizeMb ?? this.uploadChunkSizeMb,
      downloadMaxRetries: downloadMaxRetries ?? this.downloadMaxRetries,
      uploadMaxRetries: uploadMaxRetries ?? this.uploadMaxRetries,
      uploadSkipHiddenFiles:
          uploadSkipHiddenFiles ?? this.uploadSkipHiddenFiles,
      uploadSkipRapidUpload:
          uploadSkipRapidUpload ?? this.uploadSkipRapidUpload,
      askEachTime: askEachTime,
      rawMap: rawMap,
      rawJson: rawJson,
    );
  }

  /// Parses and validates one full Core config object. Throws [CoreException]
  /// (`config_invalid`) with a concrete field name for malformed/missing
  /// existing required data. New optional editable fields fall back safely.
  factory TransferStorageConfig.fromRawMap(
    Map<String, dynamic> rawMap, {
    String rawJson = '',
  }) {
    final Map<String, dynamic> source = _deepCopyJsonMap(rawMap);
    final Object? downloadRaw = source['download'];
    if (downloadRaw is! Map) {
      throw _configFormatError('配置格式无效：缺少 download 对象');
    }
    final Map<String, dynamic> download = _deepCopyJsonMap(downloadRaw);
    final Object? uploadRaw = source['upload'];
    if (uploadRaw is! Map) {
      throw _configFormatError('配置格式无效：缺少 upload 对象');
    }
    final Map<String, dynamic> upload = _deepCopyJsonMap(uploadRaw);
    final Object? conflictRaw = source['conflict_strategy'];
    if (conflictRaw is! Map) {
      throw _configFormatError('配置格式无效：缺少 conflict_strategy 对象');
    }
    final Map<String, dynamic> conflict = _deepCopyJsonMap(conflictRaw);

    final Object? dirRaw = download['download_dir'];
    final String downloadDir = dirRaw is String ? dirRaw.trim() : '';
    if (dirRaw is! String) {
      throw _configFormatError('配置格式无效：download.download_dir 必须是字符串');
    }
    if (downloadDir.isEmpty) {
      throw _configFormatError('配置格式无效：download.download_dir 不能为空');
    }

    int readPositiveInt(
      Map<String, dynamic> section,
      String sectionName,
      String key,
    ) {
      final Object? raw = section[key];
      if (raw is! int) {
        throw _configFormatError('配置格式无效：$sectionName.$key 必须是整数');
      }
      if (raw <= 0) {
        throw _configFormatError('配置格式无效：$sectionName.$key 必须大于 0');
      }
      return raw;
    }

    final int downloadConcurrency = readPositiveInt(
      download,
      'download',
      'max_concurrent_tasks',
    );
    final int uploadConcurrency = readPositiveInt(
      upload,
      'upload',
      'max_concurrent_tasks',
    );

    int readIntFallback(
      Map<String, dynamic> section,
      String key,
      int fallback, {
      required int min,
      required int max,
    }) {
      final Object? raw = section[key];
      if (raw is int && raw >= min && raw <= max) return raw;
      return fallback;
    }

    bool readBoolFallback(Map<String, dynamic> section, String key) {
      final Object? raw = section[key];
      return raw is bool ? raw : false;
    }

    DownloadConflictStrategy parseDownloadStrategy() {
      final Object? raw = conflict['default_download_strategy'];
      if (raw is! String) {
        throw _configFormatError(
          '配置格式无效：conflict_strategy.default_download_strategy 必须是字符串',
        );
      }
      return DownloadConflictStrategy.tryParse(raw) ??
          DownloadConflictStrategy.overwrite;
    }

    UploadConflictStrategy parseUploadStrategy() {
      final Object? raw = conflict['default_upload_strategy'];
      if (raw is! String) {
        throw _configFormatError(
          '配置格式无效：conflict_strategy.default_upload_strategy 必须是字符串',
        );
      }
      return UploadConflictStrategy.tryParse(raw) ??
          UploadConflictStrategy.smartDedupe;
    }

    return TransferStorageConfig(
      downloadDir: downloadDir,
      downloadConflictStrategy: parseDownloadStrategy(),
      uploadConflictStrategy: parseUploadStrategy(),
      downloadMaxConcurrentTasks: downloadConcurrency,
      uploadMaxConcurrentTasks: uploadConcurrency,
      downloadMaxGlobalThreads: readIntFallback(
        download,
        'max_global_threads',
        kDefaultDownloadMaxGlobalThreads,
        min: TransferStorageLimits.threadsMin,
        max: TransferStorageLimits.threadsMax,
      ),
      uploadMaxGlobalThreads: readIntFallback(
        upload,
        'max_global_threads',
        kDefaultUploadMaxGlobalThreads,
        min: TransferStorageLimits.threadsMin,
        max: TransferStorageLimits.threadsMax,
      ),
      downloadChunkSizeMb: readIntFallback(
        download,
        'chunk_size_mb',
        kDefaultDownloadChunkSizeMb,
        min: TransferStorageLimits.downloadChunkMinMb,
        max: TransferStorageLimits.downloadChunkMaxMb,
      ),
      uploadChunkSizeMb: readIntFallback(
        upload,
        'chunk_size_mb',
        kDefaultUploadChunkSizeMb,
        min: TransferStorageLimits.uploadChunkMinMb,
        max: TransferStorageLimits.uploadChunkMaxMb,
      ),
      downloadMaxRetries: readIntFallback(
        download,
        'max_retries',
        kDefaultDownloadMaxRetries,
        min: TransferStorageLimits.retriesMin,
        max: TransferStorageLimits.retriesMax,
      ),
      uploadMaxRetries: readIntFallback(
        upload,
        'max_retries',
        kDefaultUploadMaxRetries,
        min: TransferStorageLimits.retriesMin,
        max: TransferStorageLimits.retriesMax,
      ),
      uploadSkipHiddenFiles: readBoolFallback(upload, 'skip_hidden_files'),
      uploadSkipRapidUpload: readBoolFallback(upload, 'skip_rapid_upload'),
      askEachTime: download['ask_each_time'] is bool
          ? download['ask_each_time'] as bool
          : null,
      rawMap: source,
      rawJson: rawJson,
    );
  }

  /// Deep-copies [rawMap] and replaces only the bound editable keys. Unknown
  /// top-level sections and unknown keys nested in `download`/`upload`/
  /// `conflict_strategy` are preserved verbatim.
  Map<String, dynamic> buildUpdatedConfigMap() {
    final Map<String, dynamic> updated = _deepCopyJsonMap(rawMap);
    final Object? downloadRaw = updated['download'];
    final Object? uploadRaw = updated['upload'];
    final Object? conflictRaw = updated['conflict_strategy'];
    if (downloadRaw is! Map || uploadRaw is! Map || conflictRaw is! Map) {
      throw _configFormatError('原始配置不完整，无法保留未编辑字段并保存');
    }
    final Map<String, dynamic> download = _deepCopyJsonMap(downloadRaw);
    final Map<String, dynamic> upload = _deepCopyJsonMap(uploadRaw);
    final Map<String, dynamic> conflict = _deepCopyJsonMap(conflictRaw);
    download['download_dir'] = downloadDir;
    download['max_concurrent_tasks'] = downloadMaxConcurrentTasks;
    download['max_global_threads'] = downloadMaxGlobalThreads;
    download['chunk_size_mb'] = downloadChunkSizeMb;
    download['max_retries'] = downloadMaxRetries;
    upload['max_concurrent_tasks'] = uploadMaxConcurrentTasks;
    upload['max_global_threads'] = uploadMaxGlobalThreads;
    upload['chunk_size_mb'] = uploadChunkSizeMb;
    upload['max_retries'] = uploadMaxRetries;
    upload['skip_hidden_files'] = uploadSkipHiddenFiles;
    upload['skip_rapid_upload'] = uploadSkipRapidUpload;
    final originalDownload =
        DownloadConflictStrategy.tryParse(
          conflict['default_download_strategy'],
        ) ??
        DownloadConflictStrategy.overwrite;
    final originalUpload =
        UploadConflictStrategy.tryParse(conflict['default_upload_strategy']) ??
        UploadConflictStrategy.smartDedupe;
    if (downloadConflictStrategy != originalDownload) {
      conflict['default_download_strategy'] = downloadConflictStrategy.wireValue;
    }
    if (uploadConflictStrategy != originalUpload) {
      conflict['default_upload_strategy'] = uploadConflictStrategy.wireValue;
    }
    updated['download'] = download;
    updated['upload'] = upload;
    updated['conflict_strategy'] = conflict;
    return updated;
  }

  String buildUpdatedConfigJson() => jsonEncode(buildUpdatedConfigMap());
}

/// Shared local validation for real/fake settings repositories. Returns the
/// first problem message (Chinese, matching the existing repo errors) or null.
/// The UI edits only the directory and upload switches. Keep validating the
/// complete config here for callers that supply custom transfer limits.
String? transferStorageValidationMessage(TransferStorageConfig config) {
  if (config.downloadDir.trim().isEmpty) return '下载目录不能为空';
  if (config.downloadMaxConcurrentTasks <= 0) {
    return '最大同时下载任务数必须为正整数';
  }
  if (config.uploadMaxConcurrentTasks <= 0) {
    return '最大同时上传任务数必须为正整数';
  }
  if (config.downloadMaxGlobalThreads < TransferStorageLimits.threadsMin ||
      config.downloadMaxGlobalThreads > TransferStorageLimits.threadsMax) {
    return '最大全局下载线程数必须在 ${TransferStorageLimits.threadsMin}–${TransferStorageLimits.threadsMax} 之间';
  }
  if (config.uploadMaxGlobalThreads < TransferStorageLimits.threadsMin ||
      config.uploadMaxGlobalThreads > TransferStorageLimits.threadsMax) {
    return '最大全局上传线程数必须在 ${TransferStorageLimits.threadsMin}–${TransferStorageLimits.threadsMax} 之间';
  }
  if (config.downloadChunkSizeMb < TransferStorageLimits.downloadChunkMinMb ||
      config.downloadChunkSizeMb > TransferStorageLimits.downloadChunkMaxMb) {
    return '下载分片大小必须在 ${TransferStorageLimits.downloadChunkMinMb}–${TransferStorageLimits.downloadChunkMaxMb} MB 之间';
  }
  if (config.uploadChunkSizeMb < TransferStorageLimits.uploadChunkMinMb ||
      config.uploadChunkSizeMb > TransferStorageLimits.uploadChunkMaxMb) {
    return '上传分片大小必须在 ${TransferStorageLimits.uploadChunkMinMb}–${TransferStorageLimits.uploadChunkMaxMb} MB 之间';
  }
  if (config.downloadMaxRetries < TransferStorageLimits.retriesMin ||
      config.downloadMaxRetries > TransferStorageLimits.retriesMax) {
    return '下载失败重试次数必须在 ${TransferStorageLimits.retriesMin}–${TransferStorageLimits.retriesMax} 之间';
  }
  if (config.uploadMaxRetries < TransferStorageLimits.retriesMin ||
      config.uploadMaxRetries > TransferStorageLimits.retriesMax) {
    return '上传失败重试次数必须在 ${TransferStorageLimits.retriesMin}–${TransferStorageLimits.retriesMax} 之间';
  }
  return null;
}

/// Full Core configuration returned by `SettingsRepository.load()`.
class ClientConfig {
  const ClientConfig({
    required this.transferStorage,
    this.rawMap = const <String, dynamic>{},
    this.rawJson = '',
  });

  final TransferStorageConfig transferStorage;

  /// Complete unmodified config object (deep-copied on parse).
  final Map<String, dynamic> rawMap;
  final String rawJson;

  /// Parses a full `AppConfig` JSON document.
  factory ClientConfig.fromRawJson(String rawJson) {
    final Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } on FormatException catch (error) {
      throw _configFormatError('配置 JSON 解析失败：${error.message}');
    }
    if (decoded is! Map) {
      throw _configFormatError('配置格式无效：根节点必须是 JSON 对象');
    }
    final Map<String, dynamic> map = _deepCopyJsonMap(decoded);
    final TransferStorageConfig transfer = TransferStorageConfig.fromRawMap(
      map,
      rawJson: rawJson,
    );
    return ClientConfig(
      transferStorage: transfer,
      rawMap: map,
      rawJson: rawJson,
    );
  }
}

/// Result of Core `updateConfigJson`. `valid == false` still means the config
/// was saved, but the download directory check returned a warning.
class ConfigSaveResult {
  const ConfigSaveResult({
    required this.message,
    required this.valid,
    required this.exists,
    required this.isWritable,
    required this.isDirectory,
    required this.isMount,
    required this.validationMessage,
    this.details,
  });

  final String message;
  final bool valid;
  final bool exists;
  final bool isWritable;
  final bool isDirectory;
  final bool isMount;
  final String validationMessage;
  final String? details;

  bool get hasWarning => !valid;
}

/// Result of `SettingsRepository.resetToRecommended()`.
///
/// Core's generated binding currently returns a human-readable result message
/// (`resetConfigToRecommended() -> Future<String>`); in that case the
/// repository reloads `getConfigJson()` afterwards and returns that complete
/// recommended [config] here. If a binding/mock returns the full AppConfig
/// JSON directly, the repository parses it instead and skips the reload.
/// [message] is Core's original message when supplied, otherwise empty.
class ConfigResetResult {
  const ConfigResetResult({required this.config, this.message = ''});

  final ClientConfig config;
  final String message;
}

// -----------------------------------------------------------------------------
// Share-link transfer (save other people's shares into the netdisk)
// -----------------------------------------------------------------------------

/// One entry inside a previewed share link.
class SharePreviewItem {
  const SharePreviewItem({
    required this.fsId,
    required this.isDir,
    required this.path,
    required this.size,
    required this.name,
  });

  final int fsId;
  final bool isDir;
  final String path;
  final int size;
  final String name;

  String get displayName {
    final String trimmed = name.trim();
    if (trimmed.isNotEmpty) return trimmed;
    final String normalized = path.replaceAll('\\', '/');
    final String leaf = normalized.split('/').last.trim();
    return leaf.isNotEmpty ? leaf : '$fsId';
  }
}

/// Share-parse credentials returned by preview. Sensitive: keep in memory only
/// for the lifetime of the dialog/request; never log or persist.
class ShareInfo {
  const ShareInfo({
    required this.shortKey,
    required this.shareid,
    required this.uk,
    required this.bdstoken,
    required this.kind,
    this.token,
  });

  final String shortKey;
  final String shareid;
  final String uk;
  final String bdstoken;

  /// `personal` or `apaas`.
  final String kind;
  final String? token;

  @override
  String toString() => 'ShareInfo(kind: $kind)';
}

/// Preview response: root file list plus optional in-memory [shareInfo].
class SharePreview {
  const SharePreview({required this.files, this.shareInfo});

  final List<SharePreviewItem> files;
  final ShareInfo? shareInfo;
}

/// Result of [TransferRepository.createTransfer].
class CreatedTransfer {
  const CreatedTransfer({this.taskId, this.status, this.needPassword = false});

  final String? taskId;
  final String? status;
  final bool needPassword;
}

/// Wire statuses of Core transfer jobs. [unknown] keeps future statuses
/// displayable through `TransferJob.rawStatus` without crashing.
enum TransferJobStatus {
  queued('queued'),
  checkingShare('checking_share'),
  transferring('transferring'),
  transferFailed('transfer_failed'),
  transferred('transferred'),
  downloading('downloading'),
  downloadFailed('download_failed'),
  cleaning('cleaning'),
  completed('completed'),
  unknown('unknown');

  const TransferJobStatus(this.wireValue);
  final String wireValue;

  static TransferJobStatus fromWire(String raw) {
    final String value = raw.trim().toLowerCase();
    for (final TransferJobStatus status in TransferJobStatus.values) {
      if (status.wireValue == value) return status;
    }
    return unknown;
  }

  bool get isActive => switch (this) {
    queued || checkingShare || transferring || downloading || cleaning => true,
    _ => false,
  };

  bool get isTerminal => !isActive;

  bool get isFailed => this == transferFailed || this == downloadFailed;

  bool get isSuccessful => this == transferred || this == completed;
}

/// Share-link transfer task shown in the Transfers 「转存」 tab. Named
/// `TransferJob` to avoid colliding with download/upload [TransferTask].
class TransferJob {
  const TransferJob({
    required this.id,
    required this.shareUrl,
    this.password,
    required this.savePath,
    this.saveFsId = 0,
    this.autoDownload = false,
    this.localDownloadPath,
    required this.status,
    required this.rawStatus,
    this.error,
    this.downloadTaskIds = const <String>[],
    this.files = const <SharePreviewItem>[],
    this.transferredCount = 0,
    this.totalCount = 0,
    this.createdAtSeconds,
    this.updatedAtSeconds,
    this.failedDownloadIds = const <String>[],
    this.completedDownloadIds = const <String>[],
    this.downloadStartedAtSeconds,
    this.fileName,
    this.isShareDirectDownload = false,
    this.tempDir,
    this.selectedFsIds = const <int>[],
    this.ownerUid = 0,
    this.shareRootPath,
    this.isInternal = false,
    this.backupConfigId,
  });

  final String id;
  final String shareUrl;
  final String? password;
  final String savePath;
  final int saveFsId;
  final bool autoDownload;
  final String? localDownloadPath;
  final TransferJobStatus status;

  /// Original Core status string (for [TransferJobStatus.unknown] display).
  final String rawStatus;
  final String? error;
  final List<String> downloadTaskIds;
  final List<SharePreviewItem> files;
  final int transferredCount;
  final int totalCount;
  final int? createdAtSeconds;
  final int? updatedAtSeconds;
  final List<String> failedDownloadIds;
  final List<String> completedDownloadIds;
  final int? downloadStartedAtSeconds;
  final String? fileName;
  final bool isShareDirectDownload;
  final String? tempDir;
  final List<int> selectedFsIds;
  final int ownerUid;
  final String? shareRootPath;
  final bool isInternal;
  final String? backupConfigId;

  String get displayName {
    final String own = fileName?.trim() ?? '';
    if (own.isNotEmpty) return own;
    for (final SharePreviewItem item in files) {
      final String name = item.displayName.trim();
      if (name.isNotEmpty) return name;
    }
    final String url = shareUrl.trim();
    return url.isNotEmpty ? url : id;
  }

  DateTime? get createdAt => _transferDateTimeFromSeconds(createdAtSeconds);
  DateTime? get updatedAt => _transferDateTimeFromSeconds(updatedAtSeconds);
  DateTime? get downloadStartedAt =>
      _transferDateTimeFromSeconds(downloadStartedAtSeconds);

  /// `transferredCount / totalCount` clamped to 0..1; 0 when totalCount is 0.
  double get progress {
    if (totalCount <= 0) return 0;
    return (transferredCount / totalCount).clamp(0.0, 1.0).toDouble();
  }

  bool get hasTotal => totalCount > 0;
  int get failedDownloadsCount => failedDownloadIds.length;
  bool get hasDownloadTasks => downloadTaskIds.isNotEmpty;
}

// -----------------------------------------------------------------------------
// Auto backup (自动备份)
// -----------------------------------------------------------------------------

/// Backup direction. Unknown wire values stay representable so future Core
/// directions never crash the page; create only accepts the three known ones.
enum BackupDirection {
  upload('upload'),
  download('download'),
  sync('sync'),
  unknown('unknown');

  const BackupDirection(this.wireValue);
  final String wireValue;

  bool get isKnown => this != unknown;

  static BackupDirection fromWire(String raw) {
    final String value = raw.trim().toLowerCase();
    for (final BackupDirection direction in BackupDirection.values) {
      if (direction.wireValue == value && direction != unknown) {
        return direction;
      }
    }
    return unknown;
  }
}

/// Task states from Core `BackupTaskStatus` (serde `snake_case`). Operations
/// mirror Core's manager restrictions:
/// - pause: queued / preparing / transferring
/// - resume: paused
/// - cancel: queued / preparing / transferring / paused
/// - delete: completed / partially_completed / cancelled / failed
/// Unknown future states are terminal for display only and expose no actions.
enum BackupTaskStatus {
  queued('queued'),
  preparing('preparing'),
  transferring('transferring'),
  completed('completed'),
  partiallyCompleted('partially_completed'),
  cancelled('cancelled'),
  failed('failed'),
  paused('paused'),
  unknown('unknown');

  const BackupTaskStatus(this.wireValue);
  final String wireValue;

  static BackupTaskStatus fromWire(String raw) {
    final String value = raw.trim().toLowerCase();
    for (final BackupTaskStatus status in BackupTaskStatus.values) {
      if (status.wireValue == value && status != unknown) return status;
    }
    return unknown;
  }

  bool get isActive =>
      this == queued || this == preparing || this == transferring;
  bool get isPaused => this == paused;
  bool get isTerminal =>
      this == completed ||
      this == partiallyCompleted ||
      this == cancelled ||
      this == failed;

  bool get canPause => isActive;
  bool get canResume => isPaused;
  bool get canCancel => isActive || isPaused;
  bool get canDelete => isTerminal;
}

enum BackupTriggerType {
  watch('watch'),
  poll('poll'),
  manual('manual'),
  unknown('unknown');

  const BackupTriggerType(this.wireValue);
  final String wireValue;

  static BackupTriggerType fromWire(String raw) {
    final String value = raw.trim().toLowerCase();
    for (final BackupTriggerType type in BackupTriggerType.values) {
      if (type.wireValue == value && type != unknown) return type;
    }
    return unknown;
  }
}

/// One auto-backup configuration from Core's `BackupConfig` JSON.
class BackupConfig {
  const BackupConfig({
    required this.id,
    required this.name,
    required this.localPath,
    required this.remotePath,
    required this.direction,
    required this.rawDirection,
    this.watchEnabled = true,
    this.watchDebounceMs = 3000,
    this.pollEnabled = true,
    this.pollMode = 'interval',
    this.pollIntervalMinutes = 30,
    this.pollScheduleHour,
    this.pollScheduleMinute,
    this.filterIncludeExtensions = const <String>[],
    this.filterExcludeExtensions = const <String>[],
    this.filterExcludeDirectories = const <String>[],
    this.maxFileSizeBytes = 0,
    this.minFileSizeBytes = 0,
    this.encryptEnabled = false,
    this.uploadConflictStrategy,
    this.downloadConflictStrategy,
    this.syncConflictStrategy,
    this.syncInitMode,
    this.needsFullSync = false,
    this.enabled = true,
    this.createdAt,
    this.updatedAt,
    this.ownerUid,
    this.rawMap = const <String, dynamic>{},
  });

  final String id;
  final String name;
  final String localPath;
  final String remotePath;
  final BackupDirection direction;
  final String rawDirection;

  final bool watchEnabled;
  final int watchDebounceMs;
  final bool pollEnabled;
  final String pollMode;
  final int pollIntervalMinutes;
  final int? pollScheduleHour;
  final int? pollScheduleMinute;
  final List<String> filterIncludeExtensions;
  final List<String> filterExcludeExtensions;
  final List<String> filterExcludeDirectories;
  final int maxFileSizeBytes;
  final int minFileSizeBytes;
  final bool encryptEnabled;
  final String? uploadConflictStrategy;
  final String? downloadConflictStrategy;
  final String? syncConflictStrategy;
  final String? syncInitMode;
  final bool needsFullSync;
  final bool enabled;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final int? ownerUid;

  /// Original decoded JSON object, preserved for fields not surfaced in UI.
  final Map<String, dynamic> rawMap;

  String get displayName => name.trim().isNotEmpty ? name.trim() : id;

  BackupConfig copyWith({
    bool? enabled,
    DateTime? updatedAt,
    bool? encryptEnabled,
  }) {
    final bool nextEnabled = enabled ?? this.enabled;
    final bool nextEncrypt = encryptEnabled ?? this.encryptEnabled;
    final DateTime? nextUpdatedAt = updatedAt ?? this.updatedAt;
    final Map<String, dynamic> nextRaw = Map<String, dynamic>.of(rawMap);
    nextRaw['enabled'] = nextEnabled;
    nextRaw['encrypt_enabled'] = nextEncrypt;
    if (nextUpdatedAt != null) {
      nextRaw['updated_at'] = nextUpdatedAt.toIso8601String();
    }
    return BackupConfig(
      id: id,
      name: name,
      localPath: localPath,
      remotePath: remotePath,
      direction: direction,
      rawDirection: rawDirection,
      watchEnabled: watchEnabled,
      watchDebounceMs: watchDebounceMs,
      pollEnabled: pollEnabled,
      pollMode: pollMode,
      pollIntervalMinutes: pollIntervalMinutes,
      pollScheduleHour: pollScheduleHour,
      pollScheduleMinute: pollScheduleMinute,
      filterIncludeExtensions: filterIncludeExtensions,
      filterExcludeExtensions: filterExcludeExtensions,
      filterExcludeDirectories: filterExcludeDirectories,
      maxFileSizeBytes: maxFileSizeBytes,
      minFileSizeBytes: minFileSizeBytes,
      encryptEnabled: nextEncrypt,
      uploadConflictStrategy: uploadConflictStrategy,
      downloadConflictStrategy: downloadConflictStrategy,
      syncConflictStrategy: syncConflictStrategy,
      syncInitMode: syncInitMode,
      needsFullSync: needsFullSync,
      enabled: nextEnabled,
      createdAt: createdAt,
      updatedAt: nextUpdatedAt,
      ownerUid: ownerUid,
      rawMap: Map<String, dynamic>.unmodifiable(nextRaw),
    );
  }
}

/// Partial update for an existing backup config.
///
/// Only non-null fields are serialized; direction, encryption and owner are
/// intentionally absent because Core treats them as immutable after creation.
class BackupConfigPatch {
  const BackupConfigPatch({
    this.name,
    this.localPath,
    this.remotePath,
    this.watchConfig,
    this.pollConfig,
    this.filterConfig,
    this.uploadConflictStrategy,
    this.downloadConflictStrategy,
    this.syncConflictStrategy,
    this.syncInitMode,
    this.enabled,
  });

  final String? name;
  final String? localPath;
  final String? remotePath;
  final Map<String, dynamic>? watchConfig;
  final Map<String, dynamic>? pollConfig;
  final Map<String, dynamic>? filterConfig;
  final String? uploadConflictStrategy;
  final String? downloadConflictStrategy;
  final String? syncConflictStrategy;
  final String? syncInitMode;
  final bool? enabled;

  bool get isEmpty =>
      name == null &&
      localPath == null &&
      remotePath == null &&
      watchConfig == null &&
      pollConfig == null &&
      filterConfig == null &&
      uploadConflictStrategy == null &&
      downloadConflictStrategy == null &&
      syncConflictStrategy == null &&
      syncInitMode == null &&
      enabled == null;
}

/// Result of creating a backup config: the persisted config plus non-fatal
/// warnings (for example Sync + Watch implicit LocalWins notice).
class BackupCreateOutcome {
  const BackupCreateOutcome({
    required this.config,
    this.warnings = const <String>[],
  });

  final BackupConfig config;
  final List<String> warnings;
}

/// One auto-backup task from Core's `BackupTask` JSON.
class BackupTask {
  const BackupTask({
    required this.id,
    required this.configId,
    required this.status,
    required this.rawStatus,
    this.subPhase,
    this.triggerType = BackupTriggerType.unknown,
    this.rawTriggerType = '',
    this.completedCount = 0,
    this.failedCount = 0,
    this.skippedCount = 0,
    this.totalCount = 0,
    this.transferredBytes = 0,
    this.totalBytes = 0,
    this.scanProgress,
    this.createdAt,
    this.startedAt,
    this.completedAt,
    this.errorMessage,
    this.ownerUid,
  });

  final String id;
  final String configId;
  final BackupTaskStatus status;
  final String rawStatus;
  final String? subPhase;
  final BackupTriggerType triggerType;
  final String rawTriggerType;
  final int completedCount;
  final int failedCount;
  final int skippedCount;
  final int totalCount;
  final int transferredBytes;
  final int totalBytes;
  final BackupScanProgress? scanProgress;
  final DateTime? createdAt;
  final DateTime? startedAt;
  final DateTime? completedAt;
  final String? errorMessage;
  final int? ownerUid;

  bool get hasError => errorMessage?.trim().isNotEmpty ?? false;
  bool get hasScanProgress => scanProgress != null;

  /// Byte progress when byte totals are known, otherwise file-count progress;
  /// completed tasks report 100% even when Core leaves totals at zero.
  double get progress {
    if (status == BackupTaskStatus.completed) return 1;
    if (totalBytes > 0) {
      return (transferredBytes / totalBytes).clamp(0.0, 1.0).toDouble();
    }
    if (totalCount > 0) {
      return (completedCount / totalCount).clamp(0.0, 1.0).toDouble();
    }
    return 0;
  }

  bool get hasProgressTotals => totalBytes > 0 || totalCount > 0;
}

class BackupScanProgress {
  const BackupScanProgress({
    this.scannedDirs = 0,
    this.scannedFiles = 0,
    this.currentDir,
    this.lastScanAt,
  });

  final int scannedDirs;
  final int scannedFiles;
  final String? currentDir;
  final DateTime? lastScanAt;
}

/// One page of tasks for a config. Core's response carries `tasks,total,page,
/// page_size`; [hasMore] compares this page's result count with [total].
class BackupTaskPage {
  const BackupTaskPage({
    required this.tasks,
    required this.total,
    required this.page,
    required this.pageSize,
  });

  final List<BackupTask> tasks;
  final int total;
  final int page;
  final int pageSize;

  bool get hasMore => tasks.length < total;
  int get nextPage => page + 1;
}

class BackupManagerStatus {
  const BackupManagerStatus({
    this.configCount = 0,
    this.activeTaskCount = 0,
    this.watcherRunning = false,
    this.watchedPathCount = 0,
    this.pollScheduleCount = 0,
    this.encryptionEnabled = false,
  });

  final int configCount;
  final int activeTaskCount;
  final bool watcherRunning;
  final int watchedPathCount;
  final int pollScheduleCount;
  final bool encryptionEnabled;
}

class BackupEncryptionStatus {
  const BackupEncryptionStatus({
    this.enabled = false,
    this.hasKey = false,
    this.algorithm = '',
    this.keyCreatedAt,
  });

  final bool enabled;
  final bool hasKey;
  final String algorithm;
  final DateTime? keyCreatedAt;

  /// User-facing algorithm name. Core serialises the Rust Debug enum variant
  /// (`Aes256Gcm`, `ChaCha20Poly1305`); unknown strings remain unchanged.
  String get displayAlgorithm {
    switch (algorithm.trim()) {
      case 'Aes256Gcm':
      case 'AES-256-GCM':
      case 'aes-256-gcm':
        return 'AES-256-GCM';
      case 'ChaCha20Poly1305':
      case 'ChaCha20-Poly1305':
        return 'ChaCha20-Poly1305';
      default:
        return algorithm.trim();
    }
  }
}

/// Auto-backup history record totals from Core's `BackupRecordStatsDto`.
///
/// Counts are rows in the auto-backup record database: upload records,
/// download records and encryption snapshot mappings (completed and
/// incomplete). Negative wire values are defensive-clamped to zero.
class BackupRecordStats {
  const BackupRecordStats({
    int uploadCount = 0,
    int downloadCount = 0,
    int snapshotCount = 0,
  }) : uploadCount = uploadCount < 0 ? 0 : uploadCount,
       downloadCount = downloadCount < 0 ? 0 : downloadCount,
       snapshotCount = snapshotCount < 0 ? 0 : snapshotCount;

  final int uploadCount;
  final int downloadCount;
  final int snapshotCount;

  /// Sum of upload, download and snapshot record counts.
  int get total => uploadCount + downloadCount + snapshotCount;
}

/// Deletion counts returned by Core's cleanup operation.
///
/// Only record database rows are deleted; files, backup configs and tasks are
/// untouched. Negative wire values are defensive-clamped to zero.
class BackupCleanupResult {
  const BackupCleanupResult({
    int uploadDeleted = 0,
    int downloadDeleted = 0,
    int snapshotDeleted = 0,
  }) : uploadDeleted = uploadDeleted < 0 ? 0 : uploadDeleted,
       downloadDeleted = downloadDeleted < 0 ? 0 : downloadDeleted,
       snapshotDeleted = snapshotDeleted < 0 ? 0 : snapshotDeleted;

  final int uploadDeleted;
  final int downloadDeleted;
  final int snapshotDeleted;

  int get deletedTotal =>
      uploadDeleted + downloadDeleted + snapshotDeleted;
  bool get isEmpty => deletedTotal == 0;
}

/// Display/wire constants for choosing a new auto-backup encryption key.
///
/// Core only treats the exact `ChaCha20-Poly1305` string as ChaCha20-Poly1305;
/// every other value (including null/empty) falls back to AES-256-GCM. The UI
/// therefore sends `null` for AES and the exact [kBackupKeyAlgorithmChaCha]
/// string for ChaCha20-Poly1305.
const String kBackupKeyAlgorithmAes = 'AES-256-GCM';
const String kBackupKeyAlgorithmChaCha = 'ChaCha20-Poly1305';

/// Normalizes an algorithm argument for key generation/import.
///
/// Known AES spellings become `null` (Core default), known ChaCha spellings
/// become the exact wire string, and unknown values pass through trimmed so
/// Core's documented AES fallback still applies. Returns `null` when the input
/// is null/blank.
String? normalizeBackupKeyAlgorithm(String? algorithm) {
  final String raw = algorithm?.trim() ?? '';
  if (raw.isEmpty) return null;
  switch (raw.toLowerCase()) {
    case 'aes-256-gcm':
    case 'aes256gcm':
    case 'aes_256_gcm':
      return null;
    case 'chacha20-poly1305':
    case 'chacha20poly1305':
    case 'chacha20_poly1305':
      return kBackupKeyAlgorithmChaCha;
    default:
      return raw;
  }
}

/// Plaintext backup master key material returned by Core's generate/export.
///
/// High sensitivity: the key is only held transiently in the reveal dialog
/// state for display/copy and is never persisted or written to logs. [toString]
/// is permanently redacted so accidental debug output cannot leak the plaintext
/// (mirrors the Rust DTO's `[REDACTED]` Debug implementation).
class BackupKeyMaterial {
  const BackupKeyMaterial({required this.key});

  final String key;

  @override
  String toString() => 'BackupKeyMaterial([REDACTED])';
}

// -----------------------------------------------------------------------------
// Share sync (分享同步)
// -----------------------------------------------------------------------------

enum ShareSyncTargetKind {
  netdisk('netdisk'),
  local('local'),
  unknown('unknown');

  const ShareSyncTargetKind(this.wireValue);
  final String wireValue;

  static ShareSyncTargetKind fromWire(String raw) {
    final String value = raw.trim().toLowerCase();
    for (final ShareSyncTargetKind kind in ShareSyncTargetKind.values) {
      if (kind.wireValue == value && kind != unknown) return kind;
    }
    return unknown;
  }
}

enum ShareSyncLocalMode {
  shareDirect('share_direct'),
  transferAndDownload('transfer_and_download'),
  unknown('unknown');

  const ShareSyncLocalMode(this.wireValue);
  final String wireValue;

  static ShareSyncLocalMode fromWire(String raw) {
    final String value = raw.trim().toLowerCase();
    for (final ShareSyncLocalMode mode in ShareSyncLocalMode.values) {
      if (mode.wireValue == value && mode != unknown) return mode;
    }
    return unknown;
  }
}

enum ShareSyncConflictStrategy {
  overwrite('overwrite'),
  versioned('versioned'),
  skip('skip'),
  unknown('unknown');

  const ShareSyncConflictStrategy(this.wireValue);
  final String wireValue;

  bool get isKnown => this != unknown;

  static ShareSyncConflictStrategy fromWire(String raw) {
    final String value = raw.trim().toLowerCase();
    for (final ShareSyncConflictStrategy strategy
        in ShareSyncConflictStrategy.values) {
      if (strategy.wireValue == value && strategy != unknown) return strategy;
    }
    return unknown;
  }
}

enum ShareSyncPollMode {
  interval('interval'),
  scheduled('scheduled'),
  cron('cron'),
  disabled('disabled'),
  unknown('unknown');

  const ShareSyncPollMode(this.wireValue);
  final String wireValue;

  static ShareSyncPollMode fromWire(String raw) {
    final String value = raw.trim().toLowerCase();
    for (final ShareSyncPollMode mode in ShareSyncPollMode.values) {
      if (mode.wireValue == value && mode != unknown) return mode;
    }
    return unknown;
  }
}

enum ShareSyncRunStatus {
  running('running'),
  completed('completed'),
  completedWithErrors('completed_with_errors'),
  failed('failed'),
  interrupted('interrupted'),
  cancelled('cancelled'),
  unknown('unknown');

  const ShareSyncRunStatus(this.wireValue);
  final String wireValue;

  bool get isActive => this == running;
  bool get isTerminal =>
      this == completed ||
      this == completedWithErrors ||
      this == failed ||
      this == interrupted ||
      this == cancelled;

  static ShareSyncRunStatus fromWire(String raw) {
    final String value = raw.trim().toLowerCase();
    for (final ShareSyncRunStatus status in ShareSyncRunStatus.values) {
      if (status.wireValue == value && status != unknown) return status;
    }
    return unknown;
  }
}

enum ShareSyncAction {
  added('added'),
  modified('modified'),
  removed('removed'),
  skipped('skipped'),
  excluded('excluded'),
  unknown('unknown');

  const ShareSyncAction(this.wireValue);
  final String wireValue;

  static ShareSyncAction fromWire(String raw) {
    final String value = raw.trim().toLowerCase();
    for (final ShareSyncAction action in ShareSyncAction.values) {
      if (action.wireValue == value && action != unknown) return action;
    }
    return unknown;
  }
}

enum ShareSyncItemStatus {
  pending('pending'),
  transferring('transferring'),
  downloading('downloading'),
  deleting('deleting'),
  completed('completed'),
  failed('failed'),
  skipped('skipped'),
  excluded('excluded'),
  unknown('unknown');

  const ShareSyncItemStatus(this.wireValue);
  final String wireValue;

  static ShareSyncItemStatus fromWire(String raw) {
    final String value = raw.trim().toLowerCase();
    for (final ShareSyncItemStatus status in ShareSyncItemStatus.values) {
      if (status.wireValue == value && status != unknown) return status;
    }
    return unknown;
  }
}

/// A sync target: netdisk (`remote_path`) or local (`local_path` + mode).
/// Unknown future `kind` values are preserved with [rawKind] and [rawMap].
class ShareSyncTarget {
  const ShareSyncTarget({
    required this.kind,
    required this.rawKind,
    this.remotePath = '',
    this.localPath = '',
    this.saveFsId = 0,
    this.accountUid,
    this.conflictStrategyRaw,
    this.downloadUid,
    this.useDefaultDownloadAccount = false,
    this.mode = ShareSyncLocalMode.shareDirect,
    this.rawMode = 'share_direct',
    this.rawMap = const <String, dynamic>{},
  });

  final ShareSyncTargetKind kind;
  final String rawKind;
  final String remotePath;
  final String localPath;
  final int saveFsId;
  final int? accountUid;
  final String? conflictStrategyRaw;
  final int? downloadUid;
  final bool useDefaultDownloadAccount;
  final ShareSyncLocalMode mode;
  final String rawMode;
  final Map<String, dynamic> rawMap;

  bool get isNetdisk => kind == ShareSyncTargetKind.netdisk;
  bool get isLocal => kind == ShareSyncTargetKind.local;

  String get displayPath {
    if (isLocal) return localPath;
    if (isNetdisk) return remotePath;
    if (remotePath.trim().isNotEmpty) return remotePath;
    return localPath;
  }
}

class ShareSyncPollConfig {
  const ShareSyncPollConfig({
    this.enabled = true,
    this.mode = ShareSyncPollMode.interval,
    this.rawMode = 'interval',
    this.intervalSecs = 1800,
    this.scheduleHour,
    this.scheduleMinute,
    this.cronExpr,
    this.rawMap = const <String, dynamic>{},
  });

  final bool enabled;
  final ShareSyncPollMode mode;
  final String rawMode;
  final int intervalSecs;
  final int? scheduleHour;
  final int? scheduleMinute;
  final String? cronExpr;

  /// Original decoded poll object (for preserving unknown future fields when
  /// an interval update is sent back to Core).
  final Map<String, dynamic> rawMap;
}

class ShareSyncSubscription {
  const ShareSyncSubscription({
    required this.id,
    this.ownerUid = 0,
    required this.name,
    required this.shareUrl,
    this.password,
    this.includePaths = const <String>[],
    this.excludePatterns = const <String>[],
    this.excludeRegexPatterns = const <String>[],
    this.includePatterns = const <String>[],
    this.includeRegexPatterns = const <String>[],
    this.excludePaths = const <String>[],
    this.targets = const <ShareSyncTarget>[],
    this.conflictStrategy = ShareSyncConflictStrategy.overwrite,
    this.rawConflictStrategy = 'overwrite',
    this.deleteMissing = false,
    this.pollConfig = const ShareSyncPollConfig(),
    this.enabled = true,
    this.maxConcurrentTransfers,
    this.consecutiveLinkFailures = 0,
    this.linkInvalid = false,
    this.linkInvalidReason,
    this.createdAt,
    this.updatedAt,
    this.rawMap = const <String, dynamic>{},
  });

  final String id;
  final int ownerUid;
  final String name;
  final String shareUrl;

  /// Secret passcode; keep in memory only and never display/log it.
  final String? password;
  final List<String> includePaths;
  final List<String> excludePatterns;
  final List<String> excludeRegexPatterns;
  final List<String> includePatterns;
  final List<String> includeRegexPatterns;
  final List<String> excludePaths;
  final List<ShareSyncTarget> targets;
  final ShareSyncConflictStrategy conflictStrategy;
  final String rawConflictStrategy;
  final bool deleteMissing;
  final ShareSyncPollConfig pollConfig;
  final bool enabled;
  final int? maxConcurrentTransfers;
  final int consecutiveLinkFailures;
  final bool linkInvalid;
  final String? linkInvalidReason;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final Map<String, dynamic> rawMap;

  String get displayName => name.trim().isNotEmpty ? name.trim() : id;
  bool get hasPassword => password?.trim().isNotEmpty ?? false;
  bool get needsResume => linkInvalid || consecutiveLinkFailures > 0;
  bool get hasLinkWarning =>
      linkInvalid ||
      consecutiveLinkFailures > 0 ||
      (linkInvalidReason?.trim().isNotEmpty ?? false);

  int get includeRuleCount =>
      includePaths.length +
      includePatterns.length +
      includeRegexPatterns.length;
  int get excludeRuleCount =>
      excludePatterns.length +
      excludeRegexPatterns.length +
      excludePaths.length;

  ShareSyncSubscription copyWith({
    String? name,
    String? shareUrl,
    Object? password = _shareSyncUnset,
    List<String>? includePaths,
    List<String>? excludePatterns,
    List<String>? excludeRegexPatterns,
    List<String>? includePatterns,
    List<String>? includeRegexPatterns,
    List<String>? excludePaths,
    List<ShareSyncTarget>? targets,
    ShareSyncConflictStrategy? conflictStrategy,
    String? rawConflictStrategy,
    bool? deleteMissing,
    ShareSyncPollConfig? pollConfig,
    bool? enabled,
    int? consecutiveLinkFailures,
    bool? linkInvalid,
    Object? linkInvalidReason = _shareSyncUnset,
    DateTime? updatedAt,
  }) {
    final bool nextEnabled = enabled ?? this.enabled;
    final bool nextLinkInvalid = linkInvalid ?? this.linkInvalid;
    final String? nextReason = identical(linkInvalidReason, _shareSyncUnset)
        ? this.linkInvalidReason
        : linkInvalidReason as String?;
    final DateTime? nextUpdatedAt = updatedAt ?? this.updatedAt;
    final Map<String, dynamic> nextRaw = Map<String, dynamic>.of(rawMap);
    nextRaw['enabled'] = nextEnabled;
    nextRaw['link_invalid'] = nextLinkInvalid;
    nextRaw['link_invalid_reason'] = nextReason;
    if (nextUpdatedAt != null) {
      nextRaw['updated_at'] = nextUpdatedAt.toIso8601String();
    }
    return ShareSyncSubscription(
      id: id,
      ownerUid: ownerUid,
      name: name ?? this.name,
      shareUrl: shareUrl ?? this.shareUrl,
      password: identical(password, _shareSyncUnset)
          ? this.password
          : password as String?,
      includePaths: includePaths ?? this.includePaths,
      excludePatterns: excludePatterns ?? this.excludePatterns,
      excludeRegexPatterns: excludeRegexPatterns ?? this.excludeRegexPatterns,
      includePatterns: includePatterns ?? this.includePatterns,
      includeRegexPatterns: includeRegexPatterns ?? this.includeRegexPatterns,
      excludePaths: excludePaths ?? this.excludePaths,
      targets: targets ?? this.targets,
      conflictStrategy: conflictStrategy ?? this.conflictStrategy,
      rawConflictStrategy: rawConflictStrategy ?? this.rawConflictStrategy,
      deleteMissing: deleteMissing ?? this.deleteMissing,
      pollConfig: pollConfig ?? this.pollConfig,
      enabled: nextEnabled,
      maxConcurrentTransfers: maxConcurrentTransfers,
      consecutiveLinkFailures:
          consecutiveLinkFailures ?? this.consecutiveLinkFailures,
      linkInvalid: nextLinkInvalid,
      linkInvalidReason: nextReason,
      createdAt: createdAt,
      updatedAt: nextUpdatedAt,
      rawMap: Map<String, dynamic>.unmodifiable(nextRaw),
    );
  }
}

const Object _shareSyncUnset = Object();

class ShareSyncRun {
  const ShareSyncRun({
    required this.id,
    this.startedAt,
    this.finishedAt,
    required this.status,
    required this.rawStatus,
    this.totalCount = 0,
    this.addedCount = 0,
    this.modifiedCount = 0,
    this.removedCount = 0,
    this.unchangedCount = 0,
    this.failedCount = 0,
    this.skippedCount = 0,
    this.overwrittenCount = 0,
    this.excludedCount = 0,
    this.excludedTruncated = false,
    this.error,
    this.phase,
    this.rawMap = const <String, dynamic>{},
  });

  final String id;
  final DateTime? startedAt;
  final DateTime? finishedAt;
  final ShareSyncRunStatus status;
  final String rawStatus;
  final int totalCount;
  final int addedCount;
  final int modifiedCount;
  final int removedCount;
  final int unchangedCount;
  final int failedCount;
  final int skippedCount;
  final int overwrittenCount;
  final int excludedCount;
  final bool excludedTruncated;
  final String? error;
  final String? phase;
  final Map<String, dynamic> rawMap;

  bool get isActive => status.isActive;
  bool get isTerminal => status.isTerminal;
  bool get hasError => error?.trim().isNotEmpty ?? false;
}

class ShareSyncRunFacets {
  const ShareSyncRunFacets({
    this.statusCounts = const <String, int>{},
    this.actionCounts = const <String, int>{},
  });

  final Map<String, int> statusCounts;
  final Map<String, int> actionCounts;
  bool get isEmpty => statusCounts.isEmpty && actionCounts.isEmpty;
}

class ShareSyncRunItem {
  const ShareSyncRunItem({
    required this.id,
    required this.path,
    required this.action,
    required this.rawAction,
    required this.target,
    required this.status,
    required this.rawStatus,
    this.transferTaskId,
    this.downloadTaskId,
    this.versionedOldPath,
    this.error,
    this.reason,
    this.rawMap = const <String, dynamic>{},
  });

  final int id;
  final String path;
  final ShareSyncAction action;
  final String rawAction;
  final String target;
  final ShareSyncItemStatus status;
  final String rawStatus;
  final String? transferTaskId;
  final String? downloadTaskId;
  final String? versionedOldPath;
  final String? error;
  final String? reason;
  final Map<String, dynamic> rawMap;

  bool get hasError => error?.trim().isNotEmpty ?? false;
  bool get hasReason => reason?.trim().isNotEmpty ?? false;
}

class ShareSyncRunDetail {
  const ShareSyncRunDetail({
    required this.run,
    required this.items,
    required this.itemTotalCount,
    required this.itemPage,
    required this.itemPageSize,
    required this.facets,
  });

  final ShareSyncRun run;
  final List<ShareSyncRunItem> items;
  final int itemTotalCount;
  final int itemPage;
  final int itemPageSize;
  final ShareSyncRunFacets facets;
}

class ShareSyncRunItemsPage {
  const ShareSyncRunItemsPage({
    required this.items,
    required this.total,
    required this.page,
    required this.pageSize,
    required this.facets,
  });

  final List<ShareSyncRunItem> items;
  final int total;
  final int page;
  final int pageSize;
  final ShareSyncRunFacets facets;
}

class ShareSyncSubtask {
  const ShareSyncSubtask({
    required this.taskId,
    required this.name,
    required this.kind,
    required this.status,
    this.downloaded = 0,
    this.total = 0,
    this.progress = 0,
    this.speed = 0,
    this.etaSeconds,
    this.parentTaskId,
    this.ownerUid = 0,
  });

  final String taskId;
  final String name;

  /// `transfer` (transfer phase) or `download` (download phase); raw preserved.
  final String kind;
  final String status;
  final int downloaded;
  final int total;

  /// Percentage 0..100 as emitted by Core; clamped for display.
  final double progress;
  final int speed;
  final int? etaSeconds;
  final String? parentTaskId;
  final int ownerUid;

  double get fraction => (progress / 100).clamp(0.0, 1.0).toDouble();
}

class ShareSyncDeleteResult {
  const ShareSyncDeleteResult({required this.deleted});
  final String deleted;
}

class ShareSyncResumeResult {
  const ShareSyncResumeResult({
    required this.subscriptionId,
    required this.resumed,
  });
  final String subscriptionId;
  final bool resumed;
}

class ShareSyncTriggerResult {
  const ShareSyncTriggerResult({
    required this.subscriptionId,
    required this.triggered,
    this.runId,
    this.resumedExisting = false,
    this.pendingResume = false,
  });
  final String subscriptionId;
  final bool triggered;
  final String? runId;
  final bool resumedExisting;
  final bool pendingResume;
}

class ShareSyncCancelResult {
  const ShareSyncCancelResult({
    required this.subscriptionId,
    required this.runId,
    required this.cancelled,
  });
  final String subscriptionId;
  final String runId;
  final bool cancelled;
}

class ShareSyncCronPreview {
  const ShareSyncCronPreview({
    required this.valid,
    this.description,
    this.error,
    this.nextRuns = const <String>[],
    this.utcOffsetMinutes = 0,
  });
  final bool valid;
  final String? description;
  final String? error;
  final List<String> nextRuns;
  final int utcOffsetMinutes;
}

/// Partial update patch for `UpdateShareSubscriptionRequest`. Only provided
/// fields are serialized by [FfiShareSyncRepository.updateSubscription].
class ShareSyncSubscriptionPatch {
  const ShareSyncSubscriptionPatch({
    this.name,
    this.shareUrl,
    this.password,
    this.clearPassword = false,
    this.includePaths,
    this.excludePatterns,
    this.excludeRegexPatterns,
    this.includePatterns,
    this.includeRegexPatterns,
    this.excludePaths,
    this.targets,
    this.conflictStrategy,
    this.deleteMissing,
    this.pollConfig,
    this.enabled,
  });

  final String? name;
  final String? shareUrl;
  final String? password;
  final bool clearPassword;
  final List<String>? includePaths;
  final List<String>? excludePatterns;
  final List<String>? excludeRegexPatterns;
  final List<String>? includePatterns;
  final List<String>? includeRegexPatterns;
  final List<String>? excludePaths;
  final List<ShareSyncTarget>? targets;
  final ShareSyncConflictStrategy? conflictStrategy;
  final bool? deleteMissing;
  final ShareSyncPollConfig? pollConfig;
  final bool? enabled;

  bool get isEmpty =>
      name == null &&
      shareUrl == null &&
      password == null &&
      !clearPassword &&
      includePaths == null &&
      excludePatterns == null &&
      excludeRegexPatterns == null &&
      includePatterns == null &&
      includeRegexPatterns == null &&
      excludePaths == null &&
      targets == null &&
      conflictStrategy == null &&
      deleteMissing == null &&
      pollConfig == null &&
      enabled == null;
}
