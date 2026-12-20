import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/ffi/ffi_errors.dart';
import '../../data/ffi/ffi_settings_repository.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../data/repositories.dart';
import '../../src/rust/api/core_api.dart' as rust;
import 'android_storage.dart';

// -----------------------------------------------------------------------------
// Providers
// -----------------------------------------------------------------------------

/// Whether the Android public-download bootstrap/picker integration is active.
/// True only on the Android host; widget tests override it together with a
/// fake [androidStoragePlatformProvider]. Other platforms never touch the
/// channel or show Android permission UI.
final androidStorageEnabledProvider = Provider<bool>((Ref ref) {
  if (kIsWeb) return false;
  return Platform.isAndroid;
});

/// Native Android storage bridge. The default MethodChannel implementation is
/// only called when [androidStorageEnabledProvider] is true (and the picker is
/// injected in `main.dart` only on real Android + Core); tests inject a fake.
final androidStoragePlatformProvider = Provider<AndroidStoragePlatform>(
  (Ref ref) => const MethodChannelAndroidStoragePlatform(),
);

/// Config API used to read/update the complete raw AppConfig JSON for the
/// Android default-download-directory migration. Null unless wired by `main()`
/// for a real, available Core so demo/fallback/plain widget tests never call
/// RustLib or the method channel.
final androidStorageConfigApiProvider = Provider<AndroidStorageConfigApi?>(
  (Ref ref) => null,
);

/// Monotonic settings-form reload signal. Migration of the default download
/// directory bumps it so an already mounted Settings form reloads Core's fresh
/// config (keyed form rebuild) instead of showing the old internal path.
final settingsRefreshVersionProvider =
    NotifierProvider<SettingsRefreshVersionController, int>(
      SettingsRefreshVersionController.new,
    );

class SettingsRefreshVersionController extends Notifier<int> {
  @override
  int build() => 0;

  void bump() {
    state = state + 1;
  }
}

/// Application-level Android storage permission/migration controller.
///
/// Only active when Android integration is enabled, a real settings repository
/// exists, and a config API was injected. It is deliberately not auto-disposed
/// or invalidated on account switch: download_dir is a machine-level setting,
/// the host permission is not account-scoped, and repeated logins must not
/// re-run migration.
final androidStorageControllerProvider =
    NotifierProvider<AndroidStorageController, AndroidStorageState>(
      AndroidStorageController.new,
    );

// -----------------------------------------------------------------------------
// State
// -----------------------------------------------------------------------------

enum AndroidStorageStatus {
  /// Non-Android, demo/fallback, or dependency not wired: do nothing.
  disabled,

  /// Fetching public dir + checking storage permission.
  checking,

  /// Permission not granted; no ensure/migration attempted yet.
  needsPermission,

  /// System settings/runtime permission request is in flight.
  requestingPermission,

  /// Permission granted; creating/probing public dir and migrating config.
  preparing,

  /// Public dir ensured and config either migrated/idempotent/custom kept.
  ready,

  /// Recoverable failure (permission check/request, directory, config).
  error,
}

enum AndroidStorageFailureStage {
  permissionCheck,
  permissionRequest,
  directory,
  config,
}

const Object _unset = Object();

class AndroidStorageState {
  const AndroidStorageState({
    this.status = AndroidStorageStatus.disabled,
    this.publicDirectory,
    this.errorMessage,
    this.errorCode,
    this.failureStage,
    this.permissionDenied = false,
    this.migrated = false,
    this.preservedCustomDirectory = false,
    this.alreadyPublicDirectory = false,
  });

  final AndroidStorageStatus status;

  /// `<shared Download>/BaiduPCS` returned by the host (available once fetched,
  /// including needsPermission/error states).
  final String? publicDirectory;

  /// User-readable, localized failure message (Core text preserved when the
  /// migration config call failed). Never contains a stack trace.
  final String? errorMessage;
  final String? errorCode;
  final AndroidStorageFailureStage? failureStage;

  /// True when the user returned from a permission request without granting.
  final bool permissionDenied;

  /// True when this controller rewrote the legacy internal default to
  /// [publicDirectory] in the current app session.
  final bool migrated;

