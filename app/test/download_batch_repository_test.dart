import 'dart:async';

import 'package:baidupcs_app/data/fake_backend.dart';
import 'package:baidupcs_app/data/fake_repositories.dart';
import 'package:baidupcs_app/data/ffi/ffi_transfers_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/repositories.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter_test/flutter_test.dart';

typedef _DownloadBatchCall = ({
  String action,
  List<String>? taskIds,
  bool? all,
  bool? deleteFiles,
  BigInt? uid,
});

rust.DownloadBatchItemDto _dtoItem(
  String taskId, {
  bool success = true,
  String? error,
}) {
  return rust.DownloadBatchItemDto(
    taskId: taskId,
    success: success,
    error: error,
  );
}

rust.DownloadBatchResultDto _dto({
  required List<rust.DownloadBatchItemDto> items,
  int? total,
  int? successCount,
  int? failedCount,
}) {
  final int successes = items
      .where((rust.DownloadBatchItemDto item) => item.success)
      .length;
  return rust.DownloadBatchResultDto(
    total: total ?? items.length,
    successCount: successCount ?? successes,
    failedCount: failedCount ?? items.length - successes,
    results: items,
  );
}

TransferTask _folderDownload({
  String id = 'folder-dl-1',
  String name = '文件夹下载',
  TransferStatus status = TransferStatus.running,
  bool scanning = false,
}) {
  return TransferTask(
    id: id,
    name: name,
    kind: TransferKind.download,
    status: status,
    bytesDone: 1024,
    bytesTotal: 4096,
    speedBytesPerSecond: status == TransferStatus.running ? 2048 : 0,
    location: '/资料/文件夹',
    isFolder: true,
    completedFiles: 1,
    totalFiles: 4,
    scanning: scanning,
  );
}

Future<TransferTask> _task(
  FakeBackend backend,
  TransferKind kind,
  String id,
) async {
  final List<TransferTask> all = await backend.listTasks(kind);
  return all.firstWhere((TransferTask t) => t.id == id);
}

Future<List<TransferTask>> _tasksOf(
  FakeBackend backend,
  TransferKind kind,
) => backend.listTasks(kind);

