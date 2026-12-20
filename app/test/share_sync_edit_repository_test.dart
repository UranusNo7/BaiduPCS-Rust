import 'dart:async';
import 'dart:convert';

import 'package:baidupcs_app/data/fake_share_sync_repository.dart';
import 'package:baidupcs_app/data/ffi/ffi_share_sync_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _subJson({
  String id = 'sub-1',
  String name = '测试订阅',
  String shareUrl = 'https://pan.baidu.com/s/1editRepo',
  Object? password = 'oldpass',
  List<Map<String, dynamic>>? targets,
  Object? pollConfig,
  String conflict = 'versioned',
  bool deleteMissing = true,
}) {
  return <String, dynamic>{
    'id': id,
    'owner_uid': 10001,
    'name': name,
    'share_url': shareUrl,
    'password': password,
    'targets':
        targets ??
        <Map<String, dynamic>>[
          <String, dynamic>{'kind': 'netdisk', 'remote_path': '/同步/目录'},
        ],
    'conflict_strategy': conflict,
    'delete_missing': deleteMissing,
    'poll_config':
        pollConfig ??
        <String, dynamic>{
          'enabled': true,
          'mode': 'interval',
          'interval_secs': 1800,
          'schedule_hour': null,
          'schedule_minute': null,
          'cron_expr': null,
        },
    'enabled': true,
    'created_at': '2026-12-14T08:00:00Z',
    'updated_at': '2026-12-17T22:30:00Z',
    'unknown_future_top_field': <String, dynamic>{'keep': true},
  };
}

