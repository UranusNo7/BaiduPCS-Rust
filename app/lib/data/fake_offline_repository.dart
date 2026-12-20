import 'models.dart';
import 'repositories.dart';

/// Deterministic demo tasks used by fake/demo mode and widget tests.
///
/// Covers all four user-facing states: running (cancellable), completed,
/// failed and cancelled (deletable).
List<CloudDlTask> defaultOfflineTasks() {
  return const <CloudDlTask>[
    CloudDlTask(
      taskId: 90001,
      status: OfflineTaskStatus.running,
      statusText: '下载进行中',
      fileSize: 4294967296,
      finishedSize: 1073741824,
      createTimeSeconds: 1765800000,
      savePath: '/离线下载/影视',
      sourceUrl:
          'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=纪录片合集',
      taskName: '纪录片合集 4K.mkv',
      ownerUid: '100001',
    ),
    CloudDlTask(
      taskId: 90002,
      status: OfflineTaskStatus.completed,
      statusText: '下载成功',
      fileSize: 524288000,
      finishedSize: 524288000,
      createTimeSeconds: 1765700000,
      startTimeSeconds: 1765700030,
      finishTimeSeconds: 1765700340,
      savePath: '/离线下载/资料',
      sourceUrl: 'https://example.com/fonts.zip',
      taskName: '开源字体合集.zip',
      ownerUid: '100001',
    ),
    CloudDlTask(
      taskId: 90003,
      status: OfflineTaskStatus.failed,
      statusText: '下载失败',
      fileSize: 1048576,
      finishedSize: 0,
      createTimeSeconds: 1765600000,
      savePath: '/离线下载',
      sourceUrl: 'https://example.com/expired.bin',
      taskName: '失效直链示例.bin',
      ownerUid: '100001',
    ),
    CloudDlTask(
      taskId: 90004,
      status: OfflineTaskStatus.cancelled,
      statusText: '已取消',
      fileSize: 1073741824,
      finishedSize: 52428800,
      createTimeSeconds: 1765500000,
      savePath: '/离线下载',
      sourceUrl: 'https://example.com/cancelled.iso',
      taskName: '已取消的种子任务.iso',
      ownerUid: '100001',
    ),
  ];
}

/// In-memory [OfflineRepository] for demo mode and widget tests.
///
/// * Seeds [defaultOfflineTasks] unless [initialTasks] is supplied (pass an
///   empty list to start with the empty state).
/// * Mutations update its list so a subsequent `list()`/`refresh()` reflects
///   them; every method records call counters and arguments.
/// * Errors and delays are scriptable per operation; [addAfterCreateError]
///   simulates Core's half-success error (task created, monitor registration
///   failed) by inserting the task and then throwing.
class FakeOfflineRepository implements OfflineRepository {
  FakeOfflineRepository({
    List<CloudDlTask>? initialTasks,
    this.latency = Duration.zero,
  }) : _tasks = List<CloudDlTask>.of(initialTasks ?? defaultOfflineTasks());

  final List<CloudDlTask> _tasks;
  Duration latency;

  /// Optional scripted errors (thrown as-is; use [CoreException] for Core
  /// messages). `refresh` uses [refreshError] when set, otherwise [listError]
  /// also applies to refresh calls.
  Object? listError;
  Object? refreshError;
  Object? addError;
  Object? addAfterCreateError;
  Object? cancelError;
  Object? deleteError;
  Object? clearError;

  /// One-shot scripted `success: false` results (consumed on the next call).
  /// A failed override never mutates the stored tasks.
  OfflineOperationResult? cancelResultOverride;
  OfflineOperationResult? deleteResultOverride;

  int listCalls = 0;
  int refreshCalls = 0;
  int addCalls = 0;
  int cancelCalls = 0;
  int deleteCalls = 0;
  int clearCalls = 0;

  final List<String> addedSourceUrls = <String>[];
  final List<String> addedSavePaths = <String>[];
  final List<int> cancelledTaskIds = <int>[];
  final List<int> deletedTaskIds = <int>[];

  int? lastAddedTaskId;
  int _nextTaskId = 91000;

  List<CloudDlTask> get tasks => List<CloudDlTask>.unmodifiable(_tasks);

