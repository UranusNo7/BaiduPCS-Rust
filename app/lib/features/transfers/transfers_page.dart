import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/app_formatters.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../data/repositories.dart';
import '../../shared/widgets/app_snackbar.dart';
import '../../shared/widgets/page_header.dart';
import '../../shared/widgets/state_views.dart';
import 'download_batch_selection.dart';
import 'open_local_folder_controller.dart';
import 'transfers_controller.dart';
import 'transfer_jobs_controller.dart';
import 'transfer_jobs_view.dart';
import 'upload_batch_selection.dart';
import 'widgets/download_batch_controls.dart';
import 'widgets/transfer_card.dart';
import 'widgets/upload_batch_controls.dart';
import 'widgets/upload_cleanup_actions.dart';
import 'widgets/upload_scan_banners.dart';

/// Tabs of the Transfers page: downloads, uploads and share-link transfers
/// (「转存」). [TransferKind] stays download/upload only so the transfer list
/// controllers/running badge semantics are unchanged.
enum TransferTab {
  downloads('downloads', 'download'),
  uploads('uploads', 'upload'),
  transfer('transfer', null);

  const TransferTab(this.slug, this.alias);

  /// Canonical URL segment under `/transfers/:tab`.
  final String slug;
  final String? alias;

  TransferKind? get kind => switch (this) {
    TransferTab.downloads => TransferKind.download,
    TransferTab.uploads => TransferKind.upload,
    TransferTab.transfer => null,
  };

  static TransferTab? fromSlug(String? raw) {
    final String value = raw?.trim().toLowerCase() ?? '';
    for (final TransferTab tab in TransferTab.values) {
      if (tab.slug == value || tab.alias == value) return tab;
    }
    return null;
  }
}

/// Transfers domain: segmented tabs for downloads, uploads and transfer jobs,
/// task cards with live progress / speed and pause · resume · retry · remove
/// controls for downloads/uploads, plus the share-link 「转存」 job list.
/// Widths ≥ 860 logical pixels get a queue overview pane on the right.
class TransfersPage extends ConsumerWidget {
  const TransfersPage({super.key, required this.tab});

  final TransferTab tab;

  /// Legacy view used by existing tests/widgets for the download/upload tabs.
  /// The third 「转存」 tab is not a [TransferKind]; use [tab] for routing.
  TransferKind get kind => tab.kind ?? TransferKind.download;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppStrings s = AppStrings.of(context);
    final bool desktop =
        MediaQuery.sizeOf(context).width >= AppBreakpoints.compact;
    final bool isTransferTab = tab == TransferTab.transfer;
    final bool uploadTab = tab == TransferTab.uploads;
    final bool downloadTab = tab == TransferTab.downloads;
    final TransferKind? listKind = tab.kind;
    final AsyncValue<List<TransferTask>>? tasks = listKind == null
        ? null
        : ref.watch(transferListProvider(listKind));
    final AsyncValue<List<TransferJob>>? transferJobs = isTransferTab
        ? ref.watch(transferJobsProvider)
        : null;
    final bool demoMode = ref.watch(demoDataEnabledProvider);
    final OpenFolderCapability? openFolderCapability = ref
        .watch(openFolderCapabilityProvider)
        .value;
    final bool openFolderSupported = openFolderCapability?.supported ?? false;
    final int? downloadsCount = ref
        .watch(transferListProvider(TransferKind.download))
        .value
        ?.length;
    final int? uploadsCount = ref
        .watch(transferListProvider(TransferKind.upload))
        .value
        ?.length;
    bool uploadBatchSupported = false;
    bool downloadBatchSupported = false;
    if (uploadTab) {
      final TransfersRepository repository = ref.watch(
        transfersRepositoryProvider,
      );
      uploadBatchSupported = repository is BatchUploadsRepository;
    }
    if (downloadTab) {
      final TransfersRepository repository = ref.watch(
        transfersRepositoryProvider,
      );
      downloadBatchSupported = repository is BatchDownloadsRepository;
    }
    final UploadBatchSelectionState uploadBatchSelection = uploadBatchSupported
        ? ref.watch(uploadBatchSelectionProvider)
        : const UploadBatchSelectionState();
    final UploadBatchBusyState uploadBatchBusy = uploadBatchSupported
        ? ref.watch(uploadBatchBusyProvider)
        : UploadBatchBusyState.idle;
    final DownloadBatchSelectionState downloadBatchSelection =
        downloadBatchSupported
        ? ref.watch(downloadBatchSelectionProvider)
        : const DownloadBatchSelectionState();
    final DownloadBatchBusyState downloadBatchBusy = downloadBatchSupported
        ? ref.watch(downloadBatchBusyProvider)
        : DownloadBatchBusyState.idle;
    // Both selection state aliases share the same shape, but each tab reads
    // only its own provider instance so selections never cross tabs.
    final UploadBatchSelectionState batchSelection = uploadTab
        ? uploadBatchSelection
        : downloadBatchSelection;
    final bool batchSupported = uploadTab
        ? uploadBatchSupported
        : downloadBatchSupported;
    final bool batchBusy = uploadTab
        ? uploadBatchBusy.busy
        : downloadBatchBusy.busy;
    final List<TransferTask> uploadTasks = uploadTab
        ? (tasks?.value ?? const <TransferTask>[])
        : const <TransferTask>[];
    final List<TransferTask> downloadTasks = downloadTab
        ? (tasks?.value ?? const <TransferTask>[])
        : const <TransferTask>[];
    final bool uploadSelectionMode =
        uploadBatchSupported && uploadBatchSelection.selectionMode;
    final bool downloadSelectionMode =
        downloadBatchSupported && downloadBatchSelection.selectionMode;
    final bool showUploadBatchEntry =
        uploadBatchSupported && uploadTasks.isNotEmpty && !uploadSelectionMode;
    final bool showDownloadBatchEntry =
        downloadBatchSupported &&
        downloadTasks.any(isDownloadBatchDeleteEligible) &&
        !downloadSelectionMode;

