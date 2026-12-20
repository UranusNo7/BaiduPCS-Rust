import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models.dart';
import '../../data/providers.dart';
import 'upload_batch_selection.dart';

/// Selection state for batch operations on the Downloads tab.
///
/// Reuses the upload batch state/controller shape but owns a completely
/// separate [downloadBatchSelectionProvider] instance, so selections and busy
/// flags can never leak between the two tabs.
typedef DownloadBatchSelectionState = UploadBatchSelectionState;

/// Busy state of an in-flight download batch operation.
typedef DownloadBatchBusyState = UploadBatchBusyState;

/// Core's download batch pause accepts only non-backup file download tasks in
/// `Downloading`/`Pending`, mapped to [TransferStatus.running] /
/// [TransferStatus.queued]. Folder downloads belong to another manager and are
/// never batch-selectable.
bool isDownloadBatchPauseEligible(TransferTask task) {
  return task.kind == TransferKind.download &&
      !task.isFolder &&
      (task.status == TransferStatus.running ||
          task.status == TransferStatus.queued);
}

/// Core's download batch resume accepts only non-backup file download tasks in
/// `Paused`/`Failed` (not queued/pending). Folder downloads are excluded.
bool isDownloadBatchResumeEligible(TransferTask task) {
  return task.kind == TransferKind.download &&
      !task.isFolder &&
      (task.status == TransferStatus.paused ||
          task.status == TransferStatus.failed);
}

/// Batch delete accepts every status of a file download task record (active
/// tasks are cancelled/removed; completed local output is only deleted when
/// the caller explicitly asks for `deleteFiles=true`). Folder downloads are
/// never eligible and must use their existing single-card folder actions.
bool isDownloadBatchDeleteEligible(TransferTask task) {
  return task.kind == TransferKind.download && !task.isFolder;
}

/// Ids the Downloads tab may select: ordinary file download tasks only.
List<String> selectableDownloadBatchTaskIds(Iterable<TransferTask> tasks) {
  return <String>[
    for (final TransferTask task in tasks)
      if (isDownloadBatchDeleteEligible(task) && task.id.trim().isNotEmpty)
        task.id.trim(),
  ];
}

List<TransferTask> _selectedDownloadTasks(
  List<TransferTask> tasks,
  Set<String> selectedIds,
) {
  if (selectedIds.isEmpty) return const <TransferTask>[];
  return tasks
      .where((TransferTask task) => selectedIds.contains(task.id))
      .toList(growable: false);
}

bool _allSelectedFileDownloads(
  List<TransferTask> tasks,
  Set<String> selectedIds,
  bool Function(TransferTask task) eligible,
) {
  final List<TransferTask> selected = _selectedDownloadTasks(
    tasks,
    selectedIds,
  );
  return selected.length == selectedIds.length &&
      selected.isNotEmpty &&
      selected.every(eligible);
}

/// True only when there is a selection, every selected id currently exists and
/// every selected task is a pausable file download. Mixed states/folders
/// disable pause so an intentional action never silently skips tasks.
bool canBatchPauseDownloads(List<TransferTask> tasks, Set<String> selectedIds) {
  return _allSelectedFileDownloads(
    tasks,
    selectedIds,
    isDownloadBatchPauseEligible,
  );
}

bool canBatchResumeDownloads(
  List<TransferTask> tasks,
  Set<String> selectedIds,
) {
  return _allSelectedFileDownloads(
    tasks,
    selectedIds,
    isDownloadBatchResumeEligible,
  );
}

bool canBatchDeleteDownloads(
  List<TransferTask> tasks,
  Set<String> selectedIds,
) {
  return _allSelectedFileDownloads(
    tasks,
    selectedIds,
    isDownloadBatchDeleteEligible,
  );
}

/// Auto-disposed download selection state. It is only observed from
/// [TransfersPage] while the Downloads tab is active and the repository
/// implements `BatchDownloadsRepository`: leaving the tab/page disposes it and
/// clears the mode. Watching [transfersRepositoryProvider] resets it when the
/// repository changes; `AuthController` invalidates it on account changes/logout.
/// The downloads [TransferListController] calls [pruneTo] after list updates
/// (initial load, silent/event refresh, single-task removal, batch
/// reconciliation) so vanished ids are dropped and empty selections exit mode.
class DownloadBatchSelectionController extends UploadBatchSelectionController {
  @override
  UploadBatchSelectionState build() {
    ref.watch(transfersRepositoryProvider);
    return const UploadBatchSelectionState();
  }
}

final downloadBatchSelectionProvider =
    NotifierProvider.autoDispose<
      DownloadBatchSelectionController,
      DownloadBatchSelectionState
    >(DownloadBatchSelectionController.new);

/// Token-owning busy notifier kept alive app-wide so an in-flight downloads
/// controller can always clear its own operation. Account switches invalidate
/// it; a disposed notifier never starts a new operation.
class DownloadBatchBusyController extends UploadBatchBusyController {}

final downloadBatchBusyProvider =
    NotifierProvider<DownloadBatchBusyController, DownloadBatchBusyState>(
      DownloadBatchBusyController.new,
    );
