import 'dart:async';

import 'package:baidupcs_app/data/core_events.dart';
import 'package:baidupcs_app/data/fake_backend.dart';
import 'package:baidupcs_app/data/fake_core_events_source.dart';
import 'package:baidupcs_app/data/fake_repositories.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/data/repositories.dart';
import 'package:baidupcs_app/features/auth/auth_controller.dart';
import 'package:baidupcs_app/features/transfers/transfers_controller.dart';
import 'package:baidupcs_app/features/transfers/transfers_page.dart';
import 'package:baidupcs_app/features/transfers/upload_batch_selection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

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

class _GatedListRepository extends FakeTransfersRepository {
  _GatedListRepository(super.backend);

  bool holdNextUploadList = false;
  Completer<void>? listGate;
  int uploadListCalls = 0;
  int heldListCalls = 0;

  @override
  Future<List<TransferTask>> list(TransferKind kind) async {
    if (kind != TransferKind.upload) return super.list(kind);
    uploadListCalls++;
    if (holdNextUploadList) {
      holdNextUploadList = false;
      heldListCalls++;
      final List<TransferTask> snapshot = await super.list(kind);
      final Completer<void>? gate = listGate;
      if (gate != null) await gate.future;
      return snapshot;
    }
    return super.list(kind);
  }
}

/// Test double that deliberately only implements TransfersRepository (no
/// BatchUploadsRepository capability), unlike FakeTransfersRepository.
class _NoBatchTransfersRepository implements TransfersRepository {
  _NoBatchTransfersRepository(this._inner);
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

class _UiHarness {
  _UiHarness({
    required this.app,
    required this.backend,
    required this.repository,
  });

  final AppHarness app;
  final FakeBackend backend;
  final TransfersRepository repository;

