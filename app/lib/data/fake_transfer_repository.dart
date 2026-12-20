import 'models.dart';
import 'repositories.dart';

/// Demo preview shared by the transfer dialog in fake mode.
SharePreview demoSharePreview() {
  return const SharePreview(
    files: <SharePreviewItem>[
      SharePreviewItem(
        fsId: 501,
        isDir: false,
        path: '/项目计划书.pdf',
        size: 2516582,
        name: '项目计划书.pdf',
      ),
      SharePreviewItem(
        fsId: 502,
        isDir: true,
        path: '/设计稿',
        size: 0,
        name: '设计稿',
      ),
      SharePreviewItem(
        fsId: 503,
        isDir: false,
        path: '/设计稿/品牌视觉规范.fig',
        size: 18874368,
        name: '品牌视觉规范.fig',
      ),
      SharePreviewItem(
        fsId: 504,
        isDir: false,
        path: '/年度总结与规划.pptx',
        size: 7759462,
        name: '年度总结与规划.pptx',
      ),
    ],
    shareInfo: ShareInfo(
      shortKey: '1demoPreview',
      shareid: 'demo-share-id',
      uk: 'demo-uk',
      bdstoken: 'demo-bdstoken',
      kind: 'personal',
    ),
  );
}

List<SharePreviewItem> demoTransferFiles({int count = 4}) {
  return <SharePreviewItem>[
    for (int i = 1; i <= count; i++)
      SharePreviewItem(
        fsId: 600 + i,
        isDir: false,
        path: '/共享资料/示例文件 $i.pdf',
        size: i * 1048576,
        name: '示例文件 $i.pdf',
      ),
  ];
}

/// Default demo transfer jobs spanning every status family (active, successful
/// without download, failed transfer/download, completed with derived
/// downloads, and an unknown future status sample is intentionally omitted
/// from defaults so old tab counts stay predictable).
List<TransferJob> defaultTransferJobs() {
  return <TransferJob>[
    TransferJob(
      id: 'tj-transferring',
      shareUrl: 'https://pan.baidu.com/s/1demoTransferActive',
      password: 'ab12',
      savePath: '/我的资源/项目资料',
      saveFsId: 1000,
      autoDownload: true,
      status: TransferJobStatus.transferring,
      rawStatus: 'transferring',
      files: demoTransferFiles(count: 5),
      transferredCount: 2,
      totalCount: 5,
      createdAtSeconds: 1797472800,
      updatedAtSeconds: 1797472860,
      selectedFsIds: const <int>[601, 602, 603, 604, 605],
      ownerUid: 10001,
    ),
    TransferJob(
      id: 'tj-checking',
      shareUrl: 'https://pan.baidu.com/s/1demoCheckingQueued',
      savePath: '/工作文档/接收',
      saveFsId: 1001,
      autoDownload: false,
      status: TransferJobStatus.checkingShare,
      rawStatus: 'checking_share',
      files: demoTransferFiles(count: 3),
      transferredCount: 0,
      totalCount: 3,
      createdAtSeconds: 1797472500,
      updatedAtSeconds: 1797472500,
      ownerUid: 10001,
    ),
    TransferJob(
      id: 'tj-transferred',
      shareUrl: 'https://pan.baidu.com/s/1demoTransferredNoDownload',
      savePath: '/工作文档/接收的文件',
      saveFsId: 1001,
      autoDownload: false,
      status: TransferJobStatus.transferred,
      rawStatus: 'transferred',
      fileName: '2027 产品路线图.pptx',
      files: demoTransferFiles(count: 4),
      transferredCount: 4,
      totalCount: 4,
      createdAtSeconds: 1797472000,
      updatedAtSeconds: 1797472200,
      ownerUid: 10001,
    ),
    TransferJob(
      id: 'tj-download-failed',
      shareUrl: 'https://pan.baidu.com/s/1demoDownloadFailed',
      savePath: '/我的资源/下载合集',
      saveFsId: 1000,
      autoDownload: true,
      status: TransferJobStatus.downloadFailed,
      rawStatus: 'download_failed',
      error: '下载失败: 下载链接已过期，请重试',
      downloadTaskIds: const <String>['dl-derived-1', 'dl-derived-2'],
      failedDownloadIds: const <String>['dl-derived-2'],
      completedDownloadIds: const <String>['dl-derived-1'],
      files: demoTransferFiles(count: 2),
      transferredCount: 2,
      totalCount: 2,
      createdAtSeconds: 1797471000,
      updatedAtSeconds: 1797471600,
      ownerUid: 10001,
    ),
    TransferJob(
      id: 'tj-transfer-failed',
      shareUrl: 'https://pan.baidu.com/s/1demoTransferFailed',
      savePath: '/我的资源',
      saveFsId: 1000,
      autoDownload: false,
      status: TransferJobStatus.transferFailed,
      rawStatus: 'transfer_failed',
      error: '转存失败: 分享已失效',
      files: demoTransferFiles(count: 2),
      transferredCount: 0,
      totalCount: 2,
      createdAtSeconds: 1797470000,
      updatedAtSeconds: 1797470100,
      ownerUid: 10001,
    ),
    TransferJob(
      id: 'tj-completed',
      shareUrl: 'https://pan.baidu.com/s/1demoCompleted',
      savePath: '/我的资源/已完成',
      saveFsId: 1000,
      autoDownload: true,
      status: TransferJobStatus.completed,
      rawStatus: 'completed',
      downloadTaskIds: const <String>['dl-derived-3'],
      completedDownloadIds: const <String>['dl-derived-3'],
      files: demoTransferFiles(count: 1),
      transferredCount: 1,
      totalCount: 1,
      createdAtSeconds: 1797469000,
      updatedAtSeconds: 1797470500,
      ownerUid: 10001,
    ),
  ];
}

