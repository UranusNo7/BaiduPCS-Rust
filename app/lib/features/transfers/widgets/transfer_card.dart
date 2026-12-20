import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/utils/app_formatters.dart';
import '../../../data/models.dart';
import '../../../shared/widgets/app_snackbar.dart';

enum TransferAction { pause, resume, retry, remove }

/// Task card used by both transfer tabs.
///
/// The primary button pauses / resumes / retries depending on the task state;
/// completed and queued tasks offer removal instead. Running tasks show live
/// speed and a determinate progress bar.
class TransferCard extends StatefulWidget {
  const TransferCard({
    super.key,
    required this.task,
    required this.desktop,
    required this.onAction,
    this.batchSelectionMode = false,
    this.batchSelected = false,
    this.batchBusy = false,
    this.onBatchToggle,
    this.openFolderSupported = false,
    this.onOpenFolder,
  });

  final TransferTask task;
  final bool desktop;
  final ValueChanged<TransferAction> onAction;

  /// Upload batch-selection presentation. When true the card shows a leading
  /// checkbox, tapping the card toggles selection, and single-card action
  /// buttons are hidden so selection taps cannot trigger pause/delete.
  final bool batchSelectionMode;
  final bool batchSelected;
  final bool batchBusy;
  final VoidCallback? onBatchToggle;

  /// Host capability for revealing a local file/folder in the OS file manager.
  /// The button is only shown for completed/failed regular download files with
  /// a non-empty local [TransferTask.location], never for folders/uploads or
  /// while batch selection is active. Defaults off so legacy/demo cards and
  /// tests keep their exact action layout.
  final bool openFolderSupported;

  /// Invoked with the trimmed local path. Errors are presented as SnackBars by
  /// this card (Core message preserved); success shows a success SnackBar.
  /// Task state is not modified and no transfer refresh is triggered.
  final Future<void> Function(String path)? onOpenFolder;

  @override
  State<TransferCard> createState() => _TransferCardState();
}

class _TransferCardState extends State<TransferCard> {
  bool _hovered = false;
  bool _openingFolder = false;
  int _openFolderGeneration = 0;

