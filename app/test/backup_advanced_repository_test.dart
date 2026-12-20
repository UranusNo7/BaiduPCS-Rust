import 'dart:async';
import 'dart:convert';

import 'package:baidupcs_app/data/fake_backup_repository.dart';
import 'package:baidupcs_app/data/ffi/ffi_backup_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _responseConfig({
  String id = 'cfg-new',
  Map<String, dynamic>? watch,
  Map<String, dynamic>? poll,
  Map<String, dynamic>? filter,
  String? upload,
  String? download,
  String? sync,
  String? syncInit,
  String direction = 'upload',
}) {
  return <String, dynamic>{
    'id': id,
    'name': '高级备份',
    'local_path': r'D:\Docs',
    'remote_path': '/备份/文档',
    'direction': direction,
    'watch_config': watch ?? <String, dynamic>{'enabled': true, 'debounce_ms': 3000},
    'poll_config': poll ??
        <String, dynamic>{
          'enabled': true,
          'mode': 'interval',
          'interval_minutes': 30,
          'schedule_hour': null,
          'schedule_minute': null,
        },
    'filter_config': filter ??
        <String, dynamic>{
          'include_extensions': <String>[],
          'exclude_extensions': <String>[],
          'exclude_directories': <String>[],
          'max_file_size': 0,
          'min_file_size': 0,
        },
    'encrypt_enabled': false,
    'upload_conflict_strategy': upload,
    'download_conflict_strategy': download,
    'sync_conflict_strategy': sync,
    'sync_init_mode': syncInit,
    'enabled': true,
    'created_at': '2026-12-19T01:00:00Z',
    'updated_at': '2026-12-19T01:00:00Z',
    'owner_uid': 10001,
  };
}

String _outcomeRaw(Map<String, dynamic> config) => jsonEncode(
  <String, dynamic>{
    'config': config,
    'warnings': <String>[],
  },
);

Map<String, dynamic> _baseRequest(String direction) => <String, dynamic>{
  'name': '高级备份',
  'local_path': r'D:\Docs',
  'remote_path': '/备份/文档',
  'direction': direction,
  'encrypt_enabled': false,
};