  /// True when an existing non-internal user directory was preserved as-is.
  final bool preservedCustomDirectory;

  /// True when the config already pointed at [publicDirectory] (no write).
  final bool alreadyPublicDirectory;

  bool get enabled => status != AndroidStorageStatus.disabled;
  bool get isBusy =>
      status == AndroidStorageStatus.checking ||
      status == AndroidStorageStatus.requestingPermission ||
      status == AndroidStorageStatus.preparing;
  bool get isReady => status == AndroidStorageStatus.ready;
  bool get needsPermission => status == AndroidStorageStatus.needsPermission;
  bool get hasError => status == AndroidStorageStatus.error;
  bool get permissionRequestFailed =>
      status == AndroidStorageStatus.error &&
      failureStage == AndroidStorageFailureStage.permissionRequest;

  String? get error => errorMessage;
  String? get publicDownloadDir => publicDirectory;
  bool get ready => isReady;

  AndroidStorageState copyWith({
    AndroidStorageStatus? status,
    Object? publicDirectory = _unset,
    Object? errorMessage = _unset,
    Object? errorCode = _unset,
    Object? failureStage = _unset,
    bool? permissionDenied,
    bool? migrated,
    bool? preservedCustomDirectory,
    bool? alreadyPublicDirectory,
  }) {
    return AndroidStorageState(
      status: status ?? this.status,
      publicDirectory: identical(publicDirectory, _unset)
          ? this.publicDirectory
          : publicDirectory as String?,
      errorMessage: identical(errorMessage, _unset)
          ? this.errorMessage
          : errorMessage as String?,
      errorCode: identical(errorCode, _unset)
          ? this.errorCode
          : errorCode as String?,
      failureStage: identical(failureStage, _unset)
          ? this.failureStage
          : failureStage as AndroidStorageFailureStage?,
      permissionDenied: permissionDenied ?? this.permissionDenied,
      migrated: migrated ?? this.migrated,
      preservedCustomDirectory:
          preservedCustomDirectory ?? this.preservedCustomDirectory,
      alreadyPublicDirectory:
          alreadyPublicDirectory ?? this.alreadyPublicDirectory,
    );
  }
}

// -----------------------------------------------------------------------------
// Config API + raw JSON migration
// -----------------------------------------------------------------------------

/// Minimal config API used for the default-download-dir migration. Production
/// uses Core's complete raw AppConfig JSON via FFI; tests inject an in-memory
/// implementation. Implementations throw on failure rather than returning a
/// guessed success.
abstract interface class AndroidStorageConfigApi {
  Future<String> getConfigJson();

  Future<void> updateConfigJson(String configJson);
}

/// FFI implementation using the existing injectable [FfiSettingsApi].
///
/// `getConfigJson` preserves all unknown/nested fields. `updateConfigJson`
/// awaits Core's result DTO and treats a `valid == false` result as an error
/// (retryable; never guessed as migrated); BridgeErrors become CoreException
/// with code/message/retryable/details intact through [guardFfi].
class FfiAndroidStorageConfigApi implements AndroidStorageConfigApi {
  FfiAndroidStorageConfigApi({FfiSettingsApi? api})
    : _api = api ?? const FfiSettingsApi();

  final FfiSettingsApi _api;

  @override
  Future<String> getConfigJson() => guardFfi(_api.getConfigJson);

  @override
  Future<void> updateConfigJson(String configJson) async {
    final rust.ConfigUpdateResultDto dto = await guardFfi(
      () => _api.updateConfigJson(configJson: configJson),
    );
    if (!dto.valid) {
      final String message = dto.validationMessage.trim().isNotEmpty
          ? dto.validationMessage.trim()
          : (dto.message.trim().isNotEmpty
                ? dto.message.trim()
                : '配置校验未通过');
      throw CoreException(
        code: 'config_invalid',
        message: message,
        retryable: true,
        details: dto.details,
      );
    }
  }
}

enum AndroidDownloadDirMigrationOutcome {
  migrated,
  alreadyPublic,
  preservedCustom,
}

class AndroidDownloadDirMigrationResult {
  const AndroidDownloadDirMigrationResult({
    required this.outcome,
    this.currentDirectory,
  });

