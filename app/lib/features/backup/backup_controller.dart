import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models.dart';
import '../../data/providers.dart';
import '../../data/repositories.dart';

/// Default page size for the per-config task history.
const int kBackupTasksPageSize = 10;

/// Manager overview summary (config count, active tasks, watcher/poll counts,
/// encryption-enabled flag). Auto-disposed; refreshed after every mutation.
final backupManagerStatusProvider =
    AsyncNotifierProvider.autoDispose<
      BackupManagerStatusController,
      BackupManagerStatus
    >(
      BackupManagerStatusController.new,
      retry: (int retryCount, Object error) => null,
    );

class BackupManagerStatusController extends AsyncNotifier<BackupManagerStatus> {
  int _seq = 0;

  @override
  Future<BackupManagerStatus> build() {
    final BackupRepository repository = ref.watch(backupRepositoryProvider);
    _seq = 0;
    return repository.managerStatus();
  }

  /// Manual/pull refresh. Keeps old state while loading; errors propagate while
  /// the previous snapshot stays visible to callers.
  Future<void> refresh() async {
    final int seq = ++_seq;
    final BackupManagerStatus next = await ref
        .read(backupRepositoryProvider)
        .managerStatus();
    if (!ref.mounted || seq != _seq) return;
    state = AsyncData<BackupManagerStatus>(next);
  }

  /// Event-driven refresh: no loading state, old data kept on failure.
  Future<void> silentRefresh() async {
    if (!ref.mounted || state.value == null) return;
    final int seq = ++_seq;
    try {
      final BackupManagerStatus next = await ref
          .read(backupRepositoryProvider)
          .managerStatus();
      if (!ref.mounted || seq != _seq) return;
      state = AsyncData<BackupManagerStatus>(next);
    } catch (_) {
      // Keep the previous snapshot.
    }
  }
}

/// Auto-backup record totals (upload records, download records and encryption
/// snapshots). Auto-disposed; independent of manager/config failures so the
/// record panel shows its own loading/error/retry state.
///
/// Stale-request protection:
/// - [refresh]/[silentRefresh] results are ignored once a cleanup succeeds
///   (epoch mismatch) and automatic/manual fetches are skipped while cleanup is
///   in progress so an old stats response can never overwrite post-cleanup
///   values.
/// - A successful cleanup invalidates earlier in-flight reads, then fetches
///   authoritative stats itself; failure of that refresh keeps the previous
///   snapshot without turning the completed cleanup into an error.
/// - Every write checks `ref.mounted` and the controller generation so leaving
///   the page/account does not write stale state.
final backupRecordStatsProvider =
    AsyncNotifierProvider.autoDispose<
      BackupRecordStatsController,
      BackupRecordStats
    >(
      BackupRecordStatsController.new,
      retry: (int retryCount, Object error) => null,
    );

class BackupRecordStatsController extends AsyncNotifier<BackupRecordStats> {
  int _statsSeq = 0;
  int _statsEpoch = 0;
  int _generation = 0;
  bool _cleanupInProgress = false;
  BackupRecordStats? _latestStats;

  /// True while a cleanup + its forced stats refresh is running.
  bool get cleanupInProgress => _cleanupInProgress;

  void _store(BackupRecordStats next) {
    _latestStats = next;
    state = AsyncData<BackupRecordStats>(next);
  }

  @override
  Future<BackupRecordStats> build() async {
    final BackupRepository repository = ref.watch(backupRepositoryProvider);
    _generation++;
    final int generation = _generation;
    _statsSeq = 0;
    _statsEpoch = 0;
    _cleanupInProgress = false;
    _latestStats = null;
    final int seq = ++_statsSeq;
    final int epoch = _statsEpoch;
    try {
      final BackupRecordStats next = await repository.getRecordStats();
      if (!ref.mounted) return next;
      if (seq != _statsSeq ||
          epoch != _statsEpoch ||
          generation != _generation ||
          _cleanupInProgress) {
        // A newer request or a completed cleanup already produced (or will
        // produce) the authoritative snapshot; never let this initial read
        // replace it.
        return _latestStats ?? next;
      }
      _latestStats = next;
      return next;
    } catch (_) {
      final BackupRecordStats? latest = _latestStats;
      if (ref.mounted && latest != null) return latest;
      rethrow;
    }
  }

