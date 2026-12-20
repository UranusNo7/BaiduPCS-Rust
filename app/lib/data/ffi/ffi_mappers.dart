import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;

import '../file_kind_inference.dart';
import '../models.dart';

// Keep the historical import surface working for callers/tests that imported
// these helpers from ffi_mappers.dart.
export '../remote_paths.dart'
    show normalizeRemotePath, remoteParentPath, remoteChildPath;

/// Largest signed 64-bit integer; byte counters and speeds are clamped to it
/// so a corrupt/oversized `u64` from Core can never overflow Dart's `int`.
const int _maxSafeInt = 0x7fffffffffffffff;

/// Safely converts a non-negative `BigInt` from FFI into `int`.
///
/// Negative values collapse to 0 and values above `int` max are clamped.
int bigIntToSafeInt(BigInt? value) {
  if (value == null || value <= BigInt.zero) return 0;
  final BigInt max = BigInt.from(_maxSafeInt);
  return value > max ? _maxSafeInt : value.toInt();
}

/// Maps a [rust.FileItemDto] to the UI [FileEntry].
///
/// * `id` is the decimal string of `fsId`.
/// * `name` prefers the decrypted `originalName` (encrypted entries).
/// * kind is folder for directories, otherwise inferred from the display name.
/// * [parentId] and [location] are supplied by the caller because they differ
///   between directory listings (current folder identifier) and search results
///   (parent path).
FileEntry mapFileItemToEntry(
  rust.FileItemDto item, {
  required String parentId,
  required String location,
}) {
  final String? originalName = item.originalName;
  final String displayName = (originalName != null && originalName.isNotEmpty)
      ? originalName
      : item.name;
  final FileKind kind = item.isDir
      ? FileKind.folder
      : inferFileKind(displayName);
  return FileEntry(
    id: item.fsId.toString(),
    name: displayName,
    kind: kind,
    size: bigIntToSafeInt(item.size),
    modifiedAt: DateTime.fromMillisecondsSinceEpoch(item.serverMtime * 1000),
      parentId: parentId,
      path: item.path,
      location: location,
      fsId: bigIntToSafeInt(item.fsId),
    );
  }

/// Maps a Core download task status string to the UI enum.
///
/// `pending` waits in the queue; both active states (`downloading`,
/// `decrypting`) count as running. Unknown future statuses fall back to
/// queued so one new state cannot break the whole list.
TransferStatus downloadStatusToTransferStatus(String status) {
  return switch (status.trim().toLowerCase()) {
    'pending' => TransferStatus.queued,
    'downloading' || 'decrypting' => TransferStatus.running,
    'paused' => TransferStatus.paused,
    'completed' => TransferStatus.completed,
    'failed' => TransferStatus.failed,
    _ => TransferStatus.queued,
  };
}

/// Maps a [rust.DownloadTaskDto] to the UI [TransferTask].
TransferTask mapDownloadTask(rust.DownloadTaskDto task) {
  return TransferTask(
    id: task.id,
    name: task.fileName,
    kind: TransferKind.download,
    status: downloadStatusToTransferStatus(task.status),
    bytesDone: bigIntToSafeInt(task.downloadedSize),
    bytesTotal: bigIntToSafeInt(task.totalSize),
    speedBytesPerSecond: bigIntToSafeInt(task.speed).toDouble(),
    location: task.localPath,
    errorMessage: task.error,
    createdAtSeconds: _safeSeconds(task.createdAt),
    completedAtSeconds: _safeNullableSeconds(task.completedAt),
  );
}

/// Maps a Core folder-download status onto the shared transfer UI enum.
///
/// `scanning` and `downloading` are active (running); `cancelled` is mapped to
/// failed (terminal and non-running — cancelled records are normally removed
/// by Core right after cancel, so this is only a defensive fallback). Unknown
/// future states fall back to queued instead of breaking the whole list.
TransferStatus downloadFolderStatusToTransferStatus(String status) {
  return switch (status.trim().toLowerCase()) {
    'scanning' || 'downloading' => TransferStatus.running,
    'paused' => TransferStatus.paused,
    'completed' => TransferStatus.completed,
    'failed' || 'cancelled' => TransferStatus.failed,
    _ => TransferStatus.queued,
  };
}

String? _trimmedOrNull(String? value) {
  final String trimmed = value?.trim() ?? '';
  return trimmed.isEmpty ? null : trimmed;
}

int _safeSeconds(int value) => bigIntToSafeInt(BigInt.from(value));

int? _safeNullableSeconds(int? value) =>
    value == null ? null : bigIntToSafeInt(BigInt.from(value));

