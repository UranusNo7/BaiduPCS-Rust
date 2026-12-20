import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_palette.dart';
import '../../../data/models.dart';
import '../../../data/providers.dart';
import '../../../shared/widgets/app_snackbar.dart';
import '../transfers_controller.dart';

enum _UploadClearKind { completed, failed }

/// Upload-tab-only cleanup actions. Clearing removes Core task records only;
/// local files and files already uploaded to the cloud are never deleted.
class UploadCleanupActions extends ConsumerStatefulWidget {
  const UploadCleanupActions({super.key, this.compact = false});

  final bool compact;

  @override
  ConsumerState<UploadCleanupActions> createState() =>
      _UploadCleanupActionsState();
}

class _UploadCleanupActionsState extends ConsumerState<UploadCleanupActions> {
  _UploadClearKind? _busy;

  Future<void> _clear(_UploadClearKind kind, int count) async {
    if (_busy != null || count <= 0) return;
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool completed = kind == _UploadClearKind.completed;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        final AppStrings ds = AppStrings.of(dialogContext);
        return AlertDialog(
          key: const ValueKey<String>('upload-clear-dialog'),
          icon: Icon(
            completed ? Icons.done_all_rounded : Icons.delete_sweep_outlined,
            color: completed ? palette.success : palette.danger,
          ),
          title: Text(
            completed
                ? ds.uploadClearCompletedTitle
                : ds.uploadClearFailedTitle,
          ),
          content: Text(
            completed
                ? ds.uploadClearCompletedBody(count)
                : ds.uploadClearFailedBody(count),
          ),
          actions: <Widget>[
            TextButton(
              key: const ValueKey<String>('upload-clear-dismiss'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(ds.uploadClearDismiss),
            ),
            FilledButton(
              key: const ValueKey<String>('upload-clear-confirm'),
              style: FilledButton.styleFrom(
                backgroundColor: completed ? palette.primary : palette.danger,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(ds.uploadClearConfirm),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = kind);
    try {
      final int cleared = completed
          ? await ref.read(transfersRepositoryProvider).clearCompletedUploads()
          : await ref.read(transfersRepositoryProvider).clearFailedUploads();
      if (!mounted) return;
      ref.invalidate(transferListProvider(TransferKind.upload));
      AppSnackBar.show(
        context,
        completed
            ? s.uploadClearCompletedDone(cleared)
            : s.uploadClearFailedDone(cleared),
      );
    } on CoreException catch (error) {
      if (!mounted) return;
      final String message = error.code == 'DEMO_UNAVAILABLE'
          ? s.demoCoreError
          : (error.message.trim().isNotEmpty
                ? error.message.trim()
                : s.genericError);
      AppSnackBar.show(context, message, isError: true);
    } catch (_) {
      if (!mounted) return;
      AppSnackBar.show(context, s.genericError, isError: true);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final AsyncValue<List<TransferTask>> async = ref.watch(
      transferListProvider(TransferKind.upload),
    );
    final List<TransferTask> tasks = async.isLoading
        ? const <TransferTask>[]
        : (async.value ?? const <TransferTask>[]);
    final int completedCount = tasks
        .where((TransferTask task) => task.status == TransferStatus.completed)
        .length;
    final int failedCount = tasks
        .where((TransferTask task) => task.status == TransferStatus.failed)
        .length;
    final bool busy = _busy != null;
    final bool compact = widget.compact;
    final ButtonStyle style = OutlinedButton.styleFrom(
      visualDensity: VisualDensity.compact,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      minimumSize: const Size(0, 36),
      padding: EdgeInsets.symmetric(horizontal: compact ? 9 : 11),
      textStyle: const TextStyle(fontSize: 11.8, fontWeight: FontWeight.w600),
    );
    return Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 7,
      runSpacing: 6,
      children: <Widget>[
        OutlinedButton.icon(
          key: const ValueKey<String>('upload-clear-completed-button'),
          onPressed: busy || completedCount <= 0
              ? null
              : () => unawaited(
                  _clear(_UploadClearKind.completed, completedCount),
                ),
          style: style,
          icon: _busy == _UploadClearKind.completed
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(Icons.done_all_rounded, size: 16, color: palette.success),
          label: Text(
            _busy == _UploadClearKind.completed
                ? s.uploadClearing
                : s.uploadClearCompleted,
          ),
        ),
        OutlinedButton.icon(
          key: const ValueKey<String>('upload-clear-failed-button'),
          onPressed: busy || failedCount <= 0
              ? null
              : () => unawaited(_clear(_UploadClearKind.failed, failedCount)),
          style: style,
          icon: _busy == _UploadClearKind.failed
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(
                  Icons.delete_sweep_outlined,
                  size: 16,
                  color: palette.danger,
                ),
          label: Text(
            _busy == _UploadClearKind.failed
                ? s.uploadClearing
                : s.uploadClearFailed,
          ),
        ),
      ],
    );
  }
}
