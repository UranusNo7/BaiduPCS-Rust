import 'package:baidupcs_app/data/fake_backend.dart';
import 'package:baidupcs_app/data/fake_repositories.dart';
import 'package:baidupcs_app/data/ffi/ffi_mappers.dart';
import 'package:baidupcs_app/data/ffi/ffi_transfers_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/ffi_fixtures.dart';

TransferTask _folderTask({
  required String id,
  required String name,
  required TransferStatus status,
  int bytesDone = 1024,
  int bytesTotal = 4096,
  double speed = 0,
  int? completedFiles,
  int? totalFiles,
  bool scanning = false,
  bool? scanCompleted = true,
  String? scanProgress,
  String? errorMessage,
  String? failureReason,
}) {
  return TransferTask(
    id: id,
    name: name,
    kind: TransferKind.download,
    status: status,
    bytesDone: bytesDone,
    bytesTotal: bytesTotal,
    speedBytesPerSecond: speed,
    location: '/资料/$name',
    errorMessage: errorMessage,
    isFolder: true,
    completedFiles: completedFiles,
    totalFiles: totalFiles,
    scanning: scanning,
    scanCompleted: scanCompleted,
    scanProgress: scanProgress,
    failureReason: failureReason,
  );
}

void main() {
  group('mixed download mapping', () {
    test(
      'folder statuses map scanning/downloading→running, paused→paused, completed→completed, failed/cancelled→failed, unknown→queued',
      () {
        expect(
          downloadFolderStatusToTransferStatus('scanning'),
          TransferStatus.running,
        );
        expect(
          downloadFolderStatusToTransferStatus('downloading'),
          TransferStatus.running,
        );
        expect(
          downloadFolderStatusToTransferStatus('paused'),
          TransferStatus.paused,
        );
        expect(
          downloadFolderStatusToTransferStatus('completed'),
          TransferStatus.completed,
        );
        expect(
          downloadFolderStatusToTransferStatus('failed'),
          TransferStatus.failed,
        );
        expect(
          downloadFolderStatusToTransferStatus('cancelled'),
          TransferStatus.failed,
        );
        expect(
          downloadFolderStatusToTransferStatus('  Downloading  '),
          TransferStatus.running,
        );
        expect(
          downloadFolderStatusToTransferStatus('some_future_state'),
          TransferStatus.queued,
        );
        expect(downloadFolderStatusToTransferStatus(''), TransferStatus.queued);
      },
    );

    test(
      'file item keeps legacy field semantics and maps createdAt/completedAt',
      () {
        final TransferTask? task = mapMixedDownloadItem(
          ffiMixedDownloadItem(
            kind: 'file',
            id: 'file-1',
            name: '报告.pdf',
            remotePath: '/docs/报告.pdf',
            localPath: r'C:\Downloads\报告.pdf',
            totalSize: 2048,
            downloadedSize: 512,
            speed: 256,
            status: 'downloading',
            error: '链接已过期',
            createdAt: 1765724400,
            completedAt: 1765724500,
          ),
        );
        expect(task, isNotNull);
        final TransferTask file = task!;
        expect(file.id, 'file-1');
        expect(file.name, '报告.pdf');
        expect(file.kind, TransferKind.download);
        expect(file.status, TransferStatus.running);
        expect(file.bytesDone, 512);
        expect(file.bytesTotal, 2048);
        expect(file.speedBytesPerSecond, 256);
        expect(file.progress, 0.25);
        expect(file.location, r'C:\Downloads\报告.pdf');
        expect(file.errorMessage, '链接已过期');
        expect(file.isFolder, isFalse);
        expect(file.isScanning, isFalse);
        expect(file.completedFiles, isNull);
        expect(file.totalFiles, isNull);
        expect(file.createdAtSeconds, 1765724400);
        expect(file.completedAtSeconds, 1765724500);
        expect(
          file.createdAt,
          DateTime.fromMillisecondsSinceEpoch(1765724400 * 1000),
        );
        expect(
          file.completedAt,
          DateTime.fromMillisecondsSinceEpoch(1765724500 * 1000),
        );
      },
    );

    test(
      'downloading folder maps aggregate progress/speed and file/scan metadata',
      () {
        final TransferTask folder = mapMixedDownloadItem(
          ffiMixedDownloadItem(
            kind: 'folder',
            id: 'folder-1',
            name: '项目资料',
            remotePath: '/资料/项目资料',
            localPath: r'C:\Downloads\项目资料',
            totalSize: 16384,
            downloadedSize: 4096,
            speed: 2048,
            status: 'downloading',
            createdAt: 1765724300,
            completedAt: 1765724600,
            totalFiles: 12,
            completedFiles: 4,
            createdCount: 10,
            scanCompleted: true,
            scanProgress: '/资料/项目资料/子目录',
          ),
        )!;
        expect(folder.id, 'folder-1');
        expect(folder.name, '项目资料');
        expect(folder.kind, TransferKind.download);
        expect(folder.status, TransferStatus.running);
        expect(folder.isFolder, isTrue);
        expect(folder.scanning, isFalse);
        expect(folder.scanCompleted, isTrue);
        expect(folder.isScanning, isFalse);
        expect(folder.bytesDone, 4096);
        expect(folder.bytesTotal, 16384);
        expect(folder.speedBytesPerSecond, 2048);
        expect(folder.progress, 0.25);
        // Folder location is the cloud folder path, not the local path.
        expect(folder.location, '/资料/项目资料');
        expect(folder.completedFiles, 4);
        expect(folder.totalFiles, 12);
        expect(folder.createdCount, 10);
        expect(folder.scanProgress, '/资料/项目资料/子目录');
        expect(folder.errorMessage, isNull);
        expect(folder.failureReason, isNull);
        expect(folder.createdAtSeconds, 1765724300);
        expect(folder.completedAtSeconds, 1765724600);
        expect(folder.createdAt, isNotNull);
        expect(folder.completedAt, isNotNull);
      },
    );

    test(
      'scanning folder keeps scanning flag/progress and is only active while running',
      () {
        final TransferTask scanning = mapMixedDownloadItem(
          ffiMixedDownloadItem(
            kind: 'folder',
            id: 'folder-scan',
            name: '扫描资料',
            remotePath: '/资料/扫描资料',
            totalSize: 0,
            downloadedSize: 0,
            speed: 0,
            status: 'scanning',
            totalFiles: null,
            completedFiles: null,
            createdCount: 2,
            scanCompleted: false,
            scanProgress: '  /资料/扫描资料/子目录  ',
          ),
        )!;
        expect(scanning.status, TransferStatus.running);
        expect(scanning.scanning, isTrue);
        expect(scanning.scanCompleted, isFalse);
        expect(scanning.isScanning, isTrue);
        expect(scanning.scanProgress, '/资料/扫描资料/子目录');
        expect(scanning.createdCount, 2);
        expect(scanning.completedFiles, isNull);
        expect(scanning.totalFiles, isNull);
        expect(scanning.progress, 0);

        // Paused/failed/completed folders are never shown as scanning, even
        // when scanCompleted is still false in the DTO.
        for (final TransferStatus status in <TransferStatus>[
          TransferStatus.paused,
          TransferStatus.failed,
          TransferStatus.completed,
          TransferStatus.queued,
        ]) {
          final TransferTask notScanning = scanning.copyWith(status: status);
          expect(
            notScanning.isScanning,
            isFalse,
            reason: '$status folders must not show scanning UI',
          );
        }
        final TransferTask pausedRaw = mapMixedDownloadItem(
          ffiMixedDownloadItem(
            kind: 'folder',
            id: 'folder-paused',
            status: 'paused',
            scanCompleted: false,
            scanProgress: '/old',
          ),
        )!;
        expect(pausedRaw.status, TransferStatus.paused);
        expect(pausedRaw.scanning, isFalse);
        expect(pausedRaw.isScanning, isFalse);
      },
    );

    test(
      'failed folder prefers error, falls back to failureReason, trims whitespace and preserves unknown reasons',
      () {
        final TransferTask reasonOnly = mapMixedDownloadItem(
          ffiMixedDownloadItem(
            kind: 'folder',
            id: 'f-reason',
            status: 'failed',
            failureReason: ' account_deleted ',
            error: null,
          ),
        )!;
        expect(reasonOnly.status, TransferStatus.failed);
        expect(reasonOnly.errorMessage, 'account_deleted');
        expect(reasonOnly.failureReason, 'account_deleted');

        final TransferTask errorWins = mapMixedDownloadItem(
          ffiMixedDownloadItem(
            kind: 'folder',
            id: 'f-error',
            status: 'failed',
            error: '  磁盘空间不足  ',
            failureReason: 'account_deleted',
          ),
        )!;
        expect(errorWins.errorMessage, '磁盘空间不足');
        expect(errorWins.failureReason, 'account_deleted');

        final TransferTask rawUnknown = mapMixedDownloadItem(
          ffiMixedDownloadItem(
            kind: 'folder',
            id: 'f-unknown',
            status: 'failed',
            error: '   ',
            failureReason: '  future_reason_code  ',
          ),
        )!;
        expect(rawUnknown.errorMessage, 'future_reason_code');
        expect(rawUnknown.failureReason, 'future_reason_code');

        final TransferTask neither = mapMixedDownloadItem(
          ffiMixedDownloadItem(
            kind: 'folder',
            id: 'f-none',
            status: 'failed',
            error: '  ',
            failureReason: '',
          ),
        )!;
        expect(neither.errorMessage, isNull);
        expect(neither.failureReason, isNull);
      },
    );

    test(
      'cancelled folder maps failed with a cancelled reason fallback (never running), but keeps explicit error/reason',
      () {
        final TransferTask cancelled = mapMixedDownloadItem(
          ffiMixedDownloadItem(
            kind: 'folder',
            id: 'f-cancelled',
            status: 'cancelled',
            error: null,
            failureReason: null,
          ),
        )!;
        expect(cancelled.status, TransferStatus.failed);
        expect(cancelled.isRunning, isFalse);
        expect(cancelled.isActive, isFalse);
        expect(cancelled.isScanning, isFalse);
        expect(cancelled.errorMessage, 'cancelled');
        expect(cancelled.failureReason, 'cancelled');

        final TransferTask cancelledWithError = mapMixedDownloadItem(
          ffiMixedDownloadItem(
            kind: 'folder',
            id: 'f-cancelled-2',
            status: 'cancelled',
            error: '用户取消了下载',
            failureReason: 'account_deleted',
          ),
        )!;
        expect(cancelledWithError.status, TransferStatus.failed);
        expect(cancelledWithError.errorMessage, '用户取消了下载');
        expect(cancelledWithError.failureReason, 'account_deleted');
      },
    );

    test(
      'unknown or blank kind is tolerated (null) while kind matching is trimmed/case-insensitive',
      () {
        expect(
          mapMixedDownloadItem(ffiMixedDownloadItem(kind: 'symlink', id: 'x')),
          isNull,
        );
        expect(
          mapMixedDownloadItem(ffiMixedDownloadItem(kind: '', id: 'x')),
          isNull,
        );
        expect(
          mapMixedDownloadItem(ffiMixedDownloadItem(kind: 'archive', id: 'x')),
          isNull,
        );
        final TransferTask? upper = mapMixedDownloadItem(
          ffiMixedDownloadItem(kind: '  FOLDER ', id: 'x', status: 'paused'),
        );
        expect(upper, isNotNull);
        expect(upper!.isFolder, isTrue);
        expect(upper.status, TransferStatus.paused);
        final TransferTask? upperFile = mapMixedDownloadItem(
          ffiMixedDownloadItem(kind: ' FILE ', id: 'y', status: 'pending'),
        );
        expect(upperFile, isNotNull);
        expect(upperFile!.isFolder, isFalse);
        expect(upperFile.status, TransferStatus.queued);
      },
    );

    test(
      'clamps oversized / negative BigInt folder counters and rejects invalid timestamps',
      () {
        final BigInt huge = BigInt.parse('99999999999999999999999999');
        final TransferTask task = mapMixedDownloadItem(
          rust.MixedDownloadItemDto(
            kind: 'folder',
            id: 'folder-huge',
            name: '巨型资料',
            ownerUid: BigInt.one,
            remotePath: '/资料/巨型',
            localPath: r'C:\Downloads\巨型',
            totalSize: huge,
            downloadedSize: BigInt.from(-5),
            status: 'downloading',
            speed: huge,
            createdAt: -1,
            completedAt: 253402300800,
            totalFiles: huge,
            completedFiles: BigInt.from(-1),
            createdCount: huge,
          ),
        )!;
        expect(task.bytesTotal, 0x7fffffffffffffff);
        expect(task.bytesDone, 0);
        expect(task.speedBytesPerSecond, 0x7fffffffffffffff.toDouble());
        expect(task.totalFiles, 0x7fffffffffffffff);
        expect(task.completedFiles, 0);
        expect(task.createdCount, 0x7fffffffffffffff);
        expect(task.createdAtSeconds, 0);
        // 253402300800 is a valid int but one second past the DateTime range,
        // so the nullable DateTime getter rejects it.
        expect(task.completedAtSeconds, 253402300800);
        expect(task.createdAt, isNull);
        expect(task.completedAt, isNull);
      },
    );

    test('legacy mapDownloadTask preserves fields and now maps timestamps', () {
      final TransferTask task = mapDownloadTask(
        rust.DownloadTaskDto(
          id: 'legacy-1',
          fileName: '旧任务.bin',
          ownerUid: BigInt.one,
          remotePath: '/旧任务.bin',
          localPath: r'C:\Downloads\旧任务.bin',
          totalSize: BigInt.from(1000),
          downloadedSize: BigInt.from(250),
          status: 'downloading',
          speed: BigInt.from(50),
          error: '旧错误',
          createdAt: 1765724400,
          completedAt: 1765724500,
        ),
      );
      expect(task.id, 'legacy-1');
      expect(task.name, '旧任务.bin');
      expect(task.status, TransferStatus.running);
      expect(task.bytesDone, 250);
      expect(task.bytesTotal, 1000);
      expect(task.speedBytesPerSecond, 50);
      expect(task.location, r'C:\Downloads\旧任务.bin');
      expect(task.errorMessage, '旧错误');
      expect(task.isFolder, isFalse);
      expect(task.createdAtSeconds, 1765724400);
      expect(task.completedAtSeconds, 1765724500);
    });
  });

  group('FfiTransfersRepository mixed downloads', () {
    test(
      'list(download) calls getAllDownloadsMixed(null), keeps Core order and skips unknown kinds',
      () async {
        int mixedCalls = 0;
        BigInt? capturedFilterUid;
        final FfiTransfersRepository repo = FfiTransfersRepository(
          api: FfiTransfersApi(
            getAllDownloadsMixed: ({BigInt? filterUid}) async {
              mixedCalls++;
              capturedFilterUid = filterUid;
              return <rust.MixedDownloadItemDto>[
                ffiMixedDownloadItem(
                  kind: 'folder',
                  id: 'folder-new',
                  name: '最新文件夹',
                  status: 'scanning',
                  scanCompleted: false,
                  scanProgress: '/最新文件夹',
                  createdAt: 1765724900,
                  totalFiles: 0,
                  completedFiles: 0,
                ),
                ffiMixedDownloadItem(
                  kind: 'file',
                  id: 'file-mid',
                  name: '中间文件.pdf',
                  createdAt: 1765724800,
                ),
                ffiMixedDownloadItem(
                  kind: 'future_kind',
                  id: 'future-1',
                  createdAt: 1765724850,
                ),
                ffiMixedDownloadItem(
                  kind: 'folder',
                  id: 'folder-old',
                  name: '稍早文件夹',
                  status: 'completed',
                  createdAt: 1765724700,
                ),
              ];
            },
          ),
        );

        final List<TransferTask> tasks = await repo.list(TransferKind.download);
        expect(mixedCalls, 1);
        expect(capturedFilterUid, isNull);
        // File/folder items stay interleaved in Core's returned order; the
        // unknown kind is skipped without dropping the rest.
        expect(tasks.map((TransferTask t) => t.id), <String>[
          'folder-new',
          'file-mid',
          'folder-old',
        ]);
        expect(tasks.map((TransferTask t) => t.isFolder), <bool>[
          true,
          false,
          true,
        ]);
        expect(tasks.first.isScanning, isTrue);
        expect(tasks.last.status, TransferStatus.completed);
      },
    );

    test(
      'file and folder controls route to their own FFI functions; folder void calls return optimistic tasks with metadata preserved',
      () async {
        final List<String> calls = <String>[];
        final FfiTransfersRepository repo = FfiTransfersRepository(
          api: FfiTransfersApi(
            getAllDownloadsMixed: ({BigInt? filterUid}) async =>
                <rust.MixedDownloadItemDto>[
                  ffiMixedDownloadItem(
                    kind: 'file',
                    id: 'file-1',
                    name: '报告.pdf',
                    status: 'downloading',
                  ),
                  ffiMixedDownloadItem(
                    kind: 'folder',
                    id: 'folder-run',
                    name: '项目资料',
                    remotePath: '/资料/项目资料',
                    totalSize: 16384,
                    downloadedSize: 4096,
                    totalFiles: 12,
                    completedFiles: 3,
                    createdCount: 10,
                    status: 'downloading',
                    speed: 2048,
                    scanCompleted: true,
                  ),
                  ffiMixedDownloadItem(
                    kind: 'folder',
                    id: 'folder-paused',
                    name: '暂停资料',
                    remotePath: '/资料/暂停资料',
                    totalSize: 8192,
                    downloadedSize: 2048,
                    totalFiles: 8,
                    completedFiles: 2,
                    status: 'paused',
                    speed: 0,
                    scanCompleted: true,
                  ),
                  ffiMixedDownloadItem(
                    kind: 'folder',
                    id: 'folder-failed',
                    name: '失败资料',
                    remotePath: '/资料/失败资料',
                    totalSize: 12288,
                    downloadedSize: 3072,
                    totalFiles: 6,
                    completedFiles: 1,
                    status: 'failed',
                    speed: 0,
                    error: null,
                    failureReason: 'account_deleted',
                    scanCompleted: true,
                    completedAt: 1765725000,
                  ),
                  ffiMixedDownloadItem(
                    kind: 'folder',
                    id: 'folder-done',
                    name: '完成资料',
                    remotePath: '/资料/完成资料',
                    totalSize: 8192,
                    downloadedSize: 8192,
                    totalFiles: 5,
                    completedFiles: 5,
                    status: 'completed',
                    speed: 0,
                    scanCompleted: true,
                    completedAt: 1765725500,
                  ),
                ],
            pauseDownload: ({required String taskId}) async {
              calls.add('file.pause:$taskId');
              return ffiDownloadTask(id: taskId, status: 'paused', speed: 0);
            },
            resumeDownload: ({required String taskId}) async {
              calls.add('file.resume:$taskId');
              return ffiDownloadTask(id: taskId, status: 'downloading');
            },
            deleteDownload:
                ({required String taskId, required bool deleteFile}) async {
                  calls.add('file.delete:$taskId:$deleteFile');
                },
            pauseFolderDownload: ({required String folderId}) async {
              calls.add('folder.pause:$folderId');
            },
            resumeFolderDownload: ({required String folderId}) async {
              calls.add('folder.resume:$folderId');
            },
            cancelFolderDownload:
                ({required String folderId, required bool deleteFiles}) async {
                  calls.add('folder.cancel:$folderId:$deleteFiles');
                },
          ),
        );

        final List<TransferTask> listed = await repo.list(
          TransferKind.download,
        );
        expect(listed, hasLength(5));

        // --- File task: unchanged legacy single-file FFI dispatch. ---
        final TransferTask filePaused = await repo.pause('file-1');
        expect(filePaused.status, TransferStatus.paused);
        expect(filePaused.isFolder, isFalse);
        expect(calls.last, 'file.pause:file-1');
        final TransferTask fileResumed = await repo.resume('file-1');
        expect(fileResumed.status, TransferStatus.running);
        expect(calls.last, 'file.resume:file-1');
        final TransferTask fileRetried = await repo.retry('file-1');
        expect(fileRetried.status, TransferStatus.running);
        expect(calls.last, 'file.resume:file-1');
        await repo.remove('file-1');
        expect(calls.last, 'file.delete:file-1:false');
        expect(calls.where((String c) => c.startsWith('folder.')), isEmpty);

        // --- Folder pause via explicit isFolder flag. ---
        final TransferTask folderPaused = await repo.pause(
          'folder-run',
          isFolder: true,
        );
        expect(calls.last, 'folder.pause:folder-run');
        expect(folderPaused.id, 'folder-run');
        expect(folderPaused.name, '项目资料');
        expect(folderPaused.status, TransferStatus.paused);
        expect(folderPaused.isFolder, isTrue);
        expect(folderPaused.speedBytesPerSecond, 0);
        expect(folderPaused.bytesDone, 4096);
        expect(folderPaused.bytesTotal, 16384);
        expect(folderPaused.completedFiles, 3);
        expect(folderPaused.totalFiles, 12);
        expect(folderPaused.createdCount, 10);
        expect(folderPaused.location, '/资料/项目资料');

        // --- Folder resume through the remembered folder id (even without
        // explicitly passing isFolder). ---
        final TransferTask folderResumed = await repo.resume('folder-paused');
        expect(calls.last, 'folder.resume:folder-paused');
        expect(folderResumed.status, TransferStatus.running);
        expect(folderResumed.isFolder, isTrue);
        expect(folderResumed.speedBytesPerSecond, 0);
        expect(folderResumed.name, '暂停资料');
        expect(folderResumed.completedFiles, 2);
        expect(folderResumed.totalFiles, 8);

        // --- Failed folder retry → resumeFolderDownload; clears errors and
        // keeps aggregate progress/metadata. ---
        final TransferTask folderRetried = await repo.retry(
          'folder-failed',
          isFolder: true,
        );
        expect(calls.last, 'folder.resume:folder-failed');
        expect(folderRetried.status, TransferStatus.running);
        expect(folderRetried.isFolder, isTrue);
        expect(folderRetried.isScanning, isFalse);
        expect(folderRetried.errorMessage, isNull);
        expect(folderRetried.failureReason, isNull);
        expect(folderRetried.bytesDone, 3072);
        expect(folderRetried.bytesTotal, 12288);
        expect(folderRetried.completedFiles, 1);
        expect(folderRetried.totalFiles, 6);
        expect(folderRetried.completedAtSeconds, 1765725000);

        // --- Completed folder remove → cancelFolderDownload(deleteFiles:false). ---
        await repo.remove('folder-done', isFolder: true);
        expect(calls.last, 'folder.cancel:folder-done:false');

        expect(calls, <String>[
          'file.pause:file-1',
          'file.resume:file-1',
          'file.resume:file-1',
          'file.delete:file-1:false',
          'folder.pause:folder-run',
          'folder.resume:folder-paused',
          'folder.resume:folder-failed',
          'folder.cancel:folder-done:false',
        ]);
      },
    );

    test(
      'folder controls work from an explicit isFolder flag without a prior list (placeholder optimistic task) and never hit file FFI',
      () async {
        final List<String> calls = <String>[];
        int fileCalls = 0;
        final FfiTransfersRepository repo = FfiTransfersRepository(
          api: FfiTransfersApi(
            pauseDownload: ({required String taskId}) async {
              fileCalls++;
              return ffiDownloadTask(id: taskId);
            },
            resumeDownload: ({required String taskId}) async {
              fileCalls++;
              return ffiDownloadTask(id: taskId);
            },
            deleteDownload:
                ({required String taskId, required bool deleteFile}) async {
                  fileCalls++;
                },
            pauseFolderDownload: ({required String folderId}) async {
              calls.add('pause:$folderId');
            },
            resumeFolderDownload: ({required String folderId}) async {
              calls.add('resume:$folderId');
            },
            cancelFolderDownload:
                ({required String folderId, required bool deleteFiles}) async {
                  calls.add('cancel:$folderId:$deleteFiles');
                },
          ),
        );
        final TransferTask paused = await repo.pause(
          'ghost-folder',
          isFolder: true,
        );
        expect(paused.id, 'ghost-folder');
        expect(paused.kind, TransferKind.download);
        expect(paused.isFolder, isTrue);
        expect(paused.status, TransferStatus.paused);
        expect(paused.bytesTotal, 0);
        final TransferTask resumed = await repo.resume(
          'ghost-folder',
          isFolder: true,
        );
        expect(resumed.status, TransferStatus.running);
        expect(resumed.isFolder, isTrue);
        await repo.remove('ghost-folder', isFolder: true);
        expect(calls, <String>[
          'pause:ghost-folder',
          'resume:ghost-folder',
          'cancel:ghost-folder:false',
        ]);
        expect(fileCalls, 0);
      },
    );

    test(
      'folder pause/resume/cancel internal BridgeErrors become CoreException with the diagnostic message',
      () async {
        final List<String> calls = <String>[];
        final FfiTransfersRepository repo = FfiTransfersRepository(
          api: FfiTransfersApi(
            pauseFolderDownload: ({required String folderId}) async {
              calls.add('pause:$folderId');
              throw const rust.BridgeError(
                code: 'internal',
                message: '暂停文件夹下载失败: 文件夹不存在或当前状态不可暂停',
                retryable: false,
              );
            },
            resumeFolderDownload: ({required String folderId}) async {
              calls.add('resume:$folderId');
              throw const rust.BridgeError(
                code: 'internal',
                message: '恢复文件夹下载失败: 文件夹状态不正确',
                retryable: true,
              );
            },
            cancelFolderDownload:
                ({required String folderId, required bool deleteFiles}) async {
                  calls.add('cancel:$folderId:$deleteFiles');
                  throw const rust.BridgeError(
                    code: 'internal',
                    message: '取消文件夹下载失败: 文件夹下载管理器未初始化',
                    retryable: false,
                  );
                },
          ),
        );
        await expectLater(
          repo.pause('folder-x', isFolder: true),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'internal')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '暂停文件夹下载失败: 文件夹不存在或当前状态不可暂停',
                )
                .having((CoreException e) => e.retryable, 'retryable', isFalse),
          ),
        );
        await expectLater(
          repo.retry('folder-x', isFolder: true),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'internal')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '恢复文件夹下载失败: 文件夹状态不正确',
                )
                .having((CoreException e) => e.retryable, 'retryable', isTrue),
          ),
        );
        await expectLater(
          repo.remove('folder-x', isFolder: true),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'internal')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '取消文件夹下载失败: 文件夹下载管理器未初始化',
                ),
          ),
        );
        // retry maps to resumeFolderDownload; remove uses deleteFiles=false.
        expect(calls, <String>[
          'pause:folder-x',
          'resume:folder-x',
          'cancel:folder-x:false',
        ]);
      },
    );

    test('non-bridge errors from folder FFI pass through unchanged', () async {
      final FfiTransfersRepository repo = FfiTransfersRepository(
        api: FfiTransfersApi(
          pauseFolderDownload: ({required String folderId}) async =>
              throw StateError('programming bug'),
        ),
      );
      await expectLater(
        repo.pause('folder-x', isFolder: true),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('FakeBackend folder-download support', () {
    test(
      'default seed is unchanged (no default folder tasks) and opt-in extraTasks are inserted first',
      () async {
        final FakeBackend defaultBackend = FakeBackend(latency: Duration.zero);
        final List<TransferTask> defaultDownloads = await defaultBackend
            .listTasks(TransferKind.download);
        expect(defaultDownloads, hasLength(6));
        expect(defaultDownloads.map((TransferTask t) => t.id), <String>[
          'dl-1',
          'dl-2',
          'dl-3',
          'dl-4',
          'dl-5',
          'dl-6',
        ]);
        expect(defaultDownloads.every((TransferTask t) => !t.isFolder), isTrue);

        final FakeBackend optIn = FakeBackend(
          latency: Duration.zero,
          extraTasks: <TransferTask>[
            _folderTask(
              id: 'folder-seed',
              name: '演示文件夹',
              status: TransferStatus.running,
              totalFiles: 4,
              completedFiles: 1,
              speed: 1024,
            ),
          ],
        );
        final List<TransferTask> mixed = await optIn.listTasks(
          TransferKind.download,
        );
        expect(mixed, hasLength(7));
        expect(mixed.first.id, 'folder-seed');
        expect(mixed.first.isFolder, isTrue);
        expect(mixed[1].id, 'dl-1');
      },
    );

    test(
      'FakeTransfersRepository pauses/resumes/retries/removes folder tasks while preserving folder metadata',
      () async {
        final FakeBackend backend = FakeBackend(
          latency: Duration.zero,
          extraTasks: <TransferTask>[
            _folderTask(
              id: 'folder-run',
              name: '运行资料',
              status: TransferStatus.running,
              bytesDone: 1024,
              bytesTotal: 4096,
              speed: 1024,
              completedFiles: 2,
              totalFiles: 10,
            ),
            _folderTask(
              id: 'folder-paused',
              name: '暂停资料',
              status: TransferStatus.paused,
              bytesDone: 512,
              completedFiles: 1,
              totalFiles: 8,
            ),
            _folderTask(
              id: 'folder-failed',
              name: '失败资料',
              status: TransferStatus.failed,
              bytesDone: 2048,
              completedFiles: 3,
              totalFiles: 6,
              errorMessage: 'account_deleted',
              failureReason: 'account_deleted',
            ),
            _folderTask(
              id: 'folder-done',
              name: '完成资料',
              status: TransferStatus.completed,
              bytesDone: 4096,
              completedFiles: 5,
              totalFiles: 5,
            ),
          ],
        );
        final FakeTransfersRepository repo = FakeTransfersRepository(backend);

        final TransferTask paused = await repo.pause(
          'folder-run',
          isFolder: true,
        );
        expect(paused.status, TransferStatus.paused);
        expect(paused.speedBytesPerSecond, 0);
        expect(paused.isFolder, isTrue);
        expect(paused.completedFiles, 2);
        expect(paused.totalFiles, 10);
        expect(paused.bytesDone, 1024);
        expect(paused.location, '/资料/运行资料');

        final TransferTask resumed = await repo.resume(
          'folder-paused',
          isFolder: true,
        );
        expect(resumed.status, TransferStatus.running);
        expect(resumed.isFolder, isTrue);
        expect(resumed.speedBytesPerSecond, greaterThan(0));
        expect(resumed.completedFiles, 1);
        expect(resumed.totalFiles, 8);

        final TransferTask retried = await repo.retry(
          'folder-failed',
          isFolder: true,
        );
        expect(retried.status, TransferStatus.running);
        expect(retried.isFolder, isTrue);
        expect(
          retried.bytesDone,
          2048,
          reason: 'folder resumes aggregate progress',
        );
        expect(retried.errorMessage, isNull);
        expect(retried.failureReason, isNull);
        expect(retried.speedBytesPerSecond, greaterThan(0));
        expect(retried.completedFiles, 3);
        expect(retried.totalFiles, 6);

        await repo.remove('folder-done', isFolder: true);
        final List<TransferTask> after = await repo.list(TransferKind.download);
        expect(after.any((TransferTask t) => t.id == 'folder-done'), isFalse);
        expect(
          after.firstWhere((TransferTask t) => t.id == 'folder-run').status,
          TransferStatus.paused,
        );
        expect(
          after.firstWhere((TransferTask t) => t.id == 'folder-paused').status,
          TransferStatus.running,
        );
        expect(
          after.firstWhere((TransferTask t) => t.id == 'folder-failed').status,
          TransferStatus.running,
        );

        // File tasks keep legacy retry semantics (reset bytesDone to 0).
        final TransferTask fileRetried = await repo.retry('dl-5');
        expect(fileRetried.isFolder, isFalse);
        expect(fileRetried.status, TransferStatus.running);
        expect(fileRetried.bytesDone, 0);
        expect(fileRetried.errorMessage, isNull);
      },
    );
  });
}
