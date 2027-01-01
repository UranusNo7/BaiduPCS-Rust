import 'dart:convert';

import 'package:baidupcs_app/data/fake_settings_repository.dart';
import 'package:baidupcs_app/data/ffi/ffi_settings_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter_test/flutter_test.dart';

rust.ConfigUpdateResultDto _dto({
  String message = '配置保存成功',
  bool valid = true,
  bool exists = true,
  bool isWritable = true,
  bool isDirectory = true,
  bool isMount = false,
  String validationMessage = '',
  String? details,
}) {
  return rust.ConfigUpdateResultDto(
    message: message,
    valid: valid,
    exists: exists,
    isWritable: isWritable,
    isDirectory: isDirectory,
    isMount: isMount,
    validationMessage: validationMessage,
    details: details,
  );
}

void main() {
  group('ClientConfig / TransferStorageConfig models', () {
    test(
      'parses full raw JSON, typed fields, optional extras and keeps rawMap/rawJson',
      () {
        final Map<String, dynamic> raw = defaultSettingsRawConfig();
        raw['download'] = <String, dynamic>{
          ...raw['download'] as Map<String, dynamic>,
          'download_dir': r'  E:\Custom Downloads  ',
          'max_global_threads': 12,
          'ask_each_time': false,
        };
        raw['conflict_strategy'] = <String, dynamic>{
          'default_download_strategy': 'auto_rename',
          'default_upload_strategy': 'overwrite',
        };
        final String rawJson = jsonEncode(raw);
        final ClientConfig config = ClientConfig.fromRawJson(rawJson);
        final TransferStorageConfig t = config.transferStorage;
        expect(t.downloadDir, r'E:\Custom Downloads');
        expect(t.downloadConflictStrategy, DownloadConflictStrategy.autoRename);
        expect(t.uploadConflictStrategy, UploadConflictStrategy.overwrite);
        expect(t.downloadMaxConcurrentTasks, 3);
        expect(t.uploadMaxConcurrentTasks, 2);
        expect(t.downloadMaxGlobalThreads, 12);
        expect(t.uploadMaxGlobalThreads, 6);
        expect(t.askEachTime, isFalse);
        expect(t.rawJson, rawJson);
        expect(config.rawJson, rawJson);
        expect(config.rawMap['unknown_top_level'], raw['unknown_top_level']);
        expect(t.rawMap['filesystem'], raw['filesystem']);
        // Parsed maps are deep copies, not aliases of the input.
        (raw['download'] as Map<String, dynamic>)['max_concurrent_tasks'] = 999;
        expect(t.rawMap['download']['max_concurrent_tasks'], 3);
        expect(config.rawMap['download']['max_concurrent_tasks'], 3);
      },
    );

    test(
      'buildUpdatedConfigMap/Json changes only the five bound keys and preserves all unknown fields and original rawMap',
      () {
        final Map<String, dynamic> raw = defaultSettingsRawConfig();
        final ClientConfig original = ClientConfig.fromRawJson(jsonEncode(raw));
        final TransferStorageConfig edited = original.transferStorage.copyWith(
          downloadDir: r'F:\Downloads\New Folder',
          downloadConflictStrategy: DownloadConflictStrategy.skip,
          uploadConflictStrategy: UploadConflictStrategy.autoRename,
          downloadMaxConcurrentTasks: 5,
          uploadMaxConcurrentTasks: 4,
        );
        final Map<String, dynamic> updated = edited.buildUpdatedConfigMap();
        final Map<String, dynamic> decoded =
            jsonDecode(edited.buildUpdatedConfigJson()) as Map<String, dynamic>;
        for (final Map<String, dynamic> next in <Map<String, dynamic>>[
          updated,
          decoded,
        ]) {
          expect(next['download']['download_dir'], r'F:\Downloads\New Folder');
          expect(next['download']['max_concurrent_tasks'], 5);
          expect(next['download']['max_global_threads'], 8);
          expect(next['download']['chunk_size_mb'], 16);
          expect(next['download']['ask_each_time'], isTrue);
          expect(
            next['download']['custom_download_flag'],
            'keep-download-flag',
          );
          expect(next['upload']['max_concurrent_tasks'], 4);
          expect(next['upload']['max_global_threads'], 6);
          expect(next['upload']['skip_hidden_files'], isFalse);
          expect(next['upload']['custom_upload_flag'], 42);
          expect(
            next['conflict_strategy']['default_download_strategy'],
            'skip',
          );
          expect(
            next['conflict_strategy']['default_upload_strategy'],
            'auto_rename',
          );
          expect(
            next['conflict_strategy']['custom_conflict_note'],
            'keep-conflict-note',
          );
          for (final String key in <String>[
            'server',
            'network',
            'filesystem',
            'ui',
            'unknown_top_level',
          ]) {
            expect(next[key], raw[key], reason: 'unknown section $key');
          }
        }
        // Original raw map is untouched (deep copy on serialize/copyWith).
        expect(original.rawMap, raw);
        expect(edited.rawMap, raw);
        expect(original.transferStorage.downloadDir, isNot(edited.downloadDir));
      },
    );

    test(
      'saving a directory preserves unknown conflict policies despite typed fallbacks',
      () {
        final Map<String, dynamic> raw = defaultSettingsRawConfig();
        raw['conflict_strategy'] = <String, dynamic>{
          'default_download_strategy': 'future_strategy',
          'default_upload_strategy': 'something_else',
        };
        final ClientConfig config = ClientConfig.fromRawJson(jsonEncode(raw));
        final TransferStorageConfig t = config.transferStorage;
        expect(t.downloadConflictStrategy, DownloadConflictStrategy.overwrite);
        expect(t.uploadConflictStrategy, UploadConflictStrategy.smartDedupe);
        expect(
          t.rawMap['conflict_strategy']['default_download_strategy'],
          'future_strategy',
        );
        expect(DownloadConflictStrategy.tryParse('future_strategy'), isNull);
        expect(UploadConflictStrategy.tryParse(null), isNull);
        final Map<String, dynamic> updated = t
            .copyWith(downloadDir: '/new-directory')
            .buildUpdatedConfigMap();
        expect(updated['download']['download_dir'], '/new-directory');
        expect(
          updated['conflict_strategy']['default_download_strategy'],
          'future_strategy',
        );
        expect(
          updated['conflict_strategy']['default_upload_strategy'],
          'something_else',
        );
        // Raw map remains untouched even after serialization.
        expect(
          t.rawMap['conflict_strategy']['default_download_strategy'],
          'future_strategy',
        );
      },
    );

    test('enum wire values match serde names', () {
      expect(DownloadConflictStrategy.values.map((e) => e.wireValue), <String>[
        'overwrite',
        'skip',
        'auto_rename',
      ]);
      expect(UploadConflictStrategy.values.map((e) => e.wireValue), <String>[
        'smart_dedup',
        'auto_rename',
        'overwrite',
      ]);
      expect(
        DownloadConflictStrategy.tryParse(' skip '),
        DownloadConflictStrategy.skip,
      );
      expect(
        UploadConflictStrategy.tryParse('smart_dedup'),
        UploadConflictStrategy.smartDedupe,
      );
    });

    test(
      'malformed JSON, non-object root, missing sections and missing/wrong/empty fields throw clear config_invalid CoreException',
      () {
        void expectInvalid(String rawJson, String messagePart) {
          expect(
            () => ClientConfig.fromRawJson(rawJson),
            throwsA(
              isA<CoreException>()
                  .having((e) => e.code, 'code', 'config_invalid')
                  .having((e) => e.retryable, 'retryable', isFalse)
                  .having((e) => e.message, 'message', contains(messagePart)),
            ),
          );
        }

        expectInvalid('{not json', '配置 JSON 解析失败');
        expectInvalid('[]', '根节点必须是 JSON 对象');
        expectInvalid('"text"', '根节点必须是 JSON 对象');

        Map<String, dynamic> raw() => defaultSettingsRawConfig();
        void expectRawInvalid(
          void Function(Map<String, dynamic>) mutate,
          String part,
        ) {
          final Map<String, dynamic> map = raw();
          mutate(map);
          expect(
            () => ClientConfig.fromRawJson(jsonEncode(map)),
            throwsA(
              isA<CoreException>()
                  .having((e) => e.code, 'code', 'config_invalid')
                  .having((e) => e.retryable, 'retryable', isFalse)
                  .having((e) => e.message, 'message', contains(part)),
            ),
          );
        }

        expectRawInvalid((m) => m.remove('download'), '缺少 download 对象');
        expectRawInvalid((m) => m['download'] = 'x', '缺少 download 对象');
        expectRawInvalid((m) => m.remove('upload'), '缺少 upload 对象');
        expectRawInvalid(
          (m) => m.remove('conflict_strategy'),
          '缺少 conflict_strategy 对象',
        );
        expectRawInvalid(
          (m) => (m['download'] as Map)['download_dir'] = 5,
          'download_dir 必须是字符串',
        );
        expectRawInvalid(
          (m) => (m['download'] as Map)['download_dir'] = '   ',
          'download_dir 不能为空',
        );
        expectRawInvalid(
          (m) => (m['download'] as Map)['download_dir'] = null,
          'download_dir 必须是字符串',
        );
        expectRawInvalid(
          (m) => (m['download'] as Map)['max_concurrent_tasks'] = '3',
          'download.max_concurrent_tasks 必须是整数',
        );
        expectRawInvalid(
          (m) => (m['download'] as Map)['max_concurrent_tasks'] = 3.5,
          'download.max_concurrent_tasks 必须是整数',
        );
        expectRawInvalid(
          (m) => (m['download'] as Map)['max_concurrent_tasks'] = 0,
          'download.max_concurrent_tasks 必须大于 0',
        );
        expectRawInvalid(
          (m) => (m['download'] as Map)['max_concurrent_tasks'] = -2,
          'download.max_concurrent_tasks 必须大于 0',
        );
        expectRawInvalid(
          (m) => (m['upload'] as Map).remove('max_concurrent_tasks'),
          'upload.max_concurrent_tasks 必须是整数',
        );
        expectRawInvalid(
          (m) => (m['upload'] as Map)['max_concurrent_tasks'] = 0,
          'upload.max_concurrent_tasks 必须大于 0',
        );
        expectRawInvalid(
          (m) =>
              (m['conflict_strategy'] as Map)['default_download_strategy'] = 1,
          'default_download_strategy 必须是字符串',
        );
        expectRawInvalid(
          (m) =>
              (m['conflict_strategy'] as Map)['default_upload_strategy'] = null,
          'default_upload_strategy 必须是字符串',
        );
      },
    );

    test(
      'new editable fields fall back to safe defaults for invalid/missing values; optional askEachTime stays null; copyWith updates only editable fields',
      () {
        final Map<String, dynamic> raw = defaultSettingsRawConfig();
        raw['download'] = <String, dynamic>{
          ...raw['download'] as Map<String, dynamic>,
          'max_global_threads': 0,
          'ask_each_time': 'yes',
        };
        raw['upload'] = <String, dynamic>{
          ...raw['upload'] as Map<String, dynamic>,
          'max_global_threads': -1,
        };
        final TransferStorageConfig t = ClientConfig.fromRawJson(
          jsonEncode(raw),
        ).transferStorage;
        expect(t.downloadMaxGlobalThreads, kDefaultDownloadMaxGlobalThreads);
        expect(t.uploadMaxGlobalThreads, kDefaultUploadMaxGlobalThreads);
        expect(t.downloadMaxGlobalThreads, 15);
        expect(t.uploadMaxGlobalThreads, 10);
        expect(t.askEachTime, isNull);
        final TransferStorageConfig updated = t.copyWith(
          downloadMaxConcurrentTasks: 9,
          downloadConflictStrategy: DownloadConflictStrategy.skip,
        );
        expect(updated.downloadMaxConcurrentTasks, 9);
        expect(updated.uploadMaxConcurrentTasks, t.uploadMaxConcurrentTasks);
        expect(updated.downloadConflictStrategy, DownloadConflictStrategy.skip);
        expect(updated.uploadConflictStrategy, t.uploadConflictStrategy);
        expect(updated.rawMap, same(t.rawMap));
      },
    );
  });

  group('FfiSettingsRepository', () {
    test('load calls getConfigJson and maps the returned full JSON', () async {
      int calls = 0;
      final Map<String, dynamic> raw = defaultSettingsRawConfig(
        downloadDir: r'G:\CoreDownloads',
      );
      raw['conflict_strategy'] = <String, dynamic>{
        'default_download_strategy': 'skip',
        'default_upload_strategy': 'auto_rename',
      };
      final FfiSettingsRepository repo = FfiSettingsRepository(
        api: FfiSettingsApi(
          getConfigJson: () async {
            calls++;
            return jsonEncode(raw);
          },
          updateConfigJson: ({required String configJson}) async =>
              throw StateError('save should not be called by load'),
        ),
      );
      final ClientConfig config = await repo.load();
      expect(calls, 1);
      expect(config.transferStorage.downloadDir, r'G:\CoreDownloads');
      expect(
        config.transferStorage.downloadConflictStrategy,
        DownloadConflictStrategy.skip,
      );
      expect(
        config.transferStorage.uploadConflictStrategy,
        UploadConflictStrategy.autoRename,
      );
      expect(config.transferStorage.downloadMaxConcurrentTasks, 3);
      expect(config.transferStorage.uploadMaxConcurrentTasks, 2);
      expect(config.rawMap['unknown_top_level'], raw['unknown_top_level']);
    });

    test(
      'load maps BridgeError to CoreException and malformed config JSON to config_invalid',
      () async {
        final FfiSettingsRepository failing = FfiSettingsRepository(
          api: FfiSettingsApi(
            getConfigJson: () async => throw const rust.BridgeError(
              code: 'internal',
              message: '读取配置失败: 配置文件损坏',
              retryable: true,
            ),
            updateConfigJson: ({required String configJson}) async => _dto(),
          ),
        );
        await expectLater(
          failing.load(),
          throwsA(
            isA<CoreException>()
                .having((e) => e.code, 'code', 'internal')
                .having((e) => e.message, 'message', '读取配置失败: 配置文件损坏')
                .having((e) => e.retryable, 'retryable', isTrue),
          ),
        );
        final FfiSettingsRepository malformed = FfiSettingsRepository(
          api: FfiSettingsApi(
            getConfigJson: () async => '{"download":oops}',
            updateConfigJson: ({required String configJson}) async => _dto(),
          ),
        );
        await expectLater(
          malformed.load(),
          throwsA(
            isA<CoreException>()
                .having((e) => e.code, 'code', 'config_invalid')
                .having((e) => e.message, 'message', contains('配置 JSON 解析失败')),
          ),
        );
      },
    );

    test(
      'save sends complete JSON preserving unknown fields and maps valid=true result',
      () async {
        final ClientConfig loaded = ClientConfig.fromRawJson(
          jsonEncode(defaultSettingsRawConfig()),
        );
        final TransferStorageConfig edited = loaded.transferStorage.copyWith(
          downloadDir: r'F:\Saved\Downloads',
          downloadConflictStrategy: DownloadConflictStrategy.autoRename,
          uploadConflictStrategy: UploadConflictStrategy.overwrite,
          downloadMaxConcurrentTasks: 6,
          uploadMaxConcurrentTasks: 5,
        );
        String? sentJson;
        final FfiSettingsRepository repo = FfiSettingsRepository(
          api: FfiSettingsApi(
            getConfigJson: () async => throw StateError('load not used'),
            updateConfigJson: ({required String configJson}) async {
              sentJson = configJson;
              return _dto(
                message: '配置已更新并立即生效',
                valid: true,
                exists: true,
                isWritable: true,
                isDirectory: true,
                isMount: true,
                validationMessage: '',
              );
            },
          ),
        );
        final ConfigSaveResult result = await repo.save(edited);
        expect(sentJson, isNotNull);
        final Map<String, dynamic> sent =
            jsonDecode(sentJson!) as Map<String, dynamic>;
        final Map<String, dynamic> original = defaultSettingsRawConfig();
        expect(sent['download']['download_dir'], r'F:\Saved\Downloads');
        expect(sent['download']['max_concurrent_tasks'], 6);
        expect(sent['upload']['max_concurrent_tasks'], 5);
        expect(
          sent['conflict_strategy']['default_download_strategy'],
          'auto_rename',
        );
        expect(
          sent['conflict_strategy']['default_upload_strategy'],
          'overwrite',
        );
        for (final String key in <String>[
          'server',
          'network',
          'filesystem',
          'ui',
          'unknown_top_level',
        ]) {
          expect(sent[key], original[key], reason: key);
        }
        expect(sent['download']['ask_each_time'], true);
        expect(sent['download']['custom_download_flag'], 'keep-download-flag');
        expect(sent['upload']['custom_upload_flag'], 42);
        expect(
          sent['conflict_strategy']['custom_conflict_note'],
          'keep-conflict-note',
        );
        expect(result.message, '配置已更新并立即生效');
        expect(result.valid, isTrue);
        expect(result.hasWarning, isFalse);
        expect(result.exists, isTrue);
        expect(result.isWritable, isTrue);
        expect(result.isDirectory, isTrue);
        expect(result.isMount, isTrue);
        expect(result.validationMessage, '');
        expect(result.details, isNull);
        // The model's raw map is not mutated by saving.
        expect(edited.rawMap, original);
      },
    );

    test(
      'save returns valid=false warning as ConfigSaveResult (not exception) with validation message/details',
      () async {
        final TransferStorageConfig config = ClientConfig.fromRawJson(
          jsonEncode(defaultSettingsRawConfig()),
        ).transferStorage.copyWith(downloadDir: r'Z:\DoesNotExist\Downloads');
        final FfiSettingsRepository repo = FfiSettingsRepository(
          api: FfiSettingsApi(
            getConfigJson: () async => throw StateError('load not used'),
            updateConfigJson: ({required String configJson}) async => _dto(
              message: '配置已保存（下载目录校验警告）',
              valid: false,
              exists: false,
              isWritable: false,
              isDirectory: false,
              isMount: false,
              validationMessage: '下载目录不存在',
              details: '路径 Z:\\DoesNotExist\\Downloads 不可访问',
            ),
          ),
        );
        final ConfigSaveResult result = await repo.save(config);
        expect(result.valid, isFalse);
        expect(result.hasWarning, isTrue);
        expect(result.message, '配置已保存（下载目录校验警告）');
        expect(result.validationMessage, '下载目录不存在');
        expect(result.details, '路径 Z:\\DoesNotExist\\Downloads 不可访问');
        expect(result.exists, isFalse);
        expect(result.isWritable, isFalse);
        expect(result.isDirectory, isFalse);
      },
    );

    test(
      'save maps BridgeError and local validation/incomplete raw map before FFI',
      () async {
        final TransferStorageConfig base = ClientConfig.fromRawJson(
          jsonEncode(defaultSettingsRawConfig()),
        ).transferStorage;
        int calls = 0;
        final FfiSettingsRepository failing = FfiSettingsRepository(
          api: FfiSettingsApi(
            getConfigJson: () async => throw StateError('load not used'),
            updateConfigJson: ({required String configJson}) async {
              calls++;
              throw const rust.BridgeError(
                code: 'readonly_mode',
                message: '只读模式禁止修改配置',
                retryable: false,
              );
            },
          ),
        );
        await expectLater(
          failing.save(base.copyWith(downloadDir: r'E:\X')),
          throwsA(
            isA<CoreException>()
                .having((e) => e.code, 'code', 'readonly_mode')
                .having((e) => e.message, 'message', '只读模式禁止修改配置')
                .having((e) => e.retryable, 'retryable', isFalse),
          ),
        );
        expect(calls, 1);

        final FfiSettingsRepository local = FfiSettingsRepository(
          api: FfiSettingsApi(
            getConfigJson: () async => throw StateError('load not used'),
            updateConfigJson: ({required String configJson}) async {
              calls++;
              return _dto();
            },
          ),
        );
        await expectLater(
          local.save(base.copyWith(downloadDir: '   ')),
          throwsA(
            isA<CoreException>()
                .having((e) => e.code, 'code', 'invalid_argument')
                .having((e) => e.message, 'message', '下载目录不能为空'),
          ),
        );
        await expectLater(
          local.save(base.copyWith(downloadMaxConcurrentTasks: 0)),
          throwsA(
            isA<CoreException>().having(
              (e) => e.message,
              'message',
              contains('最大同时下载任务数'),
            ),
          ),
        );
        await expectLater(
          local.save(base.copyWith(uploadMaxConcurrentTasks: -1)),
          throwsA(
            isA<CoreException>().having(
              (e) => e.message,
              'message',
              contains('最大同时上传任务数'),
            ),
          ),
        );
        final TransferStorageConfig noRaw = TransferStorageConfig(
          downloadDir: '/tmp',
          downloadConflictStrategy: DownloadConflictStrategy.overwrite,
          uploadConflictStrategy: UploadConflictStrategy.smartDedupe,
          downloadMaxConcurrentTasks: 2,
          uploadMaxConcurrentTasks: 2,
        );
        await expectLater(
          local.save(noRaw),
          throwsA(
            isA<CoreException>()
                .having((e) => e.code, 'code', 'config_invalid')
                .having((e) => e.message, 'message', contains('无法保留未编辑字段')),
          ),
        );
        expect(calls, 1, reason: 'local validation never reaches FFI');
      },
    );
  });

  group('FakeSettingsRepository', () {
    test(
      'load returns demo config, records calls, supports latency and scripted loadError',
      () async {
        final FakeSettingsRepository repo = FakeSettingsRepository();
        final ClientConfig config = await repo.load();
        expect(repo.loadCalls, 1);
        expect(config.transferStorage.downloadDir, r'D:\BaiduPCS\Downloads');
        expect(
          config.transferStorage.downloadConflictStrategy,
          DownloadConflictStrategy.overwrite,
        );
        expect(
          config.transferStorage.uploadConflictStrategy,
          UploadConflictStrategy.smartDedupe,
        );
        expect(config.transferStorage.downloadMaxConcurrentTasks, 3);
        expect(config.transferStorage.uploadMaxConcurrentTasks, 2);
        final CoreException error = const CoreException(
          code: 'internal',
          message: '读取配置失败: 磁盘错误',
          retryable: false,
        );
        repo.loadError = error;
        await expectLater(repo.load(), throwsA(same(error)));
        expect(repo.loadCalls, 2);
      },
    );

    test(
      'save stores updated JSON preserving unknown fields; subsequent load reflects edits; valid=false override warns but still saves',
      () async {
        final FakeSettingsRepository repo = FakeSettingsRepository();
        final TransferStorageConfig base = (await repo.load()).transferStorage;
        final TransferStorageConfig edited = base.copyWith(
          downloadDir: r'E:\Fake\Downloads',
          downloadConflictStrategy: DownloadConflictStrategy.skip,
          uploadConflictStrategy: UploadConflictStrategy.overwrite,
          downloadMaxConcurrentTasks: 5,
          uploadMaxConcurrentTasks: 4,
        );
        final ConfigSaveResult ok = await repo.save(edited);
        expect(repo.saveCalls, 1);
        expect(repo.savedConfigs.single, same(edited));
        expect(repo.lastSavedDownloadDir, r'E:\Fake\Downloads');
        expect(ok.valid, isTrue);
        expect(ok.message, '配置保存成功');
        final Map<String, dynamic> saved =
            jsonDecode(repo.lastSavedConfigJson!) as Map<String, dynamic>;
        expect(saved['download']['download_dir'], r'E:\Fake\Downloads');
        expect(saved['download']['max_concurrent_tasks'], 5);
        expect(saved['upload']['max_concurrent_tasks'], 4);
        expect(saved['conflict_strategy']['default_download_strategy'], 'skip');
        expect(
          saved['conflict_strategy']['default_upload_strategy'],
          'overwrite',
        );
        expect(
          saved['unknown_top_level'],
          defaultSettingsRawConfig()['unknown_top_level'],
        );
        expect(saved['download']['custom_download_flag'], 'keep-download-flag');
        final ClientConfig reloaded = await repo.load();
        expect(reloaded.transferStorage.downloadDir, r'E:\Fake\Downloads');
        expect(
          reloaded.transferStorage.downloadConflictStrategy,
          DownloadConflictStrategy.skip,
        );
        expect(
          reloaded.transferStorage.uploadConflictStrategy,
          UploadConflictStrategy.overwrite,
        );
        expect(reloaded.transferStorage.downloadMaxConcurrentTasks, 5);
        expect(reloaded.transferStorage.uploadMaxConcurrentTasks, 4);
        expect(repo.loadCalls, 2);

        const ConfigSaveResult warning = ConfigSaveResult(
          message: '已保存（带警告）',
          valid: false,
          exists: false,
          isWritable: false,
          isDirectory: false,
          isMount: false,
          validationMessage: '下载目录不存在',
          details: '不存在：Z:\\Missing',
        );
        repo.saveResultOverride = warning;
        final TransferStorageConfig second = reloaded.transferStorage.copyWith(
          downloadDir: r'Z:\Missing',
        );
        final ConfigSaveResult warned = await repo.save(second);
        expect(warned, same(warning));
        expect(warned.valid, isFalse);
        expect(repo.saveCalls, 2);
        expect(repo.currentConfig.downloadDir, r'Z:\Missing');
        expect(repo.currentConfig.downloadMaxConcurrentTasks, 5);
        expect(
          repo.currentConfig.rawMap['unknown_top_level'],
          defaultSettingsRawConfig()['unknown_top_level'],
        );
      },
    );

    test(
      'saveError keeps previous state; local validation rejects without updating state',
      () async {
        final FakeSettingsRepository repo = FakeSettingsRepository();
        final TransferStorageConfig base = (await repo.load()).transferStorage;
        final String beforeJson = repo.rawJson;
        final CoreException error = const CoreException(
          code: 'readonly_mode',
          message: '只读模式禁止修改配置',
          retryable: false,
        );
        repo.saveError = error;
        await expectLater(
          repo.save(base.copyWith(downloadDir: r'E:\Nope')),
          throwsA(same(error)),
        );
        expect(repo.rawJson, beforeJson);
        expect(repo.saveCalls, 1);
        repo.saveError = null;
        await expectLater(
          repo.save(base.copyWith(downloadDir: '  ')),
          throwsA(
            isA<CoreException>().having(
              (e) => e.code,
              'code',
              'invalid_argument',
            ),
          ),
        );
        await expectLater(
          repo.save(base.copyWith(downloadMaxConcurrentTasks: 0)),
          throwsA(
            isA<CoreException>().having(
              (e) => e.code,
              'code',
              'invalid_argument',
            ),
          ),
        );
        await expectLater(
          repo.save(base.copyWith(uploadMaxConcurrentTasks: 0)),
          throwsA(
            isA<CoreException>().having(
              (e) => e.code,
              'code',
              'invalid_argument',
            ),
          ),
        );
        expect(repo.rawJson, beforeJson);
        expect(repo.saveCalls, 4);
      },
    );

    test('custom rawConfig is parsed on load and preserved', () async {
      final Map<String, dynamic> raw = defaultSettingsRawConfig(
        downloadDir: '/home/demo/Downloads',
      );
      raw['extra_unknown'] = <String, dynamic>{'a': 1};
      final FakeSettingsRepository repo = FakeSettingsRepository(
        rawConfig: raw,
      );
      final ClientConfig config = await repo.load();
      expect(config.transferStorage.downloadDir, '/home/demo/Downloads');
      expect(config.transferStorage.rawMap['extra_unknown'], <String, dynamic>{
        'a': 1,
      });
    });
  });
}
