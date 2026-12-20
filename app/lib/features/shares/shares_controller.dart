import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models.dart';
import '../../data/providers.dart';
import '../../data/repositories.dart';

/// State for the Shares page: items loaded so far (pages appended in order),
/// the last loaded page, and Core's pagination markers.
final sharesProvider =
    AsyncNotifierProvider.autoDispose<SharesController, SharePage>(
      SharesController.new,
      retry: (int retryCount, Object error) => null,
    );

/// Coordinates the issued-shares list.
///
/// * Initial load/refresh fetch page 1.
/// * [loadMore] fetches `nextPage`, appends with shareId de-duplication, and
///   leaves existing items untouched on failure (the error propagates so the
///   page can show a SnackBar).
/// * [cancelShare] returns the backend `success` flag; on success it removes
///   the record immediately and best-effort reloads page 1 (so a now-empty
///   page falls back to the empty state / refreshes the new first page).
/// * [modifyExpire] returns per-share results (partial failures included),
///   applies successful expiry values locally, then best-effort reloads page 1.
/// * [detail] is a side-effect-free on-demand lookup for copy actions.
///
/// Repository exceptions propagate unchanged and never mutate the current
/// list. Request sequence numbers discard stale list responses; account
/// changes invalidate both the repository and this controller via
/// `AuthController`.
class SharesController extends AsyncNotifier<SharePage> {
  int _requestSeq = 0;
  int _mutationCount = 0;
  bool _loadingMore = false;

  @override
  Future<SharePage> build() async {
    final ShareRepository repository = ref.watch(shareRepositoryProvider);
    _loadingMore = false;
    _mutationCount = 0;
    final int seq = ++_requestSeq;
    final SharePage first = await repository.list(page: 1);
    // The initial state is whatever page 1 returns; sequence is only used for
    // later silent/mutation requests.
    if (seq != _requestSeq) return _normalize(first);
    return _normalize(first);
  }

  SharePage _normalize(SharePage page) {
    final List<ShareRecord> unique = <ShareRecord>[];
    final Set<String> seen = <String>{};
    for (final ShareRecord record in page.items) {
      if (seen.add(record.shareId)) unique.add(record);
    }
    return SharePage(
      items: List<ShareRecord>.unmodifiable(unique),
      page: page.page > 0 ? page.page : 1,
      hasMore: page.hasMore,
      nextPage: page.nextPage < 0 ? 0 : page.nextPage,
    );
  }

  /// Manual/button/pull-to-refresh: reloads page 1 (resets pagination).
  ///
  /// On failure the exception propagates and the previous state is kept so
  /// the page can show a SnackBar without losing visible records.
  Future<void> refresh() async {
    final ShareRepository repository = ref.read(shareRepositoryProvider);
    final int seq = ++_requestSeq;
    final SharePage first = await repository.list(page: 1);
    if (!ref.mounted || seq != _requestSeq) return;
    state = AsyncData<SharePage>(_normalize(first));
  }

  /// Loads the next page (when `hasMore && nextPage > 0`) and appends it.
  Future<void> loadMore() async {
    if (_loadingMore || _mutationCount > 0) return;
    final SharePage? current = state.value;
    if (current == null || !current.canLoadMore) return;
    final ShareRepository repository = ref.read(shareRepositoryProvider);
    final int seq = ++_requestSeq;
    _loadingMore = true;
    try {
      final SharePage next = await repository.list(page: current.nextPage);
      if (!ref.mounted || seq != _requestSeq) return;
      final SharePage? latest = state.value;
      if (latest == null) return;
      final List<ShareRecord> merged = <ShareRecord>[];
      final Set<String> seen = <String>{};
      for (final ShareRecord record in <ShareRecord>[
        ...latest.items,
        ...next.items,
      ]) {
        if (seen.add(record.shareId)) merged.add(record);
      }
      state = AsyncData<SharePage>(
        SharePage(
          items: List<ShareRecord>.unmodifiable(merged),
          page: next.page > 0 ? next.page : latest.nextPage,
          hasMore: next.hasMore,
          nextPage: next.nextPage < 0 ? 0 : next.nextPage,
        ),
      );
    } finally {
      _loadingMore = false;
    }
  }