  /// Manual refresh. Keeps old data visible; errors propagate while the
  /// previous snapshot stays in state. Ignored during cleanup (the cleanup
  /// completion reloads stats itself).
  Future<void> refresh() async {
    if (!ref.mounted || _cleanupInProgress) return;
    final int generation = _generation;
    final int seq = ++_statsSeq;
    final int epoch = _statsEpoch;
    final BackupRecordStats next = await ref
        .read(backupRepositoryProvider)
        .getRecordStats();
    if (!ref.mounted ||
        generation != _generation ||
        seq != _statsSeq ||
        epoch != _statsEpoch ||
        _cleanupInProgress) {
      return;
    }
    _store(next);
  }

  /// Event-driven silent refresh: keeps the previous snapshot on failure and
  /// never enters loading. Skipped while cleanup is in progress.
  Future<void> silentRefresh() async {
    if (!ref.mounted || _cleanupInProgress || state.value == null) return;
    final int generation = _generation;
    final int seq = ++_statsSeq;
    final int epoch = _statsEpoch;
    try {
      final BackupRecordStats next = await ref
          .read(backupRepositoryProvider)
          .getRecordStats();
      if (!ref.mounted ||
          generation != _generation ||
          seq != _statsSeq ||
          epoch != _statsEpoch ||
          _cleanupInProgress) {
        return;
      }
      _store(next);
    } catch (_) {
      // Keep the previous snapshot; silent refresh never surfaces errors.
    }
  }

  /// Runs Core cleanup for [days] and, on success, force-refreshes stats.
  /// Errors from the cleanup propagate unchanged. Concurrent cleanup calls are
  /// rejected locally with `busy`.
  Future<BackupCleanupResult> cleanupRecords({int? days}) async {
    if (!ref.mounted) {
      throw const CoreException(
        code: 'disposed',
        message: '记录统计已失效',
        retryable: false,
      );
    }
    if (_cleanupInProgress) {
      throw const CoreException(
        code: 'busy',
        message: '清理操作正在进行中，请稍候',
        retryable: false,
      );
    }
    final int generation = _generation;
    _cleanupInProgress = true;
    try {
      final BackupCleanupResult result = await ref
          .read(backupRepositoryProvider)
          .cleanupRecords(days: days);
      if (!ref.mounted || generation != _generation) return result;
      // Invalidate every stats read started before cleanup completed.
      _statsEpoch++;
      final int reloadSeq = ++_statsSeq;
      final int reloadEpoch = _statsEpoch;
      try {
        final BackupRecordStats next = await ref
            .read(backupRepositoryProvider)
            .getRecordStats();
        if (!ref.mounted ||
            generation != _generation ||
            reloadSeq != _statsSeq ||
            reloadEpoch != _statsEpoch) {
          return result;
        }
        _store(next);
      } catch (_) {
        // Cleanup already succeeded; a failed stats refresh keeps the previous
        // snapshot instead of turning success into a cleanup error.
      }
      return result;
    } finally {
      if (generation == _generation) _cleanupInProgress = false;
    }
  }
}

/// Backup encryption status (enabled/hasKey/algorithm/keyCreatedAt) from Core;
/// independent of manager summary and configs so one failure never blocks the
/// others. Key plaintext is never requested or held here.
final backupEncryptionStatusProvider =
    AsyncNotifierProvider.autoDispose<
      BackupEncryptionStatusController,
      BackupEncryptionStatus
    >(
      BackupEncryptionStatusController.new,
      retry: (int retryCount, Object error) => null,
    );

