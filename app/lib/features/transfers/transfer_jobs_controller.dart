import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/core_events.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../data/repositories.dart';
import 'transfers_controller.dart';

/// Transfer jobs (「转存」 tab) list controller.
///
/// Auto-disposed so the Core event subscription and pending refresh timer only
/// live while the Transfers page observes it. Initial load enters AsyncLoading;
/// manual/refresh/event refreshes keep the current data (silent). `transfer`
/// category events are coalesced in a fixed 400ms window; core `lagged`/`resync`
/// events refresh immediately. Request sequence numbers prevent stale snapshots
/// from rolling back newer data or action results.
final transferJobsProvider =
    AsyncNotifierProvider.autoDispose<
      TransferJobsController,
      List<TransferJob>
    >(
      TransferJobsController.new,
      retry: (int retryCount, Object error) => null,
    );

class TransferJobsController extends AsyncNotifier<List<TransferJob>> {
  Timer? _refreshTimer;
  StreamSubscription<CoreEvent>? _eventSubscription;
  int _requestSeq = 0;
  bool _initialLoadPending = false;
  int _mutationCount = 0;
  bool _disposed = false;
  final Set<String> _busyIds = <String>{};

  @override
  Future<List<TransferJob>> build() async {
    final TransferRepository repository = ref.watch(transferRepositoryProvider);
    final CoreEventsFeed feed = ref.watch(coreEventsFeedProvider);
    _disposed = false;
    _refreshTimer?.cancel();
    _refreshTimer = null;
    final StreamSubscription<CoreEvent>? previous = _eventSubscription;
    _eventSubscription = null;
    if (previous != null) unawaited(previous.cancel());
    _busyIds.clear();
    _eventSubscription = feed.events.listen(_onEvent);
    ref.onDispose(() {
      _disposed = true;
      _refreshTimer?.cancel();
      _refreshTimer = null;
      final StreamSubscription<CoreEvent>? current = _eventSubscription;
      _eventSubscription = null;
      if (current != null) unawaited(current.cancel());
    });
    _requestSeq++;
    _initialLoadPending = true;
    try {
      return await repository.list();
    } finally {
      _initialLoadPending = false;
    }
  }

  void _onEvent(CoreEvent event) {
    if (_disposed || !ref.mounted || event.isHeartbeat) return;
    if (event.isLagged || event.isResync) {
      _refreshImmediately();
      return;
    }
    if (event.normalizedCategory != 'transfer') return;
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

  Future<void> _silentRefresh() async {
    if (_disposed ||
        !ref.mounted ||
        _initialLoadPending ||
        _mutationCount > 0 ||
        state.value == null) {
      return;
    }
    final int seq = ++_requestSeq;
    try {
      final List<TransferJob> latest = await ref
          .read(transferRepositoryProvider)
          .list();
      if (_disposed || !ref.mounted || seq != _requestSeq) return;
      state = AsyncData<List<TransferJob>>(
        List<TransferJob>.unmodifiable(latest),
      );
    } catch (_) {
      // Silent refresh failures keep the previous snapshot.
    }
  }

  /// Manual/pull-to-refresh. Keeps old data during the request; on failure the
  /// caller receives the error and the previous snapshot stays untouched.
  Future<void> refresh() async {
    if (_disposed || !ref.mounted) return;
    final int seq = ++_requestSeq;
    final List<TransferJob> latest = await ref
        .read(transferRepositoryProvider)
        .list();
    if (_disposed || !ref.mounted || seq != _requestSeq) return;
    state = AsyncData<List<TransferJob>>(
      List<TransferJob>.unmodifiable(latest),
    );
  }

  Future<void> cancelJob(String id) {
    return _mutate(id, (TransferRepository r) => r.cancel(id));
  }

  Future<void> deleteJob(String id) {
    return _mutate(id, (TransferRepository r) => r.delete(id));
  }

  Future<void> _mutate(
    String id,
    Future<void> Function(TransferRepository repository) action,
  ) async {
    if (_busyIds.contains(id)) return;
    _busyIds.add(id);
    _mutationCount++;
    // Ignore any list response that started before this mutation.
    _requestSeq++;
    try {
      await action(ref.read(transferRepositoryProvider));
      if (_disposed || !ref.mounted) return;
      await refresh();
    } finally {
      _mutationCount--;
      _busyIds.remove(id);
    }
  }
}
