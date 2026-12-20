import 'dart:async';
import 'dart:convert';

import 'package:baidupcs_app/data/fake_share_sync_repository.dart';
import 'package:baidupcs_app/data/ffi/ffi_share_sync_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _subMap({
  String id = 'sub-1',
  String name = '服务器订阅',
  Map<String, dynamic>? pollConfig,
}) => <String, dynamic>{
  'id': id,
  'owner_uid': 10001,
  'name': name,
  'share_url': 'https://pan.baidu.com/s/1roundtrip',
  'targets': <Map<String, dynamic>>[
    <String, dynamic>{'kind': 'netdisk', 'remote_path': '/同步/新目录'},
  ],
  'conflict_strategy': 'versioned',
  'delete_missing': false,
  'poll_config': pollConfig ??
      <String, dynamic>{
        'enabled': true,
        'mode': 'interval',
        'interval_secs': 1800,
      },
};

ShareSyncTarget _target() => const ShareSyncTarget(
  kind: ShareSyncTargetKind.netdisk,
  rawKind: 'netdisk',
  remotePath: '/同步/新目录',
);

ShareSyncSubscription _customSub({
  String id = 'sub-custom',
  String name = '自定义订阅',
  List<String> includePaths = const <String>['/初始'],
  List<String> includePatterns = const <String>['*.mp4'],
  List<String> includeRegexPatterns = const <String>[r'^/剧集/.*$'],
  List<String> excludePatterns = const <String>['*.tmp'],
  List<String> excludeRegexPatterns = const <String>[r'^/广告/.*$'],
  List<String> excludePaths = const <String>['/临时'],
  ShareSyncPollConfig poll = const ShareSyncPollConfig(
    enabled: true,
    mode: ShareSyncPollMode.interval,
    rawMode: 'interval',
    intervalSecs: 1800,
    rawMap: <String, dynamic>{'future_poll_field': 'keep'},
  ),
}) {
  return ShareSyncSubscription(
    id: id,
    ownerUid: 10001,
    name: name,
    shareUrl: 'https://pan.baidu.com/s/1customAdvanced',
    password: 'oldpass',
    includePaths: includePaths,
    includePatterns: includePatterns,
    includeRegexPatterns: includeRegexPatterns,
    excludePatterns: excludePatterns,
    excludeRegexPatterns: excludeRegexPatterns,
    excludePaths: excludePaths,
    targets: <ShareSyncTarget>[_target()],
    conflictStrategy: ShareSyncConflictStrategy.versioned,
    rawConflictStrategy: 'versioned',
    deleteMissing: false,
    pollConfig: poll,
    enabled: true,
    createdAt: DateTime.utc(2026, 12, 14, 8),
    updatedAt: DateTime.utc(2026, 12, 17, 22, 30),
    rawMap: const <String, dynamic>{
      'id': 'sub-custom',
      'future_top_field': 'keep-top',
    },
  );
}

