import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/app_formatters.dart';
import '../../data/core_event_refresh.dart';
import '../../data/core_events.dart';
import '../../data/models.dart';
import '../../shared/widgets/app_snackbar.dart';
import '../../shared/widgets/page_header.dart';
import '../../shared/widgets/state_views.dart';
import '../auth/auth_controller.dart';
import 'backup_advanced_fields.dart';
import 'backup_controller.dart';
import 'backup_create_dialog.dart';
import 'backup_edit_dialog.dart';
import 'backup_key_dialog.dart';
import 'backup_records_cleanup_dialog.dart';

enum _ConfigBusy { toggle, trigger, delete, edit }

enum _TaskBusy { pause, resume, cancel, delete }

/// Real auto-backup page (`/backup`). Independent manager/encryption/config
/// providers let one region fail without blocking the others; config cards
/// expand into per-config task history with load-more and state-aware actions.
/// Progress updates arrive through the shared `coreEventsFeedProvider` stream
/// (`backup` category) and trigger coalesced silent snapshot refreshes; manual
/// refresh/pull-to-refresh and action-driven reloads remain available.
class BackupPage extends ConsumerStatefulWidget {
  const BackupPage({super.key});

  @override
  ConsumerState<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends ConsumerState<BackupPage> {
  final Set<String> _expandedConfigs = <String>{};
  final Map<String, _ConfigBusy> _configBusy = <String, _ConfigBusy>{};
  final Map<String, _TaskBusy> _taskBusy = <String, _TaskBusy>{};
  bool _refreshing = false;
  bool _openingCreate = false;
  bool _openingKeys = false;
  bool _openingCleanup = false;
  StreamSubscription<CoreEvent>? _liveEventsSub;
  CoreEventRefreshBatcher? _liveBatcher;
  CoreEventsFeed? _liveFeed;
  int _liveEpoch = 0;
  String? _accountUid;

  bool get _locked =>
      _refreshing ||
      _openingCreate ||
      _openingKeys ||
      _configBusy.isNotEmpty ||
      _taskBusy.isNotEmpty;

  String _message(Object error, AppStrings s) {
    if (error is CoreException) {
      final String message = error.message.trim();
      if (message.isNotEmpty) {
        return error.code == 'DEMO_UNAVAILABLE' ? s.demoCoreError : message;
      }
    }
    return s.genericError;
  }

  void _showMessage(String message, {bool isError = false}) {
    if (!mounted) return;
    AppSnackBar.show(context, message, isError: isError);
  }

  void _resetLocalStateForAccountChange() {
    _expandedConfigs.clear();
    _configBusy.clear();
    _taskBusy.clear();
    _refreshing = false;
    _openingCreate = false;
    _openingCleanup = false;
    _liveEpoch++;
    _liveBatcher?.reset();
  }

  @override
  void dispose() {
    _detachLiveFeed();
    super.dispose();
  }

  /// Releases the broadcast subscription and every pending coalescing timer
  /// when the page is not the visible shell branch (StatefulShellRoute keeps
  /// offstage branches mounted) or is disposed.
  void _detachLiveFeed() {
    unawaited(_liveEventsSub?.cancel());
    _liveEventsSub = null;
    _liveFeed = null;
    _liveBatcher?.dispose();
    _liveBatcher = null;
    _liveEpoch++;
  }

  void _attachLiveFeed(CoreEventsFeed feed) {
    if (identical(_liveFeed, feed)) return;
    _liveFeed = feed;
    unawaited(_liveEventsSub?.cancel());
    _liveEventsSub = null;
    _liveBatcher ??= CoreEventRefreshBatcher(
      categories: const <String>{'backup'},
      onRefresh: _performLiveRefresh,
    );
    _liveBatcher!.reset();
    _liveEpoch++;
    _liveEventsSub = feed.events.listen((CoreEvent event) {
      if (!mounted) return;
      _liveBatcher?.add(event);
    });
  }

  String? _backupConfigIdFromEvent(CoreEvent event) {
    if (event.normalizedCategory != 'backup') return null;
    final String raw = event.payloadJson.trim();
    if (raw.isEmpty) return null;
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final Object? inner = decoded['event'];
      final Map<dynamic, dynamic> source = inner is Map ? inner : decoded;
      final Object? configId = source['config_id'];
      if (configId is String && configId.trim().isNotEmpty) {
        return configId.trim();
      }
    } catch (_) {
      // Malformed payload: fall back to refreshing all loaded configs.
    }
    return null;
  }

  /// Chooses which already-expanded/loaded task providers a backup event batch
  /// should refresh. `Created` carries `config_id`; other backup events only
  /// carry a backup *task* id (CoreEvent.taskId + payload.task_id), so match
  /// that against already-loaded tasks. Unknown/new task ids refresh all
  /// loaded providers; collapsed configs are never touched.
  Set<String> _targetConfigIdsForEvents(
    List<CoreEvent> events,
    Set<String> loadedExpanded,
  ) {
    final Set<String> targets = <String>{};
    for (final CoreEvent event in events) {
      if (event.isLagged || event.isResync) {
        targets.addAll(loadedExpanded);
        continue;
      }
      if (event.normalizedCategory != 'backup') {
        targets.addAll(loadedExpanded);
        continue;
      }
      final String? createdConfig = _backupConfigIdFromEvent(event);
      if (createdConfig != null) {
        if (loadedExpanded.contains(createdConfig)) targets.add(createdConfig);
        continue;
      }
      final String taskId = event.taskId.trim();
      String? owner;
      if (taskId.isNotEmpty) {
        for (final String configId in loadedExpanded) {
          final BackupTaskListState? tasks = ref
              .read(backupTasksProvider(configId))
              .value;
          if (tasks != null &&
              tasks.tasks.any((BackupTask task) => task.id == taskId)) {
            owner = configId;
            break;
          }
        }
      }
      if (owner != null) {
        targets.add(owner);
      } else {
        targets.addAll(loadedExpanded);
      }
    }
    return targets;
  }

  Future<void> _performLiveRefresh(List<CoreEvent> events) async {
    final int epoch = _liveEpoch;
    if (!mounted || epoch != _liveEpoch) return;
    final List<Future<void>> pending = <Future<void>>[];
    void start(Future<void> Function() action) {
      try {
        pending.add(action().catchError((Object _) {}));
      } catch (_) {
        // Silent refresh failures keep old data and never surface.
      }
    }

    if (ref.read(backupManagerStatusProvider).value != null) {
      start(
        () => ref.read(backupManagerStatusProvider.notifier).silentRefresh(),
      );
    }
    if (ref.read(backupEncryptionStatusProvider).value != null) {
      start(
        () => ref.read(backupEncryptionStatusProvider.notifier).silentRefresh(),
      );
    }
    if (ref.read(backupRecordStatsProvider).value != null) {
      start(
        () => ref.read(backupRecordStatsProvider.notifier).silentRefresh(),
      );
    }
    if (ref.read(backupConfigsProvider).value != null) {
      start(() => ref.read(backupConfigsProvider.notifier).silentRefresh());
    }
    final List<BackupConfig>? configs = ref.read(backupConfigsProvider).value;
    if (configs != null && configs.isNotEmpty) {
      final Set<String> existingConfigIds = <String>{
        for (final BackupConfig config in configs) config.id,
      };
      final Set<String> loadedExpanded = <String>{
        for (final String id in _expandedConfigs)
          if (existingConfigIds.contains(id) &&
              ref.read(backupTasksProvider(id)).value != null)
            id,
      };
      final Set<String> targets = _targetConfigIdsForEvents(
        events,
        loadedExpanded,
      );
      for (final String configId in targets) {
        start(
          () =>
              ref.read(backupTasksProvider(configId).notifier).silentRefresh(),
        );
      }
    }
    await Future.wait(pending);
  }

  // ---------------------------------------------------------------------------
  // Refresh
  // ---------------------------------------------------------------------------