typedef FakePreviewCall = ({
  String shareUrl,
  String? password,
  int? page,
  int? num,
});

typedef FakeCreateTransferCall = ({
  String shareUrl,
  String? password,
  String savePath,
  int saveFsId,
  bool? autoDownload,
  String? localDownloadPath,
  bool isShareDirectDownload,
  List<int>? selectedFsIds,
});

/// Detailed recorded arguments of one [FakeTransferRepository.previewShareDir]
/// call (kept separate from the legacy [FakeTransferRepository.previewDirHistory]
/// shape used by older tests).
typedef FakePreviewDirCall = ({
  String shortKey,
  String shareid,
  String uk,
  String bdstoken,
  String dir,
  int? page,
  int? num,
  String? kind,
  String? token,
});

/// In-memory transfer repository for widget tests and demo mode. Records every
/// parameter, supports scripted preview/create/list/cancel/delete errors and
/// latency, and mutates its job list on create/cancel/delete so UI flows can be
/// exercised end-to-end without native libraries or network.
class FakeTransferRepository implements TransferRepository {
  FakeTransferRepository({
    List<TransferJob>? initialJobs,
    this.latency = Duration.zero,
  }) : _jobs = initialJobs == null
           ? defaultTransferJobs()
           : List<TransferJob>.of(initialJobs);

  Duration latency;
  Object? previewError;

  /// Thrown only when preview is called without a non-empty password (use with
  /// a `need_password` or `invalid_password` CoreException).
  Object? previewErrorWithoutPassword;
  SharePreview previewResult = demoSharePreview();
  final Map<String, SharePreview> previewResultsByPassword =
      <String, SharePreview>{};
  Object? previewDirError;
  SharePreview? previewDirResult;
  final Map<String, SharePreview> previewDirResultsByDir =
      <String, SharePreview>{};
  final Map<String, Object> previewDirErrorsByDir = <String, Object>{};

  Object? createError;

  /// Thrown only when create is called without a non-empty password.
  Object? createErrorWithoutPassword;
  CreatedTransfer? createResultOverride;
  Object? listError;
  Object? getError;
  Object? cancelError;
  Object? deleteError;

  int previewCalls = 0;
  int previewDirCalls = 0;
  int createCalls = 0;
  int listCalls = 0;
  int getCalls = 0;
  int cancelCalls = 0;
  int deleteCalls = 0;
  final List<FakePreviewCall> previewHistory = <FakePreviewCall>[];
  final List<FakePreviewCall> previewDirHistory = <FakePreviewCall>[];
  final List<FakePreviewDirCall> previewDirRequests = <FakePreviewDirCall>[];
  final List<FakeCreateTransferCall> createHistory = <FakeCreateTransferCall>[];
  final List<String> getIds = <String>[];
  final List<String> cancelIds = <String>[];
  final List<String> deleteIds = <String>[];