    final double horizontal = desktop
        ? AppSizes.desktopPageHPad
        : AppSizes.compactPageHPad;
    final double top = desktop ? AppSpacing.xxl : AppSpacing.md;
    final double bottom = desktop ? AppSpacing.xl : AppSpacing.sm;
    final VoidCallback? enterSelection = uploadBatchBusy.busy
        ? null
        : () {
            ref
                .read(uploadBatchSelectionProvider.notifier)
                .enterSelectionMode();
          };
    final VoidCallback? enterDownloadSelection = downloadBatchBusy.busy
        ? null
        : () {
            ref
                .read(downloadBatchSelectionProvider.notifier)
                .enterSelectionMode();
          };

    return Padding(
      padding: EdgeInsets.fromLTRB(horizontal, top, horizontal, bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          PageHeader(
            title: s.transfersTitle,
            subtitle: desktop ? s.transfersSubtitle : null,
            actions: desktop
                ? uploadTab
                      ? <Widget>[
                          if (showUploadBatchEntry) ...<Widget>[
                            UploadBatchEntryButton(onPressed: enterSelection),
                            const SizedBox(width: 7),
                          ],
                          if (!uploadSelectionMode)
                            const UploadCleanupActions(),
                        ]
                      : downloadTab
                      ? <Widget>[
                          if (showDownloadBatchEntry)
                            DownloadBatchEntryButton(
                              onPressed: enterDownloadSelection,
                            ),
                        ]
                      : const <Widget>[]
                : const <Widget>[],
          ),
          SizedBox(height: desktop ? AppSpacing.lg : AppSpacing.md),
          Align(
            alignment: Alignment.centerLeft,
            child: _TransferTabs(
              tab: tab,
              downloadsCount: downloadsCount,
              uploadsCount: uploadsCount,
              transferCount: isTransferTab
                  ? (transferJobs?.value?.length)
                  : null,
              onSelect: (TransferTab next) {
                if (next != tab) context.go('/transfers/${next.slug}');
              },
            ),
          ),
          if (uploadSelectionMode) ...<Widget>[
            const SizedBox(height: AppSpacing.sm),
            UploadBatchActionBar(
              tasks: uploadTasks,
              selection: uploadBatchSelection,
              busy: uploadBatchBusy,
              onSelectAll: () {
                ref
                    .read(uploadBatchSelectionProvider.notifier)
                    .selectAll(
                      uploadTasks
                          .where(
                            (TransferTask task) =>
                                task.kind == TransferKind.upload,
                          )
                          .map((TransferTask task) => task.id),
                    );
              },
              onClearSelection: () {
                ref
                    .read(uploadBatchSelectionProvider.notifier)
                    .clearSelection();
              },
              onExit: () {
                ref
                    .read(uploadBatchSelectionProvider.notifier)
                    .exitSelectionMode();
              },
              onPause: () => unawaited(
                _handleBatchAction(context, ref, UploadBatchAction.pause),
              ),
              onResume: () => unawaited(
                _handleBatchAction(context, ref, UploadBatchAction.resume),
              ),
              onDelete: () => unawaited(
                _handleBatchAction(context, ref, UploadBatchAction.delete),
              ),
            ),
          ] else if (downloadSelectionMode) ...<Widget>[
            const SizedBox(height: AppSpacing.sm),
            DownloadBatchActionBar(
              tasks: downloadTasks,
              selection: downloadBatchSelection,
              busy: downloadBatchBusy,
              onSelectAll: () {
                if (downloadBatchBusy.busy) return;
                ref
                    .read(downloadBatchSelectionProvider.notifier)
                    .selectAll(
                      selectableDownloadBatchTaskIds(downloadTasks),
                    );
              },
              onClearSelection: () {
                if (downloadBatchBusy.busy) return;
                ref
                    .read(downloadBatchSelectionProvider.notifier)
                    .clearSelection();
              },
              onExit: () {
                if (downloadBatchBusy.busy) return;
                ref
                    .read(downloadBatchSelectionProvider.notifier)
                    .exitSelectionMode();
              },
              onPause: () => unawaited(
                _handleDownloadBatchAction(
                  context,
                  ref,
                  DownloadBatchAction.pause,
                ),
              ),
              onResume: () => unawaited(
                _handleDownloadBatchAction(
                  context,
                  ref,
                  DownloadBatchAction.resume,
                ),
              ),
              onDelete: () => unawaited(
                _handleDownloadBatchAction(
                  context,
                  ref,
                  DownloadBatchAction.delete,
                ),
              ),
            ),
          ] else if (uploadTab && !desktop) ...<Widget>[
            const SizedBox(height: AppSpacing.sm),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 7,
                runSpacing: 6,
                children: <Widget>[
                  if (showUploadBatchEntry)
                    UploadBatchEntryButton(onPressed: enterSelection),
                  const UploadCleanupActions(compact: true),
                ],
              ),
            ),
          ] else if (downloadTab && !desktop) ...<Widget>[
            const SizedBox(height: AppSpacing.sm),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 7,
                runSpacing: 6,
                children: <Widget>[
                  if (showDownloadBatchEntry)
                    DownloadBatchEntryButton(
                      onPressed: enterDownloadSelection,
                    ),
                ],
              ),
            ),
          ],
          SizedBox(height: desktop ? AppSpacing.lg : AppSpacing.md),
          if (uploadTab) const UploadScanBanners(),
          Expanded(
            child: isTransferTab
                ? TransferJobsView(desktop: desktop)
                : LayoutBuilder(
                    builder:
                        (BuildContext context, BoxConstraints constraints) {
                          final Widget list = _TransferList(
                            kind: listKind!,
                            state: tasks!,
                            desktop: desktop,
                            batchSupported: batchSupported,
                            batchSelection: batchSelection,
                            batchBusy: batchBusy,
                            openFolderSupported: openFolderSupported,
                          );
                          if (!desktop || constraints.maxWidth < 860) {
                            return list;
                          }
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              Expanded(child: list),
                              const SizedBox(width: AppSpacing.lg),
                              SizedBox(
                                width: AppSizes.secondaryPaneWidth,
                                child: _TransferOverview(
                                  kind: listKind,
                                  tasks: tasks.value,
                                  demoMode: demoMode,
                                ),
                              ),
                            ],
                          );
                        },
                  ),
          ),
        ],
      ),
    );
  }

  Future<bool> _confirmBatchDelete(BuildContext context, int count) async {
    bool submitting = false;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        final AppStrings ds = AppStrings.of(dialogContext);
        final AppPalette palette = dialogContext.palette;
        return AlertDialog(
          key: const ValueKey<String>('upload-batch-delete-dialog'),
          icon: Icon(Icons.delete_forever_outlined, color: palette.danger),
          title: Text(ds.uploadBatchDeleteTitle),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Text(ds.uploadBatchDeleteBody(count)),
          ),
          actions: <Widget>[
            TextButton(
              key: const ValueKey<String>('upload-batch-delete-cancel'),
              onPressed: submitting
                  ? null
                  : () => Navigator.of(dialogContext).pop(false),
              child: Text(ds.actionCancel),
            ),
            FilledButton(
              key: const ValueKey<String>('upload-batch-delete-confirm'),
              style: FilledButton.styleFrom(
                backgroundColor: palette.danger,
                foregroundColor: Colors.white,
              ),
              onPressed: submitting
                  ? null
                  : () {
                      if (submitting) return;
                      submitting = true;
                      Navigator.of(dialogContext).pop(true);
                    },
              child: Text(ds.uploadBatchDeleteConfirm),
            ),
          ],
        );
      },
    );
    return confirmed == true;
  }

  Future<void> _handleBatchAction(
    BuildContext context,
    WidgetRef ref,
    UploadBatchAction action,
  ) async {
    if (ref.read(uploadBatchBusyProvider).busy) return;
    final UploadBatchSelectionState initialSelection = ref.read(
      uploadBatchSelectionProvider,
    );
    if (initialSelection.selectedIds.isEmpty) return;
    if (action == UploadBatchAction.delete) {
      final bool confirmed = await _confirmBatchDelete(
        context,
        initialSelection.selectedCount,
      );
      if (!confirmed || !context.mounted) return;
      if (ref.read(uploadBatchBusyProvider).busy) return;
    }
    final UploadBatchSelectionState selection = ref.read(
      uploadBatchSelectionProvider,
    );
    final List<String> taskIds = normalizeUploadBatchTaskIds(
      selection.selectedIds,
    );
    if (taskIds.isEmpty) return;
    final List<TransferTask> tasks =
        ref.read(transferListProvider(TransferKind.upload)).value ??
        const <TransferTask>[];
    final Map<String, String> taskNames = <String, String>{
      for (final TransferTask task in tasks) task.id: task.name,
    };
    final AppStrings s = AppStrings.of(context);
    final TransferListController controller = ref.read(
      transferListProvider(TransferKind.upload).notifier,
    );
    try {
      final UploadBatchResult result = switch (action) {
        UploadBatchAction.pause => await controller.batchPause(taskIds),
        UploadBatchAction.resume => await controller.batchResume(taskIds),
        UploadBatchAction.delete => await controller.batchDelete(taskIds),
      };
      if (!context.mounted) return;
      if (result.hasFailures) {
        AppSnackBar.show(
          context,
          s.uploadBatchPartialSummary(result.successCount, result.failedCount),
          isError: result.successCount == 0,
        );
        await _showBatchFailureDialog(context, result, taskNames);
      } else {
        final String message = switch (action) {
          UploadBatchAction.pause => s.uploadBatchPauseDone(
            result.successCount,
          ),
          UploadBatchAction.resume => s.uploadBatchResumeDone(
            result.successCount,
          ),
          UploadBatchAction.delete => s.uploadBatchDeleteDone(
            result.successCount,
          ),
        };
        AppSnackBar.show(context, message);
      }
    } on CoreException catch (error) {
      if (!context.mounted) return;
      final String message = error.code == 'DEMO_UNAVAILABLE'
          ? s.demoCoreError
          : (error.message.trim().isNotEmpty
                ? error.message.trim()
                : s.genericError);
      AppSnackBar.show(context, message, isError: true);
    } catch (_) {
      if (!context.mounted) return;
      AppSnackBar.show(context, s.genericError, isError: true);
    }
  }

  Future<({bool deleteFiles})?> _confirmDownloadBatchDelete(
    BuildContext context,
    int count,
  ) {
    return showDialog<({bool deleteFiles})>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dialogContext) =>
          _DownloadBatchDeleteDialog(count: count),
    );
  }

  Future<void> _handleDownloadBatchAction(
    BuildContext context,
    WidgetRef ref,
    DownloadBatchAction action,
  ) async {
    if (ref.read(downloadBatchBusyProvider).busy) return;
    final DownloadBatchSelectionState initialSelection = ref.read(
      downloadBatchSelectionProvider,
    );
    if (initialSelection.selectedIds.isEmpty) return;
    bool deleteFiles = false;
    if (action == DownloadBatchAction.delete) {
      final ({bool deleteFiles})? choice = await _confirmDownloadBatchDelete(
        context,
        initialSelection.selectedCount,
      );
      if (choice == null || !context.mounted) return;
      deleteFiles = choice.deleteFiles;
      if (ref.read(downloadBatchBusyProvider).busy) return;
    }
    final DownloadBatchSelectionState selection = ref.read(
      downloadBatchSelectionProvider,
    );
    final List<String> taskIds = normalizeDownloadBatchTaskIds(
      selection.selectedIds,
    );
    if (taskIds.isEmpty) return;
    final List<TransferTask> tasks =
        ref.read(transferListProvider(TransferKind.download)).value ??
        const <TransferTask>[];
    final Map<String, String> taskNames = <String, String>{
      for (final TransferTask task in tasks) task.id: task.name,
    };
    final AppStrings s = AppStrings.of(context);
    final TransferListController controller = ref.read(
      transferListProvider(TransferKind.download).notifier,
    );
    try {
      final DownloadBatchResult result = switch (action) {
        DownloadBatchAction.pause => await controller.batchPauseDownloads(
          taskIds,
        ),
        DownloadBatchAction.resume => await controller.batchResumeDownloads(
          taskIds,
        ),
        DownloadBatchAction.delete => await controller.batchDeleteDownloads(
          taskIds,
          deleteFiles: deleteFiles,
        ),
      };
      if (!context.mounted) return;
      if (result.hasFailures) {
        AppSnackBar.show(
          context,
          s.downloadBatchPartialSummary(result.successCount, result.failedCount),
          isError: result.successCount == 0,
        );
        await _showDownloadBatchFailureDialog(context, result, taskNames);
      } else {
        final String message = switch (action) {
          DownloadBatchAction.pause => s.downloadBatchPauseDone(
            result.successCount,
          ),
          DownloadBatchAction.resume => s.downloadBatchResumeDone(
            result.successCount,
          ),
          DownloadBatchAction.delete => s.downloadBatchDeleteDone(
            result.successCount,
          ),
        };
        AppSnackBar.show(context, message);
      }
    } on CoreException catch (error) {
      if (!context.mounted) return;
      final String message = error.code == 'DEMO_UNAVAILABLE'
          ? s.demoCoreError
          : (error.message.trim().isNotEmpty
                ? error.message.trim()
                : s.genericError);
      AppSnackBar.show(context, message, isError: true);
    } catch (_) {
      if (!context.mounted) return;
      AppSnackBar.show(context, s.genericError, isError: true);
    }
  }

  Future<void> _showDownloadBatchFailureDialog(
    BuildContext context,
    DownloadBatchResult result,
    Map<String, String> taskNames,
  ) {
    return showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        final AppStrings ds = AppStrings.of(dialogContext);
        final AppPalette palette = dialogContext.palette;
        final List<DownloadBatchItem> failed = result.failedItems;
        return AlertDialog(
          key: const ValueKey<String>('download-batch-failure-dialog'),
          scrollable: true,
          icon: Icon(Icons.error_outline_rounded, color: palette.danger),
          title: Text(ds.downloadBatchFailureTitle),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  ds.downloadBatchPartialSummary(
                    result.successCount,
                    result.failedCount,
                  ),
                  key: const ValueKey<String>('download-batch-failure-summary'),
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: palette.textSecondary,
                  ),
                ),
                const SizedBox(height: 10),
                for (final DownloadBatchItem item in failed)
                  Padding(
                    key: ValueKey<String>(
                      'download-batch-failure-item-${item.taskId}',
                    ),
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: Icon(
                            Icons.error_outline_rounded,
                            size: 16,
                            color: palette.danger,
                          ),
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                taskNames[item.taskId] ?? item.taskId,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: palette.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                (item.error?.trim().isNotEmpty ?? false)
                                    ? item.error!.trim()
                                    : ds.downloadBatchUnknownItemError,
                                key: ValueKey<String>(
                                  'download-batch-failure-error-${item.taskId}',
                                ),
                                style: TextStyle(
                                  fontSize: 12,
                                  height: 1.4,
                                  color: palette.danger,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              key: const ValueKey<String>('download-batch-failure-close'),
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(ds.downloadBatchFailureClose),
            ),
          ],
        );
      },
    );
  }

  Future<void> _showBatchFailureDialog(
    BuildContext context,
    UploadBatchResult result,
    Map<String, String> taskNames,
  ) {
    return showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        final AppStrings ds = AppStrings.of(dialogContext);
        final AppPalette palette = dialogContext.palette;
        final List<UploadBatchItem> failed = result.failedItems;
        return AlertDialog(
          key: const ValueKey<String>('upload-batch-failure-dialog'),
          scrollable: true,
          icon: Icon(Icons.error_outline_rounded, color: palette.danger),
          title: Text(ds.uploadBatchFailureTitle),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  ds.uploadBatchPartialSummary(
                    result.successCount,
                    result.failedCount,
                  ),
                  key: const ValueKey<String>('upload-batch-failure-summary'),
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: palette.textSecondary,
                  ),
                ),
                const SizedBox(height: 10),
                for (final UploadBatchItem item in failed)
                  Padding(
                    key: ValueKey<String>(
                      'upload-batch-failure-item-${item.taskId}',
                    ),
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.only(top: 1),
                          child: Icon(
                            Icons.error_outline_rounded,
                            size: 16,
                            color: palette.danger,
                          ),
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                taskNames[item.taskId] ?? item.taskId,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: palette.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                (item.error?.trim().isNotEmpty ?? false)
                                    ? item.error!.trim()
                                    : ds.uploadBatchUnknownItemError,
                                key: ValueKey<String>(
                                  'upload-batch-failure-error-${item.taskId}',
                                ),
                                style: TextStyle(
                                  fontSize: 12,
                                  height: 1.4,
                                  color: palette.danger,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              key: const ValueKey<String>('upload-batch-failure-close'),
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(ds.uploadBatchFailureClose),
            ),
          ],
        );
      },
    );
  }
}