class BackupEncryptionStatusController
    extends AsyncNotifier<BackupEncryptionStatus> {
  int _seq = 0;
  int _operationEpoch = 0;
  bool _keyOperationInFlight = false;

  /// True while a key-management operation (generate/import/export/delete/
  /// force-delete) is running through this controller. The dialog owns its
  /// per-action loading presentation; this flag adds a controller-level guard.
  bool get keyOperationBusy => _keyOperationInFlight;

  @override
  Future<BackupEncryptionStatus> build() {
    final BackupRepository repository = ref.watch(backupRepositoryProvider);
    _seq = 0;
    // Any rebuild/invalidation (e.g. session repository refresh) ends the
    // ownership of operations started by the previous generation.
    _operationEpoch++;
    _keyOperationInFlight = false;
    return repository.encryptionStatus();
  }

  Future<void> refresh() async {
    final int seq = ++_seq;
    final BackupEncryptionStatus next = await ref
        .read(backupRepositoryProvider)
        .encryptionStatus();
    if (!ref.mounted || seq != _seq) return;
    state = AsyncData<BackupEncryptionStatus>(next);
  }

  Future<void> silentRefresh() async {
    if (!ref.mounted || state.value == null) return;
    final int seq = ++_seq;
    try {
      final BackupEncryptionStatus next = await ref
          .read(backupRepositoryProvider)
          .encryptionStatus();
      if (!ref.mounted || seq != _seq) return;
      state = AsyncData<BackupEncryptionStatus>(next);
    } catch (_) {
      // Keep the previous snapshot.
    }
  }

  Future<T> _runKeyOperation<T>(
    Future<T> Function(BackupRepository repository) action, {
    required bool refreshStatus,
  }) async {
    if (_keyOperationInFlight) {
      throw const CoreException(
        code: 'busy',
        message: '密钥管理操作正在进行中，请稍候',
        retryable: false,
      );
    }
    final int epoch = _operationEpoch;
    _keyOperationInFlight = true;
    try {
      final T result = await action(ref.read(backupRepositoryProvider));
      if (refreshStatus && epoch == _operationEpoch) {
        await _reloadAfterKeyMutation(epoch);
      }
      return result;
    } finally {
      // A stale generation must not clear busy for a newer operation started
      // after invalidation; its build already reset the flag.
      if (epoch == _operationEpoch) _keyOperationInFlight = false;
    }
  }

  /// Re-reads encryption status after a successful mutation (never optimistic)
  /// and silently refreshes the manager overview's `encryptionEnabled` flag.
  /// A failed re-read keeps the previous snapshot and never loses a returned
  /// key or turns a committed mutation into an operation error.
  Future<void> _reloadAfterKeyMutation(int epoch) async {
    if (!ref.mounted || epoch != _operationEpoch) return;
    final int seq = ++_seq;
    try {
      final BackupEncryptionStatus next = await ref
          .read(backupRepositoryProvider)
          .encryptionStatus();
      if (ref.mounted && seq == _seq && epoch == _operationEpoch) {
        state = AsyncData<BackupEncryptionStatus>(next);
      }
    } catch (_) {
      // Keep the previous authoritative snapshot; no optimistic key state.
    }
    if (!ref.mounted || epoch != _operationEpoch) return;
    try {
      final AsyncValue<BackupManagerStatus> current = ref.read(
        backupManagerStatusProvider,
      );
      if (current.hasValue || current.hasError) {
        // refresh() keeps the old value while loading (no skeleton) and writes
        // the new manager status once Core responds.
        await ref
            .read(backupManagerStatusProvider.notifier)
            .refresh();
      } else {
        ref.invalidate(backupManagerStatusProvider);
      }
    } catch (_) {
      // Manager overview refresh failure keeps its previous snapshot; the key
      // operation itself already succeeded and is reported to the UI.
    }
  }

  /// Generates and installs a new current key; returns plaintext material for
  /// transient reveal only. On success status + manager overview are re-read.
  Future<BackupKeyMaterial> generateKey({String? algorithm}) {
    return _runKeyOperation(
      (BackupRepository repository) =>
          repository.generateEncryptionKey(algorithm: algorithm),
      refreshStatus: true,
    );
  }

  /// Imports a non-empty base64 key as current; old current key is archived by
  /// Core. Empty/blank input is rejected locally before any repository call.
  Future<void> importKey({required String key, String? algorithm}) {
    if (key.trim().isEmpty) {
      return Future<void>.error(
        const CoreException(
          code: 'invalid_argument',
          message: '请输入要导入的加密密钥',
          retryable: false,
        ),
      );
    }
    return _runKeyOperation(
      (BackupRepository repository) =>
          repository.importEncryptionKey(key: key, algorithm: algorithm),
      refreshStatus: true,
    );
  }

  /// Exports the current plaintext key for transient reveal only. Does not
  /// mutate status and never stores the material in provider state.
  Future<BackupKeyMaterial> exportKey() {
    return _runKeyOperation(
      (BackupRepository repository) => repository.exportEncryptionKey(),
      refreshStatus: false,
    );
  }

  /// Deprecates the current key (history preserved); refreshes status/manager.
  Future<void> deleteKey() {
    return _runKeyOperation(
      (BackupRepository repository) => repository.deleteEncryptionKey(),
      refreshStatus: true,
    );
  }

  /// Permanently deletes current + history keys; refreshes status/manager.
  Future<void> forceDeleteKey() {
    return _runKeyOperation(
      (BackupRepository repository) => repository.forceDeleteEncryptionKey(),
      refreshStatus: true,
    );
  }
}

