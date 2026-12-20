import 'dart:async';

import 'package:baidupcs_app/data/core_events.dart';
import 'package:baidupcs_app/data/fake_backend.dart';
import 'package:baidupcs_app/data/fake_core_events_source.dart';
import 'package:baidupcs_app/data/fake_repositories.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/data/repositories.dart';
import 'package:baidupcs_app/features/transfers/download_batch_selection.dart';
import 'package:baidupcs_app/features/transfers/transfers_controller.dart';
import 'package:baidupcs_app/features/transfers/upload_batch_selection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

TransferTask _folder({
  String id = 'folder-dl-1',
  String name = '文件夹下载',
  TransferStatus status = TransferStatus.running,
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

  DownloadBatchSelectionState get selection =>
      container.read(downloadBatchSelectionProvider);
  DownloadBatchSelectionController get selectionController =>
      container.read(downloadBatchSelectionProvider.notifier);
  DownloadBatchBusyState get busy => container.read(downloadBatchBusyProvider);

  UploadBatchSelectionState get uploadSelection =>
      container.read(uploadBatchSelectionProvider);
  UploadBatchBusyState get uploadBusy =>
      container.read(uploadBatchBusyProvider);

  TransferListController downloadController() =>
      container.read(transferListProvider(TransferKind.download).notifier);
  TransferListController uploadController() =>
      container.read(transferListProvider(TransferKind.upload).notifier);

  List<TransferTask> downloads() =>
      container.read(transferListProvider(TransferKind.download)).value ??
      const <TransferTask>[];
  List<TransferTask> uploads() =>
      container.read(transferListProvider(TransferKind.upload)).value ??
      const <TransferTask>[];

  TransferTask download(String id) =>
      downloads().firstWhere((TransferTask t) => t.id == id);
}

Future<_Harness> _open({
  List<TransferTask>? extraTasks,
  TransfersRepository Function(FakeBackend backend)? repositoryFactory,
  FakeCoreEventsSource? events,
}) async {
  final FakeBackend backend = FakeBackend(
    latency: Duration.zero,
    extraTasks: extraTasks,
  );
  final TransfersRepository repository =
      repositoryFactory?.call(backend) ?? FakeTransfersRepository(backend);
  final FakeCoreEventsSource source = events ?? FakeCoreEventsSource();
  final ProviderContainer container = ProviderContainer(
    overrides: <Override>[
      transfersRepositoryProvider.overrideWithValue(repository),
      coreEventsSourceProvider.overrideWithValue(source),
    ],
  );
  final List<ProviderSubscription<dynamic>> subscriptions =
      <ProviderSubscription<dynamic>>[];
  subscriptions.addAll(<ProviderSubscription<dynamic>>[
    container.listen<DownloadBatchSelectionState>(
      downloadBatchSelectionProvider,
      (_, _) {},
      fireImmediately: true,
    ),
    container.listen<DownloadBatchBusyState>(
      downloadBatchBusyProvider,
      (_, _) {},
      fireImmediately: true,
    ),
    container.listen<UploadBatchSelectionState>(
      uploadBatchSelectionProvider,
      (_, _) {},
      fireImmediately: true,
    ),
    container.listen<UploadBatchBusyState>(
      uploadBatchBusyProvider,
      (_, _) {},
      fireImmediately: true,
    ),
    container.listen<AsyncValue<List<TransferTask>>>(
      transferListProvider(TransferKind.download),
      (_, _) {},
      fireImmediately: true,
    ),
    container.listen<AsyncValue<List<TransferTask>>>(
      transferListProvider(TransferKind.upload),
      (_, _) {},
      fireImmediately: true,
    ),
  ]);
  await container.read(transferListProvider(TransferKind.download).future);
  await container.read(transferListProvider(TransferKind.upload).future);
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
    source.dispose();
  });
  return harness;
}

