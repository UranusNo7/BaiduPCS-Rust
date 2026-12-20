import 'dart:async';

import 'package:baidupcs_app/data/fake_backend.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/data/repositories.dart';
import 'package:baidupcs_app/features/files/files_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/pagination_support.dart';

Future<void> _flush() async {
  for (int i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

ProviderContainer _openContainer(FilesRepository repository) {
  final ProviderContainer container = ProviderContainer(
    overrides: <Override>[
      filesRepositoryProvider.overrideWithValue(repository),
    ],
  );
  addTearDown(container.dispose);
  container.read(filesControllerProvider);
  return container;
}

FilesController _notifier(ProviderContainer container) =>
    container.read(filesControllerProvider.notifier);

FilesState _state(ProviderContainer container) =>
    container.read(filesControllerProvider);

FileEntry _entry(String id) => FileEntry(
  id: id,
  name: '$id.txt',
  kind: FileKind.document,
  size: 10,
  modifiedAt: DateTime(2026, 12, 18, 12),
  parentId: 'root',
  path: '/$id.txt',
  location: '/',
);

class _ScriptedPagedFilesRepository
    implements FilesRepository, PagedFilesRepository {
  _ScriptedPagedFilesRepository({
    required this.directoryPages,
    required this.searchPages,
  });

  final Map<int, DirectoryListing> directoryPages;
  final Map<int, FileSearchPage> searchPages;
  final List<int> directoryRequested = <int>[];
  final List<int> searchRequested = <int>[];

  @override
  Future<DirectoryListing> listDirectory(String folderId) =>
      listDirectoryPage(folderId, page: 1);

  @override
  Future<DirectoryListing> listDirectoryPage(
    String folderId, {
    required int page,
    int pageSize = kFilesPageSize,
  }) async {
    directoryRequested.add(page);
    final DirectoryListing? listing = directoryPages[page];
    if (listing == null) {
      throw CoreException(
        code: 'not_found',
        message: 'missing scripted directory page $page',
        retryable: false,
      );
    }
    return listing;
  }

  @override
  Future<List<FileEntry>> search(String query) async =>
      (await searchPage(query, page: 1)).entries;

  @override
  Future<FileSearchPage> searchPage(
    String query, {
    required int page,
    int num = kFilesPageSize,
  }) async {
    searchRequested.add(page);
    final FileSearchPage? result = searchPages[page];
    if (result == null) {
      throw CoreException(
        code: 'not_found',
        message: 'missing scripted search page $page',
        retryable: false,
      );
    }
    return result;
  }

  @override
  Future<void> rename(String fileId, String newName) async {}

  @override
  Future<void> delete(List<String> fileIds) async {}

  @override
  Future<void> createFolder(String parentId, String name) async {}

  @override
  Future<String> remotePathForFolder(String folderId) async => '/';
}

class _LegacyFilesRepository implements FilesRepository {
  int listCalls = 0;
  int searchCalls = 0;

  @override
  Future<DirectoryListing> listDirectory(String folderId) async {
    listCalls++;
    return DirectoryListing(
      folderId: FilesRepository.rootFolderId,
      breadcrumbs: const <FolderCrumb>[],
      entries: <FileEntry>[_entry('legacy-a'), _entry('legacy-b')],
    );
  }

  @override
  Future<List<FileEntry>> search(String query) async {
    searchCalls++;
    return <FileEntry>[_entry('legacy-search')];
  }

  @override
  Future<void> rename(String fileId, String newName) async {}

  @override
  Future<void> delete(List<String> fileIds) async {}

  @override
  Future<void> createFolder(String parentId, String name) async {}

  @override
  Future<String> remotePathForFolder(String folderId) async => '/';
}

void main() {
  group('FilesController pagination basics', () {
    test(
      'first load stores page/total/hasMore; loadMore appends page 2, deduplicates calls, preserves selection/order, and stops when hasMore=false',
      () async {
        final FakeBackend backend = FakeBackend(
          latency: Duration.zero,
          extraEntries: paginationExtraEntries(count: 65),
        );
        final ControllableFilesRepository repo = ControllableFilesRepository(
          backend,
        );
        final ProviderContainer container = _openContainer(repo);
        await _flush();
        final FilesController controller = _notifier(container);
        FilesState state = _state(container);
        expect(state.status, FilesLoadStatus.ready);
        expect(state.entries, hasLength(50));
        expect(state.page, 1);
        expect(state.total, 72);
        expect(state.hasMore, isTrue);
        expect(state.loadingMore, isFalse);
        expect(state.loadMoreErrorCode, isNull);
        expect(state.loadMoreErrorMessage, isNull);
        expect(state.hasLoadMoreError, isFalse);
        expect(repo.directoryRequests, hasLength(1));
        expect(repo.directoryRequests.single.page, 1);
        expect(repo.directoryRequests.single.pageSize, 50);
        final String firstId = state.entries.first.id;
        final String secondId = state.entries[1].id;
        controller.selectOnly(firstId);
        controller.toggleSelection(secondId);

        final Completer<DirectoryListing> gate = Completer<DirectoryListing>();
        repo.gatedDirectoryPage = gate;
        final Future<void> pending = controller.loadMore();
        expect(_state(container).loadingMore, isTrue);
        expect(_state(container).entries, hasLength(50));
        // Duplicate calls while loadingMore are ignored immediately.
        await controller.loadMore();
        expect(repo.directoryRequests, hasLength(2));
        expect(repo.directoryRequests.last.page, 2);
        expect(repo.directoryRequests.last.folderId, 'root');
        expect(_state(container).loadingMore, isTrue);
        expect(_state(container).selectedIds, <String>{firstId, secondId});

        final DirectoryListing page2 = await repo.realDirectoryPage(
          'root',
          page: 2,
        );
        gate.complete(page2);
        await pending;
        await _flush();
        state = _state(container);
        expect(state.entries, hasLength(72));
        expect(state.entries.first.id, firstId);
        expect(state.entries[49].id, state.entries[49].id);
        expect(state.page, 2);
        expect(state.total, 72);
        expect(state.hasMore, isFalse);
        expect(state.loadingMore, isFalse);
        expect(state.loadMoreErrorCode, isNull);
        expect(state.loadMoreErrorMessage, isNull);
        expect(state.selectedIds, <String>{firstId, secondId});
        expect(state.selectedEntries.map((FileEntry e) => e.id), <String>[
          firstId,
          secondId,
        ]);
        expect(state.entries.map((FileEntry e) => e.id).toSet(), hasLength(72));

        // Nothing more to load: no request is issued.
        await controller.loadMore();
        expect(repo.directoryRequests, hasLength(2));
        expect(_state(container).entries, hasLength(72));
      },
    );

    test(
      'overlapping page ids are appended once in stable order without duplicates (folder and search)',
      () async {
        final FileEntry a = _entry('a');
        final FileEntry b = _entry('b');
        final FileEntry c = _entry('c');
        final FileEntry d = _entry('d');
        final _ScriptedPagedFilesRepository directoryRepo =
            _ScriptedPagedFilesRepository(
              directoryPages: <int, DirectoryListing>{
                1: DirectoryListing(
                  folderId: 'root',
                  breadcrumbs: const <FolderCrumb>[],
                  entries: <FileEntry>[a, b, c],
                  page: 1,
                  total: 4,
                  hasMore: true,
                ),
                2: DirectoryListing(
                  folderId: 'root',
                  breadcrumbs: const <FolderCrumb>[],
                  entries: <FileEntry>[c, d],
                  page: 2,
                  total: 4,
                  hasMore: false,
                ),
              },
              searchPages: const <int, FileSearchPage>{},
            );
        final ProviderContainer folderContainer = _openContainer(directoryRepo);
        await _flush();
        expect(
          _state(folderContainer).entries.map((FileEntry e) => e.id),
          <String>['a', 'b', 'c'],
        );
        _notifier(folderContainer).selectOnly('b');
        await _notifier(folderContainer).loadMore();
        final FilesState folderState = _state(folderContainer);
        expect(folderState.entries.map((FileEntry e) => e.id), <String>[
          'a',
          'b',
          'c',
          'd',
        ]);
        expect(folderState.page, 2);
        expect(folderState.total, 4);
        expect(folderState.hasMore, isFalse);
        expect(folderState.selectedIds, <String>{'b'});
        expect(directoryRepo.directoryRequested, <int>[1, 2]);

        final FileEntry s1 = _entry('s1');
        final FileEntry s2 = _entry('s2');
        final FileEntry s3 = _entry('s3');
        final _ScriptedPagedFilesRepository searchRepo =
            _ScriptedPagedFilesRepository(
              directoryPages: <int, DirectoryListing>{
                1: DirectoryListing(
                  folderId: 'root',
                  breadcrumbs: const <FolderCrumb>[],
                  entries: <FileEntry>[a],
                  page: 1,
                  total: 1,
                  hasMore: false,
                ),
              },
              searchPages: <int, FileSearchPage>{
                1: FileSearchPage(
                  entries: <FileEntry>[s1, s2],
                  hasMore: true,
                  page: 1,
                ),
                2: FileSearchPage(
                  entries: <FileEntry>[s2, s3],
                  hasMore: false,
                  page: 2,
                ),
              },
            );
        final ProviderContainer searchContainer = _openContainer(searchRepo);
        await _flush();
        _notifier(searchContainer).setQuery('dup');
        await _flush();
        expect(
          _state(searchContainer).entries.map((FileEntry e) => e.id),
          <String>['s1', 's2'],
        );
        expect(_state(searchContainer).hasMore, isTrue);
        expect(_state(searchContainer).total, 0);
        await _notifier(searchContainer).loadMore();
        final FilesState searchState = _state(searchContainer);
        expect(searchState.entries.map((FileEntry e) => e.id), <String>[
          's1',
          's2',
          's3',
        ]);
        expect(searchState.page, 2);
        expect(searchState.hasMore, isFalse);
        expect(searchState.total, 0);
        expect(searchRepo.searchRequested, <int>[1, 2]);
      },
    );
  });

  group('FilesController loadMore errors and retry', () {
    test(
      'failure keeps entries/selection, clears loadingMore, exposes Core code/message; retry clears error on start and appends on success',
      () async {
        final ControllableFilesRepository repo = ControllableFilesRepository(
          FakeBackend(
            latency: Duration.zero,
            extraEntries: paginationExtraEntries(count: 65),
          ),
        );
        final ProviderContainer container = _openContainer(repo);
        await _flush();
        final FilesController controller = _notifier(container);
        final List<FileEntry> before = _state(container).entries;
        controller.selectOnly(before.first.id);
        repo.nextDirectoryPageError = const CoreException(
          code: 'session_expired',
          message: '会话已过期，请重新登录',
          retryable: false,
        );
        await controller.loadMore();
        FilesState state = _state(container);
        expect(state.status, FilesLoadStatus.ready);
        expect(state.entries, hasLength(50));
        expect(
          state.entries.map((FileEntry e) => e.id),
          before.map((FileEntry e) => e.id),
        );
        expect(state.selectedIds, <String>{before.first.id});
        expect(state.loadingMore, isFalse);
        expect(state.hasMore, isTrue);
        expect(state.page, 1);
        expect(state.total, 72);
        expect(state.errorCode, isNull);
        expect(state.loadMoreErrorCode, 'session_expired');
        expect(state.loadMoreErrorMessage, '会话已过期，请重新登录');
        expect(state.hasLoadMoreError, isTrue);
        expect(repo.directoryRequests.map((e) => e.page), <int>[1, 2]);

        // Retry (same public loadMore) clears the previous error immediately.
        final Completer<DirectoryListing> gate = Completer<DirectoryListing>();
        repo.gatedDirectoryPage = gate;
        final Future<void> retry = controller.loadMore();
        state = _state(container);
        expect(state.loadingMore, isTrue);
        expect(state.loadMoreErrorCode, isNull);
        expect(state.loadMoreErrorMessage, isNull);
        expect(state.hasLoadMoreError, isFalse);
        expect(state.entries, hasLength(50));
        expect(state.selectedIds, <String>{before.first.id});
        expect(repo.directoryRequests.map((e) => e.page), <int>[1, 2, 2]);
        final DirectoryListing page2 = await repo.realDirectoryPage(
          'root',
          page: 2,
        );
        gate.complete(page2);
        await retry;
        await _flush();
        state = _state(container);
        expect(state.entries, hasLength(72));
        expect(state.page, 2);
        expect(state.hasMore, isFalse);
        expect(state.loadingMore, isFalse);
        expect(state.loadMoreErrorCode, isNull);
        expect(state.loadMoreErrorMessage, isNull);
        expect(state.selectedIds, <String>{before.first.id});
        expect(repo.directoryRequests.map((e) => e.page), <int>[1, 2, 2]);
      },
    );

    test(
      'search loadMore failure keeps search entries/query and preserves error code/message; retry succeeds',
      () async {
        final ControllableFilesRepository repo = ControllableFilesRepository(
          FakeBackend(
            latency: Duration.zero,
            extraEntries: paginationExtraEntries(count: 65),
          ),
        );
        final ProviderContainer container = _openContainer(repo);
        await _flush();
        final FilesController controller = _notifier(container);
        controller.setQuery('分页文件');
        await _flush();
        expect(_state(container).entries, hasLength(50));
        expect(_state(container).hasMore, isTrue);
        repo.nextSearchPageError = const CoreException(
          code: 'network_error',
          message: '搜索分页暂时不可用',
          retryable: true,
        );
        await controller.loadMore();
        FilesState state = _state(container);
        expect(state.query, '分页文件');
        expect(state.isSearching, isTrue);
        expect(state.entries, hasLength(50));
        expect(state.page, 1);
        expect(state.hasMore, isTrue);
        expect(state.loadingMore, isFalse);
        expect(state.loadMoreErrorCode, 'network_error');
        expect(state.loadMoreErrorMessage, '搜索分页暂时不可用');
        expect(state.errorCode, isNull);
        expect(repo.searchRequests.map((e) => e.page), <int>[1, 2]);
        await controller.loadMore();
        state = _state(container);
        expect(state.entries, hasLength(65));
        expect(state.page, 2);
        expect(state.hasMore, isFalse);
        expect(state.loadingMore, isFalse);
        expect(state.loadMoreErrorCode, isNull);
        expect(state.loadMoreErrorMessage, isNull);
        expect(repo.searchRequests.map((e) => e.page), <int>[1, 2, 2]);
        await controller.loadMore();
        expect(repo.searchRequests, hasLength(3));
      },
    );
  });

  group('FilesController pagination race protection', () {
    test(
      'switching folders discards a pending loadMore response; the new folder keeps its own entries/pagination',
      () async {
        final ControllableFilesRepository repo = ControllableFilesRepository(
          FakeBackend(
            latency: Duration.zero,
            extraEntries: paginationExtraEntries(count: 65),
          ),
        );
        final ProviderContainer container = _openContainer(repo);
        await _flush();
        final FilesController controller = _notifier(container);
        final Completer<DirectoryListing> gate = Completer<DirectoryListing>();
        repo.gatedDirectoryPage = gate;
        final Future<void> pending = controller.loadMore();
        expect(_state(container).loadingMore, isTrue);
        controller.openFolder('folder-work');
        await _flush();
        FilesState state = _state(container);
        expect(state.folderId, 'folder-work');
        expect(state.status, FilesLoadStatus.ready);
        expect(state.entries, hasLength(4));
        expect(state.page, 1);
        expect(state.hasMore, isFalse);
        expect(state.loadingMore, isFalse);
        expect(state.loadMoreErrorMessage, isNull);
        final List<FileEntry> folderEntries = state.entries;
        gate.complete(await repo.realDirectoryPage('root', page: 2));
        await pending;
        await _flush();
        state = _state(container);
        expect(state.folderId, 'folder-work');
        expect(
          state.entries.map((FileEntry e) => e.id),
          folderEntries.map((FileEntry e) => e.id),
        );
        expect(state.entries, hasLength(4));
        expect(state.page, 1);
        expect(state.hasMore, isFalse);
        expect(state.loadingMore, isFalse);
        expect(state.loadMoreErrorCode, isNull);
        expect(state.loadMoreErrorMessage, isNull);
        expect(state.selectedIds, isEmpty);
        expect(
          repo.directoryRequests.map((e) => '${e.folderId}:${e.page}'),
          <String>['root:1', 'root:2', 'folder-work:1'],
        );
      },
    );

    test(
      'stale loadMore errors after switching folders are discarded and do not set loadMoreError/loadingMore on the new view',
      () async {
        final ControllableFilesRepository repo = ControllableFilesRepository(
          FakeBackend(
            latency: Duration.zero,
            extraEntries: paginationExtraEntries(count: 65),
          ),
        );
        final ProviderContainer container = _openContainer(repo);
        await _flush();
        final FilesController controller = _notifier(container);
        final Completer<DirectoryListing> gate = Completer<DirectoryListing>();
        repo.gatedDirectoryPage = gate;
        final Future<void> pending = controller.loadMore();
        controller.openFolder('folder-work');
        await _flush();
        final List<FileEntry> folderEntries = _state(container).entries;
        gate.completeError(
          const CoreException(
            code: 'network_error',
            message: '旧目录的分页错误',
            retryable: true,
          ),
        );
        await pending;
        await _flush();
        final FilesState state = _state(container);
        expect(state.folderId, 'folder-work');
        expect(state.status, FilesLoadStatus.ready);
        expect(
          state.entries.map((FileEntry e) => e.id),
          folderEntries.map((FileEntry e) => e.id),
        );
        expect(state.loadingMore, isFalse);
        expect(state.loadMoreErrorCode, isNull);
        expect(state.loadMoreErrorMessage, isNull);
        expect(state.hasLoadMoreError, isFalse);
        expect(state.errorCode, isNull);
        expect(state.errorMessage, isNull);
      },
    );

    test(
      'typing a search discards a pending folder page; clearing that search discards a pending search page',
      () async {
        final ControllableFilesRepository repo = ControllableFilesRepository(
          FakeBackend(
            latency: Duration.zero,
            extraEntries: paginationExtraEntries(count: 65),
          ),
        );
        final ProviderContainer container = _openContainer(repo);
        await _flush();
        final FilesController controller = _notifier(container);
        final Completer<DirectoryListing> folderGate =
            Completer<DirectoryListing>();
        repo.gatedDirectoryPage = folderGate;
        final Future<void> pendingFolder = controller.loadMore();
        expect(_state(container).loadingMore, isTrue);
        controller.setQuery('分页文件');
        await _flush();
        FilesState state = _state(container);
        expect(state.query, '分页文件');
        expect(state.entries, hasLength(50));
        expect(state.page, 1);
        expect(state.hasMore, isTrue);
        expect(state.total, 0);
        expect(state.loadingMore, isFalse);
        final List<FileEntry> searchEntries = state.entries;
        folderGate.complete(await repo.realDirectoryPage('root', page: 2));
        await pendingFolder;
        await _flush();
        state = _state(container);
        expect(state.query, '分页文件');
        expect(
          state.entries.map((FileEntry e) => e.id),
          searchEntries.map((FileEntry e) => e.id),
        );
        expect(state.entries, hasLength(50));
        expect(state.page, 1);
        expect(state.hasMore, isTrue);
        expect(state.loadingMore, isFalse);
        expect(state.loadMoreErrorMessage, isNull);

        final Completer<FileSearchPage> searchGate =
            Completer<FileSearchPage>();
        repo.gatedSearchPage = searchGate;
        final Future<void> pendingSearch = controller.loadMore();
        expect(_state(container).loadingMore, isTrue);
        controller.clearSearch();
        await _flush();
        state = _state(container);
        expect(state.query, isEmpty);
        expect(state.folderId, 'root');
        expect(state.entries, hasLength(50));
        expect(state.page, 1);
        expect(state.total, 72);
        expect(state.hasMore, isTrue);
        expect(state.loadingMore, isFalse);
        final List<FileEntry> folderEntries = state.entries;
        searchGate.complete(await repo.realSearchPage('分页文件', page: 2));
        await pendingSearch;
        await _flush();
        state = _state(container);
        expect(state.query, isEmpty);
        expect(state.folderId, 'root');
        expect(
          state.entries.map((FileEntry e) => e.id),
          folderEntries.map((FileEntry e) => e.id),
        );
        expect(state.entries, hasLength(50));
        expect(state.page, 1);
        expect(state.total, 72);
        expect(state.hasMore, isTrue);
        expect(state.loadingMore, isFalse);
        expect(state.loadMoreErrorCode, isNull);
        expect(state.loadMoreErrorMessage, isNull);
        expect(repo.directoryRequests.map((e) => e.page), <int>[1, 2, 1]);
        expect(repo.searchRequests.map((e) => e.page), <int>[1, 2]);
      },
    );

    test(
      'refresh in folder or search mode resets to page 1 and drops old loadMore responses; refresh ignores loadMore while loading',
      () async {
        final ControllableFilesRepository repo = ControllableFilesRepository(
          FakeBackend(
            latency: Duration.zero,
            extraEntries: paginationExtraEntries(count: 65),
          ),
        );
        final ProviderContainer container = _openContainer(repo);
        await _flush();
        final FilesController controller = _notifier(container);
        // loadMore during refresh (status loading) is ignored.
        controller.refresh();
        expect(_state(container).status, FilesLoadStatus.loading);
        expect(_state(container).hasMore, isFalse);
        await controller.loadMore();
        expect(repo.directoryRequests.map((e) => e.page), <int>[1, 1]);
        await _flush();
        expect(_state(container).entries, hasLength(50));
        expect(repo.directoryRequests.map((e) => e.page), <int>[1, 1]);

        final Completer<DirectoryListing> folderGate =
            Completer<DirectoryListing>();
        repo.gatedDirectoryPage = folderGate;
        final Future<void> pendingFolder = controller.loadMore();
        expect(_state(container).loadingMore, isTrue);
        controller.refresh();
        await _flush();
        FilesState state = _state(container);
        expect(state.status, FilesLoadStatus.ready);
        expect(state.entries, hasLength(50));
        expect(state.page, 1);
        expect(state.total, 72);
        expect(state.hasMore, isTrue);
        expect(state.loadingMore, isFalse);
        folderGate.complete(await repo.realDirectoryPage('root', page: 2));
        await pendingFolder;
        await _flush();
        state = _state(container);
        expect(state.entries, hasLength(50));
        expect(state.page, 1);
        expect(state.total, 72);
        expect(state.hasMore, isTrue);
        expect(state.loadingMore, isFalse);
        expect(state.loadMoreErrorMessage, isNull);

        // Search refresh race.
        controller.setQuery('分页文件');
        await _flush();
        expect(_state(container).entries, hasLength(50));
        final Completer<FileSearchPage> searchGate =
            Completer<FileSearchPage>();
        repo.gatedSearchPage = searchGate;
        final Future<void> pendingSearch = controller.loadMore();
        expect(_state(container).loadingMore, isTrue);
        controller.refresh();
        await _flush();
        state = _state(container);
        expect(state.query, '分页文件');
        expect(state.status, FilesLoadStatus.ready);
        expect(state.entries, hasLength(50));
        expect(state.page, 1);
        expect(state.hasMore, isTrue);
        expect(state.total, 0);
        expect(state.loadingMore, isFalse);
        searchGate.complete(await repo.realSearchPage('分页文件', page: 2));
        await pendingSearch;
        await _flush();
        state = _state(container);
        expect(state.query, '分页文件');
        expect(state.entries, hasLength(50));
        expect(state.page, 1);
        expect(state.hasMore, isTrue);
        expect(state.loadingMore, isFalse);
        expect(state.loadMoreErrorCode, isNull);
        expect(state.loadMoreErrorMessage, isNull);
      },
    );

    test(
      'provider rebuild/invalidation (account switch or logout) creates fresh page-1 state and discards the old controller response/error',
      () async {
        final ControllableFilesRepository repo = ControllableFilesRepository(
          FakeBackend(
            latency: Duration.zero,
            extraEntries: paginationExtraEntries(count: 65),
          ),
        );
        final ProviderContainer container = _openContainer(repo);
        await _flush();
        final FilesController oldController = _notifier(container);
        oldController.selectOnly(_state(container).entries.first.id);
        final Completer<DirectoryListing> gate = Completer<DirectoryListing>();
        repo.gatedDirectoryPage = gate;
        final Future<void> oldPending = oldController.loadMore();
        expect(_state(container).loadingMore, isTrue);
        // AuthController invalidates filesControllerProvider on account switch
        // or logout; the notifier is disposed/rebuilt with initial state.
        container.invalidate(filesControllerProvider);
        expect(_state(container).status, FilesLoadStatus.loading);
        expect(_state(container).entries, isEmpty);
        expect(_state(container).page, 1);
        expect(_state(container).hasMore, isFalse);
        expect(_state(container).loadingMore, isFalse);
        expect(_state(container).selectedIds, isEmpty);
        await _flush();
        FilesState fresh = _state(container);
        expect(fresh.status, FilesLoadStatus.ready);
        expect(fresh.entries, hasLength(50));
        expect(fresh.page, 1);
        expect(fresh.total, 72);
        expect(fresh.hasMore, isTrue);
        expect(fresh.loadingMore, isFalse);
        expect(fresh.selectedIds, isEmpty);
        final List<FileEntry> freshEntries = fresh.entries;
        gate.complete(await repo.realDirectoryPage('root', page: 2));
        await oldPending;
        await _flush();
        fresh = _state(container);
        expect(
          fresh.entries.map((FileEntry e) => e.id),
          freshEntries.map((FileEntry e) => e.id),
        );
        expect(fresh.entries, hasLength(50));
        expect(fresh.page, 1);
        expect(fresh.hasMore, isTrue);
        expect(fresh.loadingMore, isFalse);
        expect(fresh.loadMoreErrorMessage, isNull);
        expect(repo.directoryRequests.map((e) => e.page), <int>[1, 2, 1]);

        // Same for a stale error from the disposed controller generation.
        final Completer<DirectoryListing> errorGate =
            Completer<DirectoryListing>();
        repo.gatedDirectoryPage = errorGate;
        final Future<void> errorPending = _notifier(container).loadMore();
        container.invalidate(filesControllerProvider);
        expect(_state(container).status, FilesLoadStatus.loading);
        await _flush();
        expect(_state(container).entries, hasLength(50));
        errorGate.completeError(
          const CoreException(
            code: 'session_expired',
            message: '旧账号会话过期',
            retryable: false,
          ),
        );
        await errorPending;
        await _flush();
        final FilesState afterError = _state(container);
        expect(afterError.entries, hasLength(50));
        expect(afterError.page, 1);
        expect(afterError.hasMore, isTrue);
        expect(afterError.loadingMore, isFalse);
        expect(afterError.loadMoreErrorCode, isNull);
        expect(afterError.loadMoreErrorMessage, isNull);
      },
    );
  });

  group('FilesController search, legacy fallback and mutations', () {
    test(
      'search page 1/2 metadata and append work with hasMore/total=0; selection survives append; no more stays no-op',
      () async {
        final ControllableFilesRepository repo = ControllableFilesRepository(
          FakeBackend(
            latency: Duration.zero,
            extraEntries: paginationExtraEntries(count: 65),
          ),
        );
        final ProviderContainer container = _openContainer(repo);
        await _flush();
        final FilesController controller = _notifier(container);
        controller.setQuery('  分页文件  ');
        await _flush();
        FilesState state = _state(container);
        expect(state.status, FilesLoadStatus.ready);
        expect(state.query, '分页文件');
        expect(state.isSearching, isTrue);
        expect(state.entries, hasLength(50));
        expect(state.page, 1);
        expect(state.total, 0);
        expect(state.hasMore, isTrue);
        expect(state.loadingMore, isFalse);
        expect(repo.searchRequests, hasLength(1));
        expect(repo.searchRequests.single.query, '分页文件');
        expect(repo.searchRequests.single.num, 50);
        controller.selectOnly(state.entries[2].id);
        final String selectedId = state.entries[2].id;
        await controller.loadMore();
        state = _state(container);
        expect(state.query, '分页文件');
        expect(state.entries, hasLength(65));
        expect(state.entries.map((FileEntry e) => e.id).toSet(), hasLength(65));
        expect(state.page, 2);
        expect(state.total, 0);
        expect(state.hasMore, isFalse);
        expect(state.loadingMore, isFalse);
        expect(state.loadMoreErrorMessage, isNull);
        expect(state.selectedIds, <String>{selectedId});
        expect(state.selectedEntries.single.id, selectedId);
        expect(repo.searchRequests.map((e) => e.page), <int>[1, 2]);
        expect(repo.searchRequests.map((e) => e.num), <int>[50, 50]);
        await controller.loadMore();
        expect(repo.searchRequests, hasLength(2));
        // Changing the query resets to page 1 and clears selection.
        controller.setQuery('分页文件 01');
        await _flush();
        state = _state(container);
        expect(state.entries, hasLength(10));
        expect(state.page, 1);
        expect(state.total, 0);
        expect(state.hasMore, isFalse);
        expect(state.selectedIds, isEmpty);
        expect(repo.searchRequests.map((e) => e.page), <int>[1, 2, 1]);
      },
    );

    test(
      'legacy FilesRepository without PagedFilesRepository falls back to listDirectory/search with page1 defaults and no loadMore requests',
      () async {
        final _LegacyFilesRepository repo = _LegacyFilesRepository();
        final ProviderContainer container = _openContainer(repo);
        expect(_state(container).status, FilesLoadStatus.loading);
        await _flush();
        final FilesController controller = _notifier(container);
        FilesState state = _state(container);
        expect(state.status, FilesLoadStatus.ready);
        expect(state.entries.map((FileEntry e) => e.id), <String>[
          'legacy-a',
          'legacy-b',
        ]);
        expect(state.page, 1);
        expect(state.total, 2);
        expect(state.hasMore, isFalse);
        expect(state.loadingMore, isFalse);
        expect(repo.listCalls, 1);
        expect(repo.searchCalls, 0);
        await controller.loadMore();
        expect(repo.listCalls, 1);
        expect(repo.searchCalls, 0);
        controller.setQuery('legacy');
        await _flush();
        state = _state(container);
        expect(state.entries.single.id, 'legacy-search');
        expect(state.page, 1);
        expect(state.total, 0);
        expect(state.hasMore, isFalse);
        expect(state.loadingMore, isFalse);
        expect(repo.searchCalls, 1);
        await controller.loadMore();
        expect(repo.searchCalls, 1);
        expect(repo.listCalls, 1);
        // loadMore while initial loading also no-ops.
        final ProviderContainer fresh = _openContainer(repo);
        expect(_state(fresh).status, FilesLoadStatus.loading);
        await _notifier(fresh).loadMore();
        await _flush();
        expect(repo.listCalls, 2);
        expect(_state(fresh).status, FilesLoadStatus.ready);
        await _notifier(fresh).loadMore();
        expect(repo.listCalls, 2);
      },
    );

    test(
      'rename/delete/createFolder and refresh reset paginated state to page 1, clear selection and keep refreshed total/hasMore consistent',
      () async {
        final FakeBackend backend = FakeBackend(
          latency: Duration.zero,
          extraEntries: paginationExtraEntries(count: 65),
        );
        final ControllableFilesRepository repo = ControllableFilesRepository(
          backend,
        );
        final ProviderContainer container = _openContainer(repo);
        await _flush();
        final FilesController controller = _notifier(container);
        await controller.loadMore();
        FilesState state = _state(container);
        expect(state.page, 2);
        expect(state.entries, hasLength(72));
        expect(state.hasMore, isFalse);
        expect(state.total, 72);

        // rename → repository refresh → back to page 1.
        await controller.rename('pagination-item-000', '改名分页文件.txt');
        await _flush();
        state = _state(container);
        expect(state.status, FilesLoadStatus.ready);
        expect(state.page, 1);
        expect(state.entries, hasLength(50));
        expect(state.total, 72);
        expect(state.hasMore, isTrue);
        expect(state.loadingMore, isFalse);
        expect(state.loadMoreErrorMessage, isNull);

        // Load all pages, select an item, delete it → refresh to page 1 with new total.
        await controller.loadMore();
        state = _state(container);
        expect(state.entries, hasLength(72));
        expect(
          state.entries.any(
            (FileEntry e) =>
                e.id == 'pagination-item-000' && e.name == '改名分页文件.txt',
          ),
          isTrue,
        );
        controller.selectOnly(state.entries.last.id);
        final String deletedId = state.entries.last.id;
        await controller.deleteSelected();
        await _flush();
        state = _state(container);
        expect(state.status, FilesLoadStatus.ready);
        expect(state.page, 1);
        expect(state.entries, hasLength(50));
        expect(state.total, 71);
        expect(state.hasMore, isTrue);
        expect(state.selectedIds, isEmpty);
        expect(state.entries.any((FileEntry e) => e.id == deletedId), isFalse);
        // The deleted id is from the second page; only page 1 is displayed.
        expect(state.loadingMore, isFalse);

        // createFolder → refresh again → page 1 with increased total.
        await controller.createFolder('分页测试新文件夹');
        await _flush();
        state = _state(container);
        expect(state.status, FilesLoadStatus.ready);
        expect(state.page, 1);
        expect(state.entries, hasLength(50));
        expect(state.total, 72);
        expect(state.hasMore, isTrue);
        expect(
          state.entries.any((FileEntry e) => e.name == '分页测试新文件夹'),
          isTrue,
        );
        expect(state.entries.any((FileEntry e) => e.id == deletedId), isFalse);
      },
    );
  });
}
