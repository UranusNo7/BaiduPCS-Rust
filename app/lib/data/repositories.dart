import 'models.dart';

/// Default request size for files listing/search pagination (Core's default
/// first page is 50 entries).
const int kFilesPageSize = 50;

/// Repository contracts the UI depends on.
///
/// The current implementations are in-memory fakes. The FFI phase replaces
/// each provider's implementation with an adapter over the generated
/// flutter_rust_bridge API; pages and controllers stay untouched.
abstract interface class CoreStatusRepository {
  /// Last known status, available synchronously for the first frame.
  CoreStatus get current;

  /// Lifecycle updates (initializing → connected / error, reconnects).
  Stream<CoreStatus> watch();

  /// Ask the host to (re)initialize the Core. Completion is reported via
  /// [watch]; this future only acknowledges the request.
  Future<void> reconnect();
}

abstract interface class FilesRepository {
  /// Identifier of the virtual root folder.
  static const String rootFolderId = 'root';

  Future<DirectoryListing> listDirectory(String folderId);

  /// Searches names across the whole drive. Returns entries whose `location`
  /// points at the containing folder.
  Future<List<FileEntry>> search(String query);

  Future<void> rename(String fileId, String newName);

  /// Deletes files and folders (folders recursively).
  Future<void> delete(List<String> fileIds);

  Future<void> createFolder(String parentId, String name);

  /// Resolves [folderId] to its normalised remote path (`/` for the root).
  ///
  /// The Files page uses this to derive upload destinations without knowing
  /// how an implementation caches folder ids. Unknown folders throw
  /// [CoreException] (`not_found`).
  Future<String> remotePathForFolder(String folderId);
}

/// Optional pagination capability for files repositories. Kept separate from
/// [FilesRepository] so existing test doubles/other implementations do not
/// need to change. The Files controller uses this capability when present
/// (`FfiFilesRepository`, `FakeFilesRepository`/`FakeBackend`) and otherwise
/// falls back to the legacy single-page [FilesRepository] methods.
///
/// Both methods are 1-based; invalid page/pageSize/num values throw
/// [CoreException] `invalid_argument` locally without touching FFI.
abstract interface class PagedFilesRepository {
  /// Lists one page of [folderId]. [page] starts at 1; [pageSize] defaults to
  /// 50 (Core's first-page default size). The first page for a folder resolves
  /// and caches its fs_id↔path mapping; later pages reuse the same folderId.
  Future<DirectoryListing> listDirectoryPage(
    String folderId, {
    required int page,
    int pageSize = 50,
  });

  /// Searches names for one page. [page] starts at 1; [num] defaults to 50.
  /// Blank/whitespace queries return an empty page without a Core request.
  Future<FileSearchPage> searchPage(
    String query, {
    required int page,
    int num = 50,
  });
}

/// Optional capability for copying/moving existing cloud items to another
/// cloud folder (never a local file operation). Kept separate from
/// [FilesRepository] so legacy test doubles/fakes without write support keep
/// compiling and the UI can feature-detect it.
abstract interface class CloudFileOperationsRepository {
  Future<CloudFileOperationResult> copyFiles(
    List<String> fileIds, {
    required String destPath,
    required CloudFileConflictPolicy policy,
  });

  Future<CloudFileOperationResult> moveFiles(
    List<String> fileIds, {
    required String destPath,
    required CloudFileConflictPolicy policy,
  });
}

abstract interface class TransfersRepository {
  Future<List<TransferTask>> list(TransferKind kind);

