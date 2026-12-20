import 'dart:async';

import 'package:baidupcs_app/data/fake_backup_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

Finder _key(String key) => find.byKey(ValueKey<String>(key));

String _textOfKey(WidgetTester tester, String key) {
  return tester.widget<Text>(_key(key)).data ?? '';
}

String _noteText(WidgetTester tester, String key) {
  final Finder text = find.descendant(
    of: _key(key),
    matching: find.byType(Text),
  );
  return tester.widget<Text>(text.first).data ?? '';
}

bool _enabled(WidgetTester tester, String key) {
  final Widget widget = tester.widget(_key(key));
  if (widget is TextButton) return widget.onPressed != null;
  if (widget is OutlinedButton) return widget.onPressed != null;
  if (widget is FilledButton) return widget.onPressed != null;
  if (widget is IconButton) return widget.onPressed != null;
  if (widget is Switch) return widget.onChanged != null;
  if (widget is TextField) return widget.enabled != false;
  if (widget is ChoiceChip) return widget.onSelected != null;
  if (widget is InkWell) return widget.onTap != null;
  if (widget is ActionChip) return widget.onPressed != null;
  throw StateError('unsupported widget $widget for $key');
}

bool _switchValue(WidgetTester tester, String key) {
  return tester.widget<Switch>(_key(key)).value;
}

bool _chipSelected(WidgetTester tester, String key) {
  return tester.widget<ChoiceChip>(_key(key)).selected;
}

String _fieldText(WidgetTester tester, String key) {
  return tester.widget<TextField>(_key(key)).controller?.text ?? '';
}

String? _fieldError(WidgetTester tester, String key) {
  return tester.widget<TextField>(_key(key)).decoration?.errorText;
}

Future<void> _reveal(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) return;
  await Scrollable.ensureVisible(
    tester.element(finder),
    alignment: 0.5,
    duration: Duration.zero,
  );
  await tester.pump();
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final Finder finder = _key(key);
  expect(finder, findsOneWidget, reason: 'tap $key');
  await _reveal(tester, finder);
  await tester.tap(finder);
  await tester.pump();
}

Future<void> _tapAndSettle(WidgetTester tester, String key) async {
  await _tapKey(tester, key);
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String key, String text) async {
  final Finder finder = _key(key);
  expect(finder, findsOneWidget, reason: 'enter $key');
  await _reveal(tester, finder);
  await tester.enterText(finder, text);
  await tester.pump();
}

Future<FakeBackupRepository> _open(
  WidgetTester tester,
  FakeBackupRepository repo, {
  Size size = const Size(1440, 1400),
}) async {
  final AppHarness harness = await pumpTestApp(
    tester,
    size: size,
    overrides: <Override>[backupRepositoryProvider.overrideWithValue(repo)],
  );
  await goTo(tester, harness, '/backup');
  expect(_key('backup-page'), findsOneWidget);
  return repo;
}

Future<void> _openCreate(WidgetTester tester) async {
  await _tapAndSettle(tester, 'backup-new-button');
  expect(_key('backup-create-dialog'), findsOneWidget);
}

Future<void> _openEdit(WidgetTester tester, String id) async {
  await _tapAndSettle(tester, 'backup-edit-$id');
  expect(_key('backup-edit-dialog'), findsOneWidget);
}

Future<void> _fillCreateBasics(
  WidgetTester tester, {
  String name = '高级备份',
  String local = r'D:\Docs\高级',
  String remote = '/备份/高级',
}) async {
  await _enter(tester, 'backup-create-name-field', name);
  await _enter(tester, 'backup-create-local-path-field', local);
  await _enter(tester, 'backup-create-remote-path-field', remote);
}

Future<void> _expandCreate(WidgetTester tester) async {
  expect(_key('backup-create-advanced-panel'), findsNothing);
  await _tapKey(tester, 'backup-create-advanced-toggle');
  await tester.pumpAndSettle();
  expect(_key('backup-create-advanced-panel'), findsOneWidget);
}

BackupConfig _richUploadConfig() => BackupConfig(
  id: 'cfg-rich',
  name: '富备份配置',
  localPath: r'D:\Rich',
  remotePath: '/Rich',
  direction: BackupDirection.upload,
  rawDirection: 'upload',
  watchEnabled: false,
  watchDebounceMs: 4500,
  pollEnabled: true,
  pollMode: 'scheduled',
  pollIntervalMinutes: 45,
  pollScheduleHour: 7,
  pollScheduleMinute: 15,
  filterIncludeExtensions: const <String>['jpg', 'png'],
  filterExcludeExtensions: const <String>['tmp'],
  filterExcludeDirectories: const <String>['缓存'],
  maxFileSizeBytes: 2048,
  minFileSizeBytes: 128,
  encryptEnabled: false,
  uploadConflictStrategy: 'auto_rename',
  enabled: true,
  createdAt: DateTime.utc(2026, 12, 19, 1),
  updatedAt: DateTime.utc(2026, 12, 19, 1),
  ownerUid: 10001,
  rawMap: const <String, dynamic>{
    'id': 'cfg-rich',
    'name': '富备份配置',
    'direction': 'upload',
    'future_top': 'keep-top',
    'watch_config': <String, dynamic>{
      'enabled': false,
      'debounce_ms': 4500,
      'future_watch': 'keep-w',
    },
    'poll_config': <String, dynamic>{
      'enabled': true,
      'mode': 'scheduled',
      'interval_minutes': 45,
      'schedule_hour': 7,
      'schedule_minute': 15,
      'future_poll': 'keep-p',
    },
    'filter_config': <String, dynamic>{
      'include_extensions': <String>['jpg', 'png'],
      'exclude_extensions': <String>['tmp'],
      'exclude_directories': <String>['缓存'],
      'max_file_size': 2048,
      'min_file_size': 128,
      'future_filter': 'keep-f',
    },
  },
);

FakeBackupRepository _repoWith(List<BackupConfig> configs) =>
    FakeBackupRepository(
      seedDemo: false,
      latency: Duration.zero,
      initialConfigs: configs,
    );

void _expectCardSummary(
  WidgetTester tester,
  String id, {
  required String watch,
  required String poll,
  required String filter,
  required String strategy,
}) {
  expect(
    _textOfKey(tester, 'backup-config-watch-summary-$id'),
    watch,
    reason: 'watch summary',
  );
  expect(
    _textOfKey(tester, 'backup-config-poll-summary-$id'),
    poll,
    reason: 'poll summary',
  );
  expect(
    _textOfKey(tester, 'backup-config-filter-summary-$id'),
    filter,
    reason: 'filter summary',
  );
  expect(
    _textOfKey(tester, 'backup-config-strategy-summary-$id'),
    strategy,
    reason: 'strategy summary',
  );
}

