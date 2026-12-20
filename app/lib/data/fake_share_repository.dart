import 'models.dart';
import 'repositories.dart';

const Map<String, String> _defaultSharePasswords = <String, String>{
  '10001': 'ab12',
  '10002': 'k9m2',
  '10003': 'exp3',
};

/// Deterministic demo records for the fake share repository.
///
/// Three records cover normal limited (public), normal permanent (private,
/// nullable download count) and expired + abnormal status. The limited expiry
/// is relative to [now] so it stays in the future for widget tests.
List<ShareRecord> defaultShareRecords({DateTime? now}) {
  final DateTime base = now ?? DateTime.now();
  int secondsFromNow(int days) =>
      base.add(Duration(days: days)).millisecondsSinceEpoch ~/ 1000;
  return <ShareRecord>[
    ShareRecord(
      shareId: '10001',
      fsIds: const <int>[7001, 7002],
      shortLink: 'https://pan.baidu.com/s/1demoActive',
      status: 0,
      public: 1,
      typicalCategory: 0,
      typicalPath: '/工作文档/项目资料',
      expiredType: 0,
      expiredTimeSeconds: secondsFromNow(7),
      viewCount: 128,
      downloadCount: 12,
      transferCount: 5,
    ),
    ShareRecord(
      shareId: '10002',
      fsIds: const <int>[7003],
      shortLink: '1demoPermanent',
      status: 0,
      public: 0,
      typicalCategory: 1,
      typicalPath: '/我的资源/设计稿/品牌视觉规范.fig',
      expiredType: 1,
      expiredTimeSeconds: 0,
      viewCount: 64,
      downloadCount: null,
      transferCount: 3,
    ),
    ShareRecord(
      shareId: '10003',
      fsIds: const <int>[7004, 7005, 7006],
      shortLink: 'https://pan.baidu.com/s/1demoExpired',
      status: 2,
      public: 0,
      typicalCategory: 0,
      typicalPath: '/旅行照片/川西自驾 Vlog.mp4',
      expiredType: -1,
      expiredTimeSeconds: secondsFromNow(-3),
      viewCount: 9,
      downloadCount: 0,
      transferCount: null,
    ),
  ];
}

/// Scriptable in-memory share repository used by tests and demo mode.
class FakeShareRepository implements ShareRepository {
  FakeShareRepository({
    List<ShareRecord>? initialRecords,
    Map<String, String>? passwords,
    this.latency = Duration.zero,
    this.pageSize = 20,
  }) : _records = List<ShareRecord>.of(initialRecords ?? defaultShareRecords()),
       _passwords = <String, String>{
         if (initialRecords == null) ..._defaultSharePasswords,
         ...?passwords,
       };

  final List<ShareRecord> _records;
  final Map<String, String> _passwords;
  Duration latency;

  /// Fixed page size used by [list] (mutable so tests can script pagination).
  int pageSize;
  int _nextShareId = 90001;
  int _pwdSeed = 5821;
  int _nextFsId = 80001;

  // Call records.
  int listCalls = 0;
  int createCalls = 0;
  int cancelCalls = 0;
  int modifyExpireCalls = 0;
  int detailCalls = 0;
  final List<int> listPages = <int>[];
  final List<List<String>> createdPathsHistory = <List<String>>[];
  final List<int> createdPeriods = <int>[];
  final List<String?> createdPwds = <String?>[];
  final List<List<String>> cancelledShareIds = <List<String>>[];
  final List<List<String>> modifiedShareIds = <List<String>>[];
  final List<int> modifiedDays = <int>[];
  final List<String> detailShareIds = <String>[];
  String? lastCreatedShareId;

  // Scripted failures / outcomes.
  Object? listError;
  Object? createError;
  Object? cancelError;
  Object? modifyExpireError;
  Object? detailError;
  final Map<int, Object> pageErrors = <int, Object>{};

  /// When false, [cancel] returns `false` without modifying records.
  bool cancelSuccess = true;

  /// Per-share failure messages for [modifyExpire] partial failures.
  final Map<String, String> modifyFailures = <String, String>{};