  final AndroidDownloadDirMigrationOutcome outcome;
  final String? currentDirectory;

  bool get migrated => outcome == AndroidDownloadDirMigrationOutcome.migrated;
}

/// Pure raw-JSON migrator for Android's default download directory.
///
/// Rules (only old internal/inaccessible defaults are changed):
/// - empty/missing `download.download_dir` -> [publicDirectory];
/// - path under `<homeDirectory>/` (includes `<home>/downloads`) -> public;
/// - path starting `/data/user/` or `/data/data/` -> public;
/// - already equal to [publicDirectory] -> no write (`alreadyPublic`);
/// - any other path (e.g. `/storage/emulated/0/MyDownloads`) -> preserved;
/// - deep-copies the decoded raw map and changes ONLY `download.download_dir`;
///   every unknown top-level/nested field and value is sent back untouched.
///
/// Throws [AndroidStorageException] with readable contextual messages; errors
/// from get/update preserve CoreException's code/details. Never catches an
/// update failure as success.
class AndroidDownloadDirectoryMigrator {
  const AndroidDownloadDirectoryMigrator({
    required this.configApi,
    this.homeDirectory,
  });

  final AndroidStorageConfigApi configApi;
  final String? homeDirectory;

  Future<AndroidDownloadDirMigrationResult> migrate({
    required String publicDirectory,
  }) async {
    final String target = publicDirectory.trim();
    if (target.isEmpty) {
      throw const AndroidStorageException(
        'invalid_path',
        '公共下载目录路径为空，无法迁移下载目录配置',
      );
    }
    final String raw;
    try {
      raw = await configApi.getConfigJson();
    } catch (error) {
      throw _wrapConfigError('读取下载配置失败：', error, 'config_read_failed');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      throw const AndroidStorageException(
        'config_read_failed',
        '读取下载配置失败：配置不是有效的 JSON，无法自动迁移下载目录',
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw const AndroidStorageException(
        'config_read_failed',
        '读取下载配置失败：配置根节点不是 JSON 对象，无法自动迁移下载目录',
      );
    }
    final Map<String, dynamic> root =
        _deepCopyJson(decoded) as Map<String, dynamic>;
    final Object? existingDownload = root['download'];
    Map<String, dynamic> download;
    if (existingDownload == null) {
      download = <String, dynamic>{};
      root['download'] = download;
    } else if (existingDownload is Map<String, dynamic>) {
      download = existingDownload;
    } else {
      throw const AndroidStorageException(
        'config_read_failed',
        '读取下载配置失败：download 配置格式无效，无法自动迁移下载目录',
      );
    }
    final Object? rawDir = download['download_dir'];
    if (rawDir != null && rawDir is! String) {
      throw const AndroidStorageException(
        'config_read_failed',
        '读取下载配置失败：download.download_dir 格式无效，无法自动迁移下载目录',
      );
    }
    final String current = rawDir is String ? rawDir.trim() : '';
    if (rawDir is String &&
        _stripTrailingSlash(current) == _stripTrailingSlash(target)) {
      return AndroidDownloadDirMigrationResult(
        outcome: AndroidDownloadDirMigrationOutcome.alreadyPublic,
        currentDirectory: current,
      );
    }
    if (rawDir is String && !_isLegacyInternalDirectory(current, homeDirectory)) {
      return AndroidDownloadDirMigrationResult(
        outcome: AndroidDownloadDirMigrationOutcome.preservedCustom,
        currentDirectory: current,
      );
    }
    // Legacy/missing/empty internal default: only this nested value changes.
    download['download_dir'] = target;
    final String updated = jsonEncode(root);
    try {
      await configApi.updateConfigJson(updated);
    } catch (error) {
      throw _wrapConfigError('写入下载目录配置失败：', error, 'config_update_failed');
    }
    return AndroidDownloadDirMigrationResult(
      outcome: AndroidDownloadDirMigrationOutcome.migrated,
      currentDirectory: current,
    );
  }
}

Object? _deepCopyJson(Object? value) {
  if (value is Map) {
    return <String, dynamic>{
      for (final MapEntry<dynamic, dynamic> entry in value.entries)
        '${entry.key}': _deepCopyJson(entry.value),
    };
  }
  if (value is List) {
    return value.map<Object?>(_deepCopyJson).toList(growable: true);
  }
  return value;
}

String _stripTrailingSlash(String path) {
  String value = path.trim();
  while (value.length > 1 && value.endsWith('/')) {
    value = value.substring(0, value.length - 1);
  }
  return value;
}

bool _isLegacyInternalDirectory(String current, String? homeDirectory) {
  if (current.isEmpty) return true;
  if (current.startsWith('/data/user/') || current.startsWith('/data/data/')) {
    return true;
  }
  final String home = _stripTrailingSlash(homeDirectory ?? '');
  if (home.isNotEmpty && home != '/') {
    final String candidate = _stripTrailingSlash(current);
    if (candidate == home || candidate.startsWith('$home/')) return true;
  }
  return false;
}

AndroidStorageException _wrapConfigError(
  String action,
  Object error,
  String fallbackCode,
) {
  if (error is CoreException) {
    final String message = error.message.trim();
    return AndroidStorageException(
      error.code.trim().isEmpty ? fallbackCode : error.code,
      '$action${message.isEmpty ? '请稍后重试' : message}',
      details: error.details,
    );
  }
  if (error is AndroidStorageException) {
    final String message = error.message.trim();
    return AndroidStorageException(
      error.code.trim().isEmpty ? fallbackCode : error.code,
      message.isEmpty ? '$action请稍后重试' : '$action$message',
      details: error.details,
    );
  }
  return AndroidStorageException(
    fallbackCode,
    '$action请稍后重试',
  );
}

// -----------------------------------------------------------------------------
// Controller
// -----------------------------------------------------------------------------

class AndroidStorageController extends Notifier<AndroidStorageState> {
  AndroidStoragePlatform? _platform;
  AndroidStorageConfigApi? _configApi;
  String? _homeDirectory;
  bool _active = false;
  int _generation = 0;
  Future<AndroidStorageState>? _inFlight;
  Future<AndroidStorageState>? _initialization;

