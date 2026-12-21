import 'package:flutter/material.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models.dart';
import '../../data/remote_paths.dart';

/// Validates a candidate copy/move destination against the selected sources.
/// Returns a localized invalid reason, or null when the target is usable.
///
/// Rules mirror Core/UI safety:
/// - target equal to any source's current parent is invalid (same-parent copy
///   or move is rejected as a batch by Core);
/// - if any selected source is a folder, that folder itself and all of its
///   descendants are invalid targets for both copy and move.
String? fileOperationDestinationError({
  required List<FileEntry> sources,
  required String targetPath,
  required CloudFileOperationKind kind,
  required AppStrings s,
}) {
  final String target = normalizeRemotePath(targetPath);
  final bool isCopy = kind == CloudFileOperationKind.copy;
  for (final FileEntry source in sources) {
    final String sourcePath = normalizeRemotePath(source.path);
    if (target == remoteParentPath(sourcePath)) {
      return isCopy ? s.fileOpTargetSameParentCopy : s.fileOpTargetSameParentMove;
    }
    if (source.isFolder &&
        (target == sourcePath || target.startsWith('$sourcePath/'))) {
      return isCopy ? s.fileOpTargetCopyIntoSelf : s.fileOpTargetMoveIntoSelf;
    }
  }
  return null;
}

/// Builds the localized result feedback shown after a copy/move request.
String fileOperationFeedbackMessage({
  required CloudFileOperationResult result,
  required CloudFileOperationKind kind,
  required String targetPath,
  required AppStrings s,
}) {
  final bool isCopy = kind == CloudFileOperationKind.copy;
  final int failed = result.failedItems.length;
  if (result.stillRunning) {
    return isCopy
        ? s.fileOpStillRunningCopy(result.succeeded, failed)
        : s.fileOpStillRunningMove(result.succeeded, failed);
  }
  if (failed == 0) {
    final int count = result.succeeded > 0 ? result.succeeded : result.total;
    return isCopy
        ? s.fileOpCopySuccess(count, targetPath)
        : s.fileOpMoveSuccess(count, targetPath);
  }
  String? detail;
  if (result.isConflict) {
    detail = s.fileOpDetailNameConflict;
  } else {
    final List<CloudFileFailedItem> nonConflicts = result.failedItems
        .where((CloudFileFailedItem item) => !item.isConflict)
        .toList(growable: false);
    final int conflicts = failed - nonConflicts.length;
    final String codes = nonConflicts
        .map((CloudFileFailedItem item) => '${item.errorCode}')
        .toSet()
        .join('/');
    if (conflicts > 0) {
      detail = s.fileOpDetailMixedConflicts(conflicts, codes);
    } else {
      final String raw = result.message?.trim() ?? '';
      detail = raw.isNotEmpty ? raw : s.fileOpDetailErrorCodes(codes);
    }
  }
  if (result.succeeded <= 0) {
    if (result.isConflict) return s.fileOpAllConflicts(failed);
    return isCopy
        ? s.fileOpAllCopyFailed(failed, detail)
        : s.fileOpAllMoveFailed(failed, detail);
  }
  return isCopy
      ? s.fileOpPartialCopy(result.succeeded, failed, detail)
      : s.fileOpPartialMove(result.succeeded, failed, detail);
}

/// Confirmation dialog for cloud copy/move. Displays a source summary, target
/// path and conflict policy (default keepBoth); overwrite carries a red
/// unrecoverable warning. During submission it disables controls and prevents
/// dismissal/duplicate confirms. Errors stay in the dialog for retry; the page
/// also shows the Core message SnackBar.
class FileOperationConfirmDialog extends StatefulWidget {
  const FileOperationConfirmDialog({
    super.key,
    required this.kind,
    required this.sources,
    required this.targetPath,
    required this.onConfirm,
  });

  final CloudFileOperationKind kind;
  final List<FileEntry> sources;
  final String targetPath;
  final Future<CloudFileOperationResult> Function(CloudFileConflictPolicy policy)
  onConfirm;

