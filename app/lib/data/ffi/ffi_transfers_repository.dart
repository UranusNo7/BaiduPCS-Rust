import 'dart:io';

import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models.dart';
import '../remote_paths.dart';
import '../repositories.dart';
import 'ffi_errors.dart';
import 'ffi_mappers.dart';

typedef GetAllDownloadsMixedCall =
    Future<List<rust.MixedDownloadItemDto>> Function({BigInt? filterUid});

typedef PauseFolderDownloadCall =
    Future<void> Function({required String folderId});

typedef ResumeFolderDownloadCall =
    Future<void> Function({required String folderId});

typedef CancelFolderDownloadCall =
    Future<void> Function({
      required String folderId,
      required bool deleteFiles,
    });

typedef PauseDownloadCall =
    Future<rust.DownloadTaskDto> Function({required String taskId});

typedef ResumeDownloadCall =
    Future<rust.DownloadTaskDto> Function({required String taskId});

typedef DeleteDownloadCall =
    Future<void> Function({required String taskId, required bool deleteFile});

typedef CreateBatchDownloadCall =
    Future<rust.BatchDownloadResultDto> Function({
      required List<rust.BatchDownloadItemInput> items,
      required String targetDir,
      String? conflictStrategy,
      BigInt? uid,
    });

typedef ListUploadsCall =
    Future<List<rust.UploadTaskDto>> Function({BigInt? uid});

typedef PauseUploadCall =
    Future<rust.UploadTaskDto> Function({required String taskId});

typedef ResumeUploadCall =
    Future<rust.UploadTaskDto> Function({required String taskId});

typedef DeleteUploadCall = Future<void> Function({required String taskId});

typedef CreateUploadFileCall =
    Future<String> Function({
      required String localPath,
      required String remotePath,
      required bool encrypt,
      String? conflictStrategy,
      bool? skipRapidUpload,
      BigInt? uid,
    });

typedef CreateFolderUploadCall =
    Future<rust.ScanStartDto> Function({
      required String localFolder,
      required String remoteFolder,
      required bool encrypt,
      String? conflictStrategy,
      bool? skipRapidUpload,
      BigInt? uid,
    });

typedef GetScanStatusCall =
    Future<rust.ScanStatusDto> Function({required String scanTaskId});

typedef CancelScanCall = Future<void> Function({required String scanTaskId});

typedef ClearCompletedUploadsCall = Future<int> Function({BigInt? uid});

typedef ClearFailedUploadsCall = Future<int> Function({BigInt? uid});

typedef BatchPauseUploadsCall =
    Future<rust.UploadBatchResultDto> Function({
      List<String>? taskIds,
      bool? all,
      BigInt? uid,
    });

typedef BatchResumeUploadsCall =
    Future<rust.UploadBatchResultDto> Function({
      List<String>? taskIds,
      bool? all,
      BigInt? uid,
    });

typedef BatchDeleteUploadsCall =
    Future<rust.UploadBatchResultDto> Function({
      List<String>? taskIds,
      bool? all,
      BigInt? uid,
    });

typedef BatchPauseDownloadsCall =
    Future<rust.DownloadBatchResultDto> Function({
      List<String>? taskIds,
      bool? all,
      BigInt? uid,
    });

typedef BatchResumeDownloadsCall =
    Future<rust.DownloadBatchResultDto> Function({
      List<String>? taskIds,
      bool? all,
      BigInt? uid,
    });

typedef BatchDeleteDownloadsCall =
    Future<rust.DownloadBatchResultDto> Function({
      List<String>? taskIds,
      bool? all,
      bool? deleteFiles,
      BigInt? uid,
    });

/// Resolves the local directory that new downloads are saved into.
typedef DownloadDirectoryResolver = Future<String> Function();

/// Resolves the platform download directory without hard-coding a path.
///
/// Uses `getDownloadsDirectory()` when the platform provides one, otherwise
/// falls back to `<application documents>/downloads`. The returned directory
/// is created by [FfiTransfersRepository.enqueueDownloads]. The optional
/// getters exist so the fallback selection can be unit-tested without the
/// path_provider platform channel.
Future<String> resolveDefaultDownloadDirectory({
  Future<Directory?> Function()? getDownloads,
  Future<Directory> Function()? getDocuments,
}) async {
  final Future<Directory?> Function() downloads =
      getDownloads ?? getDownloadsDirectory;
  final Future<Directory> Function() documents =
      getDocuments ?? getApplicationDocumentsDirectory;

  Directory? directory;
  try {
    directory = await downloads();
  } catch (_) {
    directory = null;
  }
  if (directory != null) return directory.path;
  final Directory documentsDirectory = await documents();
  return p.join(documentsDirectory.path, 'downloads');
}