  /// Task actions default to [TransferKind.download] for callers that only
  /// have a task id. The optional [kind] lets the UI pass the active tab so
  /// implementations dispatch to the matching download / upload Core use case.
  /// [isFolder] marks a CloudDl folder-download task: pause/resume/retry route
  /// to the folder manager, and remove cancels the folder with
  /// `deleteFiles: false` (keeping already-downloaded local files). File
  /// download actions keep using the legacy single-file FFI calls.
  Future<TransferTask> pause(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  });

  Future<TransferTask> resume(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  });

  Future<TransferTask> retry(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  });

  Future<void> remove(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  });

  /// Creates queued download tasks for the selected remote entries.
  Future<List<TransferTask>> enqueueDownloads(List<FileEntry> entries);

  /// Creates upload tasks for locally picked files under [remoteDirectory].
  ///
  /// [remoteDirectory] is the current cloud folder path (`/` or `/工作文档`).
  /// Each local path is created individually so one bad file does not discard
  /// the rest: the returned result carries created task ids (or upload task
  /// ids) and per-file failures with Core's message. The remote target of a
  /// file is `<remoteDirectory>/<basename(localPath)>`.
  Future<UploadFilesResult> enqueueUploadFiles({
    required List<String> localPaths,
    required String remoteDirectory,
    bool encrypt = false,
    String? conflictStrategy,
    bool? skipRapidUpload,
  });

  /// Starts a recursive folder upload scan for [localFolder] targeting the
  /// full cloud folder path [remoteFolder]. Returns Core's scan task id;
  /// child upload tasks are discovered and created asynchronously by Core.
  Future<String> enqueueFolderUpload({
    required String localFolder,
    required String remoteFolder,
    bool encrypt = false,
    String? conflictStrategy,
    bool? skipRapidUpload,
  });

  /// Reads Core's current folder-upload scan progress. Only the active
  /// account's scans are valid; unknown ids map to a not-found [CoreException].
  Future<UploadScanStatus> getScanStatus({required String scanTaskId});

  /// Requests cancellation of one folder-upload scan. Core stops creating new
  /// child upload tasks; already created tasks are left untouched.
  Future<void> cancelScan({required String scanTaskId});

  /// Removes completed + rapid-upload-success upload task records for the
  /// active account and returns how many were removed. Local files and cloud
  /// files are untouched.
  Future<int> clearCompletedUploads();

  /// Removes failed upload task records for the active account and returns how
  /// many were removed. Local and cloud files are untouched.
  Future<int> clearFailedUploads();
}

/// Optional batch-operation capability for upload task records.
///
/// Kept separate from [TransfersRepository] so existing test doubles and
/// non-upload implementations need not change. UI code enables batch controls
/// only when the active repository implements this interface.
///
/// Each method sends the explicit normalized task ids to Core (never `all` or
/// `uid`), returns per-task results with partial failures preserved, and
/// throws [CoreException] for an empty id list or an overall Core failure.
/// Deleting an upload task only removes its task record (active uploads are
/// cancelled); local source files and cloud files already uploaded are not
/// deleted.
abstract interface class BatchUploadsRepository {
  Future<UploadBatchResult> batchPauseUploads(List<String> taskIds);
  Future<UploadBatchResult> batchResumeUploads(List<String> taskIds);
  Future<UploadBatchResult> batchDeleteUploads(List<String> taskIds);
}

/// Optional capability for batch operations over file download task records.
///
/// Only file download tasks live in Core's download manager; folder-download
/// records are owned by the folder-download manager and must be operated with
/// their existing single-record folder APIs. Implementations send explicit
/// normalized [taskIds] to Core (never `all` or `uid`) and preserve per-task
/// failures/errors and Core's item order. Pause/resume/delete are valid for
/// different task statuses; see the controller/selection helpers for the
/// status eligibility used by the UI.
///
/// [batchDeleteDownloads] removes task records for every status; active tasks
/// are cancelled. When [deleteFiles] is true Core deletes the local completed
/// output for completed tasks (and cleans temporary files); it never deletes
/// cloud/remote files. `false`/null only removes records/cleans temp files and
/// keeps local completed files. Unfinished tasks' final output paths are not
/// treated as completed files by Core.
abstract interface class BatchDownloadsRepository {
  Future<DownloadBatchResult> batchPauseDownloads(List<String> taskIds);
  Future<DownloadBatchResult> batchResumeDownloads(List<String> taskIds);
  Future<DownloadBatchResult> batchDeleteDownloads(
    List<String> taskIds, {
    bool? deleteFiles,
  });
}

