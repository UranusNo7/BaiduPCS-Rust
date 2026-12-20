import 'dart:async';

import 'package:baidupcs_app/core/desktop/taskbar_progress.dart';
import 'package:baidupcs_app/core/desktop/taskbar_progress_bridge.dart';
import 'package:baidupcs_app/data/fake_backend.dart';
import 'package:baidupcs_app/data/fake_repositories.dart';
import 'package:baidupcs_app/data/fake_transfer_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/features/auth/auth_controller.dart';
import 'package:baidupcs_app/features/auth/login_page.dart';
import 'package:baidupcs_app/features/files/files_page.dart';
import 'package:baidupcs_app/features/transfers/transfer_jobs_controller.dart';
import 'package:baidupcs_app/features/transfers/transfers_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

class _RecordingTaskbarService implements TaskbarProgressService {
  final List<TaskbarProgress> calls = <TaskbarProgress>[];
  Object? error;

  @override
  Future<void> setProgress(TaskbarProgress progress) async {
    calls.add(progress);
    final Object? failure = error;
    if (failure != null) throw failure;
  }
}

/// Fake-backend transfer repository with scripted list snapshots; used only to
/// feed deterministic downloads/uploads to the taskbar bridge.
class _ScriptedTransfersRepository extends FakeTransfersRepository {
  _ScriptedTransfersRepository(
    super.backend, {
    List<TransferTask> downloads = const <TransferTask>[],
    List<TransferTask> uploads = const <TransferTask>[],
  }) : _downloads = List<TransferTask>.of(downloads),
       _uploads = List<TransferTask>.of(uploads);

  List<TransferTask> _downloads;
  List<TransferTask> _uploads;
  int listCalls = 0;

  void setLists({List<TransferTask>? downloads, List<TransferTask>? uploads}) {
    if (downloads != null) _downloads = List<TransferTask>.of(downloads);
    if (uploads != null) _uploads = List<TransferTask>.of(uploads);
  }

  @override
  Future<List<TransferTask>> list(TransferKind kind) async {
    listCalls++;
    return List<TransferTask>.unmodifiable(
      kind == TransferKind.download ? _downloads : _uploads,
    );
  }
}

TransferTask _task({
  required String id,
  TransferKind kind = TransferKind.download,
  required TransferStatus status,
  int done = 0,
  int total = 0,
}) {
  return TransferTask(
    id: id,
    name: '$id.bin',
    kind: kind,
    status: status,
    bytesDone: done,
    bytesTotal: total,
    speedBytesPerSecond: status == TransferStatus.running ? 2048 : 0,
    location: '/',
  );
}

TransferJob _job({
  required String id,
  required TransferJobStatus status,
  required int transferred,
  required int total,
}) {
  return TransferJob(
    id: id,
    shareUrl: 'https://example.invalid/s/$id',
    savePath: '/转存',
    status: status,
    rawStatus: status.wireValue,
    transferredCount: transferred,
    totalCount: total,
  );
}

/// Pumps frames and flushes the bridge's async controller chain.
Future<void> _drain(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 20));
  await tester.pumpAndSettle();
}

List<double> _normalValues(_RecordingTaskbarService service) => <double>[
  for (final TaskbarProgress progress in service.calls)
    if (progress.isNormal) progress.value,
];