/// The set of generated FFI functions used by [FfiTransfersRepository].
///
/// Defaults point at the generated top-level functions; unit tests inject a
/// fake instance so no native library is required.
class FfiTransfersApi {
  const FfiTransfersApi({
    this.getAllDownloadsMixed = rust.getAllDownloadsMixed,
    this.pauseFolderDownload = rust.pauseFolderDownload,
    this.resumeFolderDownload = rust.resumeFolderDownload,
    this.cancelFolderDownload = rust.cancelFolderDownload,
    this.pauseDownload = rust.pauseDownload,
    this.resumeDownload = rust.resumeDownload,
    this.deleteDownload = rust.deleteDownload,
    this.createBatchDownload = rust.createBatchDownload,
    this.listUploads = rust.listUploads,
    this.pauseUpload = rust.pauseUpload,
    this.resumeUpload = rust.resumeUpload,
    this.deleteUpload = rust.deleteUpload,
    this.createUploadFile = rust.createUploadFile,
    this.createFolderUpload = rust.createFolderUpload,
    this.getScanStatus = rust.getScanStatus,
    this.cancelScan = rust.cancelScan,
    this.clearCompletedUploads = rust.clearCompletedUploads,
    this.clearFailedUploads = rust.clearFailedUploads,
    this.batchPauseUploads = rust.batchPauseUploads,
    this.batchResumeUploads = rust.batchResumeUploads,
    this.batchDeleteUploads = rust.batchDeleteUploads,
    this.batchPauseDownloads = rust.batchPauseDownloads,
    this.batchResumeDownloads = rust.batchResumeDownloads,
    this.batchDeleteDownloads = rust.batchDeleteDownloads,
  });

  final GetAllDownloadsMixedCall getAllDownloadsMixed;
  final PauseFolderDownloadCall pauseFolderDownload;
  final ResumeFolderDownloadCall resumeFolderDownload;
  final CancelFolderDownloadCall cancelFolderDownload;
  final PauseDownloadCall pauseDownload;
  final ResumeDownloadCall resumeDownload;
  final DeleteDownloadCall deleteDownload;
  final CreateBatchDownloadCall createBatchDownload;
  final ListUploadsCall listUploads;
  final PauseUploadCall pauseUpload;
  final ResumeUploadCall resumeUpload;
  final DeleteUploadCall deleteUpload;
  final CreateUploadFileCall createUploadFile;
  final CreateFolderUploadCall createFolderUpload;
  final GetScanStatusCall getScanStatus;
  final CancelScanCall cancelScan;
  final ClearCompletedUploadsCall clearCompletedUploads;
  final ClearFailedUploadsCall clearFailedUploads;
  final BatchPauseUploadsCall batchPauseUploads;
  final BatchResumeUploadsCall batchResumeUploads;
  final BatchDeleteUploadsCall batchDeleteUploads;
  final BatchPauseDownloadsCall batchPauseDownloads;
  final BatchResumeDownloadsCall batchResumeDownloads;
  final BatchDeleteDownloadsCall batchDeleteDownloads;
}

