import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models.dart';
import '../../data/providers.dart';
import '../../data/remote_paths.dart';
import '../../data/repositories.dart';

enum FilesLoadStatus { loading, ready, error }

/// Immutable UI state of the Files page: current location (folder or search),
/// listing status, entries and the selection.
@immutable
class FilesState {
  const FilesState({
    required this.folderId,
    required this.status,
    this.folderFsId = 0,
    this.breadcrumbs = const <FolderCrumb>[],
    this.entries = const <FileEntry>[],
    this.query = '',
    this.errorCode,
    this.errorMessage,
    this.selectedIds = const <String>{},
    this.page = 1,
    this.total = 0,
    this.hasMore = false,
    this.loadingMore = false,
    this.loadMoreErrorCode,
    this.loadMoreErrorMessage,
  });

  factory FilesState.initial() => const FilesState(
    folderId: FilesRepository.rootFolderId,
    status: FilesLoadStatus.loading,
  );

  final String folderId;
  final int folderFsId;
  final FilesLoadStatus status;
  final List<FolderCrumb> breadcrumbs;
  final List<FileEntry> entries;

  /// Active search query; empty while browsing a folder.
  final String query;
  final String? errorCode;
  final String? errorMessage;
  final Set<String> selectedIds;

  /// 1-based page number currently displayed (folder listing or search).
  final int page;

  /// Total entries reported by Core for the current folder listing. Zero for
  /// search (Core's FileSearchDto has no total) and while initial state.
  final int total;

  /// Whether the current view may have another page to load.
  final bool hasMore;
  final bool loadingMore;
  final String? loadMoreErrorCode;
  final String? loadMoreErrorMessage;

  bool get isLoading => status == FilesLoadStatus.loading;
  bool get isReady => status == FilesLoadStatus.ready;
  bool get hasError => status == FilesLoadStatus.error;
  bool get isSearching => query.isNotEmpty;
  bool get hasLoadMoreError => loadMoreErrorMessage != null;

  List<FileEntry> get selectedEntries => entries
      .where((FileEntry entry) => selectedIds.contains(entry.id))
      .toList(growable: false);

  FilesState copyWith({
    String? folderId,
    int? folderFsId,
    FilesLoadStatus? status,
    List<FolderCrumb>? breadcrumbs,
    List<FileEntry>? entries,
    String? query,
    String? errorCode,
    String? errorMessage,
    bool clearError = false,
    Set<String>? selectedIds,
    int? page,
    int? total,
    bool? hasMore,
    bool? loadingMore,
    String? loadMoreErrorCode,
    String? loadMoreErrorMessage,
    bool clearLoadMoreError = false,
  }) {
    return FilesState(
      folderId: folderId ?? this.folderId,
      folderFsId: folderFsId ?? this.folderFsId,
      status: status ?? this.status,
      breadcrumbs: breadcrumbs ?? this.breadcrumbs,
      entries: entries ?? this.entries,
      query: query ?? this.query,
      errorCode: clearError ? null : (errorCode ?? this.errorCode),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      selectedIds: selectedIds ?? this.selectedIds,
      page: page ?? this.page,
      total: total ?? this.total,
      hasMore: hasMore ?? this.hasMore,
      loadingMore: loadingMore ?? this.loadingMore,
      loadMoreErrorCode: clearLoadMoreError
          ? null
          : (loadMoreErrorCode ?? this.loadMoreErrorCode),
      loadMoreErrorMessage: clearLoadMoreError
          ? null
          : (loadMoreErrorMessage ?? this.loadMoreErrorMessage),
    );
  }
}

final filesControllerProvider = NotifierProvider<FilesController, FilesState>(
  FilesController.new,
);

/// Coordinates the Files page. All I/O goes through [FilesRepository]; the
/// controller only holds rebuildable view state and guards against stale
/// responses with a monotonically increasing request id.
class FilesController extends Notifier<FilesState> {
  int _requestId = 0;
  bool _cloudOperationBusy = false;

  bool get cloudOperationBusy => _cloudOperationBusy;
  bool get supportsCloudFileOperations =>
      _repository is CloudFileOperationsRepository;

  @override
  FilesState build() {
    // Rebuild + reload whenever the repository changes (e.g. demo scenario).
    ref.watch(filesRepositoryProvider);
    ref.onDispose(() => _requestId++);
    final int requestId = ++_requestId;
    final FilesState initial = FilesState.initial();
    Future<void>.microtask(
      () => _loadDirectory(requestId, FilesRepository.rootFolderId),
    );
    return initial;
  }

