import 'package:flutter/material.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_palette.dart';
import '../../../data/models.dart';
import '../upload_batch_selection.dart';

/// Entry button shown in the Uploads toolbar in normal mode.
class UploadBatchEntryButton extends StatelessWidget {
  const UploadBatchEntryButton({super.key, required this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    return OutlinedButton.icon(
      key: const ValueKey<String>('upload-batch-toggle'),
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        textStyle: const TextStyle(fontSize: 11.8, fontWeight: FontWeight.w600),
      ),
      icon: Icon(Icons.checklist_rounded, size: 17, color: palette.teal),
      label: Text(s.uploadBatchToggle),
    );
  }
}

/// Selection toolbar shown on the Uploads tab while selection mode is active.
///
/// Pause/resume are enabled only when every selected task is in a state Core
/// supports for that action (mixed selections disable them); delete is
/// enabled for any non-empty upload selection. While [busy] is non-null every
/// button is disabled and the active action shows a spinner/label.
class UploadBatchActionBar extends StatelessWidget {
  const UploadBatchActionBar({
    super.key,
    required this.tasks,
    required this.selection,
    required this.busy,
    required this.onSelectAll,
    required this.onClearSelection,
    required this.onExit,
    required this.onPause,
    required this.onResume,
    required this.onDelete,
  });

  final List<TransferTask> tasks;
  final UploadBatchSelectionState selection;
  final UploadBatchBusyState busy;
  final VoidCallback onSelectAll;
  final VoidCallback onClearSelection;
  final VoidCallback onExit;
  final VoidCallback onPause;
  final VoidCallback onResume;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool isBusy = busy.busy;
    final Set<String> selected = selection.selectedIds;
    final List<String> uploadIds = <String>[
      for (final TransferTask task in tasks)
        if (task.kind == TransferKind.upload && task.id.trim().isNotEmpty)
          task.id.trim(),
    ];
    final bool allSelected =
        uploadIds.isNotEmpty &&
        uploadIds.every(selected.contains) &&
        selected.length == uploadIds.length;
    final bool pauseAllowed = canBatchPauseUploads(tasks, selected);
    final bool resumeAllowed = canBatchResumeUploads(tasks, selected);
    final bool deleteAllowed = canBatchDeleteUploads(tasks, selected);
    final ButtonStyle compactStyle = OutlinedButton.styleFrom(
      visualDensity: VisualDensity.compact,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      minimumSize: const Size(0, 36),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
    );
    final Widget spinner = SizedBox(
      width: 14,
      height: 14,
      child: CircularProgressIndicator(strokeWidth: 2, color: palette.primary),
    );

    return Container(
      key: const ValueKey<String>('upload-batch-toolbar'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
      decoration: BoxDecoration(
        color: palette.surfaceSubtle.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.border),
      ),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 7,
        runSpacing: 7,
        children: <Widget>[
          Text(
            s.uploadBatchSelectedCount(selection.selectedCount),
            key: const ValueKey<String>('upload-batch-selected-count'),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: palette.textPrimary,
            ),
          ),
          TextButton.icon(
            key: const ValueKey<String>('upload-batch-select-all'),
            onPressed: isBusy || uploadIds.isEmpty || allSelected
                ? null
                : onSelectAll,
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              textStyle: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            icon: const Icon(Icons.select_all_rounded, size: 17),
            label: Text(s.uploadBatchSelectAll),
          ),
          TextButton.icon(
            key: const ValueKey<String>('upload-batch-clear-selection'),
            onPressed: isBusy || selected.isEmpty ? null : onClearSelection,
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              textStyle: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            icon: const Icon(Icons.deselect_rounded, size: 17),
            label: Text(s.uploadBatchClearSelection),
          ),
          Tooltip(
            message: !pauseAllowed && !isBusy ? s.uploadBatchPauseHint : '',
            child: OutlinedButton.icon(
              key: const ValueKey<String>('upload-batch-pause'),
              onPressed: !isBusy && pauseAllowed ? onPause : null,
              style: compactStyle,
              icon: busy.action == UploadBatchAction.pause
                  ? spinner
                  : const Icon(Icons.pause_circle_outline_rounded, size: 17),
              label: Text(
                busy.action == UploadBatchAction.pause
                    ? s.uploadBatchPausing
                    : s.uploadBatchPause,
              ),
            ),
          ),
          Tooltip(
            message: !resumeAllowed && !isBusy ? s.uploadBatchResumeHint : '',
            child: OutlinedButton.icon(
              key: const ValueKey<String>('upload-batch-resume'),
              onPressed: !isBusy && resumeAllowed ? onResume : null,
              style: compactStyle,
              icon: busy.action == UploadBatchAction.resume
                  ? spinner
                  : const Icon(Icons.play_circle_outline_rounded, size: 17),
              label: Text(
                busy.action == UploadBatchAction.resume
                    ? s.uploadBatchResuming
                    : s.uploadBatchResume,
              ),
            ),
          ),
          OutlinedButton.icon(
            key: const ValueKey<String>('upload-batch-delete'),
            onPressed: !isBusy && deleteAllowed ? onDelete : null,
            style: compactStyle.copyWith(
              foregroundColor: WidgetStateProperty.resolveWith<Color?>((
                Set<WidgetState> states,
              ) {
                if (states.contains(WidgetState.disabled)) return null;
                return palette.danger;
              }),
            ),
            icon: busy.action == UploadBatchAction.delete
                ? spinner
                : const Icon(Icons.delete_outline_rounded, size: 17),
            label: Text(
              busy.action == UploadBatchAction.delete
                  ? s.uploadBatchDeleting
                  : s.uploadBatchDelete,
            ),
          ),
          TextButton.icon(
            key: const ValueKey<String>('upload-batch-exit'),
            onPressed: isBusy ? null : onExit,
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              textStyle: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            icon: const Icon(Icons.close_rounded, size: 17),
            label: Text(s.uploadBatchExit),
          ),
        ],
      ),
    );
  }
}