/// Authentication & account session contract.
///
/// The production adapter (`FfiAuthRepository`, added once the Rust auth
/// bindings are generated) maps `BridgeError` onto [CoreException] like the
/// files / transfers adapters. UI code only talks to this interface, so the
/// fake implementation can script every QR state and backend failure.
abstract interface class AuthRepository {
  /// Returns the currently active account, or `null` when nobody is signed in.
  ///
  /// Implementations may throw a [CoreException] when Core is not initialized
  /// or unavailable; the app shell then shows an error state with retry.
  Future<AuthUser?> currentUser();

  /// Starts a new QR login session: returns the polling `sign`, the QR image
  /// payload (raw base64 or data URL) and an optional browser fallback link.
  Future<QrLoginSession> startQrLogin();

  /// Polls a QR login session started with [startQrLogin].
  ///
  /// [addAccount] asks Core to add an additional account instead of replacing
  /// the active one. A [QrLoginState.success] status should carry the signed-in
  /// [QrLoginStatus.user] when available.
  Future<QrLoginStatus> pollQrLogin(String sign, {bool addAccount = false});

  /// Logs in with the raw `Cookie` header copied from a browser.
  ///
  /// Returns the signed-in user plus an optional backend notice (for example a
  /// warm-up warning); failures throw [CoreException] carrying Core's message.
  Future<CookieLoginResult> loginWithCookies(String cookies);

  /// Logs out the active account and clears its credentials.
  Future<void> logout();

  /// Lists accounts persisted by Core that can be switched to.
  Future<List<AuthUser>> listAccountsForSwitch();

  /// Switches the active account to [uid].
  Future<void> switchAccount(String uid);

  /// Removes account [uid] from Core's persisted accounts. When [force] is
  /// true the account is removed even if it still has active transfers.
  Future<void> deleteAccount(String uid, {bool force = false});
}

/// Offline-download task contract for the active account.
///
/// The real adapter maps Core's `cloud_dl` FFI functions and errors; the fake
/// implementation provides deterministic demo tasks and scripted outcomes.
abstract interface class OfflineRepository {
  /// Lists the active account's offline-download tasks.
  ///
  /// When [refresh] is true, Core's `refreshCloudDlTasks()` semantics are used
  /// (manual refresh / pull-to-refresh); otherwise `listCloudDlTasks()`.
  Future<List<CloudDlTask>> list({bool refresh = false});

  /// Creates a cloud-download task with auto-download disabled, saving under
  /// [savePath]. Returns Core's new task id. Throws [CoreException] on failure
  /// (including Core's "created but auto-download monitor failed" half-success
  /// error, whose message contains the task id).
  Future<int> add({required String sourceUrl, required String savePath});

  /// Requests cancellation of a running task. A `success == false` result is
  /// not an exception: callers show [OfflineOperationResult.message].
  Future<OfflineOperationResult> cancel(int taskId);

  /// Removes the task record (not the netdisk file) and returns Core's result.
  Future<OfflineOperationResult> delete(int taskId);

  /// Clears offline-download task records and returns how many were cleared.
  Future<int> clear();
}

/// Share management contract for the active account.
///
/// Covers issued shares (list with Baidu-style pagination, create, cancel,
/// modify expiry) and on-demand passcode detail. Real adapters map Core's
/// share FFI; the fake provides deterministic demo records and scripted
/// outcomes. Core errors (including parameter validation and Baidu errno
/// failures) are surfaced as [CoreException].
abstract interface class ShareRepository {
  /// Fetches one page (1-based) of the active account's issued shares.
  Future<SharePage> list({int page = 1});

  /// Creates a share for absolute netdisk [paths].
  ///
  /// [period] is one of [kShareCreatePeriods] (0/1/7/30). [pwd] is optional;
  /// when non-null/non-empty it must be a 4-character passcode.
  Future<ShareCreated> create({
    required List<String> paths,
    required int period,
    String? pwd,
  });

  /// Cancels one or more shares. Returns the backend `success` flag; `false`
  /// means the request did not take effect and callers keep existing records.
  Future<bool> cancel({required List<String> shareIds});

