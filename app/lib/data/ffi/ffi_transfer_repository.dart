import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';

import '../models.dart';
import '../repositories.dart';
import 'ffi_errors.dart';
import 'ffi_mappers.dart';

typedef PreviewShareFilesCall =
    Future<rust.PreviewShareResultDto> Function({
      required String shareUrl,
      String? password,
      int? page,
      int? num,
    });

typedef PreviewShareDirCall =
    Future<rust.PreviewShareResultDto> Function({
      required String shortKey,
      required String shareid,
      required String uk,
      required String bdstoken,
      required String dir,
      int? page,
      int? num,
      String? kind,
      String? token,
    });

typedef CreateTransferCall =
    Future<rust.CreateTransferResultDto> Function({
      required String shareUrl,
      String? password,
      required String savePath,
      required BigInt saveFsId,
      bool? autoDownload,
      String? localDownloadPath,
      required bool isShareDirectDownload,
      Uint64List? selectedFsIds,
      BigInt? uid,
    });

typedef GetAllTransfersCall =
    Future<List<rust.TransferTaskDto>> Function({
      bool? isShareDirectDownload,
      BigInt? uid,
    });

typedef GetTransferCall =
    Future<rust.TransferTaskDto> Function({required String taskId});

typedef CancelTransferCall = Future<void> Function({required String taskId});

typedef DeleteTransferCall = Future<void> Function({required String taskId});

/// Injectable generated FFI bindings for the share-link transfer domain.
class FfiTransferApi {
  const FfiTransferApi({
    this.previewShareFiles = rust.previewShareFiles,
    this.previewShareDir = rust.previewShareDir,
    this.createTransfer = rust.createTransfer,
    this.getAllTransfers = rust.getAllTransfers,
    this.getTransfer = rust.getTransfer,
    this.cancelTransfer = rust.cancelTransfer,
    this.deleteTransfer = rust.deleteTransfer,
  });

  final PreviewShareFilesCall previewShareFiles;
  final PreviewShareDirCall previewShareDir;
  final CreateTransferCall createTransfer;
  final GetAllTransfersCall getAllTransfers;
  final GetTransferCall getTransfer;
  final CancelTransferCall cancelTransfer;
  final DeleteTransferCall deleteTransfer;
}

/// Real transfer repository. All calls go through [guardFfi] so Core's custom
/// business error codes/messages (`need_password`, `invalid_password`,
/// `share_expired`, `share_not_found`, `manager_not_ready`, `not_found`,
/// `insufficient_space`, `transfer_failed`, `download_failed`, `internal`) are
/// preserved verbatim on [CoreException]. Share credentials are only mapped
/// in memory and never logged or persisted.
class FfiTransferRepository implements TransferRepository {
  FfiTransferRepository({FfiTransferApi? api})
    : _api = api ?? const FfiTransferApi();

  final FfiTransferApi _api;

  String? _normalizedPassword(String? raw) {
    if (raw == null) return null;
    final String trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  CoreException _invalid(String message) => CoreException(
    code: 'invalid_argument',
    message: message,
    retryable: false,
  );

  @override
  Future<SharePreview> previewShareFiles({
    required String shareUrl,
    String? password,
    int? page,
    int? num,
  }) async {
    final String url = shareUrl.trim();
    if (url.isEmpty) throw _invalid('分享链接不能为空');
    final rust.PreviewShareResultDto result = await guardFfi(
      () => _api.previewShareFiles(
        shareUrl: url,
        password: _normalizedPassword(password),
        page: page,
        num: num,
      ),
    );
    return mapSharePreview(result);
  }

  @override
  Future<SharePreview> previewShareDir({
    required String shortKey,
    required String shareid,
    required String uk,
    required String bdstoken,
    required String dir,
    int? page,
    int? num,
    String? kind,
    String? token,
  }) async {
    final String key = shortKey.trim();
    if (key.isEmpty ||
        shareid.trim().isEmpty ||
        uk.trim().isEmpty ||
        bdstoken.trim().isEmpty) {
      throw _invalid('分享预览凭据不完整，请重新解析分享链接');
    }
    final rust.PreviewShareResultDto result = await guardFfi(
      () => _api.previewShareDir(
        shortKey: key,
        shareid: shareid.trim(),
        uk: uk.trim(),
        bdstoken: bdstoken.trim(),
        dir: dir,
        page: page,
        num: num,
        kind: kind,
        token: token,
      ),
    );
    return mapSharePreview(result);
  }

  @override
  Future<CreatedTransfer> createTransfer({
    required String shareUrl,
    String? password,
    required String savePath,
    required int saveFsId,
    bool? autoDownload,
    String? localDownloadPath,
    required bool isShareDirectDownload,
    List<int>? selectedFsIds,
  }) async {
    final String url = shareUrl.trim();
    if (url.isEmpty) throw _invalid('分享链接不能为空');
    final String targetPath = savePath.trim();
    if (targetPath.isEmpty) throw _invalid('保存目录不能为空');
    if (saveFsId < 0) throw _invalid('保存目录标识无效');
    Uint64List? typedIds;
    if (selectedFsIds != null) {
      if (selectedFsIds.isEmpty) throw _invalid('请至少选择一个要转存的文件');
      for (final int id in selectedFsIds) {
        if (id < 0) throw _invalid('转存条目标识无效');
      }
      typedIds = Uint64List.fromList(<BigInt>[
        for (final int id in selectedFsIds) BigInt.from(id),
      ]);
    }
    final rust.CreateTransferResultDto result = await guardFfi(
      () => _api.createTransfer(
        shareUrl: url,
        password: _normalizedPassword(password),
        savePath: targetPath,
        saveFsId: BigInt.from(saveFsId),
        autoDownload: autoDownload,
        localDownloadPath: localDownloadPath,
        isShareDirectDownload: isShareDirectDownload,
        selectedFsIds: typedIds,
        uid: null,
      ),
    );
    return mapCreatedTransfer(result);
  }

  @override
  Future<List<TransferJob>> list() async {
    final List<rust.TransferTaskDto> rows = await guardFfi(
      () => _api.getAllTransfers(),
    );
    return List<TransferJob>.unmodifiable(rows.map(mapTransferJob));
  }

  @override
  Future<TransferJob> get(String id) async {
    final String taskId = id.trim();
    if (taskId.isEmpty) throw _invalid('转存任务标识不能为空');
    final rust.TransferTaskDto row = await guardFfi(
      () => _api.getTransfer(taskId: taskId),
    );
    return mapTransferJob(row);
  }

  @override
  Future<void> cancel(String id) async {
    final String taskId = id.trim();
    if (taskId.isEmpty) throw _invalid('转存任务标识不能为空');
    await guardFfi(() => _api.cancelTransfer(taskId: taskId));
  }

  @override
  Future<void> delete(String id) async {
    final String taskId = id.trim();
    if (taskId.isEmpty) throw _invalid('转存任务标识不能为空');
    await guardFfi(() => _api.deleteTransfer(taskId: taskId));
  }
}
