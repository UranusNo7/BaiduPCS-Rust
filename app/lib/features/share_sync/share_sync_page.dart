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
import 'share_sync_advanced_fields.dart';
import 'share_sync_controller.dart';
import 'share_sync_create_dialog.dart';
import 'share_sync_edit_dialog.dart';

enum _SubBusy { toggle, trigger, cancel, resume, delete, edit }

/// Which loaded `share_sync` data a coalesced event batch targets.
class _ShareLiveTargets {
  bool refreshAll = false;
  final Set<String> subscriptionIds = <String>{};
  final Map<String, Set<String>> runIdsBySubscription = <String, Set<String>>{};
  final Set<String> subscriptionsWithRunlessEvents = <String>{};
}

/// Real `/share-sync` page: subscription cards with controls, on-demand run
/// history + item details + active subtasks, and the create dialog. Progress
/// is also refreshed silently from the shared Core event feed (`share_sync`).
class ShareSyncPage extends ConsumerStatefulWidget {
  const ShareSyncPage({super.key});

  @override
  ConsumerState<ShareSyncPage> createState() => _ShareSyncPageState();
}

class _ShareSyncPageState extends ConsumerState<ShareSyncPage> {
  final Set<String> _expandedSubscriptions = <String>{};
  final Set<String> _expandedRuns = <String>{};
  final Map<String, _SubBusy> _busy = <String, _SubBusy>{};
  bool _refreshing = false;
  bool _openingCreate = false;
  StreamSubscription<CoreEvent>? _liveEventsSub;
  CoreEventRefreshBatcher? _liveBatcher;
  CoreEventsFeed? _liveFeed;
  int _liveEpoch = 0;
  bool _liveRefreshDeferred = false;
  final List<CoreEvent> _liveDeferredEvents = <CoreEvent>[];
  String? _accountUid;

  bool get _locked => _refreshing || _openingCreate || _busy.isNotEmpty;

  String _messageOf(Object error, AppStrings s) {
    if (error is CoreException) {
      final String message = error.message.trim();
      if (message.isNotEmpty) {
        return error.code == 'DEMO_UNAVAILABLE' ? s.demoCoreError : message;
      }
    }
    return s.genericError;
  }

  void _showMessage(String text) {
    if (!mounted) return;
    AppSnackBar.show(context, text);
  }

  @override
  void dispose() {
    _detachLiveFeed();
    super.dispose();
  }

  /// Releases the broadcast subscription/timers while this shell branch is
  /// offstage or disposed so no late refresh starts for a hidden page.
  void _detachLiveFeed() {
    unawaited(_liveEventsSub?.cancel());
    _liveEventsSub = null;
    _liveFeed = null;
    _liveBatcher?.dispose();
    _liveBatcher = null;
    _liveEpoch++;
    _liveRefreshDeferred = false;
    _liveDeferredEvents.clear();
  }

  void _attachLiveFeed(CoreEventsFeed feed) {
    if (identical(_liveFeed, feed)) return;
    _liveFeed = feed;
    unawaited(_liveEventsSub?.cancel());
    _liveEventsSub = null;
    _liveBatcher ??= CoreEventRefreshBatcher(
      categories: const <String>{'share_sync'},
      onRefresh: _performLiveRefresh,
    );
    _liveBatcher!.reset();
    _liveEpoch++;
    _liveEventsSub = feed.events.listen((CoreEvent event) {
      if (!mounted) return;
      _liveBatcher?.add(event);
    });
  }