  /// Modifies the expiry of one or more shares.
  ///
  /// [days] follows [kShareModifyDays] (1/3/7/30, or -1 permanent). Partial
  /// per-share failures are returned in [ShareExpireResult], not thrown.
  Future<ShareExpireResult> modifyExpire({
    required List<String> shareIds,
    required int days,
  });

  /// Fetches the passcode and short URL of one share on demand.
  Future<ShareDetail> detail({required String shareId});
}

/// Transfer & storage configuration contract backed by Core's full config
/// JSON (`getConfigJson` / `updateConfigJson` / `resetConfigToRecommended`).
///
/// [save] receives the complete model parsed by [load] plus the edited bound
/// fields; adapters deep-copy the original raw map, replace only the editable
/// keys and send the full JSON back. `ConfigSaveResult.valid == false` is a
/// saved-with-warning outcome, not an exception.
///
/// [resetToRecommended] asks Core to apply the recommended config immediately
/// (persisted/hot-applied by Core) and returns a complete [ClientConfig]
/// baseline for the UI. Core's generated binding returns a message string;
/// [FfiSettingsRepository] reloads `getConfigJson()` after a successful reset
/// (and also accepts a direct full-config JSON response for forward
/// compatibility).
abstract interface class SettingsRepository {
  Future<ClientConfig> load();
  Future<ConfigSaveResult> save(TransferStorageConfig config);
  Future<ConfigResetResult> resetToRecommended();
}

/// Share-link transfer ("转存") contract backed by Core's transfer domain.
///
/// Business failures arrive as [CoreException] preserving Core's custom code
/// (`need_password`/`invalid_password`/`share_expired`/`share_not_found`/
/// `manager_not_ready`/`not_found`/`insufficient_space`/`transfer_failed`/
/// `download_failed`/`internal`) and message. `previewShareDir` is optional in
/// the UI (not currently wired to folder drill-down) but exposed here for
/// completeness; credentials in [ShareInfo] stay in memory only.
abstract interface class TransferRepository {
  Future<SharePreview> previewShareFiles({
    required String shareUrl,
    String? password,
    int? page,
    int? num,
  });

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
  });

  Future<CreatedTransfer> createTransfer({
    required String shareUrl,
    String? password,
    required String savePath,
    required int saveFsId,
    bool? autoDownload,
    String? localDownloadPath,
    required bool isShareDirectDownload,
    List<int>? selectedFsIds,
  });

  Future<List<TransferJob>> list();
  Future<TransferJob> get(String id);
  Future<void> cancel(String id);
  Future<void> delete(String id);
}

/// Auto-backup ("自动备份") contract. Core exposes configs/tasks as JSON strings
/// parsed by [FfiBackupRepository]; task operation constraints mirror Core:
/// pause only queued/preparing/transferring, resume only paused, cancel active
/// or paused, delete only completed/partially_completed/cancelled/failed.
/// Errors preserve Core code/message/retryable as [CoreException].
abstract interface class BackupRepository {
  Future<BackupManagerStatus> managerStatus();
  Future<BackupEncryptionStatus> encryptionStatus();

  /// Generates and installs a new current backup master key. Returning
  /// [BackupKeyMaterial] is highly sensitive: callers must only keep it in
  /// transient reveal-dialog state and never log/persist it. Core archives the
  /// previous current key into history (kept for decrypting old files).
  Future<BackupKeyMaterial> generateEncryptionKey({String? algorithm});

  /// Imports a base64 master key as the new current key. Empty/blank input is
  /// rejected locally with `invalid_argument` before any FFI call. Core
  /// archives the previous current key into history.
  Future<void> importEncryptionKey({
    required String key,
    String? algorithm,
  });

  /// Exports the current master key plaintext (high sensitivity). Callers only
  /// keep the returned material in transient reveal-dialog state.
  Future<BackupKeyMaterial> exportEncryptionKey();

  /// Deprecates the current key: disables encryption, moves the current key to
  /// history for decrypting old files; history is preserved.
  Future<void> deleteEncryptionKey();