  Future<void> _refreshAll() async {
    if (_locked) return;
    final bool initialLoading =
        ref.read(backupManagerStatusProvider).isLoading ||
        ref.read(backupEncryptionStatusProvider).isLoading ||
        ref.read(backupConfigsProvider).isLoading;
    if (initialLoading) return;
    setState(() => _refreshing = true);
    final List<Object> errors = <Object>[];
    Future<void> attempt(Future<void> Function() action) async {
      try {
        await action();
      } catch (error) {
        errors.add(error);
      }
    }

    final List<Future<void>> taskRefreshes = <Future<void>>[];
    for (final String id in _expandedConfigs.toList()) {
      final AsyncValue<BackupTaskListState> tasks = ref.read(
        backupTasksProvider(id),
      );
      if (tasks.isLoading || tasks.value == null) continue;
      taskRefreshes.add(
        attempt(() => ref.read(backupTasksProvider(id).notifier).refresh()),
      );
    }
    await Future.wait(<Future<void>>[
      attempt(() => ref.read(backupManagerStatusProvider.notifier).refresh()),
      attempt(
        () => ref.read(backupEncryptionStatusProvider.notifier).refresh(),
      ),
      attempt(() => ref.read(backupRecordStatsProvider.notifier).refresh()),
      attempt(() => ref.read(backupConfigsProvider.notifier).refresh()),
      ...taskRefreshes,
    ]);
    if (!mounted) return;
    if (errors.isEmpty) _liveBatcher?.acknowledgeManualRefresh();
    setState(() => _refreshing = false);
    if (errors.isNotEmpty) {
      _showMessage(
        _message(errors.first, AppStrings.of(context)),
        isError: true,
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Create config
  // ---------------------------------------------------------------------------

  Future<void> _openKeyDialog() async {
    if (_locked) return;
    setState(() => _openingKeys = true);
    try {
      await showBackupKeyDialog(context);
    } finally {
      if (mounted && _openingKeys) {
        setState(() => _openingKeys = false);
      }
    }
  }

  Future<void> _openCleanupDialog() async {
    if (_openingCleanup) return;
    setState(() => _openingCleanup = true);
    try {
      await showBackupRecordsCleanupDialog(context);
    } finally {
      if (mounted && _openingCleanup) {
        setState(() => _openingCleanup = false);
      }
    }
  }

  Future<void> _openCreateDialog() async {
    if (_locked) return;
    setState(() => _openingCreate = true);
    try {
      final bool hasKey =
          ref.read(backupEncryptionStatusProvider).value?.hasKey ?? false;
      final BackupCreateOutcome? outcome = await showBackupCreateDialog(
        context,
        hasEncryptionKey: hasKey,
      );
      if (!mounted) return;
      setState(() => _openingCreate = false);
      if (outcome == null) return;
      final AppStrings s = AppStrings.of(context);
      AppSnackBar.show(context, s.backupCreateSuccessToast);
      if (outcome.warnings.isNotEmpty) {
        await _showCreateWarnings(outcome.warnings);
      }
    } finally {
      if (mounted && _openingCreate) {
        setState(() => _openingCreate = false);
      }
    }
  }

  Future<void> _showCreateWarnings(List<String> warnings) async {
    if (!mounted) return;
    final AppPalette palette = context.palette;
    await showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        final AppStrings s = AppStrings.of(dialogContext);
        return AlertDialog(
          key: const ValueKey<String>('backup-create-warnings-dialog'),
          scrollable: true,
          icon: Icon(Icons.warning_amber_rounded, color: palette.warning),
          title: Text(s.backupCreateWarningsTitle),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                for (int i = 0; i < warnings.length; i++)
                  Padding(
                    padding: EdgeInsets.only(
                      bottom: i == warnings.length - 1 ? 0 : 8,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.only(top: 5),
                          child: Container(
                            width: 5,
                            height: 5,
                            decoration: BoxDecoration(
                              color: palette.warning,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            warnings[i],
                            key: ValueKey<String>('backup-create-warning-$i'),
                            style: TextStyle(
                              fontSize: 12.4,
                              height: 1.5,
                              color: palette.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          actions: <Widget>[
            FilledButton(
              key: const ValueKey<String>('backup-create-warnings-close'),
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(s.backupCreateWarningsClose),
            ),
          ],
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Config actions
  // ---------------------------------------------------------------------------

  Future<void> _toggleConfig(BackupConfig config, bool enabled) async {
    if (_locked || _configBusy.containsKey(config.id)) return;
    setState(() => _configBusy[config.id] = _ConfigBusy.toggle);
    final AppStrings s = AppStrings.of(context);
    try {
      final BackupConfig? updated = await ref
          .read(backupConfigsProvider.notifier)
          .setEnabled(config.id, enabled);
      if (!mounted || updated == null) return;
      _showMessage(
        updated.enabled
            ? s.backupConfigEnabledToast
            : s.backupConfigDisabledToast,
      );
    } catch (error) {
      _showMessage(_message(error, s), isError: true);
    } finally {
      if (mounted) setState(() => _configBusy.remove(config.id));
    }
  }

  Future<void> _openEditDialog(BackupConfig config) async {
    if (_locked || _configBusy.containsKey(config.id)) return;
    setState(() => _configBusy[config.id] = _ConfigBusy.edit);
    try {
      final bool hasKey =
          ref.read(backupEncryptionStatusProvider).value?.hasKey ?? false;
      final BackupConfig? updated = await showBackupEditDialog(
        context,
        config: config,
        hasEncryptionKey: hasKey,
      );
      if (!mounted || updated == null) return;
      _showMessage(AppStrings.of(context).backupConfigUpdatedToast);
    } finally {
      if (mounted) {
        setState(() {
          if (_configBusy[config.id] == _ConfigBusy.edit) {
            _configBusy.remove(config.id);
          }
        });
      }
    }
  }

  Future<void> _triggerConfig(BackupConfig config) async {
    if (_locked || _configBusy.containsKey(config.id)) return;
    setState(() => _configBusy[config.id] = _ConfigBusy.trigger);
    final AppStrings s = AppStrings.of(context);
    try {
      final String? taskId = await ref
          .read(backupConfigsProvider.notifier)
          .trigger(config.id);
      if (!mounted || taskId == null) return;
      _showMessage(s.backupTriggeredToast(taskId));
      if (_expandedConfigs.contains(config.id)) {
        try {
          await ref.read(backupTasksProvider(config.id).notifier).refresh();
        } catch (error) {
          _showMessage(_message(error, s), isError: true);
        }
      } else if (mounted) {
        setState(() => _expandedConfigs.add(config.id));
      }
    } catch (error) {
      _showMessage(_message(error, s), isError: true);
    } finally {
      if (mounted) setState(() => _configBusy.remove(config.id));
    }
  }

  Future<void> _confirmDeleteConfig(BackupConfig config) async {
    if (_locked || _configBusy.containsKey(config.id)) return;
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        final AppStrings ds = AppStrings.of(dialogContext);
        return AlertDialog(
          key: const ValueKey<String>('backup-config-delete-dialog'),
          icon: Icon(Icons.delete_outline_rounded, color: palette.danger),
          title: Text(ds.backupConfigDeleteTitle),
          content: Text(ds.backupConfigDeleteBody(config.displayName)),
          actions: <Widget>[
            TextButton(
              key: const ValueKey<String>('backup-config-delete-dismiss'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(ds.backupConfigDeleteDismiss),
            ),
            FilledButton(
              key: const ValueKey<String>('backup-config-delete-confirm'),
              style: FilledButton.styleFrom(
                backgroundColor: palette.danger,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(ds.backupConfigDeleteConfirm),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    setState(() => _configBusy[config.id] = _ConfigBusy.delete);
    try {
      final bool removed = await ref
          .read(backupConfigsProvider.notifier)
          .deleteConfig(config.id);
      if (!mounted) return;
      if (removed) {
        setState(() => _expandedConfigs.remove(config.id));
        _showMessage(s.backupConfigDeletedToast);
      }
    } catch (error) {
      _showMessage(_message(error, s), isError: true);
    } finally {
      if (mounted) setState(() => _configBusy.remove(config.id));
    }
  }

  // ---------------------------------------------------------------------------
  // Task actions
  // ---------------------------------------------------------------------------

  Future<void> _runTaskAction(
    String configId,
    BackupTask task,
    _TaskBusy kind,
  ) async {
    if (_locked || _taskBusy.isNotEmpty || _configBusy.containsKey(configId)) {
      return;
    }
    final AppStrings s = AppStrings.of(context);
    setState(() => _taskBusy[task.id] = kind);
    final BackupTasksController notifier = ref.read(
      backupTasksProvider(configId).notifier,
    );
    try {
      switch (kind) {
        case _TaskBusy.pause:
          await notifier.pauseTask(task.id);
        case _TaskBusy.resume:
          await notifier.resumeTask(task.id);
        case _TaskBusy.cancel:
          await notifier.cancelTask(task.id);
        case _TaskBusy.delete:
          await notifier.deleteTask(task.id);
      }
      if (!mounted) return;
      final String toast = switch (kind) {
        _TaskBusy.pause => s.backupTaskPausedToast,
        _TaskBusy.resume => s.backupTaskResumedToast,
        _TaskBusy.cancel => s.backupTaskCancelledToast,
        _TaskBusy.delete => s.backupTaskDeletedToast,
      };
      _showMessage(toast);
    } catch (error) {
      _showMessage(_message(error, s), isError: true);
    } finally {
      if (mounted) setState(() => _taskBusy.remove(task.id));
    }
  }

  Future<void> _confirmDeleteTask(String configId, BackupTask task) async {
    if (_locked || _taskBusy.isNotEmpty) return;
    final AppPalette palette = context.palette;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        final AppStrings ds = AppStrings.of(dialogContext);
        return AlertDialog(
          key: const ValueKey<String>('backup-task-delete-dialog'),
          icon: Icon(Icons.delete_outline_rounded, color: palette.danger),
          title: Text(ds.backupTaskDeleteTitle),
          content: Text(ds.backupTaskDeleteBody),
          actions: <Widget>[
            TextButton(
              key: const ValueKey<String>('backup-task-delete-dismiss'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(ds.backupTaskDeleteDismiss),
            ),
            FilledButton(
              key: const ValueKey<String>('backup-task-delete-confirm'),
              style: FilledButton.styleFrom(
                backgroundColor: palette.danger,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(ds.backupTaskDeleteConfirm),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    await _runTaskAction(configId, task, _TaskBusy.delete);
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    // Reset synchronously in build when the authenticated account changes so
    // an old account's expanded task providers are never re-watched/rebuilt
    // against the new account's repository during the switch frame.
    final String? accountUid = ref.watch(authUserProvider)?.uid;
    if (accountUid != _accountUid) {
      _accountUid = accountUid;
      _resetLocalStateForAccountChange();
    }
    if (TickerMode.valuesOf(context).enabled) {
      final CoreEventsFeed eventsFeed = ref.watch(coreEventsFeedProvider);
      _attachLiveFeed(eventsFeed);
    } else {
      _detachLiveFeed();
    }
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool desktop =
        MediaQuery.sizeOf(context).width >= AppBreakpoints.compact;
    final double horizontal = desktop
        ? AppSizes.desktopPageHPad
        : AppSizes.compactPageHPad;
    final double top = desktop ? AppSpacing.xxl : AppSpacing.md;
    final double bottom = desktop ? AppSpacing.xl : AppSpacing.sm;

    final AsyncValue<BackupManagerStatus> managerAsync = ref.watch(
      backupManagerStatusProvider,
    );
    final AsyncValue<BackupEncryptionStatus> encryptionAsync = ref.watch(
      backupEncryptionStatusProvider,
    );
    final AsyncValue<List<BackupConfig>> configsAsync = ref.watch(
      backupConfigsProvider,
    );
    ref.listen<AsyncValue<List<BackupConfig>>>(backupConfigsProvider, (
      AsyncValue<List<BackupConfig>>? previous,
      AsyncValue<List<BackupConfig>> next,
    ) {
      final List<BackupConfig>? latest = next.value;
      if (!mounted || latest == null) return;
      final Set<String> liveIds = <String>{
        for (final BackupConfig config in latest) config.id,
      };
      final bool hasStaleExpanded = _expandedConfigs.any(
        (String id) => !liveIds.contains(id),
      );
      final bool hasStaleBusy = _configBusy.keys.any(
        (String id) => !liveIds.contains(id),
      );
      if (hasStaleExpanded || hasStaleBusy) {
        setState(() {
          _expandedConfigs.removeWhere((String id) => !liveIds.contains(id));
          _configBusy.removeWhere((String id, _) => !liveIds.contains(id));
        });
      }
    });
    final bool initialLoading =
        managerAsync.isLoading ||
        encryptionAsync.isLoading ||
        configsAsync.isLoading;
    final bool canRefresh = !_locked && !initialLoading;
    final bool canCreate = !_locked && !initialLoading;

    final List<Widget> headerActions = desktop
        ? <Widget>[
            OutlinedButton.icon(
              key: const ValueKey<String>('backup-refresh-button'),
              onPressed: canRefresh ? () => unawaited(_refreshAll()) : null,
              icon: _refreshing
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded, size: 17),
              label: Text(s.backupRefreshAction),
            ),
            const SizedBox(width: AppSpacing.sm),
            FilledButton.icon(
              key: const ValueKey<String>('backup-new-button'),
              onPressed: canCreate
                  ? () => unawaited(_openCreateDialog())
                  : null,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(s.backupNewAction),
            ),
          ]
        : <Widget>[
            IconButton(
              key: const ValueKey<String>('backup-refresh-button'),
              tooltip: s.backupRefreshAction,
              onPressed: canRefresh ? () => unawaited(_refreshAll()) : null,
              icon: _refreshing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded, size: 20),
            ),
            IconButton(
              key: const ValueKey<String>('backup-new-button'),
              tooltip: s.backupNewAction,
              onPressed: canCreate
                  ? () => unawaited(_openCreateDialog())
                  : null,
              icon: const Icon(Icons.add_circle_outline_rounded, size: 21),
            ),
          ];

    final List<BackupConfig>? configs = configsAsync.hasError
        ? null
        : configsAsync.value;

    return Padding(
      key: const ValueKey<String>('backup-page'),
      padding: EdgeInsets.fromLTRB(horizontal, top, horizontal, bottom),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              PageHeader(
                title: s.backupTitle,
                subtitle: desktop ? s.backupPageSubtitle : null,
                actions: headerActions,
              ),
              SizedBox(height: desktop ? AppSpacing.xl : AppSpacing.md),
              Expanded(
                child: RefreshIndicator(
                  color: palette.primary,
                  backgroundColor: palette.surface,
                  onRefresh: _refreshAll,
                  child: ListView(
                    key: const ValueKey<String>('backup-list'),
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.only(bottom: 12),
                    children: <Widget>[
                      if (desktop)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            const Expanded(child: _ManagerStatusPanel()),
                            const SizedBox(width: AppSpacing.lg),
                            Expanded(
                              child: _EncryptionStatusPanel(
                                onManage: _locked
                                    ? null
                                    : () => unawaited(_openKeyDialog()),
                              ),
                            ),
                          ],
                        )
                      else
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            const _ManagerStatusPanel(),
                            const SizedBox(height: AppSpacing.md),
                            _EncryptionStatusPanel(
                              onManage: _locked
                                  ? null
                                  : () => unawaited(_openKeyDialog()),
                            ),
                          ],
                        ),
                      const SizedBox(height: AppSpacing.md),
                      _BackupRecordsPanel(
                        onCleanup: _openingCleanup
                            ? null
                            : () => unawaited(_openCleanupDialog()),
                      ),
                      const SizedBox(height: AppSpacing.xl),
                      Text(
                        s.backupConfigsSectionTitle(configs?.length ?? 0),
                        key: const ValueKey<String>(
                          'backup-configs-section-title',
                        ),
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: palette.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        s.backupConfigsSectionSubtitle,
                        style: TextStyle(
                          fontSize: 11.8,
                          height: 1.4,
                          color: palette.textSecondary,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      _buildConfigs(context, s, palette, configsAsync, desktop),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildConfigs(
    BuildContext context,
    AppStrings s,
    AppPalette palette,
    AsyncValue<List<BackupConfig>> async,
    bool desktop,
  ) {
    if (async.isLoading) {
      return const _BackupConfigsSkeleton();
    }
    if (async.hasError) {
      return _InlineError(
        key: const ValueKey<String>('backup-configs-error'),
        title: s.backupConfigsLoadErrorTitle,
        message: _message(async.error ?? '', s),
        retryLabel: s.backupRetryAction,
        retryKey: 'backup-configs-retry',
        onRetry: () => ref.invalidate(backupConfigsProvider),
      );
    }
    final List<BackupConfig> configs = async.value ?? const <BackupConfig>[];
    if (configs.isEmpty) {
      return _BackupConfigsEmpty(
        onCreate: canCreateNow ? () => unawaited(_openCreateDialog()) : null,
      );
    }
    return Column(
      key: const ValueKey<String>('backup-configs-list'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (final BackupConfig config in configs)
          Padding(
            padding: EdgeInsets.only(bottom: desktop ? AppSpacing.md : 10),
            child: _buildConfigCard(context, s, palette, config, desktop),
          ),
      ],
    );
  }

  bool get canCreateNow => !_locked && !_refreshing;

  Widget _buildConfigCard(
    BuildContext context,
    AppStrings s,
    AppPalette palette,
    BackupConfig config,
    bool desktop,
  ) {
    final bool dark = context.isDark;
    final _ConfigBusy? busy = _configBusy[config.id];
    final bool expanded = _expandedConfigs.contains(config.id);
    final bool actionsDisabled =
        _refreshing || _openingCreate || busy != null || _taskBusy.isNotEmpty;
    final bool tasksLocked =
        _refreshing || _openingCreate || _configBusy.containsKey(config.id);
    final Color accent = switch (config.direction) {
      BackupDirection.upload => palette.primary,
      BackupDirection.download => palette.teal,
      BackupDirection.sync => palette.success,
      BackupDirection.unknown => palette.textSecondary,
    };
    final String directionLabel = switch (config.direction) {
      BackupDirection.upload => s.backupDirUpload,
      BackupDirection.download => s.backupDirDownload,
      BackupDirection.sync => s.backupDirSync,
      BackupDirection.unknown => s.backupDirUnknown(config.rawDirection),
    };
    final IconData directionIcon = switch (config.direction) {
      BackupDirection.upload => Icons.cloud_upload_outlined,
      BackupDirection.download => Icons.cloud_download_outlined,
      BackupDirection.sync => Icons.sync_rounded,
      BackupDirection.unknown => Icons.help_outline_rounded,
    };
    final IconData transferArrow = switch (config.direction) {
      BackupDirection.download => Icons.arrow_back_rounded,
      BackupDirection.sync => Icons.swap_horiz_rounded,
      _ => Icons.arrow_forward_rounded,
    };
    final bool triggerBusy = busy == _ConfigBusy.trigger;
    final bool deleteBusy = busy == _ConfigBusy.delete;
    final bool toggleBusy = busy == _ConfigBusy.toggle;
    final bool editBusy = busy == _ConfigBusy.edit;
    final DateTime? updatedAt = config.updatedAt;

    return Container(
      key: ValueKey<String>('backup-config-card-${config.id}'),
      padding: EdgeInsets.all(desktop ? 16 : 14),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.xl),
        border: Border.all(
          color: expanded
              ? accent.withValues(alpha: dark ? 0.55 : 0.45)
              : palette.border,
        ),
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
                width: 42,
                height: 42,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: dark ? 0.18 : 0.10),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(directionIcon, size: 21, color: accent),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      config.displayName,
                      key: ValueKey<String>('backup-config-name-${config.id}'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.4,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 5,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: dark ? 0.18 : 0.09),
                            borderRadius: BorderRadius.circular(AppRadii.pill),
                          ),
                          child: Text(
                            directionLabel,
                            key: ValueKey<String>(
                              'backup-config-direction-${config.id}',
                            ),
                            style: TextStyle(
                              fontSize: 10.5,
                              height: 1.2,
                              fontWeight: FontWeight.w600,
                              color: accent,
                            ),
                          ),
                        ),
                        if (config.encryptEnabled)
                          Container(
                            key: ValueKey<String>(
                              'backup-config-encrypt-badge-${config.id}',
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: palette.primarySoft.withValues(
                                alpha: dark ? 0.45 : 0.75,
                              ),
                              borderRadius: BorderRadius.circular(
                                AppRadii.pill,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(
                                  Icons.lock_outline_rounded,
                                  size: 11,
                                  color: palette.primary,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  s.backupConfigEncryptBadge,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    height: 1.2,
                                    fontWeight: FontWeight.w600,
                                    color: palette.primary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        Text(
                          config.enabled
                              ? s.backupConfigEnabledLabel
                              : s.backupConfigDisabledLabel,
                          key: ValueKey<String>(
                            'backup-config-enabled-label-${config.id}',
                          ),
                          style: TextStyle(
                            fontSize: 10.5,
                            height: 1.25,
                            fontWeight: FontWeight.w500,
                            color: config.enabled
                                ? palette.success
                                : palette.textTertiary,
                          ),
                        ),
                      ],
                    ),
                    if (updatedAt != null) ...<Widget>[
                      const SizedBox(height: 4),
                      Text(
                        s.backupConfigUpdatedAt(
                          AppFormatters.shortDateTime(updatedAt),
                        ),
                        key: ValueKey<String>(
                          'backup-config-updated-${config.id}',
                        ),
                        style: TextStyle(
                          fontSize: 10.5,
                          height: 1.3,
                          color: palette.textTertiary,
                          fontFeatures: AppTypography.tabular,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (toggleBusy)
                    Padding(
                      padding: const EdgeInsets.only(right: 2),
                      child: SizedBox(
                        key: ValueKey<String>(
                          'backup-config-toggle-spinner-${config.id}',
                        ),
                        width: 14,
                        height: 14,
                        child: const CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  Switch(
                    key: ValueKey<String>(
                      'backup-config-enabled-switch-${config.id}',
                    ),
                    value: config.enabled,
                    onChanged: actionsDisabled
                        ? null
                        : (bool value) =>
                              unawaited(_toggleConfig(config, value)),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Container(
            key: ValueKey<String>('backup-config-paths-${config.id}'),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: palette.surfaceSubtle,
              borderRadius: BorderRadius.circular(AppRadii.md),
              border: Border.all(color: palette.border.withValues(alpha: 0.7)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                Expanded(
                  child: _PathTile(
                    icon: Icons.folder_outlined,
                    label: s.backupConfigLocalPathLabel,
                    path: config.localPath,
                    textKey: 'backup-config-local-path-${config.id}',
                    iconColor: palette.warning,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Icon(transferArrow, size: 18, color: accent),
                ),
                Expanded(
                  child: _PathTile(
                    icon: Icons.cloud_outlined,
                    label: s.backupConfigRemotePathLabel,
                    path: config.remotePath,
                    textKey: 'backup-config-remote-path-${config.id}',
                    iconColor: palette.primary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Container(
            key: ValueKey<String>('backup-config-advanced-summary-${config.id}'),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: palette.surfaceSubtle.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(AppRadii.md),
              border: Border.all(
                color: palette.border.withValues(alpha: 0.55),
              ),
            ),
            child: Wrap(
              spacing: 12,
              runSpacing: 4,
              children: <Widget>[
                Text(
                  backupWatchSummary(config, s),
                  key: ValueKey<String>(
                    'backup-config-watch-summary-${config.id}',
                  ),
                  style: TextStyle(
                    fontSize: 10.8,
                    height: 1.35,
                    color: palette.textSecondary,
                  ),
                ),
                Text(
                  backupPollSummary(config, s),
                  key: ValueKey<String>(
                    'backup-config-poll-summary-${config.id}',
                  ),
                  style: TextStyle(
                    fontSize: 10.8,
                    height: 1.35,
                    color: palette.textSecondary,
                  ),
                ),
                Text(
                  backupFilterSummary(config, s),
                  key: ValueKey<String>(
                    'backup-config-filter-summary-${config.id}',
                  ),
                  style: TextStyle(
                    fontSize: 10.8,
                    height: 1.35,
                    color: palette.textSecondary,
                  ),
                ),
                Text(
                  backupStrategySummary(config, s),
                  key: ValueKey<String>(
                    'backup-config-strategy-summary-${config.id}',
                  ),
                  style: TextStyle(
                    fontSize: 10.8,
                    height: 1.35,
                    color: palette.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              FilledButton.tonalIcon(
                key: ValueKey<String>('backup-config-trigger-${config.id}'),
                onPressed: actionsDisabled
                    ? null
                    : () => unawaited(_triggerConfig(config)),
                icon: triggerBusy
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.play_arrow_rounded, size: 18),
                label: Text(
                  triggerBusy
                      ? s.backupConfigTriggering
                      : s.backupConfigTriggerAction,
                ),
              ),
              TextButton.icon(
                key: ValueKey<String>(
                  'backup-config-toggle-tasks-${config.id}',
                ),
                onPressed: _refreshing || _openingCreate
                    ? null
                    : () => setState(() {
                        if (!_expandedConfigs.remove(config.id)) {
                          _expandedConfigs.add(config.id);
                        }
                      }),
                icon: Icon(
                  expanded
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  size: 18,
                ),
                label: Text(
                  expanded ? s.backupConfigHideTasks : s.backupConfigShowTasks,
                ),
              ),
              TextButton.icon(
                key: ValueKey<String>('backup-config-delete-${config.id}'),
                onPressed: actionsDisabled
                    ? null
                    : () => unawaited(_confirmDeleteConfig(config)),
                style: TextButton.styleFrom(foregroundColor: palette.danger),
                icon: deleteBusy
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.delete_outline_rounded, size: 17),
                label: Text(
                  deleteBusy
                      ? s.backupConfigDeleting
                      : s.backupConfigDeleteAction,
                ),
              ),
              TextButton.icon(
                key: ValueKey<String>('backup-edit-${config.id}'),
                onPressed: actionsDisabled
                    ? null
                    : () => unawaited(_openEditDialog(config)),
                icon: const Icon(Icons.edit_outlined, size: 17),
                label: Text(
                  editBusy
                      ? s.backupConfigEditing
                      : s.backupConfigEditAction,
                ),
              ),
            ],
          ),
          if (expanded) ...<Widget>[
            const SizedBox(height: 10),
            Divider(height: 1, color: palette.border.withValues(alpha: 0.7)),
            const SizedBox(height: 12),
            _BackupTasksSection(
              configId: config.id,
              taskBusy: _taskBusy,
              actionsLocked: tasksLocked,
              onPause: (BackupTask task) =>
                  unawaited(_runTaskAction(config.id, task, _TaskBusy.pause)),
              onResume: (BackupTask task) =>
                  unawaited(_runTaskAction(config.id, task, _TaskBusy.resume)),
              onCancel: (BackupTask task) =>
                  unawaited(_runTaskAction(config.id, task, _TaskBusy.cancel)),
              onDelete: (BackupTask task) =>
                  unawaited(_confirmDeleteTask(config.id, task)),
            ),
          ],
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Shared small widgets
// -----------------------------------------------------------------------------

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({
    super.key,
    required this.title,
    required this.icon,
    required this.child,
    required this.iconColor,
  });

  final String title;
  final IconData icon;
  final Widget child;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.xl),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: iconColor.withValues(
                    alpha: context.isDark ? 0.18 : 0.10,
                  ),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon, size: 17, color: iconColor),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: palette.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

class _PanelSkeleton extends StatelessWidget {
  const _PanelSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: const <Widget>[
        Row(
          children: <Widget>[
            Expanded(child: SkeletonBox(height: 34, radius: 9)),
            SizedBox(width: 8),
            Expanded(child: SkeletonBox(height: 34, radius: 9)),
            SizedBox(width: 8),
            Expanded(child: SkeletonBox(height: 34, radius: 9)),
          ],
        ),
        SizedBox(height: 10),
        SkeletonBox(width: 210, height: 11, radius: 4),
      ],
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.label,
    required this.value,
    required this.valueKey,
    this.valueColor,
  });

  final String label;
  final String value;
  final String valueKey;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Container(
      width: 112,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
      decoration: BoxDecoration(
        color: palette.surfaceSubtle,
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10.3,
              height: 1.3,
              color: palette.textTertiary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            key: ValueKey<String>(valueKey),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13.5,
              height: 1.25,
              fontWeight: FontWeight.w700,
              color: valueColor ?? palette.textPrimary,
              fontFeatures: AppTypography.tabular,
            ),
          ),
        ],
      ),
    );
  }
}

class _BackupRecordsPanel extends ConsumerWidget {
  const _BackupRecordsPanel({required this.onCleanup});

  final VoidCallback? onCleanup;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final AsyncValue<BackupRecordStats> async = ref.watch(
      backupRecordStatsProvider,
    );
    return _OverviewCard(
      key: const ValueKey<String>('backup-records-panel'),
      title: s.backupRecordsPanelTitle,
      icon: Icons.history_rounded,
      iconColor: palette.primary,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          async.when(
            loading: () => const _PanelSkeleton(
              key: ValueKey<String>('backup-records-loading'),
            ),
            error: (Object error, StackTrace stack) => _InlineError(
              key: const ValueKey<String>('backup-records-error'),
              title: s.backupRecordsLoadErrorTitle,
              message: _backupErrorMessage(error, s),
              messageKey: 'backup-records-error-text',
              retryLabel: s.backupRetryAction,
              retryKey: 'backup-records-retry',
              onRetry: () => ref.invalidate(backupRecordStatsProvider),
            ),
            data: (BackupRecordStats stats) => Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                _MetricTile(
                  label: s.backupRecordsUploadLabel,
                  value: '${stats.uploadCount}',
                  valueKey: 'backup-records-upload-count',
                ),
                _MetricTile(
                  label: s.backupRecordsDownloadLabel,
                  value: '${stats.downloadCount}',
                  valueKey: 'backup-records-download-count',
                ),
                _MetricTile(
                  label: s.backupRecordsSnapshotLabel,
                  value: '${stats.snapshotCount}',
                  valueKey: 'backup-records-snapshot-count',
                ),
                _MetricTile(
                  label: s.backupRecordsTotalLabel,
                  value: '${stats.total}',
                  valueKey: 'backup-records-total-count',
                  valueColor: palette.primary,
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const ValueKey<String>('backup-records-cleanup'),
              onPressed: onCleanup,
              icon: const Icon(Icons.cleaning_services_outlined, size: 16),
              label: Text(s.backupRecordsCleanupAction),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            s.backupRecordsPanelNote,
            style: TextStyle(
              fontSize: 10.6,
              height: 1.4,
              color: palette.textTertiary,
            ),
          ),
        ],
      ),
    );
  }
}

class _ManagerStatusPanel extends ConsumerWidget {
  const _ManagerStatusPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final AsyncValue<BackupManagerStatus> async = ref.watch(
      backupManagerStatusProvider,
    );
    return _OverviewCard(
      key: const ValueKey<String>('backup-manager-status-panel'),
      title: s.backupManagerPanelTitle,
      icon: Icons.dns_outlined,
      iconColor: palette.primary,
      child: async.when(
        loading: () => const _PanelSkeleton(
          key: ValueKey<String>('backup-manager-status-loading'),
        ),
        error: (Object error, StackTrace stack) => _InlineError(
          key: const ValueKey<String>('backup-manager-status-error'),
          title: s.backupManagerLoadErrorTitle,
          message: _backupErrorMessage(error, s),
          retryLabel: s.backupRetryAction,
          retryKey: 'backup-manager-status-retry',
          onRetry: () => ref.invalidate(backupManagerStatusProvider),
        ),
        data: (BackupManagerStatus status) => Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            _MetricTile(
              label: s.backupStatusConfigCount,
              value: '${status.configCount}',
              valueKey: 'backup-status-config-count',
            ),
            _MetricTile(
              label: s.backupStatusActiveTasks,
              value: '${status.activeTaskCount}',
              valueKey: 'backup-status-active-count',
              valueColor: status.activeTaskCount > 0 ? palette.primary : null,
            ),
            _MetricTile(
              label: s.backupStatusWatcher,
              value: status.watcherRunning
                  ? s.backupStatusWatcherRunning
                  : s.backupStatusWatcherStopped,
              valueKey: 'backup-status-watcher',
              valueColor: status.watcherRunning
                  ? palette.success
                  : palette.textSecondary,
            ),
            _MetricTile(
              label: s.backupStatusWatchedPaths,
              value: '${status.watchedPathCount}',
              valueKey: 'backup-status-watched-paths',
            ),
            _MetricTile(
              label: s.backupStatusPollSchedules,
              value: '${status.pollScheduleCount}',
              valueKey: 'backup-status-poll-count',
            ),
          ],
        ),
      ),
    );
  }
}

class _EncryptionStatusPanel extends ConsumerWidget {
  const _EncryptionStatusPanel({this.onManage});

  final VoidCallback? onManage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool dark = context.isDark;
    final AsyncValue<BackupEncryptionStatus> async = ref.watch(
      backupEncryptionStatusProvider,
    );
    return _OverviewCard(
      key: const ValueKey<String>('backup-encryption-status-panel'),
      title: s.backupEncryptionPanelTitle,
      icon: Icons.enhanced_encryption_outlined,
      iconColor: palette.success,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          async.when(
            loading: () => const _PanelSkeleton(
              key: ValueKey<String>('backup-encryption-status-loading'),
            ),
            error: (Object error, StackTrace stack) => _InlineError(
              key: const ValueKey<String>('backup-encryption-status-error'),
              title: s.backupEncryptionLoadErrorTitle,
              message: _backupErrorMessage(error, s),
              retryLabel: s.backupRetryAction,
              retryKey: 'backup-encryption-status-retry',
              onRetry: () => ref.invalidate(backupEncryptionStatusProvider),
            ),
            data: (BackupEncryptionStatus status) {
              final DateTime? keyCreatedAt = status.keyCreatedAt;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _StatusRow(
                    label: s.backupStatusEncryptionEnabled,
                    value: status.enabled
                        ? s.backupStatusEncryptionOn
                        : s.backupStatusEncryptionOff,
                    valueKey: 'backup-status-encryption-enabled',
                    valueColor: status.enabled
                        ? palette.success
                        : palette.textSecondary,
                  ),
                  const SizedBox(height: 7),
                  _StatusRow(
                    label: s.backupStatusEncryptionKey,
                    value: status.hasKey
                        ? s.backupStatusKeyPresent
                        : s.backupStatusKeyMissing,
                    valueKey: 'backup-status-encryption-key',
                    valueColor: status.hasKey
                        ? palette.success
                        : palette.warning,
                  ),
                  const SizedBox(height: 7),
                  _StatusRow(
                    label: s.backupStatusEncryptionAlgorithm,
                    value: status.displayAlgorithm.isEmpty
                        ? s.backupStatusNotAvailable
                        : status.displayAlgorithm,
                    valueKey: 'backup-status-encryption-algorithm',
                  ),
                  const SizedBox(height: 7),
                  _StatusRow(
                    label: s.backupStatusKeyCreatedAt,
                    value: keyCreatedAt == null
                        ? s.backupStatusNotAvailable
                        : AppFormatters.dateTime(keyCreatedAt),
                    valueKey: 'backup-status-encryption-key-created',
                  ),
                  if (!status.hasKey) ...<Widget>[
                    const SizedBox(height: 10),
                    Container(
                      key: const ValueKey<String>(
                        'backup-encryption-no-key-hint',
                      ),
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: palette.warningSoft.withValues(
                          alpha: dark ? 0.45 : 0.75,
                        ),
                        borderRadius: BorderRadius.circular(AppRadii.sm),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Icon(
                            Icons.key_off_outlined,
                            size: 15,
                            color: palette.warning,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              s.backupEncryptionNoKeyHint,
                              style: TextStyle(
                                fontSize: 10.8,
                                height: 1.42,
                                color: palette.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const ValueKey<String>('backup-manage-keys'),
              onPressed: onManage,
              icon: const Icon(Icons.key_rounded, size: 16),
              label: Text(s.backupManageKeysAction),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow({
    required this.label,
    required this.value,
    required this.valueKey,
    this.valueColor,
  });

  final String label;
  final String value;
  final String valueKey;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.8,
              height: 1.35,
              color: palette.textSecondary,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            value,
            key: ValueKey<String>(valueKey),
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 11.8,
              height: 1.35,
              fontWeight: FontWeight.w600,
              color: valueColor ?? palette.textPrimary,
              fontFeatures: AppTypography.tabular,
            ),
          ),
        ),
      ],
    );
  }
}

class _PathTile extends StatelessWidget {
  const _PathTile({
    required this.icon,
    required this.label,
    required this.path,
    required this.textKey,
    required this.iconColor,
  });

  final IconData icon;
  final String label;
  final String path;
  final String textKey;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final String shown = path.trim().isEmpty ? '—' : path;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Row(
          children: <Widget>[
            Icon(icon, size: 13, color: iconColor),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.3,
                  height: 1.3,
                  color: palette.textTertiary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        Tooltip(
          message: shown,
          waitDuration: const Duration(milliseconds: 350),
          child: Text(
            shown,
            key: ValueKey<String>(textKey),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.6,
              height: 1.35,
              fontWeight: FontWeight.w600,
              color: palette.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}

class _InlineError extends StatelessWidget {
  const _InlineError({
    super.key,
    required this.title,
    required this.message,
    required this.retryLabel,
    required this.retryKey,
    required this.onRetry,
    this.messageKey,
  });

  final String title;
  final String message;
  final String retryLabel;
  final String retryKey;
  final VoidCallback onRetry;
  final String? messageKey;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.surfaceSubtle,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: palette.border.withValues(alpha: 0.75)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(Icons.cloud_off_rounded, size: 18, color: palette.danger),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      message,
                      key: messageKey == null
                          ? null
                          : ValueKey<String>(messageKey!),
                      style: TextStyle(
                        fontSize: 11.6,
                        height: 1.45,
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          OutlinedButton.icon(
            key: ValueKey<String>(retryKey),
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: Text(retryLabel),
          ),
        ],
      ),
    );
  }
}

String _backupErrorMessage(Object error, AppStrings s) {
  if (error is CoreException) {
    final String message = error.message.trim();
    if (message.isNotEmpty) {
      return error.code == 'DEMO_UNAVAILABLE' ? s.demoCoreError : message;
    }
  }
  return s.genericError;
}

// -----------------------------------------------------------------------------
// Config loading / empty states
// -----------------------------------------------------------------------------

class _BackupConfigsSkeleton extends StatelessWidget {
  const _BackupConfigsSkeleton();

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Column(
      key: const ValueKey<String>('backup-configs-skeleton'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (int i = 0; i < 2; i++)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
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
                  children: const <Widget>[
                    SkeletonBox(width: 42, height: 42, radius: 11),
                    SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          SkeletonBox(
                            width: 170,
                            height: 13,
                            radius: 5,
                            strong: true,
                          ),
                          SizedBox(height: 8),
                          SkeletonBox(width: 110, height: 10, radius: 4),
                        ],
                      ),
                    ),
                    SizedBox(width: 8),
                    SkeletonBox(width: 42, height: 22, radius: 11),
                  ],
                ),
                const SizedBox(height: 14),
                const SkeletonBox(
                  width: double.infinity,
                  height: 48,
                  radius: 10,
                ),
                const SizedBox(height: 12),
                const SkeletonBox(width: 230, height: 28, radius: 8),
              ],
            ),
          ),
      ],
    );
  }
}

class _BackupConfigsEmpty extends StatelessWidget {
  const _BackupConfigsEmpty({this.onCreate});

  final VoidCallback? onCreate;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    return Container(
      key: const ValueKey<String>('backup-configs-empty'),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 26),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.xl),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 62,
            height: 62,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: palette.primary.withValues(
                alpha: context.isDark ? 0.16 : 0.09,
              ),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.backup_outlined,
              size: 28,
              color: palette.primary,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            s.backupConfigsEmptyTitle,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            s.backupConfigsEmptyBody,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12.2,
              height: 1.55,
              color: palette.textSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          FilledButton.tonalIcon(
            key: const ValueKey<String>('backup-empty-create-button'),
            onPressed: onCreate,
            icon: const Icon(Icons.add_rounded, size: 17),
            label: Text(s.backupConfigsEmptyCta),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Task history section (per expanded config)
// -----------------------------------------------------------------------------

class _BackupTasksSection extends ConsumerWidget {
  const _BackupTasksSection({
    required this.configId,
    required this.taskBusy,
    required this.actionsLocked,
    required this.onPause,
    required this.onResume,
    required this.onCancel,
    required this.onDelete,
  });

  final String configId;
  final Map<String, _TaskBusy> taskBusy;
  final bool actionsLocked;
  final void Function(BackupTask task) onPause;
  final void Function(BackupTask task) onResume;
  final void Function(BackupTask task) onCancel;
  final void Function(BackupTask task) onDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool dark = context.isDark;
    final AsyncValue<BackupTaskListState> async = ref.watch(
      backupTasksProvider(configId),
    );
    return Container(
      key: ValueKey<String>('backup-tasks-section-$configId'),
      child: async.when(
        loading: () => Column(
          key: ValueKey<String>('backup-tasks-loading-$configId'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            for (int i = 0; i < 2; i++)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: palette.surfaceSubtle,
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const <Widget>[
                    Row(
                      children: <Widget>[
                        SkeletonBox(width: 64, height: 18, radius: 9),
                        SizedBox(width: 8),
                        SkeletonBox(width: 68, height: 12, radius: 4),
                      ],
                    ),
                    SizedBox(height: 10),
                    SkeletonBox(width: double.infinity, height: 6, radius: 3),
                    SizedBox(height: 9),
                    SkeletonBox(width: 190, height: 10, radius: 4),
                  ],
                ),
              ),
          ],
        ),
        error: (Object error, StackTrace stack) => _InlineError(
          key: ValueKey<String>('backup-tasks-error-$configId'),
          title: s.backupTasksLoadErrorTitle,
          message: _backupErrorMessage(error, s),
          retryLabel: s.backupRetryAction,
          retryKey: 'backup-tasks-retry-$configId',
          onRetry: () => ref.invalidate(backupTasksProvider(configId)),
        ),
        data: (BackupTaskListState state) {
          if (state.tasks.isEmpty) {
            return Container(
              key: ValueKey<String>('backup-tasks-empty-$configId'),
              padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
              alignment: Alignment.center,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.history_rounded,
                    size: 24,
                    color: palette.textTertiary,
                  ),
                  const SizedBox(height: 7),
                  Text(
                    s.backupTasksEmptyTitle,
                    style: TextStyle(
                      fontSize: 12.8,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    s.backupTasksEmptyBody,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 11.3,
                      height: 1.45,
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
            );
          }
          final bool anyTaskBusy = taskBusy.isNotEmpty;
          final bool controlsDisabled = actionsLocked || anyTaskBusy;
          final bool loadingMore = state.loadingMore;
          final bool loadMoreDisabled = controlsDisabled || loadingMore;
          final Object? loadMoreError = state.loadMoreError;
          return Column(
            key: ValueKey<String>('backup-tasks-content-$configId'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(
                    Icons.history_rounded,
                    size: 14,
                    color: palette.textTertiary,
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      s.backupTasksCount(state.total),
                      key: ValueKey<String>('backup-tasks-count-$configId'),
                      style: TextStyle(
                        fontSize: 11.3,
                        fontWeight: FontWeight.w600,
                        color: palette.textSecondary,
                        fontFeatures: AppTypography.tabular,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              for (final BackupTask task in state.tasks)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _BackupTaskItem(
                    task: task,
                    busy: taskBusy[task.id],
                    disabled: controlsDisabled,
                    onPause: () => onPause(task),
                    onResume: () => onResume(task),
                    onCancel: () => onCancel(task),
                    onDelete: () => onDelete(task),
                  ),
                ),
              if (loadMoreError != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: palette.dangerSoft.withValues(
                        alpha: dark ? 0.55 : 0.8,
                      ),
                      borderRadius: BorderRadius.circular(AppRadii.sm),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Icon(
                          Icons.error_outline_rounded,
                          size: 15,
                          color: palette.danger,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            s.backupTasksLoadMoreError(
                              _backupErrorMessage(loadMoreError, s),
                            ),
                            key: ValueKey<String>(
                              'backup-tasks-load-more-error-$configId',
                            ),
                            style: TextStyle(
                              fontSize: 11.3,
                              height: 1.4,
                              color: palette.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (state.hasMore)
                Center(
                  child: OutlinedButton.icon(
                    key: ValueKey<String>('backup-tasks-load-more-$configId'),
                    onPressed: loadMoreDisabled
                        ? null
                        : () => unawaited(
                            ref
                                .read(backupTasksProvider(configId).notifier)
                                .loadMore(),
                          ),
                    icon: loadingMore
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            loadMoreError != null
                                ? Icons.refresh_rounded
                                : Icons.expand_more_rounded,
                            size: 17,
                          ),
                    label: Text(
                      loadingMore
                          ? s.backupTasksLoadingMore
                          : loadMoreError != null
                          ? s.backupTasksRetryLoadMore
                          : s.backupTasksLoadMore,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _BackupTaskItem extends StatelessWidget {
  const _BackupTaskItem({
    required this.task,
    required this.busy,
    required this.disabled,
    required this.onPause,
    required this.onResume,
    required this.onCancel,
    required this.onDelete,
  });

  final BackupTask task;
  final _TaskBusy? busy;
  final bool disabled;
  final VoidCallback onPause;
  final VoidCallback onResume;
  final VoidCallback onCancel;
  final VoidCallback onDelete;

  (Color, String) _statusVisual(AppStrings s, AppPalette palette) {
    return switch (task.status) {
      BackupTaskStatus.queued => (
        palette.textSecondary,
        s.backupTaskStatusQueued,
      ),
      BackupTaskStatus.preparing => (
        palette.primary,
        s.backupTaskStatusPreparing,
      ),
      BackupTaskStatus.transferring => (
        palette.primary,
        s.backupTaskStatusTransferring,
      ),
      BackupTaskStatus.completed => (
        palette.success,
        s.backupTaskStatusCompleted,
      ),
      BackupTaskStatus.partiallyCompleted => (
        palette.warning,
        s.backupTaskStatusPartiallyCompleted,
      ),
      BackupTaskStatus.cancelled => (
        palette.textTertiary,
        s.backupTaskStatusCancelled,
      ),
      BackupTaskStatus.failed => (palette.danger, s.backupTaskStatusFailed),
      BackupTaskStatus.paused => (palette.warning, s.backupTaskStatusPaused),
      BackupTaskStatus.unknown => (
        palette.warning,
        task.rawStatus.trim().isEmpty
            ? s.backupTaskStatusUnknown
            : s.backupTaskStatusUnknownRaw(task.rawStatus),
      ),
    };
  }

  String _triggerLabel(AppStrings s) {
    return switch (task.triggerType) {
      BackupTriggerType.watch => s.backupTriggerWatch,
      BackupTriggerType.poll => s.backupTriggerPoll,
      BackupTriggerType.manual => s.backupTriggerManual,
      BackupTriggerType.unknown => s.backupTriggerUnknown(task.rawTriggerType),
    };
  }

  IconData _triggerIcon() {
    return switch (task.triggerType) {
      BackupTriggerType.watch => Icons.visibility_outlined,
      BackupTriggerType.poll => Icons.schedule_rounded,
      BackupTriggerType.manual => Icons.touch_app_outlined,
      BackupTriggerType.unknown => Icons.help_outline_rounded,
    };
  }

  String? _subPhaseLabel(AppStrings s) {
    final String? raw = task.subPhase;
    if (raw == null || raw.trim().isEmpty) return null;
    final String label = switch (raw.trim().toLowerCase()) {
      'dedup_checking' => s.backupSubPhaseDedupChecking,
      'waiting_slot' => s.backupSubPhaseWaitingSlot,
      'encrypting' => s.backupSubPhaseEncrypting,
      'uploading' => s.backupSubPhaseUploading,
      'downloading' => s.backupSubPhaseDownloading,
      'decrypting' => s.backupSubPhaseDecrypting,
      'preempted' => s.backupSubPhasePreempted,
      'sync_scanning' => s.backupSubPhaseSyncScanning,
      'sync_planning' => s.backupSubPhaseSyncPlanning,
      'sync_uploading' => s.backupSubPhaseSyncUploading,
      'sync_downloading' => s.backupSubPhaseSyncDownloading,
      _ => raw.trim(),
    };
    return s.backupTaskSubPhase(label);
  }

  Widget _actionButton(
    BuildContext context, {
    required String actionKey,
    required IconData icon,
    required String label,
    required bool actionBusy,
    required bool enabled,
    required VoidCallback onPressed,
    required Color color,
  }) {
    return TextButton.icon(
      key: ValueKey<String>(actionKey),
      onPressed: enabled ? onPressed : null,
      style: TextButton.styleFrom(
        foregroundColor: color,
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        minimumSize: const Size(0, 34),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        textStyle: const TextStyle(fontSize: 11.8, fontWeight: FontWeight.w600),
      ),
      icon: actionBusy
          ? const SizedBox(
              width: 13,
              height: 13,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(icon, size: 15),
      label: Text(label),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool dark = context.isDark;
    final String id = task.id;
    final (Color statusColor, String statusLabel) = _statusVisual(s, palette);
    final String? subPhaseLabel = _subPhaseLabel(s);
    final DateTime? created = task.createdAt;
    final DateTime? completed = task.completedAt;
    final BackupScanProgress? scan = task.scanProgress;
    final bool canPause = task.status.canPause;
    final bool canResume = task.status.canResume;
    final bool canCancel = task.status.canCancel;
    final bool canDelete = task.status.canDelete;
    final bool anyAction = canPause || canResume || canCancel || canDelete;
    final bool actionEnabled = !disabled && busy == null;
    final bool showProgress =
        task.hasProgressTotals ||
        task.status == BackupTaskStatus.completed ||
        task.status.isActive;

    return Container(
      key: ValueKey<String>('backup-task-card-$id'),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: palette.surfaceSubtle,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: palette.border.withValues(alpha: 0.65)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Wrap(
            spacing: 6,
            runSpacing: 5,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 3.5,
                ),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: dark ? 0.20 : 0.10),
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
                      key: ValueKey<String>('backup-task-status-$id'),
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
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(_triggerIcon(), size: 12, color: palette.textTertiary),
                  const SizedBox(width: 3),
                  Text(
                    _triggerLabel(s),
                    key: ValueKey<String>('backup-task-trigger-$id'),
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.25,
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ],
          ),
          if (subPhaseLabel != null) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              subPhaseLabel,
              key: ValueKey<String>('backup-task-subphase-$id'),
              style: TextStyle(
                fontSize: 10.8,
                height: 1.3,
                fontWeight: FontWeight.w500,
                color: palette.textSecondary,
              ),
            ),
          ],
          if (created != null || completed != null) ...<Widget>[
            const SizedBox(height: 6),
            Wrap(
              spacing: 10,
              runSpacing: 3,
              children: <Widget>[
                if (created != null)
                  Text(
                    s.backupTaskCreatedAt(AppFormatters.dateTime(created)),
                    key: ValueKey<String>('backup-task-created-$id'),
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.3,
                      color: palette.textTertiary,
                      fontFeatures: AppTypography.tabular,
                    ),
                  ),
                if (completed != null)
                  Text(
                    s.backupTaskCompletedAt(AppFormatters.dateTime(completed)),
                    key: ValueKey<String>('backup-task-completed-$id'),
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.3,
                      color: palette.textTertiary,
                      fontFeatures: AppTypography.tabular,
                    ),
                  ),
              ],
            ),
          ],
          if (task.hasError) ...<Widget>[
            const SizedBox(height: 8),
            Container(
              key: ValueKey<String>('backup-task-error-$id'),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
              decoration: BoxDecoration(
                color: palette.dangerSoft,
                borderRadius: BorderRadius.circular(AppRadii.sm),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(
                    Icons.error_outline_rounded,
                    size: 15,
                    color: palette.danger,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      task.errorMessage!.trim(),
                      key: ValueKey<String>('backup-task-error-text-$id'),
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.42,
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (showProgress) ...<Widget>[
            const SizedBox(height: 9),
            Row(
              children: <Widget>[
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadii.pill),
                    child: LinearProgressIndicator(
                      value: task.progress,
                      minHeight: 6,
                      color: statusColor,
                      backgroundColor: palette.skeleton,
                      semanticsLabel: statusLabel,
                    ),
                  ),
                ),
                const SizedBox(width: 9),
                SizedBox(
                  width: 38,
                  child: Text(
                    AppFormatters.percent(task.progress),
                    key: ValueKey<String>('backup-task-percent-$id'),
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.2,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                      fontFeatures: AppTypography.tabular,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 7),
          Wrap(
            spacing: 10,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(
                s.backupTaskCompletedFiles(
                  task.completedCount,
                  task.totalCount,
                ),
                key: ValueKey<String>('backup-task-counts-$id'),
                style: TextStyle(
                  fontSize: 11.2,
                  height: 1.35,
                  fontWeight: FontWeight.w500,
                  color: palette.textSecondary,
                  fontFeatures: AppTypography.tabular,
                ),
              ),
              Text(
                s.backupTaskFailedCount(task.failedCount),
                key: ValueKey<String>('backup-task-failed-$id'),
                style: TextStyle(
                  fontSize: 11.2,
                  height: 1.35,
                  fontWeight: task.failedCount > 0
                      ? FontWeight.w600
                      : FontWeight.w400,
                  color: task.failedCount > 0
                      ? palette.danger
                      : palette.textTertiary,
                  fontFeatures: AppTypography.tabular,
                ),
              ),
              Text(
                s.backupTaskSkippedCount(task.skippedCount),
                key: ValueKey<String>('backup-task-skipped-$id'),
                style: TextStyle(
                  fontSize: 11.2,
                  height: 1.35,
                  color: palette.textTertiary,
                  fontFeatures: AppTypography.tabular,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            s.backupTaskBytes(
              AppFormatters.bytes(task.transferredBytes),
              AppFormatters.bytes(task.totalBytes),
            ),
            key: ValueKey<String>('backup-task-bytes-$id'),
            style: TextStyle(
              fontSize: 10.8,
              height: 1.35,
              color: palette.textTertiary,
              fontFeatures: AppTypography.tabular,
            ),
          ),
          if (scan != null) ...<Widget>[
            const SizedBox(height: 7),
            Container(
              key: ValueKey<String>('backup-task-scan-$id'),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
              decoration: BoxDecoration(
                color: palette.primarySoft.withValues(
                  alpha: dark ? 0.30 : 0.45,
                ),
                borderRadius: BorderRadius.circular(AppRadii.sm),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Icon(
                        Icons.radar_outlined,
                        size: 14,
                        color: palette.primary,
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          s.backupTaskScanProgress(
                            scan.scannedDirs,
                            scan.scannedFiles,
                          ),
                          key: ValueKey<String>('backup-task-scan-count-$id'),
                          style: TextStyle(
                            fontSize: 10.9,
                            height: 1.38,
                            fontWeight: FontWeight.w600,
                            color: palette.textPrimary,
                            fontFeatures: AppTypography.tabular,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (scan.currentDir != null) ...<Widget>[
                    const SizedBox(height: 3),
                    Tooltip(
                      message: scan.currentDir!,
                      waitDuration: const Duration(milliseconds: 350),
                      child: Text(
                        s.backupTaskScanCurrentDir(scan.currentDir!),
                        key: ValueKey<String>('backup-task-scan-dir-$id'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.4,
                          height: 1.34,
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                  ],
                  if (scan.lastScanAt != null) ...<Widget>[
                    const SizedBox(height: 2),
                    Text(
                      s.backupTaskScanLastAt(
                        AppFormatters.dateTime(scan.lastScanAt!),
                      ),
                      key: ValueKey<String>('backup-task-scan-last-$id'),
                      style: TextStyle(
                        fontSize: 10.2,
                        height: 1.34,
                        color: palette.textTertiary,
                        fontFeatures: AppTypography.tabular,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: 6),
          if (anyAction)
            Wrap(
              spacing: 4,
              runSpacing: 2,
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                if (canPause)
                  _actionButton(
                    context,
                    actionKey: 'backup-task-pause-$id',
                    icon: Icons.pause_circle_outline_rounded,
                    label: busy == _TaskBusy.pause
                        ? s.backupTaskPausing
                        : s.backupTaskPauseAction,
                    actionBusy: busy == _TaskBusy.pause,
                    enabled: actionEnabled,
                    onPressed: onPause,
                    color: palette.primary,
                  ),
                if (canResume)
                  _actionButton(
                    context,
                    actionKey: 'backup-task-resume-$id',
                    icon: Icons.play_circle_outline_rounded,
                    label: busy == _TaskBusy.resume
                        ? s.backupTaskResuming
                        : s.backupTaskResumeAction,
                    actionBusy: busy == _TaskBusy.resume,
                    enabled: actionEnabled,
                    onPressed: onResume,
                    color: palette.success,
                  ),
                if (canCancel)
                  _actionButton(
                    context,
                    actionKey: 'backup-task-cancel-$id',
                    icon: Icons.cancel_outlined,
                    label: busy == _TaskBusy.cancel
                        ? s.backupTaskCancelling
                        : s.backupTaskCancelAction,
                    actionBusy: busy == _TaskBusy.cancel,
                    enabled: actionEnabled,
                    onPressed: onCancel,
                    color: palette.warning,
                  ),
                if (canDelete)
                  _actionButton(
                    context,
                    actionKey: 'backup-task-delete-$id',
                    icon: Icons.delete_outline_rounded,
                    label: busy == _TaskBusy.delete
                        ? s.backupTaskDeleting
                        : s.backupTaskDeleteAction,
                    actionBusy: busy == _TaskBusy.delete,
                    enabled: actionEnabled,
                    onPressed: onDelete,
                    color: palette.danger,
                  ),
              ],
            )
          else
            Text(
              s.backupTaskUnsupportedHint,
              key: ValueKey<String>('backup-task-unsupported-$id'),
              style: TextStyle(
                fontSize: 10.6,
                height: 1.3,
                color: palette.textTertiary,
              ),
            ),
        ],
      ),
    );
  }
}
