import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models.dart';
import '../../data/providers.dart';
import '../../data/repositories.dart';

const int kShareSyncRunsPageSize = 10;
const int kShareSyncRunItemsPageSize = 10;
const int kShareSyncMinPollIntervalSecs = 600;

/// Subscription list for `/share-sync`. Auto-disposed; initial load enters
/// AsyncLoading, manual refresh keeps the old snapshot until success. Mutations
/// are guarded per subscription id, update the visible list optimistically,
/// and propagate Core errors unchanged.
final shareSyncSubscriptionsProvider =
    AsyncNotifierProvider.autoDispose<
      ShareSyncSubscriptionsController,
      List<ShareSyncSubscription>
    >(
      ShareSyncSubscriptionsController.new,
      retry: (int retryCount, Object error) => null,
    );

class ShareSyncSubscriptionsController
    extends AsyncNotifier<List<ShareSyncSubscription>> {
  final Set<String> _busyIds = <String>{};
  bool _creating = false;
  int _listSeq = 0;
  int _mutationDepth = 0;
  bool _silentQueued = false;
  bool _silentInFlight = false;

  @override
  Future<List<ShareSyncSubscription>> build() {
    final ShareSyncRepository repository = ref.watch(
      shareSyncRepositoryProvider,
    );
    _busyIds.clear();
    _creating = false;
    _listSeq = 0;
    _mutationDepth = 0;
    _silentQueued = false;
    _silentInFlight = false;
    return repository.listSubscriptions();
  }

  /// Manual/pull refresh: keeps old state during the request; on error the
  /// previous snapshot stays and the error is rethrown.
  Future<void> refresh() async {
    if (!ref.mounted) return;
    _mutationDepth++;
    _silentQueued = false;
    final int seq = ++_listSeq;
    try {
      final List<ShareSyncSubscription> latest = await ref
          .read(shareSyncRepositoryProvider)
          .listSubscriptions();
      if (!ref.mounted || seq != _listSeq) return;
      state = AsyncData<List<ShareSyncSubscription>>(
        List<ShareSyncSubscription>.unmodifiable(latest),
      );
    } finally {
      _mutationDepth--;
      _drainSilentQueue();
    }
  }

  /// Event-driven silent refresh of the already-loaded subscription list.
  /// Mutations defer it; failures keep the previous snapshot.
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
      final List<ShareSyncSubscription> latest = await ref
          .read(shareSyncRepositoryProvider)
          .listSubscriptions();
      if (!ref.mounted || seq != _listSeq || _mutationDepth > 0) return;
      state = AsyncData<List<ShareSyncSubscription>>(
        List<ShareSyncSubscription>.unmodifiable(latest),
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

  /// Authoritative follow-up after a mutation; newer operations win.
  Future<void> _silentReload() async {
    final int seq = ++_listSeq;
    try {
      final List<ShareSyncSubscription> latest = await ref
          .read(shareSyncRepositoryProvider)
          .listSubscriptions();
      if (!ref.mounted || seq != _listSeq) return;
      state = AsyncData<List<ShareSyncSubscription>>(
        List<ShareSyncSubscription>.unmodifiable(latest),
      );
    } catch (_) {
      // Keep the optimistic/returned state if the follow-up list fails.
    }
  }

  void _beginAction() {
    _mutationDepth++;
    _silentQueued = false;
    ++_listSeq;
  }

  void _endAction() {
    _mutationDepth--;
    _drainSilentQueue();
  }

  void _replaceSubscription(ShareSyncSubscription updated) {
    final List<ShareSyncSubscription>? current = state.value;
    if (current == null) return;
    state = AsyncData<List<ShareSyncSubscription>>(
      List<ShareSyncSubscription>.unmodifiable(<ShareSyncSubscription>[
        for (final ShareSyncSubscription sub in current)
          if (sub.id == updated.id) updated else sub,
      ]),
    );
  }

  void _removeSubscription(String id) {
    final List<ShareSyncSubscription>? current = state.value;
    if (current == null) return;
    state = AsyncData<List<ShareSyncSubscription>>(
      List<ShareSyncSubscription>.unmodifiable(
        current.where((ShareSyncSubscription sub) => sub.id != id),
      ),
    );
  }

  ShareSyncSubscription? _currentById(String id) {
    for (final ShareSyncSubscription sub
        in state.value ?? const <ShareSyncSubscription>[]) {
      if (sub.id == id) return sub;
    }
    return null;
  }

  /// Enable/disable; returns Core's bool or null when already busy.
  Future<bool?> setEnabled(String id, bool enabled) async {
    if (_busyIds.contains(id)) return null;
    _busyIds.add(id);
    _beginAction();
    try {
      final bool actual = await ref
          .read(shareSyncRepositoryProvider)
          .setEnabled(id, enabled);
      if (!ref.mounted) return actual;
      final ShareSyncSubscription? current = _currentById(id);
      if (current != null) {
        _replaceSubscription(
          current.copyWith(enabled: actual, updatedAt: DateTime.now().toUtc()),
        );
      }
      _silentQueued = false;
      unawaited(_silentReload());
      return actual;
    } finally {
      _busyIds.remove(id);
      _endAction();
    }
  }

  /// Resume a link-invalid/failing subscription. On success clears local
  /// link-invalid flags (Core also triggers a fresh run).
  Future<ShareSyncResumeResult?> resume(String id) async {
    if (_busyIds.contains(id)) return null;
    _busyIds.add(id);
    _beginAction();
    try {
      final ShareSyncResumeResult result = await ref
          .read(shareSyncRepositoryProvider)
          .resume(id);
      if (!ref.mounted) return result;
      if (result.resumed) {
        final ShareSyncSubscription? current = _currentById(id);
        if (current != null) {
          _replaceSubscription(
            current.copyWith(
              linkInvalid: false,
              linkInvalidReason: null,
              consecutiveLinkFailures: 0,
              updatedAt: DateTime.now().toUtc(),
            ),
          );
        }
      }
      _silentQueued = false;
      unawaited(_silentReload());
      return result;
    } finally {
      _busyIds.remove(id);
      _endAction();
    }
  }

  /// Manual trigger; returns Core outcome or null when already busy.
  Future<ShareSyncTriggerResult?> trigger(String id) async {
    if (_busyIds.contains(id)) return null;
    _busyIds.add(id);
    _beginAction();
    try {
      final ShareSyncTriggerResult result = await ref
          .read(shareSyncRepositoryProvider)
          .trigger(id);
      if (ref.mounted) {
        _silentQueued = false;
        unawaited(_silentReload());
      }
      return result;
    } finally {
      _busyIds.remove(id);
      _endAction();
    }
  }

  /// Cancel the current scan of [id]. [runId] is the observed running run id
  /// (passed through unchanged; null lets Core return its missing-run-id error).
  Future<ShareSyncCancelResult?> cancelScan(String id, {String? runId}) async {
    if (_busyIds.contains(id)) return null;
    _busyIds.add(id);
    _beginAction();
    try {
      final ShareSyncCancelResult result = await ref
          .read(shareSyncRepositoryProvider)
          .cancelScan(id, runId: runId);
      if (ref.mounted) {
        _silentQueued = false;
        unawaited(_silentReload());
      }
      return result;
    } finally {
      _busyIds.remove(id);
      _endAction();
    }
  }

  /// Delete subscription + history (Core cascades); returns null when busy.
  Future<ShareSyncDeleteResult?> deleteSubscription(String id) async {
    if (_busyIds.contains(id)) return null;
    _busyIds.add(id);
    _beginAction();
    try {
      final ShareSyncDeleteResult result = await ref
          .read(shareSyncRepositoryProvider)
          .deleteSubscription(id);
      if (!ref.mounted) return result;
      _removeSubscription(id);
      _silentQueued = false;
      unawaited(_silentReload());
      return result;
    } finally {
      _busyIds.remove(id);
      _endAction();
    }
  }

  /// Create a subscription; returns the created model or null when creating.
  Future<ShareSyncSubscription?> createSubscription({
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
  }) async {
    if (_creating) return null;
    _creating = true;
    _beginAction();
    try {
      final ShareSyncSubscription created = await ref
          .read(shareSyncRepositoryProvider)
          .createSubscription(
            name: name,
            shareUrl: shareUrl,
            password: password,
            target: target,
              conflictStrategy: conflictStrategy,
              deleteMissing: deleteMissing,
              pollIntervalSecs: pollIntervalSecs,
              pollConfig: pollConfig,
              includePaths: includePaths,
              excludePatterns: excludePatterns,
              excludeRegexPatterns: excludeRegexPatterns,
              includePatterns: includePatterns,
              includeRegexPatterns: includeRegexPatterns,
              excludePaths: excludePaths,
            );
      if (!ref.mounted) return created;
      final List<ShareSyncSubscription>? current = state.value;
      if (current != null) {
        state = AsyncData<List<ShareSyncSubscription>>(
          List<ShareSyncSubscription>.unmodifiable(<ShareSyncSubscription>[
            ...current,
            created,
          ]),
        );
      }
      _silentQueued = false;
      unawaited(_silentReload());
      return created;
    } finally {
      _creating = false;
      _endAction();
    }
  }

  /// Patch mutable fields of an existing subscription. Returns Core's updated
  /// model, or `null` when this subscription already has an action in flight.
  /// The updated model replaces the list entry in place (keeping expansion and
  /// run/history providers keyed by the unchanged id); errors propagate with
  /// the previous list visible.
  Future<ShareSyncSubscription?> updateSubscription(
    String id,
    ShareSyncSubscriptionPatch patch,
  ) async {
    if (_busyIds.contains(id)) return null;
    _busyIds.add(id);
    _beginAction();
    try {
      final ShareSyncSubscription updated = await ref
          .read(shareSyncRepositoryProvider)
          .updateSubscription(id, patch);
      if (!ref.mounted) return updated;
      _replaceSubscription(updated);
      _silentQueued = false;
      unawaited(_silentReload());
      return updated;
    } finally {
      _busyIds.remove(id);
      _endAction();
    }
  }
}

/// Paginated run history for one expanded subscription. Core returns a plain
/// JSON array (no total); more pages are assumed while the fetched page length
/// equals pageSize, and an empty/short page ends [hasMore].
class ShareSyncRunsState {
  const ShareSyncRunsState({
    required this.runs,
    required this.page,
    required this.pageSize,
    required this.hasMore,
    this.loadingMore = false,
    this.loadMoreError,
  });

  final List<ShareSyncRun> runs;
  final int page;
  final int pageSize;
  final bool hasMore;
  final bool loadingMore;
  final Object? loadMoreError;

  ShareSyncRunsState copyWith({
    List<ShareSyncRun>? runs,
    int? page,
    int? pageSize,
    bool? hasMore,
    bool? loadingMore,
    Object? loadMoreError,
    bool clearLoadMoreError = false,
  }) {
    return ShareSyncRunsState(
      runs: runs ?? this.runs,
      page: page ?? this.page,
      pageSize: pageSize ?? this.pageSize,
      hasMore: hasMore ?? this.hasMore,
      loadingMore: loadingMore ?? this.loadingMore,
      loadMoreError: clearLoadMoreError
          ? null
          : loadMoreError ?? this.loadMoreError,
    );
  }
}

final shareSyncRunsProvider = AsyncNotifierProvider.autoDispose
    .family<ShareSyncRunsController, ShareSyncRunsState, String>(
      ShareSyncRunsController.new,
      retry: (int retryCount, Object error) => null,
    );

class ShareSyncRunsController extends AsyncNotifier<ShareSyncRunsState> {
  ShareSyncRunsController(this.subscriptionId);

  final String subscriptionId;
  int _seq = 0;
  int _mutationDepth = 0;
  bool _silentQueued = false;
  bool _silentInFlight = false;

  @override
  Future<ShareSyncRunsState> build() async {
    // Read (not watch) the repository: account switches invalidate the repo
    // while the old page still momentarily watches this family instance.
    // Watching would eagerly rebuild old run/subscription IDs against the new
    // account's repository before the page clears its expansions. The page
    // resets synchronously on account change, disposing old instances, and new
    // instances read the new repository.
    ref.read(shareSyncRepositoryProvider);
    _seq = 0;
    _mutationDepth = 0;
    _silentQueued = false;
    _silentInFlight = false;
    final List<ShareSyncRun> runs = await ref
        .read(shareSyncRepositoryProvider)
        .listRuns(subscriptionId, page: 1, pageSize: kShareSyncRunsPageSize);
    return _firstPageState(runs);
  }

  ShareSyncRunsState _firstPageState(List<ShareSyncRun> runs) {
    return ShareSyncRunsState(
      runs: List<ShareSyncRun>.unmodifiable(runs),
      page: 1,
      pageSize: kShareSyncRunsPageSize,
      hasMore: runs.length >= kShareSyncRunsPageSize,
    );
  }

  /// Manual/pull refresh: replaces with page 1; failures keep old state and
  /// propagate to the caller.
  Future<void> refresh() async {
    if (!ref.mounted) return;
    _mutationDepth++;
    _silentQueued = false;
    final int seq = ++_seq;
    try {
      final List<ShareSyncRun> runs = await ref
          .read(shareSyncRepositoryProvider)
          .listRuns(subscriptionId, page: 1, pageSize: kShareSyncRunsPageSize);
      if (!ref.mounted || seq != _seq) return;
      state = AsyncData<ShareSyncRunsState>(_firstPageState(runs));
    } finally {
      _mutationDepth--;
      _drainSilentQueue();
    }
  }

  /// Re-fetch every loaded page with the same page size, merge by run id and
  /// keep the loaded page count/hasMore consistent. Silent: no loading state,
  /// failures keep the old snapshot.
  Future<void> silentRefresh() async {
    if (!ref.mounted || state.value == null) return;
    if (_mutationDepth > 0 || _silentInFlight) {
      _silentQueued = true;
      return;
    }
    _silentInFlight = true;
    _silentQueued = false;
    final ShareSyncRunsState current = state.value!;
    final int loadedPages = current.page < 1 ? 1 : current.page;
    final int pageSize = current.pageSize < 1
        ? kShareSyncRunsPageSize
        : current.pageSize;
    final int seq = ++_seq;
    try {
      final List<ShareSyncRun> merged = <ShareSyncRun>[];
      final Set<String> seen = <String>{};
      int effectivePages = loadedPages;
      int lastPageLength = 0;
      for (int pageNumber = 1; pageNumber <= loadedPages; pageNumber++) {
        final List<ShareSyncRun> runs = await ref
            .read(shareSyncRepositoryProvider)
            .listRuns(subscriptionId, page: pageNumber, pageSize: pageSize);
        if (!ref.mounted || seq != _seq || _mutationDepth > 0) return;
        for (final ShareSyncRun run in runs) {
          if (seen.add(run.id)) merged.add(run);
        }
        lastPageLength = runs.length;
        if (runs.length < pageSize) {
          effectivePages = pageNumber;
          break;
        }
      }
      state = AsyncData<ShareSyncRunsState>(
        ShareSyncRunsState(
          runs: List<ShareSyncRun>.unmodifiable(merged),
          page: effectivePages,
          pageSize: pageSize,
          hasMore: lastPageLength >= pageSize,
        ),
      );
    } catch (_) {
      // Keep the last successful snapshot.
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

  /// Fetch page+1 and append deduplicated runs. On failure existing runs stay
  /// visible and [ShareSyncRunsState.loadMoreError] carries the error.
  Future<void> loadMore() async {
    final ShareSyncRunsState? current = state.value;
    if (current == null || current.loadingMore || !current.hasMore) return;
    if (_silentInFlight) _silentQueued = true;
    _mutationDepth++;
    state = AsyncData<ShareSyncRunsState>(
      current.copyWith(loadingMore: true, clearLoadMoreError: true),
    );
    final int seq = ++_seq;
    try {
      final List<ShareSyncRun> next = await ref
          .read(shareSyncRepositoryProvider)
          .listRuns(
            subscriptionId,
            page: current.page + 1,
            pageSize: current.pageSize,
          );
      if (!ref.mounted || seq != _seq) return;
      final Set<String> seen = <String>{
        for (final ShareSyncRun run in current.runs) run.id,
      };
      final List<ShareSyncRun> merged = <ShareSyncRun>[
        ...current.runs,
        for (final ShareSyncRun run in next)
          if (seen.add(run.id)) run,
      ];
      state = AsyncData<ShareSyncRunsState>(
        current.copyWith(
          runs: List<ShareSyncRun>.unmodifiable(merged),
          page: current.page + 1,
          hasMore: next.length >= current.pageSize,
          loadingMore: false,
          clearLoadMoreError: true,
        ),
      );
    } catch (error) {
      if (!ref.mounted || seq != _seq) return;
      state = AsyncData<ShareSyncRunsState>(
        current.copyWith(loadingMore: false, loadMoreError: error),
      );
    } finally {
      _mutationDepth--;
      _drainSilentQueue();
    }
  }
}

/// Run detail with accumulated items. Initial `getRun` gives run + first page +
/// item total + facets; subsequent pages use `listRunItems` with the same page
/// size and merge by item id.
class ShareSyncRunDetailState {
  const ShareSyncRunDetailState({
    required this.run,
    required this.items,
    required this.total,
    required this.page,
    required this.pageSize,
    required this.facets,
    this.loadingMore = false,
    this.loadMoreError,
  });

  final ShareSyncRun run;
  final List<ShareSyncRunItem> items;
  final int total;
  final int page;
  final int pageSize;
  final ShareSyncRunFacets facets;
  final bool loadingMore;
  final Object? loadMoreError;

  bool get hasMore => items.length < total;

  ShareSyncRunDetailState copyWith({
    ShareSyncRun? run,
    List<ShareSyncRunItem>? items,
    int? total,
    int? page,
    int? pageSize,
    ShareSyncRunFacets? facets,
    bool? loadingMore,
    Object? loadMoreError,
    bool clearLoadMoreError = false,
  }) {
    return ShareSyncRunDetailState(
      run: run ?? this.run,
      items: items ?? this.items,
      total: total ?? this.total,
      page: page ?? this.page,
      pageSize: pageSize ?? this.pageSize,
      facets: facets ?? this.facets,
      loadingMore: loadingMore ?? this.loadingMore,
      loadMoreError: clearLoadMoreError
          ? null
          : loadMoreError ?? this.loadMoreError,
    );
  }
}

final shareSyncRunDetailProvider = AsyncNotifierProvider.autoDispose
    .family<ShareSyncRunDetailController, ShareSyncRunDetailState, String>(
      ShareSyncRunDetailController.new,
      retry: (int retryCount, Object error) => null,
    );

class ShareSyncRunDetailController
    extends AsyncNotifier<ShareSyncRunDetailState> {
  ShareSyncRunDetailController(this.runId);

  final String runId;
  int _seq = 0;
  int _mutationDepth = 0;
  bool _silentQueued = false;
  bool _silentInFlight = false;

  @override
  Future<ShareSyncRunDetailState> build() async {
    ref.read(shareSyncRepositoryProvider);
    _seq = 0;
    _mutationDepth = 0;
    _silentQueued = false;
    _silentInFlight = false;
    final ShareSyncRunDetail detail = await ref
        .read(shareSyncRepositoryProvider)
        .getRun(runId, page: 1, pageSize: kShareSyncRunItemsPageSize);
    return _firstPageState(detail);
  }

  ShareSyncRunDetailState _firstPageState(ShareSyncRunDetail detail) {
    return ShareSyncRunDetailState(
      run: detail.run,
      items: List<ShareSyncRunItem>.unmodifiable(detail.items),
      total: detail.itemTotalCount < detail.items.length
          ? detail.items.length
          : detail.itemTotalCount,
      page: detail.itemPage < 1 ? 1 : detail.itemPage,
      pageSize: detail.itemPageSize < 1
          ? kShareSyncRunItemsPageSize
          : detail.itemPageSize,
      facets: detail.facets,
    );
  }

  /// Manual reload of page 1; errors propagate keeping previous state.
  Future<void> refresh() async {
    if (!ref.mounted) return;
    _mutationDepth++;
    _silentQueued = false;
    final int seq = ++_seq;
    try {
      final ShareSyncRunDetail detail = await ref
          .read(shareSyncRepositoryProvider)
          .getRun(runId, page: 1, pageSize: kShareSyncRunItemsPageSize);
      if (!ref.mounted || seq != _seq) return;
      state = AsyncData<ShareSyncRunDetailState>(_firstPageState(detail));
    } finally {
      _mutationDepth--;
      _drainSilentQueue();
    }
  }

  /// Silent refresh of the open run: reloads the run + page 1 through getRun,
  /// then re-fetches every additionally loaded items page with the same page
  /// size, merging by item id and preserving the loaded page span/total/facets.
  /// User operations & load-more always win via the sequence guard; failures
  /// keep the whole previous snapshot.
  Future<void> silentRefresh() async {
    if (!ref.mounted || state.value == null) return;
    if (_mutationDepth > 0 || _silentInFlight) {
      _silentQueued = true;
      return;
    }
    _silentInFlight = true;
    _silentQueued = false;
    final ShareSyncRunDetailState current = state.value!;
    final int loadedPages = current.page < 1 ? 1 : current.page;
    final int pageSize = current.pageSize < 1
        ? kShareSyncRunItemsPageSize
        : current.pageSize;
    final int seq = ++_seq;
    try {
      final ShareSyncRunDetail detail = await ref
          .read(shareSyncRepositoryProvider)
          .getRun(runId, page: 1, pageSize: pageSize);
      if (!ref.mounted || seq != _seq || _mutationDepth > 0) return;
      final List<ShareSyncRunItem> merged = <ShareSyncRunItem>[];
      final Set<int> seen = <int>{};
      for (final ShareSyncRunItem item in detail.items) {
        if (seen.add(item.id)) merged.add(item);
      }
      int total = detail.itemTotalCount < merged.length
          ? merged.length
          : detail.itemTotalCount;
      ShareSyncRunFacets facets = detail.facets;
      int effectivePages = 1;
      for (int pageNumber = 2; pageNumber <= loadedPages; pageNumber++) {
        if (merged.length >= total) break;
        final ShareSyncRunItemsPage page = await ref
            .read(shareSyncRepositoryProvider)
            .listRunItems(runId, page: pageNumber, pageSize: pageSize);
        if (!ref.mounted || seq != _seq || _mutationDepth > 0) return;
        effectivePages = pageNumber;
        for (final ShareSyncRunItem item in page.items) {
          if (seen.add(item.id)) merged.add(item);
        }
        if (page.total > total) total = page.total;
        if (!page.facets.isEmpty) facets = page.facets;
      }
      if (merged.length > total) total = merged.length;
      state = AsyncData<ShareSyncRunDetailState>(
        ShareSyncRunDetailState(
          run: detail.run,
          items: List<ShareSyncRunItem>.unmodifiable(merged),
          total: total,
          page: effectivePages,
          pageSize: pageSize,
          facets: facets,
        ),
      );
    } catch (_) {
      // Keep the last successful snapshot.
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

  Future<void> loadMore() async {
    final ShareSyncRunDetailState? current = state.value;
    if (current == null || current.loadingMore || !current.hasMore) return;
    if (_silentInFlight) _silentQueued = true;
    _mutationDepth++;
    state = AsyncData<ShareSyncRunDetailState>(
      current.copyWith(loadingMore: true, clearLoadMoreError: true),
    );
    final int seq = ++_seq;
    try {
      final ShareSyncRunItemsPage page = await ref
          .read(shareSyncRepositoryProvider)
          .listRunItems(
            runId,
            page: current.page + 1,
            pageSize: current.pageSize,
          );
      if (!ref.mounted || seq != _seq) return;
      final Set<int> seen = <int>{
        for (final ShareSyncRunItem item in current.items) item.id,
      };
      final List<ShareSyncRunItem> merged = <ShareSyncRunItem>[
        ...current.items,
        for (final ShareSyncRunItem item in page.items)
          if (seen.add(item.id)) item,
      ];
      final int total = page.total > merged.length ? page.total : merged.length;
      state = AsyncData<ShareSyncRunDetailState>(
        current.copyWith(
          items: List<ShareSyncRunItem>.unmodifiable(merged),
          total: total,
          page: current.page + 1,
          facets: page.facets.isEmpty ? current.facets : page.facets,
          loadingMore: false,
          clearLoadMoreError: true,
        ),
      );
    } catch (error) {
      if (!ref.mounted || seq != _seq) return;
      state = AsyncData<ShareSyncRunDetailState>(
        current.copyWith(loadingMore: false, loadMoreError: error),
      );
    } finally {
      _mutationDepth--;
      _drainSilentQueue();
    }
  }
}

/// Active subtasks for one expanded subscription. Loaded independently so a
/// subtask failure never blocks run history rendering.
final shareSyncSubtasksProvider = AsyncNotifierProvider.autoDispose
    .family<ShareSyncSubtasksController, List<ShareSyncSubtask>, String>(
      ShareSyncSubtasksController.new,
      retry: (int retryCount, Object error) => null,
    );

class ShareSyncSubtasksController
    extends AsyncNotifier<List<ShareSyncSubtask>> {
  ShareSyncSubtasksController(this.subscriptionId);

  final String subscriptionId;
  int _seq = 0;

  @override
  Future<List<ShareSyncSubtask>> build() {
    _seq = 0;
    final ShareSyncRepository repository = ref.read(
      shareSyncRepositoryProvider,
    );
    return repository.listSubtasks(subscriptionId);
  }

  Future<void> refresh() async {
    final int seq = ++_seq;
    final List<ShareSyncSubtask> next = await ref
        .read(shareSyncRepositoryProvider)
        .listSubtasks(subscriptionId);
    if (!ref.mounted || seq != _seq) return;
    state = AsyncData<List<ShareSyncSubtask>>(
      List<ShareSyncSubtask>.unmodifiable(next),
    );
  }

  /// Event-driven silent refresh of the loaded active subtasks.
  Future<void> silentRefresh() async {
    if (!ref.mounted || state.value == null) return;
    final int seq = ++_seq;
    try {
      final List<ShareSyncSubtask> next = await ref
          .read(shareSyncRepositoryProvider)
          .listSubtasks(subscriptionId);
      if (!ref.mounted || seq != _seq) return;
      state = AsyncData<List<ShareSyncSubtask>>(
        List<ShareSyncSubtask>.unmodifiable(next),
      );
    } catch (_) {
      // Keep the previous snapshot.
    }
  }
}
