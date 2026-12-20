import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Normalised Core business event from the shared event bus.
///
/// Mirrors `CoreEventDto` after the FFI source has filtered transport-only
/// signals. `payloadJson` stays the raw `TaskEvent` JSON for now (a later
/// iteration may replace it with strongly typed payloads).
@immutable
class CoreEvent {
  const CoreEvent({
    required this.seq,
    required this.category,
    required this.eventType,
    required this.taskId,
    required this.isActive,
    required this.payloadJson,
  });

  /// Monotonic event sequence, safely clamped to a Dart signed 64-bit int.
  /// `0` is used by synthetic events (lagged / resync).
  final int seq;

  /// Event family: download / folder / upload / scan / transfer / account /
  /// backup / cloud_dl / share_sync, or `core` for transport-level signals.
  final String category;

  /// Event name, e.g. progress / completed / paused / deleted / heartbeat.
  final String eventType;
  final String taskId;

  /// Whether this belongs to a high-frequency active-task event.
  final bool isActive;
  final String payloadJson;

  String get normalizedCategory => category.trim().toLowerCase();
  String get normalizedEventType => eventType.trim().toLowerCase();

  /// Transport heartbeat (every ~2s). Must never reach UI consumers.
  bool get isHeartbeat =>
      normalizedCategory == 'core' && normalizedEventType == 'heartbeat';

  /// Buffer-overflow notice from Core; consumers must re-fetch snapshots.
  bool get isLagged =>
      normalizedCategory == 'core' && normalizedEventType == 'lagged';

  /// Synthetic event emitted by [CoreEventsFeed] after a successful reconnect
  /// so listeners refresh snapshots. Never produced by the Rust bridge.
  bool get isResync =>
      normalizedCategory == 'core' && normalizedEventType == 'resync';

  /// Number of skipped events carried by a `lagged` payload (`{"skipped": n}`).
  /// Returns 0 for other events or malformed / negative payloads.
  int get skipped {
    if (!isLagged) return 0;
    final String raw = payloadJson.trim();
    if (raw.isEmpty) return 0;
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is! Map) return 0;
      final Object? value = decoded['skipped'];
      if (value is int) return value < 0 ? 0 : value;
      if (value is num) {
        if (!value.isFinite || value <= 0) return 0;
        return value > 0x7fffffffffffffff ? 0x7fffffffffffffff : value.toInt();
      }
      if (value is String) {
        final int? parsed = int.tryParse(value.trim());
        if (parsed == null || parsed < 0) return 0;
        return parsed;
      }
    } catch (_) {
      // Malformed payloads are treated as "no count available", never thrown.
    }
    return 0;
  }

  @override
  String toString() =>
      'CoreEvent(seq: $seq, $category/$eventType, task: $taskId, active: $isActive)';
}

/// Injectable source of normalised [CoreEvent]s.
///
/// The real implementation wraps the generated `subscribeCoreEvents()` stream
/// and filters heartbeat signals; tests use `FakeCoreEventsSource`.
abstract interface class CoreEventsSource {
  /// Opens a fresh subscription to the event stream. Each call represents one
  /// upstream connection; cancelling the returned subscription cancels it.
  Stream<CoreEvent> watch();
}

enum CoreEventsConnectionState {
  /// No real event source is configured (fake / demo mode).
  disabled,
  connecting,
  connected,
  reconnecting,
  disposed,
}

@immutable
class CoreEventsFeedStatus {
  const CoreEventsFeedStatus({
    required this.state,
    this.lastError,
    this.reconnectAttempts = 0,
  });

  final CoreEventsConnectionState state;
  final Object? lastError;
  final int reconnectAttempts;

  bool get isConnected => state == CoreEventsConnectionState.connected;

  @override
  String toString() =>
      'CoreEventsFeedStatus($state, attempts: $reconnectAttempts, error: $lastError)';
}

/// Single-upstream event feed shared by all event consumers.
///
/// * Forwards normalised events to a broadcast stream.
/// * Drops heartbeats defensively (the FFI source already filters them).
/// * On upstream error / normal completion records the failure in [status],
///   cancels the old subscription, and retries after [reconnectDelay]. A
///   successful reconnect emits a synthetic [CoreEvent.isResync] event so
///   listeners re-fetch their snapshots.
/// * [dispose] is synchronous: it cancels timers and fires-and-forgets the
///   upstream cancellation (the FFI heartbeat makes cancellation take up to
///   ~2 seconds; teardown must not block on it).
class CoreEventsFeed {
  CoreEventsFeed({
    required CoreEventsSource? source,
    this.reconnectDelay = const Duration(seconds: 2),
  }) : _source = source {
    if (source == null) {
      _status.value = const CoreEventsFeedStatus(
        state: CoreEventsConnectionState.disabled,
      );
    } else {
      _connect(isReconnect: false);
    }
  }