  final List<TransferJob> _jobs;
  SharePreview? _lastPreview;
  final Map<int, SharePreviewItem> _knownShareFiles = <int, SharePreviewItem>{};
  int _nextId = 93001;

  List<TransferJob> get jobs => List<TransferJob>.unmodifiable(_jobs);

  String? _lastCreatedTaskId;
  String? get lastCreatedTaskId => _lastCreatedTaskId;

  void replaceJobs(List<TransferJob> jobs) {
    _jobs
      ..clear()
      ..addAll(jobs);
  }

  Future<void> _wait() => Future<void>.delayed(latency);

  String? _normPwd(String? raw) {
    final String value = raw?.trim() ?? '';
    return value.isEmpty ? null : value;
  }

  @override
  Future<SharePreview> previewShareFiles({
    required String shareUrl,
    String? password,
    int? page,
    int? num,
  }) async {
    previewCalls++;
    final String? pwd = _normPwd(password);
    previewHistory.add((
      shareUrl: shareUrl,
      password: password,
      page: page,
      num: num,
    ));
    await _wait();
    final Object? err = previewError;
    if (err != null) throw err;
    if (pwd == null) {
      final Object? pwdErr = previewErrorWithoutPassword;
      if (pwdErr != null) throw pwdErr;
    }
    final SharePreview result =
        (pwd != null && previewResultsByPassword.containsKey(pwd))
        ? previewResultsByPassword[pwd]!
        : previewResult;
    _lastPreview = result;
    _knownShareFiles
      ..clear()
      ..addEntries(
        result.files.map(
          (SharePreviewItem item) =>
              MapEntry<int, SharePreviewItem>(item.fsId, item),
        ),
      );
    return result;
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
    previewDirCalls++;
    previewDirRequests.add((
      shortKey: shortKey,
      shareid: shareid,
      uk: uk,
      bdstoken: bdstoken,
      dir: dir,
      page: page,
      num: num,
      kind: kind,
      token: token,
    ));
    previewDirHistory.add((
      shareUrl: '$shortKey/$shareid/$uk/$dir',
      password: token,
      page: page,
      num: num,
    ));
    await _wait();
    final Object? err = previewDirErrorsByDir[dir] ?? previewDirError;
    if (err != null) throw err;
    final SharePreview result =
        previewDirResultsByDir[dir] ??
        previewDirResult ??
        SharePreview(
          files: <SharePreviewItem>[
            SharePreviewItem(
              fsId: 700 + previewDirCalls,
              isDir: false,
              path: '$dir/子目录文件 $previewDirCalls.pdf',
              size: 1048576,
              name: '子目录文件 $previewDirCalls.pdf',
            ),
          ],
          shareInfo: _lastPreview?.shareInfo,
        );
    for (final SharePreviewItem item in result.files) {
      _knownShareFiles[item.fsId] = item;
    }
    return result;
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
    createCalls++;
    final List<int>? frozenIds = selectedFsIds == null
        ? null
        : List<int>.unmodifiable(selectedFsIds);
    createHistory.add((
      shareUrl: shareUrl,
      password: password,
      savePath: savePath,
      saveFsId: saveFsId,
      autoDownload: autoDownload,
      localDownloadPath: localDownloadPath,
      isShareDirectDownload: isShareDirectDownload,
      selectedFsIds: frozenIds,
    ));
    final String? pwd = _normPwd(password);
    await _wait();
    final Object? err = createError;
    if (err != null) throw err;
    if (pwd == null) {
      final Object? pwdErr = createErrorWithoutPassword;
      if (pwdErr != null) throw pwdErr;
    }
    final CreatedTransfer? override = createResultOverride;
    if (override != null) return override;

    final List<SharePreviewItem> previewFiles =
        _lastPreview?.files ?? const <SharePreviewItem>[];
    final List<SharePreviewItem> chosen;
    if (frozenIds == null) {
      chosen = List<SharePreviewItem>.of(previewFiles);
    } else {
      chosen = <SharePreviewItem>[
        for (final int id in frozenIds)
          if (_knownShareFiles[id] != null) _knownShareFiles[id]!,
      ];
    }
    final int nowSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final String taskId = 'tj-${_nextId++}';
    _lastCreatedTaskId = taskId;
    final TransferJob job = TransferJob(
      id: taskId,
      shareUrl: shareUrl.trim(),
      password: pwd,
      savePath: savePath.trim(),
      saveFsId: saveFsId,
      autoDownload: autoDownload ?? false,
      localDownloadPath: localDownloadPath,
      status: TransferJobStatus.queued,
      rawStatus: 'queued',
      files: chosen,
      transferredCount: 0,
      totalCount: frozenIds?.length ?? chosen.length,
      createdAtSeconds: nowSeconds,
      updatedAtSeconds: nowSeconds,
      fileName: chosen.isEmpty ? null : chosen.first.displayName,
      isShareDirectDownload: isShareDirectDownload,
      selectedFsIds: frozenIds ?? const <int>[],
      ownerUid: 10001,
      shareRootPath: null,
    );
    _jobs.insert(0, job);
    return CreatedTransfer(
      taskId: taskId,
      status: 'queued',
      needPassword: false,
    );
  }

