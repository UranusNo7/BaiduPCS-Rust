import 'dart:async';

import 'fake_backend.dart';
import 'models.dart';
import 'repositories.dart';

/// In-memory implementations of the repository contracts.
///
/// They intentionally contain no UI logic: every method forwards to
/// [FakeBackend], which plays the role of the Rust Core for Stage 3.
class FakeFilesRepository
    implements
        FilesRepository,
        PagedFilesRepository,
        CloudFileOperationsRepository {
  FakeFilesRepository(this._backend);

  final FakeBackend _backend;

  @override
  Future<DirectoryListing> listDirectory(String folderId) =>
      _backend.listDirectory(folderId);

  @override
  Future<List<FileEntry>> search(String query) => _backend.search(query);

  @override
  Future<DirectoryListing> listDirectoryPage(
    String folderId, {
    required int page,
    int pageSize = kFilesPageSize,
  }) => _backend.listDirectoryPage(folderId, page: page, pageSize: pageSize);

  @override
  Future<FileSearchPage> searchPage(
    String query, {
    required int page,
    int num = kFilesPageSize,
  }) => _backend.searchPage(query, page: page, num: num);

  @override
  Future<void> rename(String fileId, String newName) =>
      _backend.rename(fileId, newName);

  @override
  Future<void> delete(List<String> fileIds) => _backend.delete(fileIds);

  @override
  Future<void> createFolder(String parentId, String name) =>
      _backend.createFolder(parentId, name);

  @override
  Future<String> remotePathForFolder(String folderId) =>
      _backend.remotePathForFolder(folderId);

  @override
  Future<CloudFileOperationResult> copyFiles(
    List<String> fileIds, {
    required String destPath,
    required CloudFileConflictPolicy policy,
  }) => _backend.copyFiles(fileIds, destPath: destPath, policy: policy);

  @override
  Future<CloudFileOperationResult> moveFiles(
    List<String> fileIds, {
    required String destPath,
    required CloudFileConflictPolicy policy,
  }) => _backend.moveFiles(fileIds, destPath: destPath, policy: policy);
}

class FakeTransfersRepository
    implements
        TransfersRepository,
        BatchUploadsRepository,
        BatchDownloadsRepository {
  FakeTransfersRepository(this._backend);

  final FakeBackend _backend;

  @override
  Future<List<TransferTask>> list(TransferKind kind) =>
      _backend.listTasks(kind);

  @override
  Future<TransferTask> pause(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) => _backend.pauseTask(taskId);

  @override
  Future<TransferTask> resume(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) => _backend.resumeTask(taskId);

  @override
  Future<TransferTask> retry(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) => _backend.retryTask(taskId);

  @override
  Future<void> remove(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) => _backend.removeTask(taskId);

  @override
  Future<List<TransferTask>> enqueueDownloads(List<FileEntry> entries) =>
      _backend.enqueueDownloads(entries);

  @override
  Future<UploadFilesResult> enqueueUploadFiles({
    required List<String> localPaths,
    required String remoteDirectory,
    bool encrypt = false,
    String? conflictStrategy,
    bool? skipRapidUpload,
  }) => _backend.enqueueUploadFiles(
    localPaths: localPaths,
    remoteDirectory: remoteDirectory,
    encrypt: encrypt,
    conflictStrategy: conflictStrategy,
    skipRapidUpload: skipRapidUpload,
  );

  @override
  Future<String> enqueueFolderUpload({
    required String localFolder,
    required String remoteFolder,
    bool encrypt = false,
    String? conflictStrategy,
    bool? skipRapidUpload,
  }) => _backend.enqueueFolderUpload(
    localFolder: localFolder,
    remoteFolder: remoteFolder,
    encrypt: encrypt,
    conflictStrategy: conflictStrategy,
    skipRapidUpload: skipRapidUpload,
  );

  @override
  Future<UploadScanStatus> getScanStatus({required String scanTaskId}) =>
      _backend.getScanStatus(scanTaskId: scanTaskId);

  @override
  Future<void> cancelScan({required String scanTaskId}) =>
      _backend.cancelScan(scanTaskId: scanTaskId);

  @override
  Future<int> clearCompletedUploads() => _backend.clearCompletedUploads();

  @override
  Future<int> clearFailedUploads() => _backend.clearFailedUploads();

  @override
  Future<UploadBatchResult> batchPauseUploads(List<String> taskIds) =>
      _backend.batchPauseUploads(taskIds);

  @override
  Future<UploadBatchResult> batchResumeUploads(List<String> taskIds) =>
      _backend.batchResumeUploads(taskIds);

  @override
  Future<UploadBatchResult> batchDeleteUploads(List<String> taskIds) =>
      _backend.batchDeleteUploads(taskIds);

  @override
  Future<DownloadBatchResult> batchPauseDownloads(List<String> taskIds) =>
      _backend.batchPauseDownloads(taskIds);

  @override
  Future<DownloadBatchResult> batchResumeDownloads(List<String> taskIds) =>
      _backend.batchResumeDownloads(taskIds);

  @override
  Future<DownloadBatchResult> batchDeleteDownloads(
    List<String> taskIds, {
    bool? deleteFiles,
  }) => _backend.batchDeleteDownloads(taskIds, deleteFiles: deleteFiles);
}

/// Simulates Core startup and reconnects.
///
/// The status starts as `initializing`, becomes `connected` after
/// [initialDelay], and replays that transition when [reconnect] is called.
class FakeCoreStatusRepository implements CoreStatusRepository {
  FakeCoreStatusRepository({
    Duration initialDelay = const Duration(milliseconds: 1100),
    this.reconnectDelay = const Duration(milliseconds: 850),
    this.version = '2.4.2',
  }) : _status = CoreStatus.initializing {
    _timer = Timer(initialDelay, _markConnected);
  }

  final Duration reconnectDelay;
  final String version;
  final StreamController<CoreStatus> _controller =
      StreamController<CoreStatus>.broadcast(sync: true);

  CoreStatus _status;
  Timer? _timer;
  bool _disposed = false;

  @override
  CoreStatus get current => _status;

  @override
  Stream<CoreStatus> watch() => _controller.stream;

  @override
  Future<void> reconnect() async {
    if (_disposed) return;
    _timer?.cancel();
    _emit(const CoreStatus(state: CoreConnectionState.initializing));
    _timer = Timer(reconnectDelay, _markConnected);
  }

  void _markConnected() {
    if (_disposed) return;
    _emit(CoreStatus(state: CoreConnectionState.connected, version: version));
  }

  void _emit(CoreStatus next) {
    _status = next;
    if (!_controller.isClosed) _controller.add(next);
  }

  /// Releases timers and stream resources. Wired to `ref.onDispose`.
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _controller.close();
  }
}
