import 'package:flutter/foundation.dart';

import '../../data/models.dart';

/// Visual state for the Windows taskbar button progress overlay.
enum TaskbarProgressKind {
  /// No active work: the overlay is hidden (cleared).
  hidden,

  /// Determinate progress `0..1` (normal operations).
  normal,

  /// Work is active but its total size is unknown.
  indeterminate,
}

/// Platform-independent taskbar progress value.
///
/// [value] is the payload for `window_manager.setProgressBar` / the runner's
/// taskbar channel: `< 0` clears, `0..1` is determinate progress and `> 1`
/// switches to the indeterminate marquee.
@immutable
class TaskbarProgress {
  const TaskbarProgress._(this.kind, this.value);

  /// Clears the taskbar overlay (platform value `-1`).
  const TaskbarProgress.hidden() : this._(TaskbarProgressKind.hidden, -1);

  /// Determinate progress. [fraction] is clamped to `0..1`; non-finite values
  /// fall back to `0`.
  factory TaskbarProgress.normal(double fraction) {
    final double value = fraction.isFinite
        ? fraction.clamp(0.0, 1.0).toDouble()
        : 0.0;
    return TaskbarProgress._(TaskbarProgressKind.normal, value);
  }

  /// Indeterminate marquee progress (platform value `2`, i.e. `> 1`).
  const TaskbarProgress.indeterminate()
    : this._(TaskbarProgressKind.indeterminate, 2);

  final TaskbarProgressKind kind;
  final double value;

  bool get isHidden => kind == TaskbarProgressKind.hidden;
  bool get isNormal => kind == TaskbarProgressKind.normal;
  bool get isIndeterminate => kind == TaskbarProgressKind.indeterminate;

  @override
  bool operator ==(Object other) =>
      other is TaskbarProgress && other.kind == kind && other.value == value;

  @override
  int get hashCode => Object.hash(kind, value);

  @override
  String toString() => switch (kind) {
    TaskbarProgressKind.hidden => 'TaskbarProgress.hidden()',
    TaskbarProgressKind.normal => 'TaskbarProgress.normal($value)',
    TaskbarProgressKind.indeterminate => 'TaskbarProgress.indeterminate()',
  };
}

/// Aggregates taskbar progress from the lists shown by the shell.
///
/// Policy (locked by unit tests):
///
/// 1. **Running downloads/uploads** (`status == running`) are the primary
///    source. Completed, failed, paused and queued tasks are ignored, so only
///    paused/queued/completed/failed work clears the overlay. When at least one
///    download or upload is running, progress is
///    `sum(bytesDone) / sum(bytesTotal)` over *all* running download and upload
///    tasks (weighted by byte size, not an unweighted average). Negative
///    `bytesDone` counts as 0 and the final ratio is clamped to `0..1`. If any
///    running task has an unknown total (`bytesTotal <= 0`) the result is
///    indeterminate instead.
/// 2. **Transfer jobs** (「转存」) are used only when no download/upload is
///    running. Active jobs ([TransferJobStatus.isActive]: queued, checking,
///    transferring, downloading, cleaning) contribute
///    `sum(transferredCount) / sum(totalCount)` weighted by file count; any
///    active job without a known total (`totalCount <= 0`) makes the result
///    indeterminate. Terminal jobs are ignored.
/// 3. **Nothing active** → hidden (cleared).
///
/// Byte-based transfer totals and file-count job totals are not mixed, because
/// the units are not comparable; running downloads/uploads therefore take
/// precedence while any is active.
TaskbarProgress computeTaskbarProgress(
  List<TransferTask> downloads,
  List<TransferTask> uploads, {
  List<TransferJob> transferJobs = const <TransferJob>[],
}) {
  final List<TransferTask> running = <TransferTask>[
    for (final TransferTask task in downloads)
      if (task.status == TransferStatus.running) task,
    for (final TransferTask task in uploads)
      if (task.status == TransferStatus.running) task,
  ];
  if (running.isNotEmpty) {
    int total = 0;
    int done = 0;
    for (final TransferTask task in running) {
      if (task.bytesTotal <= 0) return const TaskbarProgress.indeterminate();
      total += task.bytesTotal;
      if (task.bytesDone > 0) done += task.bytesDone;
    }
    if (total <= 0) return const TaskbarProgress.indeterminate();
    return TaskbarProgress.normal(done / total);
  }

  final List<TransferJob> activeJobs = <TransferJob>[
    for (final TransferJob job in transferJobs)
      if (job.status.isActive) job,
  ];
  if (activeJobs.isEmpty) return const TaskbarProgress.hidden();

  int totalCount = 0;
  int transferredCount = 0;
  for (final TransferJob job in activeJobs) {
    if (job.totalCount <= 0) return const TaskbarProgress.indeterminate();
    totalCount += job.totalCount;
    if (job.transferredCount > 0) transferredCount += job.transferredCount;
  }
  if (totalCount <= 0) return const TaskbarProgress.indeterminate();
  return TaskbarProgress.normal(transferredCount / totalCount);
}

