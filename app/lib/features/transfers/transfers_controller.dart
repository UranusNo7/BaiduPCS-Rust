import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/core_events.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../data/repositories.dart';
import 'download_batch_selection.dart';
import 'upload_batch_selection.dart';

/// Window merging high-frequency task events into one silent refresh.
///
/// The first relevant event opens a fixed window; every relevant event inside
/// the window (progress updates and terminal events alike) is coalesced into
/// a single `repository.list(kind)` call at the end of the window. Terminal
/// events therefore wait at most this long. `lagged` / reconnect `resync`
/// events bypass the window and refresh immediately.
const Duration kTransferEventRefreshWindow = Duration(milliseconds: 400);

/// Tasks for one tab (downloads or uploads).
///
/// Auto-disposed so the event subscription and pending timers only exist while
/// the list is actually observed (the transfers page, the queue tab counts, or
/// the sidebar/mobile running-count badge keep it alive inside the shell).
/// Leaving the shell (logout / auth gate) tears the controllers, the shared
/// [CoreEventsFeed] and its upstream FFI subscription down together.
final transferListProvider = AsyncNotifierProvider.autoDispose
    .family<TransferListController, List<TransferTask>, TransferKind>(
      TransferListController.new,
      retry: (int retryCount, Object error) => null,
    );

class TransferListController extends AsyncNotifier<List<TransferTask>> {
  TransferListController(this.kind);

  final TransferKind kind;

  Timer? _refreshTimer;
  StreamSubscription<CoreEvent>? _eventSubscription;

  /// Incremented for every list request and every user mutation. A silent
  /// refresh response is only applied when its sequence is still current, so
  /// older snapshots can never overwrite newer data or an action result.
  int _requestSeq = 0;
  bool _initialLoadPending = false;
  int _mutationCount = 0;
  int _inFlightRefreshes = 0;
  bool _refreshQueued = false;
  bool _disposed = false;
  int _batchGeneration = 0;
  int _nextBatchToken = 0;
  int? _activeBatchToken;

  /// True while a batch upload operation (including its reconciliation list
  /// fetch) is running on this controller instance.
  bool get batchBusy => _activeBatchToken != null;

  @override
  Future<List<TransferTask>> build() async {
    final TransfersRepository repository = ref.watch(
      transfersRepositoryProvider,
    );
    // Watching the feed creates the single shared upstream subscription; the
    // feed is auto-disposed together with the last transfer controller.
    final CoreEventsFeed feed = ref.watch(coreEventsFeedProvider);

    _disposed = false;
    _batchGeneration++;
    _activeBatchToken = null;
    _refreshTimer?.cancel();
    _refreshTimer = null;
    final StreamSubscription<CoreEvent>? previous = _eventSubscription;
    _eventSubscription = null;
    if (previous != null) {
      unawaited(previous.cancel());
    }
    _eventSubscription = feed.events.listen(_onEvent);
    ref.onDispose(() {
      _disposed = true;
      _batchGeneration++;
      _activeBatchToken = null;
      _refreshTimer?.cancel();
      _refreshTimer = null;
      final StreamSubscription<CoreEvent>? current = _eventSubscription;
      _eventSubscription = null;
      if (current != null) {
        unawaited(current.cancel());
      }
    });

    // Invalidate any silent refresh still in flight from a previous build.
    _requestSeq++;
    _initialLoadPending = true;
    try {
      // Initial load keeps the original AsyncLoading → AsyncData / AsyncError
      // behaviour; only later event-driven refreshes are silent.
      final List<TransferTask> tasks = await repository.list(kind);
      if (ref.mounted && !_disposed) _pruneBatchSelection(tasks);
      return tasks;
    } finally {
      _initialLoadPending = false;
    }
  }

  /// Drops batch-selection ids that no longer exist after any upload list
  /// update. Only supported upload controllers touch the selection provider;
  /// the selection provider itself does not listen to this provider, avoiding
  /// a Riverpod dependency cycle.
  void _pruneBatchSelection(List<TransferTask> tasks) {
    if (_disposed || !ref.mounted) return;
    final TransfersRepository repository = ref.read(
      transfersRepositoryProvider,
    );
    if (kind == TransferKind.upload) {
      if (repository is! BatchUploadsRepository) return;
      ref.read(uploadBatchSelectionProvider.notifier).pruneTo(<String>{
        for (final TransferTask task in tasks)
          if (task.kind == TransferKind.upload) task.id,
      });
      return;
    }
    if (kind == TransferKind.download) {
      if (repository is! BatchDownloadsRepository) return;
      ref.read(downloadBatchSelectionProvider.notifier).pruneTo(<String>{
        for (final TransferTask task in tasks)
          if (task.kind == TransferKind.download && !task.isFolder) task.id,
      });
    }
  }

