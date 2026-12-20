import 'dart:async';
import 'dart:convert';

import 'package:baidupcs_app/data/fake_backup_repository.dart';
import 'package:baidupcs_app/data/ffi/ffi_backup_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter_test/flutter_test.dart';

String _configJson({
  String id = 'cfg-1',
  String name = '更新后的配置',
  String localPath = r'D:\NewDocs',
  String remotePath = '/新备份目录',
  String direction = 'upload',
  bool encryptEnabled = true,
  bool enabled = true,
  Object? unknownFuture = '保留我',
}) {
  return jsonEncode(<String, dynamic>{
    'id': id,
    'name': name,
    'local_path': localPath,
    'remote_path': remotePath,
    'direction': direction,
    'encrypt_enabled': encryptEnabled,
    'enabled': enabled,
    'watch_config': <String, dynamic>{'enabled': true, 'debounce_ms': 5000},
    'poll_config': <String, dynamic>{
      'enabled': true,
      'mode': 'interval',
      'interval_minutes': 45,
    },
    'filter_config': <String, dynamic>{
      'include_extensions': <String>['pdf'],
      'exclude_extensions': <String>['tmp'],
      'exclude_directories': <String>['缓存'],
      'max_file_size': 1000,
      'min_file_size': 10,
    },
    'upload_conflict_strategy': 'smart_dedup',
    'sync_init_mode': 'auto_detect',
    'needs_full_sync': true,
    'created_at': '2026-12-15T01:00:00Z',
    'updated_at': '2026-12-18T02:00:00Z',
    'owner_uid': 10001,
    'unknown_future_field': unknownFuture,
  });
}