  @override
  void didUpdateWidget(covariant TransferCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.task.id != widget.task.id ||
        oldWidget.task.kind != widget.task.kind) {
      _openFolderGeneration++;
      _openingFolder = false;
    }
  }

  String _openFolderErrorMessage(Object error, AppStrings s) {
    if (error is CoreException) {
      final String message = error.message.trim();
      if (message.isNotEmpty) {
        return error.code == 'DEMO_UNAVAILABLE' ? s.demoCoreError : message;
      }
    }
    return s.genericError;
  }

  Future<void> _handleOpenFolder() async {
    final Future<void> Function(String path)? callback = widget.onOpenFolder;
    if (_openingFolder || widget.batchBusy || callback == null) return;
    final int generation = ++_openFolderGeneration;
    final TransferTask task = widget.task;
    setState(() => _openingFolder = true);
    try {
      await callback(task.location.trim());
      if (!mounted ||
          generation != _openFolderGeneration ||
          !TickerMode.valuesOf(context).enabled) {
        return;
      }
      AppSnackBar.show(context, AppStrings.of(context).transferOpenFolderSuccess);
    } catch (error) {
      if (!mounted ||
          generation != _openFolderGeneration ||
          !TickerMode.valuesOf(context).enabled) {
        return;
      }
      AppSnackBar.show(
        context,
        _openFolderErrorMessage(error, AppStrings.of(context)),
        isError: true,
      );
    } finally {
      if (mounted && generation == _openFolderGeneration) {
        setState(() => _openingFolder = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool dark = context.isDark;
    final ThemeData theme = Theme.of(context);
    final TransferTask task = widget.task;
    final bool desktop = widget.desktop;
    final bool selecting = widget.batchSelectionMode;
    final bool selected = widget.batchSelected;
    final bool downloadFolder =
        task.kind == TransferKind.download && task.isFolder;
    // Upload batch selection covers every upload record. Download batch
    // operations only cover file downloads; folder downloads use the folder
    // manager and keep their existing single-card actions.
    final bool selectable = !selecting
        ? false
        : task.kind == TransferKind.upload || !downloadFolder;
    final bool showActions = !selecting || downloadFolder;
    final bool canOpenFolder =
        widget.openFolderSupported &&
        widget.onOpenFolder != null &&
        !selecting &&
        task.kind == TransferKind.download &&
        !task.isFolder &&
        (task.status == TransferStatus.completed ||
            task.status == TransferStatus.failed) &&
        task.location.trim().isNotEmpty;
    final Color accent = task.kind == TransferKind.download
        ? palette.primary
        : palette.teal;
    final (Color statusColor, String statusLabel) = _statusVisual(
      task.status,
      s,
      palette,
      accent,
    );
    final Color barColor = switch (task.status) {
      TransferStatus.running => accent,
      TransferStatus.paused => palette.warning,
      TransferStatus.queued => palette.textTertiary.withValues(alpha: 0.5),
      TransferStatus.completed => palette.success,
      TransferStatus.failed => palette.danger,
    };

    return MouseRegion(
      onEnter: desktop && !selecting
          ? (_) => setState(() => _hovered = true)
          : null,
      onExit: desktop && !selecting
          ? (_) => setState(() => _hovered = false)
          : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: selecting && selectable && !widget.batchBusy
            ? widget.onBatchToggle
            : null,
        child: AnimatedContainer(
          duration: AppMotion.fast,
          curve: AppMotion.standard,
          padding: EdgeInsets.all(desktop ? 16 : 14),
          decoration: BoxDecoration(
            color: selected
                ? Color.alphaBlend(
                    accent.withValues(alpha: dark ? 0.14 : 0.06),
                    palette.surface,
                  )
                : palette.surface,
            borderRadius: BorderRadius.circular(AppRadii.xl),
            border: Border.all(
              color: selected
                  ? accent.withValues(alpha: 0.82)
                  : (_hovered
                        ? accent.withValues(alpha: 0.38)
                        : palette.border),
              width: selected ? 1.6 : 1,
            ),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: palette.shadow.withValues(alpha: dark ? 0.22 : 0.035),
                blurRadius: _hovered ? 22 : 14,
                offset: Offset(0, _hovered ? 8 : 5),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  if (selecting) ...<Widget>[
                    SizedBox(
                      width: 26,
                      height: 30,
                      child: Tooltip(
                        message: selectable ? '' : s.downloadBatchFolderHint,
                        child: Checkbox(
                          key: ValueKey<String>(
                            task.kind == TransferKind.upload
                                ? 'upload-task-checkbox-${task.id}'
                                : 'download-task-checkbox-${task.id}',
                          ),
                          value: selectable && selected,
                          onChanged: selectable && !widget.batchBusy
                              ? (_) => widget.onBatchToggle?.call()
                              : null,
                          activeColor: accent,
                          checkColor: Colors.white,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          visualDensity: VisualDensity.compact,
                          side: BorderSide(
                            color: selected ? accent : palette.textTertiary,
                            width: 1.5,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                  Container(
                    width: desktop ? 40 : 38,
                    height: desktop ? 40 : 38,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: dark ? 0.18 : 0.10),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(
                      task.kind == TransferKind.download
                          ? (task.isFolder
                                ? Icons.folder_rounded
                                : Icons.download_rounded)
                          : Icons.upload_rounded,
                      size: 19,
                      color: accent,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: Text(
                                task.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontSize: 14,
                                  height: 1.3,
                                  fontWeight: FontWeight.w600,
                                  color: palette.textPrimary,
                                ),
                              ),
                            ),
                            if (task.isFolder) ...<Widget>[
                              const SizedBox(width: AppSpacing.sm),
                              _FolderBadge(
                                taskId: task.id,
                                label: s.transferFolderBadge,
                                accent: accent,
                                dark: dark,
                              ),
                            ],
                            if (task.isRapidUpload) ...<Widget>[
                              const SizedBox(width: 5),
                              _UploadBadge(
                                badgeKey: ValueKey<String>(
                                  'transfer-rapid-badge-${task.id}',
                                ),
                                label: s.transferRapidBadge,
                                icon: Icons.bolt_rounded,
                                color: palette.warning,
                                dark: dark,
                              ),
                            ],
                            if (task.encryptEnabled) ...<Widget>[
                              const SizedBox(width: 5),
                              _UploadBadge(
                                badgeKey: ValueKey<String>(
                                  'transfer-encrypt-badge-${task.id}',
                                ),
                                label: s.transferEncryptBadge,
                                icon: Icons.lock_outline_rounded,
                                color: accent,
                                dark: dark,
                              ),
                            ],
                            const SizedBox(width: AppSpacing.sm),
                            _StatusPill(
                              label: statusLabel,
                              color: statusColor,
                              dark: dark,
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${task.isFolder && task.kind == TransferKind.download ? s.transferFolderRemote : (task.kind == TransferKind.download ? s.transferSaveTo : s.transferUploadTo)} · ${task.location}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.35,
                            color: palette.textTertiary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (showActions) ...<Widget>[
                    const SizedBox(width: 6),
                    _buildAction(context, s, palette, accent, statusColor),
                  ],
                ],
              ),
              if (selecting && downloadFolder) ...<Widget>[
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Icon(
                        Icons.info_outline_rounded,
                        size: 14,
                        color: palette.textTertiary,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        s.downloadBatchFolderHint,
                        key: ValueKey<String>(
                          'download-folder-batch-hint-${task.id}',
                        ),
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.35,
                          color: palette.textTertiary,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              if (task.isFolder &&
                  (task.isScanning ||
                      task.completedFiles != null ||
                      task.totalFiles != null)) ...<Widget>[
                const SizedBox(height: 9),
                _FolderMetadata(task: task),
              ],
              SizedBox(height: desktop ? 14 : 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                      child: LinearProgressIndicator(
                        value: task.progress,
                        minHeight: 6,
                        color: barColor,
                        backgroundColor: palette.skeleton,
                        semanticsLabel: task.name,
                        semanticsValue: AppFormatters.percent(task.progress),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  SizedBox(
                    width: 40,
                    child: Text(
                      AppFormatters.percent(task.progress),
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.2,
                        fontWeight: FontWeight.w600,
                        color: palette.textPrimary,
                        fontFeatures: AppTypography.tabular,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: <Widget>[
                  Text(
                    AppFormatters.volume(task.bytesDone, task.bytesTotal),
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.3,
                      color: palette.textSecondary,
                      fontFeatures: AppTypography.tabular,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: _buildTrailing(context, s, palette, accent),
                    ),
                  ),
                ],
              ),
              if (canOpenFolder) ...<Widget>[
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Tooltip(
                    message: s.transferOpenFolderTooltip,
                    child: OutlinedButton.icon(
                      key: ValueKey<String>('transfer-open-folder-${task.id}'),
                      onPressed: _openingFolder || widget.batchBusy
                          ? null
                          : () => unawaited(_handleOpenFolder()),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: accent,
                        minimumSize: const Size(0, 34),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.compact,
                        side: BorderSide(
                          color: accent.withValues(alpha: 0.35),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(9),
                        ),
                      ),
                      icon: _openingFolder
                          ? SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: accent,
                              ),
                            )
                          : const Icon(Icons.folder_open_rounded, size: 16),
                      label: Text(
                        _openingFolder
                            ? s.transferOpenFolderOpening
                            : s.transferOpenFolderAction,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTrailing(
    BuildContext context,
    AppStrings s,
    AppPalette palette,
    Color accent,
  ) {
    final TransferTask task = widget.task;
    final String? errorText = _resolvedErrorMessage(task, s);
    switch (task.status) {
      case TransferStatus.running:
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.speed_rounded, size: 14, color: accent),
            const SizedBox(width: 4),
            Text(
              AppFormatters.speed(task.speedBytesPerSecond),
              style: TextStyle(
                fontSize: 11.5,
                height: 1.3,
                fontWeight: FontWeight.w600,
                color: accent,
                fontFeatures: AppTypography.tabular,
              ),
            ),
          ],
        );
      case TransferStatus.failed:
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.error_outline_rounded, size: 14, color: palette.danger),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                errorText ?? s.transferStatusFailed,
                key: ValueKey<String>('transfer-error-${task.id}'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.3,
                  fontWeight: FontWeight.w500,
                  color: palette.danger,
                ),
              ),
            ),
          ],
        );
      case TransferStatus.paused:
      case TransferStatus.queued:
      case TransferStatus.completed:
        return const SizedBox.shrink();
    }
  }

  Widget _buildAction(
    BuildContext context,
    AppStrings s,
    AppPalette palette,
    Color accent,
    Color statusColor,
  ) {
    final TransferTask task = widget.task;
    final double size = widget.desktop ? 36 : 44;
    VoidCallback? press(TransferAction action) =>
        widget.batchBusy ? null : () => widget.onAction(action);
    switch (task.status) {
      case TransferStatus.running:
        return _TaskActionButton(
          buttonKey: ValueKey<String>('task-action-${task.id}'),
          tooltip: s.actionPause,
          icon: Icons.pause_rounded,
          size: size,
          foreground: accent,
          background: accent.withValues(alpha: context.isDark ? 0.20 : 0.10),
          onPressed: press(TransferAction.pause),
        );
      case TransferStatus.paused:
        return _TaskActionButton(
          buttonKey: ValueKey<String>('task-action-${task.id}'),
          tooltip: s.actionResume,
          icon: Icons.play_arrow_rounded,
          size: size,
          foreground: accent,
          background: accent.withValues(alpha: context.isDark ? 0.20 : 0.10),
          onPressed: press(TransferAction.resume),
        );
      case TransferStatus.failed:
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _TaskActionButton(
              buttonKey: ValueKey<String>('task-action-${task.id}'),
              tooltip: s.actionRetry,
              icon: Icons.refresh_rounded,
              size: size,
              foreground: statusColor,
              background: statusColor.withValues(
                alpha: context.isDark ? 0.20 : 0.10,
              ),
              onPressed: press(TransferAction.retry),
            ),
            const SizedBox(width: 2),
            _TaskActionButton(
              buttonKey: ValueKey<String>('task-remove-${task.id}'),
              tooltip: s.actionRemoveTask,
              icon: Icons.close_rounded,
              size: size,
              foreground: palette.textTertiary,
              onPressed: press(TransferAction.remove),
            ),
          ],
        );
      case TransferStatus.queued:
      case TransferStatus.completed:
        return _TaskActionButton(
          buttonKey: ValueKey<String>('task-remove-${task.id}'),
          tooltip: s.actionRemoveTask,
          icon: Icons.close_rounded,
          size: size,
          foreground: palette.textTertiary,
          onPressed: press(TransferAction.remove),
        );
    }
  }
}

(Color, String) _statusVisual(
  TransferStatus status,
  AppStrings s,
  AppPalette palette,
  Color accent,
) {
  return switch (status) {
    TransferStatus.running => (accent, s.transferStatusRunning),
    TransferStatus.paused => (palette.warning, s.transferStatusPaused),
    TransferStatus.queued => (palette.textSecondary, s.transferStatusQueued),
    TransferStatus.completed => (palette.success, s.transferStatusCompleted),
    TransferStatus.failed => (palette.danger, s.transferStatusFailed),
  };
}

String? _resolvedErrorMessage(TransferTask task, AppStrings s) {
  final String error = task.errorMessage?.trim() ?? '';
  final String reason = task.failureReason?.trim() ?? '';
  if (error.isNotEmpty) {
    // The mapper falls back to failureReason when Core's `error` is absent;
    // localize known folder reason codes instead of showing the raw token.
    if (task.isFolder && reason.isNotEmpty && error == reason) {
      return _localizeFolderFailureReason(reason, s);
    }
    return error;
  }
  if (reason.isNotEmpty) return _localizeFolderFailureReason(reason, s);
  return null;
}

String _localizeFolderFailureReason(String reason, AppStrings s) {
  return switch (reason) {
    'account_deleted' => s.transferFolderFailureAccountDeleted,
    'cancelled' => s.transferFolderReasonCancelled,
    _ => reason,
  };
}

class _FolderBadge extends StatelessWidget {
  const _FolderBadge({
    required this.taskId,
    required this.label,
    required this.accent,
    required this.dark,
  });

  final String taskId;
  final String label;
  final Color accent;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: ValueKey<String>('transfer-folder-badge-$taskId'),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: dark ? 0.16 : 0.08),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: accent.withValues(alpha: 0.22)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.folder_rounded, size: 11.5, color: accent),
          const SizedBox(width: 3),
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              height: 1.25,
              fontWeight: FontWeight.w600,
              color: accent,
            ),
          ),
        ],
      ),
    );
  }
}

