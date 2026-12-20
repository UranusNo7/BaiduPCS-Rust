import 'dart:convert';

import 'package:baidupcs_app/data/fake_share_sync_repository.dart';
import 'package:baidupcs_app/data/ffi/ffi_share_sync_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _subMap({
  String id = 'sub-1',
  Object? ownerUid = '10001',
  String name = '追番合集同步',
  String shareUrl = 'https://pan.baidu.com/s/1demoAnimeSync',
  Object? password = 'ab12',
  List<String> includePaths = const <String>['动画'],
  List<String> excludePatterns = const <String>['*.tmp'],
  List<String> excludeRegexPatterns = const <String>[r'^/广告/'],
  List<String> includePatterns = const <String>['*.mp4'],
  List<String> includeRegexPatterns = const <String>[r'^/动画/'],
  List<String> excludePaths = const <String>['花絮'],
  List<Object?>? targets,
  String conflict = 'versioned',
  bool deleteMissing = true,
  Object? pollConfig,
  bool enabled = true,
  Object? maxConcurrent = 2,
  Object? consecutiveFailures = 0,
  bool linkInvalid = false,
  Object? linkInvalidReason,
  Object? createdAt = '2026-12-14T08:00:00Z',
  Object? updatedAt = '2026-12-17T22:30:00+08:00',
}) {
  return <String, dynamic>{
    'id': id,
    'owner_uid': ownerUid,
    'name': name,
    'share_url': shareUrl,
    'password': password,
    'include_paths': includePaths,
    'exclude_patterns': excludePatterns,
    'exclude_regex_patterns': excludeRegexPatterns,
    'include_patterns': includePatterns,
    'include_regex_patterns': includeRegexPatterns,
    'exclude_paths': excludePaths,
    'targets':
        targets ??
        <Map<String, dynamic>>[
          <String, dynamic>{
            'kind': 'netdisk',
            'remote_path': '/同步/追番',
            'save_fs_id': 0,
            'conflict_strategy': null,
            'account_uid': null,
          },
          <String, dynamic>{
            'kind': 'local',
            'local_path': 'D:/ShareSync/Design',
            'conflict_strategy': 'skip',
            'mode': 'transfer_and_download',
            'download_uid': 20002,
            'use_default_download_account': false,
          },
        ],
    'conflict_strategy': conflict,
    'delete_missing': deleteMissing,
    'poll_config':
        pollConfig ??
        <String, dynamic>{
          'enabled': true,
          'mode': 'scheduled',
          'interval_secs': 86400,
          'schedule_hour': 3,
          'schedule_minute': 30,
          'cron_expr': null,
        },
    'enabled': enabled,
    'max_concurrent_transfers': maxConcurrent,
    'consecutive_link_failures': consecutiveFailures,
    'link_invalid': linkInvalid,
    'link_invalid_reason': linkInvalidReason,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'unknown_future_field': <String, dynamic>{'keep': true},
  };
}

Map<String, dynamic> _runMap({
  String id = 'run-1',
  Object? startedAt = 1797472800,
  Object? finishedAt = 1797472920,
  String status = 'completed',
  int total = 12,
  int added = 5,
  int modified = 3,
  int removed = 1,
  int unchanged = 2,
  int failed = 0,
  int skipped = 1,
  int overwritten = 2,
  int excluded = 1,
  bool excludedTruncated = false,
  Object? error,
  Object? phase,
}) {
  return <String, dynamic>{
    'id': id,
    'started_at': startedAt,
    'finished_at': finishedAt,
    'status': status,
    'total_count': total,
    'added_count': added,
    'modified_count': modified,
    'removed_count': removed,
    'unchanged_count': unchanged,
    'failed_count': failed,
    'skipped_count': skipped,
    'overwritten_count': overwritten,
    'excluded_count': excluded,
    'excluded_truncated': excludedTruncated,
    'error': error,
    'phase': phase,
  };
}

Map<String, dynamic> _itemMap({
  int id = 1,
  String path = '/动画/第01话.mp4',
  String action = 'added',
  String target = 'netdisk:/同步/追番',
  String status = 'completed',
  Object? transferTaskId,
  Object? downloadTaskId,
  Object? versionedOldPath,
  Object? error,
  Object? reason,
}) {
  return <String, dynamic>{
    'id': id,
    'path': path,
    'action': action,
    'target': target,
    'status': status,
    'transfer_task_id': transferTaskId,
    'download_task_id': downloadTaskId,
    'versioned_old_path': versionedOldPath,
    'error': error,
    'reason': reason,
  };
}

Map<String, dynamic> _facetsMap() {
  return <String, dynamic>{
    'status_counts': <String, dynamic>{'completed': 2, 'failed': 1},
    'action_counts': <String, dynamic>{'added': 2, 'modified': 1},
  };
}

