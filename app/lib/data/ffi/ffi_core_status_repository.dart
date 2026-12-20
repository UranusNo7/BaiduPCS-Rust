import 'dart:async';

import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;

import '../models.dart';
import '../repositories.dart';

/// Signature of the generated `initCore` function, injectable for tests.
typedef CoreInitCall = Future<rust.CoreStatusDto> Function({String? homeDir});

/// Real Core status repository backed by the in-process Rust Core over FFI.
///
/// Lifecycle: [reconnect] triggers (or retries) `initCore`; the generated
/// function is idempotent while the Core is alive. The FFI initialization must
/// already have been done by the host (`RustLib.init()` in `main`).
class FfiCoreStatusRepository implements CoreStatusRepository {
  FfiCoreStatusRepository({required this.homeDir, CoreInitCall? init})
    : _init = init ?? rust.initCore {
    // Start booting Core immediately; the UI shows the initializing state
    // until the first snapshot arrives.
    unawaited(reconnect());
  }

  /// A repository that never touches FFI and reports a startup failure.
  FfiCoreStatusRepository.unavailable(String message)
    : homeDir = null,
      _init = null {
    _status = CoreStatus(state: CoreConnectionState.error, message: message);
  }

  /// Absolute data root handed to Rust Core. Null only for `.unavailable`.
  final String? homeDir;
  final CoreInitCall? _init;

  final StreamController<CoreStatus> _controller =
      StreamController<CoreStatus>.broadcast(sync: true);

  CoreStatus _status = CoreStatus.initializing;
  bool _disposed = false;
  bool _inFlight = false;

  @override
  CoreStatus get current => _status;

  @override
  Stream<CoreStatus> watch() => _controller.stream;

  @override
  Future<void> reconnect() async {
    final CoreInitCall? init = _init;
    if (_disposed || init == null || _inFlight) return;
    _inFlight = true;
    _emit(CoreStatus.initializing);
    try {
      final rust.CoreStatusDto snapshot = await init(homeDir: homeDir);
      if (_disposed) return;
      _emit(
        CoreStatus(
          state: CoreConnectionState.connected,
          version: snapshot.version,
          message: snapshot.homeDir,
        ),
      );
    } on rust.BridgeError catch (error) {
      if (_disposed) return;
      _emit(
        CoreStatus(
          state: CoreConnectionState.error,
          message: '${error.message}（${error.code}）',
        ),
      );
    } catch (error) {
      if (_disposed) return;
      _emit(
        CoreStatus(
          state: CoreConnectionState.error,
          message: 'Rust Core 初始化失败：$error',
        ),
      );
    } finally {
      _inFlight = false;
    }
  }

  void _emit(CoreStatus next) {
    _status = next;
    if (!_controller.isClosed) _controller.add(next);
  }

  void dispose() {
    _disposed = true;
    _controller.close();
  }
}