/// Backup config list. Mutations update the visible list optimistically using
/// Core's returned config, invalidate manager overview, and silently reload
/// configs; repository errors propagate unchanged so the page shows Core's
/// message and keeps the previous state. Per-config busy guards prevent
/// duplicate enable/disable/trigger/delete calls.
final backupConfigsProvider =
    AsyncNotifierProvider.autoDispose<
      BackupConfigsController,
      List<BackupConfig>
    >(
      BackupConfigsController.new,
      retry: (int retryCount, Object error) => null,
    );

class BackupConfigsController extends AsyncNotifier<List<BackupConfig>> {
  final Set<String> _busyIds = <String>{};
  bool _creating = false;
  int _listSeq = 0;
  int _mutationDepth = 0;
  bool _silentQueued = false;
  bool _silentInFlight = false;

  @override
  Future<List<BackupConfig>> build() {
    final BackupRepository repository = ref.watch(backupRepositoryProvider);
    _busyIds.clear();
    _creating = false;
    _listSeq = 0;
    _mutationDepth = 0;
    _silentQueued = false;
    _silentInFlight = false;
    return repository.listConfigs();
  }

  /// Manual/pull refresh. On error the previous snapshot is kept and the error
  /// is rethrown to the caller.
  Future<void> refresh() async {
    _mutationDepth++;
    _silentQueued = false;
    final int seq = ++_listSeq;
    try {
      final List<BackupConfig> latest = await ref
          .read(backupRepositoryProvider)
          .listConfigs();
      if (!ref.mounted || seq != _listSeq) return;
      state = AsyncData<List<BackupConfig>>(
        List<BackupConfig>.unmodifiable(latest),
      );
    } finally {
      _mutationDepth--;
      _drainSilentQueue();
    }
  }

  /// Event-driven silent refresh of an already-loaded config list. Failures
  /// keep the old snapshot; mutations defer it so optimistic results survive.
  Future<void> silentRefresh() async {
    if (!ref.mounted || state.value == null) return;
    if (_mutationDepth > 0 || _silentInFlight) {
      _silentQueued = true;
      return;
    }
    _silentInFlight = true;
    _silentQueued = false;
    final int seq = ++_listSeq;
    try {
      final List<BackupConfig> latest = await ref
          .read(backupRepositoryProvider)
          .listConfigs();
      if (!ref.mounted || seq != _listSeq || _mutationDepth > 0) return;
      state = AsyncData<List<BackupConfig>>(
        List<BackupConfig>.unmodifiable(latest),
      );
    } catch (_) {
      // Keep the previous snapshot.
    } finally {
      _silentInFlight = false;
      _drainSilentQueue();
    }
  }