  /// Optional fully scripted result for [modifyExpire] (useful to simulate a
  /// partial failure response for a single-card dialog; records are not
  /// mutated automatically in this mode).
  ShareExpireResult? modifyExpireResultOverride;

  /// Optional overrides for [detail] result fields.
  String? detailPwdOverride;
  String? detailShortUrlOverride;

  List<ShareRecord> get records => List<ShareRecord>.unmodifiable(_records);

  /// Mutable passcode map for tests that inject custom records.
  Map<String, String> get passwords => _passwords;

  List<String> get lastCreatedPaths =>
      createdPathsHistory.isEmpty ? const <String>[] : createdPathsHistory.last;

  void replaceRecords(List<ShareRecord> records) {
    _records
      ..clear()
      ..addAll(records);
  }

  Future<void> _wait() async {
    if (latency > Duration.zero) {
      await Future<void>.delayed(latency);
    } else {
      await Future<void>.delayed(Duration.zero);
    }
  }

  @override
  Future<SharePage> list({int page = 1}) async {
    listCalls++;
    listPages.add(page);
    await _wait();
    final Object? error = pageErrors[page] ?? listError;
    if (error != null) throw error;
    if (page < 1) {
      throw const CoreException(
        code: 'invalid_argument',
        message: '页码必须从 1 开始',
        retryable: false,
      );
    }
    final int size = pageSize < 1 ? 1 : pageSize;
    final int start = (page - 1) * size;
    final List<ShareRecord> items;
    if (start >= _records.length) {
      items = const <ShareRecord>[];
    } else {
      final int end = start + size < _records.length
          ? start + size
          : _records.length;
      items = _records.sublist(start, end);
    }
    final bool hasMore = start + items.length < _records.length;
    return SharePage(
      items: List<ShareRecord>.unmodifiable(items),
      page: page,
      hasMore: hasMore,
      nextPage: hasMore ? page + 1 : 0,
    );
  }

  String _generatePwd() {
    final int value = 1000 + (_pwdSeed++ % 9000);
    return '$value';
  }

  @override
  Future<ShareCreated> create({
    required List<String> paths,
    required int period,
    String? pwd,
  }) async {
    createCalls++;
    createdPathsHistory.add(List<String>.of(paths));
    createdPeriods.add(period);
    createdPwds.add(pwd);
    await _wait();
    final Object? error = createError;
    if (error != null) throw error;
    if (paths.isEmpty) {
      throw const CoreException(
        code: 'invalid_argument',
        message: '请选择要分享的文件或文件夹',
        retryable: false,
      );
    }
    if (!kShareCreatePeriods.contains(period)) {
      throw const CoreException(
        code: 'invalid_argument',
        message: '不支持的有效期',
        retryable: false,
      );
    }
    final String rawPwd = pwd?.trim() ?? '';
    if (rawPwd.isNotEmpty && !RegExp(r'^[A-Za-z0-9]{4}$').hasMatch(rawPwd)) {
      throw const CoreException(
        code: 'invalid_argument',
        message: '提取码必须为 4 位字母或数字',
        retryable: false,
      );
    }
    while (_records.any((ShareRecord r) => r.shareId == '$_nextShareId')) {
      _nextShareId++;
    }
    final String id = '$_nextShareId';
    _nextShareId++;
    final String effectivePwd = rawPwd.isEmpty ? _generatePwd() : rawPwd;
    _passwords[id] = effectivePwd;
    final int nowSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final String firstPath = paths.first.trim().isEmpty
        ? normalizeRemoteSharePathFallback(paths.first)
        : paths.first.trim();
    final List<int> fsIds = <int>[
      for (int i = 0; i < paths.length; i++) _nextFsId++,
    ];
    final ShareRecord record = ShareRecord(
      shareId: id,
      fsIds: List<int>.unmodifiable(fsIds),
      shortLink: 'https://pan.baidu.com/s/1fake$id',
      status: 0,
      public: 0,
      typicalCategory: 0,
      typicalPath: firstPath,
      expiredType: period == 0 ? 1 : 0,
      expiredTimeSeconds: period == 0 ? 0 : nowSeconds + period * 86400,
      viewCount: 0,
      downloadCount: 0,
      transferCount: 0,
    );
    _records.insert(0, record);
    lastCreatedShareId = id;
    return ShareCreated(link: record.shortLink, pwd: effectivePwd, shareId: id);
  }

