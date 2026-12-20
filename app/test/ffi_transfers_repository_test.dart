import 'dart:io';

import 'package:baidupcs_app/data/ffi/ffi_transfers_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'helpers/ffi_fixtures.dart';

FileEntry _entry({
  required String id,
  required String name,
  required FileKind kind,
  required int size,
  required String path,
}) {
  return FileEntry(
    id: id,
    name: name,
    kind: kind,
    size: size,
    modifiedAt: DateTime(2026, 12, 15),
    parentId: 'root',
    path: path,
    location: '/docs',
  );
}

void main() {
  group('FfiTransfersRepository · list', () {
    test('maps download statuses, counters and identity fields', () async {
      int listCalls = 0;
      final FfiTransfersRepository repo = FfiTransfersRepository(
        api: FfiTransfersApi(
          getAllDownloadsMixed: ({BigInt? filterUid}) async {
            listCalls++;
            expect(filterUid, isNull);
            return <rust.MixedDownloadItemDto>[
              ffiMixedDownloadItem(
                id: 'd-pending',
                status: 'pending',
                totalSize: 100,
                downloadedSize: 0,
                speed: 0,
              ),
              ffiMixedDownloadItem(id: 'd-downloading', status: 'downloading'),
              ffiMixedDownloadItem(
                id: 'd-decrypting',
                status: 'decrypting',
                totalSize: 100,
                downloadedSize: 100,
                speed: 0,
              ),
              ffiMixedDownloadItem(
                id: 'd-paused',
                status: 'paused',
                totalSize: 100,
                downloadedSize: 40,
                speed: 0,
              ),
              ffiMixedDownloadItem(
                id: 'd-completed',
                status: 'completed',
                totalSize: 100,
                downloadedSize: 100,
                speed: 0,
              ),
              ffiMixedDownloadItem(
                id: 'd-failed',
                status: 'failed',
                totalSize: 100,
                downloadedSize: 10,
                speed: 0,
                error: '链接已过期',
              ),
              ffiMixedDownloadItem(
                id: 'd-future',
                status: 'some_future_state',
                speed: 0,
              ),
            ];
          },
        ),
      );

      final List<TransferTask> tasks = await repo.list(TransferKind.download);
      expect(listCalls, 1);
      expect(tasks.map((TransferTask t) => t.id), <String>[
        'd-pending',
        'd-downloading',
        'd-decrypting',
        'd-paused',
        'd-completed',
        'd-failed',
        'd-future',
      ]);
      expect(tasks.map((TransferTask t) => t.status), <TransferStatus>[
        TransferStatus.queued,
        TransferStatus.running,
        TransferStatus.running,
        TransferStatus.paused,
        TransferStatus.completed,
        TransferStatus.failed,
        TransferStatus.queued,
      ]);

      final TransferTask downloading = tasks[1];
      expect(downloading.name, 'report.pdf');
      expect(downloading.kind, TransferKind.download);
      expect(downloading.location, r'C:\Downloads\report.pdf');
      expect(downloading.bytesDone, 524288);
      expect(downloading.bytesTotal, 1048576);
      expect(downloading.speedBytesPerSecond, 102400.0);
      expect(downloading.progress, closeTo(0.5, 1e-9));
      expect(downloading.errorMessage, isNull);

      expect(tasks[3].status, TransferStatus.paused);
      expect(tasks[3].bytesDone, 40);
      expect(tasks[3].bytesTotal, 100);
      expect(tasks[3].speedBytesPerSecond, 0);
      expect(tasks[4].progress, 1);
      expect(tasks[5].status, TransferStatus.failed);
      expect(tasks[5].errorMessage, '链接已过期');
      expect(tasks[5].progress, closeTo(0.1, 1e-9));
    });

    test('clamps oversized BigInt values from FFI', () async {
      final FfiTransfersRepository repo = FfiTransfersRepository(
        api: FfiTransfersApi(
          getAllDownloadsMixed: ({BigInt? filterUid}) async =>
              <rust.MixedDownloadItemDto>[
                rust.MixedDownloadItemDto(
                  kind: 'file',
                  id: 'huge',
                  name: 'huge.bin',
                  ownerUid: BigInt.one,
                  remotePath: '/huge.bin',
                  localPath: '/tmp/huge.bin',
                  totalSize: BigInt.parse('99999999999999999999999999'),
                  downloadedSize: BigInt.parse('99999999999999999999999999'),
                  status: 'downloading',
                  speed: BigInt.parse('99999999999999999999999999'),
                  createdAt: 0,
                ),
              ],
        ),
      );
      final TransferTask task = (await repo.list(TransferKind.download)).single;
      expect(task.bytesDone, 0x7fffffffffffffff);
      expect(task.bytesTotal, 0x7fffffffffffffff);
      expect(task.speedBytesPerSecond, 0x7fffffffffffffff.toDouble());
      expect(task.progress, closeTo(1, 1e-9));
    });
  });

  group('FfiTransfersRepository · actions', () {
    test(
      'pause, resume, retry and remove route to the right FFI calls',
      () async {
        final List<String> calls = <String>[];
        final FfiTransfersRepository repo = FfiTransfersRepository(
          api: FfiTransfersApi(
            pauseDownload: ({required String taskId}) async {
              calls.add('pause:$taskId');
              return ffiDownloadTask(id: taskId, status: 'paused', speed: 0);
            },
            resumeDownload: ({required String taskId}) async {
              calls.add('resume:$taskId');
              return ffiDownloadTask(id: taskId, status: 'downloading');
            },
            deleteDownload:
                ({required String taskId, required bool deleteFile}) async {
                  calls.add('delete:$taskId:$deleteFile');
                },
          ),
        );

        final TransferTask paused = await repo.pause('t1');
        expect(paused.id, 't1');
        expect(paused.status, TransferStatus.paused);
        expect(paused.speedBytesPerSecond, 0);

        final TransferTask resumed = await repo.resume('t1');
        expect(resumed.status, TransferStatus.running);

        // Retry is deliberately mapped to resumeDownload: Core decides whether a
        // failed task can be resumed.
        final TransferTask retried = await repo.retry('t2');
        expect(retried.id, 't2');
        expect(retried.status, TransferStatus.running);

        await repo.remove('t3');
        expect(calls, <String>[
          'pause:t1',
          'resume:t1',
          'resume:t2',
          'delete:t3:false',
        ]);
      },
    );

    test('upload actions dispatch to the upload FFI functions', () async {
      final List<String> calls = <String>[];
      int downloadCalls = 0;
      final FfiTransfersRepository repo = FfiTransfersRepository(
        api: FfiTransfersApi(
          pauseDownload: ({required String taskId}) async {
            downloadCalls++;
            return ffiDownloadTask(id: taskId);
          },
          resumeDownload: ({required String taskId}) async {
            downloadCalls++;
            return ffiDownloadTask(id: taskId);
          },
          deleteDownload:
              ({required String taskId, required bool deleteFile}) async {
                downloadCalls++;
              },
          pauseUpload: ({required String taskId}) async {
            calls.add('pause:$taskId');
            return ffiUploadTask(id: taskId, status: 'paused', speed: 0);
          },
          resumeUpload: ({required String taskId}) async {
            calls.add('resume:$taskId');
            return ffiUploadTask(id: taskId, status: 'uploading');
          },
          deleteUpload: ({required String taskId}) async {
            calls.add('delete:$taskId');
          },
        ),
      );

      final TransferTask paused = await repo.pause(
        'up-1',
        kind: TransferKind.upload,
      );
      expect(paused.kind, TransferKind.upload);
      expect(paused.status, TransferStatus.paused);
      expect(paused.speedBytesPerSecond, 0);
      expect(paused.name, '报告.pdf');
      expect(paused.location, '/工作文档/报告.pdf');

      final TransferTask resumed = await repo.resume(
        'up-1',
        kind: TransferKind.upload,
      );
      expect(resumed.status, TransferStatus.running);

      // Retrying a failed upload maps to resumeUpload (Core decides).
      final TransferTask retried = await repo.retry(
        'up-2',
        kind: TransferKind.upload,
      );
      expect(retried.id, 'up-2');
      expect(retried.status, TransferStatus.running);

      await repo.remove('up-1', kind: TransferKind.upload);

      expect(calls, <String>[
        'pause:up-1',
        'resume:up-1',
        'resume:up-2',
        'delete:up-1',
      ]);
      expect(downloadCalls, 0);
    });

    test(
      'BridgeError from upload list / actions becomes CoreException',
      () async {
        final FfiTransfersRepository repo = FfiTransfersRepository(
          api: FfiTransfersApi(
            listUploads: ({BigInt? uid}) async => throw const rust.BridgeError(
              code: 'not_authenticated',
              message: '尚未登录，请先登录百度网盘账号',
              retryable: false,
            ),
            pauseUpload: ({required String taskId}) async =>
                throw rust.BridgeError(
                  code: 'conflict',
                  message: '上传任务不在内存中，无法暂停: $taskId',
                  retryable: false,
                ),
            resumeUpload: ({required String taskId}) async =>
                throw rust.BridgeError(
                  code: 'not_found',
                  message: '上传任务不存在: $taskId',
                  retryable: false,
                ),
            deleteUpload: ({required String taskId}) async =>
                throw rust.BridgeError(
                  code: 'not_found',
                  message: '上传任务不存在: $taskId',
                  retryable: false,
                ),
          ),
        );

        await expectLater(
          repo.list(TransferKind.upload),
          throwsA(
            isA<CoreException>()
                .having(
                  (CoreException e) => e.code,
                  'code',
                  'not_authenticated',
                )
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '尚未登录，请先登录百度网盘账号',
                )
                .having((CoreException e) => e.retryable, 'retryable', isFalse),
          ),
        );
        await expectLater(
          repo.pause('up-1', kind: TransferKind.upload),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'conflict')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  contains('无法暂停'),
                ),
          ),
        );
        await expectLater(
          repo.retry('missing', kind: TransferKind.upload),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'not_found')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '上传任务不存在: missing',
                ),
          ),
        );
        await expectLater(
          repo.remove('missing', kind: TransferKind.upload),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'not_found')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '上传任务不存在: missing',
                ),
          ),
        );
      },
    );

    test('BridgeError from download calls becomes CoreException', () async {
      final FfiTransfersRepository repo = FfiTransfersRepository(
        api: FfiTransfersApi(
          getAllDownloadsMixed: ({BigInt? filterUid}) async =>
              throw const rust.BridgeError(
                code: 'not_ready',
                message: 'Core 尚未初始化',
                retryable: true,
              ),
          pauseDownload: ({required String taskId}) async =>
              throw const rust.BridgeError(
                code: 'not_found',
                message: '任务不存在',
                retryable: false,
              ),
          resumeDownload: ({required String taskId}) async =>
              throw const rust.BridgeError(
                code: 'invalid_argument',
                message: '任务当前状态不可恢复',
                retryable: false,
              ),
          deleteDownload:
              ({required String taskId, required bool deleteFile}) async =>
                  throw const rust.BridgeError(
                    code: 'conflict',
                    message: '任务正在运行，无法删除',
                    retryable: false,
                  ),
        ),
      );

      await expectLater(
        repo.list(TransferKind.download),
        throwsA(
          isA<CoreException>()
              .having((CoreException e) => e.code, 'code', 'not_ready')
              .having((CoreException e) => e.message, 'message', 'Core 尚未初始化')
              .having((CoreException e) => e.retryable, 'retryable', isTrue),
        ),
      );
      await expectLater(
        repo.pause('t'),
        throwsA(
          isA<CoreException>()
              .having((CoreException e) => e.code, 'code', 'not_found')
              .having((CoreException e) => e.message, 'message', '任务不存在'),
        ),
      );
      await expectLater(
        repo.retry('t'),
        throwsA(
          isA<CoreException>()
              .having((CoreException e) => e.code, 'code', 'invalid_argument')
              .having((CoreException e) => e.message, 'message', '任务当前状态不可恢复'),
        ),
      );
      await expectLater(
        repo.remove('t'),
        throwsA(
          isA<CoreException>()
              .having((CoreException e) => e.code, 'code', 'conflict')
              .having((CoreException e) => e.message, 'message', '任务正在运行，无法删除'),
        ),
      );
    });
  });

  group('FfiTransfersRepository · enqueueDownloads', () {
    test(
      'maps entries, creates target dir and returns created file + folder tasks from the mixed list',
      () async {
        final Directory tempRoot = await Directory.systemTemp.createTemp(
          'baidupcs_ffi_enqueue_',
        );
        addTearDown(() async {
          if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
        });
        final String targetDir = p.join(tempRoot.path, 'nested', 'downloads');

        final List<String> calls = <String>[];
        List<rust.BatchDownloadItemInput>? capturedItems;
        String? capturedTargetDir;
        String? capturedStrategy;
        BigInt? capturedUid;
        final rust.BatchDownloadResultDto result = ffiBatchResult(
          taskIds: <String>['new-1'],
          folderTaskIds: <String>['folder-1'],
          failed: <rust.BatchDownloadFailedDto>[
            ffiBatchFailed('/docs/broken.pdf', '空间不足'),
          ],
        );

        final FfiTransfersRepository repo = FfiTransfersRepository(
          resolveDownloadDirectory: () async {
            calls.add('resolve');
            return targetDir;
          },
          api: FfiTransfersApi(
            createBatchDownload:
                ({
                  required List<rust.BatchDownloadItemInput> items,
                  required String targetDir,
                  String? conflictStrategy,
                  BigInt? uid,
                }) async {
                  calls.add('batch');
                  capturedItems = items;
                  capturedTargetDir = targetDir;
                  capturedStrategy = conflictStrategy;
                  capturedUid = uid;
                  return result;
                },
            getAllDownloadsMixed: ({BigInt? filterUid}) async {
              calls.add('mixed');
              return <rust.MixedDownloadItemDto>[
                ffiMixedDownloadItem(
                  id: 'old-1',
                  name: 'old.bin',
                  createdAt: 1765724500,
                ),
                ffiMixedDownloadItem(
                  id: 'new-1',
                  name: '报告.pdf',
                  status: 'pending',
                  totalSize: 2048,
                  downloadedSize: 0,
                  speed: 0,
                  localPath: r'C:\Downloads\报告.pdf',
                ),
                ffiMixedDownloadItem(
                  kind: 'folder',
                  id: 'folder-1',
                  name: '资料',
                  remotePath: '/docs/资料',
                  localPath: r'C:\Downloads\资料',
                  totalSize: 4096,
                  downloadedSize: 0,
                  status: 'scanning',
                  speed: 0,
                  totalFiles: 3,
                  completedFiles: 0,
                  createdCount: 1,
                  scanCompleted: false,
                  scanProgress: '/docs/资料/子目录',
                  createdAt: 1765724300,
                ),
                ffiMixedDownloadItem(id: 'new-2', name: 'other.pdf'),
              ];
            },
          ),
        );

        final List<TransferTask> tasks = await repo
            .enqueueDownloads(<FileEntry>[
              _entry(
                id: '1001',
                name: '报告.pdf',
                kind: FileKind.pdf,
                size: 2048,
                path: '/docs/报告.pdf',
              ),
              _entry(
                id: '200',
                name: '资料',
                kind: FileKind.folder,
                size: 0,
                path: '/docs/资料',
              ),
            ]);

        expect(calls, <String>['resolve', 'batch', 'mixed']);
        expect(await Directory(targetDir).exists(), isTrue);
        expect(capturedTargetDir, targetDir);
        expect(capturedStrategy, isNull);
        expect(capturedUid, isNull);
        expect(capturedItems, hasLength(2));
        expect(
          capturedItems![0],
          rust.BatchDownloadItemInput(
            fsId: BigInt.from(1001),
            path: '/docs/报告.pdf',
            name: '报告.pdf',
            isDir: false,
            size: BigInt.from(2048),
          ),
        );
        expect(
          capturedItems![1],
          rust.BatchDownloadItemInput(
            fsId: BigInt.from(200),
            path: '/docs/资料',
            name: '资料',
            isDir: true,
            size: BigInt.zero,
          ),
        );

        // Created ids from BOTH taskIds and folderTaskIds are returned, in
        // Core's mixed order; unrelated tasks and partial failures don't leak.
        expect(tasks.map((TransferTask t) => t.id), <String>[
          'new-1',
          'folder-1',
        ]);
        final TransferTask created = tasks.first;
        expect(created.id, 'new-1');
        expect(created.name, '报告.pdf');
        expect(created.isFolder, isFalse);
        expect(created.status, TransferStatus.queued);
        expect(created.bytesDone, 0);
        expect(created.bytesTotal, 2048);
        expect(created.location, r'C:\Downloads\报告.pdf');
        final TransferTask folder = tasks[1];
        expect(folder.isFolder, isTrue);
        expect(folder.kind, TransferKind.download);
        expect(folder.name, '资料');
        expect(folder.status, TransferStatus.running);
        expect(folder.scanning, isTrue);
        expect(folder.isScanning, isTrue);
        expect(folder.location, '/docs/资料');
        expect(folder.bytesTotal, 4096);
        expect(folder.completedFiles, 0);
        expect(folder.totalFiles, 3);
        expect(folder.createdCount, 1);
        expect(folder.scanProgress, '/docs/资料/子目录');
      },
    );

    test(
      'all-failed batch throws with reasons; folder-only and skipped return empty',
      () async {
        final Directory tempRoot = await Directory.systemTemp.createTemp(
          'baidupcs_ffi_batch_',
        );
        addTearDown(() async {
          if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
        });

        final List<String> calls = <String>[];
        List<rust.MixedDownloadItemDto> mixedResult =
            <rust.MixedDownloadItemDto>[
              ffiMixedDownloadItem(id: 'new-1', status: 'pending'),
            ];
        rust.BatchDownloadResultDto next = ffiBatchResult(
          failed: <rust.BatchDownloadFailedDto>[
            ffiBatchFailed('/a.pdf', '空间不足'),
            ffiBatchFailed('/b.pdf', '文件名非法'),
          ],
        );

        final FfiTransfersRepository repo = FfiTransfersRepository(
          resolveDownloadDirectory: () async => tempRoot.path,
          api: FfiTransfersApi(
            createBatchDownload:
                ({
                  required List<rust.BatchDownloadItemInput> items,
                  required String targetDir,
                  String? conflictStrategy,
                  BigInt? uid,
                }) async {
                  calls.add('batch');
                  return next;
                },
            getAllDownloadsMixed: ({BigInt? filterUid}) async {
              calls.add('mixed');
              return mixedResult;
            },
          ),
        );
        final List<FileEntry> entries = <FileEntry>[
          _entry(
            id: '1001',
            name: 'a.pdf',
            kind: FileKind.pdf,
            size: 1,
            path: '/docs/a.pdf',
          ),
          _entry(
            id: '1002',
            name: 'b.pdf',
            kind: FileKind.pdf,
            size: 1,
            path: '/docs/b.pdf',
          ),
        ];

        // Every item failed → CoreException carrying per-item reasons; no list.
        await expectLater(
          repo.enqueueDownloads(entries),
          throwsA(
            isA<CoreException>()
                .having(
                  (CoreException e) => e.code,
                  'code',
                  'download_create_failed',
                )
                .having(
                  (CoreException e) => e.message,
                  'message',
                  contains('创建下载任务失败'),
                )
                .having(
                  (CoreException e) => e.message,
                  'message',
                  contains('/a.pdf：空间不足'),
                )
                .having(
                  (CoreException e) => e.message,
                  'message',
                  contains('/b.pdf：文件名非法'),
                ),
          ),
        );
        expect(calls, <String>['batch']);

        // Folder-only success now returns the created folder task from the
        // mixed list (previously it was invisible outside the folder manager).
        calls.clear();
        next = ffiBatchResult(folderTaskIds: <String>['folder-1']);
        mixedResult = <rust.MixedDownloadItemDto>[
          ffiMixedDownloadItem(
            kind: 'folder',
            id: 'folder-1',
            name: '资料',
            status: 'scanning',
            scanCompleted: false,
            scanProgress: '/docs/资料',
          ),
        ];
        final List<TransferTask> folderOnly = await repo.enqueueDownloads(
          entries,
        );
        expect(folderOnly.map((TransferTask t) => t.id), <String>['folder-1']);
        expect(folderOnly.single.isFolder, isTrue);
        expect(folderOnly.single.isScanning, isTrue);
        expect(calls, <String>['batch', 'mixed']);

        // Everything skipped (no taskIds, no folderTaskIds, no failures) is not
        // an error: nothing was created, so return an empty list.
        calls.clear();
        next = ffiBatchResult();
        expect(await repo.enqueueDownloads(entries), isEmpty);
        expect(calls, <String>['batch']);

        // Partial failure with at least one created file task still returns it.
        calls.clear();
        next = ffiBatchResult(
          taskIds: <String>['new-1'],
          failed: <rust.BatchDownloadFailedDto>[
            ffiBatchFailed('/b.pdf', '文件名非法'),
          ],
        );
        mixedResult = <rust.MixedDownloadItemDto>[
          ffiMixedDownloadItem(id: 'new-1', status: 'pending'),
          ffiMixedDownloadItem(kind: 'folder', id: 'unrelated-folder'),
        ];
        final List<TransferTask> partial = await repo.enqueueDownloads(entries);
        expect(partial.map((TransferTask t) => t.id), <String>['new-1']);
        expect(calls, <String>['batch', 'mixed']);
      },
    );

    test(
      'invalid ids and target directory failures fail before creating tasks',
      () async {
        int batchCalls = 0;
        int resolveCalls = 0;
        final FfiTransfersRepository repo = FfiTransfersRepository(
          resolveDownloadDirectory: () async {
            resolveCalls++;
            throw const FileSystemException('no download directory');
          },
          api: FfiTransfersApi(
            createBatchDownload:
                ({
                  required List<rust.BatchDownloadItemInput> items,
                  required String targetDir,
                  String? conflictStrategy,
                  BigInt? uid,
                }) async {
                  batchCalls++;
                  return ffiBatchResult();
                },
          ),
        );

        // Empty selections never resolve a directory or hit FFI.
        expect(await repo.enqueueDownloads(<FileEntry>[]), isEmpty);
        expect(resolveCalls, 0);
        expect(batchCalls, 0);

        // Non-numeric ids (e.g. fake entries or stale selections) are rejected.
        await expectLater(
          repo.enqueueDownloads(<FileEntry>[
            _entry(
              id: 'not-a-fs-id',
              name: 'a.pdf',
              kind: FileKind.pdf,
              size: 1,
              path: '/docs/a.pdf',
            ),
          ]),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'invalid_argument',
            ),
          ),
        );
        expect(resolveCalls, 0);
        expect(batchCalls, 0);

        // Directory resolution / creation failures are reported as CoreException.
        await expectLater(
          repo.enqueueDownloads(<FileEntry>[
            _entry(
              id: '1001',
              name: 'a.pdf',
              kind: FileKind.pdf,
              size: 1,
              path: '/docs/a.pdf',
            ),
          ]),
          throwsA(
            isA<CoreException>()
                .having(
                  (CoreException e) => e.code,
                  'code',
                  'storage_unavailable',
                )
                .having(
                  (CoreException e) => e.message,
                  'message',
                  contains('无法访问本地下载目录'),
                ),
          ),
        );
        expect(resolveCalls, 1);
        expect(batchCalls, 0);
      },
    );
  });

  group('FfiTransfersRepository · uploads', () {
    test('list(upload) maps statuses, counters and remote location', () async {
      int listCalls = 0;
      final FfiTransfersRepository repo = FfiTransfersRepository(
        api: FfiTransfersApi(
          listUploads: ({BigInt? uid}) async {
            listCalls++;
            expect(uid, isNull);
            return <rust.UploadTaskDto>[
              ffiUploadTask(
                id: 'u-pending',
                status: 'pending',
                totalSize: 100,
                uploadedSize: 0,
                speed: 0,
              ),
              ffiUploadTask(
                id: 'u-checking',
                status: 'checking_rapid',
                totalSize: 200,
                uploadedSize: 0,
                speed: 0,
              ),
              ffiUploadTask(
                id: 'u-encrypting',
                status: 'encrypting',
                totalSize: 200,
                uploadedSize: 50,
                speed: 0,
              ),
              ffiUploadTask(
                id: 'u-uploading',
                status: 'uploading',
                totalSize: 1000,
                uploadedSize: 250,
                speed: 500,
              ),
              ffiUploadTask(
                id: 'u-paused',
                status: 'paused',
                totalSize: 100,
                uploadedSize: 40,
                speed: 0,
              ),
              ffiUploadTask(
                id: 'u-completed',
                status: 'completed',
                totalSize: 100,
                uploadedSize: 100,
                speed: 0,
              ),
              ffiUploadTask(
                id: 'u-rapid-success',
                status: 'rapid_upload_success',
                totalSize: 100,
                uploadedSize: 100,
                speed: 0,
                isRapidUpload: true,
              ),
              ffiUploadTask(
                id: 'u-failed',
                status: 'failed',
                totalSize: 100,
                uploadedSize: 10,
                speed: 0,
                error: '文件校验失败',
              ),
              ffiUploadTask(
                id: 'u-future',
                status: 'some_future_state',
                totalSize: 100,
                uploadedSize: 0,
                speed: 0,
              ),
            ];
          },
        ),
      );

      final List<TransferTask> tasks = await repo.list(TransferKind.upload);
      expect(listCalls, 1);
      expect(tasks.map((TransferTask t) => t.id), <String>[
        'u-pending',
        'u-checking',
        'u-encrypting',
        'u-uploading',
        'u-paused',
        'u-completed',
        'u-rapid-success',
        'u-failed',
        'u-future',
      ]);
      expect(tasks.map((TransferTask t) => t.status), <TransferStatus>[
        TransferStatus.queued,
        TransferStatus.running,
        TransferStatus.running,
        TransferStatus.running,
        TransferStatus.paused,
        TransferStatus.completed,
        TransferStatus.completed,
        TransferStatus.failed,
        TransferStatus.queued,
      ]);
      for (final TransferTask task in tasks) {
        expect(task.kind, TransferKind.upload);
      }

      final TransferTask uploading = tasks[3];
      expect(uploading.name, '报告.pdf');
      expect(uploading.location, '/工作文档/报告.pdf');
      expect(uploading.bytesDone, 250);
      expect(uploading.bytesTotal, 1000);
      expect(uploading.speedBytesPerSecond, 500.0);
      expect(uploading.progress, closeTo(0.25, 1e-9));
      expect(uploading.errorMessage, isNull);
      expect(tasks[4].speedBytesPerSecond, 0);
      expect(tasks[6].progress, 1);
      expect(tasks[7].errorMessage, '文件校验失败');
      expect(tasks[7].progress, closeTo(0.1, 1e-9));
    });

    test('clamps oversized upload BigInt values', () async {
      final FfiTransfersRepository repo = FfiTransfersRepository(
        api: FfiTransfersApi(
          listUploads: ({BigInt? uid}) async => <rust.UploadTaskDto>[
            rust.UploadTaskDto(
              id: 'up-huge',
              fileName: 'huge.bin',
              localPath: r'C:\huge.bin',
              remotePath: '/huge.bin',
              totalSize: BigInt.parse('99999999999999999999999999'),
              uploadedSize: BigInt.parse('99999999999999999999999999'),
              status: 'uploading',
              speed: BigInt.parse('99999999999999999999999999'),
              createdAt: 0,
              isRapidUpload: false,
              encryptEnabled: false,
            ),
          ],
        ),
      );
      final TransferTask task = (await repo.list(TransferKind.upload)).single;
      expect(task.bytesDone, 0x7fffffffffffffff);
      expect(task.bytesTotal, 0x7fffffffffffffff);
      expect(task.speedBytesPerSecond, 0x7fffffffffffffff.toDouble());
      expect(task.progress, closeTo(1, 1e-9));
    });
  });

  group('FfiTransfersRepository · upload creation', () {
    test(
      'enqueueUploadFiles derives remote paths and reports partial failures',
      () async {
        final List<String> calls = <String>[];
        final FfiTransfersRepository repo = FfiTransfersRepository(
          api: FfiTransfersApi(
            createUploadFile:
                ({
                  required String localPath,
                  required String remotePath,
                  required bool encrypt,
                  String? conflictStrategy,
                  bool? skipRapidUpload,
                  BigInt? uid,
                }) async {
                  calls.add(
                    '$localPath -> $remotePath | encrypt=$encrypt '
                    'conflict=$conflictStrategy rapid=$skipRapidUpload uid=$uid',
                  );
                  if (localPath.endsWith('broken.txt')) {
                    throw const rust.BridgeError(
                      code: 'invalid_argument',
                      message: '本地文件不存在或无法读取',
                      retryable: false,
                    );
                  }
                  if (localPath.endsWith('empty-id.txt')) return '   ';
                  return 'task-${calls.length}';
                },
          ),
        );

        final UploadFilesResult result = await repo.enqueueUploadFiles(
          localPaths: <String>[
            r'C:\Users\demo\报告.pdf',
            r'D:\Work\docs\预算.xlsx',
            r'C:\Users\demo\报告.pdf',
            '   ',
            r'C:\Users\demo\broken.txt',
            r'E:\empty-id.txt',
          ],
          remoteDirectory: '//工作文档/',
        );

        expect(calls, <String>[
          'C:\\Users\\demo\\报告.pdf -> /工作文档/报告.pdf | '
              'encrypt=false conflict=null rapid=null uid=null',
          'D:\\Work\\docs\\预算.xlsx -> /工作文档/预算.xlsx | '
              'encrypt=false conflict=null rapid=null uid=null',
          'C:\\Users\\demo\\broken.txt -> /工作文档/broken.txt | '
              'encrypt=false conflict=null rapid=null uid=null',
          'E:\\empty-id.txt -> /工作文档/empty-id.txt | '
              'encrypt=false conflict=null rapid=null uid=null',
        ]);
        expect(result.createdTaskIds, <String>['task-1', 'task-2']);
        expect(result.createdCount, 2);
        expect(result.failedCount, 2);
        expect(result.hasFailures, isTrue);
        expect(result.allFailed, isFalse);

        expect(result.failures[0].fileName, 'broken.txt');
        expect(result.failures[0].message, '本地文件不存在或无法读取');
        expect(result.failures[0].code, 'invalid_argument');
        expect(result.failures[1].fileName, 'empty-id.txt');
        expect(result.failures[1].code, 'upload_create_failed');
        expect(result.failures[1].message, contains('未返回上传任务标识'));
      },
    );

    test(
      'root / empty remote directory avoid double slashes; all-failed and empty input',
      () async {
        final List<String> remotePaths = <String>[];
        bool fail = true;
        final FfiTransfersRepository repo = FfiTransfersRepository(
          api: FfiTransfersApi(
            createUploadFile:
                ({
                  required String localPath,
                  required String remotePath,
                  required bool encrypt,
                  String? conflictStrategy,
                  bool? skipRapidUpload,
                  BigInt? uid,
                }) async {
                  remotePaths.add(remotePath);
                  if (fail) {
                    throw const rust.BridgeError(
                      code: 'permission_denied',
                      message: '没有权限上传到该目录',
                      retryable: false,
                    );
                  }
                  return 'up-x';
                },
          ),
        );

        final UploadFilesResult empty = await repo.enqueueUploadFiles(
          localPaths: const <String>[],
          remoteDirectory: '/',
        );
        expect(empty.createdTaskIds, isEmpty);
        expect(empty.failures, isEmpty);
        expect(remotePaths, isEmpty);

        final UploadFilesResult allFailed = await repo.enqueueUploadFiles(
          localPaths: <String>['/home/me/a.txt', r'C:\b.txt'],
          remoteDirectory: '/',
        );
        expect(allFailed.createdTaskIds, isEmpty);
        expect(allFailed.allFailed, isTrue);
        expect(allFailed.failures.map((UploadFailure f) => f.message), <String>[
          '没有权限上传到该目录',
          '没有权限上传到该目录',
        ]);
        expect(
          allFailed.failures.map((UploadFailure f) => f.fileName),
          <String>['a.txt', 'b.txt'],
        );
        expect(remotePaths, <String>['/a.txt', '/b.txt']);

        fail = false;
        final UploadFilesResult ok = await repo.enqueueUploadFiles(
          localPaths: <String>['/home/me/a.txt'],
          remoteDirectory: '',
        );
        expect(ok.createdTaskIds, <String>['up-x']);
        expect(ok.failures, isEmpty);
        expect(remotePaths.last, '/a.txt');
      },
    );

    test(
      'enqueueFolderUpload forwards paths with encrypt off and returns scanTaskId',
      () async {
        final List<String> calls = <String>[];
        bool fail = false;
        String scanId = 'scan-42';
        final FfiTransfersRepository repo = FfiTransfersRepository(
          api: FfiTransfersApi(
            createFolderUpload:
                ({
                  required String localFolder,
                  required String remoteFolder,
                  required bool encrypt,
                  String? conflictStrategy,
                  bool? skipRapidUpload,
                  BigInt? uid,
                }) async {
                  calls.add(
                    '$localFolder -> $remoteFolder | encrypt=$encrypt '
                    'conflict=$conflictStrategy rapid=$skipRapidUpload uid=$uid',
                  );
                  if (fail) {
                    throw const rust.BridgeError(
                      code: 'invalid_argument',
                      message: '本地文件夹不存在或无法读取',
                      retryable: false,
                    );
                  }
                  return rust.ScanStartDto(scanTaskId: scanId);
                },
          ),
        );

        final String result = await repo.enqueueFolderUpload(
          localFolder: r'D:\素材\发布会资料',
          remoteFolder: '/工作文档/发布会资料',
        );
        expect(result, 'scan-42');
        expect(
          calls.single,
          'D:\\素材\\发布会资料 -> /工作文档/发布会资料 | '
          'encrypt=false conflict=null rapid=null uid=null',
        );

        fail = true;
        await expectLater(
          repo.enqueueFolderUpload(
            localFolder: r'D:\missing',
            remoteFolder: '/missing',
          ),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'invalid_argument')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '本地文件夹不存在或无法读取',
                )
                .having((CoreException e) => e.retryable, 'retryable', isFalse),
          ),
        );

        fail = false;
        scanId = '   ';
        await expectLater(
          repo.enqueueFolderUpload(localFolder: r'D:\素材', remoteFolder: '/素材'),
          throwsA(
            isA<CoreException>()
                .having(
                  (CoreException e) => e.code,
                  'code',
                  'upload_scan_failed',
                )
                .having((CoreException e) => e.retryable, 'retryable', isTrue),
          ),
        );
      },
    );
  });

  group('resolveDefaultDownloadDirectory', () {
    test(
      'prefers the platform Downloads directory and falls back to documents/downloads',
      () async {
        final Directory downloads = Directory(r'/fake/user/Downloads');
        final Directory documents = Directory(r'/fake/user/Documents');

        expect(
          await resolveDefaultDownloadDirectory(
            getDownloads: () async => downloads,
            getDocuments: () async => documents,
          ),
          downloads.path,
        );
        expect(
          await resolveDefaultDownloadDirectory(
            getDownloads: () async => null,
            getDocuments: () async => documents,
          ),
          p.join(documents.path, 'downloads'),
        );
        // A platform that cannot provide Downloads also falls back.
        expect(
          await resolveDefaultDownloadDirectory(
            getDownloads: () async => throw StateError('plugin missing'),
            getDocuments: () async => documents,
          ),
          p.join(documents.path, 'downloads'),
        );
      },
    );
  });
}