/// Maps one Core mixed-download DTO (`getAllDownloadsMixed`) to a
/// [TransferTask], preserving Core's cross-kind order.
///
/// * `kind == "file"` keeps the legacy file-download field semantics
///   (`localPath` as location, `status` via [downloadStatusToTransferStatus]).
/// * `kind == "folder"` carries folder metadata (`isFolder`, file counters,
///   scan info, failure reason); `remotePath` becomes [TransferTask.location],
///   `totalSize`/`downloadedSize`/`speed` are aggregate values. A missing
///   `error` falls back to `failureReason`; a cancelled folder (normally
///   already removed) gets the synthetic reason `cancelled` so it can never
///   look like a running task.
/// * Unknown/future `kind` values return null so callers can skip just that
///   item without breaking the rest of the list.
TransferTask? mapMixedDownloadItem(rust.MixedDownloadItemDto item) {
  switch (item.kind.trim().toLowerCase()) {
    case 'file':
      return TransferTask(
        id: item.id,
        name: item.name,
        kind: TransferKind.download,
        status: downloadStatusToTransferStatus(item.status),
        bytesDone: bigIntToSafeInt(item.downloadedSize),
        bytesTotal: bigIntToSafeInt(item.totalSize),
        speedBytesPerSecond: bigIntToSafeInt(item.speed).toDouble(),
        location: item.localPath,
        errorMessage: item.error,
        createdAtSeconds: _safeSeconds(item.createdAt),
        completedAtSeconds: _safeNullableSeconds(item.completedAt),
      );
    case 'folder':
      final String normalizedStatus = item.status.trim().toLowerCase();
      final String? error = _trimmedOrNull(item.error);
      final String? rawReason = _trimmedOrNull(item.failureReason);
      final String? effectiveReason =
          rawReason ?? (normalizedStatus == 'cancelled' ? 'cancelled' : null);
      return TransferTask(
        id: item.id,
        name: item.name,
        kind: TransferKind.download,
        status: downloadFolderStatusToTransferStatus(item.status),
        bytesDone: bigIntToSafeInt(item.downloadedSize),
        bytesTotal: bigIntToSafeInt(item.totalSize),
        speedBytesPerSecond: bigIntToSafeInt(item.speed).toDouble(),
        location: item.remotePath,
        errorMessage: error ?? effectiveReason,
        isFolder: true,
        completedFiles: item.completedFiles == null
            ? null
            : bigIntToSafeInt(item.completedFiles),
        totalFiles: item.totalFiles == null
            ? null
            : bigIntToSafeInt(item.totalFiles),
        createdCount: item.createdCount == null
            ? null
            : bigIntToSafeInt(item.createdCount),
        scanning: normalizedStatus == 'scanning',
        scanCompleted: item.scanCompleted,
        scanProgress: _trimmedOrNull(item.scanProgress),
        failureReason: effectiveReason,
        createdAtSeconds: _safeSeconds(item.createdAt),
        completedAtSeconds: _safeNullableSeconds(item.completedAt),
      );
    default:
      return null;
  }
}

/// Maps a Core upload task status string onto the UI enum.
///
/// `pending` waits in the queue; `checking_rapid`, `encrypting` and
/// `uploading` are active states. Both completion states
/// (`completed`, `rapid_upload_success`) map to completed. Unknown future
/// statuses fall back to queued.
TransferStatus uploadStatusToTransferStatus(String status) {
  return switch (status.trim().toLowerCase()) {
    'pending' => TransferStatus.queued,
    'checking_rapid' || 'encrypting' || 'uploading' => TransferStatus.running,
    'paused' => TransferStatus.paused,
    'completed' || 'rapid_upload_success' => TransferStatus.completed,
    'failed' => TransferStatus.failed,
    _ => TransferStatus.queued,
  };
}

/// Maps a [rust.UploadTaskDto] to the UI [TransferTask].
TransferTask mapUploadTask(rust.UploadTaskDto task) {
  return TransferTask(
    id: task.id,
    name: task.fileName,
    kind: TransferKind.upload,
    status: uploadStatusToTransferStatus(task.status),
    bytesDone: bigIntToSafeInt(task.uploadedSize),
    bytesTotal: bigIntToSafeInt(task.totalSize),
    speedBytesPerSecond: bigIntToSafeInt(task.speed).toDouble(),
    location: task.remotePath,
    errorMessage: task.error,
    isRapidUpload:
        task.isRapidUpload ||
        task.status.trim().toLowerCase() == 'rapid_upload_success',
    encryptEnabled: task.encryptEnabled,
  );
}

/// Maps Core's per-task batch upload operation result, preserving each item's
/// success flag and error text (including a missing/null error on failures).
UploadBatchResult mapUploadBatchResult(rust.UploadBatchResultDto result) {
  return UploadBatchResult(
    total: result.total,
    successCount: result.successCount,
    failedCount: result.failedCount,
    items: List<UploadBatchItem>.unmodifiable(
      result.results.map(
        (rust.UploadBatchItemDto item) => UploadBatchItem(
          taskId: item.taskId,
          success: item.success,
          error: item.error,
        ),
      ),
    ),
  );
}

