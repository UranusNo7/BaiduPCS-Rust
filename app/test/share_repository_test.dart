import 'package:baidupcs_app/data/fake_share_repository.dart';
import 'package:baidupcs_app/data/ffi/ffi_mappers.dart';
import 'package:baidupcs_app/data/ffi/ffi_share_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';

rust.ShareRecordDto _recordDto({
  BigInt? shareId,
  List<int> fsIds = const <int>[101, 102],
  String shortlink = 'https://pan.baidu.com/s/1abc',
  int status = 0,
  int public = 1,
  int typicalCategory = 0,
  String typicalPath = '/工作文档/资料',
  int expiredType = 0,
  int expiredTime = 1766000000,
  int viewCount = 12,
  int? downloadCount = 3,
  int? transferCount = 4,
}) {
  return rust.ShareRecordDto(
    shareId: shareId ?? BigInt.from(7001),
    fsIds: Int64List.fromList(fsIds),
    shortlink: shortlink,
    status: status,
    public: public,
    typicalCategory: typicalCategory,
    typicalPath: typicalPath,
    expiredType: expiredType,
    expiredTime: expiredTime,
    viewCount: viewCount,
    downloadCount: downloadCount,
    transferCount: transferCount,
  );
}

rust.ShareExpireItemDto _expireItemDto({
  BigInt? shareId,
  bool success = true,
  int? expiredType,
  int? expiredTime,
  String? expireDate,
  String? error,
}) {
  return rust.ShareExpireItemDto(
    shareId: shareId ?? BigInt.from(7001),
    success: success,
    expiredType: expiredType,
    expiredTime: expiredTime,
    expireDate: expireDate,
    error: error,
  );
}

rust.ShareListDto _listDto({
  List<rust.ShareRecordDto> list = const <rust.ShareRecordDto>[],
  int total = 0,
  int? count,
  bool hasMore = false,
  int nextpage = 0,
  int page = 1,
}) {
  return rust.ShareListDto(
    list: list,
    total: total,
    count: count ?? list.length,
    hasMore: hasMore,
    nextpage: nextpage,
    page: page,
  );
}

FfiShareRepository _throwingRepo(Object error) {
  return FfiShareRepository(
    api: FfiShareApi(
      createShare:
          ({
            required List<String> paths,
            required int period,
            String? pwd,
          }) async => throw error,
      getShareList: ({required int page}) async => throw error,
      cancelShare: ({required Uint64List shareIds}) async => throw error,
      modifyShareExpire:
          ({required Uint64List shareIds, required int days}) async =>
              throw error,
      getShareDetail: ({required BigInt shareId}) async => throw error,
    ),
  );
}

ShareRecord _record({
  String shareId = '1',
  String shortLink = 'https://pan.baidu.com/s/1abc',
  int status = 0,
  int public = 1,
  String typicalPath = '/资料/项目',
  int expiredType = 0,
  int expiredTimeSeconds = 1766000000,
  int viewCount = 7,
  int? downloadCount = 2,
  int? transferCount = 1,
  List<int> fsIds = const <int>[1, 2],
}) {
  return ShareRecord(
    shareId: shareId,
    fsIds: fsIds,
    shortLink: shortLink,
    status: status,
    public: public,
    typicalCategory: 0,
    typicalPath: typicalPath,
    expiredType: expiredType,
    expiredTimeSeconds: expiredTimeSeconds,
    viewCount: viewCount,
    downloadCount: downloadCount,
    transferCount: transferCount,
  );
}