void main() {
  group('ShareSyncSubscriptionPatch filter serialization', () {
    test(
      'new patch list fields mark patch non-empty; FFI update sends only explicit fields with exact wire names and preserves order; null omitted, [] sent as explicit clear',
      () async {
        final List<String> payloadJsons = <String>[];
        final FfiShareSyncRepository repo = FfiShareSyncRepository(
          api: FfiShareSyncApi(
            updateSubscription:
                ({required String id, required String requestJson}) async {
                  payloadJsons.add(requestJson);
                  return jsonEncode(_subMap(id: 'sub-1'));
                },
          ),
        );
        // Each new field alone makes the patch non-empty.
        const List<ShareSyncSubscriptionPatch> singleFieldPatches =
            <ShareSyncSubscriptionPatch>[
              ShareSyncSubscriptionPatch(includePaths: <String>['/A']),
              ShareSyncSubscriptionPatch(includePatterns: <String>['*.mp4']),
              ShareSyncSubscriptionPatch(
                includeRegexPatterns: <String>[r'^/剧集/.*$'],
              ),
              ShareSyncSubscriptionPatch(excludePatterns: <String>['*.tmp']),
              ShareSyncSubscriptionPatch(
                excludeRegexPatterns: <String>[r'^/广告/.*$'],
              ),
              ShareSyncSubscriptionPatch(excludePaths: <String>['/临时']),
              ShareSyncSubscriptionPatch(includePaths: <String>[]),
            ];
        for (final ShareSyncSubscriptionPatch patch in singleFieldPatches) {
          expect(patch.isEmpty, isFalse);
        }

        await repo.updateSubscription(
          ' sub-1 ',
          const ShareSyncSubscriptionPatch(
            name: '  改名  ',
            includePaths: <String>['/A', '/B'],
            includePatterns: <String>['*.mp4', '/剧集/*'],
            includeRegexPatterns: <String>[r'^/剧集/.*\.mp4$'],
            excludePatterns: <String>['*.tmp', '/广告/*'],
            excludeRegexPatterns: <String>[r'^/广告/.*$', r'^/临时/.*\.bak$'],
            excludePaths: <String>['/临时', '/广告/banner.png'],
          ),
        );
        expect(payloadJsons, hasLength(1));
        final Map<String, dynamic> payload =
            jsonDecode(payloadJsons.single) as Map<String, dynamic>;
        expect(payload, <String, dynamic>{
          'name': '改名',
          'include_paths': <String>['/A', '/B'],
          'include_patterns': <String>['*.mp4', '/剧集/*'],
          'include_regex_patterns': <String>[r'^/剧集/.*\.mp4$'],
          'exclude_patterns': <String>['*.tmp', '/广告/*'],
          'exclude_regex_patterns': <String>[r'^/广告/.*$', r'^/临时/.*\.bak$'],
          'exclude_paths': <String>['/临时', '/广告/banner.png'],
        });
        expect(payload.containsKey('poll_config'), isFalse);
        expect(payload.containsKey('targets'), isFalse);
        expect(payload.containsKey('password'), isFalse);
        expect(payloadJsons.single, isNot(contains('oldpass')));

        // Explicit empty lists serialize as [] for clearing selected fields;
        // fields left null stay absent.
        await repo.updateSubscription(
          'sub-1',
          const ShareSyncSubscriptionPatch(
            includePatterns: <String>[],
            excludeRegexPatterns: <String>[],
            excludePaths: <String>[],
          ),
        );
        final Map<String, dynamic> clearPayload =
            jsonDecode(payloadJsons.last) as Map<String, dynamic>;
        expect(clearPayload, <String, dynamic>{
          'include_patterns': <String>[],
          'exclude_regex_patterns': <String>[],
          'exclude_paths': <String>[],
        });
        expect(clearPayload.keys, hasLength(3));

        await repo.updateSubscription(
          'sub-1',
          const ShareSyncSubscriptionPatch(
            includePaths: <String>[],
            includePatterns: <String>[],
            includeRegexPatterns: <String>[],
            excludePatterns: <String>[],
            excludeRegexPatterns: <String>[],
            excludePaths: <String>[],
          ),
        );
        final Map<String, dynamic> allClear =
            jsonDecode(payloadJsons.last) as Map<String, dynamic>;
        expect(allClear, <String, dynamic>{
          'include_paths': <String>[],
          'include_patterns': <String>[],
          'include_regex_patterns': <String>[],
          'exclude_patterns': <String>[],
          'exclude_regex_patterns': <String>[],
          'exclude_paths': <String>[],
        });
      },
    );
  });

  group('ShareSync create/update poll_config JSON shapes', () {
    test(
      'FFI create sends four complete poll_config modes (known fields overridden, unknown raw extras retained) and omits empty filter lists',
      () async {
        final List<Map<String, dynamic>> requests = <Map<String, dynamic>>[];
        final FfiShareSyncRepository repo = FfiShareSyncRepository(
          api: FfiShareSyncApi(
            createSubscription: ({required String requestJson}) async {
              requests.add(jsonDecode(requestJson) as Map<String, dynamic>);
              return jsonEncode(_subMap());
            },
          ),
        );
        Future<void> createWith(ShareSyncPollConfig config) async {
          await repo.createSubscription(
            name: ' 新订阅 ',
            shareUrl: ' https://pan.baidu.com/s/1fullPoll ',
            target: _target(),
            conflictStrategy: ShareSyncConflictStrategy.versioned,
            deleteMissing: false,
            pollConfig: config,
          );
        }

        await createWith(
          const ShareSyncPollConfig(
            enabled: true,
            mode: ShareSyncPollMode.interval,
            rawMode: 'interval',
            intervalSecs: 900,
            rawMap: <String, dynamic>{
              'future_poll_field': 'keep',
              'mode': 'raw-mode-must-not-win',
              'interval_secs': 1,
            },
          ),
        );
        await createWith(
          const ShareSyncPollConfig(
            enabled: true,
            mode: ShareSyncPollMode.scheduled,
            rawMode: 'scheduled',
            intervalSecs: 1800,
            scheduleHour: 4,
            scheduleMinute: 45,
            rawMap: <String, dynamic>{'future_poll_field': 'keep'},
          ),
        );
        await createWith(
          const ShareSyncPollConfig(
            enabled: true,
            mode: ShareSyncPollMode.cron,
            rawMode: 'cron',
            intervalSecs: 1200,
            cronExpr: '  */10 * * * *  ',
            rawMap: <String, dynamic>{'future_poll_field': 'keep'},
          ),
        );
        await createWith(
          const ShareSyncPollConfig(
            enabled: false,
            mode: ShareSyncPollMode.disabled,
            rawMode: 'disabled',
            intervalSecs: 1800,
            rawMap: <String, dynamic>{'future_poll_field': 'keep'},
          ),
        );
        expect(requests, hasLength(4));
        expect(requests[0]['poll_config'], <String, dynamic>{
          'future_poll_field': 'keep',
          'enabled': true,
          'mode': 'interval',
          'interval_secs': 900,
        });
        expect(requests[1]['poll_config'], <String, dynamic>{
          'future_poll_field': 'keep',
          'enabled': true,
          'mode': 'scheduled',
          'interval_secs': 1800,
          'schedule_hour': 4,
          'schedule_minute': 45,
        });
        expect(requests[2]['poll_config'], <String, dynamic>{
          'future_poll_field': 'keep',
          'enabled': true,
          'mode': 'cron',
          'interval_secs': 1200,
          'cron_expr': '*/10 * * * *',
        });
        expect(requests[3]['poll_config'], <String, dynamic>{
          'future_poll_field': 'keep',
          'enabled': false,
          'mode': 'disabled',
          'interval_secs': 1800,
        });
        for (final Map<String, dynamic> request in requests) {
          expect(request['name'], '新订阅');
          expect(request['share_url'], 'https://pan.baidu.com/s/1fullPoll');
          for (final String key in <String>[
            'include_paths',
            'include_patterns',
            'include_regex_patterns',
            'exclude_patterns',
            'exclude_regex_patterns',
            'exclude_paths',
          ]) {
            expect(request.containsKey(key), isFalse, reason: key);
          }
        }

        await repo.createSubscription(
          name: '带过滤',
          shareUrl: 'https://pan.baidu.com/s/1fullFilters',
          target: _target(),
          conflictStrategy: ShareSyncConflictStrategy.versioned,
          deleteMissing: false,
          pollConfig: const ShareSyncPollConfig(
            enabled: true,
            mode: ShareSyncPollMode.interval,
            rawMode: 'interval',
            intervalSecs: 1800,
          ),
          includePaths: const <String>['/包含路径'],
          includePatterns: const <String>['*.mp4'],
          includeRegexPatterns: const <String>[r'^/剧集/.*$'],
          excludePatterns: const <String>['*.tmp'],
          excludeRegexPatterns: const <String>[r'^/广告/.*$'],
          excludePaths: const <String>['/临时'],
        );
        final Map<String, dynamic> filterRequest = requests.last;
        expect(filterRequest['include_paths'], <String>['/包含路径']);
        expect(filterRequest['include_patterns'], <String>['*.mp4']);
        expect(
          filterRequest['include_regex_patterns'],
          <String>[r'^/剧集/.*$'],
        );
        expect(filterRequest['exclude_patterns'], <String>['*.tmp']);
        expect(
          filterRequest['exclude_regex_patterns'],
          <String>[r'^/广告/.*$'],
        );
        expect(filterRequest['exclude_paths'], <String>['/临时']);

        // Empty lists on create are omitted (Core default) rather than sent.
        await repo.createSubscription(
          name: '空过滤',
          shareUrl: 'https://pan.baidu.com/s/1emptyFilters',
          target: _target(),
          conflictStrategy: ShareSyncConflictStrategy.versioned,
          deleteMissing: false,
          includePaths: const <String>[],
          includePatterns: const <String>[],
          includeRegexPatterns: const <String>[],
          excludePatterns: const <String>[],
          excludeRegexPatterns: const <String>[],
          excludePaths: const <String>[],
        );
        expect(requests.last.keys.toSet(), <String>{
          'name',
          'share_url',
          'targets',
          'conflict_strategy',
          'delete_missing',
        });
      },
    );

    test(
      'FFI update sends full poll_config with unknown extras on mode change; local guards reject invalid interval/schedule/cron before FFI',
      () async {
        final List<Map<String, dynamic>> requests = <Map<String, dynamic>>[];
        final FfiShareSyncRepository repo = FfiShareSyncRepository(
          api: FfiShareSyncApi(
            createSubscription: ({required String requestJson}) async {
              requests.add(jsonDecode(requestJson) as Map<String, dynamic>);
              return jsonEncode(_subMap());
            },
            updateSubscription:
                ({required String id, required String requestJson}) async {
                  requests.add(jsonDecode(requestJson) as Map<String, dynamic>);
                  return jsonEncode(_subMap());
                },
          ),
        );
        await repo.updateSubscription(
          'sub-1',
          const ShareSyncSubscriptionPatch(
            pollConfig: ShareSyncPollConfig(
              enabled: true,
              mode: ShareSyncPollMode.cron,
              rawMode: 'cron',
              intervalSecs: 1800,
              cronExpr: ' */15 * * * * ',
              rawMap: <String, dynamic>{
                'future_poll_field': 'keep',
                'cron_expr': 'attacker',
                'mode': 'scheduled',
              },
            ),
          ),
        );
        expect(requests.single, <String, dynamic>{
          'poll_config': <String, dynamic>{
            'future_poll_field': 'keep',
            'enabled': true,
            'mode': 'cron',
            'interval_secs': 1800,
            'cron_expr': '*/15 * * * *',
          },
        });

        await repo.updateSubscription(
          'sub-1',
          const ShareSyncSubscriptionPatch(
            pollConfig: ShareSyncPollConfig(
              enabled: true,
              mode: ShareSyncPollMode.scheduled,
              rawMode: 'scheduled',
              intervalSecs: 2400,
              scheduleHour: 3,
              scheduleMinute: 30,
              rawMap: <String, dynamic>{'future_poll_field': 'keep'},
            ),
          ),
        );
        expect((requests.last['poll_config'] as Map<String, dynamic>), <String, dynamic>{
          'future_poll_field': 'keep',
          'enabled': true,
          'mode': 'scheduled',
          'interval_secs': 2400,
          'schedule_hour': 3,
          'schedule_minute': 30,
        });

        final int callsBeforeInvalid = requests.length;
        Future<ShareSyncPollConfig> pollWith(
          ShareSyncPollConfig config,
        ) async => config;
        final List<ShareSyncPollConfig> invalidConfigs = <ShareSyncPollConfig>[
          await pollWith(
            const ShareSyncPollConfig(
              enabled: true,
              mode: ShareSyncPollMode.interval,
              rawMode: 'interval',
              intervalSecs: 599,
            ),
          ),
          await pollWith(
            const ShareSyncPollConfig(
              enabled: true,
              mode: ShareSyncPollMode.scheduled,
              rawMode: 'scheduled',
              intervalSecs: 1800,
              scheduleHour: 24,
              scheduleMinute: 0,
            ),
          ),
          await pollWith(
            const ShareSyncPollConfig(
              enabled: true,
              mode: ShareSyncPollMode.scheduled,
              rawMode: 'scheduled',
              intervalSecs: 1800,
              scheduleHour: 23,
              scheduleMinute: 60,
            ),
          ),
          await pollWith(
            const ShareSyncPollConfig(
              enabled: true,
              mode: ShareSyncPollMode.cron,
              rawMode: 'cron',
              intervalSecs: 1800,
              cronExpr: '   ',
            ),
          ),
        ];
        for (final ShareSyncPollConfig invalid in invalidConfigs) {
          await expectLater(
            repo.updateSubscription(
              'sub-1',
              ShareSyncSubscriptionPatch(pollConfig: invalid),
            ),
            throwsA(
              isA<CoreException>()
                  .having((CoreException e) => e.code, 'code', 'invalid_argument')
                  .having((CoreException e) => e.retryable, 'retryable', false),
            ),
          );
          await expectLater(
            repo.createSubscription(
              name: 'bad',
              shareUrl: 'https://pan.baidu.com/s/1badPoll',
              target: _target(),
              conflictStrategy: ShareSyncConflictStrategy.versioned,
              deleteMissing: false,
              pollConfig: invalid,
            ),
            throwsA(
              isA<CoreException>().having(
                (CoreException e) => e.code,
                'code',
                'invalid_argument',
              ),
            ),
          );
        }
        expect(requests.length, callsBeforeInvalid);
      },
    );
  });

  group('FakeShareSyncRepository advanced create/update/preview', () {
    test(
      'Fake create records and applies poll_config + six filter lists; update applies/clears filters, rotates poll with raw extras, preserves unknown raw top-level fields and validates poll fields',
      () async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          seedDemo: false,
          latency: Duration.zero,
          initialSubscriptions: <ShareSyncSubscription>[_customSub()],
        );
        final ShareSyncSubscription created = await repo.createSubscription(
          name: '  新订阅  ',
          shareUrl: '  https://pan.baidu.com/s/1fakeAdvanced  ',
          password: ' 1234 ',
          target: _target(),
          conflictStrategy: ShareSyncConflictStrategy.skip,
          deleteMissing: true,
          pollConfig: const ShareSyncPollConfig(
            enabled: true,
            mode: ShareSyncPollMode.scheduled,
            rawMode: 'scheduled',
            intervalSecs: 1800,
            scheduleHour: 6,
            scheduleMinute: 5,
            rawMap: <String, dynamic>{'future_poll_field': 'keep-create'},
          ),
          includePaths: const <String>['/A'],
          includePatterns: const <String>['*.mp4'],
          includeRegexPatterns: const <String>[r'^/剧/.*$'],
          excludePatterns: const <String>['*.tmp'],
          excludeRegexPatterns: const <String>[r'^/广告/.*$'],
          excludePaths: const <String>['/临时'],
        );
        expect(repo.createCalls, 1);
        final FakeCreateShareSyncCall call = repo.createHistory.single;
        expect(call.name, '  新订阅  ');
        expect(call.pollConfig?.mode, ShareSyncPollMode.scheduled);
        expect(call.pollConfig?.scheduleHour, 6);
        expect(call.pollConfig?.scheduleMinute, 5);
        expect(call.includePaths, <String>['/A']);
        expect(call.includePatterns, <String>['*.mp4']);
        expect(call.includeRegexPatterns, <String>[r'^/剧/.*$']);
        expect(call.excludePatterns, <String>['*.tmp']);
        expect(call.excludeRegexPatterns, <String>[r'^/广告/.*$']);
        expect(call.excludePaths, <String>['/临时']);
        expect(created.includePaths, <String>['/A']);
        expect(created.includePatterns, <String>['*.mp4']);
        expect(created.includeRegexPatterns, <String>[r'^/剧/.*$']);
        expect(created.excludePatterns, <String>['*.tmp']);
        expect(created.excludeRegexPatterns, <String>[r'^/广告/.*$']);
        expect(created.excludePaths, <String>['/临时']);
        expect(created.includeRuleCount, 3);
        expect(created.excludeRuleCount, 3);
        expect(created.pollConfig.mode, ShareSyncPollMode.scheduled);
        expect(created.pollConfig.enabled, isTrue);
        expect(created.pollConfig.scheduleHour, 6);
        expect(created.pollConfig.scheduleMinute, 5);
        expect(created.pollConfig.rawMap['future_poll_field'], 'keep-create');

        // Legacy interval-only API still works and defaults filters to empty.
        final ShareSyncSubscription legacy = await repo.createSubscription(
          name: '旧接口',
          shareUrl: 'https://pan.baidu.com/s/1legacy',
          target: _target(),
          conflictStrategy: ShareSyncConflictStrategy.versioned,
          deleteMissing: false,
          pollIntervalSecs: 900,
        );
        expect(legacy.pollConfig.mode, ShareSyncPollMode.interval);
        expect(legacy.pollConfig.intervalSecs, 900);
        expect(legacy.includePaths, isEmpty);
        expect(legacy.excludePatterns, isEmpty);
        expect(repo.createHistory.last.includePatterns, isNull);

        // Edit: only changed list fields are applied, untouched ones preserved.
        ShareSyncSubscription updated = await repo.updateSubscription(
          'sub-custom',
          const ShareSyncSubscriptionPatch(
            includePatterns: <String>['*.mp4', '/剧集/*'],
            excludePaths: <String>[],
          ),
        );
        expect(updated.includePatterns, <String>['*.mp4', '/剧集/*']);
        expect(updated.excludePaths, isEmpty);
        expect(updated.includePaths, <String>['/初始']);
        expect(updated.excludePatterns, <String>['*.tmp']);
        expect(updated.excludeRegexPatterns, <String>[r'^/广告/.*$']);
        expect(updated.includeRegexPatterns, <String>[r'^/剧集/.*$']);
        expect(updated.rawMap['future_top_field'], 'keep-top');
        expect(updated.pollConfig.rawMap['future_poll_field'], 'keep');
        expect(repo.updateHistory.last.patch.includePatterns, hasLength(2));
        expect(repo.updateHistory.last.patch.excludePaths, isEmpty);
        expect(repo.updateHistory.last.patch.pollConfig, isNull);

        // Clear remaining lists explicitly.
        updated = await repo.updateSubscription(
          'sub-custom',
          const ShareSyncSubscriptionPatch(
            includePaths: <String>[],
            includePatterns: <String>[],
            includeRegexPatterns: <String>[],
            excludePatterns: <String>[],
            excludeRegexPatterns: <String>[],
          ),
        );
        expect(updated.includePaths, isEmpty);
        expect(updated.includePatterns, isEmpty);
        expect(updated.includeRegexPatterns, isEmpty);
        expect(updated.excludePatterns, isEmpty);
        expect(updated.excludeRegexPatterns, isEmpty);
        expect(updated.excludePaths, isEmpty);
        expect(updated.includeRuleCount, 0);
        expect(updated.excludeRuleCount, 0);
        expect(updated.rawMap['future_top_field'], 'keep-top');

        // Switching poll mode applies complete config and keeps unknown extras.
        updated = await repo.updateSubscription(
          'sub-custom',
          const ShareSyncSubscriptionPatch(
            pollConfig: ShareSyncPollConfig(
              enabled: false,
              mode: ShareSyncPollMode.disabled,
              rawMode: 'disabled',
              intervalSecs: 3600,
              rawMap: <String, dynamic>{'future_poll_field': 'keep-new'},
            ),
          ),
        );
        expect(updated.pollConfig.enabled, isFalse);
        expect(updated.pollConfig.mode, ShareSyncPollMode.disabled);
        expect(updated.pollConfig.rawMode, 'disabled');
        expect(updated.pollConfig.intervalSecs, 3600);
        expect(updated.pollConfig.scheduleHour, isNull);
        expect(updated.pollConfig.cronExpr, isNull);
        expect(updated.pollConfig.rawMap['future_poll_field'], 'keep-new');
        expect(updated.rawMap['future_top_field'], 'keep-top');

        // Invalid poll config fails without mutation.
        final ShareSyncSubscription beforeInvalid = updated;
        await expectLater(
          repo.updateSubscription(
            'sub-custom',
            const ShareSyncSubscriptionPatch(
              pollConfig: ShareSyncPollConfig(
                enabled: true,
                mode: ShareSyncPollMode.interval,
                rawMode: 'interval',
                intervalSecs: 300,
              ),
            ),
          ),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'invalid_argument')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  contains('600'),
                ),
          ),
        );
        final ShareSyncSubscription afterInvalid = repo.subscriptions
            .firstWhere((ShareSyncSubscription s) => s.id == 'sub-custom');
        expect(afterInvalid.pollConfig.intervalSecs, beforeInvalid.pollConfig.intervalSecs);
        expect(afterInvalid.pollConfig.rawMap['future_poll_field'], 'keep-new');
      },
    );

    test(
      'Fake previewCron records trimmed expr/count, supports FIFO scripted responses, honest invalid/frequency responses, gate, override and error passthrough',
      () async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          latency: Duration.zero,
        );
        const ShareSyncCronPreview valid = ShareSyncCronPreview(
          valid: true,
          description: '每 15 分钟',
          nextRuns: <String>[
            '2026-12-19 04:00',
            '2026-12-19 04:15',
            '2026-12-19 04:30',
          ],
          utcOffsetMinutes: 480,
        );
        const ShareSyncCronPreview invalid = ShareSyncCronPreview(
          valid: false,
          description: '每分钟',
          error: '触发过于频繁：相邻两次执行至少需要 10 分钟（600 秒）',
          nextRuns: <String>['2026-12-19 04:01'],
          utcOffsetMinutes: 480,
        );
        repo.cronPreviewResults.addAll(<ShareSyncCronPreview>[valid, invalid]);

        final Completer<void> gate = Completer<void>();
        repo.previewCronGate = gate;
        final Future<ShareSyncCronPreview> pending = repo.previewCron(
          '  */15 * * * *  ',
          count: 3,
        );
        await Future<void>.delayed(Duration.zero);
        expect(repo.previewCronCalls, 1);
        expect(repo.previewCronHistory.single.expr, '  */15 * * * *  ');
        expect(repo.previewCronHistory.single.count, 3);
        bool completed = false;
        unawaited(pending.then((_) => completed = true));
        await Future<void>.delayed(Duration.zero);
        expect(completed, isFalse);
        gate.complete();
        final ShareSyncCronPreview first = await pending;
        expect(first.valid, isTrue);
        expect(first.description, '每 15 分钟');
        expect(first.nextRuns, hasLength(3));
        expect(first.utcOffsetMinutes, 480);
        repo.previewCronGate = null;

        final ShareSyncCronPreview second = await repo.previewCron(
          '* * * * *',
          count: 3,
        );
        expect(second.valid, isFalse);
        expect(second.error, invalid.error);
        expect(second.description, '每分钟');
        expect(repo.previewCronCalls, 2);
        expect(repo.previewCronHistory.last.expr, '* * * * *');
        expect(repo.previewCronHistory.last.count, 3);
        expect(repo.cronPreviewResults, isEmpty);

        final ShareSyncCronPreview builtInValid = await repo.previewCron(
          '*/10 * * * *',
          count: 3,
        );
        expect(builtInValid.valid, isTrue);
        expect(builtInValid.description, '每 10 分钟');
        expect(builtInValid.nextRuns, hasLength(3));

        final ShareSyncCronPreview builtInTooFrequent = await repo.previewCron(
          '* * * * *',
          count: 3,
        );
        expect(builtInTooFrequent.valid, isFalse);
        expect(builtInTooFrequent.error, contains('10 分钟'));
        expect(builtInTooFrequent.error, contains('600'));
        expect(builtInTooFrequent.nextRuns, isEmpty);

        final ShareSyncCronPreview empty = await repo.previewCron('   ');
        expect(empty.valid, isFalse);
        expect(empty.error, isNotEmpty);

        repo.cronPreviewOverride = const ShareSyncCronPreview(
          valid: true,
          description: 'override',
          nextRuns: <String>['custom-run'],
        );
        expect((await repo.previewCron('anything')).description, 'override');

        repo.cronPreviewResults.add(valid);
        expect((await repo.previewCron('queued-first')).description, '每 15 分钟');
        expect((await repo.previewCron('fallback-override')).description, 'override');

        repo.previewCronError = const CoreException(
          code: 'internal',
          message: 'cron 预览失败',
          retryable: true,
        );
        await expectLater(
          repo.previewCron('*/10 * * * *', count: 3),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'internal')
                .having((CoreException e) => e.message, 'message', 'cron 预览失败')
                .having((CoreException e) => e.retryable, 'retryable', true),
          ),
        );
      },
    );
  });
}
