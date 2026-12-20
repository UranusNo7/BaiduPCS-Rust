import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/app_formatters.dart';
import '../../data/models.dart';
import '../../data/remote_paths.dart';
import '../../shared/widgets/app_snackbar.dart';
import '../../shared/widgets/page_header.dart';
import '../../shared/widgets/state_views.dart';
import 'offline_controller.dart';

/// Real offline-download (Baidu CloudDl) page for the active account.
///
/// Lists remote cloud-download records, supports manual / pull-to-refresh
/// (Core refresh semantics), adding a task (HTTP/HTTPS, magnet or ed2k),
/// cancelling running tasks and removing terminal records (plus clearing all
/// records). Cancellation/deletion errors keep the current list intact.
class OfflinePage extends ConsumerStatefulWidget {
  const OfflinePage({super.key});

  @override
  ConsumerState<OfflinePage> createState() => _OfflinePageState();
}

class _OfflinePageState extends ConsumerState<OfflinePage> {
  bool _refreshing = false;
  bool _clearing = false;
  int? _busyTaskId;

  bool get _locked => _refreshing || _clearing || _busyTaskId != null;

  String _errorMessage(Object error, AppStrings s) {
    if (error is CoreException) {
      final String message = error.message.trim();
      if (message.isNotEmpty) return message;
    }
    return s.genericError;
  }

  String _taskName(CloudDlTask task, AppStrings s) {
    final String name = task.displayName;
    return name.isEmpty ? s.offlineUnnamedTask(task.taskId) : name;
  }

  void _showMessage(String message, {bool isError = false}) {
    if (!mounted) return;
    AppSnackBar.show(context, message, isError: isError);
  }

