import 'dart:async';

import 'package:baidupcs_app/data/fake_backend.dart';
import 'package:baidupcs_app/data/fake_repositories.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/data/repositories.dart';
import 'package:baidupcs_app/features/transfers/transfers_controller.dart';
import 'package:baidupcs_app/features/transfers/upload_batch_selection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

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

class _Harness {
  _Harness({
    required this.backend,
    required this.repository,
    required this.container,
    required this.subscriptions,
  });

  final FakeBackend backend;
  final TransfersRepository repository;
  final ProviderContainer container;
  final List<ProviderSubscription<dynamic>> subscriptions;

  UploadBatchSelectionController get selection =>
      container.read(uploadBatchSelectionProvider.notifier);
  UploadBatchSelectionState get selectionState =>
      container.read(uploadBatchSelectionProvider);
  UploadBatchBusyState get busy => container.read(uploadBatchBusyProvider);
  TransferListController uploadController() =>
      container.read(transferListProvider(TransferKind.upload).notifier);

  List<TransferTask> uploads() =>
      container.read(transferListProvider(TransferKind.upload)).value ??
      const <TransferTask>[];

  TransferTask task(String id) =>
      uploads().firstWhere((TransferTask task) => task.id == id);
}

Future<_Harness> _open({
  List<TransferTask>? extraTasks,
  TransfersRepository Function(FakeBackend backend)? repositoryFactory,
}) async {
  final FakeBackend backend = FakeBackend(
    latency: Duration.zero,
    extraTasks: extraTasks,
  );
  final TransfersRepository repository =
      repositoryFactory?.call(backend) ?? FakeTransfersRepository(backend);
  final ProviderContainer container = ProviderContainer(
    overrides: <Override>[
      transfersRepositoryProvider.overrideWithValue(repository),
    ],
  );
  final List<ProviderSubscription<dynamic>> subscriptions =
      <ProviderSubscription<dynamic>>[];
  subscriptions.add(
    container.listen<UploadBatchSelectionState>(
      uploadBatchSelectionProvider,
      (_, _) {},
      fireImmediately: true,
    ),
  );
  subscriptions.add(
    container.listen<UploadBatchBusyState>(
      uploadBatchBusyProvider,
      (_, _) {},
      fireImmediately: true,
    ),
  );
  subscriptions.add(
    container.listen<AsyncValue<List<TransferTask>>>(
      transferListProvider(TransferKind.upload),
      (_, _) {},
      fireImmediately: true,
    ),
  );
  subscriptions.add(
    container.listen<AsyncValue<List<TransferTask>>>(
      transferListProvider(TransferKind.download),
      (_, _) {},
      fireImmediately: true,
    ),
  );
  await container.read(transferListProvider(TransferKind.upload).future);
  await container.read(transferListProvider(TransferKind.download).future);
  final _Harness harness = _Harness(
    backend: backend,
    repository: repository,
    container: container,
    subscriptions: subscriptions,
  );
  addTearDown(() {
    for (final ProviderSubscription<dynamic> sub in subscriptions) {
      sub.close();
    }
    container.dispose();
  });
  return harness;
}

