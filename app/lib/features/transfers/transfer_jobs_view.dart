import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/app_formatters.dart';
import '../../data/models.dart';
import '../../shared/widgets/app_snackbar.dart';
import '../../shared/widgets/state_views.dart';
import 'transfer_jobs_controller.dart';

enum _JobBusyKind { cancel, delete }

/// 「转存」 tab: initial skeleton / error retry / empty guidance / job cards with
/// progress, localised status, error details, created time and cancel/delete
/// actions with confirmation + loading guards. Supports pull-to-refresh and a
/// top refresh button; Core `transfer` events refresh silently via the
/// controller (this widget just watches the provider).
class TransferJobsView extends ConsumerStatefulWidget {
  const TransferJobsView({super.key, required this.desktop});

  final bool desktop;

  @override
  ConsumerState<TransferJobsView> createState() => _TransferJobsViewState();
}

class _TransferJobsViewState extends ConsumerState<TransferJobsView> {
  bool _refreshing = false;
  final Map<String, _JobBusyKind> _busy = <String, _JobBusyKind>{};

  bool get _locked => _refreshing || _busy.isNotEmpty;

  String _message(Object error, AppStrings s) {
    if (error is CoreException) {
      final String message = error.message.trim();
      if (message.isNotEmpty) {
        return error.code == 'DEMO_UNAVAILABLE' ? s.demoCoreError : message;
      }
    }
    return s.genericError;
  }

