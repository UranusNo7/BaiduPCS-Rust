import 'package:flutter/material.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_palette.dart';
import '../../../data/models.dart';
import '../download_batch_selection.dart';

/// Entry button shown in the Downloads toolbar in normal mode.
class DownloadBatchEntryButton extends StatelessWidget {
  const DownloadBatchEntryButton({super.key, required this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    return OutlinedButton.icon(
      key: const ValueKey<String>('download-batch-toggle'),
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        textStyle: const TextStyle(fontSize: 11.8, fontWeight: FontWeight.w600),
      ),
      icon: Icon(Icons.checklist_rounded, size: 17, color: palette.primary),
      label: Text(s.downloadBatchToggle),
    );
  }
}

/// Selection toolbar shown on the Downloads tab while selection mode is active.
///
/// Only ordinary file download tasks are considered for select-all and action
/// eligibility. Pause is enabled only when every selected task is a file
/// download in running/queued state; resume only for paused/failed; delete for
/// any non-empty valid file selection. While [busy] is non-null every button
/// is disabled and the active action shows a spinner/label.
class DownloadBatchActionBar extends StatelessWidget {
  const DownloadBatchActionBar({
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
  final DownloadBatchSelectionState selection;
  final DownloadBatchBusyState busy;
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
    final List<String> downloadIds = selectableDownloadBatchTaskIds(tasks);
    final bool allSelected =
        downloadIds.isNotEmpty &&
        downloadIds.every(selected.contains) &&
        selected.length == downloadIds.length;
    final bool pauseAllowed = canBatchPauseDownloads(tasks, selected);
    final bool resumeAllowed = canBatchResumeDownloads(tasks, selected);
    final bool deleteAllowed = canBatchDeleteDownloads(tasks, selected);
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
      key: const ValueKey<String>('download-batch-toolbar'),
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
            s.downloadBatchSelectedCount(selection.selectedCount),
            key: const ValueKey<String>('download-batch-selected-count'),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: palette.textPrimary,
            ),
          ),
          TextButton.icon(
            key: const ValueKey<String>('download-batch-select-all'),
            onPressed: isBusy || downloadIds.isEmpty || allSelected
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
            label: Text(s.downloadBatchSelectAll),
          ),
          TextButton.icon(
            key: const ValueKey<String>('download-batch-clear-selection'),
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
            label: Text(s.downloadBatchClearSelection),
          ),
          Tooltip(
            message: !pauseAllowed && !isBusy ? s.downloadBatchPauseHint : '',
            child: OutlinedButton.icon(
              key: const ValueKey<String>('download-batch-pause'),
              onPressed: !isBusy && pauseAllowed ? onPause : null,
              style: compactStyle,
              icon: busy.action == DownloadBatchAction.pause
                  ? spinner
                  : const Icon(Icons.pause_circle_outline_rounded, size: 17),
              label: Text(
                busy.action == DownloadBatchAction.pause
                    ? s.downloadBatchPausing
                    : s.downloadBatchPause,
              ),
            ),
          ),
          Tooltip(
            message: !resumeAllowed && !isBusy ? s.downloadBatchResumeHint : '',
            child: OutlinedButton.icon(
              key: const ValueKey<String>('download-batch-resume'),
              onPressed: !isBusy && resumeAllowed ? onResume : null,
              style: compactStyle,
              icon: busy.action == DownloadBatchAction.resume
                  ? spinner
                  : const Icon(Icons.play_circle_outline_rounded, size: 17),
              label: Text(
                busy.action == DownloadBatchAction.resume
                    ? s.downloadBatchResuming
                    : s.downloadBatchResume,
              ),
            ),
          ),
          OutlinedButton.icon(
            key: const ValueKey<String>('download-batch-delete'),
            onPressed: !isBusy && deleteAllowed ? onDelete : null,
            style: compactStyle.copyWith(
              foregroundColor: WidgetStateProperty.resolveWith<Color?>((
                Set<WidgetState> states,
              ) {
                if (states.contains(WidgetState.disabled)) return null;
                return palette.danger;
              }),
            ),
            icon: busy.action == DownloadBatchAction.delete
                ? spinner
                : const Icon(Icons.delete_outline_rounded, size: 17),
            label: Text(
              busy.action == DownloadBatchAction.delete
                  ? s.downloadBatchDeleting
                  : s.downloadBatchDelete,
            ),
          ),
          TextButton.icon(
            key: const ValueKey<String>('download-batch-exit'),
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
            label: Text(s.downloadBatchExit),
          ),
        ],
      ),
    );
  }
}