  final CoreEventsSource? _source;
  final Duration reconnectDelay;
  final StreamController<CoreEvent> _controller =
      StreamController<CoreEvent>.broadcast();
  final ValueNotifier<CoreEventsFeedStatus> _status =
      ValueNotifier<CoreEventsFeedStatus>(
        const CoreEventsFeedStatus(state: CoreEventsConnectionState.connecting),
      );

  StreamSubscription<CoreEvent>? _subscription;
  Timer? _reconnectTimer;
  bool _disposed = false;
  int _generation = 0;
  int _reconnectAttempts = 0;
  Object? _lastError;

  /// Application-facing event stream (heartbeats are never forwarded).
  Stream<CoreEvent> get events => _controller.stream;

  CoreEventsFeedStatus get currentStatus => _status.value;
  ValueListenable<CoreEventsFeedStatus> get status => _status;
  Object? get lastError => _lastError;
  bool get isDisposed => _disposed;

  void _setStatus(CoreEventsConnectionState state, {bool clearError = false}) {
    if (_disposed && state != CoreEventsConnectionState.disposed) return;
    if (clearError) _lastError = null;
    _status.value = CoreEventsFeedStatus(
      state: state,
      lastError: _lastError,
      reconnectAttempts: _reconnectAttempts,
    );
  }

  void _connect({required bool isReconnect}) {
    if (_disposed) return;
    final CoreEventsSource? source = _source;
    if (source == null) return;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    final int generation = ++_generation;
    _setStatus(
      isReconnect
          ? CoreEventsConnectionState.reconnecting
          : CoreEventsConnectionState.connecting,
    );
    try {
      final StreamSubscription<CoreEvent> subscription = source.watch().listen(
        (CoreEvent event) {
          if (_disposed || generation != _generation) return;
          if (event.isHeartbeat) return;
          if (!_controller.isClosed) _controller.add(event);
        },
        onError: (Object error, StackTrace stackTrace) {
          if (_disposed || generation != _generation) return;
          _handleDisconnect(error);
        },
        onDone: () {
          if (_disposed || generation != _generation) return;
          _handleDisconnect(
            _lastError ?? StateError('Core event source closed'),
          );
        },
        cancelOnError: true,
      );
      _subscription = subscription;
      _setStatus(CoreEventsConnectionState.connected, clearError: true);
      if (isReconnect && !_controller.isClosed) {
        _controller.add(
          const CoreEvent(
            seq: 0,
            category: 'core',
            eventType: 'resync',
            taskId: '',
            isActive: false,
            payloadJson: '{}',
          ),
        );
      }
    } catch (error) {
      _handleDisconnect(error);
    }
  }

  void _handleDisconnect(Object? error) {
    if (_disposed) return;
    _generation++;
    _cancelQuietly(_subscription);
    _subscription = null;
    _lastError = error;
    _reconnectAttempts++;
    _setStatus(CoreEventsConnectionState.reconnecting);
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(reconnectDelay, () {
      _reconnectTimer = null;
      if (_disposed) return;
      _connect(isReconnect: true);
    });
  }

  /// Manual retry hook: cancels the pending timer / current subscription and
  /// reconnects immediately (a reconnect still emits a resync on success).
  void reconnectNow() {
    if (_disposed || _source == null) return;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _generation++;
    _cancelQuietly(_subscription);
    _subscription = null;
    _reconnectAttempts++;
    _connect(isReconnect: true);
  }

  void _cancelQuietly(StreamSubscription<CoreEvent>? subscription) {
    if (subscription == null) return;
    unawaited(subscription.cancel().then<void>((_) {}, onError: (Object _) {}));
  }

  /// Stops timers and the upstream subscription without awaiting cancellation.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _cancelQuietly(_subscription);
    _subscription = null;
    if (!_controller.isClosed) unawaited(_controller.close());
    _status.value = CoreEventsFeedStatus(
      state: CoreEventsConnectionState.disposed,
      lastError: _lastError,
      reconnectAttempts: _reconnectAttempts,
    );
  }
}

/// Optional real event source. Defaults to `null` (disabled) so widget tests
/// and fake/demo mode never touch the native bridge; `main.dart` overrides it
/// with `FfiCoreEventsSource` only when the real Core is available.
final coreEventsSourceProvider = Provider<CoreEventsSource?>((Ref ref) => null);

/// Delay between automatic event-stream reconnect attempts.
final coreEventsReconnectDelayProvider = Provider<Duration>(
  (Ref ref) => const Duration(seconds: 2),
);

/// Shared event feed that lives exactly as long as some consumer (the active
/// transfer controllers) listens. Disposed with the first/last controller or
/// the enclosing ProviderContainer.
final coreEventsFeedProvider = Provider.autoDispose<CoreEventsFeed>((Ref ref) {
  final CoreEventsSource? source = ref.watch(coreEventsSourceProvider);
  final Duration reconnectDelay = ref.watch(coreEventsReconnectDelayProvider);
  final CoreEventsFeed feed = CoreEventsFeed(
    source: source,
    reconnectDelay: reconnectDelay,
  );
  ref.onDispose(feed.dispose);
  return feed;
});
