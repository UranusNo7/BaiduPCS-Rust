import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models.dart';
import '../../data/providers.dart';

/// Selection UI state for batch operations on the Uploads tab.
@immutable
class UploadBatchSelectionState {
  const UploadBatchSelectionState({
    this.selectionMode = false,
    this.selectedIds = const <String>{},
  });

  final bool selectionMode;
  final Set<String> selectedIds;

  bool get hasSelection => selectedIds.isNotEmpty;
  int get selectedCount => selectedIds.length;
  bool isSelected(String taskId) => selectedIds.contains(taskId);

  UploadBatchSelectionState copyWith({
    bool? selectionMode,
    Set<String>? selectedIds,
  }) {
    return UploadBatchSelectionState(
      selectionMode: selectionMode ?? this.selectionMode,
      selectedIds: selectedIds ?? this.selectedIds,
    );
  }
}

/// UploadManager::pause_task accepts Uploading / CheckingRapid / Pending,
/// mapped by the app to [TransferStatus.running] / [TransferStatus.queued].
bool isUploadBatchPauseEligible(TransferTask task) {
  return task.kind == TransferKind.upload &&
      (task.status == TransferStatus.running ||
          task.status == TransferStatus.queued);
}

/// Core's batch resume accepts Paused / Failed only (not queued/pending).
bool isUploadBatchResumeEligible(TransferTask task) {
  return task.kind == TransferKind.upload &&
      (task.status == TransferStatus.paused ||
          task.status == TransferStatus.failed);
}

/// Delete accepts every upload task record regardless of status: Core cancels
/// active uploads and removes the record, without deleting local source files
/// or already-uploaded cloud content.
bool isUploadBatchDeleteEligible(TransferTask task) {
  return task.kind == TransferKind.upload;
}

List<TransferTask> _selectedTasks(
  List<TransferTask> tasks,
  Set<String> selectedIds,
) {
  if (selectedIds.isEmpty) return const <TransferTask>[];
  return tasks
      .where((TransferTask task) => selectedIds.contains(task.id))
      .toList(growable: false);
}

/// True only when there is a selection and every selected task exists in
/// [tasks] and is pausable. Mixed selections disable pause/resume so an
/// intentional action never silently skips tasks; delete remains available.
bool canBatchPauseUploads(List<TransferTask> tasks, Set<String> selectedIds) {
  final List<TransferTask> selected = _selectedTasks(tasks, selectedIds);
  return selected.length == selectedIds.length &&
      selected.isNotEmpty &&
      selected.every(isUploadBatchPauseEligible);
}

bool canBatchResumeUploads(List<TransferTask> tasks, Set<String> selectedIds) {
  final List<TransferTask> selected = _selectedTasks(tasks, selectedIds);
  return selected.length == selectedIds.length &&
      selected.isNotEmpty &&
      selected.every(isUploadBatchResumeEligible);
}

bool canBatchDeleteUploads(List<TransferTask> tasks, Set<String> selectedIds) {
  final List<TransferTask> selected = _selectedTasks(tasks, selectedIds);
  return selected.length == selectedIds.length &&
      selected.isNotEmpty &&
      selected.every(isUploadBatchDeleteEligible);
}

/// Auto-disposed selection state for the Uploads tab.
///
/// Observing it from [TransfersPage] only on the supported Uploads tab means
/// leaving that tab (or disposing the page) tears it down and clears the
/// selection. Watching [transfersRepositoryProvider] resets it when the
/// repository is replaced; `AuthController` also invalidates it on account
/// switches/logout. The uploads [TransferListController] calls [pruneTo] after
/// list updates (initial load, silent event refreshes, single-task removals,
/// batch reconciliation), so ids that no longer exist are dropped and the
/// mode exits automatically when the last selected task disappears.
final uploadBatchSelectionProvider =
    NotifierProvider.autoDispose<
      UploadBatchSelectionController,
      UploadBatchSelectionState
    >(UploadBatchSelectionController.new);