  @override
  AndroidStorageState build() {
    final bool enabled = ref.watch(androidStorageEnabledProvider);
    final bool settingsAvailable = ref.watch(
      settingsRepositoryProvider.select(
        (SettingsRepository? repository) => repository != null,
      ),
    );
    final AndroidStoragePlatform platform = ref.watch(
      androidStoragePlatformProvider,
    );
    final AndroidStorageConfigApi? configApi = ref.watch(
      androidStorageConfigApiProvider,
    );
    final String? homeDirectory = ref.watch(coreHomeDirectoryProvider);
    _generation++;
    _inFlight = null;
    _initialization = null;
    _platform = platform;
    _configApi = configApi;
    _homeDirectory = homeDirectory;
    _active = enabled && settingsAvailable && configApi != null;
    if (!_active) {
      return const AndroidStorageState();
    }
    final Future<AndroidStorageState> future = _run(
      (int generation) => _bootstrap(generation),
    );
    _initialization = future;
    return const AndroidStorageState(status: AndroidStorageStatus.checking);
  }

  /// Waits for the initial check/startup bootstrap (does not retry failures).
  Future<AndroidStorageState> initialize() async {
    final Future<AndroidStorageState>? initialization = _initialization;
    if (initialization != null) {
      try {
        await initialization;
      } catch (_) {
        // _bootstrap catches internally; defensive only.
      }
    }
    return state;
  }

  Future<AndroidStorageState> _run(
    Future<AndroidStorageState> Function(int generation) body,
  ) {
    final Future<AndroidStorageState>? existing = _inFlight;
    if (existing != null) return existing;
    final int generation = _generation;
    late final Future<AndroidStorageState> future;
    future = () async {
      try {
        return await body(generation);
      } finally {
        if (identical(_inFlight, future)) _inFlight = null;
      }
    }();
    _inFlight = future;
    return future;
  }

  bool _isCurrent(int generation) => ref.mounted && generation == _generation;

  AndroidStorageState _emit(int generation, AndroidStorageState next) {
    if (_isCurrent(generation)) {
      state = next;
    }
    return state;
  }

