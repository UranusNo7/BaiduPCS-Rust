import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;

import '../models.dart';
import '../repositories.dart';
import 'ffi_errors.dart';
import 'ffi_mappers.dart';

typedef ListCloudDlTasksCall = Future<List<rust.CloudDlTaskDto>> Function();
typedef RefreshCloudDlTasksCall = Future<List<rust.CloudDlTaskDto>> Function();
typedef ClearCloudDlTasksCall = Future<int> Function();
typedef AddCloudDlTaskCall =
    Future<rust.CloudDlAddResultDto> Function({
      required String sourceUrl,
      required String savePath,
      required bool autoDownload,
      String? localDownloadPath,
      required bool askDownloadPath,
      BigInt? uid,
    });
typedef CloudDlTaskOperationCall =
    Future<rust.CloudDlOperationDto> Function({required int taskId});

/// Generated FFI functions used by [FfiOfflineRepository].
///
/// Defaults point at the top-level generated bindings; unit tests inject fake
/// closures so the native library is never loaded.
class FfiOfflineApi {
  const FfiOfflineApi({
    this.listCloudDlTasks = rust.listCloudDlTasks,
    this.refreshCloudDlTasks = rust.refreshCloudDlTasks,
    this.clearCloudDlTasks = rust.clearCloudDlTasks,
    this.addCloudDlTask = rust.addCloudDlTask,
    this.cancelCloudDlTask = rust.cancelCloudDlTask,
    this.deleteCloudDlTask = rust.deleteCloudDlTask,
  });

  final ListCloudDlTasksCall listCloudDlTasks;
  final RefreshCloudDlTasksCall refreshCloudDlTasks;
  final ClearCloudDlTasksCall clearCloudDlTasks;
  final AddCloudDlTaskCall addCloudDlTask;
  final CloudDlTaskOperationCall cancelCloudDlTask;
  final CloudDlTaskOperationCall deleteCloudDlTask;
}

/// Offline-download repository backed by the in-process Rust Core.
///
/// Offline tasks are remote records strictly scoped to the active account by
/// Core. This adapter keeps no per-account cache; the controller/provider
/// lifecycle resets it after account switches. Every bridge error is mapped
/// through [guardFfi] to [CoreException].
class FfiOfflineRepository implements OfflineRepository {
  FfiOfflineRepository({FfiOfflineApi? api})
    : _api = api ?? const FfiOfflineApi();

  final FfiOfflineApi _api;

  @override
  Future<List<CloudDlTask>> list({bool refresh = false}) async {
    final List<rust.CloudDlTaskDto> dtos = await guardFfi(
      () => refresh ? _api.refreshCloudDlTasks() : _api.listCloudDlTasks(),
    );
    return dtos.map<CloudDlTask>(mapCloudDlTask).toList(growable: false);
  }

  @override
  Future<int> add({required String sourceUrl, required String savePath}) async {
    final rust.CloudDlAddResultDto result = await guardFfi(
      () => _api.addCloudDlTask(
        sourceUrl: sourceUrl,
        savePath: savePath,
        autoDownload: false,
        localDownloadPath: null,
        askDownloadPath: false,
        uid: null,
      ),
    );
    return result.taskId.toInt();
  }

  @override
  Future<OfflineOperationResult> cancel(int taskId) async {
    final rust.CloudDlOperationDto dto = await guardFfi(
      () => _api.cancelCloudDlTask(taskId: taskId),
    );
    return _mapOperation(dto);
  }

  @override
  Future<OfflineOperationResult> delete(int taskId) async {
    final rust.CloudDlOperationDto dto = await guardFfi(
      () => _api.deleteCloudDlTask(taskId: taskId),
    );
    return _mapOperation(dto);
  }

  @override
  Future<int> clear() {
    return guardFfi(() => _api.clearCloudDlTasks());
  }

  OfflineOperationResult _mapOperation(rust.CloudDlOperationDto dto) {
    final String message = dto.message?.trim() ?? '';
    return OfflineOperationResult(
      success: dto.success,
      message: message.isEmpty ? null : message,
    );
  }
}
