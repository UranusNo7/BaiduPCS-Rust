import 'dart:async';

import 'demo_scenario.dart';
import 'models.dart';
import 'remote_paths.dart';
import 'repositories.dart';

int _mb(num value) => (value * 1024 * 1024).round();
double _mbps(num value) => value * 1024 * 1024;

typedef FakeUploadFileEnqueueCall = ({
  List<String> localPaths,
  String remoteDirectory,
  bool encrypt,
  String? conflictStrategy,
  bool? skipRapidUpload,
});

typedef FakeUploadFolderEnqueueCall = ({
  String localFolder,
  String remoteFolder,
  bool encrypt,
  String? conflictStrategy,
  bool? skipRapidUpload,
});

const CoreException _demoUnavailable = CoreException(
  code: 'DEMO_UNAVAILABLE',
  message: '示例 Core 暂时不可用',
  retryable: true,
);

/// A tiny in-memory "Core" used while the real FFI bridge is being built.
///
/// It owns all mutable demo state (nodes + transfer tasks) so mutations made
/// from the Files page are immediately visible on the Transfers page. Each
/// instance represents one demo scenario; when the scenario changes the
/// repository providers rebuild and this data resets to its seed.
class FakeBackend
    implements
        FilesRepository,
        PagedFilesRepository,
        CloudFileOperationsRepository,
        BatchUploadsRepository,
        BatchDownloadsRepository {
  FakeBackend({
    this.scenario = DemoScenario.normal,
    this.latency = const Duration(milliseconds: 420),
    List<TransferTask>? extraTasks,
    List<FileEntry>? extraEntries,
    this.defaultPageSize = kFilesPageSize,
  }) : _nodes = scenario == DemoScenario.empty ? <_StoredNode>[] : _seedNodes(),
       _tasks = scenario == DemoScenario.empty
           ? <TransferTask>[]
           : _seedTasks() {
    _rememberedSpeeds['dl-3'] = _mbps(3.8);
    _rememberedSpeeds['up-3'] = _mbps(1.2);
    // Test / opt-in demo folder-download tasks. Default seeds stay unchanged
    // so existing demo counts and tests remain stable.
    if (extraTasks != null && extraTasks.isNotEmpty) {
      _tasks.insertAll(0, extraTasks);
    }
    for (final TransferTask task in _tasks) {
      if (task.kind == TransferKind.download &&
          !task.isFolder &&
          task.status == TransferStatus.completed) {
        localDownloadFiles.add(task.id);
      }
    }
    // Test/opt-in extra files or folders (e.g. to exercise multi-page lists
    // and searches). Default seeds are untouched, so existing exact-count
    // assertions remain stable.
    if (extraEntries != null) {
      for (final FileEntry entry in extraEntries) {
        _nodes.add(
          _StoredNode(
            id: entry.id,
            parentId: entry.parentId,
            name: entry.name,
            kind: entry.kind,
            size: entry.size,
            modifiedAt: entry.modifiedAt,
          ),
        );
      }
    }
  }

  final DemoScenario scenario;
  final Duration latency;
  final int defaultPageSize;
  final List<_StoredNode> _nodes;
  final List<TransferTask> _tasks;
  final Map<String, double> _rememberedSpeeds = <String, double>{};
  int _nextId = 100;

  /// Recorded upload enqueue arguments for tests.
  final List<FakeUploadFileEnqueueCall> uploadFileEnqueueCalls =
      <FakeUploadFileEnqueueCall>[];
  final List<FakeUploadFolderEnqueueCall> uploadFolderEnqueueCalls =
      <FakeUploadFolderEnqueueCall>[];
  int clearCompletedUploadsCalls = 0;
  int clearFailedUploadsCalls = 0;

  /// Recorded upload batch calls (normalized unique ids, in request order).
  final List<({UploadBatchAction action, List<String> taskIds})> batchCalls =
      <({UploadBatchAction action, List<String> taskIds})>[];

  /// Per-task scripted failures (persistent until removed): the task keeps its
  /// current state and its batch result item has `success: false` with this
  /// reason. Succeeding tasks in the same call still mutate normally.
  final Map<String, String> batchFailureReasons = <String, String>{};

  /// When non-null, the next/all batch calls return this canned response
  /// without changing task state (useful for custom/partial result tests).
  /// Clear it to resume scripted state mutations.
  UploadBatchResult? batchResultOverride;

  /// When non-null, batch calls throw this after being recorded and before any
  /// task mutation (clear it to retry). Simulates an overall Core failure.
  CoreException? batchError;

  /// Optional async gate awaited by every batch call while non-null, allowing
  /// deterministic in-flight/busy tests without wall-clock timers.
  Completer<void>? batchGate;

  /// Recorded download batch calls (normalized unique ids, request order).
  /// [deleteFiles] is the effective bool sent to Core (false for pause/resume
  /// and for delete when the caller omitted/null).
  final List<
    ({DownloadBatchAction action, List<String> taskIds, bool deleteFiles})
  > downloadBatchCalls =
      <
        ({
          DownloadBatchAction action,
          List<String> taskIds,
          bool deleteFiles,
        })
      >[];

  /// Per-task scripted download batch failures (persistent until removed).
  /// Failed ids keep their task state and are never mutated.
  final Map<String, String> downloadBatchFailureReasons =
      <String, String>{};

  /// Canned download batch response; when non-null it is returned without
  /// mutating task state.
  DownloadBatchResult? downloadBatchResultOverride;

  /// Scripted overall download batch failure (state/list untouched).
  CoreException? downloadBatchError;

  /// Optional gate for deterministic in-flight download batch tests.
  Completer<void>? downloadBatchGate;

  /// Simulated local output files for completed file-download tasks (keyed by
  /// task id). A completed task's id stays here when its record is deleted with
  /// `deleteFiles=false`, and is removed when `deleteFiles=true`.
  final Set<String> localDownloadFiles = <String>{};

  /// Completed file-download task ids whose simulated local output was removed
  /// because a batch delete requested `deleteFiles=true`.
  final List<String> deletedLocalFiles = <String>[];

  int scanStatusCalls = 0;
  int cancelScanCalls = 0;
  final Map<String, UploadScanStatus> _scanStatuses =
      <String, UploadScanStatus>{};
  final Map<String, int> _scanPollCounts = <String, int>{};
  final Set<String> _scriptedScanIds = <String>{};
  final List<({String folderId, int page, int pageSize})>
  listDirectoryPageHistory = <({String folderId, int page, int pageSize})>[];
  final List<({String query, int page, int num})> searchPageHistory =
      <({String query, int page, int num})>[];

  /// Recorded cloud copy/move calls (kind, raw ids, raw dest path, policy).
  final List<
    ({
      CloudFileOperationKind kind,
      List<String> fileIds,
      String destPath,
      CloudFileConflictPolicy policy,
    })
  >
  fileOperationCalls =
      <
        ({
          CloudFileOperationKind kind,
          List<String> fileIds,
          String destPath,
          CloudFileConflictPolicy policy,
        })
      >[];

  /// Optional test hooks: a scripted error is thrown after recording the call
  /// (before any mutation); a gate holds the call pending without timers.
  CoreException? fileOperationError;
  Completer<void>? fileOperationGate;

  // ---------------------------------------------------------------------------
  // Shared helpers
  // ---------------------------------------------------------------------------

  Future<void> _delay() async {
    if (latency > Duration.zero) {
      await Future<void>.delayed(latency);
    }
  }

  void _ensureReady() {
    if (scenario == DemoScenario.error) throw _demoUnavailable;
  }

  // ---------------------------------------------------------------------------
  // Files
  // ---------------------------------------------------------------------------

  CoreException _invalidPageArgument(String message) => CoreException(
    code: 'invalid_argument',
    message: message,
    retryable: false,
  );

  void _validatePageArguments({
    required int page,
    required int size,
    required String sizeName,
  }) {
    if (page < 1) {
      throw _invalidPageArgument('分页页码必须大于等于 1');
    }
    if (size < 1) {
      throw _invalidPageArgument('$sizeName 必须大于等于 1');
    }
  }

  @override
  Future<DirectoryListing> listDirectory(String folderId) {
    return listDirectoryPage(folderId, page: 1, pageSize: defaultPageSize);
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
    await _delay();
    _ensureReady();
    listDirectoryPageHistory.add((
      folderId: folderId,
      page: page,
      pageSize: pageSize,
    ));

    if (folderId != 'root') {
      final _StoredNode? folder = _findNode(folderId);
      if (folder == null || !folder.isFolder) {
        throw const CoreException(
          code: 'NOT_FOUND',
          message: '文件夹不存在或已被删除',
          retryable: false,
        );
      }
    }

    final children =
        _nodes.where((_StoredNode node) => node.parentId == folderId).toList()
          ..sort(_compareNodes);
    final int total = children.length;
    final int start = (page - 1) * pageSize;
    final List<_StoredNode> pageChildren;
    if (start >= total) {
      pageChildren = const <_StoredNode>[];
    } else {
      final int end = start + pageSize > total ? total : start + pageSize;
      pageChildren = children.sublist(start, end);
    }

    return DirectoryListing(
      folderId: folderId,
      fsId: _fsIdForFolder(folderId),
      breadcrumbs: _breadcrumbsFor(folderId),
      entries: pageChildren.map(_entryFor).toList(growable: false),
      page: page,
      total: total,
      hasMore: start + pageChildren.length < total,
    );
  }

  @override
  Future<String> remotePathForFolder(String folderId) async {
    _ensureReady();
    if (folderId == 'root') return '/';
    final _StoredNode? folder = _findNode(folderId);
    if (folder == null || !folder.isFolder) {
      throw const CoreException(
        code: 'NOT_FOUND',
        message: '文件夹不存在或已被删除',
        retryable: false,
      );
    }
    return _pathOf(folder);
  }

  /// Stable fake numeric fs_id for a folder: root is 0 (Core convention),
  /// each non-root folder gets 1000 + its seed/index position.
  int _fsIdForFolder(String folderId) {
    if (folderId == 'root') return 0;
    final int index = _nodes.indexWhere(
      (_StoredNode node) => node.id == folderId && node.isFolder,
    );
    return index < 0 ? 0 : 1000 + index;
  }

  @override
  Future<List<FileEntry>> search(String query) async {
    final FileSearchPage page = await searchPage(
      query,
      page: 1,
      num: defaultPageSize,
    );
    return page.entries;
  }

  @override
  Future<FileSearchPage> searchPage(
    String query, {
    required int page,
    int num = kFilesPageSize,
  }) async {
    _validatePageArguments(page: page, size: num, sizeName: '每页数量 num');
    await _delay();
    _ensureReady();
    final String needle = query.trim().toLowerCase();
    searchPageHistory.add((query: query, page: page, num: num));

    if (needle.isEmpty) {
      return FileSearchPage(
        entries: const <FileEntry>[],
        hasMore: false,
        page: page,
      );
    }

    final matches =
        _nodes
            .where(
              (_StoredNode node) => node.name.toLowerCase().contains(needle),
            )
            .toList()
          ..sort(_compareNodes);
    final int total = matches.length;
    final int start = (page - 1) * num;
    final List<_StoredNode> pageMatches;
    if (start >= total) {
      pageMatches = const <_StoredNode>[];
    } else {
      final int end = start + num > total ? total : start + num;
      pageMatches = matches.sublist(start, end);
    }
    return FileSearchPage(
      entries: pageMatches.map(_entryFor).toList(growable: false),
      hasMore: start + pageMatches.length < total,
      page: page,
    );
  }

  @override
  Future<void> rename(String fileId, String newName) async {
    await _delay();
    _ensureReady();

    final String name = newName.trim();
    if (name.isEmpty) {
      throw const CoreException(
        code: 'INVALID_NAME',
        message: '名称不能为空',
        retryable: false,
      );
    }
    final _StoredNode? node = _findNode(fileId);
    if (node == null) {
      throw const CoreException(
        code: 'NOT_FOUND',
        message: '项目不存在或已被删除',
        retryable: false,
      );
    }
    if (node.name == name) return;
    _ensureUniqueName(node.parentId, name, exceptId: node.id);
    node.name = name;
  }

  @override
  Future<void> delete(List<String> fileIds) async {
    await _delay();
    _ensureReady();

    final Set<String> toRemove = <String>{};
    void collect(String id) {
      final _StoredNode? node = _findNode(id);
      if (node == null || !toRemove.add(id)) return;
      if (node.isFolder) {
        for (final _StoredNode child
            in _nodes.where((_StoredNode n) => n.parentId == id).toList()) {
          collect(child.id);
        }
      }
    }

    for (final String id in fileIds) {
      collect(id);
    }
    _nodes.removeWhere((_StoredNode node) => toRemove.contains(node.id));
  }

  @override
  Future<void> createFolder(String parentId, String name) async {
    await _delay();
    _ensureReady();

    final String folderName = name.trim();
    if (folderName.isEmpty) {
      throw const CoreException(
        code: 'INVALID_NAME',
        message: '名称不能为空',
        retryable: false,
      );
    }
    if (parentId != 'root') {
      final _StoredNode? parent = _findNode(parentId);
      if (parent == null || !parent.isFolder) {
        throw const CoreException(
          code: 'NOT_FOUND',
          message: '上级文件夹不存在',
          retryable: false,
        );
      }
    }
    _ensureUniqueName(parentId, folderName);
    _nodes.add(
      _StoredNode(
        id: 'folder-local-${_nextId++}',
        parentId: parentId,
        name: folderName,
        kind: FileKind.folder,
        size: 0,
        modifiedAt: DateTime.now(),
      ),
    );
  }

  @override
  Future<CloudFileOperationResult> copyFiles(
    List<String> fileIds, {
    required String destPath,
    required CloudFileConflictPolicy policy,
  }) {
    return _operateCloudFiles(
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
    return _operateCloudFiles(
      fileIds,
      destPath: destPath,
      policy: policy,
      kind: CloudFileOperationKind.move,
    );
  }

  Future<CloudFileOperationResult> _operateCloudFiles(
    List<String> fileIds, {
    required String destPath,
    required CloudFileConflictPolicy policy,
    required CloudFileOperationKind kind,
  }) async {
    final bool isCopy = kind == CloudFileOperationKind.copy;
    fileOperationCalls.add((
      kind: kind,
      fileIds: List<String>.unmodifiable(fileIds),
      destPath: destPath,
      policy: policy,
    ));
    await _delay();
    _ensureReady();
    final CoreException? scripted = fileOperationError;
    if (scripted != null) throw scripted;
    final Completer<void>? gate = fileOperationGate;
    if (gate != null) await gate.future;

    if (fileIds.isEmpty) {
      return CloudFileOperationResult(
        total: 0,
        succeeded: 0,
        failedItems: const <CloudFileFailedItem>[],
        policy: policy,
      );
    }

    final String normalizedDest = normalizeRemotePath(destPath);
    final _StoredNode? destFolder = normalizedDest == '/'
        ? null
        : _findFolderByPath(normalizedDest);
    if (normalizedDest != '/' && destFolder == null) {
      throw const CoreException(
        code: 'not_found',
        message: '目标文件夹不存在或已被删除，请刷新后重试',
        retryable: false,
      );
    }
    final String destParentId = normalizedDest == '/' ? 'root' : destFolder!.id;

    // Resolve sources (dedupe id preserving order) before any mutation.
    final List<_StoredNode> sources = <_StoredNode>[];
    final Set<String> seenIds = <String>{};
    for (final String rawId in fileIds) {
      final String id = rawId.trim();
      if (!seenIds.add(id)) continue;
      final _StoredNode? source = _findNode(id);
      if (source == null) {
        throw const CoreException(
          code: 'not_found',
          message: '项目不存在或已被删除',
          retryable: false,
        );
      }
      sources.add(source);
    }

    final String operationWord = isCopy ? '复制' : '移动';
    for (final _StoredNode source in sources) {
      if (source.parentId == destParentId) {
        throw CoreException(
          code: 'invalid_argument',
          message: '不能$operationWord到原文件夹，请选择其他目标文件夹',
          retryable: false,
        );
      }
      if (source.isFolder && destFolder != null) {
        String? cursor = destFolder.id;
        while (cursor != null && cursor != 'root') {
          if (cursor == source.id) {
            throw CoreException(
              code: 'invalid_argument',
              message: isCopy
                  ? '不能复制文件夹到自身或其子文件夹'
                  : '不能移动文件夹到自身或其子文件夹',
              retryable: false,
            );
          }
          cursor = _findNode(cursor)?.parentId;
        }
      }
      if (policy == CloudFileConflictPolicy.overwrite) {
        final _StoredNode? existing = _findConflictChild(
          destParentId,
          source.name,
        );
        if (existing != null && _isSelfOrAncestor(existing, source)) {
          throw const CoreException(
            code: 'invalid_argument',
            message: '不能覆盖包含源项目的同名文件夹，请重新选择目标',
            retryable: false,
          );
        }
      }
    }

    final Map<String, String> originalPaths = <String, String>{
      for (final _StoredNode source in sources) source.id: _pathOf(source),
    };
    final List<CloudFileOperationItem> items = <CloudFileOperationItem>[];
    final List<CloudFileFailedItem> failedItems = <CloudFileFailedItem>[];

    for (final _StoredNode source in sources) {
      final String fromPath = originalPaths[source.id]!;
      final String intendedTo = remoteChildPath(normalizedDest, source.name);
      _StoredNode? conflict = _findConflictChild(destParentId, source.name);
      if (conflict != null && policy == CloudFileConflictPolicy.skipExisting) {
        failedItems.add(
          CloudFileFailedItem(
            from: fromPath,
            to: intendedTo,
            errorCode: -8,
            isDir: source.isFolder,
          ),
        );
        continue;
      }
      if (conflict != null && policy == CloudFileConflictPolicy.overwrite) {
        _removeSubtree(conflict.id);
        conflict = null;
      }
      String targetName = source.name;
      if (policy == CloudFileConflictPolicy.keepBoth) {
        targetName = _uniqueChildName(
          destParentId,
          source.name,
          isFolder: source.isFolder,
        );
      }
      String toPath;
      if (isCopy) {
        final String cloneId = _cloneSubtree(
          source,
          parentId: destParentId,
          name: targetName,
        );
        toPath = _pathOf(_findNode(cloneId)!);
      } else {
        source.parentId = destParentId;
        source.name = targetName;
        toPath = _pathOf(source);
      }
      items.add(CloudFileOperationItem(from: fromPath, to: toPath));
    }

    final int total = sources.length;
    final int succeeded = items.length;
    final String? message = failedItems.isEmpty
        ? null
        : (succeeded == 0 ? '目标目录已有同名项' : '部分项目未完成');
    return CloudFileOperationResult(
      total: total,
      succeeded: succeeded,
      failedItems: List<CloudFileFailedItem>.unmodifiable(failedItems),
      items: List<CloudFileOperationItem>.unmodifiable(items),
      message: message,
      policy: policy,
    );
  }

  _StoredNode? _findFolderByPath(String normalizedPath) {
    for (final _StoredNode node in _nodes) {
      if (node.isFolder && _pathOf(node) == normalizedPath) return node;
    }
    return null;
  }

  _StoredNode? _findConflictChild(String parentId, String name) {
    final String needle = name.toLowerCase();
    for (final _StoredNode node in _nodes) {
      if (node.parentId == parentId && node.name.toLowerCase() == needle) {
        return node;
      }
    }
    return null;
  }

  bool _isSelfOrAncestor(_StoredNode ancestor, _StoredNode node) {
    String? cursor = node.id;
    while (cursor != null && cursor != 'root') {
      if (cursor == ancestor.id) return true;
      cursor = _findNode(cursor)?.parentId;
    }
    return false;
  }

  void _removeSubtree(String id) {
    final Set<String> doomed = <String>{};
    void collect(String current) {
      final _StoredNode? node = _findNode(current);
      if (node == null || !doomed.add(current)) return;
      if (node.isFolder) {
        for (final _StoredNode child
            in _nodes.where((_StoredNode n) => n.parentId == current).toList()) {
          collect(child.id);
        }
      }
    }
    collect(id);
    _nodes.removeWhere((_StoredNode node) => doomed.contains(node.id));
  }

  String _uniqueChildName(
    String parentId,
    String desired, {
    required bool isFolder,
  }) {
    final Set<String> used = _nodes
        .where((_StoredNode node) => node.parentId == parentId)
        .map((_StoredNode node) => node.name.toLowerCase())
        .toSet();
    if (!used.contains(desired.toLowerCase())) return desired;
    String base = desired;
    String extension = '';
    if (!isFolder) {
      final int dot = desired.lastIndexOf('.');
      if (dot > 0 && dot < desired.length - 1) {
        base = desired.substring(0, dot);
        extension = desired.substring(dot);
      }
    }
    for (int index = 1; ; index++) {
      final String candidate = '$base($index)$extension';
      if (!used.contains(candidate.toLowerCase())) return candidate;
    }
  }

  String _cloneSubtree(
    _StoredNode source, {
    required String parentId,
    required String name,
  }) {
    final String newId = source.isFolder
        ? 'folder-copy-${_nextId++}'
        : 'file-copy-${_nextId++}';
    _nodes.add(
      _StoredNode(
        id: newId,
        parentId: parentId,
        name: name,
        kind: source.kind,
        size: source.size,
        modifiedAt: source.modifiedAt,
      ),
    );
    final List<_StoredNode> children = _nodes
        .where((_StoredNode node) => node.parentId == source.id)
        .toList(growable: false);
    for (final _StoredNode child in children) {
      _cloneSubtree(child, parentId: newId, name: child.name);
    }
    return newId;
  }

  _StoredNode? _findNode(String id) {
    for (final _StoredNode node in _nodes) {
      if (node.id == id) return node;
    }
    return null;
  }

  void _ensureUniqueName(String parentId, String name, {String? exceptId}) {
    final String needle = name.toLowerCase();
    final bool conflict = _nodes.any(
      (_StoredNode node) =>
          node.parentId == parentId &&
          node.id != exceptId &&
          node.name.toLowerCase() == needle,
    );
    if (conflict) {
      throw const CoreException(
        code: 'NAME_CONFLICT',
        message: '同一目录下已存在同名项目',
        retryable: false,
      );
    }
  }

  static int _compareNodes(_StoredNode a, _StoredNode b) {
    if (a.isFolder != b.isFolder) return a.isFolder ? -1 : 1;
    final int byModified = b.modifiedAt.compareTo(a.modifiedAt);
    if (byModified != 0) return byModified;
    return a.name.compareTo(b.name);
  }

  List<FolderCrumb> _breadcrumbsFor(String folderId) {
    if (folderId == 'root') return const <FolderCrumb>[];
    final List<FolderCrumb> crumbs = <FolderCrumb>[];
    String? cursor = folderId;
    while (cursor != null && cursor != 'root') {
      final _StoredNode? node = _findNode(cursor);
      if (node == null) break;
      crumbs.insert(0, FolderCrumb(id: node.id, name: node.name));
      cursor = node.parentId;
    }
    return crumbs;
  }

  String _pathOf(_StoredNode node) {
    final List<String> segments = <String>[node.name];
    String parentId = node.parentId;
    while (parentId != 'root') {
      final _StoredNode? parent = _findNode(parentId);
      if (parent == null) break;
      segments.insert(0, parent.name);
      parentId = parent.parentId;
    }
    return '/${segments.join('/')}';
  }

  String _parentPath(String parentId) {
    if (parentId == 'root') return '/';
    final _StoredNode? parent = _findNode(parentId);
    return parent == null ? '/' : _pathOf(parent);
  }

  FileEntry _entryFor(_StoredNode node) {
    return FileEntry(
      id: node.id,
      name: node.name,
      kind: node.kind,
      size: node.isFolder ? 0 : node.size,
      modifiedAt: node.modifiedAt,
      parentId: node.parentId,
      path: _pathOf(node),
      location: _parentPath(node.parentId),
      fsId: node.isFolder
          ? _fsIdForFolder(node.id)
          : 100000 + _nodes.indexOf(node),
    );
  }

  // ---------------------------------------------------------------------------
  // Transfers
  // ---------------------------------------------------------------------------

  Future<List<TransferTask>> listTasks(TransferKind kind) async {
    await _delay();
    _ensureReady();
    return _tasks
        .where((TransferTask task) => task.kind == kind)
        .toList(growable: false);
  }

  Future<TransferTask> pauseTask(String taskId) async {
    await _delay();
    _ensureReady();
    final TransferTask task = _requireTask(taskId);
    if (task.status != TransferStatus.running) {
      throw const CoreException(
        code: 'INVALID_STATE',
        message: '仅运行中的任务可以暂停',
        retryable: false,
      );
    }
    _rememberedSpeeds[task.id] = task.speedBytesPerSecond;
    return _replaceTask(
      task.copyWith(status: TransferStatus.paused, speedBytesPerSecond: 0),
    );
  }

  Future<TransferTask> resumeTask(String taskId) async {
    await _delay();
    _ensureReady();
    final TransferTask task = _requireTask(taskId);
    if (task.status != TransferStatus.paused &&
        task.status != TransferStatus.queued) {
      throw const CoreException(
        code: 'INVALID_STATE',
        message: '仅已暂停或排队中的任务可以继续',
        retryable: false,
      );
    }
    final double speed = _rememberedSpeeds[task.id] ?? _mbps(2.0);
    return _replaceTask(
      task.copyWith(status: TransferStatus.running, speedBytesPerSecond: speed),
    );
  }

  Future<TransferTask> retryTask(String taskId) async {
    await _delay();
    _ensureReady();
    final TransferTask task = _requireTask(taskId);
    if (task.status != TransferStatus.failed) {
      throw const CoreException(
        code: 'INVALID_STATE',
        message: '仅失败的任务可以重试',
        retryable: false,
      );
    }
    if (task.isFolder) {
      // Folder-download retry resumes the failed folder from its existing
      // aggregate progress (FFI retry → resumeFolderDownload).
      return _replaceTask(
        task.copyWith(
          status: TransferStatus.running,
          speedBytesPerSecond: _mbps(2.4),
          clearError: true,
          clearFailureReason: true,
        ),
      );
    }
    return _replaceTask(
      task.copyWith(
        status: TransferStatus.running,
        bytesDone: 0,
        speedBytesPerSecond: _mbps(2.4),
        clearError: true,
      ),
    );
  }

  Future<void> removeTask(String taskId) async {
    await _delay();
    _ensureReady();
    final int index = _tasks.indexWhere(
      (TransferTask task) => task.id == taskId,
    );
    if (index < 0) {
      throw const CoreException(
        code: 'NOT_FOUND',
        message: '任务不存在',
        retryable: false,
      );
    }
    _tasks.removeAt(index);
    _rememberedSpeeds.remove(taskId);
  }

  Future<List<TransferTask>> enqueueDownloads(List<FileEntry> entries) async {
    await _delay();
    _ensureReady();
    if (entries.isEmpty) return const <TransferTask>[];

    final List<TransferTask> created = <TransferTask>[
      for (final FileEntry entry in entries)
        TransferTask(
          id: 'dl-local-${_nextId++}',
          name: entry.name,
          kind: TransferKind.download,
          status: TransferStatus.queued,
          bytesDone: 0,
          bytesTotal: entry.isFolder ? 0 : entry.size,
          speedBytesPerSecond: 0,
          location: r'D:\BaiduPCS\Downloads',
        ),
    ];
    // Newest first, so the freshly queued jobs are immediately visible.
    _tasks.insertAll(0, created);
    return List<TransferTask>.unmodifiable(created);
  }

  Future<UploadFilesResult> enqueueUploadFiles({
    required List<String> localPaths,
    required String remoteDirectory,
    bool encrypt = false,
    String? conflictStrategy,
    bool? skipRapidUpload,
  }) async {
    await _delay();
    _ensureReady();
    uploadFileEnqueueCalls.add((
      localPaths: List<String>.unmodifiable(localPaths),
      remoteDirectory: remoteDirectory,
      encrypt: encrypt,
      conflictStrategy: conflictStrategy,
      skipRapidUpload: skipRapidUpload,
    ));
    final List<String> created = <String>[];
    final List<UploadFailure> failures = <UploadFailure>[];
    final Set<String> seen = <String>{};
    for (final String raw in localPaths) {
      final String localPath = raw.trim();
      if (localPath.isEmpty || !seen.add(localPath)) continue;
      final String fileName = localBaseName(localPath);
      if (fileName.isEmpty) {
        failures.add(UploadFailure(fileName: localPath, message: '无法识别本地文件名'));
        continue;
      }
      final String id = 'up-local-${_nextId++}';
      _tasks.insert(
        0,
        TransferTask(
          id: id,
          name: fileName,
          kind: TransferKind.upload,
          status: TransferStatus.queued,
          bytesDone: 0,
          bytesTotal: 0,
          speedBytesPerSecond: 0,
          location: remoteChildPath(remoteDirectory, fileName),
          encryptEnabled: encrypt,
        ),
      );
      created.add(id);
    }
    return UploadFilesResult(
      createdTaskIds: List<String>.unmodifiable(created),
      failures: List<UploadFailure>.unmodifiable(failures),
    );
  }

  Future<String> enqueueFolderUpload({
    required String localFolder,
    required String remoteFolder,
    bool encrypt = false,
    String? conflictStrategy,
    bool? skipRapidUpload,
  }) async {
    await _delay();
    _ensureReady();
    final String folderName = localBaseName(localFolder);
    if (folderName.isEmpty) {
      throw const CoreException(
        code: 'invalid_argument',
        message: '无法识别所选文件夹名称',
        retryable: false,
      );
    }
    uploadFolderEnqueueCalls.add((
      localFolder: localFolder,
      remoteFolder: remoteFolder,
      encrypt: encrypt,
      conflictStrategy: conflictStrategy,
      skipRapidUpload: skipRapidUpload,
    ));
    final int scanNumber = _nextId++;
    _tasks.insert(
      0,
      TransferTask(
        id: 'up-folder-$scanNumber',
        name: folderName,
        kind: TransferKind.upload,
        status: TransferStatus.queued,
        bytesDone: 0,
        bytesTotal: 0,
        speedBytesPerSecond: 0,
        location: normalizeRemotePath(remoteFolder),
        encryptEnabled: encrypt,
      ),
    );
    final String scanId = 'scan-local-$scanNumber';
    _scanStatuses[scanId] = UploadScanStatus(
      scanTaskId: scanId,
      status: 'scanning',
      scannedFiles: 1,
      createdTasks: 1,
      skippedDuplicates: 0,
      totalSize: _mb(1.5),
    );
    _scanPollCounts[scanId] = 0;
    return scanId;
  }

  Future<UploadScanStatus> getScanStatus({required String scanTaskId}) async {
    await _delay();
    _ensureReady();
    scanStatusCalls++;
    final UploadScanStatus? info = _scanStatuses[scanTaskId];
    if (info == null) {
      throw CoreException(
        code: 'not_found',
        message: '扫描任务不存在: $scanTaskId',
        retryable: false,
      );
    }
    if (info.normalizedStatus != 'scanning' ||
        _scriptedScanIds.contains(scanTaskId)) {
      return info;
    }
    final int polls = _scanPollCounts[scanTaskId] ?? 0;
    _scanPollCounts[scanTaskId] = polls + 1;
    final UploadScanStatus next;
    if (polls == 0) {
      next = info.copyWith(
        scannedFiles: 3,
        createdTasks: 2,
        skippedDuplicates: 1,
        totalSize: _mb(2.5),
      );
    } else {
      next = info.copyWith(
        status: 'completed',
        scannedFiles: 4,
        createdTasks: 3,
        skippedDuplicates: 1,
        totalSize: _mb(3.5),
      );
    }
    _scanStatuses[scanTaskId] = next;
    return next;
  }

  Future<void> cancelScan({required String scanTaskId}) async {
    await _delay();
    _ensureReady();
    cancelScanCalls++;
    final UploadScanStatus? info = _scanStatuses[scanTaskId];
    if (info == null) {
      throw CoreException(
        code: 'not_found',
        message: '扫描任务不存在: $scanTaskId',
        retryable: false,
      );
    }
    _scanStatuses[scanTaskId] = info.copyWith(status: 'cancelled');
  }

  /// Test helper: script the status returned by [getScanStatus] for [scanId].
  void setScanStatus(UploadScanStatus status) {
    _scanStatuses[status.scanTaskId] = status;
    _scanPollCounts[status.scanTaskId] = 0;
    _scriptedScanIds.add(status.scanTaskId);
  }

  Future<int> clearCompletedUploads() async {
    await _delay();
    _ensureReady();
    clearCompletedUploadsCalls++;
    final List<TransferTask> removed = _tasks
        .where(
          (TransferTask task) =>
              task.kind == TransferKind.upload &&
              task.status == TransferStatus.completed,
        )
        .toList(growable: false);
    _tasks.removeWhere(
      (TransferTask task) =>
          task.kind == TransferKind.upload &&
          task.status == TransferStatus.completed,
    );
    for (final TransferTask task in removed) {
      _rememberedSpeeds.remove(task.id);
    }
    return removed.length;
  }

  Future<int> clearFailedUploads() async {
    await _delay();
    _ensureReady();
    clearFailedUploadsCalls++;
    final List<TransferTask> removed = _tasks
        .where(
          (TransferTask task) =>
              task.kind == TransferKind.upload &&
              task.status == TransferStatus.failed,
        )
        .toList(growable: false);
    _tasks.removeWhere(
      (TransferTask task) =>
          task.kind == TransferKind.upload &&
          task.status == TransferStatus.failed,
    );
    for (final TransferTask task in removed) {
      _rememberedSpeeds.remove(task.id);
    }
    return removed.length;
  }

  // ---------------------------------------------------------------------------
  // Batch uploads (BatchUploadsRepository)
  // ---------------------------------------------------------------------------

  String _coreUploadStatusName(TransferStatus status) => switch (status) {
    TransferStatus.running => 'Uploading',
    TransferStatus.paused => 'Paused',
    TransferStatus.queued => 'Pending',
    TransferStatus.completed => 'Completed',
    TransferStatus.failed => 'Failed',
  };

  Future<UploadBatchResult> _runUploadBatch(
    UploadBatchAction action,
    List<String> rawTaskIds,
  ) async {
    final List<String> taskIds = normalizeUploadBatchTaskIds(rawTaskIds);
    if (taskIds.isEmpty) {
      throw const CoreException(
        code: 'invalid_argument',
        message: '请选择要操作的上传任务',
        retryable: false,
      );
    }
    await _delay();
    _ensureReady();
    batchCalls.add((action: action, taskIds: taskIds));
    final Completer<void>? gate = batchGate;
    if (gate != null) await gate.future;
    final CoreException? overallError = batchError;
    if (overallError != null) throw overallError;
    final UploadBatchResult? canned = batchResultOverride;
    if (canned != null) return canned;

    final List<UploadBatchItem> items = <UploadBatchItem>[];
    for (final String id in taskIds) {
      final String? scriptedFailure = batchFailureReasons[id];
      if (scriptedFailure != null) {
        items.add(
          UploadBatchItem(taskId: id, success: false, error: scriptedFailure),
        );
        continue;
      }
      final int index = _tasks.indexWhere(
        (TransferTask task) =>
            task.id == id && task.kind == TransferKind.upload,
      );
      if (index < 0) {
        items.add(UploadBatchItem(taskId: id, success: false, error: '任务不存在'));
        continue;
      }
      final TransferTask task = _tasks[index];
      switch (action) {
        case UploadBatchAction.pause:
          if (task.status != TransferStatus.running &&
              task.status != TransferStatus.queued) {
            items.add(
              UploadBatchItem(taskId: id, success: false, error: '任务当前状态不支持暂停'),
            );
            continue;
          }
          _rememberedSpeeds[task.id] = task.speedBytesPerSecond;
          _tasks[index] = task.copyWith(
            status: TransferStatus.paused,
            speedBytesPerSecond: 0,
          );
          items.add(UploadBatchItem(taskId: id, success: true));
        case UploadBatchAction.resume:
          if (task.status != TransferStatus.paused &&
              task.status != TransferStatus.failed) {
            items.add(
              UploadBatchItem(
                taskId: id,
                success: false,
                error: '任务当前状态不支持恢复: ${_coreUploadStatusName(task.status)}',
              ),
            );
            continue;
          }
          final double speed = _rememberedSpeeds[task.id] ?? _mbps(2.0);
          _tasks[index] = task.copyWith(
            status: TransferStatus.running,
            speedBytesPerSecond: speed,
            clearError: true,
          );
          items.add(UploadBatchItem(taskId: id, success: true));
        case UploadBatchAction.delete:
          _tasks.removeAt(index);
          _rememberedSpeeds.remove(id);
          items.add(UploadBatchItem(taskId: id, success: true));
      }
    }
    final int successCount = items
        .where((UploadBatchItem item) => item.success)
        .length;
    return UploadBatchResult(
      total: items.length,
      successCount: successCount,
      failedCount: items.length - successCount,
      items: List<UploadBatchItem>.unmodifiable(items),
    );
  }

  @override
  Future<UploadBatchResult> batchPauseUploads(List<String> taskIds) =>
      _runUploadBatch(UploadBatchAction.pause, taskIds);

  @override
  Future<UploadBatchResult> batchResumeUploads(List<String> taskIds) =>
      _runUploadBatch(UploadBatchAction.resume, taskIds);

  @override
  Future<UploadBatchResult> batchDeleteUploads(List<String> taskIds) =>
      _runUploadBatch(UploadBatchAction.delete, taskIds);

  // ---------------------------------------------------------------------------
  // Batch downloads (BatchDownloadsRepository — file tasks only)
  // ---------------------------------------------------------------------------

  String _coreDownloadStatusName(TransferStatus status) => switch (status) {
    TransferStatus.running => 'Downloading',
    TransferStatus.paused => 'Paused',
    TransferStatus.queued => 'Pending',
    TransferStatus.completed => 'Completed',
    TransferStatus.failed => 'Failed',
  };

  Future<DownloadBatchResult> _runDownloadBatch(
    DownloadBatchAction action,
    List<String> rawTaskIds, {
    bool? deleteFiles,
  }) async {
    final List<String> taskIds = normalizeDownloadBatchTaskIds(rawTaskIds);
    final bool resolvedDeleteFiles = deleteFiles ?? false;
    if (taskIds.isEmpty) {
      throw const CoreException(
        code: 'invalid_argument',
        message: '请选择要操作的下载任务',
        retryable: false,
      );
    }
    await _delay();
    _ensureReady();
    downloadBatchCalls.add((
      action: action,
      taskIds: taskIds,
      deleteFiles: resolvedDeleteFiles,
    ));
    final Completer<void>? gate = downloadBatchGate;
    if (gate != null) await gate.future;
    final CoreException? overallError = downloadBatchError;
    if (overallError != null) throw overallError;
    final DownloadBatchResult? canned = downloadBatchResultOverride;
    if (canned != null) return canned;

    final List<DownloadBatchItem> items = <DownloadBatchItem>[];
    for (final String id in taskIds) {
      final String? scriptedFailure = downloadBatchFailureReasons[id];
      if (scriptedFailure != null) {
        items.add(
          DownloadBatchItem(
            taskId: id,
            success: false,
            error: scriptedFailure,
          ),
        );
        continue;
      }
      final int anyIndex = _tasks.indexWhere(
        (TransferTask task) => task.id == id,
      );
      final int index = anyIndex < 0
          ? -1
          : _tasks[anyIndex].kind == TransferKind.download &&
                !_tasks[anyIndex].isFolder
          ? anyIndex
          : -1;
      if (index < 0) {
        // Folder downloads are owned by the folder manager, not this file
        // download manager, so Core reports missing ids (including folders).
        items.add(
          DownloadBatchItem(taskId: id, success: false, error: '任务不存在'),
        );
        continue;
      }
      final TransferTask task = _tasks[index];
      switch (action) {
        case DownloadBatchAction.pause:
          if (task.status != TransferStatus.running &&
              task.status != TransferStatus.queued) {
            items.add(
              DownloadBatchItem(taskId: id, success: false, error: '任务未在下载中'),
            );
            continue;
          }
          _rememberedSpeeds[task.id] = task.speedBytesPerSecond;
          _tasks[index] = task.copyWith(
            status: TransferStatus.paused,
            speedBytesPerSecond: 0,
          );
          items.add(DownloadBatchItem(taskId: id, success: true));
        case DownloadBatchAction.resume:
          if (task.status != TransferStatus.paused &&
              task.status != TransferStatus.failed) {
            items.add(
              DownloadBatchItem(
                taskId: id,
                success: false,
                error:
                    '任务当前状态不支持恢复: ${_coreDownloadStatusName(task.status)}',
              ),
            );
            continue;
          }
          final double speed = _rememberedSpeeds[task.id] ?? _mbps(2.0);
          _tasks[index] = task.copyWith(
            status: TransferStatus.running,
            speedBytesPerSecond: speed,
            clearError: true,
          );
          items.add(DownloadBatchItem(taskId: id, success: true));
        case DownloadBatchAction.delete:
          final bool wasCompleted = task.status == TransferStatus.completed;
          _tasks.removeAt(index);
          _rememberedSpeeds.remove(id);
          if (wasCompleted && resolvedDeleteFiles) {
            localDownloadFiles.remove(id);
            deletedLocalFiles.add(id);
          }
          items.add(DownloadBatchItem(taskId: id, success: true));
      }
    }
    final int successCount = items
        .where((DownloadBatchItem item) => item.success)
        .length;
    return DownloadBatchResult(
      total: items.length,
      successCount: successCount,
      failedCount: items.length - successCount,
      items: List<DownloadBatchItem>.unmodifiable(items),
    );
  }

  @override
  Future<DownloadBatchResult> batchPauseDownloads(List<String> taskIds) =>
      _runDownloadBatch(DownloadBatchAction.pause, taskIds);

  @override
  Future<DownloadBatchResult> batchResumeDownloads(List<String> taskIds) =>
      _runDownloadBatch(DownloadBatchAction.resume, taskIds);

  @override
  Future<DownloadBatchResult> batchDeleteDownloads(
    List<String> taskIds, {
    bool? deleteFiles,
  }) => _runDownloadBatch(
    DownloadBatchAction.delete,
    taskIds,
    deleteFiles: deleteFiles,
  );

  TransferTask _requireTask(String taskId) {
    for (final TransferTask task in _tasks) {
      if (task.id == taskId) return task;
    }
    throw const CoreException(
      code: 'NOT_FOUND',
      message: '任务不存在或已被移除',
      retryable: false,
    );
  }

  TransferTask _replaceTask(TransferTask updated) {
    final int index = _tasks.indexWhere(
      (TransferTask task) => task.id == updated.id,
    );
    if (index >= 0) _tasks[index] = updated;
    return updated;
  }
}

class _StoredNode {
  _StoredNode({
    required this.id,
    required this.parentId,
    required this.name,
    required this.kind,
    required this.size,
    required this.modifiedAt,
  });

  final String id;
  String parentId;
  String name;
  final FileKind kind;
  final int size;
  final DateTime modifiedAt;

  bool get isFolder => kind == FileKind.folder;
}

List<_StoredNode> _seedNodes() {
  DateTime at(int month, int day, int hour, int minute) =>
      DateTime(2026, month, day, hour, minute);

  _StoredNode folder(
    String id,
    String parentId,
    String name,
    DateTime modifiedAt,
  ) => _StoredNode(
    id: id,
    parentId: parentId,
    name: name,
    kind: FileKind.folder,
    size: 0,
    modifiedAt: modifiedAt,
  );

  _StoredNode file(
    String id,
    String parentId,
    String name,
    FileKind kind,
    int size,
    DateTime modifiedAt,
  ) => _StoredNode(
    id: id,
    parentId: parentId,
    name: name,
    kind: kind,
    size: size,
    modifiedAt: modifiedAt,
  );

  return <_StoredNode>[
    // Root folders
    folder('folder-resources', 'root', '我的资源', at(12, 14, 18, 40)),
    folder('folder-work', 'root', '工作文档', at(12, 13, 9, 15)),
    folder('folder-ingest', 'root', '待整理', at(12, 12, 16, 22)),
    folder('folder-photos', 'root', '旅行照片', at(12, 8, 21, 5)),

    // Root files
    file(
      'file-plan',
      'root',
      '项目计划书.pdf',
      FileKind.pdf,
      _mb(2.4),
      at(12, 14, 10, 30),
    ),
    file(
      'file-annual',
      'root',
      '年度总结与规划.pptx',
      FileKind.presentation,
      _mb(18.6),
      at(12, 12, 17, 45),
    ),
    file(
      'file-expense',
      'root',
      '差旅报销明细.xlsx',
      FileKind.spreadsheet,
      _mb(0.35),
      at(12, 11, 14, 8),
    ),

    // 我的资源
    folder('folder-design', 'folder-resources', '设计稿', at(12, 13, 20, 12)),
    folder('folder-docs', 'folder-resources', '资料收藏', at(12, 7, 11, 30)),
    file(
      'file-cover',
      'folder-resources',
      '封面主视觉.png',
      FileKind.image,
      _mb(6.4),
      at(12, 10, 15, 32),
    ),
    file(
      'file-contract',
      'folder-resources',
      '房屋租赁合同.pdf',
      FileKind.pdf,
      _mb(1.8),
      at(12, 9, 16, 5),
    ),
    file(
      'file-notes',
      'folder-resources',
      '读书笔记.md',
      FileKind.document,
      _mb(0.084),
      at(12, 6, 22, 10),
    ),

    // 我的资源 / 设计稿
    file(
      'file-brand',
      'folder-design',
      '品牌视觉规范.fig',
      FileKind.other,
      _mb(48.2),
      at(12, 13, 21, 10),
    ),
    file(
      'file-icon-src',
      'folder-design',
      'App 图标源文件.zip',
      FileKind.archive,
      _mb(84.5),
      at(12, 12, 18, 45),
    ),
    file(
      'file-mockup',
      'folder-design',
      '界面预览.png',
      FileKind.image,
      _mb(12.1),
      at(12, 11, 14, 20),
    ),

    // 工作文档
    file(
      'file-weekly',
      'folder-work',
      '周报汇总.docx',
      FileKind.document,
      _mb(1.2),
      at(12, 13, 9, 15),
    ),
    file(
      'file-roadmap',
      'folder-work',
      '2027 产品路线图.pptx',
      FileKind.presentation,
      _mb(24.8),
      at(12, 11, 19, 40),
    ),
    file(
      'file-budget',
      'folder-work',
      '2027 预算表.xlsx',
      FileKind.spreadsheet,
      _mb(0.568),
      at(12, 10, 10, 12),
    ),
    file(
      'file-minutes',
      'folder-work',
      '产品评审会议纪要.docx',
      FileKind.document,
      _mb(0.238),
      at(12, 9, 17, 30),
    ),

    // 待整理
    file(
      'file-voice',
      'folder-ingest',
      '会议录音 1215.m4a',
      FileKind.audio,
      _mb(18.4),
      at(12, 12, 15, 50),
    ),

    // 旅行照片
    file(
      'file-vlog',
      'folder-photos',
      '川西自驾 Vlog.mp4',
      FileKind.video,
      _mb(1228.8),
      at(12, 8, 21, 5),
    ),
    file(
      'file-snow',
      'folder-photos',
      '雪山合影.jpg',
      FileKind.image,
      _mb(8.7),
      at(12, 8, 10, 22),
    ),
    file(
      'file-sunset',
      'folder-photos',
      '洱海日落延时.mp4',
      FileKind.video,
      _mb(268),
      at(12, 7, 19, 18),
    ),
    file(
      'file-lake',
      'folder-photos',
      '泸沽湖晨雾.jpg',
      FileKind.image,
      _mb(7.3),
      at(12, 6, 7, 42),
    ),
    file(
      'file-food',
      'folder-photos',
      '古城美食合集.zip',
      FileKind.archive,
      _mb(156),
      at(12, 5, 20, 15),
    ),
  ];
}

List<TransferTask> _seedTasks() {
  return <TransferTask>[
    // Downloads
    TransferTask(
      id: 'dl-1',
      name: '品牌视觉规范.fig',
      kind: TransferKind.download,
      status: TransferStatus.running,
      bytesDone: _mb(29.9),
      bytesTotal: _mb(48.2),
      speedBytesPerSecond: _mbps(8.6),
      location: r'D:\BaiduPCS\Downloads',
    ),
    TransferTask(
      id: 'dl-2',
      name: '旅行照片合集.zip',
      kind: TransferKind.download,
      status: TransferStatus.running,
      bytesDone: _mb(65.5),
      bytesTotal: _mb(156),
      speedBytesPerSecond: _mbps(5.4),
      location: r'D:\BaiduPCS\Downloads',
    ),
    TransferTask(
      id: 'dl-3',
      name: '洱海日落延时.mp4',
      kind: TransferKind.download,
      status: TransferStatus.paused,
      bytesDone: _mb(120.6),
      bytesTotal: _mb(268),
      speedBytesPerSecond: 0,
      location: r'D:\BaiduPCS\Downloads',
    ),
    TransferTask(
      id: 'dl-4',
      name: '2027 产品路线图.pptx',
      kind: TransferKind.download,
      status: TransferStatus.completed,
      bytesDone: _mb(24.8),
      bytesTotal: _mb(24.8),
      speedBytesPerSecond: 0,
      location: r'D:\BaiduPCS\Downloads',
    ),
    TransferTask(
      id: 'dl-5',
      name: 'Ubuntu 24.04 桌面版镜像.iso',
      kind: TransferKind.download,
      status: TransferStatus.failed,
      bytesDone: _mb(1392),
      bytesTotal: _mb(5800),
      speedBytesPerSecond: 0,
      location: r'D:\BaiduPCS\Downloads',
      errorMessage: '下载链接已过期，请重试',
    ),
    TransferTask(
      id: 'dl-6',
      name: '周报汇总.docx',
      kind: TransferKind.download,
      status: TransferStatus.queued,
      bytesDone: 0,
      bytesTotal: _mb(1.2),
      speedBytesPerSecond: 0,
      location: r'D:\BaiduPCS\Downloads',
    ),

    // Uploads
    TransferTask(
      id: 'up-1',
      name: '发布会主视觉.zip',
      kind: TransferKind.upload,
      status: TransferStatus.running,
      bytesDone: _mb(182.4),
      bytesTotal: _mb(240),
      speedBytesPerSecond: _mbps(4.8),
      location: '/我的资源/发布会',
    ),
    TransferTask(
      id: 'up-2',
      name: '产品设计规范 v3.fig',
      kind: TransferKind.upload,
      status: TransferStatus.running,
      bytesDone: _mb(38.4),
      bytesTotal: _mb(48),
      speedBytesPerSecond: _mbps(1.9),
      location: '/我的资源/设计稿',
    ),
    TransferTask(
      id: 'up-3',
      name: '会议录音 1215.m4a',
      kind: TransferKind.upload,
      status: TransferStatus.paused,
      bytesDone: _mb(9.56),
      bytesTotal: _mb(18.4),
      speedBytesPerSecond: 0,
      location: '/我的资源/待整理',
    ),
    TransferTask(
      id: 'up-4',
      name: '周报汇总.docx',
      kind: TransferKind.upload,
      status: TransferStatus.completed,
      bytesDone: _mb(1.2),
      bytesTotal: _mb(1.2),
      speedBytesPerSecond: 0,
      location: '/工作文档',
    ),
    TransferTask(
      id: 'up-5',
      name: '用户访谈记录（第一批）',
      kind: TransferKind.upload,
      status: TransferStatus.queued,
      bytesDone: 0,
      bytesTotal: _mb(86),
      speedBytesPerSecond: 0,
      location: '/我的资源/用户研究',
    ),
  ];
}
