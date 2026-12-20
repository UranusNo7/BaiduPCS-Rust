import 'dart:async';
import 'dart:convert';

import 'package:baidupcs_app/core/desktop/desktop_notifications.dart';
import 'package:baidupcs_app/core/desktop/desktop_notifications_bridge.dart';
import 'package:baidupcs_app/core/desktop/desktop_platform.dart';
import 'package:baidupcs_app/core/desktop/desktop_providers.dart';
import 'package:baidupcs_app/core/desktop/desktop_shell_controller.dart';
import 'package:baidupcs_app/core/desktop/taskbar_progress.dart';
import 'package:baidupcs_app/core/desktop/taskbar_progress_bridge.dart';
import 'package:baidupcs_app/core/desktop/window_state.dart';
import 'package:baidupcs_app/core/settings/app_preferences.dart';
import 'package:baidupcs_app/core/settings/preferences_controller.dart';
import 'package:baidupcs_app/data/core_events.dart';
import 'package:baidupcs_app/data/fake_backend.dart';
import 'package:baidupcs_app/data/fake_core_events_source.dart';
import 'package:baidupcs_app/data/fake_repositories.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/features/auth/auth_controller.dart';
import 'package:baidupcs_app/features/auth/login_page.dart';
import 'package:baidupcs_app/features/files/files_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/fake_desktop_platform.dart';
import 'helpers/test_app.dart';

const DesktopTrayLabels _trayLabels = DesktopTrayLabels(
  showWindow: '显示主窗口',
  quit: '退出应用',
  tooltip: 'BaiduPCS',
);

class _RecordingNotificationPlatform implements DesktopNotificationPlatform {
  final List<({String title, String body})> shown =
      <({String title, String body})>[];
  Object? error;
  Completer<void>? gate;

  @override
  Future<void> show({required String title, required String body}) async {
    shown.add((title: title, body: body));
    final Completer<void>? pending = gate;
    if (pending != null) await pending.future;
    final Object? failure = error;
    if (failure != null) throw failure;
  }
}

class _NoopTaskbarService implements TaskbarProgressService {
  @override
  Future<void> setProgress(TaskbarProgress progress) async {}
}

/// Fake-backend transfers repository with scripted task lists, used to verify
/// the production notification name resolver reads loaded snapshots.
class _NamedTransfersRepository extends FakeTransfersRepository {
  _NamedTransfersRepository(
    super.backend, {
    required this.downloads,
    required this.uploads,
  });

  final List<TransferTask> downloads;
  final List<TransferTask> uploads;

  @override
  Future<List<TransferTask>> list(TransferKind kind) async {
    return List<TransferTask>.unmodifiable(
      kind == TransferKind.download ? downloads : uploads,
    );
  }
}

TransferTask _task({
  required String id,
  required String name,
  required TransferKind kind,
}) {
  return TransferTask(
    id: id,
    name: name,
    kind: kind,
    status: TransferStatus.running,
    bytesDone: 10,
    bytesTotal: 100,
    speedBytesPerSecond: 1024,
    location: '/',
  );
}

CoreEvent _event(
  String category,
  String eventType, {
  Map<String, Object?> event = const <String, Object?>{},
  String taskId = 'task-1',
  int seq = 1,
  bool isActive = false,
  String? rawPayload,
}) {
  final Map<String, Object?> inner = <String, Object?>{
    if (category == 'share_sync')
      'type': eventType
    else
      'event_type': eventType,
    ...event,
  };
  return CoreEvent(
    seq: seq,
    category: category,
    eventType: eventType,
    taskId: taskId,
    isActive: isActive,
    payloadJson:
        rawPayload ??
        jsonEncode(<String, Object?>{'category': category, 'event': inner}),
  );
}

/// Pumps frames and flushes the feed → controller → fake platform microtask
/// chain (no real timers involved in notifications).
Future<void> _drain(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 20));
  await tester.pumpAndSettle();
}