  FilesRepository get _repository => ref.read(filesRepositoryProvider);

  Future<DirectoryListing> _fetchDirectoryPage(
    String folderId, {
    required int page,
  }) {
    final FilesRepository repository = _repository;
    if (repository is PagedFilesRepository) {
      final PagedFilesRepository paged = repository as PagedFilesRepository;
      return paged.listDirectoryPage(
        folderId,
        page: page,
        pageSize: kFilesPageSize,
      );
    }
    return repository.listDirectory(folderId);
  }

  Future<FileSearchPage> _fetchSearchPage(
    String query, {
    required int page,
  }) async {
    final FilesRepository repository = _repository;
    if (repository is PagedFilesRepository) {
      final PagedFilesRepository paged = repository as PagedFilesRepository;
      return paged.searchPage(query, page: page, num: kFilesPageSize);
    }
    final List<FileEntry> entries = await repository.search(query);
    return FileSearchPage(entries: entries, hasMore: false, page: 1);
  }

  FilesState _resetPagination(FilesState next) {
    return next.copyWith(
      page: 1,
      total: 0,
      hasMore: false,
      loadingMore: false,
      clearLoadMoreError: true,
    );
  }

  // ---------------------------------------------------------------------------
  // Loading
  // ---------------------------------------------------------------------------

  Future<void> _loadDirectory(
    int requestId,
    String folderId, {
    Set<String> keepSelectionIds = const <String>{},
  }) async {
    try {
      final DirectoryListing listing = await _fetchDirectoryPage(
        folderId,
        page: 1,
      );
      if (!ref.mounted || requestId != _requestId) return;
      final Set<String> loadedIds = listing.entries
          .map((FileEntry entry) => entry.id)
          .toSet();
      state = FilesState(
        folderId: listing.folderId,
        folderFsId: listing.fsId,
        status: FilesLoadStatus.ready,
        breadcrumbs: listing.breadcrumbs,
        entries: listing.entries,
        page: listing.page < 1 ? 1 : listing.page,
        total: listing.total,
        hasMore: listing.hasMore,
        selectedIds: keepSelectionIds.where(loadedIds.contains).toSet(),
      );
    } catch (error) {
      if (!ref.mounted || requestId != _requestId) return;
      state = _resetPagination(
        state.copyWith(
          folderId: folderId,
          status: FilesLoadStatus.error,
          entries: const <FileEntry>[],
          selectedIds: const <String>{},
          query: '',
          errorCode: _errorCode(error),
          errorMessage: _errorMessage(error),
        ),
      );
    }
  }

  Future<void> _search(
    int requestId,
    String query, {
    Set<String> keepSelectionIds = const <String>{},
  }) async {
    try {
      final FileSearchPage results = await _fetchSearchPage(query, page: 1);
      if (!ref.mounted || requestId != _requestId) return;
      final Set<String> loadedIds = results.entries
          .map((FileEntry entry) => entry.id)
          .toSet();
      state = state.copyWith(
        status: FilesLoadStatus.ready,
        entries: results.entries,
        selectedIds: keepSelectionIds.where(loadedIds.contains).toSet(),
        clearError: true,
        page: results.page < 1 ? 1 : results.page,
        total: 0,
        hasMore: results.hasMore,
        loadingMore: false,
        clearLoadMoreError: true,
      );
    } catch (error) {
      if (!ref.mounted || requestId != _requestId) return;
      state = _resetPagination(
        state.copyWith(
          status: FilesLoadStatus.error,
          entries: const <FileEntry>[],
          selectedIds: const <String>{},
          errorCode: _errorCode(error),
          errorMessage: _errorMessage(error),
        ),
      );
    }
  }