  @override
  State<FileOperationConfirmDialog> createState() =>
      _FileOperationConfirmDialogState();
}

class _FileOperationConfirmDialogState
    extends State<FileOperationConfirmDialog> {
  CloudFileConflictPolicy _policy = CloudFileConflictPolicy.keepBoth;
  bool _submitting = false;
  String? _errorText;

  bool get _isCopy => widget.kind == CloudFileOperationKind.copy;

  Future<void> _submit() async {
    if (_submitting) return;
    setState(() {
      _submitting = true;
      _errorText = null;
    });
    try {
      final CloudFileOperationResult result = await widget.onConfirm(_policy);
      if (!mounted) return;
      Navigator.of(context).pop(result);
    } on CoreException catch (error) {
      if (!mounted) return;
      final String message = error.message.trim();
      setState(() {
        _submitting = false;
        _errorText = message.isEmpty
            ? AppStrings.of(context).genericError
            : message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorText = AppStrings.of(context).genericError;
      });
    }
  }

  String _policyDescription(CloudFileConflictPolicy policy, AppStrings s) {
    return switch (policy) {
      CloudFileConflictPolicy.keepBoth => s.fileOpPolicyKeepBothDesc,
      CloudFileConflictPolicy.skipExisting => s.fileOpPolicySkipExistingDesc,
      CloudFileConflictPolicy.overwrite => s.fileOpPolicyOverwriteDesc,
    };
  }

  String _policyLabel(CloudFileConflictPolicy policy, AppStrings s) {
    return switch (policy) {
      CloudFileConflictPolicy.keepBoth => s.fileOpPolicyKeepBoth,
      CloudFileConflictPolicy.skipExisting => s.fileOpPolicySkipExisting,
      CloudFileConflictPolicy.overwrite => s.fileOpPolicyOverwrite,
    };
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool narrow = MediaQuery.sizeOf(context).width < 520;
    final List<FileEntry> shownSources = widget.sources
        .take(3)
        .toList(growable: false);
    final int remaining = widget.sources.length - shownSources.length;
    final String title = _isCopy
        ? s.fileOpCopyDialogTitle(widget.targetPath)
        : s.fileOpMoveDialogTitle(widget.targetPath);

    final Widget dialog = AlertDialog(
      key: const ValueKey<String>('file-op-confirm-dialog'),
      scrollable: true,
      insetPadding: EdgeInsets.symmetric(
        horizontal: narrow ? 12 : 40,
        vertical: 24,
      ),
      constraints: const BoxConstraints(maxWidth: 500),
      icon: Icon(
        _isCopy ? Icons.copy_all_rounded : Icons.drive_file_move_outlined,
        color: palette.primary,
      ),
      title: Text(title, maxLines: 3, overflow: TextOverflow.ellipsis),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              s.fileOpSourcesLabel(widget.sources.length),
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: palette.textTertiary,
              ),
            ),
            const SizedBox(height: 6),
            Container(
              key: const ValueKey<String>('file-op-confirm-sources'),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
              decoration: BoxDecoration(
                color: palette.surfaceSubtle,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(color: palette.border),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  for (final FileEntry entry in shownSources)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: <Widget>[
                          Icon(
                            entry.isFolder
                                ? Icons.folder_rounded
                                : Icons.insert_drive_file_outlined,
                            size: 15,
                            color: entry.isFolder
                                ? palette.warning
                                : palette.textSecondary,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              entry.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.2,
                                fontWeight: FontWeight.w600,
                                color: palette.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (remaining > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        '+$remaining',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: palette.textTertiary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              s.fileOpTargetLabel,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: palette.textTertiary,
              ),
            ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
              decoration: BoxDecoration(
                color: palette.primarySoft.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(
                  color: palette.primary.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: <Widget>[
                  Icon(Icons.folder_outlined, size: 16, color: palette.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      widget.targetPath,
                      key: const ValueKey<String>('file-op-confirm-target'),
                      style: TextStyle(
                        fontSize: 12.4,
                        height: 1.35,
                        fontWeight: FontWeight.w700,
                        color: palette.primary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              s.fileOpConflictPolicyTitle,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: palette.textTertiary,
              ),
            ),
            const SizedBox(height: 6),
            for (final CloudFileConflictPolicy policy
                in CloudFileConflictPolicy.values) ...<Widget>[
              _FileOpPolicyOption(
                policy: policy,
                label: _policyLabel(policy, s),
                description: _policyDescription(policy, s),
                selected: _policy == policy,
                danger: policy == CloudFileConflictPolicy.overwrite,
                enabled: !_submitting,
                palette: palette,
                onSelected: () => setState(() => _policy = policy),
              ),
              const SizedBox(height: 5),
            ],
            if (_policy == CloudFileConflictPolicy.overwrite) ...<Widget>[
              Container(
                key: const ValueKey<String>('file-op-overwrite-warning'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 9,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: palette.dangerSoft,
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  border: Border.all(
                    color: palette.danger.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Icon(
                      Icons.warning_amber_rounded,
                      size: 17,
                      color: palette.danger,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        s.fileOpOverwriteWarning,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.45,
                          fontWeight: FontWeight.w600,
                          color: palette.danger,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
            ],
            if (_errorText != null) ...<Widget>[
              Container(
                key: const ValueKey<String>('file-op-confirm-error'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 9,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: palette.dangerSoft,
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Icon(
                      Icons.error_outline_rounded,
                      size: 16,
                      color: palette.danger,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _errorText!,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.4,
                          fontWeight: FontWeight.w600,
                          color: palette.danger,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('file-op-confirm-cancel'),
          onPressed: _submitting
              ? null
              : () => Navigator.of(context).pop(),
          child: Text(s.actionCancel),
        ),
        FilledButton(
          key: const ValueKey<String>('file-op-confirm-submit'),
          onPressed: _submitting ? null : _submit,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (_submitting) ...<Widget>[
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: palette.onPrimary,
                  ),
                ),
                const SizedBox(width: 7),
              ],
              Text(
                _submitting
                    ? (_isCopy ? s.fileOpCopying : s.fileOpMoving)
                    : (_isCopy ? s.fileOpCopyConfirm : s.fileOpMoveConfirm),
              ),
            ],
          ),
        ),
      ],
    );
    return PopScope(canPop: !_submitting, child: dialog);
  }
}

class _FileOpPolicyOption extends StatelessWidget {
  const _FileOpPolicyOption({
    required this.policy,
    required this.label,
    required this.description,
    required this.selected,
    required this.danger,
    required this.enabled,
    required this.palette,
    required this.onSelected,
  });

  final CloudFileConflictPolicy policy;
  final String label;
  final String description;
  final bool selected;
  final bool danger;
  final bool enabled;
  final AppPalette palette;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    final Color accent = danger ? palette.danger : palette.primary;
    return Padding(
      padding: const EdgeInsets.only(bottom: 1),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey<String>('file-op-policy-${policy.name}'),
          onTap: enabled ? onSelected : null,
          borderRadius: BorderRadius.circular(AppRadii.md),
          child: Ink(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
            decoration: BoxDecoration(
              color: selected
                  ? accent.withValues(alpha: 0.10)
                  : palette.surfaceSubtle,
              borderRadius: BorderRadius.circular(AppRadii.md),
              border: Border.all(
                color: selected
                    ? accent.withValues(alpha: 0.65)
                    : palette.border,
                width: selected ? 1.4 : 1,
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    selected
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: 18,
                    color: enabled
                        ? (selected ? accent : palette.textTertiary)
                        : palette.textTertiary.withValues(alpha: 0.5),
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 12.6,
                          height: 1.3,
                          fontWeight: FontWeight.w700,
                          color: enabled
                              ? (danger && selected
                                    ? palette.danger
                                    : palette.textPrimary)
                              : palette.textTertiary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        description,
                        style: TextStyle(
                          fontSize: 11.2,
                          height: 1.4,
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