  void _drainSilentQueue() {
    if (!ref.mounted ||
        _mutationDepth > 0 ||
        _silentInFlight ||
        !_silentQueued) {
      return;
    }
    _silentQueued = false;
    unawaited(silentRefresh());
  }

  /// Authoritative follow-up after a mutation: fetch newest list, but never
  /// overwrite a newer action/silent refresh (sequence guard).
  Future<void> _silentReload() async {
    final int seq = ++_listSeq;
    try {
      final List<BackupConfig> latest = await ref
          .read(backupRepositoryProvider)
          .listConfigs();
      if (!ref.mounted || seq != _listSeq) return;
      state = AsyncData<List<BackupConfig>>(
        List<BackupConfig>.unmodifiable(latest),
      );
    } catch (_) {
      // Keep the optimistic/returned state if the follow-up list fails.
    }
  }

  void _replaceConfig(BackupConfig updated) {
    final List<BackupConfig>? current = state.value;
    if (current == null) return;
    state = AsyncData<List<BackupConfig>>(
      List<BackupConfig>.unmodifiable(<BackupConfig>[
        for (final BackupConfig config in current)
          if (config.id == updated.id) updated else config,
      ]),
    );
  }

  void _removeConfig(String id) {
    final List<BackupConfig>? current = state.value;
    if (current == null) return;
    state = AsyncData<List<BackupConfig>>(
      List<BackupConfig>.unmodifiable(
        current.where((BackupConfig config) => config.id != id),
      ),
    );
  }

  /// Enable/disable a config. Returns `null` when the same config already has
  /// an action in flight. On failure nothing changes and the error propagates.
  Future<BackupConfig?> setEnabled(String id, bool enabled) async {
    if (_busyIds.contains(id)) return null;
    _busyIds.add(id);
    _mutationDepth++;
    _silentQueued = false;
    ++_listSeq;
    try {
      final BackupRepository repository = ref.read(backupRepositoryProvider);
      final BackupConfig updated = enabled
          ? await repository.enableConfig(id)
          : await repository.disableConfig(id);
      if (!ref.mounted) return updated;
      _replaceConfig(updated);
      ref.invalidate(backupManagerStatusProvider);
      _silentQueued = false;
      unawaited(_silentReload());
      return updated;
    } finally {
      _busyIds.remove(id);
      _mutationDepth--;
      _drainSilentQueue();
    }
  }

  /// Delete a config (and its task history in Core). Returns `false` when the
  /// same config already has an action in flight.
  Future<bool> deleteConfig(String id) async {
    if (_busyIds.contains(id)) return false;
    _busyIds.add(id);
    _mutationDepth++;
    _silentQueued = false;
    ++_listSeq;
    try {
      await ref.read(backupRepositoryProvider).deleteConfig(id);
      if (!ref.mounted) return true;
      _removeConfig(id);
      ref.invalidate(backupManagerStatusProvider);
      _silentQueued = false;
      unawaited(_silentReload());
      return true;
    } finally {
      _busyIds.remove(id);
      _mutationDepth--;
      _drainSilentQueue();
    }
  }

  /// Manually trigger a backup; returns the new task id, or `null` if this
  /// config already has an action in flight. Config list is unchanged; manager
  /// overview is invalidated so active counts refresh.
  Future<String?> trigger(String configId) async {
    if (_busyIds.contains(configId)) return null;
    _busyIds.add(configId);
    _mutationDepth++;
    _silentQueued = false;
    ++_listSeq;
    try {
      final String taskId = await ref
          .read(backupRepositoryProvider)
          .trigger(configId);
      if (ref.mounted) ref.invalidate(backupManagerStatusProvider);
      return taskId;
    } finally {
      _busyIds.remove(configId);
      _mutationDepth--;
      _drainSilentQueue();
    }
  }