  Map<Object?, Object?>? _sharePayload(CoreEvent event) {
    if (event.normalizedCategory != 'share_sync') return null;
    final String raw = event.payloadJson.trim();
    if (raw.isEmpty) return null;
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final Object? inner = decoded['event'];
      final Map<dynamic, dynamic> source = inner is Map ? inner : decoded;
      return source.cast<Object?, Object?>();
    } catch (_) {
      return null;
    }
  }

  /// `ShareSyncEvent::subscription_id()` is the CoreEvent.taskId; payload also
  /// carries `subscription_id` and run events also carry `run_id`
  /// (`ShareSyncEvent` tagged by `type`). Resolution is only used to narrow
  /// refreshes among already-loaded providers; unknown/malformed events fall
  /// back to refreshing all loaded share-sync data.
  _ShareLiveTargets _resolveLiveTargets(List<CoreEvent> events) {
    final _ShareLiveTargets targets = _ShareLiveTargets();
    for (final CoreEvent event in events) {
      if (event.isLagged || event.isResync) {
        targets.refreshAll = true;
        continue;
      }
      if (event.normalizedCategory != 'share_sync') {
        targets.refreshAll = true;
        continue;
      }
      final Map<Object?, Object?>? payload = _sharePayload(event);
      String subscriptionId = event.taskId.trim();
      if (subscriptionId.isEmpty) {
        final Object? fromPayload = payload?['subscription_id'];
        if (fromPayload is String) subscriptionId = fromPayload.trim();
      }
      if (subscriptionId.isEmpty) {
        targets.refreshAll = true;
        continue;
      }
      targets.subscriptionIds.add(subscriptionId);
      final Object? rawRunId = payload?['run_id'];
      final String runId = rawRunId is String ? rawRunId.trim() : '';
      if (runId.isNotEmpty) {
        targets.runIdsBySubscription
            .putIfAbsent(subscriptionId, () => <String>{})
            .add(runId);
      } else {
        targets.subscriptionsWithRunlessEvents.add(subscriptionId);
      }
    }
    return targets;
  }

  /// Removes expansions/details whose subscription/run no longer exists in
  /// the loaded snapshots (e.g. after `SubscriptionDeleted` or a run pruning).
  void _pruneLiveExpansions() {
    if (!mounted) return;
    final List<ShareSyncSubscription>? subs = ref
        .read(shareSyncSubscriptionsProvider)
        .value;
    if (subs == null) return;
    final Set<String> liveSubscriptionIds = <String>{
      for (final ShareSyncSubscription sub in subs) sub.id,
    };
    final List<String> staleSubscriptions = _expandedSubscriptions
        .where((String id) => !liveSubscriptionIds.contains(id))
        .toList();
    final Set<String> liveRunIds = <String>{};
    for (final String id in _expandedSubscriptions) {
      if (!liveSubscriptionIds.contains(id)) continue;
      final ShareSyncRunsState? runs = ref
          .read(shareSyncRunsProvider(id))
          .value;
      if (runs != null) {
        liveRunIds.addAll(runs.runs.map((ShareSyncRun run) => run.id));
      }
    }
    final List<String> staleRuns = _expandedRuns
        .where((String runId) => !liveRunIds.contains(runId))
        .toList();
    if (staleSubscriptions.isEmpty && staleRuns.isEmpty) return;
    setState(() {
      _expandedSubscriptions.removeAll(staleSubscriptions);
      _expandedRuns.removeAll(staleRuns);
      for (final String id in staleSubscriptions) {
        _busy.remove(id);
      }
    });
  }

  void _flushDeferredLiveRefresh() {
    if (!mounted ||
        !_liveRefreshDeferred ||
        _locked ||
        _liveDeferredEvents.isEmpty) {
      return;
    }
    final List<CoreEvent> events = List<CoreEvent>.of(_liveDeferredEvents);
    _liveDeferredEvents.clear();
    _liveRefreshDeferred = false;
    unawaited(_performLiveRefresh(events));
  }

  void _resetLocalStateForAccountChange() {
    _expandedSubscriptions.clear();
    _expandedRuns.clear();
    _busy.clear();
    _refreshing = false;
    _openingCreate = false;
    _liveEpoch++;
    _liveBatcher?.reset();
    _liveRefreshDeferred = false;
    _liveDeferredEvents.clear();
  }

  Future<void> _performLiveRefresh(List<CoreEvent> events) async {
    final int epoch = _liveEpoch;
    if (!mounted || epoch != _liveEpoch) return;
    if (_locked) {
      _liveRefreshDeferred = true;
      _liveDeferredEvents.addAll(events);
      return;
    }
    List<CoreEvent> effectiveEvents = events;
    if (_liveRefreshDeferred) {
      effectiveEvents = <CoreEvent>[..._liveDeferredEvents, ...events];
      _liveDeferredEvents.clear();
      _liveRefreshDeferred = false;
    }
    final _ShareLiveTargets targets = _resolveLiveTargets(effectiveEvents);
    final List<Future<void>> pending = <Future<void>>[];
    void start(Future<void> Function() action) {
      try {
        pending.add(action().catchError((Object _) {}));
      } catch (_) {
        // Silent refresh never surfaces an error or clears old data.
      }
    }

    if (ref.read(shareSyncSubscriptionsProvider).value != null) {
      start(
        () => ref.read(shareSyncSubscriptionsProvider.notifier).silentRefresh(),
      );
    }
    final List<ShareSyncSubscription>? subscriptions = ref
        .read(shareSyncSubscriptionsProvider)
        .value;
    if (subscriptions != null && subscriptions.isNotEmpty) {
      final Set<String> liveSubscriptionIds = <String>{
        for (final ShareSyncSubscription sub in subscriptions) sub.id,
      };
      for (final String subscriptionId in _expandedSubscriptions) {
        if (!liveSubscriptionIds.contains(subscriptionId)) continue;
        if (!targets.refreshAll &&
            !targets.subscriptionIds.contains(subscriptionId)) {
          continue;
        }
        final AsyncValue<ShareSyncRunsState> runsAsync = ref.read(
          shareSyncRunsProvider(subscriptionId),
        );
        final List<ShareSyncRun> loadedRuns =
            runsAsync.value?.runs ?? const <ShareSyncRun>[];
        if (runsAsync.value != null) {
          start(
            () => ref
                .read(shareSyncRunsProvider(subscriptionId).notifier)
                .silentRefresh(),
          );
        }
        final AsyncValue<List<ShareSyncSubtask>> subtasksAsync = ref.read(
          shareSyncSubtasksProvider(subscriptionId),
        );
        if (subtasksAsync.value != null) {
          start(
            () => ref
                .read(shareSyncSubtasksProvider(subscriptionId).notifier)
                .silentRefresh(),
          );
        }
        final Set<String> targetRunIds =
            targets.runIdsBySubscription[subscriptionId] ?? const <String>{};
        final bool runless = targets.subscriptionsWithRunlessEvents.contains(
          subscriptionId,
        );
        final Set<String> openRunIds = <String>{
          for (final ShareSyncRun run in loadedRuns)
            if (_expandedRuns.contains(run.id)) run.id,
          for (final String runId in targetRunIds)
            if (_expandedRuns.contains(runId)) runId,
        };
        final bool refreshAllOpenDetails = targets.refreshAll || runless;
        for (final String runId in openRunIds) {
          if (!refreshAllOpenDetails && !targetRunIds.contains(runId)) {
            continue;
          }
          if (ref.read(shareSyncRunDetailProvider(runId)).value == null) {
            continue;
          }
          start(
            () => ref
                .read(shareSyncRunDetailProvider(runId).notifier)
                .silentRefresh(),
          );
        }
      }
    }
    await Future.wait(pending);
    if (!mounted || epoch != _liveEpoch) return;
    _pruneLiveExpansions();
  }

  Future<void> _refreshAll() async {
    if (_locked) return;
    final AsyncValue<List<ShareSyncSubscription>> subs = ref.read(
      shareSyncSubscriptionsProvider,
    );
    if (subs.isLoading) return;
    setState(() => _refreshing = true);
    final List<Object> errors = <Object>[];
    bool completedAll = false;
    try {
      try {
        await ref.read(shareSyncSubscriptionsProvider.notifier).refresh();
      } catch (error) {
        errors.add(error);
      }
      final List<ShareSyncSubscription>? latestSubs = ref
          .read(shareSyncSubscriptionsProvider)
          .value;
      final Set<String>? liveSubIds = latestSubs == null
          ? null
          : <String>{
              for (final ShareSyncSubscription sub in latestSubs) sub.id,
            };
      for (final String id in List<String>.of(_expandedSubscriptions)) {
        if (liveSubIds != null && !liveSubIds.contains(id)) continue;
        final AsyncValue<ShareSyncRunsState> runs = ref.read(
          shareSyncRunsProvider(id),
        );
        if (!runs.isLoading && runs.value != null) {
          try {
            await ref.read(shareSyncRunsProvider(id).notifier).refresh();
          } catch (error) {
            errors.add(error);
          }
        }
        final AsyncValue<List<ShareSyncSubtask>> subtasks = ref.read(
          shareSyncSubtasksProvider(id),
        );
        if (!subtasks.isLoading && subtasks.value != null) {
          try {
            await ref.read(shareSyncSubtasksProvider(id).notifier).refresh();
          } catch (error) {
            errors.add(error);
          }
        }
      }
      final Set<String> openRunIds = <String>{};
      for (final String id in _expandedSubscriptions) {
        if (liveSubIds != null && !liveSubIds.contains(id)) continue;
        final List<ShareSyncRun> loadedRuns =
            ref.read(shareSyncRunsProvider(id)).value?.runs ??
            const <ShareSyncRun>[];
        for (final ShareSyncRun run in loadedRuns) {
          if (_expandedRuns.contains(run.id)) openRunIds.add(run.id);
        }
      }
      for (final String runId in openRunIds) {
        final AsyncValue<ShareSyncRunDetailState> detail = ref.read(
          shareSyncRunDetailProvider(runId),
        );
        if (!detail.isLoading && detail.value != null) {
          try {
            await ref
                .read(shareSyncRunDetailProvider(runId).notifier)
                .refresh();
          } catch (error) {
            errors.add(error);
          }
        }
      }
      completedAll = errors.isEmpty;
    } finally {
      if (mounted) {
        if (completedAll) {
          _liveBatcher?.acknowledgeManualRefresh();
          _liveDeferredEvents.clear();
          _liveRefreshDeferred = false;
        }
        setState(() => _refreshing = false);
        _flushDeferredLiveRefresh();
      }
    }
    if (!mounted) return;
    _pruneLiveExpansions();
    if (errors.isNotEmpty) {
      _showMessage(_messageOf(errors.first, AppStrings.of(context)));
    }
  }

  Future<void> _openCreate() async {
    if (_locked) return;
    setState(() => _openingCreate = true);
    try {
      final ShareSyncSubscription? created = await showShareSyncCreateDialog(
        context,
      );
      if (!mounted) return;
      if (created != null) {
        _showMessage(AppStrings.of(context).shareSyncCreatedToast);
      }
    } finally {
      if (mounted) {
        setState(() => _openingCreate = false);
        _flushDeferredLiveRefresh();
      }
    }
  }

  Future<void> _refreshExpandedQuietly(String id) async {
    final List<Future<void>> attempts = <Future<void>>[];
    final AsyncValue<ShareSyncRunsState> runs = ref.read(
      shareSyncRunsProvider(id),
    );
    if (!runs.isLoading && runs.value != null) {
      attempts.add(
        ref
            .read(shareSyncRunsProvider(id).notifier)
            .refresh()
            .catchError((_) {}),
      );
    }
    final AsyncValue<List<ShareSyncSubtask>> subtasks = ref.read(
      shareSyncSubtasksProvider(id),
    );
    if (!subtasks.isLoading && subtasks.value != null) {
      attempts.add(
        ref
            .read(shareSyncSubtasksProvider(id).notifier)
            .refresh()
            .catchError((_) {}),
      );
    }
    // Also bring any already-open run details of this subscription up to
    // date so an older in-flight silent detail snapshot cannot outlive a
    // trigger/resume/cancel operation. Collapsed/never-opened details stay
    // lazy (their providers have no value).
    final Set<String> openRunIds = <String>{
      for (final ShareSyncRun run in runs.value?.runs ?? const <ShareSyncRun>[])
        if (_expandedRuns.contains(run.id)) run.id,
    };
    for (final String runId in openRunIds) {
      final AsyncValue<ShareSyncRunDetailState> detail = ref.read(
        shareSyncRunDetailProvider(runId),
      );
      if (!detail.isLoading && detail.value != null) {
        attempts.add(
          ref
              .read(shareSyncRunDetailProvider(runId).notifier)
              .refresh()
              .catchError((_) {}),
        );
      }
    }
    if (attempts.isNotEmpty) {
      await Future.wait<void>(attempts);
    }
  }

  Future<void> _toggleEnabled(ShareSyncSubscription sub, bool enabled) async {
    if (_locked) return;
    final AppStrings s = AppStrings.of(context);
    setState(() => _busy[sub.id] = _SubBusy.toggle);
    try {
      final bool? actual = await ref
          .read(shareSyncSubscriptionsProvider.notifier)
          .setEnabled(sub.id, enabled);
      if (!mounted || actual == null) return;
      _showMessage(actual ? s.shareSyncEnabledToast : s.shareSyncDisabledToast);
    } catch (error) {
      _showMessage(_messageOf(error, s));
    } finally {
      if (mounted) {
        setState(() {
          if (_busy[sub.id] == _SubBusy.toggle) _busy.remove(sub.id);
        });
        _flushDeferredLiveRefresh();
      }
    }
  }

  Future<void> _openEditDialog(ShareSyncSubscription sub) async {
    if (_locked || _busy.containsKey(sub.id)) return;
    final AppStrings s = AppStrings.of(context);
    setState(() => _busy[sub.id] = _SubBusy.edit);
    try {
      final ShareSyncSubscription? updated = await showShareSyncEditDialog(
        context,
        subscription: sub,
      );
      if (!mounted || updated == null) return;
      _showMessage(s.shareSyncUpdatedToast);
    } finally {
      if (mounted) {
        setState(() {
          if (_busy[sub.id] == _SubBusy.edit) _busy.remove(sub.id);
        });
        _flushDeferredLiveRefresh();
      }
    }
  }

  Future<void> _trigger(ShareSyncSubscription sub) async {
    if (_locked) return;
    final AppStrings s = AppStrings.of(context);
    setState(() => _busy[sub.id] = _SubBusy.trigger);
    try {
      final ShareSyncTriggerResult? result = await ref
          .read(shareSyncSubscriptionsProvider.notifier)
          .trigger(sub.id);
      if (!mounted || result == null) return;
      final String message;
      if (result.pendingResume) {
        message = s.shareSyncTriggerPendingToast;
      } else if (result.resumedExisting) {
        message = result.runId == null
            ? s.shareSyncTriggerResumedToast('—')
            : s.shareSyncTriggerResumedToast(result.runId!);
      } else if (result.triggered) {
        message = result.runId == null
            ? s.shareSyncTriggerNoRunToast
            : s.shareSyncTriggeredToast(result.runId!);
      } else {
        message = s.shareSyncTriggerNotStartedToast;
      }
      if (!_expandedSubscriptions.contains(sub.id)) {
        setState(() => _expandedSubscriptions.add(sub.id));
      } else {
        await _refreshExpandedQuietly(sub.id);
      }
      _showMessage(message);
    } catch (error) {
      _showMessage(_messageOf(error, s));
    } finally {
      if (mounted) {
        setState(() {
          if (_busy[sub.id] == _SubBusy.trigger) _busy.remove(sub.id);
        });
        _flushDeferredLiveRefresh();
      }
    }
  }

  Future<void> _cancelScan(ShareSyncSubscription sub, String? runId) async {
    if (_locked) return;
    final AppStrings s = AppStrings.of(context);
    setState(() => _busy[sub.id] = _SubBusy.cancel);
    try {
      final ShareSyncCancelResult? result = await ref
          .read(shareSyncSubscriptionsProvider.notifier)
          .cancelScan(sub.id, runId: runId);
      if (!mounted || result == null) return;
      await _refreshExpandedQuietly(sub.id);
      if (!mounted) return;
      _showMessage(
        result.cancelled
            ? s.shareSyncScanCancelledToast(result.runId)
            : s.shareSyncCancelRequestedToast,
      );
    } catch (error) {
      _showMessage(_messageOf(error, s));
    } finally {
      if (mounted) {
        setState(() {
          if (_busy[sub.id] == _SubBusy.cancel) _busy.remove(sub.id);
        });
        _flushDeferredLiveRefresh();
      }
    }
  }

  Future<void> _resume(ShareSyncSubscription sub) async {
    if (_locked) return;
    final AppStrings s = AppStrings.of(context);
    setState(() => _busy[sub.id] = _SubBusy.resume);
    try {
      final ShareSyncResumeResult? result = await ref
          .read(shareSyncSubscriptionsProvider.notifier)
          .resume(sub.id);
      if (!mounted || result == null) return;
      if (!_expandedSubscriptions.contains(sub.id)) {
        setState(() => _expandedSubscriptions.add(sub.id));
      } else {
        await _refreshExpandedQuietly(sub.id);
      }
      if (!mounted) return;
      _showMessage(
        result.resumed ? s.shareSyncResumedToast : s.shareSyncNotResumedToast,
      );
    } catch (error) {
      _showMessage(_messageOf(error, s));
    } finally {
      if (mounted) {
        setState(() {
          if (_busy[sub.id] == _SubBusy.resume) _busy.remove(sub.id);
        });
        _flushDeferredLiveRefresh();
      }
    }
  }

  Future<void> _confirmDelete(ShareSyncSubscription sub) async {
    if (_locked) return;
    final AppStrings s = AppStrings.of(context);
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        key: const ValueKey<String>('share-sync-delete-dialog'),
        icon: Icon(
          Icons.delete_outline_rounded,
          color: dialogContext.palette.danger,
        ),
        title: Text(s.shareSyncDeleteTitle),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 430),
          child: Text(s.shareSyncDeleteBody(sub.displayName)),
        ),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('share-sync-delete-dismiss'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(s.shareSyncDeleteDismiss),
          ),
          FilledButton(
            key: const ValueKey<String>('share-sync-delete-confirm'),
            style: FilledButton.styleFrom(
              backgroundColor: dialogContext.palette.danger,
              foregroundColor: dialogContext.palette.onPrimary,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(s.shareSyncDeleteConfirm),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || _locked) return;
    setState(() => _busy[sub.id] = _SubBusy.delete);
    try {
      final ShareSyncDeleteResult? result = await ref
          .read(shareSyncSubscriptionsProvider.notifier)
          .deleteSubscription(sub.id);
      if (!mounted || result == null) return;
      setState(() => _expandedSubscriptions.remove(sub.id));
      _pruneLiveExpansions();
      _showMessage(s.shareSyncDeletedToast);
    } catch (error) {
      _showMessage(_messageOf(error, s));
    } finally {
      if (mounted) {
        setState(() {
          if (_busy[sub.id] == _SubBusy.delete) _busy.remove(sub.id);
        });
        _flushDeferredLiveRefresh();
      }
    }
  }

  void _toggleRunDetail(String runId) {
    setState(() {
      if (!_expandedRuns.add(runId)) _expandedRuns.remove(runId);
    });
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool desktop = MediaQuery.sizeOf(context).width >= 900;
    // Synchronous account reset before any family provider is watched below,
    // preventing old expanded IDs from rebuilding against the new repo.
    final String? accountUid = ref.watch(authUserProvider)?.uid;
    if (accountUid != _accountUid) {
      _accountUid = accountUid;
      _resetLocalStateForAccountChange();
    }
    final AsyncValue<List<ShareSyncSubscription>> subsAsync = ref.watch(
      shareSyncSubscriptionsProvider,
    );
    if (TickerMode.valuesOf(context).enabled) {
      final CoreEventsFeed eventsFeed = ref.watch(coreEventsFeedProvider);
      _attachLiveFeed(eventsFeed);
    } else {
      _detachLiveFeed();
    }
    final List<ShareSyncSubscription>? subs = subsAsync.value;
    ref.listen<AsyncValue<List<ShareSyncSubscription>>>(
      shareSyncSubscriptionsProvider,
      (
        AsyncValue<List<ShareSyncSubscription>>? previous,
        AsyncValue<List<ShareSyncSubscription>> next,
      ) {
        if (next.value != null) _pruneLiveExpansions();
      },
    );

    final Map<String, ShareSyncRun?> activeRuns = <String, ShareSyncRun?>{};
    final Map<String, List<ShareSyncSubtask>> subtasksBySub =
        <String, List<ShareSyncSubtask>>{};
    final Set<String> liveSubscriptionIds = <String>{
      for (final ShareSyncSubscription sub
          in subs ?? const <ShareSyncSubscription>[])
        sub.id,
    };
    final Set<String> loadedRunIds = <String>{};
    int activeRunCount = 0;
    int subtaskCount = 0;
    for (final String id in _expandedSubscriptions) {
      if (!liveSubscriptionIds.contains(id)) continue;
      final List<ShareSyncRun> runs =
          ref.watch(shareSyncRunsProvider(id)).value?.runs ??
          const <ShareSyncRun>[];
      loadedRunIds.addAll(runs.map((ShareSyncRun run) => run.id));
      ShareSyncRun? active;
      for (final ShareSyncRun run in runs) {
        if (run.isActive) {
          active = run;
          break;
        }
      }
      activeRuns[id] = active;
      activeRunCount += runs.where((ShareSyncRun run) => run.isActive).length;
      final List<ShareSyncSubtask> subtasks =
          ref.watch(shareSyncSubtasksProvider(id)).value ??
          const <ShareSyncSubtask>[];
      subtasksBySub[id] = subtasks;
      subtaskCount += subtasks.length;
    }
    final Set<String> visibleExpandedRunIds = <String>{
      for (final String runId in _expandedRuns)
        if (loadedRunIds.contains(runId)) runId,
    };

    final bool initialLoading = subsAsync.isLoading && subs == null;
    final bool canRefresh = !_locked && !initialLoading;
    final bool canCreate = !_locked && !initialLoading;
    final bool narrow = MediaQuery.sizeOf(context).width < 640;

    return Padding(
      key: const ValueKey<String>('share-sync-page'),
      padding: EdgeInsets.fromLTRB(
        desktop ? AppSpacing.xl : AppSpacing.lg,
        desktop ? AppSpacing.lg : AppSpacing.md,
        desktop ? AppSpacing.xl : AppSpacing.lg,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          PageHeader(
            title: s.shareSyncTitle,
            subtitle: desktop ? s.shareSyncPageSubtitle : null,
            actions: <Widget>[
              if (desktop) ...<Widget>[
                OutlinedButton.icon(
                  key: const ValueKey<String>('share-sync-refresh-button'),
                  onPressed: canRefresh ? () => unawaited(_refreshAll()) : null,
                  icon: _refreshing
                      ? SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded, size: 17),
                  label: Text(s.shareSyncRefreshAction),
                ),
                const SizedBox(width: AppSpacing.sm),
                FilledButton.icon(
                  key: const ValueKey<String>('share-sync-new-button'),
                  onPressed: canCreate ? () => unawaited(_openCreate()) : null,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: Text(s.shareSyncNewAction),
                ),
              ] else ...<Widget>[
                IconButton(
                  key: const ValueKey<String>('share-sync-refresh-button'),
                  tooltip: s.shareSyncRefreshAction,
                  onPressed: canRefresh ? () => unawaited(_refreshAll()) : null,
                  icon: _refreshing
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded),
                ),
                IconButton(
                  key: const ValueKey<String>('share-sync-new-button'),
                  tooltip: s.shareSyncNewAction,
                  onPressed: canCreate ? () => unawaited(_openCreate()) : null,
                  icon: const Icon(Icons.add_rounded),
                ),
              ],
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _refreshAll,
              child: ListView(
                key: const ValueKey<String>('share-sync-list'),
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.only(bottom: AppSpacing.xxl),
                children: <Widget>[
                  if (subs != null)
                    _ShareSyncOverviewPanel(
                      total: subs.length,
                      enabled: subs
                          .where((ShareSyncSubscription item) => item.enabled)
                          .length,
                      invalidLinks: subs
                          .where(
                            (ShareSyncSubscription item) => item.linkInvalid,
                          )
                          .length,
                      activeRuns: activeRunCount,
                      activeSubtasks: subtaskCount,
                    )
                  else if (initialLoading)
                    const _ShareSyncOverviewSkeleton(),
                  const SizedBox(height: AppSpacing.lg),
                  Text(
                    s.shareSyncSubscriptionsTitle(subs?.length ?? 0),
                    key: const ValueKey<String>(
                      'share-sync-subscriptions-title',
                    ),
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    s.shareSyncSubscriptionsSubtitle,
                    style: TextStyle(
                      fontSize: narrow ? 11.4 : 12,
                      height: 1.45,
                      color: palette.textSecondary,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  if (subsAsync.isLoading && subs == null)
                    const _ShareSyncSubscriptionsSkeleton()
                  else if (subsAsync.hasError && subs == null)
                    _InlineError(
                      key: const ValueKey<String>(
                        'share-sync-subscriptions-error',
                      ),
                      title: s.shareSyncSubscriptionsLoadErrorTitle,
                      message: _messageOf(subsAsync.error!, s),
                      retryKey: 'share-sync-subscriptions-retry',
                      onRetry: () =>
                          ref.invalidate(shareSyncSubscriptionsProvider),
                    )
                  else if (subs == null || subs.isEmpty)
                    _ShareSyncEmpty(
                      onCreate: canCreate
                          ? () => unawaited(_openCreate())
                          : null,
                    )
                  else
                    Column(
                      key: const ValueKey<String>(
                        'share-sync-subscriptions-list',
                      ),
                      children: <Widget>[
                        for (int i = 0; i < subs.length; i++) ...<Widget>[
                          _buildSubscriptionCard(
                            context: context,
                            s: s,
                            palette: palette,
                            desktop: desktop,
                            sub: subs[i],
                            activeRun: activeRuns[subs[i].id],
                            subtasks:
                                subtasksBySub[subs[i].id] ??
                                const <ShareSyncSubtask>[],
                            expandedRunIds: visibleExpandedRunIds,
                          ),
                          if (i != subs.length - 1)
                            const SizedBox(height: AppSpacing.md),
                        ],
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSubscriptionCard({
    required BuildContext context,
    required AppStrings s,
    required AppPalette palette,
    required bool desktop,
    required ShareSyncSubscription sub,
    required ShareSyncRun? activeRun,
    required List<ShareSyncSubtask> subtasks,
    required Set<String> expandedRunIds,
  }) {
    final _SubBusy? busy = _busy[sub.id];
    final bool actionsDisabled = _refreshing || _openingCreate || busy != null;
    final bool expanded = _expandedSubscriptions.contains(sub.id);
    final bool hasActive = activeRun != null || subtasks.isNotEmpty;
    final String link = sub.shareUrl.trim();
    final String? invalidReason = sub.linkInvalidReason?.trim();

    String targetLabel(ShareSyncTarget target) {
      final String path = target.displayPath.trim().isEmpty
          ? '—'
          : target.displayPath.trim();
      if (target.isNetdisk) return s.shareSyncTargetNetdisk(path);
      if (target.isLocal) {
        final String modeLabel = switch (target.mode) {
          ShareSyncLocalMode.shareDirect => s.shareSyncModeShareDirect,
          ShareSyncLocalMode.transferAndDownload =>
            s.shareSyncModeTransferAndDownload,
          ShareSyncLocalMode.unknown => s.shareSyncModeUnknown(target.rawMode),
        };
        return s.shareSyncTargetLocal(path, modeLabel);
      }
      return s.shareSyncTargetUnknown(target.rawKind, path);
    }

    String targetKeyKind(ShareSyncTarget target) => switch (target.kind) {
      ShareSyncTargetKind.netdisk => 'netdisk',
      ShareSyncTargetKind.local => 'local',
      ShareSyncTargetKind.unknown => 'unknown',
    };

    String conflictLabel() => switch (sub.conflictStrategy) {
      ShareSyncConflictStrategy.overwrite => s.shareSyncConflictOverwrite,
      ShareSyncConflictStrategy.versioned => s.shareSyncConflictVersioned,
      ShareSyncConflictStrategy.skip => s.shareSyncConflictSkip,
      ShareSyncConflictStrategy.unknown => s.shareSyncConflictUnknown(
        sub.rawConflictStrategy,
      ),
    };

    String pollSummary() {
      return shareSyncFormatPollSummary(sub.pollConfig, s);
    }

    final Widget? cancelButton = hasActive
        ? Padding(
            padding: const EdgeInsets.only(right: 4),
            child: OutlinedButton.icon(
              key: ValueKey<String>('share-sync-cancel-scan-${sub.id}'),
              onPressed: actionsDisabled
                  ? null
                  : () => unawaited(_cancelScan(sub, activeRun?.id)),
              icon: busy == _SubBusy.cancel
                  ? SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.cancel_outlined, size: 16),
              label: Text(
                busy == _SubBusy.cancel
                    ? s.shareSyncCancellingScan
                    : s.shareSyncCancelScanAction,
              ),
            ),
          )
        : null;

    return Container(
      key: ValueKey<String>('share-sync-subscription-card-${sub.id}'),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(
          color: sub.linkInvalid
              ? palette.danger.withValues(alpha: 0.45)
              : palette.border,
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: palette.shadow.withValues(alpha: 0.06),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      padding: EdgeInsets.all(desktop ? AppSpacing.lg : AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: desktop ? 40 : 36,
                height: desktop ? 40 : 36,
                decoration: BoxDecoration(
                  color: sub.linkInvalid
                      ? palette.dangerSoft
                      : (sub.enabled
                            ? palette.primary.withValues(alpha: 0.11)
                            : palette.surfaceSubtle),
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
                child: Icon(
                  sub.linkInvalid
                      ? Icons.link_off_rounded
                      : Icons.sync_alt_rounded,
                  size: 20,
                  color: sub.linkInvalid
                      ? palette.danger
                      : (sub.enabled ? palette.primary : palette.textSecondary),
                ),
              ),
              const SizedBox(width: AppSpacing.sm + 2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      sub.displayName,
                      key: ValueKey<String>(
                        'share-sync-subscription-name-${sub.id}',
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: desktop ? 15 : 14,
                        fontWeight: FontWeight.w800,
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: <Widget>[
                        Icon(
                          Icons.link_rounded,
                          size: 14,
                          color: palette.textTertiary,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Tooltip(
                            message: link.isEmpty ? '—' : link,
                            child: Text(
                              link.isEmpty ? '—' : link,
                              key: ValueKey<String>(
                                'share-sync-subscription-link-${sub.id}',
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.8,
                                color: palette.textSecondary,
                              ),
                            ),
                          ),
                        ),
                        if (sub.hasPassword) ...<Widget>[
                          const SizedBox(width: 6),
                          Container(
                            key: ValueKey<String>(
                              'share-sync-password-badge-${sub.id}',
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: palette.primary.withValues(alpha: 0.10),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(
                                  Icons.key_rounded,
                                  size: 11,
                                  color: palette.primary,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  s.shareSyncPasswordSetBadge,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: palette.primary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 10,
                      runSpacing: 3,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        Text(
                          sub.enabled
                              ? s.shareSyncEnabledLabel
                              : s.shareSyncDisabledLabel,
                          key: ValueKey<String>(
                            'share-sync-enabled-label-${sub.id}',
                          ),
                          style: TextStyle(
                            fontSize: 10.8,
                            fontWeight: FontWeight.w700,
                            color: sub.enabled
                                ? palette.success
                                : palette.textTertiary,
                          ),
                        ),
                        if (sub.linkInvalid)
                          Text(
                            s.shareSyncLinkInvalidBadge,
                            style: TextStyle(
                              fontSize: 10.8,
                              fontWeight: FontWeight.w700,
                              color: palette.danger,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (busy == _SubBusy.toggle)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: SizedBox(
                        key: ValueKey<String>(
                          'share-sync-toggle-spinner-${sub.id}',
                        ),
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  Switch(
                    key: ValueKey<String>(
                      'share-sync-enabled-switch-${sub.id}',
                    ),
                    value: sub.enabled,
                    onChanged: actionsDisabled
                        ? null
                        : (bool value) => unawaited(_toggleEnabled(sub, value)),
                  ),
                ],
              ),
            ],
          ),
          if (sub.hasLinkWarning) ...<Widget>[
            const SizedBox(height: AppSpacing.sm + 2),
            Container(
              key: ValueKey<String>('share-sync-link-warning-${sub.id}'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: sub.linkInvalid
                    ? palette.dangerSoft
                    : palette.warningSoft,
                borderRadius: BorderRadius.circular(AppRadii.md),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 17,
                    color: sub.linkInvalid ? palette.danger : palette.warning,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        if (sub.linkInvalid ||
                            (invalidReason != null && invalidReason.isNotEmpty))
                          Text(
                            sub.linkInvalid
                                ? (invalidReason == null ||
                                          invalidReason.isEmpty
                                      ? s.shareSyncLinkInvalidDefault
                                      : invalidReason)
                                : invalidReason!,
                            key: ValueKey<String>(
                              'share-sync-link-warning-text-${sub.id}',
                            ),
                            style: TextStyle(
                              fontSize: 11.8,
                              height: 1.45,
                              fontWeight: FontWeight.w600,
                              color: palette.textPrimary,
                            ),
                          ),
                        if (sub.linkInvalid && sub.consecutiveLinkFailures > 0)
                          const SizedBox(height: 2),
                        if (sub.consecutiveLinkFailures > 0)
                          Text(
                            s.shareSyncConsecutiveFailures(
                              sub.consecutiveLinkFailures,
                            ),
                            key: ValueKey<String>(
                              'share-sync-consecutive-failures-${sub.id}',
                            ),
                            style: TextStyle(
                              fontSize: 10.8,
                              color: palette.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.sm + 2),
          if (sub.targets.isEmpty)
            Text(
              '—',
              style: TextStyle(fontSize: 11.5, color: palette.textTertiary),
            ),
          for (int i = 0; i < sub.targets.length; i++) ...<Widget>[
            Builder(
              builder: (BuildContext context) {
                final ShareSyncTarget target = sub.targets[i];
                final String label = targetLabel(target);
                final String kind = targetKeyKind(target);
                return Padding(
                  padding: EdgeInsets.only(
                    bottom: i == sub.targets.length - 1 ? 0 : 5,
                  ),
                  child: Tooltip(
                    message: label,
                    child: Container(
                      key: ValueKey<String>(
                        'share-sync-target-$kind-${sub.id}-$i',
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: palette.surfaceSubtle,
                        borderRadius: BorderRadius.circular(99),
                        border: Border.all(
                          color: palette.border.withValues(alpha: 0.75),
                        ),
                      ),
                      child: Row(
                        children: <Widget>[
                          Icon(
                            target.isLocal
                                ? Icons.folder_outlined
                                : (target.isNetdisk
                                      ? Icons.cloud_outlined
                                      : Icons.help_outline_rounded),
                            size: 14,
                            color: palette.textSecondary,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              label,
                              key: ValueKey<String>(
                                'share-sync-target-text-${sub.id}-$i',
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.4,
                                fontWeight: FontWeight.w600,
                                color: palette.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
            if (i != sub.targets.length - 1) const SizedBox(height: 5),
          ],
          const SizedBox(height: AppSpacing.sm + 2),
          Wrap(
            spacing: 12,
            runSpacing: 5,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              _MetaPill(
                key: ValueKey<String>('share-sync-conflict-${sub.id}'),
                icon: Icons.call_merge_rounded,
                text: s.shareSyncConflictSummary(conflictLabel()),
                palette: palette,
                textKey: 'share-sync-conflict-text-${sub.id}',
              ),
              Text(
                pollSummary(),
                key: ValueKey<String>('share-sync-poll-summary-${sub.id}'),
                style: TextStyle(fontSize: 11.2, color: palette.textSecondary),
              ),
              if (sub.deleteMissing)
                Tooltip(
                  message: s.shareSyncDeleteMissingRisk,
                  child: Container(
                    key: ValueKey<String>(
                      'share-sync-delete-missing-${sub.id}',
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: palette.warningSoft,
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          Icons.delete_sweep_outlined,
                          size: 13,
                          color: palette.warning,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          s.shareSyncDeleteMissingOn,
                          style: TextStyle(
                            fontSize: 10.6,
                            fontWeight: FontWeight.w700,
                            color: palette.warning,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (sub.includeRuleCount > 0 || sub.excludeRuleCount > 0)
                Text(
                  s.shareSyncRulesSummary(
                    sub.includeRuleCount,
                    sub.excludeRuleCount,
                  ),
                  key: ValueKey<String>('share-sync-rules-summary-${sub.id}'),
                  style: TextStyle(
                    fontSize: 11.2,
                    color: palette.textSecondary,
                  ),
                ),
              if (sub.updatedAt != null)
                Text(
                  s.shareSyncUpdatedAt(
                    AppFormatters.dateTime(sub.updatedAt!.toLocal()),
                  ),
                  key: ValueKey<String>('share-sync-updated-${sub.id}'),
                  style: TextStyle(fontSize: 10.8, color: palette.textTertiary),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              FilledButton.tonalIcon(
                key: ValueKey<String>('share-sync-trigger-${sub.id}'),
                onPressed: actionsDisabled
                    ? null
                    : () => unawaited(_trigger(sub)),
                icon: busy == _SubBusy.trigger
                    ? SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.play_arrow_rounded, size: 18),
                label: Text(
                  busy == _SubBusy.trigger
                      ? s.shareSyncTriggering
                      : s.shareSyncTriggerAction,
                ),
              ),
              TextButton.icon(
                key: ValueKey<String>('share-sync-edit-${sub.id}'),
                onPressed: actionsDisabled
                    ? null
                    : () => unawaited(_openEditDialog(sub)),
                icon: const Icon(Icons.edit_outlined, size: 17),
                label: Text(
                  busy == _SubBusy.edit
                      ? s.shareSyncEditing
                      : s.shareSyncEditAction,
                ),
              ),
              ?cancelButton,
              if (sub.needsResume)
                OutlinedButton.icon(
                  key: ValueKey<String>('share-sync-resume-${sub.id}'),
                  onPressed: actionsDisabled
                      ? null
                      : () => unawaited(_resume(sub)),
                  icon: busy == _SubBusy.resume
                      ? SizedBox(
                          width: 13,
                          height: 13,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.restore_rounded, size: 16),
                  label: Text(
                    busy == _SubBusy.resume
                        ? s.shareSyncResuming
                        : s.shareSyncResumeAction,
                  ),
                ),
              TextButton.icon(
                key: ValueKey<String>('share-sync-toggle-runs-${sub.id}'),
                onPressed: () {
                  setState(() {
                    if (!_expandedSubscriptions.add(sub.id)) {
                      _expandedSubscriptions.remove(sub.id);
                    }
                  });
                },
                icon: Icon(
                  expanded ? Icons.expand_less_rounded : Icons.history_rounded,
                  size: 18,
                ),
                label: Text(
                  expanded ? s.shareSyncHideHistory : s.shareSyncShowHistory,
                ),
              ),
              TextButton.icon(
                key: ValueKey<String>('share-sync-delete-${sub.id}'),
                style: TextButton.styleFrom(foregroundColor: palette.danger),
                onPressed: actionsDisabled
                    ? null
                    : () => unawaited(_confirmDelete(sub)),
                icon: busy == _SubBusy.delete
                    ? SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.delete_outline_rounded, size: 17),
                label: Text(
                  busy == _SubBusy.delete
                      ? s.shareSyncDeleting
                      : s.shareSyncDeleteAction,
                ),
              ),
            ],
          ),
          if (expanded) ...<Widget>[
            const SizedBox(height: AppSpacing.md),
            Divider(height: 1, color: palette.border),
            const SizedBox(height: AppSpacing.md),
            _ShareSyncSubtasksSection(subscriptionId: sub.id),
            const SizedBox(height: AppSpacing.lg),
            _ShareSyncRunsSection(
              subscriptionId: sub.id,
              expandedRunIds: expandedRunIds,
              onToggleRun: _toggleRunDetail,
            ),
          ],
        ],
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  const _MetaPill({
    super.key,
    required this.icon,
    required this.text,
    required this.palette,
    this.textKey,
  });

  final IconData icon;
  final String text;
  final AppPalette palette;
  final String? textKey;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: palette.surfaceSubtle,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 12.5, color: palette.textSecondary),
          const SizedBox(width: 4),
          Text(
            text,
            key: textKey == null ? null : ValueKey<String>(textKey!),
            style: TextStyle(
              fontSize: 10.8,
              fontWeight: FontWeight.w600,
              color: palette.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _ShareSyncOverviewPanel extends StatelessWidget {
  const _ShareSyncOverviewPanel({
    required this.total,
    required this.enabled,
    required this.invalidLinks,
    required this.activeRuns,
    required this.activeSubtasks,
  });

  final int total;
  final int enabled;
  final int invalidLinks;
  final int activeRuns;
  final int activeSubtasks;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool desktop = MediaQuery.sizeOf(context).width >= 900;
    Widget tile(
      IconData icon,
      Color color,
      String label,
      int value,
      String key,
    ) {
      return _SyncMetricTile(
        icon: icon,
        color: color,
        label: label,
        value: value,
        valueKey: key,
        palette: palette,
      );
    }

    return Container(
      key: const ValueKey<String>('share-sync-overview-panel'),
      padding: EdgeInsets.all(desktop ? AppSpacing.lg : AppSpacing.md),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: <Color>[
            palette.primary.withValues(alpha: 0.10),
            palette.surface.withValues(alpha: 0.96),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: palette.border.withValues(alpha: 0.85)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.insights_rounded, size: 18, color: palette.primary),
              const SizedBox(width: 7),
              Text(
                s.shareSyncOverviewTitle,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: palette.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            spacing: desktop ? 22 : 14,
            runSpacing: AppSpacing.sm,
            children: <Widget>[
              tile(
                Icons.cloud_sync_outlined,
                palette.primary,
                s.shareSyncOverviewTotal,
                total,
                'share-sync-overview-total',
              ),
              tile(
                Icons.toggle_on_outlined,
                palette.success,
                s.shareSyncOverviewEnabled,
                enabled,
                'share-sync-overview-enabled',
              ),
              tile(
                Icons.link_off_rounded,
                palette.danger,
                s.shareSyncOverviewInvalid,
                invalidLinks,
                'share-sync-overview-invalid',
              ),
              tile(
                Icons.sync_rounded,
                palette.primary,
                s.shareSyncOverviewRunning,
                activeRuns,
                'share-sync-overview-running',
              ),
              tile(
                Icons.account_tree_outlined,
                palette.warning,
                s.shareSyncOverviewSubtasks,
                activeSubtasks,
                'share-sync-overview-subtasks',
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            s.shareSyncOverviewNote,
            key: const ValueKey<String>('share-sync-overview-note'),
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

class _SyncMetricTile extends StatelessWidget {
  const _SyncMetricTile({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
    required this.valueKey,
    required this.palette,
  });

  final IconData icon;
  final Color color;
  final String label;
  final int value;
  final String valueKey;
  final AppPalette palette;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(AppRadii.sm),
          ),
          child: Icon(icon, size: 16, color: color),
        ),
        const SizedBox(width: 8),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '$value',
              key: ValueKey<String>(valueKey),
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: palette.textPrimary,
                height: 1.1,
              ),
            ),
            const SizedBox(height: 1),
            Text(
              label,
              style: TextStyle(fontSize: 10.6, color: palette.textSecondary),
            ),
          ],
        ),
      ],
    );
  }
}

class _ShareSyncOverviewSkeleton extends StatelessWidget {
  const _ShareSyncOverviewSkeleton();

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Container(
      key: const ValueKey<String>('share-sync-overview-skeleton'),
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: palette.border),
      ),
      child: const Wrap(
        spacing: 22,
        runSpacing: 12,
        children: <Widget>[
          SkeletonBox(width: 96, height: 34, radius: 8),
          SkeletonBox(width: 96, height: 34, radius: 8),
          SkeletonBox(width: 96, height: 34, radius: 8),
          SkeletonBox(width: 96, height: 34, radius: 8),
          SkeletonBox(width: 96, height: 34, radius: 8),
        ],
      ),
    );
  }
}

class _ShareSyncSubscriptionsSkeleton extends StatelessWidget {
  const _ShareSyncSubscriptionsSkeleton();

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Column(
      key: const ValueKey<String>('share-sync-subscriptions-skeleton'),
      children: <Widget>[
        for (int i = 0; i < 2; i++)
          Container(
            margin: EdgeInsets.only(bottom: i == 0 ? AppSpacing.md : 0),
            padding: const EdgeInsets.all(AppSpacing.lg),
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(AppRadii.lg),
              border: Border.all(color: palette.border),
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    SkeletonBox(width: 38, height: 38, radius: 12),
                    SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          SkeletonBox(width: 180, height: 14),
                          SizedBox(height: 8),
                          SkeletonBox(width: 240, height: 11),
                        ],
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 14),
                SkeletonBox(width: 210, height: 24, radius: 99),
                SizedBox(height: 10),
                SkeletonBox(width: 260, height: 32, radius: 8),
              ],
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
    required this.retryKey,
    required this.onRetry,
    this.padding,
  });

  final String title;
  final String message;
  final String retryKey;
  final VoidCallback onRetry;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final AppStrings s = AppStrings.of(context);
    return Container(
      padding: padding ?? const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: palette.dangerSoft,
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.error_outline_rounded, size: 18, color: palette.danger),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 12.2,
                    fontWeight: FontWeight.w700,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  message,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.4,
                    color: palette.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          TextButton(
            key: ValueKey<String>(retryKey),
            onPressed: onRetry,
            child: Text(s.shareSyncRetryAction),
          ),
        ],
      ),
    );
  }
}

class _ShareSyncEmpty extends StatelessWidget {
  const _ShareSyncEmpty({required this.onCreate});

  final VoidCallback? onCreate;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    return Container(
      key: const ValueKey<String>('share-sync-empty'),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        children: <Widget>[
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: palette.primary.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(
              Icons.sync_alt_rounded,
              size: 26,
              color: palette.primary,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            s.shareSyncEmptyTitle,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            s.shareSyncEmptyBody,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              height: 1.5,
              color: palette.textSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          FilledButton.icon(
            key: const ValueKey<String>('share-sync-empty-create-button'),
            onPressed: onCreate,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: Text(s.shareSyncEmptyCta),
          ),
        ],
      ),
    );
  }
}

String _runStatusLabel(ShareSyncRunStatus status, String raw, AppStrings s) {
  return switch (status) {
    ShareSyncRunStatus.running => s.shareSyncRunStatusRunning,
    ShareSyncRunStatus.completed => s.shareSyncRunStatusCompleted,
    ShareSyncRunStatus.completedWithErrors =>
      s.shareSyncRunStatusCompletedWithErrors,
    ShareSyncRunStatus.failed => s.shareSyncRunStatusFailed,
    ShareSyncRunStatus.interrupted => s.shareSyncRunStatusInterrupted,
    ShareSyncRunStatus.cancelled => s.shareSyncRunStatusCancelled,
    ShareSyncRunStatus.unknown => s.shareSyncRunStatusUnknown(raw),
  };
}

String _runPhaseLabel(String raw, AppStrings s) {
  final String value = raw.trim();
  switch (value.toLowerCase()) {
    case 'scanning':
      return s.shareSyncRunPhaseLabel(s.shareSyncRunPhaseScanning);
    case 'diffing':
      return s.shareSyncRunPhaseLabel(s.shareSyncRunPhaseDiffing);
    case 'executing':
      return s.shareSyncRunPhaseLabel(s.shareSyncRunPhaseExecuting);
    default:
      return s.shareSyncRunPhaseLabel(value.isEmpty ? '—' : value);
  }
}

String _actionLabel(ShareSyncAction action, String raw, AppStrings s) {
  return switch (action) {
    ShareSyncAction.added => s.shareSyncActionAdded,
    ShareSyncAction.modified => s.shareSyncActionModified,
    ShareSyncAction.removed => s.shareSyncActionRemoved,
    ShareSyncAction.skipped => s.shareSyncActionSkipped,
    ShareSyncAction.excluded => s.shareSyncActionExcluded,
    ShareSyncAction.unknown => s.shareSyncActionUnknown(raw),
  };
}

String _itemStatusLabel(ShareSyncItemStatus status, String raw, AppStrings s) {
  return switch (status) {
    ShareSyncItemStatus.pending => s.shareSyncItemPending,
    ShareSyncItemStatus.transferring => s.shareSyncItemTransferring,
    ShareSyncItemStatus.downloading => s.shareSyncItemDownloading,
    ShareSyncItemStatus.deleting => s.shareSyncItemDeleting,
    ShareSyncItemStatus.completed => s.shareSyncItemCompleted,
    ShareSyncItemStatus.failed => s.shareSyncItemFailed,
    ShareSyncItemStatus.skipped => s.shareSyncItemSkipped,
    ShareSyncItemStatus.excluded => s.shareSyncItemExcluded,
    ShareSyncItemStatus.unknown => s.shareSyncItemStatusUnknown(raw),
  };
}

String _facetStatusLabel(String raw, AppStrings s) =>
    _itemStatusLabel(ShareSyncItemStatus.fromWire(raw), raw, s);

String _facetActionLabel(String raw, AppStrings s) =>
    _actionLabel(ShareSyncAction.fromWire(raw), raw, s);

Color _runStatusColor(ShareSyncRunStatus status, AppPalette palette) {
  return switch (status) {
    ShareSyncRunStatus.running => palette.primary,
    ShareSyncRunStatus.completed => palette.success,
    ShareSyncRunStatus.completedWithErrors => palette.warning,
    ShareSyncRunStatus.failed => palette.danger,
    ShareSyncRunStatus.interrupted => palette.warning,
    ShareSyncRunStatus.cancelled => palette.textSecondary,
    ShareSyncRunStatus.unknown => palette.textSecondary,
  };
}

Color _itemStatusColor(ShareSyncItemStatus status, AppPalette palette) {
  return switch (status) {
    ShareSyncItemStatus.completed => palette.success,
    ShareSyncItemStatus.failed => palette.danger,
    ShareSyncItemStatus.skipped ||
    ShareSyncItemStatus.excluded => palette.warning,
    ShareSyncItemStatus.transferring ||
    ShareSyncItemStatus.downloading ||
    ShareSyncItemStatus.deleting ||
    ShareSyncItemStatus.pending => palette.primary,
    ShareSyncItemStatus.unknown => palette.textSecondary,
  };
}

class _ShareSyncRunsSection extends ConsumerWidget {
  const _ShareSyncRunsSection({
    required this.subscriptionId,
    required this.expandedRunIds,
    required this.onToggleRun,
  });

  final String subscriptionId;
  final Set<String> expandedRunIds;
  final void Function(String runId) onToggleRun;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final AsyncValue<ShareSyncRunsState> async = ref.watch(
      shareSyncRunsProvider(subscriptionId),
    );
    if (async.isLoading && async.value == null) {
      return const _RunsSkeleton();
    }
    if (async.hasError && async.value == null) {
      return _InlineError(
        key: ValueKey<String>('share-sync-runs-error-$subscriptionId'),
        title: s.shareSyncRunsLoadErrorTitle,
        message: _messageOfRef(async.error!, s),
        retryKey: 'share-sync-runs-retry-$subscriptionId',
        onRetry: () => ref.invalidate(shareSyncRunsProvider(subscriptionId)),
        padding: const EdgeInsets.all(12),
      );
    }
    final ShareSyncRunsState state = async.value!;
    if (state.runs.isEmpty) {
      return Container(
        key: ValueKey<String>('share-sync-runs-empty-$subscriptionId'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
        decoration: BoxDecoration(
          color: palette.surfaceSubtle,
          borderRadius: BorderRadius.circular(AppRadii.md),
        ),
        child: Column(
          children: <Widget>[
            Icon(Icons.history_rounded, size: 24, color: palette.textTertiary),
            const SizedBox(height: 6),
            Text(
              s.shareSyncRunsEmptyTitle,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: palette.textPrimary,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              s.shareSyncRunsEmptyBody,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11.2,
                height: 1.45,
                color: palette.textSecondary,
              ),
            ),
          ],
        ),
      );
    }
    return Column(
      key: ValueKey<String>('share-sync-runs-section-$subscriptionId'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Icon(Icons.history_rounded, size: 16, color: palette.primary),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                s.shareSyncRunsLoadedCount(state.runs.length),
                key: ValueKey<String>('share-sync-runs-count-$subscriptionId'),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: palette.textPrimary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        for (int i = 0; i < state.runs.length; i++) ...<Widget>[
          _ShareSyncRunCard(
            run: state.runs[i],
            expanded: expandedRunIds.contains(state.runs[i].id),
            onToggle: () => onToggleRun(state.runs[i].id),
          ),
          if (i != state.runs.length - 1) const SizedBox(height: 8),
        ],
        if (state.loadMoreError != null) ...<Widget>[
          const SizedBox(height: AppSpacing.sm),
          Container(
            key: ValueKey<String>(
              'share-sync-runs-load-more-error-$subscriptionId',
            ),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: palette.dangerSoft,
              borderRadius: BorderRadius.circular(AppRadii.sm),
            ),
            child: Text(
              s.shareSyncRunsLoadMoreError(
                _messageOfRef(state.loadMoreError!, s),
              ),
              style: TextStyle(
                fontSize: 11.4,
                height: 1.4,
                color: palette.textPrimary,
              ),
            ),
          ),
        ],
        if (state.hasMore) ...<Widget>[
          const SizedBox(height: AppSpacing.sm),
          Center(
            child: OutlinedButton(
              key: ValueKey<String>(
                'share-sync-runs-load-more-$subscriptionId',
              ),
              onPressed: state.loadingMore
                  ? null
                  : () => unawaited(
                      ref
                          .read(shareSyncRunsProvider(subscriptionId).notifier)
                          .loadMore(),
                    ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (state.loadingMore) ...<Widget>[
                    const SizedBox(
                      width: 13,
                      height: 13,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Text(
                    state.loadingMore
                        ? s.shareSyncRunsLoadingMore
                        : (state.loadMoreError != null
                              ? s.shareSyncRunsRetryLoadMore
                              : s.shareSyncRunsLoadMore),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

String _messageOfRef(Object error, AppStrings s) {
  if (error is CoreException) {
    final String message = error.message.trim();
    if (message.isNotEmpty) {
      return error.code == 'DEMO_UNAVAILABLE' ? s.demoCoreError : message;
    }
  }
  return s.genericError;
}

class _RunsSkeleton extends StatelessWidget {
  const _RunsSkeleton();

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Container(
      key: const ValueKey<String>('share-sync-runs-skeleton'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.surfaceSubtle,
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SkeletonBox(width: 140, height: 12),
          SizedBox(height: 10),
          SkeletonBox(width: double.infinity, height: 74, radius: 10),
          SizedBox(height: 8),
          SkeletonBox(width: double.infinity, height: 74, radius: 10),
        ],
      ),
    );
  }
}

class _ShareSyncRunCard extends StatelessWidget {
  const _ShareSyncRunCard({
    required this.run,
    required this.expanded,
    required this.onToggle,
  });

  final ShareSyncRun run;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final Color statusColor = _runStatusColor(run.status, palette);
    final bool desktop = MediaQuery.sizeOf(context).width >= 900;
    final String started = run.startedAt == null
        ? '—'
        : AppFormatters.dateTime(run.startedAt!.toLocal());
    final String finished = run.finishedAt == null
        ? ''
        : AppFormatters.dateTime(run.finishedAt!.toLocal());
    final String? phase = run.phase?.trim();
    return Container(
      key: ValueKey<String>('share-sync-run-card-${run.id}'),
      padding: EdgeInsets.all(desktop ? 13 : 11),
      decoration: BoxDecoration(
        color: palette.surfaceSubtle.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: palette.border.withValues(alpha: 0.8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Wrap(
                  spacing: 7,
                  runSpacing: 5,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.13),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        _runStatusLabel(run.status, run.rawStatus, s),
                        key: ValueKey<String>(
                          'share-sync-run-status-${run.id}',
                        ),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: statusColor,
                        ),
                      ),
                    ),
                    if (phase != null && phase.isNotEmpty)
                      Text(
                        _runPhaseLabel(phase, s),
                        key: ValueKey<String>('share-sync-run-phase-${run.id}'),
                        style: TextStyle(
                          fontSize: 10.8,
                          fontWeight: FontWeight.w600,
                          color: palette.textSecondary,
                        ),
                      ),
                    Text(
                      run.id,
                      style: TextStyle(
                        fontSize: 10.4,
                        color: palette.textTertiary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          Wrap(
            spacing: 12,
            runSpacing: 3,
            children: <Widget>[
              Text(
                s.shareSyncRunStartedAt(started),
                key: ValueKey<String>('share-sync-run-started-${run.id}'),
                style: TextStyle(fontSize: 10.9, color: palette.textSecondary),
              ),
              if (run.finishedAt != null)
                Text(
                  s.shareSyncRunFinishedAt(finished),
                  key: ValueKey<String>('share-sync-run-finished-${run.id}'),
                  style: TextStyle(
                    fontSize: 10.9,
                    color: palette.textSecondary,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 4,
            children: <Widget>[
              _statText(
                s,
                run.id,
                'total',
                s.shareSyncRunStatTotal(run.totalCount),
                palette,
              ),
              _statText(
                s,
                run.id,
                'added',
                s.shareSyncRunStatAdded(run.addedCount),
                palette,
              ),
              _statText(
                s,
                run.id,
                'modified',
                s.shareSyncRunStatModified(run.modifiedCount),
                palette,
              ),
              _statText(
                s,
                run.id,
                'removed',
                s.shareSyncRunStatRemoved(run.removedCount),
                palette,
              ),
              _statText(
                s,
                run.id,
                'unchanged',
                s.shareSyncRunStatUnchanged(run.unchangedCount),
                palette,
              ),
              _statText(
                s,
                run.id,
                'failed',
                s.shareSyncRunStatFailed(run.failedCount),
                palette,
                emphasize: run.failedCount > 0,
              ),
              _statText(
                s,
                run.id,
                'skipped',
                s.shareSyncRunStatSkipped(run.skippedCount),
                palette,
              ),
              _statText(
                s,
                run.id,
                'overwritten',
                s.shareSyncRunStatOverwritten(run.overwrittenCount),
                palette,
              ),
              _statText(
                s,
                run.id,
                'excluded',
                s.shareSyncRunStatExcluded(
                  run.excludedCount,
                  run.excludedTruncated,
                ),
                palette,
              ),
            ],
          ),
          if (run.hasError) ...<Widget>[
            const SizedBox(height: 8),
            Container(
              key: ValueKey<String>('share-sync-run-error-${run.id}'),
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
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      run.error!.trim(),
                      style: TextStyle(
                        fontSize: 11.3,
                        height: 1.4,
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 7),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: ValueKey<String>('share-sync-run-toggle-detail-${run.id}'),
              onPressed: onToggle,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                visualDensity: VisualDensity.compact,
              ),
              icon: Icon(
                expanded
                    ? Icons.expand_less_rounded
                    : Icons.receipt_long_outlined,
                size: 16,
              ),
              label: Text(
                expanded ? s.shareSyncRunHideDetail : s.shareSyncRunShowDetail,
              ),
            ),
          ),
          if (expanded) ...<Widget>[
            const SizedBox(height: 4),
            _ShareSyncRunDetailSection(runId: run.id),
          ],
        ],
      ),
    );
  }

  Widget _statText(
    AppStrings s,
    String runId,
    String name,
    String text,
    AppPalette palette, {
    bool emphasize = false,
  }) {
    return Text(
      text,
      key: ValueKey<String>('share-sync-run-$name-$runId'),
      style: TextStyle(
        fontSize: 10.9,
        fontWeight: emphasize ? FontWeight.w700 : FontWeight.w500,
        color: emphasize ? palette.danger : palette.textSecondary,
      ),
    );
  }
}

class _ShareSyncRunDetailSection extends ConsumerWidget {
  const _ShareSyncRunDetailSection({required this.runId});

  final String runId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final AsyncValue<ShareSyncRunDetailState> async = ref.watch(
      shareSyncRunDetailProvider(runId),
    );
    if (async.isLoading && async.value == null) {
      return Container(
        key: ValueKey<String>('share-sync-run-detail-loading-$runId'),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(AppRadii.sm),
        ),
        child: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SkeletonBox(width: 160, height: 12),
            SizedBox(height: 8),
            SkeletonBox(width: double.infinity, height: 44, radius: 8),
            SizedBox(height: 6),
            SkeletonBox(width: double.infinity, height: 44, radius: 8),
          ],
        ),
      );
    }
    if (async.hasError && async.value == null) {
      return _InlineError(
        key: ValueKey<String>('share-sync-run-detail-error-$runId'),
        title: s.shareSyncRunDetailLoadErrorTitle,
        message: _messageOfRef(async.error!, s),
        retryKey: 'share-sync-run-detail-retry-$runId',
        onRetry: () => ref.invalidate(shareSyncRunDetailProvider(runId)),
        padding: const EdgeInsets.all(10),
      );
    }
    final ShareSyncRunDetailState state = async.value!;
    final List<String> statusDetails = <String>[
      for (final MapEntry<String, int> entry
          in state.facets.statusCounts.entries)
        '${_facetStatusLabel(entry.key, s)} ${entry.value}',
    ];
    final List<String> actionDetails = <String>[
      for (final MapEntry<String, int> entry
          in state.facets.actionCounts.entries)
        '${_facetActionLabel(entry.key, s)} ${entry.value}',
    ];
    return Container(
      key: ValueKey<String>('share-sync-run-detail-$runId'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        border: Border.all(color: palette.border.withValues(alpha: 0.85)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            s.shareSyncRunItemsCount(state.items.length, state.total),
            key: ValueKey<String>('share-sync-run-items-count-$runId'),
            style: TextStyle(
              fontSize: 11.8,
              fontWeight: FontWeight.w800,
              color: palette.textPrimary,
            ),
          ),
          if (state.facets.isEmpty)
            const SizedBox.shrink()
          else ...<Widget>[
            const SizedBox(height: 6),
            Container(
              key: ValueKey<String>('share-sync-run-facets-$runId'),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: palette.surfaceSubtle,
                borderRadius: BorderRadius.circular(AppRadii.sm),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  if (statusDetails.isNotEmpty)
                    Text(
                      s.shareSyncFacetsStatus(statusDetails.join(' · ')),
                      key: ValueKey<String>(
                        'share-sync-run-facets-status-$runId',
                      ),
                      style: TextStyle(
                        fontSize: 10.8,
                        height: 1.45,
                        color: palette.textSecondary,
                      ),
                    ),
                  if (statusDetails.isNotEmpty && actionDetails.isNotEmpty)
                    const SizedBox(height: 2),
                  if (actionDetails.isNotEmpty)
                    Text(
                      s.shareSyncFacetsAction(actionDetails.join(' · ')),
                      key: ValueKey<String>(
                        'share-sync-run-facets-action-$runId',
                      ),
                      style: TextStyle(
                        fontSize: 10.8,
                        height: 1.45,
                        color: palette.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.sm),
          if (state.items.isEmpty)
            Container(
              key: ValueKey<String>('share-sync-run-items-empty-$runId'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 13),
              decoration: BoxDecoration(
                color: palette.surfaceSubtle,
                borderRadius: BorderRadius.circular(AppRadii.sm),
              ),
              child: Text(
                s.shareSyncRunItemsEmpty,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11.5, color: palette.textTertiary),
              ),
            )
          else
            Column(
              key: ValueKey<String>('share-sync-run-items-$runId'),
              children: <Widget>[
                for (int i = 0; i < state.items.length; i++) ...<Widget>[
                  _RunItemCard(item: state.items[i]),
                  if (i != state.items.length - 1) const SizedBox(height: 6),
                ],
              ],
            ),
          if (state.loadMoreError != null) ...<Widget>[
            const SizedBox(height: AppSpacing.sm),
            Container(
              key: ValueKey<String>(
                'share-sync-run-detail-load-more-error-$runId',
              ),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
              decoration: BoxDecoration(
                color: palette.dangerSoft,
                borderRadius: BorderRadius.circular(AppRadii.sm),
              ),
              child: Text(
                s.shareSyncRunDetailLoadMoreError(
                  _messageOfRef(state.loadMoreError!, s),
                ),
                style: TextStyle(
                  fontSize: 11,
                  height: 1.4,
                  color: palette.textPrimary,
                ),
              ),
            ),
          ],
          if (state.hasMore) ...<Widget>[
            const SizedBox(height: AppSpacing.sm),
            Center(
              child: OutlinedButton(
                key: ValueKey<String>('share-sync-run-detail-load-more-$runId'),
                onPressed: state.loadingMore
                    ? null
                    : () => unawaited(
                        ref
                            .read(shareSyncRunDetailProvider(runId).notifier)
                            .loadMore(),
                      ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (state.loadingMore) ...<Widget>[
                      const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 7),
                    ],
                    Text(
                      state.loadingMore
                          ? s.shareSyncRunDetailLoadingMore
                          : (state.loadMoreError != null
                                ? s.shareSyncRunDetailRetryLoadMore
                                : s.shareSyncRunDetailLoadMore),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _RunItemCard extends StatelessWidget {
  const _RunItemCard({required this.item});

  final ShareSyncRunItem item;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final Color statusColor = _itemStatusColor(item.status, palette);
    return Container(
      key: ValueKey<String>('share-sync-run-item-${item.id}'),
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: palette.surfaceSubtle.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(AppRadii.sm),
        border: Border.all(color: palette.border.withValues(alpha: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Tooltip(
                  message: item.path,
                  child: Text(
                    item.path,
                    key: ValueKey<String>(
                      'share-sync-run-item-path-${item.id}',
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.8,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              _TinyBadge(
                text: _actionLabel(item.action, item.rawAction, s),
                color: palette.primary,
                textKey: 'share-sync-run-item-action-${item.id}',
              ),
              _TinyBadge(
                text: _itemStatusLabel(item.status, item.rawStatus, s),
                color: statusColor,
                textKey: 'share-sync-run-item-status-${item.id}',
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            s.shareSyncRunItemTarget(item.target),
            key: ValueKey<String>('share-sync-run-item-target-${item.id}'),
            style: TextStyle(fontSize: 10.7, color: palette.textSecondary),
          ),
          if (item.versionedOldPath != null) ...<Widget>[
            const SizedBox(height: 2),
            Text(
              s.shareSyncRunItemOldPath(item.versionedOldPath!),
              key: ValueKey<String>(
                'share-sync-run-item-versioned-old-path-${item.id}',
              ),
              style: TextStyle(fontSize: 10.7, color: palette.textTertiary),
            ),
          ],
          if (item.transferTaskId != null) ...<Widget>[
            const SizedBox(height: 2),
            Text(
              s.shareSyncRunItemTransferTask(item.transferTaskId!),
              key: ValueKey<String>(
                'share-sync-run-item-transfer-task-${item.id}',
              ),
              style: TextStyle(fontSize: 10.7, color: palette.textSecondary),
            ),
          ],
          if (item.downloadTaskId != null) ...<Widget>[
            const SizedBox(height: 2),
            Text(
              s.shareSyncRunItemDownloadTask(item.downloadTaskId!),
              key: ValueKey<String>(
                'share-sync-run-item-download-task-${item.id}',
              ),
              style: TextStyle(fontSize: 10.7, color: palette.textSecondary),
            ),
          ],
          if (item.hasError) ...<Widget>[
            const SizedBox(height: 5),
            Text(
              s.shareSyncRunItemError(item.error!),
              key: ValueKey<String>('share-sync-run-item-error-${item.id}'),
              style: TextStyle(
                fontSize: 10.8,
                height: 1.4,
                color: palette.danger,
              ),
            ),
          ],
          if (item.hasReason) ...<Widget>[
            const SizedBox(height: 3),
            Text(
              s.shareSyncRunItemReason(item.reason!),
              key: ValueKey<String>('share-sync-run-item-reason-${item.id}'),
              style: TextStyle(
                fontSize: 10.8,
                height: 1.4,
                color: palette.warning,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TinyBadge extends StatelessWidget {
  const _TinyBadge({
    required this.text,
    required this.color,
    required this.textKey,
  });

  final String text;
  final Color color;
  final String textKey;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        text,
        key: ValueKey<String>(textKey),
        style: TextStyle(
          fontSize: 10.2,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _ShareSyncSubtasksSection extends ConsumerWidget {
  const _ShareSyncSubtasksSection({required this.subscriptionId});

  final String subscriptionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final AsyncValue<List<ShareSyncSubtask>> async = ref.watch(
      shareSyncSubtasksProvider(subscriptionId),
    );
    if (async.isLoading && async.value == null) {
      return Container(
        key: ValueKey<String>('share-sync-subtasks-loading-$subscriptionId'),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: palette.surfaceSubtle,
          borderRadius: BorderRadius.circular(AppRadii.md),
        ),
        child: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SkeletonBox(width: 130, height: 12),
            SizedBox(height: 8),
            SkeletonBox(width: double.infinity, height: 52, radius: 8),
          ],
        ),
      );
    }
    if (async.hasError && async.value == null) {
      return _InlineError(
        key: ValueKey<String>('share-sync-subtasks-error-$subscriptionId'),
        title: s.shareSyncSubtasksLoadErrorTitle,
        message: _messageOfRef(async.error!, s),
        retryKey: 'share-sync-subtasks-retry-$subscriptionId',
        onRetry: () =>
            ref.invalidate(shareSyncSubtasksProvider(subscriptionId)),
        padding: const EdgeInsets.all(11),
      );
    }
    final List<ShareSyncSubtask> subtasks =
        async.value ?? const <ShareSyncSubtask>[];
    if (subtasks.isEmpty) {
      return Container(
        key: ValueKey<String>('share-sync-subtasks-empty-$subscriptionId'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: palette.surfaceSubtle,
          borderRadius: BorderRadius.circular(AppRadii.md),
        ),
        child: Row(
          children: <Widget>[
            Icon(
              Icons.check_circle_outline_rounded,
              size: 16,
              color: palette.textTertiary,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                s.shareSyncSubtasksEmpty,
                style: TextStyle(fontSize: 11.4, color: palette.textSecondary),
              ),
            ),
          ],
        ),
      );
    }
    return Column(
      key: ValueKey<String>('share-sync-subtasks-$subscriptionId'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Icon(Icons.account_tree_outlined, size: 16, color: palette.primary),
            const SizedBox(width: 6),
            Text(
              s.shareSyncSubtasksTitle(subtasks.length),
              key: ValueKey<String>(
                'share-sync-subtasks-title-$subscriptionId',
              ),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: palette.textPrimary,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        for (int i = 0; i < subtasks.length; i++) ...<Widget>[
          _SubtaskCard(subtask: subtasks[i]),
          if (i != subtasks.length - 1) const SizedBox(height: 6),
        ],
      ],
    );
  }
}

String _formatEta(int seconds) {
  if (seconds < 60) return '$seconds 秒';
  final int mins = seconds ~/ 60;
  final int secs = seconds % 60;
  if (mins < 60) return secs == 0 ? '$mins 分钟' : '$mins 分 $secs 秒';
  final int hours = mins ~/ 60;
  final int remMins = mins % 60;
  return remMins == 0 ? '$hours 小时' : '$hours 小时 $remMins 分';
}

class _SubtaskCard extends StatelessWidget {
  const _SubtaskCard({required this.subtask});

  final ShareSyncSubtask subtask;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final String kindRaw = subtask.kind.trim().toLowerCase();
    final String kindLabel = switch (kindRaw) {
      'transfer' => s.shareSyncSubtaskKindTransfer,
      'download' => s.shareSyncSubtaskKindDownload,
      _ => s.shareSyncSubtaskKindUnknown(subtask.kind),
    };
    final String statusLabel = switch (subtask.status.trim().toLowerCase()) {
      'pending' => s.shareSyncSubtaskStatusPending,
      'queued' => s.shareSyncSubtaskStatusQueued,
      'running' => s.shareSyncSubtaskStatusRunning,
      'transferring' => s.shareSyncSubtaskStatusTransferring,
      'downloading' => s.shareSyncSubtaskStatusDownloading,
      'completed' => s.shareSyncSubtaskStatusCompleted,
      'failed' => s.shareSyncSubtaskStatusFailed,
      'cancelled' => s.shareSyncSubtaskStatusCancelled,
      'paused' => s.shareSyncSubtaskStatusPaused,
      _ => s.shareSyncSubtaskStatusUnknown(subtask.status),
    };
    final String progressText = kindRaw == 'download'
        ? s.shareSyncSubtaskBytes(
            AppFormatters.bytes(subtask.downloaded),
            AppFormatters.bytes(subtask.total),
          )
        : s.shareSyncSubtaskCount(subtask.downloaded, subtask.total);
    return Container(
      key: ValueKey<String>('share-sync-subtask-${subtask.taskId}'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: palette.surfaceSubtle.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: palette.border.withValues(alpha: 0.75)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Text(
                  subtask.name.trim().isEmpty ? subtask.taskId : subtask.name,
                  key: ValueKey<String>(
                    'share-sync-subtask-name-${subtask.taskId}',
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: palette.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              _TinyBadge(
                text: kindLabel,
                color: palette.primary,
                textKey: 'share-sync-subtask-kind-${subtask.taskId}',
              ),
              const SizedBox(width: 5),
              _TinyBadge(
                text: statusLabel,
                color: palette.warning,
                textKey: 'share-sync-subtask-status-${subtask.taskId}',
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: subtask.fraction,
              minHeight: 5,
              backgroundColor: palette.border.withValues(alpha: 0.45),
            ),
          ),
          const SizedBox(height: 5),
          Row(
            children: <Widget>[
              Text(
                AppFormatters.percent(subtask.fraction),
                key: ValueKey<String>(
                  'share-sync-subtask-percent-${subtask.taskId}',
                ),
                style: TextStyle(
                  fontSize: 10.9,
                  fontWeight: FontWeight.w700,
                  color: palette.textPrimary,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  progressText,
                  key: ValueKey<String>(
                    'share-sync-subtask-progress-${subtask.taskId}',
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.7,
                    color: palette.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 12,
            runSpacing: 2,
            children: <Widget>[
              Text(
                s.shareSyncSubtaskSpeed(
                  AppFormatters.speed(subtask.speed.toDouble()),
                ),
                key: ValueKey<String>(
                  'share-sync-subtask-speed-${subtask.taskId}',
                ),
                style: TextStyle(fontSize: 10.5, color: palette.textTertiary),
              ),
              if (subtask.etaSeconds != null)
                Text(
                  s.shareSyncSubtaskEta(_formatEta(subtask.etaSeconds!)),
                  key: ValueKey<String>(
                    'share-sync-subtask-eta-${subtask.taskId}',
                  ),
                  style: TextStyle(fontSize: 10.5, color: palette.textTertiary),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
