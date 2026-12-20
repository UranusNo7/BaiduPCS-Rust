import 'dart:async';

import 'package:baidupcs_app/data/core_events.dart';
import 'package:baidupcs_app/data/fake_backend.dart';
import 'package:baidupcs_app/data/fake_core_events_source.dart';
import 'package:baidupcs_app/data/fake_repositories.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/data/repositories.dart';
import 'package:baidupcs_app/features/auth/auth_controller.dart';
import 'package:baidupcs_app/features/transfers/download_batch_selection.dart';
import 'package:baidupcs_app/features/transfers/transfers_controller.dart';
import 'package:baidupcs_app/features/transfers/transfers_page.dart';
import 'package:baidupcs_app/features/transfers/upload_batch_selection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

TransferTask _folderTask({
  String id = 'folder-dl-1',
  String name = '设计素材文件夹',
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

class _GatedDownloadListRepository extends FakeTransfersRepository {
  _GatedDownloadListRepository(super.backend);

  bool holdNextDownloadList = false;
  Completer<void>? listGate;
  int downloadListCalls = 0;
  int heldListCalls = 0;

  @override
  Future<List<TransferTask>> list(TransferKind kind) async {
    if (kind != TransferKind.download) return super.list(kind);
    downloadListCalls++;
    if (holdNextDownloadList) {
      holdNextDownloadList = false;
      heldListCalls++;
      final List<TransferTask> snapshot = await super.list(kind);
      final Completer<void>? gate = listGate;
      if (gate != null) await gate.future;
      return snapshot;
    }
    return super.list(kind);
  }
}

/// Legacy repository exposing only TransfersRepository (no batch download
/// capability). Only the operations used by the legacy widget test forward.
class _NoDownloadBatchRepository implements TransfersRepository {
  _NoDownloadBatchRepository(this._inner);

  final FakeTransfersRepository _inner;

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
  Future<void> remove(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) => _inner.remove(taskId, kind: kind, isFolder: isFolder);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('unexpected ${invocation.memberName}');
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

  DownloadBatchSelectionState get selection =>
      app.container.read(downloadBatchSelectionProvider);
  DownloadBatchBusyState get busy =>
      app.container.read(downloadBatchBusyProvider);
  UploadBatchSelectionState get uploadSelection =>
      app.container.read(uploadBatchSelectionProvider);

  List<TransferTask> downloads() =>
      app.container.read(transferListProvider(TransferKind.download)).value ??
      const <TransferTask>[];

  TransferTask download(String id) =>
      downloads().firstWhere((TransferTask t) => t.id == id);
}

Future<_UiHarness> _pumpDownloads(
  WidgetTester tester, {
  Size size = const Size(1440, 1100),
  List<TransferTask>? extraTasks,
  TransfersRepository Function(FakeBackend backend)? repositoryFactory,
  FakeCoreEventsSource? events,
}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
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
  await goTo(tester, app, '/transfers/downloads');
  return _UiHarness(app: app, backend: backend, repository: repository);
}

Finder _key(String key) => find.byKey(ValueKey<String>(key));

bool _enabled(WidgetTester tester, String key) {
  final Widget widget = tester.widget(_key(key));
  if (widget is OutlinedButton) return widget.onPressed != null;
  if (widget is FilledButton) return widget.onPressed != null;
  if (widget is TextButton) return widget.onPressed != null;
  if (widget is IconButton) return widget.onPressed != null;
  if (widget is Checkbox) return widget.onChanged != null;
  throw StateError('unsupported widget $widget for $key');
}

bool _checkboxEnabled(WidgetTester tester, String id) =>
    tester.widget<Checkbox>(_key('download-task-checkbox-$id')).onChanged !=
    null;

bool _checkboxValue(WidgetTester tester, String id) =>
    tester.widget<Checkbox>(_key('download-task-checkbox-$id')).value ?? false;

Future<void> _tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pump();
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

/// Ensures a lazily-built task card inside the transfer ListView is built and
/// visible before inspecting it. Other widgets (toolbar/dialog/header) are
/// simply ensured visible in place.
Future<void> _ensureKey(WidgetTester tester, String key) async {
  final Finder target = _key(key);
  if (target.evaluate().isNotEmpty) {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    return;
  }
  final Finder lists = find.byType(ListView);
  if (lists.evaluate().isEmpty) return;
  final Finder scrollable = find
      .descendant(of: lists.first, matching: find.byType(Scrollable))
      .first;
  tester.state<ScrollableState>(scrollable).position.jumpTo(0);
  await tester.pump();
  await tester.scrollUntilVisible(target, 180, scrollable: scrollable);
  await tester.pumpAndSettle();
}

Future<void> _selectTask(WidgetTester tester, String id) async {
  await _ensureKey(tester, 'download-task-checkbox-$id');
  await tester.pump();
  await tester.tap(_key('download-task-checkbox-$id'));
  await tester.pumpAndSettle();
}

Future<void> _enterSelection(WidgetTester tester, _UiHarness h) async {
  await _tapKey(tester, 'download-batch-toggle');
  expect(h.selection.selectionMode, isTrue);
  expect(_key('download-batch-toolbar'), findsOneWidget);
  expect(_key('download-batch-toggle'), findsNothing);
}

CoreEvent _downloadEvent({int seq = 1}) {
  return CoreEvent(
    seq: seq,
    category: 'download',
    eventType: 'status_changed',
    taskId: 'dl-1',
    isActive: true,
    payloadJson: '{}',
  );
}

void main() {
  group('Downloads batch selection UI · entry, checkboxes and eligibility', () {
    testWidgets(
      'desktop: download entry only on downloads with capable repository; selection mode shows file checkboxes, disabled folder checkbox + hint, hides file actions but keeps folder action; select-all selects only files; mixed/eligibility rules; exit restores',
      (tester) async {
        final _UiHarness h = await _pumpDownloads(
          tester,
          extraTasks: <TransferTask>[
            _folderTask(id: 'folder-dl-1'),
            _folderTask(
              id: 'folder-dl-2',
              name: '已暂停文件夹',
              status: TransferStatus.paused,
            ),
          ],
        );
        expect(_key('transfer-task-dl-1'), findsOneWidget);
        expect(_key('transfer-task-folder-dl-1'), findsOneWidget);
        expect(_key('download-batch-toggle'), findsOneWidget);
        expect(_key('upload-batch-toggle'), findsNothing);
        expect(find.text('选择任务'), findsOneWidget);
        expect(find.byType(Checkbox), findsNothing);
        expect(_key('task-action-dl-1'), findsOneWidget);
        expect(_key('task-action-folder-dl-1'), findsOneWidget);
        expect(_key('task-action-folder-dl-2'), findsOneWidget);
        expect(h.backend.downloadBatchCalls, isEmpty);

        // Uploads tab has its own entry but never the download entry/toolbar.
        await goTo(tester, h.app, '/transfers/uploads');
        expect(_key('upload-batch-toggle'), findsOneWidget);
        expect(_key('download-batch-toggle'), findsNothing);
        expect(_key('download-batch-toolbar'), findsNothing);
        expect(find.byType(Checkbox), findsNothing);
        await goTo(tester, h.app, '/transfers/downloads');
        expect(_key('download-batch-toggle'), findsOneWidget);

        await _enterSelection(tester, h);
        expect(_key('download-batch-selected-count'), findsOneWidget);
        expect(find.text('已选 0 项'), findsOneWidget);
        expect(_key('download-batch-select-all'), findsOneWidget);
        expect(_key('download-batch-clear-selection'), findsOneWidget);
        expect(_key('download-batch-pause'), findsOneWidget);
        expect(_key('download-batch-resume'), findsOneWidget);
        expect(_key('download-batch-delete'), findsOneWidget);
        expect(_key('download-batch-exit'), findsOneWidget);
        expect(_enabled(tester, 'download-batch-pause'), isFalse);
        expect(_enabled(tester, 'download-batch-resume'), isFalse);
        expect(_enabled(tester, 'download-batch-delete'), isFalse);
        expect(_enabled(tester, 'download-batch-clear-selection'), isFalse);
        expect(_enabled(tester, 'download-batch-select-all'), isTrue);
        expect(_enabled(tester, 'download-batch-exit'), isTrue);
        expect(h.uploadSelection.selectionMode, isFalse);

        for (final String id in <String>[
          'dl-1',
          'dl-2',
          'dl-3',
          'dl-4',
          'dl-5',
          'dl-6',
        ]) {
          await _ensureKey(tester, 'download-task-checkbox-$id');
          expect(_key('download-task-checkbox-$id'), findsOneWidget);
          expect(_checkboxEnabled(tester, id), isTrue);
          expect(_checkboxValue(tester, id), isFalse);
          expect(_key('upload-task-checkbox-$id'), findsNothing);
        }
        // Folder tasks cannot be selected, show an inline explanation and a
        // disabled checkbox, and keep their original single-card actions.
        for (final String id in <String>['folder-dl-1', 'folder-dl-2']) {
          await _ensureKey(tester, 'download-task-checkbox-$id');
          expect(_key('download-task-checkbox-$id'), findsOneWidget);
          expect(_checkboxEnabled(tester, id), isFalse);
          expect(_checkboxValue(tester, id), isFalse);
          expect(_key('download-folder-batch-hint-$id'), findsOneWidget);
          expect(
            tester.widget<Text>(_key('download-folder-batch-hint-$id')).data,
            contains('文件夹下载请单独操作'),
          );
        }
        await _ensureKey(tester, 'task-action-folder-dl-1');
        expect(_key('task-action-folder-dl-1'), findsOneWidget);
        await _ensureKey(tester, 'task-action-folder-dl-2');
        expect(_key('task-action-folder-dl-2'), findsOneWidget);
        await _ensureKey(tester, 'transfer-task-dl-1');
        expect(_key('task-action-dl-1'), findsNothing);
        await _ensureKey(tester, 'transfer-task-dl-4');
        expect(_key('task-remove-dl-4'), findsNothing);
        await _ensureKey(tester, 'transfer-task-dl-5');
        expect(_key('task-remove-dl-5'), findsNothing);
        expect(tester.takeException(), isNull);

        // Select all selects exactly the six file downloads, never folders.
        await _tapKey(tester, 'download-batch-select-all');
        expect(h.selection.selectedIds, <String>{
          'dl-1',
          'dl-2',
          'dl-3',
          'dl-4',
          'dl-5',
          'dl-6',
        });
        expect(find.text('已选 6 项'), findsOneWidget);
        for (final String id in <String>[
          'dl-1',
          'dl-2',
          'dl-3',
          'dl-4',
          'dl-5',
          'dl-6',
        ]) {
          await _ensureKey(tester, 'download-task-checkbox-$id');
          expect(_checkboxValue(tester, id), isTrue);
        }
        await _ensureKey(tester, 'download-task-checkbox-folder-dl-1');
        expect(_checkboxValue(tester, 'folder-dl-1'), isFalse);
        await _ensureKey(tester, 'download-task-checkbox-folder-dl-2');
        expect(_checkboxValue(tester, 'folder-dl-2'), isFalse);
        expect(_enabled(tester, 'download-batch-select-all'), isFalse);
        expect(_enabled(tester, 'download-batch-clear-selection'), isTrue);
        expect(_enabled(tester, 'download-batch-pause'), isFalse);
        expect(_enabled(tester, 'download-batch-resume'), isFalse);
        expect(_enabled(tester, 'download-batch-delete'), isTrue);

        await _tapKey(tester, 'download-batch-clear-selection');
        expect(h.selection.selectedIds, isEmpty);
        expect(h.selection.selectionMode, isTrue);
        expect(find.text('已选 0 项'), findsOneWidget);
        expect(_enabled(tester, 'download-batch-pause'), isFalse);
        expect(_enabled(tester, 'download-batch-delete'), isFalse);
        expect(_enabled(tester, 'download-batch-select-all'), isTrue);

        // Tapping the card body of a file toggles it; folder body never do.
        await _ensureKey(tester, 'transfer-task-dl-1');
        await tester.tap(_key('transfer-task-dl-1'));
        await tester.pumpAndSettle();
        expect(h.selection.selectedIds, <String>{'dl-1'});
        expect(_checkboxValue(tester, 'dl-1'), isTrue);
        expect(h.download('dl-1').status, TransferStatus.running);
        expect(_enabled(tester, 'download-batch-pause'), isTrue);
        expect(_enabled(tester, 'download-batch-resume'), isFalse);
        expect(_enabled(tester, 'download-batch-delete'), isTrue);

        await _ensureKey(tester, 'transfer-task-folder-dl-1');
        await tester.tap(_key('transfer-task-folder-dl-1'));
        await tester.pumpAndSettle();
        expect(h.selection.selectedIds, <String>{'dl-1'});
        expect(h.download('folder-dl-1').status, TransferStatus.running);
        expect(h.backend.downloadBatchCalls, isEmpty);

        // Checkbox tap toggles exactly once (no parent double toggle).
        await _selectTask(tester, 'dl-6');
        expect(h.selection.selectedIds, <String>{'dl-1', 'dl-6'});
        expect(find.text('已选 2 项'), findsOneWidget);
        expect(_enabled(tester, 'download-batch-pause'), isTrue);
        expect(_enabled(tester, 'download-batch-delete'), isTrue);

        // Card tap deselects running dl-1, leaving queued dl-6 pausable.
        await tester.tap(_key('transfer-task-dl-1'));
        await tester.pumpAndSettle();
        expect(h.selection.selectedIds, <String>{'dl-6'});
        expect(_enabled(tester, 'download-batch-pause'), isTrue);
        // Mixed queued + paused disables pause/resume, delete stays enabled.
        await _selectTask(tester, 'dl-3');
        expect(h.selection.selectedIds, <String>{'dl-6', 'dl-3'});
        expect(_enabled(tester, 'download-batch-pause'), isFalse);
        expect(_enabled(tester, 'download-batch-resume'), isFalse);
        expect(_enabled(tester, 'download-batch-delete'), isTrue);
        // Only paused dl-3 remains: resume enabled, pause disabled.
        await _selectTask(tester, 'dl-6');
        expect(h.selection.selectedIds, <String>{'dl-3'});
        expect(_enabled(tester, 'download-batch-pause'), isFalse);
        expect(_enabled(tester, 'download-batch-resume'), isTrue);
        expect(_enabled(tester, 'download-batch-delete'), isTrue);
        // Completed dl-4 alone: delete enabled, pause/resume disabled.
        await _selectTask(tester, 'dl-3');
        await _selectTask(tester, 'dl-4');
        expect(h.selection.selectedIds, <String>{'dl-4'});
        expect(_enabled(tester, 'download-batch-pause'), isFalse);
        expect(_enabled(tester, 'download-batch-resume'), isFalse);
        expect(_enabled(tester, 'download-batch-delete'), isTrue);
        expect(h.backend.downloadBatchCalls, isEmpty);
        expect(h.uploadSelection.selectedIds, isEmpty);

        await _tapKey(tester, 'download-batch-exit');
        expect(h.selection.selectionMode, isFalse);
        expect(h.selection.selectedIds, isEmpty);
        expect(_key('download-batch-toolbar'), findsNothing);
        expect(_key('download-batch-toggle'), findsOneWidget);
        expect(find.byType(Checkbox), findsNothing);
        await _ensureKey(tester, 'task-action-dl-1');
        expect(_key('task-action-dl-1'), findsOneWidget);
        await _ensureKey(tester, 'task-action-folder-dl-1');
        expect(_key('task-action-folder-dl-1'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'legacy TransfersRepository without BatchDownloadsRepository hides download batch entry/checkboxes; file and folder single-card actions still work',
      (tester) async {
        final _UiHarness h = await _pumpDownloads(
          tester,
          extraTasks: <TransferTask>[_folderTask(id: 'folder-dl-1')],
          repositoryFactory: (FakeBackend backend) =>
              _NoDownloadBatchRepository(FakeTransfersRepository(backend)),
        );
        expect(h.repository, isNot(isA<BatchDownloadsRepository>()));
        expect(_key('download-batch-toggle'), findsNothing);
        expect(_key('download-batch-toolbar'), findsNothing);
        expect(find.byType(Checkbox), findsNothing);
        expect(_key('transfer-task-dl-1'), findsOneWidget);
        await tester.tap(_key('task-action-dl-1'));
        await tester.pumpAndSettle();
        expect(h.download('dl-1').status, TransferStatus.paused);
        expect(_key('download-batch-toggle'), findsNothing);
        await tester.tap(_key('task-action-folder-dl-1'));
        await tester.pumpAndSettle();
        expect(h.download('folder-dl-1').status, TransferStatus.paused);
        expect(_key('download-batch-toggle'), findsNothing);
        expect(h.backend.downloadBatchCalls, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'folder single-card pause/resume still works while download selection mode is active; file selection is preserved and no batch FFI is issued',
      (tester) async {
        final _UiHarness h = await _pumpDownloads(
          tester,
          extraTasks: <TransferTask>[_folderTask(id: 'folder-dl-1')],
        );
        await _enterSelection(tester, h);
        await _selectTask(tester, 'dl-1');
        expect(h.selection.selectedIds, <String>{'dl-1'});
        await _ensureKey(tester, 'task-action-folder-dl-1');
        expect(_key('task-action-folder-dl-1'), findsOneWidget);
        await tester.tap(_key('task-action-folder-dl-1'));
        await tester.pumpAndSettle();
        expect(h.download('folder-dl-1').status, TransferStatus.paused);
        expect(h.selection.selectedIds, <String>{'dl-1'});
        expect(h.selection.selectionMode, isTrue);
        expect(h.backend.downloadBatchCalls, isEmpty);
        await _ensureKey(tester, 'task-action-folder-dl-1');
        await tester.tap(_key('task-action-folder-dl-1'));
        await tester.pumpAndSettle();
        expect(h.download('folder-dl-1').status, TransferStatus.running);
        expect(h.selection.selectedIds, <String>{'dl-1'});
        expect(h.selection.selectionMode, isTrue);
        expect(h.backend.downloadBatchCalls, isEmpty);
        expect(_checkboxValue(tester, 'folder-dl-1'), isFalse);
        expect(_checkboxEnabled(tester, 'folder-dl-1'), isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Downloads batch operations UI', () {
    testWidgets(
      'batch pause success: gated busy disables toolbar/checkboxes/folder action and shows spinner/label; duplicate taps ignored; SnackBar + paused cards + exit, folder untouched',
      (tester) async {
        final _UiHarness h = await _pumpDownloads(
          tester,
          extraTasks: <TransferTask>[_folderTask(id: 'folder-dl-1')],
        );
        await _enterSelection(tester, h);
        await _selectTask(tester, 'dl-1');
        await _selectTask(tester, 'dl-6');
        expect(_enabled(tester, 'download-batch-pause'), isTrue);
        await _ensureKey(tester, 'task-action-folder-dl-1');
        expect(_key('task-action-folder-dl-1'), findsOneWidget);
        final Completer<void> gate = Completer<void>();
        h.backend.downloadBatchGate = gate;
        await tester.ensureVisible(_key('download-batch-pause'));
        await tester.pump();
        await tester.tap(_key('download-batch-pause'));
        await tester.pump();
        await tester.pump();
        expect(h.busy.busy, isTrue);
        expect(h.busy.action, DownloadBatchAction.pause);
        expect(h.backend.downloadBatchCalls, hasLength(1));
        expect(h.backend.downloadBatchCalls.single.action, DownloadBatchAction.pause);
        expect(h.backend.downloadBatchCalls.single.taskIds, <String>['dl-1', 'dl-6']);
        expect(h.backend.downloadBatchCalls.single.deleteFiles, isFalse);
        for (final String key in <String>[
          'download-batch-pause',
          'download-batch-resume',
          'download-batch-delete',
          'download-batch-select-all',
          'download-batch-clear-selection',
          'download-batch-exit',
        ]) {
          expect(_enabled(tester, key), isFalse, reason: key);
        }
        expect(_checkboxEnabled(tester, 'dl-1'), isFalse);
        expect(_checkboxEnabled(tester, 'folder-dl-1'), isFalse);
        expect(_enabled(tester, 'task-action-folder-dl-1'), isFalse);
        expect(find.text('正在暂停…'), findsOneWidget);
        expect(
          find.descendant(
            of: _key('download-batch-pause'),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        expect(h.download('dl-1').status, TransferStatus.running);
        expect(h.download('folder-dl-1').status, TransferStatus.running);
        // Disabled toolbar button ignores duplicate taps.
        await tester.tap(_key('download-batch-pause'), warnIfMissed: false);
        await tester.pump();
        expect(h.backend.downloadBatchCalls, hasLength(1));
        expect(tester.takeException(), isNull);

        gate.complete();
        await tester.pumpAndSettle();
        expect(find.text('已暂停 2 个下载任务'), findsOneWidget);
        expect(_key('download-batch-failure-dialog'), findsNothing);
        expect(h.busy.busy, isFalse);
        expect(h.download('dl-1').status, TransferStatus.paused);
        expect(h.download('dl-6').status, TransferStatus.paused);
        expect(h.download('dl-2').status, TransferStatus.running);
        expect(h.download('folder-dl-1').status, TransferStatus.running);
        expect(h.selection.selectionMode, isFalse);
        expect(h.selection.selectedIds, isEmpty);
        expect(_key('download-batch-toolbar'), findsNothing);
        expect(find.byType(Checkbox), findsNothing);
        expect(_key('download-batch-toggle'), findsOneWidget);
        await _ensureKey(tester, 'task-action-dl-1');
        expect(_key('task-action-dl-1'), findsOneWidget);
        expect(
          find.descendant(
            of: _key('transfer-task-dl-1'),
            matching: find.text('已暂停'),
          ),
          findsOneWidget,
        );
        await _ensureKey(tester, 'transfer-task-dl-6');
        expect(
          find.descendant(
            of: _key('transfer-task-dl-6'),
            matching: find.text('已暂停'),
          ),
          findsOneWidget,
        );
        await _ensureKey(tester, 'task-action-folder-dl-1');
        expect(_enabled(tester, 'task-action-folder-dl-1'), isTrue);
        expect(h.backend.downloadBatchCalls, hasLength(1));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'resume selected paused/failed file downloads via toolbar updates cards, clears error, exits selection, folder untouched',
      (tester) async {
        final _UiHarness h = await _pumpDownloads(
          tester,
          extraTasks: <TransferTask>[
            _folderTask(
              id: 'folder-dl-2',
              name: '已暂停文件夹',
              status: TransferStatus.paused,
            ),
          ],
        );
        await _enterSelection(tester, h);
        await _selectTask(tester, 'dl-3');
        await _selectTask(tester, 'dl-5');
        expect(_enabled(tester, 'download-batch-pause'), isFalse);
        expect(_enabled(tester, 'download-batch-resume'), isTrue);
        await _tapKey(tester, 'download-batch-resume');
        expect(find.text('已继续 2 个下载任务'), findsOneWidget);
        expect(_key('download-batch-failure-dialog'), findsNothing);
        expect(h.backend.downloadBatchCalls.single.action, DownloadBatchAction.resume);
        expect(h.backend.downloadBatchCalls.single.taskIds, <String>['dl-3', 'dl-5']);
        expect(h.backend.downloadBatchCalls.single.deleteFiles, isFalse);
        expect(h.download('dl-3').status, TransferStatus.running);
        expect(h.download('dl-5').status, TransferStatus.running);
        expect(h.download('dl-5').errorMessage, isNull);
        expect(h.download('folder-dl-2').status, TransferStatus.paused);
        expect(_key('download-batch-toolbar'), findsNothing);
        expect(_key('download-batch-toggle'), findsOneWidget);
        await _ensureKey(tester, 'transfer-task-dl-5');
        expect(_key('transfer-error-dl-5'), findsNothing);
        await _ensureKey(tester, 'transfer-task-dl-3');
        expect(
          find.descendant(
            of: _key('transfer-task-dl-3'),
            matching: find.text('进行中'),
          ),
          findsOneWidget,
        );
        expect(h.selection.selectionMode, isFalse);
        expect(h.uploadSelection.selectedIds, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'partial pause failure shows summary SnackBar and failure-details dialog (task name + Core error); failed id stays selected/unchanged; close + retry succeeds',
      (tester) async {
        final _UiHarness h = await _pumpDownloads(tester);
        await _enterSelection(tester, h);
        await _selectTask(tester, 'dl-1');
        await _selectTask(tester, 'dl-2');
        h.backend.downloadBatchFailureReasons['dl-2'] = '模拟：下载任务正被占用';
        await _tapKey(tester, 'download-batch-pause');
        expect(_key('download-batch-failure-dialog'), findsOneWidget);
        expect(find.text('下载操作失败明细'), findsOneWidget);
        expect(
          tester.widget<Text>(_key('download-batch-failure-summary')).data,
          '成功 1 个，失败 1 个',
        );
        expect(_key('download-batch-failure-item-dl-2'), findsOneWidget);
        expect(_key('download-batch-failure-item-dl-1'), findsNothing);
        expect(
          tester.widget<Text>(_key('download-batch-failure-error-dl-2')).data,
          '模拟：下载任务正被占用',
        );
        expect(
          find.descendant(
            of: _key('download-batch-failure-item-dl-2'),
            matching: find.text('旅行照片合集.zip'),
          ),
          findsOneWidget,
        );
        expect(find.textContaining('成功 1 个，失败 1 个'), findsWidgets);
        expect(h.download('dl-1').status, TransferStatus.paused);
        expect(h.download('dl-2').status, TransferStatus.running);
        expect(h.selection.selectionMode, isTrue);
        expect(h.selection.selectedIds, <String>{'dl-2'});
        expect(h.busy.busy, isFalse);
        expect(find.text('已选 1 项'), findsOneWidget);
        expect(_key('download-batch-toolbar'), findsOneWidget);
        expect(_enabled(tester, 'download-batch-pause'), isTrue);
        expect(_enabled(tester, 'download-batch-delete'), isTrue);
        expect(tester.takeException(), isNull);

        await _tapKey(tester, 'download-batch-failure-close');
        expect(_key('download-batch-failure-dialog'), findsNothing);
        h.backend.downloadBatchFailureReasons.remove('dl-2');
        await _tapKey(tester, 'download-batch-pause');
        expect(find.text('已暂停 1 个下载任务'), findsOneWidget);
        expect(_key('download-batch-failure-dialog'), findsNothing);
        expect(h.download('dl-2').status, TransferStatus.paused);
        expect(h.selection.selectionMode, isFalse);
        expect(h.selection.selectedIds, isEmpty);
        expect(_key('download-batch-toolbar'), findsNothing);
        expect(h.backend.downloadBatchCalls, hasLength(2));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'failure item with null error uses localized fallback; canned override leaves backend state unchanged; overall CoreException shows message and keeps selection for retry',
      (tester) async {
        final _UiHarness h = await _pumpDownloads(tester);
        await _enterSelection(tester, h);
        await _selectTask(tester, 'dl-1');
        await _selectTask(tester, 'dl-2');
        h.backend.downloadBatchResultOverride = const DownloadBatchResult(
          total: 2,
          successCount: 1,
          failedCount: 1,
          items: <DownloadBatchItem>[
            DownloadBatchItem(taskId: 'dl-1', success: true),
            DownloadBatchItem(taskId: 'dl-2', success: false, error: null),
          ],
        );
        await _tapKey(tester, 'download-batch-pause');
        expect(_key('download-batch-failure-dialog'), findsOneWidget);
        expect(
          tester.widget<Text>(_key('download-batch-failure-error-dl-2')).data,
          '未返回失败原因',
        );
        expect(h.download('dl-1').status, TransferStatus.running);
        expect(h.download('dl-2').status, TransferStatus.running);
        expect(h.selection.selectedIds, <String>{'dl-2'});
        expect(h.selection.selectionMode, isTrue);
        expect(h.busy.busy, isFalse);
        await _tapKey(tester, 'download-batch-failure-close');
        h.backend.downloadBatchResultOverride = null;

        h.backend.downloadBatchError = const CoreException(
          code: 'internal',
          message: '批量暂停服务暂时不可用',
          retryable: true,
        );
        await _tapKey(tester, 'download-batch-pause');
        expect(find.text('批量暂停服务暂时不可用'), findsOneWidget);
        expect(_key('download-batch-failure-dialog'), findsNothing);
        expect(h.download('dl-2').status, TransferStatus.running);
        expect(h.selection.selectionMode, isTrue);
        expect(h.selection.selectedIds, <String>{'dl-2'});
        expect(h.busy.busy, isFalse);
        expect(_enabled(tester, 'download-batch-pause'), isTrue);
        expect(_key('download-batch-toolbar'), findsOneWidget);
        expect(h.backend.downloadBatchCalls, hasLength(2));
        expect(tester.takeException(), isNull);

        h.backend.downloadBatchError = null;
        await _tapKey(tester, 'download-batch-pause');
        expect(find.text('已暂停 1 个下载任务'), findsOneWidget);
        expect(h.download('dl-2').status, TransferStatus.paused);
        expect(h.selection.selectionMode, isFalse);
        expect(h.backend.downloadBatchCalls, hasLength(3));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'delete confirm explains semantics, checkbox defaults off and toggles warning; cancel sends nothing and new dialog resets; confirm default off sends deleteFiles false and keeps local completed output',
      (tester) async {
        final _UiHarness h = await _pumpDownloads(
          tester,
          extraTasks: <TransferTask>[_folderTask(id: 'folder-dl-1')],
        );
        expect(h.backend.localDownloadFiles, <String>{'dl-4'});
        await _enterSelection(tester, h);
        await _selectTask(tester, 'dl-1');
        await _selectTask(tester, 'dl-4');
        await _selectTask(tester, 'dl-5');
        expect(_enabled(tester, 'download-batch-delete'), isTrue);
        await _tapKey(tester, 'download-batch-delete');
        expect(_key('download-batch-delete-dialog'), findsOneWidget);
        expect(find.text('删除所选下载任务？'), findsOneWidget);
        expect(
          tester.widget<Text>(_key('download-batch-delete-body')).data,
          contains('将删除所选的 3 个下载任务记录'),
        );
        expect(
          tester.widget<Text>(_key('download-batch-delete-body')).data,
          contains('进行中的任务会停止并被取消/移除'),
        );
        expect(
          tester.widget<Text>(_key('download-batch-delete-body')).data,
          contains('等待队列中的任务会移出队列'),
        );
        expect(
          tester.widget<Text>(_key('download-batch-delete-body')).data,
          contains('不会删除网盘中的远端文件'),
        );
        expect(
          tester.widget<Checkbox>(
            _key('download-batch-delete-files-checkbox'),
          ).value,
          isFalse,
        );
        expect(
          tester.widget<Checkbox>(
            _key('download-batch-delete-files-checkbox'),
          ).onChanged,
          isNotNull,
        );
        expect(
          tester.widget<Text>(_key('download-batch-delete-files-hint')).data,
          contains('默认保留本地已完成下载的最终文件'),
        );
        expect(
          tester.widget<Text>(_key('download-batch-delete-files-hint')).data,
          contains('临时文件或本任务拥有的加密中间文件'),
        );
        expect(h.backend.downloadBatchCalls, isEmpty);

        await _tapKey(tester, 'download-batch-delete-files-checkbox');
        expect(
          tester.widget<Checkbox>(
            _key('download-batch-delete-files-checkbox'),
          ).value,
          isTrue,
        );
        final String warning =
            tester.widget<Text>(_key('download-batch-delete-files-hint')).data ??
            '';
        expect(warning, contains('不可恢复'));
        expect(warning, contains('已完成'));
        expect(warning, contains('不会删除未完成的最终路径文件'));
        expect(warning, contains('临时文件及本任务拥有的加密中间文件仍会清理'));
        expect(warning, contains('网盘远端文件始终不受影响'));
        await _tapKey(tester, 'download-batch-delete-files-checkbox');
        expect(
          tester.widget<Checkbox>(
            _key('download-batch-delete-files-checkbox'),
          ).value,
          isFalse,
        );

        await _tapKey(tester, 'download-batch-delete-cancel');
        expect(_key('download-batch-delete-dialog'), findsNothing);
        expect(h.backend.downloadBatchCalls, isEmpty);
        expect(h.selection.selectedIds, <String>{'dl-1', 'dl-4', 'dl-5'});
        expect(h.downloads(), hasLength(7));

        // Reopening resets the option to default off and cancel still works.
        await _tapKey(tester, 'download-batch-delete');
        expect(
          tester.widget<Checkbox>(
            _key('download-batch-delete-files-checkbox'),
          ).value,
          isFalse,
        );
        await _tapKey(tester, 'download-batch-delete-cancel');

        final Completer<void> gate = Completer<void>();
        h.backend.downloadBatchGate = gate;
        await _tapKey(tester, 'download-batch-delete');
        await tester.ensureVisible(_key('download-batch-delete-confirm'));
        await tester.pump();
        await tester.tap(_key('download-batch-delete-confirm'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(_key('download-batch-delete-dialog'), findsNothing);
        expect(h.busy.busy, isTrue);
        expect(h.busy.action, DownloadBatchAction.delete);
        expect(find.text('正在删除…'), findsOneWidget);
        expect(
          find.descendant(
            of: _key('download-batch-delete'),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        for (final String key in <String>[
          'download-batch-pause',
          'download-batch-resume',
          'download-batch-delete',
          'download-batch-select-all',
          'download-batch-clear-selection',
          'download-batch-exit',
        ]) {
          expect(_enabled(tester, key), isFalse, reason: key);
        }
        expect(_checkboxEnabled(tester, 'dl-5'), isFalse);
        expect(h.backend.downloadBatchCalls, hasLength(1));
        expect(h.backend.downloadBatchCalls.single.action, DownloadBatchAction.delete);
        expect(
          h.backend.downloadBatchCalls.single.taskIds,
          <String>['dl-1', 'dl-4', 'dl-5'],
        );
        expect(h.backend.downloadBatchCalls.single.deleteFiles, isFalse);
        expect(h.download('dl-1').status, TransferStatus.running);
        await tester.tap(_key('download-batch-delete'), warnIfMissed: false);
        await tester.pump();
        expect(h.backend.downloadBatchCalls, hasLength(1));

        gate.complete();
        await tester.pumpAndSettle();
        expect(find.text('已删除 3 个下载任务'), findsOneWidget);
        expect(_key('download-batch-failure-dialog'), findsNothing);
        expect(
          h.downloads().map((TransferTask t) => t.id).toList(),
          <String>['folder-dl-1', 'dl-2', 'dl-3', 'dl-6'],
        );
        expect(_key('transfer-task-dl-1'), findsNothing);
        expect(_key('transfer-task-dl-4'), findsNothing);
        expect(_key('transfer-task-dl-5'), findsNothing);
        await _ensureKey(tester, 'transfer-task-dl-2');
        expect(_key('transfer-task-dl-2'), findsOneWidget);
        await _ensureKey(tester, 'transfer-task-folder-dl-1');
        expect(_key('transfer-task-folder-dl-1'), findsOneWidget);
        expect(h.download('folder-dl-1').status, TransferStatus.running);
        // deleteFiles=false kept the completed task's local output.
        expect(h.backend.localDownloadFiles, <String>{'dl-4'});
        expect(h.backend.deletedLocalFiles, isEmpty);
        expect(h.selection.selectionMode, isFalse);
        expect(h.selection.selectedIds, isEmpty);
        expect(h.busy.busy, isFalse);
        expect(_key('download-batch-toolbar'), findsNothing);
        expect(_key('download-batch-toggle'), findsOneWidget);
        expect(find.byType(Checkbox), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'delete with local-file checkbox checked sends deleteFiles true and removes only simulated completed local output; folders stay',
      (tester) async {
        final _UiHarness h = await _pumpDownloads(
          tester,
          extraTasks: <TransferTask>[_folderTask(id: 'folder-dl-1')],
        );
        expect(h.backend.localDownloadFiles, <String>{'dl-4'});
        await _enterSelection(tester, h);
        await _selectTask(tester, 'dl-1');
        await _selectTask(tester, 'dl-4');
        await _tapKey(tester, 'download-batch-delete');
        await _tapKey(tester, 'download-batch-delete-files-checkbox');
        expect(
          tester.widget<Checkbox>(
            _key('download-batch-delete-files-checkbox'),
          ).value,
          isTrue,
        );
        await _tapKey(tester, 'download-batch-delete-confirm');
        expect(find.text('已删除 2 个下载任务'), findsOneWidget);
        expect(_key('download-batch-failure-dialog'), findsNothing);
        expect(h.busy.busy, isFalse);
        expect(h.backend.downloadBatchCalls.single.action, DownloadBatchAction.delete);
        expect(h.backend.downloadBatchCalls.single.taskIds, <String>['dl-1', 'dl-4']);
        expect(h.backend.downloadBatchCalls.single.deleteFiles, isTrue);
        expect(
          h.downloads().map((TransferTask t) => t.id).toList(),
          <String>['folder-dl-1', 'dl-2', 'dl-3', 'dl-5', 'dl-6'],
        );
        expect(h.download('folder-dl-1').status, TransferStatus.running);
        expect(h.backend.localDownloadFiles, isEmpty);
        expect(h.backend.deletedLocalFiles, <String>['dl-4']);
        expect(h.selection.selectionMode, isFalse);
        expect(_key('download-batch-toolbar'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'partial delete failure shows failure details, removes succeeded record, keeps failed selected; retry succeeds and exits; local output kept when false',
      (tester) async {
        final _UiHarness h = await _pumpDownloads(tester);
        await _enterSelection(tester, h);
        await _selectTask(tester, 'dl-4');
        await _selectTask(tester, 'dl-2');
        h.backend.downloadBatchFailureReasons['dl-2'] = '模拟：任务记录被占用';
        await _tapKey(tester, 'download-batch-delete');
        await _tapKey(tester, 'download-batch-delete-confirm');
        expect(_key('download-batch-failure-dialog'), findsOneWidget);
        expect(
          tester.widget<Text>(_key('download-batch-failure-summary')).data,
          '成功 1 个，失败 1 个',
        );
        expect(_key('download-batch-failure-item-dl-2'), findsOneWidget);
        expect(
          tester.widget<Text>(_key('download-batch-failure-error-dl-2')).data,
          '模拟：任务记录被占用',
        );
        expect(
          find.descendant(
            of: _key('download-batch-failure-item-dl-2'),
            matching: find.text('旅行照片合集.zip'),
          ),
          findsOneWidget,
        );
        expect(h.downloads().any((TransferTask t) => t.id == 'dl-4'), isFalse);
        expect(h.downloads().any((TransferTask t) => t.id == 'dl-2'), isTrue);
        expect(h.download('dl-2').status, TransferStatus.running);
        expect(h.selection.selectedIds, <String>{'dl-2'});
        expect(h.selection.selectionMode, isTrue);
        expect(h.busy.busy, isFalse);
        expect(_key('download-batch-toolbar'), findsOneWidget);
        expect(h.backend.localDownloadFiles, <String>{'dl-4'});
        expect(h.backend.deletedLocalFiles, isEmpty);
        await _tapKey(tester, 'download-batch-failure-close');
        expect(_key('download-batch-failure-dialog'), findsNothing);

        h.backend.downloadBatchFailureReasons.remove('dl-2');
        await _tapKey(tester, 'download-batch-delete');
        await _tapKey(tester, 'download-batch-delete-confirm');
        expect(find.text('已删除 1 个下载任务'), findsOneWidget);
        expect(h.downloads().any((TransferTask t) => t.id == 'dl-2'), isFalse);
        expect(h.selection.selectionMode, isFalse);
        expect(h.selection.selectedIds, isEmpty);
        expect(_key('download-batch-toolbar'), findsNothing);
        expect(h.backend.downloadBatchCalls, hasLength(2));
        expect(h.backend.localDownloadFiles, <String>{'dl-4'});
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Downloads batch lifecycle, events and phone layout', () {
    testWidgets(
      'leaving the downloads tab clears download selection and hides its UI; uploads entry unaffected; returning starts clean; logout invalidates selection/busy and leaves login shell',
      (tester) async {
        final _UiHarness h = await _pumpDownloads(tester);
        await _enterSelection(tester, h);
        await _tapKey(tester, 'download-batch-select-all');
        expect(h.selection.selectedIds, hasLength(6));
        await goTo(tester, h.app, '/transfers/uploads');
        expect(_key('download-batch-toolbar'), findsNothing);
        expect(_key('download-batch-toggle'), findsNothing);
        expect(_key('upload-batch-toggle'), findsOneWidget);
        expect(find.byType(Checkbox), findsNothing);
        expect(h.uploadSelection.selectionMode, isFalse);
        await goTo(tester, h.app, '/transfers/downloads');
        expect(h.selection.selectionMode, isFalse);
        expect(h.selection.selectedIds, isEmpty);
        expect(_key('download-batch-toolbar'), findsNothing);
        expect(_key('download-batch-toggle'), findsOneWidget);

        // Re-enter, select, and also mark busy to prove AuthController clears
        // both download selection and download busy state on logout.
        await _enterSelection(tester, h);
        await _selectTask(tester, 'dl-1');
        expect(h.selection.selectedIds, <String>{'dl-1'});
        final int staleBusyToken = h.app.container
            .read(downloadBatchBusyProvider.notifier)
            .begin(DownloadBatchAction.pause);
        expect(h.busy.busy, isTrue);
        await h.app.container.read(authControllerProvider.notifier).logout();
        await tester.pumpAndSettle();
        expect(find.byType(TransfersPage), findsNothing);
        expect(
          h.app.container.read(downloadBatchSelectionProvider).selectionMode,
          isFalse,
        );
        expect(
          h.app.container.read(downloadBatchSelectionProvider).selectedIds,
          isEmpty,
        );
        expect(h.app.container.read(downloadBatchBusyProvider).busy, isFalse);
        // Old token cannot revive or clear a new notifier instance.
        h.app.container
            .read(downloadBatchBusyProvider.notifier)
            .end(staleBusyToken);
        expect(h.app.container.read(downloadBatchBusyProvider).busy, isFalse);
        expect(h.app.container.read(uploadBatchSelectionProvider).selectedIds, isEmpty);
        expect(h.app.container.read(uploadBatchBusyProvider).busy, isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'event-driven silent refresh is held/coordinated during batch: stale pre-batch snapshot cannot resurrect deleted download; mid-batch event refresh queues and cannot roll back pause; external deletion prunes selection',
      (tester) async {
        final FakeCoreEventsSource events = FakeCoreEventsSource();
        final _UiHarness h = await _pumpDownloads(
          tester,
          events: events,
          repositoryFactory: (FakeBackend backend) =>
              _GatedDownloadListRepository(backend),
        );
        final _GatedDownloadListRepository repo =
            h.repository as _GatedDownloadListRepository;
        expect(_key('transfer-task-dl-1'), findsOneWidget);

        // Held silent refresh captures pre-delete snapshot (dl-1 still there).
        repo.holdNextDownloadList = true;
        repo.listGate = Completer<void>();
        events.emit(_downloadEvent(seq: 1));
        await tester.pump(const Duration(milliseconds: 450));
        expect(repo.heldListCalls, 1);
        expect(h.download('dl-1').status, TransferStatus.running);

        await _enterSelection(tester, h);
        await _selectTask(tester, 'dl-1');
        final Completer<void> deleteGate = Completer<void>();
        h.backend.downloadBatchGate = deleteGate;
        await _tapKey(tester, 'download-batch-delete');
        await tester.pump();
        await tester.tap(_key('download-batch-delete-confirm'));
        await tester.pump();
        await tester.pump();
        expect(h.busy.busy, isTrue);
        deleteGate.complete();
        await tester.pumpAndSettle();
        expect(h.downloads().any((TransferTask t) => t.id == 'dl-1'), isFalse);
        expect(_key('transfer-task-dl-1'), findsNothing);
        expect(h.selection.selectionMode, isFalse);

        // Releasing stale snapshot must not resurrect dl-1 or overwrite list.
        repo.listGate!.complete();
        await tester.pumpAndSettle();
        expect(h.downloads().any((TransferTask t) => t.id == 'dl-1'), isFalse);
        expect(_key('transfer-task-dl-1'), findsNothing);
        expect(h.download('dl-2').status, TransferStatus.running);
        expect(h.busy.busy, isFalse);
        expect(h.backend.downloadBatchCalls.single.action, DownloadBatchAction.delete);
        expect(tester.takeException(), isNull);

        // Mid-batch event: timer fires while pause is held; refresh is queued
        // until mutation ends and must not roll state back to running.
        await _enterSelection(tester, h);
        await _selectTask(tester, 'dl-2');
        final Completer<void> pauseGate = Completer<void>();
        h.backend.downloadBatchGate = pauseGate;
        await tester.ensureVisible(_key('download-batch-pause'));
        await tester.pump();
        await tester.tap(_key('download-batch-pause'));
        await tester.pump();
        await tester.pump();
        expect(h.busy.busy, isTrue);
        expect(h.busy.action, DownloadBatchAction.pause);
        final int callsBeforeEvent = repo.downloadListCalls;
        events.emit(_downloadEvent(seq: 2));
        await tester.pump(const Duration(milliseconds: 450));
        expect(repo.downloadListCalls, callsBeforeEvent);
        expect(h.download('dl-2').status, TransferStatus.running);
        pauseGate.complete();
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pumpAndSettle();
        expect(h.download('dl-2').status, TransferStatus.paused);
        expect(h.busy.busy, isFalse);
        expect(_key('download-batch-failure-dialog'), findsNothing);
        expect(
          find.descendant(
            of: _key('transfer-task-dl-2'),
            matching: find.text('已暂停'),
          ),
          findsOneWidget,
        );

        // External removal + event refresh prunes vanished selected ids and
        // exits mode automatically when the last selected id disappears.
        await _enterSelection(tester, h);
        await _selectTask(tester, 'dl-3');
        await _selectTask(tester, 'dl-6');
        await h.backend.removeTask('dl-3');
        events.emit(_downloadEvent(seq: 3));
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pumpAndSettle();
        expect(_key('transfer-task-dl-3'), findsNothing);
        expect(h.selection.selectedIds, <String>{'dl-6'});
        expect(h.selection.selectionMode, isTrue);
        await h.backend.removeTask('dl-6');
        events.emit(_downloadEvent(seq: 4));
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pumpAndSettle();
        expect(_key('transfer-task-dl-6'), findsNothing);
        expect(h.selection.selectedIds, isEmpty);
        expect(h.selection.selectionMode, isFalse);
        expect(_key('download-batch-toolbar'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'phone 400x860: entry, wrapped toolbar, file checkboxes, folder disabled hint, eligibility, failure dialog, success pause, delete confirm checkbox/cancel and no overflow',
      (tester) async {
        final _UiHarness h = await _pumpDownloads(
          tester,
          size: const Size(400, 860),
          extraTasks: <TransferTask>[
            _folderTask(
              id: 'folder-dl-1',
              name: '一个名字非常长的手机文件夹下载任务，用于验证布局不会溢出',
            ),
          ],
        );
        expect(_key('download-batch-toggle'), findsOneWidget);
        expect(_key('transfer-task-folder-dl-1'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _enterSelection(tester, h);
        expect(_key('download-batch-toolbar'), findsOneWidget);
        expect(find.text('已选 0 项'), findsOneWidget);
        for (final String key in <String>[
          'download-batch-selected-count',
          'download-batch-select-all',
          'download-batch-clear-selection',
          'download-batch-pause',
          'download-batch-resume',
          'download-batch-delete',
          'download-batch-exit',
        ]) {
          await tester.ensureVisible(_key(key));
          expect(_key(key), findsOneWidget);
        }
        expect(tester.takeException(), isNull);

        await tester.ensureVisible(_key('download-folder-batch-hint-folder-dl-1'));
        expect(_key('download-folder-batch-hint-folder-dl-1'), findsOneWidget);
        expect(_checkboxEnabled(tester, 'folder-dl-1'), isFalse);
        expect(_key('task-action-folder-dl-1'), findsOneWidget);

        await _tapKey(tester, 'download-batch-select-all');
        expect(find.text('已选 6 项'), findsOneWidget);
        expect(h.selection.selectedIds.contains('folder-dl-1'), isFalse);
        expect(_enabled(tester, 'download-batch-pause'), isFalse);
        expect(_enabled(tester, 'download-batch-resume'), isFalse);
        expect(_enabled(tester, 'download-batch-delete'), isTrue);
        expect(tester.takeException(), isNull);

        await _tapKey(tester, 'download-batch-clear-selection');
        await _selectTask(tester, 'dl-1');
        expect(h.selection.selectedIds, <String>{'dl-1'});
        expect(_enabled(tester, 'download-batch-pause'), isTrue);
        // Failure dialog must fit on a phone width; failed id stays selected.
        h.backend.downloadBatchFailureReasons['dl-1'] = '手机宽度下的下载失败原因说明';
        await _tapKey(tester, 'download-batch-pause');
        expect(_key('download-batch-failure-dialog'), findsOneWidget);
        expect(_key('download-batch-failure-item-dl-1'), findsOneWidget);
        expect(
          tester.widget<Text>(_key('download-batch-failure-summary')).data,
          '成功 0 个，失败 1 个',
        );
        expect(tester.takeException(), isNull);
        await _tapKey(tester, 'download-batch-failure-close');
        expect(_key('download-batch-failure-dialog'), findsNothing);
        expect(h.selection.selectedIds, <String>{'dl-1'});
        expect(h.selection.selectionMode, isTrue);
        expect(h.download('dl-1').status, TransferStatus.running);

        h.backend.downloadBatchFailureReasons.remove('dl-1');
        await _tapKey(tester, 'download-batch-pause');
        expect(find.text('已暂停 1 个下载任务'), findsOneWidget);
        expect(h.download('dl-1').status, TransferStatus.paused);
        expect(h.selection.selectionMode, isFalse);
        expect(_key('download-batch-toolbar'), findsNothing);
        expect(_key('download-batch-toggle'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Delete confirm fits on phone; checkbox toggle/hint and cancel keep
        // task/selection and send no batch delete call.
        await _enterSelection(tester, h);
        await _selectTask(tester, 'dl-1');
        await _tapKey(tester, 'download-batch-delete');
        expect(_key('download-batch-delete-dialog'), findsOneWidget);
        expect(find.textContaining('不会删除网盘中的远端文件'), findsOneWidget);
        await _tapKey(tester, 'download-batch-delete-files-checkbox');
        expect(
          tester.widget<Text>(_key('download-batch-delete-files-hint')).data,
          contains('不可恢复'),
        );
        expect(tester.takeException(), isNull);
        await _tapKey(tester, 'download-batch-delete-cancel');
        expect(_key('download-batch-delete-dialog'), findsNothing);
        expect(h.download('dl-1').status, TransferStatus.paused);
        expect(h.selection.selectedIds, <String>{'dl-1'});
        expect(
          h.backend.downloadBatchCalls.where(
            (c) => c.action == DownloadBatchAction.delete,
          ),
          isEmpty,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
