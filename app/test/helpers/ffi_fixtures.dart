import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;

/// Builders for generated FFI DTOs used by the repository unit tests. They are
/// plain Dart objects and never touch the native Rust library.
rust.FileItemDto ffiFileItem({
  int fsId = 1001,
  String path = '/docs/report.pdf',
  String? name,
  int size = 1024,
  bool isDir = false,
  int category = 1,
  int serverMtime = 1765724400,
  bool isEncrypted = false,
  bool isEncryptedFolder = false,
  String? originalName,
  int? originalSize,
}) {
  final List<String> segments = path.split('/');
  return rust.FileItemDto(
    fsId: BigInt.from(fsId),
    path: path,
    name: name ?? (segments.isEmpty ? path : segments.last),
    size: BigInt.from(size),
    isDir: isDir,
    category: category,
    serverMtime: serverMtime,
    isEncrypted: isEncrypted,
    isEncryptedFolder: isEncryptedFolder,
    originalName: originalName,
    originalSize: originalSize == null ? null : BigInt.from(originalSize),
  );
}

rust.FileListDto ffiFileList({
  List<rust.FileItemDto> items = const <rust.FileItemDto>[],
  String dir = '/',
  int page = 1,
  int? total,
  bool hasMore = false,
}) {
  return rust.FileListDto(
    items: items,
    dir: dir,
    page: page,
    total: total ?? items.length,
    hasMore: hasMore,
  );
}

rust.FileSearchDto ffiFileSearch({
  List<rust.FileItemDto> items = const <rust.FileItemDto>[],
  bool hasMore = false,
}) {
  return rust.FileSearchDto(items: items, hasMore: hasMore);
}

rust.CreateFolderResultDto ffiCreateFolder({
  int fsId = 500,
  required String path,
  bool isDir = true,
}) {
  return rust.CreateFolderResultDto(
    fsId: BigInt.from(fsId),
    path: path,
    isDir: isDir,
  );
}

rust.DeleteFilesResultDto ffiDeleteResult({
  int deletedCount = 1,
  List<String> failedPaths = const <String>[],
}) {
  return rust.DeleteFilesResultDto(
    deletedCount: deletedCount,
    failedPaths: failedPaths,
  );
}

rust.FileOperationItemRefDto ffiOpRef(String from, String to) =>
    rust.FileOperationItemRefDto(from: from, to: to);

rust.FileOperationFailedItemDto ffiOpFailed({
  String from = '/a.pdf',
  String to = '/b.pdf',
  int errorCode = -8,
  bool isDir = false,
}) {
  return rust.FileOperationFailedItemDto(
    from: from,
    to: to,
    errorCode: errorCode,
    isDir: isDir,
  );
}

rust.FileOperationResultDto ffiOperationResult({
  String kind = 'success',
  int taskid = 0,
  int total = 1,
  String? message,
  int? errno,
  int? taskErrno,
  bool stillRunning = false,
  List<rust.FileOperationFailedItemDto> failedItems =
      const <rust.FileOperationFailedItemDto>[],
  List<rust.FileOperationItemRefDto> items =
      const <rust.FileOperationItemRefDto>[],
}) {
  return rust.FileOperationResultDto(
    kind: kind,
    taskid: taskid,
    total: total,
    message: message,
    errno: errno,
    taskErrno: taskErrno,
    stillRunning: stillRunning,
    failedItems: failedItems,
    items: items,
  );
}

rust.DownloadTaskDto ffiDownloadTask({
  String id = 'dl-1',
  String fileName = 'report.pdf',
  int ownerUid = 42,
  String remotePath = '/docs/report.pdf',
  String localPath = r'C:\Downloads\report.pdf',
  int totalSize = 1048576,
  int downloadedSize = 524288,
  String status = 'downloading',
  int speed = 102400,
  String? error,
}) {
  return rust.DownloadTaskDto(
    id: id,
    fileName: fileName,
    ownerUid: BigInt.from(ownerUid),
    remotePath: remotePath,
    localPath: localPath,
    totalSize: BigInt.from(totalSize),
    downloadedSize: BigInt.from(downloadedSize),
    status: status,
    speed: BigInt.from(speed),
    error: error,
    createdAt: 1765724400,
  );
}

/// Builder for a generated mixed-download DTO (file or folder item).
rust.MixedDownloadItemDto ffiMixedDownloadItem({
  String kind = 'file',
  String id = 'dl-1',
  String name = 'report.pdf',
  int ownerUid = 42,
  String remotePath = '/docs/report.pdf',
  String localPath = r'C:\Downloads\report.pdf',
  int totalSize = 1048576,
  int downloadedSize = 524288,
  String status = 'downloading',
  int speed = 102400,
  String? error,
  int createdAt = 1765724400,
  int? completedAt,
  String? groupId,
  int? totalFiles,
  int? completedFiles,
  int? createdCount,
  bool? scanCompleted,
  String? scanProgress,
  String? failureReason,
  int? startedAt,
  String? transferTaskId,
}) {
  return rust.MixedDownloadItemDto(
    kind: kind,
    id: id,
    name: name,
    ownerUid: BigInt.from(ownerUid),
    remotePath: remotePath,
    localPath: localPath,
    totalSize: BigInt.from(totalSize),
    downloadedSize: BigInt.from(downloadedSize),
    status: status,
    speed: BigInt.from(speed),
    error: error,
    createdAt: createdAt,
    completedAt: completedAt,
    groupId: groupId,
    totalFiles: totalFiles == null ? null : BigInt.from(totalFiles),
    completedFiles: completedFiles == null ? null : BigInt.from(completedFiles),
    createdCount: createdCount == null ? null : BigInt.from(createdCount),
    scanCompleted: scanCompleted,
    scanProgress: scanProgress,
    failureReason: failureReason,
    startedAt: startedAt,
    transferTaskId: transferTaskId,
  );
}

rust.UploadTaskDto ffiUploadTask({
  String id = 'up-1',
  String fileName = '报告.pdf',
  String localPath = r'C:\Users\demo\报告.pdf',
  String remotePath = '/工作文档/报告.pdf',
  int totalSize = 1048576,
  int uploadedSize = 524288,
  String status = 'uploading',
  int speed = 102400,
  String? error,
  int createdAt = 1765724400,
  int? completedAt,
  String? groupId,
  bool isRapidUpload = false,
  bool encryptEnabled = false,
}) {
  return rust.UploadTaskDto(
    id: id,
    fileName: fileName,
    localPath: localPath,
    remotePath: remotePath,
    totalSize: BigInt.from(totalSize),
    uploadedSize: BigInt.from(uploadedSize),
    status: status,
    speed: BigInt.from(speed),
    error: error,
    createdAt: createdAt,
    completedAt: completedAt,
    groupId: groupId,
    isRapidUpload: isRapidUpload,
    encryptEnabled: encryptEnabled,
  );
}

rust.BatchDownloadFailedDto ffiBatchFailed(String path, String reason) =>
    rust.BatchDownloadFailedDto(path: path, reason: reason);

rust.BatchDownloadResultDto ffiBatchResult({
  List<String> taskIds = const <String>[],
  List<String> folderTaskIds = const <String>[],
  List<rust.BatchDownloadFailedDto> failed =
      const <rust.BatchDownloadFailedDto>[],
}) {
  return rust.BatchDownloadResultDto(
    taskIds: taskIds,
    folderTaskIds: folderTaskIds,
    failed: failed,
  );
}
