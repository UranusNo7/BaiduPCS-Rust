import 'dart:async';

import 'core_events.dart';

/// Controllable in-memory [CoreEventsSource] for widget / controller tests.
///
/// `emit*` only reaches current listeners. `isSubscribed`, [watchCalls] and
/// [cancelCalls] make subscription / cancellation assertions deterministic.
class FakeCoreEventsSource implements CoreEventsSource {
  StreamController<CoreEvent>? _controller;
  int _watchCalls = 0;
  int _cancelCalls = 0;
  bool _subscribed = false;
  bool _disposed = false;

  int get watchCalls => _watchCalls;
  int get cancelCalls => _cancelCalls;
  bool get isSubscribed => _subscribed;
  bool get isDisposed => _disposed;

  StreamController<CoreEvent> _createController() {
    return StreamController<CoreEvent>.broadcast(
      onListen: () => _subscribed = true,
      onCancel: () {
        _subscribed = false;
        _cancelCalls++;
      },
    );
  }

  @override
  Stream<CoreEvent> watch() {
    _watchCalls++;
    if (_disposed) return const Stream<CoreEvent>.empty();
    final StreamController<CoreEvent> controller = _controller ??=
        _createController();
    return controller.stream;
  }

  /// Emits [event] to current listeners (dropped when nobody listens).
  void emit(CoreEvent event) {
    final StreamController<CoreEvent>? controller = _controller;
    if (controller != null && !controller.isClosed) {
      controller.add(event);
    }
  }

  /// Emits an upstream error to the current subscription.
  void emitError(Object error, [StackTrace? stackTrace]) {
    final StreamController<CoreEvent>? controller = _controller;
    if (controller != null && !controller.isClosed) {
      controller.addError(error, stackTrace);
    }
  }

  /// Completes the current upstream stream normally (next [watch] opens a
  /// fresh stream) so reconnect-on-done can be exercised.
  void emitDone() {
    final StreamController<CoreEvent>? controller = _controller;
    _controller = null;
    if (controller != null && !controller.isClosed) {
      unawaited(controller.close());
    }
  }

  /// Closes the fake source permanently; later watches yield an empty stream.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    final StreamController<CoreEvent>? controller = _controller;
    _controller = null;
    if (controller != null && !controller.isClosed) {
      unawaited(controller.close());
    }
  }
}