  /// Permanently deletes the current key and all history keys (irreversible).
  Future<void> forceDeleteEncryptionKey();

  /// Auto-backup record totals: upload records, download records and
  /// encryption snapshots (completed and incomplete). Read-only. Requires an
  /// active backup manager; Core errors propagate as [CoreException].
  Future<BackupRecordStats> getRecordStats();

  /// Deletes auto-backup upload/download records and completed encryption
  /// snapshot mappings older than [days] (Core default 30 when omitted).
  /// Incomplete snapshots, files, configs and tasks are untouched.
  ///
  /// `days <= 0` is rejected locally with `invalid_argument` (zero FFI).
  /// Requires a writable Core and active manager; Core errors propagate
  /// unchanged.
  Future<BackupCleanupResult> cleanupRecords({int? days});

  Future<List<BackupConfig>> listConfigs();
  Future<BackupCreateOutcome> createConfig({
    required String name,
    required String localPath,
    required String remotePath,
    required BackupDirection direction,
    required bool encryptEnabled,
    Map<String, dynamic>? watchConfig,
    Map<String, dynamic>? pollConfig,
    Map<String, dynamic>? filterConfig,
    String? uploadConflictStrategy,
    String? downloadConflictStrategy,
    String? syncConflictStrategy,
    String? syncInitMode,
  });
  Future<BackupConfig> updateConfig(String id, BackupConfigPatch patch);
  Future<BackupConfig> enableConfig(String id);
  Future<BackupConfig> disableConfig(String id);
  Future<void> deleteConfig(String id);
  Future<String> trigger(String configId);
  Future<BackupTaskPage> listTasks(
    String configId, {
    int page = 1,
    int pageSize = 10,
  });
  Future<void> pauseTask(String id);
  Future<void> resumeTask(String id);
  Future<void> cancelTask(String id);
  Future<void> deleteTask(String id);
}

/// Share-link subscription sync ("分享同步") contract. Core exposes most
/// resources as JSON strings; [FfiShareSyncRepository] parses them into models
/// and preserves Core error code/message/retryable via [CoreException].
/// [cancelScan] mirrors Core: the observed running [runId] should be passed
/// when known (Core rejects missing/mismatched run ids with conflict); the
/// repository keeps `null` as-is so real Core messages reach the UI.
abstract interface class ShareSyncRepository {
  Future<List<ShareSyncSubscription>> listSubscriptions();
  Future<ShareSyncSubscription> createSubscription({
    required String name,
    required String shareUrl,
    String? password,
    required ShareSyncTarget target,
    required ShareSyncConflictStrategy conflictStrategy,
    required bool deleteMissing,
    int? pollIntervalSecs,
    ShareSyncPollConfig? pollConfig,
    List<String>? includePaths,
    List<String>? excludePatterns,
    List<String>? excludeRegexPatterns,
    List<String>? includePatterns,
    List<String>? includeRegexPatterns,
    List<String>? excludePaths,
  });
  Future<ShareSyncSubscription> updateSubscription(
    String id,
    ShareSyncSubscriptionPatch patch,
  );
  Future<bool> setEnabled(String id, bool enabled);
  Future<ShareSyncResumeResult> resume(String id);
  Future<ShareSyncTriggerResult> trigger(String id);
  Future<ShareSyncCancelResult> cancelScan(String id, {String? runId});
  Future<ShareSyncDeleteResult> deleteSubscription(String id);
  Future<List<ShareSyncRun>> listRuns(
    String id, {
    int page = 1,
    int pageSize = 10,
  });
  Future<ShareSyncRunDetail> getRun(
    String runId, {
    int page = 1,
    int pageSize = 10,
    String? status,
    String? action,
    String? q,
  });
  Future<ShareSyncRunItemsPage> listRunItems(
    String runId, {
    int page = 1,
    int pageSize = 10,
    String? status,
    String? action,
    String? q,
  });
  Future<List<ShareSyncSubtask>> listSubtasks(String id);
  Future<ShareSyncCronPreview> previewCron(String expr, {int? count});
}
