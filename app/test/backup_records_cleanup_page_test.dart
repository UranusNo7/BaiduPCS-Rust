import 'dart:async';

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
  if (widget is Checkbox) return widget.onChanged != null;
  if (widget is ChoiceChip) return widget.onSelected != null;
  if (widget is InkWell) return widget.onTap != null;
  if (widget is TextField) return widget.enabled != false;
  throw StateError('unsupported widget $widget for $key');
}

bool _fieldEnabled(WidgetTester tester, String key) {
  return tester.widget<TextField>(_key(key)).enabled != false;
}

bool _checkboxValue(WidgetTester tester, String key) {
  return tester.widget<Checkbox>(_key(key)).value ?? false;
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
  Size size = const Size(1440, 1300),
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

Future<void> _openDialog(WidgetTester tester) async {
  await _tapAndSettle(tester, 'backup-records-cleanup');
  expect(_key('backup-records-cleanup-dialog'), findsOneWidget);
}

void _expectPageCounts(
  WidgetTester tester, {
  required int upload,
  required int download,
  required int snapshot,
  int? total,
}) {
  expect(_textOfKey(tester, 'backup-records-upload-count'), '$upload');
  expect(_textOfKey(tester, 'backup-records-download-count'), '$download');
  expect(_textOfKey(tester, 'backup-records-snapshot-count'), '$snapshot');
  expect(
    _textOfKey(tester, 'backup-records-total-count'),
    '${total ?? upload + download + snapshot}',
  );
}

void _expectDialogCounts(
  WidgetTester tester, {
  required int upload,
  required int download,
  required int snapshot,
  int? total,
}) {
  expect(_textOfKey(tester, 'backup-records-cleanup-upload-count'), '$upload');
  expect(
    _textOfKey(tester, 'backup-records-cleanup-download-count'),
    '$download',
  );
  expect(
    _textOfKey(tester, 'backup-records-cleanup-snapshot-count'),
    '$snapshot',
  );
  expect(
    _textOfKey(tester, 'backup-records-cleanup-total-count'),
    '${total ?? upload + download + snapshot}',
  );
}

void main() {
  group('Backup records panel', () {
    testWidgets(
      'stats loading shows independent skeleton and does not block service/encryption/config actions; gated response renders counts and manual refresh updates them',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        final Completer<void> statsGate = Completer<void>();
        repo.statsGate = statsGate;
        await _open(tester, repo);

        expect(_key('backup-records-panel'), findsOneWidget);
        expect(_key('backup-records-loading'), findsOneWidget);
        expect(_key('backup-records-error'), findsNothing);
        expect(_key('backup-records-upload-count'), findsNothing);
        // Record stats loading must not block existing overview/config actions.
        expect(_key('backup-manager-status-panel'), findsOneWidget);
        expect(_key('backup-encryption-status-panel'), findsOneWidget);
        expect(_key('backup-config-card-backup-upload'), findsOneWidget);
        expect(_enabled(tester, 'backup-new-button'), isTrue);
        expect(_enabled(tester, 'backup-refresh-button'), isTrue);
        expect(_enabled(tester, 'backup-manage-keys'), isTrue);
        expect(_enabled(tester, 'backup-records-cleanup'), isTrue);
        expect(repo.statsCalls, 1);

        statsGate.complete();
        await tester.pumpAndSettle();
        expect(_key('backup-records-loading'), findsNothing);
        _expectPageCounts(tester, upload: 12, download: 5, snapshot: 3);
        expect(repo.statsCalls, 1);
        expect(tester.takeException(), isNull);

        repo.recordStatsOverride = const BackupRecordStats(
          uploadCount: 9,
          downloadCount: 2,
          snapshotCount: 1,
        );
        await _tapAndSettle(tester, 'backup-refresh-button');
        _expectPageCounts(tester, upload: 9, download: 2, snapshot: 1);
        expect(repo.statsCalls, 2);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'page stats error shows Core message inline with retry while other panels/configs remain usable; dialog opens on error, loads/retries independently, and page retry succeeds',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        )..recordStatsError = const CoreException(
          code: 'internal',
          message: '自动备份管理器未初始化',
          retryable: false,
        );
        await _open(tester, repo);

        expect(_key('backup-records-panel'), findsOneWidget);
        expect(_key('backup-records-error'), findsOneWidget);
        expect(
          _textOfKey(tester, 'backup-records-error-text'),
          '自动备份管理器未初始化',
        );
        expect(_key('backup-records-retry'), findsOneWidget);
        // Existing panels/configs are still rendered and actionable.
        expect(_key('backup-manager-status-panel'), findsOneWidget);
        expect(_key('backup-encryption-status-panel'), findsOneWidget);
        expect(_key('backup-config-card-backup-upload'), findsOneWidget);
        expect(_enabled(tester, 'backup-new-button'), isTrue);
        expect(_enabled(tester, 'backup-records-cleanup'), isTrue);
        expect(repo.statsCalls, 1);
        expect(tester.takeException(), isNull);

        // Dialog has its own header stats load; it also sees the Core error.
        await _openDialog(tester);
        expect(_key('backup-records-cleanup-stats-error-text'), findsOneWidget);
        expect(
          _textOfKey(tester, 'backup-records-cleanup-stats-error-text'),
          '自动备份管理器未初始化',
        );
        expect(_key('backup-records-cleanup-upload-count'), findsNothing);
        expect(
          _enabled(tester, 'backup-records-cleanup-stats-retry'),
          isTrue,
        );
        expect(repo.statsCalls, 2);

        repo.recordStatsError = null;
        await _tapAndSettle(tester, 'backup-records-cleanup-stats-retry');
        expect(_key('backup-records-cleanup-stats-error-text'), findsNothing);
        _expectDialogCounts(tester, upload: 12, download: 5, snapshot: 3);
        expect(repo.statsCalls, 3);
        // Page panel stays in its own error state until explicitly retried.
        expect(_key('backup-records-error'), findsOneWidget);

        await _tapAndSettle(tester, 'backup-records-cleanup-cancel');
        expect(_key('backup-records-cleanup-dialog'), findsNothing);
        expect(repo.cleanupCalls, 0);
        await _tapAndSettle(tester, 'backup-records-retry');
        expect(_key('backup-records-error'), findsNothing);
        _expectPageCounts(tester, upload: 12, download: 5, snapshot: 3);
        expect(repo.statsCalls, 4);
        expect(repo.cleanupCalls, 0);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Backup records cleanup dialog', () {
    testWidgets(
      'defaults 30 days/unchecked/disabled, shows independent counts + strong warnings; validates days range; ack controls confirm; cancel and close send zero requests and reopening resets state',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        await _open(tester, repo);
        _expectPageCounts(tester, upload: 12, download: 5, snapshot: 3);
        expect(repo.statsCalls, 1);

        await _openDialog(tester);
        expect(repo.statsCalls, 2);
        expect(_fieldText(tester, 'backup-records-cleanup-days'), '30');
        expect(_fieldError(tester, 'backup-records-cleanup-days'), isNull);
        expect(_checkboxValue(tester, 'backup-records-cleanup-ack'), isFalse);
        expect(_enabled(tester, 'backup-records-cleanup-confirm'), isFalse);
        expect(_enabled(tester, 'backup-records-cleanup-cancel'), isTrue);
        expect(_enabled(tester, 'backup-records-cleanup-close'), isTrue);
        _expectDialogCounts(tester, upload: 12, download: 5, snapshot: 3);

        final String warning = _textOfKey(
          tester,
          'backup-records-cleanup-warning',
        );
        expect(warning, contains('早于 30 天'));
        expect(warning, contains('上传记录'));
        expect(warning, contains('下载记录'));
        expect(warning, contains('已完成的加密快照映射'));
        expect(warning, contains('未完成的加密快照'));
        expect(warning, contains('任务'));
        expect(warning, contains('备份配置'));
        expect(warning, contains('本地文件与云盘文件不受影响'));
        expect(warning, contains('不可恢复'));
        expect(find.text('我已知晓：过期记录/已完成快照将被永久删除且不可恢复'), findsOneWidget);
        expect(find.textContaining('只清理早于 30 天的记录'), findsOneWidget);
        expect(find.text('确认清理'), findsOneWidget);

        // Valid input while unchecked keeps confirmation disabled; warning and
        // helper follow the entered days.
        await _enter(tester, 'backup-records-cleanup-days', '7');
        expect(_enabled(tester, 'backup-records-cleanup-confirm'), isFalse);
        expect(
          _textOfKey(tester, 'backup-records-cleanup-warning'),
          contains('早于 7 天'),
        );
        expect(find.textContaining('只清理早于 7 天的记录'), findsOneWidget);

        // Checked + invalid days remains blocked with inline error.
        await _tapAndSettle(tester, 'backup-records-cleanup-ack');
        expect(_checkboxValue(tester, 'backup-records-cleanup-ack'), isTrue);
        expect(_enabled(tester, 'backup-records-cleanup-confirm'), isTrue);
        for (final String invalid in <String>[
          '0',
          '-1',
          '-365',
          'abc',
          '1.5',
          '',
          '36501',
          '999999999999999999999',
        ]) {
          await _enter(tester, 'backup-records-cleanup-days', invalid);
          expect(
            _fieldError(tester, 'backup-records-cleanup-days'),
            '清理天数必须为 1–36500 之间的整数（天）',
            reason: 'days=$invalid',
          );
          expect(
            _enabled(tester, 'backup-records-cleanup-confirm'),
            isFalse,
            reason: 'confirm blocked for $invalid',
          );
        }
        for (final String valid in <String>['1', '36500']) {
          await _enter(tester, 'backup-records-cleanup-days', valid);
          expect(_fieldError(tester, 'backup-records-cleanup-days'), isNull);
          expect(_enabled(tester, 'backup-records-cleanup-confirm'), isTrue);
        }

        await _enter(tester, 'backup-records-cleanup-days', '7');
        await _tapAndSettle(tester, 'backup-records-cleanup-ack');
        expect(_checkboxValue(tester, 'backup-records-cleanup-ack'), isFalse);
        expect(_enabled(tester, 'backup-records-cleanup-confirm'), isFalse);

        await _tapAndSettle(tester, 'backup-records-cleanup-cancel');
        expect(_key('backup-records-cleanup-dialog'), findsNothing);
        expect(repo.cleanupCalls, 0);
        expect(repo.cleanupDays, isEmpty);
        expect(repo.statsCalls, 2);

        // Reopening restores 30 days / unchecked / no result.
        await _openDialog(tester);
        expect(repo.statsCalls, 3);
        expect(_fieldText(tester, 'backup-records-cleanup-days'), '30');
        expect(_checkboxValue(tester, 'backup-records-cleanup-ack'), isFalse);
        expect(_enabled(tester, 'backup-records-cleanup-confirm'), isFalse);
        expect(_key('backup-records-cleanup-result'), findsNothing);
        await _tapAndSettle(tester, 'backup-records-cleanup-close');
        expect(_key('backup-records-cleanup-dialog'), findsNothing);
        expect(repo.cleanupCalls, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'confirm calls cleanupRecords(days: 30), busy disables input/ack/confirm/cancel/close, success shows per-category result and refreshes page card + dialog stats; second cleanup shows zero-result copy and clears ack',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        await _open(tester, repo);
        await _openDialog(tester);
        _expectPageCounts(tester, upload: 12, download: 5, snapshot: 3);
        _expectDialogCounts(tester, upload: 12, download: 5, snapshot: 3);
        expect(repo.statsCalls, 2);

        final Completer<void> cleanupGate = Completer<void>();
        repo.cleanupGate = cleanupGate;
        await _tapAndSettle(tester, 'backup-records-cleanup-ack');
        expect(_enabled(tester, 'backup-records-cleanup-confirm'), isTrue);
        await _tapKey(tester, 'backup-records-cleanup-confirm');
        await tester.pump();
        expect(repo.cleanupCalls, 1);
        expect(repo.cleanupDays, <int?>[30]);
        expect(find.text('正在清理…'), findsOneWidget);

        // All dialog controls are disabled while cleanup is in flight.
        expect(_fieldEnabled(tester, 'backup-records-cleanup-days'), isFalse);
        expect(_enabled(tester, 'backup-records-cleanup-ack'), isFalse);
        expect(_enabled(tester, 'backup-records-cleanup-confirm'), isFalse);
        expect(_enabled(tester, 'backup-records-cleanup-cancel'), isFalse);
        expect(_enabled(tester, 'backup-records-cleanup-close'), isFalse);
        expect(_checkboxValue(tester, 'backup-records-cleanup-ack'), isTrue);
        expect(repo.statsCalls, 2); // no refresh before cleanup completes

        cleanupGate.complete();
        await tester.pumpAndSettle();
        expect(repo.cleanupCalls, 1);
        expect(_key('backup-records-cleanup-dialog'), findsOneWidget);
        expect(_key('backup-records-cleanup-error-text'), findsNothing);
        expect(
          _textOfKey(tester, 'backup-records-cleanup-result'),
          '已清理上传记录 8 条、下载记录 4 条、加密快照 2 条',
        );
        // Acknowledgement must be given again; days remain editable.
        expect(_checkboxValue(tester, 'backup-records-cleanup-ack'), isFalse);
        expect(_fieldEnabled(tester, 'backup-records-cleanup-days'), isTrue);
        expect(_fieldText(tester, 'backup-records-cleanup-days'), '30');
        expect(_enabled(tester, 'backup-records-cleanup-confirm'), isFalse);
        expect(_enabled(tester, 'backup-records-cleanup-cancel'), isTrue);
        expect(_enabled(tester, 'backup-records-cleanup-close'), isTrue);
        // Both the page card and dialog header were refreshed after cleanup.
        _expectPageCounts(tester, upload: 4, download: 1, snapshot: 1);
        _expectDialogCounts(tester, upload: 4, download: 1, snapshot: 1);
        expect(repo.statsCalls, 4);
        expect(tester.takeException(), isNull);

        // Second cleanup with the same days yields zero deletions and the
        // explicit "nothing eligible" suffix.
        repo.cleanupGate = null;
        await _tapAndSettle(tester, 'backup-records-cleanup-ack');
        await _tapAndSettle(tester, 'backup-records-cleanup-confirm');
        expect(repo.cleanupCalls, 2);
        expect(repo.cleanupDays, <int?>[30, 30]);
        expect(
          _textOfKey(tester, 'backup-records-cleanup-result'),
          '已清理上传记录 0 条、下载记录 0 条、加密快照 0 条；没有可清理的过期记录',
        );
        expect(_checkboxValue(tester, 'backup-records-cleanup-ack'), isFalse);
        expect(_enabled(tester, 'backup-records-cleanup-confirm'), isFalse);
        _expectPageCounts(tester, upload: 4, download: 1, snapshot: 1);
        _expectDialogCounts(tester, upload: 4, download: 1, snapshot: 1);
        expect(repo.statsCalls, 6);

        // Changing days clears the previous result; confirm remains disabled
        // until the second acknowledgement is checked again.
        await _enter(tester, 'backup-records-cleanup-days', '7');
        expect(_key('backup-records-cleanup-result'), findsNothing);
        expect(_enabled(tester, 'backup-records-cleanup-confirm'), isFalse);
        expect(
          _textOfKey(tester, 'backup-records-cleanup-warning'),
          contains('早于 7 天'),
        );
        await _tapAndSettle(tester, 'backup-records-cleanup-cancel');
        expect(_key('backup-records-cleanup-dialog'), findsNothing);
        expect(repo.cleanupCalls, 2);

        // Reopen resets days/unchecked/result while keeping current stats.
        await _openDialog(tester);
        expect(_fieldText(tester, 'backup-records-cleanup-days'), '30');
        expect(_checkboxValue(tester, 'backup-records-cleanup-ack'), isFalse);
        expect(_key('backup-records-cleanup-result'), findsNothing);
        _expectDialogCounts(tester, upload: 4, download: 1, snapshot: 1);
        await _tapAndSettle(tester, 'backup-records-cleanup-cancel');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'custom cleanupResultOverride is displayed and stats decrease clamp at zero after explicit days are sent',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        )..cleanupResultOverride = const BackupCleanupResult(
          uploadDeleted: 20,
          downloadDeleted: 1,
          snapshotDeleted: 5,
        );
        await _open(tester, repo);
        await _openDialog(tester);
        await _enter(tester, 'backup-records-cleanup-days', '14');
        await _tapAndSettle(tester, 'backup-records-cleanup-ack');
        await _tapAndSettle(tester, 'backup-records-cleanup-confirm');
        expect(repo.cleanupCalls, 1);
        expect(repo.cleanupDays, <int?>[14]);
        expect(
          _textOfKey(tester, 'backup-records-cleanup-result'),
          '已清理上传记录 20 条、下载记录 1 条、加密快照 5 条',
        );
        _expectPageCounts(tester, upload: 0, download: 4, snapshot: 0);
        _expectDialogCounts(tester, upload: 0, download: 4, snapshot: 0);
        expect(_checkboxValue(tester, 'backup-records-cleanup-ack'), isFalse);
        expect(_enabled(tester, 'backup-records-cleanup-confirm'), isFalse);
        expect(repo.cleanupResultOverride, isNotNull);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'dialog header stats loading/error/retry is independent from an already successful page card and continues working while the card keeps its snapshot',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        await _open(tester, repo);
        _expectPageCounts(tester, upload: 12, download: 5, snapshot: 3);
        expect(repo.statsCalls, 1);

        final Completer<void> statsGate = Completer<void>();
        repo.statsGate = statsGate;
        repo.recordStatsError = const CoreException(
          code: 'internal',
          message: '读取记录统计失败：连接中断',
          retryable: false,
        );
        await _openDialog(tester);
        expect(repo.statsCalls, 2);
        expect(
          _key('backup-records-cleanup-stats-loading'),
          findsOneWidget,
        );
        expect(find.text('正在加载记录统计…'), findsOneWidget);
        expect(_key('backup-records-cleanup-upload-count'), findsNothing);
        // Page card still shows its successful snapshot while dialog loads.
        _expectPageCounts(tester, upload: 12, download: 5, snapshot: 3);

        statsGate.complete();
        await tester.pumpAndSettle();
        expect(
          _key('backup-records-cleanup-stats-loading'),
          findsNothing,
        );
        expect(
          _textOfKey(tester, 'backup-records-cleanup-stats-error-text'),
          '读取记录统计失败：连接中断',
        );
        expect(
          _enabled(tester, 'backup-records-cleanup-stats-retry'),
          isTrue,
        );
        _expectPageCounts(tester, upload: 12, download: 5, snapshot: 3);

        repo.recordStatsError = null;
        repo.statsGate = null;
        await _tapAndSettle(tester, 'backup-records-cleanup-stats-retry');
        expect(_key('backup-records-cleanup-stats-error-text'), findsNothing);
        _expectDialogCounts(tester, upload: 12, download: 5, snapshot: 3);
        expect(repo.statsCalls, 3);
        _expectPageCounts(tester, upload: 12, download: 5, snapshot: 3);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'cleanup failure shows Core message inline, keeps days and checked acknowledgement, does not refresh stats, and retry with a different result succeeds',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        await _open(tester, repo);
        await _openDialog(tester);
        await _enter(tester, 'backup-records-cleanup-days', '7');
        await _tapAndSettle(tester, 'backup-records-cleanup-ack');
        expect(_checkboxValue(tester, 'backup-records-cleanup-ack'), isTrue);

        repo.cleanupError = const CoreException(
          code: 'readonly',
          message: '备份存储为只读模式，无法清理过期记录',
          retryable: false,
        );
        await _tapAndSettle(tester, 'backup-records-cleanup-confirm');
        expect(repo.cleanupCalls, 1);
        expect(repo.cleanupDays, <int?>[7]);
        expect(_key('backup-records-cleanup-dialog'), findsOneWidget);
        expect(_key('backup-records-cleanup-error'), findsOneWidget);
        expect(
          _textOfKey(tester, 'backup-records-cleanup-error-text'),
          '备份存储为只读模式，无法清理过期记录',
        );
        expect(_key('backup-records-cleanup-result'), findsNothing);
        expect(_fieldText(tester, 'backup-records-cleanup-days'), '7');
        expect(_checkboxValue(tester, 'backup-records-cleanup-ack'), isTrue);
        expect(_enabled(tester, 'backup-records-cleanup-confirm'), isTrue);
        expect(_fieldEnabled(tester, 'backup-records-cleanup-days'), isTrue);
        expect(_enabled(tester, 'backup-records-cleanup-cancel'), isTrue);
        // Failed cleanup did not refresh stats.
        expect(repo.statsCalls, 2);
        _expectPageCounts(tester, upload: 12, download: 5, snapshot: 3);
        _expectDialogCounts(tester, upload: 12, download: 5, snapshot: 3);

        repo.cleanupError = null;
        repo.cleanupResultOverride = const BackupCleanupResult(
          uploadDeleted: 3,
          downloadDeleted: 2,
          snapshotDeleted: 1,
        );
        await _tapAndSettle(tester, 'backup-records-cleanup-confirm');
        expect(repo.cleanupCalls, 2);
        expect(repo.cleanupDays, <int?>[7, 7]);
        expect(_key('backup-records-cleanup-error'), findsNothing);
        expect(
          _textOfKey(tester, 'backup-records-cleanup-result'),
          '已清理上传记录 3 条、下载记录 2 条、加密快照 1 条',
        );
        expect(_checkboxValue(tester, 'backup-records-cleanup-ack'), isFalse);
        expect(_fieldText(tester, 'backup-records-cleanup-days'), '7');
        _expectPageCounts(tester, upload: 9, download: 3, snapshot: 2);
        _expectDialogCounts(tester, upload: 9, download: 3, snapshot: 2);
        expect(repo.statsCalls, 4);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Backup records account/session & layout', () {
    testWidgets(
      'account switch auto-closes the cleanup dialog even while cleanup is in flight; old repository disposed, old cleanup completion cannot overwrite new stats; logout also closes an open dialog and disposes session state',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          additionalAccounts: const <AuthUser>[_secondUser],
        );
        final List<FakeBackupRepository> repos = <FakeBackupRepository>[];
        final List<bool> disposed = <bool>[];
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1200),
          overrides: <Override>[
            authRepositoryProvider.overrideWithValue(auth),
            backupRepositoryProvider.overrideWith((Ref ref) {
              final int index = repos.length;
              final FakeBackupRepository repo = FakeBackupRepository(
                seedDemo: false,
                latency: Duration.zero,
              );
              repo.recordStatsOverride = index == 0
                  ? const BackupRecordStats(
                      uploadCount: 11,
                      downloadCount: 4,
                      snapshotCount: 2,
                    )
                  : const BackupRecordStats(
                      uploadCount: 7,
                      downloadCount: 3,
                      snapshotCount: 1,
                    );
              repos.add(repo);
              disposed.add(false);
              ref.onDispose(() => disposed[index] = true);
              return repo;
            }),
          ],
        );
        await goTo(tester, harness, '/backup');
        expect(repos, hasLength(1));
        final FakeBackupRepository oldRepo = repos.first;
        _expectPageCounts(tester, upload: 11, download: 4, snapshot: 2);

        await _openDialog(tester);
        _expectDialogCounts(tester, upload: 11, download: 4, snapshot: 2);
        expect(oldRepo.statsCalls, 2);
        final Completer<void> oldCleanupGate = Completer<void>();
        oldRepo.cleanupGate = oldCleanupGate;
        await _enter(tester, 'backup-records-cleanup-days', '7');
        await _tapAndSettle(tester, 'backup-records-cleanup-ack');
        await _tapKey(tester, 'backup-records-cleanup-confirm');
        await tester.pump();
        expect(oldRepo.cleanupCalls, 1);
        expect(oldRepo.cleanupDays, <int?>[7]);
        expect(find.text('正在清理…'), findsOneWidget);

        // Session switches account while cleanup is busy/in modal.
        await harness.container
            .read(authControllerProvider.notifier)
            .switchAccount('200002');
        await tester.pumpAndSettle();
        expect(harness.container.read(authUserProvider)?.uid, '200002');
        expect(_key('backup-records-cleanup-dialog'), findsNothing);
        expect(find.text('正在清理…'), findsNothing);
        expect(disposed.first, isTrue);
        expect(repos.length, greaterThanOrEqualTo(2));
        await goTo(tester, harness, '/backup');
        expect(_key('backup-records-panel'), findsOneWidget);
        _expectPageCounts(tester, upload: 7, download: 3, snapshot: 1);
        final FakeBackupRepository newRepo =
            harness.container.read(backupRepositoryProvider)
                as FakeBackupRepository;
        final int newRepoIndex = repos.indexOf(newRepo);
        expect(newRepo, isNot(same(oldRepo)));
        expect(newRepoIndex, greaterThanOrEqualTo(1));
        final int oldStatsCallsBeforeCompletion = oldRepo.statsCalls;
        final int newStatsCallsBefore = newRepo.statsCalls;
        final int newCleanupCallsBefore = newRepo.cleanupCalls;

        // Completing the stale old cleanup must not reload old stats, write
        // state, reopen the dialog, or change the new account's snapshot.
        oldCleanupGate.complete();
        await tester.pumpAndSettle();
        expect(oldRepo.statsCalls, oldStatsCallsBeforeCompletion);
        expect(newRepo.statsCalls, newStatsCallsBefore);
        expect(newRepo.cleanupCalls, newCleanupCallsBefore);
        expect(_key('backup-records-cleanup-dialog'), findsNothing);
        _expectPageCounts(tester, upload: 7, download: 3, snapshot: 1);
        expect(tester.takeException(), isNull);

        // Logout while a cleanup dialog is open auto-closes it and disposes
        // the active account repository.
        await _openDialog(tester);
        _expectDialogCounts(tester, upload: 7, download: 3, snapshot: 1);
        await harness.container.read(authControllerProvider.notifier).logout();
        await tester.pumpAndSettle();
        expect(find.byType(LoginPage), findsOneWidget);
        expect(_key('backup-records-cleanup-dialog'), findsNothing);
        expect(_key('backup-records-panel'), findsNothing);
        expect(disposed[newRepoIndex], isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'phone 400x860: compact records card and cleanup dialog fit/scroll without overflow; counts/warnings/ack/validation reachable; cancel sends zero requests',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        await _open(tester, repo, size: const Size(400, 860));
        expect(_key('backup-records-panel'), findsOneWidget);
        expect(_key('backup-records-cleanup'), findsOneWidget);
        _expectPageCounts(tester, upload: 12, download: 5, snapshot: 3);
        expect(tester.takeException(), isNull);

        await _openDialog(tester);
        expect(_key('backup-records-cleanup-stats'), findsOneWidget);
        _expectDialogCounts(tester, upload: 12, download: 5, snapshot: 3);
        expect(
          _textOfKey(tester, 'backup-records-cleanup-warning'),
          contains('不可恢复'),
        );
        await _enter(tester, 'backup-records-cleanup-days', '0');
        expect(
          _fieldError(tester, 'backup-records-cleanup-days'),
          '清理天数必须为 1–36500 之间的整数（天）',
        );
        expect(_enabled(tester, 'backup-records-cleanup-confirm'), isFalse);
        await _enter(tester, 'backup-records-cleanup-days', '36500');
        await _tapAndSettle(tester, 'backup-records-cleanup-ack');
        expect(_checkboxValue(tester, 'backup-records-cleanup-ack'), isTrue);
        expect(_enabled(tester, 'backup-records-cleanup-confirm'), isTrue);
        await _reveal(tester, _key('backup-records-cleanup-confirm'));
        expect(tester.takeException(), isNull);
        await _tapAndSettle(tester, 'backup-records-cleanup-cancel');
        expect(_key('backup-records-cleanup-dialog'), findsNothing);
        expect(repo.cleanupCalls, 0);
        expect(repo.cleanupDays, isEmpty);

        // Existing config content remains scrollable below the new card.
        await tester.scrollUntilVisible(
          _key('backup-config-card-backup-upload'),
          220,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(_key('backup-config-card-backup-upload'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