  UploadBatchSelectionState get selection =>
      app.container.read(uploadBatchSelectionProvider);
  UploadBatchBusyState get busy => app.container.read(uploadBatchBusyProvider);
  List<TransferTask> uploads() =>
      app.container.read(transferListProvider(TransferKind.upload)).value ??
      const <TransferTask>[];
  TransferTask task(String id) =>
      uploads().firstWhere((TransferTask task) => task.id == id);
}

Future<_UiHarness> _pumpUploads(
  WidgetTester tester, {
  Size size = const Size(1440, 1100),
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
  final AppHarness app = await pumpTestApp(
    tester,
    size: size,
    overrides: <Override>[
      transfersRepositoryProvider.overrideWithValue(repository),
      if (events != null) coreEventsSourceProvider.overrideWithValue(events),
    ],
  );
  await goTo(tester, app, '/transfers/uploads');
  return _UiHarness(app: app, backend: backend, repository: repository);
}

Finder _key(String key) => find.byKey(ValueKey<String>(key));

bool _enabled(WidgetTester tester, String key) {
  final Widget widget = tester.widget(_key(key));
  if (widget is OutlinedButton) return widget.onPressed != null;
  if (widget is FilledButton) return widget.onPressed != null;
  if (widget is TextButton) return widget.onPressed != null;
  if (widget is IconButton) return widget.onPressed != null;
  throw StateError('unsupported widget $widget for $key');
}

bool _checkboxEnabled(WidgetTester tester, String id) {
  return tester.widget<Checkbox>(_key('upload-task-checkbox-$id')).onChanged !=
      null;
}

bool _checkboxValue(WidgetTester tester, String id) {
  return tester.widget<Checkbox>(_key('upload-task-checkbox-$id')).value ??
      false;
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

Future<void> _selectTask(WidgetTester tester, String id) async {
  await tester.ensureVisible(_key('upload-task-checkbox-$id'));
  await tester.tap(_key('upload-task-checkbox-$id'));
  await tester.pumpAndSettle();
}

Future<void> _enterSelection(WidgetTester tester, _UiHarness h) async {
  await _tapKey(tester, 'upload-batch-toggle');
  expect(h.selection.selectionMode, isTrue);
  expect(_key('upload-batch-toolbar'), findsOneWidget);
  expect(_key('upload-batch-toggle'), findsNothing);
}

CoreEvent _uploadEvent({int seq = 1, String eventType = 'status_changed'}) {
  return CoreEvent(
    seq: seq,
    category: 'upload',
    eventType: eventType,
    taskId: 'up-1',
    isActive: true,
    payloadJson: '{}',
  );
}

void main() {
  group('Uploads batch selection UI · entry, checkboxes and eligibility', () {
    testWidgets(
      'desktop: entry only on uploads with capable repository; selection mode shows toolbar/checkboxes and hides card actions/cleanup; select-all/toggle/clear/exit and eligibility states work without invoking batch ops',
      (tester) async {
        final _UiHarness h = await _pumpUploads(tester);
        expect(_key('transfer-task-up-1'), findsOneWidget);
        expect(_key('upload-batch-toggle'), findsOneWidget);
        expect(find.text('选择任务'), findsOneWidget);
        expect(_key('upload-clear-completed-button'), findsOneWidget);
        expect(_key('upload-clear-failed-button'), findsOneWidget);
        expect(find.byType(Checkbox), findsNothing);
        expect(_key('task-action-up-1'), findsOneWidget);

        // Downloads tab never exposes batch UI or checkboxes.
        await goTo(tester, h.app, '/transfers/downloads');
        expect(_key('upload-batch-toggle'), findsNothing);
        expect(_key('upload-batch-toolbar'), findsNothing);
        expect(find.byType(Checkbox), findsNothing);
        expect(_key('task-action-dl-1'), findsOneWidget);
        await goTo(tester, h.app, '/transfers/uploads');

        await _enterSelection(tester, h);
        expect(_key('upload-batch-selected-count'), findsOneWidget);
        expect(find.text('已选 0 项'), findsOneWidget);
        expect(_key('upload-batch-select-all'), findsOneWidget);
        expect(_key('upload-batch-clear-selection'), findsOneWidget);
        expect(_key('upload-batch-exit'), findsOneWidget);
        expect(_key('upload-batch-pause'), findsOneWidget);
        expect(_key('upload-batch-resume'), findsOneWidget);
        expect(_key('upload-batch-delete'), findsOneWidget);
        expect(_enabled(tester, 'upload-batch-pause'), isFalse);
        expect(_enabled(tester, 'upload-batch-resume'), isFalse);
        expect(_enabled(tester, 'upload-batch-delete'), isFalse);
        expect(_enabled(tester, 'upload-batch-clear-selection'), isFalse);
        expect(_enabled(tester, 'upload-batch-exit'), isTrue);
        // Cleanup buttons are hidden during selection mode; card action
        // buttons disappear and every upload card shows a checkbox.
        expect(_key('upload-clear-completed-button'), findsNothing);
        expect(_key('upload-clear-failed-button'), findsNothing);
        expect(_key('task-action-up-1'), findsNothing);
        expect(_key('task-remove-up-4'), findsNothing);
        for (final String id in <String>[
          'up-1',
          'up-2',
          'up-3',
          'up-4',
          'up-5',
        ]) {
          expect(_key('upload-task-checkbox-$id'), findsOneWidget);
          expect(_checkboxValue(tester, id), isFalse);
          expect(_checkboxEnabled(tester, id), isTrue);
        }
        expect(tester.takeException(), isNull);

        // Select all includes every current upload task; mixed states disable
        // pause/resume but keep delete available.
        await _tapKey(tester, 'upload-batch-select-all');
        expect(h.selection.selectedIds, <String>{
          'up-1',
          'up-2',
          'up-3',
          'up-4',
          'up-5',
        });
        expect(find.text('已选 5 项'), findsOneWidget);
        for (final String id in <String>[
          'up-1',
          'up-2',
          'up-3',
          'up-4',
          'up-5',
        ]) {
          expect(_checkboxValue(tester, id), isTrue);
        }
        expect(_enabled(tester, 'upload-batch-select-all'), isFalse);
        expect(_enabled(tester, 'upload-batch-clear-selection'), isTrue);
        expect(_enabled(tester, 'upload-batch-pause'), isFalse);
        expect(_enabled(tester, 'upload-batch-resume'), isFalse);
        expect(_enabled(tester, 'upload-batch-delete'), isTrue);

        await _tapKey(tester, 'upload-batch-clear-selection');
        expect(h.selection.selectedIds, isEmpty);
        expect(h.selection.selectionMode, isTrue);
        expect(find.text('已选 0 项'), findsOneWidget);
        expect(_enabled(tester, 'upload-batch-pause'), isFalse);
        expect(_enabled(tester, 'upload-batch-resume'), isFalse);
        expect(_enabled(tester, 'upload-batch-delete'), isFalse);
        expect(_enabled(tester, 'upload-batch-select-all'), isTrue);

        // Tapping the card body toggles selection and never triggers the
        // hidden single-card pause action.
        await tester.tap(_key('transfer-task-up-1'));
        await tester.pumpAndSettle();
        expect(h.selection.selectedIds, <String>{'up-1'});
        expect(_checkboxValue(tester, 'up-1'), isTrue);
        expect(h.task('up-1').status, TransferStatus.running);
        expect(h.backend.batchCalls, isEmpty);
        expect(_enabled(tester, 'upload-batch-pause'), isTrue);
        expect(_enabled(tester, 'upload-batch-resume'), isFalse);
        expect(_enabled(tester, 'upload-batch-delete'), isTrue);
        expect(tester.takeException(), isNull);

        // Tapping the checkbox toggles exactly once (no parent double-toggle).
        await _selectTask(tester, 'up-5');
        expect(h.selection.selectedIds, <String>{'up-1', 'up-5'});
        expect(_checkboxValue(tester, 'up-5'), isTrue);
        expect(find.text('已选 2 项'), findsOneWidget);
        expect(_enabled(tester, 'upload-batch-pause'), isTrue);
        expect(_enabled(tester, 'upload-batch-resume'), isFalse);
        expect(h.backend.batchCalls, isEmpty);

        // Deselect up-1 by card tap; only queued up-5 remains: pausable.
        await tester.tap(_key('transfer-task-up-1'));
        await tester.pumpAndSettle();
        expect(h.selection.selectedIds, <String>{'up-5'});
        expect(_enabled(tester, 'upload-batch-pause'), isTrue);
        expect(_enabled(tester, 'upload-batch-resume'), isFalse);

        // Mixed queued+paused selection disables both pause and resume.
        await _selectTask(tester, 'up-3');
        expect(h.selection.selectedIds, <String>{'up-5', 'up-3'});
        expect(_enabled(tester, 'upload-batch-pause'), isFalse);
        expect(_enabled(tester, 'upload-batch-resume'), isFalse);
        expect(_enabled(tester, 'upload-batch-delete'), isTrue);
        // Only paused up-3 remains selected: resume is enabled.
        await _selectTask(tester, 'up-5');
        expect(h.selection.selectedIds, <String>{'up-3'});
        expect(_enabled(tester, 'upload-batch-pause'), isFalse);
        expect(_enabled(tester, 'upload-batch-resume'), isTrue);
        expect(_enabled(tester, 'upload-batch-delete'), isTrue);

        await _tapKey(tester, 'upload-batch-exit');
        expect(h.selection.selectionMode, isFalse);
        expect(h.selection.selectedIds, isEmpty);
        expect(_key('upload-batch-toolbar'), findsNothing);
        expect(_key('upload-batch-toggle'), findsOneWidget);
        expect(find.byType(Checkbox), findsNothing);
        expect(_key('task-action-up-1'), findsOneWidget);
        expect(_key('upload-clear-completed-button'), findsOneWidget);
        expect(h.backend.batchCalls, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'legacy TransfersRepository without batch capability hides every batch entry/checkbox; old single-card controls still work',
      (tester) async {
        final _UiHarness h = await _pumpUploads(
          tester,
          repositoryFactory: (FakeBackend backend) =>
              _NoBatchTransfersRepository(FakeTransfersRepository(backend)),
        );
        expect(h.repository, isNot(isA<BatchUploadsRepository>()));
        expect(_key('transfer-task-up-1'), findsOneWidget);
        expect(_key('upload-batch-toggle'), findsNothing);
        expect(_key('upload-batch-toolbar'), findsNothing);
        expect(find.byType(Checkbox), findsNothing);
        expect(_key('upload-clear-completed-button'), findsOneWidget);
        expect(_key('task-action-up-1'), findsOneWidget);
        await tester.tap(_key('task-action-up-1'));
        await tester.pumpAndSettle();
        expect(h.task('up-1').status, TransferStatus.paused);
        expect(_key('upload-batch-toggle'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Uploads batch operations UI', () {
    testWidgets(
      'batch pause success: busy disables toolbar/checkboxes, active button shows spinner/label, duplicate taps ignored, then SnackBar + paused cards + exits selection and restores cleanup',
      (tester) async {
        final _UiHarness h = await _pumpUploads(tester);
        await _enterSelection(tester, h);
        await _selectTask(tester, 'up-1');
        await _selectTask(tester, 'up-5');
        expect(_enabled(tester, 'upload-batch-pause'), isTrue);
        final Completer<void> gate = Completer<void>();
        h.backend.batchGate = gate;
        await tester.ensureVisible(_key('upload-batch-pause'));
        await tester.tap(_key('upload-batch-pause'));
        await tester.pump();
        await tester.pump();
        expect(h.busy.busy, isTrue);
        expect(h.busy.action, UploadBatchAction.pause);
        expect(h.backend.batchCalls, hasLength(1));
        expect(h.backend.batchCalls.single.action, UploadBatchAction.pause);
        expect(h.backend.batchCalls.single.taskIds, <String>['up-1', 'up-5']);
        expect(_enabled(tester, 'upload-batch-pause'), isFalse);
        expect(_enabled(tester, 'upload-batch-resume'), isFalse);
        expect(_enabled(tester, 'upload-batch-delete'), isFalse);
        expect(_enabled(tester, 'upload-batch-select-all'), isFalse);
        expect(_enabled(tester, 'upload-batch-clear-selection'), isFalse);
        expect(_enabled(tester, 'upload-batch-exit'), isFalse);
        expect(_checkboxEnabled(tester, 'up-1'), isFalse);
        expect(_checkboxEnabled(tester, 'up-5'), isFalse);
        expect(find.text('正在暂停…'), findsOneWidget);
        expect(
          find.descendant(
            of: _key('upload-batch-pause'),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        expect(_key('upload-clear-completed-button'), findsNothing);
        expect(h.task('up-1').status, TransferStatus.running);
        // Disabled button ignores duplicate taps; only one call was issued.
        await tester.tap(_key('upload-batch-pause'), warnIfMissed: false);
        await tester.pump();
        expect(h.backend.batchCalls, hasLength(1));
        expect(tester.takeException(), isNull);

        gate.complete();
        await tester.pumpAndSettle();
        expect(find.text('已暂停 2 个上传任务'), findsOneWidget);
        expect(_key('upload-batch-failure-dialog'), findsNothing);
        expect(h.busy.busy, isFalse);
        expect(h.task('up-1').status, TransferStatus.paused);
        expect(h.task('up-5').status, TransferStatus.paused);
        expect(h.task('up-2').status, TransferStatus.running);
        expect(h.selection.selectionMode, isFalse);
        expect(h.selection.selectedIds, isEmpty);
        expect(_key('upload-batch-toolbar'), findsNothing);
        expect(find.byType(Checkbox), findsNothing);
        expect(_key('upload-batch-toggle'), findsOneWidget);
        expect(_key('upload-clear-completed-button'), findsOneWidget);
        expect(
          find.descendant(
            of: _key('transfer-task-up-1'),
            matching: find.text('已暂停'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: _key('transfer-task-up-5'),
            matching: find.text('已暂停'),
          ),
          findsOneWidget,
        );
        expect(h.backend.batchCalls, hasLength(1));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'partial pause failure shows summary SnackBar and automatic failure-details dialog with task name/error; failed id stays selected, dialog closes, retry succeeds',
      (tester) async {
        final _UiHarness h = await _pumpUploads(tester);
        await _enterSelection(tester, h);
        await _selectTask(tester, 'up-1');
        await _selectTask(tester, 'up-2');
        h.backend.batchFailureReasons['up-2'] = '模拟：任务正被其他操作占用';
        await _tapKey(tester, 'upload-batch-pause');
        expect(_key('upload-batch-failure-dialog'), findsOneWidget);
        expect(
          tester.widget<Text>(_key('upload-batch-failure-summary')).data,
          '成功 1 个，失败 1 个',
        );
        expect(find.text('操作失败明细'), findsOneWidget);
        expect(_key('upload-batch-failure-item-up-2'), findsOneWidget);
        expect(_key('upload-batch-failure-item-up-1'), findsNothing);
        expect(
          tester.widget<Text>(_key('upload-batch-failure-error-up-2')).data,
          '模拟：任务正被其他操作占用',
        );
        expect(
          find.descendant(
            of: _key('upload-batch-failure-item-up-2'),
            matching: find.text('产品设计规范 v3.fig'),
          ),
          findsOneWidget,
        );
        expect(find.textContaining('成功 1 个，失败 1 个'), findsWidgets);
        expect(h.task('up-1').status, TransferStatus.paused);
        expect(h.task('up-2').status, TransferStatus.running);
        expect(h.selection.selectionMode, isTrue);
        expect(h.selection.selectedIds, <String>{'up-2'});
        expect(h.busy.busy, isFalse);
        expect(find.text('已选 1 项'), findsOneWidget);
        expect(_key('upload-batch-toolbar'), findsOneWidget);
        expect(_enabled(tester, 'upload-batch-pause'), isTrue);
        expect(_enabled(tester, 'upload-batch-resume'), isFalse);
        expect(_enabled(tester, 'upload-batch-delete'), isTrue);
        expect(tester.takeException(), isNull);

        await _tapKey(tester, 'upload-batch-failure-close');
        expect(_key('upload-batch-failure-dialog'), findsNothing);
        h.backend.batchFailureReasons.remove('up-2');
        await _tapKey(tester, 'upload-batch-pause');
        expect(find.text('已暂停 1 个上传任务'), findsOneWidget);
        expect(_key('upload-batch-failure-dialog'), findsNothing);
        expect(h.task('up-2').status, TransferStatus.paused);
        expect(h.selection.selectionMode, isFalse);
        expect(h.selection.selectedIds, isEmpty);
        expect(_key('upload-batch-toolbar'), findsNothing);
        expect(h.backend.batchCalls, hasLength(2));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'failure items with null/empty error use the localized generic fallback and override result still updates selection from succeeded items',
      (tester) async {
        final _UiHarness h = await _pumpUploads(tester);
        await _enterSelection(tester, h);
        await _selectTask(tester, 'up-1');
        await _selectTask(tester, 'up-2');
        h.backend.batchResultOverride = const UploadBatchResult(
          total: 2,
          successCount: 1,
          failedCount: 1,
          items: <UploadBatchItem>[
            UploadBatchItem(taskId: 'up-1', success: true),
            UploadBatchItem(taskId: 'up-2', success: false, error: null),
          ],
        );
        await _tapKey(tester, 'upload-batch-pause');
        expect(_key('upload-batch-failure-dialog'), findsOneWidget);
        expect(
          tester.widget<Text>(_key('upload-batch-failure-summary')).data,
          '成功 1 个，失败 1 个',
        );
        expect(
          tester.widget<Text>(_key('upload-batch-failure-error-up-2')).data,
          '未返回失败原因',
        );
        expect(
          h.task('up-1').status,
          TransferStatus.running,
        ); // no backend mutation on override
        expect(h.task('up-2').status, TransferStatus.running);
        expect(h.selection.selectedIds, <String>{'up-2'});
        expect(h.selection.selectionMode, isTrue);
        expect(h.busy.busy, isFalse);
        await _tapKey(tester, 'upload-batch-failure-close');
        expect(_key('upload-batch-failure-dialog'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'overall batch error shows Core message SnackBar (no failure dialog), keeps selection/list and enables retry; retry succeeds',
      (tester) async {
        final _UiHarness h = await _pumpUploads(tester);
        await _enterSelection(tester, h);
        await _selectTask(tester, 'up-1');
        h.backend.batchError = const CoreException(
          code: 'internal',
          message: '批量暂停服务暂时不可用',
          retryable: true,
        );
        await _tapKey(tester, 'upload-batch-pause');
        expect(find.text('批量暂停服务暂时不可用'), findsOneWidget);
        expect(_key('upload-batch-failure-dialog'), findsNothing);
        expect(h.task('up-1').status, TransferStatus.running);
        expect(h.selection.selectionMode, isTrue);
        expect(h.selection.selectedIds, <String>{'up-1'});
        expect(h.busy.busy, isFalse);
        expect(_enabled(tester, 'upload-batch-pause'), isTrue);
        expect(_key('upload-batch-toolbar'), findsOneWidget);
        expect(h.backend.batchCalls, hasLength(1));
        expect(tester.takeException(), isNull);

        h.backend.batchError = null;
        await _tapKey(tester, 'upload-batch-pause');
        expect(find.text('已暂停 1 个上传任务'), findsOneWidget);
        expect(h.task('up-1').status, TransferStatus.paused);
        expect(h.selection.selectionMode, isFalse);
        expect(h.backend.batchCalls, hasLength(2));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'delete confirm explains record-only semantics; cancel sends nothing; confirm shows busy/prevents duplicate deletion, removes succeeded records and reports deletion success',
      (tester) async {
        final _UiHarness h = await _pumpUploads(tester);
        expect(h.uploads(), hasLength(5));
        await _enterSelection(tester, h);
        await _selectTask(tester, 'up-1');
        await _selectTask(tester, 'up-3');
        await _selectTask(tester, 'up-4');
        expect(_enabled(tester, 'upload-batch-pause'), isFalse);
        expect(_enabled(tester, 'upload-batch-resume'), isFalse);
        expect(_enabled(tester, 'upload-batch-delete'), isTrue);
        await _tapKey(tester, 'upload-batch-delete');
        expect(_key('upload-batch-delete-dialog'), findsOneWidget);
        expect(find.text('删除所选上传任务？'), findsOneWidget);
        expect(find.textContaining('将删除所选的 3 个上传任务记录'), findsOneWidget);
        expect(find.textContaining('不会删除本地源文件'), findsOneWidget);
        expect(find.textContaining('网盘中已上传的文件或已上传内容'), findsOneWidget);
        expect(find.textContaining('进行中的上传会停止并取消'), findsOneWidget);
        expect(h.backend.batchCalls, isEmpty);

        await _tapKey(tester, 'upload-batch-delete-cancel');
        expect(_key('upload-batch-delete-dialog'), findsNothing);
        expect(h.backend.batchCalls, isEmpty);
        expect(h.selection.selectedIds, <String>{'up-1', 'up-3', 'up-4'});
        expect(h.uploads(), hasLength(5));
        expect(h.task('up-1').status, TransferStatus.running);

        final Completer<void> gate = Completer<void>();
        h.backend.batchGate = gate;
        await _tapKey(tester, 'upload-batch-delete');
        await tester.ensureVisible(_key('upload-batch-delete-confirm'));
        await tester.tap(_key('upload-batch-delete-confirm'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(_key('upload-batch-delete-dialog'), findsNothing);
        expect(h.busy.busy, isTrue);
        expect(h.busy.action, UploadBatchAction.delete);
        expect(find.text('正在删除…'), findsOneWidget);
        expect(
          find.descendant(
            of: _key('upload-batch-delete'),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        expect(_enabled(tester, 'upload-batch-delete'), isFalse);
        expect(_enabled(tester, 'upload-batch-exit'), isFalse);
        expect(_enabled(tester, 'upload-batch-clear-selection'), isFalse);
        expect(_checkboxEnabled(tester, 'up-1'), isFalse);
        await tester.pump();
        expect(h.backend.batchCalls, hasLength(1));
        expect(h.backend.batchCalls.single.action, UploadBatchAction.delete);
        expect(h.backend.batchCalls.single.taskIds, <String>[
          'up-1',
          'up-3',
          'up-4',
        ]);
        // Disabled delete ignores extra taps.
        await tester.tap(_key('upload-batch-delete'), warnIfMissed: false);
        await tester.pump();
        expect(h.backend.batchCalls, hasLength(1));

        gate.complete();
        await tester.pumpAndSettle();
        expect(find.text('已删除 3 个上传任务记录'), findsOneWidget);
        expect(_key('upload-batch-failure-dialog'), findsNothing);
        expect(h.uploads().map((TransferTask t) => t.id), <String>[
          'up-2',
          'up-5',
        ]);
        expect(_key('transfer-task-up-1'), findsNothing);
        expect(_key('transfer-task-up-3'), findsNothing);
        expect(_key('transfer-task-up-4'), findsNothing);
        expect(_key('transfer-task-up-2'), findsOneWidget);
        expect(_key('transfer-task-up-5'), findsOneWidget);
        expect(h.selection.selectionMode, isFalse);
        expect(h.selection.selectedIds, isEmpty);
        expect(h.busy.busy, isFalse);
        expect(_key('upload-batch-toolbar'), findsNothing);
        expect(_key('upload-batch-toggle'), findsOneWidget);
        expect(find.byType(Checkbox), findsNothing);
        expect(h.backend.batchCalls, hasLength(1));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'partial delete failure keeps failed record/selection, shows failure details; retry deletes it and exits selection',
      (tester) async {
        final _UiHarness h = await _pumpUploads(tester);
        await _enterSelection(tester, h);
        await _selectTask(tester, 'up-2');
        await _selectTask(tester, 'up-5');
        h.backend.batchFailureReasons['up-5'] = '模拟：任务记录被占用';
        await _tapKey(tester, 'upload-batch-delete');
        await tester.tap(_key('upload-batch-delete-confirm'));
        await tester.pumpAndSettle();
        expect(_key('upload-batch-failure-dialog'), findsOneWidget);
        expect(
          tester.widget<Text>(_key('upload-batch-failure-summary')).data,
          '成功 1 个，失败 1 个',
        );
        expect(_key('upload-batch-failure-item-up-5'), findsOneWidget);
        expect(
          tester.widget<Text>(_key('upload-batch-failure-error-up-5')).data,
          '模拟：任务记录被占用',
        );
        expect(
          find.descendant(
            of: _key('upload-batch-failure-item-up-5'),
            matching: find.text('用户访谈记录（第一批）'),
          ),
          findsOneWidget,
        );
        expect(h.uploads().any((TransferTask t) => t.id == 'up-2'), isFalse);
        expect(h.task('up-5').status, TransferStatus.queued);
        expect(h.selection.selectedIds, <String>{'up-5'});
        expect(h.selection.selectionMode, isTrue);
        expect(h.busy.busy, isFalse);
        expect(_key('upload-batch-toolbar'), findsOneWidget);
        await _tapKey(tester, 'upload-batch-failure-close');
        expect(_key('upload-batch-failure-dialog'), findsNothing);

        h.backend.batchFailureReasons.remove('up-5');
        await _tapKey(tester, 'upload-batch-delete');
        await tester.tap(_key('upload-batch-delete-confirm'));
        await tester.pumpAndSettle();
        expect(find.text('已删除 1 个上传任务记录'), findsOneWidget);
        expect(h.uploads().any((TransferTask t) => t.id == 'up-5'), isFalse);
        expect(h.selection.selectionMode, isFalse);
        expect(h.selection.selectedIds, isEmpty);
        expect(_key('upload-batch-toolbar'), findsNothing);
        expect(h.backend.batchCalls, hasLength(2));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'resume selected paused/failed tasks via toolbar updates cards and exits selection; batch controls remain usable with scan-less upload list',
      (tester) async {
        final _UiHarness h = await _pumpUploads(
          tester,
          extraTasks: <TransferTask>[_failedUpload()],
        );
        await _enterSelection(tester, h);
        await _selectTask(tester, 'up-3');
        await _selectTask(tester, 'up-6');
        expect(_enabled(tester, 'upload-batch-pause'), isFalse);
        expect(_enabled(tester, 'upload-batch-resume'), isTrue);
        await _tapKey(tester, 'upload-batch-resume');
        expect(find.text('已继续 2 个上传任务'), findsOneWidget);
        expect(h.task('up-3').status, TransferStatus.running);
        expect(h.task('up-6').status, TransferStatus.running);
        expect(_key('upload-batch-toolbar'), findsNothing);
        expect(_key('upload-batch-toggle'), findsOneWidget);
        expect(
          find.descendant(
            of: _key('transfer-task-up-3'),
            matching: find.text('进行中'),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Uploads batch lifecycle, events and phone layout', () {
    testWidgets(
      'leaving the uploads tab clears selection; returning starts clean; logout invalidates selection/busy and leaves login shell',
      (tester) async {
        final _UiHarness h = await _pumpUploads(tester);
        await _enterSelection(tester, h);
        await _tapKey(tester, 'upload-batch-select-all');
        expect(h.selection.selectedIds, hasLength(5));
        // Navigating to downloads disposes the uploads selection provider.
        await goTo(tester, h.app, '/transfers/downloads');
        expect(_key('upload-batch-toolbar'), findsNothing);
        expect(find.byType(Checkbox), findsNothing);
        await goTo(tester, h.app, '/transfers/uploads');
        expect(h.selection.selectionMode, isFalse);
        expect(h.selection.selectedIds, isEmpty);
        expect(_key('upload-batch-toolbar'), findsNothing);
        expect(_key('upload-batch-toggle'), findsOneWidget);

        // Re-enter selection, then simulate logout/account cache refresh.
        await _enterSelection(tester, h);
        await _selectTask(tester, 'up-1');
        expect(h.selection.selectedIds, <String>{'up-1'});
        await h.app.container.read(authControllerProvider.notifier).logout();
        await tester.pumpAndSettle();
        expect(find.byType(TransfersPage), findsNothing);
        // AuthController invalidates the providers; fresh state is empty/idle.
        expect(
          h.app.container.read(uploadBatchSelectionProvider).selectionMode,
          isFalse,
        );
        expect(
          h.app.container.read(uploadBatchSelectionProvider).selectedIds,
          isEmpty,
        );
        expect(h.app.container.read(uploadBatchBusyProvider).busy, isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'event-driven silent refresh is held/coordinated during batch: stale pre-batch snapshot cannot resurrect a deleted task; event refresh queued mid-batch cannot roll back pause state',
      (tester) async {
        final FakeCoreEventsSource events = FakeCoreEventsSource();
        final _UiHarness h = await _pumpUploads(
          tester,
          events: events,
          repositoryFactory: (FakeBackend backend) =>
              _GatedListRepository(backend),
        );
        final _GatedListRepository repo = h.repository as _GatedListRepository;
        expect(_key('transfer-task-up-1'), findsOneWidget);
        final int initialUploadListCalls = repo.uploadListCalls;

        // Start an event-driven silent refresh BEFORE the batch. Its list call
        // captures the old snapshot (up-1 still present) and is held at a gate.
        repo.holdNextUploadList = true;
        repo.listGate = Completer<void>();
        events.emit(_uploadEvent(seq: 1));
        await tester.pump(const Duration(milliseconds: 450));
        expect(repo.heldListCalls, 1);
        expect(repo.uploadListCalls, initialUploadListCalls + 1);
        expect(h.task('up-1').status, TransferStatus.running);

        // Delete up-1 while the stale refresh is still in flight.
        await _enterSelection(tester, h);
        await _selectTask(tester, 'up-1');
        final Completer<void> batchGate = Completer<void>();
        h.backend.batchGate = batchGate;
        await _tapKey(tester, 'upload-batch-delete');
        await tester.tap(_key('upload-batch-delete-confirm'));
        await tester.pump();
        await tester.pump();
        expect(h.busy.busy, isTrue);
        batchGate.complete();
        await tester.pumpAndSettle();
        expect(h.uploads().any((TransferTask t) => t.id == 'up-1'), isFalse);
        expect(_key('transfer-task-up-1'), findsNothing);
        expect(h.selection.selectionMode, isFalse);

        // Releasing the old refresh snapshot must not make up-1 reappear or
        // overwrite the authoritative post-batch state.
        repo.listGate!.complete();
        await tester.pumpAndSettle();
        expect(h.uploads().any((TransferTask t) => t.id == 'up-1'), isFalse);
        expect(_key('transfer-task-up-1'), findsNothing);
        expect(h.task('up-2').status, TransferStatus.running);
        expect(h.busy.busy, isFalse);
        expect(h.backend.batchCalls.single.action, UploadBatchAction.delete);
        expect(tester.takeException(), isNull);

        // Mid-batch event refresh: emit while a pause batch is held. The
        // controller defers the silent refresh until the mutation finishes;
        // after completion the state remains paused and no rollback occurs.
        await _enterSelection(tester, h);
        await _selectTask(tester, 'up-2');
        final Completer<void> pauseGate = Completer<void>();
        h.backend.batchGate = pauseGate;
        await tester.tap(_key('upload-batch-pause'));
        await tester.pump();
        await tester.pump();
        expect(h.busy.busy, isTrue);
        expect(h.busy.action, UploadBatchAction.pause);
        final int callsBeforeEvent = repo.uploadListCalls;
        events.emit(_uploadEvent(seq: 2));
        await tester.pump(const Duration(milliseconds: 450));
        // The timer fired during the mutation; silent refresh queued, not
        // applied over the optimistic/batch state.
        expect(repo.uploadListCalls, callsBeforeEvent);
        expect(h.task('up-2').status, TransferStatus.running);
        pauseGate.complete();
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pumpAndSettle();
        expect(h.task('up-2').status, TransferStatus.paused);
        expect(h.busy.busy, isFalse);
        expect(_key('upload-batch-failure-dialog'), findsNothing);
        expect(
          find.descendant(
            of: _key('transfer-task-up-2'),
            matching: find.text('已暂停'),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'phone 400x860: selection toolbar wraps without overflow, checkboxes/taps work, failure dialog and success path fit; delete confirm dialog also fits and cancels',
      (tester) async {
        final _UiHarness h = await _pumpUploads(
          tester,
          size: const Size(400, 860),
        );
        expect(_key('upload-batch-toggle'), findsOneWidget);
        expect(_key('upload-clear-completed-button'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await _tapKey(tester, 'upload-batch-toggle');
        expect(h.selection.selectionMode, isTrue);
        expect(_key('upload-batch-toolbar'), findsOneWidget);
        expect(find.text('已选 0 项'), findsOneWidget);
        for (final String key in <String>[
          'upload-batch-select-all',
          'upload-batch-clear-selection',
          'upload-batch-pause',
          'upload-batch-resume',
          'upload-batch-delete',
          'upload-batch-exit',
        ]) {
          await tester.ensureVisible(_key(key));
          expect(_key(key), findsOneWidget);
        }
        expect(tester.takeException(), isNull);

        // Select all on phone: mixed statuses disable pause/resume, delete enabled.
        await _tapKey(tester, 'upload-batch-select-all');
        expect(_key('upload-batch-selected-count'), findsOneWidget);
        expect(find.text('已选 5 项'), findsOneWidget);
        expect(_enabled(tester, 'upload-batch-pause'), isFalse);
        expect(_enabled(tester, 'upload-batch-resume'), isFalse);
        expect(_enabled(tester, 'upload-batch-delete'), isTrue);
        expect(tester.takeException(), isNull);

        await _tapKey(tester, 'upload-batch-clear-selection');
        await _selectTask(tester, 'up-1');
        expect(h.selection.selectedIds, <String>{'up-1'});
        expect(_enabled(tester, 'upload-batch-pause'), isTrue);
        // Failure details dialog must fit on a phone width.
        h.backend.batchFailureReasons['up-1'] = '手机宽度下的失败原因说明';
        await _tapKey(tester, 'upload-batch-pause');
        expect(_key('upload-batch-failure-dialog'), findsOneWidget);
        expect(_key('upload-batch-failure-item-up-1'), findsOneWidget);
        expect(
          tester.widget<Text>(_key('upload-batch-failure-summary')).data,
          '成功 0 个，失败 1 个',
        );
        expect(tester.takeException(), isNull);
        await _tapKey(tester, 'upload-batch-failure-close');
        expect(_key('upload-batch-failure-dialog'), findsNothing);
        expect(h.selection.selectedIds, <String>{'up-1'});
        expect(h.selection.selectionMode, isTrue);
        expect(h.task('up-1').status, TransferStatus.running);

        // Clear the script and pause successfully.
        h.backend.batchFailureReasons.remove('up-1');
        await _tapKey(tester, 'upload-batch-pause');
        expect(find.text('已暂停 1 个上传任务'), findsOneWidget);
        expect(h.task('up-1').status, TransferStatus.paused);
        expect(h.selection.selectionMode, isFalse);
        expect(_key('upload-batch-toolbar'), findsNothing);
        expect(_key('upload-batch-toggle'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Delete confirmation fits on phone; cancel keeps the task.
        await _enterSelection(tester, h);
        await _selectTask(tester, 'up-1');
        await _tapKey(tester, 'upload-batch-delete');
        expect(_key('upload-batch-delete-dialog'), findsOneWidget);
        expect(find.textContaining('不会删除本地源文件'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _tapKey(tester, 'upload-batch-delete-cancel');
        expect(_key('upload-batch-delete-dialog'), findsNothing);
        expect(h.task('up-1').status, TransferStatus.paused);
        expect(h.selection.selectedIds, <String>{'up-1'});
        expect(
          h.backend.batchCalls.where(
            (c) => c.action == UploadBatchAction.delete,
          ),
          isEmpty,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