/// Platform boundary that applies a [TaskbarProgress] to the native window.
///
/// The production implementation talks to the Windows runner's
/// `baidupcs/taskbar_progress` channel (with `window_manager`'s
/// `setProgressBar` as fallback); tests inject a recording fake.
abstract interface class TaskbarProgressService {
  Future<void> setProgress(TaskbarProgress progress);
}

/// Applies taskbar progress updates with de-duplication, ordering, error
/// isolation and cleanup.
///
/// * Only value changes are forwarded (a re-render or repeated event with the
///   same aggregate never re-invokes the platform).
/// * Updates are serialised through a future chain so an older async platform
///   call can never land after a newer one.
/// * Platform failures are swallowed and logged once until the service
///   recovers, so a broken taskbar API can never crash or spam the UI.
/// * [clear] hides the overlay (used on logout/shell unmount/exit);
///   [dispose] sends a final hidden value when a visible state was last sent.
class TaskbarProgressController {
  TaskbarProgressController({
    required TaskbarProgressService platformService,
    void Function(String message)? onLog,
  }) : _service = platformService,
       _log = onLog;

  final TaskbarProgressService _service;
  final void Function(String message)? _log;

  TaskbarProgress? _lastRequested;
  Future<void> _chain = Future<void>.value();
  bool _disposed = false;
  bool _errorLogged = false;

  /// Last value requested from this controller (including a pending apply).
  TaskbarProgress? get lastRequested => _lastRequested;

  bool get isDisposed => _disposed;

  /// Requests [next] unless it equals the last requested value. Returns the
  /// in-flight chain so callers/tests can await delivery.
  Future<void> update(TaskbarProgress next) {
    if (_disposed) return _chain;
    if (_lastRequested == next) return _chain;
    _lastRequested = next;
    return _enqueue(next);
  }

  /// Clears the taskbar overlay (no-op when already hidden).
  Future<void> clear() => update(const TaskbarProgress.hidden());

  Future<void> _enqueue(TaskbarProgress next) {
    final Future<void> run = _chain.then((_) => _apply(next));
    _chain = run;
    return run;
  }

  Future<void> _apply(TaskbarProgress next) async {
    try {
      await _service.setProgress(next);
      _errorLogged = false;
    } catch (error) {
      if (!_errorLogged) {
        _errorLogged = true;
        _log?.call('taskbar progress update failed: $error');
      }
    }
  }

  /// Releases the controller. When a visible/indeterminate value was last
  /// requested, a final hidden value is sent so no stale overlay remains.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final TaskbarProgress? last = _lastRequested;
    if (last != null && !last.isHidden) {
      _lastRequested = const TaskbarProgress.hidden();
      final Future<void> run = _chain.then(
        (_) => _apply(const TaskbarProgress.hidden()),
      );
      _chain = run;
    }
    await _chain;
  }
}