void main() {
  group('Advanced backup create dialog', () {
    testWidgets(
      'defaults stay collapsed with summary 0; expanded fields match Core defaults; loading disables every advanced control and full upload request is sent/reported on card',
      (tester) async {
        final FakeBackupRepository repo = _repoWith(const <BackupConfig>[]);
        await _open(tester, repo);
        await _openCreate(tester);

        expect(_key('backup-create-advanced-panel'), findsNothing);
        expect(_key('backup-create-advanced-watch-section'), findsNothing);
        expect(
          _textOfKey(tester, 'backup-create-advanced-summary'),
          '已自定义 0 项',
        );
        expect(find.text('展开'), findsOneWidget);

        await _expandCreate(tester);
        expect(find.text('收起'), findsOneWidget);
        expect(_key('backup-create-advanced-watch-section'), findsOneWidget);
        expect(_key('backup-create-advanced-poll-section'), findsOneWidget);
        expect(_key('backup-create-advanced-filter-section'), findsOneWidget);
        expect(
          _key('backup-create-advanced-strategy-section'),
          findsOneWidget,
        );

        // Watch defaults.
        expect(_switchValue(tester, 'backup-create-watch-enabled-switch'), isTrue);
        expect(_switchValue(tester, 'backup-create-watch-enabled-switch'), isTrue);
        expect(_fieldText(tester, 'backup-create-watch-debounce-field'), '3000');
        expect(_fieldError(tester, 'backup-create-watch-debounce-field'), isNull);

        // Poll defaults.
        expect(_switchValue(tester, 'backup-create-poll-enabled-switch'), isTrue);
        expect(_chipSelected(tester, 'backup-create-poll-mode-interval'), isTrue);
        expect(_chipSelected(tester, 'backup-create-poll-mode-scheduled'), isFalse);
        expect(_chipSelected(tester, 'backup-create-poll-mode-disabled'), isFalse);
        expect(_fieldText(tester, 'backup-create-poll-interval-field'), '30');
        expect(_key('backup-create-poll-mode-scheduled-field'), findsNothing);

        // Filter defaults.
        expect(_fieldText(tester, 'backup-create-filter-include-extensions-field'), '');
        expect(_fieldText(tester, 'backup-create-filter-exclude-extensions-field'), '');
        expect(
          _fieldText(tester, 'backup-create-filter-exclude-directories-field'),
          '',
        );
        expect(_fieldText(tester, 'backup-create-filter-max-size-field'), '0');
        expect(_fieldText(tester, 'backup-create-filter-min-size-field'), '0');
        expect(_key('backup-create-filter-size-warning'), findsNothing);

        // Upload strategy defaults; unrelated directions hidden.
        expect(_chipSelected(tester, 'backup-create-upload-strategy-smart_dedup'), isTrue);
        expect(_chipSelected(tester, 'backup-create-upload-strategy-auto_rename'), isFalse);
        expect(_key('backup-create-download-strategy-overwrite'), findsNothing);
        expect(_key('backup-create-sync-strategy-newer_wins'), findsNothing);
        expect(_key('backup-create-sync-init-auto_detect'), findsNothing);
        expect(_key('backup-create-strategy-risk-warning'), findsNothing);
        expect(_key('backup-create-strategy-safe-note'), findsOneWidget);

        await _fillCreateBasics(tester, name: '默认高级上传');
        final Completer<void> gate = Completer<void>();
        repo.createGate = gate;
        await _tapKey(tester, 'backup-create-submit');
        await tester.pump();
        expect(repo.createConfigCalls, 1);
        expect(find.text('正在创建…'), findsOneWidget);

        // Every advanced control is disabled while submitting.
        expect(_enabled(tester, 'backup-create-advanced-toggle'), isFalse);
        expect(_enabled(tester, 'backup-create-watch-enabled-switch'), isFalse);
        expect(_enabled(tester, 'backup-create-watch-debounce-field'), isFalse);
        expect(_enabled(tester, 'backup-create-poll-enabled-switch'), isFalse);
        expect(_enabled(tester, 'backup-create-poll-mode-interval'), isFalse);
        expect(_enabled(tester, 'backup-create-poll-mode-scheduled'), isFalse);
        expect(_enabled(tester, 'backup-create-poll-interval-field'), isFalse);
        expect(
          _enabled(tester, 'backup-create-filter-include-extensions-field'),
          isFalse,
        );
        expect(_enabled(tester, 'backup-create-filter-max-size-field'), isFalse);
        expect(_enabled(tester, 'backup-create-filter-min-size-field'), isFalse);
        expect(
          _enabled(tester, 'backup-create-upload-strategy-smart_dedup'),
          isFalse,
        );
        expect(_enabled(tester, 'backup-create-cancel'), isFalse);
        expect(_enabled(tester, 'backup-create-submit'), isFalse);

        gate.complete();
        await tester.pumpAndSettle();
        expect(_key('backup-create-dialog'), findsNothing);
        expect(repo.createConfigCalls, 1);
        final FakeCreateBackupCall call = repo.createHistory.single;
        expect(call.direction, BackupDirection.upload);
        expect(call.watchConfig, <String, dynamic>{
          'enabled': true,
          'debounce_ms': 3000,
        });
        expect(call.pollConfig, <String, dynamic>{
          'enabled': true,
          'mode': 'interval',
          'interval_minutes': 30,
          'schedule_hour': null,
          'schedule_minute': null,
        });
        expect(call.filterConfig, <String, dynamic>{
          'include_extensions': <String>[],
          'exclude_extensions': <String>[],
          'exclude_directories': <String>[],
          'max_file_size': 0,
          'min_file_size': 0,
        });
        expect(call.uploadConflictStrategy, 'smart_dedup');
        expect(call.downloadConflictStrategy, isNull);
        expect(call.syncConflictStrategy, isNull);
        expect(call.syncInitMode, isNull);

        final String id = repo.configs.single.id;
        _expectCardSummary(
          tester,
          id,
          watch: '监听：开 · 防抖 3000ms',
          poll: '轮询：每 30 分钟',
          filter: '过滤：0 条规则 · 大小 不限',
          strategy: '上传冲突：智能去重（推荐）',
        );

        // Reopened create resets draft and starts collapsed; cancel submits 0.
        await _openCreate(tester);
        expect(_key('backup-create-advanced-panel'), findsNothing);
        expect(
          _textOfKey(tester, 'backup-create-advanced-summary'),
          '已自定义 0 项',
        );
        await _tapAndSettle(tester, 'backup-create-cancel');
        expect(repo.createConfigCalls, 1);
      },
    );

    testWidgets(
      'download direction forces watch off/disabled with note, hides unrelated strategies, warns on overwrite, and sends watch false + download strategy only',
      (tester) async {
        final FakeBackupRepository repo = _repoWith(const <BackupConfig>[]);
        await _open(tester, repo);
        await _openCreate(tester);
        await _tapAndSettle(tester, 'backup-create-direction-download');
        await _expandCreate(tester);

        expect(_switchValue(tester, 'backup-create-watch-enabled-switch'), isFalse);
        expect(_enabled(tester, 'backup-create-watch-enabled-switch'), isFalse);
        expect(_key('backup-create-watch-download-note'), findsOneWidget);
        expect(
          _noteText(tester, 'backup-create-watch-download-note'),
          contains('watch_config.enabled=false'),
        );
        expect(_enabled(tester, 'backup-create-watch-debounce-field'), isTrue);
        expect(_fieldText(tester, 'backup-create-watch-debounce-field'), '3000');

        // Download default: overwrite local (danger warning visible).
        expect(
          _chipSelected(tester, 'backup-create-download-strategy-overwrite'),
          isTrue,
        );
        expect(
          _chipSelected(tester, 'backup-create-download-strategy-skip'),
          isFalse,
        );
        expect(_key('backup-create-upload-strategy-smart_dedup'), findsNothing);
        expect(_key('backup-create-sync-strategy-newer_wins'), findsNothing);
        expect(_key('backup-create-sync-init-auto_detect'), findsNothing);
        expect(_key('backup-create-strategy-risk-warning'), findsOneWidget);
        expect(
          _noteText(tester, 'backup-create-strategy-risk-warning'),
          contains('覆盖本地'),
        );

        await _tapKey(tester, 'backup-create-download-strategy-skip');
        await tester.pumpAndSettle();
        expect(
          _chipSelected(tester, 'backup-create-download-strategy-skip'),
          isTrue,
        );
        expect(_key('backup-create-strategy-risk-warning'), findsNothing);
        expect(_key('backup-create-strategy-safe-note'), findsOneWidget);

        await _fillCreateBasics(
          tester,
          name: '下载备份',
          local: r'D:\Downloads\下载',
          remote: '/下载/备份',
        );
        await _tapAndSettle(tester, 'backup-create-submit');
        expect(_key('backup-create-dialog'), findsNothing);
        final FakeCreateBackupCall call = repo.createHistory.single;
        expect(call.direction, BackupDirection.download);
        expect(call.watchConfig, <String, dynamic>{
          'enabled': false,
          'debounce_ms': 3000,
        });
        expect(call.pollConfig?['mode'], 'interval');
        expect(call.downloadConflictStrategy, 'skip');
        expect(call.uploadConflictStrategy, isNull);
        expect(call.syncConflictStrategy, isNull);
        expect(call.syncInitMode, isNull);
        expect(repo.configs.single.watchEnabled, isFalse);
        expect(repo.configs.single.downloadConflictStrategy, 'skip');
        _expectCardSummary(
          tester,
          repo.configs.single.id,
          watch: '监听：不支持（下载）',
          poll: '轮询：每 30 分钟',
          filter: '过滤：0 条规则 · 大小 不限',
          strategy: '下载冲突：跳过',
        );
      },
    );

    testWidgets(
      'sync direction shows sync conflict + init controls with risk warnings and sends only sync fields; upload overwrite warns and sends only upload strategy',
      (tester) async {
        final FakeBackupRepository repo = _repoWith(const <BackupConfig>[]);
        await _open(tester, repo);
        await _openCreate(tester);
        await _tapAndSettle(tester, 'backup-create-direction-sync');
        await _expandCreate(tester);

        expect(_switchValue(tester, 'backup-create-watch-enabled-switch'), isTrue);
        expect(_chipSelected(tester, 'backup-create-sync-strategy-newer_wins'), isTrue);
        expect(_chipSelected(tester, 'backup-create-sync-init-auto_detect'), isTrue);
        expect(_key('backup-create-upload-strategy-smart_dedup'), findsNothing);
        expect(_key('backup-create-download-strategy-overwrite'), findsNothing);
        expect(_key('backup-create-strategy-risk-warning'), findsNothing);

        await _tapKey(tester, 'backup-create-sync-strategy-local_wins');
        await tester.pump();
        expect(
          _chipSelected(tester, 'backup-create-sync-strategy-local_wins'),
          isTrue,
        );
        expect(
          _noteText(tester, 'backup-create-strategy-risk-warning'),
          contains('本地优先'),
        );
        await _tapKey(tester, 'backup-create-sync-init-adopt_both_sides');
        await tester.pump();
        expect(
          _chipSelected(tester, 'backup-create-sync-init-adopt_both_sides'),
          isTrue,
        );
        final String syncRisk = _noteText(
          tester,
          'backup-create-strategy-risk-warning',
        );
        expect(syncRisk, contains('本地优先'));
        expect(syncRisk, contains('采纳两端现状'));

        await _fillCreateBasics(
          tester,
          name: '同步高级',
          local: r'D:\Sync\高级',
          remote: '/同步/高级',
        );
        await _tapAndSettle(tester, 'backup-create-submit');
        final FakeCreateBackupCall syncCall = repo.createHistory.single;
        expect(syncCall.direction, BackupDirection.sync);
        expect(syncCall.watchConfig?['enabled'], isTrue);
        expect(syncCall.syncConflictStrategy, 'local_wins');
        expect(syncCall.syncInitMode, 'adopt_both_sides');
        expect(syncCall.uploadConflictStrategy, isNull);
        expect(syncCall.downloadConflictStrategy, isNull);
        expect(repo.configs.single.syncConflictStrategy, 'local_wins');
        expect(repo.configs.single.syncInitMode, 'adopt_both_sides');
        _expectCardSummary(
          tester,
          repo.configs.single.id,
          watch: '监听：开 · 防抖 3000ms',
          poll: '轮询：每 30 分钟',
          filter: '过滤：0 条规则 · 大小 不限',
          strategy: '同步冲突：本地优先 · 初始化：采纳两端现状',
        );

        // Upload overwrite warns and sends only upload strategy.
        await _openCreate(tester);
        await _expandCreate(tester);
        await _tapKey(tester, 'backup-create-upload-strategy-overwrite');
        await tester.pump();
        expect(
          _chipSelected(tester, 'backup-create-upload-strategy-overwrite'),
          isTrue,
        );
        expect(
          _noteText(tester, 'backup-create-strategy-risk-warning'),
          contains('覆盖远端'),
        );
        await _fillCreateBasics(tester, name: '覆盖上传');
        await _tapAndSettle(tester, 'backup-create-submit');
        final FakeCreateBackupCall uploadCall = repo.createHistory.last;
        expect(uploadCall.uploadConflictStrategy, 'overwrite');
        expect(uploadCall.downloadConflictStrategy, isNull);
        expect(uploadCall.syncConflictStrategy, isNull);
        expect(uploadCall.syncInitMode, isNull);
        expect(uploadCall.watchConfig?['enabled'], isTrue);
      },
    );

    testWidgets(
      'switching create direction hides unrelated strategy fields, resets the direction just left to defaults, and never sends unrelated strategies',
      (tester) async {
        final FakeBackupRepository repo = _repoWith(const <BackupConfig>[]);
        await _open(tester, repo);
        await _openCreate(tester);
        await _expandCreate(tester);

        // Upload -> overwrite.
        await _tapKey(tester, 'backup-create-upload-strategy-overwrite');
        await tester.pump();
        expect(
          _noteText(tester, 'backup-create-strategy-risk-warning'),
          contains('覆盖远端'),
        );
        // Switch to download: upload chips hidden, download default shown.
        await _tapAndSettle(tester, 'backup-create-direction-download');
        expect(_key('backup-create-upload-strategy-overwrite'), findsNothing);
        expect(
          _chipSelected(tester, 'backup-create-download-strategy-overwrite'),
          isTrue,
        );
        expect(
          _noteText(tester, 'backup-create-strategy-risk-warning'),
          contains('覆盖本地'),
        );
        await _tapKey(tester, 'backup-create-download-strategy-auto_rename');
        await tester.pump();
        // Switch to sync: download hidden, sync defaults shown.
        await _tapAndSettle(tester, 'backup-create-direction-sync');
        expect(_key('backup-create-download-strategy-auto_rename'), findsNothing);
        expect(_chipSelected(tester, 'backup-create-sync-strategy-newer_wins'), isTrue);
        expect(_chipSelected(tester, 'backup-create-sync-init-auto_detect'), isTrue);
        await _tapKey(tester, 'backup-create-sync-strategy-remote_wins');
        await tester.pump();
        expect(
          _noteText(tester, 'backup-create-strategy-risk-warning'),
          contains('远端优先'),
        );
        // Back to upload: upload selection was reset to default smart_dedup.
        await _tapAndSettle(tester, 'backup-create-direction-upload');
        expect(_chipSelected(tester, 'backup-create-upload-strategy-smart_dedup'), isTrue);
        expect(
          _chipSelected(tester, 'backup-create-upload-strategy-overwrite'),
          isFalse,
        );
        expect(_key('backup-create-strategy-risk-warning'), findsNothing);
        expect(_key('backup-create-sync-strategy-remote_wins'), findsNothing);
        // Download selection was reset when leaving download; re-select skip.
        await _tapAndSettle(tester, 'backup-create-direction-download');
        expect(
          _chipSelected(tester, 'backup-create-download-strategy-overwrite'),
          isTrue,
        );
        await _tapKey(tester, 'backup-create-download-strategy-skip');
        await tester.pump();
        // Back to upload and choose overwrite for the actual submission.
        await _tapAndSettle(tester, 'backup-create-direction-upload');
        await _tapKey(tester, 'backup-create-upload-strategy-overwrite');
        await tester.pump();
        await _fillCreateBasics(tester, name: '切换方向上传');
        await _tapAndSettle(tester, 'backup-create-submit');

        final FakeCreateBackupCall call = repo.createHistory.single;
        expect(call.direction, BackupDirection.upload);
        expect(call.uploadConflictStrategy, 'overwrite');
        expect(call.downloadConflictStrategy, isNull);
        expect(call.syncConflictStrategy, isNull);
        expect(call.syncInitMode, isNull);
        expect(call.watchConfig?['enabled'], isTrue);
        expect(repo.configs.single.uploadConflictStrategy, 'overwrite');
        expect(repo.configs.single.downloadConflictStrategy, isNull);
        expect(repo.configs.single.syncConflictStrategy, isNull);
        expect(repo.configs.single.syncInitMode, isNull);
      },
    );

    testWidgets(
      'client validation covers watch debounce, poll interval/hour/minute, disabled/scheduled transitions and filter size ranges; max<min is a non-blocking warning',
      (tester) async {
        final FakeBackupRepository repo = _repoWith(const <BackupConfig>[]);
        await _open(tester, repo);
        await _openCreate(tester);
        await _fillCreateBasics(tester, name: '范围校验');
        await _expandCreate(tester);

        // Watch debounce range 100..60000.
        for (final String invalid in <String>['', 'abc', '99', '-5', '60001']) {
          await _enter(tester, 'backup-create-watch-debounce-field', invalid);
          expect(
            _fieldError(tester, 'backup-create-watch-debounce-field'),
            '防抖时间必须是 100–60000 之间的整数（毫秒）',
            reason: invalid,
          );
          await _tapKey(tester, 'backup-create-submit');
          await tester.pump();
          expect(repo.createConfigCalls, 0, reason: 'blocked watch $invalid');
          expect(_key('backup-create-dialog'), findsOneWidget);
        }
        for (final String valid in <String>['100', '60000']) {
          await _enter(tester, 'backup-create-watch-debounce-field', valid);
          expect(_fieldError(tester, 'backup-create-watch-debounce-field'), isNull);
        }
        await _enter(tester, 'backup-create-watch-debounce-field', '5000');

        // Poll interval 1..4294967295.
        for (final String invalid in <String>['0', '-1', 'abc', '1.5']) {
          await _enter(tester, 'backup-create-poll-interval-field', invalid);
          expect(
            _fieldError(tester, 'backup-create-poll-interval-field'),
            '轮询间隔必须为 1 及以上的整数（分钟）',
            reason: invalid,
          );
        }
        for (final String tooLarge in <String>[
          '4294967296',
          '99999999999999999999999999',
        ]) {
          await _enter(tester, 'backup-create-poll-interval-field', tooLarge);
          expect(
            _fieldError(tester, 'backup-create-poll-interval-field'),
            '轮询间隔过大（最大 4294967295 分钟）',
            reason: tooLarge,
          );
          await _tapKey(tester, 'backup-create-submit');
          await tester.pump();
          expect(repo.createConfigCalls, 0);
        }
        for (final String valid in <String>['1', '4294967295']) {
          await _enter(tester, 'backup-create-poll-interval-field', valid);
          expect(_fieldError(tester, 'backup-create-poll-interval-field'), isNull);
        }
        await _enter(tester, 'backup-create-poll-interval-field', '45');

        // Scheduled mode replaces interval with hour/minute fields.
        await _tapKey(tester, 'backup-create-poll-mode-scheduled');
        await tester.pump();
        expect(_key('backup-create-poll-interval-field'), findsNothing);
        expect(_fieldText(tester, 'backup-create-poll-hour-field'), '3');
        expect(_fieldText(tester, 'backup-create-poll-minute-field'), '30');
        for (final String invalid in <String>['', 'abc', '-1', '24', '25']) {
          await _enter(tester, 'backup-create-poll-hour-field', invalid);
          expect(
            _fieldError(tester, 'backup-create-poll-hour-field'),
            '小时必须为 0–23 的整数',
            reason: 'hour $invalid',
          );
          await _tapKey(tester, 'backup-create-submit');
          await tester.pump();
          expect(repo.createConfigCalls, 0);
        }
        await _enter(tester, 'backup-create-poll-hour-field', '7');
        expect(_fieldError(tester, 'backup-create-poll-hour-field'), isNull);
        for (final String invalid in <String>['', 'x', '-2', '60']) {
          await _enter(tester, 'backup-create-poll-minute-field', invalid);
          expect(
            _fieldError(tester, 'backup-create-poll-minute-field'),
            '分钟必须为 0–59 的整数',
            reason: 'minute $invalid',
          );
          await _tapKey(tester, 'backup-create-submit');
          await tester.pump();
          expect(repo.createConfigCalls, 0);
        }
        await _enter(tester, 'backup-create-poll-minute-field', '15');
        expect(_fieldError(tester, 'backup-create-poll-minute-field'), isNull);

        // Disabled mode hides numeric fields and forces enabled off; toggling
        // the switch back on from Disabled restores interval mode.
        await _tapKey(tester, 'backup-create-poll-mode-disabled');
        await tester.pump();
        expect(_switchValue(tester, 'backup-create-poll-enabled-switch'), isFalse);
        expect(_key('backup-create-poll-interval-field'), findsNothing);
        expect(_key('backup-create-poll-hour-field'), findsNothing);
        expect(_key('backup-create-poll-disabled-note'), findsOneWidget);
        await _tapKey(tester, 'backup-create-poll-enabled-switch');
        await tester.pump();
        expect(_switchValue(tester, 'backup-create-poll-enabled-switch'), isTrue);
        expect(_chipSelected(tester, 'backup-create-poll-mode-interval'), isTrue);
        expect(_fieldText(tester, 'backup-create-poll-interval-field'), '45');
        // Return to Scheduled; selected hour/minute are retained.
        await _tapKey(tester, 'backup-create-poll-mode-scheduled');
        await tester.pump();
        expect(_fieldText(tester, 'backup-create-poll-hour-field'), '7');
        expect(_fieldText(tester, 'backup-create-poll-minute-field'), '15');

        // Filter sizes: non-negative integer up to signed 64-bit bridge limit.
        for (final String invalid in <String>['', 'abc', '-1', '1.5']) {
          await _enter(tester, 'backup-create-filter-max-size-field', invalid);
          expect(
            _fieldError(tester, 'backup-create-filter-max-size-field'),
            '文件大小必须为非负整数（字节，0 表示不限）',
            reason: invalid,
          );
          await _tapKey(tester, 'backup-create-submit');
          await tester.pump();
          expect(repo.createConfigCalls, 0);
        }
        await _enter(
          tester,
          'backup-create-filter-max-size-field',
          '9223372036854775808',
        );
        expect(
          _fieldError(tester, 'backup-create-filter-max-size-field'),
          '文件大小超过可表示上限（最大 9223372036854775807 字节）',
        );
        await _enter(tester, 'backup-create-filter-max-size-field', '2000');
        await _enter(tester, 'backup-create-filter-min-size-field', '-5');
        expect(
          _fieldError(tester, 'backup-create-filter-min-size-field'),
          '文件大小必须为非负整数（字节，0 表示不限）',
        );
        await _enter(
          tester,
          'backup-create-filter-min-size-field',
          '99999999999999999999999999',
        );
        expect(
          _fieldError(tester, 'backup-create-filter-min-size-field'),
          '文件大小超过可表示上限（最大 9223372036854775807 字节）',
        );
        await _enter(tester, 'backup-create-filter-min-size-field', '1000');
        expect(_key('backup-create-filter-size-warning'), findsNothing);
        await _enter(tester, 'backup-create-filter-min-size-field', '3000');
        expect(_fieldError(tester, 'backup-create-filter-min-size-field'), isNull);
        expect(_key('backup-create-filter-size-warning'), findsOneWidget);
        expect(
          _noteText(tester, 'backup-create-filter-size-warning'),
          contains('Core 不会拒绝此配置'),
        );

        // Warning is non-blocking: valid values submit with max<min preserved.
        await _tapAndSettle(tester, 'backup-create-submit');
        expect(_key('backup-create-dialog'), findsNothing);
        final FakeCreateBackupCall call = repo.createHistory.single;
        expect(call.watchConfig, <String, dynamic>{
          'enabled': true,
          'debounce_ms': 5000,
        });
        expect(call.pollConfig, <String, dynamic>{
          'enabled': true,
          'mode': 'scheduled',
          'interval_minutes': 45,
          'schedule_hour': 7,
          'schedule_minute': 15,
        });
        expect(call.filterConfig, <String, dynamic>{
          'include_extensions': <String>[],
          'exclude_extensions': <String>[],
          'exclude_directories': <String>[],
          'max_file_size': 2000,
          'min_file_size': 3000,
        });
        expect(repo.configs.single.maxFileSizeBytes, 2000);
        expect(repo.configs.single.minFileSizeBytes, 3000);
        _expectCardSummary(
          tester,
          repo.configs.single.id,
          watch: '监听：开 · 防抖 5000ms',
          poll: '轮询：每天 07:15',
          filter: '过滤：0 条规则 · 大小 3000–2000 字节',
          strategy: '上传冲突：智能去重（推荐）',
        );
      },
    );

    testWidgets(
      'disabled poll mode submits enabled=false/mode=disabled with null schedule; filter input trims/dedupes across comma/newline and failure keeps every advanced input and expanded state',
      (tester) async {
        final FakeBackupRepository repo = _repoWith(const <BackupConfig>[]);
        await _open(tester, repo);
        await _openCreate(tester);
        await _fillCreateBasics(tester, name: '过滤关闭轮询');
        await _expandCreate(tester);

        // Watch off + custom debounce.
        await _tapKey(tester, 'backup-create-watch-enabled-switch');
        await tester.pump();
        expect(_switchValue(tester, 'backup-create-watch-enabled-switch'), isFalse);
        expect(_key('backup-create-watch-disabled-note'), findsOneWidget);
        await _enter(tester, 'backup-create-watch-debounce-field', '4200');

        // Poll disabled.
        await _tapKey(tester, 'backup-create-poll-mode-disabled');
        await tester.pump();
        expect(_switchValue(tester, 'backup-create-poll-enabled-switch'), isFalse);
        expect(_key('backup-create-poll-disabled-note'), findsOneWidget);

        // Filter lists: trim, ignore blanks, dedupe keeping order; no dot/case
        // rewriting. Inputs are entered across commas and newlines.
        await _enter(
          tester,
          'backup-create-filter-include-extensions-field',
          ' jpg, png \n jpg\n\n .JPG ',
        );
        await _enter(
          tester,
          'backup-create-filter-exclude-extensions-field',
          'tmp,,bak\n tmp',
        );
        await _enter(
          tester,
          'backup-create-filter-exclude-directories-field',
          ' 缓存 , /临时 \n缓存, node_modules ',
        );
        await _enter(tester, 'backup-create-filter-max-size-field', '2000');
        await _enter(tester, 'backup-create-filter-min-size-field', '1000');
        await _tapKey(tester, 'backup-create-upload-strategy-auto_rename');
        await tester.pump();
        expect(
          _chipSelected(tester, 'backup-create-upload-strategy-auto_rename'),
          isTrue,
        );
        expect(_key('backup-create-advanced-summary'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-create-advanced-summary'),
            isNot('已自定义 0 项'));

        repo.createError = const CoreException(
          code: 'invalid_argument',
          message: '存在相同路径或冲突范围的备份配置，请更换路径',
          retryable: false,
        );
        await _tapKey(tester, 'backup-create-submit');
        await tester.pumpAndSettle();
        expect(repo.createConfigCalls, 1);
        expect(_key('backup-create-dialog'), findsOneWidget);
        expect(
          _textOfKey(tester, 'backup-create-error-text'),
          '存在相同路径或冲突范围的备份配置，请更换路径',
        );
        // Failure keeps expanded state, all advanced inputs and selections.
        expect(_key('backup-create-advanced-panel'), findsOneWidget);
        expect(_switchValue(tester, 'backup-create-watch-enabled-switch'), isFalse);
        expect(_fieldText(tester, 'backup-create-watch-debounce-field'), '4200');
        expect(_chipSelected(tester, 'backup-create-poll-mode-disabled'), isTrue);
        expect(
          _fieldText(tester, 'backup-create-filter-include-extensions-field'),
          ' jpg, png \n jpg\n\n .JPG ',
        );
        expect(
          _fieldText(tester, 'backup-create-filter-exclude-extensions-field'),
          'tmp,,bak\n tmp',
        );
        expect(
          _fieldText(tester, 'backup-create-filter-exclude-directories-field'),
          ' 缓存 , /临时 \n缓存, node_modules ',
        );
        expect(_fieldText(tester, 'backup-create-filter-max-size-field'), '2000');
        expect(_fieldText(tester, 'backup-create-filter-min-size-field'), '1000');
        expect(
          _chipSelected(tester, 'backup-create-upload-strategy-auto_rename'),
          isTrue,
        );
        expect(_enabled(tester, 'backup-create-submit'), isTrue);

        repo.createError = null;
        await _tapAndSettle(tester, 'backup-create-submit');
        expect(repo.createConfigCalls, 2);
        expect(_key('backup-create-dialog'), findsNothing);
        final FakeCreateBackupCall call = repo.createHistory.last;
        expect(call.watchConfig, <String, dynamic>{
          'enabled': false,
          'debounce_ms': 4200,
        });
        expect(call.pollConfig, <String, dynamic>{
          'enabled': false,
          'mode': 'disabled',
          'interval_minutes': 30,
          'schedule_hour': null,
          'schedule_minute': null,
        });
        expect(call.filterConfig, <String, dynamic>{
          'include_extensions': <String>['jpg', 'png', '.JPG'],
          'exclude_extensions': <String>['tmp', 'bak'],
          'exclude_directories': <String>['缓存', '/临时', 'node_modules'],
          'max_file_size': 2000,
          'min_file_size': 1000,
        });
        expect(call.uploadConflictStrategy, 'auto_rename');
        expect(call.downloadConflictStrategy, isNull);
        expect(call.syncConflictStrategy, isNull);
        expect(call.syncInitMode, isNull);
        expect(
          repo.configs.single.filterIncludeExtensions,
          <String>['jpg', 'png', '.JPG'],
        );
        expect(
          repo.configs.single.filterExcludeExtensions,
          <String>['tmp', 'bak'],
        );
        expect(
          repo.configs.single.filterExcludeDirectories,
          <String>['缓存', '/临时', 'node_modules'],
        );
        _expectCardSummary(
          tester,
          repo.configs.single.id,
          watch: '监听：关 · 防抖 4200ms',
          poll: '轮询：已禁用',
          filter: '过滤：8 条规则 · 大小 1000–2000 字节',
          strategy: '上传冲突：自动重命名',
        );
      },
    );
  });

  group('Advanced backup edit dialog', () {
    testWidgets(
      'rich config summary + expanded prefilled advanced fields; direction read-only, untouched save disabled, cancel sends nothing',
      (tester) async {
        final FakeBackupRepository repo = _repoWith(<BackupConfig>[
          _richUploadConfig(),
        ]);
        await _open(tester, repo);
        _expectCardSummary(
          tester,
          'cfg-rich',
          watch: '监听：关 · 防抖 4500ms',
          poll: '轮询：每天 07:15',
          filter: '过滤：4 条规则 · 大小 128–2048 字节',
          strategy: '上传冲突：自动重命名',
        );
        await _openEdit(tester, 'cfg-rich');

        expect(_key('backup-edit-advanced-panel'), findsOneWidget);
        expect(_key('backup-edit-direction-readonly'), findsOneWidget);
        expect(_key('backup-edit-direction-upload'), findsNothing);
        expect(_key('backup-edit-direction-download'), findsNothing);
        expect(_key('backup-edit-direction-sync'), findsNothing);
        expect(_key('backup-edit-encrypt-switch'), findsNothing);

        expect(_switchValue(tester, 'backup-edit-watch-enabled-switch'), isFalse);
        expect(_fieldText(tester, 'backup-edit-watch-debounce-field'), '4500');
        expect(_switchValue(tester, 'backup-edit-poll-enabled-switch'), isTrue);
        expect(_chipSelected(tester, 'backup-edit-poll-mode-scheduled'), isTrue);
        expect(_key('backup-edit-poll-interval-field'), findsNothing);
        expect(_fieldText(tester, 'backup-edit-poll-hour-field'), '7');
        expect(_fieldText(tester, 'backup-edit-poll-minute-field'), '15');
        expect(
          _fieldText(tester, 'backup-edit-filter-include-extensions-field'),
          'jpg\npng',
        );
        expect(
          _fieldText(tester, 'backup-edit-filter-exclude-extensions-field'),
          'tmp',
        );
        expect(
          _fieldText(tester, 'backup-edit-filter-exclude-directories-field'),
          '缓存',
        );
        expect(_fieldText(tester, 'backup-edit-filter-max-size-field'), '2048');
        expect(_fieldText(tester, 'backup-edit-filter-min-size-field'), '128');
        expect(
          _chipSelected(tester, 'backup-edit-upload-strategy-auto_rename'),
          isTrue,
        );
        expect(_key('backup-edit-download-strategy-overwrite'), findsNothing);
        expect(_key('backup-edit-sync-strategy-newer_wins'), findsNothing);
        expect(_key('backup-edit-strategy-risk-warning'), findsNothing);
        expect(_key('backup-edit-strategy-safe-note'), findsOneWidget);
        expect(_enabled(tester, 'backup-edit-submit'), isFalse);

        await _tapAndSettle(tester, 'backup-edit-cancel');
        expect(_key('backup-edit-dialog'), findsNothing);
        expect(repo.updateConfigCalls, 0);
        expect(repo.updateHistory, isEmpty);
      },
    );

    testWidgets(
      'only changed advanced groups/strategies are patched, each changed group sends a full map preserving unknown nested raw extras; card summaries update after each save',
      (tester) async {
        final FakeBackupRepository repo = _repoWith(<BackupConfig>[
          _richUploadConfig(),
        ]);
        await _open(tester, repo);

        // 1) Watch group only: debounce 4500 -> 5000.
        await _openEdit(tester, 'cfg-rich');
        await _enter(tester, 'backup-edit-watch-debounce-field', '5000');
        await _tapAndSettle(tester, 'backup-edit-submit');
        expect(repo.updateConfigCalls, 1);
        BackupConfigPatch patch = repo.updateHistory[0].patch;
        expect(patch.name, isNull);
        expect(patch.localPath, isNull);
        expect(patch.remotePath, isNull);
        expect(patch.watchConfig, <String, dynamic>{
          'enabled': false,
          'debounce_ms': 5000,
          'future_watch': 'keep-w',
        });
        expect(patch.pollConfig, isNull);
        expect(patch.filterConfig, isNull);
        expect(patch.uploadConflictStrategy, isNull);
        expect(patch.downloadConflictStrategy, isNull);
        expect(patch.syncConflictStrategy, isNull);
        expect(patch.syncInitMode, isNull);
        expect(repo.configs.single.watchDebounceMs, 5000);
        expect(repo.configs.single.watchEnabled, isFalse);
        expect(repo.configs.single.rawMap['future_top'], 'keep-top');
        expect(
          (repo.configs.single.rawMap['watch_config']
              as Map<String, dynamic>)['future_watch'],
          'keep-w',
        );
        _expectCardSummary(
          tester,
          'cfg-rich',
          watch: '监听：关 · 防抖 5000ms',
          poll: '轮询：每天 07:15',
          filter: '过滤：4 条规则 · 大小 128–2048 字节',
          strategy: '上传冲突：自动重命名',
        );

        // 2) Poll group only: scheduled -> disabled (full poll map, cleared
        // schedule fields, unknown poll extra kept).
        await _openEdit(tester, 'cfg-rich');
        await _tapKey(tester, 'backup-edit-poll-mode-disabled');
        await tester.pump();
        expect(_switchValue(tester, 'backup-edit-poll-enabled-switch'), isFalse);
        expect(_enabled(tester, 'backup-edit-submit'), isTrue);
        await _tapAndSettle(tester, 'backup-edit-submit');
        expect(repo.updateConfigCalls, 2);
        patch = repo.updateHistory[1].patch;
        expect(patch.watchConfig, isNull);
        expect(patch.pollConfig, <String, dynamic>{
          'enabled': false,
          'mode': 'disabled',
          'interval_minutes': 45,
          'schedule_hour': null,
          'schedule_minute': null,
          'future_poll': 'keep-p',
        });
        expect(patch.filterConfig, isNull);
        expect(patch.uploadConflictStrategy, isNull);
        expect(repo.configs.single.pollMode, 'disabled');
        expect(repo.configs.single.pollEnabled, isFalse);
        expect(repo.configs.single.pollScheduleHour, isNull);
        expect(repo.configs.single.pollScheduleMinute, isNull);
        expect(
          (repo.configs.single.rawMap['poll_config']
              as Map<String, dynamic>)['future_poll'],
          'keep-p',
        );
        _expectCardSummary(
          tester,
          'cfg-rich',
          watch: '监听：关 · 防抖 5000ms',
          poll: '轮询：已禁用',
          filter: '过滤：4 条规则 · 大小 128–2048 字节',
          strategy: '上传冲突：自动重命名',
        );

        // 3) Filter group only: exclude tmp -> tmp,bak; max 2048 -> 4096;
        // unknown filter extra kept.
        await _openEdit(tester, 'cfg-rich');
        await _enter(
          tester,
          'backup-edit-filter-exclude-extensions-field',
          'tmp\nbak',
        );
        await _enter(tester, 'backup-edit-filter-max-size-field', '4096');
        await _tapAndSettle(tester, 'backup-edit-submit');
        expect(repo.updateConfigCalls, 3);
        patch = repo.updateHistory[2].patch;
        expect(patch.watchConfig, isNull);
        expect(patch.pollConfig, isNull);
        expect(patch.filterConfig, <String, dynamic>{
          'include_extensions': <String>['jpg', 'png'],
          'exclude_extensions': <String>['tmp', 'bak'],
          'exclude_directories': <String>['缓存'],
          'max_file_size': 4096,
          'min_file_size': 128,
          'future_filter': 'keep-f',
        });
        expect(patch.uploadConflictStrategy, isNull);
        expect(repo.configs.single.filterExcludeExtensions, <String>[
          'tmp',
          'bak',
        ]);
        expect(repo.configs.single.maxFileSizeBytes, 4096);
        expect(
          (repo.configs.single.rawMap['filter_config']
              as Map<String, dynamic>)['future_filter'],
          'keep-f',
        );
        _expectCardSummary(
          tester,
          'cfg-rich',
          watch: '监听：关 · 防抖 5000ms',
          poll: '轮询：已禁用',
          filter: '过滤：5 条规则 · 大小 128–4096 字节',
          strategy: '上传冲突：自动重命名',
        );

        // 4) Strategy only: auto_rename -> overwrite (risk warning shown);
        // only upload_conflict_strategy is patched.
        await _openEdit(tester, 'cfg-rich');
        expect(
          _chipSelected(tester, 'backup-edit-upload-strategy-auto_rename'),
          isTrue,
        );
        await _tapKey(tester, 'backup-edit-upload-strategy-overwrite');
        await tester.pump();
        expect(_key('backup-edit-strategy-risk-warning'), findsOneWidget);
        expect(
          _noteText(tester, 'backup-edit-strategy-risk-warning'),
          contains('覆盖远端'),
        );
        await _tapAndSettle(tester, 'backup-edit-submit');
        expect(repo.updateConfigCalls, 4);
        patch = repo.updateHistory[3].patch;
        expect(patch.watchConfig, isNull);
        expect(patch.pollConfig, isNull);
        expect(patch.filterConfig, isNull);
        expect(patch.uploadConflictStrategy, 'overwrite');
        expect(patch.downloadConflictStrategy, isNull);
        expect(patch.syncConflictStrategy, isNull);
        expect(patch.syncInitMode, isNull);
        expect(patch.name, isNull);
        expect(repo.configs.single.uploadConflictStrategy, 'overwrite');
        expect(repo.configs.single.rawMap['future_top'], 'keep-top');
        expect(
          (repo.configs.single.rawMap['watch_config']
              as Map<String, dynamic>)['future_watch'],
          'keep-w',
        );
        _expectCardSummary(
          tester,
          'cfg-rich',
          watch: '监听：关 · 防抖 5000ms',
          poll: '轮询：已禁用',
          filter: '过滤：5 条规则 · 大小 128–4096 字节',
          strategy: '上传冲突：覆盖远端',
        );
      },
    );

    testWidgets(
      'edit validates dirty advanced groups inline, disables save, shows Core rejection inline without losing advanced/expanded state, and succeeds after clearing error with only changed fields',
      (tester) async {
        final FakeBackupRepository repo = _repoWith(<BackupConfig>[
          _richUploadConfig(),
        ]);
        await _open(tester, repo);
        await _openEdit(tester, 'cfg-rich');

        // Dirty watch with bad debounce.
        await _enter(tester, 'backup-edit-watch-debounce-field', 'abc');
        expect(
          _fieldError(tester, 'backup-edit-watch-debounce-field'),
          '防抖时间必须是 100–60000 之间的整数（毫秒）',
        );
        expect(_enabled(tester, 'backup-edit-submit'), isFalse);

        // Dirty poll interval with 0.
        await _tapKey(tester, 'backup-edit-poll-mode-interval');
        await tester.pump();
        expect(_fieldText(tester, 'backup-edit-poll-interval-field'), '45');
        await _enter(tester, 'backup-edit-poll-interval-field', '0');
        expect(
          _fieldError(tester, 'backup-edit-poll-interval-field'),
          '轮询间隔必须为 1 及以上的整数（分钟）',
        );
        expect(_enabled(tester, 'backup-edit-submit'), isFalse);

        // Dirty filter size negative.
        await _enter(tester, 'backup-edit-filter-max-size-field', '-1');
        expect(
          _fieldError(tester, 'backup-edit-filter-max-size-field'),
          '文件大小必须为非负整数（字节，0 表示不限）',
        );
        await _tapKey(tester, 'backup-edit-submit');
        await tester.pumpAndSettle();
        expect(repo.updateConfigCalls, 0);
        expect(_key('backup-edit-dialog'), findsOneWidget);

        // Fix watch back to initial (not dirty), poll to valid 45 (mode still
        // changed from scheduled to interval), filter max 4096, strategy
        // overwrite.
        await _enter(tester, 'backup-edit-watch-debounce-field', '4500');
        expect(_fieldError(tester, 'backup-edit-watch-debounce-field'), isNull);
        await _enter(tester, 'backup-edit-poll-interval-field', '45');
        expect(_fieldError(tester, 'backup-edit-poll-interval-field'), isNull);
        await _enter(tester, 'backup-edit-filter-max-size-field', '4096');
        expect(_fieldError(tester, 'backup-edit-filter-max-size-field'), isNull);
        await _tapKey(tester, 'backup-edit-upload-strategy-overwrite');
        await tester.pump();
        expect(_enabled(tester, 'backup-edit-submit'), isTrue);

        repo.updateError = const CoreException(
          code: 'invalid_argument',
          message: '该配置有备份正在执行（或已暂停），请等待完成或先取消后再修改',
          retryable: false,
        );
        await _tapKey(tester, 'backup-edit-submit');
        await tester.pumpAndSettle();
        expect(repo.updateConfigCalls, 1);
        expect(repo.updateHistory, hasLength(1));
        expect(_key('backup-edit-dialog'), findsOneWidget);
        expect(
          _textOfKey(tester, 'backup-edit-error-text'),
          '该配置有备份正在执行（或已暂停），请等待完成或先取消后再修改',
        );
        expect(_key('backup-edit-advanced-panel'), findsOneWidget);
        expect(_fieldText(tester, 'backup-edit-watch-debounce-field'), '4500');
        expect(_fieldText(tester, 'backup-edit-poll-interval-field'), '45');
        expect(_fieldText(tester, 'backup-edit-filter-max-size-field'), '4096');
        expect(
          _chipSelected(tester, 'backup-edit-poll-mode-interval'),
          isTrue,
        );
        expect(
          _chipSelected(tester, 'backup-edit-upload-strategy-overwrite'),
          isTrue,
        );
        expect(_enabled(tester, 'backup-edit-submit'), isTrue);
        // Failed request did not mutate the config.
        final BackupConfig unchanged = repo.configs.single;
        expect(unchanged.pollMode, 'scheduled');
        expect(unchanged.maxFileSizeBytes, 2048);
        expect(unchanged.uploadConflictStrategy, 'auto_rename');

        repo.updateError = null;
        await _tapAndSettle(tester, 'backup-edit-submit');
        expect(repo.updateConfigCalls, 2);
        expect(_key('backup-edit-dialog'), findsNothing);
        final BackupConfigPatch patch = repo.updateHistory[1].patch;
        // Watch was restored to its original value, so only poll/filter/
        // strategy are sent.
        expect(patch.watchConfig, isNull);
        expect(patch.pollConfig, <String, dynamic>{
          'enabled': true,
          'mode': 'interval',
          'interval_minutes': 45,
          'schedule_hour': null,
          'schedule_minute': null,
          'future_poll': 'keep-p',
        });
        expect(patch.filterConfig, <String, dynamic>{
          'include_extensions': <String>['jpg', 'png'],
          'exclude_extensions': <String>['tmp'],
          'exclude_directories': <String>['缓存'],
          'max_file_size': 4096,
          'min_file_size': 128,
          'future_filter': 'keep-f',
        });
        expect(patch.uploadConflictStrategy, 'overwrite');
        expect(patch.downloadConflictStrategy, isNull);
        expect(patch.syncConflictStrategy, isNull);
        expect(patch.syncInitMode, isNull);
        expect(patch.name, isNull);
        final BackupConfig updated = repo.configs.single;
        expect(updated.pollMode, 'interval');
        expect(updated.pollEnabled, isTrue);
        expect(updated.pollIntervalMinutes, 45);
        expect(updated.pollScheduleHour, isNull);
        expect(updated.pollScheduleMinute, isNull);
        expect(updated.maxFileSizeBytes, 4096);
        expect(updated.uploadConflictStrategy, 'overwrite');
        expect(
          (updated.rawMap['poll_config'] as Map<String, dynamic>)['future_poll'],
          'keep-p',
        );
        expect(
          (updated.rawMap['filter_config']
              as Map<String, dynamic>)['future_filter'],
          'keep-f',
        );
        _expectCardSummary(
          tester,
          'cfg-rich',
          watch: '监听：关 · 防抖 4500ms',
          poll: '轮询：每 45 分钟',
          filter: '过滤：4 条规则 · 大小 128–4096 字节',
          strategy: '上传冲突：覆盖远端',
        );
      },
    );

    testWidgets(
      'unknown strategy/poll mode and malformed watch debounce show safe defaults + notes without blocking untouched fields; correcting groups replaces full maps while unknown enum/raw extras survive unrelated saves',
      (tester) async {
        final BackupConfig future = BackupConfig(
          id: 'cfg-future',
          name: '未来配置',
          localPath: r'D:\Future',
          remotePath: '/Future',
          direction: BackupDirection.upload,
          rawDirection: 'upload',
          watchEnabled: true,
          watchDebounceMs: 0,
          pollEnabled: true,
          pollMode: 'future_mode',
          pollIntervalMinutes: 0,
          pollScheduleHour: 99,
          pollScheduleMinute: 88,
          filterIncludeExtensions: const <String>[],
          filterExcludeExtensions: const <String>[],
          filterExcludeDirectories: const <String>[],
          maxFileSizeBytes: 0,
          minFileSizeBytes: 0,
          uploadConflictStrategy: 'future_upload',
          enabled: true,
          createdAt: DateTime.utc(2026, 12, 19, 1),
          updatedAt: DateTime.utc(2026, 12, 19, 1),
          ownerUid: 10001,
          rawMap: const <String, dynamic>{
            'id': 'cfg-future',
            'name': '未来配置',
            'direction': 'upload',
            'future_top': 'keep-top',
            'watch_config': <String, dynamic>{
              'enabled': true,
              'debounce_ms': 0,
              'future_watch': 'keep-w',
            },
            'poll_config': <String, dynamic>{
              'enabled': true,
              'mode': 'future_mode',
              'interval_minutes': 0,
              'schedule_hour': 99,
              'schedule_minute': 88,
              'future_poll': 'keep-p',
            },
            'filter_config': <String, dynamic>{
              'include_extensions': <String>[],
              'exclude_extensions': <String>[],
              'exclude_directories': <String>[],
              'max_file_size': 0,
              'min_file_size': 0,
              'future_filter': 'keep-f',
            },
          },
        );
        final FakeBackupRepository repo = _repoWith(<BackupConfig>[future]);
        await _open(tester, repo);
        _expectCardSummary(
          tester,
          'cfg-future',
          watch: '监听：开 · 防抖 0ms',
          poll: '轮询：未知模式（future_mode）',
          filter: '过滤：0 条规则 · 大小 不限',
          strategy: '策略：未知（future_upload）',
        );
        await _openEdit(tester, 'cfg-future');

        // Watch malformed value is shown verbatim but no error while untouched.
        expect(_fieldText(tester, 'backup-edit-watch-debounce-field'), '0');
        expect(
          _fieldError(tester, 'backup-edit-watch-debounce-field'),
          isNull,
        );
        // Poll normalized to safe interval 30 + abnormal note.
        expect(_chipSelected(tester, 'backup-edit-poll-mode-interval'), isTrue);
        expect(_fieldText(tester, 'backup-edit-poll-interval-field'), '30');
        expect(_key('backup-edit-poll-abnormal-note'), findsOneWidget);
        expect(
          _noteText(tester, 'backup-edit-poll-abnormal-note'),
          contains('安全默认值'),
        );
        // Unknown strategy selects no chip, note includes raw wire value.
        expect(
          _chipSelected(tester, 'backup-edit-upload-strategy-smart_dedup'),
          isFalse,
        );
        expect(_chipSelected(tester, 'backup-edit-upload-strategy-auto_rename'), isFalse);
        expect(_chipSelected(tester, 'backup-edit-upload-strategy-overwrite'), isFalse);
        expect(_key('backup-edit-strategy-unknown-note'), findsOneWidget);
        expect(
          _noteText(tester, 'backup-edit-strategy-unknown-note'),
          contains('future_upload'),
        );
        // No advanced error blocks a name-only save; untouched advance maps
        // are null (raw unknown values preserved).
        expect(_key('backup-edit-error-text'), findsNothing);
        await _enter(tester, 'backup-edit-name-field', '未来配置改名');
        expect(_enabled(tester, 'backup-edit-submit'), isTrue);
        await _tapAndSettle(tester, 'backup-edit-submit');

        BackupConfigPatch patch = repo.updateHistory.single.patch;
        expect(patch.name, '未来配置改名');
        expect(patch.watchConfig, isNull);
        expect(patch.pollConfig, isNull);
        expect(patch.filterConfig, isNull);
        expect(patch.uploadConflictStrategy, isNull);
        BackupConfig updated = repo.configs.single;
        expect(updated.name, '未来配置改名');
        expect(updated.watchDebounceMs, 0);
        expect(updated.pollMode, 'future_mode');
        expect(updated.pollIntervalMinutes, 0);
        expect(updated.pollScheduleHour, 99);
        expect(updated.uploadConflictStrategy, 'future_upload');
        expect(updated.rawMap['future_top'], 'keep-top');
        expect(
          (updated.rawMap['watch_config'] as Map<String, dynamic>)['future_watch'],
          'keep-w',
        );
        expect(
          (updated.rawMap['poll_config'] as Map<String, dynamic>)['future_poll'],
          'keep-p',
        );

        // Reopen: change watch debounce + poll mode. Full maps are sent with
        // preserved extras; unknown upload strategy stays untouched.
        await _openEdit(tester, 'cfg-future');
        await _enter(tester, 'backup-edit-watch-debounce-field', '5000');
        await _tapKey(tester, 'backup-edit-poll-mode-scheduled');
        await tester.pump();
        expect(_fieldText(tester, 'backup-edit-poll-hour-field'), '3');
        expect(_fieldText(tester, 'backup-edit-poll-minute-field'), '30');
        expect(_enabled(tester, 'backup-edit-submit'), isTrue);
        await _tapAndSettle(tester, 'backup-edit-submit');
        expect(repo.updateConfigCalls, 2);
        patch = repo.updateHistory.last.patch;
        expect(patch.name, isNull);
        expect(patch.watchConfig, <String, dynamic>{
          'enabled': true,
          'debounce_ms': 5000,
          'future_watch': 'keep-w',
        });
        expect(patch.pollConfig, <String, dynamic>{
          'enabled': true,
          'mode': 'scheduled',
          'interval_minutes': 30,
          'schedule_hour': 3,
          'schedule_minute': 30,
          'future_poll': 'keep-p',
        });
        expect(patch.filterConfig, isNull);
        expect(patch.uploadConflictStrategy, isNull);
        updated = repo.configs.single;
        expect(updated.watchDebounceMs, 5000);
        expect(updated.pollMode, 'scheduled');
        expect(updated.pollScheduleHour, 3);
        expect(updated.pollScheduleMinute, 30);
        expect(updated.uploadConflictStrategy, 'future_upload');
        expect(updated.rawMap['future_top'], 'keep-top');
        expect(
          (updated.rawMap['watch_config'] as Map<String, dynamic>)['future_watch'],
          'keep-w',
        );
        expect(
          (updated.rawMap['poll_config'] as Map<String, dynamic>)['future_poll'],
          'keep-p',
        );
        expect(
          (updated.rawMap['filter_config'] as Map<String, dynamic>)['future_filter'],
          'keep-f',
        );
        _expectCardSummary(
          tester,
          'cfg-future',
          watch: '监听：开 · 防抖 5000ms',
          poll: '轮询：每天 03:30',
          filter: '过滤：0 条规则 · 大小 不限',
          strategy: '策略：未知（future_upload）',
        );
      },
    );

    testWidgets(
      'download edit shows read-only watch disabled with note and download-only strategies; missing strategy uses default chip/note without being sent until changed',
      (tester) async {
        final BackupConfig missing = BackupConfig(
          id: 'cfg-dl-missing',
          name: '下载默认策略',
          localPath: r'D:\Download\Missing',
          remotePath: '/Download/Missing',
          direction: BackupDirection.download,
          rawDirection: 'download',
          watchEnabled: false,
          watchDebounceMs: 3000,
          pollEnabled: true,
          pollMode: 'interval',
          pollIntervalMinutes: 30,
          filterIncludeExtensions: const <String>[],
          filterExcludeExtensions: const <String>[],
          filterExcludeDirectories: const <String>[],
          maxFileSizeBytes: 0,
          minFileSizeBytes: 0,
          enabled: true,
          createdAt: DateTime.utc(2026, 12, 19, 1),
          updatedAt: DateTime.utc(2026, 12, 19, 1),
          ownerUid: 10001,
          rawMap: const <String, dynamic>{
            'id': 'cfg-dl-missing',
            'name': '下载默认策略',
            'direction': 'download',
            'watch_config': <String, dynamic>{
              'enabled': false,
              'debounce_ms': 3000,
            },
          },
        );
        final FakeBackupRepository repo = _repoWith(<BackupConfig>[missing]);
        await _open(tester, repo);
        _expectCardSummary(
          tester,
          'cfg-dl-missing',
          watch: '监听：不支持（下载）',
          poll: '轮询：每 30 分钟',
          filter: '过滤：0 条规则 · 大小 不限',
          strategy: '下载冲突：覆盖本地',
        );
        await _openEdit(tester, 'cfg-dl-missing');

        expect(_switchValue(tester, 'backup-edit-watch-enabled-switch'), isFalse);
        expect(_enabled(tester, 'backup-edit-watch-enabled-switch'), isFalse);
        expect(_key('backup-edit-watch-download-note'), findsOneWidget);
        expect(_key('backup-edit-watch-enabled-switch'), findsOneWidget);
        expect(
          _chipSelected(tester, 'backup-edit-download-strategy-overwrite'),
          isTrue,
        );
        expect(
          _key('backup-edit-strategy-missing-note'),
          findsOneWidget,
        );
        expect(_key('backup-edit-upload-strategy-smart_dedup'), findsNothing);
        expect(_key('backup-edit-sync-strategy-newer_wins'), findsNothing);
        expect(_key('backup-edit-strategy-risk-warning'), findsOneWidget);
        expect(
          _noteText(tester, 'backup-edit-strategy-risk-warning'),
          contains('覆盖本地'),
        );
        expect(_key('backup-edit-direction-readonly'), findsOneWidget);

        // Name-only save sends no default strategy/watch maps.
        await _enter(tester, 'backup-edit-name-field', '下载改名');
        await _tapAndSettle(tester, 'backup-edit-submit');
        expect(repo.updateConfigCalls, 1);
        BackupConfigPatch patch = repo.updateHistory.single.patch;
        expect(patch.name, '下载改名');
        expect(patch.watchConfig, isNull);
        expect(patch.pollConfig, isNull);
        expect(patch.filterConfig, isNull);
        expect(patch.downloadConflictStrategy, isNull);
        expect(repo.configs.single.downloadConflictStrategy, isNull);
        _expectCardSummary(
          tester,
          'cfg-dl-missing',
          watch: '监听：不支持（下载）',
          poll: '轮询：每 30 分钟',
          filter: '过滤：0 条规则 · 大小 不限',
          strategy: '下载冲突：覆盖本地',
        );

        // Selecting skip replaces only the download strategy; missing note no
        // longer applies.
        await _openEdit(tester, 'cfg-dl-missing');
        expect(_key('backup-edit-strategy-missing-note'), findsOneWidget);
        await _tapKey(tester, 'backup-edit-download-strategy-skip');
        await tester.pump();
        expect(_key('backup-edit-strategy-missing-note'), findsNothing);
        expect(_key('backup-edit-strategy-risk-warning'), findsNothing);
        expect(_key('backup-edit-strategy-safe-note'), findsOneWidget);
        await _tapAndSettle(tester, 'backup-edit-submit');
        expect(repo.updateConfigCalls, 2);
        patch = repo.updateHistory.last.patch;
        expect(patch.name, isNull);
        expect(patch.watchConfig, isNull);
        expect(patch.downloadConflictStrategy, 'skip');
        expect(patch.uploadConflictStrategy, isNull);
        expect(patch.syncConflictStrategy, isNull);
        expect(patch.syncInitMode, isNull);
        expect(repo.configs.single.downloadConflictStrategy, 'skip');
        _expectCardSummary(
          tester,
          'cfg-dl-missing',
          watch: '监听：不支持（下载）',
          poll: '轮询：每 30 分钟',
          filter: '过滤：0 条规则 · 大小 不限',
          strategy: '下载冲突：跳过',
        );
      },
    );

    testWidgets(
      'sync edit shows safe defaults + notes for missing schedule fields and unknown init mode without blocking name-only save; selecting replacements sends only those sync fields and preserves original null schedule fields',
      (tester) async {
        final BackupConfig config = BackupConfig(
          id: 'cfg-sync-future',
          name: '未来同步',
          localPath: r'D:\SyncFuture',
          remotePath: '/SyncFuture',
          direction: BackupDirection.sync,
          rawDirection: 'sync',
          watchEnabled: true,
          watchDebounceMs: 3000,
          pollEnabled: true,
          pollMode: 'scheduled',
          pollIntervalMinutes: 30,
          filterIncludeExtensions: const <String>[],
          filterExcludeExtensions: const <String>[],
          filterExcludeDirectories: const <String>[],
          maxFileSizeBytes: 0,
          minFileSizeBytes: 0,
          encryptEnabled: false,
          syncInitMode: 'future_init',
          needsFullSync: true,
          enabled: true,
          createdAt: DateTime.utc(2026, 12, 19, 1),
          updatedAt: DateTime.utc(2026, 12, 19, 1),
          ownerUid: 10001,
          rawMap: const <String, dynamic>{
            'id': 'cfg-sync-future',
            'name': '未来同步',
            'direction': 'sync',
            'future_top': 'keep-top',
            'watch_config': <String, dynamic>{
              'enabled': true,
              'debounce_ms': 3000,
              'future_watch': 'keep-w',
            },
            'poll_config': <String, dynamic>{
              'enabled': true,
              'mode': 'scheduled',
              'interval_minutes': 30,
              'schedule_hour': null,
              'schedule_minute': null,
              'future_poll': 'keep-p',
            },
            'filter_config': <String, dynamic>{
              'include_extensions': <String>[],
              'exclude_extensions': <String>[],
              'exclude_directories': <String>[],
              'max_file_size': 0,
              'min_file_size': 0,
              'future_filter': 'keep-f',
            },
          },
        );
        final FakeBackupRepository repo = _repoWith(<BackupConfig>[config]);
        await _open(tester, repo);
        _expectCardSummary(
          tester,
          'cfg-sync-future',
          watch: '监听：开 · 防抖 3000ms',
          poll: '轮询：每天 03:30',
          filter: '过滤：0 条规则 · 大小 不限',
          strategy: '策略：未知（future_init）',
        );
        await _openEdit(tester, 'cfg-sync-future');

        expect(_chipSelected(tester, 'backup-edit-poll-mode-scheduled'), isTrue);
        expect(_fieldText(tester, 'backup-edit-poll-hour-field'), '3');
        expect(_fieldText(tester, 'backup-edit-poll-minute-field'), '30');
        expect(_fieldError(tester, 'backup-edit-poll-hour-field'), isNull);
        expect(_fieldError(tester, 'backup-edit-poll-minute-field'), isNull);
        expect(_key('backup-edit-poll-abnormal-note'), findsOneWidget);
        expect(
          _noteText(tester, 'backup-edit-poll-abnormal-note'),
          contains('安全默认值'),
        );
        expect(_key('backup-edit-upload-strategy-smart_dedup'), findsNothing);
        expect(
          _chipSelected(tester, 'backup-edit-sync-strategy-newer_wins'),
          isTrue,
        );
        expect(_key('backup-edit-sync-init-auto_detect'), findsOneWidget);
        expect(_chipSelected(tester, 'backup-edit-sync-init-auto_detect'), isFalse);
        expect(_key('backup-edit-strategy-missing-note'), findsOneWidget);
        expect(_key('backup-edit-strategy-unknown-note'), findsOneWidget);
        expect(
          _noteText(tester, 'backup-edit-strategy-unknown-note'),
          contains('future_init'),
        );
        expect(_key('backup-edit-strategy-safe-note'), findsOneWidget);
        expect(_key('backup-edit-strategy-risk-warning'), findsNothing);

        // Name-only save does not submit poll (missing schedule stays null),
        // sync strategy (missing stays null) or init mode (unknown preserved).
        await _enter(tester, 'backup-edit-name-field', '未来同步改名');
        await _tapAndSettle(tester, 'backup-edit-submit');
        expect(repo.updateConfigCalls, 1);
        BackupConfigPatch patch = repo.updateHistory.single.patch;
        expect(patch.name, '未来同步改名');
        expect(patch.watchConfig, isNull);
        expect(patch.pollConfig, isNull);
        expect(patch.filterConfig, isNull);
        expect(patch.syncConflictStrategy, isNull);
        expect(patch.syncInitMode, isNull);
        expect(patch.uploadConflictStrategy, isNull);
        expect(patch.downloadConflictStrategy, isNull);
        BackupConfig updated = repo.configs.single;
        expect(updated.pollScheduleHour, isNull);
        expect(updated.pollScheduleMinute, isNull);
        expect(updated.syncConflictStrategy, isNull);
        expect(updated.syncInitMode, 'future_init');
        expect(updated.rawMap['future_top'], 'keep-top');
        expect(
          (updated.rawMap['poll_config'] as Map<String, dynamic>)['future_poll'],
          'keep-p',
        );

        // Reopen: choosing sync local_wins + init auto_detect sends only those
        // two strategy fields, with notes updated; nullable schedule untouched.
        await _openEdit(tester, 'cfg-sync-future');
        await _tapKey(tester, 'backup-edit-sync-strategy-local_wins');
        await tester.pump();
        expect(_key('backup-edit-strategy-missing-note'), findsNothing);
        expect(
          _noteText(tester, 'backup-edit-strategy-risk-warning'),
          contains('本地优先'),
        );
        await _tapKey(tester, 'backup-edit-sync-init-auto_detect');
        await tester.pump();
        expect(_key('backup-edit-strategy-unknown-note'), findsNothing);
        expect(
          _chipSelected(tester, 'backup-edit-sync-init-auto_detect'),
          isTrue,
        );
        expect(
          _noteText(tester, 'backup-edit-strategy-risk-warning'),
          contains('本地优先'),
        );
        await _tapAndSettle(tester, 'backup-edit-submit');
        expect(repo.updateConfigCalls, 2);
        patch = repo.updateHistory.last.patch;
        expect(patch.name, isNull);
        expect(patch.watchConfig, isNull);
        expect(patch.pollConfig, isNull);
        expect(patch.filterConfig, isNull);
        expect(patch.syncConflictStrategy, 'local_wins');
        expect(patch.syncInitMode, 'auto_detect');
        expect(patch.uploadConflictStrategy, isNull);
        expect(patch.downloadConflictStrategy, isNull);
        updated = repo.configs.single;
        expect(updated.syncConflictStrategy, 'local_wins');
        expect(updated.syncInitMode, 'auto_detect');
        expect(updated.pollMode, 'scheduled');
        expect(updated.pollScheduleHour, isNull);
        expect(updated.pollScheduleMinute, isNull);
        expect(
          (updated.rawMap['poll_config'] as Map<String, dynamic>)['future_poll'],
          'keep-p',
        );
        _expectCardSummary(
          tester,
          'cfg-sync-future',
          watch: '监听：开 · 防抖 3000ms',
          poll: '轮询：每天 03:30',
          filter: '过滤：0 条规则 · 大小 不限',
          strategy: '同步冲突：本地优先 · 初始化：自动检测',
        );
      },
    );

    testWidgets(
      'legacy download watch enabled=true is displayed forced-off/disabled; name-only save preserves raw value and editing debounce explicitly writes enabled=false',
      (tester) async {
        final BackupConfig legacyDownload = BackupConfig(
          id: 'cfg-dl-legacy',
          name: '旧下载监听',
          localPath: r'D:\Download\Legacy',
          remotePath: '/Download/Legacy',
          direction: BackupDirection.download,
          rawDirection: 'download',
          watchEnabled: true,
          watchDebounceMs: 3000,
          pollEnabled: true,
          pollMode: 'interval',
          pollIntervalMinutes: 30,
          filterIncludeExtensions: const <String>[],
          filterExcludeExtensions: const <String>[],
          filterExcludeDirectories: const <String>[],
          maxFileSizeBytes: 0,
          minFileSizeBytes: 0,
          encryptEnabled: false,
          downloadConflictStrategy: 'overwrite',
          enabled: true,
          createdAt: DateTime.utc(2026, 12, 19, 1),
          updatedAt: DateTime.utc(2026, 12, 19, 1),
          ownerUid: 10001,
          rawMap: const <String, dynamic>{
            'id': 'cfg-dl-legacy',
            'name': '旧下载监听',
            'direction': 'download',
            'watch_config': <String, dynamic>{
              'enabled': true,
              'debounce_ms': 3000,
              'future_watch': 'keep-w',
            },
          },
        );
        final FakeBackupRepository repo = _repoWith(<BackupConfig>[
          legacyDownload,
        ]);
        await _open(tester, repo);
        _expectCardSummary(
          tester,
          'cfg-dl-legacy',
          watch: '监听：不支持（下载）',
          poll: '轮询：每 30 分钟',
          filter: '过滤：0 条规则 · 大小 不限',
          strategy: '下载冲突：覆盖本地',
        );
        await _openEdit(tester, 'cfg-dl-legacy');
        expect(_switchValue(tester, 'backup-edit-watch-enabled-switch'), isFalse);
        expect(_enabled(tester, 'backup-edit-watch-enabled-switch'), isFalse);
        expect(_key('backup-edit-watch-download-note'), findsOneWidget);
        expect(_fieldText(tester, 'backup-edit-watch-debounce-field'), '3000');
        expect(_fieldError(tester, 'backup-edit-watch-debounce-field'), isNull);

        // Name-only save: watch group untouched -> watch_config omitted, raw
        // legacy value remains until a watch edit explicitly normalizes it.
        await _enter(tester, 'backup-edit-name-field', '旧下载改名');
        await _tapAndSettle(tester, 'backup-edit-submit');
        expect(repo.updateHistory.single.patch.watchConfig, isNull);
        expect(repo.updateHistory.single.patch.downloadConflictStrategy, isNull);
        expect(repo.configs.single.watchEnabled, isTrue);
        expect(repo.configs.single.name, '旧下载改名');

        // Debounce edit marks watch dirty and builds enabled=false + raw extra.
        await _openEdit(tester, 'cfg-dl-legacy');
        await _enter(tester, 'backup-edit-watch-debounce-field', '4000');
        await _tapAndSettle(tester, 'backup-edit-submit');
        expect(repo.updateConfigCalls, 2);
        final BackupConfigPatch patch = repo.updateHistory.last.patch;
        expect(patch.name, isNull);
        expect(patch.watchConfig, <String, dynamic>{
          'enabled': false,
          'debounce_ms': 4000,
          'future_watch': 'keep-w',
        });
        expect(patch.pollConfig, isNull);
        expect(patch.filterConfig, isNull);
        expect(patch.uploadConflictStrategy, isNull);
        expect(patch.downloadConflictStrategy, isNull);
        expect(patch.syncConflictStrategy, isNull);
        expect(patch.syncInitMode, isNull);
        expect(repo.configs.single.watchEnabled, isFalse);
        expect(repo.configs.single.watchDebounceMs, 4000);
        expect(
          (repo.configs.single.rawMap['watch_config']
              as Map<String, dynamic>)['future_watch'],
          'keep-w',
        );
      },
    );
  });

  group('Advanced backup responsive layout', () {
    testWidgets(
      'phone 400x860 fits expanded create advanced fields across directions/modes and rich edit dialog without overflow; cancel makes no writes',
      (tester) async {
        final FakeBackupRepository repo = _repoWith(<BackupConfig>[
          _richUploadConfig(),
        ]);
        await _open(tester, repo, size: const Size(400, 860));
        expect(tester.takeException(), isNull);

        // Card advanced summary wraps on phone.
        await tester.scrollUntilVisible(
          _key('backup-config-advanced-summary-cfg-rich'),
          220,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        _expectCardSummary(
          tester,
          'cfg-rich',
          watch: '监听：关 · 防抖 4500ms',
          poll: '轮询：每天 07:15',
          filter: '过滤：4 条规则 · 大小 128–2048 字节',
          strategy: '上传冲突：自动重命名',
        );

        await _openCreate(tester);
        await _expandCreate(tester);
        expect(_key('backup-create-advanced-watch-section'), findsOneWidget);
        expect(_key('backup-create-advanced-strategy-section'), findsOneWidget);
        await _tapKey(tester, 'backup-create-poll-mode-scheduled');
        await tester.pump();
        expect(_key('backup-create-poll-hour-field'), findsOneWidget);
        await _tapKey(tester, 'backup-create-poll-mode-disabled');
        await tester.pump();
        expect(_key('backup-create-poll-disabled-note'), findsOneWidget);
        await _tapKey(tester, 'backup-create-direction-download');
        await tester.pump();
        expect(_key('backup-create-watch-download-note'), findsOneWidget);
        await _tapKey(tester, 'backup-create-direction-sync');
        await tester.pump();
        expect(_key('backup-create-sync-strategy-newer_wins'), findsOneWidget);
        await _enter(tester, 'backup-create-watch-debounce-field', '30000');
        await _enter(
          tester,
          'backup-create-filter-include-extensions-field',
          'jpg, png, mp4, mov, pdf, docx, xlsx, pptx',
        );
        await _enter(tester, 'backup-create-filter-max-size-field', '104857600');
        expect(tester.takeException(), isNull);
        await _tapAndSettle(tester, 'backup-create-cancel');
        expect(repo.createConfigCalls, 0);
        expect(tester.takeException(), isNull);

        // Rich edit dialog is expanded by default on phone and scrollable.
        await _openEdit(tester, 'cfg-rich');
        expect(_key('backup-edit-advanced-panel'), findsOneWidget);
        expect(_key('backup-edit-filter-include-extensions-field'), findsOneWidget);
        await _reveal(tester, _key('backup-edit-submit'));
        await tester.pump();
        expect(tester.takeException(), isNull);
        await _tapAndSettle(tester, 'backup-edit-cancel');
        expect(repo.updateConfigCalls, 0);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
