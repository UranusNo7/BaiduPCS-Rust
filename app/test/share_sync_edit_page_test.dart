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

typedef _EditHarness = ({
  AppHarness app,
  FakeShareSyncRepository repo,
  FakeCoreEventsSource source,
});

Future<_EditHarness> _open(
  WidgetTester tester,
  FakeShareSyncRepository repo, {
  FakeCoreEventsSource? source,
  Size size = const Size(1440, 1400),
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

ShareSyncSubscription _customSub({
  String id = 'sub-custom',
  String name = '自定义订阅',
  String shareUrl = 'https://pan.baidu.com/s/1customEdit',
  String? password = 'oldpass',
  List<ShareSyncTarget>? targets,
  ShareSyncConflictStrategy conflict = ShareSyncConflictStrategy.versioned,
  bool deleteMissing = false,
  ShareSyncPollConfig? poll,
  bool enabled = true,
  bool linkInvalid = false,
  String? linkInvalidReason,
}) {
  return ShareSyncSubscription(
    id: id,
    ownerUid: 10001,
    name: name,
    shareUrl: shareUrl,
    password: password,
    targets:
        targets ??
        const <ShareSyncTarget>[
          ShareSyncTarget(
            kind: ShareSyncTargetKind.netdisk,
            rawKind: 'netdisk',
            remotePath: '/同步/旧目录',
          ),
        ],
    conflictStrategy: conflict,
    rawConflictStrategy: conflict.wireValue,
    deleteMissing: deleteMissing,
    pollConfig:
        poll ??
        const ShareSyncPollConfig(
          enabled: true,
          mode: ShareSyncPollMode.interval,
          rawMode: 'interval',
          intervalSecs: 1800,
        ),
    enabled: enabled,
    linkInvalid: linkInvalid,
    linkInvalidReason: linkInvalidReason,
    createdAt: DateTime.utc(2026, 12, 14, 8),
    updatedAt: DateTime.utc(2026, 12, 17, 22, 30),
    rawMap: const <String, dynamic>{
      'id': 'sub-custom',
      'unknown_future_top_field': 'keep',
    },
  );
}

Finder _key(String key) => find.byKey(ValueKey<String>(key));

String _textOfKey(WidgetTester tester, String key) =>
    tester.widget<Text>(_key(key)).data ?? '';

String _fieldText(WidgetTester tester, String key) =>
    tester.widget<TextField>(_key(key)).controller?.text ?? '';

String? _fieldError(WidgetTester tester, String key) =>
    tester.widget<TextField>(_key(key)).decoration?.errorText;

bool _fieldEnabled(WidgetTester tester, String key) =>
    tester.widget<TextField>(_key(key)).enabled ?? true;

bool _fieldReadOnly(WidgetTester tester, String key) =>
    tester.widget<TextField>(_key(key)).readOnly;

bool _enabled(WidgetTester tester, String key) {
  final Widget widget = tester.widget(_key(key));
  if (widget is TextButton) return widget.onPressed != null;
  if (widget is OutlinedButton) return widget.onPressed != null;
  if (widget is FilledButton) return widget.onPressed != null;
  if (widget is IconButton) return widget.onPressed != null;
  if (widget is Switch) return widget.onChanged != null;
  if (widget is TextField) return widget.enabled ?? true;
  if (widget is ChoiceChip) return widget.onSelected != null;
  throw StateError('unsupported $widget for $key');
}

bool _switchValue(WidgetTester tester, String key) =>
    tester.widget<Switch>(_key(key)).value;

bool _chipSelected(WidgetTester tester, String key) =>
    tester.widget<ChoiceChip>(_key(key)).selected;

Future<void> _scrollTo(WidgetTester tester, String key) async {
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
  await _tapKey(tester, 'share-sync-edit-$id');
  expect(_key('share-sync-edit-dialog'), findsOneWidget);
}

CoreEvent _shareEvent(
  String type, {
  String subId = 'ss-anime',
  String? runId,
  int seq = 1,
}) {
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
        'run_id': ?runId,
      },
    }),
  );
}