    /// Create a config. Advanced watch/poll/filter/conflict fields are sent
    /// only when supplied; omitted fields fall back to Core serde defaults.
    /// Returns `null` when a create is already in flight; repository errors
    /// propagate unchanged.
    Future<BackupCreateOutcome?> createConfig({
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
    }) async {
    if (_creating) return null;
    _creating = true;
    _mutationDepth++;
    _silentQueued = false;
    ++_listSeq;
    try {
      final BackupRepository repository = ref.read(backupRepositoryProvider);
      final BackupCreateOutcome outcome = await repository.createConfig(
        name: name,
        localPath: localPath,
          remotePath: remotePath,
          direction: direction,
          encryptEnabled: encryptEnabled,
          watchConfig: watchConfig,
          pollConfig: pollConfig,
          filterConfig: filterConfig,
          uploadConflictStrategy: uploadConflictStrategy,
          downloadConflictStrategy: downloadConflictStrategy,
          syncConflictStrategy: syncConflictStrategy,
          syncInitMode: syncInitMode,
        );
      if (!ref.mounted) return outcome;
      final List<BackupConfig>? current = state.value;
      if (current != null) {
        state = AsyncData<List<BackupConfig>>(
          List<BackupConfig>.unmodifiable(<BackupConfig>[
            ...current,
            outcome.config,
          ]),
        );
      }
      ref.invalidate(backupManagerStatusProvider);
      _silentQueued = false;
      unawaited(_silentReload());
      return outcome;
    } finally {
      _creating = false;
      _mutationDepth--;
      _drainSilentQueue();
    }
  }

  /// Update mutable fields of an existing config. Returns Core's updated
  /// config, or `null` when this config already has an action in flight.
  /// Errors propagate unchanged; the previous list stays visible.
  Future<BackupConfig?> updateConfig(
    String id,
    BackupConfigPatch patch,
  ) async {
    if (_busyIds.contains(id)) return null;
    _busyIds.add(id);
    _mutationDepth++;
    _silentQueued = false;
    ++_listSeq;
    try {
      final BackupConfig updated = await ref
          .read(backupRepositoryProvider)
          .updateConfig(id, patch);
      if (!ref.mounted) return updated;
      _replaceConfig(updated);
      ref.invalidate(backupManagerStatusProvider);
      _silentQueued = false;
      unawaited(_silentReload());
      return updated;
    } finally {
      _busyIds.remove(id);
      _mutationDepth--;
      _drainSilentQueue();
    }
  }
}

/// Mutable state of one config's task history: loaded pages, load-more flags
/// and load-more error. Initial load errors use [AsyncValue.error] instead.
class BackupTaskListState {
  const BackupTaskListState({
    required this.tasks,
    required this.total,
    required this.page,
    required this.pageSize,
    this.loadingMore = false,
    this.loadMoreError,
  });

  final List<BackupTask> tasks;
  final int total;
  final int page;
  final int pageSize;
  final bool loadingMore;
  final Object? loadMoreError;

  /// Whether more tasks can be fetched based on accumulated length vs total.
  bool get hasMore => tasks.length < total;

  BackupTaskListState copyWith({
    List<BackupTask>? tasks,
    int? total,
    int? page,
    int? pageSize,
    bool? loadingMore,
    Object? loadMoreError,
    bool clearLoadMoreError = false,
  }) {
    return BackupTaskListState(
      tasks: tasks ?? this.tasks,
      total: total ?? this.total,
      page: page ?? this.page,
      pageSize: pageSize ?? this.pageSize,
      loadingMore: loadingMore ?? this.loadingMore,
      loadMoreError: clearLoadMoreError
          ? null
          : loadMoreError ?? this.loadMoreError,
    );
  }
}

