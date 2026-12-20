import 'dart:async';

import 'package:baidupcs_app/data/fake_backend.dart';
import 'package:baidupcs_app/data/fake_repositories.dart';
import 'package:baidupcs_app/data/ffi/ffi_transfers_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/repositories.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter_test/flutter_test.dart';

typedef _BatchCall = ({
  String action,
  List<String>? taskIds,
  bool? all,
  BigInt? uid,
});

rust.UploadBatchResultDto _dto({
  int? total,
  int? successCount,
  int? failedCount,
  required List<rust.UploadBatchItemDto> items,
}) {
  final int successes = items
      .where((rust.UploadBatchItemDto item) => item.success)
      .length;
  return rust.UploadBatchResultDto(
    total: total ?? items.length,
    successCount: successCount ?? successes,
    failedCount: failedCount ?? items.length - successes,
    results: items,
  );
}

rust.UploadBatchItemDto _item(
  String taskId, {
  bool success = true,
  String? error,
}) {
  return rust.UploadBatchItemDto(
    taskId: taskId,
    success: success,
    error: error,
  );
}

TransferTask _failedUpload() {
  return TransferTask(
    id: 'up-6',
    name: '失败的上传任务.bin',
    kind: TransferKind.upload,
    status: TransferStatus.failed,
    bytesDone: 512,
    bytesTotal: 1024,
    speedBytesPerSecond: 0,
    location: '/失败目录',
    errorMessage: '网络中断',
  );
}