  // ---------------------------------------------------------------------------
  // Event handling → silent refresh
  // ---------------------------------------------------------------------------

  void _onEvent(CoreEvent event) {
    if (_disposed || !ref.mounted) return;
    // Defence in depth: the FFI source and shared feed already drop these.
    if (event.isHeartbeat) return;
    if (event.isLagged || event.isResync) {
      _refreshImmediately();
      return;
    }
    final String category = event.normalizedCategory;
    final bool relevant = switch (category) {
      'download' || 'folder' => kind == TransferKind.download,
      'upload' || 'scan' => kind == TransferKind.upload,
      // `transfer`, `account`, `backup`, `cloud_dl`, `share_sync` and unknown
      // categories are intentionally not wired to transfer list refreshes.
      _ => false,
    };
    if (!relevant) return;
    _scheduleRefreshWindow();
  }

  void _scheduleRefreshWindow() {
    if (_disposed ||
        !ref.mounted ||
        _initialLoadPending ||
        _refreshTimer != null ||
        state.value == null) {
      return;
    }
    _refreshTimer = Timer(kTransferEventRefreshWindow, () {
      _refreshTimer = null;
      unawaited(_silentRefresh());
    });
  }

  void _refreshImmediately() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
    if (_disposed ||
        !ref.mounted ||
        _initialLoadPending ||
        state.value == null) {
      return;
    }
    unawaited(_silentRefresh());
  }

  /// Re-fetches the list without entering [`AsyncLoading`] or replacing good
  /// data with an error. Failures keep the previous snapshot; only the initial
  /// load in [build] may surface an error state.
  Future<void> _silentRefresh() async {
    if (_disposed ||
        !ref.mounted ||
        _initialLoadPending ||
        state.value == null) {
      return;
    }
    if (_mutationCount > 0) {
      _refreshQueued = true;
      return;
    }
    _refreshQueued = false;
    final int seq = ++_requestSeq;
    final TransfersRepository repository = ref.read(
      transfersRepositoryProvider,
    );
    _inFlightRefreshes++;
    try {
      final List<TransferTask> latest = await repository.list(kind);
      if (_disposed || !ref.mounted || seq != _requestSeq) return;
      state = AsyncData<List<TransferTask>>(
        List<TransferTask>.unmodifiable(latest),
      );
      _pruneBatchSelection(latest);
    } catch (_) {
      // Keep the last good list on persistent/transient refresh failures.
    } finally {
      if (_inFlightRefreshes > 0) _inFlightRefreshes--;
    }
  }

  // ---------------------------------------------------------------------------
  // User-triggered mutations (coordinated with event-driven refreshes)
  // ---------------------------------------------------------------------------

  void _beginMutation() {
    _mutationCount++;
    // Invalidate in-flight list responses so a stale snapshot cannot roll back
    // the state produced by this action.
    _requestSeq++;
    if (_inFlightRefreshes > 0) {
      _refreshQueued = true;
    }
  }

  void _endMutation() {
    if (_mutationCount > 0) _mutationCount--;
    if (_mutationCount == 0 && _refreshQueued && !_disposed && ref.mounted) {
      _refreshQueued = false;
      _refreshImmediately();
    }
  }

  Future<void> _mutate(
    Future<TransferTask> Function(TransfersRepository repository) action,
  ) async {
    final TransfersRepository repository = ref.read(
      transfersRepositoryProvider,
    );
    _beginMutation();
    try {
      final TransferTask updated = await action(repository);
      if (!ref.mounted || _disposed) return;
      final List<TransferTask>? current = state.value;
      if (current == null) return;
      state = AsyncData<List<TransferTask>>(<TransferTask>[
        for (final TransferTask task in current)
          if (task.id == updated.id) updated else task,
      ]);
      _pruneBatchSelection(state.value ?? const <TransferTask>[]);
    } finally {
      _endMutation();
    }
  }

  Future<void> pause(String taskId, {bool isFolder = false}) => _mutate(
    (TransfersRepository r) => r.pause(taskId, kind: kind, isFolder: isFolder),
  );

  Future<void> resume(String taskId, {bool isFolder = false}) => _mutate(
    (TransfersRepository r) => r.resume(taskId, kind: kind, isFolder: isFolder),
  );

  Future<void> retry(String taskId, {bool isFolder = false}) => _mutate(
    (TransfersRepository r) => r.retry(taskId, kind: kind, isFolder: isFolder),
  );

  Future<void> remove(String taskId, {bool isFolder = false}) async {
    final TransfersRepository repository = ref.read(
      transfersRepositoryProvider,
    );
    _beginMutation();
    try {
      await repository.remove(taskId, kind: kind, isFolder: isFolder);
      if (!ref.mounted || _disposed) return;
      final List<TransferTask>? current = state.value;
      if (current == null) return;
      state = AsyncData<List<TransferTask>>(
        current
            .where((TransferTask task) => task.id != taskId)
            .toList(growable: false),
      );
      _pruneBatchSelection(state.value ?? const <TransferTask>[]);
    } finally {
      _endMutation();
    }
  }

  // ---------------------------------------------------------------------------
  // Upload batch operations (BatchUploadsRepository capability)
  // ---------------------------------------------------------------------------

  /// Batch-pauses selected upload tasks. Returns Core's per-task result.
  ///
  /// Only the Uploads controller supports batch operations. While a batch is
  /// in flight, another batch call fails locally (`batch_busy`) without
  /// issuing FFI. On success/partial failure the current list and selection
  /// are reconciled under the existing mutation/request-sequence guard so
  /// event-driven 400ms refreshes cannot roll back the result; an overall
  /// error leaves tasks and selection untouched.
  Future<UploadBatchResult> batchPause(Iterable<String> taskIds) =>
      _runUploadBatch(UploadBatchAction.pause, taskIds);

  Future<UploadBatchResult> batchResume(Iterable<String> taskIds) =>
      _runUploadBatch(UploadBatchAction.resume, taskIds);

  Future<UploadBatchResult> batchDelete(Iterable<String> taskIds) =>
      _runUploadBatch(UploadBatchAction.delete, taskIds);

  /// Named aliases matching the repository methods.
  Future<UploadBatchResult> batchPauseUploads(Iterable<String> taskIds) =>
      batchPause(taskIds);
  Future<UploadBatchResult> batchResumeUploads(Iterable<String> taskIds) =>
      batchResume(taskIds);
  Future<UploadBatchResult> batchDeleteUploads(Iterable<String> taskIds) =>
      batchDelete(taskIds);

  Future<UploadBatchResult> _runUploadBatch(
    UploadBatchAction action,
    Iterable<String> rawTaskIds,
  ) async {
    if (kind != TransferKind.upload) {
      throw const CoreException(
        code: 'unsupported',
        message: '仅上传任务支持批量操作',
        retryable: false,
      );
    }
    final TransfersRepository repository = ref.read(
      transfersRepositoryProvider,
    );
    if (repository is! BatchUploadsRepository) {
      throw const CoreException(
        code: 'unsupported',
        message: '当前传输仓库不支持批量上传操作',
        retryable: false,
      );
    }
    final List<String> taskIds = normalizeUploadBatchTaskIds(rawTaskIds);
    if (taskIds.isEmpty) {
      throw const CoreException(
        code: 'invalid_argument',
        message: '请选择要操作的上传任务',
        retryable: false,
      );
    }
    if (_disposed || !ref.mounted) {
      throw const CoreException(
        code: 'batch_cancelled',
        message: '传输列表已关闭，请重试',
        retryable: false,
      );
    }
    if (_activeBatchToken != null) {
      throw const CoreException(
        code: 'batch_busy',
        message: '批量操作正在进行中，请稍候',
        retryable: false,
      );
    }
    if (state.value == null) {
      throw const CoreException(
        code: 'not_ready',
        message: '任务列表尚未加载完成',
        retryable: false,
      );
    }

    final int generation = _batchGeneration;
    final int token = ++_nextBatchToken;
    _activeBatchToken = token;
    final UploadBatchBusyController busyController = ref.read(
      uploadBatchBusyProvider.notifier,
    );
    final int busyToken = busyController.begin(action);
    _beginMutation();
    try {
      final BatchUploadsRepository batchRepository =
          repository as BatchUploadsRepository;
      final UploadBatchResult result = switch (action) {
        UploadBatchAction.pause => await batchRepository.batchPauseUploads(
          taskIds,
        ),
        UploadBatchAction.resume => await batchRepository.batchResumeUploads(
          taskIds,
        ),
        UploadBatchAction.delete => await batchRepository.batchDeleteUploads(
          taskIds,
        ),
      };
      if (!_isCurrentBatch(generation, token)) return result;

      _applyBatchResultOptimistically(action, result);

      // Fetch the authoritative list while still inside the mutation guard:
      // event-driven silent refreshes cannot apply an older snapshot during
      // the batch; any queued event refresh runs after _endMutation.
      final int seq = ++_requestSeq;
      try {
        final List<TransferTask> latest = await repository.list(kind);
        if (_isCurrentBatch(generation, token) && seq == _requestSeq) {
          state = AsyncData<List<TransferTask>>(
            List<TransferTask>.unmodifiable(latest),
          );
        }
      } catch (_) {
        // The batch itself succeeded; retain the optimistic update rather
        // than turning a successful Core result into an overall error.
      }
      if (!_isCurrentBatch(generation, token)) return result;
      // Selection: remove succeeded ids, keep failed ones selected, exit the
      // mode when nothing remains. Applied before the busy flag clears so the
      // UI transitions directly from the busy action bar to the final state.
      ref.read(uploadBatchSelectionProvider.notifier).applyBatchResult(result);
      _pruneBatchSelection(state.value ?? const <TransferTask>[]);
      return result;
    } finally {
      if (_activeBatchToken == token) _activeBatchToken = null;
      busyController.end(busyToken);
      _endMutation();
    }
  }

  bool _isCurrentBatch(int generation, int token) {
    return ref.mounted &&
        !_disposed &&
        generation == _batchGeneration &&
        _activeBatchToken == token;
  }

  void _applyBatchResultOptimistically(
    UploadBatchAction action,
    UploadBatchResult result,
  ) {
    final List<TransferTask>? current = state.value;
    if (current == null) return;
    final Set<String> succeeded = <String>{
      for (final UploadBatchItem item in result.items)
        if (item.success && item.taskId.trim().isNotEmpty) item.taskId.trim(),
    };
    if (succeeded.isEmpty) return;
    final List<TransferTask> updated = <TransferTask>[];
    for (final TransferTask task in current) {
      if (!succeeded.contains(task.id) || task.kind != TransferKind.upload) {
        updated.add(task);
        continue;
      }
      switch (action) {
        case UploadBatchAction.pause:
          updated.add(
            task.copyWith(
              status: TransferStatus.paused,
              speedBytesPerSecond: 0,
            ),
          );
        case UploadBatchAction.resume:
          updated.add(
            task.copyWith(status: TransferStatus.running, clearError: true),
          );
        case UploadBatchAction.delete:
          break;
      }
    }
    state = AsyncData<List<TransferTask>>(
      List<TransferTask>.unmodifiable(updated),
    );
  }

  // ---------------------------------------------------------------------------
  // Download batch operations (BatchDownloadsRepository capability)
  // ---------------------------------------------------------------------------

  /// Batch-pauses selected file download tasks. Returns Core's per-task result.
  ///
  /// Only the Downloads controller supports these methods. While a download
  /// batch is in flight another download batch fails locally (`batch_busy`)
  /// without issuing FFI. Successful items are applied optimistically, then an
  /// authoritative list fetch runs under the same mutation/request-sequence
  /// guard so 400ms event refreshes cannot roll back results or resurrect
  /// deleted records. An overall error leaves list and selection untouched.
  Future<DownloadBatchResult> batchPauseDownloads(
    Iterable<String> taskIds,
  ) => _runDownloadBatch(DownloadBatchAction.pause, taskIds);

  Future<DownloadBatchResult> batchResumeDownloads(
    Iterable<String> taskIds,
  ) => _runDownloadBatch(DownloadBatchAction.resume, taskIds);

  Future<DownloadBatchResult> batchDeleteDownloads(
    Iterable<String> taskIds, {
    bool deleteFiles = false,
  }) => _runDownloadBatch(
    DownloadBatchAction.delete,
    taskIds,
    deleteFiles: deleteFiles,
  );

  Future<DownloadBatchResult> _runDownloadBatch(
    DownloadBatchAction action,
    Iterable<String> rawTaskIds, {
    bool deleteFiles = false,
  }) async {
    if (kind != TransferKind.download) {
      throw const CoreException(
        code: 'unsupported',
        message: '仅下载任务支持批量操作',
        retryable: false,
      );
    }
    final TransfersRepository repository = ref.read(
      transfersRepositoryProvider,
    );
    if (repository is! BatchDownloadsRepository) {
      throw const CoreException(
        code: 'unsupported',
        message: '当前传输仓库不支持批量下载操作',
        retryable: false,
      );
    }
    final List<String> taskIds = normalizeDownloadBatchTaskIds(rawTaskIds);
    if (taskIds.isEmpty) {
      throw const CoreException(
        code: 'invalid_argument',
        message: '请选择要操作的下载任务',
        retryable: false,
      );
    }
    if (_disposed || !ref.mounted) {
      throw const CoreException(
        code: 'batch_cancelled',
        message: '传输列表已关闭，请重试',
        retryable: false,
      );
    }
    if (_activeBatchToken != null) {
      throw const CoreException(
        code: 'batch_busy',
        message: '批量操作正在进行中，请稍候',
        retryable: false,
      );
    }
    if (state.value == null) {
      throw const CoreException(
        code: 'not_ready',
        message: '任务列表尚未加载完成',
        retryable: false,
      );
    }

    final int generation = _batchGeneration;
    final int token = ++_nextBatchToken;
    _activeBatchToken = token;
    final DownloadBatchBusyController busyController = ref.read(
      downloadBatchBusyProvider.notifier,
    );
    final int busyToken = busyController.begin(action);
    _beginMutation();
    try {
      final BatchDownloadsRepository batchRepository =
          repository as BatchDownloadsRepository;
      final DownloadBatchResult result = switch (action) {
        DownloadBatchAction.pause =>
          await batchRepository.batchPauseDownloads(taskIds),
        DownloadBatchAction.resume =>
          await batchRepository.batchResumeDownloads(taskIds),
        DownloadBatchAction.delete => await batchRepository
            .batchDeleteDownloads(taskIds, deleteFiles: deleteFiles),
      };
      if (!_isCurrentBatch(generation, token)) return result;

      _applyDownloadBatchResultOptimistically(action, result);

      // Authoritative list while mutation guard is held: queued event
      // refreshes run only after _endMutation and cannot apply an older view.
      final int seq = ++_requestSeq;
      try {
        final List<TransferTask> latest = await repository.list(kind);
        if (_isCurrentBatch(generation, token) && seq == _requestSeq) {
          state = AsyncData<List<TransferTask>>(
            List<TransferTask>.unmodifiable(latest),
          );
        }
      } catch (_) {
        // Batch succeeded; retain optimistic updates rather than reporting an
        // overall failure just because reconciliation refresh failed.
      }
      if (!_isCurrentBatch(generation, token)) return result;
      ref
          .read(downloadBatchSelectionProvider.notifier)
          .applyBatchResult(result);
      _pruneBatchSelection(state.value ?? const <TransferTask>[]);
      return result;
    } finally {
      if (_activeBatchToken == token) _activeBatchToken = null;
      busyController.end(busyToken);
      _endMutation();
    }
  }

  void _applyDownloadBatchResultOptimistically(
    DownloadBatchAction action,
    DownloadBatchResult result,
  ) {
    final List<TransferTask>? current = state.value;
    if (current == null) return;
    final Set<String> succeeded = <String>{
      for (final DownloadBatchItem item in result.items)
        if (item.success && item.taskId.trim().isNotEmpty) item.taskId.trim(),
    };
    if (succeeded.isEmpty) return;
    final List<TransferTask> updated = <TransferTask>[];
    for (final TransferTask task in current) {
      if (!succeeded.contains(task.id) ||
          task.kind != TransferKind.download ||
          task.isFolder) {
        updated.add(task);
        continue;
      }
      switch (action) {
        case DownloadBatchAction.pause:
          updated.add(
            task.copyWith(
              status: TransferStatus.paused,
              speedBytesPerSecond: 0,
            ),
          );
        case DownloadBatchAction.resume:
          updated.add(
            task.copyWith(status: TransferStatus.running, clearError: true),
          );
        case DownloadBatchAction.delete:
          break;
      }
    }
    state = AsyncData<List<TransferTask>>(
      List<TransferTask>.unmodifiable(updated),
    );
  }
}

/// Number of running transfers across both tabs. Watched by the sidebar and
/// the mobile navigation bar so progress stays visible from anywhere.
///
/// Auto-disposed with the shell: while mounted it keeps both transfer
/// controllers (and therefore the shared event feed) alive; once the workspace
/// unmounts there are no listeners left and the whole chain is torn down.
final runningTransferCountProvider = Provider.autoDispose<int>((Ref ref) {
  int count = 0;
  for (final TransferKind kind in TransferKind.values) {
    final List<TransferTask>? tasks = ref
        .watch(transferListProvider(kind))
        .value;
    if (tasks == null) continue;
    count += tasks
        .where((TransferTask task) => task.status == TransferStatus.running)
        .length;
  }
  return count;
});