class _UploadBadge extends StatelessWidget {
  const _UploadBadge({
    required this.badgeKey,
    required this.label,
    required this.icon,
    required this.color,
    required this.dark,
  });

  final Key badgeKey;
  final String label;
  final IconData icon;
  final Color color;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: badgeKey,
      padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: dark ? 0.16 : 0.08),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 10.5, color: color),
          const SizedBox(width: 2),
          Text(
            label,
            style: TextStyle(
              fontSize: 9.5,
              height: 1.25,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

/// Folder-download metadata row: scanning text / current directory and the
/// completed-files aggregate. Uses a [Wrap] so narrow phones wrap instead of
/// overflowing when both items are present.
class _FolderMetadata extends StatelessWidget {
  const _FolderMetadata({required this.task});

  final TransferTask task;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final Color accent = palette.primary;
    final bool dark = context.isDark;
    final List<Widget> chips = <Widget>[];
    if (task.isScanning) {
      final String progress = task.scanProgress?.trim() ?? '';
      chips.add(
        _FolderMetaChip(
          textKey: ValueKey<String>('transfer-folder-scan-${task.id}'),
          icon: Icons.manage_search_rounded,
          text: progress.isEmpty
              ? s.transferFolderScanning
              : s.transferFolderScanningProgress(progress),
          color: accent,
          dark: dark,
        ),
      );
    }
    final bool hasCounts =
        task.completedFiles != null || task.totalFiles != null;
    final int done = task.completedFiles ?? 0;
    final int total = task.totalFiles ?? 0;
    final bool showCounts =
        hasCounts && !(task.isScanning && done == 0 && total == 0);
    if (showCounts) {
      chips.add(
        _FolderMetaChip(
          textKey: ValueKey<String>('transfer-folder-files-${task.id}'),
          icon: Icons.insert_drive_file_outlined,
          text: s.transferFolderFilesCount(done, total),
          color: palette.textSecondary,
          dark: dark,
        ),
      );
    }
    if (chips.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: chips,
    );
  }
}

class _FolderMetaChip extends StatelessWidget {
  const _FolderMetaChip({
    required this.textKey,
    required this.icon,
    required this.text,
    required this.color,
    required this.dark,
  });

  final Key textKey;
  final IconData icon;
  final String text;
  final Color color;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: dark ? 0.13 : 0.06),
        borderRadius: BorderRadius.circular(AppRadii.sm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 12.5, color: color),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              text,
              key: textKey,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                height: 1.3,
                fontWeight: FontWeight.w500,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.label,
    required this.color,
    required this.dark,
  });

  final String label;
  final Color color;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: dark ? 0.16 : 0.10),
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              height: 1.2,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _TaskActionButton extends StatelessWidget {
  const _TaskActionButton({
    required this.buttonKey,
    required this.tooltip,
    required this.icon,
    required this.size,
    required this.foreground,
    this.background,
    required this.onPressed,
  });

  final Key buttonKey;
  final String tooltip;
  final IconData icon;
  final double size;
  final Color foreground;
  final Color? background;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      key: buttonKey,
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: size * 0.52),
      style: IconButton.styleFrom(
        minimumSize: Size(size, size),
        fixedSize: Size(size, size),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: background,
        foregroundColor: foreground,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }
}
