import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;

import '../models.dart';
import '../system_repository.dart';
import 'ffi_errors.dart';

typedef GetOpenFolderCapabilityCall =
    Future<rust.OpenFolderCapabilityDto> Function();
typedef OpenLocalFolderCall = Future<void> Function({required String path});

/// Optional injection surface for [FfiSystemRepository]. Defaults are the
/// generated Core bindings; tests provide callbacks without loading native code.
class FfiSystemApi {
  const FfiSystemApi({
    this.getOpenFolderCapability = rust.getOpenFolderCapability,
    this.openLocalFolder = rust.openLocalFolder,
  });

  final GetOpenFolderCapabilityCall getOpenFolderCapability;
  final OpenLocalFolderCall openLocalFolder;
}

/// Real FFI-backed [SystemRepository].
///
/// - Capability maps `OpenFolderCapabilityDto` (`supported`, verbatim `reason`).
/// - Opening forwards the raw path (UI trims card locations before calling) and
///   maps `BridgeError` -> [CoreException] via [guardFfi], preserving
///   code/message/retryable/details (e.g. Core `invalid_argument`, `not_found`,
///   `forbidden`, `internal`, with `status_code=<Core code>` diagnostics).
class FfiSystemRepository implements SystemRepository {
  FfiSystemRepository({
    FfiSystemApi? api,
    GetOpenFolderCapabilityCall? getOpenFolderCapability,
    OpenLocalFolderCall? openLocalFolder,
  }) : _api =
           api ??
           FfiSystemApi(
             getOpenFolderCapability:
                 getOpenFolderCapability ?? rust.getOpenFolderCapability,
             openLocalFolder: openLocalFolder ?? rust.openLocalFolder,
           );

  final FfiSystemApi _api;

  @override
  Future<OpenFolderCapability> getOpenFolderCapability() async {
    final rust.OpenFolderCapabilityDto dto = await guardFfi(
      () => _api.getOpenFolderCapability(),
    );
    return OpenFolderCapability(
      supported: dto.supported,
      reason: dto.reason,
    );
  }

  @override
  Future<void> openLocalFolder(String path) async {
    await guardFfi(() => _api.openLocalFolder(path: path));
  }
}