void main() {
  testWidgets(
    'publishes weighted progress from downloads+uploads, de-dupes rebuilds and clears when all work ends',
    (tester) async {
      final _RecordingTaskbarService service = _RecordingTaskbarService();
      final TaskbarProgressController taskbar = TaskbarProgressController(
        platformService: service,
      );
      addTearDown(() {
        unawaited(taskbar.dispose());
      });
      final _ScriptedTransfersRepository transfers =
          _ScriptedTransfersRepository(
            FakeBackend(latency: Duration.zero),
            downloads: <TransferTask>[
              _task(
                id: 'dl-running',
                status: TransferStatus.running,
                done: 25,
                total: 100,
              ),
            ],
            uploads: <TransferTask>[
              _task(
                id: 'up-running',
                kind: TransferKind.upload,
                status: TransferStatus.running,
                done: 25,
                total: 100,
              ),
            ],
          );
      final FakeTransferRepository jobs = FakeTransferRepository(
        initialJobs: const <TransferJob>[],
        latency: Duration.zero,
      );
      final List<Override> overrides = <Override>[
        taskbarProgressControllerProvider.overrideWithValue(taskbar),
        demoDataEnabledProvider.overrideWithValue(false),
        transfersRepositoryProvider.overrideWithValue(transfers),
        transferRepositoryProvider.overrideWithValue(jobs),
      ];
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        overrides: overrides,
      );
      await _drain(tester);

      // (25 + 25) / (100 + 100) = 0.25.
      expect(_normalValues(service), <double>[0.25]);
      expect(service.calls.last, TaskbarProgress.normal(0.25));

      // Rebuilding/rebrowsing with unchanged lists must not re-send the value.
      final int callsBefore = service.calls.length;
      await goTo(tester, harness, '/settings');
      await _drain(tester);
      await goTo(tester, harness, '/files');
      await _drain(tester);
      expect(service.calls.length, callsBefore);

      // All tasks finish/fail: the overlay is cleared.
      transfers.setLists(
        downloads: <TransferTask>[
          _task(
            id: 'dl-running',
            status: TransferStatus.completed,
            done: 100,
            total: 100,
          ),
          _task(
            id: 'dl-failed',
            status: TransferStatus.failed,
            done: 10,
            total: 100,
          ),
        ],
        uploads: <TransferTask>[
          _task(
            id: 'up-running',
            kind: TransferKind.upload,
            status: TransferStatus.paused,
            done: 50,
            total: 100,
          ),
          _task(
            id: 'up-queued',
            kind: TransferKind.upload,
            status: TransferStatus.queued,
            total: 100,
          ),
        ],
      );
      harness.container.invalidate(transferListProvider(TransferKind.download));
      harness.container.invalidate(transferListProvider(TransferKind.upload));
      await _drain(tester);
      expect(service.calls.last, const TaskbarProgress.hidden());

      // New work starts again: progress reappears.
      transfers.setLists(
        downloads: <TransferTask>[
          _task(
            id: 'dl-running',
            status: TransferStatus.running,
            done: 50,
            total: 100,
          ),
        ],
        uploads: <TransferTask>[
          _task(
            id: 'up-running',
            kind: TransferKind.upload,
            status: TransferStatus.running,
            done: 10,
            total: 100,
          ),
        ],
      );
      harness.container.invalidate(transferListProvider(TransferKind.download));
      harness.container.invalidate(transferListProvider(TransferKind.upload));
      await _drain(tester);
      expect(service.calls.last, TaskbarProgress.normal(0.3));
      expect(_normalValues(service), <double>[0.25, 0.3]);
      await taskbar.dispose();
      await tester.pump();
    },
  );

  testWidgets(
    'transfer jobs drive progress only while no download/upload is running',
    (tester) async {
      final _RecordingTaskbarService service = _RecordingTaskbarService();
      final TaskbarProgressController taskbar = TaskbarProgressController(
        platformService: service,
      );
      addTearDown(() {
        unawaited(taskbar.dispose());
      });
      final _ScriptedTransfersRepository transfers =
          _ScriptedTransfersRepository(
            FakeBackend(latency: Duration.zero),
            downloads: <TransferTask>[
              _task(
                id: 'dl-paused',
                status: TransferStatus.paused,
                done: 60,
                total: 100,
              ),
            ],
            uploads: <TransferTask>[
              _task(
                id: 'up-done',
                kind: TransferKind.upload,
                status: TransferStatus.completed,
                done: 100,
                total: 100,
              ),
            ],
          );
      final FakeTransferRepository jobs = FakeTransferRepository(
        initialJobs: <TransferJob>[
          _job(
            id: 'job-a',
            status: TransferJobStatus.transferring,
            transferred: 3,
            total: 10,
          ),
        ],
        latency: Duration.zero,
      );
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        overrides: <Override>[
          taskbarProgressControllerProvider.overrideWithValue(taskbar),
          demoDataEnabledProvider.overrideWithValue(false),
          transfersRepositoryProvider.overrideWithValue(transfers),
          transferRepositoryProvider.overrideWithValue(jobs),
        ],
      );
      await _drain(tester);
      expect(service.calls.last, TaskbarProgress.normal(0.3));

      // Job progress changes and the jobs provider is invalidated.
      jobs.replaceJobs(<TransferJob>[
        _job(
          id: 'job-a',
          status: TransferJobStatus.downloading,
          transferred: 5,
          total: 10,
        ),
      ]);
      harness.container.invalidate(transferJobsProvider);
      await _drain(tester);
      expect(service.calls.last, TaskbarProgress.normal(0.5));

      // A running download now takes precedence over the active job.
      transfers.setLists(
        downloads: <TransferTask>[
          _task(
            id: 'dl-running',
            status: TransferStatus.running,
            done: 1,
            total: 4,
          ),
        ],
      );
      harness.container.invalidate(transferListProvider(TransferKind.download));
      await _drain(tester);
      expect(service.calls.last, TaskbarProgress.normal(0.25));
      await taskbar.dispose();
      await tester.pump();
    },
  );

  testWidgets('demo/offline fallback only ever clears the overlay', (
    tester,
  ) async {
    final _RecordingTaskbarService service = _RecordingTaskbarService();
    final TaskbarProgressController taskbar = TaskbarProgressController(
      platformService: service,
    );
    addTearDown(() {
      unawaited(taskbar.dispose());
    });
    final _ScriptedTransfersRepository transfers = _ScriptedTransfersRepository(
      FakeBackend(latency: Duration.zero),
      downloads: <TransferTask>[
        _task(
          id: 'fake-running',
          status: TransferStatus.running,
          done: 10,
          total: 100,
        ),
      ],
      uploads: <TransferTask>[
        _task(
          id: 'fake-upload',
          kind: TransferKind.upload,
          status: TransferStatus.running,
          done: 90,
          total: 100,
        ),
      ],
    );
    // demoDataEnabledProvider stays at its default (true): this is what the
    // app uses when the real Core could not start and the fake data layer is
    // active.
    await pumpTestApp(
      tester,
      size: const Size(1440, 900),
      overrides: <Override>[
        taskbarProgressControllerProvider.overrideWithValue(taskbar),
        transfersRepositoryProvider.overrideWithValue(transfers),
      ],
    );
    await _drain(tester);

    expect(service.calls.toSet(), <TaskbarProgress>{
      const TaskbarProgress.hidden(),
    });
    expect(service.calls.last, const TaskbarProgress.hidden());
    expect(_normalValues(service), isEmpty);
    await taskbar.dispose();
    await tester.pump();
  });

  testWidgets('logout unmounts the shell and clears the taskbar overlay', (
    tester,
  ) async {
    final _RecordingTaskbarService service = _RecordingTaskbarService();
    final TaskbarProgressController taskbar = TaskbarProgressController(
      platformService: service,
    );
    addTearDown(() {
      unawaited(taskbar.dispose());
    });
    final _ScriptedTransfersRepository transfers = _ScriptedTransfersRepository(
      FakeBackend(latency: Duration.zero),
      downloads: <TransferTask>[
        _task(
          id: 'dl-running',
          status: TransferStatus.running,
          done: 50,
          total: 100,
        ),
      ],
    );
    final FakeTransferRepository jobs = FakeTransferRepository(
      initialJobs: const <TransferJob>[],
      latency: Duration.zero,
    );
    final AppHarness harness = await pumpTestApp(
      tester,
      size: const Size(1440, 900),
      overrides: <Override>[
        taskbarProgressControllerProvider.overrideWithValue(taskbar),
        demoDataEnabledProvider.overrideWithValue(false),
        transfersRepositoryProvider.overrideWithValue(transfers),
        transferRepositoryProvider.overrideWithValue(jobs),
      ],
    );
    await _drain(tester);
    expect(service.calls.last, TaskbarProgress.normal(0.5));
    expect(find.byType(FilesPage), findsOneWidget);

    await harness.container.read(authControllerProvider.notifier).logout();
    await tester.pumpAndSettle();

    // The authenticated shell is gone, the login page is shown and the bridge
    // disposed → hidden overlay was sent.
    expect(find.byType(FilesPage), findsNothing);
    expect(find.byType(LoginPage), findsOneWidget);
    expect(service.calls.last, const TaskbarProgress.hidden());

    // No further taskbar updates are emitted after logout.
    final int callsAfterLogout = service.calls.length;
    transfers.setLists(
      downloads: <TransferTask>[
        _task(
          id: 'dl-running',
          status: TransferStatus.running,
          done: 90,
          total: 100,
        ),
      ],
    );
    await _drain(tester);
    expect(service.calls.length, callsAfterLogout);
    await taskbar.dispose();
    await tester.pump();
  });

  testWidgets(
    'platform failures do not break the shell and recovery resumes updates',
    (tester) async {
      final _RecordingTaskbarService service = _RecordingTaskbarService()
        ..error = StateError('taskbar unavailable');
      final TaskbarProgressController taskbar = TaskbarProgressController(
        platformService: service,
        onLog: (String _) {},
      );
      addTearDown(() {
        unawaited(taskbar.dispose());
      });
      final _ScriptedTransfersRepository transfers =
          _ScriptedTransfersRepository(
            FakeBackend(latency: Duration.zero),
            downloads: <TransferTask>[
              _task(
                id: 'dl-running',
                status: TransferStatus.running,
                done: 20,
                total: 100,
              ),
            ],
          );
      final FakeTransferRepository jobs = FakeTransferRepository(
        initialJobs: const <TransferJob>[],
        latency: Duration.zero,
      );
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        overrides: <Override>[
          taskbarProgressControllerProvider.overrideWithValue(taskbar),
          demoDataEnabledProvider.overrideWithValue(false),
          transfersRepositoryProvider.overrideWithValue(transfers),
          transferRepositoryProvider.overrideWithValue(jobs),
        ],
      );
      await _drain(tester);
      expect(service.calls.last, TaskbarProgress.normal(0.2));
      expect(tester.takeException(), isNull);

      service.error = null;
      transfers.setLists(
        downloads: <TransferTask>[
          _task(
            id: 'dl-running',
            status: TransferStatus.running,
            done: 80,
            total: 100,
          ),
        ],
      );
      harness.container.invalidate(transferListProvider(TransferKind.download));
      await _drain(tester);
      expect(service.calls.last, TaskbarProgress.normal(0.8));
      expect(tester.takeException(), isNull);
      await taskbar.dispose();
      await tester.pump();
    },
  );
}