void main() {
  group('FfiTransfersRepository batch downloads', () {
    test(
      'sends normalized explicit ids only (no all/uid), default deleteFiles false / explicit true / null -> false, and maps full ordered result/errors',
      () async {
        final List<_DownloadBatchCall> calls = <_DownloadBatchCall>[];
        final FfiTransfersRepository repo = FfiTransfersRepository(
          api: FfiTransfersApi(
            batchPauseDownloads:
                ({List<String>? taskIds, bool? all, BigInt? uid}) async {
                  calls.add((
                    action: 'pause',
                    taskIds: taskIds,
                    all: all,
                    deleteFiles: null,
                    uid: uid,
                  ));
                  return _dto(
                    items: <rust.DownloadBatchItemDto>[
                      _dtoItem('dl-1'),
                      _dtoItem('dl-2', success: false, error: '任务不存在'),
                      _dtoItem('dl-3'),
                    ],
                  );
                },
            batchResumeDownloads:
                ({List<String>? taskIds, bool? all, BigInt? uid}) async {
                  calls.add((
                    action: 'resume',
                    taskIds: taskIds,
                    all: all,
                    deleteFiles: null,
                    uid: uid,
                  ));
                  return _dto(
                    items: <rust.DownloadBatchItemDto>[
                      _dtoItem('dl-3'),
                      _dtoItem('dl-5', success: false, error: null),
                    ],
                  );
                },
            batchDeleteDownloads:
                ({
                  List<String>? taskIds,
                  bool? all,
                  bool? deleteFiles,
                  BigInt? uid,
                }) async {
                  calls.add((
                    action: 'delete',
                    taskIds: taskIds,
                    all: all,
                    deleteFiles: deleteFiles,
                    uid: uid,
                  ));
                  return _dto(
                    items: <rust.DownloadBatchItemDto>[
                      _dtoItem('dl-1'),
                      _dtoItem('dl-4', success: false, error: '删除本地文件失败'),
                    ],
                  );
                },
          ),
        );
        expect(repo, isA<BatchDownloadsRepository>());
        expect(repo, isA<BatchUploadsRepository>());

        final List<String> pauseInput = <String>[
          ' dl-1 ',
          '',
          'dl-2',
          'dl-1',
          '   ',
          'dl-3',
        ];
        final DownloadBatchResult paused = await repo.batchPauseDownloads(
          pauseInput,
        );
        expect(calls.last.action, 'pause');
        expect(calls.last.taskIds, <String>['dl-1', 'dl-2', 'dl-3']);
        expect(calls.last.all, isNull);
        expect(calls.last.uid, isNull);
        expect(calls.last.deleteFiles, isNull);
        expect(paused.total, 3);
        expect(paused.successCount, 2);
        expect(paused.failedCount, 1);
        expect(paused.hasFailures, isTrue);
        expect(paused.isPartialFailure, isTrue);
        expect(paused.isTotalFailure, isFalse);
        expect(paused.items.map((DownloadBatchItem i) => i.taskId), <String>[
          'dl-1',
          'dl-2',
          'dl-3',
        ]);
        expect(paused.items[1].success, isFalse);
        expect(paused.items[1].error, '任务不存在');
        expect(paused.failedTaskIds, <String>['dl-2']);
        expect(paused.succeededTaskIds, <String>['dl-1', 'dl-3']);

        final DownloadBatchResult resumed = await repo.batchResumeDownloads(
          const <String>['dl-3', 'dl-5'],
        );
        expect(calls.last.action, 'resume');
        expect(calls.last.taskIds, <String>['dl-3', 'dl-5']);
        expect(calls.last.all, isNull);
        expect(calls.last.uid, isNull);
        expect(calls.last.deleteFiles, isNull);
        expect(resumed.total, 2);
        expect(resumed.items[1].error, isNull);
        expect(resumed.failedItems.single.taskId, 'dl-5');

        // Default -> explicit false; null -> explicit false; true passes true.
        await repo.batchDeleteDownloads(const <String>['dl-1', 'dl-4']);
        expect(calls.last.action, 'delete');
        expect(calls.last.taskIds, <String>['dl-1', 'dl-4']);
        expect(calls.last.deleteFiles, isFalse);
        expect(calls.last.all, isNull);
        expect(calls.last.uid, isNull);
        await repo.batchDeleteDownloads(
          const <String>['dl-1'],
          deleteFiles: null,
        );
        expect(calls.last.deleteFiles, isFalse);
        await repo.batchDeleteDownloads(
          const <String>['dl-1', 'dl-4'],
          deleteFiles: true,
        );
        expect(calls.last.deleteFiles, isTrue);
        expect(calls.last.all, isNull);
        expect(calls.last.uid, isNull);
      },
    );

    test(
      'maps total-failure, all-success and counts/null errors exactly as returned by Core',
      () async {
        final FfiTransfersRepository repo = FfiTransfersRepository(
          api: FfiTransfersApi(
            batchPauseDownloads:
                ({List<String>? taskIds, bool? all, BigInt? uid}) async => _dto(
                  items: <rust.DownloadBatchItemDto>[
                    _dtoItem('dl-1', success: false, error: null),
                    _dtoItem('dl-2', success: false, error: '不属于当前账号'),
                  ],
                  total: 7,
                  successCount: 0,
                  failedCount: 5,
                ),
            batchResumeDownloads:
                ({List<String>? taskIds, bool? all, BigInt? uid}) async => _dto(
                  items: const <rust.DownloadBatchItemDto>[],
                  total: 0,
                  successCount: 0,
                  failedCount: 0,
                ),
          ),
        );
        final DownloadBatchResult failed = await repo.batchPauseDownloads(
          const <String>['dl-1', 'dl-2'],
        );
        expect(failed.total, 7);
        expect(failed.successCount, 0);
        expect(failed.failedCount, 5);
        expect(failed.isTotalFailure, isTrue);
        expect(failed.isPartialFailure, isFalse);
        expect(failed.items, hasLength(2));
        expect(failed.items.first.error, isNull);
        expect(failed.items.last.error, '不属于当前账号');
        final DownloadBatchResult empty = await repo.batchResumeDownloads(
          const <String>['dl-1'],
        );
        expect(empty.total, 0);
        expect(empty.items, isEmpty);
        expect(empty.hasFailures, isFalse);
        expect(empty.isAllSuccess, isTrue);
      },
    );

    test(
      'empty/blank ids are rejected locally with invalid_argument for every action and never reach FFI',
      () async {
        int calls = 0;
        final FfiTransfersRepository repo = FfiTransfersRepository(
          api: FfiTransfersApi(
            batchPauseDownloads:
                ({List<String>? taskIds, bool? all, BigInt? uid}) async {
                  calls++;
                  return _dto(items: const <rust.DownloadBatchItemDto>[]);
                },
            batchResumeDownloads:
                ({List<String>? taskIds, bool? all, BigInt? uid}) async {
                  calls++;
                  return _dto(items: const <rust.DownloadBatchItemDto>[]);
                },
            batchDeleteDownloads:
                ({
                  List<String>? taskIds,
                  bool? all,
                  bool? deleteFiles,
                  BigInt? uid,
                }) async {
                  calls++;
                  return _dto(items: const <rust.DownloadBatchItemDto>[]);
                },
          ),
        );
        final List<Future<DownloadBatchResult>> invalid = <
          Future<DownloadBatchResult>
        >[
          repo.batchPauseDownloads(const <String>[]),
          repo.batchPauseDownloads(const <String>['', '   ', '\t']),
          repo.batchResumeDownloads(const <String>[]),
          repo.batchResumeDownloads(const <String>[' ', '']),
          repo.batchDeleteDownloads(const <String>[]),
          repo.batchDeleteDownloads(const <String>[' ', '\n'], deleteFiles: true),
        ];
        for (final Future<DownloadBatchResult> call in invalid) {
          await expectLater(
            call,
            throwsA(
              isA<CoreException>()
                  .having((CoreException e) => e.code, 'code', 'invalid_argument')
                  .having((CoreException e) => e.retryable, 'retryable', false)
                  .having(
                    (CoreException e) => e.message,
                    'message',
                    contains('下载任务'),
                  ),
            ),
          );
        }
        expect(calls, 0);
      },
    );

    test('BridgeError from every download batch action keeps code/message/retryable', () async {
      const String message = '下载批量模拟错误';
      rust.BridgeError bridge(String code, bool retryable) =>
          rust.BridgeError(code: code, message: message, retryable: retryable);
      final FfiTransfersRepository repo = FfiTransfersRepository(
        api: FfiTransfersApi(
          batchPauseDownloads:
              ({List<String>? taskIds, bool? all, BigInt? uid}) async =>
                  throw bridge('invalid_argument', false),
          batchResumeDownloads:
              ({List<String>? taskIds, bool? all, BigInt? uid}) async =>
                  throw bridge('internal', true),
          batchDeleteDownloads:
              ({
                List<String>? taskIds,
                bool? all,
                bool? deleteFiles,
                BigInt? uid,
              }) async => throw bridge('readonly', false),
        ),
      );
      await expectLater(
        repo.batchPauseDownloads(const <String>['dl-1']),
        throwsA(
          isA<CoreException>()
              .having((CoreException e) => e.code, 'code', 'invalid_argument')
              .having((CoreException e) => e.message, 'message', message)
              .having((CoreException e) => e.retryable, 'retryable', false),
        ),
      );
      await expectLater(
        repo.batchResumeDownloads(const <String>['dl-1']),
        throwsA(
          isA<CoreException>()
              .having((CoreException e) => e.code, 'code', 'internal')
              .having((CoreException e) => e.message, 'message', message)
              .having((CoreException e) => e.retryable, 'retryable', true),
        ),
      );
      await expectLater(
        repo.batchDeleteDownloads(
          const <String>['dl-1'],
          deleteFiles: true,
        ),
        throwsA(
          isA<CoreException>()
              .having((CoreException e) => e.code, 'code', 'readonly')
              .having((CoreException e) => e.message, 'message', message)
              .having((CoreException e) => e.retryable, 'retryable', false),
        ),
      );
    });
  });

  group('FakeBackend batch downloads', () {
    test('FakeTransfersRepository and FakeBackend expose BatchDownloadsRepository; pause touches only file download records in running/queued', () async {
      final FakeBackend backend = FakeBackend(
        latency: Duration.zero,
        extraTasks: <TransferTask>[
          _folderDownload(id: 'folder-dl-1'),
          _folderDownload(
            id: 'folder-dl-2',
            name: '已暂停文件夹',
            status: TransferStatus.paused,
          ),
        ],
      );
      final FakeTransfersRepository repo = FakeTransfersRepository(backend);
      expect(backend, isA<BatchDownloadsRepository>());
      expect(repo, isA<BatchDownloadsRepository>());
      expect(repo, isA<BatchUploadsRepository>());

      final DownloadBatchResult result = await repo.batchPauseDownloads(
        const <String>[
          ' dl-1 ',
          '',
          'dl-2',
          'dl-6',
          'dl-1',
          'dl-3',
          'dl-4',
          'dl-5',
          'folder-dl-1',
          'missing',
        ],
      );
      expect(backend.downloadBatchCalls, hasLength(1));
      expect(backend.downloadBatchCalls.single.action, DownloadBatchAction.pause);
      expect(backend.downloadBatchCalls.single.taskIds, <String>[
        'dl-1',
        'dl-2',
        'dl-6',
        'dl-3',
        'dl-4',
        'dl-5',
        'folder-dl-1',
        'missing',
      ]);
      expect(backend.downloadBatchCalls.single.deleteFiles, isFalse);
      expect(result.total, 8);
      expect(result.successCount, 3);
      expect(result.failedCount, 5);
      expect(
        result.items.map((DownloadBatchItem i) => i.taskId).toList(),
        <String>[
          'dl-1',
          'dl-2',
          'dl-6',
          'dl-3',
          'dl-4',
          'dl-5',
          'folder-dl-1',
          'missing',
        ],
      );
      expect(result.items.map((DownloadBatchItem i) => i.success), <bool>[
        true,
        true,
        true,
        false,
        false,
        false,
        false,
        false,
      ]);
      final List<TransferTask> downloads = await _tasksOf(
        backend,
        TransferKind.download,
      );
      TransferTask get(String id) =>
          downloads.firstWhere((TransferTask t) => t.id == id);
      expect(get('dl-1').status, TransferStatus.paused);
      expect(get('dl-1').speedBytesPerSecond, 0);
      expect(get('dl-2').status, TransferStatus.paused);
      expect(get('dl-6').status, TransferStatus.paused);
      expect(get('dl-3').status, TransferStatus.paused);
      expect(get('dl-4').status, TransferStatus.completed);
      expect(get('dl-5').status, TransferStatus.failed);
      expect(get('folder-dl-1').status, TransferStatus.running);
      expect(get('folder-dl-1').speedBytesPerSecond, 2048);
      expect(get('folder-dl-2').status, TransferStatus.paused);
      expect(result.items[6].error, '任务不存在');
      expect(result.items[7].error, '任务不存在');
      // Upload records and local completed outputs are untouched by pause.
      expect(backend.localDownloadFiles, <String>{'dl-4'});
      expect(await _tasksOf(backend, TransferKind.upload), hasLength(5));
    });

    test('resume accepts only paused/failed file downloads, restores speed and clears failure, ignoring running/queued/completed/folder/missing', () async {
      final FakeBackend backend = FakeBackend(
        latency: Duration.zero,
        extraTasks: <TransferTask>[
          _folderDownload(id: 'folder-dl-2', status: TransferStatus.paused),
        ],
      );
      final FakeTransfersRepository repo = FakeTransfersRepository(backend);
      final DownloadBatchResult result = await repo.batchResumeDownloads(
        const <String>[
          'dl-3',
          'dl-5',
          'dl-1',
          'dl-6',
          'dl-4',
          'folder-dl-2',
          'missing',
        ],
      );
      expect(backend.downloadBatchCalls.single.action, DownloadBatchAction.resume);
      expect(backend.downloadBatchCalls.single.taskIds, <String>[
        'dl-3',
        'dl-5',
        'dl-1',
        'dl-6',
        'dl-4',
        'folder-dl-2',
        'missing',
      ]);
      expect(backend.downloadBatchCalls.single.deleteFiles, isFalse);
      expect(result.total, 7);
      expect(result.successCount, 2);
      expect(result.failedCount, 5);
      expect(result.items[0].success, isTrue);
      expect(result.items[1].success, isTrue);
      expect(result.items[2].error, contains('不支持恢复'));
      expect(result.items[3].error, contains('不支持恢复'));
      expect(result.items[4].error, contains('不支持恢复'));
      expect(result.items[5].error, '任务不存在');
      expect(result.items[6].error, '任务不存在');
      final List<TransferTask> downloads = await _tasksOf(
        backend,
        TransferKind.download,
      );
      TransferTask get(String id) =>
          downloads.firstWhere((TransferTask t) => t.id == id);
      expect(get('dl-3').status, TransferStatus.running);
      expect(get('dl-3').speedBytesPerSecond, greaterThan(0));
      expect(get('dl-5').status, TransferStatus.running);
      expect(get('dl-5').errorMessage, isNull);
      expect(get('dl-5').speedBytesPerSecond, greaterThan(0));
      expect(get('dl-1').status, TransferStatus.running);
      expect(get('dl-6').status, TransferStatus.queued);
      expect(get('dl-4').status, TransferStatus.completed);
      expect(get('folder-dl-2').status, TransferStatus.paused);
      expect(await _tasksOf(backend, TransferKind.upload), hasLength(5));
    });

    test('delete accepts every file status; default/null/false keep local completed output, true removes only simulated completed local output and never touches folder/uploads', () async {
      final FakeBackend defaultBackend = FakeBackend(
        latency: Duration.zero,
        extraTasks: <TransferTask>[
          _folderDownload(id: 'folder-dl-1'),
          _folderDownload(id: 'folder-dl-2', status: TransferStatus.paused),
        ],
      );
      final FakeTransfersRepository defaultRepo = FakeTransfersRepository(
        defaultBackend,
      );
      expect(defaultBackend.localDownloadFiles, <String>{'dl-4'});
      expect(defaultBackend.deletedLocalFiles, isEmpty);
      final DownloadBatchResult kept = await defaultRepo.batchDeleteDownloads(
        const <String>[
          'dl-1',
          'dl-2',
          'dl-3',
          'dl-4',
          'dl-5',
          'dl-6',
          'folder-dl-1',
          'missing',
        ],
      );
      expect(defaultBackend.downloadBatchCalls.single.action, DownloadBatchAction.delete);
      expect(defaultBackend.downloadBatchCalls.single.deleteFiles, isFalse);
      expect(kept.total, 8);
      expect(kept.successCount, 6);
      expect(kept.failedCount, 2);
      expect(kept.items[6].error, '任务不存在');
      expect(kept.items[7].error, '任务不存在');
      expect(
        (await _tasksOf(defaultBackend, TransferKind.download))
            .map((TransferTask t) => t.id)
            .toList(),
        <String>['folder-dl-1', 'folder-dl-2'],
      );
      expect(defaultBackend.localDownloadFiles, <String>{'dl-4'});
      expect(defaultBackend.deletedLocalFiles, isEmpty);
      expect(await _tasksOf(defaultBackend, TransferKind.upload), hasLength(5));

      final FakeBackend nullBackend = FakeBackend(latency: Duration.zero);
      final FakeTransfersRepository nullRepo = FakeTransfersRepository(
        nullBackend,
      );
      await nullRepo.batchDeleteDownloads(
        const <String>['dl-4'],
        deleteFiles: null,
      );
      expect(nullBackend.downloadBatchCalls.single.deleteFiles, isFalse);
      expect(nullBackend.localDownloadFiles, <String>{'dl-4'});
      expect(nullBackend.deletedLocalFiles, isEmpty);

      final FakeBackend trueBackend = FakeBackend(
        latency: Duration.zero,
        extraTasks: <TransferTask>[
          _folderDownload(id: 'folder-dl-2', status: TransferStatus.paused),
        ],
      );
      final FakeTransfersRepository trueRepo = FakeTransfersRepository(
        trueBackend,
      );
      final DownloadBatchResult deleted = await trueRepo.batchDeleteDownloads(
        const <String>['dl-4', 'dl-1', 'dl-3', 'folder-dl-2'],
        deleteFiles: true,
      );
      expect(trueBackend.downloadBatchCalls.single.deleteFiles, isTrue);
      expect(deleted.successCount, 3);
      expect(deleted.failedCount, 1);
      expect(deleted.items.last.error, '任务不存在');
      expect(
        (await _tasksOf(trueBackend, TransferKind.download))
            .map((TransferTask t) => t.id)
            .toList(),
        <String>['folder-dl-2', 'dl-2', 'dl-5', 'dl-6'],
      );
      expect(trueBackend.localDownloadFiles, isEmpty);
      expect(trueBackend.deletedLocalFiles, <String>['dl-4']);
      // Only completed dl-4 had a simulated completed local file; removing an
      // active/paused task never deletes another task's local output.
      expect(trueBackend.deletedLocalFiles, hasLength(1));
    });

    test('scripted per-id failures leave that task unchanged while others mutate; removing script lets retry succeed', () async {
      final FakeBackend backend = FakeBackend(latency: Duration.zero);
      final FakeTransfersRepository repo = FakeTransfersRepository(backend);
      backend.downloadBatchFailureReasons['dl-1'] = '模拟：下载任务被占用';
      final DownloadBatchResult first = await repo.batchPauseDownloads(
        const <String>['dl-1', 'dl-6'],
      );
      expect(first.total, 2);
      expect(first.successCount, 1);
      expect(first.failedCount, 1);
      expect(first.items[0].taskId, 'dl-1');
      expect(first.items[0].success, isFalse);
      expect(first.items[0].error, '模拟：下载任务被占用');
      expect(first.items[1].success, isTrue);
      expect((await _task(backend, TransferKind.download, 'dl-1')).status, TransferStatus.running);
      expect((await _task(backend, TransferKind.download, 'dl-6')).status, TransferStatus.paused);
      backend.downloadBatchFailureReasons.remove('dl-1');
      final DownloadBatchResult retry = await repo.batchPauseDownloads(
        const <String>['dl-1'],
      );
      expect(retry.isAllSuccess, isTrue);
      expect((await _task(backend, TransferKind.download, 'dl-1')).status, TransferStatus.paused);
      expect(backend.downloadBatchCalls, hasLength(2));
    });

    test('overall scripted error, canned result override, gate and empty-input guard never corrupt task state', () async {
      final FakeBackend backend = FakeBackend(latency: Duration.zero);
      final FakeTransfersRepository repo = FakeTransfersRepository(backend);
      const CoreException overall = CoreException(
        code: 'internal',
        message: '下载批量模拟整体失败',
        retryable: true,
      );
      backend.downloadBatchError = overall;
      await expectLater(
        repo.batchPauseDownloads(const <String>['dl-1', 'dl-6']),
        throwsA(same(overall)),
      );
      expect(backend.downloadBatchCalls, hasLength(1));
      expect((await _task(backend, TransferKind.download, 'dl-1')).status, TransferStatus.running);
      expect((await _task(backend, TransferKind.download, 'dl-6')).status, TransferStatus.queued);
      backend.downloadBatchError = null;

      final DownloadBatchResult canned = DownloadBatchResult(
        total: 1,
        successCount: 1,
        failedCount: 0,
        items: const <DownloadBatchItem>[
          DownloadBatchItem(taskId: 'dl-1', success: true),
        ],
      );
      backend.downloadBatchResultOverride = canned;
      final DownloadBatchResult overridden = await repo.batchDeleteDownloads(
        const <String>['dl-1'],
        deleteFiles: true,
      );
      expect(overridden, same(canned));
      expect((await _task(backend, TransferKind.download, 'dl-1')).status, TransferStatus.running);
      expect(backend.localDownloadFiles, <String>{'dl-4'});
      backend.downloadBatchResultOverride = null;

      final Completer<void> gate = Completer<void>();
      backend.downloadBatchGate = gate;
      final Future<DownloadBatchResult> pending = repo.batchPauseDownloads(
        const <String>['dl-1'],
      );
      await Future<void>.delayed(Duration.zero);
      expect(backend.downloadBatchCalls.last.taskIds, <String>['dl-1']);
      expect((await _task(backend, TransferKind.download, 'dl-1')).status, TransferStatus.running);
      gate.complete();
      final DownloadBatchResult done = await pending;
      expect(done.isAllSuccess, isTrue);
      expect((await _task(backend, TransferKind.download, 'dl-1')).status, TransferStatus.paused);
      backend.downloadBatchGate = null;

      final int callsBefore = backend.downloadBatchCalls.length;
      final Completer<void> never = Completer<void>();
      backend.downloadBatchGate = never;
      for (final Future<DownloadBatchResult> call in <Future<DownloadBatchResult>>[
        repo.batchPauseDownloads(const <String>[]),
        repo.batchResumeDownloads(const <String>[' ', '']),
        repo.batchDeleteDownloads(const <String>[], deleteFiles: true),
      ]) {
        await expectLater(
          call,
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'invalid_argument',
            ),
          ),
        );
      }
      expect(backend.downloadBatchCalls, hasLength(callsBefore));
      backend.downloadBatchGate = null;
    });
  });
}