  String normalizeRemoteSharePathFallback(String path) {
    final String trimmed = path.trim();
    return trimmed.isEmpty ? '/' : trimmed;
  }

  @override
  Future<bool> cancel({required List<String> shareIds}) async {
    cancelCalls++;
    cancelledShareIds.add(List<String>.of(shareIds));
    await _wait();
    final Object? error = cancelError;
    if (error != null) throw error;
    if (!cancelSuccess) return false;
    final Set<String> wanted = shareIds.toSet();
    _records.removeWhere(
      (ShareRecord record) => wanted.contains(record.shareId),
    );
    return true;
  }

  @override
  Future<ShareExpireResult> modifyExpire({
    required List<String> shareIds,
    required int days,
  }) async {
    modifyExpireCalls++;
    modifiedShareIds.add(List<String>.of(shareIds));
    modifiedDays.add(days);
    await _wait();
    final Object? error = modifyExpireError;
    if (error != null) throw error;
    if (!kShareModifyDays.contains(days)) {
      throw CoreException(
        code: 'invalid_argument',
        message: '不支持的有效期天数: $days',
        retryable: false,
      );
    }
    final ShareExpireResult? override = modifyExpireResultOverride;
    if (override != null) return override;
    final int nowSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final List<ShareExpireItemResult> results = <ShareExpireItemResult>[];
    for (final String id in shareIds) {
      final String? failure = modifyFailures[id];
      if (failure != null) {
        results.add(
          ShareExpireItemResult(
            shareId: id,
            success: false,
            error: failure.trim().isEmpty ? '修改有效期失败' : failure,
          ),
        );
        continue;
      }
      final int index = _records.indexWhere(
        (ShareRecord record) => record.shareId == id,
      );
      if (index < 0) {
        results.add(
          ShareExpireItemResult(
            shareId: id,
            success: false,
            error: '分享不存在或已取消: $id',
          ),
        );
        continue;
      }
      final int newType;
      final int newTime;
      if (days == -1) {
        newType = 1;
        newTime = 0;
      } else {
        newType = 0;
        newTime = nowSeconds + days * 86400;
      }
      _records[index] = _records[index].copyWith(
        expiredType: newType,
        expiredTimeSeconds: newTime,
      );
      final String? expireDate = newTime <= 0
          ? null
          : _shareExpireDate(newTime);
      results.add(
        ShareExpireItemResult(
          shareId: id,
          success: true,
          expiredType: newType,
          expiredTimeSeconds: newTime,
          expireDate: expireDate,
        ),
      );
    }
    final int successCount = results
        .where((ShareExpireItemResult r) => r.success)
        .length;
    return ShareExpireResult(
      results: List<ShareExpireItemResult>.unmodifiable(results),
      successCount: successCount,
      failedCount: results.length - successCount,
    );
  }

  String _shareExpireDate(int seconds) {
    final DateTime time = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
    String two(int value) => value.toString().padLeft(2, '0');
    return '${time.year}-${two(time.month)}-${two(time.day)}';
  }

  @override
  Future<ShareDetail> detail({required String shareId}) async {
    detailCalls++;
    detailShareIds.add(shareId);
    await _wait();
    final Object? error = detailError;
    if (error != null) throw error;
    final int index = _records.indexWhere(
      (ShareRecord record) => record.shareId == shareId,
    );
    if (index < 0) {
      throw CoreException(
        code: 'not_found',
        message: '分享不存在或已取消: $shareId',
        retryable: false,
      );
    }
    return ShareDetail(
      pwd: detailPwdOverride ?? _passwords[shareId] ?? '0000',
      shortUrl: detailShortUrlOverride ?? _records[index].shortLink,
    );
  }
}
