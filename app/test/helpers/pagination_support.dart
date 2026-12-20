import 'dart:async';

import 'package:baidupcs_app/data/fake_backend.dart';
import 'package:baidupcs_app/data/fake_repositories.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/repositories.dart';

/// Deterministic extra root/folder files for pagination tests. Names all
/// contain [prefix] so keyword search returns the same generated population.
List<FileEntry> paginationExtraEntries({
  int count = 60,
  String prefix = '分页文件',
  String parentId = 'root',
  String location = '/',
}) {
  final String directory = location.endsWith('/') && location.length > 1
      ? location.substring(0, location.length - 1)
      : location;
  return <FileEntry>[
    for (int i = 0; i < count; i++)
      FileEntry(
        id: 'pagination-item-${i.toString().padLeft(3, '0')}',
        name: '$prefix ${i.toString().padLeft(3, '0')}.txt',
        kind: FileKind.document,
        size: 1024 + i,
        modifiedAt: DateTime(2026, 12, 18, 12, i % 60),
        parentId: parentId,
        path: directory == '/'
            ? '/$prefix ${i.toString().padLeft(3, '0')}.txt'
            : '$directory/$prefix ${i.toString().padLeft(3, '0')}.txt',
        location: directory.isEmpty ? '/' : directory,
      ),
  ];
}

/// Delegating files repository over a [FakeBackend] that can hold the next
/// load-more response behind a [Completer] (no real timers) or fail it once.
/// Used by controller/widget tests to deterministically exercise in-flight
/// loading, retry and stale-response races.
class ControllableFilesRepository
    implements FilesRepository, PagedFilesRepository {
  ControllableFilesRepository(this.backend)
    : _inner = FakeFilesRepository(backend);

  final FakeBackend backend;
  final FakeFilesRepository _inner;

  final List<({String folderId, int page, int pageSize})> directoryRequests =
      <({String folderId, int page, int pageSize})>[];
  final List<({String query, int page, int num})> searchRequests =
      <({String query, int page, int num})>[];

  /// When set, the next page > 1 directory request returns this future (the
  /// gate is consumed on use); page-1 loads still resolve normally.
  Completer<DirectoryListing>? gatedDirectoryPage;

  /// When set, the next page > 1 search request returns this future.
  Completer<FileSearchPage>? gatedSearchPage;

  /// When set, the next page > 1 directory request throws this error once.
  CoreException? nextDirectoryPageError;

  /// When set, the next page > 1 search request throws this error once.
  CoreException? nextSearchPageError;

  @override
  Future<DirectoryListing> listDirectory(String folderId) =>
      _inner.listDirectory(folderId);

  @override
  Future<List<FileEntry>> search(String query) => _inner.search(query);

  @override
  Future<DirectoryListing> listDirectoryPage(
    String folderId, {
    required int page,
    int pageSize = kFilesPageSize,
  }) async {
    directoryRequests.add((folderId: folderId, page: page, pageSize: pageSize));
    if (page > 1) {
      final Completer<DirectoryListing>? gate = gatedDirectoryPage;
      if (gate != null) {
        gatedDirectoryPage = null;
        return gate.future;
      }
      final CoreException? error = nextDirectoryPageError;
      if (error != null) {
        nextDirectoryPageError = null;
        throw error;
      }
    }
    return _inner.listDirectoryPage(folderId, page: page, pageSize: pageSize);
  }

  @override
  Future<FileSearchPage> searchPage(
    String query, {
    required int page,
    int num = kFilesPageSize,
  }) async {
    searchRequests.add((query: query, page: page, num: num));
    if (page > 1) {
      final Completer<FileSearchPage>? gate = gatedSearchPage;
      if (gate != null) {
        gatedSearchPage = null;
        return gate.future;
      }
      final CoreException? error = nextSearchPageError;
      if (error != null) {
        nextSearchPageError = null;
        throw error;
      }
    }
    return _inner.searchPage(query, page: page, num: num);
  }

  @override
  Future<void> rename(String fileId, String newName) =>
      _inner.rename(fileId, newName);

  @override
  Future<void> delete(List<String> fileIds) => _inner.delete(fileIds);

  @override
  Future<void> createFolder(String parentId, String name) =>
      _inner.createFolder(parentId, name);

  @override
  Future<String> remotePathForFolder(String folderId) =>
      _inner.remotePathForFolder(folderId);

  /// Reads a real page from the underlying backend without recording it in
  /// [directoryRequests]/[searchRequests] (used to complete a held gate).
  Future<DirectoryListing> realDirectoryPage(
    String folderId, {
    required int page,
    int pageSize = kFilesPageSize,
  }) {
    return backend.listDirectoryPage(folderId, page: page, pageSize: pageSize);
  }

  Future<FileSearchPage> realSearchPage(
    String query, {
    required int page,
    int num = kFilesPageSize,
  }) {
    return backend.searchPage(query, page: page, num: num);
  }
}