/// Maps Core's per-item batch download result. Item order is preserved exactly
/// as Core returned it; callers must match outcomes by taskId, not position.
DownloadBatchResult mapDownloadBatchResult(rust.DownloadBatchResultDto result) {
  return DownloadBatchResult(
    total: result.total,
    successCount: result.successCount,
    failedCount: result.failedCount,
    items: List<DownloadBatchItem>.unmodifiable(
      result.results.map(
        (rust.DownloadBatchItemDto item) => DownloadBatchItem(
          taskId: item.taskId,
          success: item.success,
          error: item.error,
        ),
      ),
    ),
  );
}

/// Maps Core's folder-upload scan status DTO. Counters are defensively
/// normalized (negative -> 0); `status` keeps the raw string so the scan
/// controller can continue polling unknown future values up to its cap.
UploadScanStatus mapScanStatus(rust.ScanStatusDto status) {
  int nonNegative(int value) => value < 0 ? 0 : value;
  return UploadScanStatus(
    scanTaskId: status.scanTaskId,
    status: status.status,
    scannedFiles: nonNegative(status.scannedFiles),
    createdTasks: nonNegative(status.createdTasks),
    skippedDuplicates: nonNegative(status.skippedDuplicates),
    totalSize: bigIntToSafeInt(status.totalSize),
    ownerUid: status.ownerUid?.toString(),
  );
}

// -----------------------------------------------------------------------------
// Share-link transfer (转存) mappings
// -----------------------------------------------------------------------------

SharePreviewItem mapSharedFileItem(rust.SharedFileDto file) {
  return SharePreviewItem(
    fsId: bigIntToSafeInt(file.fsId),
    isDir: file.isDir,
    path: file.path,
    size: bigIntToSafeInt(file.size),
    name: file.name,
  );
}

ShareInfo mapShareInfo(rust.PreviewShareInfoDto info) {
  return ShareInfo(
    shortKey: info.shortKey,
    shareid: info.shareid,
    uk: info.uk,
    bdstoken: info.bdstoken,
    kind: info.kind,
    token: info.token,
  );
}

SharePreview mapSharePreview(rust.PreviewShareResultDto result) {
  return SharePreview(
    files: List<SharePreviewItem>.unmodifiable(
      result.files.map(mapSharedFileItem),
    ),
    shareInfo: result.shareInfo == null
        ? null
        : mapShareInfo(result.shareInfo!),
  );
}

CreatedTransfer mapCreatedTransfer(rust.CreateTransferResultDto result) {
  final String? taskId = _trimmedOrNull(result.taskId);
  final String? status = _trimmedOrNull(result.status);
  return CreatedTransfer(
    taskId: taskId,
    status: status,
    needPassword: result.needPassword,
  );
}

TransferJob mapTransferJob(rust.TransferTaskDto task) {
  final String rawStatus = task.status.trim();
  return TransferJob(
    id: task.id,
    shareUrl: task.shareUrl,
    password: _trimmedOrNull(task.password),
    savePath: task.savePath,
    saveFsId: bigIntToSafeInt(task.saveFsId),
    autoDownload: task.autoDownload,
    localDownloadPath: _trimmedOrNull(task.localDownloadPath),
    status: TransferJobStatus.fromWire(rawStatus),
    rawStatus: rawStatus,
    error: _trimmedOrNull(task.error),
    downloadTaskIds: List<String>.unmodifiable(
      task.downloadTaskIds
          .map((String id) => id.trim())
          .where((String id) => id.isNotEmpty),
    ),
    files: List<SharePreviewItem>.unmodifiable(
      task.files.map(mapSharedFileItem),
    ),
    transferredCount: task.transferredCount < 0 ? 0 : task.transferredCount,
    totalCount: task.totalCount < 0 ? 0 : task.totalCount,
    createdAtSeconds: _safeSeconds(task.createdAt),
    updatedAtSeconds: _safeSeconds(task.updatedAt),
    failedDownloadIds: List<String>.unmodifiable(task.failedDownloadIds),
    completedDownloadIds: List<String>.unmodifiable(task.completedDownloadIds),
    downloadStartedAtSeconds: _safeNullableSeconds(task.downloadStartedAt),
    fileName: _trimmedOrNull(task.fileName),
    isShareDirectDownload: task.isShareDirectDownload,
    tempDir: _trimmedOrNull(task.tempDir),
    selectedFsIds: List<int>.unmodifiable(
      task.selectedFsIds.map((BigInt id) => bigIntToSafeInt(id)),
    ),
    ownerUid: bigIntToSafeInt(task.ownerUid),
    shareRootPath: _trimmedOrNull(task.shareRootPath),
    isInternal: task.isInternal,
    backupConfigId: _trimmedOrNull(task.backupConfigId),
  );
}

