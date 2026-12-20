import 'dart:convert';

import 'package:baidupcs_app/data/fake_settings_repository.dart';
import 'package:baidupcs_app/data/ffi/ffi_settings_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderContainer;
import 'package:flutter_riverpod/misc.dart' show Override;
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

TransferStorageConfig _base({Map<String, dynamic>? raw}) {
  return ClientConfig.fromRawJson(
    jsonEncode(raw ?? defaultSettingsRawConfig()),
  ).transferStorage;
}

Map<String, dynamic> _customRaw() {
  final Map<String, dynamic> raw = defaultSettingsRawConfig();
  raw['download'] = <String, dynamic>{
    ...raw['download'] as Map<String, dynamic>,
    'max_global_threads': 12,
    'chunk_size_mb': 8,
    'max_retries': 0,
  };
  raw['upload'] = <String, dynamic>{
    ...raw['upload'] as Map<String, dynamic>,
    'max_global_threads': 20,
    'chunk_size_mb': 16,
    'max_retries': 7,
    'skip_hidden_files': true,
    'skip_rapid_upload': true,
  };
  return raw;
}

void main() {
  group('TransferStorageConfig expanded fields', () {
    test(
      'parses all new editable fields with types, rawMap and read-only passthrough intact',
      () {
        final Map<String, dynamic> raw = _customRaw();
        raw['download'] = <String, dynamic>{
          ...raw['download'] as Map<String, dynamic>,
          'future_download_key': <String, dynamic>{'nested': true},
        };
        raw['upload'] = <String, dynamic>{
          ...raw['upload'] as Map<String, dynamic>,
          'future_upload_count': 99,
        };
        final ClientConfig config = ClientConfig.fromRawJson(jsonEncode(raw));
        final TransferStorageConfig t = config.transferStorage;
        expect(t.downloadMaxGlobalThreads, 12);
        expect(t.downloadChunkSizeMb, 8);
        expect(t.downloadMaxRetries, 0);
        expect(t.uploadMaxGlobalThreads, 20);
        expect(t.uploadChunkSizeMb, 16);
        expect(t.uploadMaxRetries, 7);
        expect(t.uploadSkipHiddenFiles, isTrue);
        expect(t.uploadSkipRapidUpload, isTrue);
        // Existing five fields unchanged.
        expect(t.downloadDir, r'D:\BaiduPCS\Downloads');
        expect(t.downloadConflictStrategy, DownloadConflictStrategy.overwrite);
        expect(t.uploadConflictStrategy, UploadConflictStrategy.smartDedupe);
        expect(t.downloadMaxConcurrentTasks, 3);
        expect(t.uploadMaxConcurrentTasks, 2);
        expect(t.askEachTime, isTrue);
        expect(t.rawMap['download']['future_download_key'], <String, dynamic>{
          'nested': true,
        });
        expect(t.rawMap['upload']['future_upload_count'], 99);
        expect(t.rawMap['network'], raw['network']);
        expect(t.rawMap['unknown_top_level'], raw['unknown_top_level']);
        // Deep-copied: mutating caller input doesn't change parsed rawMap.
        (raw['download'] as Map<String, dynamic>)['future_download_key'] =
            'changed';
        expect(t.rawMap['download']['future_download_key'], <String, dynamic>{
          'nested': true,
        });
      },
    );

    test(
      'missing/invalid new fields fall back to safe defaults without failing parse; rawMap keeps originals',
      () {
        final Map<String, dynamic> raw = defaultSettingsRawConfig();
        final Map<String, dynamic> download = Map<String, dynamic>.of(
          raw['download'] as Map<String, dynamic>,
        );
        final Map<String, dynamic> upload = Map<String, dynamic>.of(
          raw['upload'] as Map<String, dynamic>,
        );
        download.remove('max_global_threads');
        download['chunk_size_mb'] = 0;
        download['max_retries'] = -3;
        upload['max_global_threads'] = 'many';
        upload['chunk_size_mb'] = 3; // below upload minimum 4
        upload['max_retries'] = 999; // above UI cap
        upload.remove('skip_hidden_files');
        upload['skip_rapid_upload'] = 'yes';
        raw['download'] = download;
        raw['upload'] = upload;
        final TransferStorageConfig t = ClientConfig.fromRawJson(
          jsonEncode(raw),
        ).transferStorage;
        expect(t.downloadMaxGlobalThreads, kDefaultDownloadMaxGlobalThreads);
        expect(t.downloadChunkSizeMb, kDefaultDownloadChunkSizeMb);
        expect(t.downloadMaxRetries, kDefaultDownloadMaxRetries);
        expect(t.uploadMaxGlobalThreads, kDefaultUploadMaxGlobalThreads);
        expect(t.uploadChunkSizeMb, kDefaultUploadChunkSizeMb);
        expect(t.uploadMaxRetries, kDefaultUploadMaxRetries);
        expect(t.uploadSkipHiddenFiles, isFalse);
        expect(t.uploadSkipRapidUpload, isFalse);
        // Existing required fields are still strict (e.g. concurrency 0 throws).
        expect(
          () => ClientConfig.fromRawJson(
            jsonEncode(<String, dynamic>{
              ...raw,
              'download': <String, dynamic>{
                ...download,
                'max_concurrent_tasks': 0,
              },
            }),
          ),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'config_invalid',
            ),
          ),
        );
        // Raw map still has the original invalid/missing values until save.
        expect(t.rawMap['download'].containsKey('max_global_threads'), isFalse);
        expect(t.rawMap['upload']['chunk_size_mb'], 3);
        expect(t.rawMap['upload']['skip_rapid_upload'], 'yes');
      },
    );

    test(
      'copyWith updates every editable field and keeps rawMap/askEachTime untouched',
      () {
        final TransferStorageConfig original = _base();
        final TransferStorageConfig edited = original.copyWith(
          downloadDir: r'F:\Downloads\New',
          downloadConflictStrategy: DownloadConflictStrategy.autoRename,
          uploadConflictStrategy: UploadConflictStrategy.overwrite,
          downloadMaxConcurrentTasks: 9,
          uploadMaxConcurrentTasks: 8,
          downloadMaxGlobalThreads: 20,
          downloadChunkSizeMb: 10,
          downloadMaxRetries: 5,
          uploadMaxGlobalThreads: 14,
          uploadChunkSizeMb: 12,
          uploadMaxRetries: 6,
          uploadSkipHiddenFiles: true,
          uploadSkipRapidUpload: true,
        );
        expect(edited.downloadDir, r'F:\Downloads\New');
        expect(
          edited.downloadConflictStrategy,
          DownloadConflictStrategy.autoRename,
        );
        expect(edited.uploadConflictStrategy, UploadConflictStrategy.overwrite);
        expect(edited.downloadMaxConcurrentTasks, 9);
        expect(edited.uploadMaxConcurrentTasks, 8);
        expect(edited.downloadMaxGlobalThreads, 20);
        expect(edited.downloadChunkSizeMb, 10);
        expect(edited.downloadMaxRetries, 5);
        expect(edited.uploadMaxGlobalThreads, 14);
        expect(edited.uploadChunkSizeMb, 12);
        expect(edited.uploadMaxRetries, 6);
        expect(edited.uploadSkipHiddenFiles, isTrue);
        expect(edited.uploadSkipRapidUpload, isTrue);
        expect(edited.askEachTime, isTrue);
        expect(edited.rawMap, same(original.rawMap));
        expect(original.downloadMaxGlobalThreads, 8);
        expect(original.uploadSkipRapidUpload, isFalse);
        // Unspecified copyWith values keep the receiver's values.
        final TransferStorageConfig partial = edited.copyWith(
          downloadDir: r'G:\OnlyDir',
        );
        expect(partial.downloadDir, r'G:\OnlyDir');
        expect(partial.downloadMaxGlobalThreads, 20);
        expect(partial.uploadSkipHiddenFiles, isTrue);
        expect(partial.downloadMaxRetries, 5);
      },
    );

    test(
      'buildUpdatedConfigMap/Json replaces exactly the 13 editable keys via deep copy and preserves all unknowns',
      () {
        final Map<String, dynamic> raw = _customRaw();
        raw['download'] = <String, dynamic>{
          ...raw['download'] as Map<String, dynamic>,
          'ask_each_time': false,
          'nested_unknown_readonly': <String, dynamic>{
            'keep': <int>[1, 2, 3],
          },
        };
        final ClientConfig original = ClientConfig.fromRawJson(jsonEncode(raw));
        final TransferStorageConfig edited = original.transferStorage.copyWith(
          downloadDir: r'F:\Edited Dir',
          downloadConflictStrategy: DownloadConflictStrategy.skip,
          uploadConflictStrategy: UploadConflictStrategy.autoRename,
          downloadMaxConcurrentTasks: 11,
          uploadMaxConcurrentTasks: 12,
          downloadMaxGlobalThreads: 21,
          downloadChunkSizeMb: 7,
          downloadMaxRetries: 9,
          uploadMaxGlobalThreads: 22,
          uploadChunkSizeMb: 18,
          uploadMaxRetries: 4,
          uploadSkipHiddenFiles: true,
          uploadSkipRapidUpload: true,
        );
        final Map<String, dynamic> updated = edited.buildUpdatedConfigMap();
        final Map<String, dynamic> decoded =
            jsonDecode(edited.buildUpdatedConfigJson()) as Map<String, dynamic>;
        for (final Map<String, dynamic> next in <Map<String, dynamic>>[
          updated,
          decoded,
        ]) {
          expect(next['download']['download_dir'], r'F:\Edited Dir');
          expect(next['download']['max_global_threads'], 21);
          expect(next['download']['chunk_size_mb'], 7);
          expect(next['download']['max_retries'], 9);
          expect(next['download']['max_concurrent_tasks'], 11);
          expect(next['download']['ask_each_time'], isFalse);
          expect(next['download']['nested_unknown_readonly'], <String, dynamic>{
            'keep': <int>[1, 2, 3],
          });
          expect(
            next['download']['custom_download_flag'],
            'keep-download-flag',
          );
          expect(next['upload']['max_global_threads'], 22);
          expect(next['upload']['chunk_size_mb'], 18);
          expect(next['upload']['max_retries'], 4);
          expect(next['upload']['max_concurrent_tasks'], 12);
          expect(next['upload']['skip_hidden_files'], isTrue);
          expect(next['upload']['skip_rapid_upload'], isTrue);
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
            expect(next[key], raw[key], reason: 'top-level $key preserved');
          }
          // Exactly the same nested key set: no unknown key dropped or invented.
          expect(
            (next['download'] as Map).keys.toSet(),
            (raw['download'] as Map).keys.toSet(),
          );
          expect(
            (next['upload'] as Map).keys.toSet(),
            (raw['upload'] as Map).keys.toSet(),
          );
          expect(
            (next['conflict_strategy'] as Map).keys.toSet(),
            (raw['conflict_strategy'] as Map).keys.toSet(),
          );
        }
        // original rawMap & parsed model untouched (deep copy; no alias).
        expect(original.transferStorage.rawMap, raw);
        expect(
          original.transferStorage.rawMap['download']['max_global_threads'],
          12,
        );
        expect(
          original.transferStorage.rawMap['upload']['skip_hidden_files'],
          isTrue,
        );
        expect(updated['network'], isNot(same(raw['network'])));
        (updated['network']['proxy'] as Map<String, dynamic>)['enabled'] = true;
        expect(raw['network']['proxy']['enabled'], isFalse);
        expect(
          original.transferStorage.rawMap['network']['proxy']['enabled'],
          isFalse,
        );
        (updated['download']['nested_unknown_readonly']
            as Map<String, dynamic>)['keep'] = <int>[
          9,
        ];
        expect(raw['download']['nested_unknown_readonly'], <String, dynamic>{
          'keep': <int>[1, 2, 3],
        });
        // Calling build again starts from the pristine rawMap.
        expect(
          edited.buildUpdatedConfigMap()['network']['proxy']['enabled'],
          isFalse,
        );
      },
    );

    test(
      'defaults JSON includes all new editable keys and preserves unknown sections',
      () {
        final TransferStorageConfig t = _base();
        final Map<String, dynamic> updated = t.buildUpdatedConfigMap();
        expect(updated['download']['max_global_threads'], 8);
        expect(updated['download']['chunk_size_mb'], 16);
        expect(updated['download']['max_retries'], 3);
        expect(updated['upload']['max_global_threads'], 6);
        expect(updated['upload']['chunk_size_mb'], 4);
        expect(updated['upload']['max_retries'], 3);
        expect(updated['upload']['skip_hidden_files'], isFalse);
        expect(updated['upload']['skip_rapid_upload'], isFalse);
        expect(
          updated['download']['custom_download_flag'],
          'keep-download-flag',
        );
        expect(
          updated['unknown_top_level'],
          defaultSettingsRawConfig()['unknown_top_level'],
        );
      },
    );
  });

  group('FfiSettingsRepository new checks and reset', () {
    test(
      'save accepts boundary-valid new values (threads 1/64, chunks 1..32 or 4..32, retries 0/100, switches true) and sends them',
      () async {
        final List<String> sent = <String>[];
        final FfiSettingsRepository repo = FfiSettingsRepository(
          api: FfiSettingsApi(
            updateConfigJson: ({required String configJson}) async {
              sent.add(configJson);
              return _dto();
            },
          ),
        );
        final TransferStorageConfig base = _base();
        final TransferStorageConfig low = base.copyWith(
          downloadMaxGlobalThreads: 1,
          downloadChunkSizeMb: 1,
          downloadMaxRetries: 0,
          uploadMaxGlobalThreads: 1,
          uploadChunkSizeMb: 4,
          uploadMaxRetries: 0,
          uploadSkipHiddenFiles: true,
          uploadSkipRapidUpload: true,
        );
        final ConfigSaveResult lowResult = await repo.save(low);
        expect(lowResult.valid, isTrue);
        final TransferStorageConfig high = base.copyWith(
          downloadMaxGlobalThreads: 64,
          downloadChunkSizeMb: 32,
          downloadMaxRetries: 100,
          uploadMaxGlobalThreads: 64,
          uploadChunkSizeMb: 32,
          uploadMaxRetries: 100,
          uploadSkipHiddenFiles: false,
          uploadSkipRapidUpload: false,
        );
        final ConfigSaveResult highResult = await repo.save(high);
        expect(highResult.valid, isTrue);
        expect(sent, hasLength(2));
        final Map<String, dynamic> first =
            jsonDecode(sent[0]) as Map<String, dynamic>;
        expect(first['download']['max_global_threads'], 1);
        expect(first['download']['chunk_size_mb'], 1);
        expect(first['download']['max_retries'], 0);
        expect(first['upload']['max_global_threads'], 1);
        expect(first['upload']['chunk_size_mb'], 4);
        expect(first['upload']['max_retries'], 0);
        expect(first['upload']['skip_hidden_files'], isTrue);
        expect(first['upload']['skip_rapid_upload'], isTrue);
        final Map<String, dynamic> second =
            jsonDecode(sent[1]) as Map<String, dynamic>;
        expect(second['download']['max_global_threads'], 64);
        expect(second['download']['chunk_size_mb'], 32);
        expect(second['download']['max_retries'], 100);
        expect(second['upload']['max_global_threads'], 64);
        expect(second['upload']['chunk_size_mb'], 32);
        expect(second['upload']['max_retries'], 100);
        expect(second['upload']['skip_hidden_files'], isFalse);
        expect(second['upload']['skip_rapid_upload'], isFalse);
        expect(
          second['download']['custom_download_flag'],
          'keep-download-flag',
        );
        expect(
          second['unknown_top_level'],
          defaultSettingsRawConfig()['unknown_top_level'],
        );
      },
    );

    test(
      'save rejects every out-of-range/non-positive new value locally with invalid_argument and no FFI call',
      () async {
        int calls = 0;
        final FfiSettingsRepository repo = FfiSettingsRepository(
          api: FfiSettingsApi(
            updateConfigJson: ({required String configJson}) async {
              calls++;
              return _dto();
            },
          ),
        );
        final TransferStorageConfig base = _base();
        final List<({TransferStorageConfig config, String messagePart})>
        invalid = <({TransferStorageConfig config, String messagePart})>[
          (config: base.copyWith(downloadDir: '   '), messagePart: '下载目录不能为空'),
          (
            config: base.copyWith(downloadMaxConcurrentTasks: 0),
            messagePart: '最大同时下载任务数',
          ),
          (
            config: base.copyWith(uploadMaxConcurrentTasks: -1),
            messagePart: '最大同时上传任务数',
          ),
          (
            config: base.copyWith(downloadMaxGlobalThreads: 0),
            messagePart: '最大全局下载线程数',
          ),
          (
            config: base.copyWith(downloadMaxGlobalThreads: 65),
            messagePart: '最大全局下载线程数',
          ),
          (
            config: base.copyWith(uploadMaxGlobalThreads: 0),
            messagePart: '最大全局上传线程数',
          ),
          (
            config: base.copyWith(uploadMaxGlobalThreads: 65),
            messagePart: '最大全局上传线程数',
          ),
          (
            config: base.copyWith(downloadChunkSizeMb: 0),
            messagePart: '下载分片大小',
          ),
          (
            config: base.copyWith(downloadChunkSizeMb: 33),
            messagePart: '下载分片大小',
          ),
          (config: base.copyWith(uploadChunkSizeMb: 3), messagePart: '上传分片大小'),
          (config: base.copyWith(uploadChunkSizeMb: 33), messagePart: '上传分片大小'),
          (
            config: base.copyWith(downloadMaxRetries: -1),
            messagePart: '下载失败重试次数',
          ),
          (
            config: base.copyWith(downloadMaxRetries: 101),
            messagePart: '下载失败重试次数',
          ),
          (
            config: base.copyWith(uploadMaxRetries: -1),
            messagePart: '上传失败重试次数',
          ),
          (
            config: base.copyWith(uploadMaxRetries: 101),
            messagePart: '上传失败重试次数',
          ),
        ];
        for (final ({TransferStorageConfig config, String messagePart}) item
            in invalid) {
          await expectLater(
            repo.save(item.config),
            throwsA(
              isA<CoreException>()
                  .having(
                    (CoreException e) => e.code,
                    'code',
                    'invalid_argument',
                  )
                  .having((CoreException e) => e.retryable, 'retryable', false)
                  .having(
                    (CoreException e) => e.message,
                    'message',
                    contains(item.messagePart),
                  ),
            ),
            reason: item.messagePart,
          );
        }
        expect(calls, 0);
      },
    );

    test(
      'resetToRecommended calls binding, reloads full config for a message response, returns message+config',
      () async {
        final List<String> order = <String>[];
        final Map<String, dynamic> recommended =
            defaultSettingsRecommendedRawConfig(
              downloadDir: '/recommended/downloads',
            );
        recommended['unknown_top_level'] = <String, dynamic>{
          'label': 'reset-unknown',
        };
        final FfiSettingsRepository repo = FfiSettingsRepository(
          api: FfiSettingsApi(
            resetConfigToRecommended: () async {
              order.add('reset');
              final String message = '  已恢复为推荐配置  ';
              return message;
            },
            getConfigJson: () async {
              order.add('get');
              return jsonEncode(recommended);
            },
          ),
        );
        final ConfigResetResult result = await repo.resetToRecommended();
        expect(order, <String>['reset', 'get']);
        expect(result.message, '已恢复为推荐配置');
        expect(
          result.config.transferStorage.downloadDir,
          '/recommended/downloads',
        );
        expect(
          result.config.transferStorage.downloadMaxGlobalThreads,
          kDefaultDownloadMaxGlobalThreads,
        );
        expect(
          result.config.transferStorage.downloadChunkSizeMb,
          kDefaultDownloadChunkSizeMb,
        );
        expect(
          result.config.transferStorage.uploadMaxGlobalThreads,
          kDefaultUploadMaxGlobalThreads,
        );
        expect(result.config.transferStorage.uploadMaxConcurrentTasks, 5);
        expect(result.config.transferStorage.uploadSkipHiddenFiles, isFalse);
        expect(result.config.transferStorage.uploadSkipRapidUpload, isFalse);
        expect(result.config.rawMap['unknown_top_level'], <String, dynamic>{
          'label': 'reset-unknown',
        });
        // Saving from the reset baseline uses the reloaded raw map.
        final TransferStorageConfig edited = result.config.transferStorage
            .copyWith(downloadMaxRetries: 8);
        final Map<String, dynamic> saved = edited.buildUpdatedConfigMap();
        expect(saved['unknown_top_level'], <String, dynamic>{
          'label': 'reset-unknown',
        });
        expect(saved['download']['max_retries'], 8);
      },
    );

    test(
      'resetToRecommended accepts a direct full AppConfig JSON response without an extra load',
      () async {
        int getCalls = 0;
        final Map<String, dynamic> recommended =
            defaultSettingsRecommendedRawConfig();
        final FfiSettingsRepository repo = FfiSettingsRepository(
          api: FfiSettingsApi(
            resetConfigToRecommended: () async =>
                '  ${jsonEncode(recommended)}  ',
            getConfigJson: () async {
              getCalls++;
              return '{"unexpected":"reload"}';
            },
          ),
        );
        final ConfigResetResult result = await repo.resetToRecommended();
        expect(getCalls, 0);
        expect(result.message, isEmpty);
        expect(result.config.transferStorage.downloadMaxConcurrentTasks, 5);
        expect(result.config.transferStorage.downloadMaxRetries, 3);
        expect(result.config.rawMap['server']['port'], 18888);
        expect(result.config.rawMap['unknown_top_level']['label'], '推荐配置默认透传值');
      },
    );

    test(
      'resetToRecommended preserves reset BridgeError code/message/retryable and does not reload on failure',
      () async {
        int getCalls = 0;
        final FfiSettingsRepository repo = FfiSettingsRepository(
          api: FfiSettingsApi(
            resetConfigToRecommended: () async => throw rust.BridgeError(
              code: 'readonly_mode',
              message: '只读模式禁止恢复推荐配置',
              retryable: false,
            ),
            getConfigJson: () async {
              getCalls++;
              return jsonEncode(defaultSettingsRecommendedRawConfig());
            },
          ),
        );
        await expectLater(
          repo.resetToRecommended(),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'readonly_mode')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '只读模式禁止恢复推荐配置',
                )
                .having((CoreException e) => e.retryable, 'retryable', false),
          ),
        );
        expect(getCalls, 0);
      },
    );

    test(
      'reset reload failures wrap as config_reset_reload_failed with retryable true and preserve reason',
      () async {
        final Map<String, dynamic> recommended =
            defaultSettingsRecommendedRawConfig();
        // BridgeError from getConfigJson after successful reset.
        final FfiSettingsRepository reloadThrows = FfiSettingsRepository(
          api: FfiSettingsApi(
            resetConfigToRecommended: () async => '已恢复为推荐配置',
            getConfigJson: () async => throw rust.BridgeError(
              code: 'internal',
              message: '读取配置失败：磁盘繁忙',
              retryable: true,
            ),
          ),
        );
        await expectLater(
          reloadThrows.resetToRecommended(),
          throwsA(
            isA<CoreException>()
                .having(
                  (CoreException e) => e.code,
                  'code',
                  'config_reset_reload_failed',
                )
                .having((CoreException e) => e.retryable, 'retryable', isTrue)
                .having(
                  (CoreException e) => e.message,
                  'message',
                  contains('推荐配置已应用'),
                )
                .having(
                  (CoreException e) => e.message,
                  'message',
                  contains('读取配置失败：磁盘繁忙'),
                ),
          ),
        );
        // Malformed reload JSON after a message response.
        final FfiSettingsRepository reloadMalformed = FfiSettingsRepository(
          api: FfiSettingsApi(
            resetConfigToRecommended: () async => '已恢复为推荐配置',
            getConfigJson: () async => '{"download":',
          ),
        );
        await expectLater(
          reloadMalformed.resetToRecommended(),
          throwsA(
            isA<CoreException>()
                .having(
                  (CoreException e) => e.code,
                  'code',
                  'config_reset_reload_failed',
                )
                .having((CoreException e) => e.retryable, 'retryable', isTrue)
                .having(
                  (CoreException e) => e.message,
                  'message',
                  contains('配置 JSON 解析失败'),
                )
                .having(
                  (CoreException e) => e.message,
                  'message',
                  contains('推荐配置已应用'),
                ),
          ),
        );
        // Valid JSON but missing required config sections.
        final FfiSettingsRepository reloadInvalidShape = FfiSettingsRepository(
          api: FfiSettingsApi(
            resetConfigToRecommended: () async => '已恢复为推荐配置',
            getConfigJson: () async => '{"download":{}}',
          ),
        );
        await expectLater(
          reloadInvalidShape.resetToRecommended(),
          throwsA(
            isA<CoreException>()
                .having(
                  (CoreException e) => e.code,
                  'code',
                  'config_reset_reload_failed',
                )
                .having(
                  (CoreException e) => e.message,
                  'message',
                  contains('缺少 upload 对象'),
                ),
          ),
        );
        // Sanity: recommended fixture is itself valid.
        expect(
          ClientConfig.fromRawJson(
            jsonEncode(recommended),
          ).transferStorage.downloadDir,
          isNotEmpty,
        );
      },
    );

    test(
      'reset JSON-like but non-config/malformed response falls back to reloading authoritative config',
      () async {
        final Map<String, dynamic> recommended =
            defaultSettingsRecommendedRawConfig();
        int getCalls = 0;
        final FfiSettingsRepository repo = FfiSettingsRepository(
          api: FfiSettingsApi(
            resetConfigToRecommended: () async => '{not valid config}',
            getConfigJson: () async {
              getCalls++;
              return jsonEncode(recommended);
            },
          ),
        );
        final ConfigResetResult result = await repo.resetToRecommended();
        expect(getCalls, 1);
        expect(
          result.config.transferStorage.downloadMaxGlobalThreads,
          kDefaultDownloadMaxGlobalThreads,
        );
        expect(result.message, '{not valid config}');
      },
    );
  });

  group('FakeSettingsRepository reset & local validation', () {
    test(
      'resetToRecommended replaces state with recommended default preset and records resetCalls without save/load',
      () async {
        final FakeSettingsRepository repo = FakeSettingsRepository();
        final TransferStorageConfig before = await repo.load().then(
          (ClientConfig c) => c.transferStorage,
        );
        expect(before.downloadMaxGlobalThreads, 8);
        expect(repo.resetCalls, 0);
        final int loadCallsBefore = repo.loadCalls;
        final ConfigResetResult result = await repo.resetToRecommended();
        expect(repo.resetCalls, 1);
        expect(repo.saveCalls, 0);
        expect(repo.loadCalls, loadCallsBefore);
        expect(result.message, '已恢复为推荐配置');
        expect(
          result.config.transferStorage.downloadDir,
          r'D:\BaiduPCS\Downloads',
        );
        expect(result.config.transferStorage.downloadMaxGlobalThreads, 15);
        expect(result.config.transferStorage.downloadChunkSizeMb, 5);
        expect(result.config.transferStorage.downloadMaxConcurrentTasks, 5);
        expect(result.config.transferStorage.downloadMaxRetries, 3);
        expect(result.config.transferStorage.uploadMaxGlobalThreads, 10);
        expect(result.config.transferStorage.uploadChunkSizeMb, 4);
        expect(result.config.transferStorage.uploadMaxConcurrentTasks, 5);
        expect(result.config.transferStorage.uploadMaxRetries, 3);
        expect(result.config.transferStorage.uploadSkipHiddenFiles, isFalse);
        expect(result.config.transferStorage.uploadSkipRapidUpload, isFalse);
        expect(result.config.rawMap['server']['port'], 18888);
        expect(
          result.config.rawMap['download']['custom_download_flag'],
          'recommended-download-flag',
        );
        expect(result.config.rawMap['unknown_top_level']['label'], '推荐配置默认透传值');
        expect(repo.rawJson, repo.recommendedRawJson);
        final ClientConfig reloaded = await repo.load();
        expect(reloaded.transferStorage.downloadMaxConcurrentTasks, 5);
        expect(reloaded.rawMap['server']['port'], 18888);
        expect(identical(result.config.rawMap, reloaded.rawMap), isFalse);
      },
    );

    test(
      'reset supports custom recommendedRawConfig / setRecommendedRawConfig / resetMessage and save after reset uses new raw map',
      () async {
        final Map<String, dynamic> recommended =
            defaultSettingsRecommendedRawConfig(
              downloadDir: '/custom/recommended',
            );
        recommended['download']['max_global_threads'] = 2;
        recommended['upload']['chunk_size_mb'] = 24;
        recommended['upload']['skip_hidden_files'] = true;
        recommended['upload']['skip_rapid_upload'] = true;
        recommended['custom_recommended_marker'] = <String, dynamic>{
          'origin': 'preset',
        };
        final FakeSettingsRepository repo = FakeSettingsRepository(
          recommendedRawConfig: recommended,
          resetMessage: '自定义推荐配置已应用',
        );
        final ConfigResetResult result = await repo.resetToRecommended();
        expect(result.message, '自定义推荐配置已应用');
        expect(
          result.config.transferStorage.downloadDir,
          '/custom/recommended',
        );
        expect(result.config.transferStorage.downloadMaxGlobalThreads, 2);
        expect(result.config.transferStorage.uploadChunkSizeMb, 24);
        expect(result.config.transferStorage.uploadSkipHiddenFiles, isTrue);
        expect(result.config.transferStorage.uploadSkipRapidUpload, isTrue);
        expect(
          result.config.rawMap['custom_recommended_marker'],
          <String, dynamic>{'origin': 'preset'},
        );

        // Edit + save after reset starts from the recommended raw map baseline.
        final TransferStorageConfig edited = result.config.transferStorage
            .copyWith(downloadMaxRetries: 12, uploadSkipRapidUpload: false);
        await repo.save(edited);
        final Map<String, dynamic> saved =
            jsonDecode(repo.lastSavedConfigJson!) as Map<String, dynamic>;
        expect(saved['download']['download_dir'], '/custom/recommended');
        expect(saved['download']['max_retries'], 12);
        expect(saved['upload']['skip_rapid_upload'], isFalse);
        expect(saved['custom_recommended_marker'], <String, dynamic>{
          'origin': 'preset',
        });
        expect(saved['network']['proxy']['enabled'], isFalse);

        // Changing the preset via setter is used by the next reset.
        final Map<String, dynamic> second = defaultSettingsRecommendedRawConfig(
          downloadDir: '/second',
        );
        second['download']['max_global_threads'] = 7;
        repo.setRecommendedRawConfig(second);
        final ConfigResetResult secondResult = await repo.resetToRecommended();
        expect(repo.resetCalls, 2);
        expect(secondResult.config.transferStorage.downloadDir, '/second');
        expect(secondResult.config.transferStorage.downloadMaxGlobalThreads, 7);
        expect(
          secondResult.config.rawMap.containsKey('custom_recommended_marker'),
          isFalse,
        );
      },
    );

    test(
      'resetError script throws preserving previous state; next reset succeeds; malformed recommended config throws without mutating',
      () async {
        final FakeSettingsRepository repo = FakeSettingsRepository();
        final String before = repo.rawJson;
        repo.resetError = const CoreException(
          code: 'readonly_mode',
          message: '只读模式禁止恢复推荐配置',
          retryable: false,
        );
        await expectLater(
          repo.resetToRecommended(),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'readonly_mode')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '只读模式禁止恢复推荐配置',
                ),
          ),
        );
        expect(repo.resetCalls, 1);
        expect(repo.rawJson, before);
        expect(repo.currentConfig.downloadMaxGlobalThreads, 8);
        repo.resetError = null;
        final ConfigResetResult ok = await repo.resetToRecommended();
        expect(repo.resetCalls, 2);
        expect(ok.config.transferStorage.downloadMaxGlobalThreads, 15);
        // Malformed preset: parse fails before mutating _rawJson.
        final FakeSettingsRepository malformed = FakeSettingsRepository(
          recommendedRawJson: '{"download":{}}',
        );
        final String malformedBefore = malformed.rawJson;
        await expectLater(
          malformed.resetToRecommended(),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'config_invalid',
            ),
          ),
        );
        expect(malformed.resetCalls, 1);
        expect(malformed.rawJson, malformedBefore);
      },
    );

    test(
      'Fake save enforces the same new ranges as Ffi/local validation without mutating on failure',
      () async {
        final FakeSettingsRepository repo = FakeSettingsRepository();
        final TransferStorageConfig base = (await repo.load()).transferStorage;
        final String before = repo.rawJson;
        final List<({TransferStorageConfig config, String part})> invalid =
            <({TransferStorageConfig config, String part})>[
              (
                config: base.copyWith(downloadMaxGlobalThreads: 0),
                part: '最大全局下载线程数',
              ),
              (
                config: base.copyWith(downloadMaxGlobalThreads: 65),
                part: '最大全局下载线程数',
              ),
              (
                config: base.copyWith(uploadMaxGlobalThreads: 65),
                part: '最大全局上传线程数',
              ),
              (config: base.copyWith(downloadChunkSizeMb: 0), part: '下载分片大小'),
              (config: base.copyWith(downloadChunkSizeMb: 33), part: '下载分片大小'),
              (config: base.copyWith(uploadChunkSizeMb: 3), part: '上传分片大小'),
              (config: base.copyWith(uploadChunkSizeMb: 33), part: '上传分片大小'),
              (config: base.copyWith(downloadMaxRetries: -1), part: '下载失败重试次数'),
              (
                config: base.copyWith(downloadMaxRetries: 101),
                part: '下载失败重试次数',
              ),
              (config: base.copyWith(uploadMaxRetries: -1), part: '上传失败重试次数'),
              (config: base.copyWith(uploadMaxRetries: 101), part: '上传失败重试次数'),
            ];
        for (final ({TransferStorageConfig config, String part}) item
            in invalid) {
          await expectLater(
            repo.save(item.config),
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
                    contains(item.part),
                  ),
            ),
            reason: item.part,
          );
        }
        expect(repo.rawJson, before);
        expect(repo.currentConfig.downloadMaxGlobalThreads, 8);
        // Valid boundary save succeeds and persists new fields.
        final TransferStorageConfig valid = base.copyWith(
          downloadMaxGlobalThreads: 1,
          downloadChunkSizeMb: 1,
          downloadMaxRetries: 0,
          uploadMaxGlobalThreads: 64,
          uploadChunkSizeMb: 32,
          uploadMaxRetries: 100,
          uploadSkipHiddenFiles: true,
          uploadSkipRapidUpload: true,
        );
        final ConfigSaveResult result = await repo.save(valid);
        expect(result.valid, isTrue);
        expect(repo.currentConfig.downloadMaxGlobalThreads, 1);
        expect(repo.currentConfig.downloadChunkSizeMb, 1);
        expect(repo.currentConfig.downloadMaxRetries, 0);
        expect(repo.currentConfig.uploadMaxGlobalThreads, 64);
        expect(repo.currentConfig.uploadChunkSizeMb, 32);
        expect(repo.currentConfig.uploadMaxRetries, 100);
        expect(repo.currentConfig.uploadSkipHiddenFiles, isTrue);
        expect(repo.currentConfig.uploadSkipRapidUpload, isTrue);
        expect(
          repo.currentConfig.rawMap['unknown_top_level'],
          defaultSettingsRawConfig()['unknown_top_level'],
        );
      },
    );
  });

  group('downloadDirectoryPickerProvider', () {
    test(
      'defaults to null and can be overridden with an injectable picker',
      () async {
        final ProviderContainer defaults = ProviderContainer();
        addTearDown(defaults.dispose);
        expect(defaults.read(downloadDirectoryPickerProvider), isNull);

        int calls = 0;
        final ProviderContainer injected = ProviderContainer(
          overrides: <Override>[
            downloadDirectoryPickerProvider.overrideWithValue(() async {
              calls++;
              return r'E:\Picked Folder';
            }),
          ],
        );
        addTearDown(injected.dispose);
        final DownloadDirectoryPicker? picker = injected.read(
          downloadDirectoryPickerProvider,
        );
        expect(picker, isNotNull);
        expect(await picker!(), r'E:\Picked Folder');
        expect(calls, 1);
      },
    );
  });
}
