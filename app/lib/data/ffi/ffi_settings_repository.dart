import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;

import '../models.dart';
import '../repositories.dart';
import 'ffi_errors.dart';

typedef GetConfigJsonCall = Future<String> Function();

typedef UpdateConfigJsonCall =
    Future<rust.ConfigUpdateResultDto> Function({required String configJson});

typedef ResetConfigToRecommendedCall = Future<String> Function();

/// Injectable generated FFI bindings for the settings/config domain.
class FfiSettingsApi {
  const FfiSettingsApi({
    this.getConfigJson = rust.getConfigJson,
    this.updateConfigJson = rust.updateConfigJson,
    this.resetConfigToRecommended = rust.resetConfigToRecommended,
  });

  final GetConfigJsonCall getConfigJson;
  final UpdateConfigJsonCall updateConfigJson;
  final ResetConfigToRecommendedCall resetConfigToRecommended;
}

/// Real settings repository backed by Core's complete config JSON.
///
/// Only the editable transfer/storage keys are replaced; every other
/// top-level section and every unknown nested key from the loaded raw map is
/// sent back untouched. `BridgeError` is mapped by [guardFfi] to
/// [CoreException].
class FfiSettingsRepository implements SettingsRepository {
  FfiSettingsRepository({FfiSettingsApi? api})
    : _api = api ?? const FfiSettingsApi();

  final FfiSettingsApi _api;

  @override
  Future<ClientConfig> load() async {
    final String raw = await guardFfi(() => _api.getConfigJson());
    return ClientConfig.fromRawJson(raw);
  }

  @override
  Future<ConfigSaveResult> save(TransferStorageConfig config) async {
    _validateForSave(config);
    final String json;
    try {
      json = config.buildUpdatedConfigJson();
    } on CoreException {
      rethrow;
    } catch (error) {
      throw CoreException(
        code: 'config_invalid',
        message: '配置序列化失败：$error',
        retryable: false,
      );
    }
    final rust.ConfigUpdateResultDto dto = await guardFfi(
      () => _api.updateConfigJson(configJson: json),
    );
    return ConfigSaveResult(
      message: dto.message,
      valid: dto.valid,
      exists: dto.exists,
      isWritable: dto.isWritable,
      isDirectory: dto.isDirectory,
      isMount: dto.isMount,
      validationMessage: dto.validationMessage,
      details: dto.details,
    );
  }

  /// Asks Core to reset/apply the recommended config and returns a complete
  /// baseline for the form.
  ///
  /// The generated binding is documented as returning Core's result message
  /// (`"已恢复为推荐配置"`), so after a successful reset we call
  /// `getConfigJson()` once to obtain the new full AppConfig. If a newer
  /// binding (or a fake/test binding) returns the full AppConfig JSON object
  /// directly instead, it is parsed and used without a second FFI call.
  ///
  /// Errors from the reset call itself propagate unchanged via [guardFfi].
  /// If the reset succeeded but reloading/parsing the new config failed, a
  /// distinct `config_reset_reload_failed` error explains that the reset was
  /// already applied and the UI must reload; current input is kept by the UI.
  @override
  Future<ConfigResetResult> resetToRecommended() async {
    final String raw = await guardFfi(_api.resetConfigToRecommended);
    final String trimmed = raw.trim();
    if (trimmed.startsWith('{')) {
      try {
        final ClientConfig direct = ClientConfig.fromRawJson(trimmed);
        return ConfigResetResult(config: direct);
      } on CoreException {
        // Not an AppConfig document (e.g. a message starting with "{" or a
        // malformed object); fall through to the authoritative reload below.
      } catch (_) {
        // Same as above; never leak non-Core parse exceptions.
      }
    }
    final ClientConfig reloaded = await _reloadAfterReset();
    return ConfigResetResult(config: reloaded, message: trimmed);
  }

  Future<ClientConfig> _reloadAfterReset() async {
    final String raw;
    try {
      raw = await guardFfi(_api.getConfigJson);
    } on CoreException catch (error) {
      throw _reloadAfterResetError(error.message);
    }
    try {
      return ClientConfig.fromRawJson(raw);
    } on CoreException catch (error) {
      throw _reloadAfterResetError(error.message);
    } catch (error) {
      throw _reloadAfterResetError('$error');
    }
  }

  CoreException _reloadAfterResetError(String detail) {
    final String cleaned = detail.trim();
    return CoreException(
      code: 'config_reset_reload_failed',
      message: cleaned.isEmpty
          ? '推荐配置已应用，但重新读取配置失败，请稍后重试加载。'
          : '推荐配置已应用，但重新读取配置失败：$cleaned。请稍后重试加载。',
      retryable: true,
    );
  }

  void _validateForSave(TransferStorageConfig config) {
    final String? problem = transferStorageValidationMessage(config);
    if (problem != null) {
      throw CoreException(
        code: 'invalid_argument',
        message: problem,
        retryable: false,
      );
    }
  }
}