void main() {
  group('FfiBackupRepository.updateConfig', () {
    test('sends only changed mutable fields and never direction/encrypt/other untouched fields', () async {
      final List<String> ids = <String>[];
      final List<Map<String, dynamic>> payloads = <Map<String, dynamic>>[];
      final FfiBackupRepository repo = FfiBackupRepository(
        api: FfiBackupApi(
          updateConfig:
              ({required String configId, required String requestJson}) async {
                ids.add(configId);
                payloads.add(jsonDecode(requestJson) as Map<String, dynamic>);
                return _configJson(id: configId);
              },
        ),
      );

      final BackupConfig updated = await repo.updateConfig(
        '  cfg-1  ',
        const BackupConfigPatch(
          name: '  新名称  ',
          localPath: r'  D:\NewDocs  ',
          remotePath: '  /新备份目录  ',
        ),
      );
      expect(ids, <String>['cfg-1']);
      expect(payloads.single, <String, dynamic>{
        'name': '新名称',
        'local_path': r'D:\NewDocs',
        'remote_path': '/新备份目录',
      });
      expect(payloads.single.containsKey('direction'), isFalse);
      expect(payloads.single.containsKey('encrypt_enabled'), isFalse);
      expect(payloads.single.containsKey('owner_uid'), isFalse);
      expect(payloads.single.containsKey('watch_config'), isFalse);
      expect(payloads.single.containsKey('poll_config'), isFalse);
      expect(payloads.single.containsKey('filter_config'), isFalse);
      expect(payloads.single.containsKey('enabled'), isFalse);

      expect(updated.id, 'cfg-1');
      expect(updated.name, '更新后的配置');
      expect(updated.localPath, r'D:\NewDocs');
      expect(updated.remotePath, '/新备份目录');
      // Immutable / untouched fields come from Core's returned config.
      expect(updated.direction, BackupDirection.upload);
      expect(updated.encryptEnabled, isTrue);
      expect(updated.enabled, isTrue);
      expect(updated.watchDebounceMs, 5000);
      expect(updated.pollIntervalMinutes, 45);
      expect(updated.maxFileSizeBytes, 1000);
      expect(updated.uploadConflictStrategy, 'smart_dedup');
      expect(updated.syncInitMode, 'auto_detect');
      expect(updated.needsFullSync, isTrue);
      expect(updated.createdAt, DateTime.utc(2026, 12, 15, 1));
      expect(updated.updatedAt, DateTime.utc(2026, 12, 18, 2));
      expect(updated.ownerUid, 10001);
      expect(
        updated.rawMap['unknown_future_field'],
        '保留我',
      );

      // Minimal single-field patch sends exactly one key.
      await repo.updateConfig(
        'cfg-1',
        const BackupConfigPatch(name: '仅改名'),
      );
      expect(payloads.last, <String, dynamic>{'name': '仅改名'});
    });

    test('serializes optional advanced patch fields without injecting direction/encryption', () async {
      final List<Map<String, dynamic>> payloads = <Map<String, dynamic>>[];
      final FfiBackupRepository repo = FfiBackupRepository(
        api: FfiBackupApi(
          updateConfig:
              ({required String configId, required String requestJson}) async {
                payloads.add(jsonDecode(requestJson) as Map<String, dynamic>);
                return _configJson(id: configId);
              },
        ),
      );
      await repo.updateConfig(
        'cfg-1',
        const BackupConfigPatch(
          watchConfig: <String, dynamic>{'enabled': false, 'debounce_ms': 800},
          pollConfig: <String, dynamic>{
            'enabled': true,
            'mode': 'interval',
            'interval_minutes': 60,
          },
          filterConfig: <String, dynamic>{
            'include_extensions': <String>['md'],
            'exclude_extensions': <String>[],
            'exclude_directories': <String>[],
            'max_file_size': 0,
            'min_file_size': 0,
          },
          uploadConflictStrategy: 'auto_rename',
          downloadConflictStrategy: 'skip',
          syncConflictStrategy: 'newer_wins',
          syncInitMode: 'full_sync',
          enabled: false,
        ),
      );
      expect(payloads.single.keys, <String>[
        'watch_config',
        'poll_config',
        'filter_config',
        'upload_conflict_strategy',
        'download_conflict_strategy',
        'sync_conflict_strategy',
        'sync_init_mode',
        'enabled',
      ]);
      expect(payloads.single.containsKey('direction'), isFalse);
      expect(payloads.single.containsKey('encrypt_enabled'), isFalse);
      expect(payloads.single['enabled'], isFalse);
    });

    test('rejects blank id, blank field values and empty patch locally without calling FFI', () async {
      int calls = 0;
      final FfiBackupRepository repo = FfiBackupRepository(
        api: FfiBackupApi(
          updateConfig:
              ({required String configId, required String requestJson}) async {
                calls++;
                return _configJson();
              },
        ),
      );
      final List<Future<BackupConfig> Function()> invalidCalls =
          <Future<BackupConfig> Function()>[
            () => repo.updateConfig('   ', const BackupConfigPatch(name: 'x')),
            () => repo.updateConfig(
              'cfg-1',
              const BackupConfigPatch(name: '   '),
            ),
            () => repo.updateConfig(
              'cfg-1',
              const BackupConfigPatch(localPath: '  '),
            ),
            () => repo.updateConfig(
              'cfg-1',
              const BackupConfigPatch(remotePath: '\t'),
            ),
            () => repo.updateConfig(
              'cfg-1',
              const BackupConfigPatch(),
            ),
          ];
      for (final Future<BackupConfig> Function() call in invalidCalls) {
        await expectLater(
          call(),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'invalid_argument')
                .having((CoreException e) => e.retryable, 'retryable', false),
          ),
        );
      }
      expect(calls, 0);
    });

    test('preserves BridgeError code/message/retryable for Core path/running restrictions and JSON errors', () async {
      const String restrictedMessage =
          '备份配置创建后不可修改本地目录，如需更换目录请新建备份配置';
      final FfiBackupRepository restricted = FfiBackupRepository(
        api: FfiBackupApi(
          updateConfig:
              ({required String configId, required String requestJson}) async {
                throw const rust.BridgeError(
                  code: 'invalid_argument',
                  message: restrictedMessage,
                  retryable: false,
                );
              },
        ),
      );
      await expectLater(
        restricted.updateConfig(
          'cfg-1',
          const BackupConfigPatch(localPath: r'D:\Elsewhere'),
        ),
        throwsA(
          isA<CoreException>()
              .having((CoreException e) => e.code, 'code', 'invalid_argument')
              .having((CoreException e) => e.message, 'message', restrictedMessage)
              .having((CoreException e) => e.retryable, 'retryable', false),
        ),
      );

      final FfiBackupRepository malformed = FfiBackupRepository(
        api: FfiBackupApi(
          updateConfig:
              ({required String configId, required String requestJson}) async =>
                  'not-json',
        ),
      );
      await expectLater(
        malformed.updateConfig('cfg-1', const BackupConfigPatch(name: 'x')),
        throwsA(
          isA<CoreException>().having(
            (CoreException e) => e.code,
            'code',
            'backup_invalid',
          ),
        ),
      );
    });
  });

  group('FakeBackupRepository.updateConfig', () {
    test('applies patch, preserves untouched fields/raw extras/direction/encrypt, records call', () async {
      final FakeBackupRepository repo = FakeBackupRepository(
        latency: Duration.zero,
        initialConfigs: <BackupConfig>[
          BackupConfig(
            id: 'cfg-1',
            name: '旧名称',
            localPath: r'D:\Old',
            remotePath: '/旧目录',
            direction: BackupDirection.sync,
            rawDirection: 'sync',
            watchEnabled: true,
            watchDebounceMs: 3200,
            pollEnabled: true,
            pollMode: 'interval',
            pollIntervalMinutes: 35,
            filterIncludeExtensions: const <String>['pdf'],
            filterExcludeExtensions: const <String>['tmp'],
            filterExcludeDirectories: const <String>['缓存'],
            maxFileSizeBytes: 999,
            minFileSizeBytes: 11,
            encryptEnabled: true,
            uploadConflictStrategy: 'smart_dedup',
            downloadConflictStrategy: 'skip',
            syncConflictStrategy: 'newer_wins',
            syncInitMode: 'auto_detect',
            needsFullSync: true,
            enabled: true,
            createdAt: DateTime.utc(2026, 12, 15, 1),
            updatedAt: DateTime.utc(2026, 12, 17, 2),
            ownerUid: 10001,
            rawMap: const <String, dynamic>{
              'id': 'cfg-1',
              'direction': 'sync',
              'encrypt_enabled': true,
              'unknown_extra': 'keep-me',
            },
          ),
        ],
      );
      final BackupConfig updated = await repo.updateConfig(
        'cfg-1',
        const BackupConfigPatch(name: '新名称'),
      );
      expect(repo.updateConfigCalls, 1);
      expect(repo.updateHistory.single.id, 'cfg-1');
      expect(repo.updateHistory.single.patch.name, '新名称');
      expect(updated.id, 'cfg-1');
      expect(updated.name, '新名称');
      expect(updated.localPath, r'D:\Old');
      expect(updated.remotePath, '/旧目录');
      expect(updated.direction, BackupDirection.sync);
      expect(updated.rawDirection, 'sync');
      expect(updated.encryptEnabled, isTrue);
      expect(updated.enabled, isTrue);
      expect(updated.watchDebounceMs, 3200);
      expect(updated.pollIntervalMinutes, 35);
      expect(updated.maxFileSizeBytes, 999);
      expect(updated.minFileSizeBytes, 11);
      expect(updated.filterIncludeExtensions, <String>['pdf']);
      expect(updated.uploadConflictStrategy, 'smart_dedup');
      expect(updated.downloadConflictStrategy, 'skip');
      expect(updated.syncConflictStrategy, 'newer_wins');
      expect(updated.syncInitMode, 'auto_detect');
      expect(updated.needsFullSync, isTrue);
      expect(updated.createdAt, DateTime.utc(2026, 12, 15, 1));
      expect(updated.ownerUid, 10001);
      expect(updated.updatedAt!.isAfter(DateTime.utc(2026, 12, 17, 2)), isTrue);
      expect(updated.rawMap['unknown_extra'], 'keep-me');
      expect(updated.rawMap['direction'], 'sync');
      expect(updated.rawMap['encrypt_enabled'], isTrue);
      expect(updated.rawMap['name'], '新名称');
      expect(repo.configs.single.name, '新名称');

      final BackupConfig paths = await repo.updateConfig(
        'cfg-1',
        const BackupConfigPatch(
          name: '  改名  ',
          localPath: r'  D:\New  ',
          remotePath: '  /新目录  ',
        ),
      );
      expect(paths.name, '改名');
      expect(paths.localPath, r'D:\New');
      expect(paths.remotePath, '/新目录');
      expect(paths.direction, BackupDirection.sync);
      expect(paths.encryptEnabled, isTrue);
      expect(paths.rawMap['unknown_extra'], 'keep-me');
    });

    test('validates empty/invalid patches, propagates scripted errors without mutation, and supports a gate', () async {
      final FakeBackupRepository repo = FakeBackupRepository(
        latency: Duration.zero,
        seedDemo: false,
      );
      await expectLater(
        repo.updateConfig('missing', const BackupConfigPatch(name: 'x')),
        throwsA(isA<CoreException>()),
      );
      await expectLater(
        repo.updateConfig('missing', const BackupConfigPatch()),
        throwsA(
          isA<CoreException>().having(
            (CoreException e) => e.message,
            'message',
            '没有需要更新的字段',
          ),
        ),
      );

      final FakeBackupRepository seeded = FakeBackupRepository(
        latency: Duration.zero,
      );
      final String originalName = seeded.configs.first.name;
      seeded.updateError = const CoreException(
        code: 'invalid_argument',
        message: '该配置有备份正在执行（或已暂停），请等待完成或先取消后再修改',
        retryable: false,
      );
      await expectLater(
        seeded.updateConfig(
          demoBackupUploadConfigId,
          const BackupConfigPatch(name: '不会生效'),
        ),
        throwsA(
          isA<CoreException>().having(
            (CoreException e) => e.message,
            'message',
            contains('备份正在执行'),
          ),
        ),
      );
      expect(seeded.configs.first.name, originalName);

      seeded.updateError = null;
      final Completer<void> gate = Completer<void>();
      seeded.updateGate = gate;
      final Future<BackupConfig> pending = seeded.updateConfig(
        demoBackupUploadConfigId,
        const BackupConfigPatch(name: 'Gate 后生效'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(seeded.updateConfigCalls, 2);
      expect(seeded.configs.first.name, originalName);
      gate.complete();
      final BackupConfig done = await pending;
      expect(done.name, 'Gate 后生效');
      expect(seeded.configs.first.name, 'Gate 后生效');
    });
  });
}
