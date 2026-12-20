import 'package:baidupcs_app/app/router.dart';
import 'package:baidupcs_app/core/utils/app_formatters.dart';
import 'package:baidupcs_app/data/fake_auth_repository.dart';
import 'package:baidupcs_app/data/fake_backup_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/features/auth/auth_controller.dart';
import 'package:baidupcs_app/features/auth/login_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Ref;
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

const AuthUser _secondUser = AuthUser(
  uid: '200002',
  username: 'second_account',
  nickname: '二号账号',
);

BackupConfig _cfg({
  String id = 'cfg',
  String name = '测试备份',
  String localPath = r'D:\Docs',
  String remotePath = '/备份/文档',
  BackupDirection direction = BackupDirection.upload,
  String? rawDirection,
  bool enabled = true,
  bool encrypt = false,
  DateTime? updatedAt,
  int? ownerUid = 10001,
}) {
  return BackupConfig(
    id: id,
    name: name,
    localPath: localPath,
    remotePath: remotePath,
    direction: direction,
    rawDirection: rawDirection ?? direction.wireValue,
    enabled: enabled,
    encryptEnabled: encrypt,
    createdAt: DateTime.utc(2026, 12, 15, 1),
    updatedAt: updatedAt ?? DateTime.utc(2026, 12, 17, 2, 5),
    ownerUid: ownerUid,
    rawMap: <String, dynamic>{
      'id': id,
      'name': name,
      'enabled': enabled,
      'encrypt_enabled': encrypt,
    },
  );
}

BackupTask _task({
  required String id,
  String configId = 'cfg',
  BackupTaskStatus status = BackupTaskStatus.transferring,
  String? rawStatus,
  String? subPhase,
  BackupTriggerType trigger = BackupTriggerType.manual,
  String? rawTrigger,
  int completed = 0,
  int failed = 0,
  int skipped = 0,
  int total = 0,
  int transferredBytes = 0,
  int totalBytes = 0,
  BackupScanProgress? scanProgress,
  DateTime? createdAt,
  DateTime? startedAt,
  DateTime? completedAt,
  String? errorMessage,
  int? ownerUid = 10001,
}) {
  return BackupTask(
    id: id,
    configId: configId,
    status: status,
    rawStatus: rawStatus ?? status.wireValue,
    subPhase: subPhase,
    triggerType: trigger,
    rawTriggerType: rawTrigger ?? trigger.wireValue,
    completedCount: completed,
    failedCount: failed,
    skippedCount: skipped,
    totalCount: total,
    transferredBytes: transferredBytes,
    totalBytes: totalBytes,
    scanProgress: scanProgress,
    createdAt: createdAt ?? DateTime.utc(2026, 12, 17, 3),
    startedAt: startedAt,
    completedAt: completedAt,
    errorMessage: errorMessage,
    ownerUid: ownerUid,
  );
}

Future<AppHarness> _open(
  WidgetTester tester,
  FakeBackupRepository repo, {
  Size size = const Size(1440, 1300),
  bool settle = true,
}) async {
  final AppHarness harness = await pumpTestApp(
    tester,
    size: size,
    settle: settle,
    overrides: <Override>[backupRepositoryProvider.overrideWithValue(repo)],
  );
  await goTo(tester, harness, '/backup');
  return harness;
}

Finder _key(String key) => find.byKey(ValueKey<String>(key));

String _textOfKey(WidgetTester tester, String key) {
  return tester.widget<Text>(_key(key)).data ?? '';
}

bool _enabled(WidgetTester tester, String key) {
  final Widget widget = tester.widget(_key(key));
  if (widget is TextButton) return widget.onPressed != null;
  if (widget is OutlinedButton) return widget.onPressed != null;
  if (widget is FilledButton) return widget.onPressed != null;
  if (widget is IconButton) return widget.onPressed != null;
  if (widget is Switch) return widget.onChanged != null;
  throw StateError('unsupported widget $widget for $key');
}

bool _switchValue(WidgetTester tester, String key) {
  return tester.widget<Switch>(_key(key)).value;
}

Future<void> _tapKey(
  WidgetTester tester,
  String key, {
  bool warnIfMissed = true,
}) async {
  final Finder finder = _key(key);
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder, warnIfMissed: warnIfMissed);
}

Future<void> _tapAndSettle(WidgetTester tester, String key) async {
  await _tapKey(tester, key);
  await tester.pumpAndSettle();
}

String _buttonText(WidgetTester tester, String key) {
  final Finder text = find.descendant(
    of: _key(key),
    matching: find.byType(Text),
  );
  return tester.widget<Text>(text.first).data ?? '';
}