  Future<void> _handleRefresh() async {
    if (_locked) return;
    final List<CloudDlTask>? current = ref.read(offlineTasksProvider).value;
    // Initial loading / initial error have their own states; manual refresh is
    // only meaningful once there is a successful snapshot to keep as fallback.
    if (current == null) return;
    setState(() => _refreshing = true);
    try {
      await ref.read(offlineTasksProvider.notifier).refresh();
    } catch (error) {
      if (!mounted) return;
      _showMessage(_errorMessage(error, AppStrings.of(context)), isError: true);
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _cancelTask(CloudDlTask task) async {
    if (_locked) return;
    final AppStrings s = AppStrings.of(context);
    setState(() => _busyTaskId = task.taskId);
    try {
      final OfflineOperationResult result = await ref
          .read(offlineTasksProvider.notifier)
          .cancelTask(task.taskId);
      if (!mounted) return;
      if (result.success) {
        _showMessage(s.offlineCancelSuccess(_taskName(task, s)));
      } else {
        final String message = result.message?.trim() ?? '';
        _showMessage(
          message.isEmpty ? s.offlineOperationFailed : message,
          isError: true,
        );
      }
    } catch (error) {
      if (!mounted) return;
      _showMessage(_errorMessage(error, s), isError: true);
    } finally {
      if (mounted) setState(() => _busyTaskId = null);
    }
  }

  Future<void> _confirmDelete(CloudDlTask task) async {
    if (_locked) return;
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        final AppStrings ds = AppStrings.of(dialogContext);
        final AppPalette dialogPalette = dialogContext.palette;
        return AlertDialog(
          icon: Icon(Icons.delete_outline_rounded, color: palette.danger),
          title: Text(ds.offlineDeleteConfirmTitle),
          content: Text(ds.offlineDeleteConfirmBody(_taskName(task, ds))),
          actions: <Widget>[
            TextButton(
              key: const ValueKey<String>('offline-delete-cancel'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(ds.actionCancel),
            ),
            FilledButton(
              key: const ValueKey<String>('offline-delete-confirm'),
              style: FilledButton.styleFrom(
                backgroundColor: dialogPalette.danger,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(ds.actionDelete),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    await _deleteTask(task, s);
  }

  Future<void> _deleteTask(CloudDlTask task, AppStrings s) async {
    if (_locked) return;
    setState(() => _busyTaskId = task.taskId);
    try {
      final OfflineOperationResult result = await ref
          .read(offlineTasksProvider.notifier)
          .deleteTask(task.taskId);
      if (!mounted) return;
      if (result.success) {
        _showMessage(s.offlineDeleteSuccess(_taskName(task, s)));
      } else {
        final String message = result.message?.trim() ?? '';
        _showMessage(
          message.isEmpty ? s.offlineOperationFailed : message,
          isError: true,
        );
      }
    } catch (error) {
      if (!mounted) return;
      _showMessage(_errorMessage(error, s), isError: true);
    } finally {
      if (mounted) setState(() => _busyTaskId = null);
    }
  }

  Future<void> _confirmClear() async {
    if (_locked) return;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        final AppStrings ds = AppStrings.of(dialogContext);
        final AppPalette palette = dialogContext.palette;
        return AlertDialog(
          icon: Icon(Icons.delete_sweep_outlined, color: palette.danger),
          title: Text(ds.offlineClearConfirmTitle),
          content: Text(ds.offlineClearConfirmBody),
          actions: <Widget>[
            TextButton(
              key: const ValueKey<String>('offline-clear-cancel'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(ds.actionCancel),
            ),
            FilledButton(
              key: const ValueKey<String>('offline-clear-confirm'),
              style: FilledButton.styleFrom(
                backgroundColor: palette.danger,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(ds.offlineClearAction),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    final AppStrings s = AppStrings.of(context);
    setState(() => _clearing = true);
    try {
      final int count = await ref
          .read(offlineTasksProvider.notifier)
          .clearTasks();
      if (!mounted) return;
      _showMessage(s.offlineCleared(count));
    } catch (error) {
      if (!mounted) return;
      _showMessage(_errorMessage(error, s), isError: true);
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  Future<void> _openAddDialog() async {
    if (_locked) return;
    await showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) => const _AddOfflineTaskDialog(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<List<CloudDlTask>> asyncTasks = ref.watch(
      offlineTasksProvider,
    );
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool desktop =
        MediaQuery.sizeOf(context).width >= AppBreakpoints.compact;
    final double horizontal = desktop
        ? AppSizes.desktopPageHPad
        : AppSizes.compactPageHPad;
    final double top = desktop ? AppSpacing.xxl : AppSpacing.md;
    final double bottom = desktop ? AppSpacing.xl : AppSpacing.sm;
    final bool loading = asyncTasks.isLoading;
    final bool hasData =
        !loading && !asyncTasks.hasError && asyncTasks.value != null;
    final bool locked = _locked;

    final List<Widget> headerActions = desktop
        ? <Widget>[
            OutlinedButton.icon(
              key: const ValueKey<String>('offline-refresh-button'),
              onPressed: locked || !hasData
                  ? null
                  : () {
                      unawaited(_handleRefresh());
                    },
              icon: _refreshing
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded, size: 17),
              label: Text(s.actionRefresh),
            ),
            const SizedBox(width: AppSpacing.sm),
            FilledButton.icon(
              key: const ValueKey<String>('offline-add-button'),
              onPressed: locked
                  ? null
                  : () {
                      unawaited(_openAddDialog());
                    },
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(s.offlineAddTask),
            ),
          ]
        : <Widget>[
            IconButton(
              key: const ValueKey<String>('offline-refresh-button'),
              tooltip: s.actionRefresh,
              onPressed: locked || !hasData
                  ? null
                  : () {
                      unawaited(_handleRefresh());
                    },
              icon: _refreshing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded, size: 20),
            ),
            IconButton(
              key: const ValueKey<String>('offline-add-button'),
              tooltip: s.offlineAddTask,
              onPressed: locked
                  ? null
                  : () {
                      unawaited(_openAddDialog());
                    },
              icon: const Icon(Icons.add_rounded, size: 22),
            ),
          ];

    return Padding(
      key: const ValueKey<String>('offline-page'),
      padding: EdgeInsets.fromLTRB(horizontal, top, horizontal, bottom),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              PageHeader(
                title: s.offlineTitle,
                subtitle: desktop ? s.offlinePageSubtitle : null,
                actions: headerActions,
              ),
              SizedBox(height: desktop ? AppSpacing.xl : AppSpacing.md),
              Expanded(
                child: _buildBody(context, s, palette, asyncTasks, desktop),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    AppStrings s,
    AppPalette palette,
    AsyncValue<List<CloudDlTask>> asyncTasks,
    bool desktop,
  ) {
    // During initial load OR provider rebuild (e.g. account switch) always show
    // the skeleton: never leak a previous snapshot, even if Riverpod attaches
    // the old value to the loading state while refreshing.
    if (asyncTasks.isLoading) {
      return _OfflineSkeleton(desktop: desktop);
    }
    if (asyncTasks.hasError) {
      final Object? error = asyncTasks.error;
      final String message = error is CoreException
          ? (error.message.trim().isEmpty ? s.genericError : error.message)
          : s.genericError;
      return Container(
        key: const ValueKey<String>('offline-error-state'),
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(AppRadii.xl),
          border: Border.all(color: palette.border),
        ),
        child: AppErrorState(
          title: s.offlineErrorTitle,
          message: message,
          retryLabel: s.actionRetry,
          onRetry: () => ref.invalidate(offlineTasksProvider),
        ),
      );
    }
    final List<CloudDlTask> tasks = asyncTasks.value ?? const <CloudDlTask>[];
    if (tasks.isEmpty) {
      return RefreshIndicator(
        color: palette.primary,
        backgroundColor: palette.surface,
        onRefresh: _handleRefresh,
        child: CustomScrollView(
          key: const ValueKey<String>('offline-list'),
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: <Widget>[
            SliverFillRemaining(
              hasScrollBody: false,
              child: Container(
                key: const ValueKey<String>('offline-empty-state'),
                decoration: BoxDecoration(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(AppRadii.xl),
                  border: Border.all(color: palette.border),
                ),
                child: AppEmptyState(
                  icon: Icons.download_for_offline_outlined,
                  title: s.offlineEmptyTitle,
                  message: s.offlineEmptyBody,
                  accent: palette.primary,
                  actionLabel: s.offlineAddTask,
                  actionIcon: Icons.add_rounded,
                  onAction: () {
                    unawaited(_openAddDialog());
                  },
                ),
              ),
            ),
          ],
        ),
      );
    }

    final bool locked = _locked;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(
              s.offlineTaskCount(tasks.length),
              key: const ValueKey<String>('offline-task-count'),
              style: TextStyle(
                fontSize: 12,
                height: 1.3,
                fontWeight: FontWeight.w500,
                color: palette.textSecondary,
              ),
            ),
            const Spacer(),
            TextButton.icon(
              key: const ValueKey<String>('offline-clear-button'),
              onPressed: locked
                  ? null
                  : () {
                      unawaited(_confirmClear());
                    },
              icon: _clearing
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.delete_sweep_outlined, size: 17),
              label: Text(
                _clearing ? s.offlineClearing : s.offlineClearRecords,
              ),
              style: TextButton.styleFrom(
                foregroundColor: palette.textSecondary,
                visualDensity: VisualDensity.compact,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Expanded(
          child: RefreshIndicator(
            color: palette.primary,
            backgroundColor: palette.surface,
            onRefresh: _handleRefresh,
            child: ListView.builder(
              key: const ValueKey<String>('offline-list'),
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(bottom: AppSpacing.xl),
              itemCount: tasks.length,
              itemBuilder: (BuildContext context, int index) {
                final CloudDlTask task = tasks[index];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _OfflineTaskCard(
                    task: task,
                    desktop: desktop,
                    busy: _busyTaskId == task.taskId,
                    locked: locked,
                    onCancel: () {
                      unawaited(_cancelTask(task));
                    },
                    onDelete: () {
                      unawaited(_confirmDelete(task));
                    },
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _OfflineTaskCard extends StatelessWidget {
  const _OfflineTaskCard({
    required this.task,
    required this.desktop,
    required this.busy,
    required this.locked,
    required this.onCancel,
    required this.onDelete,
  });

  final CloudDlTask task;
  final bool desktop;
  final bool busy;
  final bool locked;
  final VoidCallback onCancel;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final String name = task.displayName.trim().isEmpty
        ? s.offlineUnnamedTask(task.taskId)
        : task.displayName;
    final String statusLabel = task.statusText.trim().isEmpty
        ? switch (task.status) {
            OfflineTaskStatus.running => s.offlineStatusRunning,
            OfflineTaskStatus.completed => s.offlineStatusCompleted,
            OfflineTaskStatus.failed => s.offlineStatusFailed,
            OfflineTaskStatus.cancelled => s.offlineStatusCancelled,
            OfflineTaskStatus.unknown => s.offlineStatusUnknown,
          }
        : task.statusText.trim();
    final Color statusColor = switch (task.status) {
      OfflineTaskStatus.running => palette.primary,
      OfflineTaskStatus.completed => palette.success,
      OfflineTaskStatus.failed => palette.danger,
      OfflineTaskStatus.cancelled => palette.textSecondary,
      OfflineTaskStatus.unknown => palette.warning,
    };
    final IconData statusIcon = switch (task.status) {
      OfflineTaskStatus.running => Icons.downloading_rounded,
      OfflineTaskStatus.completed => Icons.task_alt_rounded,
      OfflineTaskStatus.failed => Icons.error_outline_rounded,
      OfflineTaskStatus.cancelled => Icons.block_rounded,
      OfflineTaskStatus.unknown => Icons.help_outline_rounded,
    };
    final double? progress = task.progress;
    final DateTime? createdAt = task.createdAt;

    return Container(
      key: ValueKey<String>('offline-task-${task.taskId}'),
      padding: EdgeInsets.all(desktop ? 16 : 14),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.xl),
        border: Border.all(color: palette.border),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: palette.shadow.withValues(
              alpha: context.isDark ? 0.24 : 0.04,
            ),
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
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: statusColor.withValues(
                    alpha: context.isDark ? 0.18 : 0.10,
                  ),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(statusIcon, size: 20, color: statusColor),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Text(
                  name,
                  key: ValueKey<String>('offline-task-name-${task.taskId}'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    height: 1.32,
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                key: ValueKey<String>('offline-status-${task.taskId}'),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: statusColor.withValues(
                    alpha: context.isDark ? 0.20 : 0.11,
                  ),
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                ),
                child: Text(
                  statusLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.25,
                    fontWeight: FontWeight.w600,
                    color: statusColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (progress != null) ...<Widget>[
            Row(
              children: <Widget>[
                Text(
                  '${AppFormatters.bytes(task.finishedSize)} / ${AppFormatters.bytes(task.fileSize)}',
                  key: ValueKey<String>('offline-task-size-${task.taskId}'),
                  style: TextStyle(
                    fontSize: 11.2,
                    height: 1.3,
                    color: palette.textSecondary,
                    fontFeatures: AppTypography.tabular,
                  ),
                ),
                const Spacer(),
                Text(
                  AppFormatters.percent(progress),
                  key: ValueKey<String>('offline-task-percent-${task.taskId}'),
                  style: TextStyle(
                    fontSize: 11.2,
                    height: 1.3,
                    fontWeight: FontWeight.w600,
                    color: palette.textSecondary,
                    fontFeatures: AppTypography.tabular,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadii.pill),
              child: LinearProgressIndicator(
                key: ValueKey<String>('offline-task-progress-${task.taskId}'),
                value: progress,
                minHeight: 6,
                backgroundColor: palette.surfaceHover,
                valueColor: AlwaysStoppedAnimation<Color>(statusColor),
              ),
            ),
          ] else
            Text(
              s.offlineSizeUnknown,
              key: ValueKey<String>('offline-task-size-${task.taskId}'),
              style: TextStyle(
                fontSize: 11.2,
                height: 1.3,
                color: palette.textTertiary,
              ),
            ),
          const SizedBox(height: 10),
          _OfflineDetailRow(
            icon: Icons.folder_outlined,
            child: Text(
              task.displaySavePath,
              key: ValueKey<String>('offline-task-path-${task.taskId}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.35,
                color: palette.textSecondary,
              ),
            ),
          ),
          const SizedBox(height: 5),
          _OfflineDetailRow(
            icon: Icons.link_rounded,
            child: Tooltip(
              message: task.displaySourceUrl,
              waitDuration: const Duration(milliseconds: 400),
              child: Text(
                task.displaySourceUrl,
                key: ValueKey<String>('offline-task-source-${task.taskId}'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.2,
                  height: 1.35,
                  color: palette.textTertiary,
                ),
              ),
            ),
          ),
          if (createdAt != null) ...<Widget>[
            const SizedBox(height: 5),
            _OfflineDetailRow(
              icon: Icons.schedule_rounded,
              child: Text(
                s.offlineCreatedAt(AppFormatters.shortDateTime(createdAt)),
                key: ValueKey<String>('offline-task-created-${task.taskId}'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.35,
                  color: palette.textTertiary,
                ),
              ),
            ),
          ],
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerRight,
            child: task.canCancel
                ? TextButton.icon(
                    key: ValueKey<String>('offline-cancel-${task.taskId}'),
                    onPressed: locked ? null : onCancel,
                    icon: busy
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.stop_circle_outlined, size: 17),
                    label: Text(s.offlineCancelTask),
                    style: TextButton.styleFrom(
                      foregroundColor: palette.danger,
                      visualDensity: VisualDensity.compact,
                    ),
                  )
                : TextButton.icon(
                    key: ValueKey<String>('offline-delete-${task.taskId}'),
                    onPressed: locked ? null : onDelete,
                    icon: busy
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.delete_outline_rounded, size: 17),
                    label: Text(s.offlineDeleteRecord),
                    style: TextButton.styleFrom(
                      foregroundColor: palette.textSecondary,
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _OfflineDetailRow extends StatelessWidget {
  const _OfflineDetailRow({required this.icon, required this.child});

  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 14, color: palette.textTertiary),
        ),
        const SizedBox(width: 6),
        Expanded(child: child),
      ],
    );
  }
}

class _OfflineSkeleton extends StatelessWidget {
  const _OfflineSkeleton({required this.desktop});

  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return ListView.separated(
      key: const ValueKey<String>('offline-skeleton'),
      physics: const NeverScrollableScrollPhysics(),
      itemCount: 4,
      separatorBuilder: (BuildContext context, int index) =>
          const SizedBox(height: 10),
      itemBuilder: (BuildContext context, int index) {
        return Container(
          padding: EdgeInsets.all(desktop ? 16 : 14),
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
                  const SkeletonBox(width: 38, height: 38, radius: 11),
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
                        SkeletonBox(width: 110, height: 10, radius: 4),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  const SkeletonBox(width: 58, height: 20, radius: 10),
                ],
              ),
              const SizedBox(height: 14),
              const SkeletonBox(height: 6, radius: 3),
              const SizedBox(height: 12),
              const SkeletonBox(width: 160, height: 10, radius: 4),
              const SizedBox(height: 8),
              const SkeletonBox(width: 220, height: 10, radius: 4),
            ],
          ),
        );
      },
    );
  }
}

class _AddOfflineTaskDialog extends ConsumerStatefulWidget {
  const _AddOfflineTaskDialog();

  @override
  ConsumerState<_AddOfflineTaskDialog> createState() =>
      _AddOfflineTaskDialogState();
}

class _AddOfflineTaskDialogState extends ConsumerState<_AddOfflineTaskDialog> {
  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _pathController = TextEditingController(
    text: '/',
  );
  bool _submitting = false;
  String? _urlError;
  String? _pathError;
  String? _errorText;

  @override
  void dispose() {
    _urlController.dispose();
    _pathController.dispose();
    super.dispose();
  }

  bool _isValidSourceUrl(String value) {
    if (value.isEmpty || RegExp(r'\s').hasMatch(value)) return false;
    final Uri? uri = Uri.tryParse(value);
    if (uri == null) return false;
    final String scheme = uri.scheme.toLowerCase();
    return switch (scheme) {
      'http' || 'https' => uri.host.isNotEmpty,
      'magnet' =>
        value.toLowerCase().startsWith('magnet:?') &&
            (uri.queryParameters['xt']?.trim().isNotEmpty ?? false),
      'ed2k' =>
        value.toLowerCase().startsWith('ed2k://') &&
            RegExp(r'\|file\|[^|]+\|', caseSensitive: false).hasMatch(value),
      _ => false,
    };
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final AppStrings s = AppStrings.of(context);
    final String rawUrl = _urlController.text.trim();
    final String rawPath = _pathController.text.trim();
    String? urlError;
    if (rawUrl.isEmpty) {
      urlError = s.offlineSourceRequired;
    } else if (!_isValidSourceUrl(rawUrl)) {
      urlError = s.offlineSourceInvalid;
    }
    String? pathError;
    String savePath;
    if (rawPath.isEmpty) {
      savePath = '/';
    } else if (!rawPath.startsWith('/')) {
      pathError = s.offlineSavePathInvalid;
      savePath = rawPath;
    } else {
      savePath = normalizeRemotePath(rawPath);
    }
    setState(() {
      _urlError = urlError;
      _pathError = pathError;
      _errorText = null;
    });
    if (urlError != null || pathError != null) return;

    setState(() => _submitting = true);
    final OfflineController controller = ref.read(
      offlineTasksProvider.notifier,
    );
    try {
      await controller.addTask(sourceUrl: rawUrl, savePath: savePath);
      if (!mounted) return;
      final AppStrings done = AppStrings.of(context);
      // Show on the root ScaffoldMessenger before popping this dialog so the
      // feedback survives the dialog route closing.
      AppSnackBar.show(context, done.offlineAdded);
      Navigator.of(context).pop();
      // Refresh after success so the new task appears without another action.
      unawaited(controller.reloadAfterChange());
    } catch (error) {
      if (!mounted) return;
      final AppStrings failed = AppStrings.of(context);
      final String message =
          error is CoreException && error.message.trim().isNotEmpty
          ? error.message.trim()
          : failed.genericError;
      setState(() {
        _submitting = false;
        _errorText = message;
      });
      // A Core add error can be a half-success (task created but automatic
      // download monitor registration failed): refresh the list so the
      // already-created task becomes visible while the dialog keeps the input.
      unawaited(controller.reloadAfterChange());
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    return AlertDialog(
      key: const ValueKey<String>('offline-add-dialog'),
      scrollable: true,
      icon: Icon(Icons.download_for_offline_outlined, color: palette.primary),
      title: Text(s.offlineAddTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            s.offlineAddSubtitle,
            style: TextStyle(
              fontSize: 12.2,
              height: 1.5,
              color: palette.textSecondary,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey<String>('offline-add-url-field'),
            controller: _urlController,
            enabled: !_submitting,
            keyboardType: TextInputType.url,
            autocorrect: false,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: s.offlineSourceLabel,
              hintText: s.offlineSourceHint,
              errorText: _urlError,
              prefixIcon: const Icon(Icons.link_rounded, size: 19),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onChanged: (_) {
              if (_urlError != null || _errorText != null) {
                setState(() {
                  _urlError = null;
                  _errorText = null;
                });
              }
            },
          ),
          const SizedBox(height: 14),
          TextField(
            key: const ValueKey<String>('offline-add-path-field'),
            controller: _pathController,
            enabled: !_submitting,
            autocorrect: false,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) {
              if (!_submitting) unawaited(_submit());
            },
            decoration: InputDecoration(
              labelText: s.offlineSavePathLabel,
              hintText: s.offlineSavePathHint,
              errorText: _pathError,
              prefixIcon: const Icon(Icons.folder_outlined, size: 19),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onChanged: (_) {
              if (_pathError != null || _errorText != null) {
                setState(() {
                  _pathError = null;
                  _errorText = null;
                });
              }
            },
          ),
          if (_errorText != null) ...<Widget>[
            const SizedBox(height: 12),
            Container(
              key: const ValueKey<String>('offline-add-error'),
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
              decoration: BoxDecoration(
                color: palette.dangerSoft,
                borderRadius: BorderRadius.circular(AppRadii.md),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(
                    Icons.error_outline_rounded,
                    size: 17,
                    color: palette.danger,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      _errorText!,
                      key: const ValueKey<String>('offline-add-error-text'),
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.45,
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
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
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  s.offlineAutoDownloadNote,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.45,
                    color: palette.textTertiary,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('offline-add-cancel'),
          onPressed: _submitting ? null : () => Navigator.of(context).pop(),
          child: Text(s.actionCancel),
        ),
        FilledButton(
          key: const ValueKey<String>('offline-add-submit'),
          onPressed: _submitting
              ? null
              : () {
                  unawaited(_submit());
                },
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (_submitting) ...<Widget>[
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
              ],
              Text(_submitting ? s.offlineAdding : s.offlineAddSubmit),
            ],
          ),
        ),
      ],
    );
  }
}
