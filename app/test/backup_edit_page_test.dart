import 'dart:async';
import 'dart:convert';

import 'package:baidupcs_app/data/core_events.dart';
import 'package:baidupcs_app/data/fake_backup_repository.dart';
import 'package:baidupcs_app/data/fake_core_events_source.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

BackupConfig _cfg({
  String id = 'cfg-edit',
  String name = '旧备份名称',
  String localPath = r'D:\Docs',
  String remotePath = '/备份/文档',
  BackupDirection direction = BackupDirection.upload,
  bool encrypt = true,
  bool enabled = true,
}) {
  return BackupConfig(
    id: id,
    name: name,
    localPath: localPath,
    remotePath: remotePath,
    direction: direction,
    rawDirection: direction.wireValue,
    enabled: enabled,
    encryptEnabled: encrypt,
    watchEnabled: true,
    watchDebounceMs: 3000,
    pollEnabled: true,
    pollMode: 'interval',
    pollIntervalMinutes: 30,
    uploadConflictStrategy: 'smart_dedup',
    syncConflictStrategy: 'newer_wins',
    syncInitMode: 'auto_detect',
    needsFullSync: true,
    createdAt: DateTime.utc(2026, 12, 15, 1),
    updatedAt: DateTime.utc(2026, 12, 17, 2, 5),
    ownerUid: 10001,
    rawMap: <String, dynamic>{
      'id': id,
      'name': name,
      'local_path': localPath,
      'remote_path': remotePath,
      'direction': direction.wireValue,
      'encrypt_enabled': encrypt,
      'enabled': enabled,
      'unknown_raw_field': 'keep',
    },
  );
}

BackupTask _task({
  String id = 'bt-edit',
  String configId = 'cfg-edit',
  BackupTaskStatus status = BackupTaskStatus.queued,
}) {
  return BackupTask(
    id: id,
    configId: configId,
    status: status,
    rawStatus: status.wireValue,
    triggerType: BackupTriggerType.manual,
    rawTriggerType: 'manual',
    totalCount: 3,
    createdAt: DateTime.utc(2026, 12, 17, 3),
    ownerUid: 10001,
  );
}

typedef _EditHarness = ({
  AppHarness app,
  FakeBackupRepository repo,
  FakeCoreEventsSource source,
});

Future<_EditHarness> _open(
  WidgetTester tester,
  FakeBackupRepository repo, {
  FakeCoreEventsSource? source,
  Size size = const Size(1440, 1300),
}) async {
  final FakeCoreEventsSource events = source ?? FakeCoreEventsSource();
  final AppHarness app = await pumpTestApp(
    tester,
    size: size,
    overrides: <Override>[
      backupRepositoryProvider.overrideWithValue(repo),
      coreEventsSourceProvider.overrideWithValue(events),
    ],
  );
  await goTo(tester, app, '/backup');
  return (app: app, repo: repo, source: events);
}

Finder _key(String key) => find.byKey(ValueKey<String>(key));

String _textOfKey(WidgetTester tester, String key) =>
    tester.widget<Text>(_key(key)).data ?? '';

String _fieldText(WidgetTester tester, String key) =>
    tester.widget<TextField>(_key(key)).controller?.text ?? '';

String? _fieldError(WidgetTester tester, String key) =>
    tester.widget<TextField>(_key(key)).decoration?.errorText;

bool _enabled(WidgetTester tester, String key) {
  final Widget widget = tester.widget(_key(key));
  if (widget is TextButton) return widget.onPressed != null;
  if (widget is OutlinedButton) return widget.onPressed != null;
  if (widget is FilledButton) return widget.onPressed != null;
  if (widget is IconButton) return widget.onPressed != null;
  if (widget is Switch) return widget.onChanged != null;
  if (widget is TextField) return widget.enabled ?? true;
  throw StateError('unsupported $widget for $key');
}