/// Confirmation dialog for batch-deleting file download records. The
/// "delete local files" checkbox is off by default and is only forwarded as
/// `deleteFiles=true` when explicitly checked. [_submitting] guards against a
/// double confirmation before the dialog pops with the chosen option.
class _DownloadBatchDeleteDialog extends StatefulWidget {
  const _DownloadBatchDeleteDialog({required this.count});

  final int count;

  @override
  State<_DownloadBatchDeleteDialog> createState() =>
      _DownloadBatchDeleteDialogState();
}

class _DownloadBatchDeleteDialogState
    extends State<_DownloadBatchDeleteDialog> {
  bool _deleteFiles = false;
  bool _submitting = false;

  void _setDeleteFiles(bool value) {
    if (_submitting) return;
    setState(() => _deleteFiles = value);
  }

  void _confirm() {
    if (_submitting) return;
    setState(() => _submitting = true);
    Navigator.of(context).pop((deleteFiles: _deleteFiles));
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    return AlertDialog(
      key: const ValueKey<String>('download-batch-delete-dialog'),
      scrollable: true,
      icon: Icon(Icons.delete_forever_outlined, color: palette.danger),
      title: Text(s.downloadBatchDeleteTitle),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              s.downloadBatchDeleteBody(widget.count),
              key: const ValueKey<String>('download-batch-delete-body'),
              style: TextStyle(
                fontSize: 13,
                height: 1.5,
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SizedBox(
                  width: 32,
                  height: 30,
                  child: Checkbox(
                    key: const ValueKey<String>(
                      'download-batch-delete-files-checkbox',
                    ),
                    value: _deleteFiles,
                    onChanged: _submitting
                        ? null
                        : (bool? value) => _setDeleteFiles(value ?? false),
                    activeColor: palette.danger,
                    checkColor: Colors.white,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _submitting
                        ? null
                        : () => _setDeleteFiles(!_deleteFiles),
                    child: Padding(
                      padding: const EdgeInsets.only(top: 5, bottom: 5),
                      child: Text(
                        s.downloadBatchDeleteFilesLabel,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              _deleteFiles
                  ? s.downloadBatchDeleteFilesOnWarning
                  : s.downloadBatchDeleteFilesOffHint,
              key: const ValueKey<String>('download-batch-delete-files-hint'),
              style: TextStyle(
                fontSize: 12,
                height: 1.45,
                fontWeight: _deleteFiles ? FontWeight.w600 : FontWeight.w400,
                color: _deleteFiles ? palette.danger : palette.textSecondary,
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('download-batch-delete-cancel'),
          onPressed: _submitting
              ? null
              : () => Navigator.of(context).pop(),
          child: Text(s.actionCancel),
        ),
        FilledButton(
          key: const ValueKey<String>('download-batch-delete-confirm'),
          style: FilledButton.styleFrom(
            backgroundColor: palette.danger,
            foregroundColor: Colors.white,
          ),
          onPressed: _submitting ? null : _confirm,
          child: Text(s.downloadBatchDeleteConfirm),
        ),
      ],
    );
  }
}

BoxDecoration _cardDecoration(BuildContext context) {
  final AppPalette palette = context.palette;
  return BoxDecoration(
    color: palette.surface,
    borderRadius: BorderRadius.circular(AppRadii.xl),
    border: Border.all(color: palette.border),
    boxShadow: <BoxShadow>[
      BoxShadow(
        color: palette.shadow.withValues(alpha: context.isDark ? 0.22 : 0.04),
        blurRadius: 24,
        offset: const Offset(0, 8),
      ),
    ],
  );
}

// -----------------------------------------------------------------------------
// Tabs
// -----------------------------------------------------------------------------

class _TransferTabs extends StatelessWidget {
  const _TransferTabs({
    required this.tab,
    required this.downloadsCount,
    required this.uploadsCount,
    required this.transferCount,
    required this.onSelect,
  });

  final TransferTab tab;
  final int? downloadsCount;
  final int? uploadsCount;
  final int? transferCount;
  final ValueChanged<TransferTab> onSelect;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: palette.surfaceSubtle,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: palette.border),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _TransferTab(
              tab: TransferTab.downloads,
              selected: tab == TransferTab.downloads,
              count: downloadsCount,
              icon: Icons.download_rounded,
              label: s.transfersTabDownloads,
              onTap: () => onSelect(TransferTab.downloads),
            ),
            const SizedBox(width: 2),
            _TransferTab(
              tab: TransferTab.uploads,
              selected: tab == TransferTab.uploads,
              count: uploadsCount,
              icon: Icons.upload_rounded,
              label: s.transfersTabUploads,
              onTap: () => onSelect(TransferTab.uploads),
            ),
            const SizedBox(width: 2),
            _TransferTab(
              tab: TransferTab.transfer,
              selected: tab == TransferTab.transfer,
              count: transferCount,
              icon: Icons.swap_horiz_rounded,
              label: s.transfersTabTransfer,
              onTap: () => onSelect(TransferTab.transfer),
            ),
          ],
        ),
      ),
    );
  }
}