/// Task history for one expanded backup config. Auto-disposed when the config
/// is collapsed/removed/page left. No timers/polling are registered; actions
/// and manual refresh reload page 1, load-more appends deduplicated page N+1.
final backupTasksProvider = AsyncNotifierProvider.autoDispose
    .family<BackupTasksController, BackupTaskListState, String>(
      BackupTasksController.new,
      retry: (int retryCount, Object error) => null,
    );

class BackupTasksController extends AsyncNotifier<BackupTaskListState> {
  BackupTasksController(this.configId);

  final String configId;
  int _seq = 0;
  int _mutationDepth = 0;
  bool _silentQueued = false;
  bool _silentInFlight = false;

  @override
  Future<BackupTaskListState> build() async {
    ref.watch(backupRepositoryProvider);
    _seq = 0;
    _mutationDepth = 0;
    _silentQueued = false;
    _silentInFlight = false;
    final BackupTaskPage page = await ref
        .read(backupRepositoryProvider)
        .listTasks(configId, page: 1, pageSize: kBackupTasksPageSize);
    return _stateFromFirstPage(page);
  }

  BackupTaskListState _stateFromFirstPage(BackupTaskPage page) {
    return BackupTaskListState(
      tasks: List<BackupTask>.unmodifiable(page.tasks),
      total: page.total < page.tasks.length ? page.tasks.length : page.total,
      page: page.page < 1 ? 1 : page.page,
      pageSize: page.pageSize < 1 ? kBackupTasksPageSize : page.pageSize,
    );
  }

  /// Reload first page, replacing the accumulated pages. Errors propagate and
  /// keep the previous snapshot.
  Future<void> refresh() async {
    if (!ref.mounted) return;
    _mutationDepth++;
    _silentQueued = false;
    final int seq = ++_seq;
    try {
      final BackupTaskPage page = await ref
          .read(backupRepositoryProvider)
          .listTasks(configId, page: 1, pageSize: kBackupTasksPageSize);
      if (!ref.mounted || seq != _seq) return;
      state = AsyncData<BackupTaskListState>(_stateFromFirstPage(page));
    } finally {
      _mutationDepth--;
      _drainSilentQueue();
    }
  }

  /// Event-driven silent refresh. Re-fetches every already-loaded page with
  /// the same page size and replaces the snapshot, keeping the loaded page
  /// count / total consistent. Never enters loading; any failure keeps the
  /// previous snapshot. User operations and load-more invalidate this request
  /// through [_seq]; new events during one are coalesced by the page batcher
  /// (and [_silentQueued] for direct callers).
  Future<void> silentRefresh() async {
    if (!ref.mounted || state.value == null) return;
    if (_mutationDepth > 0 || _silentInFlight) {
      _silentQueued = true;
      return;
    }
    _silentInFlight = true;
    _silentQueued = false;
    final BackupTaskListState current = state.value!;
    final int loadedPages = current.page < 1 ? 1 : current.page;
    final int pageSize = current.pageSize < 1
        ? kBackupTasksPageSize
        : current.pageSize;
    final int seq = ++_seq;
    try {
      final List<BackupTask> merged = <BackupTask>[];
      final Set<String> seen = <String>{};
      int total = 0;
      for (int pageNumber = 1; pageNumber <= loadedPages; pageNumber++) {
        final BackupTaskPage page = await ref
            .read(backupRepositoryProvider)
            .listTasks(configId, page: pageNumber, pageSize: pageSize);
        if (!ref.mounted || seq != _seq || _mutationDepth > 0) return;
        if (page.total > total) total = page.total;
        for (final BackupTask task in page.tasks) {
          if (seen.add(task.id)) merged.add(task);
        }
      }
      if (merged.length > total) total = merged.length;
      state = AsyncData<BackupTaskListState>(
        BackupTaskListState(
          tasks: List<BackupTask>.unmodifiable(merged),
          total: total,
          page: loadedPages,
          pageSize: pageSize,
        ),
      );
    } catch (_) {
      // Keep the last successful snapshot; no AsyncError / loading flash.
    } finally {
      _silentInFlight = false;
      _drainSilentQueue();
    }
  }