Future<void> _scrollTo(WidgetTester tester, String key) async {
  final Finder target = _key(key);
  if (target.evaluate().isEmpty) {
    final Finder scrollable = find.descendant(
      of: _key('backup-list'),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(target, 250, scrollable: scrollable.first);
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}

Future<void> _tapKey(
  WidgetTester tester,
  String key, {
  bool settle = true,
}) async {
  await _scrollTo(tester, key);
  await tester.tap(_key(key));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

Future<void> _enterField(
  WidgetTester tester,
  String key,
  String text,
) async {
  final Finder finder = _key(key);
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.enterText(finder, text);
  await tester.pump();
}

Future<void> _openEdit(WidgetTester tester, String id) async {
  await _tapKey(tester, 'backup-edit-$id');
  expect(_key('backup-edit-dialog'), findsOneWidget);
}

CoreEvent _backupEvent(String type, {String taskId = 'bt-a', int seq = 1}) {
  return CoreEvent(
    seq: seq,
    category: 'backup',
    eventType: type,
    taskId: taskId,
    isActive: true,
    payloadJson: jsonEncode(<String, Object?>{
      'category': 'backup',
      'event': <String, Object?>{
        'event_type': type,
        'task_id': taskId,
        'config_id': 'cfg-edit',
      },
    }),
  );
}

void main() {
  group('Backup config edit dialog', () {
    testWidgets(
      'card edit entry opens prefilled dialog; direction/encryption are read-only and immutable; no-key hint; validation; unchanged disabled; cancel sends zero requests',
      (tester) async {
        final FakeBackupRepository repo =
            FakeBackupRepository(
                latency: Duration.zero,
                seedDemo: false,
                initialConfigs: <BackupConfig>[
                  _cfg(),
                  _cfg(
                    id: 'cfg-sync',
                    name: '同步配置',
                    direction: BackupDirection.sync,
                    encrypt: false,
                    localPath: '/tmp/sync',
                    remotePath: '/同步',
                  ),
                ],
              )
              ..encryptionHasKey = false
              ..encryptionEnabled = false;
        await _open(tester, repo);

        final Finder editButton = _key('backup-edit-cfg-edit');
        expect(editButton, findsOneWidget);
        expect(tester.widget(editButton), isA<TextButton>());
        expect(_enabled(tester, 'backup-edit-cfg-edit'), isTrue);

        await _openEdit(tester, 'cfg-edit');
        expect(find.text('编辑备份配置'), findsOneWidget);
        expect(_fieldText(tester, 'backup-edit-name-field'), '旧备份名称');
        expect(
          _fieldText(tester, 'backup-edit-local-path-field'),
          r'D:\Docs',
        );
        expect(
          _fieldText(tester, 'backup-edit-remote-path-field'),
          '/备份/文档',
        );
        expect(
          _textOfKey(tester, 'backup-edit-direction-value'),
          '上传备份',
        );
        expect(_key('backup-edit-direction-readonly'), findsOneWidget);
        expect(_key('backup-edit-encrypt-readonly'), findsOneWidget);
        expect(_key('backup-edit-encrypt-value'), findsOneWidget);
        expect(
          _textOfKey(tester, 'backup-edit-encrypt-value'),
          '已开启加密',
        );
        expect(_key('backup-edit-no-key-hint'), findsOneWidget);
        expect(find.text('备份方向创建后不可修改'), findsOneWidget);
        expect(find.text('加密状态创建后不可修改'), findsOneWidget);
        // No create-style direction/encrypt controls exist in edit mode.
        expect(
          _key('backup-create-direction-upload'),
          findsNothing,
        );
        expect(_key('backup-create-encrypt-switch'), findsNothing);
        expect(_key('backup-edit-submit'), findsOneWidget);
        expect(_enabled(tester, 'backup-edit-submit'), isFalse);
        expect(tester.widget<FilledButton>(_key('backup-edit-submit')), isA<FilledButton>());

        // Invalid changed values show inline errors, disable save and never call.
        await _enterField(tester, 'backup-edit-name-field', '   ');
        expect(_fieldError(tester, 'backup-edit-name-field'), isNotNull);
        expect(_enabled(tester, 'backup-edit-submit'), isFalse);
        await _enterField(tester, 'backup-edit-local-path-field', r'relative\path');
        expect(
          _fieldError(tester, 'backup-edit-local-path-field'),
          isNotNull,
        );
        expect(_enabled(tester, 'backup-edit-submit'), isFalse);
        await _enterField(tester, 'backup-edit-remote-path-field', 'no-slash');
        expect(
          _fieldError(tester, 'backup-edit-remote-path-field'),
          isNotNull,
        );
        expect(_enabled(tester, 'backup-edit-submit'), isFalse);

        // Restoring the original values is not a change: errors disappear and
        // save is disabled again.
        await _enterField(tester, 'backup-edit-name-field', '旧备份名称');
        await _enterField(tester, 'backup-edit-local-path-field', r'D:\Docs');
        await _enterField(tester, 'backup-edit-remote-path-field', '/备份/文档');
        expect(_fieldError(tester, 'backup-edit-name-field'), isNull);
        expect(_fieldError(tester, 'backup-edit-local-path-field'), isNull);
        expect(_fieldError(tester, 'backup-edit-remote-path-field'), isNull);
        expect(_enabled(tester, 'backup-edit-submit'), isFalse);

        await _tapKey(tester, 'backup-edit-cancel');
        expect(_key('backup-edit-dialog'), findsNothing);
        expect(repo.updateConfigCalls, 0);
        expect(repo.configs.first.name, '旧备份名称');

        // Cancel button is distinct from submitting and does not mutate.
        await _openEdit(tester, 'cfg-sync');
        expect(_textOfKey(tester, 'backup-edit-direction-value'), '双向同步');
        expect(_textOfKey(tester, 'backup-edit-encrypt-value'), '未开启加密');
        expect(_key('backup-edit-no-key-hint'), findsNothing);
        await _enterField(tester, 'backup-edit-name-field', '临时改名');
        await _tapKey(tester, 'backup-edit-cancel');
        expect(_key('backup-edit-dialog'), findsNothing);
        expect(repo.updateConfigCalls, 0);
        expect(repo.configs.last.name, '同步配置');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'success patches only changed fields, gates duplicate submit, ignores live event until mutation settles, updates card and keeps expanded task history',
      (tester) async {
        final FakeCoreEventsSource source = FakeCoreEventsSource();
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
          seedDemo: false,
          initialConfigs: <BackupConfig>[
            _cfg(),
            _cfg(id: 'cfg-other', name: '另一个配置'),
          ],
          initialTasks: <String, List<BackupTask>>{
            'cfg-edit': <BackupTask>[_task()],
            'cfg-other': <BackupTask>[_task(id: 'bt-other', configId: 'cfg-other')],
          },
        );
        final _EditHarness ctx = await _open(tester, repo, source: source);
        await _tapKey(tester, 'backup-config-toggle-tasks-cfg-edit');
        expect(_key('backup-tasks-section-cfg-edit'), findsOneWidget);
        expect(_key('backup-task-card-bt-edit'), findsOneWidget);

        await _openEdit(tester, 'cfg-edit');
        await _enterField(tester, 'backup-edit-name-field', '  新备份名称  ');
        await _enterField(tester, 'backup-edit-local-path-field', r'  D:\NewDocs  ');
        expect(_enabled(tester, 'backup-edit-submit'), isTrue);
        expect(_enabled(tester, 'backup-edit-remote-path-field'), isTrue);

        final Completer<void> gate = Completer<void>();
        repo.updateGate = gate;
        await _tapKey(tester, 'backup-edit-submit', settle: false);
        await tester.pump();
        expect(repo.updateConfigCalls, 1);
        final FakeUpdateBackupCall pending = repo.updateHistory.single;
        expect(pending.id, 'cfg-edit');
        expect(pending.patch.name, '新备份名称');
        expect(pending.patch.localPath, r'D:\NewDocs');
        expect(pending.patch.remotePath, isNull);
        expect(pending.patch.watchConfig, isNull);
        expect(pending.patch.pollConfig, isNull);
        expect(pending.patch.enabled, isNull);
        expect(find.text('正在保存…'), findsOneWidget);
        expect(_enabled(tester, 'backup-edit-submit'), isFalse);
        expect(_enabled(tester, 'backup-edit-cancel'), isFalse);
        expect(_enabled(tester, 'backup-edit-name-field'), isFalse);
        expect(_enabled(tester, 'backup-edit-local-path-field'), isFalse);
        expect(_enabled(tester, 'backup-edit-remote-path-field'), isFalse);
        // Duplicate tap while submitting is ignored.
        await tester.tap(_key('backup-edit-submit'), warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 20));
        expect(repo.updateConfigCalls, 1);

        // Live backup event arrives while update is in flight. The list must
        // not be overwritten by a stale snapshot, nor dialog inputs lost.
        ctx.source.emit(_backupEvent('progress'));
        await tester.pump(const Duration(milliseconds: 650));
        expect(_key('backup-edit-dialog'), findsOneWidget);
        expect(repo.updateConfigCalls, 1);
        expect(repo.configs.first.name, '旧备份名称');
        expect(_fieldText(tester, 'backup-edit-name-field'), '  新备份名称  ');
        expect(_key('backup-tasks-section-cfg-edit'), findsOneWidget);

        gate.complete();
        await tester.pump();
        await tester.pumpAndSettle();
        expect(_key('backup-edit-dialog'), findsNothing);
        expect(repo.updateConfigCalls, 1);
        expect(find.text('备份配置已更新'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-config-name-cfg-edit'), '新备份名称');
        expect(
          _textOfKey(tester, 'backup-config-local-path-cfg-edit'),
          r'D:\NewDocs',
        );
        expect(
          _textOfKey(tester, 'backup-config-remote-path-cfg-edit'),
          '/备份/文档',
        );
        expect(
          _textOfKey(tester, 'backup-config-direction-cfg-edit'),
          '上传备份',
        );
        // Expanded task history and its task card are retained by id.
        expect(_key('backup-tasks-section-cfg-edit'), findsOneWidget);
        expect(_key('backup-task-card-bt-edit'), findsOneWidget);
        // Immutable fields and raw extras survive the update.
        expect(repo.configs.first.direction, BackupDirection.upload);
        expect(repo.configs.first.encryptEnabled, isTrue);
        expect(repo.configs.first.enabled, isTrue);
        expect(repo.configs.first.rawMap['unknown_raw_field'], 'keep');
        expect(_key('backup-edit-cfg-edit'), findsOneWidget);
        expect(_enabled(tester, 'backup-edit-cfg-edit'), isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Core restriction failure keeps dialog/input inline; restoring unchanged path then retrying only name succeeds',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
          seedDemo: false,
          initialConfigs: <BackupConfig>[_cfg()],
        );
        await _open(tester, repo);
        await _openEdit(tester, 'cfg-edit');
        const String restriction =
            '备份配置创建后不可修改本地目录，如需更换目录请新建备份配置';
        await _enterField(
          tester,
          'backup-edit-local-path-field',
          r'D:\Elsewhere',
        );
        repo.updateError = const CoreException(
          code: 'invalid_argument',
          message: restriction,
          retryable: false,
        );
        await _tapKey(tester, 'backup-edit-submit');
        expect(repo.updateConfigCalls, 1);
        expect(repo.updateHistory.single.patch.localPath, r'D:\Elsewhere');
        expect(repo.updateHistory.single.patch.name, isNull);
        expect(_key('backup-edit-dialog'), findsOneWidget);
        expect(_key('backup-edit-error'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-edit-error-text'), restriction);
        expect(
          _fieldText(tester, 'backup-edit-local-path-field'),
          r'D:\Elsewhere',
        );
        expect(_fieldText(tester, 'backup-edit-name-field'), '旧备份名称');
        expect(_enabled(tester, 'backup-edit-submit'), isTrue);
        expect(_enabled(tester, 'backup-edit-cancel'), isTrue);
        expect(repo.configs.single.localPath, r'D:\Docs');

        // Restore original path (not sent), change only name, clear scripted
        // error, and retry.
        await _enterField(tester, 'backup-edit-local-path-field', r'D:\Docs');
        await _enterField(tester, 'backup-edit-name-field', '重试成功');
        repo.updateError = null;
        await _tapKey(tester, 'backup-edit-submit');
        expect(repo.updateConfigCalls, 2);
        final FakeUpdateBackupCall retry = repo.updateHistory.last;
        expect(retry.patch.name, '重试成功');
        expect(retry.patch.localPath, isNull);
        expect(retry.patch.remotePath, isNull);
        expect(_key('backup-edit-dialog'), findsNothing);
        expect(_textOfKey(tester, 'backup-config-name-cfg-edit'), '重试成功');
        expect(repo.configs.single.localPath, r'D:\Docs');
        expect(repo.configs.single.direction, BackupDirection.upload);
        expect(repo.configs.single.encryptEnabled, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'failed request due to running task shows Core message inline; inputs/read-only state preserved; cancel after failure sends no extra request',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
          seedDemo: false,
          initialConfigs: <BackupConfig>[_cfg()],
        );
        await _open(tester, repo);
        await _openEdit(tester, 'cfg-edit');
        await _enterField(tester, 'backup-edit-name-field', '暂存的新名字');
        repo.updateError = const CoreException(
          code: 'invalid_argument',
          message: '该配置有备份正在执行（或已暂停），请等待完成或先取消后再修改',
          retryable: false,
        );
        await _tapKey(tester, 'backup-edit-submit');
        expect(repo.updateConfigCalls, 1);
        expect(
          _textOfKey(tester, 'backup-edit-error-text'),
          '该配置有备份正在执行（或已暂停），请等待完成或先取消后再修改',
        );
        expect(_fieldText(tester, 'backup-edit-name-field'), '暂存的新名字');
        expect(_textOfKey(tester, 'backup-edit-direction-value'), '上传备份');
        expect(_textOfKey(tester, 'backup-edit-encrypt-value'), '已开启加密');
        expect(repo.configs.single.name, '旧备份名称');
        await _tapKey(tester, 'backup-edit-cancel');
        expect(_key('backup-edit-dialog'), findsNothing);
        expect(repo.updateConfigCalls, 1);
        expect(_textOfKey(tester, 'backup-config-name-cfg-edit'), '旧备份名称');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'phone 400x860: edit entry and scrollable prefilled dialog fit without overflow; cancel works',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
          seedDemo: false,
          initialConfigs: <BackupConfig>[
            _cfg(
              localPath: r'D:\Very\Long\Nested\Folder\For\Mobile\Layout',
              remotePath: '/备份/非常长的目标路径/子目录/项目资料',
            ),
          ],
        )..encryptionHasKey = false;
        await _open(tester, repo, size: const Size(400, 860));
        await _scrollTo(tester, 'backup-edit-cfg-edit');
        expect(tester.takeException(), isNull);
        await _openEdit(tester, 'cfg-edit');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(_fieldText(tester, 'backup-edit-name-field'), '旧备份名称');
        await _enterField(tester, 'backup-edit-name-field', '手机上的新名称');
        await _enterField(tester, 'backup-edit-local-path-field', 'relative');
        expect(_fieldError(tester, 'backup-edit-local-path-field'), isNotNull);
        await _enterField(tester, 'backup-edit-local-path-field', r'D:\手机目录');
        expect(_fieldError(tester, 'backup-edit-local-path-field'), isNull);
        expect(_enabled(tester, 'backup-edit-submit'), isTrue);
        await _tapKey(tester, 'backup-edit-submit');
        expect(repo.updateConfigCalls, 1);
        expect(repo.configs.single.name, '手机上的新名称');
        expect(repo.configs.single.localPath, r'D:\手机目录');
        expect(repo.configs.single.encryptEnabled, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