void main() {
  group('FfiTransfersRepository batch uploads', () {
    test(
      'sends normalized taskIds only (no all/uid) for pause/resume/delete and maps full result/items including partial errors',
      () async {
        final List<_BatchCall> calls = <_BatchCall>[];
        final FfiTransfersRepository repo = FfiTransfersRepository(
          api: FfiTransfersApi(
            batchPauseUploads:
                ({List<String>? taskIds, bool? all, BigInt? uid}) async {
                  calls.add((
                    action: 'pause',
                    taskIds: taskIds,
                    all: all,
                    uid: uid,
                  ));
                  return _dto(
                    items: <rust.UploadBatchItemDto>[
                      _item('up-1'),
                      _item('up-2', success: false, error: '任务不存在'),
                      _item('up-3'),
                    ],
                  );
                },
            batchResumeUploads:
                ({List<String>? taskIds, bool? all, BigInt? uid}) async {
                  calls.add((
                    action: 'resume',
                    taskIds: taskIds,
                    all: all,
                    uid: uid,
                  ));
                  return _dto(
                    items: <rust.UploadBatchItemDto>[
                      _item('up-2'),
                      _item('up-1'),
                    ],
                  );
                },
            batchDeleteUploads:
                ({List<String>? taskIds, bool? all, BigInt? uid}) async {
                  calls.add((
                    action: 'delete',
                    taskIds: taskIds,
                    all: all,
                    uid: uid,
                  ));
                  return _dto(
                    items: <rust.UploadBatchItemDto>[
                      _item('up-1'),
                      _item('up-2', success: false, error: null),
                    ],
                  );
                },
          ),
        );
        expect(repo, isA<BatchUploadsRepository>());

        final List<String> input = <String>[
          ' up-1 ',
          '',
          'up-2',
          'up-1',
          '   ',
          'up-3',
        ];
        final UploadBatchResult paused = await repo.batchPauseUploads(input);
        expect(input, <String>[' up-1 ', '', 'up-2', 'up-1', '   ', 'up-3']);
        expect(calls, hasLength(1));
        expect(calls.single.action, 'pause');
        expect(calls.single.taskIds, <String>['up-1', 'up-2', 'up-3']);
        expect(calls.single.all, isNull);
        expect(calls.single.uid, isNull);
        expect(paused.total, 3);
        expect(paused.successCount, 2);
        expect(paused.failedCount, 1);
        expect(paused.items.map((UploadBatchItem i) => i.taskId), <String>[
          'up-1',
          'up-2',
          'up-3',
        ]);
        expect(paused.items[0].success, isTrue);
        expect(paused.items[0].error, isNull);
        expect(paused.items[1].success, isFalse);
        expect(paused.items[1].error, '任务不存在');
        expect(paused.items[2].success, isTrue);
        expect(paused.hasFailures, isTrue);
        expect(paused.isPartialFailure, isTrue);
        expect(paused.isTotalFailure, isFalse);
        expect(paused.isAllSuccess, isFalse);
        expect(paused.failedItems.single.taskId, 'up-2');
        expect(paused.failedTaskIds, <String>['up-2']);
        expect(paused.succeededTaskIds, <String>['up-1', 'up-3']);

        final UploadBatchResult resumed = await repo.batchResumeUploads(
          <String>[' up-2 ', 'up-1'],
        );
        expect(calls, hasLength(2));
        expect(calls[1].action, 'resume');
        expect(calls[1].taskIds, <String>['up-2', 'up-1']);
        expect(calls[1].all, isNull);
        expect(calls[1].uid, isNull);
        expect(resumed.total, 2);
        expect(resumed.successCount, 2);
        expect(resumed.failedCount, 0);
        expect(resumed.items.map((UploadBatchItem i) => i.taskId), <String>[
          'up-2',
          'up-1',
        ]);
        expect(resumed.hasFailures, isFalse);
        expect(resumed.isAllSuccess, isTrue);
        expect(resumed.isPartialFailure, isFalse);
        expect(resumed.failedItems, isEmpty);

        final UploadBatchResult deleted = await repo.batchDeleteUploads(
          <String>['up-1', 'up-2', 'up-1'],
        );
        expect(calls, hasLength(3));
        expect(calls[2].action, 'delete');
        expect(calls[2].taskIds, <String>['up-1', 'up-2']);
        expect(calls[2].all, isNull);
        expect(calls[2].uid, isNull);
        expect(deleted.total, 2);
        expect(deleted.successCount, 1);
        expect(deleted.failedCount, 1);
        expect(deleted.items[1].success, isFalse);
        expect(
          deleted.items[1].error,
          isNull,
          reason: 'preserve null/empty error as sent',
        );
        expect(deleted.hasFailures, isTrue);
        expect(deleted.failedItems.single.error, isNull);
      },
    );

    test(
      'preserves total/success/failed counts and per-item null errors exactly from the DTO',
      () async {
        final FfiTransfersRepository repo = FfiTransfersRepository(
          api: FfiTransfersApi(
            batchDeleteUploads:
                ({List<String>? taskIds, bool? all, BigInt? uid}) async => _dto(
                  total: 5,
                  successCount: 0,
                  failedCount: 5,
                  items: <rust.UploadBatchItemDto>[
                    _item('a', success: false, error: null),
                    _item('b', success: false, error: ''),
                    _item('c', success: false, error: ' 原始错误 '),
                  ],
                ),
          ),
        );
        final UploadBatchResult result = await repo.batchDeleteUploads(<String>[
          'a',
          'b',
          'c',
        ]);
        expect(result.total, 5);
        expect(result.successCount, 0);
        expect(result.failedCount, 5);
        expect(result.isTotalFailure, isTrue);
        expect(result.isPartialFailure, isFalse);
        expect(result.hasFailures, isTrue);
        expect(result.items.map((UploadBatchItem i) => i.error), <String?>[
          null,
          '',
          ' 原始错误 ',
        ]);
        expect(result.items[2].error, ' 原始错误 ');
      },
    );

    test(
      'empty/blank taskIds are rejected locally with invalid_argument and zero FFI calls for all three actions',
      () async {
        int calls = 0;
        Future<rust.UploadBatchResultDto> record() async {
          calls++;
          return _dto(items: const <rust.UploadBatchItemDto>[]);
        }

        final FfiTransfersRepository repo = FfiTransfersRepository(
          api: FfiTransfersApi(
            batchPauseUploads:
                ({List<String>? taskIds, bool? all, BigInt? uid}) => record(),
            batchResumeUploads:
                ({List<String>? taskIds, bool? all, BigInt? uid}) => record(),
            batchDeleteUploads:
                ({List<String>? taskIds, bool? all, BigInt? uid}) => record(),
          ),
        );
        Future<void> expectInvalid(Future<UploadBatchResult> future) async {
          await expectLater(
            future,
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
                    isNotEmpty,
                  ),
            ),
          );
        }

        await expectInvalid(repo.batchPauseUploads(const <String>[]));
        await expectInvalid(repo.batchPauseUploads(const <String>['', '   ']));
        await expectInvalid(repo.batchResumeUploads(const <String>[' ', '\t']));
        await expectInvalid(repo.batchDeleteUploads(const <String>[]));
        await expectInvalid(repo.batchDeleteUploads(const <String>['', '  ']));
        expect(calls, 0);
      },
    );

    test(
      'maps BridgeError from every batch action through guardFfi with code/message/retryable intact',
      () async {
        final FfiTransfersRepository repo = FfiTransfersRepository(
          api: FfiTransfersApi(
            batchPauseUploads:
                ({List<String>? taskIds, bool? all, BigInt? uid}) async {
                  throw const rust.BridgeError(
                    code: 'not_authenticated',
                    message: '尚未登录，请先登录百度网盘账号',
                    retryable: false,
                    details: 'no active account',
                  );
                },
            batchResumeUploads:
                ({List<String>? taskIds, bool? all, BigInt? uid}) async {
                  throw const rust.BridgeError(
                    code: 'internal',
                    message: '恢复上传任务失败',
                    retryable: true,
                  );
                },
            batchDeleteUploads:
                ({List<String>? taskIds, bool? all, BigInt? uid}) async {
                  throw const rust.BridgeError(
                    code: 'session_expired',
                    message: '会话已过期，请重新登录',
                    retryable: false,
                  );
                },
          ),
        );
        await expectLater(
          repo.batchPauseUploads(<String>['up-1']),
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
          repo.batchResumeUploads(<String>['up-1', 'up-2']),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'internal')
                .having((CoreException e) => e.message, 'message', '恢复上传任务失败')
                .having((CoreException e) => e.retryable, 'retryable', isTrue),
          ),
        );
        await expectLater(
          repo.batchDeleteUploads(<String>['up-1']),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'session_expired')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '会话已过期，请重新登录',
                )
                .having((CoreException e) => e.retryable, 'retryable', isFalse),
          ),
        );
      },
    );
  });

  group('FakeBackend batch uploads', () {
    test(
      'batch pause mutates running/queued uploads only, reports completed/missing per item, dedupes ids and records normalized calls',
      () async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        expect(backend, isA<BatchUploadsRepository>());
        final UploadBatchResult result = await backend.batchPauseUploads(
          <String>['up-1', ' up-5 ', '', 'up-4', 'up-1', 'missing'],
        );
        expect(backend.batchCalls, hasLength(1));
        expect(backend.batchCalls.single.action, UploadBatchAction.pause);
        expect(backend.batchCalls.single.taskIds, <String>[
          'up-1',
          'up-5',
          'up-4',
          'missing',
        ]);
        expect(result.total, 4);
        expect(result.successCount, 2);
        expect(result.failedCount, 2);
        expect(result.hasFailures, isTrue);
        expect(result.isPartialFailure, isTrue);
        expect(result.items.map((UploadBatchItem i) => i.taskId), <String>[
          'up-1',
          'up-5',
          'up-4',
          'missing',
        ]);
        expect(result.items.map((UploadBatchItem i) => i.success), <bool>[
          true,
          true,
          false,
          false,
        ]);
        expect(result.items[0].error, isNull);
        expect(result.items[1].error, isNull);
        expect(result.items[2].error, '任务当前状态不支持暂停');
        expect(result.items[3].error, '任务不存在');

        final List<TransferTask> uploads = await backend.listTasks(
          TransferKind.upload,
        );
        TransferTask byId(String id) =>
            uploads.firstWhere((TransferTask task) => task.id == id);
        expect(byId('up-1').status, TransferStatus.paused);
        expect(byId('up-1').speedBytesPerSecond, 0);
        expect(byId('up-5').status, TransferStatus.paused);
        expect(byId('up-4').status, TransferStatus.completed);
        expect(byId('up-2').status, TransferStatus.running);
        expect(byId('up-3').status, TransferStatus.paused);
        expect(uploads, hasLength(5));
        // Failed ids didn't remove/mutate; retrying an invalid state fails again.
        final UploadBatchResult retry = await backend.batchPauseUploads(
          <String>['up-4', 'up-1'],
        );
        expect(retry.failedTaskIds, <String>['up-4', 'up-1']);
        expect(retry.items.first.error, '任务当前状态不支持暂停');
        expect(backend.batchCalls, hasLength(2));
      },
    );

    test(
      'batch resume accepts paused/failed only, restores speed, clears failure error and rejects running/queued',
      () async {
        final FakeBackend backend = FakeBackend(
          latency: Duration.zero,
          extraTasks: <TransferTask>[_failedUpload()],
        );
        final UploadBatchResult result = await backend.batchResumeUploads(
          <String>['up-3', 'up-6', 'up-2', 'up-5'],
        );
        expect(result.total, 4);
        expect(result.successCount, 2);
        expect(result.failedCount, 2);
        expect(result.items.map((UploadBatchItem i) => i.success), <bool>[
          true,
          true,
          false,
          false,
        ]);
        expect(result.items[2].error, contains('任务当前状态不支持恢复'));
        expect(result.items[2].error, contains('Uploading'));
        expect(result.items[3].error, contains('任务当前状态不支持恢复'));
        expect(result.items[3].error, contains('Pending'));
        expect(result.failedTaskIds, <String>['up-2', 'up-5']);
        expect(result.succeededTaskIds, <String>['up-3', 'up-6']);

        final List<TransferTask> uploads = await backend.listTasks(
          TransferKind.upload,
        );
        TransferTask byId(String id) =>
            uploads.firstWhere((TransferTask task) => task.id == id);
        expect(byId('up-3').status, TransferStatus.running);
        expect(byId('up-3').speedBytesPerSecond, greaterThan(0));
        expect(byId('up-6').status, TransferStatus.running);
        expect(byId('up-6').errorMessage, isNull);
        expect(byId('up-2').status, TransferStatus.running);
        expect(byId('up-5').status, TransferStatus.queued);
        expect(backend.batchCalls.single.action, UploadBatchAction.resume);
        expect(backend.batchCalls.single.taskIds, <String>[
          'up-3',
          'up-6',
          'up-2',
          'up-5',
        ]);
      },
    );

    test(
      'batch delete removes upload records in any status, leaves download tasks and reports missing ids as failures',
      () async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        final int downloadsBefore = (await backend.listTasks(
          TransferKind.download,
        )).length;
        final UploadBatchResult result = await backend.batchDeleteUploads(
          <String>['up-1', 'up-3', 'up-4', 'missing', 'dl-1'],
        );
        expect(result.total, 5);
        expect(result.successCount, 3);
        expect(result.failedCount, 2);
        expect(result.succeededTaskIds, <String>['up-1', 'up-3', 'up-4']);
        expect(result.failedTaskIds, <String>['missing', 'dl-1']);
        expect(result.items[3].error, '任务不存在');
        expect(result.items[4].error, '任务不存在');
        final List<TransferTask> uploads = await backend.listTasks(
          TransferKind.upload,
        );
        expect(uploads.map((TransferTask t) => t.id), <String>['up-2', 'up-5']);
        expect(
          (await backend.listTasks(TransferKind.download)),
          hasLength(downloadsBefore),
        );
        expect(backend.batchCalls.single.action, UploadBatchAction.delete);
        expect(backend.batchCalls.single.taskIds, <String>[
          'up-1',
          'up-3',
          'up-4',
          'missing',
          'dl-1',
        ]);
      },
    );

    test(
      'scripted per-id failure leaves that task unchanged while other ids succeed; overall error changes nothing; canned override and batchCall recording work',
      () async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        backend.batchFailureReasons['up-1'] = '模拟服务端拒绝：上传占用中';
        final UploadBatchResult partial = await backend.batchPauseUploads(
          <String>['up-1', 'up-2'],
        );
        expect(partial.successCount, 1);
        expect(partial.failedCount, 1);
        expect(partial.items.first.error, '模拟服务端拒绝：上传占用中');
        List<TransferTask> uploads = await backend.listTasks(
          TransferKind.upload,
        );
        TransferTask byId(String id) =>
            uploads.firstWhere((TransferTask task) => task.id == id);
        expect(byId('up-1').status, TransferStatus.running);
        expect(byId('up-2').status, TransferStatus.paused);

        // Overall error (delete would otherwise remove up-1): record attempt but
        // leave every task untouched.
        backend.batchError = const CoreException(
          code: 'readonly_mode',
          message: '只读模式禁止修改上传任务',
          retryable: false,
        );
        await expectLater(
          backend.batchDeleteUploads(<String>['up-1', 'up-3']),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'readonly_mode')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '只读模式禁止修改上传任务',
                )
                .having((CoreException e) => e.retryable, 'retryable', isFalse),
          ),
        );
        expect(backend.batchCalls, hasLength(2));
        expect(backend.batchCalls.last.action, UploadBatchAction.delete);
        expect(backend.batchCalls.last.taskIds, <String>['up-1', 'up-3']);
        uploads = await backend.listTasks(TransferKind.upload);
        expect(uploads.any((TransferTask t) => t.id == 'up-1'), isTrue);
        expect(uploads.any((TransferTask t) => t.id == 'up-3'), isTrue);

        // Canned override returns exactly the supplied result and does not
        // mutate tasks; clear it for normal mutation.
        backend.batchError = null;
        const UploadBatchResult override = UploadBatchResult(
          total: 2,
          successCount: 1,
          failedCount: 1,
          items: <UploadBatchItem>[
            UploadBatchItem(taskId: 'up-1', success: true),
            UploadBatchItem(taskId: 'up-2', success: false, error: null),
          ],
        );
        backend.batchResultOverride = override;
        final UploadBatchResult canned = await backend.batchResumeUploads(
          <String>['up-1', 'up-2'],
        );
        expect(canned, same(override));
        uploads = await backend.listTasks(TransferKind.upload);
        expect(
          uploads.firstWhere((TransferTask t) => t.id == 'up-1').status,
          TransferStatus.running,
        );
        expect(
          uploads.firstWhere((TransferTask t) => t.id == 'up-2').status,
          TransferStatus.paused,
        );
        expect(backend.batchCalls, hasLength(3));
        expect(backend.batchCalls.last.action, UploadBatchAction.resume);

        // Clear scripts: normal pause now succeeds on up-1.
        backend.batchResultOverride = null;
        backend.batchFailureReasons.clear();
        final UploadBatchResult success = await backend.batchPauseUploads(
          <String>['up-1'],
        );
        expect(success.isAllSuccess, isTrue);
        uploads = await backend.listTasks(TransferKind.upload);
        expect(
          uploads.firstWhere((TransferTask t) => t.id == 'up-1').status,
          TransferStatus.paused,
        );
      },
    );

    test(
      'empty ids throw invalid_argument locally without recording calls or waiting on gate; batchGate holds a call after recording without timers',
      () async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        backend.batchGate = Completer<void>();
        Future<void> expectInvalid(Future<UploadBatchResult> future) async {
          await expectLater(
            future,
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
                  ),
            ),
          );
        }

        await expectInvalid(backend.batchPauseUploads(const <String>[]));
        await expectInvalid(
          backend.batchResumeUploads(const <String>[' ', '']),
        );
        await expectInvalid(backend.batchDeleteUploads(const <String>[]));
        expect(backend.batchCalls, isEmpty);

        bool completed = false;
        final Future<UploadBatchResult> pending = backend
            .batchPauseUploads(<String>['up-1'])
            .then((UploadBatchResult result) {
              completed = true;
              return result;
            });
        await Future<void>.delayed(Duration.zero);
        expect(backend.batchCalls, hasLength(1));
        expect(backend.batchCalls.single.action, UploadBatchAction.pause);
        expect(backend.batchCalls.single.taskIds, <String>['up-1']);
        expect(completed, isFalse);
        backend.batchGate!.complete();
        final UploadBatchResult result = await pending;
        expect(completed, isTrue);
        expect(result.successCount, 1);
        expect(
          (await backend.listTasks(
            TransferKind.upload,
          )).firstWhere((TransferTask t) => t.id == 'up-1').status,
          TransferStatus.paused,
        );
      },
    );

    test(
      'FakeTransfersRepository implements BatchUploadsRepository and forwards normalized ids/actions to FakeBackend',
      () async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        final FakeTransfersRepository repo = FakeTransfersRepository(backend);
        expect(repo, isA<BatchUploadsRepository>());
        final UploadBatchResult resumed = await repo.batchResumeUploads(
          <String>['up-3', ' up-3 ', ''],
        );
        expect(resumed.successCount, 1);
        expect(backend.batchCalls.single.action, UploadBatchAction.resume);
        expect(backend.batchCalls.single.taskIds, <String>['up-3']);
        final UploadBatchResult paused = await repo.batchPauseUploads(<String>[
          'up-2',
        ]);
        expect(paused.isAllSuccess, isTrue);
        expect(backend.batchCalls.last.action, UploadBatchAction.pause);
        final UploadBatchResult deleted = await repo.batchDeleteUploads(
          const <String>['up-4'],
        );
        expect(deleted.isAllSuccess, isTrue);
        expect(backend.batchCalls.last.action, UploadBatchAction.delete);
        expect(
          (await backend.listTasks(
            TransferKind.upload,
          )).any((TransferTask t) => t.id == 'up-4'),
          isFalse,
        );
        // Existing single-task behavior stays intact.
        final TransferTask single = await repo.pause('up-1');
        expect(single.status, TransferStatus.paused);
      },
    );
  });
}
