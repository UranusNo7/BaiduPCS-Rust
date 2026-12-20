import 'package:baidupcs_app/data/fake_backend.dart';
import 'package:baidupcs_app/data/fake_repositories.dart';
import 'package:baidupcs_app/data/ffi/ffi_mappers.dart';
import 'package:baidupcs_app/data/ffi/ffi_transfers_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter_test/flutter_test.dart';

rust.UploadTaskDto _uploadDto({
  String id = 'up-1',
  String fileName = '报告.pdf',
  String remotePath = '/工作文档/报告.pdf',
  String status = 'uploading',
  BigInt? totalSize,
  BigInt? uploadedSize,
  BigInt? speed,
  String? error,
  bool isRapidUpload = false,
  bool encryptEnabled = false,
}) {
  return rust.UploadTaskDto(
    id: id,
    fileName: fileName,
    localPath: r'C:\Users\demo\报告.pdf',
    remotePath: remotePath,
    totalSize: totalSize ?? BigInt.from(100),
    uploadedSize: uploadedSize ?? BigInt.from(25),
    status: status,
    speed: speed ?? BigInt.from(10),
    error: error,
    createdAt: 1766000000,
    completedAt: null,
    groupId: null,
    isRapidUpload: isRapidUpload,
    encryptEnabled: encryptEnabled,
  );
}

rust.ScanStatusDto _scanDto({
  String scanTaskId = 'scan-1',
  String status = 'scanning',
  int scannedFiles = 3,
  int createdTasks = 2,
  int skippedDuplicates = 1,
  BigInt? totalSize,
  BigInt? ownerUid,
}) {
  return rust.ScanStatusDto(
    scanTaskId: scanTaskId,
    status: status,
    scannedFiles: scannedFiles,
    createdTasks: createdTasks,
    skippedDuplicates: skippedDuplicates,
    totalSize: totalSize ?? BigInt.from(12345),
    ownerUid: ownerUid,
  );
}