void main() {
  group('share models / pure helpers', () {
    test(
      'validity/status/visibility flags cover normal, abnormal, expired, limited, permanent',
      () {
        final ShareRecord limited = _record(
          expiredType: 0,
          expiredTimeSeconds: 1766000000,
          status: 0,
          public: 1,
        );
        expect(limited.isNormal, isTrue);
        expect(limited.isAbnormal, isFalse);
        expect(limited.isPublic, isTrue);
        expect(limited.isPrivate, isFalse);
        expect(limited.isExpired, isFalse);
        expect(limited.isPermanent, isFalse);
        expect(limited.isLimited, isTrue);
        expect(
          limited.expiredAt,
          DateTime.fromMillisecondsSinceEpoch(1766000000 * 1000),
        );

        final ShareRecord expired = _record(
          expiredType: -1,
          expiredTimeSeconds: 0,
          status: 2,
          public: 0,
        );
        expect(expired.isNormal, isFalse);
        expect(expired.isAbnormal, isTrue);
        expect(expired.isPublic, isFalse);
        expect(expired.isPrivate, isTrue);
        expect(expired.isExpired, isTrue);
        expect(expired.isPermanent, isFalse);
        expect(expired.isLimited, isFalse);
        expect(expired.expiredAt, isNull);

        final ShareRecord permanent = _record(
          expiredType: 1,
          expiredTimeSeconds: 0,
        );
        expect(permanent.isPermanent, isTrue);
        expect(permanent.isExpired, isFalse);
        expect(permanent.isLimited, isFalse);
        expect(permanent.expiredAt, isNull);

        // Unknown future expiredType is never shown as permanent/expired.
        final ShareRecord unknownExpiry = _record(
          expiredType: 9,
          expiredTimeSeconds: 1766000000,
        );
        expect(unknownExpiry.isExpired, isFalse);
        expect(unknownExpiry.isPermanent, isFalse);
        expect(unknownExpiry.isLimited, isTrue);

        // Invalid/out-of-range expiry seconds produce no DateTime deadline.
        expect(_record(expiredTimeSeconds: -5).expiredAt, isNull);
        expect(_record(expiredTimeSeconds: 0).expiredAt, isNull);
        expect(_record(expiredTimeSeconds: 253402300800).expiredAt, isNull);
      },
    );

    test(
      'nullable download/transfer counts fall back to zero; copyWith updates expiry',
      () {
        final ShareRecord record = _record(
          downloadCount: null,
          transferCount: null,
        );
        expect(record.downloadCountValue, 0);
        expect(record.transferCountValue, 0);
        expect(
          _record(downloadCount: 0, transferCount: 5).downloadCountValue,
          0,
        );
        expect(_record(transferCount: 5).transferCountValue, 5);

        final ShareRecord updated = record.copyWith(
          expiredType: 1,
          expiredTimeSeconds: 0,
          status: 3,
        );
        expect(updated.isPermanent, isTrue);
        expect(updated.status, 3);
        expect(updated.shareId, record.shareId);
        expect(updated.typicalPath, record.typicalPath);
        expect(updated.fsIds, record.fsIds);
      },
    );

    test(
      'displayUrl normalizes full URLs, scheme-relative, host, /s/ and bare tokens',
      () {
        expect(normalizeShareLink(''), '');
        expect(normalizeShareLink('   '), '');
        expect(
          normalizeShareLink('https://pan.baidu.com/s/1abc?pwd=abcd'),
          'https://pan.baidu.com/s/1abc?pwd=abcd',
        );
        expect(
          normalizeShareLink(' http://example.com/x '),
          'http://example.com/x',
        );
        expect(
          normalizeShareLink('//pan.baidu.com/s/1abc'),
          'https://pan.baidu.com/s/1abc',
        );
        expect(
          normalizeShareLink('pan.baidu.com/s/1abc'),
          'https://pan.baidu.com/s/1abc',
        );
        expect(normalizeShareLink('/s/1abc'), 'https://pan.baidu.com/s/1abc');
        expect(normalizeShareLink('1abc'), 'https://pan.baidu.com/s/1abc');
        expect(
          _record(shortLink: '1abc').displayUrl,
          'https://pan.baidu.com/s/1abc',
        );
        expect(_record(shortLink: '').displayUrl, '');
        expect(
          const ShareCreated(
            link: '1abc',
            pwd: 'ab12',
            shareId: '1',
          ).displayLink,
          'https://pan.baidu.com/s/1abc',
        );
      },
    );

    test('copy text includes passcode only when present', () {
      expect(
        buildShareCopyText('1abc', 'ab12'),
        'https://pan.baidu.com/s/1abc 提取码：ab12',
      );
      expect(
        buildShareCopyText('https://pan.baidu.com/s/1abc', '   '),
        'https://pan.baidu.com/s/1abc',
      );
      expect(
        buildShareCopyText('https://pan.baidu.com/s/1abc', '  ab12  '),
        'https://pan.baidu.com/s/1abc 提取码：ab12',
      );
    });

    test(
      'option constants and ShareExpireResult flags match backend/frontend rules',
      () {
        expect(kShareCreatePeriods, <int>[0, 1, 7, 30]);
        expect(kShareModifyDays, <int>[1, 3, 7, 30, -1]);

        const ShareExpireResult ok = ShareExpireResult(
          results: <ShareExpireItemResult>[
            ShareExpireItemResult(shareId: '1', success: true),
          ],
          successCount: 1,
          failedCount: 0,
        );
        expect(ok.hasFailures, isFalse);
        expect(ok.allFailed, isFalse);

        const ShareExpireResult partial = ShareExpireResult(
          results: <ShareExpireItemResult>[
            ShareExpireItemResult(shareId: '1', success: true),
            ShareExpireItemResult(shareId: '2', success: false, error: '分享已过期'),
          ],
          successCount: 1,
          failedCount: 1,
        );
        expect(partial.hasFailures, isTrue);
        expect(partial.allFailed, isFalse);

        const ShareExpireResult allFailed = ShareExpireResult(
          results: <ShareExpireItemResult>[
            ShareExpireItemResult(shareId: '2', success: false, error: '分享已过期'),
          ],
          successCount: 0,
          failedCount: 1,
        );
        expect(allFailed.hasFailures, isTrue);
        expect(allFailed.allFailed, isTrue);
        expect(
          const ShareExpireResult(
            results: <ShareExpireItemResult>[],
            successCount: 0,
            failedCount: 0,
          ).hasFailures,
          isFalse,
        );
      },
    );
  });

  group('share DTO mapping', () {
    test(
      'mapShareRecord maps ids, fsIds, link, status, visibility, expiry, counters',
      () {
        final ShareRecord record = mapShareRecord(
          _recordDto(
            shareId: BigInt.parse('18446744073709551615'),
            fsIds: const <int>[9007199254740993, 42, -5],
            shortlink: '1abc',
            status: 2,
            public: 0,
            typicalCategory: 3,
            typicalPath: '/旅行照片/川西自驾 Vlog.mp4',
            expiredType: -1,
            expiredTime: 1765724400,
            viewCount: 31,
            downloadCount: 9,
            transferCount: 4,
          ),
        );
        expect(record.shareId, '18446744073709551615');
        // FRB's generalized Int64List exposes BigInt elements; negatives clamp 0.
        expect(record.fsIds, <int>[9007199254740993, 42, 0]);
        expect(record.shortLink, '1abc');
        expect(record.displayUrl, 'https://pan.baidu.com/s/1abc');
        expect(record.status, 2);
        expect(record.isAbnormal, isTrue);
        expect(record.public, 0);
        expect(record.isPrivate, isTrue);
        expect(record.typicalCategory, 3);
        expect(record.typicalPath, '/旅行照片/川西自驾 Vlog.mp4');
        expect(record.expiredType, -1);
        expect(record.isExpired, isTrue);
        expect(record.expiredTimeSeconds, 1765724400);
        expect(
          record.expiredAt,
          DateTime.fromMillisecondsSinceEpoch(1765724400 * 1000),
        );
        expect(record.viewCount, 31);
        expect(record.downloadCount, 9);
        expect(record.transferCount, 4);
      },
    );

    test(
      'mapShareRecord keeps nullable counts null and safely clamps negative PlatformInt64 values',
      () {
        final ShareRecord nullable = mapShareRecord(
          _recordDto(downloadCount: null, transferCount: null, expiredTime: 0),
        );
        expect(nullable.downloadCount, isNull);
        expect(nullable.transferCount, isNull);
        expect(nullable.downloadCountValue, 0);
        expect(nullable.transferCountValue, 0);
        expect(nullable.expiredType, 0);
        expect(nullable.isLimited, isTrue);
        expect(nullable.expiredAt, isNull);

        final ShareRecord clamped = mapShareRecord(
          _recordDto(
            fsIds: const <int>[-1],
            expiredTime: -100,
            downloadCount: -3,
            transferCount: -9,
          ),
        );
        expect(clamped.fsIds, <int>[0]);
        expect(clamped.expiredTimeSeconds, 0);
        expect(clamped.downloadCount, 0);
        expect(clamped.transferCount, 0);
        expect(clamped.expiredAt, isNull);
      },
    );

    test(
      'mapShareExpireItem maps per-share result fields and trims optional text',
      () {
        final ShareExpireItemResult success = mapShareExpireItem(
          _expireItemDto(
            shareId: BigInt.parse('9007199254740993'),
            success: true,
            expiredType: 0,
            expiredTime: 1766000000,
            expireDate: '  2027-01-01  ',
            error: '   ',
          ),
        );
        expect(success.shareId, '9007199254740993');
        expect(success.success, isTrue);
        expect(success.expiredType, 0);
        expect(success.expiredTimeSeconds, 1766000000);
        expect(success.expireDate, '2027-01-01');
        expect(success.error, isNull);

        final ShareExpireItemResult failure = mapShareExpireItem(
          _expireItemDto(
            shareId: BigInt.from(7002),
            success: false,
            error: '  分享已过期  ',
          ),
        );
        expect(failure.shareId, '7002');
        expect(failure.success, isFalse);
        expect(failure.expiredType, isNull);
        expect(failure.expiredTimeSeconds, isNull);
        expect(failure.expireDate, isNull);
        expect(failure.error, '分享已过期');

        final ShareExpireItemResult clamped = mapShareExpireItem(
          _expireItemDto(expiredTime: -7),
        );
        expect(clamped.expiredTimeSeconds, 0);
      },
    );
  });

  group('FfiShareRepository', () {
    test(
      'list forwards page and maps ShareListDto items/page/hasMore/nextPage',
      () async {
        final List<int> pages = <int>[];
        rust.ShareListDto next = _listDto(
          list: <rust.ShareRecordDto>[
            _recordDto(
              shareId: BigInt.from(101),
              fsIds: const <int>[1, 2, 3],
              typicalPath: '/资料/一',
            ),
            _recordDto(
              shareId: BigInt.from(102),
              fsIds: const <int>[9],
              expiredType: 1,
              expiredTime: 0,
              status: 1,
            ),
          ],
          total: 5,
          count: 2,
          hasMore: true,
          nextpage: 2,
          page: 1,
        );
        final FfiShareRepository repo = FfiShareRepository(
          api: FfiShareApi(
            getShareList: ({required int page}) async {
              pages.add(page);
              return next;
            },
          ),
        );
        final SharePage first = await repo.list();
        expect(pages, <int>[1]);
        expect(first.page, 1);
        expect(first.hasMore, isTrue);
        expect(first.nextPage, 2);
        expect(first.canLoadMore, isTrue);
        expect(first.items.map((ShareRecord r) => r.shareId), <String>[
          '101',
          '102',
        ]);
        expect(first.items.first.fsIds, <int>[1, 2, 3]);
        expect(first.items.last.status, 1);
        expect(first.items.last.isPermanent, isTrue);

        next = _listDto(
          list: const <rust.ShareRecordDto>[],
          page: 3,
          hasMore: false,
          nextpage: 0,
        );
        final SharePage second = await repo.list(page: 3);
        expect(pages, <int>[1, 3]);
        expect(second.page, 3);
        expect(second.items, isEmpty);
        expect(second.hasMore, isFalse);
        expect(second.nextPage, 0);
        expect(second.canLoadMore, isFalse);
      },
    );

    test('list clamps a negative nextpage to 0', () async {
      final FfiShareRepository repo = FfiShareRepository(
        api: FfiShareApi(
          getShareList: ({required int page}) async =>
              _listDto(page: 1, hasMore: true, nextpage: -1),
        ),
      );
      final SharePage page = await repo.list();
      expect(page.nextPage, 0);
      expect(page.canLoadMore, isFalse);
    });

    test(
      'create forwards paths/period/pwd (blank pwd → null) and maps link/pwd/shareId',
      () async {
        final List<String> calls = <String>[];
        List<String> capturedPaths = <String>[];
        final FfiShareRepository repo = FfiShareRepository(
          api: FfiShareApi(
            createShare:
                ({
                  required List<String> paths,
                  required int period,
                  String? pwd,
                }) async {
                  calls.add('period=$period|pwd=$pwd|paths=${paths.join(',')}');
                  capturedPaths = List<String>.of(paths);
                  return rust.ShareCreatedDto(
                    link: 'https://pan.baidu.com/s/1created',
                    pwd: 'ab12',
                    shareid: BigInt.from(9007199254740993),
                  );
                },
          ),
        );
        final ShareCreated withPwd = await repo.create(
          paths: <String>['/工作文档/报告.pdf', '/我的资源'],
          period: 7,
          pwd: '  Ab12  ',
        );
        expect(capturedPaths, <String>['/工作文档/报告.pdf', '/我的资源']);
        expect(withPwd.link, 'https://pan.baidu.com/s/1created');
        expect(withPwd.pwd, 'ab12');
        expect(withPwd.shareId, '9007199254740993');
        expect(withPwd.displayLink, 'https://pan.baidu.com/s/1created');
        expect(calls, <String>['period=7|pwd=Ab12|paths=/工作文档/报告.pdf,/我的资源']);

        await repo.create(
          paths: const <String>['/根目录文件.txt'],
          period: 0,
          pwd: null,
        );
        await repo.create(
          paths: const <String>['/根目录文件.txt'],
          period: 30,
          pwd: '   ',
        );
        expect(calls[1], 'period=0|pwd=null|paths=/根目录文件.txt');
        expect(calls[2], 'period=30|pwd=null|paths=/根目录文件.txt');
      },
    );

    test(
      'cancel converts decimal ids to generalized Uint64List (BigInt elements) and returns success flag',
      () async {
        List<BigInt>? captured;
        bool flag = true;
        final FfiShareRepository repo = FfiShareRepository(
          api: FfiShareApi(
            cancelShare: ({required Uint64List shareIds}) async {
              captured = shareIds.toList();
              return rust.ShareCancelDto(success: flag);
            },
          ),
        );
        final bool ok = await repo.cancel(
          shareIds: <String>[
            '9007199254740993',
            ' 42 ',
            '18446744073709551615',
          ],
        );
        expect(ok, isTrue);
        expect(captured, <BigInt>[
          BigInt.parse('9007199254740993'),
          BigInt.from(42),
          BigInt.parse('18446744073709551615'),
        ]);

        flag = false;
        expect(await repo.cancel(shareIds: <String>['1']), isFalse);
        expect(captured, <BigInt>[BigInt.one]);
      },
    );

    test('cancel rejects empty/invalid/out-of-range ids before FFI', () async {
      int calls = 0;
      final FfiShareRepository repo = FfiShareRepository(
        api: FfiShareApi(
          cancelShare: ({required Uint64List shareIds}) async {
            calls++;
            return const rust.ShareCancelDto(success: true);
          },
        ),
      );
      for (final List<String> bad in <List<String>>[
        <String>[],
        <String>['abc'],
        <String>[''],
        <String>['0'],
        <String>['-1'],
        <String>['18446744073709551616'],
        <String>['1', 'oops'],
      ]) {
        await expectLater(
          repo.cancel(shareIds: bad),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'invalid_argument')
                .having((CoreException e) => e.retryable, 'retryable', isFalse),
          ),
          reason: 'bad ids: $bad',
        );
      }
      expect(calls, 0);
    });

    test(
      'modifyExpire forwards typed ids + days and maps per-share results (including partial failures)',
      () async {
        List<BigInt>? capturedIds;
        int? capturedDays;
        final FfiShareRepository repo = FfiShareRepository(
          api: FfiShareApi(
            modifyShareExpire:
                ({required Uint64List shareIds, required int days}) async {
                  capturedIds = shareIds.toList();
                  capturedDays = days;
                  return rust.ShareModifyExpireDto(
                    results: <rust.ShareExpireItemDto>[
                      _expireItemDto(
                        shareId: BigInt.from(7001),
                        success: true,
                        expiredType: 0,
                        expiredTime: 1766000000,
                        expireDate: '2027-01-01',
                      ),
                      _expireItemDto(
                        shareId: BigInt.from(7002),
                        success: false,
                        error: '  分享已失效  ',
                      ),
                    ],
                    successCount: 1,
                    failedCount: 1,
                  );
                },
          ),
        );
        final ShareExpireResult result = await repo.modifyExpire(
          shareIds: <String>['7001', '7002'],
          days: 3,
        );
        expect(capturedIds, <BigInt>[BigInt.from(7001), BigInt.from(7002)]);
        expect(capturedDays, 3);
        expect(result.successCount, 1);
        expect(result.failedCount, 1);
        expect(result.hasFailures, isTrue);
        expect(result.allFailed, isFalse);
        expect(result.results, hasLength(2));
        expect(result.results[0].shareId, '7001');
        expect(result.results[0].success, isTrue);
        expect(result.results[0].expiredType, 0);
        expect(result.results[0].expiredTimeSeconds, 1766000000);
        expect(result.results[0].expireDate, '2027-01-01');
        expect(result.results[1].shareId, '7002');
        expect(result.results[1].success, isFalse);
        expect(result.results[1].error, '分享已失效');

        // Permanent uses -1.
        await repo.modifyExpire(shareIds: <String>['7001'], days: -1);
        expect(capturedDays, -1);
      },
    );

    test('modifyExpire rejects empty/invalid ids before FFI', () async {
      int calls = 0;
      final FfiShareRepository repo = FfiShareRepository(
        api: FfiShareApi(
          modifyShareExpire:
              ({required Uint64List shareIds, required int days}) async {
                calls++;
                return const rust.ShareModifyExpireDto(
                  results: <rust.ShareExpireItemDto>[],
                  successCount: 0,
                  failedCount: 0,
                );
              },
        ),
      );
      await expectLater(
        repo.modifyExpire(shareIds: const <String>[], days: 7),
        throwsA(
          isA<CoreException>().having(
            (e) => e.code,
            'code',
            'invalid_argument',
          ),
        ),
      );
      await expectLater(
        repo.modifyExpire(shareIds: const <String>['not-a-number'], days: 7),
        throwsA(
          isA<CoreException>().having(
            (e) => e.code,
            'code',
            'invalid_argument',
          ),
        ),
      );
      expect(calls, 0);
    });

    test(
      'detail parses shareId to BigInt and returns pwd/shortUrl; invalid id rejected before FFI',
      () async {
        final List<BigInt> ids = <BigInt>[];
        final FfiShareRepository repo = FfiShareRepository(
          api: FfiShareApi(
            getShareDetail: ({required BigInt shareId}) async {
              ids.add(shareId);
              return const rust.ShareDetailDto(pwd: 'ab12', shorturl: '1abc');
            },
          ),
        );
        final ShareDetail detail = await repo.detail(
          shareId: ' 9007199254740993 ',
        );
        expect(detail.pwd, 'ab12');
        expect(detail.shortUrl, '1abc');
        expect(ids, <BigInt>[BigInt.parse('9007199254740993')]);

        for (final String bad in <String>[
          '',
          'abc',
          '0',
          '-5',
          '18446744073709551616',
        ]) {
          await expectLater(
            repo.detail(shareId: bad),
            throwsA(
              isA<CoreException>().having(
                (CoreException e) => e.code,
                'code',
                'invalid_argument',
              ),
            ),
            reason: 'bad id: $bad',
          );
        }
        expect(ids, hasLength(1));
      },
    );

    test(
      'every share FFI method maps BridgeError to CoreException preserving code/message/retryable',
      () async {
        const rust.BridgeError error = rust.BridgeError(
          code: 'not_authenticated',
          message: '尚未登录，请先登录百度网盘账号',
          retryable: false,
        );
        final FfiShareRepository repo = _throwingRepo(error);
        final List<Future<Object?> Function()> calls =
            <Future<Object?> Function()>[
              () => repo.list(),
              () => repo.list(page: 2),
              () => repo.create(paths: <String>['/a'], period: 7),
              () => repo.cancel(shareIds: <String>['1']),
              () => repo.modifyExpire(shareIds: <String>['1'], days: 7),
              () => repo.detail(shareId: '1'),
            ];
        for (final Future<Object?> Function() call in calls) {
          await expectLater(
            call(),
            throwsA(
              isA<CoreException>()
                  .having(
                    (CoreException e) => e.code,
                    'code',
                    'not_authenticated',
                  )
                  .having(
                    (CoreException e) => e.message,
                    'message',
                    '尚未登录，请先登录百度网盘账号',
                  )
                  .having(
                    (CoreException e) => e.retryable,
                    'retryable',
                    isFalse,
                  ),
            ),
          );
        }
      },
    );

    test(
      'share business errors preserve internal/invalid_argument/not_found messages and retryable; non-bridge passes through',
      () async {
        for (final ({String code, String message, bool retryable}) spec
            in <({String code, String message, bool retryable})>[
              (
                code: 'invalid_argument',
                message: '提取码必须为 4 位',
                retryable: false,
              ),
              (
                code: 'internal',
                message: '创建分享失败: errno=115 参数错误',
                retryable: true,
              ),
              (code: 'not_found', message: '分享不存在或已取消', retryable: false),
              (
                code: 'account_unavailable',
                message: '账号不可用，请重新登录',
                retryable: false,
              ),
            ]) {
          final FfiShareRepository repo = _throwingRepo(
            rust.BridgeError(
              code: spec.code,
              message: spec.message,
              retryable: spec.retryable,
            ),
          );
          await expectLater(
            repo.list(),
            throwsA(
              isA<CoreException>()
                  .having((CoreException e) => e.code, 'code', spec.code)
                  .having(
                    (CoreException e) => e.message,
                    'message',
                    spec.message,
                  )
                  .having(
                    (CoreException e) => e.retryable,
                    'retryable',
                    spec.retryable,
                  ),
            ),
          );
        }
        final FfiShareRepository plain = _throwingRepo(StateError('plain'));
        await expectLater(plain.list(), throwsA(isA<StateError>()));
      },
    );
  });

  group('FakeShareRepository', () {
    test(
      'default demo has normal-limited/permanent/expired-abnormal records; list pages and errors are scriptable',
      () async {
        final FakeShareRepository repo = FakeShareRepository(
          latency: Duration.zero,
        );
        expect(repo.records, hasLength(3));
        expect(repo.records.map((ShareRecord r) => r.shareId), <String>[
          '10001',
          '10002',
          '10003',
        ]);
        final ShareRecord limited = repo.records[0];
        expect(limited.isNormal, isTrue);
        expect(limited.isLimited, isTrue);
        expect(limited.isPublic, isTrue);
        expect(limited.expiredAt!.isAfter(DateTime.now()), isTrue);
        final ShareRecord permanent = repo.records[1];
        expect(permanent.isNormal, isTrue);
        expect(permanent.isPermanent, isTrue);
        expect(permanent.isPrivate, isTrue);
        expect(permanent.downloadCount, isNull);
        final ShareRecord expired = repo.records[2];
        expect(expired.isAbnormal, isTrue);
        expect(expired.isExpired, isTrue);
        expect(expired.transferCount, isNull);
        expect(expired.fsIds, hasLength(3));

        final SharePage first = await repo.list();
        expect(first.page, 1);
        expect(first.items, hasLength(3));
        expect(first.hasMore, isFalse);
        expect(first.nextPage, 0);
        expect(first.canLoadMore, isFalse);
        expect(repo.listCalls, 1);
        expect(repo.listPages, <int>[1]);

        // Scriptable page size.
        repo.pageSize = 2;
        final SharePage p1 = await repo.list(page: 1);
        expect(p1.items.map((ShareRecord r) => r.shareId), <String>[
          '10001',
          '10002',
        ]);
        expect(p1.hasMore, isTrue);
        expect(p1.nextPage, 2);
        final SharePage p2 = await repo.list(page: 2);
        expect(p2.items.map((ShareRecord r) => r.shareId), <String>['10003']);
        expect(p2.hasMore, isFalse);
        expect(p2.nextPage, 0);
        final SharePage p3 = await repo.list(page: 3);
        expect(p3.items, isEmpty);
        expect(p3.hasMore, isFalse);
        expect(p3.nextPage, 0);
        expect(repo.listPages.skip(1), <int>[1, 2, 3]);

        await expectLater(
          repo.list(page: 0),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'invalid_argument',
            ),
          ),
        );

        repo.pageErrors[2] = const CoreException(
          code: 'internal',
          message: '加载第 2 页失败: 网络不可用',
          retryable: true,
        );
        await expectLater(
          repo.list(page: 2),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '加载第 2 页失败: 网络不可用',
            ),
          ),
        );
        repo.pageErrors.clear();
        repo.listError = const CoreException(
          code: 'internal',
          message: '获取分享列表失败',
        );
        await expectLater(repo.list(page: 1), throwsA(isA<CoreException>()));
        repo.listError = null;
        expect((await repo.list(page: 1)).items, hasLength(2));
      },
    );

    test(
      'defaultShareRecords(now:) deterministically anchors the limited expiry',
      () {
        final DateTime now = DateTime(2026, 12, 17, 12);
        final List<ShareRecord> records = defaultShareRecords(now: now);
        expect(
          records.first.expiredTimeSeconds,
          now.add(const Duration(days: 7)).millisecondsSinceEpoch ~/ 1000,
        );
        expect(
          records.last.expiredTimeSeconds,
          now.subtract(const Duration(days: 3)).millisecondsSinceEpoch ~/ 1000,
        );
      },
    );

    test(
      'create records arguments, auto-generates pwd, inserts new record first and returns link/pwd/shareId',
      () async {
        final FakeShareRepository repo = FakeShareRepository(
          latency: Duration.zero,
        );
        final DateTime before = DateTime.now();
        final ShareCreated created = await repo.create(
          paths: <String>['/工作文档/报告.pdf', '/我的资源'],
          period: 7,
          pwd: null,
        );
        expect(repo.createCalls, 1);
        expect(repo.createdPathsHistory, <List<String>>[
          <String>['/工作文档/报告.pdf', '/我的资源'],
        ]);
        expect(repo.lastCreatedPaths, <String>['/工作文档/报告.pdf', '/我的资源']);
        expect(repo.createdPeriods, <int>[7]);
        expect(repo.createdPwds, <String?>[null]);
        expect(created.shareId, '90001');
        expect(repo.lastCreatedShareId, '90001');
        expect(created.pwd, hasLength(4));
        expect(RegExp(r'^\d{4}$').hasMatch(created.pwd), isTrue);
        expect(created.link, 'https://pan.baidu.com/s/1fake90001');
        expect(created.displayLink, created.link);
        expect(repo.records, hasLength(4));
        final ShareRecord added = repo.records.first;
        expect(added.shareId, '90001');
        expect(added.status, 0);
        expect(added.public, 0);
        expect(added.isLimited, isTrue);
        expect(
          added.expiredTimeSeconds,
          greaterThan(before.millisecondsSinceEpoch ~/ 1000 + 6 * 86400),
        );
        expect(added.typicalPath, '/工作文档/报告.pdf');
        expect(added.fsIds, hasLength(2));
        expect(added.viewCount, 0);
        expect(added.downloadCount, 0);
        expect(added.transferCount, 0);
        final ShareDetail detail = await repo.detail(shareId: '90001');
        expect(detail.pwd, created.pwd);
        expect(detail.shortUrl, created.link);

        // Explicit pwd and permanent period.
        final ShareCreated custom = await repo.create(
          paths: <String>['/资料'],
          period: 0,
          pwd: 'Ab12',
        );
        expect(custom.shareId, '90002');
        expect(custom.pwd, 'Ab12');
        expect(repo.createdPwds.last, 'Ab12');
        final ShareRecord permanent = repo.records.firstWhere(
          (ShareRecord r) => r.shareId == '90002',
        );
        expect(permanent.isPermanent, isTrue);
        expect(permanent.expiredTimeSeconds, 0);
        expect((await repo.detail(shareId: '90002')).pwd, 'Ab12');
        expect(
          await repo.create(paths: <String>['/x'], period: 1),
          isA<ShareCreated>(),
        );
        expect(repo.createdPeriods.last, 1);
      },
    );

    test(
      'create rejects empty paths / unsupported period / invalid passcode; scripted errors propagate',
      () async {
        final FakeShareRepository repo = FakeShareRepository(
          latency: Duration.zero,
        );
        for (final Future<ShareCreated> Function() call
            in <Future<ShareCreated> Function()>[
              () => repo.create(paths: const <String>[], period: 7),
              () => repo.create(paths: const <String>['/a'], period: 3),
              () => repo.create(paths: const <String>['/a'], period: -1),
              () => repo.create(
                paths: const <String>['/a'],
                period: 7,
                pwd: 'abc',
              ),
              () => repo.create(
                paths: const <String>['/a'],
                period: 7,
                pwd: 'ab12!',
              ),
            ]) {
          await expectLater(
            call(),
            throwsA(
              isA<CoreException>().having(
                (CoreException e) => e.code,
                'code',
                'invalid_argument',
              ),
            ),
          );
        }
        expect(repo.records, hasLength(3));
        final CoreException error = const CoreException(
          code: 'internal',
          message: '创建分享失败: errno=115 参数错误',
          retryable: true,
        );
        repo.createError = error;
        await expectLater(
          repo.create(paths: const <String>['/a'], period: 7),
          throwsA(same(error)),
        );
        expect(repo.records, hasLength(3));
      },
    );

    test(
      'cancel removes matching records, honours cancelSuccess=false and errors',
      () async {
        final FakeShareRepository repo = FakeShareRepository(
          latency: Duration.zero,
        );
        expect(await repo.cancel(shareIds: <String>['10001', '10003']), isTrue);
        expect(repo.cancelCalls, 1);
        expect(repo.cancelledShareIds, <List<String>>[
          <String>['10001', '10003'],
        ]);
        expect(repo.records.map((ShareRecord r) => r.shareId), <String>[
          '10002',
        ]);

        repo.cancelSuccess = false;
        expect(await repo.cancel(shareIds: <String>['10002']), isFalse);
        expect(repo.cancelCalls, 2);
        expect(repo.records.map((ShareRecord r) => r.shareId), <String>[
          '10002',
        ]);

        final CoreException error = const CoreException(
          code: 'internal',
          message: '取消分享失败: errno=-62',
          retryable: false,
        );
        repo.cancelError = error;
        await expectLater(
          repo.cancel(shareIds: <String>['10002']),
          throwsA(same(error)),
        );
        expect(repo.records, hasLength(1));
      },
    );

    test(
      'modifyExpire updates limited/permanent expiry, supports partial failures and invalid days',
      () async {
        final FakeShareRepository repo = FakeShareRepository(
          latency: Duration.zero,
        );
        final DateTime before = DateTime.now();
        final ShareExpireResult allSuccess = await repo.modifyExpire(
          shareIds: <String>['10001'],
          days: 7,
        );
        expect(repo.modifyExpireCalls, 1);
        expect(repo.modifiedShareIds, <List<String>>[
          <String>['10001'],
        ]);
        expect(repo.modifiedDays, <int>[7]);
        expect(allSuccess.successCount, 1);
        expect(allSuccess.failedCount, 0);
        expect(allSuccess.hasFailures, isFalse);
        final ShareExpireItemResult item = allSuccess.results.single;
        expect(item.shareId, '10001');
        expect(item.success, isTrue);
        expect(item.expiredType, 0);
        expect(
          item.expiredTimeSeconds,
          greaterThan(before.millisecondsSinceEpoch ~/ 1000 + 6 * 86400),
        );
        expect(item.expireDate, matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
        expect(item.error, isNull);
        expect(repo.records.first.isLimited, isTrue);

        final ShareExpireResult permanent = await repo.modifyExpire(
          shareIds: <String>['10001'],
          days: -1,
        );
        expect(permanent.results.single.success, isTrue);
        expect(permanent.results.single.expiredType, 1);
        expect(permanent.results.single.expiredTimeSeconds, 0);
        expect(permanent.results.single.expireDate, isNull);
        expect(repo.records.first.isPermanent, isTrue);

        // 3 days is valid for modify (though not for create).
        final ShareExpireResult threeDays = await repo.modifyExpire(
          shareIds: <String>['10002'],
          days: 3,
        );
        expect(threeDays.successCount, 1);
        expect(repo.modifiedDays.last, 3);
        expect(repo.records[1].isLimited, isTrue);

        // Partial failure: one success, one scripted failure, one unknown id.
        final ShareRecord beforePartial = repo.records[0];
        repo.modifyFailures['10001'] = '该分享不支持修改有效期';
        final ShareExpireResult partial = await repo.modifyExpire(
          shareIds: <String>['10002', '10001', 'missing-id'],
          days: 30,
        );
        expect(partial.successCount, 1);
        expect(partial.failedCount, 2);
        expect(partial.hasFailures, isTrue);
        expect(partial.allFailed, isFalse);
        expect(
          partial.results.map((ShareExpireItemResult r) => r.shareId),
          <String>['10002', '10001', 'missing-id'],
        );
        expect(partial.results[0].success, isTrue);
        expect(
          partial.results[0].expiredTimeSeconds,
          greaterThan(before.millisecondsSinceEpoch ~/ 1000 + 29 * 86400),
        );
        expect(partial.results[1].success, isFalse);
        expect(partial.results[1].error, '该分享不支持修改有效期');
        expect(partial.results[2].success, isFalse);
        expect(partial.results[2].error, contains('分享不存在或已取消'));
        // Failed record unchanged.
        expect(
          repo.records[0].expiredTimeSeconds,
          beforePartial.expiredTimeSeconds,
        );
        expect(repo.records[1].isLimited, isTrue);

        for (final int badDays in <int>[0, 2, 5, 14, -2]) {
          await expectLater(
            repo.modifyExpire(shareIds: <String>['10001'], days: badDays),
            throwsA(
              isA<CoreException>().having(
                (CoreException e) => e.code,
                'code',
                'invalid_argument',
              ),
            ),
          );
        }
        final CoreException error = const CoreException(
          code: 'internal',
          message: '修改分享有效期失败: 请稍后重试',
          retryable: true,
        );
        repo.modifyExpireError = error;
        await expectLater(
          repo.modifyExpire(shareIds: <String>['10001'], days: 7),
          throwsA(same(error)),
        );
      },
    );

    test(
      'detail returns stored/overridden pwd, handles missing ids and scripted errors',
      () async {
        final FakeShareRepository repo = FakeShareRepository(
          latency: Duration.zero,
        );
        final ShareDetail first = await repo.detail(shareId: '10001');
        expect(repo.detailCalls, 1);
        expect(repo.detailShareIds, <String>['10001']);
        expect(first.pwd, 'ab12');
        expect(first.shortUrl, 'https://pan.baidu.com/s/1demoActive');

        repo.detailPwdOverride = 'zz99';
        repo.detailShortUrlOverride = 'https://pan.baidu.com/s/short';
        final ShareDetail overridden = await repo.detail(shareId: '10002');
        expect(overridden.pwd, 'zz99');
        expect(overridden.shortUrl, 'https://pan.baidu.com/s/short');

        await expectLater(
          repo.detail(shareId: 'missing'),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'not_found')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  contains('分享不存在或已取消'),
                ),
          ),
        );
        final CoreException error = const CoreException(
          code: 'internal',
          message: '获取分享详情失败: errno=115',
          retryable: false,
        );
        repo.detailError = error;
        await expectLater(repo.detail(shareId: '10001'), throwsA(same(error)));
      },
    );

    test(
      'replaceRecords swaps scripted server state and latency is mutable',
      () async {
        final FakeShareRepository repo = FakeShareRepository(
          latency: Duration.zero,
        );
        final List<ShareRecord> next = <ShareRecord>[
          _record(
            shareId: '555',
            typicalPath: '/新分享',
            expiredType: 1,
            expiredTimeSeconds: 0,
          ),
        ];
        repo.replaceRecords(next);
        expect(repo.records.single.shareId, '555');
        await repo.detail(shareId: '555');
        expect(repo.detailCalls, 1);
        await expectLater(
          repo.detail(shareId: '10001'),
          throwsA(isA<CoreException>()),
        );
      },
    );
  });
}