Future<void> _flush() async {
  for (int i = 0; i < 6; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

Matcher _coreError(String code, {String? message, bool? retryable}) {
  return isA<CoreException>()
      .having((CoreException e) => e.code, 'code', code)
      .having((CoreException e) => e.message, 'message', message ?? anything)
      .having(
        (CoreException e) => e.retryable,
        'retryable',
        retryable ?? anything,
      );
}

/// Legacy repository test double with only [TransfersRepository] (no batch
/// capability): delegates normal methods but deliberately doesn't implement
/// [BatchUploadsRepository].
class _NonBatchTransfersRepository implements TransfersRepository {
  _NonBatchTransfersRepository(this._inner);
  final TransfersRepository _inner;

  @override
  Future<List<TransferTask>> list(TransferKind kind) => _inner.list(kind);
  @override
  Future<TransferTask> pause(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) => _inner.pause(taskId, kind: kind, isFolder: isFolder);
  @override
  Future<TransferTask> resume(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) => _inner.resume(taskId, kind: kind, isFolder: isFolder);
  @override
  Future<TransferTask> retry(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) => _inner.retry(taskId, kind: kind, isFolder: isFolder);
  @override
  Future<void> remove(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) => _inner.remove(taskId, kind: kind, isFolder: isFolder);
  @override
  Future<List<TransferTask>> enqueueDownloads(List<FileEntry> entries) =>
      _inner.enqueueDownloads(entries);
  @override
  Future<UploadFilesResult> enqueueUploadFiles({
    required List<String> localPaths,
    required String remoteDirectory,
    bool encrypt = false,
    String? conflictStrategy,
    bool? skipRapidUpload,
  }) => _inner.enqueueUploadFiles(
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
  }) => _inner.enqueueFolderUpload(
    localFolder: localFolder,
    remoteFolder: remoteFolder,
    encrypt: encrypt,
    conflictStrategy: conflictStrategy,
    skipRapidUpload: skipRapidUpload,
  );
  @override
  Future<UploadScanStatus> getScanStatus({required String scanTaskId}) =>
      _inner.getScanStatus(scanTaskId: scanTaskId);
  @override
  Future<void> cancelScan({required String scanTaskId}) =>
      _inner.cancelScan(scanTaskId: scanTaskId);
  @override
  Future<int> clearCompletedUploads() => _inner.clearCompletedUploads();
  @override
  Future<int> clearFailedUploads() => _inner.clearFailedUploads();
}

/// Batch-capable repository that can fail the reconciliation list fetch once
/// (to verify the optimistic result is retained when refresh fails).
class _FailListAfterBatchRepository extends FakeTransfersRepository {
  _FailListAfterBatchRepository(super.backend);
  bool failLists = false;

  @override
  Future<List<TransferTask>> list(TransferKind kind) {
    if (failLists) {
      throw const CoreException(
        code: 'internal',
        message: '列表刷新暂时失败',
        retryable: true,
      );
    }
    return super.list(kind);
  }
}

void main() {
  group('UploadBatchSelectionController', () {
    test(
      'modes, toggles, select-all/clear, prune-to-existing and result application (success removed, failure retained, exit only when empty)',
      () async {
        final _Harness h = await _open();
        final UploadBatchSelectionController selection = h.selection;
        expect(h.selectionState.selectionMode, isFalse);
        expect(h.selectionState.selectedIds, isEmpty);
        expect(h.selectionState.selectedCount, 0);
        // Toggle outside selection mode is ignored.
        selection.toggle('up-1');
        expect(h.selectionState.selectedIds, isEmpty);

        selection.enterSelectionMode();
        expect(h.selectionState.selectionMode, isTrue);
        selection.toggle('up-1');
        expect(h.selectionState.selectedIds, <String>{'up-1'});
        selection.toggle('up-3');
        selection.toggle('up-1');
        selection.toggle('  ');
        expect(h.selectionState.selectedIds, <String>{'up-3'});
        expect(h.selectionState.selectedCount, 1);
        selection.exitSelectionMode();
        expect(h.selectionState.selectionMode, isFalse);
        expect(h.selectionState.selectedIds, isEmpty);

        selection.enterSelectionMode();
        selection.selectAll(<String>['up-1', ' up-2 ', 'up-1', '', '  ']);
        expect(h.selectionState.selectedIds, <String>{'up-1', 'up-2'});
        expect(h.selectionState.selectionMode, isTrue);
        selection.clearSelection();
        expect(h.selectionState.selectedIds, isEmpty);
        expect(h.selectionState.selectionMode, isTrue);
        selection.selectAll(<String>['up-1', 'up-2']);
        expect(h.selectionState.selectedIds, <String>{'up-1', 'up-2'});

        // Pure prune: non-selected updates keep the mode; last selected gone exits.
        selection.pruneTo(<String>{'up-2', 'up-4'});
        expect(h.selectionState.selectedIds, <String>{'up-2'});
        expect(h.selectionState.selectionMode, isTrue);
        selection.pruneTo(<String>{'up-4'});
        expect(h.selectionState.selectedIds, isEmpty);
        expect(h.selectionState.selectionMode, isFalse);

        // Result application: only succeeded ids are removed; failed ids stay.
        selection.enterSelectionMode();
        selection.selectAll(<String>['up-1', 'up-2', 'up-3']);
        selection.applyBatchResult(
          const UploadBatchResult(
            total: 2,
            successCount: 1,
            failedCount: 1,
            items: <UploadBatchItem>[
              UploadBatchItem(taskId: 'up-1', success: true),
              UploadBatchItem(taskId: 'up-4', success: false, error: '失败'),
            ],
          ),
        );
        expect(h.selectionState.selectedIds, <String>{'up-2', 'up-3'});
        expect(h.selectionState.selectionMode, isTrue);
        selection.applyBatchResult(
          const UploadBatchResult(
            total: 1,
            successCount: 1,
            failedCount: 0,
            items: <UploadBatchItem>[
              UploadBatchItem(taskId: 'up-2', success: true),
            ],
          ),
        );
        expect(h.selectionState.selectedIds, <String>{'up-3'});
        expect(h.selectionState.selectionMode, isTrue);
        // Failed-only result keeps selection untouched.
        selection.applyBatchResult(
          const UploadBatchResult(
            total: 1,
            successCount: 0,
            failedCount: 1,
            items: <UploadBatchItem>[
              UploadBatchItem(taskId: 'up-3', success: false, error: '失败'),
            ],
          ),
        );
        expect(h.selectionState.selectedIds, <String>{'up-3'});
        expect(h.selectionState.selectionMode, isTrue);
        selection.applyBatchResult(
          const UploadBatchResult(
            total: 1,
            successCount: 1,
            failedCount: 0,
            items: <UploadBatchItem>[
              UploadBatchItem(taskId: 'up-3', success: true),
            ],
          ),
        );
        expect(h.selectionState.selectedIds, isEmpty);
        expect(h.selectionState.selectionMode, isFalse);
      },
    );

    test(
      'busy controller tokens prevent a stale owner from clearing a newer action; invalidation resets idle and old token end is safe',
      () async {
        final _Harness h = await _open();
        final UploadBatchBusyController busy = h.container.read(
          uploadBatchBusyProvider.notifier,
        );
        final int token1 = busy.begin(UploadBatchAction.pause);
        expect(h.busy.busy, isTrue);
        expect(h.busy.action, UploadBatchAction.pause);
        final int token2 = busy.begin(UploadBatchAction.delete);
        expect(h.busy.action, UploadBatchAction.delete);
        busy.end(token1);
        expect(h.busy.action, UploadBatchAction.delete);
        busy.end(token2);
        expect(h.busy.busy, isFalse);
        expect(h.busy.action, isNull);

        final int stale = busy.begin(UploadBatchAction.resume);
        h.container.invalidate(uploadBatchBusyProvider);
        // The old notifier was disposed (inactive); ending its token cannot
        // touch the fresh idle notifier.
        busy.end(stale);
        expect(h.container.read(uploadBatchBusyProvider).busy, isFalse);
        final UploadBatchBusyController fresh = h.container.read(
          uploadBatchBusyProvider.notifier,
        );
        final int freshToken = fresh.begin(UploadBatchAction.pause);
        expect(
          h.container.read(uploadBatchBusyProvider).action,
          UploadBatchAction.pause,
        );
        busy.end(stale);
        expect(
          h.container.read(uploadBatchBusyProvider).action,
          UploadBatchAction.pause,
        );
        fresh.end(freshToken);
        expect(h.container.read(uploadBatchBusyProvider).busy, isFalse);
      },
    );

    test(
      'selection provider prunes ids when the upload list changes through a single-task removal or reload, exiting when empty',
      () async {
        final _Harness h = await _open();
        h.selection.enterSelectionMode();
        h.selection.selectAll(<String>['up-1', 'up-4']);
        expect(h.selectionState.selectedIds, <String>{'up-1', 'up-4'});
        // Single-task remove updates the list provider; selection listener prunes.
        await h.uploadController().remove('up-1');
        await _flush();
        expect(h.uploads().any((TransferTask t) => t.id == 'up-1'), isFalse);
        expect(h.selectionState.selectedIds, <String>{'up-4'});
        expect(h.selectionState.selectionMode, isTrue);

        // External reload removes the remaining selected task → exit mode.
        h.backend.batchFailureReasons.clear();
        await h.backend.clearCompletedUploads();
        h.container.invalidate(transferListProvider(TransferKind.upload));
        await _flush();
        await h.container.read(
          transferListProvider(TransferKind.upload).future,
        );
        await _flush();
        expect(h.uploads().any((TransferTask t) => t.id == 'up-4'), isFalse);
        expect(h.selectionState.selectedIds, isEmpty);
        expect(h.selectionState.selectionMode, isFalse);
      },
    );
  });

  group('TransferListController upload batch operations', () {
    test(
      'guards: download kind and non-batch repositories throw unsupported; empty ids throw invalid_argument before any FFI; no selection changes',
      () async {
        final _Harness h = await _open();
        final TransferListController downloads = h.container.read(
          transferListProvider(TransferKind.download).notifier,
        );
        await expectLater(
          downloads.batchPause(<String>['dl-1']),
          throwsA(_coreError('unsupported')),
        );
        await expectLater(
          downloads.batchResume(<String>['dl-1']),
          throwsA(_coreError('unsupported')),
        );
        await expectLater(
          downloads.batchDelete(<String>['dl-1']),
          throwsA(_coreError('unsupported')),
        );
        expect(h.backend.batchCalls, isEmpty);
        expect(h.busy.busy, isFalse);

        final TransferListController uploads = h.uploadController();
        await expectLater(
          uploads.batchPause(const <String>[]),
          throwsA(_coreError('invalid_argument')),
        );
        await expectLater(
          uploads.batchResume(const <String>['', '   ']),
          throwsA(_coreError('invalid_argument')),
        );
        await expectLater(
          uploads.batchDelete(const <String>[]),
          throwsA(_coreError('invalid_argument')),
        );
        expect(h.backend.batchCalls, isEmpty);
        expect(h.busy.busy, isFalse);
        expect(h.uploads(), hasLength(5));

        final _Harness legacy = await _open(
          repositoryFactory: (FakeBackend backend) =>
              _NonBatchTransfersRepository(FakeTransfersRepository(backend)),
        );
        expect(legacy.repository, isNot(isA<BatchUploadsRepository>()));
        await expectLater(
          legacy.uploadController().batchPause(<String>['up-1']),
          throwsA(_coreError('unsupported', message: '当前传输仓库不支持批量上传操作')),
        );
        expect(legacy.backend.batchCalls, isEmpty);
        expect(legacy.busy.busy, isFalse);
        expect(legacy.task('up-1').status, TransferStatus.running);
      },
    );

    test(
      'batchPause pauses selected tasks, sets busy/token, rejects duplicate calls while gated, refreshes authoritative state, removes succeeded ids and exits mode',
      () async {
        final _Harness h = await _open();
        h.selection.enterSelectionMode();
        h.selection.selectAll(<String>['up-1', 'up-5']);
        final Completer<void> gate = Completer<void>();
        h.backend.batchGate = gate;
        final Future<UploadBatchResult> pending = h
            .uploadController()
            .batchPause(<String>['up-1', 'up-5']);
        expect(h.uploadController().batchBusy, isTrue);
        expect(h.busy.busy, isTrue);
        expect(h.busy.action, UploadBatchAction.pause);
        expect(h.selectionState.selectedIds, <String>{'up-1', 'up-5'});
        expect(h.selectionState.selectionMode, isTrue);

        // Duplicate call while in flight is rejected locally with no second
        // repository call; selection/list remain untouched until completion.
        await expectLater(
          h.uploadController().batchPause(<String>['up-1']),
          throwsA(_coreError('batch_busy', message: '批量操作正在进行中，请稍候')),
        );
        await expectLater(
          h.uploadController().batchDelete(<String>['up-2']),
          throwsA(_coreError('batch_busy')),
        );
        await _flush();
        expect(h.backend.batchCalls, hasLength(1));
        expect(h.backend.batchCalls.single.action, UploadBatchAction.pause);
        expect(h.backend.batchCalls.single.taskIds, <String>['up-1', 'up-5']);
        expect(h.task('up-1').status, TransferStatus.running);
        expect(h.selectionState.selectedIds, <String>{'up-1', 'up-5'});

        gate.complete();
        final UploadBatchResult result = await pending;
        expect(result.isAllSuccess, isTrue);
        expect(result.successCount, 2);
        await _flush();
        expect(h.uploadController().batchBusy, isFalse);
        expect(h.busy.busy, isFalse);
        expect(h.task('up-1').status, TransferStatus.paused);
        expect(h.task('up-5').status, TransferStatus.paused);
        expect(h.task('up-2').status, TransferStatus.running);
        expect(h.selectionState.selectedIds, isEmpty);
        expect(h.selectionState.selectionMode, isFalse);
        expect(h.backend.batchCalls, hasLength(1));
      },
    );

    test(
      'batchResume succeeds for paused/failed selection (restoring state/error), while batchPause partial failure keeps only failed ids selected and leaves them unchanged; delete partial also retains failed record',
      () async {
        final _Harness h = await _open(
          extraTasks: <TransferTask>[_failedUpload()],
        );
        // Pause partial: up-1 succeeds, up-4 (completed) is rejected by Core rules.
        h.backend.batchGate = null;
        h.selection.enterSelectionMode();
        h.selection.selectAll(<String>['up-1', 'up-4']);
        final UploadBatchResult pausePartial = await h
            .uploadController()
            .batchPause(<String>['up-1', 'up-4']);
        expect(pausePartial.isPartialFailure, isTrue);
        expect(pausePartial.successCount, 1);
        expect(pausePartial.failedCount, 1);
        expect(pausePartial.failedTaskIds, <String>['up-4']);
        expect(h.task('up-1').status, TransferStatus.paused);
        expect(h.task('up-4').status, TransferStatus.completed);
        expect(h.selectionState.selectedIds, <String>{'up-4'});
        expect(h.selectionState.selectionMode, isTrue);
        expect(h.busy.busy, isFalse);

        // Delete partial: script up-4 failure, delete up-4 + up-2. up-2 is
        // removed, up-4 remains selected and still in the list.
        h.selection.toggle('up-2');
        h.backend.batchFailureReasons['up-4'] = '模拟占用：暂不能删除';
        final UploadBatchResult deletePartial = await h
            .uploadController()
            .batchDelete(<String>['up-4', 'up-2']);
        expect(deletePartial.isPartialFailure, isTrue);
        expect(deletePartial.successCount, 1);
        expect(deletePartial.failedCount, 1);
        expect(deletePartial.failedItems.single.taskId, 'up-4');
        expect(deletePartial.failedItems.single.error, '模拟占用：暂不能删除');
        expect(h.uploads().any((TransferTask t) => t.id == 'up-2'), isFalse);
        expect(h.task('up-4').status, TransferStatus.completed);
        expect(h.selectionState.selectedIds, <String>{'up-4'});
        expect(h.selectionState.selectionMode, isTrue);
        expect(h.busy.busy, isFalse);

        // Clear script and delete remaining failed item → list updates, exit.
        h.backend.batchFailureReasons.clear();
        final UploadBatchResult deleteRest = await h
            .uploadController()
            .batchDelete(<String>['up-4']);
        expect(deleteRest.isAllSuccess, isTrue);
        expect(h.uploads().any((TransferTask t) => t.id == 'up-4'), isFalse);
        expect(h.selectionState.selectedIds, isEmpty);
        expect(h.selectionState.selectionMode, isFalse);

        // Resume paused up-3 and failed up-6 (both Core-supported).
        h.selection.enterSelectionMode();
        h.selection.selectAll(<String>['up-3', 'up-6']);
        final UploadBatchResult resumeResult = await h
            .uploadController()
            .batchResume(<String>['up-3', 'up-6']);
        expect(resumeResult.isAllSuccess, isTrue);
        expect(resumeResult.successCount, 2);
        expect(h.task('up-3').status, TransferStatus.running);
        expect(h.task('up-3').speedBytesPerSecond, greaterThan(0));
        expect(h.task('up-6').status, TransferStatus.running);
        expect(h.task('up-6').errorMessage, isNull);
        expect(h.selectionState.selectedIds, isEmpty);
        expect(h.selectionState.selectionMode, isFalse);
        expect(h.backend.batchCalls.map((c) => c.action), <UploadBatchAction>[
          UploadBatchAction.pause,
          UploadBatchAction.delete,
          UploadBatchAction.delete,
          UploadBatchAction.resume,
        ]);
        // Deleting the completed up-4 (completed) and up-2 (running) never
        // touches download tasks.
        expect(
          h.container
              .read(transferListProvider(TransferKind.download))
              .value!
              .map((TransferTask t) => t.id),
          contains('dl-1'),
        );
      },
    );

    test(
      'overall batch error propagates CoreException, resets busy/batchBusy, keeps list and selection, then retry succeeds',
      () async {
        final _Harness h = await _open();
        h.selection.enterSelectionMode();
        h.selection.selectAll(<String>['up-1', 'up-2']);
        h.backend.batchError = const CoreException(
          code: 'internal',
          message: '批量暂停服务暂时不可用',
          retryable: true,
        );
        await expectLater(
          h.uploadController().batchPause(<String>['up-1', 'up-2']),
          throwsA(
            _coreError('internal', message: '批量暂停服务暂时不可用', retryable: true),
          ),
        );
        await _flush();
        expect(h.uploadController().batchBusy, isFalse);
        expect(h.busy.busy, isFalse);
        expect(h.task('up-1').status, TransferStatus.running);
        expect(h.task('up-2').status, TransferStatus.running);
        expect(h.selectionState.selectedIds, <String>{'up-1', 'up-2'});
        expect(h.selectionState.selectionMode, isTrue);
        expect(h.backend.batchCalls, hasLength(1));
        expect(h.backend.batchCalls.single.action, UploadBatchAction.pause);
        expect(h.backend.batchCalls.single.taskIds, <String>['up-1', 'up-2']);

        h.backend.batchError = null;
        final UploadBatchResult retry = await h.uploadController().batchPause(
          <String>['up-1', 'up-2'],
        );
        expect(retry.isAllSuccess, isTrue);
        expect(h.task('up-1').status, TransferStatus.paused);
        expect(h.task('up-2').status, TransferStatus.paused);
        expect(h.selectionState.selectedIds, isEmpty);
        expect(h.selectionState.selectionMode, isFalse);
        expect(h.busy.busy, isFalse);
        expect(h.backend.batchCalls, hasLength(2));
      },
    );

    test(
      'named aliases batchPauseUploads/batchResumeUploads/batchDeleteUploads accept sets/lists and forward unique ids',
      () async {
        final _Harness h = await _open();
        final UploadBatchResult pause = await h
            .uploadController()
            .batchPauseUploads(<String>{'up-1', 'up-2'});
        expect(pause.successCount, 2);
        expect(h.backend.batchCalls.last.taskIds, <String>['up-1', 'up-2']);
        final UploadBatchResult resume = await h
            .uploadController()
            .batchResumeUploads(<String>{'up-1'});
        expect(resume.isAllSuccess, isTrue);
        final UploadBatchResult delete = await h
            .uploadController()
            .batchDeleteUploads(<String>{'up-4'});
        expect(delete.isAllSuccess, isTrue);
        expect(h.uploads().any((TransferTask t) => t.id == 'up-4'), isFalse);
        expect(h.backend.batchCalls.map((c) => c.action), <UploadBatchAction>[
          UploadBatchAction.pause,
          UploadBatchAction.resume,
          UploadBatchAction.delete,
        ]);
      },
    );

    test(
      'successful batch keeps optimistic/reconciled state when the follow-up list fetch fails, returning result and clearing busy',
      () async {
        late _FailListAfterBatchRepository repo;
        final _Harness h = await _open(
          repositoryFactory: (FakeBackend backend) {
            repo = _FailListAfterBatchRepository(backend);
            return repo;
          },
        );
        h.selection.enterSelectionMode();
        h.selection.selectAll(<String>['up-1', 'up-2']);
        repo.failLists = true;
        final UploadBatchResult result = await h.uploadController().batchPause(
          <String>['up-1', 'up-2'],
        );
        expect(result.isAllSuccess, isTrue);
        expect(h.task('up-1').status, TransferStatus.paused);
        expect(h.task('up-2').status, TransferStatus.paused);
        expect(h.selectionState.selectedIds, isEmpty);
        expect(h.selectionState.selectionMode, isFalse);
        expect(h.busy.busy, isFalse);
        expect(h.backend.batchCalls, hasLength(1));
        // The failure did not throw and the next authoritative fetch works.
        repo.failLists = false;
        await _flush();
        expect(h.task('up-1').status, TransferStatus.paused);
      },
    );
  });
}