/// Maps a signed-in Core user (`getCurrentUser` / poll / cookie login).
AuthUser mapAuthUser(rust.AuthUserDto user) {
  return AuthUser(
    uid: user.uid.toString(),
    username: user.username,
    nickname: user.nickname,
    avatarUrl: user.avatarUrl,
    vipType: user.vipType,
    vipLevel: user.vipLevel,
    totalSpace: user.totalSpace == null
        ? null
        : bigIntToSafeInt(user.totalSpace),
    usedSpace: user.usedSpace == null ? null : bigIntToSafeInt(user.usedSpace),
    loginTime: user.loginTime <= 0 ? 0 : user.loginTime,
  );
}

/// Maps one account entry from `listAccounts` (used for account switching).
AuthUser mapAccountInfo(rust.AccountInfoDto account) {
  return AuthUser(
    uid: account.uid.toString(),
    username: account.username,
    nickname: account.nickname,
    avatarUrl: account.avatarUrl,
    vipType: account.vipType,
    vipLevel: account.vipLevel,
    totalSpace: account.totalSpace == null
        ? null
        : bigIntToSafeInt(account.totalSpace),
    usedSpace: account.usedSpace == null
        ? null
        : bigIntToSafeInt(account.usedSpace),
    loginTime: account.loginTime <= 0 ? 0 : account.loginTime,
  );
}

/// Maps Core's QR polling status string onto the UI enum.
///
/// Unknown / future status strings are treated as `failed` so polling stops
/// and the user can refresh instead of looping forever on an unknown state.
QrLoginState mapQrLoginState(String status) {
  return switch (status.trim().toLowerCase()) {
    'waiting' => QrLoginState.waiting,
    'scanned' => QrLoginState.scanned,
    'success' => QrLoginState.success,
    'expired' => QrLoginState.expired,
    'failed' => QrLoginState.failed,
    _ => QrLoginState.failed,
  };
}

/// Maps a Core offline-download task DTO to the UI [CloudDlTask].
///
/// Status codes are classified by [OfflineTaskStatus.fromStatusCode] (the
/// status text from Core is kept untouched for display); byte counters and
/// Unix-second timestamps go through the safe BigInt conversion, and the
/// native task id is converted to the platform `int`.
CloudDlTask mapCloudDlTask(rust.CloudDlTaskDto task) {
  return CloudDlTask(
    taskId: task.taskId.toInt(),
    status: OfflineTaskStatus.fromStatusCode(task.status),
    statusText: task.statusText.trim(),
    fileSize: bigIntToSafeInt(task.fileSize),
    finishedSize: bigIntToSafeInt(task.finishedSize),
    createTimeSeconds: bigIntToSafeInt(task.createTime),
    startTimeSeconds: bigIntToSafeInt(task.startTime),
    finishTimeSeconds: bigIntToSafeInt(task.finishTime),
    savePath: task.savePath,
    sourceUrl: task.sourceUrl,
    taskName: task.taskName,
    odType: task.odType,
    result: task.result,
    ownerUid: task.ownerUid?.toString(),
  );
}

/// Maps a Core issued-share record DTO to [ShareRecord].
///
/// `shareId` is kept as a decimal string (BigInt never loses precision);
/// the generated `fsIds` is Flutter-Rust-Bridge's strict generalized
/// `Int64List` (elements are [BigInt]), converted into an unmodifiable Dart
/// `List<int>` through the safe BigInt helper; `expiredTime` and optional view
/// counters use the same safe conversion.
ShareRecord mapShareRecord(rust.ShareRecordDto record) {
  return ShareRecord(
    shareId: record.shareId.toString(),
    fsIds: List<int>.unmodifiable(
      record.fsIds.map((BigInt id) => bigIntToSafeInt(id)),
    ),
    shortLink: record.shortlink,
    status: record.status,
    public: record.public,
    typicalCategory: record.typicalCategory,
    typicalPath: record.typicalPath,
    expiredType: record.expiredType,
    expiredTimeSeconds: _safeSeconds(record.expiredTime),
    viewCount: record.viewCount,
    downloadCount: _safeNullableSeconds(record.downloadCount),
    transferCount: _safeNullableSeconds(record.transferCount),
  );
}

/// Maps one per-share result of [rust.ShareModifyExpireDto.results].
ShareExpireItemResult mapShareExpireItem(rust.ShareExpireItemDto item) {
  return ShareExpireItemResult(
    shareId: item.shareId.toString(),
    success: item.success,
    expiredType: item.expiredType,
    expiredTimeSeconds: _safeNullableSeconds(item.expiredTime),
    expireDate: _trimmedOrNull(item.expireDate),
    error: _trimmedOrNull(item.error),
  );
}
