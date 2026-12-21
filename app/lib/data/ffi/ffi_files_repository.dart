import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;

import '../models.dart';
import '../repositories.dart';
import 'ffi_errors.dart';
import 'ffi_mappers.dart';

typedef ListFilesCall =
    Future<rust.FileListDto> Function({
      required String dir,
      int? page,
      int? pageSize,
      String? order,
      bool? desc,
      BigInt? uid,
    });

typedef SearchFilesCall =
    Future<rust.FileSearchDto> Function({
      required String key,
      int? page,
      int? num,
      int? recursion,
    });

typedef CreateFolderCall =
    Future<rust.CreateFolderResultDto> Function({
      required String path,
      BigInt? uid,
    });

typedef DeleteFilesCall =
    Future<rust.DeleteFilesResultDto> Function({required List<String> paths});

typedef RenameFileCall =
    Future<rust.FileOperationResultDto> Function({
      required String path,
      required String newname,
      required BigInt id,
    });

typedef CopyFilesCall =
    Future<rust.FileOperationResultDto> Function({
      required List<rust.FileOperationItemInput> items,
      String? ondup,
    });

typedef MoveFilesCall =
    Future<rust.FileOperationResultDto> Function({
      required List<rust.FileOperationItemInput> items,
      String? ondup,
    });

/// The set of generated FFI functions used by [FfiFilesRepository].
///
/// Defaults point at the generated top-level functions. Unit tests inject a
/// fake instance so they never load the native Rust library.
class FfiFilesApi {
  const FfiFilesApi({
    this.listFiles = rust.listFiles,
    this.searchFiles = rust.searchFiles,
    this.createFolder = rust.createFolder,
    this.deleteFiles = rust.deleteFiles,
    this.renameFile = rust.renameFile,
    this.copyFiles = rust.copyFiles,
    this.moveFiles = rust.moveFiles,
  });

  final ListFilesCall listFiles;
  final SearchFilesCall searchFiles;
  final CreateFolderCall createFolder;
  final DeleteFilesCall deleteFiles;
  final RenameFileCall renameFile;
  final CopyFilesCall copyFiles;
  final MoveFilesCall moveFiles;
}

class _CachedNode {
  const _CachedNode({
    required this.fsId,
    required this.path,
    required this.isDir,
  });

  final BigInt fsId;

  /// Normalised absolute remote path.
  final String path;
  final bool isDir;

  String get id => fsId.toString();
}

class _FolderTarget {
  const _FolderTarget({required this.id, required this.path});

  final String id;
  final String path;
}

