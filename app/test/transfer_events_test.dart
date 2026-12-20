import 'dart:async';

import 'package:baidupcs_app/data/core_events.dart';
import 'package:baidupcs_app/data/fake_core_events_source.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/data/repositories.dart';
import 'package:baidupcs_app/features/transfers/transfers_controller.dart';
import 'package:baidupcs_app/shared/widgets/state_views.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

class _EventTestTransfersRepository implements TransfersRepository {
  _EventTestTransfersRepository({
    List<TransferTask> downloads = const <TransferTask>[],
    List<TransferTask> uploads = const <TransferTask>[],
  }) : _tasks = <TransferKind, List<TransferTask>>{
         TransferKind.download: List<TransferTask>.of(downloads),
         TransferKind.upload: List<TransferTask>.of(uploads),
       };

  final Map<TransferKind, List<TransferTask>> _tasks;
  final Map<TransferKind, int> listCalls = <TransferKind, int>{
    TransferKind.download: 0,
    TransferKind.upload: 0,
  };
  final List<String> operations = <String>[];

  /// When non-null every `list` call throws it (after awaiting [listGate]).
  Object? listError;

  /// When non-null `list` waits on it before returning the snapshot captured
  /// at request time, letting tests inspect the interim UI / simulate staleness.
  Completer<void>? listGate;

  /// When non-null user mutations wait on it before applying.
  Completer<void>? operationGate;

  void setTasks(TransferKind kind, List<TransferTask> tasks) {
    _tasks[kind] = List<TransferTask>.of(tasks);
  }

  List<TransferTask> tasksOf(TransferKind kind) =>
      List<TransferTask>.unmodifiable(_tasks[kind]!);

  TransferTask _find(TransferKind kind, String taskId) {
    return _tasks[kind]!.firstWhere(
      (TransferTask task) => task.id == taskId,
      orElse: () => throw CoreException(
        code: 'not_found',
        message: '任务不存在: $taskId',
        retryable: false,
      ),
    );
  }

  void _replace(TransferKind kind, TransferTask updated) {
    final List<TransferTask> list = _tasks[kind]!;
    final int index = list.indexWhere((TransferTask t) => t.id == updated.id);
    if (index >= 0) list[index] = updated;
  }

  @override
  Future<List<TransferTask>> list(TransferKind kind) async {
    listCalls[kind] = listCalls[kind]! + 1;
    // Snapshot at request time: a later mutation must not change this response.
    final List<TransferTask> snapshot = List<TransferTask>.of(_tasks[kind]!);
    final Completer<void>? gate = listGate;
    if (gate != null) await gate.future;
    final Object? error = listError;
    if (error != null) throw error;
    return List<TransferTask>.unmodifiable(snapshot);
  }

  @override
  Future<TransferTask> pause(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) async {
    operations.add('pause:${kind.name}:$taskId');
    final Completer<void>? gate = operationGate;
    if (gate != null) await gate.future;
    final TransferTask updated = _find(
      kind,
      taskId,
    ).copyWith(status: TransferStatus.paused, speedBytesPerSecond: 0);
    _replace(kind, updated);
    return updated;
  }

  @override
  Future<TransferTask> resume(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) async {
    operations.add('resume:${kind.name}:$taskId');
    final Completer<void>? gate = operationGate;
    if (gate != null) await gate.future;
    final TransferTask updated = _find(
      kind,
      taskId,
    ).copyWith(status: TransferStatus.running, speedBytesPerSecond: 1024);
    _replace(kind, updated);
    return updated;
  }

  @override
  Future<TransferTask> retry(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) async {
    operations.add('retry:${kind.name}:$taskId');
    final Completer<void>? gate = operationGate;
    if (gate != null) await gate.future;
    final TransferTask updated = _find(kind, taskId).copyWith(
      status: TransferStatus.running,
      speedBytesPerSecond: 1024,
      clearError: true,
    );
    _replace(kind, updated);
    return updated;
  }

  @override
  Future<void> remove(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) async {
    operations.add('remove:${kind.name}:$taskId');
    final Completer<void>? gate = operationGate;
    if (gate != null) await gate.future;
    _tasks[kind]!.removeWhere((TransferTask task) => task.id == taskId);
  }

  @override
  Future<List<TransferTask>> enqueueDownloads(List<FileEntry> entries) async =>
      const <TransferTask>[];