  /// Loads the next page of the current folder listing or search.
  ///
  /// No-op unless the view is ready, has more pages and no page request is in
  /// flight. The request captures the current generation ([_requestId]); any
  /// navigation, search change, refresh, provider rebuild or account switch
  /// increments it, so a stale response/error is discarded. Failures keep the
  /// already-loaded entries/selection and expose the Core message for retry
  /// (calling [loadMore] again).
  Future<void> loadMore() async {
    if (state.status != FilesLoadStatus.ready ||
        !state.hasMore ||
        state.loadingMore) {
      return;
    }
    final int requestId = _requestId;
    final bool searching = state.isSearching;
    final String query = state.query;
    final String folderId = state.folderId;
    final int nextPage = (state.page < 1 ? 1 : state.page) + 1;
    state = state.copyWith(loadingMore: true, clearLoadMoreError: true);
    try {
      if (searching) {
        final FileSearchPage next = await _fetchSearchPage(
          query,
          page: nextPage,
        );
        if (!_isCurrentLoadMore(requestId, query, folderId)) return;
        final List<FileEntry> combined = _appendUnique(
          state.entries,
          next.entries,
        );
        state = state.copyWith(
          entries: combined,
          page: next.page < 1 ? nextPage : next.page,
          hasMore: next.hasMore,
          loadingMore: false,
          clearLoadMoreError: true,
        );
      } else {
        final DirectoryListing next = await _fetchDirectoryPage(
          folderId,
          page: nextPage,
        );
        if (!_isCurrentLoadMore(requestId, query, folderId)) return;
        final List<FileEntry> combined = _appendUnique(
          state.entries,
          next.entries,
        );
        final int total = next.total < combined.length
            ? combined.length
            : next.total;
        state = state.copyWith(
          entries: combined,
          page: next.page < 1 ? nextPage : next.page,
          total: total,
          hasMore: next.hasMore,
          loadingMore: false,
          clearLoadMoreError: true,
        );
      }
    } catch (error) {
      if (!_isCurrentLoadMore(requestId, query, folderId)) return;
      state = state.copyWith(
        loadingMore: false,
        loadMoreErrorCode: _errorCode(error),
        loadMoreErrorMessage: _errorMessage(error),
      );
    }
  }

  bool _isCurrentLoadMore(int requestId, String query, String folderId) {
    return ref.mounted &&
        requestId == _requestId &&
        state.isReady &&
        state.query == query &&
        state.folderId == folderId;
  }

  List<FileEntry> _appendUnique(
    List<FileEntry> existing,
    List<FileEntry> incoming,
  ) {
    final Set<String> seen = existing.map((FileEntry e) => e.id).toSet();
    final List<FileEntry> merged = List<FileEntry>.of(existing);
    for (final FileEntry entry in incoming) {
      if (seen.add(entry.id)) merged.add(entry);
    }
    return List<FileEntry>.unmodifiable(merged);
  }

  /// Reloads the current view (folder listing or active search).
  void refresh({Set<String> keepSelectionIds = const <String>{}}) {
    final int requestId = ++_requestId;
    final bool searching = state.isSearching;
    final String query = state.query;
    final String folderId = state.folderId;
    state = _resetPagination(
      state.copyWith(
        status: FilesLoadStatus.loading,
        entries: const <FileEntry>[],
        selectedIds: keepSelectionIds,
        clearError: true,
      ),
    );
    Future<void>.microtask(() {
      if (searching) {
        return _search(requestId, query, keepSelectionIds: keepSelectionIds);
      }
      return _loadDirectory(
        requestId,
        folderId,
        keepSelectionIds: keepSelectionIds,
      );
    });
  }

  void openFolder(String folderId) {
    if (!state.isSearching && state.folderId == folderId && state.isReady) {
      return;
    }
    final int requestId = ++_requestId;
    state = _resetPagination(
      state.copyWith(
        folderId: folderId,
        status: FilesLoadStatus.loading,
        entries: const <FileEntry>[],
        selectedIds: const <String>{},
        query: '',
        clearError: true,
      ),
    );
    Future<void>.microtask(() => _loadDirectory(requestId, folderId));
  }

  /// Applies a search query. An empty/whitespace query exits search mode and
  /// returns to the current folder.
  void setQuery(String raw) {
    final String query = raw.trim();
    if (query.isEmpty) {
      clearSearch();
      return;
    }
    if (query == state.query && state.isReady) return;
    final int requestId = ++_requestId;
    state = _resetPagination(
      state.copyWith(
        query: query,
        status: FilesLoadStatus.loading,
        entries: const <FileEntry>[],
        selectedIds: const <String>{},
        clearError: true,
      ),
    );
    Future<void>.microtask(() => _search(requestId, query));
  }

  void clearSearch() {
    if (!state.isSearching && state.isReady) return;
    final int requestId = ++_requestId;
    final String folderId = state.folderId;
    state = _resetPagination(
      state.copyWith(
        query: '',
        status: FilesLoadStatus.loading,
        entries: const <FileEntry>[],
        selectedIds: const <String>{},
        clearError: true,
      ),
    );
    Future<void>.microtask(() => _loadDirectory(requestId, folderId));
  }

  // ---------------------------------------------------------------------------
  // Selection
  // ---------------------------------------------------------------------------

  void selectOnly(String id) {
    if (state.selectedIds.length == 1 && state.selectedIds.contains(id)) return;
    state = state.copyWith(selectedIds: <String>{id});
  }