  /// Requests storage permission (joining an in-flight operation rather than
  /// launching a second system page), then ensures/migrates when granted.
  /// Returns the resulting state.
  Future<AndroidStorageState> requestPermission() async {
    final Future<AndroidStorageState>? initialization = _initialization;
    if (initialization != null &&
        _inFlight != null &&
        identical(_inFlight, initialization)) {
      try {
        await initialization;
      } catch (_) {
        // _bootstrap catches internally; defensive only.
      }
    }
    if (!ref.mounted) return state;
    final Future<AndroidStorageState>? existing = _inFlight;
    if (existing != null) return existing;
    if (!_active || state.status == AndroidStorageStatus.disabled) return state;
    final bool canRequest =
        state.status == AndroidStorageStatus.needsPermission ||
        state.permissionRequestFailed;
    if (!canRequest) return state;
    return _run((int generation) => _requestPermissionFlow(generation));
  }

  /// Retries the full bootstrap from the permission check through ensure and
  /// config migration. Joins any in-flight operation (single-flight/idempotent).
  Future<AndroidStorageState> retry() async {
    final Future<AndroidStorageState>? initialization = _initialization;
    if (initialization != null &&
        _inFlight != null &&
        identical(_inFlight, initialization)) {
      try {
        await initialization;
      } catch (_) {
        // Defensive only.
      }
    }
    if (!ref.mounted) return state;
    final Future<AndroidStorageState>? existing = _inFlight;
    if (existing != null) return existing;
    if (!_active || state.status == AndroidStorageStatus.disabled) return state;
    state = state.copyWith(
      status: AndroidStorageStatus.checking,
      errorMessage: null,
      errorCode: null,
      failureStage: null,
      permissionDenied: false,
    );
    return _run((int generation) => _bootstrap(generation));
  }

  Future<AndroidStorageState> _bootstrap(int generation) async {
    final AndroidStoragePlatform platform = _platform!;
    AndroidStorageFailureStage stage = AndroidStorageFailureStage.directory;
    try {
      final String rawPublicDir = await platform.getPublicDownloadDir();
      final String publicDir = rawPublicDir.trim();
      if (!_isCurrent(generation)) return state;
      if (publicDir.isEmpty) {
        return _fail(
          generation,
          stage: AndroidStorageFailureStage.directory,
          code: 'invalid_path',
          message: '无法获取手机公共下载目录，请稍后重试',
        );
      }
      stage = AndroidStorageFailureStage.permissionCheck;
      final bool permitted = await platform.hasStoragePermission();
      if (!_isCurrent(generation)) return state;
      if (!permitted) {
        return _emit(
          generation,
          AndroidStorageState(
            status: AndroidStorageStatus.needsPermission,
            publicDirectory: publicDir,
          ),
        );
      }
      return await _prepareAndMigrate(generation, publicDir);
    } catch (error) {
      return _fail(
        generation,
        stage: stage,
        code: _errorCode(error),
        message: _actionErrorMessage(
          stage == AndroidStorageFailureStage.permissionCheck
              ? '检查存储权限失败：'
              : '获取公共下载目录失败：',
          error,
        ),
      );
    }
  }

  Future<AndroidStorageState> _requestPermissionFlow(int generation) async {
    final AndroidStoragePlatform platform = _platform!;
    _emit(
      generation,
      state.copyWith(
        status: AndroidStorageStatus.requestingPermission,
        errorMessage: null,
        errorCode: null,
        failureStage: null,
        permissionDenied: false,
      ),
    );
    bool granted;
    try {
      granted = await platform.requestStoragePermission();
    } catch (error) {
      return _fail(
        generation,
        stage: AndroidStorageFailureStage.permissionRequest,
        code: _errorCode(error),
        message: _actionErrorMessage('请求存储权限失败：', error),
      );
    }
    if (!_isCurrent(generation)) return state;
    if (!granted) {
      return _emit(
        generation,
        AndroidStorageState(
          status: AndroidStorageStatus.needsPermission,
          publicDirectory: state.publicDirectory,
          permissionDenied: true,
        ),
      );
    }
    String? publicDir = state.publicDirectory;
    if (publicDir == null || publicDir.trim().isEmpty) {
      try {
        publicDir = (await platform.getPublicDownloadDir()).trim();
      } catch (error) {
        return _fail(
          generation,
          stage: AndroidStorageFailureStage.directory,
          code: _errorCode(error),
          message: _actionErrorMessage('获取公共下载目录失败：', error),
        );
      }
      if (!_isCurrent(generation)) return state;
    }
    if (publicDir.isEmpty) {
      return _fail(
        generation,
        stage: AndroidStorageFailureStage.directory,
        code: 'invalid_path',
        message: '无法获取手机公共下载目录，请稍后重试',
      );
    }
    return _prepareAndMigrate(generation, publicDir);
  }

