import 'dart:async';
import 'dart:convert';

import 'package:baidupcs_app/data/core_events.dart';
import 'package:baidupcs_app/data/fake_core_events_source.dart';
import 'package:baidupcs_app/data/fake_share_sync_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

typedef _AdvancedHarness = ({
  AppHarness app,
  FakeShareSyncRepository repo,
  FakeCoreEventsSource source,
});

Future<_AdvancedHarness> _open(
  WidgetTester tester,
  FakeShareSyncRepository repo, {
  Size size = const Size(1440, 1400),
  FakeCoreEventsSource? source,
}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  final FakeCoreEventsSource events = source ?? FakeCoreEventsSource();
  final AppHarness app = await pumpTestApp(
    tester,
    size: size,
    overrides: <Override>[
      shareSyncRepositoryProvider.overrideWithValue(repo),
      coreEventsSourceProvider.overrideWithValue(events),
    ],
  );
  await goTo(tester, app, '/share-sync');
  return (app: app, repo: repo, source: events);
}

ShareSyncTarget _target([String remotePath = '/同步/高级']) => ShareSyncTarget(
  kind: ShareSyncTargetKind.netdisk,
  rawKind: 'netdisk',
  remotePath: remotePath,
);

ShareSyncSubscription _customSub({
  String id = 'sub-adv',
  String name = '高级规则订阅',
  String? password,
  List<ShareSyncTarget>? targets,
  ShareSyncConflictStrategy conflict = ShareSyncConflictStrategy.versioned,
  bool deleteMissing = false,
  ShareSyncPollConfig poll = const ShareSyncPollConfig(),
  List<String> includePaths = const <String>[],
  List<String> includePatterns = const <String>[],
  List<String> includeRegexPatterns = const <String>[],
  List<String> excludePatterns = const <String>[],
  List<String> excludeRegexPatterns = const <String>[],
  List<String> excludePaths = const <String>[],
  Map<String, dynamic> rawMap = const <String, dynamic>{
    'future_top_field': 'keep-top',
  },
}) {
  return ShareSyncSubscription(
    id: id,
    ownerUid: 10001,
    name: name,
    shareUrl: 'https://pan.baidu.com/s/1advancedRules',
    password: password,
    targets: targets ?? <ShareSyncTarget>[_target()],
    conflictStrategy: conflict,
    rawConflictStrategy: conflict.wireValue,
    deleteMissing: deleteMissing,
    pollConfig: poll,
    enabled: true,
    includePaths: includePaths,
    includePatterns: includePatterns,
    includeRegexPatterns: includeRegexPatterns,
    excludePatterns: excludePatterns,
    excludeRegexPatterns: excludeRegexPatterns,
    excludePaths: excludePaths,
    createdAt: DateTime.utc(2026, 12, 14, 8),
    updatedAt: DateTime.utc(2026, 12, 17, 22, 30),
    rawMap: <String, dynamic>{'id': id, 'name': name, ...rawMap},
  );
}

Finder _key(String key) => find.byKey(ValueKey<String>(key));

String _textOfKey(WidgetTester tester, String key) =>
    tester.widget<Text>(_key(key)).data ?? '';

bool _enabled(WidgetTester tester, String key) {
  final Widget widget = tester.widget(_key(key));
  if (widget is TextButton) return widget.onPressed != null;
  if (widget is OutlinedButton) return widget.onPressed != null;
  if (widget is FilledButton) return widget.onPressed != null;
  if (widget is IconButton) return widget.onPressed != null;
  if (widget is Switch) return widget.onChanged != null;
  if (widget is TextField) return widget.enabled ?? true;
  if (widget is ChoiceChip) return widget.onSelected != null;
  if (widget is InkWell) return widget.onTap != null;
  throw StateError('unsupported widget $widget for $key');
}

bool _chipSelected(WidgetTester tester, String key) =>
    tester.widget<ChoiceChip>(_key(key)).selected;

String _fieldText(WidgetTester tester, String key) =>
    tester.widget<TextField>(_key(key)).controller?.text ?? '';

String? _fieldError(WidgetTester tester, String key) =>
    tester.widget<TextField>(_key(key)).decoration?.errorText;

Future<void> _revealKey(WidgetTester tester, String key) async {
  final Finder finder = _key(key);
  expect(finder, findsOneWidget, reason: 'key $key');
  await Scrollable.ensureVisible(
    finder.evaluate().single,
    alignment: 0.4,
    duration: Duration.zero,
  );
  await tester.pump();
}

Future<void> _tapKey(
  WidgetTester tester,
  String key, {
  bool settle = true,
  bool warnIfMissed = true,
}) async {
  await _revealKey(tester, key);
  await tester.tap(_key(key), warnIfMissed: warnIfMissed);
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
  if (finder.evaluate().isNotEmpty) {
    await Scrollable.ensureVisible(
      finder.evaluate().single,
      alignment: 0.4,
      duration: Duration.zero,
    );
    await tester.pump();
  }
  await tester.enterText(finder, text);
  await tester.pump();
}