class _TransferTab extends StatelessWidget {
  const _TransferTab({
    required this.tab,
    required this.selected,
    required this.count,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final TransferTab tab;
  final bool selected;
  final int? count;
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final bool dark = context.isDark;
    return Material(
      color: selected ? palette.surface : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        key: ValueKey<String>('transfer-tab-${tab.slug}'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        hoverColor: palette.primary.withValues(alpha: 0.055),
        child: Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 13),
          decoration: selected
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: palette.border.withValues(alpha: 0.75),
                  ),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: palette.shadow.withValues(
                        alpha: dark ? 0.30 : 0.07,
                      ),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                )
              : null,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                icon,
                size: 16,
                color: selected ? palette.primary : palette.textSecondary,
              ),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.2,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? palette.primary : palette.textSecondary,
                ),
              ),
              if (count != null) ...<Widget>[
                const SizedBox(width: 7),
                Container(
                  height: 18,
                  constraints: const BoxConstraints(minWidth: 20),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selected ? palette.primarySoft : palette.surface,
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    border: selected ? null : Border.all(color: palette.border),
                  ),
                  child: Text(
                    '$count',
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.1,
                      fontWeight: FontWeight.w700,
                      fontFeatures: AppTypography.tabular,
                      color: selected ? palette.primary : palette.textTertiary,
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
}

// -----------------------------------------------------------------------------
// Task list
// -----------------------------------------------------------------------------

class _TransferList extends ConsumerWidget {
  const _TransferList({
    required this.kind,
    required this.state,
    required this.desktop,
    required this.batchSupported,
    required this.batchSelection,
    required this.batchBusy,
    this.openFolderSupported = false,
  });

  final TransferKind kind;
  final AsyncValue<List<TransferTask>> state;
  final bool desktop;
  final bool batchSupported;
  final UploadBatchSelectionState batchSelection;
  final bool batchBusy;
  final bool openFolderSupported;

  Future<bool?> _confirmFolderCancel(BuildContext context, TransferTask task) {
    return showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        final AppStrings ds = AppStrings.of(dialogContext);
        final AppPalette palette = dialogContext.palette;
        return AlertDialog(
          key: const ValueKey<String>('folder-cancel-dialog'),
          icon: Icon(Icons.folder_delete_outlined, color: palette.danger),
          title: Text(ds.transferFolderCancelTitle),
          content: Text(ds.transferFolderCancelBody(task.name)),
          actions: <Widget>[
            TextButton(
              key: const ValueKey<String>('folder-cancel-dismiss'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(ds.transferFolderCancelDismiss),
            ),
            FilledButton(
              key: const ValueKey<String>('folder-cancel-confirm'),
              style: FilledButton.styleFrom(
                backgroundColor: palette.danger,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(ds.transferFolderCancelConfirm),
            ),
          ],
        );
      },
    );
  }

  Future<void> _handleAction(
    BuildContext context,
    WidgetRef ref,
    TransferTask task,
    TransferAction action,
  ) async {
    final AppStrings s = AppStrings.of(context);
    // A batch operation on this tab locks every single-card action (including
    // folder actions, which stay visible in download selection mode).
    if (task.kind == TransferKind.download &&
        ref.read(downloadBatchBusyProvider).busy) {
      return;
    }
    if (task.kind == TransferKind.upload &&
        ref.read(uploadBatchBusyProvider).busy) {
      return;
    }
    final TransferListController controller = ref.read(
      transferListProvider(task.kind).notifier,
    );
    final bool isFolder = task.isFolder && task.kind == TransferKind.download;
    try {
      switch (action) {
        case TransferAction.pause:
          await controller.pause(task.id, isFolder: isFolder);
        case TransferAction.resume:
          await controller.resume(task.id, isFolder: isFolder);
        case TransferAction.retry:
          await controller.retry(task.id, isFolder: isFolder);
        case TransferAction.remove:
          if (isFolder) {
            // Cancelling a folder download removes its record while keeping
            // files that were already downloaded locally (deleteFiles=false).
            final bool? confirmed = await _confirmFolderCancel(context, task);
            if (confirmed != true || !context.mounted) return;
            await controller.remove(task.id, isFolder: true);
            if (context.mounted) {
              AppSnackBar.show(context, s.transferFolderCancelled(task.name));
            }
          } else {
            await controller.remove(task.id);
            if (context.mounted) {
              AppSnackBar.show(context, s.transferRemoved(task.name));
            }
          }
      }
    } on CoreException catch (error) {
      if (!context.mounted) return;
      AppSnackBar.show(
        context,
        error.code == 'DEMO_UNAVAILABLE' ? s.demoCoreError : error.message,
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;

    return state.when(
      loading: () => _TransferListSkeleton(desktop: desktop),
      error: (Object error, StackTrace stackTrace) => DecoratedBox(
        decoration: _cardDecoration(context),
        child: AppErrorState(
          title: s.transfersErrorTitle,
          message: error is CoreException && error.code == 'DEMO_UNAVAILABLE'
              ? s.demoCoreError
              : error is CoreException
              ? error.message
              : s.genericError,
          retryLabel: s.actionRetry,
          onRetry: () => ref.invalidate(transferListProvider(kind)),
        ),
      ),
      data: (List<TransferTask> tasks) {
        if (tasks.isEmpty) {
          final bool isDownloads = kind == TransferKind.download;
          return DecoratedBox(
            decoration: _cardDecoration(context),
            child: AppEmptyState(
              icon: isDownloads
                  ? Icons.cloud_download_outlined
                  : Icons.cloud_upload_outlined,
              title: isDownloads
                  ? s.transfersEmptyDownloadsTitle
                  : s.transfersEmptyUploadsTitle,
              message: isDownloads
                  ? s.transfersEmptyDownloadsBody
                  : s.transfersEmptyUploadsBody,
              accent: isDownloads ? palette.primary : palette.teal,
              actionLabel: s.actionBrowseFiles,
              actionIcon: Icons.folder_open_rounded,
              onAction: () => context.go('/files'),
            ),
          );
        }
        final bool selectionMode =
            batchSupported && batchSelection.selectionMode;
        return ListView.separated(
          padding: const EdgeInsets.only(bottom: 8),
          itemCount: tasks.length,
          separatorBuilder: (BuildContext context, int index) =>
              const SizedBox(height: AppSpacing.md),
          itemBuilder: (BuildContext context, int index) {
            final TransferTask task = tasks[index];
            return TransferCard(
              key: ValueKey<String>('transfer-task-${task.id}'),
              task: task,
              desktop: desktop,
              batchSelectionMode: selectionMode,
              batchSelected:
                  selectionMode && batchSelection.isSelected(task.id),
              batchBusy: batchBusy,
              openFolderSupported: openFolderSupported,
              onOpenFolder: openFolderSupported
                  ? (String path) =>
                        ref.read(systemRepositoryProvider).openLocalFolder(path)
                  : null,
              onBatchToggle: selectionMode
                  ? () {
                      if (batchBusy) return;
                      if (task.kind == TransferKind.download) {
                        if (task.isFolder) return;
                        ref
                            .read(downloadBatchSelectionProvider.notifier)
                            .toggle(task.id);
                      } else {
                        ref
                            .read(uploadBatchSelectionProvider.notifier)
                            .toggle(task.id);
                      }
                    }
                  : null,
              onAction: (TransferAction action) =>
                  _handleAction(context, ref, task, action),
            );
          },
        );
      },
    );
  }
}

// -----------------------------------------------------------------------------
// Queue overview (secondary pane)
// -----------------------------------------------------------------------------

class _TransferOverview extends StatelessWidget {
  const _TransferOverview({
    required this.kind,
    required this.tasks,
    required this.demoMode,
  });

  final TransferKind kind;
  final List<TransferTask>? tasks;
  final bool demoMode;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final Color accent = kind == TransferKind.download
        ? palette.primary
        : palette.teal;
    final List<TransferTask>? data = tasks;

    return Container(
      decoration: _cardDecoration(context),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  Icons.insights_rounded,
                  size: 14,
                  color: palette.textTertiary,
                ),
                const SizedBox(width: 6),
                Text(
                  s.transfersOverviewTitle,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.3,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                    color: palette.textTertiary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            if (data == null) ...<Widget>[
              const SkeletonBox(width: 88, height: 10, radius: 4),
              const SizedBox(height: 9),
              const SkeletonBox(
                width: 168,
                height: 26,
                radius: 7,
                strong: true,
              ),
              const SizedBox(height: AppSpacing.xl),
              for (int i = 0; i < 4; i++) ...<Widget>[
                const SkeletonBox(height: 12, radius: 4),
                const SizedBox(height: 16),
              ],
            ] else
              ..._buildStats(context, s, palette, accent, data),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildStats(
    BuildContext context,
    AppStrings s,
    AppPalette palette,
    Color accent,
    List<TransferTask> data,
  ) {
    final ThemeData theme = Theme.of(context);
    int running = 0;
    int paused = 0;
    int queued = 0;
    int completed = 0;
    int failed = 0;
    double speed = 0;
    for (final TransferTask task in data) {
      switch (task.status) {
        case TransferStatus.running:
          running++;
          speed += task.speedBytesPerSecond;
        case TransferStatus.paused:
          paused++;
        case TransferStatus.queued:
          queued++;
        case TransferStatus.completed:
          completed++;
        case TransferStatus.failed:
          failed++;
      }
    }
    final List<(Color, int)> segments = <(Color, int)>[
      (accent, running),
      (palette.warning, paused),
      (palette.textTertiary.withValues(alpha: 0.45), queued),
      (palette.success, completed),
      (palette.danger, failed),
    ].where(((Color, int) entry) => entry.$2 > 0).toList(growable: false);

    return <Widget>[
      Text(
        s.transfersOverviewSpeed,
        style: TextStyle(
          fontSize: 12,
          height: 1.3,
          color: palette.textSecondary,
        ),
      ),
      const SizedBox(height: 3),
      Text(
        speed > 0 ? AppFormatters.speed(speed) : s.transfersOverviewIdle,
        style: theme.textTheme.headlineMedium?.copyWith(
          fontSize: 25,
          height: 1.25,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.5,
          color: palette.textPrimary,
          fontFeatures: AppTypography.tabular,
        ),
      ),
      const SizedBox(height: AppSpacing.lg),
      if (segments.isNotEmpty) ...<Widget>[
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadii.pill),
          child: SizedBox(
            height: 6,
            child: Row(
              children: <Widget>[
                for (int i = 0; i < segments.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(width: 2),
                  Expanded(
                    flex: segments[i].$2,
                    child: ColoredBox(color: segments[i].$1),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
      ],
      _OverviewStat(
        color: accent,
        label: s.transfersOverviewActive,
        count: running,
      ),
      _OverviewStat(
        color: palette.warning,
        label: s.transfersOverviewPaused,
        count: paused,
      ),
      _OverviewStat(
        color: palette.textTertiary,
        label: s.transfersOverviewQueue,
        count: queued,
      ),
      _OverviewStat(
        color: palette.success,
        label: s.transfersOverviewDone,
        count: completed,
      ),
      _OverviewStat(
        color: palette.danger,
        label: s.transfersOverviewFailed,
        count: failed,
      ),
      if (demoMode) ...<Widget>[
        const SizedBox(height: AppSpacing.lg),
        Container(
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: palette.surfaceSubtle,
            borderRadius: BorderRadius.circular(AppRadii.lg),
            border: Border.all(color: palette.border.withValues(alpha: 0.7)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  Icons.science_outlined,
                  size: 15,
                  color: palette.textTertiary,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  s.transfersDemoNote,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.65,
                    color: palette.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    ];
  }
}

class _OverviewStat extends StatelessWidget {
  const _OverviewStat({
    required this.color,
    required this.label,
    required this.count,
  });

  final Color color;
  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: <Widget>[
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.3,
                color: palette.textSecondary,
              ),
            ),
          ),
          Text(
            '$count',
            style: TextStyle(
              fontSize: 13,
              height: 1.3,
              fontWeight: FontWeight.w600,
              color: palette.textPrimary,
              fontFeatures: AppTypography.tabular,
            ),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Loading skeleton
// -----------------------------------------------------------------------------

class _TransferListSkeleton extends StatelessWidget {
  const _TransferListSkeleton({required this.desktop});

  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return ListView.separated(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 8),
      itemCount: 4,
      separatorBuilder: (BuildContext context, int index) =>
          const SizedBox(height: AppSpacing.md),
      itemBuilder: (BuildContext context, int index) {
        return Container(
          padding: EdgeInsets.all(desktop ? 16 : 14),
          decoration: _cardDecoration(context),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const SkeletonBox(
                    width: 40,
                    height: 40,
                    radius: 11,
                    strong: true,
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        FractionallySizedBox(
                          widthFactor: index.isEven ? 0.48 : 0.58,
                          alignment: Alignment.centerLeft,
                          child: const SkeletonBox(
                            height: 13,
                            radius: 5,
                            strong: true,
                          ),
                        ),
                        const SizedBox(height: 9),
                        const FractionallySizedBox(
                          widthFactor: 0.66,
                          alignment: Alignment.centerLeft,
                          child: SkeletonBox(height: 9, radius: 4),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  const SkeletonBox(width: 60, height: 20, radius: 10),
                ],
              ),
              const SizedBox(height: 16),
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadii.pill),
                child: LinearProgressIndicator(
                  value: 0.2 + index * 0.17,
                  minHeight: 6,
                  color: palette.skeletonStrong,
                  backgroundColor: palette.skeleton,
                ),
              ),
              const SizedBox(height: 11),
              Row(
                children: <Widget>[
                  SkeletonBox(
                    width: index.isEven ? 110 : 128,
                    height: 9,
                    radius: 4,
                    color: palette.skeleton,
                  ),
                  const Spacer(),
                  SkeletonBox(
                    width: 58,
                    height: 9,
                    radius: 4,
                    color: palette.skeleton,
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