  Future<AndroidStorageState> _prepareAndMigrate(
    int generation,
    String publicDir,
  ) async {
    final AndroidStoragePlatform platform = _platform!;
    _emit(
      generation,
      AndroidStorageState(
        status: AndroidStorageStatus.preparing,
        publicDirectory: publicDir,
      ),
    );
    bool ensured;
    try {
      ensured = await platform.ensureDirectory(publicDir);
    } catch (error) {
      return _fail(
        generation,
        stage: AndroidStorageFailureStage.directory,
        code: _errorCode(error),
        message: _actionErrorMessage('准备公共下载目录失败：', error),
      );
    }
    if (!_isCurrent(generation)) return state;
    if (!ensured) {
      return _fail(
        generation,
        stage: AndroidStorageFailureStage.directory,
        code: 'directory_unwritable',
        message:
            '无法创建或写入公共下载目录 Download/BaiduPCS，请确认已授予「所有文件访问权限」后重试。',
      );
    }
    AndroidDownloadDirMigrationResult result;
    try {
      result = await AndroidDownloadDirectoryMigrator(
        configApi: _configApi!,
        homeDirectory: _homeDirectory,
      ).migrate(publicDirectory: publicDir);
    } catch (error) {
      final AndroidStorageException mapped = error is AndroidStorageException
          ? error
          : AndroidStorageException(
              _errorCode(error),
              _actionErrorMessage('迁移下载目录配置失败：', error),
            );
      debugPrint(
        '[android-storage] config migration failed: ${mapped.code}',
      );
      return _fail(
        generation,
        stage: AndroidStorageFailureStage.config,
        code: mapped.code,
        message: mapped.message,
      );
    }
    if (!_isCurrent(generation)) return state;
    final AndroidStorageState ready = _emit(
      generation,
      AndroidStorageState(
        status: AndroidStorageStatus.ready,
        publicDirectory: publicDir,
        migrated:
            result.outcome == AndroidDownloadDirMigrationOutcome.migrated,
        preservedCustomDirectory:
            result.outcome ==
            AndroidDownloadDirMigrationOutcome.preservedCustom,
        alreadyPublicDirectory:
            result.outcome == AndroidDownloadDirMigrationOutcome.alreadyPublic,
      ),
    );
    // Let an already mounted Settings form reload Core's authoritative config;
    // also covers a retry that finds the target was already applied.
    if (_isCurrent(generation)) {
      ref.read(settingsRefreshVersionProvider.notifier).bump();
    }
    return ready;
  }

  AndroidStorageState _fail(
    int generation, {
    required AndroidStorageFailureStage stage,
    required String code,
    required String message,
  }) {
    debugPrint('[android-storage] bootstrap failed: stage=${stage.name} code=$code');
    return _emit(
      generation,
      state.copyWith(
        status: AndroidStorageStatus.error,
        errorMessage: message,
        errorCode: code,
        failureStage: stage,
        permissionDenied: false,
      ),
    );
  }

  String _errorCode(Object error) {
    if (error is AndroidStorageException) {
      return error.code.trim().isEmpty ? 'storage_error' : error.code;
    }
    if (error is CoreException) {
      return error.code.trim().isEmpty ? 'core_error' : error.code;
    }
    return 'storage_error';
  }

  String _actionErrorMessage(String action, Object error) {
    if (error is AndroidStorageException) {
      final String message = error.message.trim();
      return '$action${message.isEmpty ? '请稍后重试' : message}';
    }
    if (error is CoreException) {
      final String message = error.message.trim();
      return '$action${message.isEmpty ? '请稍后重试' : message}';
    }
    return '$action请稍后重试';
  }
}
