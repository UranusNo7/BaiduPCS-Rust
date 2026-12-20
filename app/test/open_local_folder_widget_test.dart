import 'dart:async';

import 'package:baidupcs_app/data/fake_backend.dart';
import 'package:baidupcs_app/data/fake_repositories.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/data/system_repository.dart';
import 'package:baidupcs_app/features/auth/auth_controller.dart';
import 'package:baidupcs_app/features/transfers/open_local_folder_controller.dart';
import 'package:baidupcs_app/features/transfers/transfers_controller.dart';
import 'package:baidupcs_app/features/transfers/transfers_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

TransferTask _task({
  required String id,
  required TransferStatus status,
  TransferKind kind = TransferKind.download,
  bool isFolder = false,
  String location = '',
  String? name,
  String? errorMessage,
}) {
  final bool completed = status == TransferStatus.completed;
  return TransferTask(
    id: id,
    name: name ?? '任务-$id.pdf',
    kind: kind,
    status: status,
    bytesDone: completed ? 1024 : 0,
    bytesTotal: 1024,
    speedBytesPerSecond: status == TransferStatus.running ? 2048 : 0,
    location: location,
    errorMessage: errorMessage,
    isFolder: isFolder,
  );
}

class _Harness {
  _Harness({
    required this.app,
    required this.backend,
    required this.system,
  });

  final AppHarness app;
  final FakeBackend backend;
  final FakeSystemRepository system;

  List<TransferTask> tasks(TransferKind kind) =>
      app.container.read(transferListProvider(kind)).value ??
      const <TransferTask>[];

  TransferTask task(String id, {TransferKind kind = TransferKind.download}) =>
      tasks(kind).firstWhere((TransferTask task) => task.id == id);
}

Future<_Harness> _pump(
  WidgetTester tester, {
  Size size = const Size(1440, 1100),
  List<TransferTask> extraTasks = const <TransferTask>[],
  FakeSystemRepository? system,
  String path = '/transfers/downloads',
}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  final FakeBackend backend = FakeBackend(
    latency: Duration.zero,
    extraTasks: extraTasks,
  );
  final FakeTransfersRepository repository = FakeTransfersRepository(backend);
  final FakeSystemRepository systemRepository =
      system ?? FakeSystemRepository(supported: true);
  final AppHarness app = await pumpTestApp(
    tester,
    size: size,
    overrides: <Override>[
      transfersRepositoryProvider.overrideWithValue(repository),
      systemRepositoryProvider.overrideWithValue(systemRepository),
    ],
  );
  await goTo(tester, app, path);
  return _Harness(app: app, backend: backend, system: systemRepository);
}

Finder _key(String key) => find.byKey(ValueKey<String>(key));

bool _enabled(WidgetTester tester, String key) {
  final Widget widget = tester.widget(_key(key));
  if (widget is OutlinedButton) return widget.onPressed != null;
  if (widget is FilledButton) return widget.onPressed != null;
  if (widget is TextButton) return widget.onPressed != null;
  if (widget is IconButton) return widget.onPressed != null;
  if (widget is ChoiceChip) return widget.onSelected != null;
  if (widget is InkWell) return widget.onTap != null;
  if (widget is TextField) return widget.enabled != false;
  if (widget is Checkbox) return widget.onChanged != null;
  throw StateError('unsupported widget $widget for $key');
}

Finder _taskScrollable() {
  final Finder listView = find
      .descendant(of: find.byType(TransfersPage), matching: find.byType(ListView))
      .first;
  return find
      .descendant(of: listView, matching: find.byType(Scrollable))
      .first;
}

Future<void> _reveal(WidgetTester tester, Finder finder) async {
  expect(finder, findsOneWidget);
  await Scrollable.ensureVisible(
    tester.element(finder),
    alignment: 0.5,
    duration: Duration.zero,
  );
  await tester.pump();
}

Future<void> _ensureTask(
  WidgetTester tester,
  String id, {
  bool settle = true,
}) async {
  final Finder card = _key('transfer-task-$id');
  if (card.evaluate().isEmpty) {
    final Finder scrollable = _taskScrollable();
    tester.state<ScrollableState>(scrollable).position.jumpTo(0);
    await tester.pump();
    if (card.evaluate().isEmpty) {
      await tester.scrollUntilVisible(card, 180, scrollable: scrollable);
    }
  }
  expect(card, findsOneWidget, reason: 'task card $id should exist');
  await Scrollable.ensureVisible(
    tester.element(card),
    alignment: 0.35,
    duration: Duration.zero,
  );
  await tester.pump();
  if (settle) await tester.pumpAndSettle();
}

