import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/core_events.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../data/repositories.dart';

/// Window coalescing high-frequency `cloud_dl` events into one silent list
/// refresh (same fixed-window approach as the transfer list).
const Duration kOfflineEventRefreshWindow = Duration(milliseconds: 400);

/// Offline-download task list for the active account.
///
/// Auto-disposed: the event subscription and timers only exist while the
/// offline page is mounted. `AuthController` invalidates both
/// `offlineRepositoryProvider` and this provider on account switch / login /
/// logout, so a new account always starts from an initial load (skeleton)
/// against a fresh repository and old-account tasks are never displayed.
final offlineTasksProvider =
    AsyncNotifierProvider.autoDispose<OfflineController, List<CloudDlTask>>(
      OfflineController.new,
      retry: (int retryCount, Object error) => null,
    );

class OfflineController extends AsyncNotifier<List<CloudDlTask>> {
  Timer? _eventTimer;
  StreamSubscription<CoreEvent>? _eventSubscription;
  int _requestSeq = 0;
  int _actionDepth = 0;
  bool _eventRefreshQueued = false;
  bool _initialLoadPending = false;
  bool _disposed = false;

  @override
  Future<List<CloudDlTask>> build() async {
    final OfflineRepository repository = ref.watch(offlineRepositoryProvider);
    final CoreEventsFeed feed = ref.watch(coreEventsFeedProvider);
    _disposed = false;
    _eventTimer?.cancel();
    _eventTimer = null;
    final StreamSubscription<CoreEvent>? previous = _eventSubscription;
    _eventSubscription = null;
    if (previous != null) {
      unawaited(previous.cancel());
    }
    _eventSubscription = feed.events.listen(_onEvent);
    ref.onDispose(() {
      _disposed = true;
      _eventTimer?.cancel();
      _eventTimer = null;
      final StreamSubscription<CoreEvent>? current = _eventSubscription;
      _eventSubscription = null;
      if (current != null) {
        unawaited(current.cancel());
      }
    });

    final int buildToken = ++_requestSeq;
    _initialLoadPending = true;
    try {
      // Initial load uses list() (not Core refresh): the page shows a skeleton
      // and errors become the retryable error state.
      final List<CloudDlTask> tasks = await repository.list();
      return List<CloudDlTask>.unmodifiable(tasks);
    } finally {
      if (buildToken == _requestSeq) {
        _initialLoadPending = false;
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Manual refresh / silent reloads
  // ---------------------------------------------------------------------------

  /// Pull-to-refresh / refresh button: calls Core's `refreshCloudDlTasks()`
  /// semantics (`list(refresh: true)`), replaces the list on success and
  /// rethrows on failure while leaving the current snapshot untouched.
  Future<void> refresh() async {
    if (_disposed || !ref.mounted) return;
    _eventTimer?.cancel();
    _eventTimer = null;
    final int seq = ++_requestSeq;
    final OfflineRepository repository = ref.read(offlineRepositoryProvider);
    final List<CloudDlTask> latest = await repository.list(refresh: true);
    if (_disposed || !ref.mounted || seq != _requestSeq) return;
    state = AsyncData<List<CloudDlTask>>(
      List<CloudDlTask>.unmodifiable(latest),
    );
  }

  /// Silent reload used after add / cancel / delete / clear. Failures are
  /// swallowed so they never hide a successful action; the old list remains.
  Future<void> reloadAfterChange() async {
    await _reloadForAction();
  }

  Future<void> _reloadForAction() async {
    if (_disposed || !ref.mounted || _initialLoadPending) return;
    final int seq = ++_requestSeq;
    final OfflineRepository repository = ref.read(offlineRepositoryProvider);
    try {
      final List<CloudDlTask> latest = await repository.list();
      if (_disposed || !ref.mounted || seq != _requestSeq) return;
      _eventRefreshQueued = false;
      state = AsyncData<List<CloudDlTask>>(
        List<CloudDlTask>.unmodifiable(latest),
      );
    } catch (_) {
      // Keep the last good list; a later manual refresh / event will retry.
    }
  }

  // ---------------------------------------------------------------------------
  // Actions
  // ---------------------------------------------------------------------------

  /// Creates a task via Core's add use case. The caller closes/updates the
  /// dialog; [reloadAfterChange] refreshes the list afterwards (also on Core's
  /// half-success error so an already-created task becomes visible).
  Future<int> addTask({
    required String sourceUrl,
    required String savePath,
  }) async {
    final OfflineRepository repository = ref.read(offlineRepositoryProvider);
    _beginAction();
    try {
      return await repository.add(sourceUrl: sourceUrl, savePath: savePath);
    } finally {
      _endAction();
    }
  }

  /// Cancels [taskId]; on `success == true` reloads the list. For
  /// `success == false` the stored list is left untouched and the result is
  /// returned for the caller to show its message.
  Future<OfflineOperationResult> cancelTask(int taskId) async {
    final OfflineRepository repository = ref.read(offlineRepositoryProvider);
    _beginAction();
    try {
      final OfflineOperationResult result = await repository.cancel(taskId);
      if (result.success) {
        await _reloadForAction();
      }
      return result;
    } finally {
      _endAction();
    }
  }

  /// Deletes [taskId]'s record; reloads on success, keeps the old list on a
  /// `success == false` result.
  Future<OfflineOperationResult> deleteTask(int taskId) async {
    final OfflineRepository repository = ref.read(offlineRepositoryProvider);
    _beginAction();
    try {
      final OfflineOperationResult result = await repository.delete(taskId);
      if (result.success) {
        await _reloadForAction();
      }
      return result;
    } finally {
      _endAction();
    }
  }

  /// Clears all task records; returns Core's cleared count and reloads the
  /// list. Errors propagate to the caller and keep the current list.
  Future<int> clearTasks() async {
    final OfflineRepository repository = ref.read(offlineRepositoryProvider);
    _beginAction();
    try {
      final int cleared = await repository.clear();
      await _reloadForAction();
      return cleared;
    } finally {
      _endAction();
    }
  }

  // ---------------------------------------------------------------------------
  // Optional event-driven refresh (category == cloud_dl)
  // ---------------------------------------------------------------------------

  void _onEvent(CoreEvent event) {
    if (_disposed || !ref.mounted || _initialLoadPending) return;
    if (event.isHeartbeat) return;
    if (event.isLagged || event.isResync) {
      _eventTimer?.cancel();
      _eventTimer = null;
      unawaited(_silentRefreshFromEvent());
      return;
    }
    if (event.normalizedCategory != 'cloud_dl') return;
    if (_eventTimer != null || state.value == null) return;
    _eventTimer = Timer(kOfflineEventRefreshWindow, () {
      _eventTimer = null;
      unawaited(_silentRefreshFromEvent());
    });
  }

  Future<void> _silentRefreshFromEvent() async {
    if (_disposed ||
        !ref.mounted ||
        _initialLoadPending ||
        state.value == null) {
      return;
    }
    if (_actionDepth > 0) {
      _eventRefreshQueued = true;
      return;
    }
    final int seq = ++_requestSeq;
    final OfflineRepository repository = ref.read(offlineRepositoryProvider);
    try {
      final List<CloudDlTask> latest = await repository.list();
      if (_disposed || !ref.mounted || seq != _requestSeq) return;
      state = AsyncData<List<CloudDlTask>>(
        List<CloudDlTask>.unmodifiable(latest),
      );
    } catch (_) {
      // Keep the current list when an event-driven refresh fails.
    }
  }

  // ---------------------------------------------------------------------------
  // Action coordination
  // ---------------------------------------------------------------------------

  void _beginAction() {
    _actionDepth++;
    // Invalidate in-flight silent/list responses so a stale snapshot cannot
    // overwrite the state after the action completes.
    _requestSeq++;
  }

  void _endAction() {
    if (_actionDepth > 0) _actionDepth--;
    if (_actionDepth == 0 &&
        _eventRefreshQueued &&
        !_disposed &&
        ref.mounted &&
        !_initialLoadPending) {
      _eventRefreshQueued = false;
      _eventTimer ??= Timer(kOfflineEventRefreshWindow, () {
        _eventTimer = null;
        unawaited(_silentRefreshFromEvent());
      });
    }
  }
}