  void toggleSelection(String id) {
    final Set<String> next = <String>{...state.selectedIds};
    if (!next.add(id)) next.remove(id);
    state = state.copyWith(selectedIds: next);
  }

  void selectRange(int fromIndex, int toIndex) {
    final List<FileEntry> entries = state.entries;
    if (entries.isEmpty) return;
    final int lastIndex = entries.length - 1;
    final int start = math.min(
      math.max(math.min(fromIndex, toIndex), 0),
      lastIndex,
    );
    final int end = math.max(
      math.min(math.max(fromIndex, toIndex), lastIndex),
      0,
    );
    state = state.copyWith(
      selectedIds: entries
          .sublist(start, end + 1)
          .map((FileEntry entry) => entry.id)
          .toSet(),
    );
  }

  void clearSelection() {
    if (state.selectedIds.isEmpty) return;
    state = state.copyWith(selectedIds: const <String>{});
  }

  // ---------------------------------------------------------------------------
  // Mutations (delegated to the repository, then the current view is reloaded)
  // ---------------------------------------------------------------------------

  Future<void> rename(String fileId, String newName) async {
    await _repository.rename(fileId, newName);
    if (!ref.mounted) return;
    refresh();
  }

  Future<void> deleteEntries(List<String> ids) async {
    if (ids.isEmpty) return;
    await _repository.delete(ids);
    if (!ref.mounted) return;
    refresh();
  }

  Future<void> deleteSelected() =>
      deleteEntries(state.selectedIds.toList(growable: false));

  // ---------------------------------------------------------------------------
  // Cloud-internal copy / move (requires CloudFileOperationsRepository)
  // ---------------------------------------------------------------------------

  Future<CloudFileOperationResult> copyEntries(
    List<String> ids, {
    required String destPath,
    required CloudFileConflictPolicy policy,
  }) {
    return _cloudOperation(
      CloudFileOperationKind.copy,
      ids,
      destPath: destPath,
      policy: policy,
    );
  }

  Future<CloudFileOperationResult> moveEntries(
    List<String> ids, {
    required String destPath,
    required CloudFileConflictPolicy policy,
  }) {
    return _cloudOperation(
      CloudFileOperationKind.move,
      ids,
      destPath: destPath,
      policy: policy,
    );
  }

  Future<CloudFileOperationResult> _cloudOperation(
    CloudFileOperationKind kind,
    List<String> ids, {
    required String destPath,
    required CloudFileConflictPolicy policy,
  }) async {
    final FilesRepository repository = _repository;
    if (repository is! CloudFileOperationsRepository) {
      throw const CoreException(
        code: 'unsupported_operation',
        message: '当前文件仓库不支持复制或移动操作',
        retryable: false,
      );
    }
    if (_cloudOperationBusy) {
      throw const CoreException(
        code: 'operation_busy',
        message: '正在处理其他复制或移动操作，请稍候再试',
        retryable: false,
      );
    }
    final CloudFileOperationsRepository operations =
        repository as CloudFileOperationsRepository;
    final List<String> requested = List<String>.unmodifiable(ids);
    final Map<String, String> idByPath = <String, String>{
      for (final FileEntry entry in state.entries)
        normalizeRemotePath(entry.path): entry.id,
    };
    _cloudOperationBusy = true;
    try {
      final CloudFileOperationResult result = kind == CloudFileOperationKind.copy
          ? await operations.copyFiles(
              requested,
              destPath: destPath,
              policy: policy,
            )
          : await operations.moveFiles(
              requested,
              destPath: destPath,
              policy: policy,
            );
      if (!ref.mounted) return result;
      if (result.succeeded > 0) {
        // Keep only failed source ids selected after reload. All-conflict skip
        // (succeeded == 0) does not refresh or clear the selection at all.
        final Set<String> retainIds = <String>{};
        for (final CloudFileFailedItem failed in result.failedItems) {
          final String? id = idByPath[normalizeRemotePath(failed.from)];
          if (id != null && requested.contains(id)) retainIds.add(id);
        }
        final Set<String> requestedIds = requested.map((String id) => id.trim()).toSet();
        retainIds.retainWhere(requestedIds.contains);
        refresh(keepSelectionIds: retainIds);
      }
      return result;
    } finally {
      _cloudOperationBusy = false;
    }
  }

  Future<void> createFolder(String name) async {
    await _repository.createFolder(state.folderId, name);
    if (!ref.mounted) return;
    refresh();
  }

  String? _errorCode(Object error) =>
      error is CoreException ? error.code : null;

  String? _errorMessage(Object error) =>
      error is CoreException ? error.message : error.toString();
}