/// Transfers repository backed by the Rust Core download and upload use cases.
///
/// * [list] dispatches to `getAllDownloadsMixed` (files + folder downloads in
///   Core's created-at-descending order) / `listUploads`. Unknown mixed item
///   kinds are skipped defensively.
/// * [pause] / [resume] / [retry] / [remove] route by [TransferKind]; download
///   tasks additionally route by [isFolder] (or the folder ids remembered from
///   the latest mixed snapshot):
///   * file tasks keep the legacy single-file FFI calls (`pauseDownload`,
///     `resumeDownload`, `deleteDownload`);
///   * folder tasks call `pauseFolderDownload`, `resumeFolderDownload` (retry
///     of a failed folder also resumes it) and `cancelFolderDownload` with
///     `deleteFiles: false` (keep already-downloaded local files). Folder
///     controls return `void`, so the repository returns the remembered folder
///     task with an optimistic status; Core's `folder` events / the next list
///     refresh provide the authoritative snapshot.
/// * [enqueueUploadFiles] creates one upload task per local file (encrypt
///   defaults to off; conflict strategy / rapid-upload settings use Core's
///   global defaults) so partial failures are reported per file. Target remote
///   path = `<remoteDirectory>/<basename(localPath)>`.
/// * [enqueueFolderUpload] starts Core's asynchronous recursive folder scan
///   and returns its `scanTaskId`.
class FfiTransfersRepository
    implements
        TransfersRepository,
        BatchUploadsRepository,
        BatchDownloadsRepository {
  FfiTransfersRepository({
    FfiTransfersApi? api,
    DownloadDirectoryResolver? resolveDownloadDirectory,
  }) : _api = api ?? const FfiTransfersApi(),
       _resolveDownloadDirectory =
           resolveDownloadDirectory ?? resolveDefaultDownloadDirectory;

  final FfiTransfersApi _api;
  final DownloadDirectoryResolver _resolveDownloadDirectory;

  /// Folder-download tasks from the latest successful mixed list; used to
  /// dispatch controls and to synthesize the optimistic result of void folder
  /// FFI calls (Core emits `folder` events that trigger an authoritative
  /// silent refresh through the controller).
  final Map<String, TransferTask> _folderTasksById = <String, TransferTask>{};

  bool _isFolderDownload(String taskId, {required bool isFolder}) =>
      isFolder || _folderTasksById.containsKey(taskId);

  List<TransferTask> _mapMixedDownloads(List<rust.MixedDownloadItemDto> items) {
    final List<TransferTask> tasks = <TransferTask>[];
    for (final rust.MixedDownloadItemDto item in items) {
      final TransferTask? task = mapMixedDownloadItem(item);
      if (task != null) tasks.add(task);
    }
    _folderTasksById
      ..clear()
      ..addEntries(
        tasks
            .where((TransferTask task) => task.isFolder)
            .map(
              (TransferTask task) =>
                  MapEntry<String, TransferTask>(task.id, task),
            ),
      );
    return tasks;
  }

  TransferTask _folderActionSuccess(
    String taskId, {
    required TransferStatus status,
    bool clearErrors = false,
  }) {
    final TransferTask? existing = _folderTasksById[taskId];
    if (existing != null) {
      final TransferTask updated = existing.copyWith(
        status: status,
        speedBytesPerSecond: 0,
        clearError: clearErrors,
        clearFailureReason: clearErrors,
        scanning: false,
      );
      _folderTasksById[taskId] = updated;
      return updated;
    }
    return TransferTask(
      id: taskId,
      name: taskId,
      kind: TransferKind.download,
      status: status,
      bytesDone: 0,
      bytesTotal: 0,
      speedBytesPerSecond: 0,
      location: '',
      isFolder: true,
    );
  }

  @override
  Future<List<TransferTask>> list(TransferKind kind) async {
    switch (kind) {
      case TransferKind.download:
        final List<rust.MixedDownloadItemDto> items = await guardFfi(
          () => _api.getAllDownloadsMixed(),
        );
        return _mapMixedDownloads(items);
      case TransferKind.upload:
        final List<rust.UploadTaskDto> tasks = await guardFfi(
          () => _api.listUploads(),
        );
        return tasks.map(mapUploadTask).toList(growable: false);
    }
  }

  @override
  Future<TransferTask> pause(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) async {
    switch (kind) {
      case TransferKind.download:
        if (_isFolderDownload(taskId, isFolder: isFolder)) {
          await guardFfi(() => _api.pauseFolderDownload(folderId: taskId));
          return _folderActionSuccess(taskId, status: TransferStatus.paused);
        }
        final rust.DownloadTaskDto task = await guardFfi(
          () => _api.pauseDownload(taskId: taskId),
        );
        return mapDownloadTask(task);
      case TransferKind.upload:
        final rust.UploadTaskDto task = await guardFfi(
          () => _api.pauseUpload(taskId: taskId),
        );
        return mapUploadTask(task);
    }
  }

  @override
  Future<TransferTask> resume(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) async {
    switch (kind) {
      case TransferKind.download:
        if (_isFolderDownload(taskId, isFolder: isFolder)) {
          await guardFfi(() => _api.resumeFolderDownload(folderId: taskId));
          return _folderActionSuccess(taskId, status: TransferStatus.running);
        }
        final rust.DownloadTaskDto task = await guardFfi(
          () => _api.resumeDownload(taskId: taskId),
        );
        return mapDownloadTask(task);
      case TransferKind.upload:
        final rust.UploadTaskDto task = await guardFfi(
          () => _api.resumeUpload(taskId: taskId),
        );
        return mapUploadTask(task);
    }
  }

  /// Core decides whether a failed task can be resumed; any rejection is
  /// surfaced as a [CoreException] for the page to display.
  @override
  Future<TransferTask> retry(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) async {
    switch (kind) {
      case TransferKind.download:
        if (_isFolderDownload(taskId, isFolder: isFolder)) {
          await guardFfi(() => _api.resumeFolderDownload(folderId: taskId));
          return _folderActionSuccess(
            taskId,
            status: TransferStatus.running,
            clearErrors: true,
          );
        }
        final rust.DownloadTaskDto task = await guardFfi(
          () => _api.resumeDownload(taskId: taskId),
        );
        return mapDownloadTask(task);
      case TransferKind.upload:
        final rust.UploadTaskDto task = await guardFfi(
          () => _api.resumeUpload(taskId: taskId),
        );
        return mapUploadTask(task);
    }
  }

  @override
  Future<void> remove(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) async {
    switch (kind) {
      case TransferKind.download:
        if (_isFolderDownload(taskId, isFolder: isFolder)) {
          await guardFfi(
            () =>
                _api.cancelFolderDownload(folderId: taskId, deleteFiles: false),
          );
          _folderTasksById.remove(taskId);
          return;
        }
        await guardFfi(
          () => _api.deleteDownload(taskId: taskId, deleteFile: false),
        );
        return;
      case TransferKind.upload:
        // Deleting an upload task never deletes the local source file.
        await guardFfi(() => _api.deleteUpload(taskId: taskId));
        return;
    }
  }

  @override
  Future<List<TransferTask>> enqueueDownloads(List<FileEntry> entries) async {
    if (entries.isEmpty) return const <TransferTask>[];

    final List<rust.BatchDownloadItemInput> items =
        <rust.BatchDownloadItemInput>[];
    for (final FileEntry entry in entries) {
      final BigInt? fsId = BigInt.tryParse(entry.id);
      if (fsId == null) {
        throw const CoreException(
          code: 'invalid_argument',
          message: '无法识别的文件标识，请刷新文件列表后重试',
          retryable: false,
        );
      }
      items.add(
        rust.BatchDownloadItemInput(
          fsId: fsId,
          path: entry.path,
          name: entry.name,
          isDir: entry.isFolder,
          size: BigInt.from(entry.size),
        ),
      );
    }

    final String targetDir;
    try {
      targetDir = await _resolveDownloadDirectory();
      await Directory(targetDir).create(recursive: true);
    } catch (error) {
      throw CoreException(
        code: 'storage_unavailable',
        message: '无法访问本地下载目录：$error',
        retryable: true,
      );
    }

    final rust.BatchDownloadResultDto result = await guardFfi(
      () => _api.createBatchDownload(items: items, targetDir: targetDir),
    );

    // Complete failure: nothing (neither file nor folder tasks) was created,
    // so surface the per-item reasons to the user.
    if (result.taskIds.isEmpty &&
        result.folderTaskIds.isEmpty &&
        result.failed.isNotEmpty) {
      final String reasons = result.failed
          .map(
            (rust.BatchDownloadFailedDto failure) =>
                failure.reason.trim().isEmpty
                ? failure.path
                : '${failure.path}：${failure.reason}',
          )
          .join('；');
      throw CoreException(
        code: 'download_create_failed',
        message: '创建下载任务失败：$reasons',
        retryable: true,
      );
    }

    // Nothing created (everything skipped or every item failed, the latter
    // already thrown above) → no list call needed.
    if (result.taskIds.isEmpty && result.folderTaskIds.isEmpty) {
      return const <TransferTask>[];
    }

    // Created file AND folder tasks both appear in Core's mixed list now.
    final List<rust.MixedDownloadItemDto> mixedItems = await guardFfi(
      () => _api.getAllDownloadsMixed(),
    );
    final List<TransferTask> all = _mapMixedDownloads(mixedItems);
    final Set<String> wanted = <String>{
      ...result.taskIds,
      ...result.folderTaskIds,
    };
    // Partial failures are not dropped silently from the successful set: the
    // created tasks are still returned below so the calling flow can report
    // the correct count for both files and folders.
    return <TransferTask>[
      for (final TransferTask task in all)
        if (wanted.contains(task.id)) task,
    ];
  }

  @override
  Future<UploadFilesResult> enqueueUploadFiles({
    required List<String> localPaths,
    required String remoteDirectory,
    bool encrypt = false,
    String? conflictStrategy,
    bool? skipRapidUpload,
  }) async {
    final String? strategy = _validatedUploadConflictStrategy(conflictStrategy);
    if (localPaths.isEmpty) return const UploadFilesResult();
    final List<String> created = <String>[];
    final List<UploadFailure> failures = <UploadFailure>[];
    final Set<String> seen = <String>{};

    for (final String raw in localPaths) {
      final String localPath = raw.trim();
      if (localPath.isEmpty || !seen.add(localPath)) continue;
      final String fileName = localBaseName(localPath);
      if (fileName.isEmpty) {
        failures.add(
          UploadFailure(
            fileName: localPath,
            message: '无法识别本地文件名',
            code: 'invalid_argument',
          ),
        );
        continue;
      }
      final String remotePath = remoteChildPath(remoteDirectory, fileName);
      try {
        final String taskId = await guardFfi(
          () => _api.createUploadFile(
            localPath: localPath,
            remotePath: remotePath,
            encrypt: encrypt,
            conflictStrategy: strategy,
            skipRapidUpload: skipRapidUpload,
          ),
        );
        if (taskId.trim().isEmpty) {
          failures.add(
            UploadFailure(
              fileName: fileName,
              message: 'Core 未返回上传任务标识，请重试。',
              code: 'upload_create_failed',
            ),
          );
        } else {
          created.add(taskId);
        }
      } on CoreException catch (error) {
        failures.add(
          UploadFailure(
            fileName: fileName,
            message: error.message,
            code: error.code,
          ),
        );
      }
    }

    return UploadFilesResult(
      createdTaskIds: List<String>.unmodifiable(created),
      failures: List<UploadFailure>.unmodifiable(failures),
    );
  }

  @override
  Future<String> enqueueFolderUpload({
    required String localFolder,
    required String remoteFolder,
    bool encrypt = false,
    String? conflictStrategy,
    bool? skipRapidUpload,
  }) async {
    final String? strategy = _validatedUploadConflictStrategy(conflictStrategy);
    final rust.ScanStartDto start = await guardFfi(
      () => _api.createFolderUpload(
        localFolder: localFolder,
        remoteFolder: remoteFolder,
        encrypt: encrypt,
        conflictStrategy: strategy,
        skipRapidUpload: skipRapidUpload,
      ),
    );
    final String scanTaskId = start.scanTaskId.trim();
    if (scanTaskId.isEmpty) {
      throw const CoreException(
        code: 'upload_scan_failed',
        message: 'Core 未返回文件夹扫描标识，请重试。',
        retryable: true,
      );
    }
    return scanTaskId;
  }

  /// Validates the optional upload conflict strategy locally before any FFI
  /// call. `null` means "follow the global Core default"; otherwise only the
  /// three backend wire values are accepted.
  String? _validatedUploadConflictStrategy(String? raw) {
    if (raw == null) return null;
    final UploadConflictStrategy? parsed = UploadConflictStrategy.tryParse(raw);
    if (parsed == null) {
      throw CoreException(
        code: 'invalid_argument',
        message: '不支持的冲突策略：$raw',
        retryable: false,
      );
    }
    return parsed.wireValue;
  }

  @override
  Future<UploadScanStatus> getScanStatus({required String scanTaskId}) async {
    final String id = scanTaskId.trim();
    if (id.isEmpty) {
      throw const CoreException(
        code: 'invalid_argument',
        message: '扫描任务标识不能为空',
        retryable: false,
      );
    }
    final rust.ScanStatusDto dto = await guardFfi(
      () => _api.getScanStatus(scanTaskId: id),
    );
    return mapScanStatus(dto);
  }

  @override
  Future<void> cancelScan({required String scanTaskId}) async {
    final String id = scanTaskId.trim();
    if (id.isEmpty) {
      throw const CoreException(
        code: 'invalid_argument',
        message: '扫描任务标识不能为空',
        retryable: false,
      );
    }
    await guardFfi(() => _api.cancelScan(scanTaskId: id));
  }

  @override
  Future<int> clearCompletedUploads() async {
    final int count = await guardFfi(() => _api.clearCompletedUploads());
    return count < 0 ? 0 : count;
  }

  @override
  Future<int> clearFailedUploads() async {
    final int count = await guardFfi(() => _api.clearFailedUploads());
    return count < 0 ? 0 : count;
  }

  /// Sends only explicit, normalized task ids to Core's upload batch API
  /// (`all`/`uid` remain unset so Core filters by the active account). Empty
  /// input never reaches FFI.
  Future<UploadBatchResult> _runUploadBatch(
    UploadBatchAction action,
    List<String> rawTaskIds,
  ) async {
    final List<String> taskIds = normalizeUploadBatchTaskIds(rawTaskIds);
    if (taskIds.isEmpty) {
      throw const CoreException(
        code: 'invalid_argument',
        message: '请选择要操作的上传任务',
        retryable: false,
      );
    }
    final rust.UploadBatchResultDto dto = await guardFfi(
      () => switch (action) {
        UploadBatchAction.pause => _api.batchPauseUploads(taskIds: taskIds),
        UploadBatchAction.resume => _api.batchResumeUploads(taskIds: taskIds),
        UploadBatchAction.delete => _api.batchDeleteUploads(taskIds: taskIds),
      },
    );
    return mapUploadBatchResult(dto);
  }

  @override
  Future<UploadBatchResult> batchPauseUploads(List<String> taskIds) =>
      _runUploadBatch(UploadBatchAction.pause, taskIds);

  @override
  Future<UploadBatchResult> batchResumeUploads(List<String> taskIds) =>
      _runUploadBatch(UploadBatchAction.resume, taskIds);

  @override
  Future<UploadBatchResult> batchDeleteUploads(List<String> taskIds) =>
      _runUploadBatch(UploadBatchAction.delete, taskIds);

  /// Sends only explicit, normalized file-download task ids to Core's batch
  /// API. `all`/`uid` stay unset (active account only). Delete always sends an
  /// explicit `deleteFiles` bool (false by default); pause/resume never do.
  Future<DownloadBatchResult> _runDownloadBatch(
    DownloadBatchAction action,
    List<String> rawTaskIds, {
    bool? deleteFiles,
  }) async {
    final List<String> taskIds = normalizeDownloadBatchTaskIds(rawTaskIds);
    if (taskIds.isEmpty) {
      throw const CoreException(
        code: 'invalid_argument',
        message: '请选择要操作的下载任务',
        retryable: false,
      );
    }
    final bool deleteLocalFiles = deleteFiles ?? false;
    final rust.DownloadBatchResultDto dto = await guardFfi(
      () => switch (action) {
        DownloadBatchAction.pause => _api.batchPauseDownloads(
          taskIds: taskIds,
        ),
        DownloadBatchAction.resume => _api.batchResumeDownloads(
          taskIds: taskIds,
        ),
        DownloadBatchAction.delete => _api.batchDeleteDownloads(
          taskIds: taskIds,
          deleteFiles: deleteLocalFiles,
        ),
      },
    );
    return mapDownloadBatchResult(dto);
  }

  @override
  Future<DownloadBatchResult> batchPauseDownloads(List<String> taskIds) =>
      _runDownloadBatch(DownloadBatchAction.pause, taskIds);

  @override
  Future<DownloadBatchResult> batchResumeDownloads(List<String> taskIds) =>
      _runDownloadBatch(DownloadBatchAction.resume, taskIds);

  @override
  Future<DownloadBatchResult> batchDeleteDownloads(
    List<String> taskIds, {
    bool? deleteFiles,
  }) => _runDownloadBatch(
    DownloadBatchAction.delete,
    taskIds,
    deleteFiles: deleteFiles,
  );
}
