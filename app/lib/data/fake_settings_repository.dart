import 'dart:convert';

import 'models.dart';
import 'repositories.dart';

/// Demo raw Core config used by [FakeSettingsRepository]. Includes non-edited
/// sections and unknown nested fields to exercise raw-map preservation.
Map<String, dynamic> defaultSettingsRawConfig({
  String downloadDir = r'D:\BaiduPCS\Downloads',
}) {
  return <String, dynamic>{
    'server': <String, dynamic>{
      'host': '127.0.0.1',
      'port': 8080,
      'unknown_server_flag': true,
    },
    'download': <String, dynamic>{
      'download_dir': downloadDir,
      'default_directory': null,
      'recent_directory': null,
      'max_global_threads': 8,
      'chunk_size_mb': 16,
      'max_concurrent_tasks': 3,
      'max_retries': 3,
      'ask_each_time': true,
      'custom_download_flag': 'keep-download-flag',
    },
    'upload': <String, dynamic>{
      'max_global_threads': 6,
      'chunk_size_mb': 4,
      'max_concurrent_tasks': 2,
      'max_retries': 3,
      'skip_hidden_files': false,
      'skip_rapid_upload': false,
      'custom_upload_flag': 42,
    },
    'conflict_strategy': <String, dynamic>{
      'default_upload_strategy': 'smart_dedup',
      'default_download_strategy': 'overwrite',
      'custom_conflict_note': 'keep-conflict-note',
    },
    'network': <String, dynamic>{
      'proxy': <String, dynamic>{
        'enabled': false,
        'url': 'http://127.0.0.1:7890',
      },
      'custom_network_flag': true,
    },
    'filesystem': <String, dynamic>{
      'custom_filesystem_flag': '保留我',
      'watch_interval': 5,
    },
    'ui': <String, dynamic>{
      'remember_netdisk_path': true,
      'account_quick_bar': false,
      'highlight_dead_shares': true,
    },
    'unknown_top_level': <String, dynamic>{
      'nested': <int>[1, 2, 3],
      'label': '原样保留',
    },
  };
}

/// Recommended preset returned by [FakeSettingsRepository.resetToRecommended].
///
/// Mirrors the shape of the Core `AppConfig` JSON: download/upload recommended
/// limits, default strategies, and changed read-only/unknown passthrough
/// values so widget tests can verify the UI replaces its whole baseline with
/// the returned config instead of patching only a few visible fields.
Map<String, dynamic> defaultSettingsRecommendedRawConfig({
  String downloadDir = r'D:\BaiduPCS\Downloads',
}) {
  final Map<String, dynamic> config =
      (jsonDecode(
                jsonEncode(defaultSettingsRawConfig(downloadDir: downloadDir)),
              )
              as Map)
          .cast<String, dynamic>();
  (config['server'] as Map<String, dynamic>)['port'] = 18888;
  final Map<String, dynamic> download =
      config['download'] as Map<String, dynamic>;
  download['max_global_threads'] = kDefaultDownloadMaxGlobalThreads;
  download['chunk_size_mb'] = kDefaultDownloadChunkSizeMb;
  download['max_concurrent_tasks'] = 5;
  download['max_retries'] = kDefaultDownloadMaxRetries;
  download['ask_each_time'] = true;
  download['custom_download_flag'] = 'recommended-download-flag';
  final Map<String, dynamic> upload = config['upload'] as Map<String, dynamic>;
  upload['max_global_threads'] = kDefaultUploadMaxGlobalThreads;
  upload['chunk_size_mb'] = kDefaultUploadChunkSizeMb;
  upload['max_concurrent_tasks'] = 5;
  upload['max_retries'] = kDefaultUploadMaxRetries;
  upload['skip_hidden_files'] = false;
  upload['skip_rapid_upload'] = false;
  upload['custom_upload_flag'] = 420;
  final Map<String, dynamic> conflict =
      config['conflict_strategy'] as Map<String, dynamic>;
  conflict['default_download_strategy'] = 'overwrite';
  conflict['default_upload_strategy'] = 'smart_dedup';
  conflict['custom_conflict_note'] = 'recommended-conflict-note';
  final Map<String, dynamic> unknown =
      config['unknown_top_level'] as Map<String, dynamic>;
  unknown['label'] = '推荐配置默认透传值';
  return config;
}