Future<void> _flush() async {
  for (int i = 0; i < 8; i++) {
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

/// Legacy repository without the optional batch capability interfaces.
class _NoDownloadBatchRepository implements TransfersRepository {
  _NoDownloadBatchRepository(this._inner);

  final FakeTransfersRepository _inner;

  @override
  Future<List<TransferTask>> list(TransferKind kind) => _inner.list(kind);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('unexpected ${invocation.memberName}');
}

/// Extends the fake only to simulate a failed authoritative reconciliation
/// list after the batch mutation itself already succeeded.
class _FlakyDownloadListRepository extends FakeTransfersRepository {
  _FlakyDownloadListRepository(super.backend);

  bool failNextDownloadList = false;

  @override
  Future<List<TransferTask>> list(TransferKind kind) async {
    if (failNextDownloadList && kind == TransferKind.download) {
      failNextDownloadList = false;
      throw const CoreException(
        code: 'internal',
        message: '模拟列表刷新失败',
        retryable: true,
      );
    }
    return super.list(kind);
  }
}

void main() {
  group('Download batch selection & busy state', () {
    test(
      'download eligibility: pause running/queued files only; resume paused/failed files only; delete any file status; folders never eligible; select-all helper excludes folders; result retains failures and exits only when empty',
      () async {
        final _Harness h = await _open(
          extraTasks: <TransferTask>[
            _folder(id: 'folder-dl-run', status: TransferStatus.running),
            _folder(id: 'folder-dl-paused', status: TransferStatus.paused),
          ],
        );
        final List<TransferTask> tasks = h.downloads();
        final List<String> selectable = selectableDownloadBatchTaskIds(tasks);
        expect(selectable, <String>[
          'dl-1',
          'dl-2',
          'dl-3',
          'dl-4',
          'dl-5',
          'dl-6',
        ]);
        expect(selectable, isNot(contains('folder-dl-run')));
        expect(selectable, isNot(contains('folder-dl-paused')));
        expect(selectable, isNot(contains('up-1')));

        final TransferTask running = h.download('dl-1');
        final TransferTask queued = h.download('dl-6');
        final TransferTask paused = h.download('dl-3');
        final TransferTask failed = h.download('dl-5');
        final TransferTask completed = h.download('dl-4');
        final TransferTask folderRunning = tasks.firstWhere(
          (TransferTask t) => t.id == 'folder-dl-run',
        );
        final TransferTask folderPaused = tasks.firstWhere(
          (TransferTask t) => t.id == 'folder-dl-paused',
        );
        expect(isDownloadBatchPauseEligible(running), isTrue);
        expect(isDownloadBatchPauseEligible(queued), isTrue);
        expect(isDownloadBatchPauseEligible(paused), isFalse);
        expect(isDownloadBatchPauseEligible(failed), isFalse);
        expect(isDownloadBatchPauseEligible(completed), isFalse);
        expect(isDownloadBatchPauseEligible(folderRunning), isFalse);
        expect(isDownloadBatchResumeEligible(paused), isTrue);
        expect(isDownloadBatchResumeEligible(failed), isTrue);
        expect(isDownloadBatchResumeEligible(running), isFalse);
        expect(isDownloadBatchResumeEligible(queued), isFalse);
        expect(isDownloadBatchResumeEligible(completed), isFalse);
        expect(isDownloadBatchResumeEligible(folderPaused), isFalse);
        for (final TransferTask task in <TransferTask>[
          running,
          queued,
          paused,
          failed,
          completed,
        ]) {
          expect(isDownloadBatchDeleteEligible(task), isTrue);
        }
        expect(isDownloadBatchDeleteEligible(folderRunning), isFalse);
        expect(isDownloadBatchDeleteEligible(folderPaused), isFalse);

        // Controller-level eligibility requires every selected id to exist and
        // every task to be an eligible file download (folder or mixed -> off).
        expect(
          canBatchPauseDownloads(tasks, <String>{'dl-1', 'dl-6'}),
          isTrue,
        );
        expect(
          canBatchPauseDownloads(tasks, <String>{'dl-1', 'dl-3'}),
          isFalse,
        );
        expect(
          canBatchPauseDownloads(tasks, <String>{'dl-1', 'folder-dl-run'}),
          isFalse,
        );
        expect(
          canBatchPauseDownloads(tasks, <String>{'dl-1', 'missing'}),
          isFalse,
        );
        expect(canBatchPauseDownloads(tasks, const <String>{}), isFalse);
        expect(
          canBatchResumeDownloads(tasks, <String>{'dl-3', 'dl-5'}),
          isTrue,
        );
        expect(
          canBatchResumeDownloads(tasks, <String>{'dl-3', 'dl-1'}),
          isFalse,
        );
        expect(
          canBatchResumeDownloads(tasks, <String>{'dl-3', 'folder-dl-paused'}),
          isFalse,
        );
        expect(canBatchResumeDownloads(tasks, const <String>{}), isFalse);
        expect(
          canBatchDeleteDownloads(tasks, <String>{'dl-1', 'dl-4', 'dl-5'}),
          isTrue,
        );
        expect(
          canBatchDeleteDownloads(tasks, <String>{'dl-1', 'folder-dl-run'}),
          isFalse,
        );
        expect(
          canBatchDeleteDownloads(tasks, <String>{'folder-dl-run'}),
          isFalse,
        );
        expect(
          canBatchDeleteDownloads(tasks, <String>{'dl-1', 'missing'}),
          isFalse,
        );
        expect(canBatchDeleteDownloads(tasks, const <String>{}), isFalse);

        // Selection mode lifecycle.
        expect(h.selection.selectionMode, isFalse);
        expect(h.selection.selectedIds, isEmpty);
        h.selectionController.toggle('dl-1'); // no-op outside selection mode
        expect(h.selection.selectedIds, isEmpty);
        h.selectionController.enterSelectionMode();
        expect(h.selection.selectionMode, isTrue);
        h.selectionController.toggle('dl-1');
        h.selectionController.toggle('dl-6');
        expect(h.selection.selectedIds, <String>{'dl-1', 'dl-6'});
        h.selectionController.clearSelection();
        expect(h.selection.selectionMode, isTrue);
        expect(h.selection.selectedIds, isEmpty);
        h.selectionController.selectAll(selectable);
        expect(h.selection.selectionMode, isTrue);
        expect(h.selection.selectedIds, selectable.toSet());
        expect(h.selection.selectedCount, 6);
        h.selectionController.clearSelection();
        h.selectionController.toggle('dl-1');
        h.selectionController.toggle('dl-2');
        h.selectionController.toggle('dl-3');

        // Result matching is by taskId and preserves order independence.
        h.selectionController.applyBatchResult(
          const DownloadBatchResult(
            total: 3,
            successCount: 1,
            failedCount: 2,
            items: <DownloadBatchItem>[
              DownloadBatchItem(taskId: 'dl-3', success: false, error: '失败'),
              DownloadBatchItem(taskId: 'dl-1', success: true),
              DownloadBatchItem(taskId: 'dl-2', success: false, error: null),
            ],
          ),
        );
        expect(h.selection.selectedIds, <String>{'dl-2', 'dl-3'});
        expect(h.selection.selectionMode, isTrue);
        h.selectionController.applyBatchResult(
          const DownloadBatchResult(
            total: 1,
            successCount: 1,
            failedCount: 0,
            items: <DownloadBatchItem>[
              DownloadBatchItem(taskId: 'dl-2', success: true),
            ],
          ),
        );
        expect(h.selection.selectedIds, <String>{'dl-3'});
        expect(h.selection.selectionMode, isTrue);
        h.selectionController.applyBatchResult(
          const DownloadBatchResult(
            total: 1,
            successCount: 1,
            failedCount: 0,
            items: <DownloadBatchItem>[
              DownloadBatchItem(taskId: 'dl-9', success: true),
            ],
          ),
        );
        expect(h.selection.selectedIds, <String>{'dl-3'});
        h.selectionController.applyBatchResult(
          const DownloadBatchResult(
            total: 1,
            successCount: 1,
            failedCount: 0,
            items: <DownloadBatchItem>[
              DownloadBatchItem(taskId: 'dl-3', success: true),
            ],
          ),
        );
        expect(h.selection.selectedIds, isEmpty);
        expect(h.selection.selectionMode, isFalse);

        h.selectionController.enterSelectionMode();
        h.selectionController.toggle('dl-1');
        h.selectionController.exitSelectionMode();
        expect(h.selection.selectionMode, isFalse);
        expect(h.selection.selectedIds, isEmpty);
      },
    );

    test(
      'download selection/busy are independent from upload selection/busy; busy tokens are stale-safe and invalidation resets idle',
      () async {
        final _Harness h = await _open(extraTasks: <TransferTask>[_folder()]);
        expect(h.selection.selectionMode, isFalse);
        expect(h.uploadSelection.selectionMode, isFalse);

        h.selectionController.enterSelectionMode();
        h.selectionController.toggle('dl-1');
        h.container.read(uploadBatchSelectionProvider.notifier)
          ..enterSelectionMode()
          ..toggle('up-1');
        expect(h.selection.selectedIds, <String>{'dl-1'});
        expect(h.uploadSelection.selectedIds, <String>{'up-1'});

        // Entering/exiting upload mode never changes the download selection.
        h.container.read(uploadBatchSelectionProvider.notifier).exitSelectionMode();
        expect(h.uploadSelection.selectionMode, isFalse);
        expect(h.uploadSelection.selectedIds, isEmpty);
        expect(h.selection.selectionMode, isTrue);
        expect(h.selection.selectedIds, <String>{'dl-1'});

        final UploadBatchBusyController uploadBusy =
            h.container.read(uploadBatchBusyProvider.notifier);
        final DownloadBatchBusyController downloadBusy =
            h.container.read(downloadBatchBusyProvider.notifier);
        final int upToken = uploadBusy.begin(UploadBatchAction.pause);
        expect(h.uploadBusy.busy, isTrue);
        expect(h.uploadBusy.action, UploadBatchAction.pause);
        expect(h.busy.busy, isFalse);
        expect(h.busy.action, isNull);
        final int downToken = downloadBusy.begin(DownloadBatchAction.resume);
        expect(h.busy.busy, isTrue);
        expect(h.busy.action, UploadBatchAction.resume);
        expect(h.uploadBusy.action, UploadBatchAction.pause);
        // A stale token cannot clear a newer download action.
        final int newer = downloadBusy.begin(DownloadBatchAction.delete);
        downloadBusy.end(downToken);
        expect(h.busy.busy, isTrue);
        expect(h.busy.action, UploadBatchAction.delete);
        downloadBusy.end(newer);
        expect(h.busy.busy, isFalse);
        expect(h.uploadBusy.busy, isTrue);
        uploadBusy.end(upToken);
        expect(h.uploadBusy.busy, isFalse);

        final int stale = downloadBusy.begin(DownloadBatchAction.pause);
        h.container.invalidate(downloadBatchBusyProvider);
        expect(h.busy.busy, isFalse);
        h.container.read(downloadBatchBusyProvider.notifier).end(stale);
        expect(h.busy.busy, isFalse);
        final int freshToken = h.container
            .read(downloadBatchBusyProvider.notifier)
            .begin(DownloadBatchAction.pause);
        expect(freshToken, greaterThan(0));
        expect(h.busy.busy, isTrue);
        h.container.read(downloadBatchBusyProvider.notifier).end(freshToken);
        expect(h.busy.busy, isFalse);
      },
    );
  });

  group('TransferListController download batch operations', () {
    test(
      'guards: upload controller rejects download methods; empty/blank ids reject locally; legacy repositories without BatchDownloadsRepository reject with unsupported',
      () async {
        final _Harness h = await _open(extraTasks: <TransferTask>[_folder()]);
        h.selectionController
          ..enterSelectionMode()
          ..toggle('dl-1');
        final TransferListController downloads = h.downloadController();
        final TransferListController uploads = h.uploadController();

        await expectLater(
          uploads.batchPauseDownloads(<String>['dl-1']),
          throwsA(
            _coreError(
              'unsupported',
              message: '仅下载任务支持批量操作',
              retryable: false,
            ),
          ),
        );
        await expectLater(
          uploads.batchResumeDownloads(<String>['dl-1']),
          throwsA(_coreError('unsupported')),
        );
        await expectLater(
          uploads.batchDeleteDownloads(<String>['dl-1'], deleteFiles: true),
          throwsA(_coreError('unsupported')),
        );
        // Upload's generic methods remain upload-only (old behavior intact).
        await expectLater(
          downloads.batchPause(<String>['dl-1']),
          throwsA(_coreError('unsupported')),
        );
        expect(h.backend.downloadBatchCalls, isEmpty);
        expect(h.backend.batchCalls, isEmpty);
        expect(h.busy.busy, isFalse);
        expect(h.uploadBusy.busy, isFalse);
        expect(h.selection.selectedIds, <String>{'dl-1'});

        for (final Future<DownloadBatchResult> call
            in <Future<DownloadBatchResult>>[
              downloads.batchPauseDownloads(const <String>[]),
              downloads.batchPauseDownloads(const <String>['', ' ', '\t']),
              downloads.batchResumeDownloads(const <String>[]),
              downloads.batchResumeDownloads(const <String>[' ', '']),
              downloads.batchDeleteDownloads(const <String>[]),
              downloads.batchDeleteDownloads(
                const <String>['', '\n'],
                deleteFiles: true,
              ),
            ]) {
          await expectLater(
            call,
            throwsA(
              _coreError(
                'invalid_argument',
                message: '请选择要操作的下载任务',
                retryable: false,
              ),
            ),
          );
        }
        expect(h.backend.downloadBatchCalls, isEmpty);
        expect(h.busy.busy, isFalse);
        expect(h.selection.selectedIds, <String>{'dl-1'});
        expect(h.downloads(), hasLength(7));

        final _Harness legacy = await _open(
          extraTasks: <TransferTask>[_folder()],
          repositoryFactory: (FakeBackend backend) =>
              _NoDownloadBatchRepository(FakeTransfersRepository(backend)),
        );
        expect(legacy.repository, isNot(isA<BatchDownloadsRepository>()));
        await expectLater(
          legacy.downloadController().batchPauseDownloads(<String>['dl-1']),
          throwsA(
            _coreError(
              'unsupported',
              message: '当前传输仓库不支持批量下载操作',
              retryable: false,
            ),
          ),
        );
        await expectLater(
          legacy.downloadController().batchResumeDownloads(<String>['dl-3']),
          throwsA(_coreError('unsupported')),
        );
        await expectLater(
          legacy.downloadController().batchDeleteDownloads(
            <String>['dl-1'],
            deleteFiles: true,
          ),
          throwsA(_coreError('unsupported')),
        );
        expect(legacy.backend.downloadBatchCalls, isEmpty);
        expect(legacy.busy.busy, isFalse);
        expect(legacy.download('dl-1').status, TransferStatus.running);
      },
    );

    test(
      'gated pause: busy/token, duplicate rejection, normalized ids, no early mutation, authoritative refresh, selection removed/exited; upload batch runs independently in parallel; folder untouched',
      () async {
        final _Harness h = await _open(
          extraTasks: <TransferTask>[_folder(id: 'folder-dl-1')],
        );
        h.selectionController
          ..enterSelectionMode()
          ..selectAll(const <String>['dl-1', 'dl-6']);
        final Completer<void> gate = Completer<void>();
        h.backend.downloadBatchGate = gate;
        final Future<DownloadBatchResult> pending = h
            .downloadController()
            .batchPauseDownloads(const <String>[
              ' dl-1 ',
              '',
              'dl-6',
              'dl-1',
              '   ',
            ]);
        await _flush();
        expect(h.downloadController().batchBusy, isTrue);
        expect(h.busy.busy, isTrue);
        expect(h.busy.action, DownloadBatchAction.pause);
        expect(h.uploadBusy.busy, isFalse);
        expect(h.backend.downloadBatchCalls, hasLength(1));
        expect(h.backend.downloadBatchCalls.single.action, DownloadBatchAction.pause);
        expect(
          h.backend.downloadBatchCalls.single.taskIds,
          <String>['dl-1', 'dl-6'],
        );
        expect(h.backend.downloadBatchCalls.single.deleteFiles, isFalse);
        // Gate is awaited after recording, before any optimistic/Core mutation.
        expect(h.download('dl-1').status, TransferStatus.running);
        expect(h.download('dl-6').status, TransferStatus.queued);
        expect(h.selection.selectedIds, <String>{'dl-1', 'dl-6'});

        await expectLater(
          h.downloadController().batchPauseDownloads(const <String>['dl-1']),
          throwsA(
            _coreError(
              'batch_busy',
              message: '批量操作正在进行中，请稍候',
              retryable: false,
            ),
          ),
        );
        await expectLater(
          h.downloadController().batchDeleteDownloads(const <String>['dl-1']),
          throwsA(_coreError('batch_busy')),
        );
        expect(h.backend.downloadBatchCalls, hasLength(1));

        // Upload controller/busy is a completely separate instance and can
        // finish a batch while the download batch is still gated.
        final UploadBatchResult uploadResult = await h
            .uploadController()
            .batchPause(const <String>['up-1']);
        expect(uploadResult.isAllSuccess, isTrue);
        expect(h.backend.batchCalls.single.taskIds, <String>['up-1']);
        expect(h.uploadBusy.busy, isFalse);
        expect(h.downloadController().batchBusy, isTrue);
        expect(h.busy.action, DownloadBatchAction.pause);
        expect(h.backend.downloadBatchCalls, hasLength(1));

        gate.complete();
        final DownloadBatchResult result = await pending;
        await _flush();
        expect(result.isAllSuccess, isTrue);
        expect(result.total, 2);
        expect(h.downloadController().batchBusy, isFalse);
        expect(h.busy.busy, isFalse);
        expect(h.busy.action, isNull);
        expect(h.download('dl-1').status, TransferStatus.paused);
        expect(h.download('dl-1').speedBytesPerSecond, 0);
        expect(h.download('dl-6').status, TransferStatus.paused);
        expect(h.download('folder-dl-1').status, TransferStatus.running);
        expect(h.selection.selectedIds, isEmpty);
        expect(h.selection.selectionMode, isFalse);
        expect(h.backend.downloadBatchCalls, hasLength(1));
        expect(h.backend.localDownloadFiles, <String>{'dl-4'});
      },
    );

    test(
      'resume selected paused/failed files succeeds, clears errors, restores a running state with speed, removes selection and exits; folder untouched',
      () async {
        final _Harness h = await _open(
          extraTasks: <TransferTask>[
            _folder(id: 'folder-dl-2', status: TransferStatus.paused),
          ],
        );
        h.selectionController
          ..enterSelectionMode()
          ..selectAll(const <String>['dl-3', 'dl-5']);
        final DownloadBatchResult result = await h
            .downloadController()
            .batchResumeDownloads(const <String>['dl-3', 'dl-5']);
        await _flush();
        expect(result.isAllSuccess, isTrue);
        expect(result.total, 2);
        expect(h.backend.downloadBatchCalls.single.action, DownloadBatchAction.resume);
        expect(h.backend.downloadBatchCalls.single.taskIds, <String>['dl-3', 'dl-5']);
        expect(h.backend.downloadBatchCalls.single.deleteFiles, isFalse);
        expect(h.download('dl-3').status, TransferStatus.running);
        expect(h.download('dl-3').speedBytesPerSecond, greaterThan(0));
        expect(h.download('dl-5').status, TransferStatus.running);
        expect(h.download('dl-5').errorMessage, isNull);
        expect(h.download('dl-5').speedBytesPerSecond, greaterThan(0));
        expect(h.download('dl-1').status, TransferStatus.running);
        expect(h.download('folder-dl-2').status, TransferStatus.paused);
        expect(h.busy.busy, isFalse);
        expect(h.downloadController().batchBusy, isFalse);
        expect(h.selection.selectedIds, isEmpty);
        expect(h.selection.selectionMode, isFalse);
      },
    );

    test(
      'delete passes deleteFiles true/default false exactly, removes any selected file status, cleans only completed local output on true, keeps folder records, and exits selection',
      () async {
        final _Harness h = await _open(
          extraTasks: <TransferTask>[
            _folder(id: 'folder-dl-1'),
            _folder(id: 'folder-dl-2', status: TransferStatus.paused),
          ],
        );
        expect(h.backend.localDownloadFiles, <String>{'dl-4'});
        h.selectionController
          ..enterSelectionMode()
          ..selectAll(const <String>['dl-1', 'dl-4', 'dl-5']);
        final DownloadBatchResult deleted = await h
            .downloadController()
            .batchDeleteDownloads(
              const <String>['dl-1', 'dl-4', 'dl-5'],
              deleteFiles: true,
            );
        await _flush();
        expect(deleted.isAllSuccess, isTrue);
        expect(deleted.successCount, 3);
        expect(h.backend.downloadBatchCalls.single.action, DownloadBatchAction.delete);
        expect(h.backend.downloadBatchCalls.single.taskIds, <String>['dl-1', 'dl-4', 'dl-5']);
        expect(h.backend.downloadBatchCalls.single.deleteFiles, isTrue);
        expect(
          h.downloads().map((TransferTask t) => t.id).toList(),
          <String>['folder-dl-1', 'folder-dl-2', 'dl-2', 'dl-3', 'dl-6'],
        );
        expect(h.download('folder-dl-1').status, TransferStatus.running);
        expect(h.download('folder-dl-2').status, TransferStatus.paused);
        expect(h.backend.localDownloadFiles, isEmpty);
        expect(h.backend.deletedLocalFiles, <String>['dl-4']);
        expect(h.selection.selectedIds, isEmpty);
        expect(h.selection.selectionMode, isFalse);
        expect(h.busy.busy, isFalse);
        expect(h.uploadBusy.busy, isFalse);

        // Default deleteFiles=false removes the completed record but keeps its
        // simulated local output and never marks it deleted.
        final _Harness kept = await _open(extraTasks: <TransferTask>[_folder()]);
        expect(kept.backend.localDownloadFiles, <String>{'dl-4'});
        kept.selectionController
          ..enterSelectionMode()
          ..selectAll(const <String>['dl-4', 'dl-6']);
        final DownloadBatchResult recordOnly = await kept
            .downloadController()
            .batchDeleteDownloads(const <String>['dl-4', 'dl-6']);
        await _flush();
        expect(recordOnly.isAllSuccess, isTrue);
        expect(kept.backend.downloadBatchCalls.single.deleteFiles, isFalse);
        expect(kept.downloads().any((TransferTask t) => t.id == 'dl-4'), isFalse);
        expect(kept.downloads().any((TransferTask t) => t.id == 'dl-6'), isFalse);
        expect(kept.backend.localDownloadFiles, <String>{'dl-4'});
        expect(kept.backend.deletedLocalFiles, isEmpty);
        expect(kept.selection.selectedIds, isEmpty);
        expect(kept.selection.selectionMode, isFalse);
      },
    );

    test(
      'partial failure keeps failed ids selected and unchanged while succeeded ids are removed/applied; retry succeeds and clears selection; delete partial keeps failed record',
      () async {
        final _Harness h = await _open(
          extraTasks: <TransferTask>[_folder()],
        );
        h.backend.downloadBatchFailureReasons['dl-1'] = '模拟：任务被占用';
        h.selectionController
          ..enterSelectionMode()
          ..selectAll(const <String>['dl-1', 'dl-6']);
        final DownloadBatchResult pauseResult = await h
            .downloadController()
            .batchPauseDownloads(const <String>['dl-1', 'dl-6']);
        await _flush();
        expect(pauseResult.isPartialFailure, isTrue);
        expect(pauseResult.successCount, 1);
        expect(pauseResult.failedCount, 1);
        expect(pauseResult.items[0].taskId, 'dl-1');
        expect(pauseResult.items[0].success, isFalse);
        expect(pauseResult.items[0].error, '模拟：任务被占用');
        expect(pauseResult.items[1].taskId, 'dl-6');
        expect(pauseResult.items[1].success, isTrue);
        expect(h.download('dl-1').status, TransferStatus.running);
        expect(h.download('dl-6').status, TransferStatus.paused);
        expect(h.download('folder-dl-1').status, TransferStatus.running);
        expect(h.selection.selectedIds, <String>{'dl-1'});
        expect(h.selection.selectionMode, isTrue);
        expect(h.busy.busy, isFalse);
        h.backend.downloadBatchFailureReasons.clear();
        final DownloadBatchResult retry = await h
            .downloadController()
            .batchPauseDownloads(const <String>['dl-1']);
        await _flush();
        expect(retry.isAllSuccess, isTrue);
        expect(h.download('dl-1').status, TransferStatus.paused);
        expect(h.selection.selectedIds, isEmpty);
        expect(h.selection.selectionMode, isFalse);

        h.backend.downloadBatchFailureReasons['dl-2'] = '模拟：暂不可删除';
        h.selectionController
          ..enterSelectionMode()
          ..selectAll(const <String>['dl-2', 'dl-4']);
        final DownloadBatchResult deleteResult = await h
            .downloadController()
            .batchDeleteDownloads(const <String>['dl-2', 'dl-4']);
        await _flush();
        expect(deleteResult.isPartialFailure, isTrue);
        expect(deleteResult.succeededTaskIds, <String>['dl-4']);
        expect(deleteResult.failedTaskIds, <String>['dl-2']);
        expect(deleteResult.failedItems.single.error, '模拟：暂不可删除');
        expect(h.downloads().any((TransferTask t) => t.id == 'dl-4'), isFalse);
        expect(h.download('dl-2').status, TransferStatus.running);
        expect(h.selection.selectedIds, <String>{'dl-2'});
        expect(h.selection.selectionMode, isTrue);
        // Failed completed-record deletion keeps its local output (false).
        expect(h.backend.localDownloadFiles, <String>{'dl-4'});
        expect(h.backend.deletedLocalFiles, isEmpty);
        // Clearing the script and retrying removes dl-2 and exits selection.
        h.backend.downloadBatchFailureReasons.clear();
        final DownloadBatchResult deleteRetry = await h
            .downloadController()
            .batchDeleteDownloads(const <String>['dl-2']);
        await _flush();
        expect(deleteRetry.isAllSuccess, isTrue);
        expect(h.downloads().any((TransferTask t) => t.id == 'dl-2'), isFalse);
        expect(h.selection.selectedIds, isEmpty);
        expect(h.selection.selectionMode, isFalse);
      },
    );

    test(
      'overall CoreException propagates with busy reset, leaves list/selection intact, then retry succeeds',
      () async {
        final _Harness h = await _open(
          extraTasks: <TransferTask>[_folder()],
        );
        h.selectionController
          ..enterSelectionMode()
          ..selectAll(const <String>['dl-1', 'dl-6']);
        const CoreException error = CoreException(
          code: 'internal',
          message: '模拟下载批量整体失败',
          retryable: true,
        );
        h.backend.downloadBatchError = error;
        await expectLater(
          h.downloadController().batchPauseDownloads(const <String>[
            'dl-1',
            'dl-6',
          ]),
          throwsA(same(error)),
        );
        await _flush();
        expect(h.busy.busy, isFalse);
        expect(h.busy.action, isNull);
        expect(h.downloadController().batchBusy, isFalse);
        expect(h.backend.downloadBatchCalls, hasLength(1));
        expect(h.download('dl-1').status, TransferStatus.running);
        expect(h.download('dl-6').status, TransferStatus.queued);
        expect(h.download('folder-dl-1').status, TransferStatus.running);
        expect(h.selection.selectedIds, <String>{'dl-1', 'dl-6'});
        expect(h.selection.selectionMode, isTrue);

        h.backend.downloadBatchError = null;
        final DownloadBatchResult retry = await h
            .downloadController()
            .batchPauseDownloads(const <String>['dl-1', 'dl-6']);
        await _flush();
        expect(retry.isAllSuccess, isTrue);
        expect(h.backend.downloadBatchCalls, hasLength(2));
        expect(h.download('dl-1').status, TransferStatus.paused);
        expect(h.download('dl-6').status, TransferStatus.paused);
        expect(h.selection.selectedIds, isEmpty);
        expect(h.selection.selectionMode, isFalse);
      },
    );

    test(
      'successful batch keeps optimistic result when authoritative list refresh fails, then clears busy and updates selection',
      () async {
        late _FlakyDownloadListRepository flaky;
        final _Harness h = await _open(
          repositoryFactory: (FakeBackend backend) {
            flaky = _FlakyDownloadListRepository(backend);
            return flaky;
          },
        );
        h.selectionController
          ..enterSelectionMode()
          ..selectAll(const <String>['dl-1', 'dl-6']);
        flaky.failNextDownloadList = true;
        final DownloadBatchResult result = await h
            .downloadController()
            .batchPauseDownloads(const <String>['dl-1', 'dl-6']);
        await _flush();
        expect(result.isAllSuccess, isTrue);
        expect(h.backend.downloadBatchCalls.single.taskIds, <String>['dl-1', 'dl-6']);
        expect(h.download('dl-1').status, TransferStatus.paused);
        expect(h.download('dl-1').speedBytesPerSecond, 0);
        expect(h.download('dl-6').status, TransferStatus.paused);
        expect(h.busy.busy, isFalse);
        expect(h.downloadController().batchBusy, isFalse);
        expect(h.selection.selectedIds, isEmpty);
        expect(h.selection.selectionMode, isFalse);
      },
    );

    test(
      'single-task remove/reload prunes download selection independently of upload selection; folder single actions remain outside batch selection and do not prune selected file ids',
      () async {
        final _Harness h = await _open(
          extraTasks: <TransferTask>[
            _folder(id: 'folder-dl-1'),
            _folder(id: 'folder-dl-2', status: TransferStatus.paused),
          ],
        );
        h.selectionController
          ..enterSelectionMode()
          ..selectAll(const <String>['dl-1']);
        h.container
            .read(uploadBatchSelectionProvider.notifier)
          ..enterSelectionMode()
          ..toggle('up-1');
        await h.uploadController().remove('up-1');
        await _flush();
        expect(h.uploadSelection.selectedIds, isEmpty);
        expect(h.uploadSelection.selectionMode, isFalse);
        expect(h.selection.selectedIds, <String>{'dl-1'});
        expect(h.selection.selectionMode, isTrue);

        await h.downloadController().remove('dl-1');
        await _flush();
        expect(h.downloads().any((TransferTask t) => t.id == 'dl-1'), isFalse);
        expect(h.selection.selectedIds, isEmpty);
        expect(h.selection.selectionMode, isFalse);

        // Reload prune drops ids vanished externally; remaining id stays.
        h.selectionController
          ..enterSelectionMode()
          ..selectAll(const <String>['dl-2', 'dl-3']);
        await h.backend.removeTask('dl-2');
        h.container.invalidate(transferListProvider(TransferKind.download));
        await h.container.read(transferListProvider(TransferKind.download).future);
        await _flush();
        expect(h.downloads().any((TransferTask t) => t.id == 'dl-2'), isFalse);
        expect(h.selection.selectedIds, <String>{'dl-3'});
        expect(h.selection.selectionMode, isTrue);
        await h.backend.removeTask('dl-3');
        h.container.invalidate(transferListProvider(TransferKind.download));
        await h.container.read(transferListProvider(TransferKind.download).future);
        await _flush();
        expect(h.selection.selectedIds, isEmpty);
        expect(h.selection.selectionMode, isFalse);

        // Existing folder single-card APIs still work; folder ids are not part
        // of the selection set and don't disturb selected file ids.
        h.selectionController
          ..enterSelectionMode()
          ..selectAll(const <String>['dl-4', 'dl-5']);
        await h.downloadController().pause('folder-dl-1', isFolder: true);
        await _flush();
        expect(h.download('folder-dl-1').status, TransferStatus.paused);
        expect(h.selection.selectedIds, <String>{'dl-4', 'dl-5'});
        await h.downloadController().resume('folder-dl-1', isFolder: true);
        await _flush();
        expect(h.download('folder-dl-1').status, TransferStatus.running);
        expect(h.selection.selectedIds, <String>{'dl-4', 'dl-5'});
        expect(h.selection.selectionMode, isTrue);
        expect(h.backend.downloadBatchCalls, isEmpty);
      },
    );
  });
}
