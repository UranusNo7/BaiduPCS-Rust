import 'dart:async';

import 'package:baidupcs_app/core/desktop/desktop_platform.dart';
import 'package:baidupcs_app/core/desktop/desktop_shell_controller.dart';
import 'package:baidupcs_app/core/desktop/taskbar_progress.dart';
import 'package:baidupcs_app/core/desktop/window_state.dart';
import 'package:baidupcs_app/core/desktop/windows_taskbar_progress.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/fake_desktop_platform.dart';

TransferTask _task({
  String id = 't',
  TransferKind kind = TransferKind.download,
  TransferStatus status = TransferStatus.running,
  int done = 0,
  int total = 100,
}) {
  return TransferTask(
    id: id,
    name: '$id.bin',
    kind: kind,
    status: status,
    bytesDone: done,
    bytesTotal: total,
    speedBytesPerSecond: status == TransferStatus.running ? 1024 : 0,
    location: '/',
  );
}

TransferJob _job({
  String id = 'j',
  TransferJobStatus status = TransferJobStatus.transferring,
  int transferred = 0,
  int total = 0,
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

class _RecordingTaskbarService implements TaskbarProgressService {
  final List<TaskbarProgress> calls = <TaskbarProgress>[];
  Object? error;
  Completer<void>? gate;

  @override
  Future<void> setProgress(TaskbarProgress progress) async {
    calls.add(progress);
    final Completer<void>? pending = gate;
    if (pending != null) await pending.future;
    final Object? failure = error;
    if (failure != null) throw failure;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TaskbarProgress value', () {
    test(
      'platform payloads: hidden -1, normal clamped 0..1, indeterminate >1',
      () {
        const TaskbarProgress hidden = TaskbarProgress.hidden();
        expect(hidden.kind, TaskbarProgressKind.hidden);
        expect(hidden.value, -1);
        expect(hidden.isHidden, isTrue);

        final TaskbarProgress normal = TaskbarProgress.normal(0.42);
        expect(normal.kind, TaskbarProgressKind.normal);
        expect(normal.value, 0.42);
        expect(normal.isNormal, isTrue);

        expect(TaskbarProgress.normal(-3).value, 0);
        expect(TaskbarProgress.normal(2.5).value, 1);
        expect(TaskbarProgress.normal(double.nan).value, 0);
        expect(TaskbarProgress.normal(double.infinity).value, 0);

        const TaskbarProgress indeterminate = TaskbarProgress.indeterminate();
        expect(indeterminate.kind, TaskbarProgressKind.indeterminate);
        expect(indeterminate.value, greaterThan(1));
        expect(indeterminate.value, 2);
        expect(indeterminate.isIndeterminate, isTrue);

        expect(TaskbarProgress.normal(0.5), TaskbarProgress.normal(0.5));
        expect(
          TaskbarProgress.normal(0.5).hashCode,
          TaskbarProgress.normal(0.5).hashCode,
        );
        expect(TaskbarProgress.normal(0.5), isNot(hidden));
        expect(TaskbarProgress.normal(1).value, lessThanOrEqualTo(1));
      },
    );
  });

  group('computeTaskbarProgress — downloads/uploads', () {
    test('no tasks or no running tasks clears the overlay (hidden)', () {
      expect(
        computeTaskbarProgress(const <TransferTask>[], const <TransferTask>[]),
        const TaskbarProgress.hidden(),
      );
      final TaskbarProgress pausedQueued = computeTaskbarProgress(
        <TransferTask>[
          _task(id: 'paused', status: TransferStatus.paused, done: 50),
          _task(id: 'queued', status: TransferStatus.queued),
          _task(id: 'done', status: TransferStatus.completed, done: 100),
          _task(id: 'failed', status: TransferStatus.failed, done: 10),
        ],
        <TransferTask>[
          _task(
            id: 'up-paused',
            kind: TransferKind.upload,
            status: TransferStatus.paused,
            done: 20,
          ),
        ],
      );
      expect(pausedQueued, const TaskbarProgress.hidden());
    });

    test('single running download reports done/total', () {
      final TaskbarProgress progress = computeTaskbarProgress(<TransferTask>[
        _task(done: 25, total: 100),
      ], const <TransferTask>[]);
      expect(progress.kind, TaskbarProgressKind.normal);
      expect(progress.value, 0.25);
    });

    test('multiple tasks are weighted by bytes, not averaged', () {
      // 100/200 (50%) of a small file + 100/800 (12.5%) of a large file:
      // weighted = 200/1000 = 0.2, unweighted average would be 0.3125.
      final TaskbarProgress progress = computeTaskbarProgress(<TransferTask>[
        _task(id: 'small', done: 100, total: 200),
        _task(id: 'large', done: 100, total: 800),
      ], const <TransferTask>[]);
      expect(progress.value, closeTo(0.2, 1e-12));
    });

    test('downloads and uploads are summed together', () {
      final TaskbarProgress progress = computeTaskbarProgress(
        <TransferTask>[_task(id: 'dl', done: 30, total: 100)],
        <TransferTask>[
          _task(id: 'up', kind: TransferKind.upload, done: 70, total: 300),
        ],
      );
      expect(progress.value, closeTo(0.25, 1e-12));
    });

    test('paused/queued/completed/failed tasks do not dilute running work', () {
      final TaskbarProgress progress = computeTaskbarProgress(
        <TransferTask>[
          _task(id: 'running', done: 10, total: 100),
          _task(
            id: 'paused',
            status: TransferStatus.paused,
            done: 90,
            total: 100,
          ),
          _task(id: 'queued', status: TransferStatus.queued, total: 100),
          _task(id: 'completed', status: TransferStatus.completed, done: 100),
          _task(id: 'failed', status: TransferStatus.failed, done: 80),
        ],
        <TransferTask>[
          _task(
            id: 'up-running',
            kind: TransferKind.upload,
            done: 20,
            total: 100,
          ),
        ],
      );
      // Only the two running tasks: 30/200.
      expect(progress.value, closeTo(0.15, 1e-12));
    });

    test('ratio is clamped to 0..1 and negative done counts as zero', () {
      expect(
        computeTaskbarProgress(<TransferTask>[
          _task(done: 150, total: 100),
        ], const <TransferTask>[]).value,
        1,
      );
      expect(
        computeTaskbarProgress(<TransferTask>[
          _task(id: 'negative', done: -20, total: 100),
        ], const <TransferTask>[]).value,
        0,
      );
      // An over-complete task can push a partially-done one to the 1.0 cap.
      expect(
        computeTaskbarProgress(<TransferTask>[
          _task(id: 'over', done: 300, total: 100),
          _task(id: 'partial', done: 50, total: 100),
        ], const <TransferTask>[]).value,
        1,
      );
      expect(
        computeTaskbarProgress(<TransferTask>[
          _task(done: 100, total: 100),
        ], const <TransferTask>[]).value,
        1,
      );
    });

    test('running task with unknown/zero total becomes indeterminate', () {
      expect(
        computeTaskbarProgress(<TransferTask>[
          _task(total: 0, done: 0),
        ], const <TransferTask>[]),
        const TaskbarProgress.indeterminate(),
      );
      expect(
        computeTaskbarProgress(<TransferTask>[
          _task(id: 'known', done: 50, total: 100),
          _task(id: 'unknown', total: 0),
        ], const <TransferTask>[]),
        const TaskbarProgress.indeterminate(),
      );
      expect(
        computeTaskbarProgress(<TransferTask>[
          _task(total: -5),
        ], const <TransferTask>[]),
        const TaskbarProgress.indeterminate(),
      );
      final TaskbarProgress uploadUnknown = computeTaskbarProgress(
        const <TransferTask>[],
        <TransferTask>[
          _task(id: 'up-unknown', kind: TransferKind.upload, total: 0),
        ],
      );
      expect(uploadUnknown, const TaskbarProgress.indeterminate());
    });

    test('unknown total on a non-running task is ignored', () {
      final TaskbarProgress progress = computeTaskbarProgress(<TransferTask>[
        _task(id: 'running', done: 20, total: 40),
        _task(id: 'queued', status: TransferStatus.queued, total: 0),
      ], const <TransferTask>[]);
      expect(progress.value, 0.5);
    });
  });

  group('computeTaskbarProgress — transfer jobs', () {
    test(
      'active jobs without any running transfer use file-count progress',
      () {
        final TaskbarProgress progress = computeTaskbarProgress(
          const <TransferTask>[],
          const <TransferTask>[],
          transferJobs: <TransferJob>[_job(transferred: 3, total: 10)],
        );
        expect(progress.kind, TaskbarProgressKind.normal);
        expect(progress.value, closeTo(0.3, 1e-12));
      },
    );

    test('multiple active jobs are weighted by total file count', () {
      // 1/2 (50%) of a 2-file job + 2/100 (2%) of a 100-file job →
      // 3/102, not the unweighted average of 26%.
      final TaskbarProgress progress = computeTaskbarProgress(
        const <TransferTask>[],
        const <TransferTask>[],
        transferJobs: <TransferJob>[
          _job(id: 'small', transferred: 1, total: 2),
          _job(
            id: 'large',
            status: TransferJobStatus.downloading,
            transferred: 2,
            total: 100,
          ),
        ],
      );
      expect(progress.value, closeTo(3 / 102, 1e-12));
    });

    test('all active job phases count; terminal jobs are ignored', () {
      for (final TransferJobStatus status in <TransferJobStatus>[
        TransferJobStatus.queued,
        TransferJobStatus.checkingShare,
        TransferJobStatus.transferring,
        TransferJobStatus.downloading,
        TransferJobStatus.cleaning,
      ]) {
        expect(
          computeTaskbarProgress(
            const <TransferTask>[],
            const <TransferTask>[],
            transferJobs: <TransferJob>[
              _job(id: status.name, status: status, transferred: 1, total: 4),
            ],
          ).value,
          0.25,
          reason: 'status ${status.wireValue} should be active',
        );
      }
      expect(
        computeTaskbarProgress(
          const <TransferTask>[],
          const <TransferTask>[],
          transferJobs: <TransferJob>[
            _job(status: TransferJobStatus.completed, transferred: 4, total: 4),
            _job(
              id: 'transferred',
              status: TransferJobStatus.transferred,
              transferred: 4,
              total: 4,
            ),
            _job(
              id: 'transfer-failed',
              status: TransferJobStatus.transferFailed,
              transferred: 1,
              total: 4,
            ),
            _job(
              id: 'download-failed',
              status: TransferJobStatus.downloadFailed,
              transferred: 1,
              total: 4,
            ),
          ],
        ),
        const TaskbarProgress.hidden(),
      );
    });

    test('active job with unknown total is indeterminate', () {
      expect(
        computeTaskbarProgress(
          const <TransferTask>[],
          const <TransferTask>[],
          transferJobs: <TransferJob>[_job(transferred: 0, total: 0)],
        ),
        const TaskbarProgress.indeterminate(),
      );
      expect(
        computeTaskbarProgress(
          const <TransferTask>[],
          const <TransferTask>[],
          transferJobs: <TransferJob>[
            _job(id: 'known', transferred: 1, total: 2),
            _job(id: 'unknown', transferred: 0, total: 0),
          ],
        ),
        const TaskbarProgress.indeterminate(),
      );
    });

    test('job progress is clamped to 1 and negative counts count as zero', () {
      expect(
        computeTaskbarProgress(
          const <TransferTask>[],
          const <TransferTask>[],
          transferJobs: <TransferJob>[_job(transferred: 15, total: 10)],
        ).value,
        1,
      );
      expect(
        computeTaskbarProgress(
          const <TransferTask>[],
          const <TransferTask>[],
          transferJobs: <TransferJob>[_job(transferred: -3, total: 10)],
        ).value,
        0,
      );
    });

    test('running download/upload tasks take precedence over transfer jobs', () {
      final TaskbarProgress withRunning = computeTaskbarProgress(
        <TransferTask>[_task(done: 1, total: 4)],
        const <TransferTask>[],
        transferJobs: <TransferJob>[_job(transferred: 9, total: 10)],
      );
      expect(withRunning.value, 0.25);

      // Unknown byte total still wins (indeterminate) rather than falling back.
      expect(
        computeTaskbarProgress(
          <TransferTask>[_task(total: 0)],
          const <TransferTask>[],
          transferJobs: <TransferJob>[_job(transferred: 9, total: 10)],
        ),
        const TaskbarProgress.indeterminate(),
      );

      // Paused transfer tasks are not "running", so an active job shows.
      final TaskbarProgress onlyPausedTask = computeTaskbarProgress(
        <TransferTask>[_task(status: TransferStatus.paused, total: 100)],
        const <TransferTask>[],
        transferJobs: <TransferJob>[_job(transferred: 3, total: 10)],
      );
      expect(onlyPausedTask.value, closeTo(0.3, 1e-12));
    });
  });

  group('TaskbarProgressController', () {
    test('forwards only changed values and clears on demand', () async {
      final _RecordingTaskbarService service = _RecordingTaskbarService();
      final TaskbarProgressController controller = TaskbarProgressController(
        platformService: service,
      );

      await controller.update(const TaskbarProgress.hidden());
      await controller.update(const TaskbarProgress.hidden());
      await controller.update(TaskbarProgress.normal(0.25));
      await controller.update(TaskbarProgress.normal(0.25));
      await controller.update(TaskbarProgress.normal(0.5));
      await controller.update(const TaskbarProgress.indeterminate());
      await controller.update(const TaskbarProgress.indeterminate());

      expect(service.calls, <TaskbarProgress>[
        const TaskbarProgress.hidden(),
        TaskbarProgress.normal(0.25),
        TaskbarProgress.normal(0.5),
        const TaskbarProgress.indeterminate(),
      ]);
      expect(controller.lastRequested, const TaskbarProgress.indeterminate());

      await controller.clear();
      await controller.clear();
      expect(service.calls.last, const TaskbarProgress.hidden());
      expect(service.calls.length, 5);

      await controller.update(TaskbarProgress.normal(0.75));
      expect(service.calls.length, 6);
      expect(service.calls.last.value, 0.75);
      await controller.dispose();
    });

    test(
      'serialises updates so an older async call never lands last',
      () async {
        final _RecordingTaskbarService service = _RecordingTaskbarService();
        service.gate = Completer<void>();
        final TaskbarProgressController controller = TaskbarProgressController(
          platformService: service,
        );

        final Future<void> first = controller.update(
          TaskbarProgress.normal(0.1),
        );
        final Future<void> second = controller.update(
          TaskbarProgress.normal(0.2),
        );
        final Future<void> third = controller.update(
          TaskbarProgress.normal(0.1),
        );
        await pumpDesktopEvents();
        // Only the first platform call started; the others wait behind it.
        expect(service.calls, <TaskbarProgress>[TaskbarProgress.normal(0.1)]);

        service.gate!.complete();
        await Future.wait(<Future<void>>[first, second, third]);
        expect(service.calls, <TaskbarProgress>[
          TaskbarProgress.normal(0.1),
          TaskbarProgress.normal(0.2),
          TaskbarProgress.normal(0.1),
        ]);
        await controller.dispose();
      },
    );

    test(
      'platform failures are swallowed and logged once until recovery',
      () async {
        final _RecordingTaskbarService service = _RecordingTaskbarService();
        final List<String> logs = <String>[];
        final TaskbarProgressController controller = TaskbarProgressController(
          platformService: service,
          onLog: logs.add,
        );
        service.error = StateError('taskbar API unavailable');

        await controller.update(TaskbarProgress.normal(0.1));
        expect(service.calls.length, 1);
        expect(logs.length, 1);
        expect(logs.single, contains('taskbar API unavailable'));

        // Still failing: no crash and no repeated log spam.
        await controller.update(TaskbarProgress.normal(0.2));
        expect(service.calls.length, 2);
        expect(logs.length, 1);

        // Recovery clears the latch; a later failure is logged once again.
        service.error = null;
        await controller.update(TaskbarProgress.normal(0.3));
        service.error = StateError('second failure');
        await controller.update(TaskbarProgress.normal(0.4));
        expect(service.calls.length, 4);
        expect(logs.length, 2);
        expect(logs.last, contains('second failure'));
        await controller.dispose();
        expect(logs.length, 2);
      },
    );

    test(
      'dispose clears a visible overlay once and ignores later updates',
      () async {
        final _RecordingTaskbarService service = _RecordingTaskbarService();
        final TaskbarProgressController controller = TaskbarProgressController(
          platformService: service,
        );

        await controller.update(TaskbarProgress.normal(0.4));
        await controller.dispose();
        expect(service.calls, <TaskbarProgress>[
          TaskbarProgress.normal(0.4),
          const TaskbarProgress.hidden(),
        ]);
        expect(controller.isDisposed, isTrue);
        expect(controller.lastRequested, const TaskbarProgress.hidden());

        await controller.dispose();
        await controller.update(TaskbarProgress.normal(0.8));
        await controller.clear();
        expect(service.calls.length, 2);
      },
    );

    test(
      'dispose is a no-op on the platform when already hidden or untouched',
      () async {
        final _RecordingTaskbarService untouched = _RecordingTaskbarService();
        await TaskbarProgressController(platformService: untouched).dispose();
        expect(untouched.calls, isEmpty);

        final _RecordingTaskbarService hidden = _RecordingTaskbarService();
        final TaskbarProgressController controller = TaskbarProgressController(
          platformService: hidden,
        );
        await controller.update(const TaskbarProgress.hidden());
        expect(hidden.calls.length, 1);
        await controller.dispose();
        expect(hidden.calls.length, 1);
      },
    );

    test('a platform failure during dispose is swallowed', () async {
      final _RecordingTaskbarService service = _RecordingTaskbarService();
      final List<String> logs = <String>[];
      final TaskbarProgressController controller = TaskbarProgressController(
        platformService: service,
        onLog: logs.add,
      );
      await controller.update(const TaskbarProgress.indeterminate());
      service.error = StateError('gone');
      await controller.dispose();
      expect(service.calls.last, const TaskbarProgress.hidden());
      expect(logs.length, 1);
    });
  });

  group('WindowsTaskbarProgressService', () {
    const MethodChannel channel = MethodChannel('test/taskbar_progress');
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late List<MethodCall> calls;
    late List<double> fallbackCalls;

    setUp(() {
      calls = <MethodCall>[];
      fallbackCalls = <double>[];
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
    });

    test('uses the runner channel for all three value classes', () async {
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        calls.add(call);
        return true;
      });
      final WindowsTaskbarProgressService service =
          WindowsTaskbarProgressService(
            nativeChannel: channel,
            fallback: (double value) async => fallbackCalls.add(value),
          );

      await service.setProgress(TaskbarProgress.normal(0.42));
      await service.setProgress(const TaskbarProgress.indeterminate());
      await service.setProgress(const TaskbarProgress.hidden());

      expect(fallbackCalls, isEmpty);
      expect(
        calls.map((MethodCall c) => c.method),
        everyElement('setProgress'),
      );
      expect(calls.map((MethodCall c) => c.arguments), <Object>[
        0.42,
        2.0,
        -1.0,
      ]);
      expect(service.nativeChannelAvailable, isTrue);
    });

    test(
      'falls back to window_manager when native returns false and retries the channel later',
      () async {
        bool nativeOk = false;
        messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
          calls.add(call);
          return nativeOk;
        });
        final WindowsTaskbarProgressService service =
            WindowsTaskbarProgressService(
              nativeChannel: channel,
              fallback: (double value) async => fallbackCalls.add(value),
            );

        await service.setProgress(TaskbarProgress.normal(0.5));
        expect(calls.length, 1);
        expect(fallbackCalls, <double>[0.5]);
        expect(service.nativeChannelAvailable, isTrue);

        nativeOk = true;
        await service.setProgress(TaskbarProgress.normal(0.6));
        expect(calls.length, 2);
        expect(fallbackCalls, <double>[0.5]);
      },
    );

    test(
      'falls back on PlatformException without disabling the channel',
      () async {
        messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
          calls.add(call);
          throw PlatformException(code: 'boom', message: 'native failure');
        });
        final WindowsTaskbarProgressService service =
            WindowsTaskbarProgressService(
              nativeChannel: channel,
              fallback: (double value) async => fallbackCalls.add(value),
            );

        await service.setProgress(const TaskbarProgress.indeterminate());
        expect(fallbackCalls, <double>[2.0]);
        expect(service.nativeChannelAvailable, isTrue);
      },
    );

    test(
      'caches MissingPluginException and uses the fallback afterwards',
      () async {
        messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
          calls.add(call);
          throw MissingPluginException('no runner channel');
        });
        final WindowsTaskbarProgressService service =
            WindowsTaskbarProgressService(
              nativeChannel: channel,
              fallback: (double value) async => fallbackCalls.add(value),
            );

        await service.setProgress(TaskbarProgress.normal(0.25));
        expect(service.nativeChannelAvailable, isFalse);
        expect(calls.length, 1);
        expect(fallbackCalls, <double>[0.25]);

        await service.setProgress(const TaskbarProgress.indeterminate());
        await service.setProgress(const TaskbarProgress.hidden());
        expect(calls.length, 1);
        expect(fallbackCalls, <double>[0.25, 2.0, -1.0]);
      },
    );
  });

  group('DesktopShellController taskbar lifecycle', () {
    test(
      'hidden-to-tray keeps updating progress; real exit clears it',
      () async {
        final FakeDesktopPlatform platform = FakeDesktopPlatform();
        final _RecordingTaskbarService service = _RecordingTaskbarService();
        final TaskbarProgressController taskbar = TaskbarProgressController(
          platformService: service,
        );
        final DesktopShellController controller = DesktopShellController(
          desktopPlatform: platform,
          windowStateStore: InMemoryWindowStateStore(),
          log: (String _) {},
        );
        addTearDown(() async {
          await controller.dispose();
          await taskbar.dispose();
          await platform.close();
        });
        controller.attachTaskbarProgress(taskbar);
        await controller.initialize(
          trayLabels: const DesktopTrayLabels(
            showWindow: '显示主窗口',
            quit: '退出应用',
            tooltip: 'BaiduPCS',
          ),
        );

        await taskbar.update(TaskbarProgress.normal(0.2));
        platform.emit(DesktopShellEvent.closeRequested);
        await pumpDesktopEvents();
        expect(platform.hideCalls, 1);
        expect(controller.isQuitting, isFalse);

        // Still hidden in the tray: taskbar aggregates keep flowing.
        await taskbar.update(TaskbarProgress.normal(0.6));
        expect(service.calls, <TaskbarProgress>[
          TaskbarProgress.normal(0.2),
          TaskbarProgress.normal(0.6),
        ]);

        // The tray Quit path clears the overlay before destroying the window.
        platform.emit(DesktopShellEvent.quitRequested);
        await pumpDesktopEvents();
        expect(controller.isQuitting, isTrue);
        expect(service.calls.last, const TaskbarProgress.hidden());
        expect(platform.calls, contains('destroyWindow'));

        // Updates arriving after quitting are ignored: the exit cleanup disposed
        // the controller, so no stale overlay can be re-added while closing.
        await taskbar.update(TaskbarProgress.normal(0.9));
        await taskbar.dispose();
        expect(service.calls.length, 3);
        expect(taskbar.isDisposed, isTrue);
      },
    );
  });
}