  @override
  Future<UploadFilesResult> enqueueUploadFiles({
    required List<String> localPaths,
    required String remoteDirectory,
    bool encrypt = false,
    String? conflictStrategy,
    bool? skipRapidUpload,
  }) async => const UploadFilesResult();

  @override
  Future<String> enqueueFolderUpload({
    required String localFolder,
    required String remoteFolder,
    bool encrypt = false,
    String? conflictStrategy,
    bool? skipRapidUpload,
  }) async => 'scan-test';

  @override
  Future<UploadScanStatus> getScanStatus({required String scanTaskId}) async =>
      throw UnimplementedError();

  @override
  Future<void> cancelScan({required String scanTaskId}) async =>
      throw UnimplementedError();

  @override
  Future<int> clearCompletedUploads() async => 0;

  @override
  Future<int> clearFailedUploads() async => 0;
}

TransferTask _task({
  required String id,
  required String name,
  required TransferKind kind,
  required TransferStatus status,
  int bytesDone = 0,
  int bytesTotal = 100,
  double speed = 0,
  String? error,
}) {
  return TransferTask(
    id: id,
    name: name,
    kind: kind,
    status: status,
    bytesDone: bytesDone,
    bytesTotal: bytesTotal,
    speedBytesPerSecond: speed,
    location: kind == TransferKind.download ? r'C:\Downloads' : '/文档',
    errorMessage: error,
  );
}

TransferTask _downloadTask({
  String id = 'dl-1',
  String name = '设计规范.pdf',
  TransferStatus status = TransferStatus.running,
  int bytesDone = 20,
  int bytesTotal = 100,
  double speed = 10,
  String? error,
}) {
  return _task(
    id: id,
    name: name,
    kind: TransferKind.download,
    status: status,
    bytesDone: bytesDone,
    bytesTotal: bytesTotal,
    speed: speed,
    error: error,
  );
}

TransferTask _uploadTask({
  String id = 'up-1',
  String name = '年度报告.docx',
  TransferStatus status = TransferStatus.running,
  int bytesDone = 20,
  int bytesTotal = 100,
  double speed = 10,
  String? error,
}) {
  return _task(
    id: id,
    name: name,
    kind: TransferKind.upload,
    status: status,
    bytesDone: bytesDone,
    bytesTotal: bytesTotal,
    speed: speed,
    error: error,
  );
}

CoreEvent _event({
  int seq = 1,
  required String category,
  required String eventType,
  String taskId = '',
  bool isActive = false,
  String payloadJson = '{}',
}) {
  return CoreEvent(
    seq: seq,
    category: category,
    eventType: eventType,
    taskId: taskId,
    isActive: isActive,
    payloadJson: payloadJson,
  );
}

Finder _card(String taskId) =>
    find.byKey(ValueKey<String>('transfer-task-$taskId'));

double _progressOf(WidgetTester tester, String taskId) {
  final Finder indicator = find.descendant(
    of: _card(taskId),
    matching: find.byType(LinearProgressIndicator),
  );
  expect(indicator, findsOneWidget);
  return tester.widget<LinearProgressIndicator>(indicator).value ?? 0;
}

Future<AppHarness> _pumpTransfers(
  WidgetTester tester,
  _EventTestTransfersRepository repository,
  FakeCoreEventsSource source, {
  String location = '/transfers/downloads',
  Size size = const Size(1440, 1100),
}) async {
  final AppHarness harness = await pumpTestApp(
    tester,
    size: size,
    overrides: [
      transfersRepositoryProvider.overrideWithValue(repository),
      coreEventsSourceProvider.overrideWithValue(source),
    ],
  );
  await goTo(tester, harness, location);
  return harness;
}