void main() {
  group('ShareSync updateSubscription patch serialization (edit dialog support)', () {
    test('single netdisk target edit preserves known extras and unknown target fields; changed path clears stale save_fs_id', () async {
      final List<Map<String, dynamic>> payloads = <Map<String, dynamic>>[];
      final FfiShareSyncRepository repo = FfiShareSyncRepository(
        api: FfiShareSyncApi(
          updateSubscription:
              ({required String id, required String requestJson}) async {
                payloads.add(jsonDecode(requestJson) as Map<String, dynamic>);
                return jsonEncode(_subJson(id: id));
              },
        ),
      );
      final ShareSyncSubscription parsed = parseShareSyncSubscriptionJson(
        jsonEncode(
          _subJson(
            targets: <Map<String, dynamic>>[
              <String, dynamic>{
                'kind': 'netdisk',
                'remote_path': '/同步/旧目录',
                'save_fs_id': 987654,
                'account_uid': 20002,
                'conflict_strategy': 'skip',
                'target_future_field': '保留',
              },
            ],
            pollConfig: <String, dynamic>{
              'enabled': true,
              'mode': 'interval',
              'interval_secs': 1800,
              'future_poll_field': '保留',
            },
          ),
        ),
      );
      final ShareSyncTarget original = parsed.targets.single;
      expect(original.accountUid, 20002);
      expect(original.conflictStrategyRaw, 'skip');
      expect(original.rawMap['target_future_field'], '保留');
      expect(parsed.pollConfig.rawMap['future_poll_field'], '保留');
      expect(
        parsed.rawMap['unknown_future_top_field'],
        isA<Map<String, dynamic>>(),
      );

      // Mirrors the edit dialog rebuilding a same-kind target on path change.
      final ShareSyncTarget rebuilt = ShareSyncTarget(
        kind: ShareSyncTargetKind.netdisk,
        rawKind: original.rawKind,
        remotePath: '/同步/新目录',
        saveFsId: 0,
        accountUid: original.accountUid,
        conflictStrategyRaw: original.conflictStrategyRaw,
        rawMap: original.rawMap,
      );
      final ShareSyncPollConfig poll = parsed.pollConfig;
      final ShareSyncPollConfig nextPoll = ShareSyncPollConfig(
        enabled: poll.enabled,
        mode: poll.mode,
        rawMode: poll.rawMode,
        intervalSecs: 900,
        scheduleHour: poll.scheduleHour,
        scheduleMinute: poll.scheduleMinute,
        cronExpr: poll.cronExpr,
        rawMap: poll.rawMap,
      );
      await repo.updateSubscription(
        'sub-1',
        ShareSyncSubscriptionPatch(targets: <ShareSyncTarget>[rebuilt], pollConfig: nextPoll),
      );
      expect(payloads.single.keys.toSet(), <String>{'targets', 'poll_config'});
      final Map<String, dynamic> target =
          (payloads.single['targets'] as List<dynamic>).single
              as Map<String, dynamic>;
      expect(target, <String, dynamic>{
        'target_future_field': '保留',
        'kind': 'netdisk',
        'remote_path': '/同步/新目录',
        'account_uid': 20002,
        'conflict_strategy': 'skip',
      });
      expect(target.containsKey('save_fs_id'), isFalse);
      final Map<String, dynamic> pollPayload =
          payloads.single['poll_config'] as Map<String, dynamic>;
      expect(pollPayload, <String, dynamic>{
        'future_poll_field': '保留',
        'enabled': true,
        'mode': 'interval',
        'interval_secs': 900,
      });
      expect(pollPayload.containsKey('cron_expr'), isFalse);
      expect(pollPayload.containsKey('schedule_hour'), isFalse);
      expect(
        payloads.single.containsKey('unknown_future_top_field'),
        isFalse,
      );
      expect(payloads.single.containsKey('password'), isFalse);
      expect(payloads.single.containsKey('share_url'), isFalse);
      expect(payloads.single.containsKey('enabled'), isFalse);
      expect(payloads.single.containsKey('name'), isFalse);
    });

    test('single local target edit preserves mode/account extras/unknown fields; type change constructs clean target', () async {
      final List<Map<String, dynamic>> payloads = <Map<String, dynamic>>[];
      final FfiShareSyncRepository repo = FfiShareSyncRepository(
        api: FfiShareSyncApi(
          updateSubscription:
              ({required String id, required String requestJson}) async {
                payloads.add(jsonDecode(requestJson) as Map<String, dynamic>);
                return jsonEncode(_subJson(id: id));
              },
        ),
      );
      final ShareSyncSubscription parsed = parseShareSyncSubscriptionJson(
        jsonEncode(
          _subJson(
            targets: <Map<String, dynamic>>[
              <String, dynamic>{
                'kind': 'local',
                'local_path': r'D:/OldLocal',
                'mode': 'transfer_and_download',
                'download_uid': 20002,
                'use_default_download_account': true,
                'conflict_strategy': 'versioned',
                'local_future_field': 42,
              },
            ],
          ),
        ),
      );
      final ShareSyncTarget original = parsed.targets.single;
      final ShareSyncTarget sameKind = ShareSyncTarget(
        kind: ShareSyncTargetKind.local,
        rawKind: original.rawKind,
        localPath: r'D:/NewLocal',
        downloadUid: original.downloadUid,
        useDefaultDownloadAccount: original.useDefaultDownloadAccount,
        conflictStrategyRaw: original.conflictStrategyRaw,
        mode: original.mode,
        rawMode: original.rawMode,
        rawMap: original.rawMap,
      );
      await repo.updateSubscription(
        'sub-1',
        ShareSyncSubscriptionPatch(targets: <ShareSyncTarget>[sameKind]),
      );
      final Map<String, dynamic> localTarget =
          (payloads.first['targets'] as List<dynamic>).single
              as Map<String, dynamic>;
      expect(localTarget, <String, dynamic>{
        'local_future_field': 42,
        'kind': 'local',
        'local_path': r'D:/NewLocal',
        'mode': 'transfer_and_download',
        'download_uid': 20002,
        'use_default_download_account': true,
        'conflict_strategy': 'versioned',
      });
      expect(localTarget.containsKey('remote_path'), isFalse);

      // Type change: a freshly constructed netdisk target has no old extra
      // local fields and defaults omitted.
      final ShareSyncTarget changedType = ShareSyncTarget(
        kind: ShareSyncTargetKind.netdisk,
        rawKind: 'netdisk',
        remotePath: '/新的网盘目标',
      );
      await repo.updateSubscription(
        'sub-1',
        ShareSyncSubscriptionPatch(targets: <ShareSyncTarget>[changedType]),
      );
      expect(
        (payloads.last['targets'] as List<dynamic>).single,
        <String, dynamic>{
          'kind': 'netdisk',
          'remote_path': '/新的网盘目标',
        },
      );
    });

    test('patch without password omits it; empty patch is rejected locally; password replace/clear remain explicit', () async {
      int calls = 0;
      final List<Map<String, dynamic>> payloads = <Map<String, dynamic>>[];
      final FfiShareSyncRepository repo = FfiShareSyncRepository(
        api: FfiShareSyncApi(
          updateSubscription:
              ({required String id, required String requestJson}) async {
                calls++;
                payloads.add(jsonDecode(requestJson) as Map<String, dynamic>);
                return jsonEncode(_subJson(id: id));
              },
        ),
      );
      await expectLater(
        repo.updateSubscription('sub-1', const ShareSyncSubscriptionPatch()),
        throwsA(
          isA<CoreException>().having(
            (CoreException e) => e.message,
            'message',
            contains('没有需要更新的字段'),
          ),
        ),
      );
      expect(calls, 0);

      await repo.updateSubscription(
        'sub-1',
        const ShareSyncSubscriptionPatch(name: '  只改名  ', deleteMissing: false),
      );
      expect(payloads.single, <String, dynamic>{
        'name': '只改名',
        'delete_missing': false,
      });
      expect(payloads.single.containsKey('password'), isFalse);
      expect(payloads.single.containsKey('targets'), isFalse);
      expect(payloads.single.containsKey('poll_config'), isFalse);

      await repo.updateSubscription(
        'sub-1',
        const ShareSyncSubscriptionPatch(password: '  newpass  ', clearPassword: false),
      );
      expect(payloads.last, <String, dynamic>{'password': 'newpass'});
      await repo.updateSubscription(
        'sub-1',
        const ShareSyncSubscriptionPatch(clearPassword: true),
      );
      expect(payloads.last, <String, dynamic>{'password': null});
      expect(payloads.last.containsKey('password'), isTrue);
    });
  });

  group('FakeShareSyncRepository.updateSubscription edit coverage', () {
    test('applies targets/poll password-preserving patch, records it, and updateGate holds mutation', () async {
      final FakeShareSyncRepository repo = FakeShareSyncRepository(
        initialSubscriptions: <ShareSyncSubscription>[
          parseShareSyncSubscriptionJson(jsonEncode(_subJson(id: 'sub-edit'))),
        ],
      );
      final Completer<void> gate = Completer<void>();
      repo.updateGate = gate;
      final Future<ShareSyncSubscription> pending = repo.updateSubscription(
        'sub-edit',
        ShareSyncSubscriptionPatch(
          name: '改名后',
          targets: <ShareSyncTarget>[
            const ShareSyncTarget(
              kind: ShareSyncTargetKind.netdisk,
              rawKind: 'netdisk',
              remotePath: '/新目标',
            ),
          ],
          pollConfig: const ShareSyncPollConfig(
            enabled: true,
            mode: ShareSyncPollMode.interval,
            rawMode: 'interval',
            intervalSecs: 900,
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(repo.updateCalls, 1);
      expect(repo.updateHistory.single.patch.name, '改名后');
      expect(repo.updateHistory.single.patch.password, isNull);
      expect(repo.updateHistory.single.patch.clearPassword, isFalse);
      expect(repo.subscriptions.single.name, '测试订阅');
      gate.complete();
      final ShareSyncSubscription updated = await pending;
      expect(updated.name, '改名后');
      expect(updated.password, 'oldpass');
      expect(updated.targets.single.remotePath, '/新目标');
      expect(updated.pollConfig.intervalSecs, 900);
      expect(repo.subscriptions.single.name, '改名后');
      expect(repo.subscriptions.single.password, 'oldpass');
    });
  });
}