Future<void> _pumpControllerWork(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (int i = 0; i < 10; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  });
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'default widget-test environment has no notification platform or controller',
    (tester) async {
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
      );
      expect(
        harness.container.read(desktopNotificationPlatformProvider),
        isNull,
      );
      expect(
        harness.container.read(desktopNotificationControllerProvider),
        isNull,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'demo/offline fallback never starts notifications even if a platform is injected',
    (tester) async {
      final _RecordingNotificationPlatform platform =
          _RecordingNotificationPlatform();
      final FakeCoreEventsSource source = FakeCoreEventsSource();
      addTearDown(source.dispose);
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        overrides: <Override>[
          desktopNotificationPlatformProvider.overrideWithValue(platform),
          coreEventsSourceProvider.overrideWithValue(source),
        ],
      );
      // demoDataEnabledProvider defaults to true in pumpTestApp.
      expect(harness.container.read(demoDataEnabledProvider), isTrue);
      expect(
        harness.container.read(desktopNotificationControllerProvider),
        isNull,
      );
      source.emit(_event('download', 'completed', taskId: 'dl-1', seq: 1));
      await _drain(tester);
      expect(platform.shown, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'authenticated shell maps real Feed events to notifications, dedupes, ignores progress and resync',
    (tester) async {
      final _RecordingNotificationPlatform platform =
          _RecordingNotificationPlatform();
      final FakeCoreEventsSource source = FakeCoreEventsSource();
      addTearDown(source.dispose);
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        overrides: <Override>[
          desktopNotificationPlatformProvider.overrideWithValue(platform),
          demoDataEnabledProvider.overrideWithValue(false),
          coreEventsSourceProvider.overrideWithValue(source),
          desktopNotificationNameResolverProvider.overrideWithValue(
            (CoreEvent event) => <String, String>{
              'dl-1': '电影.mp4',
              'up-1': '合同.pdf',
            }[event.taskId],
          ),
        ],
      );
      expect(source.watchCalls, greaterThanOrEqualTo(1));
      expect(source.isSubscribed, isTrue);
      expect(
        harness.container.read(desktopNotificationControllerProvider),
        isNotNull,
      );

      source.emit(_event('download', 'progress', taskId: 'dl-1', seq: 1));
      await _drain(tester);
      expect(platform.shown, isEmpty);

      final CoreEvent completed = _event(
        'download',
        'completed',
        taskId: 'dl-1',
        seq: 2,
        event: <String, Object?>{'group_id': null, 'is_backup': false},
      );
      source.emit(completed);
      await _drain(tester);
      expect(platform.shown, <({String title, String body})>[
        (title: '下载完成', body: '电影.mp4'),
      ]);

      // Exact replay and synthetic resync never produce another toast.
      source.emit(completed);
      source.emit(_event('core', 'resync', seq: 0));
      await _drain(tester);
      expect(platform.shown.length, 1);

      source.emit(
        _event(
          'upload',
          'failed',
          taskId: 'up-1',
          seq: 3,
          event: <String, Object?>{'error': '网络中断', 'is_backup': false},
        ),
      );
      await _drain(tester);
      expect(platform.shown, <({String title, String body})>[
        (title: '下载完成', body: '电影.mp4'),
        (title: '上传失败', body: '合同.pdf\n错误：网络中断'),
      ]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'settings switch immediately stops and resumes notifications while the shell stays mounted',
    (tester) async {
      final FakeDesktopPlatform desktopPlatform = FakeDesktopPlatform();
      final DesktopShellController desktop = DesktopShellController(
        desktopPlatform: desktopPlatform,
        windowStateStore: InMemoryWindowStateStore(),
        log: (String _) {},
      );
      addTearDown(() async {
        await desktop.dispose();
        await desktopPlatform.close();
      });
      await desktop.initialize(trayLabels: _trayLabels);
      desktopPlatform.calls.clear();

      final _RecordingNotificationPlatform platform =
          _RecordingNotificationPlatform();
      final FakeCoreEventsSource source = FakeCoreEventsSource();
      addTearDown(source.dispose);
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        overrides: <Override>[
          desktopShellControllerProvider.overrideWithValue(desktop),
          desktopNotificationPlatformProvider.overrideWithValue(platform),
          demoDataEnabledProvider.overrideWithValue(false),
          coreEventsSourceProvider.overrideWithValue(source),
          desktopNotificationNameResolverProvider.overrideWithValue(
            (CoreEvent event) => event.taskId,
          ),
        ],
      );
      await goTo(tester, harness, '/settings');
      final Finder notificationSwitch = find.byKey(
        const ValueKey<String>('settings-desktop-notifications'),
      );
      expect(notificationSwitch, findsOneWidget);
      expect(tester.widget<Switch>(notificationSwitch).value, isTrue);

      // Enabled: a terminal event while on the settings page still notifies.
      source.emit(_event('download', 'completed', taskId: 'dl-1', seq: 1));
      await _drain(tester);
      expect(platform.shown.single.body, 'dl-1');

      // Switch off: stored preference false and new terminal events are ignored.
      await tester.tap(notificationSwitch);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(notificationSwitch).value, isFalse);
      expect(harness.store.value.desktopNotificationsEnabled, isFalse);
      expect(
        harness.container.read(desktopNotificationsEnabledProvider),
        isFalse,
      );
      source.emit(_event('download', 'completed', taskId: 'dl-2', seq: 2));
      await _drain(tester);
      expect(platform.shown.length, 1);

      // Switch on again: no restart needed, later events notify immediately.
      await tester.tap(notificationSwitch);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(notificationSwitch).value, isTrue);
      expect(harness.store.value.desktopNotificationsEnabled, isTrue);
      expect(
        harness.container.read(desktopNotificationsEnabledProvider),
        isTrue,
      );
      source.emit(_event('download', 'completed', taskId: 'dl-3', seq: 3));
      await _drain(tester);
      expect(platform.shown.length, 2);
      expect(platform.shown.last, (title: '下载完成', body: 'dl-3'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'notification preference persisted as off means no toast after a fresh launch',
    (tester) async {
      final _RecordingNotificationPlatform platform =
          _RecordingNotificationPlatform();
      final FakeCoreEventsSource source = FakeCoreEventsSource();
      addTearDown(source.dispose);
      await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        preferences: const AppPreferences(desktopNotificationsEnabled: false),
        overrides: <Override>[
          desktopNotificationPlatformProvider.overrideWithValue(platform),
          demoDataEnabledProvider.overrideWithValue(false),
          coreEventsSourceProvider.overrideWithValue(source),
          desktopNotificationNameResolverProvider.overrideWithValue(
            (CoreEvent event) => event.taskId,
          ),
        ],
      );
      source.emit(_event('upload', 'completed', taskId: 'up-1', seq: 1));
      await _drain(tester);
      expect(platform.shown, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('logout unmounts the shell and stops further notifications', (
    tester,
  ) async {
    final _RecordingNotificationPlatform platform =
        _RecordingNotificationPlatform();
    final FakeCoreEventsSource source = FakeCoreEventsSource();
    addTearDown(source.dispose);
    final AppHarness harness = await pumpTestApp(
      tester,
      size: const Size(1440, 900),
      overrides: <Override>[
        desktopNotificationPlatformProvider.overrideWithValue(platform),
        demoDataEnabledProvider.overrideWithValue(false),
        coreEventsSourceProvider.overrideWithValue(source),
        desktopNotificationNameResolverProvider.overrideWithValue(
          (CoreEvent event) => event.taskId,
        ),
      ],
    );
    expect(find.byType(FilesPage), findsOneWidget);
    source.emit(_event('download', 'completed', taskId: 'dl-1', seq: 1));
    await _drain(tester);
    expect(platform.shown.length, 1);

    await harness.container.read(authControllerProvider.notifier).logout();
    await tester.pumpAndSettle();
    expect(find.byType(FilesPage), findsNothing);
    expect(find.byType(LoginPage), findsOneWidget);

    source.emit(_event('download', 'completed', taskId: 'dl-2', seq: 2));
    source.emit(_event('upload', 'failed', taskId: 'up-2', seq: 3));
    await _drain(tester);
    expect(platform.shown.length, 1);
    // The notification listener was auto-disposed with the shell: the events
    // emitted after logout above produced no new shown notifications.
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'hiding the window to the tray keeps the shell mounted and notifications flowing',
    (tester) async {
      final FakeDesktopPlatform desktopPlatform = FakeDesktopPlatform();
      final DesktopShellController desktop = DesktopShellController(
        desktopPlatform: desktopPlatform,
        windowStateStore: InMemoryWindowStateStore(),
        log: (String _) {},
      );
      addTearDown(() async {
        await desktop.dispose();
        await desktopPlatform.close();
      });
      await desktop.initialize(trayLabels: _trayLabels);
      desktopPlatform.calls.clear();

      final _RecordingNotificationPlatform platform =
          _RecordingNotificationPlatform();
      final FakeCoreEventsSource source = FakeCoreEventsSource();
      addTearDown(source.dispose);
      await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        overrides: <Override>[
          desktopShellControllerProvider.overrideWithValue(desktop),
          desktopNotificationPlatformProvider.overrideWithValue(platform),
          demoDataEnabledProvider.overrideWithValue(false),
          coreEventsSourceProvider.overrideWithValue(source),
        ],
      );
      expect(find.byType(FilesPage), findsOneWidget);

      // Close request hides to tray (default closeToTray=true).
      desktopPlatform.emit(DesktopShellEvent.closeRequested);
      await _pumpControllerWork(tester);
      expect(desktopPlatform.hideCalls, 1);
      expect(find.byType(FilesPage), findsOneWidget);
      expect(desktop.isQuitting, isFalse);

      source.emit(
        _event(
          'folder',
          'failed',
          taskId: 'folder-missing',
          seq: 1,
          event: <String, Object?>{'error': '磁盘已满'},
        ),
      );
      await _drain(tester);
      expect(platform.shown.single.title, '文件夹下载失败');
      // No snapshot matches this id: the tray-hidden shell still shows the
      // toast with the task-id fallback instead of the resolved name.
      expect(platform.shown.single.body, '任务 folder-m\n错误：磁盘已满');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'tray quit disposes the notification listener so shutdown events cannot toast',
    (tester) async {
      final FakeDesktopPlatform desktopPlatform = FakeDesktopPlatform();
      final DesktopShellController desktop = DesktopShellController(
        desktopPlatform: desktopPlatform,
        windowStateStore: InMemoryWindowStateStore(),
        log: (String _) {},
      );
      addTearDown(() async {
        await desktop.dispose();
        await desktopPlatform.close();
      });
      await desktop.initialize(trayLabels: _trayLabels);
      desktopPlatform.calls.clear();

      final _RecordingNotificationPlatform platform =
          _RecordingNotificationPlatform();
      final FakeCoreEventsSource source = FakeCoreEventsSource();
      addTearDown(source.dispose);
      await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        overrides: <Override>[
          desktopShellControllerProvider.overrideWithValue(desktop),
          desktopNotificationPlatformProvider.overrideWithValue(platform),
          demoDataEnabledProvider.overrideWithValue(false),
          coreEventsSourceProvider.overrideWithValue(source),
          desktopNotificationNameResolverProvider.overrideWithValue(
            (CoreEvent event) => event.taskId,
          ),
        ],
      );
      source.emit(
        _event('download', 'completed', taskId: 'before-quit', seq: 1),
      );
      await _drain(tester);
      expect(platform.shown.length, 1);

      desktopPlatform.emit(DesktopShellEvent.quitRequested);
      await _pumpControllerWork(tester);
      expect(desktop.isQuitting, isTrue);
      expect(desktopPlatform.calls, contains('destroyWindow'));

      // The shell controller disposed the listener attached by the provider;
      // terminal events arriving during/after shutdown produce no toast.
      source.emit(
        _event('download', 'completed', taskId: 'after-quit', seq: 2),
      );
      source.emit(_event('upload', 'failed', taskId: 'after-quit-up', seq: 3));
      await _drain(tester);
      expect(platform.shown.length, 1);
      expect(platform.shown.single.body, 'before-quit');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'production resolver reads loaded download/upload list snapshots for names',
    (tester) async {
      final _RecordingNotificationPlatform platform =
          _RecordingNotificationPlatform();
      final FakeCoreEventsSource source = FakeCoreEventsSource();
      addTearDown(source.dispose);
      final _NamedTransfersRepository transfers = _NamedTransfersRepository(
        FakeBackend(latency: Duration.zero),
        downloads: <TransferTask>[
          _task(id: 'dl-1', name: '电影.mp4', kind: TransferKind.download),
          _task(id: 'folder-1', name: '照片合集', kind: TransferKind.download),
        ],
        uploads: <TransferTask>[
          _task(id: 'up-1', name: '合同.pdf', kind: TransferKind.upload),
        ],
      );
      final TaskbarProgressController taskbar = TaskbarProgressController(
        platformService: _NoopTaskbarService(),
      );
      await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        overrides: <Override>[
          desktopNotificationPlatformProvider.overrideWithValue(platform),
          demoDataEnabledProvider.overrideWithValue(false),
          coreEventsSourceProvider.overrideWithValue(source),
          transfersRepositoryProvider.overrideWithValue(transfers),
          taskbarProgressControllerProvider.overrideWithValue(taskbar),
        ],
      );
      await _drain(tester);

      source.emit(_event('download', 'completed', taskId: 'dl-1', seq: 1));
      source.emit(
        _event(
          'upload',
          'failed',
          taskId: 'up-1',
          seq: 2,
          event: <String, Object?>{'error': '上传超时'},
        ),
      );
      source.emit(_event('folder', 'completed', taskId: 'folder-1', seq: 3));
      // No matching snapshot → task id fallback.
      source.emit(
        _event('download', 'completed', taskId: 'dl-unknown', seq: 4),
      );
      await _drain(tester);

      expect(platform.shown, <({String title, String body})>[
        (title: '下载完成', body: '电影.mp4'),
        (title: '上传失败', body: '合同.pdf\n错误：上传超时'),
        (title: '文件夹下载完成', body: '照片合集'),
        (title: '下载完成', body: '任务 dl-unkno'),
      ]);
      expect(tester.takeException(), isNull);
    },
  );
}