  /// Replaces the in-memory task list (e.g. to simulate a server-side change
  /// that only becomes visible after the next refresh).
  void replaceTasks(List<CloudDlTask> tasks) {
    _tasks
      ..clear()
      ..addAll(tasks);
  }

  Future<void> _wait() async {
    if (latency > Duration.zero) {
      await Future<void>.delayed(latency);
    }
  }

  @override
  Future<List<CloudDlTask>> list({bool refresh = false}) async {
    listCalls++;
    if (refresh) refreshCalls++;
    await _wait();
    final Object? error = refresh ? (refreshError ?? listError) : listError;
    if (error != null) throw error;
    return List<CloudDlTask>.unmodifiable(_tasks);
  }

  @override
  Future<int> add({required String sourceUrl, required String savePath}) async {
    addCalls++;
    addedSourceUrls.add(sourceUrl);
    addedSavePaths.add(savePath);
    await _wait();
    final Object? preError = addError;
    if (preError != null) throw preError;

    final int id = _nextTaskId++;
    lastAddedTaskId = id;
    final CloudDlTask created = CloudDlTask(
      taskId: id,
      status: OfflineTaskStatus.running,
      statusText: '下载进行中',
      fileSize: 0,
      finishedSize: 0,
      createTimeSeconds: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      savePath: savePath.trim().isEmpty ? '/' : savePath.trim(),
      sourceUrl: sourceUrl.trim(),
      taskName: '',
    );
    _tasks.insert(0, created);

    final Object? postError = addAfterCreateError;
    if (postError != null) throw postError;
    return id;
  }

  CloudDlTask _withStatus(
    CloudDlTask task,
    OfflineTaskStatus status,
    String statusText,
  ) {
    return CloudDlTask(
      taskId: task.taskId,
      status: status,
      statusText: statusText,
      fileSize: task.fileSize,
      finishedSize: task.finishedSize,
      createTimeSeconds: task.createTimeSeconds,
      startTimeSeconds: task.startTimeSeconds,
      finishTimeSeconds: task.finishTimeSeconds,
      savePath: task.savePath,
      sourceUrl: task.sourceUrl,
      taskName: task.taskName,
      odType: task.odType,
      result: task.result,
      ownerUid: task.ownerUid,
    );
  }

  @override
  Future<OfflineOperationResult> cancel(int taskId) async {
    cancelCalls++;
    cancelledTaskIds.add(taskId);
    await _wait();
    final Object? error = cancelError;
    if (error != null) throw error;
    final OfflineOperationResult? override = cancelResultOverride;
    if (override != null) {
      cancelResultOverride = null;
      if (!override.success) return override;
    }
    final int index = _tasks.indexWhere(
      (CloudDlTask task) => task.taskId == taskId,
    );
    if (index < 0) {
      return const OfflineOperationResult(success: false, message: '任务不存在');
    }
    final CloudDlTask task = _tasks[index];
    if (task.status != OfflineTaskStatus.running) {
      return OfflineOperationResult(
        success: false,
        message: '任务当前状态不可取消：${task.displayName}',
      );
    }
    _tasks[index] = _withStatus(task, OfflineTaskStatus.cancelled, '已取消');
    return override ?? const OfflineOperationResult(success: true);
  }

  @override
  Future<OfflineOperationResult> delete(int taskId) async {
    deleteCalls++;
    deletedTaskIds.add(taskId);
    await _wait();
    final Object? error = deleteError;
    if (error != null) throw error;
    final OfflineOperationResult? override = deleteResultOverride;
    if (override != null) {
      deleteResultOverride = null;
      if (!override.success) return override;
    }
    final int index = _tasks.indexWhere(
      (CloudDlTask task) => task.taskId == taskId,
    );
    if (index < 0) {
      return const OfflineOperationResult(success: false, message: '任务不存在');
    }
    _tasks.removeAt(index);
    return override ?? const OfflineOperationResult(success: true);
  }

  @override
  Future<int> clear() async {
    clearCalls++;
    await _wait();
    final Object? error = clearError;
    if (error != null) throw error;
    final int count = _tasks.length;
    _tasks.clear();
    return count;
  }
}