void main() {
  group('FfiBackupRepository createConfig advanced options', () {
    test(
      'sends full watch/poll/filter maps (incl. unknown extras) and only the supplied direction-relevant strategy fields; omitted advanced args keep minimal JSON',
      () async {
        final List<Map<String, dynamic>> payloads = <Map<String, dynamic>>[];
        final FfiBackupRepository repo = FfiBackupRepository(
          api: FfiBackupApi(
            createConfig: ({required String requestJson}) async {
              final Map<String, dynamic> req =
                  jsonDecode(requestJson) as Map<String, dynamic>;
              payloads.add(req);
              return _outcomeRaw(
                _responseConfig(
                  id: 'cfg-${payloads.length}',
                  direction: req['direction'] as String,
                  upload: req['upload_conflict_strategy'] as String?,
                  download: req['download_conflict_strategy'] as String?,
                  sync: req['sync_conflict_strategy'] as String?,
                  syncInit: req['sync_init_mode'] as String?,
                ),
              );
            },
          ),
        );

        final BackupCreateOutcome uploadOutcome = await repo.createConfig(
          name: '  高级备份  ',
          localPath: r'  D:\Docs  ',
          remotePath: '  /备份/文档  ',
          direction: BackupDirection.upload,
          encryptEnabled: false,
          watchConfig: const <String, dynamic>{
            'enabled': true,
            'debounce_ms': 5000,
            'future_watch': 'keep',
          },
          pollConfig: const <String, dynamic>{
            'enabled': true,
            'mode': 'scheduled',
            'interval_minutes': 45,
            'schedule_hour': 4,
            'schedule_minute': 35,
            'future_poll': 'keep',
          },
          filterConfig: const <String, dynamic>{
            'include_extensions': <String>['jpg', 'png'],
            'exclude_extensions': <String>['tmp'],
            'exclude_directories': <String>['缓存'],
            'max_file_size': 10485760,
            'min_file_size': 1024,
            'future_filter': 'keep',
          },
          uploadConflictStrategy: 'overwrite',
        );
        expect(uploadOutcome.config.id, 'cfg-1');
        expect(payloads[0], <String, dynamic>{
          ..._baseRequest('upload'),
          'watch_config': <String, dynamic>{
            'enabled': true,
            'debounce_ms': 5000,
            'future_watch': 'keep',
          },
          'poll_config': <String, dynamic>{
            'enabled': true,
            'mode': 'scheduled',
            'interval_minutes': 45,
            'schedule_hour': 4,
            'schedule_minute': 35,
            'future_poll': 'keep',
          },
          'filter_config': <String, dynamic>{
            'include_extensions': <String>['jpg', 'png'],
            'exclude_extensions': <String>['tmp'],
            'exclude_directories': <String>['缓存'],
            'max_file_size': 10485760,
            'min_file_size': 1024,
            'future_filter': 'keep',
          },
          'upload_conflict_strategy': 'overwrite',
        });

        await repo.createConfig(
          name: '下载备份',
          localPath: r'D:\Downloads',
          remotePath: '/下载',
          direction: BackupDirection.download,
          encryptEnabled: false,
          watchConfig: const <String, dynamic>{
            'enabled': false,
            'debounce_ms': 3000,
          },
          pollConfig: const <String, dynamic>{
            'enabled': false,
            'mode': 'disabled',
            'interval_minutes': 30,
            'schedule_hour': null,
            'schedule_minute': null,
          },
          filterConfig: const <String, dynamic>{
            'include_extensions': <String>[],
            'exclude_extensions': <String>[],
            'exclude_directories': <String>[],
            'max_file_size': 0,
            'min_file_size': 0,
          },
          downloadConflictStrategy: 'auto_rename',
        );
        final Map<String, dynamic> downloadReq = payloads[1];
        expect(downloadReq['name'], '下载备份');
        expect(downloadReq['direction'], 'download');
        expect(downloadReq['watch_config'], <String, dynamic>{
          'enabled': false,
          'debounce_ms': 3000,
        });
        expect(downloadReq['poll_config'], <String, dynamic>{
          'enabled': false,
          'mode': 'disabled',
          'interval_minutes': 30,
          'schedule_hour': null,
          'schedule_minute': null,
        });
        expect(downloadReq['download_conflict_strategy'], 'auto_rename');
        for (final String key in <String>[
          'upload_conflict_strategy',
          'sync_conflict_strategy',
          'sync_init_mode',
        ]) {
          expect(downloadReq.containsKey(key), isFalse, reason: key);
        }

        await repo.createConfig(
          name: '同步备份',
          localPath: r'D:\Sync',
          remotePath: '/同步',
          direction: BackupDirection.sync,
          encryptEnabled: false,
          watchConfig: const <String, dynamic>{
            'enabled': true,
            'debounce_ms': 3000,
          },
          pollConfig: const <String, dynamic>{
            'enabled': true,
            'mode': 'interval',
            'interval_minutes': 60,
            'schedule_hour': null,
            'schedule_minute': null,
          },
          filterConfig: const <String, dynamic>{
            'include_extensions': <String>['md'],
            'exclude_extensions': <String>[],
            'exclude_directories': <String>[],
            'max_file_size': 0,
            'min_file_size': 0,
          },
          syncConflictStrategy: 'local_wins',
          syncInitMode: 'adopt_both_sides',
        );
        final Map<String, dynamic> syncReq = payloads[2];
        expect(syncReq['sync_conflict_strategy'], 'local_wins');
        expect(syncReq['sync_init_mode'], 'adopt_both_sides');
        for (final String key in <String>[
          'upload_conflict_strategy',
          'download_conflict_strategy',
        ]) {
          expect(syncReq.containsKey(key), isFalse, reason: key);
        }
        expect(
          (syncReq['filter_config'] as Map<String, dynamic>)['include_extensions'],
          <String>['md'],
        );

        // Legacy/minimal caller remains a five-field request.
        await repo.createConfig(
          name: '旧调用',
          localPath: r'D:\Old',
          remotePath: '/旧',
          direction: BackupDirection.upload,
          encryptEnabled: false,
        );
        expect(payloads.last.keys.toSet(), <String>{
          'name',
          'local_path',
          'remote_path',
          'direction',
          'encrypt_enabled',
        });
      },
    );
  });

  group('FakeBackupRepository advanced create/update', () {
    test(
      'create records complete advanced args, applies normalized fields + nested raw extras, and still supports legacy defaults + deterministic createGate/error',
      () async {
        final FakeBackupRepository repo = FakeBackupRepository(
          seedDemo: false,
          latency: Duration.zero,
        );
        final BackupCreateOutcome created = await repo.createConfig(
          name: '  高级同步  ',
          localPath: r'  D:\SyncAdv  ',
          remotePath: '  /同步高级  ',
          direction: BackupDirection.sync,
          encryptEnabled: false,
          watchConfig: const <String, dynamic>{
            'enabled': false,
            'debounce_ms': 4500,
            'future_watch': 'keep-watch',
          },
          pollConfig: const <String, dynamic>{
            'enabled': true,
            'mode': 'scheduled',
            'interval_minutes': 45,
            'schedule_hour': 7,
            'schedule_minute': 15,
            'future_poll': 'keep-poll',
          },
          filterConfig: const <String, dynamic>{
            'include_extensions': <String>['jpg', ' png ', '', 'jpg'],
            'exclude_extensions': <String>['tmp'],
            'exclude_directories': <String>['缓存', 'node_modules'],
            'max_file_size': 1000,
            'min_file_size': 100,
            'future_filter': 'keep-filter',
          },
          uploadConflictStrategy: 'overwrite',
          downloadConflictStrategy: 'skip',
          syncConflictStrategy: 'local_wins',
          syncInitMode: 'adopt_both_sides',
        );
        final FakeCreateBackupCall call = repo.createHistory.single;
        expect(call.watchConfig, <String, dynamic>{
          'enabled': false,
          'debounce_ms': 4500,
          'future_watch': 'keep-watch',
        });
        expect(call.pollConfig?['mode'], 'scheduled');
        expect(call.filterConfig?['include_extensions'], <String>[
          'jpg',
          ' png ',
          '',
          'jpg',
        ]);
        expect(call.uploadConflictStrategy, 'overwrite');
        expect(call.downloadConflictStrategy, 'skip');
        expect(call.syncConflictStrategy, 'local_wins');
        expect(call.syncInitMode, 'adopt_both_sides');

        final BackupConfig config = created.config;
        expect(config.name, '高级同步');
        expect(config.localPath, r'D:\SyncAdv');
        expect(config.remotePath, '/同步高级');
        expect(config.direction, BackupDirection.sync);
        expect(config.watchEnabled, isFalse);
        expect(config.watchDebounceMs, 4500);
        expect(config.pollEnabled, isTrue);
        expect(config.pollMode, 'scheduled');
        expect(config.pollIntervalMinutes, 45);
        expect(config.pollScheduleHour, 7);
        expect(config.pollScheduleMinute, 15);
        expect(config.filterIncludeExtensions, <String>['jpg', 'png', 'jpg']);
        expect(config.filterExcludeExtensions, <String>['tmp']);
        expect(config.filterExcludeDirectories, <String>['缓存', 'node_modules']);
        expect(config.maxFileSizeBytes, 1000);
        expect(config.minFileSizeBytes, 100);
        expect(config.uploadConflictStrategy, 'overwrite');
        expect(config.downloadConflictStrategy, 'skip');
        expect(config.syncConflictStrategy, 'local_wins');
        expect(config.syncInitMode, 'adopt_both_sides');
        expect(config.needsFullSync, isTrue);
        expect(
          (config.rawMap['watch_config'] as Map<String, dynamic>)['future_watch'],
          'keep-watch',
        );
        expect(
          (config.rawMap['poll_config'] as Map<String, dynamic>)['future_poll'],
          'keep-poll',
        );
        expect(
          (config.rawMap['poll_config'] as Map<String, dynamic>)['schedule_hour'],
          7,
        );
        expect(
          (config.rawMap['filter_config'] as Map<String, dynamic>)['future_filter'],
          'keep-filter',
        );
        expect(config.rawMap['unknown_future_field'], isNull);

        // No-arg legacy call keeps Core-aligned defaults (upload defaults).
        final BackupCreateOutcome legacy = await repo.createConfig(
          name: '默认上传',
          localPath: r'D:\Default',
          remotePath: '/默认',
          direction: BackupDirection.upload,
          encryptEnabled: false,
        );
        expect(repo.createHistory.last.watchConfig, isNull);
        expect(repo.createHistory.last.pollConfig, isNull);
        expect(repo.createHistory.last.filterConfig, isNull);
        expect(repo.createHistory.last.uploadConflictStrategy, isNull);
        expect(legacy.config.watchEnabled, isTrue);
        expect(legacy.config.watchDebounceMs, 3000);
        expect(legacy.config.pollEnabled, isTrue);
        expect(legacy.config.pollMode, 'interval');
        expect(legacy.config.pollIntervalMinutes, 30);
        expect(legacy.config.pollScheduleHour, isNull);
        expect(legacy.config.pollScheduleMinute, isNull);
        expect(legacy.config.filterIncludeExtensions, isEmpty);
        expect(legacy.config.filterExcludeExtensions, isEmpty);
        expect(legacy.config.filterExcludeDirectories, isEmpty);
        expect(legacy.config.maxFileSizeBytes, 0);
        expect(legacy.config.minFileSizeBytes, 0);
        expect(legacy.config.uploadConflictStrategy, 'smart_dedup');
        expect(legacy.config.downloadConflictStrategy, isNull);
        expect(legacy.config.syncConflictStrategy, isNull);
        expect(legacy.config.syncInitMode, isNull);

        // Gate holds creation after call/history recording; no optimistic
        // append; error after gate leaves config list untouched.
        final int countBeforeGate = repo.configs.length;
        final Completer<void> gate = Completer<void>();
        repo.createGate = gate;
        final Future<BackupCreateOutcome> pending = repo.createConfig(
          name: '门控',
          localPath: r'D:\Gate',
          remotePath: '/门控',
          direction: BackupDirection.upload,
          encryptEnabled: false,
        );
        await Future<void>.delayed(Duration.zero);
        expect(repo.createConfigCalls, 3);
        expect(repo.createHistory, hasLength(3));
        expect(repo.configs, hasLength(countBeforeGate));
        gate.complete();
        final BackupCreateOutcome gated = await pending;
        expect(gated.config.name, '门控');
        expect(repo.configs, hasLength(countBeforeGate + 1));
        repo.createGate = null;

        final int afterGate = repo.configs.length;
        repo.createError = const CoreException(
          code: 'invalid_argument',
          message: '下载备份不支持文件监听',
          retryable: false,
        );
        await expectLater(
          repo.createConfig(
            name: '失败',
            localPath: r'D:\Fail',
            remotePath: '/失败',
            direction: BackupDirection.download,
            encryptEnabled: false,
            watchConfig: const <String, dynamic>{
              'enabled': true,
              'debounce_ms': 3000,
            },
          ),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'invalid_argument')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '下载备份不支持文件监听',
                ),
          ),
        );
        expect(repo.configs, hasLength(afterGate));
        expect(repo.createHistory.last.watchConfig?['enabled'], isTrue);
      },
    );

    test(
      'update merges unknown nested raw keys when a group is sent, preserves top-level unknown fields, and applies complete poll/strategy patches; empty patch still rejects',
      () async {
        final BackupConfig initial = BackupConfig(
          id: 'cfg-raw',
          name: '原始配置',
          localPath: r'D:\Raw',
          remotePath: '/Raw',
          direction: BackupDirection.upload,
          rawDirection: 'future_direction_raw',
          watchEnabled: true,
          watchDebounceMs: 3000,
          pollEnabled: true,
          pollMode: 'interval',
          pollIntervalMinutes: 30,
          uploadConflictStrategy: 'smart_dedup',
          enabled: true,
          createdAt: DateTime.utc(2026, 12, 19, 1),
          updatedAt: DateTime.utc(2026, 12, 19, 1),
          ownerUid: 10001,
          rawMap: const <String, dynamic>{
            'id': 'cfg-raw',
            'future_top': 'keep-top',
            'watch_config': <String, dynamic>{
              'enabled': true,
              'debounce_ms': 3000,
              'future_watch': 'keep-watch',
            },
            'poll_config': <String, dynamic>{
              'enabled': true,
              'mode': 'interval',
              'interval_minutes': 30,
              'schedule_hour': null,
              'schedule_minute': null,
              'future_poll': 'keep-poll',
            },
            'filter_config': <String, dynamic>{
              'include_extensions': <String>[],
              'exclude_extensions': <String>[],
              'exclude_directories': <String>[],
              'max_file_size': 0,
              'min_file_size': 0,
              'future_filter': 'keep-filter',
            },
          },
        );
        final FakeBackupRepository repo = FakeBackupRepository(
          seedDemo: false,
          latency: Duration.zero,
          initialConfigs: <BackupConfig>[initial],
        );

        final BackupConfig watchUpdated = await repo.updateConfig(
          'cfg-raw',
          const BackupConfigPatch(
            watchConfig: <String, dynamic>{
              'enabled': false,
              'debounce_ms': 4500,
            },
          ),
        );
        expect(watchUpdated.watchEnabled, isFalse);
        expect(watchUpdated.watchDebounceMs, 4500);
        expect(
          (watchUpdated.rawMap['watch_config'] as Map<String, dynamic>)['future_watch'],
          'keep-watch',
        );
        expect(watchUpdated.rawMap['future_top'], 'keep-top');

        final BackupConfig pollUpdated = await repo.updateConfig(
          'cfg-raw',
          const BackupConfigPatch(
            pollConfig: <String, dynamic>{
              'enabled': true,
              'mode': 'scheduled',
              'interval_minutes': 60,
              'schedule_hour': 4,
              'schedule_minute': 5,
            },
          ),
        );
        expect(pollUpdated.pollMode, 'scheduled');
        expect(pollUpdated.pollIntervalMinutes, 60);
        expect(pollUpdated.pollScheduleHour, 4);
        expect(pollUpdated.pollScheduleMinute, 5);
        expect(
          (pollUpdated.rawMap['poll_config'] as Map<String, dynamic>)['future_poll'],
          'keep-poll',
        );
        expect(
          (pollUpdated.rawMap['poll_config'] as Map<String, dynamic>)['schedule_hour'],
          4,
        );

        final BackupConfig filterUpdated = await repo.updateConfig(
          'cfg-raw',
          const BackupConfigPatch(
            filterConfig: <String, dynamic>{
              'include_extensions': <String>['md', ' txt ', '', 'md'],
              'exclude_extensions': <String>['tmp'],
              'exclude_directories': <String>[' 缓存 ', 'node_modules', ''],
              'max_file_size': 2048,
              'min_file_size': 16,
            },
            uploadConflictStrategy: 'overwrite',
          ),
        );
        expect(filterUpdated.filterIncludeExtensions, <String>['md', 'txt', 'md']);
        expect(filterUpdated.filterExcludeExtensions, <String>['tmp']);
        expect(filterUpdated.filterExcludeDirectories, <String>[
          '缓存',
          'node_modules',
        ]);
        expect(filterUpdated.maxFileSizeBytes, 2048);
        expect(filterUpdated.minFileSizeBytes, 16);
        expect(filterUpdated.uploadConflictStrategy, 'overwrite');
        expect(
          (filterUpdated.rawMap['filter_config'] as Map<String, dynamic>)['future_filter'],
          'keep-filter',
        );
        expect(filterUpdated.rawMap['future_top'], 'keep-top');
        expect(filterUpdated.rawDirection, 'future_direction_raw');

        await expectLater(
          repo.updateConfig('cfg-raw', const BackupConfigPatch()),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '没有需要更新的字段',
            ),
          ),
        );
        expect(repo.configs.single.uploadConflictStrategy, 'overwrite');
      },
    );
  });

  group('BackupConfig parsing advanced fields / unknown values', () {
    test(
      'parses full advanced config, preserves unknown enum strings and nested raw extras; unknown strategies do not crash or get rewritten by unrelated Fake updates',
      () async {
        final Map<String, dynamic> json = <String, dynamic>{
          'id': 'cfg-future',
          'name': '未来配置',
          'local_path': r'D:\Future',
          'remote_path': '/Future',
          'direction': 'sync',
          'watch_config': <String, dynamic>{
            'enabled': true,
            'debounce_ms': 4200,
            'future_watch': 'watch-x',
          },
          'poll_config': <String, dynamic>{
            'enabled': true,
            'mode': 'future_mode',
            'interval_minutes': 50,
            'schedule_hour': 99,
            'schedule_minute': 88,
            'future_poll': 'poll-x',
          },
          'filter_config': <String, dynamic>{
            'include_extensions': <String>['md'],
            'exclude_extensions': <String>['tmp'],
            'exclude_directories': <String>['cache'],
            'max_file_size': 4096,
            'min_file_size': 32,
            'future_filter': 'filter-x',
          },
          'encrypt_enabled': false,
          'upload_conflict_strategy': 'future_upload',
          'download_conflict_strategy': 'future_download',
          'sync_conflict_strategy': 'future_sync',
          'sync_init_mode': 'future_init',
          'enabled': true,
          'created_at': '2026-12-19T01:00:00Z',
          'updated_at': '2026-12-19T01:00:00Z',
          'owner_uid': 10001,
          'future_top': 'top-x',
        };
        final BackupConfig parsed = parseBackupConfigJson(jsonEncode(json));
        expect(parsed.watchEnabled, isTrue);
        expect(parsed.watchDebounceMs, 4200);
        expect(parsed.pollEnabled, isTrue);
        expect(parsed.pollMode, 'future_mode');
        expect(parsed.pollIntervalMinutes, 50);
        expect(parsed.pollScheduleHour, 99);
        expect(parsed.pollScheduleMinute, 88);
        expect(parsed.filterIncludeExtensions, <String>['md']);
        expect(parsed.filterExcludeExtensions, <String>['tmp']);
        expect(parsed.filterExcludeDirectories, <String>['cache']);
        expect(parsed.maxFileSizeBytes, 4096);
        expect(parsed.minFileSizeBytes, 32);
        expect(parsed.uploadConflictStrategy, 'future_upload');
        expect(parsed.downloadConflictStrategy, 'future_download');
        expect(parsed.syncConflictStrategy, 'future_sync');
        expect(parsed.syncInitMode, 'future_init');
        expect(parsed.rawMap['future_top'], 'top-x');
        expect(
          (parsed.rawMap['watch_config'] as Map<String, dynamic>)['future_watch'],
          'watch-x',
        );
        expect(
          (parsed.rawMap['poll_config'] as Map<String, dynamic>)['future_poll'],
          'poll-x',
        );
        expect(
          (parsed.rawMap['filter_config'] as Map<String, dynamic>)['future_filter'],
          'filter-x',
        );

        final FakeBackupRepository repo = FakeBackupRepository(
          seedDemo: false,
          latency: Duration.zero,
          initialConfigs: <BackupConfig>[parsed],
        );
        final BackupConfig renamed = await repo.updateConfig(
          'cfg-future',
          const BackupConfigPatch(name: '只改名'),
        );
        expect(renamed.name, '只改名');
        expect(renamed.uploadConflictStrategy, 'future_upload');
        expect(renamed.syncConflictStrategy, 'future_sync');
        expect(renamed.syncInitMode, 'future_init');
        expect(renamed.pollMode, 'future_mode');
        expect(renamed.rawMap['future_top'], 'top-x');
        expect(
          (renamed.rawMap['poll_config'] as Map<String, dynamic>)['future_poll'],
          'poll-x',
        );
      },
    );
  });
}