Future<void> _tapOpen(WidgetTester tester, String id) async {
  final Finder button = _key('transfer-open-folder-$id');
  await _reveal(tester, button);
  await tester.tap(button);
  await tester.pump();
}

void main() {
  group('Open containing folder visibility', () {
    testWidgets(
      'shows only for completed/failed regular file downloads with non-empty location; hides running/paused/queued, blank location, folder downloads and uploads; capability queried once',
      (tester) async {
        final FakeSystemRepository system = FakeSystemRepository(
          supported: true,
        );
        final _Harness h = await _pump(
          tester,
          system: system,
          extraTasks: <TransferTask>[
            _task(
              id: 'open-done',
              status: TransferStatus.completed,
              location: r'  D:\Docs\done.pdf  ',
            ),
            _task(
              id: 'open-failed',
              status: TransferStatus.failed,
              location: r'D:\Docs\failed.pdf',
              errorMessage: '下载失败：网络中断',
            ),
            _task(
              id: 'open-running',
              status: TransferStatus.running,
              location: r'D:\Docs\running.pdf',
            ),
            _task(
              id: 'open-paused',
              status: TransferStatus.paused,
              location: r'D:\Docs\paused.pdf',
            ),
            _task(
              id: 'open-queued',
              status: TransferStatus.queued,
              location: r'D:\Docs\queued.pdf',
            ),
            _task(
              id: 'open-blank',
              status: TransferStatus.completed,
              location: '   ',
            ),
            _task(
              id: 'open-folder',
              status: TransferStatus.completed,
              isFolder: true,
              location: '/云盘目录/资料',
            ),
            _task(
              id: 'open-upload',
              kind: TransferKind.upload,
              status: TransferStatus.completed,
              location: r'D:\Docs\uploaded.pdf',
            ),
          ],
        );

        for (final String id in <String>['open-done', 'open-failed']) {
          await _ensureTask(tester, id);
          expect(
            _key('transfer-open-folder-$id'),
            findsOneWidget,
            reason: '$id should offer open folder',
          );
          expect(
            find.descendant(
              of: _key('transfer-open-folder-$id'),
              matching: find.text('打开所在文件夹'),
            ),
            findsOneWidget,
          );
          final Tooltip tip = tester.widget<Tooltip>(
            find.ancestor(
              of: _key('transfer-open-folder-$id'),
              matching: find.byType(Tooltip),
            ),
          );
          expect(tip.message, contains('打开所在文件夹'));
          expect(_key('transfer-open-folder-$id'), findsOneWidget);
        }
        for (final String id in <String>[
          'open-running',
          'open-paused',
          'open-queued',
          'open-blank',
          'open-folder',
        ]) {
          await _ensureTask(tester, id);
          expect(
            _key('transfer-open-folder-$id'),
            findsNothing,
            reason: '$id must not offer open folder',
          );
        }
        expect(
          _key('transfer-folder-badge-open-folder'),
          findsOneWidget,
          reason: 'folder download should still render its folder badge',
        );
        expect(_key('transfer-open-folder-open-upload'), findsNothing);
        expect(system.capabilityCalls, 1);
        expect(system.openCalls, 0);

        // Uploads tab: a completed upload never gets the button.
        await goTo(tester, h.app, '/transfers/uploads');
        await tester.pumpAndSettle();
        await _ensureTask(tester, 'open-upload');
        expect(_key('transfer-open-folder-open-upload'), findsNothing);
        expect(
          _key('transfer-task-open-upload'),
          findsOneWidget,
        );
        expect(system.capabilityCalls, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'capability loading hides button until gated answer resolves, then shows it; capability false hides it',
      (tester) async {
        final FakeSystemRepository system = FakeSystemRepository(
          supported: true,
        );
        final Completer<void> capabilityGate = Completer<void>();
        system.capabilityGate = capabilityGate;
        final _Harness h = await _pump(
          tester,
          system: system,
          extraTasks: <TransferTask>[
            _task(
              id: 'open-gate',
              status: TransferStatus.completed,
              location: r'D:\Docs\gate.pdf',
            ),
          ],
        );
        await _ensureTask(tester, 'open-gate');
        expect(
          h.app.container.read(openFolderCapabilityProvider).isLoading,
          isTrue,
        );
        expect(_key('transfer-open-folder-open-gate'), findsNothing);
        expect(system.capabilityCalls, 1);
        expect(_key('transfer-task-open-gate'), findsOneWidget);

        capabilityGate.complete();
        await tester.pumpAndSettle();
        expect(_key('transfer-open-folder-open-gate'), findsOneWidget);
        expect(system.capabilityCalls, 1);
        expect(system.openCalls, 0);
        expect(tester.takeException(), isNull);

        // A new page with unsupported host hides the button.
        await _pump(
          tester,
          system: FakeSystemRepository(supported: false),
          extraTasks: <TransferTask>[
            _task(
              id: 'open-unsupported',
              status: TransferStatus.completed,
              location: r'D:\Docs\unsupported.pdf',
            ),
          ],
        );
        await _ensureTask(tester, 'open-unsupported');
        expect(_key('transfer-open-folder-open-unsupported'), findsNothing);
        expect(_key('transfer-task-open-unsupported'), findsOneWidget);
      },
    );

    testWidgets(
      'capability query failure is treated as unavailable: no button, no error banner/SnackBar, task actions remain functional',
      (tester) async {
        final FakeSystemRepository system = FakeSystemRepository(
          supported: true,
          capabilityError: const CoreException(
            code: 'forbidden',
            message: '宿主无桌面环境',
            retryable: false,
          ),
        );
        final _Harness h = await _pump(
          tester,
          system: system,
          extraTasks: <TransferTask>[
            _task(
              id: 'open-cap-error',
              status: TransferStatus.completed,
              location: r'D:\Docs\cap-error.pdf',
            ),
            _task(
              id: 'open-cap-running',
              status: TransferStatus.running,
              location: r'D:\Docs\cap-running.pdf',
            ),
          ],
        );
        await _ensureTask(tester, 'open-cap-error');
        expect(system.capabilityCalls, 1);
        expect(
          h.app.container.read(openFolderCapabilityProvider).hasError,
          isFalse,
        );
        expect(system.openCalls, 0);
        expect(_key('transfer-open-folder-open-cap-error'), findsNothing);
        expect(find.text('宿主无桌面环境'), findsNothing);
        expect(find.byType(SnackBar), findsNothing);

        // Existing task actions still work on the card.
        final TransferTask before = h.task('open-cap-running');
        expect(before.status, TransferStatus.running);
        await _ensureTask(tester, 'open-cap-running');
        await tester.tap(_key('task-action-open-cap-running'));
        await tester.pumpAndSettle();
        expect(h.task('open-cap-running').status, TransferStatus.paused);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'download batch selection mode hides the open-folder button; exiting selection restores it',
      (tester) async {
        final FakeSystemRepository system = FakeSystemRepository(
          supported: true,
        );
        await _pump(
          tester,
          system: system,
          extraTasks: <TransferTask>[
            _task(
              id: 'open-select',
              status: TransferStatus.completed,
              location: r'D:\Docs\select.pdf',
            ),
            _task(
              id: 'folder-select',
              status: TransferStatus.completed,
              isFolder: true,
              location: '/云盘/目录',
            ),
          ],
        );
        await _ensureTask(tester, 'open-select');
        expect(_key('transfer-open-folder-open-select'), findsOneWidget);

        await tester.tap(_key('download-batch-toggle'));
        await tester.pumpAndSettle();
        expect(_key('download-batch-toolbar'), findsOneWidget);
        await _ensureTask(tester, 'open-select');
        expect(_key('transfer-open-folder-open-select'), findsNothing);
        expect(_key('download-task-checkbox-open-select'), findsOneWidget);
        // Folder cards keep folder single actions in selection mode but still
        // have no open-folder button.
        await _ensureTask(tester, 'folder-select');
        expect(_key('transfer-open-folder-folder-select'), findsNothing);

        await tester.tap(_key('download-batch-exit'));
        await tester.pumpAndSettle();
        await _ensureTask(tester, 'open-select');
        expect(_key('transfer-open-folder-open-select'), findsOneWidget);
        expect(system.openCalls, 0);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Open containing folder actions', () {
    testWidgets(
      'tap sends trimmed path once, shows busy spinner/disabled button without locking other task actions, duplicate taps ignored, then success SnackBar and task unchanged',
      (tester) async {
        final FakeSystemRepository system = FakeSystemRepository(
          supported: true,
        );
        final Completer<void> gate = Completer<void>();
        system.openGate = gate;
        final _Harness h = await _pump(
          tester,
          system: system,
          extraTasks: <TransferTask>[
            _task(
              id: 'open-action',
              name: '已下载文件.pdf',
              status: TransferStatus.completed,
              location: r'  D:\Docs\My File.pdf  ',
            ),
          ],
        );
        await _ensureTask(tester, 'open-action');
        expect(system.openCalls, 0);

        await _tapOpen(tester, 'open-action');
        expect(system.openCalls, 1);
        expect(system.openedPaths, <String>[r'D:\Docs\My File.pdf']);
        expect(system.lastOpenedPath, r'D:\Docs\My File.pdf');
        expect(_enabled(tester, 'transfer-open-folder-open-action'), isFalse);
        expect(
          find.descendant(
            of: _key('transfer-open-folder-open-action'),
            matching: find.text('正在打开…'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: _key('transfer-open-folder-open-action'),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        // Existing single-card action is not locked by open-folder busy.
        expect(_enabled(tester, 'task-remove-open-action'), isTrue);
        expect(_key('transfer-open-folder-open-action'), findsOneWidget);

        // Second tap while busy is ignored (no extra call).
        await tester.tap(
          _key('transfer-open-folder-open-action'),
          warnIfMissed: false,
        );
        await tester.pump();
        expect(system.openCalls, 1);

        gate.complete();
        await tester.pumpAndSettle();
        expect(system.openCalls, 1);
        expect(_enabled(tester, 'transfer-open-folder-open-action'), isTrue);
        expect(
          find.descendant(
            of: _key('transfer-open-folder-open-action'),
            matching: find.text('打开所在文件夹'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: _key('transfer-open-folder-open-action'),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsNothing,
        );
        expect(find.text('已在文件管理器中打开'), findsOneWidget);
        final TransferTask after = h.task('open-action');
        expect(after.status, TransferStatus.completed);
        expect(after.name, '已下载文件.pdf');
        expect(after.location, r'  D:\Docs\My File.pdf  ');
        expect(h.tasks(TransferKind.download).length, 7);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'multiple cards are independently clickable while one open-folder request is pending',
      (tester) async {
        final FakeSystemRepository system = FakeSystemRepository(
          supported: true,
        );
        final Completer<void> gate = Completer<void>();
        system.openGate = gate;
        final _Harness h = await _pump(
          tester,
          system: system,
          extraTasks: <TransferTask>[
            _task(
              id: 'open-first',
              status: TransferStatus.completed,
              location: r'D:\Docs\first.pdf',
            ),
            _task(
              id: 'open-second',
              status: TransferStatus.failed,
              location: r'D:\Docs\second.pdf',
            ),
          ],
        );
        await _ensureTask(tester, 'open-first');
        await _tapOpen(tester, 'open-first');
        expect(system.openCalls, 1);
        expect(_enabled(tester, 'transfer-open-folder-open-first'), isFalse);

        expect(_key('transfer-task-open-second'), findsOneWidget);
        expect(_enabled(tester, 'transfer-open-folder-open-second'), isTrue);
        await _tapOpen(tester, 'open-second');
        expect(system.openCalls, 2);
        expect(system.openedPaths, <String>[
          r'D:\Docs\first.pdf',
          r'D:\Docs\second.pdf',
        ]);
        expect(_enabled(tester, 'transfer-open-folder-open-second'), isFalse);

        gate.complete();
        await tester.pumpAndSettle();
        expect(_enabled(tester, 'transfer-open-folder-open-first'), isTrue);
        expect(_enabled(tester, 'transfer-open-folder-open-second'), isTrue);
        expect(find.text('已在文件管理器中打开'), findsWidgets);
        expect(h.task('open-first').status, TransferStatus.completed);
        expect(h.task('open-second').status, TransferStatus.failed);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'failure shows Core message SnackBar, re-enables button and leaves failed task/list unchanged',
      (tester) async {
        final FakeSystemRepository system = FakeSystemRepository(
          supported: true,
          openError: const CoreException(
            code: 'not_found',
            message: r'路径不存在: D:\Docs\missing.pdf',
            retryable: false,
            details: 'status_code=not_found',
          ),
        );
        final _Harness h = await _pump(
          tester,
          system: system,
          extraTasks: <TransferTask>[
            _task(
              id: 'open-missing',
              status: TransferStatus.failed,
              location: r'  D:\Docs\missing.pdf  ',
              errorMessage: '下载失败：网络中断',
            ),
          ],
        );
        await _ensureTask(tester, 'open-missing');
        final int beforeCount = h.tasks(TransferKind.download).length;
        await _tapOpen(tester, 'open-missing');
        await tester.pumpAndSettle();
        expect(system.openCalls, 1);
        expect(system.openedPaths, <String>[r'D:\Docs\missing.pdf']);
        expect(find.text(r'路径不存在: D:\Docs\missing.pdf'), findsOneWidget);
        expect(find.text('已在文件管理器中打开'), findsNothing);
        expect(_enabled(tester, 'transfer-open-folder-open-missing'), isTrue);
        expect(
          find.descendant(
            of: _key('transfer-open-folder-open-missing'),
            matching: find.text('打开所在文件夹'),
          ),
          findsOneWidget,
        );
        final TransferTask after = h.task('open-missing');
        expect(after.status, TransferStatus.failed);
        expect(after.errorMessage, '下载失败：网络中断');
        expect(h.tasks(TransferKind.download).length, beforeCount);
        expect(_key('transfer-task-open-missing'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'generic non-Core failure shows generic error SnackBar and clears busy safely',
      (tester) async {
        final FakeSystemRepository system = FakeSystemRepository(
          supported: true,
          openError: StateError('platform channel crashed'),
        );
        await _pump(
          tester,
          system: system,
          extraTasks: <TransferTask>[
            _task(
              id: 'open-generic-error',
              status: TransferStatus.completed,
              location: r'D:\Docs\generic.pdf',
            ),
          ],
        );
        await _ensureTask(tester, 'open-generic-error');
        await _tapOpen(tester, 'open-generic-error');
        await tester.pumpAndSettle();
        expect(system.openCalls, 1);
        expect(find.text('发生了一点问题，请稍后重试。'), findsOneWidget);
        expect(
          _enabled(tester, 'transfer-open-folder-open-generic-error'),
          isTrue,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'removing the task while opening does not block removal and late completion does not set state, show success or crash',
      (tester) async {
        final FakeSystemRepository system = FakeSystemRepository(
          supported: true,
        );
        final Completer<void> gate = Completer<void>();
        system.openGate = gate;
        final _Harness h = await _pump(
          tester,
          system: system,
          extraTasks: <TransferTask>[
            _task(
              id: 'open-remove',
              name: '待移除.pdf',
              status: TransferStatus.completed,
              location: r'D:\Docs\remove.pdf',
            ),
          ],
        );
        await _ensureTask(tester, 'open-remove');
        await _tapOpen(tester, 'open-remove');
        expect(system.openCalls, 1);
        expect(_enabled(tester, 'task-remove-open-remove'), isTrue);

        // Remove remains usable while open-folder is in flight.
        await tester.tap(_key('task-remove-open-remove'));
        await tester.pumpAndSettle();
        expect(_key('transfer-task-open-remove'), findsNothing);
        expect(
          h.tasks(TransferKind.download).any(
            (TransferTask task) => task.id == 'open-remove',
          ),
          isFalse,
        );
        expect(find.textContaining('已移除'), findsOneWidget);

        gate.complete();
        await tester.pumpAndSettle();
        expect(system.openCalls, 1);
        expect(find.text('已在文件管理器中打开'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'leaving the transfers page while opening is pending is safe: late completion neither shows a SnackBar nor leaves stale state when returning',
      (tester) async {
        final FakeSystemRepository system = FakeSystemRepository(
          supported: true,
        );
        final Completer<void> gate = Completer<void>();
        system.openGate = gate;
        final _Harness h = await _pump(
          tester,
          system: system,
          extraTasks: <TransferTask>[
            _task(
              id: 'open-nav',
              status: TransferStatus.completed,
              location: r'D:\Docs\nav.pdf',
            ),
          ],
        );
        await _ensureTask(tester, 'open-nav');
        await _tapOpen(tester, 'open-nav');
        expect(system.openCalls, 1);
        expect(
          _enabled(tester, 'transfer-open-folder-open-nav'),
          isFalse,
        );

        await goTo(tester, h.app, '/files');
        await tester.pumpAndSettle();
        expect(find.byType(TransfersPage), findsNothing);

        gate.complete();
        await tester.pumpAndSettle();
        expect(system.openCalls, 1);
        expect(find.text('已在文件管理器中打开'), findsNothing);
        expect(tester.takeException(), isNull);

        await goTo(tester, h.app, '/transfers/downloads');
        await tester.pumpAndSettle();
        await _ensureTask(tester, 'open-nav');
        expect(_enabled(tester, 'transfer-open-folder-open-nav'), isTrue);
        expect(
          find.descendant(
            of: _key('transfer-open-folder-open-nav'),
            matching: find.text('打开所在文件夹'),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'logout while opening is pending disposes the page safely; late completion neither writes state nor shows a SnackBar',
      (tester) async {
        final FakeSystemRepository system = FakeSystemRepository(
          supported: true,
        );
        final Completer<void> gate = Completer<void>();
        system.openGate = gate;
        final _Harness h = await _pump(
          tester,
          system: system,
          extraTasks: <TransferTask>[
            _task(
              id: 'open-logout',
              status: TransferStatus.completed,
              location: r'D:\Docs\logout.pdf',
            ),
          ],
        );
        await _ensureTask(tester, 'open-logout');
        await _tapOpen(tester, 'open-logout');
        expect(system.openCalls, 1);
        expect(_enabled(tester, 'transfer-open-folder-open-logout'), isFalse);

        await h.app.container.read(authControllerProvider.notifier).logout();
        await tester.pumpAndSettle();
        expect(find.byType(TransfersPage), findsNothing);

        gate.complete();
        await tester.pumpAndSettle();
        expect(system.openCalls, 1);
        expect(find.text('已在文件管理器中打开'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Open containing folder responsive layout', () {
    testWidgets(
      'desktop 1440 and phone 400x860 long-name eligible cards with open button render/tap without overflow',
      (tester) async {
        final List<TransferTask> longTasks = <TransferTask>[
          _task(
            id: 'open-long-done',
            name: '这是一个很长很长的已下载文件名用于验证窄屏卡片与次级按钮不会溢出的文档.pdf',
            status: TransferStatus.completed,
            location:
                r'D:\一个很长很长很长很长很长的本地目录\嵌套子目录\另一个目录\file.pdf',
          ),
          _task(
            id: 'open-long-failed',
            name: '这是一个很长很长的下载失败文件名用于验证错误行和打开所在文件夹按钮不会溢出.pdf',
            status: TransferStatus.failed,
            location:
                r'D:\另一个很长很长很长很长很长的本地目录\另一个嵌套子目录\file.pdf',
            errorMessage: '下载失败：远端连接在传输过程中意外中断，请检查网络后重试',
          ),
        ];

        for (final Size size in <Size>[
          const Size(1440, 1100),
          const Size(400, 860),
        ]) {
          final _Harness h = await _pump(
            tester,
            size: size,
            extraTasks: longTasks,
          );
          expect(tester.takeException(), isNull, reason: 'pump $size');
          for (final String id in <String>[
            'open-long-done',
            'open-long-failed',
          ]) {
            await _ensureTask(tester, id);
            expect(_key('transfer-open-folder-$id'), findsOneWidget);
            expect(tester.takeException(), isNull, reason: '$size $id');
          }
          await _ensureTask(tester, 'open-long-done');
          await _tapOpen(tester, 'open-long-done');
          await tester.pumpAndSettle();
          expect(h.system.openCalls, 1);
          expect(find.text('已在文件管理器中打开'), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'tap $size');
        }
      },
    );
  });
}