  @override
  Future<List<TransferJob>> list() async {
    listCalls++;
    await _wait();
    final Object? err = listError;
    if (err != null) throw err;
    return List<TransferJob>.unmodifiable(_jobs);
  }

  @override
  Future<TransferJob> get(String id) async {
    getCalls++;
    getIds.add(id);
    await _wait();
    final Object? err = getError;
    if (err != null) throw err;
    for (final TransferJob job in _jobs) {
      if (job.id == id) return job;
    }
    throw CoreException(
      code: 'not_found',
      message: '转存任务不存在: $id',
      retryable: false,
    );
  }

  @override
  Future<void> cancel(String id) async {
    cancelCalls++;
    cancelIds.add(id);
    await _wait();
    final Object? err = cancelError;
    if (err != null) throw err;
    final int index = _jobs.indexWhere((TransferJob job) => job.id == id);
    if (index < 0) {
      throw CoreException(
        code: 'not_found',
        message: '转存任务不存在: $id',
        retryable: false,
      );
    }
    final TransferJob job = _jobs[index];
    if (!job.status.isActive) {
      throw const CoreException(
        code: 'transfer_failed',
        message: '当前状态不支持取消转存任务',
        retryable: false,
      );
    }
    final int nowSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    _jobs[index] = TransferJob(
      id: job.id,
      shareUrl: job.shareUrl,
      password: job.password,
      savePath: job.savePath,
      saveFsId: job.saveFsId,
      autoDownload: job.autoDownload,
      localDownloadPath: job.localDownloadPath,
      status: TransferJobStatus.transferFailed,
      rawStatus: 'transfer_failed',
      error: '用户取消',
      downloadTaskIds: job.downloadTaskIds,
      files: job.files,
      transferredCount: job.transferredCount,
      totalCount: job.totalCount,
      createdAtSeconds: job.createdAtSeconds,
      updatedAtSeconds: nowSeconds,
      failedDownloadIds: job.failedDownloadIds,
      completedDownloadIds: job.completedDownloadIds,
      downloadStartedAtSeconds: job.downloadStartedAtSeconds,
      fileName: job.fileName,
      isShareDirectDownload: job.isShareDirectDownload,
      tempDir: job.tempDir,
      selectedFsIds: job.selectedFsIds,
      ownerUid: job.ownerUid,
      shareRootPath: job.shareRootPath,
      isInternal: job.isInternal,
      backupConfigId: job.backupConfigId,
    );
  }

  @override
  Future<void> delete(String id) async {
    deleteCalls++;
    deleteIds.add(id);
    await _wait();
    final Object? err = deleteError;
    if (err != null) throw err;
    final int index = _jobs.indexWhere((TransferJob job) => job.id == id);
    if (index < 0) {
      throw CoreException(
        code: 'not_found',
        message: '转存任务不存在: $id',
        retryable: false,
      );
    }
    _jobs.removeAt(index);
  }
}