  /// Best-effort reset to page 1 after a mutation. Never throws and never
  /// wipes the optimistic/local state if the reload fails.
  Future<void> _reloadFirstPageBestEffort() async {
    final ShareRepository repository = ref.read(shareRepositoryProvider);
    final int seq = ++_requestSeq;
    try {
      final SharePage first = await repository.list(page: 1);
      if (!ref.mounted || seq != _requestSeq) return;
      state = AsyncData<SharePage>(_normalize(first));
    } catch (_) {
      // Keep whatever state we already have (removal/patched expiry); a later
      // manual refresh will reconcile with the server.
    }
  }

  /// Cancels one share. Returns false when the backend flag is false; throws
  /// CoreException/other errors unchanged (state/list preserved).
  Future<bool> cancelShare(String shareId) async {
    final ShareRepository repository = ref.read(shareRepositoryProvider);
    _mutationCount++;
    try {
      final bool ok = await repository.cancel(shareIds: <String>[shareId]);
      if (!ref.mounted) return ok;
      if (!ok) return false;
      final SharePage? current = state.value;
      if (current != null) {
        final List<ShareRecord> remaining = current.items
            .where((ShareRecord record) => record.shareId != shareId)
            .toList(growable: false);
        state = AsyncData<SharePage>(
          remaining.isEmpty
              ? const SharePage(
                  items: <ShareRecord>[],
                  page: 1,
                  hasMore: false,
                  nextPage: 0,
                )
              : SharePage(
                  items: List<ShareRecord>.unmodifiable(remaining),
                  page: current.page,
                  hasMore: current.hasMore,
                  nextPage: current.nextPage,
                ),
        );
      }
      await _reloadFirstPageBestEffort();
      return true;
    } finally {
      _mutationCount--;
    }
  }

  /// Modifies expiry for one or more shares. Partial failures are returned,
  /// not thrown; successful items are patched locally and page 1 is reloaded
  /// best-effort. Throws (keeping state) on transport/business exceptions.
  Future<ShareExpireResult> modifyExpire({
    required List<String> shareIds,
    required int days,
  }) async {
    final ShareRepository repository = ref.read(shareRepositoryProvider);
    _mutationCount++;
    try {
      final ShareExpireResult result = await repository.modifyExpire(
        shareIds: shareIds,
        days: days,
      );
      if (!ref.mounted) return result;
      final SharePage? current = state.value;
      if (current != null) {
        final Map<String, ShareExpireItemResult> byId =
            <String, ShareExpireItemResult>{
              for (final ShareExpireItemResult item in result.results)
                item.shareId: item,
            };
        final List<ShareRecord> patched = <ShareRecord>[];
        bool changed = false;
        for (final ShareRecord record in current.items) {
          final ShareExpireItemResult? item = byId[record.shareId];
          if (item == null || !item.success) {
            patched.add(record);
            continue;
          }
          final int newType = item.expiredType ?? record.expiredType;
          final int newTime =
              item.expiredTimeSeconds ?? record.expiredTimeSeconds;
          if (newType != record.expiredType ||
              newTime != record.expiredTimeSeconds) {
            changed = true;
            patched.add(
              record.copyWith(
                expiredType: newType,
                expiredTimeSeconds: newTime,
              ),
            );
          } else {
            patched.add(record);
          }
        }
        if (changed) {
          state = AsyncData<SharePage>(
            SharePage(
              items: List<ShareRecord>.unmodifiable(patched),
              page: current.page,
              hasMore: current.hasMore,
              nextPage: current.nextPage,
            ),
          );
        }
      }
      await _reloadFirstPageBestEffort();
      return result;
    } finally {
      _mutationCount--;
    }
  }

  /// On-demand passcode/short-URL lookup used by the copy-with-passcode action.
  Future<ShareDetail> detail(String shareId) {
    return ref.read(shareRepositoryProvider).detail(shareId: shareId);
  }
}