/// Files repository backed by the in-process Rust Core over FFI.
///
/// ### Folder identifier semantics
///
/// [FilesRepository.listDirectory] accepts:
/// * `'root'` or `'/'` → the drive root;
/// * an absolute remote path such as `'/工作文档'`;
/// * an `fs_id` string for any folder previously seen in a listing or search.
///
/// It returns a [DirectoryListing.folderId] that can be fed straight back into
/// [listDirectory]: `'root'` for the root, the decimal `fs_id` when the folder
/// is in the id↔path cache, otherwise its normalised absolute path. Listing
/// and search both populate the cache. Cached paths are kept in sync after
/// renames and removed after deletes so stale ids are not passed to Core.
///
/// Pagination is exposed through [PagedFilesRepository]: pages are 1-based
/// with a default size of 50. [listDirectory]/[search] are the page-1
/// convenience APIs kept for [FilesRepository] compatibility.
class FfiFilesRepository
    implements FilesRepository, PagedFilesRepository, CloudFileOperationsRepository {
  FfiFilesRepository({FfiFilesApi? api}) : _api = api ?? const FfiFilesApi();

  final FfiFilesApi _api;

  /// fs_id (decimal string) → node.
  final Map<String, _CachedNode> _byFsId = <String, _CachedNode>{};

  /// Normalised remote path → fs_id (decimal string).
  final Map<String, String> _idByPath = <String, String>{};

  // ---------------------------------------------------------------------------
  // Cache helpers
  // ---------------------------------------------------------------------------

  void _remember(BigInt fsId, String path, {required bool isDir}) {
    final String id = fsId.toString();
    final String normalized = normalizeRemotePath(path);
    final _CachedNode? previous = _byFsId[id];
    if (previous != null &&
        previous.path != normalized &&
        _idByPath[previous.path] == id) {
      _idByPath.remove(previous.path);
    }
    _byFsId[id] = _CachedNode(fsId: fsId, path: normalized, isDir: isDir);
    _idByPath[normalized] = id;
  }

  String _idForPath(String normalizedPath) {
    if (normalizedPath == '/') return FilesRepository.rootFolderId;
    return _idByPath[normalizedPath] ?? normalizedPath;
  }

  _FolderTarget _resolveFolder(String folderId) {
    final String value = folderId.trim();
    if (value == FilesRepository.rootFolderId || value == '/') {
      return const _FolderTarget(id: FilesRepository.rootFolderId, path: '/');
    }
    if (value.startsWith('/')) {
      final String path = normalizeRemotePath(value);
      return _FolderTarget(id: _idForPath(path), path: path);
    }
    final _CachedNode? node = _byFsId[value];
    if (node != null && node.isDir) {
      return _FolderTarget(id: node.id, path: node.path);
    }
    throw const CoreException(
      code: 'not_found',
      message: '文件夹不存在或列表已过期，请刷新后重试',
      retryable: false,
    );
  }

  List<FolderCrumb> _breadcrumbsFor(String dirPath) {
    if (dirPath == '/') return const <FolderCrumb>[];
    final List<String> segments = dirPath.substring(1).split('/');
    final List<FolderCrumb> crumbs = <FolderCrumb>[];
    String accumulated = '';
    for (final String segment in segments) {
      accumulated = '$accumulated/$segment';
      crumbs.add(FolderCrumb(id: _idForPath(accumulated), name: segment));
    }
    return crumbs;
  }

  /// Updates cached paths for [oldPath] and all cached descendants after a
  /// rename (folders move their whole cached subtree).
  void _moveCachedSubtree(String oldPath, String newPath) {
    final String prefix = '$oldPath/';
    final List<_CachedNode> moved = <_CachedNode>[];
    for (final _CachedNode node in _byFsId.values) {
      if (node.path == oldPath) {
        moved.add(
          _CachedNode(fsId: node.fsId, path: newPath, isDir: node.isDir),
        );
      } else if (node.path.startsWith(prefix)) {
        moved.add(
          _CachedNode(
            fsId: node.fsId,
            path: '$newPath${node.path.substring(oldPath.length)}',
            isDir: node.isDir,
          ),
        );
      }
    }
    for (final _CachedNode node in moved) {
      _remember(node.fsId, node.path, isDir: node.isDir);
    }
  }

  void _evictCachedSubtree(_CachedNode node) {
    final String prefix = node.path == '/' ? '/' : '${node.path}/';
    final List<String> doomed = <String>[
      for (final MapEntry<String, _CachedNode> entry in _byFsId.entries)
        if (entry.value.path == node.path ||
            entry.value.path.startsWith(prefix))
          entry.key,
    ];
    for (final String id in doomed) {
      final _CachedNode? removed = _byFsId.remove(id);
      if (removed != null && _idByPath[removed.path] == id) {
        _idByPath.remove(removed.path);
      }
    }
  }

  // ---------------------------------------------------------------------------
  // CloudFileOperationsRepository (copy/move remote items)
  // ---------------------------------------------------------------------------

  @override
  Future<CloudFileOperationResult> copyFiles(
    List<String> fileIds, {
    required String destPath,
    required CloudFileConflictPolicy policy,
  }) {
    return _operateOnCloudFiles(
      fileIds,
      destPath: destPath,
      policy: policy,
      kind: CloudFileOperationKind.copy,
    );
  }

  @override
  Future<CloudFileOperationResult> moveFiles(
    List<String> fileIds, {
    required String destPath,
    required CloudFileConflictPolicy policy,
  }) {
    return _operateOnCloudFiles(
      fileIds,
      destPath: destPath,
      policy: policy,
      kind: CloudFileOperationKind.move,
    );
  }

  Future<CloudFileOperationResult> _operateOnCloudFiles(
    List<String> fileIds, {
    required String destPath,
    required CloudFileConflictPolicy policy,
    required CloudFileOperationKind kind,
  }) async {
    final bool isCopy = kind == CloudFileOperationKind.copy;
    // Empty selection is a local no-op: no cache lookup and no FFI call.
    if (fileIds.isEmpty) {
      return CloudFileOperationResult(
        total: 0,
        succeeded: 0,
        failedItems: const <CloudFileFailedItem>[],
        items: const <CloudFileOperationItem>[],
        policy: policy,
      );
    }

    // Resolve ALL ids before any FFI call. Dedupe trimmed ids preserving
    // first-seen order; a missing/stale id throws with zero FFI side effects.
    final List<_CachedNode> nodes = <_CachedNode>[];
    final Set<String> seenIds = <String>{};
    for (final String rawId in fileIds) {
      final String id = rawId.trim();
      if (!seenIds.add(id)) continue;
      final _CachedNode? node = _byFsId[id];
      if (node == null) {
        throw const CoreException(
          code: 'not_found',
          message: '文件不存在或列表已过期，请刷新后重试',
          retryable: false,
        );
      }
      nodes.add(node);
    }

    final String dest = normalizeRemotePath(destPath);
    final List<rust.FileOperationItemInput> inputs = <rust.FileOperationItemInput>[
      for (final _CachedNode node in nodes)
        rust.FileOperationItemInput(
          path: node.path,
          dest: dest,
          newname: _baseName(node.path),
        ),
    ];
    final rust.FileOperationResultDto raw = await guardFfi(
      () => isCopy
          ? _api.copyFiles(items: inputs, ondup: policy.ondup)
          : _api.moveFiles(items: inputs, ondup: policy.ondup),
    );
    final CloudFileOperationResult result = _mapOperationResult(
      raw,
      inputCount: nodes.length,
      policy: policy,
      isCopy: isCopy,
    );
    if (!isCopy) {
      _updateCacheAfterMove(
        nodes: nodes,
        raw: raw,
        result: result,
      );
    }
    return result;
  }

  static String _baseName(String normalizedPath) {
    final int slash = normalizedPath.lastIndexOf('/');
    return slash < 0 ? normalizedPath : normalizedPath.substring(slash + 1);
  }

  CloudFileOperationResult _mapOperationResult(
    rust.FileOperationResultDto raw, {
    required int inputCount,
    required CloudFileConflictPolicy policy,
    required bool isCopy,
  }) {
    final String kind = raw.kind.trim().toLowerCase();
    final List<CloudFileFailedItem> failed = List<CloudFileFailedItem>.unmodifiable(
      <CloudFileFailedItem>[
        for (final rust.FileOperationFailedItemDto item in raw.failedItems)
          CloudFileFailedItem(
            from: item.from,
            to: item.to,
            errorCode: item.errorCode,
            isDir: item.isDir,
          ),
      ],
    );
    final String fallbackMessage = isCopy ? '复制失败' : '移动失败';
    final String rawMessage = raw.message?.trim() ?? '';
    if (kind != 'success' && kind != 'failed') {
      throw CoreException(
        code: isCopy ? 'copy_failed' : 'move_failed',
        message: rawMessage.isEmpty ? fallbackMessage : rawMessage,
        retryable: false,
      );
    }
    if (failed.isEmpty && kind == 'failed') {
      throw CoreException(
        code: isCopy ? 'copy_failed' : 'move_failed',
        message: rawMessage.isEmpty ? fallbackMessage : rawMessage,
        retryable: false,
      );
    }
    final int total = raw.total > 0 ? raw.total : inputCount;
    int succeeded;
    if (failed.isEmpty) {
      // Success with no failed items: all total items completed.
      succeeded = total < 0 ? 0 : total;
    } else {
      // Partial/failure details: unlisted items default to success; clamp.
      succeeded = total - failed.length;
      if (succeeded < 0) succeeded = 0;
      if (succeeded > total) succeeded = total;
    }
    final List<CloudFileOperationItem> items =
        List<CloudFileOperationItem>.unmodifiable(<CloudFileOperationItem>[
          for (final rust.FileOperationItemRefDto ref in raw.items)
            CloudFileOperationItem(from: ref.from, to: ref.to),
        ]);
    return CloudFileOperationResult(
      total: total < 0 ? 0 : total,
      succeeded: succeeded,
      failedItems: failed,
      items: items,
      message: raw.message,
      errno: raw.errno,
      taskErrno: raw.taskErrno,
      stillRunning: raw.stillRunning,
      policy: policy,
    );
  }

  void _updateCacheAfterMove({
    required List<_CachedNode> nodes,
    required rust.FileOperationResultDto raw,
    required CloudFileOperationResult result,
  }) {
    // Failed source paths must stay cached so a retry can still resolve them.
    final List<String> failedPaths = <String>[
      for (final CloudFileFailedItem failed in result.failedItems)
        normalizeRemotePath(failed.from),
    ];
    bool isFailedSource(_CachedNode node) => failedPaths.any(
      (String failed) =>
          failed == node.path || failed.startsWith('${node.path}/'),
    );

    for (final rust.FileOperationItemRefDto ref in raw.items) {
      final String from = normalizeRemotePath(ref.from);
      final String to = normalizeRemotePath(ref.to);
      if (from == to) continue;
      if (failedPaths.any(
        (String failed) => failed == from || from.startsWith('$failed/'),
      )) {
        continue;
      }
      final _CachedNode? destinationNode = _byFsId[_idByPath[to]];
      if (destinationNode != null &&
          destinationNode.path == to &&
          !(to == from || to.startsWith('$from/'))) {
        // Overwritten destination ids are no longer valid.
        _evictCachedSubtree(destinationNode);
      }
      _moveCachedSubtree(from, to);
    }
    if (raw.items.isEmpty) {
      // No server-confirmed from→to pairs: evict only non-failed moved sources
      // so stale ids cannot be reused; failed sources remain retryable.
      for (final _CachedNode node in nodes) {
        if (!isFailedSource(node)) _evictCachedSubtree(node);
      }
    }
  }

  // ---------------------------------------------------------------------------
  // FilesRepository
  // ---------------------------------------------------------------------------

  CoreException _invalidPage(String detail) => CoreException(
    code: 'invalid_argument',
    message: detail,
    retryable: false,
  );

  void _validatePageArguments({
    required int page,
    required int size,
    required String sizeName,
  }) {
    if (page < 1) throw _invalidPage('分页页码必须大于等于 1');
    if (size < 1) throw _invalidPage('$sizeName 必须大于等于 1');
  }

  @override
  Future<DirectoryListing> listDirectory(String folderId) {
    return listDirectoryPage(folderId, page: 1);
  }

  @override
  Future<DirectoryListing> listDirectoryPage(
    String folderId, {
    required int page,
    int pageSize = kFilesPageSize,
  }) async {
    _validatePageArguments(
      page: page,
      size: pageSize,
      sizeName: '每页数量 pageSize',
    );
    final _FolderTarget target = _resolveFolder(folderId);
    final rust.FileListDto response = await guardFfi(
      () => _api.listFiles(dir: target.path, page: page, pageSize: pageSize),
    );

    final String dirPath = normalizeRemotePath(
      response.dir.isEmpty ? target.path : response.dir,
    );
    // Core is authoritative for the directory path. If it differs from the
    // requested path, keep the cached fsId ↔ path pair consistent.
    if (dirPath != target.path) {
      final _CachedNode? cached = _byFsId[target.id];
      if (cached != null) _remember(cached.fsId, dirPath, isDir: true);
    }
    final String dirId = _idForPath(dirPath);

    final List<FileEntry> entries = <FileEntry>[];
    for (final rust.FileItemDto item in response.items) {
      _remember(item.fsId, item.path, isDir: item.isDir);
      entries.add(mapFileItemToEntry(item, parentId: dirId, location: dirPath));
    }

    final int effectiveTotal = response.total < entries.length
        ? entries.length
        : response.total;
    return DirectoryListing(
      folderId: dirId,
      fsId: dirId == FilesRepository.rootFolderId || dirId == '/'
          ? 0
          : (int.tryParse(dirId) ?? 0),
      breadcrumbs: _breadcrumbsFor(dirPath),
      entries: entries,
      page: response.page < 1 ? page : response.page,
      total: effectiveTotal,
      hasMore: response.hasMore,
    );
  }

  @override
  Future<String> remotePathForFolder(String folderId) async {
    // Resolved entirely from the repository's folder cache / path rules; no
    // extra FFI round-trip is needed.
    return _resolveFolder(folderId).path;
  }

  @override
  Future<List<FileEntry>> search(String query) async {
    final FileSearchPage page = await searchPage(query, page: 1);
    return page.entries;
  }

  @override
  Future<FileSearchPage> searchPage(
    String query, {
    required int page,
    int num = kFilesPageSize,
  }) async {
    _validatePageArguments(page: page, size: num, sizeName: '每页数量 num');
    final String key = query.trim();
    if (key.isEmpty) {
      return FileSearchPage(
        entries: const <FileEntry>[],
        hasMore: false,
        page: page,
      );
    }
    final rust.FileSearchDto response = await guardFfi(
      () => _api.searchFiles(key: key, page: page, num: num),
    );
    final List<FileEntry> results = <FileEntry>[];
    for (final rust.FileItemDto item in response.items) {
      _remember(item.fsId, item.path, isDir: item.isDir);
      final String parent = remoteParentPath(item.path);
      results.add(mapFileItemToEntry(item, parentId: parent, location: parent));
    }
    return FileSearchPage(
      entries: List<FileEntry>.unmodifiable(results),
      hasMore: response.hasMore,
      page: page,
    );
  }

  @override
  Future<void> rename(String fileId, String newName) async {
    final _CachedNode? node = _byFsId[fileId.trim()];
    if (node == null) {
      throw const CoreException(
        code: 'not_found',
        message: '文件不存在或列表已过期，请刷新后重试',
        retryable: false,
      );
    }
    final rust.FileOperationResultDto result = await guardFfi(
      () => _api.renameFile(path: node.path, newname: newName, id: node.fsId),
    );
    if (result.kind != 'success' || result.failedItems.isNotEmpty) {
      final String rawMessage = result.message?.trim() ?? '';
      throw CoreException(
        code: 'rename_failed',
        message: rawMessage.isEmpty ? '重命名失败' : rawMessage,
        retryable: false,
      );
    }

    // Prefer the server-confirmed destination; otherwise derive it locally.
    String newPath = '';
    for (final rust.FileOperationItemRefDto ref in result.items) {
      if (normalizeRemotePath(ref.from) == node.path) {
        newPath = normalizeRemotePath(ref.to);
        break;
      }
    }
    if (newPath.isEmpty) {
      newPath = normalizeRemotePath(
        remoteChildPath(remoteParentPath(node.path), newName),
      );
    }
    if (newPath != node.path) _moveCachedSubtree(node.path, newPath);
  }

  @override
  Future<void> delete(List<String> fileIds) async {
    if (fileIds.isEmpty) return;

    final Map<String, _CachedNode> targets = <String, _CachedNode>{};
    for (final String rawId in fileIds) {
      final String id = rawId.trim();
      final _CachedNode? node = _byFsId[id];
      if (node == null) {
        throw const CoreException(
          code: 'not_found',
          message: '文件不存在或列表已过期，请刷新后重试',
          retryable: false,
        );
      }
      targets[node.id] = node;
    }

    final Set<String> seenPaths = <String>{};
    final List<String> paths = <String>[];
    for (final _CachedNode node in targets.values) {
      if (seenPaths.add(node.path)) paths.add(node.path);
    }

    final rust.DeleteFilesResultDto result = await guardFfi(
      () => _api.deleteFiles(paths: paths),
    );
    final Set<String> failedPaths = result.failedPaths
        .map(normalizeRemotePath)
        .toSet();
    bool isFailed(_CachedNode node) => failedPaths.any(
      (String failed) =>
          failed == node.path || failed.startsWith('${node.path}/'),
    );

    // Successful deletes must not stay reusable from the id cache.
    for (final _CachedNode node in targets.values) {
      if (!isFailed(node)) _evictCachedSubtree(node);
    }

    if (failedPaths.isNotEmpty) {
      final bool allFailed = targets.values.every(isFailed);
      final String listed = result.failedPaths.join('、');
      throw CoreException(
        code: 'delete_failed',
        message: allFailed ? '删除失败：$listed' : '部分项目删除失败：$listed',
        retryable: false,
      );
    }
  }

  @override
  Future<void> createFolder(String parentId, String name) async {
    final String folderName = name.trim();
    if (folderName.isEmpty) {
      throw const CoreException(
        code: 'invalid_name',
        message: '文件夹名称不能为空',
        retryable: false,
      );
    }
    final _FolderTarget parent = _resolveFolder(parentId);
    final String path = remoteChildPath(parent.path, folderName);
    final rust.CreateFolderResultDto result = await guardFfi(
      () => _api.createFolder(path: path),
    );
    _remember(
      result.fsId,
      result.path.isEmpty ? path : result.path,
      isDir: true,
    );
  }
}