void main() {
  group('Backup page loading & overview', () {
    testWidgets(
      'initial loading shows independent panel/config skeletons; data renders overview, encryption details and localized config cards',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: const Duration(milliseconds: 100),
        );
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1300),
          overrides: <Override>[
            backupRepositoryProvider.overrideWithValue(repo),
          ],
        );
        harness.container.read(routerProvider).go('/backup');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1));
        expect(_key('backup-page'), findsOneWidget);
        expect(_key('backup-manager-status-loading'), findsOneWidget);
        expect(_key('backup-encryption-status-loading'), findsOneWidget);
        expect(_key('backup-configs-skeleton'), findsOneWidget);
        expect(_enabled(tester, 'backup-refresh-button'), isFalse);
        expect(_enabled(tester, 'backup-new-button'), isFalse);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();
        expect(repo.managerStatusCalls, 1);
        expect(repo.encryptionStatusCalls, 1);
        expect(repo.listConfigsCalls, 1);
        expect(_key('backup-manager-status-loading'), findsNothing);
        expect(_key('backup-encryption-status-loading'), findsNothing);
        expect(_key('backup-configs-skeleton'), findsNothing);
        expect(_key('backup-manager-status-panel'), findsOneWidget);
        expect(_key('backup-encryption-status-panel'), findsOneWidget);

        expect(_textOfKey(tester, 'backup-status-config-count'), '2');
        expect(_textOfKey(tester, 'backup-status-active-count'), '4');
        expect(_textOfKey(tester, 'backup-status-watcher'), '运行中');
        expect(_textOfKey(tester, 'backup-status-watched-paths'), '1');
        expect(_textOfKey(tester, 'backup-status-poll-count'), '1');
        expect(_textOfKey(tester, 'backup-status-encryption-enabled'), '已启用');
        expect(_textOfKey(tester, 'backup-status-encryption-key'), '已有密钥');
        expect(
          _textOfKey(tester, 'backup-status-encryption-algorithm'),
          'AES-256-GCM',
        );
        expect(
          _textOfKey(tester, 'backup-status-encryption-key-created'),
          AppFormatters.dateTime(DateTime.utc(2026, 12, 10, 8)),
        );
        expect(_key('backup-encryption-no-key-hint'), findsNothing);

        expect(_key('backup-configs-list'), findsOneWidget);
        expect(_key('backup-config-card-backup-upload'), findsOneWidget);
        expect(_key('backup-config-card-backup-sync'), findsOneWidget);
        expect(
          _textOfKey(tester, 'backup-config-name-backup-upload'),
          '工作文档自动备份',
        );
        expect(
          _textOfKey(tester, 'backup-config-direction-backup-upload'),
          '上传备份',
        );
        expect(
          _textOfKey(tester, 'backup-config-local-path-backup-upload'),
          r'D:\WorkDocs',
        );
        expect(
          _textOfKey(tester, 'backup-config-remote-path-backup-upload'),
          '/工作文档/自动备份',
        );
        expect(
          _key('backup-config-encrypt-badge-backup-upload'),
          findsOneWidget,
        );
        expect(
          _textOfKey(tester, 'backup-config-enabled-label-backup-upload'),
          '已启用',
        );
        expect(
          _switchValue(tester, 'backup-config-enabled-switch-backup-upload'),
          isTrue,
        );
        expect(
          _textOfKey(tester, 'backup-config-name-backup-sync'),
          '设计素材双向同步',
        );
        expect(
          _textOfKey(tester, 'backup-config-direction-backup-sync'),
          '双向同步',
        );
        expect(
          _textOfKey(tester, 'backup-config-local-path-backup-sync'),
          r'D:\DesignAssets',
        );
        expect(
          _textOfKey(tester, 'backup-config-remote-path-backup-sync'),
          '/设计素材',
        );
        expect(_key('backup-config-encrypt-badge-backup-sync'), findsNothing);
        expect(
          _textOfKey(tester, 'backup-config-enabled-label-backup-sync'),
          '已停用',
        );
        expect(
          _switchValue(tester, 'backup-config-enabled-switch-backup-sync'),
          isFalse,
        );
        expect(_key('backup-config-updated-backup-upload'), findsOneWidget);
        expect(find.text('备份配置（2）'), findsOneWidget);
        expect(_enabled(tester, 'backup-refresh-button'), isTrue);
        expect(_enabled(tester, 'backup-new-button'), isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'overview region failures show Core messages independently and retry buttons recover; configs remain usable',
      (tester) async {
        final FakeBackupRepository repo =
            FakeBackupRepository(latency: Duration.zero)
              ..managerStatusError = const CoreException(
                code: 'internal',
                message: '自动备份管理器未初始化',
                retryable: false,
              )
              ..encryptionStatusError = const CoreException(
                code: 'internal',
                message: '加密状态读取失败: 核心忙',
                retryable: false,
              );
        await _open(tester, repo);
        expect(_key('backup-manager-status-error'), findsOneWidget);
        expect(find.text('自动备份管理器未初始化'), findsOneWidget);
        expect(_key('backup-encryption-status-error'), findsOneWidget);
        expect(find.text('加密状态读取失败: 核心忙'), findsOneWidget);
        expect(_key('backup-configs-list'), findsOneWidget);
        expect(_key('backup-config-card-backup-upload'), findsOneWidget);
        expect(_key('backup-manager-status-panel'), findsOneWidget);
        expect(_key('backup-encryption-status-panel'), findsOneWidget);

        repo.managerStatusError = null;
        await _tapAndSettle(tester, 'backup-manager-status-retry');
        expect(_key('backup-manager-status-error'), findsNothing);
        expect(_textOfKey(tester, 'backup-status-config-count'), '2');
        expect(_key('backup-encryption-status-error'), findsOneWidget);
        expect(repo.managerStatusCalls, 2);

        repo.encryptionStatusError = null;
        await _tapAndSettle(tester, 'backup-encryption-status-retry');
        expect(_key('backup-encryption-status-error'), findsNothing);
        expect(_textOfKey(tester, 'backup-status-encryption-key'), '已有密钥');
        expect(repo.encryptionStatusCalls, 2);
        expect(_key('backup-config-card-backup-upload'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'config list failure only affects config section; retry shows cards while overview keeps working',
      (tester) async {
        final FakeBackupRepository repo =
            FakeBackupRepository(latency: Duration.zero)
              ..listConfigsError = const CoreException(
                code: 'internal',
                message: '读取备份配置失败: 数据库被锁定',
                retryable: true,
              );
        await _open(tester, repo);
        expect(_key('backup-configs-error'), findsOneWidget);
        expect(find.text('读取备份配置失败: 数据库被锁定'), findsOneWidget);
        expect(_key('backup-configs-skeleton'), findsNothing);
        expect(_key('backup-manager-status-panel'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-status-config-count'), '2');
        expect(_textOfKey(tester, 'backup-status-encryption-key'), '已有密钥');
        expect(_key('backup-config-card-backup-upload'), findsNothing);
        expect(_key('backup-new-button'), findsOneWidget);

        repo.listConfigsError = null;
        await _tapAndSettle(tester, 'backup-configs-retry');
        expect(_key('backup-configs-error'), findsNothing);
        expect(_key('backup-config-card-backup-upload'), findsOneWidget);
        expect(repo.listConfigsCalls, 2);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'empty config list guides to create; direction download/unknown labels render; empty state create button opens dialog',
      (tester) async {
        final FakeBackupRepository empty = FakeBackupRepository(
          seedDemo: false,
          latency: Duration.zero,
        );
        await _open(tester, empty);
        expect(_key('backup-configs-empty'), findsOneWidget);
        expect(find.text('还没有备份配置'), findsOneWidget);
        expect(_key('backup-empty-create-button'), findsOneWidget);
        expect(_enabled(tester, 'backup-empty-create-button'), isTrue);
        await _tapAndSettle(tester, 'backup-empty-create-button');
        expect(_key('backup-create-dialog'), findsOneWidget);
        await _tapAndSettle(tester, 'backup-create-cancel');
        expect(_key('backup-create-dialog'), findsNothing);

        // A separate app with download + unknown direction configs.
        final FakeBackupRepository repo = FakeBackupRepository(
          initialConfigs: <BackupConfig>[
            _cfg(
              id: 'cfg-download',
              name: '云端资料下载',
              direction: BackupDirection.download,
              encrypt: false,
              enabled: false,
            ),
            _cfg(
              id: 'cfg-future',
              name: '未来方向配置',
              direction: BackupDirection.unknown,
              rawDirection: 'teleport',
              remotePath: '/future',
            ),
          ],
          initialTasks: const <String, List<BackupTask>>{},
          latency: Duration.zero,
        );
        await _open(tester, repo);
        expect(
          _textOfKey(tester, 'backup-config-direction-cfg-download'),
          '下载备份',
        );
        expect(_key('backup-config-encrypt-badge-cfg-download'), findsNothing);
        expect(
          _textOfKey(tester, 'backup-config-direction-cfg-future'),
          '未知方向（teleport）',
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Backup config actions', () {
    testWidgets(
      'enable/disable toggle: loading spinner disables card actions and ignores duplicates; success updates state/overview/toasts; failure rolls back and shows Core message',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        await _open(tester, repo);
        expect(
          _switchValue(tester, 'backup-config-enabled-switch-backup-upload'),
          isTrue,
        );
        repo.latency = const Duration(milliseconds: 80);
        final Finder uploadSwitch = _key(
          'backup-config-enabled-switch-backup-upload',
        );
        await _tapKey(tester, 'backup-config-enabled-switch-backup-upload');
        await tester.pump();
        expect(repo.disableCalls, 1);
        expect(repo.disableIds, <String>[demoBackupUploadConfigId]);
        expect(tester.widget<Switch>(uploadSwitch).onChanged, isNull);
        expect(
          _key('backup-config-toggle-spinner-backup-upload'),
          findsOneWidget,
        );
        expect(
          _enabled(tester, 'backup-config-trigger-backup-upload'),
          isFalse,
        );
        expect(_enabled(tester, 'backup-config-delete-backup-upload'), isFalse);
        await tester.tap(uploadSwitch, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 20));
        expect(repo.disableCalls, 1);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pumpAndSettle();
        expect(
          _switchValue(tester, 'backup-config-enabled-switch-backup-upload'),
          isFalse,
        );
        expect(
          _textOfKey(tester, 'backup-config-enabled-label-backup-upload'),
          '已停用',
        );
        expect(find.text('已停用备份配置'), findsOneWidget);
        expect(
          _key('backup-config-toggle-spinner-backup-upload'),
          findsNothing,
        );
        expect(_enabled(tester, 'backup-config-trigger-backup-upload'), isTrue);
        // Both configs disabled -> computed watcher stopped and zero watched paths.
        expect(_textOfKey(tester, 'backup-status-watcher'), '已停止');
        expect(_textOfKey(tester, 'backup-status-watched-paths'), '0');

        repo.latency = Duration.zero;
        await _tapAndSettle(
          tester,
          'backup-config-enabled-switch-backup-upload',
        );
        expect(repo.enableCalls, 1);
        expect(repo.enableIds, <String>[demoBackupUploadConfigId]);
        expect(
          _switchValue(tester, 'backup-config-enabled-switch-backup-upload'),
          isTrue,
        );
        expect(
          _textOfKey(tester, 'backup-config-enabled-label-backup-upload'),
          '已启用',
        );
        expect(find.text('已启用备份配置'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-status-watcher'), '运行中');
        expect(_textOfKey(tester, 'backup-status-watched-paths'), '1');

        repo.disableError = const CoreException(
          code: 'readonly',
          message: '当前为只读模式，无法停用备份配置',
          retryable: false,
        );
        await _tapAndSettle(
          tester,
          'backup-config-enabled-switch-backup-upload',
        );
        expect(find.text('当前为只读模式，无法停用备份配置'), findsOneWidget);
        expect(
          _switchValue(tester, 'backup-config-enabled-switch-backup-upload'),
          isTrue,
        );
        expect(
          _textOfKey(tester, 'backup-config-enabled-label-backup-upload'),
          '已启用',
        );
        expect(
          _enabled(tester, 'backup-config-enabled-switch-backup-upload'),
          isTrue,
        );
        expect(_enabled(tester, 'backup-config-delete-backup-upload'), isTrue);
        expect(repo.configs.first.enabled, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'trigger success reports task id, auto-expands tasks and refreshes task list/overview; loading guards duplicate triggers',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        await _open(tester, repo);
        expect(_key('backup-tasks-section-backup-upload'), findsNothing);
        repo.latency = const Duration(milliseconds: 80);
        final Finder trigger = _key('backup-config-trigger-backup-upload');
        await _tapKey(tester, 'backup-config-trigger-backup-upload');
        await tester.pump();
        expect(repo.triggerCalls, 1);
        expect(repo.triggerIds, <String>[demoBackupUploadConfigId]);
        expect(tester.widget<FilledButton>(trigger).onPressed, isNull);
        expect(find.text('正在触发…'), findsOneWidget);
        expect(
          find.descendant(
            of: trigger,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        // Mutual exclusion: switch and delete disabled while trigger pending.
        expect(
          tester
              .widget<Switch>(
                _key('backup-config-enabled-switch-backup-upload'),
              )
              .onChanged,
          isNull,
        );
        expect(_enabled(tester, 'backup-config-delete-backup-upload'), isFalse);
        expect(
          _enabled(tester, 'backup-config-toggle-tasks-backup-upload'),
          isTrue,
        );
        await tester.tap(trigger, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 20));
        expect(repo.triggerCalls, 1);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pumpAndSettle();
        expect(find.text('已创建备份任务（bt-95001）'), findsOneWidget);
        expect(_key('backup-tasks-section-backup-upload'), findsOneWidget);
        expect(_key('backup-task-card-bt-95001'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-task-status-bt-95001'), '排队中');
        expect(_textOfKey(tester, 'backup-task-trigger-bt-95001'), '手动触发');
        expect(
          _textOfKey(tester, 'backup-task-counts-bt-95001'),
          '已完成 0/0 个文件',
        );
        expect(repo.listTasksHistory.last, (
          configId: demoBackupUploadConfigId,
          page: 1,
          pageSize: 10,
        ));
        // Trigger refetches manager status: active count grew from 4 to 5.
        expect(_textOfKey(tester, 'backup-status-active-count'), '5');
        expect(
          _buttonText(tester, 'backup-config-trigger-backup-upload'),
          '立即备份',
        );

        // Trigger again while already expanded: refreshes the same task section.
        repo.latency = Duration.zero;
        final int beforeList = repo.listTasksCalls;
        await _tapAndSettle(tester, 'backup-config-trigger-backup-upload');
        expect(repo.triggerCalls, 2);
        expect(repo.listTasksCalls, beforeList + 1);
        expect(_key('backup-task-card-bt-95002'), findsOneWidget);
        expect(find.text('已创建备份任务（bt-95002）'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'trigger failure shows Core message, keeps config and does not expand tasks',
      (tester) async {
        final FakeBackupRepository repo =
            FakeBackupRepository(latency: Duration.zero)
              ..triggerError = const CoreException(
                code: 'invalid_argument',
                message: '该配置正在传输中，请等待传输完成或暂停后再试',
                retryable: false,
              );
        await _open(tester, repo);
        await _tapAndSettle(tester, 'backup-config-trigger-backup-upload');
        expect(repo.triggerCalls, 1);
        expect(find.text('该配置正在传输中，请等待传输完成或暂停后再试'), findsOneWidget);
        expect(_key('backup-config-card-backup-upload'), findsOneWidget);
        expect(_key('backup-tasks-section-backup-upload'), findsNothing);
        expect(
          _buttonText(tester, 'backup-config-trigger-backup-upload'),
          '立即备份',
        );
        expect(_enabled(tester, 'backup-config-trigger-backup-upload'), isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'delete config asks confirmation with impact text, dismiss keeps; confirm loading guards duplicates, removes card/toasts; failure keeps card and shows Core message',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        await _open(tester, repo);
        await _tapAndSettle(tester, 'backup-config-delete-backup-upload');
        expect(_key('backup-config-delete-dialog'), findsOneWidget);
        expect(find.text('删除备份配置？'), findsOneWidget);
        expect(find.textContaining('工作文档自动备份'), findsWidgets);
        expect(find.textContaining('及其全部任务记录'), findsOneWidget);
        expect(find.textContaining('不会被删除'), findsOneWidget);
        await _tapAndSettle(tester, 'backup-config-delete-dismiss');
        expect(repo.deleteConfigCalls, 0);
        expect(_key('backup-config-card-backup-upload'), findsOneWidget);

        repo.latency = const Duration(milliseconds: 80);
        final Finder deleteUpload = _key('backup-config-delete-backup-upload');
        await _tapKey(tester, 'backup-config-delete-backup-upload');
        await tester.pumpAndSettle();
        await _tapKey(tester, 'backup-config-delete-confirm');
        await tester.pump();
        expect(repo.deleteConfigCalls, 1);
        expect(repo.deleteConfigIds, <String>[demoBackupUploadConfigId]);
        expect(tester.widget<TextButton>(deleteUpload).onPressed, isNull);
        expect(find.text('正在删除…'), findsOneWidget);
        expect(
          find.descendant(
            of: deleteUpload,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        expect(
          _enabled(tester, 'backup-config-trigger-backup-upload'),
          isFalse,
        );
        expect(
          tester
              .widget<Switch>(
                _key('backup-config-enabled-switch-backup-upload'),
              )
              .onChanged,
          isNull,
        );
        await tester.tap(deleteUpload, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 20));
        expect(repo.deleteConfigCalls, 1);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pumpAndSettle();
        expect(find.text('已删除备份配置'), findsOneWidget);
        expect(_key('backup-config-card-backup-upload'), findsNothing);
        expect(_key('backup-config-card-backup-sync'), findsOneWidget);
        expect(find.text('备份配置（1）'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-status-config-count'), '1');

        repo
          ..latency = Duration.zero
          ..deleteConfigError = const CoreException(
            code: 'invalid_argument',
            message: '该配置存在运行中的备份，无法删除',
            retryable: false,
          );
        final Finder deleteSync = _key('backup-config-delete-backup-sync');
        await _tapKey(tester, 'backup-config-delete-backup-sync');
        await tester.pumpAndSettle();
        await _tapAndSettle(tester, 'backup-config-delete-confirm');
        expect(repo.deleteConfigCalls, 2);
        expect(find.text('该配置存在运行中的备份，无法删除'), findsOneWidget);
        expect(_key('backup-config-card-backup-sync'), findsOneWidget);
        expect(tester.widget<TextButton>(deleteSync).onPressed, isNotNull);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Backup tasks: expand, pagination, states and errors', () {
    testWidgets(
      'expand loads page 1; load more appends deduplicated page 2 with loading guard; failure keeps tasks + inline error and retry recovers',
      (tester) async {
        final List<BackupTask> tasks = <BackupTask>[
          for (int i = 1; i <= 12; i++)
            _task(
              id: 't$i',
              status: BackupTaskStatus.completed,
              completed: 1,
              total: 1,
              createdAt: DateTime.utc(
                2026,
                12,
                17,
                3,
              ).subtract(Duration(minutes: i)),
            ),
        ];
        final FakeBackupRepository repo = FakeBackupRepository(
          initialConfigs: <BackupConfig>[_cfg()],
          initialTasks: <String, List<BackupTask>>{'cfg': tasks},
          latency: Duration.zero,
        );
        await _open(tester, repo);
        expect(repo.listTasksCalls, 0);
        await _tapAndSettle(tester, 'backup-config-toggle-tasks-cfg');
        expect(repo.listTasksCalls, 1);
        expect(repo.listTasksHistory.single, (
          configId: 'cfg',
          page: 1,
          pageSize: 10,
        ));
        expect(_key('backup-tasks-section-cfg'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-tasks-count-cfg'), '任务记录（共 12 条）');
        for (int i = 1; i <= 10; i++) {
          expect(_key('backup-task-card-t$i'), findsOneWidget, reason: 't$i');
        }
        expect(_key('backup-task-card-t11'), findsNothing);
        expect(_key('backup-task-card-t12'), findsNothing);
        expect(_enabled(tester, 'backup-tasks-load-more-cfg'), isTrue);

        // Failure on page 2 keeps page 1 and shows inline error + retry label.
        repo.listTasksError = const CoreException(
          code: 'internal',
          message: '加载更多任务失败: 数据库忙',
          retryable: true,
        );
        await _tapAndSettle(tester, 'backup-tasks-load-more-cfg');
        expect(repo.listTasksCalls, 2);
        expect(repo.listTasksHistory.last, (
          configId: 'cfg',
          page: 2,
          pageSize: 10,
        ));
        expect(_key('backup-task-card-t1'), findsOneWidget);
        expect(_key('backup-task-card-t10'), findsOneWidget);
        expect(_key('backup-task-card-t11'), findsNothing);
        expect(_key('backup-tasks-load-more-error-cfg'), findsOneWidget);
        expect(
          _textOfKey(tester, 'backup-tasks-load-more-error-cfg'),
          '加载更多任务失败：加载更多任务失败: 数据库忙',
        );
        expect(find.text('重试加载更多'), findsOneWidget);
        expect(_enabled(tester, 'backup-tasks-load-more-cfg'), isTrue);

        // Retry with latency: loading label disables button, duplicate ignored.
        repo
          ..listTasksError = null
          ..latency = const Duration(milliseconds: 80);
        await _tapKey(tester, 'backup-tasks-load-more-cfg');
        await tester.pump();
        expect(repo.listTasksCalls, 3);
        expect(_enabled(tester, 'backup-tasks-load-more-cfg'), isFalse);
        expect(find.text('正在加载更多…'), findsOneWidget);
        expect(
          find.descendant(
            of: _key('backup-tasks-load-more-cfg'),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        await tester.tap(
          _key('backup-tasks-load-more-cfg'),
          warnIfMissed: false,
        );
        await tester.pump(const Duration(milliseconds: 20));
        expect(repo.listTasksCalls, 3);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pumpAndSettle();
        expect(_key('backup-task-card-t11'), findsOneWidget);
        expect(_key('backup-task-card-t12'), findsOneWidget);
        expect(_key('backup-tasks-load-more-cfg'), findsNothing);
        expect(_key('backup-tasks-load-more-error-cfg'), findsNothing);
        expect(_textOfKey(tester, 'backup-tasks-count-cfg'), '任务记录（共 12 条）');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'tasks initial error shows region error with retry; empty task history shows empty guidance; collapse disposes section',
      (tester) async {
        final FakeBackupRepository repo =
            FakeBackupRepository(
                initialConfigs: <BackupConfig>[_cfg()],
                initialTasks: const <String, List<BackupTask>>{},
                latency: Duration.zero,
              )
              ..listTasksError = const CoreException(
                code: 'internal',
                message: '任务列表加载失败: 存储不可用',
                retryable: true,
              );
        await _open(tester, repo);
        await _tapAndSettle(tester, 'backup-config-toggle-tasks-cfg');
        expect(_key('backup-tasks-error-cfg'), findsOneWidget);
        expect(find.text('任务列表加载失败: 存储不可用'), findsOneWidget);
        expect(_key('backup-tasks-loading-cfg'), findsNothing);
        expect(_key('backup-task-card-t1'), findsNothing);
        repo.listTasksError = null;
        await _tapAndSettle(tester, 'backup-tasks-retry-cfg');
        expect(_key('backup-tasks-error-cfg'), findsNothing);
        expect(_key('backup-tasks-empty-cfg'), findsOneWidget);
        expect(find.text('暂无备份任务'), findsOneWidget);
        expect(find.textContaining('点击「立即备份」创建首个任务'), findsOneWidget);
        expect(_key('backup-tasks-load-more-cfg'), findsNothing);
        expect(repo.listTasksCalls, 2);

        // Collapse removes the section; expanding again triggers a fresh load.
        await _tapAndSettle(tester, 'backup-config-toggle-tasks-cfg');
        expect(_key('backup-tasks-section-cfg'), findsNothing);
        await _tapAndSettle(tester, 'backup-config-toggle-tasks-cfg');
        expect(repo.listTasksCalls, 3);
        expect(_key('backup-tasks-section-cfg'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'task items render localized statuses/triggers/sub-phases/counts/bytes/scan/errors and state-appropriate actions',
      (tester) async {
        final List<BackupTask> tasks = <BackupTask>[
          _task(
            id: 'task-queued',
            status: BackupTaskStatus.queued,
            trigger: BackupTriggerType.manual,
            total: 2,
            createdAt: DateTime.utc(2026, 12, 17, 3, 10),
          ),
          _task(
            id: 'task-preparing',
            status: BackupTaskStatus.preparing,
            subPhase: 'dedup_checking',
            trigger: BackupTriggerType.watch,
            total: 8,
            scanProgress: BackupScanProgress(
              scannedDirs: 4,
              scannedFiles: 37,
              currentDir: r'D:\Docs\design',
              lastScanAt: DateTime.utc(2026, 12, 17, 3, 5, 10),
            ),
          ),
          _task(
            id: 'task-transferring',
            status: BackupTaskStatus.transferring,
            subPhase: 'uploading',
            trigger: BackupTriggerType.poll,
            completed: 3,
            failed: 1,
            skipped: 2,
            total: 10,
            transferredBytes: 1024 * 1024,
            totalBytes: 5 * 1024 * 1024,
            startedAt: DateTime.utc(2026, 12, 17, 3, 0, 5),
          ),
          _task(
            id: 'task-paused',
            status: BackupTaskStatus.paused,
            subPhase: 'preempted',
            completed: 2,
            total: 5,
            transferredBytes: 1024,
            totalBytes: 2048,
          ),
          _task(
            id: 'task-completed',
            status: BackupTaskStatus.completed,
            completed: 12,
            skipped: 3,
            total: 12,
            transferredBytes: 12 * 1024 * 1024,
            totalBytes: 12 * 1024 * 1024,
            completedAt: DateTime.utc(2026, 12, 17, 2, 22),
          ),
          _task(
            id: 'task-partial',
            status: BackupTaskStatus.partiallyCompleted,
            completed: 8,
            failed: 2,
            skipped: 1,
            total: 10,
            transferredBytes: 8 * 1024 * 1024,
            totalBytes: 10 * 1024 * 1024,
            errorMessage: '部分文件上传失败',
          ),
          _task(
            id: 'task-cancelled',
            status: BackupTaskStatus.cancelled,
            completed: 1,
            total: 5,
          ),
          _task(
            id: 'task-failed',
            status: BackupTaskStatus.failed,
            completed: 1,
            failed: 3,
            total: 4,
            errorMessage: '扫描本地目录失败: 拒绝访问',
            completedAt: DateTime.utc(2026, 12, 17, 2, 10, 30),
          ),
          _task(
            id: 'task-unknown',
            status: BackupTaskStatus.unknown,
            rawStatus: 'future_state',
            trigger: BackupTriggerType.unknown,
            rawTrigger: 'cosmic',
            createdAt: DateTime.utc(2026, 12, 17, 1),
          ),
        ];
        final FakeBackupRepository repo = FakeBackupRepository(
          initialConfigs: <BackupConfig>[_cfg()],
          initialTasks: <String, List<BackupTask>>{'cfg': tasks},
          latency: Duration.zero,
        );
        await _open(tester, repo, size: const Size(1440, 1500));
        await _tapAndSettle(tester, 'backup-config-toggle-tasks-cfg');
        expect(_textOfKey(tester, 'backup-tasks-count-cfg'), '任务记录（共 9 条）');
        const Map<String, String> statusLabels = <String, String>{
          'task-queued': '排队中',
          'task-preparing': '准备中',
          'task-transferring': '传输中',
          'task-paused': '已暂停',
          'task-completed': '已完成',
          'task-partial': '部分完成',
          'task-cancelled': '已取消',
          'task-failed': '失败',
          'task-unknown': '未知状态（future_state）',
        };
        for (final MapEntry<String, String> entry in statusLabels.entries) {
          expect(
            _textOfKey(tester, 'backup-task-status-${entry.key}'),
            entry.value,
            reason: entry.key,
          );
        }
        expect(_textOfKey(tester, 'backup-task-trigger-task-queued'), '手动触发');
        expect(
          _textOfKey(tester, 'backup-task-trigger-task-preparing'),
          '监听触发',
        );
        expect(
          _textOfKey(tester, 'backup-task-trigger-task-transferring'),
          '轮询触发',
        );
        expect(
          _textOfKey(tester, 'backup-task-trigger-task-unknown'),
          '未知触发（cosmic）',
        );
        expect(
          _textOfKey(tester, 'backup-task-subphase-task-preparing'),
          '阶段：去重检查中',
        );
        expect(
          _textOfKey(tester, 'backup-task-subphase-task-transferring'),
          '阶段：上传中',
        );
        expect(
          _textOfKey(tester, 'backup-task-subphase-task-paused'),
          '阶段：已挂起（等待恢复）',
        );
        expect(_key('backup-task-subphase-task-queued'), findsNothing);
        expect(
          _textOfKey(tester, 'backup-task-counts-task-transferring'),
          '已完成 3/10 个文件',
        );
        expect(
          _textOfKey(tester, 'backup-task-failed-task-transferring'),
          '失败 1',
        );
        expect(
          _textOfKey(tester, 'backup-task-skipped-task-transferring'),
          '跳过 2',
        );
        expect(
          _textOfKey(tester, 'backup-task-bytes-task-transferring'),
          '已传输 ${AppFormatters.bytes(1024 * 1024)} / ${AppFormatters.bytes(5 * 1024 * 1024)}',
        );
        expect(
          _textOfKey(tester, 'backup-task-percent-task-transferring'),
          '20%',
        );
        expect(
          _textOfKey(tester, 'backup-task-percent-task-completed'),
          '100%',
        );
        expect(
          _textOfKey(tester, 'backup-task-created-task-queued'),
          '创建于 ${AppFormatters.dateTime(DateTime.utc(2026, 12, 17, 3, 10))}',
        );
        expect(
          _textOfKey(tester, 'backup-task-completed-task-completed'),
          '完成于 ${AppFormatters.dateTime(DateTime.utc(2026, 12, 17, 2, 22))}',
        );
        expect(_key('backup-task-scan-task-preparing'), findsOneWidget);
        expect(
          _textOfKey(tester, 'backup-task-scan-count-task-preparing'),
          '已扫描 4 个目录、37 个文件',
        );
        expect(
          _textOfKey(tester, 'backup-task-scan-dir-task-preparing'),
          r'当前目录：D:\Docs\design',
        );
        expect(
          _textOfKey(tester, 'backup-task-scan-last-task-preparing'),
          '最近扫描：${AppFormatters.dateTime(DateTime.utc(2026, 12, 17, 3, 5, 10))}',
        );
        expect(_key('backup-task-scan-task-queued'), findsNothing);
        expect(
          _textOfKey(tester, 'backup-task-error-text-task-partial'),
          '部分文件上传失败',
        );
        expect(
          _textOfKey(tester, 'backup-task-error-text-task-failed'),
          '扫描本地目录失败: 拒绝访问',
        );
        expect(_key('backup-task-error-task-completed'), findsNothing);

        // queued/preparing/transferring: pause + cancel
        for (final String id in <String>[
          'task-queued',
          'task-preparing',
          'task-transferring',
        ]) {
          expect(_key('backup-task-pause-$id'), findsOneWidget, reason: id);
          expect(_key('backup-task-cancel-$id'), findsOneWidget, reason: id);
          expect(_key('backup-task-resume-$id'), findsNothing, reason: id);
          expect(_key('backup-task-delete-$id'), findsNothing, reason: id);
        }
        // paused: resume + cancel, no pause/delete (Core only deletes terminal)
        expect(_key('backup-task-resume-task-paused'), findsOneWidget);
        expect(_key('backup-task-cancel-task-paused'), findsOneWidget);
        expect(_key('backup-task-pause-task-paused'), findsNothing);
        expect(_key('backup-task-delete-task-paused'), findsNothing);
        // terminal: delete only
        for (final String id in <String>[
          'task-completed',
          'task-partial',
          'task-cancelled',
          'task-failed',
        ]) {
          expect(_key('backup-task-delete-$id'), findsOneWidget, reason: id);
          expect(_key('backup-task-pause-$id'), findsNothing, reason: id);
          expect(_key('backup-task-resume-$id'), findsNothing, reason: id);
          expect(_key('backup-task-cancel-$id'), findsNothing, reason: id);
        }
        // unknown: no actions, hint only
        expect(_key('backup-task-unsupported-task-unknown'), findsOneWidget);
        expect(_key('backup-task-pause-task-unknown'), findsNothing);
        expect(_key('backup-task-delete-task-unknown'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Backup task operations', () {
    testWidgets(
      'pause/resume/cancel/delete succeed with loading guards, status reload, toasts and confirm dialog; manager overview refreshes',
      (tester) async {
        final List<BackupTask> tasks = <BackupTask>[
          _task(
            id: 't-active',
            status: BackupTaskStatus.transferring,
            total: 3,
            completed: 1,
          ),
          _task(id: 't-paused', status: BackupTaskStatus.paused, total: 2),
          _task(
            id: 't-done',
            status: BackupTaskStatus.completed,
            total: 1,
            completed: 1,
          ),
        ];
        final FakeBackupRepository repo = FakeBackupRepository(
          initialConfigs: <BackupConfig>[_cfg()],
          initialTasks: <String, List<BackupTask>>{'cfg': tasks},
          latency: Duration.zero,
        );
        await _open(tester, repo);
        expect(_textOfKey(tester, 'backup-status-active-count'), '2');
        await _tapAndSettle(tester, 'backup-config-toggle-tasks-cfg');

        // Pause with latency: button disabled + label/spinner, duplicate ignored.
        repo.latency = const Duration(milliseconds: 80);
        final Finder pauseActive = _key('backup-task-pause-t-active');
        await _tapKey(tester, 'backup-task-pause-t-active');
        await tester.pump();
        expect(repo.pauseTaskCalls, 1);
        expect(repo.pauseTaskIds, <String>['t-active']);
        expect(tester.widget<TextButton>(pauseActive).onPressed, isNull);
        expect(find.text('正在暂停…'), findsOneWidget);
        expect(
          find.descendant(
            of: pauseActive,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        // Other task actions disabled while one task op is in flight.
        expect(_enabled(tester, 'backup-task-cancel-t-active'), isFalse);
        expect(_enabled(tester, 'backup-task-resume-t-paused'), isFalse);
        await tester.tap(pauseActive, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 20));
        expect(repo.pauseTaskCalls, 1);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pumpAndSettle();
        expect(find.text('已暂停备份任务'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-task-status-t-active'), '已暂停');
        expect(_key('backup-task-resume-t-active'), findsOneWidget);
        expect(_key('backup-task-pause-t-active'), findsNothing);
        // refresh loaded page 1 after mutation
        expect(repo.listTasksHistory.length, 2);
        expect(repo.listTasksHistory.last, (
          configId: 'cfg',
          page: 1,
          pageSize: 10,
        ));
        // Overview active task count is recomputed: active queue=0 paused=2.
        expect(_textOfKey(tester, 'backup-status-active-count'), '2');

        // Resume the originally paused task
        repo.latency = Duration.zero;
        await _tapAndSettle(tester, 'backup-task-resume-t-paused');
        expect(repo.resumeTaskCalls, 1);
        expect(repo.resumeTaskIds, <String>['t-paused']);
        expect(find.text('已恢复备份任务'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-task-status-t-paused'), '排队中');
        expect(_key('backup-task-pause-t-paused'), findsOneWidget);
        expect(_key('backup-task-resume-t-paused'), findsNothing);

        // Cancel a paused task directly (no confirmation dialog).
        await _tapAndSettle(tester, 'backup-task-cancel-t-active');
        expect(repo.cancelTaskCalls, 1);
        expect(repo.cancelTaskIds, <String>['t-active']);
        expect(find.text('已取消备份任务'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-task-status-t-active'), '已取消');
        expect(_key('backup-task-cancel-t-active'), findsNothing);
        expect(_key('backup-task-delete-t-active'), findsOneWidget);

        // Delete terminal task: dismiss then confirm with loading spinner.
        await _tapAndSettle(tester, 'backup-task-delete-t-done');
        expect(_key('backup-task-delete-dialog'), findsOneWidget);
        expect(find.text('删除任务记录？'), findsOneWidget);
        expect(find.textContaining('不会删除已备份到网盘或本地的文件'), findsOneWidget);
        await _tapAndSettle(tester, 'backup-task-delete-dismiss');
        expect(repo.deleteTaskCalls, 0);
        expect(_key('backup-task-card-t-done'), findsOneWidget);

        await _tapKey(tester, 'backup-task-delete-t-done');
        await tester.pumpAndSettle();
        await _tapKey(tester, 'backup-task-delete-confirm');
        await tester.pumpAndSettle();
        expect(repo.deleteTaskCalls, 1);
        expect(repo.deleteTaskIds, <String>['t-done']);
        expect(find.text('已删除任务记录'), findsOneWidget);
        expect(_key('backup-task-card-t-done'), findsNothing);
        expect(_key('backup-task-card-t-paused'), findsOneWidget);
        expect(_key('backup-task-card-t-active'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-tasks-count-cfg'), '任务记录（共 2 条）');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'task pause/resume/cancel/delete failures show Core messages, keep tasks/state and re-enable actions',
      (tester) async {
        final List<BackupTask> tasks = <BackupTask>[
          _task(id: 't-active', status: BackupTaskStatus.queued, total: 2),
          _task(id: 't-paused', status: BackupTaskStatus.paused, total: 2),
          _task(
            id: 't-done',
            status: BackupTaskStatus.completed,
            total: 1,
            completed: 1,
          ),
        ];
        final FakeBackupRepository repo = FakeBackupRepository(
          initialConfigs: <BackupConfig>[_cfg()],
          initialTasks: <String, List<BackupTask>>{'cfg': tasks},
          latency: Duration.zero,
        );
        await _open(tester, repo);
        await _tapAndSettle(tester, 'backup-config-toggle-tasks-cfg');
        repo
          ..pauseTaskError = const CoreException(
            code: 'invalid_argument',
            message: '暂停失败: 任务状态已变化',
            retryable: false,
          )
          ..resumeTaskError = const CoreException(
            code: 'invalid_argument',
            message: '恢复失败: 任务不存在',
            retryable: false,
          )
          ..cancelTaskError = const CoreException(
            code: 'invalid_argument',
            message: '取消失败: 任务已结束',
            retryable: false,
          )
          ..deleteTaskError = const CoreException(
            code: 'invalid_argument',
            message: '删除失败: 任务记录不存在',
            retryable: false,
          );
        await _tapAndSettle(tester, 'backup-task-pause-t-active');
        expect(find.text('暂停失败: 任务状态已变化'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-task-status-t-active'), '排队中');
        expect(_enabled(tester, 'backup-task-pause-t-active'), isTrue);
        expect(_buttonText(tester, 'backup-task-pause-t-active'), '暂停');
        expect(
          repo.listTasksHistory.length,
          1,
          reason: 'failed action does not reload',
        );

        await _tapAndSettle(tester, 'backup-task-resume-t-paused');
        expect(find.text('恢复失败: 任务不存在'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-task-status-t-paused'), '已暂停');
        expect(_enabled(tester, 'backup-task-resume-t-paused'), isTrue);

        await _tapAndSettle(tester, 'backup-task-cancel-t-active');
        expect(find.text('取消失败: 任务已结束'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-task-status-t-active'), '排队中');
        expect(_enabled(tester, 'backup-task-cancel-t-active'), isTrue);

        await _tapAndSettle(tester, 'backup-task-delete-t-done');
        await _tapAndSettle(tester, 'backup-task-delete-confirm');
        expect(find.text('删除失败: 任务记录不存在'), findsOneWidget);
        expect(_key('backup-task-card-t-done'), findsOneWidget);
        expect(_enabled(tester, 'backup-task-delete-t-done'), isTrue);
        expect(repo.pauseTaskCalls, 1);
        expect(repo.resumeTaskCalls, 1);
        expect(repo.cancelTaskCalls, 1);
        expect(repo.deleteTaskCalls, 1);
        expect(
          repo.listTasksHistory.length,
          1,
          reason: 'failed actions do not reload the task list',
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Create backup config dialog', () {
    testWidgets(
      'dialog defaults, validation blocks invalid input locally, cancel sends nothing, submit loading guards, success closes/creates/refreshes/toasts',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          seedDemo: false,
          latency: Duration.zero,
        );
        await _open(tester, repo);
        await _tapAndSettle(tester, 'backup-new-button');
        expect(_key('backup-create-dialog'), findsOneWidget);
        expect(_key('backup-create-name-field'), findsOneWidget);
        expect(_key('backup-create-local-path-field'), findsOneWidget);
        expect(_key('backup-create-remote-path-field'), findsOneWidget);
        expect(
          tester
              .widget<TextField>(_key('backup-create-remote-path-field'))
              .controller
              ?.text,
          '/',
        );
        expect(
          tester
              .widget<ChoiceChip>(_key('backup-create-direction-upload'))
              .selected,
          isTrue,
        );
        expect(
          tester
              .widget<ChoiceChip>(_key('backup-create-direction-download'))
              .selected,
          isFalse,
        );
        expect(
          tester
              .widget<ChoiceChip>(_key('backup-create-direction-sync'))
              .selected,
          isFalse,
        );
        expect(
          tester.widget<Switch>(_key('backup-create-encrypt-switch')).value,
          isFalse,
        );
        expect(_textOfKey(tester, 'backup-create-direction-desc'), '本地 → 云端');
        expect(
          find.byKey(const ValueKey('backup-create-sync-note')),
          findsOneWidget,
        );
        expect(find.textContaining('双向同步为高级特性'), findsOneWidget);
        expect(
          find.textContaining('高级选项默认使用 Core 默认值'),
          findsOneWidget,
        );
        expect(_key('backup-create-advanced-toggle'), findsOneWidget);
        expect(_key('backup-create-advanced-panel'), findsNothing);
        expect(
          _textOfKey(tester, 'backup-create-advanced-summary'),
          '已自定义 0 项',
        );
        expect(
          find.byKey(const ValueKey('backup-create-no-key-hint')),
          findsNothing,
        );

        // Cancel sends no request.
        await _tapAndSettle(tester, 'backup-create-cancel');
        expect(_key('backup-create-dialog'), findsNothing);
        expect(repo.createConfigCalls, 0);
        expect(_key('backup-configs-empty'), findsOneWidget);

        await _tapAndSettle(tester, 'backup-new-button');
        // Empty required fields
        await _tapAndSettle(tester, 'backup-create-submit');
        expect(find.text('请输入配置名称'), findsOneWidget);
        expect(find.text('请输入本地路径'), findsOneWidget);
        expect(repo.createConfigCalls, 0);
        expect(_key('backup-create-dialog'), findsOneWidget);

        // Relative local path blocked; cloud path must start with /
        await tester.enterText(_key('backup-create-name-field'), '我的下载备份');
        await tester.enterText(
          _key('backup-create-local-path-field'),
          'relative/path',
        );
        await tester.enterText(
          _key('backup-create-remote-path-field'),
          'no-slash',
        );
        await tester.pump();
        await _tapAndSettle(tester, 'backup-create-submit');
        expect(find.text('请输入绝对路径（以 / 或盘符开头）'), findsOneWidget);
        expect(find.text('云端路径必须以 / 开头'), findsOneWidget);
        expect(repo.createConfigCalls, 0);
        expect(_key('backup-create-dialog'), findsOneWidget);

        // Valid absolute inputs; select download + encryption.
        await tester.enterText(
          _key('backup-create-local-path-field'),
          r'  D:\Docs\Inbox  ',
        );
        await tester.enterText(
          _key('backup-create-remote-path-field'),
          ' /备份/收件箱 ',
        );
        await _tapAndSettle(tester, 'backup-create-direction-download');
        expect(
          tester
              .widget<ChoiceChip>(_key('backup-create-direction-download'))
              .selected,
          isTrue,
        );
        expect(_textOfKey(tester, 'backup-create-direction-desc'), '云端 → 本地');
        await _tapAndSettle(tester, 'backup-create-encrypt-switch');
        expect(
          tester.widget<Switch>(_key('backup-create-encrypt-switch')).value,
          isTrue,
        );
        repo.latency = const Duration(milliseconds: 80);
        final Finder submit = _key('backup-create-submit');
        await _tapKey(tester, 'backup-create-submit');
        await tester.pump();
        expect(repo.createConfigCalls, 1);
        expect(tester.widget<FilledButton>(submit).onPressed, isNull);
        expect(find.text('正在创建…'), findsOneWidget);
        expect(
          find.descendant(
            of: submit,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        expect(
          tester.widget<TextField>(_key('backup-create-name-field')).enabled,
          isFalse,
        );
        expect(
          tester
              .widget<TextField>(_key('backup-create-local-path-field'))
              .enabled,
          isFalse,
        );
        expect(_enabled(tester, 'backup-create-cancel'), isFalse);
        expect(
          tester
              .widget<ChoiceChip>(_key('backup-create-direction-sync'))
              .onSelected,
          isNull,
        );
        expect(
          tester.widget<Switch>(_key('backup-create-encrypt-switch')).onChanged,
          isNull,
        );
        await tester.tap(submit, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 20));
        expect(repo.createConfigCalls, 1);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pumpAndSettle();
        expect(_key('backup-create-dialog'), findsNothing);
        expect(repo.createHistory, hasLength(1));
        expect(repo.createHistory.single.name, '我的下载备份');
        expect(repo.createHistory.single.localPath, r'D:\Docs\Inbox');
        expect(repo.createHistory.single.remotePath, '/备份/收件箱');
        expect(repo.createHistory.single.direction, BackupDirection.download);
        expect(repo.createHistory.single.encryptEnabled, isTrue);
        expect(repo.configs.single.id, 'backup-90001');
        expect(repo.configs.single.name, '我的下载备份');
        expect(repo.configs.single.localPath, r'D:\Docs\Inbox');
        expect(repo.configs.single.remotePath, '/备份/收件箱');
        expect(repo.configs.single.direction, BackupDirection.download);
        expect(repo.configs.single.encryptEnabled, isTrue);
        expect(find.text('备份配置已创建'), findsOneWidget);
        expect(_key('backup-config-card-backup-90001'), findsOneWidget);
        expect(
          _textOfKey(tester, 'backup-config-direction-backup-90001'),
          '下载备份',
        );
        expect(
          _key('backup-config-encrypt-badge-backup-90001'),
          findsOneWidget,
        );
        expect(find.text('备份配置（1）'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-status-config-count'), '1');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'create failure keeps dialog/input/direction/encrypt with inline Core message and retry succeeds; sync create warnings show a warning dialog',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          seedDemo: false,
          latency: Duration.zero,
        );
        await _open(tester, repo);
        await _tapAndSettle(tester, 'backup-new-button');
        await tester.enterText(_key('backup-create-name-field'), '同步素材');
        await tester.enterText(
          _key('backup-create-local-path-field'),
          r'D:\Assets',
        );
        await tester.enterText(_key('backup-create-remote-path-field'), '/素材');
        await _tapAndSettle(tester, 'backup-create-direction-sync');
        expect(_textOfKey(tester, 'backup-create-direction-desc'), '本地 ↔ 云端');
        await _tapAndSettle(tester, 'backup-create-encrypt-switch');
        repo.createError = const CoreException(
          code: 'invalid_argument',
          message: '本地路径不存在或无法访问: D:\\Assets',
          retryable: false,
        );
        await _tapAndSettle(tester, 'backup-create-submit');
        expect(repo.createConfigCalls, 1);
        expect(_key('backup-create-dialog'), findsOneWidget);
        expect(_key('backup-create-error'), findsOneWidget);
        expect(
          _textOfKey(tester, 'backup-create-error-text'),
          '本地路径不存在或无法访问: D:\\Assets',
        );
        expect(
          tester
              .widget<TextField>(_key('backup-create-name-field'))
              .controller
              ?.text,
          '同步素材',
        );
        expect(
          tester
              .widget<TextField>(_key('backup-create-local-path-field'))
              .controller
              ?.text,
          r'D:\Assets',
        );
        expect(
          tester
              .widget<TextField>(_key('backup-create-remote-path-field'))
              .controller
              ?.text,
          '/素材',
        );
        expect(
          tester
              .widget<ChoiceChip>(_key('backup-create-direction-sync'))
              .selected,
          isTrue,
        );
        expect(
          tester.widget<Switch>(_key('backup-create-encrypt-switch')).value,
          isTrue,
        );
        expect(_enabled(tester, 'backup-create-submit'), isTrue);
        expect(_enabled(tester, 'backup-create-cancel'), isTrue);
        expect(repo.configs, isEmpty);

        repo
          ..createError = null
          ..createWarnings = <String>[
            'Watch 触发时使用隐式 LocalWins（不检查远端），仅 Poll/手动触发时使用 NewerWins 策略。',
            '第二条重要提示',
          ];
        await _tapAndSettle(tester, 'backup-create-submit');
        expect(repo.createConfigCalls, 2);
        expect(_key('backup-create-dialog'), findsNothing);
        expect(_key('backup-create-warnings-dialog'), findsOneWidget);
        expect(find.text('配置已创建，请留意以下提示'), findsOneWidget);
        expect(
          _textOfKey(tester, 'backup-create-warning-0'),
          contains('隐式 LocalWins'),
        );
        expect(_textOfKey(tester, 'backup-create-warning-1'), '第二条重要提示');
        expect(find.text('备份配置已创建'), findsWidgets);
        await _tapAndSettle(tester, 'backup-create-warnings-close');
        expect(_key('backup-create-warnings-dialog'), findsNothing);
        expect(_key('backup-config-card-backup-90001'), findsOneWidget);
        expect(
          _textOfKey(tester, 'backup-config-direction-backup-90001'),
          '双向同步',
        );
        expect(repo.configs.single.direction, BackupDirection.sync);
        expect(repo.configs.single.encryptEnabled, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'no encryption key: overview shows missing-key hint and create dialog warns but still allows creating config with encryption',
      (tester) async {
        final FakeBackupRepository repo =
            FakeBackupRepository(seedDemo: false, latency: Duration.zero)
              ..encryptionEnabled = false
              ..encryptionHasKey = false
              ..encryptionKeyCreatedAt = null;
        await _open(tester, repo);
        expect(_textOfKey(tester, 'backup-status-encryption-enabled'), '未启用');
        expect(_textOfKey(tester, 'backup-status-encryption-key'), '无密钥');
        expect(_textOfKey(tester, 'backup-status-encryption-key-created'), '—');
        expect(_key('backup-encryption-no-key-hint'), findsOneWidget);
        expect(find.textContaining('尚未配置备份加密密钥'), findsWidgets);
        await _tapAndSettle(tester, 'backup-new-button');
        expect(_key('backup-create-no-key-hint'), findsOneWidget);
        expect(find.textContaining('当前尚无备份加密密钥'), findsOneWidget);
        expect(
          find.descendant(
            of: _key('backup-create-no-key-hint'),
            matching: find.textContaining('管理加密密钥'),
          ),
          findsOneWidget,
        );
        // No key-generation controls exist in the dialog/page.
        await tester.enterText(_key('backup-create-name-field'), '加密备份');
        await tester.enterText(
          _key('backup-create-local-path-field'),
          '/home/user/secure',
        );
        await _tapAndSettle(tester, 'backup-create-encrypt-switch');
        await _tapAndSettle(tester, 'backup-create-submit');
        expect(_key('backup-create-dialog'), findsNothing);
        expect(_key('backup-create-warnings-dialog'), findsNothing);
        expect(repo.createHistory.single.encryptEnabled, isTrue);
        expect(
          _key('backup-config-encrypt-badge-backup-90001'),
          findsOneWidget,
        );
        expect(_key('backup-config-card-backup-90001'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Refresh, layout & account isolation', () {
    testWidgets(
      'refresh button + pull-to-refresh reload overview/configs/expanded tasks; failure keeps data and shows SnackBar',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        await _open(tester, repo);
        await _tapAndSettle(tester, 'backup-config-toggle-tasks-backup-upload');
        expect(repo.listTasksCalls, 1);
        expect(repo.managerStatusCalls, 1);
        expect(repo.encryptionStatusCalls, 1);
        expect(repo.listConfigsCalls, 1);

        repo
          ..latency = const Duration(milliseconds: 80)
          ..managerStatusOverride = const BackupManagerStatus(
            configCount: 2,
            activeTaskCount: 9,
            watcherRunning: false,
            watchedPathCount: 0,
            pollScheduleCount: 0,
            encryptionEnabled: false,
          )
          ..encryptionStatusOverride = BackupEncryptionStatus(
            enabled: false,
            hasKey: false,
            algorithm: 'FutureAlgo',
            keyCreatedAt: DateTime.utc(2026, 12, 18, 1),
          );
        repo.replaceConfigs(<BackupConfig>[
          ...repo.configs,
          _cfg(
            id: 'cfg-new',
            name: '刷新后的新配置',
            localPath: '/fresh/local',
            remotePath: '/fresh/remote',
            direction: BackupDirection.download,
          ),
        ]);
        final Finder refresh = _key('backup-refresh-button');
        await _tapKey(tester, 'backup-refresh-button');
        await tester.pump();
        expect(_enabled(tester, 'backup-refresh-button'), isFalse);
        expect(
          find.descendant(
            of: refresh,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        // Old data remains rendered while refreshing (no skeleton).
        expect(_key('backup-configs-skeleton'), findsNothing);
        expect(_key('backup-config-card-backup-upload'), findsOneWidget);
        await tester.tap(refresh, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 20));
        expect(repo.managerStatusCalls, 2);
        expect(repo.encryptionStatusCalls, 2);
        expect(repo.listConfigsCalls, 2);
        expect(repo.listTasksCalls, 2);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pumpAndSettle();
        expect(_key('backup-config-card-cfg-new'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-config-name-cfg-new'), '刷新后的新配置');
        expect(_textOfKey(tester, 'backup-status-active-count'), '9');
        expect(_textOfKey(tester, 'backup-status-watcher'), '已停止');
        expect(_textOfKey(tester, 'backup-status-encryption-enabled'), '未启用');
        expect(_textOfKey(tester, 'backup-status-encryption-key'), '无密钥');
        expect(
          _textOfKey(tester, 'backup-status-encryption-algorithm'),
          'FutureAlgo',
        );
        expect(
          _textOfKey(tester, 'backup-status-encryption-key-created'),
          AppFormatters.dateTime(DateTime.utc(2026, 12, 18, 1)),
        );
        expect(_enabled(tester, 'backup-refresh-button'), isTrue);

        // Failure on refresh: SnackBar, previous data/cards stay, no error/skeleton state.
        repo
          ..latency = Duration.zero
          ..listConfigsError = const CoreException(
            code: 'internal',
            message: '刷新备份配置失败: 核心忙',
            retryable: true,
          );
        await _tapAndSettle(tester, 'backup-refresh-button');
        expect(repo.listConfigsCalls, 3);
        expect(find.text('刷新备份配置失败: 核心忙'), findsOneWidget);
        expect(_key('backup-config-card-cfg-new'), findsOneWidget);
        expect(_key('backup-configs-error'), findsNothing);
        expect(_key('backup-configs-skeleton'), findsNothing);
        expect(_key('backup-manager-status-error'), findsNothing);

        // Pull-to-refresh: clear error, replace configs, drag backup-list down.
        repo
          ..listConfigsError = null
          ..replaceConfigs(<BackupConfig>[
            _cfg(
              id: 'cfg-pulled',
              name: '下拉刷新配置',
              localPath: '/pull/local',
              remotePath: '/pull/remote',
            ),
          ]);
        await tester.drag(_key('backup-list'), const Offset(0, 350));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(repo.listConfigsCalls, 4);
        expect(_key('backup-config-card-cfg-pulled'), findsOneWidget);
        expect(_key('backup-config-card-cfg-new'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'phone 400x860 fits overview, cards, expanded task history and scrolling create dialog without overflow',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        await _open(tester, repo, size: const Size(400, 860));
        expect(_key('backup-page'), findsOneWidget);
        expect(tester.widget(_key('backup-new-button')), isA<IconButton>());
        expect(tester.widget(_key('backup-refresh-button')), isA<IconButton>());
        expect(_key('backup-manager-status-panel'), findsOneWidget);
        expect(_key('backup-encryption-status-panel'), findsOneWidget);
        // Records panel sits above configs; scroll the lazy list to the card.
        await tester.scrollUntilVisible(
          _key('backup-config-card-backup-upload'),
          220,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(_key('backup-config-card-backup-upload'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await _tapAndSettle(tester, 'backup-config-toggle-tasks-backup-upload');
        expect(_key('backup-tasks-section-backup-upload'), findsOneWidget);
        expect(_key('backup-task-card-bt-upload-transferring'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _tapKey(tester, 'backup-tasks-load-more-backup-upload');
        await tester.pumpAndSettle();
        expect(_key('backup-task-card-bt-upload-completed-4'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Open create dialog on phone: fields wrap, dialog scrolls, cancel visible.
        await _tapAndSettle(tester, 'backup-new-button');
        expect(_key('backup-create-dialog'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.enterText(
          _key('backup-create-name-field'),
          '手机上的一个较长备份配置名称用于验证布局不会溢出',
        );
        await tester.enterText(
          _key('backup-create-local-path-field'),
          r'D:\VeryLongFolderName\Nested\Docs',
        );
        await tester.enterText(
          _key('backup-create-remote-path-field'),
          '/一个较长云端路径/嵌套目录/自动备份',
        );
        await _tapAndSettle(tester, 'backup-create-direction-sync');
        expect(tester.takeException(), isNull);
        await _tapAndSettle(tester, 'backup-create-encrypt-switch');
        expect(tester.takeException(), isNull);
        // Cancel action remains reachable in the scrollable AlertDialog.
        await _tapAndSettle(tester, 'backup-create-cancel');
        expect(_key('backup-create-dialog'), findsNothing);
        expect(repo.createConfigCalls, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'switching accounts disposes the old backup repository/providers and shows only the new account configs',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          additionalAccounts: const <AuthUser>[_secondUser],
        );
        final List<FakeBackupRepository> repos = <FakeBackupRepository>[];
        final List<bool> disposed = <bool>[];
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1100),
          overrides: <Override>[
            authRepositoryProvider.overrideWithValue(auth),
            backupRepositoryProvider.overrideWith((Ref ref) {
              final int index = repos.length;
              final FakeBackupRepository repo = FakeBackupRepository(
                initialConfigs: <BackupConfig>[
                  _cfg(
                    id: 'account-config-$index',
                    name: index == 0 ? '旧账号备份配置' : '新账号备份配置',
                  ),
                ],
                initialTasks: const <String, List<BackupTask>>{},
                latency: Duration.zero,
              );
              repos.add(repo);
              disposed.add(false);
              ref.onDispose(() => disposed[index] = true);
              return repo;
            }),
          ],
        );
        await goTo(tester, harness, '/backup');
        expect(find.text('旧账号备份配置'), findsOneWidget);
        expect(find.text('新账号备份配置'), findsNothing);
        expect(repos, hasLength(1));
        expect(repos.first.listConfigsCalls, 1);
        expect(disposed.first, isFalse);
        expect(tester.takeException(), isNull);

        await tester.tap(
          find.byKey(const ValueKey<String>('sidebar-account-card')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('account-switch-button-200002')),
        );
        await tester.pumpAndSettle();
        expect(harness.container.read(authUserProvider)?.uid, '200002');
        expect(disposed.first, isTrue);
        expect(repos.length, greaterThanOrEqualTo(2));
        expect(find.text('旧账号备份配置'), findsNothing);
        await goTo(tester, harness, '/backup');
        expect(find.text('新账号备份配置'), findsOneWidget);
        expect(find.text('旧账号备份配置'), findsNothing);
        final FakeBackupRepository active =
            harness.container.read(backupRepositoryProvider)
                as FakeBackupRepository;
        expect(active, isNot(same(repos.first)));
        expect(
          repos.first.listConfigsCalls,
          1,
          reason: 'old repository is not reused',
        );
        expect(
          _key('backup-config-card-${active.configs.single.id}'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'logout and re-login dispose backup state and reload fresh configs for the new session',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          cookieUser: demoAuthUser,
        );
        final List<FakeBackupRepository> repos = <FakeBackupRepository>[];
        final List<bool> disposed = <bool>[];
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1100),
          overrides: <Override>[
            authRepositoryProvider.overrideWithValue(auth),
            backupRepositoryProvider.overrideWith((Ref ref) {
              final int index = repos.length;
              final FakeBackupRepository repo = FakeBackupRepository(
                initialConfigs: <BackupConfig>[
                  _cfg(
                    id: 'session-config-$index',
                    name: index == 0 ? '登出前备份配置' : '重登后备份配置',
                  ),
                ],
                initialTasks: const <String, List<BackupTask>>{},
                latency: Duration.zero,
              );
              repos.add(repo);
              disposed.add(false);
              ref.onDispose(() => disposed[index] = true);
              return repo;
            }),
          ],
        );
        await goTo(tester, harness, '/backup');
        expect(find.text('登出前备份配置'), findsOneWidget);
        expect(repos, hasLength(1));
        await harness.container.read(authControllerProvider.notifier).logout();
        await tester.pumpAndSettle();
        expect(find.byType(LoginPage), findsOneWidget);
        expect(disposed.first, isTrue);
        await tester.tap(
          find.byKey(const ValueKey<String>('login-tab-cookie')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey<String>('login-cookie-field')),
          'BDUSS=relogin-backup',
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('login-cookie-submit')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(LoginPage), findsNothing);
        expect(repos.length, greaterThan(1));
        await goTo(tester, harness, '/backup');
        expect(find.text('重登后备份配置'), findsOneWidget);
        expect(find.text('登出前备份配置'), findsNothing);
        expect(repos.first.listConfigsCalls, 1);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
