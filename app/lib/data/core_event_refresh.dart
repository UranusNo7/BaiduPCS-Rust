import 'dart:async';

import 'package:flutter/foundation.dart';

import 'core_events.dart';

/// Fixed coalescing window for high-frequency `backup` / `share_sync` events.
const Duration kCoreEventLiveRefreshWindow = Duration(milliseconds: 450);

/// Coalesces shared Core events into silent snapshot refreshes.
///
/// Behaviour:
/// * Only events whose [normalizedCategory] is in [categories] are accepted;
///   heartbeats and unrelated families are ignored.
/// * A transport `core/lagged` or `core/resync` event bypasses the window and
///   requests an immediate refresh (the original event is passed through in
///   the batch so callers can refresh everything they have loaded).
/// * The first accepted event opens one fixed [window]. Every event arriving
///   inside that window is merged into a single refresh; later events do not
///   extend the window.
/// * If events arrive while a refresh is in flight they are collected and at
///   most one follow-up refresh is started after the current one completes.
/// * [reset] cancels pending windows/queues and invalidates an in-flight
///   callback's follow-up (used on account changes); [dispose] additionally
///   makes every later event a no-op (page leave/provider disposal).
///
/// The batcher never throws from [onRefresh]: silent failures are swallowed
/// so the callers' existing snapshots stay intact.
class CoreEventRefreshBatcher {
  CoreEventRefreshBatcher({
    required this.categories,
    required this.onRefresh,
    this.window = kCoreEventLiveRefreshWindow,
  });

  final Set<String> categories;
  final Future<void> Function(List<CoreEvent> events) onRefresh;
  final Duration window;

  final List<CoreEvent> _windowEvents = <CoreEvent>[];
  final List<CoreEvent> _queuedDuringFlight = <CoreEvent>[];
  Timer? _timer;
  bool _inFlight = false;
  bool _disposed = false;
  int _generation = 0;

  @visibleForTesting
  bool get hasPendingWindow => _timer != null || _windowEvents.isNotEmpty;

  @visibleForTesting
  bool get isInFlight => _inFlight;

  @visibleForTesting
  int get generation => _generation;

  /// Feeds one event from the shared [CoreEventsFeed.events] broadcast stream.
  void add(CoreEvent event) {
    if (_disposed) return;
    final bool immediate = event.isLagged || event.isResync;
    if (!immediate &&
        (event.isHeartbeat || !categories.contains(event.normalizedCategory))) {
      return;
    }
    if (immediate) {
      if (_inFlight) {
        _queuedDuringFlight.add(event);
        return;
      }
      _timer?.cancel();
      _timer = null;
      final List<CoreEvent> batch = <CoreEvent>[..._windowEvents, event];
      _windowEvents.clear();
      _start(batch);
      return;
    }
    if (_inFlight) {
      _queuedDuringFlight.add(event);
      return;
    }
    _windowEvents.add(event);
    _timer ??= Timer(window, _onWindow);
  }

  void _onWindow() {
    _timer = null;
    if (_disposed || _inFlight || _windowEvents.isEmpty) return;
    final List<CoreEvent> batch = List<CoreEvent>.of(_windowEvents);
    _windowEvents.clear();
    _start(batch);
  }

  void _start(List<CoreEvent> batch) {
    if (_disposed) return;
    _inFlight = true;
    final int runGeneration = _generation;
    unawaited(_run(runGeneration, batch));
  }

  Future<void> _run(int runGeneration, List<CoreEvent> batch) async {
    try {
      await onRefresh(List<CoreEvent>.unmodifiable(batch));
    } catch (_) {
      // Silent refresh failures never surface as page errors.
    }
    if (_disposed || runGeneration != _generation) return;
    _inFlight = false;
    if (_queuedDuringFlight.isEmpty) return;
    final List<CoreEvent> next = List<CoreEvent>.of(_queuedDuringFlight);
    _queuedDuringFlight.clear();
    _start(next);
  }

  /// Drops pending window events and any follow-up, invalidating callbacks of
  /// the previous account/session. Still usable for later events.
  void reset() {
    _generation++;
    _timer?.cancel();
    _timer = null;
    _windowEvents.clear();
    _queuedDuringFlight.clear();
    _inFlight = false;
  }

  /// Successful full manual refresh already fetched all loaded data, so pending
  /// window events (and queued follow-ups from events delivered before the
  /// manual snapshots) do not need a redundant silent refresh. An in-flight
  /// callback is left to finish (controllers reject its stale sequence); new
  /// events arriving afterwards are still coalesced normally.
  void acknowledgeManualRefresh() {
    if (_disposed) return;
    _timer?.cancel();
    _timer = null;
    _windowEvents.clear();
    _queuedDuringFlight.clear();
  }

  /// Cancels timers/queues and permanently ignores later events.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    _timer?.cancel();
    _timer = null;
    _windowEvents.clear();
    _queuedDuringFlight.clear();
    _inFlight = false;
  }
}