void main() {
  group('TransferListController event-driven silent refresh', () {
    testWidgets(
      'download progress event silently refreshes old progress without skeleton or error',
      (tester) async {
        final _EventTestTransfersRepository repository =
            _EventTestTransfersRepository(
              downloads: <TransferTask>[_downloadTask()],
              uploads: <TransferTask>[_uploadTask()],
            );
        final FakeCoreEventsSource source = FakeCoreEventsSource();
        addTearDown(source.dispose);
        await _pumpTransfers(tester, repository, source);

        expect(_card('dl-1'), findsOneWidget);
        expect(find.byType(SkeletonBox), findsNothing);
        expect(source.isSubscribed, isTrue);
        expect(repository.listCalls[TransferKind.upload], 1);
        final int downloadsBefore =
            repository.listCalls[TransferKind.download]!;
        final int uploadsBefore = repository.listCalls[TransferKind.upload]!;
        expect(_progressOf(tester, 'dl-1'), closeTo(0.2, 0.0001));

        // New server snapshot; a gate holds the silent refresh response so we
        // can observe that the old list stays rendered throughout the fetch.
        repository.setTasks(TransferKind.download, <TransferTask>[
          _downloadTask(bytesDone: 80, speed: 40),
        ]);
        final Completer<void> gate = Completer<void>();
        repository.listGate = gate;
        source.emit(
          _event(
            seq: 1,
            category: 'download',
            eventType: 'progress',
            taskId: 'dl-1',
            isActive: true,
            payloadJson: '{"progress":0.8}',
          ),
        );
        await tester.pump();
        expect(
          repository.listCalls[TransferKind.download],
          downloadsBefore,
          reason: 'nothing is fetched before the coalescing window elapses',
        );

        await tester.pump(kTransferEventRefreshWindow);
        await tester.pump();
        expect(
          repository.listCalls[TransferKind.download],
          downloadsBefore + 1,
        );
        expect(
          repository.listCalls[TransferKind.upload],
          uploadsBefore,
          reason: 'a download event must not refresh uploads',
        );

        // While the refresh is in flight the previous snapshot remains.
        expect(_progressOf(tester, 'dl-1'), closeTo(0.2, 0.0001));
        expect(_card('dl-1'), findsOneWidget);
        expect(find.byType(SkeletonBox), findsNothing);
        expect(find.text('任务列表加载失败'), findsNothing);
        expect(find.textContaining('Error'), findsNothing);

        repository.listGate = null;
        gate.complete();
        await tester.pump();
        await tester.pumpAndSettle();
        expect(_progressOf(tester, 'dl-1'), closeTo(0.8, 0.0001));
        expect(_card('dl-1'), findsOneWidget);
        expect(find.byType(SkeletonBox), findsNothing);
        expect(find.text('任务列表加载失败'), findsNothing);
        expect(
          repository.listCalls[TransferKind.download],
          downloadsBefore + 1,
        );
        expect(repository.listCalls[TransferKind.upload], uploadsBefore);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'high-frequency progress events inside the window coalesce into one list call; terminal events flush within the window',
      (tester) async {
        final _EventTestTransfersRepository repository =
            _EventTestTransfersRepository(
              downloads: <TransferTask>[_downloadTask(bytesDone: 10)],
              uploads: <TransferTask>[_uploadTask()],
            );
        final FakeCoreEventsSource source = FakeCoreEventsSource();
        addTearDown(source.dispose);
        await _pumpTransfers(tester, repository, source);

        final int downloadsBefore =
            repository.listCalls[TransferKind.download]!;
        final int uploadsBefore = repository.listCalls[TransferKind.upload]!;

        // 12 progress events spaced 20ms apart (240ms total): all fit inside
        // one 400ms window starting at the first event.
        for (int i = 1; i <= 12; i++) {
          final int done = 10 + i;
          repository.setTasks(TransferKind.download, <TransferTask>[
            _downloadTask(bytesDone: done, speed: 20),
          ]);
          source.emit(
            _event(
              seq: i,
              category: 'download',
              eventType: 'progress',
              taskId: 'dl-1',
              isActive: true,
              payloadJson: '{"progress":${done / 100}}',
            ),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(repository.listCalls[TransferKind.download], downloadsBefore);
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump();
        expect(
          repository.listCalls[TransferKind.download],
          downloadsBefore + 1,
          reason: '12 progress events ⇒ one coalesced refresh',
        );
        expect(repository.listCalls[TransferKind.upload], uploadsBefore);
        expect(_progressOf(tester, 'dl-1'), closeTo(0.22, 0.0001));

        // A progress event and a terminal completed event in the same window
        // are flushed together at the end of the window (≤400ms delay).
        repository.setTasks(TransferKind.download, <TransferTask>[
          _downloadTask(
            status: TransferStatus.completed,
            bytesDone: 100,
            speed: 0,
          ),
        ]);
        source.emit(
          _event(
            seq: 20,
            category: 'download',
            eventType: 'progress',
            taskId: 'dl-1',
            isActive: true,
          ),
        );
        source.emit(
          _event(
            seq: 21,
            category: 'download',
            eventType: 'completed',
            taskId: 'dl-1',
          ),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          repository.listCalls[TransferKind.download],
          downloadsBefore + 1,
          reason: 'still inside the 400ms window',
        );
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump();
        await tester.pumpAndSettle();
        expect(
          repository.listCalls[TransferKind.download],
          downloadsBefore + 2,
        );
        expect(
          find.descendant(of: _card('dl-1'), matching: find.text('已完成')),
          findsOneWidget,
        );
        expect(repository.listCalls[TransferKind.upload], uploadsBefore);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'download|folder only refresh downloads; upload|scan only refresh uploads; unrelated categories are ignored',
      (tester) async {
        final _EventTestTransfersRepository repository =
            _EventTestTransfersRepository(
              downloads: <TransferTask>[_downloadTask()],
              uploads: <TransferTask>[_uploadTask()],
            );
        final FakeCoreEventsSource source = FakeCoreEventsSource();
        addTearDown(source.dispose);
        final AppHarness harness = await _pumpTransfers(
          tester,
          repository,
          source,
        );
        final int downloadsBefore =
            repository.listCalls[TransferKind.download]!;
        final int uploadsBefore = repository.listCalls[TransferKind.upload]!;

        // Upload progress while the Downloads tab is visible: uploads still
        // refresh silently because the running-count badge keeps that provider
        // active, but downloads are not touched.
        repository.setTasks(TransferKind.upload, <TransferTask>[
          _uploadTask(bytesDone: 80, speed: 30),
        ]);
        source.emit(
          _event(
            seq: 1,
            category: 'upload',
            eventType: 'progress',
            taskId: 'up-1',
            isActive: true,
          ),
        );
        await tester.pump(kTransferEventRefreshWindow);
        await tester.pump();
        expect(repository.listCalls[TransferKind.upload], uploadsBefore + 1);
        expect(repository.listCalls[TransferKind.download], downloadsBefore);

        // `scan` belongs to uploads too.
        source.emit(
          _event(
            seq: 2,
            category: 'scan',
            eventType: 'status_changed',
            taskId: 'scan-1',
          ),
        );
        await tester.pump(kTransferEventRefreshWindow);
        await tester.pump();
        expect(repository.listCalls[TransferKind.upload], uploadsBefore + 2);
        expect(repository.listCalls[TransferKind.download], downloadsBefore);

        // Download progress updates only the Downloads list.
        repository.setTasks(TransferKind.download, <TransferTask>[
          _downloadTask(bytesDone: 60, speed: 25),
        ]);
        source.emit(
          _event(
            seq: 3,
            category: 'download',
            eventType: 'progress',
            taskId: 'dl-1',
            isActive: true,
          ),
        );
        await tester.pump(kTransferEventRefreshWindow);
        await tester.pump();
        expect(
          repository.listCalls[TransferKind.download],
          downloadsBefore + 1,
        );
        expect(repository.listCalls[TransferKind.upload], uploadsBefore + 2);
        expect(_progressOf(tester, 'dl-1'), closeTo(0.6, 0.0001));

        // `folder` events (folder download tasks) also refresh downloads.
        repository.setTasks(TransferKind.download, <TransferTask>[
          _downloadTask(
            status: TransferStatus.completed,
            bytesDone: 100,
            speed: 0,
          ),
        ]);
        source.emit(
          _event(
            seq: 4,
            category: 'folder',
            eventType: 'completed',
            taskId: 'dl-1',
          ),
        );
        await tester.pump(kTransferEventRefreshWindow);
        await tester.pump();
        expect(
          repository.listCalls[TransferKind.download],
          downloadsBefore + 2,
        );
        expect(repository.listCalls[TransferKind.upload], uploadsBefore + 2);
        expect(
          find.descendant(of: _card('dl-1'), matching: find.text('已完成')),
          findsOneWidget,
        );
        // Both tasks are no longer running; the shared badge count reflects it.
        expect(harness.container.read(runningTransferCountProvider), 1);

        // transfer / account / backup / unknown categories are not wired yet.
        for (final String category in <String>[
          'transfer',
          'account',
          'backup',
          'cloud_dl',
          'share_sync',
          'unknown_future',
        ]) {
          source.emit(
            _event(
              seq: 10,
              category: category,
              eventType: 'progress',
              taskId: 'x',
            ),
          );
        }
        // A heartbeat injected straight into the fake source is ignored too.
        source.emit(
          const CoreEvent(
            seq: 11,
            category: 'core',
            eventType: 'heartbeat',
            taskId: '',
            isActive: false,
            payloadJson: '{}',
          ),
        );
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump();
        expect(
          repository.listCalls[TransferKind.download],
          downloadsBefore + 2,
        );
        expect(repository.listCalls[TransferKind.upload], uploadsBefore + 2);

        // The upload list already holds the event-updated snapshot even though
        // its tab was hidden during the refresh.
        await goTo(tester, harness, '/transfers/uploads');
        expect(_card('up-1'), findsOneWidget);
        expect(_progressOf(tester, 'up-1'), closeTo(0.8, 0.0001));
        expect(repository.listCalls[TransferKind.upload], uploadsBefore + 2);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'lagged immediately refreshes both lists, cancels a pending window, and resync does the same',
      (tester) async {
        final _EventTestTransfersRepository repository =
            _EventTestTransfersRepository(
              downloads: <TransferTask>[_downloadTask()],
              uploads: <TransferTask>[_uploadTask()],
            );
        final FakeCoreEventsSource source = FakeCoreEventsSource();
        addTearDown(source.dispose);
        await _pumpTransfers(tester, repository, source);
        final int downloadsBefore =
            repository.listCalls[TransferKind.download]!;
        final int uploadsBefore = repository.listCalls[TransferKind.upload]!;

        // Open a download-only refresh window first; lagged must cancel it.
        source.emit(
          _event(
            seq: 1,
            category: 'download',
            eventType: 'progress',
            taskId: 'dl-1',
            isActive: true,
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(repository.listCalls[TransferKind.download], downloadsBefore);

        repository.setTasks(TransferKind.download, <TransferTask>[
          _downloadTask(bytesDone: 70, speed: 20),
        ]);
        repository.setTasks(TransferKind.upload, <TransferTask>[
          _uploadTask(bytesDone: 70, speed: 20),
        ]);
        source.emit(
          const CoreEvent(
            seq: 0,
            category: 'core',
            eventType: 'lagged',
            taskId: '',
            isActive: false,
            payloadJson: '{"skipped":42}',
          ),
        );
        await tester.pump();
        await tester.pump();
        await tester.pump();
        // No 400ms wait: both kinds were refreshed by the lagged signal.
        expect(
          repository.listCalls[TransferKind.download],
          downloadsBefore + 1,
        );
        expect(repository.listCalls[TransferKind.upload], uploadsBefore + 1);
        expect(_progressOf(tester, 'dl-1'), closeTo(0.7, 0.0001));

        // The previously scheduled window was cancelled: advancing beyond it
        // must not produce a second refresh.
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump();
        expect(
          repository.listCalls[TransferKind.download],
          downloadsBefore + 1,
        );
        expect(repository.listCalls[TransferKind.upload], uploadsBefore + 1);

        // A reconnect resync signal refreshes both lists immediately as well.
        repository.setTasks(TransferKind.download, <TransferTask>[
          _downloadTask(bytesDone: 90, speed: 5),
        ]);
        repository.setTasks(TransferKind.upload, <TransferTask>[
          _uploadTask(bytesDone: 90, speed: 5),
        ]);
        source.emit(
          const CoreEvent(
            seq: 0,
            category: 'core',
            eventType: 'resync',
            taskId: '',
            isActive: false,
            payloadJson: '{}',
          ),
        );
        await tester.pump();
        await tester.pump();
        await tester.pump();
        expect(
          repository.listCalls[TransferKind.download],
          downloadsBefore + 2,
        );
        expect(repository.listCalls[TransferKind.upload], uploadsBefore + 2);
        expect(_progressOf(tester, 'dl-1'), closeTo(0.9, 0.0001));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'persistent silent-refresh failures keep the old list without error or skeleton, and a later event recovers',
      (tester) async {
        final _EventTestTransfersRepository repository =
            _EventTestTransfersRepository(
              downloads: <TransferTask>[_downloadTask()],
              uploads: <TransferTask>[_uploadTask()],
            );
        final FakeCoreEventsSource source = FakeCoreEventsSource();
        addTearDown(source.dispose);
        await _pumpTransfers(tester, repository, source);
        final int downloadsBefore =
            repository.listCalls[TransferKind.download]!;

        repository.listError = const CoreException(
          code: 'network_error',
          message: '网络暂时不可用',
          retryable: true,
        );
        for (int attempt = 1; attempt <= 2; attempt++) {
          source.emit(
            _event(
              seq: attempt,
              category: 'download',
              eventType: 'progress',
              taskId: 'dl-1',
              isActive: true,
            ),
          );
          await tester.pump(kTransferEventRefreshWindow);
          await tester.pump();
          await tester.pump();
          expect(
            repository.listCalls[TransferKind.download],
            downloadsBefore + attempt,
          );
          expect(_card('dl-1'), findsOneWidget);
          expect(_progressOf(tester, 'dl-1'), closeTo(0.2, 0.0001));
          expect(find.byType(SkeletonBox), findsNothing);
          expect(find.text('任务列表加载失败'), findsNothing);
          expect(find.textContaining('网络暂时不可用'), findsNothing);
        }

        // Clearing the failure lets the next event refresh normally.
        repository.listError = null;
        repository.setTasks(TransferKind.download, <TransferTask>[
          _downloadTask(bytesDone: 50, speed: 15),
        ]);
        source.emit(
          _event(
            seq: 5,
            category: 'download',
            eventType: 'progress',
            taskId: 'dl-1',
            isActive: true,
          ),
        );
        await tester.pump(kTransferEventRefreshWindow);
        await tester.pump();
        await tester.pumpAndSettle();
        expect(
          repository.listCalls[TransferKind.download],
          downloadsBefore + 3,
        );
        expect(_progressOf(tester, 'dl-1'), closeTo(0.5, 0.0001));
        expect(find.text('任务列表加载失败'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'initial load failure still shows the error state; events do not fetch until retry succeeds',
      (tester) async {
        final _EventTestTransfersRepository repository =
            _EventTestTransfersRepository(
                downloads: <TransferTask>[_downloadTask()],
                uploads: <TransferTask>[_uploadTask()],
              )
              ..listError = const CoreException(
                code: 'not_ready',
                message: '任务服务尚未就绪',
                retryable: true,
              );
        final FakeCoreEventsSource source = FakeCoreEventsSource();
        addTearDown(source.dispose);
        await _pumpTransfers(tester, repository, source);

        expect(find.text('任务列表加载失败'), findsOneWidget);
        expect(find.text('任务服务尚未就绪'), findsOneWidget);
        expect(_card('dl-1'), findsNothing);
        final int downloadsBefore =
            repository.listCalls[TransferKind.download]!;
        final int uploadsBefore = repository.listCalls[TransferKind.upload]!;

        // While the provider is in its initial error state there is no good
        // snapshot to silently refresh; events are ignored, not swallowed.
        source.emit(
          _event(
            seq: 1,
            category: 'download',
            eventType: 'progress',
            taskId: 'dl-1',
            isActive: true,
          ),
        );
        source.emit(
          const CoreEvent(
            seq: 0,
            category: 'core',
            eventType: 'lagged',
            taskId: '',
            isActive: false,
            payloadJson: '{"skipped":3}',
          ),
        );
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump();
        expect(repository.listCalls[TransferKind.download], downloadsBefore);
        expect(repository.listCalls[TransferKind.upload], uploadsBefore);
        expect(find.text('任务列表加载失败'), findsOneWidget);

        // The existing retry action performs a normal (visible) reload.
        repository.listError = null;
        await tester.tap(find.text('重试'));
        await tester.pumpAndSettle();
        expect(find.text('任务列表加载失败'), findsNothing);
        expect(_card('dl-1'), findsOneWidget);
        expect(_progressOf(tester, 'dl-1'), closeTo(0.2, 0.0001));
        expect(
          repository.listCalls[TransferKind.download],
          downloadsBefore + 1,
        );

        // Subsequent events work normally after the retry succeeded.
        repository.setTasks(TransferKind.download, <TransferTask>[
          _downloadTask(bytesDone: 65, speed: 12),
        ]);
        source.emit(
          _event(
            seq: 9,
            category: 'download',
            eventType: 'progress',
            taskId: 'dl-1',
            isActive: true,
          ),
        );
        await tester.pump(kTransferEventRefreshWindow);
        await tester.pump();
        await tester.pump();
        expect(_progressOf(tester, 'dl-1'), closeTo(0.65, 0.0001));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'a stale event refresh in flight cannot roll back the result of pause',
      (tester) async {
        final _EventTestTransfersRepository repository =
            _EventTestTransfersRepository(
              downloads: <TransferTask>[_downloadTask()],
              uploads: <TransferTask>[_uploadTask()],
            );
        final FakeCoreEventsSource source = FakeCoreEventsSource();
        addTearDown(source.dispose);
        await _pumpTransfers(tester, repository, source);
        final int downloadsBefore =
            repository.listCalls[TransferKind.download]!;

        // Trigger a silent refresh whose response is held; at request time it
        // returns the still-running snapshot (bytesDone 40).
        repository.setTasks(TransferKind.download, <TransferTask>[
          _downloadTask(bytesDone: 40, speed: 30),
        ]);
        final Completer<void> staleGate = Completer<void>();
        repository.listGate = staleGate;
        source.emit(
          _event(
            seq: 1,
            category: 'download',
            eventType: 'progress',
            taskId: 'dl-1',
            isActive: true,
          ),
        );
        await tester.pump(kTransferEventRefreshWindow);
        await tester.pump();
        expect(
          repository.listCalls[TransferKind.download],
          downloadsBefore + 1,
        );

        // User pauses while the stale refresh is pending. The action result
        // immediately shows paused.
        await tester.tap(
          find.byKey(const ValueKey<String>('task-action-dl-1')),
        );
        await tester.pump();
        await tester.pump();
        expect(
          find.descendant(of: _card('dl-1'), matching: find.text('已暂停')),
          findsOneWidget,
        );

        // The old list response (running @ 40%) now completes. It must be
        // discarded; the mutation completion also queues a fresh refresh that
        // sees Core's post-pause snapshot.
        repository.listGate = null;
        staleGate.complete();
        await tester.pump();
        await tester.pump();
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: _card('dl-1'), matching: find.text('已暂停')),
          findsOneWidget,
        );
        expect(find.text('进行中'), findsNothing);
        // One stale refresh + one post-mutation refresh.
        expect(
          repository.listCalls[TransferKind.download],
          downloadsBefore + 2,
        );
        expect(repository.operations, <String>['pause:download:dl-1']);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'an event arriving while pause is in flight is deferred until the action completes',
      (tester) async {
        final _EventTestTransfersRepository repository =
            _EventTestTransfersRepository(
              downloads: <TransferTask>[_downloadTask()],
              uploads: <TransferTask>[_uploadTask()],
            );
        final FakeCoreEventsSource source = FakeCoreEventsSource();
        addTearDown(source.dispose);
        await _pumpTransfers(tester, repository, source);
        final int downloadsBefore =
            repository.listCalls[TransferKind.download]!;

        final Completer<void> operationGate = Completer<void>();
        repository.operationGate = operationGate;
        // Start pause and leave it pending.
        await tester.tap(
          find.byKey(const ValueKey<String>('task-action-dl-1')),
        );
        await tester.pump();
        await tester.pump();
        expect(repository.operations, <String>['pause:download:dl-1']);
        expect(
          find.descendant(of: _card('dl-1'), matching: find.text('进行中')),
          findsOneWidget,
        );

        // An event opens a 400ms window while the action is still in flight.
        source.emit(
          _event(
            seq: 1,
            category: 'download',
            eventType: 'progress',
            taskId: 'dl-1',
            isActive: true,
          ),
        );
        await tester.pump(kTransferEventRefreshWindow);
        await tester.pump();
        expect(
          repository.listCalls[TransferKind.download],
          downloadsBefore,
          reason: 'event refresh must wait for the in-flight mutation',
        );

        // Completing the action applies paused, then flushes the queued
        // event refresh against the post-action snapshot.
        repository.operationGate = null;
        operationGate.complete();
        await tester.pump();
        await tester.pump();
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: _card('dl-1'), matching: find.text('已暂停')),
          findsOneWidget,
        );
        expect(
          repository.listCalls[TransferKind.download],
          downloadsBefore + 1,
        );
        expect(repository.operations, <String>['pause:download:dl-1']);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'event subscription is shared by both kinds and cancelled when the app is disposed',
      (tester) async {
        final _EventTestTransfersRepository repository =
            _EventTestTransfersRepository(
              downloads: <TransferTask>[_downloadTask()],
              uploads: <TransferTask>[_uploadTask()],
            );
        final FakeCoreEventsSource source = FakeCoreEventsSource();
        addTearDown(source.dispose);
        await _pumpTransfers(tester, repository, source);

        // Both transfer controllers are active (page + running-count badge),
        // yet only one upstream subscription exists.
        expect(source.watchCalls, 1);
        expect(source.isSubscribed, isTrue);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(source.isSubscribed, isFalse);
        expect(source.cancelCalls, 1);
        expect(source.watchCalls, 1);

        final int downloadsBefore =
            repository.listCalls[TransferKind.download]!;
        final int uploadsBefore = repository.listCalls[TransferKind.upload]!;
        source.emit(
          _event(
            seq: 1,
            category: 'download',
            eventType: 'progress',
            taskId: 'dl-1',
            isActive: true,
          ),
        );
        await tester.pump(const Duration(milliseconds: 800));
        await tester.pump();
        expect(repository.listCalls[TransferKind.download], downloadsBefore);
        expect(repository.listCalls[TransferKind.upload], uploadsBefore);
        expect(source.watchCalls, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'only providers that are actively listened to subscribe and refresh',
      (tester) async {
        final _EventTestTransfersRepository repository =
            _EventTestTransfersRepository(
              downloads: <TransferTask>[_downloadTask()],
              uploads: <TransferTask>[_uploadTask()],
            );
        final FakeCoreEventsSource source = FakeCoreEventsSource();
        addTearDown(source.dispose);
        final ProviderContainer container = ProviderContainer(
          overrides: [
            transfersRepositoryProvider.overrideWithValue(repository),
            coreEventsSourceProvider.overrideWithValue(source),
          ],
        );
        addTearDown(container.dispose);

        // Only downloads are listened to.
        final ProviderSubscription<AsyncValue<List<TransferTask>>>
        downloadSubscription = container.listen(
          transferListProvider(TransferKind.download),
          (
            AsyncValue<List<TransferTask>>? previous,
            AsyncValue<List<TransferTask>> next,
          ) {},
        );
        await tester.pump();
        await tester.pump();
        expect(repository.listCalls[TransferKind.download], 1);
        expect(repository.listCalls[TransferKind.upload], 0);
        expect(source.isSubscribed, isTrue);

        // Upload events must not cause upload fetches while that kind has no
        // active listener; downloads ignore them as well.
        source.emit(
          _event(
            seq: 1,
            category: 'upload',
            eventType: 'progress',
            taskId: 'up-1',
            isActive: true,
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        expect(repository.listCalls[TransferKind.upload], 0);
        expect(repository.listCalls[TransferKind.download], 1);

        // Download events refresh the active downloads list once.
        repository.setTasks(TransferKind.download, <TransferTask>[
          _downloadTask(bytesDone: 85, speed: 20),
        ]);
        source.emit(
          _event(
            seq: 2,
            category: 'download',
            eventType: 'progress',
            taskId: 'dl-1',
            isActive: true,
          ),
        );
        await tester.pump(kTransferEventRefreshWindow);
        await tester.pump();
        expect(repository.listCalls[TransferKind.download], 2);
        expect(repository.listCalls[TransferKind.upload], 0);
        expect(
          container
              .read(transferListProvider(TransferKind.download))
              .value!
              .single
              .bytesDone,
          85,
        );

        // Now activate uploads as well; both kinds refresh their own events.
        final ProviderSubscription<AsyncValue<List<TransferTask>>>
        uploadSubscription = container.listen(
          transferListProvider(TransferKind.upload),
          (
            AsyncValue<List<TransferTask>>? previous,
            AsyncValue<List<TransferTask>> next,
          ) {},
        );
        await tester.pump();
        await tester.pump();
        expect(repository.listCalls[TransferKind.upload], 1);
        expect(source.watchCalls, 1, reason: 'still one shared upstream');

        repository.setTasks(TransferKind.upload, <TransferTask>[
          _uploadTask(bytesDone: 75, speed: 18),
        ]);
        source.emit(
          _event(
            seq: 3,
            category: 'upload',
            eventType: 'progress',
            taskId: 'up-1',
            isActive: true,
          ),
        );
        await tester.pump(kTransferEventRefreshWindow);
        await tester.pump();
        expect(repository.listCalls[TransferKind.upload], 2);
        expect(repository.listCalls[TransferKind.download], 2);

        // Removing all listeners auto-disposes both kinds and the shared feed.
        downloadSubscription.close();
        uploadSubscription.close();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(source.isSubscribed, isFalse);
        expect(source.cancelCalls, 1);

        source.emit(
          _event(
            seq: 4,
            category: 'download',
            eventType: 'progress',
            taskId: 'dl-1',
            isActive: true,
          ),
        );
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump();
        expect(repository.listCalls[TransferKind.download], 2);
        expect(repository.listCalls[TransferKind.upload], 2);
        expect(source.watchCalls, 1);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