void main() {
  group('ShareSync JSON parsing', () {
    test(
      'parses full subscription with netdisk/local targets, rules and poll',
      () {
        final ShareSyncSubscription sub = parseShareSyncSubscriptionJson(
          jsonEncode(_subMap()),
        );
        expect(sub.id, 'sub-1');
        expect(sub.ownerUid, 10001);
        expect(sub.name, '追番合集同步');
        expect(sub.shareUrl, 'https://pan.baidu.com/s/1demoAnimeSync');
        expect(sub.password, 'ab12');
        expect(sub.includePaths, <String>['动画']);
        expect(sub.excludePatterns, <String>['*.tmp']);
        expect(sub.excludeRegexPatterns, <String>[r'^/广告/']);
        expect(sub.includePatterns, <String>['*.mp4']);
        expect(sub.includeRegexPatterns, <String>[r'^/动画/']);
        expect(sub.excludePaths, <String>['花絮']);
        expect(sub.includeRuleCount, 3);
        expect(sub.excludeRuleCount, 3);
        expect(sub.targets, hasLength(2));
        final ShareSyncTarget netdisk = sub.targets[0];
        expect(netdisk.kind, ShareSyncTargetKind.netdisk);
        expect(netdisk.isNetdisk, isTrue);
        expect(netdisk.rawKind, 'netdisk');
        expect(netdisk.remotePath, '/同步/追番');
        expect(netdisk.displayPath, '/同步/追番');
        expect(netdisk.conflictStrategyRaw, isNull);
        final ShareSyncTarget local = sub.targets[1];
        expect(local.kind, ShareSyncTargetKind.local);
        expect(local.isLocal, isTrue);
        expect(local.localPath, 'D:/ShareSync/Design');
        expect(local.mode, ShareSyncLocalMode.transferAndDownload);
        expect(local.rawMode, 'transfer_and_download');
        expect(local.conflictStrategyRaw, 'skip');
        expect(local.downloadUid, 20002);
        expect(local.useDefaultDownloadAccount, isFalse);
        expect(sub.conflictStrategy, ShareSyncConflictStrategy.versioned);
        expect(sub.rawConflictStrategy, 'versioned');
        expect(sub.deleteMissing, isTrue);
        expect(sub.pollConfig.enabled, isTrue);
        expect(sub.pollConfig.mode, ShareSyncPollMode.scheduled);
        expect(sub.pollConfig.intervalSecs, 86400);
        expect(sub.pollConfig.scheduleHour, 3);
        expect(sub.pollConfig.scheduleMinute, 30);
        expect(sub.enabled, isTrue);
        expect(sub.maxConcurrentTransfers, 2);
        expect(sub.linkInvalid, isFalse);
        expect(sub.needsResume, isFalse);
        expect(sub.createdAt, DateTime.utc(2026, 12, 14, 8));
        expect(sub.updatedAt?.isUtc, isTrue);
        expect(sub.updatedAt?.toUtc(), DateTime.utc(2026, 12, 17, 14, 30));
        expect(sub.hasPassword, isTrue);
        expect(sub.rawMap['unknown_future_field'], <String, dynamic>{
          'keep': true,
        });
      },
    );

    test(
      'missing fields use Core-like defaults; unknown values preserved raw',
      () {
        final ShareSyncSubscription sub = parseShareSyncSubscriptionJson(
          jsonEncode(<String, dynamic>{
            'id': 'legacy-1',
            'name': '旧订阅',
            'share_url': 'https://pan.baidu.com/s/1legacy',
            'targets': <Object?>[
              <String, dynamic>{'kind': 'local', 'local_path': '/home/u/sync'},
              <String, dynamic>{'kind': 'ftp', 'remote_path': '/legacy'},
            ],
            'conflict_strategy': 'future_strategy',
            'enabled': 'not-bool',
            'consecutive_link_failures': -7,
            'owner_uid': -1,
            'max_concurrent_transfers': -2,
            'poll_config': <String, dynamic>{
              'mode': 'weird_mode',
              'interval_secs': -5,
            },
            'created_at': '2026-02-30T10:00:00Z',
          }),
        );
        expect(sub.password, isNull);
        expect(sub.hasPassword, isFalse);
        expect(sub.includePaths, isEmpty);
        expect(sub.targets[0].mode, ShareSyncLocalMode.shareDirect);
        expect(sub.targets[0].rawMode, 'share_direct');
        expect(sub.targets[1].kind, ShareSyncTargetKind.unknown);
        expect(sub.targets[1].rawKind, 'ftp');
        expect(sub.targets[1].displayPath, '/legacy');
        expect(sub.conflictStrategy, ShareSyncConflictStrategy.unknown);
        expect(sub.rawConflictStrategy, 'future_strategy');
        expect(
          sub.enabled,
          isTrue,
          reason: 'non-bool falls back to serde default true',
        );
        expect(sub.deleteMissing, isFalse);
        expect(sub.consecutiveLinkFailures, 0);
        expect(sub.ownerUid, 0);
        expect(sub.maxConcurrentTransfers, isNull);
        expect(sub.pollConfig.enabled, isTrue);
        expect(sub.pollConfig.mode, ShareSyncPollMode.unknown);
        expect(sub.pollConfig.rawMode, 'weird_mode');
        expect(sub.pollConfig.intervalSecs, 1800);
        expect(sub.createdAt, isNull, reason: 'Feb 30 invalid calendar date');
        expect(sub.updatedAt, isNull);
      },
    );

    test(
      'password/link warning helpers and missing targets/poll tolerate bad shapes',
      () {
        final ShareSyncSubscription sub = parseShareSyncSubscriptionJson(
          jsonEncode(<String, dynamic>{
            'id': 'sub-warn',
            'name': '  ',
            'share_url': 'https://pan.baidu.com/s/1warn',
            'password': '   ',
            'targets': 'not-a-list',
            'poll_config': 'not-an-object',
            'link_invalid': true,
            'link_invalid_reason': '  链接失效  ',
            'consecutive_link_failures': '4',
          }),
        );
        expect(sub.displayName, 'sub-warn');
        expect(sub.hasPassword, isFalse);
        expect(sub.targets, isEmpty);
        expect(sub.pollConfig.mode, ShareSyncPollMode.interval);
        expect(sub.pollConfig.intervalSecs, 1800);
        expect(sub.linkInvalid, isTrue);
        expect(sub.linkInvalidReason, '链接失效');
        expect(sub.consecutiveLinkFailures, 4);
        expect(sub.needsResume, isTrue);
        expect(sub.hasLinkWarning, isTrue);
        expect(
          parseShareSyncSubscriptionListJson(
            jsonEncode(<Map<String, dynamic>>[_subMap()]),
          ),
          hasLength(1),
        );
      },
    );

    test(
      'timestamps accept RFC3339, seconds, milliseconds and numeric strings safely',
      () {
        expect(
          parseShareSyncDateTime('2026-12-18T01:02:03Z'),
          DateTime.utc(2026, 12, 18, 1, 2, 3),
        );
        expect(
          parseShareSyncDateTime('2026-12-18T09:02:03+08:00'),
          DateTime.utc(2026, 12, 18, 1, 2, 3),
        );
        expect(parseShareSyncDateTime(0), isNull);
        expect(parseShareSyncDateTime(-1), isNull);
        expect(
          parseShareSyncDateTime(1797472800),
          DateTime.fromMillisecondsSinceEpoch(1797472800 * 1000, isUtc: true),
        );
        expect(
          parseShareSyncDateTime('1797472800'),
          DateTime.fromMillisecondsSinceEpoch(1797472800 * 1000, isUtc: true),
        );
        expect(
          parseShareSyncDateTime(1797472800123),
          DateTime.fromMillisecondsSinceEpoch(1797472800123, isUtc: true),
        );
        expect(
          parseShareSyncDateTime('1797472800123'),
          DateTime.fromMillisecondsSinceEpoch(1797472800123, isUtc: true),
        );
        expect(parseShareSyncDateTime(1797472800.9), isNotNull);
        expect(parseShareSyncDateTime(''), isNull);
        expect(parseShareSyncDateTime('not-a-date'), isNull);
        expect(parseShareSyncDateTime('2026-02-30T10:00:00Z'), isNull);
        expect(parseShareSyncDateTime('2026-13-01T10:00:00Z'), isNull);
        expect(parseShareSyncDateTime('2026-12-01T24:00:00Z'), isNull);
        expect(parseShareSyncDateTime('2026-12-01T10:61:00Z'), isNull);
        expect(parseShareSyncDateTime(double.nan), isNull);
        expect(parseShareSyncDateTime(double.infinity), isNull);
        expect(parseShareSyncDateTime(<String, dynamic>{}), isNull);
        expect(parseShareSyncDateTime(null), isNull);
        final DateTime? leap = parseShareSyncDateTime('2024-02-29T12:00:00Z');
        expect(leap, DateTime.utc(2024, 2, 29, 12));
        expect(parseShareSyncDateTime('2025-02-29T12:00:00Z'), isNull);
      },
    );

    test(
      'malformed JSON and wrong top-level/element shapes are wrapped as share_sync_invalid',
      () {
        final Matcher invalid = isA<CoreException>()
            .having((CoreException e) => e.code, 'code', 'share_sync_invalid')
            .having((CoreException e) => e.retryable, 'retryable', false);
        expect(() => parseShareSyncSubscriptionJson('{oops'), throwsA(invalid));
        expect(() => parseShareSyncSubscriptionJson('[]'), throwsA(invalid));
        expect(
          () => parseShareSyncSubscriptionListJson('{}'),
          throwsA(invalid),
        );
        expect(
          () => parseShareSyncSubscriptionListJson('[null]'),
          throwsA(invalid),
        );
        expect(() => parseShareSyncRunJson('bad'), throwsA(invalid));
        expect(() => parseShareSyncRunListJson('{"a":1}'), throwsA(invalid));
        expect(() => parseShareSyncRunListJson('[1]'), throwsA(invalid));
        expect(() => parseShareSyncRunDetailJson('[]'), throwsA(invalid));
        expect(
          () => parseShareSyncRunDetailJson('{"id":"r1","items":"bad"}'),
          throwsA(invalid),
        );
        expect(
          () => parseShareSyncRunDetailJson('{"id":"r1","items":[1]}'),
          throwsA(invalid),
        );
        expect(() => parseShareSyncRunItemsPageJson('null'), throwsA(invalid));
        expect(() => parseShareSyncSubtaskListJson('{}'), throwsA(invalid));
        expect(() => parseShareSyncSubtaskListJson('["x"]'), throwsA(invalid));
      },
    );

    test('run statuses, counters, phase, error and millisecond timestamps', () {
      for (final String status in <String>[
        'running',
        'completed',
        'completed_with_errors',
        'failed',
        'interrupted',
        'cancelled',
        'some_future_status',
      ]) {
        final ShareSyncRun run = parseShareSyncRunJson(
          jsonEncode(
            _runMap(
              status: status,
              phase: status == 'running' ? 'scanning' : null,
              error: status == 'failed' ? '  网络超时  ' : '   ',
              startedAt: 1797472800123,
              finishedAt: status == 'running' ? null : 1797472920123,
              total: -3,
              failed: -2,
              excludedTruncated: true,
            ),
          ),
        );
        expect(run.rawStatus, status);
        if (status == 'some_future_status') {
          expect(run.status, ShareSyncRunStatus.unknown);
          expect(run.isActive, isFalse);
          expect(run.isTerminal, isFalse);
        } else {
          expect(run.status.wireValue, status);
        }
        expect(run.isActive, status == 'running');
        expect(run.totalCount, 0);
        expect(run.failedCount, 0);
        expect(run.excludedTruncated, isTrue);
        expect(run.phase, status == 'running' ? 'scanning' : isNull);
        expect(run.error, status == 'failed' ? '网络超时' : isNull);
        expect(run.hasError, status == 'failed');
        expect(
          run.startedAt,
          DateTime.fromMillisecondsSinceEpoch(1797472800123, isUtc: true),
        );
      }
      final ShareSyncRun missing = parseShareSyncRunJson(
        '{"id":"legacy","status":"running"}',
      );
      expect(missing.startedAt, isNull);
      expect(missing.finishedAt, isNull);
      expect(missing.totalCount, 0);
      expect(missing.status, ShareSyncRunStatus.running);
      final List<ShareSyncRun> runs = parseShareSyncRunListJson(
        jsonEncode(<Map<String, dynamic>>[
          _runMap(),
          _runMap(id: 'run-2', status: 'failed'),
        ]),
      );
      expect(runs.map((ShareSyncRun r) => r.id), <String>['run-1', 'run-2']);
    });

    test(
      'run items, facets, flattened detail, items page and subtasks parse safely',
      () {
        final Map<String, dynamic> item = _itemMap(
          transferTaskId: 'ut-1',
          downloadTaskId: 'dl-1',
          versionedOldPath: '/old/path',
          error: ' 配额不足 ',
          reason: 'quota_full',
        );
        final Map<String, dynamic> detail = <String, dynamic>{
          ..._runMap(
            id: 'run-1',
            status: 'completed_with_errors',
            error: '2 failed',
            finishedAt: 1797472920123,
          ),
          'items': <Map<String, dynamic>>[
            item,
            _itemMap(id: 2, action: 'mystery_action', status: 'new_state'),
          ],
          'item_total_count': 12,
          'item_page': 1,
          'item_page_size': 10,
          'item_facets': _facetsMap(),
        };
        final ShareSyncRunDetail parsed = parseShareSyncRunDetailJson(
          jsonEncode(detail),
        );
        expect(parsed.run.id, 'run-1');
        expect(parsed.run.status, ShareSyncRunStatus.completedWithErrors);
        expect(parsed.run.finishedAt, isNotNull);
        expect(parsed.items, hasLength(2));
        expect(parsed.itemTotalCount, 12);
        expect(parsed.itemPage, 1);
        expect(parsed.itemPageSize, 10);
        expect(parsed.facets.statusCounts, <String, int>{
          'completed': 2,
          'failed': 1,
        });
        expect(parsed.facets.actionCounts, <String, int>{
          'added': 2,
          'modified': 1,
        });
        final ShareSyncRunItem first = parsed.items[0];
        expect(first.id, 1);
        expect(first.path, '/动画/第01话.mp4');
        expect(first.action, ShareSyncAction.added);
        expect(first.rawAction, 'added');
        expect(first.target, 'netdisk:/同步/追番');
        expect(first.status, ShareSyncItemStatus.completed);
        expect(first.rawStatus, 'completed');
        expect(first.transferTaskId, 'ut-1');
        expect(first.downloadTaskId, 'dl-1');
        expect(first.versionedOldPath, '/old/path');
        expect(first.error, '配额不足');
        expect(first.reason, 'quota_full');
        expect(first.hasError, isTrue);
        final ShareSyncRunItem second = parsed.items[1];
        expect(second.action, ShareSyncAction.unknown);
        expect(second.rawAction, 'mystery_action');
        expect(second.status, ShareSyncItemStatus.unknown);
        expect(second.rawStatus, 'new_state');
        expect(second.id, 2);

        // Nested `run` shape is accepted too, and missing totals fall back.
        final ShareSyncRunDetail nested = parseShareSyncRunDetailJson(
          jsonEncode(<String, dynamic>{
            'run': _runMap(id: 'run-nested', status: 'running'),
            'items': <Object?>[
              _itemMap(id: 9, action: 'modified', status: 'downloading'),
            ],
          }),
        );
        expect(nested.run.id, 'run-nested');
        expect(nested.items.single.status, ShareSyncItemStatus.downloading);
        expect(nested.itemTotalCount, 1);
        expect(nested.itemPage, 1);
        expect(nested.itemPageSize, 10);
        expect(nested.facets.isEmpty, isTrue);

        final ShareSyncRunItemsPage page = parseShareSyncRunItemsPageJson(
          jsonEncode(<String, dynamic>{
            'items': <Map<String, dynamic>>[item],
            'total': 12,
            'page': 2,
            'page_size': 10,
            'facets': _facetsMap(),
          }),
        );
        expect(page.total, 12);
        expect(page.page, 2);
        expect(page.pageSize, 10);
        expect(page.items.single.id, 1);
        expect(page.facets.statusCounts['failed'], 1);

        final ShareSyncRunItemsPage fallback = parseShareSyncRunItemsPageJson(
          '{"items":[]}',
        );
        expect(fallback.total, 0);
        expect(fallback.page, 1);
        expect(fallback.pageSize, 10);
        expect(fallback.facets.isEmpty, isTrue);

        final List<ShareSyncSubtask> subtasks = parseShareSyncSubtaskListJson(
          jsonEncode(<Map<String, dynamic>>[
            <String, dynamic>{
              'task_id': 'sub-1',
              'name': '下载 第03话.mp4',
              'kind': 'download',
              'status': 'downloading',
              'downloaded': 2 * 1024 * 1024,
              'total': 8 * 1024 * 1024,
              'progress': 25.5,
              'speed': 524288,
              'eta_seconds': 12,
              'parent_task_id': 'ut-active',
              'owner_uid': 10001,
            },
            <String, dynamic>{
              'task_id': 'sub-2',
              'name': '异常值',
              'kind': 'transfer',
              'status': 'weird_status',
              'downloaded': -4,
              'total': -2,
              'progress': 150,
              'speed': -9,
              'eta_seconds': -1,
              'owner_uid': -1,
            },
          ]),
        );
        expect(subtasks, hasLength(2));
        expect(subtasks[0].kind, 'download');
        expect(subtasks[0].downloaded, 2 * 1024 * 1024);
        expect(subtasks[0].progress, 25.5);
        expect(subtasks[0].fraction, closeTo(0.255, 0.0001));
        expect(subtasks[0].speed, 524288);
        expect(subtasks[0].etaSeconds, 12);
        expect(subtasks[0].parentTaskId, 'ut-active');
        expect(subtasks[0].ownerUid, 10001);
        expect(subtasks[1].downloaded, 0);
        expect(subtasks[1].total, 0);
        expect(subtasks[1].progress, 100);
        expect(subtasks[1].speed, 0);
        expect(subtasks[1].etaSeconds, isNull);
        expect(subtasks[1].ownerUid, 0);
      },
    );
  });

  group('FfiShareSyncRepository requests', () {
    test(
      'listSubscriptions uses FFI with uid omitted and parses list',
      () async {
        String? capturedUid = 'unset';
        final FfiShareSyncRepository repo = FfiShareSyncRepository(
          api: FfiShareSyncApi(
            listSubscriptions: ({BigInt? uid}) async {
              capturedUid = uid?.toString();
              return jsonEncode(<Map<String, dynamic>>[
                _subMap(),
                _subMap(id: 'sub-2', enabled: false, linkInvalid: true),
              ]);
            },
          ),
        );
        final List<ShareSyncSubscription> subs = await repo.listSubscriptions();
        expect(capturedUid, isNull);
        expect(subs.map((ShareSyncSubscription s) => s.id), <String>[
          'sub-1',
          'sub-2',
        ]);
        expect(subs[1].enabled, isFalse);
        expect(subs[1].linkInvalid, isTrue);
      },
    );

    test(
      'createSubscription sends minimal netdisk request, trims and omits empty password/poll',
      () async {
        String? payload;
        final FfiShareSyncRepository repo = FfiShareSyncRepository(
          api: FfiShareSyncApi(
            createSubscription: ({required String requestJson}) async {
              payload = requestJson;
              return jsonEncode(_subMap());
            },
          ),
        );
        final ShareSyncSubscription created = await repo.createSubscription(
          name: '  追番  ',
          shareUrl: '  https://pan.baidu.com/s/1demoAnimeSync  ',
          password: '   ',
          target: const ShareSyncTarget(
            kind: ShareSyncTargetKind.netdisk,
            rawKind: 'netdisk',
            remotePath: '  /同步/追番  ',
          ),
          conflictStrategy: ShareSyncConflictStrategy.versioned,
          deleteMissing: false,
        );
        expect(created.id, 'sub-1');
        final Map<String, dynamic> request =
            jsonDecode(payload!) as Map<String, dynamic>;
        expect(request, <String, dynamic>{
          'name': '追番',
          'share_url': 'https://pan.baidu.com/s/1demoAnimeSync',
          'targets': <Map<String, dynamic>>[
            <String, dynamic>{'kind': 'netdisk', 'remote_path': '/同步/追番'},
          ],
          'conflict_strategy': 'versioned',
          'delete_missing': false,
        });
        expect(request.containsKey('password'), isFalse);
        expect(request.containsKey('poll_config'), isFalse);
        expect(request.containsKey('uid'), isFalse);
        expect(request.containsKey('include_paths'), isFalse);
      },
    );

    test(
      'createSubscription sends password, local target, strategy and explicit poll config',
      () async {
        String? payload;
        final FfiShareSyncRepository repo = FfiShareSyncRepository(
          api: FfiShareSyncApi(
            createSubscription: ({required String requestJson}) async {
              payload = requestJson;
              return jsonEncode(_subMap());
            },
          ),
        );
        await repo.createSubscription(
          name: '设计素材到本地',
          shareUrl: 'https://pan.baidu.com/s/1localShare',
          password: '  ab12  ',
          target: const ShareSyncTarget(
            kind: ShareSyncTargetKind.local,
            rawKind: 'local',
            localPath: '  D:/ShareSync/Design  ',
            mode: ShareSyncLocalMode.shareDirect,
            rawMode: 'share_direct',
          ),
          conflictStrategy: ShareSyncConflictStrategy.overwrite,
          deleteMissing: true,
          pollIntervalSecs: 900,
        );
        final Map<String, dynamic> request =
            jsonDecode(payload!) as Map<String, dynamic>;
        expect(request['password'], 'ab12');
        expect(request['conflict_strategy'], 'overwrite');
        expect(request['delete_missing'], isTrue);
        expect(request['poll_config'], <String, dynamic>{
          'enabled': true,
          'mode': 'interval',
          'interval_secs': 900,
        });
        expect(request['targets'], <Map<String, dynamic>>[
          <String, dynamic>{
            'kind': 'local',
            'local_path': 'D:/ShareSync/Design',
          },
        ]);
      },
    );

    test(
      'createSubscription local validation rejects bad input before FFI',
      () async {
        int calls = 0;
        final FfiShareSyncRepository repo = FfiShareSyncRepository(
          api: FfiShareSyncApi(
            createSubscription: ({required String requestJson}) async {
              calls++;
              return jsonEncode(_subMap());
            },
          ),
        );
        Future<void> expectInvalid(
          Future<ShareSyncSubscription> Function() action,
          String messagePart,
        ) async {
          await expectLater(
            action(),
            throwsA(
              isA<CoreException>()
                  .having(
                    (CoreException e) => e.code,
                    'code',
                    'invalid_argument',
                  )
                  .having(
                    (CoreException e) => e.message,
                    'message',
                    contains(messagePart),
                  ),
            ),
          );
        }

        const ShareSyncTarget netdisk = ShareSyncTarget(
          kind: ShareSyncTargetKind.netdisk,
          rawKind: 'netdisk',
          remotePath: '/ok',
        );
        const ShareSyncTarget badTarget = ShareSyncTarget(
          kind: ShareSyncTargetKind.netdisk,
          rawKind: 'netdisk',
          remotePath: 'no-slash',
        );
        const ShareSyncTarget unknown = ShareSyncTarget(
          kind: ShareSyncTargetKind.unknown,
          rawKind: 'ftp',
        );
        await expectInvalid(
          () => repo.createSubscription(
            name: '   ',
            shareUrl: 'https://pan.baidu.com/s/1x',
            target: netdisk,
            conflictStrategy: ShareSyncConflictStrategy.skip,
            deleteMissing: false,
          ),
          '订阅名称不能为空',
        );
        await expectInvalid(
          () => repo.createSubscription(
            name: 'n',
            shareUrl: '  ',
            target: netdisk,
            conflictStrategy: ShareSyncConflictStrategy.skip,
            deleteMissing: false,
          ),
          '分享链接不能为空',
        );
        await expectInvalid(
          () => repo.createSubscription(
            name: 'n',
            shareUrl: 'https://pan.baidu.com/s/1x',
            target: badTarget,
            conflictStrategy: ShareSyncConflictStrategy.skip,
            deleteMissing: false,
          ),
          '必须以 / 开头',
        );
        await expectInvalid(
          () => repo.createSubscription(
            name: 'n',
            shareUrl: 'https://pan.baidu.com/s/1x',
            target: unknown,
            conflictStrategy: ShareSyncConflictStrategy.skip,
            deleteMissing: false,
          ),
          '不支持的同步目标类型',
        );
        await expectInvalid(
          () => repo.createSubscription(
            name: 'n',
            shareUrl: 'https://pan.baidu.com/s/1x',
            target: netdisk,
            conflictStrategy: ShareSyncConflictStrategy.unknown,
            deleteMissing: false,
          ),
          '不支持的冲突策略',
        );
        await expectInvalid(
          () => repo.createSubscription(
            name: 'n',
            shareUrl: 'https://pan.baidu.com/s/1x',
            target: netdisk,
            conflictStrategy: ShareSyncConflictStrategy.skip,
            deleteMissing: false,
            pollIntervalSecs: 599,
          ),
          '不能小于 600 秒',
        );
        // Local relative path and empty paths fail locally.
        await expectInvalid(
          () => repo.createSubscription(
            name: 'n',
            shareUrl: 'https://pan.baidu.com/s/1x',
            target: const ShareSyncTarget(
              kind: ShareSyncTargetKind.local,
              rawKind: 'local',
              localPath: 'relative/path',
            ),
            conflictStrategy: ShareSyncConflictStrategy.skip,
            deleteMissing: false,
          ),
          '绝对路径',
        );
        await expectInvalid(
          () => repo.createSubscription(
            name: 'n',
            shareUrl: 'https://pan.baidu.com/s/1x',
            target: const ShareSyncTarget(
              kind: ShareSyncTargetKind.local,
              rawKind: 'local',
              localPath: '   ',
            ),
            conflictStrategy: ShareSyncConflictStrategy.skip,
            deleteMissing: false,
          ),
          '本地目标路径不能为空',
        );
        expect(calls, 0);
      },
    );

    test(
      'updateSubscription serializes partial fields and explicit password clear',
      () async {
        final List<Map<String, dynamic>> payloads = <Map<String, dynamic>>[];
        final List<String> ids = <String>[];
        final FfiShareSyncRepository repo = FfiShareSyncRepository(
          api: FfiShareSyncApi(
            updateSubscription:
                ({required String id, required String requestJson}) async {
                  ids.add(id);
                  payloads.add(jsonDecode(requestJson) as Map<String, dynamic>);
                  return jsonEncode(_subMap(id: id));
                },
          ),
        );
        await repo.updateSubscription(
          ' sub-1 ',
          const ShareSyncSubscriptionPatch(
            clearPassword: true,
            deleteMissing: false,
          ),
        );
        await repo.updateSubscription(
          'sub-1',
          const ShareSyncSubscriptionPatch(password: 'newpass', name: '  改名  '),
        );
        await repo.updateSubscription(
          'sub-1',
          const ShareSyncSubscriptionPatch(
            conflictStrategy: ShareSyncConflictStrategy.skip,
            pollConfig: ShareSyncPollConfig(
              enabled: false,
              mode: ShareSyncPollMode.disabled,
              rawMode: 'disabled',
              intervalSecs: 1200,
            ),
          ),
        );
        expect(ids, <String>['sub-1', 'sub-1', 'sub-1']);
        expect(payloads[0], <String, dynamic>{
          'password': null,
          'delete_missing': false,
        });
        expect(payloads[0].containsKey('password'), isTrue);
        expect(payloads[1], <String, dynamic>{
          'name': '改名',
          'password': 'newpass',
        });
        expect(payloads[2]['conflict_strategy'], 'skip');
        expect(payloads[2]['poll_config'], <String, dynamic>{
          'enabled': false,
          'mode': 'disabled',
          'interval_secs': 1200,
        });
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
        await expectLater(
          repo.updateSubscription(
            '  ',
            const ShareSyncSubscriptionPatch(name: 'x'),
          ),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'invalid_argument',
            ),
          ),
        );
      },
    );

    test(
      'enable/resume/trigger/cancel/delete forward ids and parse operation results',
      () async {
        final List<String> log = <String>[];
        final FfiShareSyncRepository repo = FfiShareSyncRepository(
          api: FfiShareSyncApi(
            setEnabled: ({required String id, required bool enabled}) async {
              log.add('setEnabled:$id:$enabled');
              return enabled;
            },
            resume: ({required String id}) async {
              log.add('resume:$id');
              return jsonEncode(<String, dynamic>{
                'subscription_id': id,
                'resumed': true,
              });
            },
            trigger: ({required String id}) async {
              log.add('trigger:$id');
              return jsonEncode(<String, dynamic>{
                'subscription_id': id,
                'triggered': true,
                'run_id': ' run-99 ',
                'resumed_existing': true,
                'pending_resume': false,
              });
            },
            cancelScan: ({required String id, String? runId}) async {
              log.add('cancel:$id:${runId ?? 'null'}');
              return jsonEncode(<String, dynamic>{
                'subscription_id': id,
                'run_id': runId ?? 'run-current',
                'cancelled': true,
              });
            },
            deleteSubscription: ({required String id}) async {
              log.add('delete:$id');
              return jsonEncode(<String, dynamic>{'deleted': id});
            },
          ),
        );
        expect(await repo.setEnabled(' sub-1 ', true), isTrue);
        expect(await repo.setEnabled('sub-1', false), isFalse);
        final ShareSyncResumeResult resume = await repo.resume(' sub-1 ');
        expect(resume.subscriptionId, 'sub-1');
        expect(resume.resumed, isTrue);
        final ShareSyncTriggerResult trigger = await repo.trigger(' sub-1 ');
        expect(trigger.subscriptionId, 'sub-1');
        expect(trigger.runId, 'run-99');
        expect(trigger.triggered, isTrue);
        expect(trigger.resumedExisting, isTrue);
        expect(trigger.pendingResume, isFalse);
        final ShareSyncCancelResult cancel1 = await repo.cancelScan(
          ' sub-1 ',
          runId: ' run-99 ',
        );
        expect(cancel1.subscriptionId, 'sub-1');
        expect(cancel1.runId, 'run-99');
        expect(cancel1.cancelled, isTrue);
        final ShareSyncCancelResult cancel2 = await repo.cancelScan(
          'sub-1',
          runId: '   ',
        );
        expect(cancel2.runId, 'run-current');
        final ShareSyncDeleteResult deleted = await repo.deleteSubscription(
          ' sub-1 ',
        );
        expect(deleted.deleted, 'sub-1');
        expect(log, <String>[
          'setEnabled:sub-1:true',
          'setEnabled:sub-1:false',
          'resume:sub-1',
          'trigger:sub-1',
          'cancel:sub-1:run-99',
          'cancel:sub-1:null',
          'delete:sub-1',
        ]);
        for (final String id in <String>['', '   ']) {
          await expectLater(
            repo.trigger(id),
            throwsA(
              isA<CoreException>().having(
                (CoreException e) => e.code,
                'code',
                'invalid_argument',
              ),
            ),
          );
          await expectLater(repo.cancelScan(id), throwsA(isA<CoreException>()));
        }
        final ShareSyncTriggerResult defaultTrigger =
            parseShareSyncTriggerResultJson(
              '{"subscription_id":"s","triggered":true}',
            );
        expect(defaultTrigger.runId, isNull);
        expect(defaultTrigger.resumedExisting, isFalse);
        expect(defaultTrigger.pendingResume, isFalse);
        final ShareSyncResumeResult defaultResume =
            parseShareSyncResumeResultJson('{"subscription_id":"s"}');
        expect(defaultResume.resumed, isFalse);
        expect(
          parseShareSyncCancelResultJson(
            '{"subscription_id":"s","run_id":"r","cancelled":true}',
          ).cancelled,
          isTrue,
        );
      },
    );

    test(
      'listRuns/getRun/listRunItems/listSubtasks forward paging and trimmed filters',
      () async {
        final List<String> log = <String>[];
        final FfiShareSyncRepository repo = FfiShareSyncRepository(
          api: FfiShareSyncApi(
            listRuns: ({required String id, int? page, int? pageSize}) async {
              log.add('listRuns:$id:$page:$pageSize');
              return jsonEncode(<Map<String, dynamic>>[_runMap()]);
            },
            getRun:
                ({
                  required String id,
                  int? page,
                  int? pageSize,
                  String? status,
                  String? action,
                  String? q,
                }) async {
                  log.add('getRun:$id:$page:$pageSize:$status:$action:$q');
                  return jsonEncode(<String, dynamic>{
                    ..._runMap(id: id, status: 'completed_with_errors'),
                    'items': <Map<String, dynamic>>[_itemMap()],
                    'item_total_count': 12,
                    'item_page': page,
                    'item_page_size': pageSize,
                    'item_facets': _facetsMap(),
                  });
                },
            listRunItems:
                ({
                  required String id,
                  int? page,
                  int? pageSize,
                  String? status,
                  String? action,
                  String? q,
                }) async {
                  log.add(
                    'listRunItems:$id:$page:$pageSize:$status:$action:$q',
                  );
                  return jsonEncode(<String, dynamic>{
                    'items': <Map<String, dynamic>>[_itemMap(id: 11)],
                    'total': 12,
                    'page': page,
                    'page_size': pageSize,
                    'facets': _facetsMap(),
                  });
                },
            listSubtasks: ({required String id}) async {
              log.add('listSubtasks:$id');
              return jsonEncode(<Map<String, dynamic>>[
                <String, dynamic>{
                  'task_id': 't1',
                  'name': '下载',
                  'kind': 'download',
                  'status': 'downloading',
                  'progress': 10,
                },
              ]);
            },
          ),
        );
        final List<ShareSyncRun> runs = await repo.listRuns(' sub-1 ');
        expect(runs.single.id, 'run-1');
        final ShareSyncRunDetail detail = await repo.getRun(
          ' run-1 ',
          page: 2,
          pageSize: 5,
          status: ' failed ',
          action: ' added ',
          q: ' 第03话 ',
        );
        expect(detail.run.id, 'run-1');
        expect(detail.itemTotalCount, 12);
        final ShareSyncRunItemsPage page = await repo.listRunItems(
          ' run-1 ',
          page: 2,
          pageSize: 5,
          status: '   ',
          action: '',
          q: '   ',
        );
        expect(page.total, 12);
        expect(page.items.single.id, 11);
        final List<ShareSyncSubtask> subtasks = await repo.listSubtasks(
          ' sub-1 ',
        );
        expect(subtasks.single.taskId, 't1');
        expect(log, <String>[
          'listRuns:sub-1:1:10',
          'getRun:run-1:2:5:failed:added:第03话',
          'listRunItems:run-1:2:5:null:null:null',
          'listSubtasks:sub-1',
        ]);
        for (final Future<Object?> Function() call
            in <Future<Object?> Function()>[
              () => repo.listRuns('sub-1', page: 0),
              () => repo.listRuns('sub-1', pageSize: 0),
              () => repo.getRun('run-1', page: 0),
              () => repo.getRun('  '),
              () => repo.listRunItems('run-1', pageSize: 0),
              () => repo.listSubtasks(' '),
            ]) {
          await expectLater(
            call(),
            throwsA(
              isA<CoreException>().having(
                (CoreException e) => e.code,
                'code',
                'invalid_argument',
              ),
            ),
          );
        }
        expect(log, hasLength(4), reason: 'local validation does not call FFI');
      },
    );

    test(
      'previewCron parses validity, description, error, next runs and offset',
      () async {
        final List<String> log = <String>[];
        final FfiShareSyncRepository repo = FfiShareSyncRepository(
          api: FfiShareSyncApi(
            previewCron: ({required String expr, int? count}) async {
              log.add('$expr:$count');
              return jsonEncode(<String, dynamic>{
                'valid': true,
                'description': '每 10 分钟',
                'error': null,
                'next_runs': <String>[
                  '2026-12-18 03:00',
                  '2026-12-18 03:10',
                  '2026-12-18 03:20',
                ],
                'utc_offset_minutes': 480,
              });
            },
          ),
        );
        final ShareSyncCronPreview preview = await repo.previewCron(
          '  */10 * * * *  ',
          count: 3,
        );
        expect(preview.valid, isTrue);
        expect(preview.description, '每 10 分钟');
        expect(preview.error, isNull);
        expect(preview.nextRuns, hasLength(3));
        expect(preview.utcOffsetMinutes, 480);
        expect(log, <String>['*/10 * * * *:3']);
        final ShareSyncCronPreview parsed = parseShareSyncCronPreviewJson(
          '{"valid":false,"error":"invalid","next_runs":["a"],"utc_offset_minutes":-300}',
        );
        expect(parsed.valid, isFalse);
        expect(parsed.description, isNull);
        expect(parsed.error, 'invalid');
        expect(parsed.nextRuns, <String>['a']);
        expect(parsed.utcOffsetMinutes, -300);
      },
    );

    test('response JSON shape errors surface as share_sync_invalid', () async {
      final FfiShareSyncRepository repo = FfiShareSyncRepository(
        api: FfiShareSyncApi(
          listSubscriptions: ({BigInt? uid}) async => '{"not":"list"}',
          createSubscription: ({required String requestJson}) async => '{bad',
          setEnabled: ({required String id, required bool enabled}) async =>
              throw const CoreException(
                code: 'conflict',
                message: '订阅正在运行',
                retryable: false,
              ),
        ),
      );
      await expectLater(
        repo.listSubscriptions(),
        throwsA(
          isA<CoreException>().having(
            (CoreException e) => e.code,
            'code',
            'share_sync_invalid',
          ),
        ),
      );
      await expectLater(
        repo.createSubscription(
          name: 'n',
          shareUrl: 'https://pan.baidu.com/s/1x',
          target: const ShareSyncTarget(
            kind: ShareSyncTargetKind.netdisk,
            rawKind: 'netdisk',
            remotePath: '/x',
          ),
          conflictStrategy: ShareSyncConflictStrategy.skip,
          deleteMissing: false,
        ),
        throwsA(
          isA<CoreException>().having(
            (CoreException e) => e.code,
            'code',
            'share_sync_invalid',
          ),
        ),
      );
      await expectLater(
        repo.setEnabled('sub-1', true),
        throwsA(
          isA<CoreException>()
              .having((CoreException e) => e.code, 'code', 'conflict')
              .having((CoreException e) => e.message, 'message', '订阅正在运行')
              .having((CoreException e) => e.retryable, 'retryable', false),
        ),
      );
    });

    test(
      'preserves BridgeError code/message/retryable across all share-sync FFI calls',
      () async {
        const String message = '核心分享同步业务错误: 原位保留消息';
        rust.BridgeError custom(String code) =>
            rust.BridgeError(code: code, message: message, retryable: false);
        final FfiShareSyncRepository repo = FfiShareSyncRepository(
          api: FfiShareSyncApi(
            listSubscriptions: ({BigInt? uid}) async =>
                throw custom('internal'),
            createSubscription: ({required String requestJson}) async =>
                throw custom('invalid_argument'),
            updateSubscription:
                ({required String id, required String requestJson}) async =>
                    throw custom('invalid_argument'),
            setEnabled: ({required String id, required bool enabled}) async =>
                throw custom('not_found'),
            resume: ({required String id}) async => throw custom('conflict'),
            trigger: ({required String id}) async =>
                throw custom('link_invalid'),
            cancelScan: ({required String id, String? runId}) async =>
                throw custom('conflict'),
            deleteSubscription: ({required String id}) async =>
                throw custom('not_found'),
            listRuns: ({required String id, int? page, int? pageSize}) async =>
                throw custom('invalid_argument'),
            getRun:
                ({
                  required String id,
                  int? page,
                  int? pageSize,
                  String? status,
                  String? action,
                  String? q,
                }) async => throw custom('not_found'),
            listRunItems:
                ({
                  required String id,
                  int? page,
                  int? pageSize,
                  String? status,
                  String? action,
                  String? q,
                }) async => throw custom('invalid_argument'),
            listSubtasks: ({required String id}) async =>
                throw custom('internal'),
            previewCron: ({required String expr, int? count}) async =>
                throw custom('internal'),
          ),
        );
        final Map<String, Future<Object?> Function()> calls =
            <String, Future<Object?> Function()>{
              'internal': () => repo.listSubscriptions(),
              'invalid_argument:create': () => repo.createSubscription(
                name: 'n',
                shareUrl: 'https://pan.baidu.com/s/1x',
                target: const ShareSyncTarget(
                  kind: ShareSyncTargetKind.netdisk,
                  rawKind: 'netdisk',
                  remotePath: '/x',
                ),
                conflictStrategy: ShareSyncConflictStrategy.skip,
                deleteMissing: false,
              ),
              'invalid_argument:update': () => repo.updateSubscription(
                'id',
                const ShareSyncSubscriptionPatch(name: 'x'),
              ),
              'not_found:enable': () => repo.setEnabled('id', false),
              'conflict:resume': () => repo.resume('id'),
              'link_invalid': () => repo.trigger('id'),
              'conflict:cancel': () => repo.cancelScan('id', runId: 'run-1'),
              'not_found:delete': () => repo.deleteSubscription('id'),
              'invalid_argument:listRuns': () => repo.listRuns('id'),
              'not_found:getRun': () => repo.getRun('run-1'),
              'invalid_argument:listRunItems': () => repo.listRunItems('run-1'),
              'internal:listSubtasks': () => repo.listSubtasks('id'),
              'internal:previewCron': () => repo.previewCron('*/10 * * * *'),
            };
        for (final MapEntry<String, Future<Object?> Function()> entry
            in calls.entries) {
          final String code = entry.key.split(':').first;
          await expectLater(
            entry.value(),
            throwsA(
              isA<CoreException>()
                  .having((CoreException e) => e.code, 'code', code)
                  .having((CoreException e) => e.message, 'message', message)
                  .having((CoreException e) => e.retryable, 'retryable', false),
            ),
            reason: entry.key,
          );
        }
      },
    );
  });

  group('FakeShareSyncRepository demo & operations', () {
    test(
      'demo data covers 3 subscriptions, targets, rules, poll modes, all run statuses, items and subtasks',
      () {
        final FakeShareSyncRepository repo = FakeShareSyncRepository();
        final List<ShareSyncSubscription> subs = repo.subscriptions;
        expect(subs, hasLength(3));
        expect(subs.map((ShareSyncSubscription s) => s.id), <String>[
          demoShareSyncAnimeId,
          demoShareSyncLocalId,
          demoShareSyncInvalidId,
        ]);
        final ShareSyncSubscription anime = subs[0];
        expect(anime.enabled, isTrue);
        expect(anime.hasPassword, isTrue);
        expect(anime.targets.single.kind, ShareSyncTargetKind.netdisk);
        expect(anime.conflictStrategy, ShareSyncConflictStrategy.versioned);
        expect(anime.pollConfig.mode, ShareSyncPollMode.interval);
        expect(anime.pollConfig.intervalSecs, 1800);
        expect(anime.includeRuleCount, 3);
        expect(anime.excludeRuleCount, 4);
        expect(anime.deleteMissing, isFalse);
        final ShareSyncSubscription local = subs[1];
        expect(local.hasPassword, isFalse);
        expect(local.targets, hasLength(2));
        expect(local.targets[0].kind, ShareSyncTargetKind.netdisk);
        expect(local.targets[1].kind, ShareSyncTargetKind.local);
        expect(local.targets[1].localPath, 'D:/ShareSync/Design');
        expect(local.targets[1].mode, ShareSyncLocalMode.shareDirect);
        expect(local.pollConfig.mode, ShareSyncPollMode.scheduled);
        expect(local.pollConfig.scheduleHour, 3);
        expect(local.pollConfig.scheduleMinute, 30);
        final ShareSyncSubscription invalid = subs[2];
        expect(invalid.enabled, isFalse);
        expect(invalid.linkInvalid, isTrue);
        expect(invalid.linkInvalidReason, isNotEmpty);
        expect(invalid.consecutiveLinkFailures, 5);
        expect(invalid.needsResume, isTrue);
        expect(invalid.deleteMissing, isTrue);
        expect(invalid.conflictStrategy, ShareSyncConflictStrategy.skip);
        expect(invalid.pollConfig.mode, ShareSyncPollMode.disabled);
        expect(invalid.pollConfig.enabled, isFalse);
        expect(invalid.targets.single.isLocal, isTrue);

        final Set<ShareSyncRunStatus> statuses = <ShareSyncRunStatus>{
          for (final List<ShareSyncRun> list in <List<ShareSyncRun>>[
            repo.runsOf(demoShareSyncAnimeId),
            repo.runsOf(demoShareSyncLocalId),
            repo.runsOf(demoShareSyncInvalidId),
          ])
            for (final ShareSyncRun run in list) run.status,
        };
        expect(
          statuses,
          containsAll(<ShareSyncRunStatus>[
            ShareSyncRunStatus.running,
            ShareSyncRunStatus.completed,
            ShareSyncRunStatus.completedWithErrors,
            ShareSyncRunStatus.failed,
            ShareSyncRunStatus.interrupted,
            ShareSyncRunStatus.cancelled,
          ]),
        );
        final ShareSyncRun running = repo.runsOf(demoShareSyncAnimeId).first;
        expect(running.isActive, isTrue);
        expect(running.phase, 'scanning');
        final ShareSyncRun partial = repo.runsOf(demoShareSyncLocalId).first;
        expect(partial.error, isNotEmpty);
        expect(partial.excludedTruncated, isTrue);
        expect(repo.itemsOf('run-anime-completed'), hasLength(12));
        expect(
          repo
              .itemsOf('run-anime-completed')
              .map((ShareSyncRunItem i) => i.rawAction)
              .toSet(),
          containsAll(<String>[
            'added',
            'modified',
            'removed',
            'skipped',
            'excluded',
          ]),
        );
        expect(
          repo
              .itemsOf('run-anime-completed')
              .map((ShareSyncRunItem i) => i.rawStatus)
              .toSet(),
          containsAll(<String>['completed', 'skipped', 'excluded']),
        );
        final List<ShareSyncSubtask> subtasks = repo.subtasksOf(
          demoShareSyncAnimeId,
        );
        expect(subtasks, hasLength(2));
        expect(subtasks.first.kind, 'download');
        expect(subtasks.first.progress, 25);
        expect(subtasks.first.speed, greaterThan(0));
        expect(subtasks.first.etaSeconds, 12);
        expect(repo.subtasksOf(demoShareSyncLocalId), hasLength(1));
        expect(repo.subtasksOf(demoShareSyncInvalidId), isEmpty);
      },
    );

    test(
      'seedDemo:false and explicit initial data are supported; listSubscriptions returns snapshot',
      () async {
        final FakeShareSyncRepository empty = FakeShareSyncRepository(
          seedDemo: false,
        );
        expect(await empty.listSubscriptions(), isEmpty);
        expect(empty.listSubscriptionsCalls, 1);
        final ShareSyncSubscription custom = demoShareSyncSubscriptions().first
            .copyWith(name: '自定义');
        final FakeShareSyncRepository seeded = FakeShareSyncRepository(
          initialSubscriptions: <ShareSyncSubscription>[custom],
          initialRuns: <String, List<ShareSyncRun>>{custom.id: repoRunList()},
        );
        final List<ShareSyncSubscription> result = await seeded
            .listSubscriptions();
        expect(result.single.name, '自定义');
        expect(seeded.runsOf(custom.id), hasLength(2));
        expect(seeded.subtasksOf(custom.id), isEmpty);
        seeded.replaceSubscriptions(<ShareSyncSubscription>[]);
        expect(seeded.subscriptions, isEmpty);
      },
    );

    test(
      'createSubscription records raw args, builds defaults and validates locally',
      () async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository(
          seedDemo: false,
        );
        final ShareSyncSubscription created = await repo.createSubscription(
          name: '  新订阅  ',
          shareUrl: '  https://pan.baidu.com/s/1new  ',
          password: '   ',
          target: const ShareSyncTarget(
            kind: ShareSyncTargetKind.netdisk,
            rawKind: 'netdisk',
            remotePath: '  /同步/新  ',
          ),
          conflictStrategy: ShareSyncConflictStrategy.versioned,
          deleteMissing: true,
        );
        expect(created.id, 'share-sync-97001');
        expect(created.name, '新订阅');
        expect(created.shareUrl, 'https://pan.baidu.com/s/1new');
        expect(created.password, isNull);
        expect(created.enabled, isTrue);
        expect(created.ownerUid, 10001);
        expect(created.targets.single.remotePath, '/同步/新');
        expect(created.conflictStrategy, ShareSyncConflictStrategy.versioned);
        expect(created.deleteMissing, isTrue);
        expect(created.pollConfig.mode, ShareSyncPollMode.interval);
        expect(created.pollConfig.intervalSecs, 1800);
        expect(created.pollConfig.enabled, isTrue);
        expect(created.createdAt, isNotNull);
        expect(created.updatedAt, isNotNull);
        expect(await repo.listSubscriptions(), hasLength(1));
        expect(repo.createCalls, 1);
        final FakeCreateShareSyncCall raw = repo.createHistory.single;
        expect(raw.name, '  新订阅  ');
        expect(raw.shareUrl, '  https://pan.baidu.com/s/1new  ');
        expect(raw.password, '   ');
        expect(raw.target.remotePath, '  /同步/新  ');
        expect(raw.pollIntervalSecs, isNull);

        final ShareSyncSubscription local = await repo.createSubscription(
          name: '本地',
          shareUrl: 'https://pan.baidu.com/s/1local',
          password: ' ab12 ',
          target: const ShareSyncTarget(
            kind: ShareSyncTargetKind.local,
            rawKind: 'local',
            localPath: r'D:\ShareSync\Local',
          ),
          conflictStrategy: ShareSyncConflictStrategy.overwrite,
          deleteMissing: false,
          pollIntervalSecs: 900,
        );
        expect(local.id, 'share-sync-97002');
        expect(local.password, 'ab12');
        expect(local.targets.single.localPath, r'D:\ShareSync\Local');
        expect(local.targets.single.kind, ShareSyncTargetKind.local);
        expect(local.pollConfig.intervalSecs, 900);
        expect(repo.createHistory.last.pollIntervalSecs, 900);

        Future<void> expectInvalid(Future<ShareSyncSubscription> future) =>
            expectLater(
              future,
              throwsA(
                isA<CoreException>().having(
                  (CoreException e) => e.code,
                  'code',
                  'invalid_argument',
                ),
              ),
            );
        await expectInvalid(
          repo.createSubscription(
            name: ' ',
            shareUrl: 'https://pan.baidu.com/s/1x',
            target: const ShareSyncTarget(
              kind: ShareSyncTargetKind.netdisk,
              rawKind: 'netdisk',
              remotePath: '/x',
            ),
            conflictStrategy: ShareSyncConflictStrategy.skip,
            deleteMissing: false,
          ),
        );
        await expectInvalid(
          repo.createSubscription(
            name: 'n',
            shareUrl: 'https://pan.baidu.com/s/1x',
            target: const ShareSyncTarget(
              kind: ShareSyncTargetKind.netdisk,
              rawKind: 'netdisk',
              remotePath: 'relative',
            ),
            conflictStrategy: ShareSyncConflictStrategy.skip,
            deleteMissing: false,
          ),
        );
        await expectInvalid(
          repo.createSubscription(
            name: 'n',
            shareUrl: 'https://pan.baidu.com/s/1x',
            target: const ShareSyncTarget(
              kind: ShareSyncTargetKind.local,
              rawKind: 'local',
              localPath: 'relative/path',
            ),
            conflictStrategy: ShareSyncConflictStrategy.skip,
            deleteMissing: false,
          ),
        );
        await expectInvalid(
          repo.createSubscription(
            name: 'n',
            shareUrl: 'https://pan.baidu.com/s/1x',
            target: const ShareSyncTarget(
              kind: ShareSyncTargetKind.netdisk,
              rawKind: 'netdisk',
              remotePath: '/x',
            ),
            conflictStrategy: ShareSyncConflictStrategy.skip,
            deleteMissing: false,
            pollIntervalSecs: 599,
          ),
        );
        expect(
          repo.createCalls,
          6,
          reason:
              'only the two successful calls mutated; failed calls still recorded',
        );
        expect(repo.subscriptions, hasLength(2));
      },
    );

    test(
      'updateSubscription applies provided fields, clears password and supports scripted errors',
      () async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository();
        final ShareSyncSubscription updated = await repo.updateSubscription(
          demoShareSyncAnimeId,
          const ShareSyncSubscriptionPatch(
            name: '新名称',
            clearPassword: true,
            conflictStrategy: ShareSyncConflictStrategy.skip,
            deleteMissing: true,
            enabled: false,
          ),
        );
        expect(updated.name, '新名称');
        expect(updated.password, isNull);
        expect(updated.conflictStrategy, ShareSyncConflictStrategy.skip);
        expect(updated.deleteMissing, isTrue);
        expect(updated.enabled, isFalse);
        expect(repo.subscriptions.first.name, '新名称');
        expect(repo.updateCalls, 1);
        expect(repo.updateHistory.single.id, demoShareSyncAnimeId);
        await expectLater(
          repo.updateSubscription(
            demoShareSyncAnimeId,
            const ShareSyncSubscriptionPatch(targets: <ShareSyncTarget>[]),
          ),
          throwsA(isA<CoreException>()),
        );
        await expectLater(
          repo.updateSubscription(
            'missing',
            const ShareSyncSubscriptionPatch(name: 'x'),
          ),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'not_found',
            ),
          ),
        );
        repo.updateError = const CoreException(
          code: 'invalid_argument',
          message: '更新失败',
          retryable: false,
        );
        await expectLater(
          repo.updateSubscription(
            demoShareSyncAnimeId,
            const ShareSyncSubscriptionPatch(name: '不会生效'),
          ),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '更新失败',
            ),
          ),
        );
        expect(repo.subscriptions.first.name, '新名称');
      },
    );

    test('setEnabled updates and records; missing/errors keep state', () async {
      final FakeShareSyncRepository repo = FakeShareSyncRepository();
      expect(await repo.setEnabled(demoShareSyncAnimeId, false), isFalse);
      expect(repo.subscriptions.first.enabled, isFalse);
      expect(repo.setEnabledCalls, 1);
      expect(repo.setEnabledHistory.single, (
        id: demoShareSyncAnimeId,
        enabled: false,
      ));
      expect(await repo.setEnabled(demoShareSyncAnimeId, true), isTrue);
      expect(repo.subscriptions.first.enabled, isTrue);
      await expectLater(
        repo.setEnabled('missing', true),
        throwsA(
          isA<CoreException>().having(
            (CoreException e) => e.code,
            'code',
            'not_found',
          ),
        ),
      );
      repo.setEnabledError = const CoreException(
        code: 'conflict',
        message: '启用失败',
        retryable: false,
      );
      await expectLater(
        repo.setEnabled(demoShareSyncAnimeId, false),
        throwsA(
          isA<CoreException>().having(
            (CoreException e) => e.message,
            'message',
            '启用失败',
          ),
        ),
      );
      expect(repo.subscriptions.first.enabled, isTrue);
    });

    test(
      'trigger creates a running run, rejects link_invalid, supports override and error script',
      () async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository();
        final ShareSyncTriggerResult result = await repo.trigger(
          demoShareSyncAnimeId,
        );
        expect(result.subscriptionId, demoShareSyncAnimeId);
        expect(result.triggered, isTrue);
        expect(result.runId, 'run-98001');
        expect(result.resumedExisting, isFalse);
        expect(result.pendingResume, isFalse);
        expect(repo.triggerIds, <String>[demoShareSyncAnimeId]);
        expect(repo.triggerCalls, 1);
        final ShareSyncRun newRun = repo.runsOf(demoShareSyncAnimeId).first;
        expect(newRun.id, 'run-98001');
        expect(newRun.isActive, isTrue);
        expect(newRun.phase, 'scanning');
        expect(newRun.startedAt, isNotNull);
        await expectLater(
          repo.trigger(demoShareSyncInvalidId),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'invalid_argument')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  contains('分享链接已失效'),
                ),
          ),
        );
        expect(
          repo.runsOf(demoShareSyncInvalidId).first.id,
          'run-invalid-failed',
        );
        final ShareSyncTriggerResult override = const ShareSyncTriggerResult(
          subscriptionId: demoShareSyncInvalidId,
          triggered: true,
          runId: 'run-existing',
          resumedExisting: true,
          pendingResume: true,
        );
        repo.triggerResultOverride = override;
        final ShareSyncTriggerResult overridden = await repo.trigger(
          demoShareSyncInvalidId,
        );
        expect(overridden.runId, 'run-existing');
        expect(overridden.resumedExisting, isTrue);
        expect(overridden.pendingResume, isTrue);
        repo.triggerResultOverride = null;
        repo.triggerError = const CoreException(
          code: 'conflict',
          message: '已有运行',
          retryable: false,
        );
        await expectLater(
          repo.trigger(demoShareSyncAnimeId),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '已有运行',
            ),
          ),
        );
        repo.triggerError = null;
        await expectLater(
          repo.trigger('missing'),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'not_found',
            ),
          ),
        );
      },
    );

    test(
      'resume clears link-invalid state, starts a run, and failure scripts do not mutate',
      () async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository();
        expect(repo.subscriptions[2].linkInvalid, isTrue);
        final ShareSyncResumeResult result = await repo.resume(
          demoShareSyncInvalidId,
        );
        expect(result.subscriptionId, demoShareSyncInvalidId);
        expect(result.resumed, isTrue);
        expect(repo.resumeCalls, 1);
        expect(repo.resumeIds, <String>[demoShareSyncInvalidId]);
        final ShareSyncSubscription resumed = repo.subscriptions[2];
        expect(resumed.linkInvalid, isFalse);
        expect(resumed.linkInvalidReason, isNull);
        expect(resumed.consecutiveLinkFailures, 0);
        expect(resumed.needsResume, isFalse);
        expect(
          resumed.enabled,
          isFalse,
          reason: 'Core resume does not enable the subscription',
        );
        expect(repo.runsOf(demoShareSyncInvalidId).first.isActive, isTrue);
        expect(repo.runsOf(demoShareSyncInvalidId).first.id, 'run-98001');
        repo.resumeError = const CoreException(
          code: 'invalid_argument',
          message: '恢复失败',
          retryable: false,
        );
        await expectLater(
          repo.resume(demoShareSyncLocalId),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '恢复失败',
            ),
          ),
        );
        repo.resumeError = null;
        await expectLater(
          repo.resume('missing'),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'not_found',
            ),
          ),
        );
      },
    );

    test(
      'cancelScan requires an active run matching runId, marks cancelled, clears subtasks, errors keep state',
      () async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository();
        final ShareSyncCancelResult result = await repo.cancelScan(
          demoShareSyncAnimeId,
          runId: 'run-anime-running',
        );
        expect(result.subscriptionId, demoShareSyncAnimeId);
        expect(result.runId, 'run-anime-running');
        expect(result.cancelled, isTrue);
        expect(repo.cancelCalls, 1);
        expect(repo.cancelHistory.single, (
          id: demoShareSyncAnimeId,
          runId: 'run-anime-running',
        ));
        final ShareSyncRun cancelled = repo.runsOf(demoShareSyncAnimeId).first;
        expect(cancelled.status, ShareSyncRunStatus.cancelled);
        expect(cancelled.finishedAt, isNotNull);
        expect(repo.subtasksOf(demoShareSyncAnimeId), isEmpty);
        // Second call without a running run -> conflict.
        await expectLater(
          repo.cancelScan(demoShareSyncAnimeId),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'conflict')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  contains('缺少 run_id'),
                ),
          ),
        );
        // Explicit non-active run -> conflict and state unchanged.
        await expectLater(
          repo.cancelScan(demoShareSyncAnimeId, runId: 'run-anime-completed'),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'conflict',
            ),
          ),
        );
        // Fake supports null runId when one running run exists (selects it).
        final FakeShareSyncRepository repo2 = FakeShareSyncRepository();
        final ShareSyncCancelResult byNull = await repo2.cancelScan(
          demoShareSyncAnimeId,
        );
        expect(byNull.runId, 'run-anime-running');
        expect(
          repo2.runsOf(demoShareSyncAnimeId).first.status,
          ShareSyncRunStatus.cancelled,
        );
        expect(repo2.cancelHistory.single.runId, isNull);
        final FakeShareSyncRepository repo3 = FakeShareSyncRepository();
        repo3.cancelError = const CoreException(
          code: 'conflict',
          message: '已进入执行阶段',
          retryable: false,
        );
        await expectLater(
          repo3.cancelScan(demoShareSyncAnimeId, runId: 'run-anime-running'),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '已进入执行阶段',
            ),
          ),
        );
        expect(repo3.runsOf(demoShareSyncAnimeId).first.isActive, isTrue);
        repo3.cancelError = null;
        await expectLater(
          repo3.cancelScan('missing', runId: 'x'),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'not_found',
            ),
          ),
        );
      },
    );

    test(
      'deleteSubscription removes config, runs, run items and subtasks; errors keep it',
      () async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository();
        final ShareSyncDeleteResult result = await repo.deleteSubscription(
          demoShareSyncAnimeId,
        );
        expect(result.deleted, demoShareSyncAnimeId);
        expect(repo.deleteCalls, 1);
        expect(repo.deleteIds, <String>[demoShareSyncAnimeId]);
        expect(
          repo.subscriptions.map((ShareSyncSubscription s) => s.id),
          isNot(contains(demoShareSyncAnimeId)),
        );
        expect(repo.runsOf(demoShareSyncAnimeId), isEmpty);
        expect(repo.itemsOf('run-anime-completed'), isEmpty);
        expect(repo.subtasksOf(demoShareSyncAnimeId), isEmpty);
        repo.deleteError = const CoreException(
          code: 'conflict',
          message: '删除失败',
          retryable: false,
        );
        await expectLater(
          repo.deleteSubscription(demoShareSyncLocalId),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '删除失败',
            ),
          ),
        );
        expect(
          repo.subscriptions.map((ShareSyncSubscription s) => s.id),
          contains(demoShareSyncLocalId),
        );
        repo.deleteError = null;
        await expectLater(
          repo.deleteSubscription('missing'),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'not_found',
            ),
          ),
        );
      },
    );

    test(
      'run history pagination, details, item filters, facets and subtask errors work in fake',
      () async {
        final FakeShareSyncRepository repo = FakeShareSyncRepository();
        final List<ShareSyncRun> first = await repo.listRuns(
          demoShareSyncAnimeId,
          page: 1,
          pageSize: 2,
        );
        expect(first.map((ShareSyncRun r) => r.id), <String>[
          'run-anime-running',
          'run-anime-completed',
        ]);
        final List<ShareSyncRun> second = await repo.listRuns(
          demoShareSyncAnimeId,
          page: 2,
          pageSize: 2,
        );
        expect(second.map((ShareSyncRun r) => r.id), <String>[
          'run-anime-failed',
        ]);
        expect(
          await repo.listRuns(demoShareSyncAnimeId, page: 3, pageSize: 2),
          isEmpty,
        );
        expect(repo.listRunsHistory, hasLength(3));
        await expectLater(
          repo.listRuns('missing'),
          throwsA(isA<CoreException>()),
        );
        repo.listRunsError = const CoreException(
          code: 'internal',
          message: '历史读取失败',
          retryable: true,
        );
        await expectLater(
          repo.listRuns(demoShareSyncAnimeId),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '历史读取失败',
            ),
          ),
        );

        final ShareSyncRunDetail detail = await repo.getRun(
          'run-anime-completed',
          page: 1,
          pageSize: 10,
        );
        expect(detail.run.id, 'run-anime-completed');
        expect(detail.items, hasLength(10));
        expect(detail.itemTotalCount, 12);
        expect(detail.itemPage, 1);
        expect(detail.itemPageSize, 10);
        expect(detail.facets.statusCounts['completed'], 9);
        expect(detail.facets.statusCounts['skipped'], 2);
        expect(detail.facets.statusCounts['excluded'], 1);
        expect(detail.facets.actionCounts['added'], 5);
        expect(detail.facets.actionCounts['modified'], 3);
        expect(repo.getRunHistory.single.page, 1);
        expect(repo.getRunHistory.single.pageSize, 10);
        final ShareSyncRunItemsPage page2 = await repo.listRunItems(
          'run-anime-completed',
          page: 2,
          pageSize: 10,
        );
        expect(page2.items.map((ShareSyncRunItem item) => item.id), <int>[
          11,
          12,
        ]);
        expect(page2.total, 12);
        expect(page2.page, 2);
        expect(page2.pageSize, 10);
        expect(page2.facets.actionCounts['excluded'], 1);
        final ShareSyncRunDetail failedOnly = await repo.getRun(
          'run-local-partial',
          status: 'FAILED',
        );
        expect(failedOnly.itemTotalCount, 2);
        expect(
          failedOnly.items.every(
            (ShareSyncRunItem i) => i.status == ShareSyncItemStatus.failed,
          ),
          isTrue,
        );
        expect(
          failedOnly.facets.statusCounts['failed'],
          2,
          reason: 'facets cover the whole run',
        );
        final ShareSyncRunDetail addedOnly = await repo.getRun(
          'run-anime-completed',
          action: ' added ',
          q: '第0',
          pageSize: 2,
        );
        expect(addedOnly.itemTotalCount, 5);
        expect(addedOnly.items, hasLength(2));
        expect(
          addedOnly.items.every(
            (ShareSyncRunItem i) => i.action == ShareSyncAction.added,
          ),
          isTrue,
        );
        final ShareSyncRunDetail actionSkip = await repo.getRun(
          'run-anime-completed',
          action: 'modified',
        );
        expect(actionSkip.items, hasLength(3));
        final ShareSyncRunDetail all = await repo.getRun(
          'run-anime-completed',
          status: 'all',
          action: 'all',
          q: '',
        );
        expect(all.itemTotalCount, 12);
        expect(all.items, hasLength(10));
        await expectLater(
          repo.getRun('missing'),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'not_found',
            ),
          ),
        );
        await expectLater(
          repo.getRun('run-anime-completed', page: 0),
          throwsA(isA<CoreException>()),
        );
        await expectLater(
          repo.listRunItems('missing'),
          throwsA(isA<CoreException>()),
        );
        await expectLater(
          repo.listRunItems('run-anime-completed', pageSize: 0),
          throwsA(isA<CoreException>()),
        );
        repo.getRunError = const CoreException(
          code: 'internal',
          message: '详情读取失败',
          retryable: true,
        );
        await expectLater(
          repo.getRun('run-anime-completed'),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '详情读取失败',
            ),
          ),
        );
        repo.getRunError = null;
        repo.listRunItemsError = const CoreException(
          code: 'internal',
          message: '明细分页失败',
          retryable: true,
        );
        await expectLater(
          repo.listRunItems('run-anime-completed', page: 2),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '明细分页失败',
            ),
          ),
        );

        final List<ShareSyncSubtask> subtasks = await repo.listSubtasks(
          demoShareSyncAnimeId,
        );
        expect(subtasks, hasLength(2));
        expect(repo.listSubtasksCalls, 1);
        expect(repo.listSubtasksIds.single, demoShareSyncAnimeId);
        repo.listSubtasksError = const CoreException(
          code: 'internal',
          message: '子任务不可用',
          retryable: true,
        );
        await expectLater(
          repo.listSubtasks(demoShareSyncAnimeId),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '子任务不可用',
            ),
          ),
        );
        await expectLater(
          repo.listSubtasks('missing'),
          throwsA(isA<CoreException>()),
        );
        // Run history still works even when subtasks are failing.
        repo.listSubtasksError = null;
        repo.listRunsError = null;
        expect(await repo.listRuns(demoShareSyncAnimeId), hasLength(3));
      },
    );

    test('previewCron and scripted latency/error behavior', () async {
      final FakeShareSyncRepository repo = FakeShareSyncRepository(
        latency: const Duration(milliseconds: 1),
      );
      final ShareSyncCronPreview valid = await repo.previewCron(
        ' */10 * * * * ',
        count: 3,
      );
      expect(valid.valid, isTrue);
      expect(valid.nextRuns, hasLength(3));
      expect(valid.description, '每 10 分钟');
      expect(repo.previewCronCalls, 1);
      expect(repo.previewCronHistory.single.expr, ' */10 * * * * ');
      expect(repo.previewCronHistory.single.count, 3);
      final ShareSyncCronPreview tooFrequent = await repo.previewCron(
        '* * * * *',
      );
      expect(tooFrequent.valid, isFalse);
      expect(tooFrequent.error, contains('600'));
      expect(tooFrequent.nextRuns, isEmpty);
      final ShareSyncCronPreview invalid = await repo.previewCron('bad');
      expect(invalid.valid, isFalse);
      expect(invalid.error, isNotEmpty);
      final ShareSyncCronPreview empty = await repo.previewCron('   ');
      expect(empty.valid, isFalse);
      repo.cronPreviewOverride = const ShareSyncCronPreview(
        valid: true,
        description: 'override',
        nextRuns: <String>['one'],
      );
      expect((await repo.previewCron('any')).description, 'override');
      repo.previewCronError = const CoreException(
        code: 'internal',
        message: 'cron 失败',
        retryable: true,
      );
      await expectLater(
        repo.previewCron('*/10 * * * *'),
        throwsA(
          isA<CoreException>().having(
            (CoreException e) => e.message,
            'message',
            'cron 失败',
          ),
        ),
      );
      repo.listSubscriptionsError = const CoreException(
        code: 'internal',
        message: '列表失败',
        retryable: true,
      );
      await expectLater(
        repo.listSubscriptions(),
        throwsA(
          isA<CoreException>().having(
            (CoreException e) => e.message,
            'message',
            '列表失败',
          ),
        ),
      );
      expect(repo.listSubscriptionsCalls, 1);
    });
  });
}

List<ShareSyncRun> repoRunList() => <ShareSyncRun>[
  ShareSyncRun(
    id: 'r1',
    startedAt: DateTime.utc(2026, 12, 18, 1),
    status: ShareSyncRunStatus.running,
    rawStatus: 'running',
  ),
  ShareSyncRun(
    id: 'r2',
    startedAt: DateTime.utc(2026, 12, 17, 1),
    finishedAt: DateTime.utc(2026, 12, 17, 1, 1),
    status: ShareSyncRunStatus.completed,
    rawStatus: 'completed',
  ),
];