void main() {
  group('upload option FFI forwarding', () {
    test(
      'enqueueUploadFiles forwards encrypt/conflictStrategy/skipRapidUpload for every file',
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
                  return 'task-${calls.length}';
                },
          ),
        );
        final UploadFilesResult result = await repo.enqueueUploadFiles(
          localPaths: <String>[r'C:\a\报告.pdf', r'D:\b\封面.png'],
          remoteDirectory: '/工作文档',
          encrypt: true,
          conflictStrategy: ' smart_dedup ',
          skipRapidUpload: true,
        );
        expect(result.createdTaskIds, <String>['task-1', 'task-2']);
        expect(calls, <String>[
          'C:\\a\\报告.pdf -> /工作文档/报告.pdf | '
              'encrypt=true conflict=smart_dedup rapid=true uid=null',
          'D:\\b\\封面.png -> /工作文档/封面.png | '
              'encrypt=true conflict=smart_dedup rapid=true uid=null',
        ]);

        await repo.enqueueUploadFiles(
          localPaths: <String>['/a/x.txt'],
          remoteDirectory: '/',
          encrypt: false,
          conflictStrategy: 'overwrite',
          skipRapidUpload: false,
        );
        expect(
          calls.last,
          '/a/x.txt -> /x.txt | encrypt=false conflict=overwrite rapid=false uid=null',
        );
      },
    );

    test(
      'enqueueUploadFiles rejects an invalid local conflict strategy before any FFI call',
      () async {
        int calls = 0;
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
                  calls++;
                  return 'task';
                },
          ),
        );
        for (final String bad in <String>[
          'smart_dedup_extra',
          'rename',
          'overwrite_all',
          '',
          'AUTO_RENAME',
        ]) {
          await expectLater(
            repo.enqueueUploadFiles(
              localPaths: <String>['/a/x.txt'],
              remoteDirectory: '/',
              conflictStrategy: bad,
            ),
            throwsA(
              isA<CoreException>()
                  .having(
                    (CoreException e) => e.code,
                    'code',
                    'invalid_argument',
                  )
                  .having(
                    (CoreException e) => e.retryable,
                    'retryable',
                    isFalse,
                  )
                  .having(
                    (CoreException e) => e.message,
                    'message',
                    contains('不支持的冲突策略'),
                  ),
            ),
            reason: 'bad strategy "$bad"',
          );
        }
        expect(calls, 0);
        // Empty input with valid options still does not call FFI.
        expect(
          await repo.enqueueUploadFiles(
            localPaths: const <String>[],
            remoteDirectory: '/',
            encrypt: true,
            conflictStrategy: 'auto_rename',
            skipRapidUpload: false,
          ),
          isA<UploadFilesResult>(),
        );
        expect(calls, 0);
      },
    );

    test(
      'enqueueFolderUpload forwards encrypt/conflictStrategy/skipRapidUpload and rejects invalid strategy locally',
      () async {
        final List<String> calls = <String>[];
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
                  return const rust.ScanStartDto(scanTaskId: 'scan-9');
                },
          ),
        );
        expect(
          await repo.enqueueFolderUpload(
            localFolder: r'D:\素材',
            remoteFolder: '/工作文档/素材',
            encrypt: true,
            conflictStrategy: 'auto_rename',
            skipRapidUpload: false,
          ),
          'scan-9',
        );
        expect(calls, <String>[
          'D:\\素材 -> /工作文档/素材 | '
              'encrypt=true conflict=auto_rename rapid=false uid=null',
        ]);

        for (final String bad in <String>['smart_dedup_extra', 'bogus', '']) {
          await expectLater(
            repo.enqueueFolderUpload(
              localFolder: r'D:\素材',
              remoteFolder: '/素材',
              conflictStrategy: bad,
            ),
            throwsA(
              isA<CoreException>().having(
                (CoreException e) => e.code,
                'code',
                'invalid_argument',
              ),
            ),
          );
        }
        expect(calls, hasLength(1));
      },
    );
  });

  group('upload mapping badges', () {
    test('mapUploadTask preserves isRapidUpload/encryptEnabled', () {
      final TransferTask rapid = mapUploadTask(
        _uploadDto(
          id: 'up-rapid',
          fileName: '秒传.bin',
          status: 'rapid_upload_success',
          isRapidUpload: true,
          encryptEnabled: true,
        ),
      );
      expect(rapid.isRapidUpload, isTrue);
      expect(rapid.encryptEnabled, isTrue);
      expect(rapid.status, TransferStatus.completed);
      expect(rapid.kind, TransferKind.upload);

      final TransferTask plain = mapUploadTask(
        _uploadDto(id: 'up-plain', status: 'uploading'),
      );
      expect(plain.isRapidUpload, isFalse);
      expect(plain.encryptEnabled, isFalse);

      // rapid_upload_success status alone still shows the rapid badge.
      final TransferTask statusOnly = mapUploadTask(
        _uploadDto(id: 'up-status', status: 'rapid_upload_success'),
      );
      expect(statusOnly.isRapidUpload, isTrue);
    });

    test(
      'TransferTask legacy construction defaults badges off; copyWith preserves/flips them',
      () {
        const TransferTask legacy = TransferTask(
          id: 'old',
          name: 'old',
          kind: TransferKind.upload,
          status: TransferStatus.completed,
          bytesDone: 1,
          bytesTotal: 1,
          speedBytesPerSecond: 0,
          location: '/',
        );
        expect(legacy.isRapidUpload, isFalse);
        expect(legacy.encryptEnabled, isFalse);
        final TransferTask badged = legacy.copyWith(
          isRapidUpload: true,
          encryptEnabled: true,
        );
        expect(badged.isRapidUpload, isTrue);
        expect(badged.encryptEnabled, isTrue);
        final TransferTask reset = badged.copyWith(
          isRapidUpload: false,
          encryptEnabled: false,
        );
        expect(reset.isRapidUpload, isFalse);
        expect(reset.encryptEnabled, isFalse);
      },
    );

    test(
      'mapScanStatus maps counters/size/ownerUid, clamps negatives and keeps raw unknown status',
      () {
        final UploadScanStatus status = mapScanStatus(
          _scanDto(
            scanTaskId: ' scan-42 ',
            status: 'future_state',
            scannedFiles: 12,
            createdTasks: 9,
            skippedDuplicates: 3,
            totalSize: BigInt.from(9007199254740993),
            ownerUid: BigInt.from(200002),
          ),
        );
        expect(status.scanTaskId, ' scan-42 ');
        expect(status.status, 'future_state');
        expect(status.normalizedStatus, 'future_state');
        expect(status.scannedFiles, 12);
        expect(status.createdTasks, 9);
        expect(status.skippedDuplicates, 3);
        expect(status.totalSize, 9007199254740993);
        expect(status.ownerUid, '200002');

        final UploadScanStatus clamped = mapScanStatus(
          _scanDto(
            status: ' scanning ',
            scannedFiles: -2,
            createdTasks: -1,
            skippedDuplicates: -3,
            totalSize: BigInt.from(-1),
          ),
        );
        expect(clamped.normalizedStatus, 'scanning');
        expect(clamped.scannedFiles, 0);
        expect(clamped.createdTasks, 0);
        expect(clamped.skippedDuplicates, 0);
        expect(clamped.totalSize, 0);
        expect(clamped.ownerUid, isNull);
      },
    );
  });

  group('FFI scan + clear', () {
    test(
      'getScanStatus forwards trimmed id, maps result and maps BridgeError',
      () async {
        final List<String> ids = <String>[];
        bool fail = false;
        final FfiTransfersRepository repo = FfiTransfersRepository(
          api: FfiTransfersApi(
            getScanStatus: ({required String scanTaskId}) async {
              ids.add(scanTaskId);
              if (fail) {
                throw const rust.BridgeError(
                  code: 'not_found',
                  message: '扫描任务不存在: scan-1',
                  retryable: false,
                );
              }
              return _scanDto(
                scanTaskId: scanTaskId,
                status: 'completed',
                scannedFiles: 7,
                createdTasks: 5,
                skippedDuplicates: 2,
                totalSize: BigInt.from(4096),
              );
            },
          ),
        );
        final UploadScanStatus status = await repo.getScanStatus(
          scanTaskId: ' scan-1 ',
        );
        expect(ids, <String>['scan-1']);
        expect(status.scanTaskId, 'scan-1');
        expect(status.status, 'completed');
        expect(status.scannedFiles, 7);
        expect(status.createdTasks, 5);
        expect(status.skippedDuplicates, 2);
        expect(status.totalSize, 4096);

        await expectLater(
          repo.getScanStatus(scanTaskId: '   '),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'invalid_argument',
            ),
          ),
        );
        expect(ids, hasLength(1));

        fail = true;
        await expectLater(
          repo.getScanStatus(scanTaskId: 'scan-1'),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'not_found')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '扫描任务不存在: scan-1',
                )
                .having((CoreException e) => e.retryable, 'retryable', isFalse),
          ),
        );
      },
    );

    test(
      'cancelScan forwards trimmed id and maps BridgeError / rejects empty id locally',
      () async {
        final List<String> ids = <String>[];
        bool fail = false;
        final FfiTransfersRepository repo = FfiTransfersRepository(
          api: FfiTransfersApi(
            cancelScan: ({required String scanTaskId}) async {
              ids.add(scanTaskId);
              if (fail) {
                throw const rust.BridgeError(
                  code: 'invalid_argument',
                  message: '扫描任务已结束，无法取消',
                  retryable: false,
                );
              }
            },
          ),
        );
        await repo.cancelScan(scanTaskId: ' scan-7 ');
        expect(ids, <String>['scan-7']);
        await expectLater(
          repo.cancelScan(scanTaskId: ''),
          throwsA(
            isA<CoreException>().having(
              (e) => e.code,
              'code',
              'invalid_argument',
            ),
          ),
        );
        expect(ids, hasLength(1));
        fail = true;
        await expectLater(
          repo.cancelScan(scanTaskId: 'scan-7'),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'invalid_argument')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '扫描任务已结束，无法取消',
                )
                .having((CoreException e) => e.retryable, 'retryable', isFalse),
          ),
        );
      },
    );

    test(
      'clearCompletedUploads / clearFailedUploads return counts, clamp negative, and map errors',
      () async {
        int completedCalls = 0;
        int failedCalls = 0;
        int completedResult = 4;
        int failedResult = 2;
        Object? error;
        final FfiTransfersRepository repo = FfiTransfersRepository(
          api: FfiTransfersApi(
            clearCompletedUploads: ({BigInt? uid}) async {
              completedCalls++;
              expect(uid, isNull);
              final Object? e = error;
              if (e != null) throw e;
              return completedResult;
            },
            clearFailedUploads: ({BigInt? uid}) async {
              failedCalls++;
              expect(uid, isNull);
              final Object? e = error;
              if (e != null) throw e;
              return failedResult;
            },
          ),
        );
        expect(await repo.clearCompletedUploads(), 4);
        expect(await repo.clearFailedUploads(), 2);
        expect(completedCalls, 1);
        expect(failedCalls, 1);
        completedResult = -1;
        failedResult = -5;
        expect(await repo.clearCompletedUploads(), 0);
        expect(await repo.clearFailedUploads(), 0);
        error = const rust.BridgeError(
          code: 'not_authenticated',
          message: '尚未登录，请先登录百度网盘账号',
          retryable: false,
        );
        for (final Future<int> Function() call in <Future<int> Function()>[
          repo.clearCompletedUploads,
          repo.clearFailedUploads,
        ]) {
          await expectLater(
            call(),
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
                    contains('尚未登录'),
                  )
                  .having(
                    (CoreException e) => e.retryable,
                    'retryable',
                    isFalse,
                  ),
            ),
          );
        }
      },
    );
  });

  group('FakeBackend upload enhancement', () {
    test(
      'enqueue records options and creates tasks with encryptEnabled; folder registers scan progress',
      () async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        final FakeTransfersRepository repo = FakeTransfersRepository(backend);
        final UploadFilesResult files = await repo.enqueueUploadFiles(
          localPaths: <String>[r'C:\a\secret.pdf'],
          remoteDirectory: '/工作文档',
          encrypt: true,
          conflictStrategy: 'auto_rename',
          skipRapidUpload: false,
        );
        expect(files.createdCount, 1);
        expect(backend.uploadFileEnqueueCalls, hasLength(1));
        final FakeUploadFileEnqueueCall fileCall =
            backend.uploadFileEnqueueCalls.single;
        expect(fileCall.localPaths, <String>[r'C:\a\secret.pdf']);
        expect(fileCall.remoteDirectory, '/工作文档');
        expect(fileCall.encrypt, isTrue);
        expect(fileCall.conflictStrategy, 'auto_rename');
        expect(fileCall.skipRapidUpload, isFalse);
        final List<TransferTask> uploads = await repo.list(TransferKind.upload);
        final TransferTask task = uploads.firstWhere(
          (TransferTask t) => t.name == 'secret.pdf',
        );
        expect(task.encryptEnabled, isTrue);
        expect(task.isRapidUpload, isFalse);
        expect(task.location, '/工作文档/secret.pdf');

        final String scanId = await repo.enqueueFolderUpload(
          localFolder: r'D:\素材\相册',
          remoteFolder: '/工作文档/相册',
          encrypt: true,
          conflictStrategy: 'smart_dedup',
          skipRapidUpload: true,
        );
        expect(scanId, startsWith('scan-local-'));
        final FakeUploadFolderEnqueueCall folderCall =
            backend.uploadFolderEnqueueCalls.single;
        expect(folderCall.localFolder, r'D:\素材\相册');
        expect(folderCall.remoteFolder, '/工作文档/相册');
        expect(folderCall.encrypt, isTrue);
        expect(folderCall.conflictStrategy, 'smart_dedup');
        expect(folderCall.skipRapidUpload, isTrue);
        final TransferTask folderTask = (await repo.list(
          TransferKind.upload,
        )).firstWhere((TransferTask t) => t.name == '相册');
        expect(folderTask.encryptEnabled, isTrue);
        expect(folderTask.location, '/工作文档/相册');

        final UploadScanStatus first = await repo.getScanStatus(
          scanTaskId: scanId,
        );
        expect(first.status, 'scanning');
        expect(first.scannedFiles, 3);
        expect(first.createdTasks, 2);
        expect(first.skippedDuplicates, 1);
        expect(first.totalSize, greaterThan(0));
        final UploadScanStatus second = await repo.getScanStatus(
          scanTaskId: scanId,
        );
        expect(second.status, 'completed');
        expect(second.scannedFiles, 4);
        expect(second.createdTasks, 3);
        expect(second.skippedDuplicates, 1);
        expect(backend.scanStatusCalls, 2);
      },
    );

    test(
      'FakeBackend cancelScan, clearCompleted/clearFailed remove only matching upload task records',
      () async {
        final FakeBackend backend = FakeBackend(
          latency: Duration.zero,
          extraTasks: <TransferTask>[
            const TransferTask(
              id: 'up-failed-extra',
              name: '失败的上传.bin',
              kind: TransferKind.upload,
              status: TransferStatus.failed,
              bytesDone: 0,
              bytesTotal: 100,
              speedBytesPerSecond: 0,
              location: '/资料',
              errorMessage: '上传失败',
              encryptEnabled: true,
            ),
            const TransferTask(
              id: 'up-rapid-extra',
              name: '秒传完成.bin',
              kind: TransferKind.upload,
              status: TransferStatus.completed,
              bytesDone: 100,
              bytesTotal: 100,
              speedBytesPerSecond: 0,
              location: '/资料',
              isRapidUpload: true,
            ),
          ],
        );
        final FakeTransfersRepository repo = FakeTransfersRepository(backend);
        final String scanId = await repo.enqueueFolderUpload(
          localFolder: r'D:\素材',
          remoteFolder: '/素材',
        );
        await repo.getScanStatus(scanTaskId: scanId);
        await repo.cancelScan(scanTaskId: scanId);
        expect(backend.cancelScanCalls, 1);
        expect(
          (await repo.getScanStatus(scanTaskId: scanId)).status,
          'cancelled',
        );
        await expectLater(
          repo.getScanStatus(scanTaskId: 'missing-scan'),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'not_found')
                .having((CoreException e) => e.retryable, 'retryable', isFalse),
          ),
        );
        await expectLater(
          repo.cancelScan(scanTaskId: 'missing-scan'),
          throwsA(
            isA<CoreException>().having((e) => e.code, 'code', 'not_found'),
          ),
        );

        // Completed: seeded up-4 + up-rapid-extra; failed: up-failed-extra.
        final int clearedCompleted = await repo.clearCompletedUploads();
        expect(clearedCompleted, 2);
        expect(backend.clearCompletedUploadsCalls, 1);
        final int clearedFailed = await repo.clearFailedUploads();
        expect(clearedFailed, 1);
        expect(backend.clearFailedUploadsCalls, 1);
        final List<TransferTask> remaining = await repo.list(
          TransferKind.upload,
        );
        expect(remaining.where((t) => t.id == 'up-4'), isEmpty);
        expect(remaining.where((t) => t.id == 'up-rapid-extra'), isEmpty);
        expect(remaining.where((t) => t.id == 'up-failed-extra'), isEmpty);
        // Running/paused/queued uploads remain.
        expect(remaining.where((t) => t.id == 'up-1'), hasLength(1));
        expect(remaining.where((t) => t.id == 'up-2'), hasLength(1));
        expect(remaining.where((t) => t.id == 'up-3'), hasLength(1));
        expect(remaining.where((t) => t.id == 'up-5'), hasLength(1));
        expect(await repo.clearCompletedUploads(), 0);
        expect(await repo.clearFailedUploads(), 0);
      },
    );

    test(
      'setScanStatus can script statuses for controller/widget tests',
      () async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        final FakeTransfersRepository repo = FakeTransfersRepository(backend);
        backend.setScanStatus(
          const UploadScanStatus(
            scanTaskId: 'scan-scripted',
            status: 'scanning',
            scannedFiles: 42,
            createdTasks: 8,
            skippedDuplicates: 3,
            totalSize: 2048,
          ),
        );
        final UploadScanStatus status = await repo.getScanStatus(
          scanTaskId: 'scan-scripted',
        );
        expect(status.scannedFiles, 42);
        expect(status.createdTasks, 8);
        expect(status.skippedDuplicates, 3);
        expect(status.totalSize, 2048);
      },
    );
  });
}