class UploadBatchSelectionController
    extends Notifier<UploadBatchSelectionState> {
  @override
  UploadBatchSelectionState build() {
    ref.watch(transfersRepositoryProvider);
    return const UploadBatchSelectionState();
  }

  void enterSelectionMode() {
    if (state.selectionMode) return;
    state = state.copyWith(selectionMode: true);
  }

  void exitSelectionMode() {
    if (!state.selectionMode && state.selectedIds.isEmpty) return;
    state = const UploadBatchSelectionState();
  }

  /// Toggles one upload task while in selection mode. No-op outside the mode.
  void toggle(String taskId) {
    if (!state.selectionMode) return;
    final String id = taskId.trim();
    if (id.isEmpty) return;
    final Set<String> next = <String>{...state.selectedIds};
    if (!next.add(id)) next.remove(id);
    state = state.copyWith(selectedIds: Set<String>.unmodifiable(next));
  }

  /// Replaces the selection with all provided existing upload task ids.
  void selectAll(Iterable<String> existingUploadTaskIds) {
    final Set<String> ids = <String>{
      for (final String raw in existingUploadTaskIds)
        if (raw.trim().isNotEmpty) raw.trim(),
    };
    state = state.copyWith(
      selectionMode: true,
      selectedIds: Set<String>.unmodifiable(ids),
    );
  }

  /// Clears the selected ids but stays in selection mode.
  void clearSelection() {
    if (state.selectedIds.isEmpty) return;
    state = state.copyWith(selectedIds: const <String>{});
  }

  /// Intersects the selection with existing ids. When a non-empty selection
  /// loses its last id (refresh/event/single delete), selection mode exits.
  void pruneTo(Set<String> existingIds) {
    final bool hadSelection = state.selectedIds.isNotEmpty;
    final Set<String> kept = state.selectedIds
        .where(existingIds.contains)
        .toSet();
    if (kept.length == state.selectedIds.length) return;
    final bool exitMode = hadSelection && kept.isEmpty;
    state = state.copyWith(
      selectedIds: Set<String>.unmodifiable(kept),
      selectionMode: exitMode ? false : state.selectionMode,
    );
  }

  /// Removes succeeded task ids from the selection and keeps failed ids.
  /// Exits selection mode when no selected ids remain.
  void applyBatchResult(UploadBatchResult result) {
    final Set<String> succeeded = <String>{
      for (final UploadBatchItem item in result.items)
        if (item.success && item.taskId.trim().isNotEmpty) item.taskId.trim(),
    };
    if (succeeded.isEmpty) return;
    final Set<String> remaining = <String>{...state.selectedIds}
      ..removeAll(succeeded);
    if (remaining.length == state.selectedIds.length) return;
    state = state.copyWith(
      selectedIds: Set<String>.unmodifiable(remaining),
      selectionMode: remaining.isEmpty ? false : state.selectionMode,
    );
  }
}

/// Busy state of an in-flight upload batch operation for UI disabling/spinner.
@immutable
class UploadBatchBusyState {
  const UploadBatchBusyState({this.action});

  static const UploadBatchBusyState idle = UploadBatchBusyState();

  final UploadBatchAction? action;
  bool get busy => action != null;
}

/// Token-owning busy notifier kept alive app-wide so an in-flight controller
/// can always clear its own operation; invalidation on account changes makes
/// the old notifier inactive and the new one starts idle.
class UploadBatchBusyController extends Notifier<UploadBatchBusyState> {
  int _nextToken = 0;
  int? _ownerToken;
  bool _active = true;

  @override
  UploadBatchBusyState build() {
    _active = true;
    _ownerToken = null;
    ref.onDispose(() {
      _active = false;
      _ownerToken = null;
    });
    return UploadBatchBusyState.idle;
  }

  /// Marks [action] busy and returns an ownership token. -1 means this
  /// notifier instance was disposed/invalidated before the operation started.
  int begin(UploadBatchAction action) {
    if (!_active) return -1;
    final int token = ++_nextToken;
    _ownerToken = token;
    state = UploadBatchBusyState(action: action);
    return token;
  }

  /// Clears busy only if [token] still owns this notifier and it is alive.
  void end(int token) {
    if (!_active || token < 0 || _ownerToken != token) return;
    _ownerToken = null;
    state = UploadBatchBusyState.idle;
  }
}

final uploadBatchBusyProvider =
    NotifierProvider<UploadBatchBusyController, UploadBatchBusyState>(
      UploadBatchBusyController.new,
    );