Future<void> _scrollPageTo(WidgetTester tester, String key) async {
  final Finder target = _key(key);
  if (target.evaluate().isEmpty) {
    final Finder scrollable = find.descendant(
      of: _key('share-sync-list'),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(target, 260, scrollable: scrollable.first);
  }
  await tester.ensureVisible(target);
  await tester.pump();
}

Future<void> _openCreate(WidgetTester tester) async {
  await _tapKey(tester, 'share-sync-new-button');
  expect(_key('share-sync-create-dialog'), findsOneWidget);
}

Future<void> _openEdit(WidgetTester tester, String id) async {
  await _scrollPageTo(tester, 'share-sync-edit-$id');
  await _tapKey(tester, 'share-sync-edit-$id');
  expect(_key('share-sync-edit-dialog'), findsOneWidget);
}

Future<void> _fillValidCreateBase(WidgetTester tester) async {
  await _enterField(tester, 'share-sync-create-name-field', '高级测试订阅');
  await _enterField(
    tester,
    'share-sync-create-url-field',
    'https://pan.baidu.com/s/1advanced',
  );
  await _enterField(tester, 'share-sync-create-path-field', '/同步/高级');
}

Future<void> _selectMode(
  WidgetTester tester,
  String prefix,
  ShareSyncPollMode mode,
) async {
  await _tapKey(tester, '$prefix-poll-mode-${mode.wireValue}');
}

void _queueValid(
  FakeShareSyncRepository repo, {
  String description = '每 15 分钟',
  List<String> nextRuns = const <String>[
    '2026-12-19 04:00',
    '2026-12-19 04:15',
    '2026-12-19 04:30',
  ],
  int utcOffsetMinutes = 480,
}) {
  repo.cronPreviewResults.add(
    ShareSyncCronPreview(
      valid: true,
      description: description,
      nextRuns: nextRuns,
      utcOffsetMinutes: utcOffsetMinutes,
    ),
  );
}

void _queueInvalid(
  FakeShareSyncRepository repo, {
  String error = '触发过于频繁：相邻两次执行至少需要 10 分钟（600 秒）',
  String description = '每分钟',
}) {
  repo.cronPreviewResults.add(
    ShareSyncCronPreview(
      valid: false,
      description: description,
      error: error,
      nextRuns: const <String>['2026-12-19 04:01'],
      utcOffsetMinutes: 480,
    ),
  );
}

CoreEvent _shareEvent(String type, {String subId = 'ss-anime', int seq = 1}) {
  return CoreEvent(
    seq: seq,
    category: 'share_sync',
    eventType: type,
    taskId: subId,
    isActive: true,
    payloadJson: jsonEncode(<String, Object?>{
      'category': 'share_sync',
      'event': <String, Object?>{
        'type': type,
        'subscription_id': subId,
      },
    }),
  );
}

void main() {
  group('ShareSync create · polling modes', () {
    testWidgets(
      'defaults to Interval 1800 with four mode chips and collapsed filters; interval invalid/short/boundary validation blocks without calls; valid boundary 601 sends complete interval poll_config and card summary',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          latency: Duration.zero,
        );
        await _open(tester, repo);
        await _openCreate(tester);

        expect(_chipSelected(tester, 'share-sync-create-poll-mode-interval'), isTrue);
        expect(_chipSelected(tester, 'share-sync-create-poll-mode-scheduled'), isFalse);
        expect(_chipSelected(tester, 'share-sync-create-poll-mode-cron'), isFalse);
        expect(_chipSelected(tester, 'share-sync-create-poll-mode-disabled'), isFalse);
        expect(_fieldText(tester, 'share-sync-create-poll-interval-field'), '1800');
        expect(_key('share-sync-create-poll-hour-field'), findsNothing);
        expect(_key('share-sync-create-poll-minute-field'), findsNothing);
        expect(_key('share-sync-create-poll-cron-field'), findsNothing);
        expect(_key('share-sync-create-poll-disabled-note'), findsNothing);
        expect(_key('share-sync-create-filters-toggle'), findsOneWidget);
        expect(_textOfKey(tester, 'share-sync-create-filters-summary'), '已配置 0 条规则');
        expect(_key('share-sync-create-filters-panel'), findsNothing);
        expect(_key('share-sync-create-filter-include-patterns'), findsNothing);
        expect(
          find.descendant(
            of: _key('share-sync-create-filters-toggle'),
            matching: find.text('高级过滤规则'),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        await _enterField(tester, 'share-sync-create-poll-interval-field', 'abc');
        expect(
          _fieldError(tester, 'share-sync-create-poll-interval-field'),
          '请输入有效的轮询间隔（整数秒）',
        );
        await _tapKey(tester, 'share-sync-create-submit');
        expect(repo.createCalls, 0);

        await _enterField(tester, 'share-sync-create-poll-interval-field', '599');
        expect(
          _fieldError(tester, 'share-sync-create-poll-interval-field'),
          '轮询间隔不能小于 600 秒',
        );
        await _tapKey(tester, 'share-sync-create-submit');
        expect(repo.createCalls, 0);
        expect(_key('share-sync-create-dialog'), findsOneWidget);

        await _enterField(tester, 'share-sync-create-poll-interval-field', '0');
        expect(
          _fieldError(tester, 'share-sync-create-poll-interval-field'),
          '请输入有效的轮询间隔（整数秒）',
        );
        await _tapKey(tester, 'share-sync-create-submit');
        expect(repo.createCalls, 0);

        await _fillValidCreateBase(tester);
        await _enterField(tester, 'share-sync-create-poll-interval-field', '600');
        expect(_fieldError(tester, 'share-sync-create-poll-interval-field'), isNull);
        await _enterField(tester, 'share-sync-create-poll-interval-field', '601');
        expect(_fieldError(tester, 'share-sync-create-poll-interval-field'), isNull);
        await _tapKey(tester, 'share-sync-create-submit');

        expect(repo.createCalls, 1);
        expect(_key('share-sync-create-dialog'), findsNothing);
        final FakeCreateShareSyncCall call = repo.createHistory.single;
        expect(call.pollIntervalSecs, isNull);
        expect(call.pollConfig, isNotNull);
        expect(call.pollConfig!.enabled, isTrue);
        expect(call.pollConfig!.mode, ShareSyncPollMode.interval);
        expect(call.pollConfig!.rawMode, 'interval');
        expect(call.pollConfig!.intervalSecs, 601);
        expect(call.pollConfig!.scheduleHour, isNull);
        expect(call.pollConfig!.scheduleMinute, isNull);
        expect(call.pollConfig!.cronExpr, isNull);
        expect(call.includePaths, isNull);
        expect(call.includePatterns, isNull);
        expect(call.includeRegexPatterns, isNull);
        expect(call.excludePatterns, isNull);
        expect(call.excludeRegexPatterns, isNull);
        expect(call.excludePaths, isNull);
        final ShareSyncSubscription created = repo.subscriptions.last;
        expect(created.pollConfig.intervalSecs, 601);
        expect(created.pollConfig.enabled, isTrue);
        expect(created.pollConfig.mode, ShareSyncPollMode.interval);
        await _scrollPageTo(tester, 'share-sync-poll-summary-${created.id}');
        expect(
          _textOfKey(tester, 'share-sync-poll-summary-${created.id}'),
          '轮询：每 601 秒',
        );

        // A fresh dialog resets to defaults after cancellation.
        await _openCreate(tester);
        expect(_fieldText(tester, 'share-sync-create-poll-interval-field'), '1800');
        expect(_chipSelected(tester, 'share-sync-create-poll-mode-interval'), isTrue);
        expect(_key('share-sync-create-filters-panel'), findsNothing);
        expect(_textOfKey(tester, 'share-sync-create-filters-summary'), '已配置 0 条规则');
        await _tapKey(tester, 'share-sync-create-cancel');
        expect(_key('share-sync-create-dialog'), findsNothing);
        expect(repo.createCalls, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Scheduled mode shows hour/minute fields with defaults and validates ranges/integers (0-23, 0-59), blocks submit without calls, then sends complete scheduled poll_config and card summary 04:05',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          latency: Duration.zero,
        );
        await _open(tester, repo);
        await _openCreate(tester);
        await _fillValidCreateBase(tester);
        await _selectMode(tester, 'share-sync-create', ShareSyncPollMode.scheduled);

        expect(_chipSelected(tester, 'share-sync-create-poll-mode-scheduled'), isTrue);
        expect(_key('share-sync-create-poll-interval-field'), findsNothing);
        expect(_fieldText(tester, 'share-sync-create-poll-hour-field'), '3');
        expect(_fieldText(tester, 'share-sync-create-poll-minute-field'), '30');
        expect(_key('share-sync-create-poll-scheduled-note'), findsOneWidget);
        expect(_key('share-sync-create-poll-cron-field'), findsNothing);

        for (final String invalidHour in <String>['24', '-1', 'aa', '3.5', '']) {
          await _enterField(tester, 'share-sync-create-poll-hour-field', invalidHour);
          expect(
            _fieldError(tester, 'share-sync-create-poll-hour-field'),
            '小时必须是 0–23 的整数',
            reason: 'hour "$invalidHour"',
          );
          expect(_fieldError(tester, 'share-sync-create-poll-minute-field'), isNull);
          await _tapKey(tester, 'share-sync-create-submit');
          expect(repo.createCalls, 0);
          expect(_key('share-sync-create-dialog'), findsOneWidget);
        }
        await _enterField(tester, 'share-sync-create-poll-hour-field', '4');

        for (final String invalidMinute in <String>['60', '-5', 'xx', '1.2', '']) {
          await _enterField(tester, 'share-sync-create-poll-minute-field', invalidMinute);
          expect(
            _fieldError(tester, 'share-sync-create-poll-minute-field'),
            '分钟必须是 0–59 的整数',
            reason: 'minute "$invalidMinute"',
          );
          expect(_fieldError(tester, 'share-sync-create-poll-hour-field'), isNull);
          await _tapKey(tester, 'share-sync-create-submit');
          expect(repo.createCalls, 0);
        }
        await _enterField(tester, 'share-sync-create-poll-minute-field', '5');
        expect(_fieldError(tester, 'share-sync-create-poll-hour-field'), isNull);
        expect(_fieldError(tester, 'share-sync-create-poll-minute-field'), isNull);
        await _tapKey(tester, 'share-sync-create-submit');

        expect(repo.createCalls, 1);
        final FakeCreateShareSyncCall call = repo.createHistory.single;
        expect(call.pollConfig, isNotNull);
        expect(call.pollConfig!.enabled, isTrue);
        expect(call.pollConfig!.mode, ShareSyncPollMode.scheduled);
        expect(call.pollConfig!.rawMode, 'scheduled');
        expect(call.pollConfig!.intervalSecs, 1800);
        expect(call.pollConfig!.scheduleHour, 4);
        expect(call.pollConfig!.scheduleMinute, 5);
        expect(call.pollConfig!.cronExpr, isNull);
        expect(call.includePaths, isNull);
        final ShareSyncSubscription created = repo.subscriptions.last;
        expect(created.pollConfig.mode, ShareSyncPollMode.scheduled);
        expect(created.pollConfig.scheduleHour, 4);
        expect(created.pollConfig.scheduleMinute, 5);
        expect(created.pollConfig.cronExpr, isNull);
        await _scrollPageTo(tester, 'share-sync-poll-summary-${created.id}');
        expect(
          _textOfKey(tester, 'share-sync-poll-summary-${created.id}'),
          '轮询：每天 04:05',
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Disabled mode hides timing fields and ignores stale interval errors, sends enabled=false/mode=disabled/interval 1800 and shows disabled summary',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          latency: Duration.zero,
        );
        await _open(tester, repo);
        await _openCreate(tester);
        await _fillValidCreateBase(tester);

        await _enterField(tester, 'share-sync-create-poll-interval-field', 'abc');
        expect(
          _fieldError(tester, 'share-sync-create-poll-interval-field'),
          '请输入有效的轮询间隔（整数秒）',
        );
        await _selectMode(tester, 'share-sync-create', ShareSyncPollMode.disabled);
        expect(_chipSelected(tester, 'share-sync-create-poll-mode-disabled'), isTrue);
        expect(_key('share-sync-create-poll-interval-field'), findsNothing);
        expect(_key('share-sync-create-poll-hour-field'), findsNothing);
        expect(_key('share-sync-create-poll-minute-field'), findsNothing);
        expect(_key('share-sync-create-poll-cron-field'), findsNothing);
        expect(_key('share-sync-create-poll-preview-button'), findsNothing);
        expect(_key('share-sync-create-poll-disabled-note'), findsOneWidget);
        expect(
          find.descendant(
            of: _key('share-sync-create-poll-disabled-note'),
            matching: find.textContaining('enabled=false'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: _key('share-sync-create-poll-disabled-note'),
            matching: find.textContaining('mode=disabled'),
          ),
          findsOneWidget,
        );
        await _tapKey(tester, 'share-sync-create-submit');
        expect(repo.createCalls, 1);
        final FakeCreateShareSyncCall call = repo.createHistory.single;
        expect(call.pollConfig, isNotNull);
        expect(call.pollConfig!.enabled, isFalse);
        expect(call.pollConfig!.mode, ShareSyncPollMode.disabled);
        expect(call.pollConfig!.rawMode, 'disabled');
        expect(call.pollConfig!.intervalSecs, 1800);
        expect(call.pollConfig!.scheduleHour, isNull);
        expect(call.pollConfig!.scheduleMinute, isNull);
        expect(call.pollConfig!.cronExpr, isNull);
        final ShareSyncSubscription created = repo.subscriptions.last;
        expect(created.pollConfig.enabled, isFalse);
        expect(created.pollConfig.mode, ShareSyncPollMode.disabled);
        await _scrollPageTo(tester, 'share-sync-poll-summary-${created.id}');
        expect(
          _textOfKey(tester, 'share-sync-poll-summary-${created.id}'),
          '轮询：已关闭',
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Cron mode manual preview shows loading via gate, valid description/timezone/three next runs; preview CoreException is inline and retryable; manual valid result does not auto-submit',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          latency: Duration.zero,
        );
        await _open(tester, repo);
        await _openCreate(tester);
        await _fillValidCreateBase(tester);
        await _selectMode(tester, 'share-sync-create', ShareSyncPollMode.cron);

        expect(_chipSelected(tester, 'share-sync-create-poll-mode-cron'), isTrue);
        expect(_fieldText(tester, 'share-sync-create-poll-cron-field'), '*/10 * * * *');
        expect(_key('share-sync-create-poll-interval-field'), findsNothing);
        expect(_key('share-sync-create-poll-hour-field'), findsNothing);
        expect(_key('share-sync-create-poll-minute-field'), findsNothing);
        expect(_key('share-sync-create-poll-preview-result'), findsNothing);
        expect(_key('share-sync-create-poll-preview-error'), findsNothing);
        expect(_key('share-sync-create-poll-preview-button'), findsOneWidget);

        _queueValid(repo, description: '每 15 分钟 · 04:00 开始');
        final Completer<void> gate = Completer<void>();
        repo.previewCronGate = gate;
        await _tapKey(tester, 'share-sync-create-poll-preview-button', settle: false);
        await tester.pump();
        expect(repo.previewCronCalls, 1);
        expect(repo.previewCronHistory.single.expr, '*/10 * * * *');
        expect(repo.previewCronHistory.single.count, 3);
        expect(_key('share-sync-create-poll-preview-loading'), findsOneWidget);
        expect(_enabled(tester, 'share-sync-create-poll-preview-button'), isFalse);
        expect(find.textContaining('正在校验'), findsWidgets);
        expect(repo.createCalls, 0);
        expect(_key('share-sync-create-poll-preview-result'), findsNothing);
        // Duplicate preview tap while loading is ignored.
        await tester.tap(
          _key('share-sync-create-poll-preview-button'),
          warnIfMissed: false,
        );
        await tester.pump();
        expect(repo.previewCronCalls, 1);
        gate.complete();
        repo.previewCronGate = null;
        await tester.pumpAndSettle();

        expect(_key('share-sync-create-poll-preview-loading'), findsNothing);
        expect(_key('share-sync-create-poll-preview-result'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-create-poll-preview-description'),
          contains('每 15 分钟 · 04:00 开始'),
        );
        expect(
          _textOfKey(tester, 'share-sync-create-poll-preview-timezone'),
          '服务器本地时区：UTC+08:00',
        );
        for (int i = 0; i < 3; i++) {
          expect(
            _textOfKey(tester, 'share-sync-create-poll-preview-run-$i'),
            <String>[
              '2026-12-19 04:00',
              '2026-12-19 04:15',
              '2026-12-19 04:30',
            ][i],
          );
        }
        expect(_key('share-sync-create-poll-preview-run-3'), findsNothing);
        expect(_key('share-sync-create-poll-preview-error'), findsNothing);
        expect(repo.createCalls, 0, reason: 'manual preview never submits');
        expect(_key('share-sync-create-dialog'), findsOneWidget);
        expect(_enabled(tester, 'share-sync-create-poll-preview-button'), isTrue);

        // Preview throwing CoreException is shown inline; editing clears it;
        // retry succeeds.
        repo.previewCronError = const CoreException(
          code: 'internal',
          message: 'cron 预览服务暂时不可用',
          retryable: true,
        );
        await _enterField(
          tester,
          'share-sync-create-poll-cron-field',
          '*/20 * * * *',
        );
        expect(_key('share-sync-create-poll-preview-result'), findsNothing);
        await _tapKey(tester, 'share-sync-create-poll-preview-button');
        expect(repo.previewCronCalls, 2);
        expect(repo.previewCronHistory.last.expr, '*/20 * * * *');
        expect(repo.previewCronHistory.last.count, 3);
        expect(_key('share-sync-create-poll-preview-error'), findsOneWidget);
        expect(_key('share-sync-create-poll-cron-error'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-create-poll-cron-error-text'),
          'cron 预览服务暂时不可用',
        );
        expect(_key('share-sync-create-poll-preview-result'), findsNothing);
        expect(repo.createCalls, 0);

        repo.previewCronError = null;
        _queueValid(
          repo,
          description: '每 25 分钟',
          nextRuns: const <String>[
            '2026-12-19 05:00',
            '2026-12-19 05:20',
            '2026-12-19 05:40',
          ],
          utcOffsetMinutes: -300,
        );
        await _enterField(
          tester,
          'share-sync-create-poll-cron-field',
          '  */25 * * * *  ',
        );
        expect(_key('share-sync-create-poll-preview-error'), findsNothing);
        await _tapKey(tester, 'share-sync-create-poll-preview-button');
        expect(repo.previewCronCalls, 3);
        expect(repo.previewCronHistory.last.expr, '*/25 * * * *');
        expect(_key('share-sync-create-poll-preview-error'), findsNothing);
        expect(_key('share-sync-create-poll-preview-result'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-create-poll-preview-description'),
          contains('每 25 分钟'),
        );
        expect(
          _textOfKey(tester, 'share-sync-create-poll-preview-timezone'),
          '服务器本地时区：UTC-05:00',
        );
        expect(
          _textOfKey(tester, 'share-sync-create-poll-preview-run-0'),
          '2026-12-19 05:00',
        );
        expect(
          _textOfKey(tester, 'share-sync-create-poll-preview-run-1'),
          '2026-12-19 05:20',
        );
        expect(
          _textOfKey(tester, 'share-sync-create-poll-preview-run-2'),
          '2026-12-19 05:40',
        );
        expect(repo.createCalls, 0);
        expect(_enabled(tester, 'share-sync-create-poll-preview-button'), isTrue);
        await _tapKey(tester, 'share-sync-create-cancel');
        expect(_key('share-sync-create-dialog'), findsNothing);
        expect(repo.createCalls, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Cron submit auto-previews invalid (valid=false Core error blocks create, stays inline even on repeated tap, no extra call) and valid (auto preview then complete cron poll_config, trimmed expr, card summary); empty expression blocks locally without preview',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          latency: Duration.zero,
        );
        await _open(tester, repo);
        await _openCreate(tester);
        await _fillValidCreateBase(tester);
        await _selectMode(tester, 'share-sync-create', ShareSyncPollMode.cron);

        _queueInvalid(
          repo,
          error: '触发过于频繁：相邻两次执行至少需要 10 分钟（600 秒）',
        );
        await _enterField(
          tester,
          'share-sync-create-poll-cron-field',
          ' * * * * * ',
        );
        await _tapKey(tester, 'share-sync-create-submit');
        expect(repo.previewCronCalls, 1);
        expect(repo.previewCronHistory.single.expr, '* * * * *');
        expect(repo.previewCronHistory.single.count, 3);
        expect(repo.createCalls, 0);
        expect(_key('share-sync-create-dialog'), findsOneWidget);
        expect(_key('share-sync-create-poll-cron-error'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-create-poll-cron-error-text'),
          '触发过于频繁：相邻两次执行至少需要 10 分钟（600 秒）',
        );
        expect(_key('share-sync-create-poll-preview-result'), findsNothing);
        expect(_enabled(tester, 'share-sync-create-submit'), isTrue);
        expect(_key('share-sync-create-error'), findsNothing);

        // Cached invalid result: another tap does not call preview again and
        // still cannot create.
        await _tapKey(tester, 'share-sync-create-submit');
        expect(repo.previewCronCalls, 1);
        expect(repo.createCalls, 0);
        expect(
          _textOfKey(tester, 'share-sync-create-poll-cron-error-text'),
          '触发过于频繁：相邻两次执行至少需要 10 分钟（600 秒）',
        );

        // Editing invalidates the cached preview.
        await _enterField(
          tester,
          'share-sync-create-poll-cron-field',
          '  */15 * * * *  ',
        );
        expect(_key('share-sync-create-poll-cron-error'), findsNothing);
        _queueValid(repo, description: '每 15 分钟');
        await _tapKey(tester, 'share-sync-create-submit');
        expect(repo.previewCronCalls, 2);
        expect(repo.previewCronHistory.last.expr, '*/15 * * * *');
        expect(repo.previewCronHistory.last.count, 3);
        expect(repo.createCalls, 1);
        expect(_key('share-sync-create-dialog'), findsNothing);
        final FakeCreateShareSyncCall call = repo.createHistory.single;
        expect(call.pollConfig, isNotNull);
        expect(call.pollConfig!.enabled, isTrue);
        expect(call.pollConfig!.mode, ShareSyncPollMode.cron);
        expect(call.pollConfig!.rawMode, 'cron');
        expect(call.pollConfig!.intervalSecs, 1800);
        expect(call.pollConfig!.cronExpr, '*/15 * * * *');
        expect(call.pollConfig!.scheduleHour, isNull);
        expect(call.pollConfig!.scheduleMinute, isNull);
        final ShareSyncSubscription created = repo.subscriptions.last;
        expect(created.pollConfig.mode, ShareSyncPollMode.cron);
        expect(created.pollConfig.cronExpr, '*/15 * * * *');
        await _scrollPageTo(tester, 'share-sync-poll-summary-${created.id}');
        expect(
          _textOfKey(tester, 'share-sync-poll-summary-${created.id}'),
          '轮询：Cron */15 * * * *',
        );

        // Empty cron is blocked locally before any preview/create call.
        final int previewsBeforeEmpty = repo.previewCronCalls;
        await _openCreate(tester);
        await _fillValidCreateBase(tester);
        await _selectMode(tester, 'share-sync-create', ShareSyncPollMode.cron);
        await _enterField(tester, 'share-sync-create-poll-cron-field', '   ');
        expect(
          _fieldError(tester, 'share-sync-create-poll-cron-field'),
          '请输入 Cron 表达式',
        );
        await _tapKey(tester, 'share-sync-create-submit');
        expect(repo.previewCronCalls, previewsBeforeEmpty);
        expect(repo.createCalls, 1);
        expect(_key('share-sync-create-dialog'), findsOneWidget);
        await _tapKey(tester, 'share-sync-create-poll-preview-button');
        expect(repo.previewCronCalls, previewsBeforeEmpty);
        expect(_key('share-sync-create-poll-cron-error'), findsNothing);
        await _tapKey(tester, 'share-sync-create-cancel');
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('ShareSync create · advanced filters', () {
    testWidgets(
      'filters toggle expands six rule inputs with summary counts; lines trim/drop blanks/dedupe preserving order; failure keeps all inputs/expanded/mode/poll; retry sends normalized non-empty lists and card shows counts; empty inputs omitted; fresh dialog resets collapsed',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          latency: Duration.zero,
        );
        await _open(tester, repo);
        await _openCreate(tester);
        await _fillValidCreateBase(tester);
        await _selectMode(tester, 'share-sync-create', ShareSyncPollMode.scheduled);
        await _enterField(tester, 'share-sync-create-poll-hour-field', '4');
        await _enterField(tester, 'share-sync-create-poll-minute-field', '5');

        expect(_key('share-sync-create-filters-panel'), findsNothing);
        expect(_textOfKey(tester, 'share-sync-create-filters-summary'), '已配置 0 条规则');
        await _tapKey(tester, 'share-sync-create-filters-toggle');
        expect(_key('share-sync-create-filters-panel'), findsOneWidget);
        expect(_key('share-sync-create-filters-toggle'), findsOneWidget);
        expect(
          find.descendant(
            of: _key('share-sync-create-filters-toggle'),
            matching: find.text('高级过滤规则'),
          ),
          findsOneWidget,
        );
        for (final String slug in <String>[
          'include-patterns',
          'exclude-patterns',
          'exclude-paths',
          'include-regex-patterns',
          'exclude-regex-patterns',
          'include-paths',
        ]) {
          expect(
            _key('share-sync-create-filter-$slug'),
            findsOneWidget,
            reason: slug,
          );
        }
        expect(_key('share-sync-create-filters-intro'), findsOneWidget);
        expect(_key('share-sync-create-filters-syntax-note'), findsOneWidget);

        const String rawIncludePatterns = '  *.mp4  \n\n*.mp4\n /剧集/* \n';
        const String rawExcludePatterns = '*.tmp\n  *.tmp  \n';
        const String rawExcludePaths = ' /临时  \n /广告/banner.png \n /临时 ';
        const String rawIncludeRegex = r' ^/剧集/.*SE\d+.*$ ';
        const String rawExcludeRegex = r'^/广告/.*$' '\n\n';
        const String rawIncludePaths = '/A\n/A\n/B';
        await _enterField(
          tester,
          'share-sync-create-filter-include-patterns',
          rawIncludePatterns,
        );
        await _enterField(
          tester,
          'share-sync-create-filter-exclude-patterns',
          rawExcludePatterns,
        );
        await _enterField(
          tester,
          'share-sync-create-filter-exclude-paths',
          rawExcludePaths,
        );
        await _enterField(
          tester,
          'share-sync-create-filter-include-regex-patterns',
          rawIncludeRegex,
        );
        await _enterField(
          tester,
          'share-sync-create-filter-exclude-regex-patterns',
          rawExcludeRegex,
        );
        await _enterField(
          tester,
          'share-sync-create-filter-include-paths',
          rawIncludePaths,
        );
        expect(_textOfKey(tester, 'share-sync-create-filters-summary'), '已配置 9 条规则');
        expect(_key('share-sync-create-error'), findsNothing);

        // Core error (invalid regex) is inline, dialog remains with all inputs,
        // selected mode/poll and expanded filter state.
        repo.createError = const CoreException(
          code: 'invalid_argument',
          message: '包含规则：排除正则规则第 1 条：无法编译正则',
          retryable: false,
        );
        await _tapKey(tester, 'share-sync-create-submit');
        expect(repo.createCalls, 1);
        expect(_key('share-sync-create-dialog'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-create-error-text'),
          '包含规则：排除正则规则第 1 条：无法编译正则',
        );
        expect(_key('share-sync-create-filters-panel'), findsOneWidget);
        expect(_textOfKey(tester, 'share-sync-create-filters-summary'), '已配置 9 条规则');
        expect(_chipSelected(tester, 'share-sync-create-poll-mode-scheduled'), isTrue);
        expect(_fieldText(tester, 'share-sync-create-poll-hour-field'), '4');
        expect(_fieldText(tester, 'share-sync-create-poll-minute-field'), '5');
        expect(
          _fieldText(tester, 'share-sync-create-filter-include-patterns'),
          rawIncludePatterns,
        );
        expect(
          _fieldText(tester, 'share-sync-create-filter-exclude-patterns'),
          rawExcludePatterns,
        );
        expect(
          _fieldText(tester, 'share-sync-create-filter-exclude-paths'),
          rawExcludePaths,
        );
        expect(
          _fieldText(tester, 'share-sync-create-filter-include-regex-patterns'),
          rawIncludeRegex,
        );
        expect(
          _fieldText(tester, 'share-sync-create-filter-exclude-regex-patterns'),
          rawExcludeRegex,
        );
        expect(
          _fieldText(tester, 'share-sync-create-filter-include-paths'),
          rawIncludePaths,
        );
        expect(_enabled(tester, 'share-sync-create-filter-include-patterns'), isTrue);

        repo.createError = null;
        await _tapKey(tester, 'share-sync-create-submit');
        expect(repo.createCalls, 2);
        expect(_key('share-sync-create-dialog'), findsNothing);
        final FakeCreateShareSyncCall call = repo.createHistory.last;
        expect(call.pollConfig!.mode, ShareSyncPollMode.scheduled);
        expect(call.pollConfig!.scheduleHour, 4);
        expect(call.pollConfig!.scheduleMinute, 5);
        expect(call.includePaths, <String>['/A', '/B']);
        expect(call.includePatterns, <String>['*.mp4', '/剧集/*']);
        expect(call.includeRegexPatterns, <String>[r'^/剧集/.*SE\d+.*$']);
        expect(call.excludePatterns, <String>['*.tmp']);
        expect(call.excludeRegexPatterns, <String>[r'^/广告/.*$']);
        expect(call.excludePaths, <String>['/临时', '/广告/banner.png']);
        final ShareSyncSubscription created = repo.subscriptions.last;
        expect(created.includePaths, <String>['/A', '/B']);
        expect(created.includePatterns, <String>['*.mp4', '/剧集/*']);
        expect(created.includeRegexPatterns, <String>[r'^/剧集/.*SE\d+.*$']);
        expect(created.excludePatterns, <String>['*.tmp']);
        expect(created.excludeRegexPatterns, <String>[r'^/广告/.*$']);
        expect(created.excludePaths, <String>['/临时', '/广告/banner.png']);
        expect(created.includeRuleCount, 5);
        expect(created.excludeRuleCount, 4);
        await _scrollPageTo(tester, 'share-sync-poll-summary-${created.id}');
        expect(
          _textOfKey(tester, 'share-sync-poll-summary-${created.id}'),
          '轮询：每天 04:05',
        );
        await _scrollPageTo(tester, 'share-sync-rules-summary-${created.id}');
        expect(
          _textOfKey(tester, 'share-sync-rules-summary-${created.id}'),
          '包含规则 5 条 · 排除规则 4 条',
        );

        // Fresh dialog resets filter inputs/expansion/summary. Whitespace-only
        // filter lines normalize to empty and are omitted from create args.
        await _openCreate(tester);
        expect(_key('share-sync-create-filters-panel'), findsNothing);
        expect(_textOfKey(tester, 'share-sync-create-filters-summary'), '已配置 0 条规则');
        await _fillValidCreateBase(tester);
        await _tapKey(tester, 'share-sync-create-filters-toggle');
        await _enterField(
          tester,
          'share-sync-create-filter-include-patterns',
          '   \n\n \t ',
        );
        expect(_textOfKey(tester, 'share-sync-create-filters-summary'), '已配置 0 条规则');
        await _tapKey(tester, 'share-sync-create-submit');
        expect(repo.createCalls, 3);
        final FakeCreateShareSyncCall emptyCall = repo.createHistory.last;
        expect(emptyCall.pollConfig!.mode, ShareSyncPollMode.interval);
        expect(emptyCall.pollConfig!.intervalSecs, 1800);
        expect(emptyCall.includePaths, isNull);
        expect(emptyCall.includePatterns, isNull);
        expect(emptyCall.includeRegexPatterns, isNull);
        expect(emptyCall.excludePatterns, isNull);
        expect(emptyCall.excludeRegexPatterns, isNull);
        expect(emptyCall.excludePaths, isNull);
        final ShareSyncSubscription emptyCreated = repo.subscriptions.last;
        expect(emptyCreated.includeRuleCount, 0);
        expect(emptyCreated.excludeRuleCount, 0);
        await _scrollPageTo(tester, 'share-sync-poll-summary-${emptyCreated.id}');
        expect(
          _key('share-sync-rules-summary-${emptyCreated.id}'),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('ShareSync edit · filters and all poll modes', () {
    testWidgets(
      'edit prefills cron poll + all six lists collapsed; unchanged save disabled/cancel zero calls; edit only two lists -> patch sends only those lists (including explicit [] clear), failure keeps raw inputs/expanded, retry updates card counts and preserves poll/raw extras',
      (tester) async {
        final ShareSyncSubscription custom = _customSub(
          poll: const ShareSyncPollConfig(
            enabled: true,
            mode: ShareSyncPollMode.cron,
            rawMode: 'cron',
            intervalSecs: 1200,
            cronExpr: '*/10 * * * *',
            rawMap: <String, dynamic>{'future_poll_field': 'keep'},
          ),
          includePaths: const <String>['/初始包含'],
          includePatterns: const <String>['*.mp4'],
          includeRegexPatterns: const <String>[r'^/剧集/.*$'],
          excludePatterns: const <String>['*.tmp', '/广告/*'],
          excludeRegexPatterns: const <String>[r'^/广告/.*$'],
          excludePaths: const <String>['/临时'],
        );
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          latency: Duration.zero,
          initialSubscriptions: <ShareSyncSubscription>[custom],
          initialRuns: const <String, List<ShareSyncRun>>{},
          initialItems: const <String, List<ShareSyncRunItem>>{},
          initialSubtasks: const <String, List<ShareSyncSubtask>>{},
        );
        await _open(tester, repo);
        await _openEdit(tester, 'sub-adv');

        expect(_chipSelected(tester, 'share-sync-edit-poll-mode-cron'), isTrue);
        expect(_key('share-sync-edit-poll-interval-field'), findsNothing);
        expect(_fieldText(tester, 'share-sync-edit-poll-cron-field'), '*/10 * * * *');
        expect(_key('share-sync-edit-poll-hour-field'), findsNothing);
        expect(_key('share-sync-edit-poll-disabled-note'), findsNothing);
        expect(
          _textOfKey(tester, 'share-sync-edit-poll-summary'),
          '轮询：Cron */10 * * * *',
        );
        expect(_key('share-sync-edit-poll-edit-note'), findsOneWidget);
        expect(_key('share-sync-edit-filters-panel'), findsNothing);
        expect(_textOfKey(tester, 'share-sync-edit-filters-summary'), '已配置 7 条规则');
        expect(_enabled(tester, 'share-sync-edit-submit'), isFalse);

        await _tapKey(tester, 'share-sync-edit-filters-toggle');
        expect(_key('share-sync-edit-filters-panel'), findsOneWidget);
        expect(
          _fieldText(tester, 'share-sync-edit-filter-include-paths'),
          '/初始包含',
        );
        expect(
          _fieldText(tester, 'share-sync-edit-filter-include-patterns'),
          '*.mp4',
        );
        expect(
          _fieldText(tester, 'share-sync-edit-filter-include-regex-patterns'),
          r'^/剧集/.*$',
        );
        expect(
          _fieldText(tester, 'share-sync-edit-filter-exclude-patterns'),
          '*.tmp\n/广告/*',
        );
        expect(
          _fieldText(tester, 'share-sync-edit-filter-exclude-regex-patterns'),
          r'^/广告/.*$',
        );
        expect(
          _fieldText(tester, 'share-sync-edit-filter-exclude-paths'),
          '/临时',
        );
        expect(_enabled(tester, 'share-sync-edit-submit'), isFalse);
        await _tapKey(tester, 'share-sync-edit-cancel');
        expect(_key('share-sync-edit-dialog'), findsNothing);
        expect(repo.updateCalls, 0);
        expect(_enabled(tester, 'share-sync-edit-sub-adv'), isTrue);

        // Reopen, edit only excludePatterns and includePaths; includePaths
        // cleared -> explicit []; untouched lists and poll omitted.
        await _openEdit(tester, 'sub-adv');
        await _tapKey(tester, 'share-sync-edit-filters-toggle');
        const String rawNewExcludePatterns =
            '  *.bak  \n\n *.bak \n /广告/* ';
        await _enterField(
          tester,
          'share-sync-edit-filter-exclude-patterns',
          rawNewExcludePatterns,
        );
        await _enterField(
          tester,
          'share-sync-edit-filter-include-paths',
          '   ',
        );
        expect(_textOfKey(tester, 'share-sync-edit-filters-summary'), '已配置 6 条规则');
        expect(_enabled(tester, 'share-sync-edit-submit'), isTrue);

        repo.updateError = const CoreException(
          code: 'invalid_argument',
          message: '排除规则第 1 条无效：通配符无法编译',
          retryable: false,
        );
        await _tapKey(tester, 'share-sync-edit-submit');
        expect(repo.updateCalls, 1);
        final ShareSyncSubscriptionPatch patch =
            repo.updateHistory.single.patch;
        expect(patch.name, isNull);
        expect(patch.password, isNull);
        expect(patch.clearPassword, isFalse);
        expect(patch.targets, isNull);
        expect(patch.conflictStrategy, isNull);
        expect(patch.deleteMissing, isNull);
        expect(patch.pollConfig, isNull);
        expect(patch.includePaths, isNotNull);
        expect(patch.includePaths, isEmpty);
        expect(patch.excludePatterns, <String>['*.bak', '/广告/*']);
        expect(patch.includePatterns, isNull);
        expect(patch.includeRegexPatterns, isNull);
        expect(patch.excludeRegexPatterns, isNull);
        expect(patch.excludePaths, isNull);

        expect(_key('share-sync-edit-dialog'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-edit-error-text'),
          '排除规则第 1 条无效：通配符无法编译',
        );
        expect(_key('share-sync-edit-filters-panel'), findsOneWidget);
        expect(
          _fieldText(tester, 'share-sync-edit-filter-exclude-patterns'),
          rawNewExcludePatterns,
        );
        expect(
          _fieldText(tester, 'share-sync-edit-filter-include-paths'),
          '   ',
        );
        expect(_chipSelected(tester, 'share-sync-edit-poll-mode-cron'), isTrue);
        expect(_fieldText(tester, 'share-sync-edit-poll-cron-field'), '*/10 * * * *');
        expect(_enabled(tester, 'share-sync-edit-submit'), isTrue);

        repo.updateError = null;
        await _tapKey(tester, 'share-sync-edit-submit');
        expect(repo.updateCalls, 2);
        expect(_key('share-sync-edit-dialog'), findsNothing);
        final ShareSyncSubscription updated = repo.subscriptions.single;
        expect(updated.includePaths, isEmpty);
        expect(updated.excludePatterns, <String>['*.bak', '/广告/*']);
        expect(updated.includePatterns, <String>['*.mp4']);
        expect(updated.includeRegexPatterns, <String>[r'^/剧集/.*$']);
        expect(updated.excludeRegexPatterns, <String>[r'^/广告/.*$']);
        expect(updated.excludePaths, <String>['/临时']);
        expect(updated.includeRuleCount, 2);
        expect(updated.excludeRuleCount, 4);
        expect(
          _textOfKey(tester, 'share-sync-rules-summary-sub-adv'),
          '包含规则 2 条 · 排除规则 4 条',
        );
        expect(
          _textOfKey(tester, 'share-sync-poll-summary-sub-adv'),
          '轮询：Cron */10 * * * *',
        );
        expect(updated.pollConfig.enabled, isTrue);
        expect(updated.pollConfig.mode, ShareSyncPollMode.cron);
        expect(updated.pollConfig.intervalSecs, 1200);
        expect(updated.pollConfig.cronExpr, '*/10 * * * *');
        expect(updated.pollConfig.scheduleHour, isNull);
        expect(updated.pollConfig.rawMap['future_poll_field'], 'keep');
        expect(updated.rawMap['future_top_field'], 'keep-top');
        expect(find.text('分享同步订阅已更新'), findsOneWidget);

        await _openEdit(tester, 'sub-adv');
        expect(_key('share-sync-edit-filters-panel'), findsNothing);
        expect(_textOfKey(tester, 'share-sync-edit-filters-summary'), '已配置 6 条规则');
        expect(_enabled(tester, 'share-sync-edit-submit'), isFalse);
        await _tapKey(tester, 'share-sync-edit-filters-toggle');
        expect(
          _fieldText(tester, 'share-sync-edit-filter-include-paths'),
          isEmpty,
        );
        expect(
          _fieldText(tester, 'share-sync-edit-filter-exclude-patterns'),
          '*.bak\n/广告/*',
        );
        await _tapKey(tester, 'share-sync-edit-cancel');
        expect(repo.updateCalls, 2);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'edit schedules/interval/disabled: all four modes editable, timed/cron validation, name-only poll stays null, mode switches send complete poll_config preserving raw extras; card summaries update',
      (tester) async {
        final ShareSyncSubscription custom = _customSub(
          poll: const ShareSyncPollConfig(
            enabled: true,
            mode: ShareSyncPollMode.cron,
            rawMode: 'cron',
            intervalSecs: 1200,
            cronExpr: '*/10 * * * *',
            rawMap: <String, dynamic>{'future_poll_field': 'keep'},
          ),
        );
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          latency: Duration.zero,
          initialSubscriptions: <ShareSyncSubscription>[custom],
          initialRuns: const <String, List<ShareSyncRun>>{},
          initialItems: const <String, List<ShareSyncRunItem>>{},
          initialSubtasks: const <String, List<ShareSyncSubtask>>{},
        );
        await _open(tester, repo);

        // Name-only change leaves poll_config/cron untouched.
        await _openEdit(tester, 'sub-adv');
        await _enterField(tester, 'share-sync-edit-name-field', '仅改名');
        expect(_enabled(tester, 'share-sync-edit-submit'), isTrue);
        await _tapKey(tester, 'share-sync-edit-submit');
        expect(repo.updateCalls, 1);
        expect(repo.updateHistory.last.patch.name, '仅改名');
        expect(repo.updateHistory.last.patch.pollConfig, isNull);
        ShareSyncSubscription updated = repo.subscriptions.single;
        expect(updated.pollConfig.mode, ShareSyncPollMode.cron);
        expect(updated.pollConfig.cronExpr, '*/10 * * * *');
        expect(updated.pollConfig.rawMap['future_poll_field'], 'keep');

        // Cron -> Interval: interval prefilled from original interval_secs;
        // invalid blocks save; valid sends interval-only complete config.
        await _openEdit(tester, 'sub-adv');
        await _selectMode(tester, 'share-sync-edit', ShareSyncPollMode.interval);
        expect(_chipSelected(tester, 'share-sync-edit-poll-mode-interval'), isTrue);
        expect(_key('share-sync-edit-poll-cron-field'), findsNothing);
        expect(_fieldText(tester, 'share-sync-edit-poll-interval-field'), '1200');
        expect(
          _textOfKey(tester, 'share-sync-edit-poll-summary'),
          '轮询：每 20 分钟',
        );
        await _enterField(tester, 'share-sync-edit-poll-interval-field', '599');
        expect(
          _fieldError(tester, 'share-sync-edit-poll-interval-field'),
          '轮询间隔不能小于 600 秒',
        );
        expect(_enabled(tester, 'share-sync-edit-submit'), isFalse);
        await _tapKey(tester, 'share-sync-edit-submit', warnIfMissed: false);
        expect(repo.updateCalls, 1);
        await _enterField(tester, 'share-sync-edit-poll-interval-field', 'abc');
        expect(
          _fieldError(tester, 'share-sync-edit-poll-interval-field'),
          '请输入有效的轮询间隔（整数秒）',
        );
        expect(_enabled(tester, 'share-sync-edit-submit'), isFalse);
        await _enterField(tester, 'share-sync-edit-poll-interval-field', '1500');
        expect(_fieldError(tester, 'share-sync-edit-poll-interval-field'), isNull);
        expect(_enabled(tester, 'share-sync-edit-submit'), isTrue);
        await _tapKey(tester, 'share-sync-edit-submit');
        expect(repo.updateCalls, 2);
        ShareSyncSubscriptionPatch patch = repo.updateHistory.last.patch;
        expect(patch.name, isNull);
        expect(patch.targets, isNull);
        expect(patch.includePaths, isNull);
        expect(patch.includePatterns, isNull);
        expect(patch.pollConfig, isNotNull);
        expect(patch.pollConfig!.enabled, isTrue);
        expect(patch.pollConfig!.mode, ShareSyncPollMode.interval);
        expect(patch.pollConfig!.rawMode, 'interval');
        expect(patch.pollConfig!.intervalSecs, 1500);
        expect(patch.pollConfig!.scheduleHour, isNull);
        expect(patch.pollConfig!.scheduleMinute, isNull);
        expect(patch.pollConfig!.cronExpr, isNull);
        expect(patch.pollConfig!.rawMap['future_poll_field'], 'keep');
        updated = repo.subscriptions.single;
        expect(updated.pollConfig.mode, ShareSyncPollMode.interval);
        expect(updated.pollConfig.intervalSecs, 1500);
        expect(updated.pollConfig.cronExpr, isNull);
        expect(updated.pollConfig.rawMap['future_poll_field'], 'keep');
        expect(updated.rawMap['future_top_field'], 'keep-top');
        expect(
          _textOfKey(tester, 'share-sync-poll-summary-sub-adv'),
          '轮询：每 25 分钟',
        );

        // Interval -> Scheduled: hour/minute editable with validation; sends
        // scheduled config only, preserving interval and unknown extras.
        await _openEdit(tester, 'sub-adv');
        await _selectMode(tester, 'share-sync-edit', ShareSyncPollMode.scheduled);
        expect(_chipSelected(tester, 'share-sync-edit-poll-mode-scheduled'), isTrue);
        expect(_key('share-sync-edit-poll-interval-field'), findsNothing);
        expect(_fieldText(tester, 'share-sync-edit-poll-hour-field'), '3');
        expect(_fieldText(tester, 'share-sync-edit-poll-minute-field'), '0');
        await _enterField(tester, 'share-sync-edit-poll-hour-field', '24');
        expect(
          _fieldError(tester, 'share-sync-edit-poll-hour-field'),
          '小时必须是 0–23 的整数',
        );
        expect(_enabled(tester, 'share-sync-edit-submit'), isFalse);
        await _enterField(tester, 'share-sync-edit-poll-hour-field', '4');
        await _enterField(tester, 'share-sync-edit-poll-minute-field', '60');
        expect(
          _fieldError(tester, 'share-sync-edit-poll-minute-field'),
          '分钟必须是 0–59 的整数',
        );
        expect(_enabled(tester, 'share-sync-edit-submit'), isFalse);
        await _enterField(tester, 'share-sync-edit-poll-minute-field', '45');
        expect(_fieldError(tester, 'share-sync-edit-poll-hour-field'), isNull);
        expect(_fieldError(tester, 'share-sync-edit-poll-minute-field'), isNull);
        expect(_enabled(tester, 'share-sync-edit-submit'), isTrue);
        await _tapKey(tester, 'share-sync-edit-submit');
        expect(repo.updateCalls, 3);
        patch = repo.updateHistory.last.patch;
        expect(patch.pollConfig!.enabled, isTrue);
        expect(patch.pollConfig!.mode, ShareSyncPollMode.scheduled);
        expect(patch.pollConfig!.rawMode, 'scheduled');
        expect(patch.pollConfig!.intervalSecs, 1500);
        expect(patch.pollConfig!.scheduleHour, 4);
        expect(patch.pollConfig!.scheduleMinute, 45);
        expect(patch.pollConfig!.cronExpr, isNull);
        expect(patch.pollConfig!.rawMap['future_poll_field'], 'keep');
        updated = repo.subscriptions.single;
        expect(updated.pollConfig.mode, ShareSyncPollMode.scheduled);
        expect(updated.pollConfig.scheduleHour, 4);
        expect(updated.pollConfig.scheduleMinute, 45);
        expect(
          _textOfKey(tester, 'share-sync-poll-summary-sub-adv'),
          '轮询：每天 04:45',
        );

        // Scheduled -> Disabled: hides timing fields and sends disabled config.
        await _openEdit(tester, 'sub-adv');
        await _selectMode(tester, 'share-sync-edit', ShareSyncPollMode.disabled);
        expect(_key('share-sync-edit-poll-disabled-note'), findsOneWidget);
        expect(_key('share-sync-edit-poll-hour-field'), findsNothing);
        expect(
          _textOfKey(tester, 'share-sync-edit-poll-summary'),
          '轮询：已关闭',
        );
        expect(_enabled(tester, 'share-sync-edit-submit'), isTrue);
        await _tapKey(tester, 'share-sync-edit-submit');
        expect(repo.updateCalls, 4);
        patch = repo.updateHistory.last.patch;
        expect(patch.pollConfig!.enabled, isFalse);
        expect(patch.pollConfig!.mode, ShareSyncPollMode.disabled);
        expect(patch.pollConfig!.rawMode, 'disabled');
        expect(patch.pollConfig!.intervalSecs, 1500);
        expect(patch.pollConfig!.scheduleHour, isNull);
        expect(patch.pollConfig!.scheduleMinute, isNull);
        expect(patch.pollConfig!.cronExpr, isNull);
        expect(patch.pollConfig!.rawMap['future_poll_field'], 'keep');
        updated = repo.subscriptions.single;
        expect(updated.pollConfig.enabled, isFalse);
        expect(updated.pollConfig.mode, ShareSyncPollMode.disabled);
        expect(updated.pollConfig.rawMap['future_poll_field'], 'keep');
        expect(
          _textOfKey(tester, 'share-sync-poll-summary-sub-adv'),
          '轮询：已关闭',
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'edit cron: auto preview on save, valid=false blocks update and keeps draft/filter expansion, repeated save uses cached error; editing invalidates cache; valid submit sends complete cron config preserving raw extras',
      (tester) async {
        final ShareSyncSubscription custom = _customSub(
          poll: const ShareSyncPollConfig(
            enabled: true,
            mode: ShareSyncPollMode.cron,
            rawMode: 'cron',
            intervalSecs: 1200,
            cronExpr: '*/10 * * * *',
            rawMap: <String, dynamic>{'future_poll_field': 'keep'},
          ),
        );
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          latency: Duration.zero,
          initialSubscriptions: <ShareSyncSubscription>[custom],
          initialRuns: const <String, List<ShareSyncRun>>{},
          initialItems: const <String, List<ShareSyncRunItem>>{},
          initialSubtasks: const <String, List<ShareSyncSubtask>>{},
        );
        await _open(tester, repo);
        await _openEdit(tester, 'sub-adv');
        await _tapKey(tester, 'share-sync-edit-filters-toggle');
        await _enterField(
          tester,
          'share-sync-edit-filter-include-patterns',
          '*.draft',
        );
        await _enterField(tester, 'share-sync-edit-name-field', '改名草稿');
        await _enterField(
          tester,
          'share-sync-edit-poll-cron-field',
          ' * * * * * ',
        );
        expect(_enabled(tester, 'share-sync-edit-submit'), isTrue);
        expect(
          _textOfKey(tester, 'share-sync-edit-poll-summary'),
          '轮询：Cron * * * * *',
        );

        _queueInvalid(repo);
        await _tapKey(tester, 'share-sync-edit-submit');
        expect(repo.previewCronCalls, 1);
        expect(repo.previewCronHistory.single.expr, '* * * * *');
        expect(repo.previewCronHistory.single.count, 3);
        expect(repo.updateCalls, 0);
        expect(_key('share-sync-edit-dialog'), findsOneWidget);
        expect(_key('share-sync-edit-poll-cron-error'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-edit-poll-cron-error-text'),
          '触发过于频繁：相邻两次执行至少需要 10 分钟（600 秒）',
        );
        expect(_key('share-sync-edit-poll-preview-result'), findsNothing);
        expect(_fieldText(tester, 'share-sync-edit-name-field'), '改名草稿');
        expect(_fieldText(tester, 'share-sync-edit-poll-cron-field'), ' * * * * * ');
        expect(_key('share-sync-edit-filters-panel'), findsOneWidget);
        expect(
          _fieldText(tester, 'share-sync-edit-filter-include-patterns'),
          '*.draft',
        );
        expect(_key('share-sync-edit-error'), findsNothing);
        expect(_enabled(tester, 'share-sync-edit-submit'), isTrue);
        expect(repo.subscriptions.single.name, '高级规则订阅');
        expect(repo.subscriptions.single.includePatterns, isEmpty);

        // Cached invalid result: no second preview call and no update call.
        await _tapKey(tester, 'share-sync-edit-submit');
        expect(repo.previewCronCalls, 1);
        expect(repo.updateCalls, 0);

        // Editing expression clears cached error; submit auto-previews valid
        // and sends complete cron config + filter patch in the same request.
        await _enterField(
          tester,
          'share-sync-edit-poll-cron-field',
          '  */15 * * * *  ',
        );
        expect(_key('share-sync-edit-poll-cron-error'), findsNothing);
        _queueValid(
          repo,
          description: '每 15 分钟',
          nextRuns: const <String>[
            '2026-12-20 01:00',
            '2026-12-20 01:15',
            '2026-12-20 01:30',
          ],
          utcOffsetMinutes: 0,
        );
        await _tapKey(tester, 'share-sync-edit-submit');
        expect(repo.previewCronCalls, 2);
        expect(repo.previewCronHistory.last.expr, '*/15 * * * *');
        expect(repo.previewCronHistory.last.count, 3);
        expect(repo.updateCalls, 1);
        expect(_key('share-sync-edit-dialog'), findsNothing);
        final ShareSyncSubscriptionPatch patch =
            repo.updateHistory.single.patch;
        expect(patch.name, '改名草稿');
        expect(patch.includePatterns, <String>['*.draft']);
        expect(patch.includePaths, isNull);
        expect(patch.excludePatterns, isNull);
        expect(patch.pollConfig, isNotNull);
        expect(patch.pollConfig!.enabled, isTrue);
        expect(patch.pollConfig!.mode, ShareSyncPollMode.cron);
        expect(patch.pollConfig!.rawMode, 'cron');
        expect(patch.pollConfig!.intervalSecs, 1200);
        expect(patch.pollConfig!.cronExpr, '*/15 * * * *');
        expect(patch.pollConfig!.scheduleHour, isNull);
        expect(patch.pollConfig!.scheduleMinute, isNull);
        expect(patch.pollConfig!.rawMap['future_poll_field'], 'keep');
        final ShareSyncSubscription updated = repo.subscriptions.single;
        expect(updated.pollConfig.mode, ShareSyncPollMode.cron);
        expect(updated.pollConfig.cronExpr, '*/15 * * * *');
        expect(updated.pollConfig.rawMap['future_poll_field'], 'keep');
        expect(updated.includePatterns, <String>['*.draft']);
        expect(updated.rawMap['future_top_field'], 'keep-top');
        expect(
          _textOfKey(tester, 'share-sync-poll-summary-sub-adv'),
          '轮询：Cron */15 * * * *',
        );
        expect(
          _textOfKey(tester, 'share-sync-rules-summary-sub-adv'),
          '包含规则 1 条 · 排除规则 0 条',
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'malformed/unknown poll config uses safe defaults with explanatory note; name-only save omits poll_config; selecting a real mode replaces it while preserving raw extras; scheduled poll with missing time summarizes 03:00',
      (tester) async {
        final ShareSyncSubscription unknown = _customSub(
          id: 'sub-unknown-poll',
          name: '未知轮询',
          poll: const ShareSyncPollConfig(
            enabled: true,
            mode: ShareSyncPollMode.unknown,
            rawMode: 'future_mode',
            intervalSecs: 1800,
            rawMap: <String, dynamic>{'future_poll_field': 'keep-unknown'},
          ),
        );
        final ShareSyncSubscription badHour = _customSub(
          id: 'sub-bad-hour',
          name: '异常定时',
          poll: const ShareSyncPollConfig(
            enabled: true,
            mode: ShareSyncPollMode.scheduled,
            rawMode: 'scheduled',
            intervalSecs: 1800,
            scheduleHour: 99,
            scheduleMinute: 30,
            rawMap: <String, dynamic>{'future_poll_field': 'keep-bad'},
          ),
        );
        final ShareSyncSubscription defaultScheduled = _customSub(
          id: 'sub-default-time',
          name: '缺省定时',
          poll: const ShareSyncPollConfig(
            enabled: true,
            mode: ShareSyncPollMode.scheduled,
            rawMode: 'scheduled',
            intervalSecs: 1800,
          ),
        );
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          latency: Duration.zero,
          initialSubscriptions: <ShareSyncSubscription>[
            unknown,
            badHour,
            defaultScheduled,
          ],
          initialRuns: const <String, List<ShareSyncRun>>{},
          initialItems: const <String, List<ShareSyncRunItem>>{},
          initialSubtasks: const <String, List<ShareSyncSubtask>>{},
        );
        await _open(tester, repo);
        expect(
          _textOfKey(tester, 'share-sync-poll-summary-sub-default-time'),
          '轮询：每天 03:00',
        );

        // Unknown mode: safe disabled defaults, note shown; untouched save
        // omits poll_config and keeps original unknown config + raw extras.
        await _openEdit(tester, 'sub-unknown-poll');
        expect(_chipSelected(tester, 'share-sync-edit-poll-mode-disabled'), isTrue);
        expect(_key('share-sync-edit-poll-unsupported-note'), findsOneWidget);
        expect(
          find.descendant(
            of: _key('share-sync-edit-poll-unsupported-note'),
            matching: find.textContaining('未改动轮询前保存不会发送 poll_config'),
          ),
          findsOneWidget,
        );
        expect(_key('share-sync-edit-poll-disabled-note'), findsOneWidget);
        expect(_enabled(tester, 'share-sync-edit-submit'), isFalse);
        await _enterField(tester, 'share-sync-edit-name-field', '未知改名');
        await _tapKey(tester, 'share-sync-edit-submit');
        expect(repo.updateCalls, 1);
        expect(repo.updateHistory.single.patch.pollConfig, isNull);
        ShareSyncSubscription updated = repo.subscriptions.firstWhere(
          (ShareSyncSubscription s) => s.id == 'sub-unknown-poll',
        );
        expect(updated.pollConfig.mode, ShareSyncPollMode.unknown);
        expect(updated.pollConfig.rawMode, 'future_mode');
        expect(updated.pollConfig.rawMap['future_poll_field'], 'keep-unknown');
        expect(updated.rawMap['future_top_field'], 'keep-top');

        // Choosing a real mode replaces it with a complete valid config,
        // preserving the original raw extra fields.
        await _openEdit(tester, 'sub-unknown-poll');
        await _selectMode(tester, 'share-sync-edit', ShareSyncPollMode.interval);
        expect(_key('share-sync-edit-poll-unsupported-note'), findsOneWidget);
        expect(_fieldText(tester, 'share-sync-edit-poll-interval-field'), '1800');
        expect(_enabled(tester, 'share-sync-edit-submit'), isTrue);
        await _tapKey(tester, 'share-sync-edit-submit');
        expect(repo.updateCalls, 2);
        expect(repo.updateHistory.last.patch.pollConfig!.mode, ShareSyncPollMode.interval);
        expect(repo.updateHistory.last.patch.pollConfig!.intervalSecs, 1800);
        expect(
          repo.updateHistory.last.patch.pollConfig!.rawMap['future_poll_field'],
          'keep-unknown',
        );
        updated = repo.subscriptions.firstWhere(
          (ShareSyncSubscription s) => s.id == 'sub-unknown-poll',
        );
        expect(updated.pollConfig.mode, ShareSyncPollMode.interval);
        expect(updated.pollConfig.enabled, isTrue);
        expect(
          _textOfKey(tester, 'share-sync-poll-summary-sub-unknown-poll'),
          '轮询：每 30 分钟',
        );

        // Invalid scheduled hour 99 is normalized to safe 03:30 display with
        // a note; name-only edit does not rewrite poll_config.
        await _openEdit(tester, 'sub-bad-hour');
        expect(_chipSelected(tester, 'share-sync-edit-poll-mode-scheduled'), isTrue);
        expect(_fieldText(tester, 'share-sync-edit-poll-hour-field'), '3');
        expect(_fieldText(tester, 'share-sync-edit-poll-minute-field'), '30');
        expect(_fieldError(tester, 'share-sync-edit-poll-hour-field'), isNull);
        expect(_key('share-sync-edit-poll-unsupported-note'), findsOneWidget);
        await _enterField(tester, 'share-sync-edit-name-field', '异常定时改名');
        await _tapKey(tester, 'share-sync-edit-submit');
        expect(repo.updateCalls, 3);
        expect(repo.updateHistory.last.patch.pollConfig, isNull);
        updated = repo.subscriptions.firstWhere(
          (ShareSyncSubscription s) => s.id == 'sub-bad-hour',
        );
        expect(updated.pollConfig.scheduleHour, 99);
        expect(updated.pollConfig.rawMap['future_poll_field'], 'keep-bad');

        // Missing scheduled time at card displays Core's 03:00 default; opening
        // edit prefills it and a name-only save keeps original missing fields.
        await _openEdit(tester, 'sub-default-time');
        await _enterField(tester, 'share-sync-edit-name-field', '缺省定时改名');
        await _tapKey(tester, 'share-sync-edit-submit');
        expect(repo.updateCalls, 4);
        expect(repo.updateHistory.last.patch.pollConfig, isNull);
        updated = repo.subscriptions.firstWhere(
          (ShareSyncSubscription s) => s.id == 'sub-default-time',
        );
        expect(updated.pollConfig.scheduleHour, isNull);
        expect(updated.pollConfig.scheduleMinute, isNull);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'live Core events during open edit dialog do not close it or overwrite unsaved poll/filter drafts; cancel still sends no update',
      (tester) async {
        final FakeCoreEventsSource source = FakeCoreEventsSource();
        final ShareSyncSubscription custom = _customSub(
          id: 'ss-anime',
          name: '追番合集同步',
          poll: const ShareSyncPollConfig(
            enabled: true,
            mode: ShareSyncPollMode.cron,
            rawMode: 'cron',
            intervalSecs: 1800,
            cronExpr: '*/10 * * * *',
          ),
          includePatterns: const <String>['*.mp4'],
        );
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          latency: Duration.zero,
          initialSubscriptions: <ShareSyncSubscription>[custom],
          initialRuns: const <String, List<ShareSyncRun>>{},
          initialItems: const <String, List<ShareSyncRunItem>>{},
          initialSubtasks: const <String, List<ShareSyncSubtask>>{},
        );
        await _open(tester, repo, source: source);
        await _openEdit(tester, 'ss-anime');
        await _tapKey(tester, 'share-sync-edit-filters-toggle');
        await _enterField(
          tester,
          'share-sync-edit-filter-include-patterns',
          '*.unsaved\n/剧集/*',
        );
        await _enterField(
          tester,
          'share-sync-edit-poll-cron-field',
          '*/30 * * * *',
        );
        await _enterField(tester, 'share-sync-edit-name-field', '未保存名字');
        final int listCallsBefore = repo.listSubscriptionsCalls;
        source.emit(_shareEvent('run_updated'));
        await tester.pump(const Duration(milliseconds: 700));
        await tester.pumpAndSettle();
        expect(_key('share-sync-edit-dialog'), findsOneWidget);
        expect(_fieldText(tester, 'share-sync-edit-name-field'), '未保存名字');
        expect(
          _fieldText(tester, 'share-sync-edit-filter-include-patterns'),
          '*.unsaved\n/剧集/*',
        );
        expect(_fieldText(tester, 'share-sync-edit-poll-cron-field'), '*/30 * * * *');
        expect(_key('share-sync-edit-filters-panel'), findsOneWidget);
        expect(_textOfKey(tester, 'share-sync-edit-poll-summary'), '轮询：Cron */30 * * * *');
        expect(repo.updateCalls, 0);
        expect(repo.listSubscriptionsCalls, listCallsBefore);

        await _tapKey(tester, 'share-sync-edit-cancel');
        expect(_key('share-sync-edit-dialog'), findsNothing);
        expect(repo.updateCalls, 0);
        expect(repo.subscriptions.single.name, '追番合集同步');
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('ShareSync advanced dialogs · layout/loading', () {
    testWidgets(
      'loading disables advanced poll/filter controls on create and edit; success keeps run-expansion provider state and saved summaries; desktop no overflow',
      (tester) async {
        final ShareSyncSubscription custom = _customSub(
          id: 'sub-loading',
          name: '加载测试',
          poll: const ShareSyncPollConfig(
            enabled: true,
            mode: ShareSyncPollMode.interval,
            rawMode: 'interval',
            intervalSecs: 1800,
          ),
        );
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          latency: Duration.zero,
          initialSubscriptions: <ShareSyncSubscription>[custom],
          initialRuns: <String, List<ShareSyncRun>>{
            'sub-loading': <ShareSyncRun>[
              ShareSyncRun(
                id: 'run-sub-loading',
                startedAt: DateTime.utc(2026, 12, 18, 1),
                finishedAt: DateTime.utc(2026, 12, 18, 1, 1),
                status: ShareSyncRunStatus.completed,
                rawStatus: 'completed',
                totalCount: 1,
                addedCount: 1,
              ),
            ],
          },
          initialItems: const <String, List<ShareSyncRunItem>>{},
          initialSubtasks: const <String, List<ShareSyncSubtask>>{},
        );
        await _open(tester, repo);

        // Create failure/loading path: busy disables mode chips, poll fields,
        // preview button, filter toggle and cancel; then retry succeeds.
        await _openCreate(tester);
        await _fillValidCreateBase(tester);
        await _tapKey(tester, 'share-sync-create-filters-toggle');
        await _enterField(
          tester,
          'share-sync-create-filter-include-patterns',
          '*.mp4',
        );
        final Completer<void> createGate = Completer<void>();
        repo.createGate = createGate;
        await _tapKey(tester, 'share-sync-create-submit', settle: false);
        await tester.pump();
        expect(find.text('正在创建…'), findsOneWidget);
        for (final String key in <String>[
          'share-sync-create-poll-mode-interval',
          'share-sync-create-poll-mode-disabled',
          'share-sync-create-poll-interval-field',
          'share-sync-create-filters-toggle',
          'share-sync-create-filter-include-patterns',
        ]) {
          expect(_enabled(tester, key), isFalse, reason: key);
        }
        await _tapKey(
          tester,
          'share-sync-create-cancel',
          settle: false,
          warnIfMissed: false,
        );
        expect(_key('share-sync-create-dialog'), findsOneWidget);
        createGate.complete();
        repo.createGate = null;
        await tester.pump();
        await tester.pumpAndSettle();
        expect(_key('share-sync-create-dialog'), findsNothing);
        expect(repo.createCalls, 1);
        expect(repo.createHistory.single.includePatterns, <String>['*.mp4']);
        await _scrollPageTo(
          tester,
          'share-sync-rules-summary-${repo.subscriptions.last.id}',
        );
        expect(
          _textOfKey(tester, 'share-sync-rules-summary-${repo.subscriptions.last.id}'),
          '包含规则 1 条 · 排除规则 0 条',
        );

        // Edit loading path through updateGate: draft changes visible, busy
        // disables advanced controls, Cancel does nothing; completion closes
        // and updates card summaries.
        await _tapKey(tester, 'share-sync-toggle-runs-sub-loading');
        expect(_key('share-sync-runs-section-sub-loading'), findsOneWidget);
        await _openEdit(tester, 'sub-loading');
        await _tapKey(tester, 'share-sync-edit-filters-toggle');
        await _selectMode(tester, 'share-sync-edit', ShareSyncPollMode.disabled);
        await _enterField(
          tester,
          'share-sync-edit-filter-exclude-paths',
          '/临时\n/广告',
        );
        final Completer<void> gate = Completer<void>();
        repo.updateGate = gate;
        await _tapKey(tester, 'share-sync-edit-submit', settle: false);
        await tester.pump();
        expect(repo.updateCalls, 1);
        expect(find.text('正在保存…'), findsOneWidget);
        for (final String key in <String>[
          'share-sync-edit-poll-mode-interval',
          'share-sync-edit-poll-mode-disabled',
          'share-sync-edit-filters-toggle',
          'share-sync-edit-filter-exclude-paths',
          'share-sync-edit-cancel',
        ]) {
          expect(_enabled(tester, key), isFalse, reason: key);
        }
        await _tapKey(
          tester,
          'share-sync-edit-cancel',
          settle: false,
          warnIfMissed: false,
        );
        expect(_key('share-sync-edit-dialog'), findsOneWidget);
        expect(repo.updateCalls, 1);
        gate.complete();
        repo.updateGate = null;
        await tester.pump();
        await tester.pumpAndSettle();
        expect(_key('share-sync-edit-dialog'), findsNothing);
        expect(
          _textOfKey(tester, 'share-sync-poll-summary-sub-loading'),
          '轮询：已关闭',
        );
        expect(
          _textOfKey(tester, 'share-sync-rules-summary-sub-loading'),
          '包含规则 0 条 · 排除规则 2 条',
        );
        expect(_key('share-sync-runs-section-sub-loading'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'phone 400x860: create/edit advanced sections, four modes, cron preview result, validation and expanded multi-line filters fit/scroll without overflow; cancel sends no requests',
      (tester) async {
        final ShareSyncSubscription custom = _customSub(
          id: 'sub-phone',
          name: '手机高级订阅',
          poll: const ShareSyncPollConfig(
            enabled: true,
            mode: ShareSyncPollMode.cron,
            rawMode: 'cron',
            intervalSecs: 1800,
            cronExpr: '*/10 * * * *',
          ),
          includePatterns: const <String>['*.mp4', '/剧集/*'],
          excludePaths: const <String>['/临时'],
        );
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          latency: Duration.zero,
          initialSubscriptions: <ShareSyncSubscription>[custom],
          initialRuns: const <String, List<ShareSyncRun>>{},
          initialItems: const <String, List<ShareSyncRunItem>>{},
          initialSubtasks: const <String, List<ShareSyncSubtask>>{},
        );
        await _open(tester, repo, size: const Size(400, 860));

        // Phone create: expand advanced filters, verify all modes and cron
        // preview result fit while scrolling the dialog.
        await _openCreate(tester);
        expect(tester.takeException(), isNull);
        await _selectMode(tester, 'share-sync-create', ShareSyncPollMode.scheduled);
        await tester.ensureVisible(_key('share-sync-create-poll-minute-field'));
        await tester.pump();
        expect(_key('share-sync-create-poll-hour-field'), findsOneWidget);
        expect(_key('share-sync-create-poll-minute-field'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _selectMode(tester, 'share-sync-create', ShareSyncPollMode.cron);
        await _revealKey(tester, 'share-sync-create-poll-cron-field');
        expect(tester.takeException(), isNull);
        _queueValid(repo, description: '每 15 分钟');
        await _tapKey(tester, 'share-sync-create-poll-preview-button');
        expect(_key('share-sync-create-poll-preview-result'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-create-poll-preview-run-2'),
          '2026-12-19 04:30',
        );
        expect(tester.takeException(), isNull);
        await _tapKey(tester, 'share-sync-create-filters-toggle');
        expect(_key('share-sync-create-filters-panel'), findsOneWidget);
        await _enterField(
          tester,
          'share-sync-create-filter-exclude-regex-patterns',
          r'^/广告/.*$',
        );
        await _revealKey(tester, 'share-sync-create-filter-include-paths');
        expect(tester.takeException(), isNull);
        await _tapKey(tester, 'share-sync-create-cancel');
        expect(_key('share-sync-create-dialog'), findsNothing);
        expect(repo.createCalls, 0);
        expect(tester.takeException(), isNull);

        // Phone edit: cron poll prefilled, expanded filter fields, all modes,
        // cancel without updates.
        await _openEdit(tester, 'sub-phone');
        expect(_key('share-sync-edit-poll-cron-field'), findsOneWidget);
        expect(_fieldText(tester, 'share-sync-edit-poll-cron-field'), '*/10 * * * *');
        await _revealKey(tester, 'share-sync-edit-poll-cron-field');
        expect(tester.takeException(), isNull);
        await _tapKey(tester, 'share-sync-edit-filters-toggle');
        expect(
          _fieldText(tester, 'share-sync-edit-filter-include-patterns'),
          '*.mp4\n/剧集/*',
        );
        await _revealKey(tester, 'share-sync-edit-filter-exclude-paths');
        expect(tester.takeException(), isNull);
        await _selectMode(tester, 'share-sync-edit', ShareSyncPollMode.scheduled);
        await _revealKey(tester, 'share-sync-edit-poll-minute-field');
        expect(tester.takeException(), isNull);
        await _selectMode(tester, 'share-sync-edit', ShareSyncPollMode.disabled);
        await _revealKey(tester, 'share-sync-edit-poll-disabled-note');
        expect(tester.takeException(), isNull);
        await _selectMode(tester, 'share-sync-edit', ShareSyncPollMode.interval);
        await _revealKey(tester, 'share-sync-edit-poll-interval-field');
        expect(tester.takeException(), isNull);
        await _tapKey(tester, 'share-sync-edit-cancel');
        expect(_key('share-sync-edit-dialog'), findsNothing);
        expect(repo.updateCalls, 0);
        expect(repo.subscriptions.single.pollConfig.mode, ShareSyncPollMode.cron);
        expect(repo.subscriptions.single.includePatterns, <String>['*.mp4', '/剧集/*']);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
