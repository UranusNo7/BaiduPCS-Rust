import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';

import '../models.dart';
import '../repositories.dart';
import 'ffi_errors.dart';
import 'ffi_mappers.dart';

typedef CreateShareCall =
    Future<rust.ShareCreatedDto> Function({
      required List<String> paths,
      required int period,
      String? pwd,
    });

typedef GetShareListCall =
    Future<rust.ShareListDto> Function({required int page});

typedef CancelShareCall =
    Future<rust.ShareCancelDto> Function({required Uint64List shareIds});

typedef ModifyShareExpireCall =
    Future<rust.ShareModifyExpireDto> Function({
      required Uint64List shareIds,
      required int days,
    });

typedef GetShareDetailCall =
    Future<rust.ShareDetailDto> Function({required BigInt shareId});

/// Injectable set of generated share FFI functions.
class FfiShareApi {
  const FfiShareApi({
    this.createShare = rust.createShare,
    this.getShareList = rust.getShareList,
    this.cancelShare = rust.cancelShare,
    this.modifyShareExpire = rust.modifyShareExpire,
    this.getShareDetail = rust.getShareDetail,
  });

  final CreateShareCall createShare;
  final GetShareListCall getShareList;
  final CancelShareCall cancelShare;
  final ModifyShareExpireCall modifyShareExpire;
  final GetShareDetailCall getShareDetail;
}

/// [ShareRepository] backed by Core's share use cases.
///
/// * [list] maps `getShareList(page:)` through [mapShareRecord].
/// * [create] forwards absolute [paths], [period] (0/1/7/30) and optional
///   [pwd] (`null`/blank → `null`, letting Core/Baidu generate the passcode).
/// * [cancel] parses string ids as unsigned 64-bit BigInts and passes them via
///   Flutter-Rust-Bridge's strict generalized `Uint64List` (elements BigInt).
/// * [modifyExpire] forwards `days` (1/3/7/30/-1) and maps per-item results;
///   partial failures are data in [ShareExpireResult], not exceptions.
/// * [detail] fetches the passcode on demand.
///
/// Every call goes through `guardFfi`, so `BridgeError` becomes
/// [CoreException] with Core's code/message/retryable preserved (share
/// business failures already arrive as BridgeError with the old message).
class FfiShareRepository implements ShareRepository {
  FfiShareRepository({FfiShareApi? api}) : _api = api ?? const FfiShareApi();

  final FfiShareApi _api;

  static final BigInt _maxShareId = BigInt.parse('18446744073709551615');

  BigInt _parseShareId(String raw) {
    final String value = raw.trim();
    final BigInt? parsed = BigInt.tryParse(value);
    if (parsed == null || parsed <= BigInt.zero || parsed > _maxShareId) {
      throw CoreException(
        code: 'invalid_argument',
        message: '无法识别的分享标识：$raw',
        retryable: false,
      );
    }
    return parsed;
  }

  Uint64List _shareIdsToTyped(List<String> shareIds) {
    if (shareIds.isEmpty) {
      throw const CoreException(
        code: 'invalid_argument',
        message: '分享标识列表不能为空',
        retryable: false,
      );
    }
    final List<BigInt> ids = <BigInt>[
      for (final String raw in shareIds) _parseShareId(raw),
    ];
    return Uint64List.fromList(ids);
  }

  @override
  Future<SharePage> list({int page = 1}) async {
    final rust.ShareListDto dto = await guardFfi(
      () => _api.getShareList(page: page),
    );
    return SharePage(
      items: List<ShareRecord>.unmodifiable(dto.list.map(mapShareRecord)),
      page: dto.page,
      hasMore: dto.hasMore,
      nextPage: bigIntToSafeInt(BigInt.from(dto.nextpage)),
    );
  }

  @override
  Future<ShareCreated> create({
    required List<String> paths,
    required int period,
    String? pwd,
  }) async {
    final String? cleanPwd = pwd == null || pwd.trim().isEmpty
        ? null
        : pwd.trim();
    final rust.ShareCreatedDto dto = await guardFfi(
      () => _api.createShare(
        paths: List<String>.of(paths),
        period: period,
        pwd: cleanPwd,
      ),
    );
    return ShareCreated(
      link: dto.link,
      pwd: dto.pwd,
      shareId: dto.shareid.toString(),
    );
  }

  @override
  Future<bool> cancel({required List<String> shareIds}) async {
    final Uint64List typedIds = _shareIdsToTyped(shareIds);
    final rust.ShareCancelDto dto = await guardFfi(
      () => _api.cancelShare(shareIds: typedIds),
    );
    return dto.success;
  }

  @override
  Future<ShareExpireResult> modifyExpire({
    required List<String> shareIds,
    required int days,
  }) async {
    final Uint64List typedIds = _shareIdsToTyped(shareIds);
    final rust.ShareModifyExpireDto dto = await guardFfi(
      () => _api.modifyShareExpire(shareIds: typedIds, days: days),
    );
    return ShareExpireResult(
      results: List<ShareExpireItemResult>.unmodifiable(
        dto.results.map(mapShareExpireItem),
      ),
      successCount: dto.successCount,
      failedCount: dto.failedCount,
    );
  }

  @override
  Future<ShareDetail> detail({required String shareId}) async {
    final BigInt id = _parseShareId(shareId);
    final rust.ShareDetailDto dto = await guardFfi(
      () => _api.getShareDetail(shareId: id),
    );
    return ShareDetail(pwd: dto.pwd, shortUrl: dto.shorturl);
  }
}