  Future<void> _refresh() async {
    if (_locked) return;
    final List<TransferJob>? current = ref.read(transferJobsProvider).value;
    if (current == null) return;
    setState(() => _refreshing = true);
    try {
      await ref.read(transferJobsProvider.notifier).refresh();
    } catch (error) {
      if (!mounted) return;
      AppSnackBar.show(
        context,
        _message(error, AppStrings.of(context)),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _cancelJob(TransferJob job) async {
    final String id = job.id;
    if (_busy.containsKey(id)) return;
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        final AppStrings ds = AppStrings.of(dialogContext);
        return AlertDialog(
          key: const ValueKey<String>('transfer-job-cancel-dialog'),
          icon: Icon(Icons.cancel_outlined, color: palette.warning),
          title: Text(ds.transferJobCancelTitle),
          content: Text(ds.transferJobCancelBody(job.displayName)),
          actions: <Widget>[
            TextButton(
              key: const ValueKey<String>('transfer-job-cancel-dismiss'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(ds.transferJobCancelDismiss),
            ),
            FilledButton(
              key: const ValueKey<String>('transfer-job-cancel-confirm'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(ds.transferJobCancelConfirm),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy[id] = _JobBusyKind.cancel);
    try {
      await ref.read(transferJobsProvider.notifier).cancelJob(id);
      if (!mounted) return;
      AppSnackBar.show(context, s.transferJobCancelledToast);
    } catch (error) {
      if (!mounted) return;
      AppSnackBar.show(context, _message(error, s), isError: true);
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _deleteJob(TransferJob job) async {
    final String id = job.id;
    if (_busy.containsKey(id)) return;
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        final AppStrings ds = AppStrings.of(dialogContext);
        return AlertDialog(
          key: const ValueKey<String>('transfer-job-delete-dialog'),
          icon: Icon(Icons.delete_outline_rounded, color: palette.danger),
          title: Text(ds.transferJobDeleteTitle),
          content: Text(ds.transferJobDeleteBody(job.displayName)),
          actions: <Widget>[
            TextButton(
              key: const ValueKey<String>('transfer-job-delete-dismiss'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(ds.transferJobDeleteDismiss),
            ),
            FilledButton(
              key: const ValueKey<String>('transfer-job-delete-confirm'),
              style: FilledButton.styleFrom(
                backgroundColor: palette.danger,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(ds.transferJobDeleteConfirm),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy[id] = _JobBusyKind.delete);
    try {
      await ref.read(transferJobsProvider.notifier).deleteJob(id);
      if (!mounted) return;
      AppSnackBar.show(context, s.transferJobDeletedToast);
    } catch (error) {
      if (!mounted) return;
      AppSnackBar.show(context, _message(error, s), isError: true);
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final AsyncValue<List<TransferJob>> async = ref.watch(transferJobsProvider);
    final bool loading = async.isLoading;
    final List<TransferJob>? jobs = loading ? null : async.value;
    final bool canRefresh =
        !_locked && !loading && !async.hasError && jobs != null;

    final Widget refreshButton = widget.desktop
        ? OutlinedButton.icon(
            key: const ValueKey<String>('transfer-jobs-refresh-button'),
            onPressed: canRefresh ? () => unawaited(_refresh()) : null,
            icon: _refreshing
                ? const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded, size: 17),
            label: Text(s.transferJobsRefresh),
          )
        : IconButton(
            key: const ValueKey<String>('transfer-jobs-refresh-button'),
            tooltip: s.transferJobsRefresh,
            onPressed: canRefresh ? () => unawaited(_refresh()) : null,
            icon: _refreshing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded, size: 20),
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: jobs != null && !async.hasError
                  ? Text(
                      s.transferJobsCount(jobs.length),
                      key: const ValueKey<String>('transfer-jobs-count'),
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: palette.textSecondary,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            refreshButton,
          ],
        ),
        const SizedBox(height: 8),
        Expanded(
          child: loading
              ? const _TransferJobsSkeleton()
              : async.hasError
              ? Container(
                  key: const ValueKey<String>('transfer-jobs-error'),
                  decoration: BoxDecoration(
                    color: palette.surface,
                    borderRadius: BorderRadius.circular(AppRadii.xl),
                    border: Border.all(color: palette.border),
                  ),
                  child: AppErrorState(
                    title: s.transferJobsErrorTitle,
                    message: _message(async.error ?? '', s),
                    retryLabel: s.actionRetry,
                    onRetry: () => ref.invalidate(transferJobsProvider),
                  ),
                )
              : _buildJobs(context, s, palette, jobs ?? const <TransferJob>[]),
        ),
      ],
    );
  }

  Widget _buildJobs(
    BuildContext context,
    AppStrings s,
    AppPalette palette,
    List<TransferJob> jobs,
  ) {
    if (jobs.isEmpty) {
      return RefreshIndicator(
        color: palette.primary,
        backgroundColor: palette.surface,
        onRefresh: _refresh,
        child: CustomScrollView(
          key: const ValueKey<String>('transfer-jobs-list'),
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: <Widget>[
            SliverFillRemaining(
              hasScrollBody: false,
              child: Container(
                key: const ValueKey<String>('transfer-jobs-empty-state'),
                decoration: BoxDecoration(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(AppRadii.xl),
                  border: Border.all(color: palette.border),
                ),
                child: AppEmptyState(
                  icon: Icons.swap_horiz_rounded,
                  title: s.transferJobsEmptyTitle,
                  message: s.transferJobsEmptyBody,
                  accent: palette.primary,
                  actionLabel: s.transferJobsBrowseFiles,
                  actionIcon: Icons.folder_open_rounded,
                  onAction: () => context.go('/files'),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      color: palette.primary,
      backgroundColor: palette.surface,
      onRefresh: _refresh,
      child: ListView.separated(
        key: const ValueKey<String>('transfer-jobs-list'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 8),
        itemCount: jobs.length,
        separatorBuilder: (BuildContext context, int index) =>
            SizedBox(height: widget.desktop ? AppSpacing.md : 10),
        itemBuilder: (BuildContext context, int index) {
          final TransferJob job = jobs[index];
          return _TransferJobCard(
            key: ValueKey<String>('transfer-job-card-${job.id}'),
            job: job,
            desktop: widget.desktop,
            busy: _busy[job.id],
            actionsDisabled: _refreshing || _busy.containsKey(job.id),
            onCancel: () => unawaited(_cancelJob(job)),
            onDelete: () => unawaited(_deleteJob(job)),
          );
        },
      ),
    );
  }
}

class _TransferJobCard extends StatelessWidget {
  const _TransferJobCard({
    super.key,
    required this.job,
    required this.desktop,
    required this.busy,
    required this.actionsDisabled,
    required this.onCancel,
    required this.onDelete,
  });

  final TransferJob job;
  final bool desktop;
  final _JobBusyKind? busy;
  final bool actionsDisabled;
  final VoidCallback onCancel;
  final VoidCallback onDelete;

  (Color, String) _statusVisual(AppStrings s, AppPalette palette) {
    return switch (job.status) {
      TransferJobStatus.queued => (
        palette.textSecondary,
        s.transferJobStatusQueued,
      ),
      TransferJobStatus.checkingShare => (
        palette.primary,
        s.transferJobStatusChecking,
      ),
      TransferJobStatus.transferring => (
        palette.primary,
        s.transferJobStatusTransferring,
      ),
      TransferJobStatus.transferFailed => (
        palette.danger,
        s.transferJobStatusTransferFailed,
      ),
      TransferJobStatus.transferred => (
        palette.success,
        s.transferJobStatusTransferred,
      ),
      TransferJobStatus.downloading => (
        palette.teal,
        s.transferJobStatusDownloading,
      ),
      TransferJobStatus.downloadFailed => (
        palette.danger,
        s.transferJobStatusDownloadFailed,
      ),
      TransferJobStatus.cleaning => (
        palette.warning,
        s.transferJobStatusCleaning,
      ),
      TransferJobStatus.completed => (
        palette.success,
        s.transferJobStatusCompleted,
      ),
      TransferJobStatus.unknown => (
        palette.warning,
        job.rawStatus.trim().isNotEmpty &&
                job.rawStatus.trim().toLowerCase() != 'unknown'
            ? s.transferJobUnknownStatus(job.rawStatus.trim())
            : s.transferJobStatusUnknown,
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool dark = context.isDark;
    final (Color statusColor, String statusLabel) = _statusVisual(s, palette);
    final Color accent = statusColor;
    final String id = job.id;
    final bool active = job.status.isActive;
    final String? error = job.error?.trim();
    final bool hasError = error != null && error.isNotEmpty;
    final DateTime? created = job.createdAt;
    final bool cancelBusy = busy == _JobBusyKind.cancel;
    final bool deleteBusy = busy == _JobBusyKind.delete;
    final String? localDownloadPath = job.localDownloadPath?.trim();
    final bool hasLocalDownloadPath =
        localDownloadPath != null && localDownloadPath.isNotEmpty;
    final String autoDownloadPath = hasLocalDownloadPath
        ? localDownloadPath
        : s.transferJobAutoDownloadDefault;

    return Container(
      padding: EdgeInsets.all(desktop ? 16 : 14),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.xl),
        border: Border.all(color: palette.border),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: palette.shadow.withValues(alpha: dark ? 0.22 : 0.04),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: dark ? 0.18 : 0.10),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(Icons.swap_horiz_rounded, size: 21, color: accent),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Tooltip(
                      message: job.displayName,
                      waitDuration: const Duration(milliseconds: 400),
                      child: Text(
                        job.displayName,
                        key: ValueKey<String>('transfer-job-name-$id'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.2,
                          height: 1.32,
                          fontWeight: FontWeight.w600,
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Tooltip(
                      message: job.savePath,
                      waitDuration: const Duration(milliseconds: 400),
                      child: Text(
                        s.transferJobSavedTo(job.savePath),
                        key: ValueKey<String>('transfer-job-save-path-$id'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.35,
                          color: palette.textTertiary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                key: ValueKey<String>('transfer-job-status-$id'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 3.5,
                ),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: dark ? 0.18 : 0.09),
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Container(
                      width: 5,
                      height: 5,
                      decoration: BoxDecoration(
                        color: statusColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      statusLabel,
                      style: TextStyle(
                        fontSize: 10.5,
                        height: 1.25,
                        fontWeight: FontWeight.w600,
                        color: statusColor,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (job.autoDownload) ...<Widget>[
            const SizedBox(height: 8),
            Row(
              key: ValueKey<String>('transfer-job-auto-download-$id'),
              children: <Widget>[
                Icon(
                  Icons.download_for_offline_outlined,
                  size: 15,
                  color: palette.primary,
                ),
                const SizedBox(width: 5),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2.5,
                  ),
                  decoration: BoxDecoration(
                    color: palette.primarySoft,
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                  ),
                  child: Text(
                    s.transferJobAutoDownload,
                    key: ValueKey<String>('transfer-job-auto-download-badge-$id'),
                    style: TextStyle(
                      fontSize: 10.2,
                      height: 1.2,
                      fontWeight: FontWeight.w700,
                      color: palette.primary,
                    ),
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Tooltip(
                    message: autoDownloadPath,
                    waitDuration: const Duration(milliseconds: 400),
                    child: Text(
                      autoDownloadPath,
                      key: ValueKey<String>(
                        hasLocalDownloadPath
                            ? 'transfer-job-download-path-$id'
                            : 'transfer-job-download-default-$id',
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.8,
                        height: 1.3,
                        color: palette.textSecondary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (hasError) ...<Widget>[
            const SizedBox(height: 9),
            Container(
              key: ValueKey<String>('transfer-job-error-$id'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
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
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      error,
                      key: ValueKey<String>('transfer-job-error-text-$id'),
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.8,
                        height: 1.42,
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 11),
          if (job.hasTotal) ...<Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    child: LinearProgressIndicator(
                      value: job.progress,
                      minHeight: 6,
                      color: accent,
                      backgroundColor: palette.skeleton,
                      semanticsLabel: job.displayName,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                SizedBox(
                  width: 40,
                  child: Text(
                    AppFormatters.percent(job.progress),
                    key: ValueKey<String>('transfer-job-percent-$id'),
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.2,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                      fontFeatures: AppTypography.tabular,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
          ],
          Text(
            job.hasTotal
                ? s.transferJobProgress(job.transferredCount, job.totalCount)
                : s.transferJobFileCount(job.files.length),
            key: ValueKey<String>('transfer-job-progress-$id'),
            style: TextStyle(
              fontSize: 11.5,
              height: 1.35,
              fontWeight: FontWeight.w500,
              color: palette.textSecondary,
              fontFeatures: AppTypography.tabular,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              if (created != null)
                Text(
                  s.transferJobCreatedAt(AppFormatters.shortDateTime(created)),
                  key: ValueKey<String>('transfer-job-created-$id'),
                  style: TextStyle(
                    fontSize: 10.8,
                    height: 1.3,
                    color: palette.textTertiary,
                    fontFeatures: AppTypography.tabular,
                  ),
                ),
              if (job.hasDownloadTasks)
                Text(
                  s.transferJobDownloadHint(job.downloadTaskIds.length),
                  key: ValueKey<String>('transfer-job-download-hint-$id'),
                  style: TextStyle(
                    fontSize: 10.8,
                    height: 1.3,
                    fontWeight: FontWeight.w500,
                    color: palette.teal,
                  ),
                ),
              if (job.failedDownloadsCount > 0)
                Text(
                  s.transferJobFailedDownloads(job.failedDownloadsCount),
                  key: ValueKey<String>('transfer-job-failed-downloads-$id'),
                  style: TextStyle(
                    fontSize: 10.8,
                    height: 1.3,
                    fontWeight: FontWeight.w600,
                    color: palette.danger,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Divider(height: 14, color: palette.border.withValues(alpha: 0.65)),
          Wrap(
            alignment: WrapAlignment.end,
            runSpacing: 2,
            children: <Widget>[
              if (active)
                TextButton.icon(
                  key: ValueKey<String>('transfer-job-cancel-$id'),
                  onPressed: actionsDisabled ? null : onCancel,
                  style: TextButton.styleFrom(
                    foregroundColor: palette.warning,
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    textStyle: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  icon: cancelBusy
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.cancel_outlined, size: 16),
                  label: Text(
                    cancelBusy
                        ? s.transferJobCancelling
                        : s.transferJobCancelAction,
                  ),
                )
              else
                TextButton.icon(
                  key: ValueKey<String>('transfer-job-delete-$id'),
                  onPressed: actionsDisabled ? null : onDelete,
                  style: TextButton.styleFrom(
                    foregroundColor: palette.danger,
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    textStyle: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  icon: deleteBusy
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.delete_outline_rounded, size: 16),
                  label: Text(
                    deleteBusy
                        ? s.transferJobDeleting
                        : s.transferJobDeleteAction,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TransferJobsSkeleton extends StatelessWidget {
  const _TransferJobsSkeleton();

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return ListView.separated(
      key: const ValueKey<String>('transfer-jobs-skeleton'),
      physics: const NeverScrollableScrollPhysics(),
      itemCount: 4,
      separatorBuilder: (BuildContext context, int index) =>
          const SizedBox(height: AppSpacing.md),
      itemBuilder: (BuildContext context, int index) {
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(AppRadii.xl),
            border: Border.all(color: palette.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const SkeletonBox(width: 40, height: 40, radius: 11),
                  const SizedBox(width: 11),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        SkeletonBox(
                          width: 180,
                          height: 13,
                          radius: 5,
                          strong: true,
                        ),
                        SizedBox(height: 8),
                        SkeletonBox(width: 130, height: 10, radius: 4),
                      ],
                    ),
                  ),
                  SizedBox(width: 8),
                  SkeletonBox(width: 52, height: 19, radius: 10),
                ],
              ),
              const SizedBox(height: 14),
              const SkeletonBox(width: double.infinity, height: 6, radius: 3),
              const SizedBox(height: 10),
              const SkeletonBox(width: 150, height: 10, radius: 4),
            ],
          ),
        );
      },
    );
  }
}