  void _drainSilentQueue() {
    if (!ref.mounted ||
        _mutationDepth > 0 ||
        _silentInFlight ||
        !_silentQueued) {
      return;
    }
    _silentQueued = false;
    unawaited(silentRefresh());
  }

  /// Fetch page+1 and append deduplicated tasks. On failure existing tasks
  /// stay visible and [BackupTaskListState.loadMoreError] carries the error.
  Future<void> loadMore() async {
    final BackupTaskListState? current = state.value;
    if (current == null || current.loadingMore || !current.hasMore) return;
    // A refresh already in flight must not be dropped: re-run it after this
    // append so the preserved pages reflect the newest snapshot.
    if (_silentInFlight) _silentQueued = true;
    _mutationDepth++;
    state = AsyncData<BackupTaskListState>(
      current.copyWith(loadingMore: true, clearLoadMoreError: true),
    );
    final int seq = ++_seq;
    try {
      final BackupTaskPage page = await ref
          .read(backupRepositoryProvider)
          .listTasks(
            configId,
            page: current.page + 1,
            pageSize: current.pageSize,
          );
      if (!ref.mounted || seq != _seq) return;
      final Set<String> seen = <String>{
        for (final BackupTask task in current.tasks) task.id,
      };
      final List<BackupTask> merged = <BackupTask>[
        ...current.tasks,
        for (final BackupTask task in page.tasks)
          if (seen.add(task.id)) task,
      ];
      final int total = page.total > merged.length ? page.total : merged.length;
      state = AsyncData<BackupTaskListState>(
        current.copyWith(
          tasks: List<BackupTask>.unmodifiable(merged),
          total: total,
          page: page.page < 1 ? current.page + 1 : page.page,
          pageSize: page.pageSize < 1 ? current.pageSize : page.pageSize,
          loadingMore: false,
          clearLoadMoreError: true,
        ),
      );
    } catch (error) {
      if (!ref.mounted || seq != _seq) return;
      state = AsyncData<BackupTaskListState>(
        current.copyWith(loadingMore: false, loadMoreError: error),
      );
    } finally {
      _mutationDepth--;
      _drainSilentQueue();
    }
  }

  Future<void> _mutate(
    Future<void> Function(BackupRepository repository) action,
  ) async {
    _mutationDepth++;
    _silentQueued = false;
    ++_seq;
    try {
      await action(ref.read(backupRepositoryProvider));
      if (!ref.mounted) return;
      ref.invalidate(backupManagerStatusProvider);
      // The authoritative page-1 fetch below reflects everything committed by
      // the action, so events delivered before it need no extra refresh.
      _silentQueued = false;
      final int seq = ++_seq;
      final BackupTaskPage page = await ref
          .read(backupRepositoryProvider)
          .listTasks(configId, page: 1, pageSize: kBackupTasksPageSize);
      if (!ref.mounted || seq != _seq) return;
      state = AsyncData<BackupTaskListState>(_stateFromFirstPage(page));
    } finally {
      _mutationDepth--;
      _drainSilentQueue();
    }
  }

  Future<void> pauseTask(String taskId) {
    return _mutate(
      (BackupRepository repository) => repository.pauseTask(taskId),
    );
  }

  Future<void> resumeTask(String taskId) {
    return _mutate(
      (BackupRepository repository) => repository.resumeTask(taskId),
    );
  }

  Future<void> cancelTask(String taskId) {
    return _mutate(
      (BackupRepository repository) => repository.cancelTask(taskId),
    );
  }

  Future<void> deleteTask(String taskId) {
    return _mutate(
      (BackupRepository repository) => repository.deleteTask(taskId),
    );
  }
}