void main() {
  group('ShareSync subscription edit dialog · fields & validation', () {
    testWidgets(
      'card edit entries open prefilled dialog; link read-only; password status/keep/clear; target/conflict/delete/poll prefilled; validation; unchanged disabled; cancel zero requests; link-invalid editable',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          latency: Duration.zero,
        );
        await _open(tester, repo);

        await _scrollTo(tester, 'share-sync-edit-ss-anime');
        expect(_key('share-sync-edit-ss-anime'), findsOneWidget);
        expect(_enabled(tester, 'share-sync-edit-ss-anime'), isTrue);

        await _openEdit(tester, 'ss-anime');
        expect(find.text('编辑分享同步订阅'), findsOneWidget);
        expect(
          _fieldText(tester, 'share-sync-edit-name-field'),
          '追番合集同步',
        );
        expect(
          _fieldText(tester, 'share-sync-edit-url-field'),
          'https://pan.baidu.com/s/1demoAnimeSync',
        );
        expect(_fieldReadOnly(tester, 'share-sync-edit-url-field'), isTrue);
        expect(_fieldEnabled(tester, 'share-sync-edit-url-field'), isTrue);
        expect(
          _fieldText(tester, 'share-sync-edit-password-field'),
          isEmpty,
        );
        expect(
          _textOfKey(tester, 'share-sync-edit-password-status'),
          contains('已设置提取码'),
        );
        expect(
          _key('share-sync-edit-clear-password-switch'),
          findsOneWidget,
        );
        expect(
          _switchValue(tester, 'share-sync-edit-clear-password-switch'),
          isFalse,
        );
        expect(
          _chipSelected(tester, 'share-sync-edit-target-netdisk'),
          isTrue,
        );
        expect(
          _chipSelected(tester, 'share-sync-edit-target-local'),
          isFalse,
        );
        expect(
          _fieldText(tester, 'share-sync-edit-path-field'),
          '/同步/追番',
        );
        expect(
          _chipSelected(tester, 'share-sync-edit-conflict-versioned'),
          isTrue,
        );
        expect(
          _chipSelected(tester, 'share-sync-edit-conflict-overwrite'),
          isFalse,
        );
        expect(
          _switchValue(tester, 'share-sync-edit-delete-missing-switch'),
          isFalse,
        );
        expect(
          _fieldText(tester, 'share-sync-edit-poll-interval-field'),
          '1800',
        );
        expect(_enabled(tester, 'share-sync-edit-submit'), isFalse);

        // Validation: blank name, non-absolute/cloud path, poll too short.
        await _enterField(tester, 'share-sync-edit-name-field', '   ');
        expect(_fieldError(tester, 'share-sync-edit-name-field'), isNotNull);
        expect(_enabled(tester, 'share-sync-edit-submit'), isFalse);
        await _enterField(tester, 'share-sync-edit-name-field', '追番合集同步');

        await _enterField(tester, 'share-sync-edit-path-field', 'no-slash');
        expect(_fieldError(tester, 'share-sync-edit-path-field'), isNotNull);
        expect(_enabled(tester, 'share-sync-edit-submit'), isFalse);
        await _enterField(tester, 'share-sync-edit-path-field', '/同步/追番');

        await _enterField(tester, 'share-sync-edit-poll-interval-field', 'abc');
        expect(
          _fieldError(tester, 'share-sync-edit-poll-interval-field'),
          isNotNull,
        );
        expect(_enabled(tester, 'share-sync-edit-submit'), isFalse);
        await _enterField(
          tester,
          'share-sync-edit-poll-interval-field',
          '599',
        );
        expect(
          _fieldError(tester, 'share-sync-edit-poll-interval-field'),
          contains('600'),
        );
        expect(_enabled(tester, 'share-sync-edit-submit'), isFalse);
        await _enterField(
          tester,
          'share-sync-edit-poll-interval-field',
          '1800',
        );
        expect(
          _fieldError(tester, 'share-sync-edit-poll-interval-field'),
          isNull,
        );
        expect(_enabled(tester, 'share-sync-edit-submit'), isFalse);

        // Clear switch disables the replacement field and makes save possible.
        await _scrolToDialogKey(tester, 'share-sync-edit-clear-password-switch');
        await tester.tap(_key('share-sync-edit-clear-password-switch'));
        await tester.pump();
        expect(
          _switchValue(tester, 'share-sync-edit-clear-password-switch'),
          isTrue,
        );
        expect(
          _fieldEnabled(tester, 'share-sync-edit-password-field'),
          isFalse,
        );
        expect(_enabled(tester, 'share-sync-edit-submit'), isTrue);
        await tester.tap(_key('share-sync-edit-clear-password-switch'));
        await tester.pump();
        expect(
          _switchValue(tester, 'share-sync-edit-clear-password-switch'),
          isFalse,
        );
        expect(
          _fieldEnabled(tester, 'share-sync-edit-password-field'),
          isTrue,
        );
        expect(_enabled(tester, 'share-sync-edit-submit'), isFalse);

        await _enterField(tester, 'share-sync-edit-password-field', '  temp  ');
        expect(_enabled(tester, 'share-sync-edit-submit'), isTrue);
        await _tapKey(tester, 'share-sync-edit-cancel');
        expect(_key('share-sync-edit-dialog'), findsNothing);
        expect(repo.updateCalls, 0);
        expect(repo.subscriptions.first.password, 'ab12');

        // Link-invalid subscription is still editable; link warning and
        // local/poll-disabled state show correctly; no clear switch without a
        // stored passcode.
        await _openEdit(tester, 'ss-invalid');
        expect(
          _key('share-sync-edit-link-warning'),
          findsOneWidget,
        );
        expect(
          _fieldReadOnly(tester, 'share-sync-edit-url-field'),
          isTrue,
        );
        expect(
          _textOfKey(tester, 'share-sync-edit-password-status'),
          contains('未设置提取码'),
        );
        expect(
          _key('share-sync-edit-clear-password-switch'),
          findsNothing,
        );
        expect(
          _chipSelected(tester, 'share-sync-edit-target-local'),
          isTrue,
        );
        expect(
          _fieldText(tester, 'share-sync-edit-path-field'),
          'D:/ShareSync/Broken',
        );
        expect(
          _chipSelected(tester, 'share-sync-edit-poll-mode-disabled'),
          isTrue,
        );
        expect(_key('share-sync-edit-poll-interval-field'), findsNothing);
        expect(_key('share-sync-edit-poll-readonly'), findsNothing);
        expect(_key('share-sync-edit-poll-disabled-note'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-edit-poll-summary'),
          '轮询：已关闭',
        );
        await _tapKey(tester, 'share-sync-edit-cancel');
        expect(_key('share-sync-edit-dialog'), findsNothing);
        expect(repo.updateCalls, 0);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('ShareSync subscription edit success & concurrency', () {
    testWidgets(
      'success sends changed name/password/single target/poll/conflict/delete patch; loading blocks duplicates; live event is deferred and does not overwrite; card + expanded runs/subtasks stay',
      (tester) async {
        final FakeCoreEventsSource source = FakeCoreEventsSource();
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          latency: Duration.zero,
        );
        final _EditHarness ctx = await _open(tester, repo, source: source);
        await _tapKey(tester, 'share-sync-toggle-runs-ss-anime');
        expect(_key('share-sync-subtasks-ss-anime'), findsOneWidget);
        expect(_key('share-sync-runs-section-ss-anime'), findsOneWidget);
        expect(
          _key('share-sync-run-card-run-anime-completed'),
          findsOneWidget,
        );
        final int listRunsBefore = repo.listRunsCalls;
        final int listSubtasksBefore = repo.listSubtasksCalls;
        final int listSubsBefore = repo.listSubscriptionsCalls;

        await _openEdit(tester, 'ss-anime');
        expect(_enabled(tester, 'share-sync-edit-submit'), isFalse);
        await _enterField(
          tester,
          'share-sync-edit-name-field',
          '  追番合集订阅  ',
        );
        await _enterField(
          tester,
          'share-sync-edit-password-field',
          '  newpass  ',
        );
        await _enterField(
          tester,
          'share-sync-edit-path-field',
          '  /同步/追番/新  ',
        );
        await _scrolToDialogKey(tester, 'share-sync-edit-conflict-skip');
        await tester.tap(_key('share-sync-edit-conflict-skip'));
        await tester.pump();
        await _scrollTo(tester, 'share-sync-edit-delete-missing-switch');
        await tester.tap(_key('share-sync-edit-delete-missing-switch'));
        await tester.pump();
        await _enterField(
          tester,
          'share-sync-edit-poll-interval-field',
          '900',
        );
        expect(
          _chipSelected(tester, 'share-sync-edit-conflict-skip'),
          isTrue,
        );
        expect(
          _switchValue(tester, 'share-sync-edit-delete-missing-switch'),
          isTrue,
        );
        expect(_enabled(tester, 'share-sync-edit-submit'), isTrue);

        final Completer<void> gate = Completer<void>();
        repo.updateGate = gate;
        await _tapKey(tester, 'share-sync-edit-submit', settle: false);
        await tester.pump();
        expect(repo.updateCalls, 1);
        final ({String id, ShareSyncSubscriptionPatch patch}) pending =
            repo.updateHistory.single;
        expect(pending.id, 'ss-anime');
        final ShareSyncSubscriptionPatch patch = pending.patch;
        expect(patch.name, '追番合集订阅');
        expect(patch.password, 'newpass');
        expect(patch.clearPassword, isFalse);
        expect(patch.shareUrl, isNull);
        expect(patch.enabled, isNull);
        expect(patch.targets, hasLength(1));
        expect(patch.targets!.single.kind, ShareSyncTargetKind.netdisk);
        expect(patch.targets!.single.remotePath, '/同步/追番/新');
        expect(patch.conflictStrategy, ShareSyncConflictStrategy.skip);
        expect(patch.deleteMissing, isTrue);
        expect(patch.pollConfig, isNotNull);
        expect(patch.pollConfig!.enabled, isTrue);
        expect(patch.pollConfig!.mode, ShareSyncPollMode.interval);
        expect(patch.pollConfig!.intervalSecs, 900);

        expect(find.text('正在保存…'), findsOneWidget);
        expect(_enabled(tester, 'share-sync-edit-submit'), isFalse);
        expect(_enabled(tester, 'share-sync-edit-cancel'), isFalse);
        expect(_fieldEnabled(tester, 'share-sync-edit-name-field'), isFalse);
        expect(_fieldEnabled(tester, 'share-sync-edit-password-field'), isFalse);
        await tester.tap(
          _key('share-sync-edit-submit'),
          warnIfMissed: false,
        );
        await tester.pump(const Duration(milliseconds: 20));
        expect(repo.updateCalls, 1);

        // Live event during dialog/update: page defers refresh, repository
        // state stays unchanged until the patch completes.
        ctx.source.emit(
          _shareEvent('run_updated', runId: 'run-anime-running'),
        );
        await tester.pump(const Duration(milliseconds: 700));
        expect(_key('share-sync-edit-dialog'), findsOneWidget);
        expect(repo.updateCalls, 1);
        expect(repo.listSubscriptionsCalls, listSubsBefore);
        expect(repo.listRunsCalls, listRunsBefore);
        expect(repo.subscriptions.first.name, '追番合集同步');
        expect(
          _fieldText(tester, 'share-sync-edit-name-field'),
          '  追番合集订阅  ',
        );
        expect(_key('share-sync-runs-section-ss-anime'), findsOneWidget);

        gate.complete();
        await tester.pump();
        await tester.pumpAndSettle();
        expect(_key('share-sync-edit-dialog'), findsNothing);
        expect(repo.updateCalls, 1);
        expect(find.text('分享同步订阅已更新'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-subscription-name-ss-anime'),
          '追番合集订阅',
        );
        final ShareSyncSubscription updated = repo.subscriptions.firstWhere(
          (ShareSyncSubscription s) => s.id == 'ss-anime',
        );
        expect(updated.password, 'newpass');
        expect(updated.targets.single.remotePath, '/同步/追番/新');
        expect(updated.conflictStrategy, ShareSyncConflictStrategy.skip);
        expect(updated.deleteMissing, isTrue);
        expect(updated.pollConfig.intervalSecs, 900);
        expect(updated.pollConfig.enabled, isTrue);
        expect(updated.pollConfig.mode, ShareSyncPollMode.interval);
        // Name/target edit kept history sections/providers keyed by sub id.
        expect(_key('share-sync-runs-section-ss-anime'), findsOneWidget);
        expect(_key('share-sync-subtasks-ss-anime'), findsOneWidget);
        expect(_key('share-sync-runs-skeleton'), findsNothing);
        expect(repo.listRunsCalls, greaterThanOrEqualTo(listRunsBefore));
        expect(repo.listSubtasksCalls, greaterThanOrEqualTo(listSubtasksBefore));
        expect(_key('share-sync-edit-ss-anime'), findsOneWidget);
        expect(_enabled(tester, 'share-sync-edit-ss-anime'), isTrue);

        // Re-open: new values are prefilled (password stays blank/status set).
        await _openEdit(tester, 'ss-anime');
        expect(
          _fieldText(tester, 'share-sync-edit-name-field'),
          '追番合集订阅',
        );
        expect(
          _fieldText(tester, 'share-sync-edit-password-field'),
          isEmpty,
        );
        expect(
          _textOfKey(tester, 'share-sync-edit-password-status'),
          contains('已设置提取码'),
        );
        expect(
          _fieldText(tester, 'share-sync-edit-path-field'),
          '/同步/追番/新',
        );
        expect(
          _fieldText(tester, 'share-sync-edit-poll-interval-field'),
          '900',
        );
        expect(
          _chipSelected(tester, 'share-sync-edit-conflict-skip'),
          isTrue,
        );
        expect(
          _switchValue(tester, 'share-sync-edit-delete-missing-switch'),
          isTrue,
        );
        await _tapKey(tester, 'share-sync-edit-cancel');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'omitting password preserves it; clear password sends explicit clear and removes badge; multi-target/scheduled subscription only sends changed name and preserves targets/poll/runs expansion',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          latency: Duration.zero,
        );
        await _open(tester, repo);
        await _openEdit(tester, 'ss-anime');
        await _enterField(tester, 'share-sync-edit-name-field', '只改名字');
        await _tapKey(tester, 'share-sync-edit-submit');
        expect(repo.updateCalls, 1);
        final ShareSyncSubscriptionPatch first =
            repo.updateHistory.single.patch;
        expect(first.name, '只改名字');
        expect(first.password, isNull);
        expect(first.clearPassword, isFalse);
        expect(first.targets, isNull);
        expect(first.pollConfig, isNull);
        expect(first.conflictStrategy, isNull);
        expect(first.deleteMissing, isNull);
        expect(first.shareUrl, isNull);
        expect(first.enabled, isNull);
        ShareSyncSubscription anime = repo.subscriptions.firstWhere(
          (ShareSyncSubscription s) => s.id == 'ss-anime',
        );
        expect(anime.password, 'ab12');
        expect(anime.hasPassword, isTrue);
        expect(
          _key('share-sync-password-badge-ss-anime'),
          findsOneWidget,
        );

        await _openEdit(tester, 'ss-anime');
        await _scrollTo(tester, 'share-sync-edit-clear-password-switch');
        await tester.tap(_key('share-sync-edit-clear-password-switch'));
        await tester.pump();
        await _tapKey(tester, 'share-sync-edit-submit');
        expect(repo.updateCalls, 2);
        final ShareSyncSubscriptionPatch second =
            repo.updateHistory.last.patch;
        expect(second.name, isNull);
        expect(second.password, isNull);
        expect(second.clearPassword, isTrue);
        expect(second.targets, isNull);
        expect(second.pollConfig, isNull);
        anime = repo.subscriptions.firstWhere(
          (ShareSyncSubscription s) => s.id == 'ss-anime',
        );
        expect(anime.password, isNull);
        expect(anime.hasPassword, isFalse);
        expect(
          _key('share-sync-password-badge-ss-anime'),
          findsNothing,
        );

        // Expand ss-local runs, edit only its name; multi-target and scheduled
        // poll stay untouched and expansion/history remain.
        await _tapKey(tester, 'share-sync-toggle-runs-ss-local');
        expect(_key('share-sync-runs-section-ss-local'), findsOneWidget);
        final int runsBefore = repo.listRunsCalls;
        await _openEdit(tester, 'ss-local');
        expect(_key('share-sync-edit-targets-readonly'), findsOneWidget);
        expect(
          _key('share-sync-edit-target-readonly-0'),
          findsOneWidget,
        );
        expect(
          _key('share-sync-edit-target-readonly-1'),
          findsOneWidget,
        );
        expect(_key('share-sync-edit-path-field'), findsNothing);
        expect(_key('share-sync-edit-target-netdisk'), findsNothing);
        expect(_key('share-sync-edit-target-local'), findsNothing);
        expect(
          _textOfKey(tester, 'share-sync-edit-targets-readonly-note'),
          contains('多个同步目标'),
        );
        expect(
          _textOfKey(tester, 'share-sync-edit-target-readonly-0'),
          contains('/同步/设计素材'),
        );
        expect(
          _textOfKey(tester, 'share-sync-edit-target-readonly-1'),
          contains('D:/ShareSync/Design'),
        );
        expect(
          _chipSelected(tester, 'share-sync-edit-poll-mode-scheduled'),
          isTrue,
        );
        expect(_key('share-sync-edit-poll-readonly'), findsNothing);
        expect(
          _fieldText(tester, 'share-sync-edit-poll-hour-field'),
          '3',
        );
        expect(
          _fieldText(tester, 'share-sync-edit-poll-minute-field'),
          '30',
        );
        expect(
          _textOfKey(tester, 'share-sync-edit-poll-summary'),
          '轮询：每天 03:30',
        );
        await _enterField(tester, 'share-sync-edit-name-field', '多目标仅改名');
        await _tapKey(tester, 'share-sync-edit-submit');
        expect(repo.updateCalls, 3);
        final ShareSyncSubscriptionPatch third =
            repo.updateHistory.last.patch;
        expect(third.name, '多目标仅改名');
        expect(third.targets, isNull);
        expect(third.pollConfig, isNull);
        expect(third.password, isNull);
        expect(third.clearPassword, isFalse);
        expect(third.conflictStrategy, isNull);
        expect(third.deleteMissing, isNull);
        final ShareSyncSubscription local = repo.subscriptions.firstWhere(
          (ShareSyncSubscription s) => s.id == 'ss-local',
        );
        expect(local.name, '多目标仅改名');
        expect(local.targets, hasLength(2));
        expect(local.targets[0].remotePath, '/同步/设计素材');
        expect(local.targets[1].localPath, 'D:/ShareSync/Design');
        expect(local.pollConfig.mode, ShareSyncPollMode.scheduled);
        expect(local.pollConfig.enabled, isTrue);
        expect(local.pollConfig.scheduleHour, 3);
        expect(local.pollConfig.scheduleMinute, 30);
        expect(local.conflictStrategy, ShareSyncConflictStrategy.overwrite);
        expect(_key('share-sync-runs-section-ss-local'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-subscription-name-ss-local'),
          '多目标仅改名',
        );
        expect(repo.listRunsCalls, runsBefore);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Core failure keeps dialog/inputs inline; cancel sends no extra; link-invalid local subscription can edit local path/password and remains editable',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          latency: Duration.zero,
        );
        await _open(tester, repo);
        await _openEdit(tester, 'ss-anime');
        await _enterField(tester, 'share-sync-edit-name-field', '失败暂存');
        await _enterField(
          tester,
          'share-sync-edit-password-field',
          'temp123',
        );
        repo.updateError = const CoreException(
          code: 'conflict',
          message: '订阅正在同步中，暂时无法修改',
          retryable: true,
        );
        await _tapKey(tester, 'share-sync-edit-submit');
        expect(repo.updateCalls, 1);
        expect(_key('share-sync-edit-dialog'), findsOneWidget);
        expect(_key('share-sync-edit-error'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-edit-error-text'),
          '订阅正在同步中，暂时无法修改',
        );
        expect(
          _fieldText(tester, 'share-sync-edit-name-field'),
          '失败暂存',
        );
        expect(
          _fieldText(tester, 'share-sync-edit-password-field'),
          'temp123',
        );
        expect(_enabled(tester, 'share-sync-edit-submit'), isTrue);
        expect(_enabled(tester, 'share-sync-edit-cancel'), isTrue);
        expect(
          _textOfKey(tester, 'share-sync-subscription-name-ss-anime'),
          '追番合集同步',
        );
        expect(repo.subscriptions.first.name, '追番合集同步');
        expect(repo.subscriptions.first.password, 'ab12');
        await _tapKey(tester, 'share-sync-edit-cancel');
        expect(_key('share-sync-edit-dialog'), findsNothing);
        expect(repo.updateCalls, 1);
        expect(
          _textOfKey(tester, 'share-sync-subscription-name-ss-anime'),
          '追番合集同步',
        );

        // Link-invalid subscription: edit is allowed; warning is shown, no
        // current passcode, local path/password changes send targeted patch.
        repo.updateError = null;
        await _openEdit(tester, 'ss-invalid');
        expect(_key('share-sync-edit-link-warning'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-edit-link-warning-text'),
          contains('分享链接已失效'),
        );
        await _enterField(
          tester,
          'share-sync-edit-name-field',
          '仍可编辑的失效订阅',
        );
        await _enterField(
          tester,
          'share-sync-edit-password-field',
          '  newpwd  ',
        );
        await _enterField(
          tester,
          'share-sync-edit-path-field',
          'D:/ShareSync/Broken2',
        );
        expect(_enabled(tester, 'share-sync-edit-submit'), isTrue);
        await _tapKey(tester, 'share-sync-edit-submit');
        expect(repo.updateCalls, 2);
        final ShareSyncSubscriptionPatch patch =
            repo.updateHistory.last.patch;
        expect(patch.name, '仍可编辑的失效订阅');
        expect(patch.password, 'newpwd');
        expect(patch.clearPassword, isFalse);
        expect(patch.targets, hasLength(1));
        expect(patch.targets!.single.kind, ShareSyncTargetKind.local);
        expect(patch.targets!.single.localPath, 'D:/ShareSync/Broken2');
        expect(patch.pollConfig, isNull);
        expect(patch.shareUrl, isNull);
        final ShareSyncSubscription invalidSub = repo.subscriptions
            .firstWhere((ShareSyncSubscription s) => s.id == 'ss-invalid');
        expect(invalidSub.name, '仍可编辑的失效订阅');
        expect(invalidSub.password, 'newpwd');
        expect(invalidSub.linkInvalid, isTrue);
        expect(invalidSub.targets.single.localPath, 'D:/ShareSync/Broken2');
        expect(
          _textOfKey(tester, 'share-sync-subscription-name-ss-invalid'),
          '仍可编辑的失效订阅',
        );
        expect(
          _key('share-sync-password-badge-ss-invalid'),
          findsOneWidget,
        );
        expect(_enabled(tester, 'share-sync-edit-ss-invalid'), isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'custom interval-enabled subscription validates 600s, sends interval preserving enabled/mode/raw extras and target extras; cron/disabled polls are prefilled editable and untouched poll_config is omitted when only other fields change',
      (tester) async {
        final ShareSyncSubscription custom = _customSub(
          targets: const <ShareSyncTarget>[
            ShareSyncTarget(
              kind: ShareSyncTargetKind.netdisk,
              rawKind: 'netdisk',
              remotePath: '/同步/旧目录',
              saveFsId: 777,
              accountUid: 20002,
              conflictStrategyRaw: 'skip',
              rawMap: <String, dynamic>{'future_target_field': 'keep'},
            ),
          ],
          poll: const ShareSyncPollConfig(
            enabled: true,
            mode: ShareSyncPollMode.interval,
            rawMode: 'interval',
            intervalSecs: 1800,
            rawMap: <String, dynamic>{'future_poll_field': 'keep'},
          ),
        );
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          latency: Duration.zero,
          initialSubscriptions: <ShareSyncSubscription>[
            custom,
            _customSub(
              id: 'sub-cron',
              name: 'Cron 订阅',
              poll: const ShareSyncPollConfig(
                enabled: true,
                mode: ShareSyncPollMode.cron,
                rawMode: 'cron',
                intervalSecs: 1800,
                cronExpr: '*/10 * * * *',
              ),
            ),
            _customSub(
              id: 'sub-disabled-poll',
              name: '关闭轮询订阅',
              poll: const ShareSyncPollConfig(
                enabled: false,
                mode: ShareSyncPollMode.interval,
                rawMode: 'interval',
                intervalSecs: 1800,
              ),
            ),
          ],
        );
        await _open(tester, repo);

        await _openEdit(tester, 'sub-custom');
        expect(
          _fieldText(tester, 'share-sync-edit-poll-interval-field'),
          '1800',
        );
        await _enterField(
          tester,
          'share-sync-edit-poll-interval-field',
          '599',
        );
        expect(
          _fieldError(tester, 'share-sync-edit-poll-interval-field'),
          isNotNull,
        );
        expect(_enabled(tester, 'share-sync-edit-submit'), isFalse);
        await _enterField(
          tester,
          'share-sync-edit-poll-interval-field',
          '900',
        );
        await _enterField(
          tester,
          'share-sync-edit-path-field',
          '/同步/新目录',
        );
        expect(
          _fieldError(tester, 'share-sync-edit-poll-interval-field'),
          isNull,
        );
        expect(_enabled(tester, 'share-sync-edit-submit'), isTrue);
        await _tapKey(tester, 'share-sync-edit-submit');
        expect(repo.updateCalls, 1);
        final ShareSyncSubscriptionPatch patch =
            repo.updateHistory.single.patch;
        expect(patch.name, isNull);
        expect(patch.password, isNull);
        expect(patch.conflictStrategy, isNull);
        expect(patch.deleteMissing, isNull);
        expect(patch.pollConfig, isNotNull);
        expect(patch.pollConfig!.enabled, isTrue);
        expect(patch.pollConfig!.mode, ShareSyncPollMode.interval);
        expect(patch.pollConfig!.rawMode, 'interval');
        expect(patch.pollConfig!.rawMap['future_poll_field'], 'keep');
        expect(patch.pollConfig!.intervalSecs, 900);
        expect(patch.targets, hasLength(1));
        final ShareSyncTarget target = patch.targets!.single;
        expect(target.remotePath, '/同步/新目录');
        expect(target.saveFsId, 0);
        expect(target.accountUid, 20002);
        expect(target.conflictStrategyRaw, 'skip');
        expect(target.rawMap['future_target_field'], 'keep');
        final ShareSyncSubscription updated = repo.subscriptions.firstWhere(
          (ShareSyncSubscription s) => s.id == 'sub-custom',
        );
        expect(updated.pollConfig.intervalSecs, 900);
        expect(updated.pollConfig.enabled, isTrue);
        expect(updated.pollConfig.mode, ShareSyncPollMode.interval);
        expect(updated.targets.single.remotePath, '/同步/新目录');
        expect(updated.targets.single.rawMap['future_target_field'], 'keep');

        // Cron poll: prefilled editable cron field (no interval field); a
        // name-only save omits poll_config and preserves the original poll.
        await _openEdit(tester, 'sub-cron');
        expect(_key('share-sync-edit-poll-interval-field'), findsNothing);
        expect(_key('share-sync-edit-poll-readonly'), findsNothing);
        expect(
          _chipSelected(tester, 'share-sync-edit-poll-mode-cron'),
          isTrue,
        );
        expect(
          _fieldText(tester, 'share-sync-edit-poll-cron-field'),
          '*/10 * * * *',
        );
        expect(
          _textOfKey(tester, 'share-sync-edit-poll-summary'),
          '轮询：Cron */10 * * * *',
        );
        await _enterField(tester, 'share-sync-edit-name-field', 'Cron 改名');
        await _tapKey(tester, 'share-sync-edit-submit');
        expect(repo.updateCalls, 2);
        final ShareSyncSubscriptionPatch cronPatch =
            repo.updateHistory.last.patch;
        expect(cronPatch.name, 'Cron 改名');
        expect(cronPatch.pollConfig, isNull);
        expect(cronPatch.targets, isNull);
        final ShareSyncSubscription cron = repo.subscriptions.firstWhere(
          (ShareSyncSubscription s) => s.id == 'sub-cron',
        );
        expect(cron.pollConfig.mode, ShareSyncPollMode.cron);
        expect(cron.pollConfig.cronExpr, '*/10 * * * *');
        expect(cron.pollConfig.enabled, isTrue);

        await _openEdit(tester, 'sub-disabled-poll');
        expect(_key('share-sync-edit-poll-interval-field'), findsNothing);
        expect(_key('share-sync-edit-poll-readonly'), findsNothing);
        expect(
          _chipSelected(tester, 'share-sync-edit-poll-mode-disabled'),
          isTrue,
        );
        expect(_key('share-sync-edit-poll-disabled-note'), findsOneWidget);
        expect(
          _textOfKey(tester, 'share-sync-edit-poll-summary'),
          '轮询：已关闭',
        );
        await _enterField(
          tester,
          'share-sync-edit-name-field',
          '关闭轮询改名',
        );
        await _tapKey(tester, 'share-sync-edit-submit');
        expect(repo.updateCalls, 3);
        final ShareSyncSubscription disabledPoll = repo.subscriptions
            .firstWhere(
              (ShareSyncSubscription s) => s.id == 'sub-disabled-poll',
            );
        expect(disabledPoll.pollConfig.enabled, isFalse);
        expect(disabledPoll.pollConfig.mode, ShareSyncPollMode.interval);
        expect(repo.updateHistory.last.patch.pollConfig, isNull);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'phone 400x860: edit entry and scrollable single/multi-target dialogs fit without overflow; cancel and save work',
      (tester) async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          latency: Duration.zero,
        );
        await _open(tester, repo, size: const Size(400, 860));
        await _scrollTo(tester, 'share-sync-edit-ss-anime');
        expect(tester.takeException(), isNull);
        await _openEdit(tester, 'ss-anime');
        expect(tester.takeException(), isNull);
        await _enterField(tester, 'share-sync-edit-name-field', '手机订阅');
        await _tapKey(tester, 'share-sync-edit-submit');
        expect(tester.takeException(), isNull);
        expect(repo.updateCalls, 1);
        expect(repo.subscriptions.first.name, '手机订阅');
        await _scrollTo(tester, 'share-sync-subscription-name-ss-anime');
        expect(
          _textOfKey(tester, 'share-sync-subscription-name-ss-anime'),
          '手机订阅',
        );

        await _openEdit(tester, 'ss-local');
        expect(tester.takeException(), isNull);
        expect(_key('share-sync-edit-targets-readonly'), findsOneWidget);
        await _scrollTo(tester, 'share-sync-edit-cancel');
        await _tapKey(tester, 'share-sync-edit-cancel');
        expect(_key('share-sync-edit-dialog'), findsNothing);
        expect(repo.updateCalls, 1);
        expect(tester.takeException(), isNull);
      },
    );
  });
}

/// Scrolls a key inside the currently open dialog into view; used for tall
/// dialogs on small screens without relying on the main list scrollable.
Future<void> _scrolToDialogKey(WidgetTester tester, String key) async {
  final Finder finder = _key(key);
  await tester.ensureVisible(finder);
  await tester.pump();
}