/// In-memory settings repository for widget tests and demo-backed UI.
///
/// [load] returns the full raw JSON after scripted latency/errors. [save]
/// builds the updated JSON via [TransferStorageConfig.buildUpdatedConfigJson]
/// (preserving unknown fields), stores it on success and returns
/// [saveResultOverride] when provided (e.g. a `valid=false` path warning).
/// [resetToRecommended] replaces the stored config with the recommended preset
/// (configurable via [recommendedRawConfig]/[recommendedRawJson]) and returns
/// a complete [ClientConfig] baseline plus [resetMessage].
class FakeSettingsRepository implements SettingsRepository {
  FakeSettingsRepository({
    Map<String, dynamic>? rawConfig,
    String? rawJson,
    Map<String, dynamic>? recommendedRawConfig,
    String? recommendedRawJson,
    this.resetMessage = '已恢复为推荐配置',
    this.latency = Duration.zero,
  }) : _rawJson =
           rawJson ?? jsonEncode(rawConfig ?? defaultSettingsRawConfig()),
       _recommendedRawJson =
           recommendedRawJson ??
           jsonEncode(
             recommendedRawConfig ?? defaultSettingsRecommendedRawConfig(),
           );

  Duration latency;
  Object? loadError;
  Object? saveError;
  Object? resetError;
  ConfigSaveResult? saveResultOverride;
  String resetMessage;

  int loadCalls = 0;
  int saveCalls = 0;
  int resetCalls = 0;
  final List<TransferStorageConfig> savedConfigs = <TransferStorageConfig>[];
  String? lastSavedConfigJson;
  String? lastSavedDownloadDir;

  String _rawJson;
  String _recommendedRawJson;

  String get rawJson => _rawJson;
  String get recommendedRawJson => _recommendedRawJson;

  /// Replace the preset used by the next [resetToRecommended] call.
  void setRecommendedRawConfig(Map<String, dynamic> config) {
    _recommendedRawJson = jsonEncode(config);
  }

  TransferStorageConfig get currentConfig =>
      ClientConfig.fromRawJson(_rawJson).transferStorage;

  Future<void> _wait() async {
    if (latency > Duration.zero) await Future<void>.delayed(latency);
  }

  @override
  Future<ClientConfig> load() async {
    loadCalls++;
    await _wait();
    final Object? error = loadError;
    if (error != null) throw error;
    return ClientConfig.fromRawJson(_rawJson);
  }

  @override
  Future<ConfigSaveResult> save(TransferStorageConfig config) async {
    saveCalls++;
    savedConfigs.add(config);
    lastSavedDownloadDir = config.downloadDir;
    await _wait();
    final Object? error = saveError;
    if (error != null) throw error;
    final String? problem = transferStorageValidationMessage(config);
    if (problem != null) {
      throw CoreException(
        code: 'invalid_argument',
        message: problem,
        retryable: false,
      );
    }
    final String updatedJson = config.buildUpdatedConfigJson();
    _rawJson = updatedJson;
    lastSavedConfigJson = updatedJson;
    return saveResultOverride ??
        ConfigSaveResult(
          message: '配置保存成功',
          valid: true,
          exists: true,
          isWritable: true,
          isDirectory: true,
          isMount: false,
          validationMessage: '',
          details: null,
          // Keep warning-free default; message mirrors Core success copy.
        );
  }

  @override
  Future<ConfigResetResult> resetToRecommended() async {
    resetCalls++;
    await _wait();
    final Object? error = resetError;
    if (error != null) throw error;
    final ClientConfig config = ClientConfig.fromRawJson(_recommendedRawJson);
    _rawJson = _recommendedRawJson;
    return ConfigResetResult(config: config, message: resetMessage);
  }
}
