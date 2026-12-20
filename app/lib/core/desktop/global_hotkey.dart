import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Fixed system-wide hotkey registered by the Windows runner and documented
/// in the Settings row + README. Not user-configurable.
const String kGlobalHotkeyLabel = 'Ctrl+Alt+Shift+B';

/// Method channel owned by `windows/runner/global_hotkey.cpp`.
const String kGlobalHotkeyChannelName = 'baidupcs/global_hotkey';

/// Error reported by a [GlobalHotkeyPlatform] implementation when the OS (or
/// the channel) rejects a registration/unregistration.
@immutable
class GlobalHotkeyException implements Exception {
  const GlobalHotkeyException({
    required this.code,
    required this.message,
    this.windowsErrorCode,
  });

  /// Stable machine code, e.g. `windows_error_1409`, `unsupported`,
  /// `missing_plugin`, `platform_error` or a channel `PlatformException.code`.
  final String code;

  /// System / exception text (the Win32 `FormatMessage` text for native
  /// failures, or a short English description for unsupported conditions).
  final String message;

  /// Win32 `GetLastError()` value when the runner returned a structured
  /// failure map (for example 1409 = hotkey already registered).
  final int? windowsErrorCode;

  bool get isUnsupported => code == 'unsupported';
  bool get isMissingPlugin => code == 'missing_plugin';

  @override
  String toString() => windowsErrorCode == null
      ? 'GlobalHotkeyException($code): $message'
      : 'GlobalHotkeyException($code, win32=$windowsErrorCode): $message';
}

/// User/status-facing immutable snapshot of a registration failure.
@immutable
class GlobalHotkeyFailure {
  const GlobalHotkeyFailure({
    required this.code,
    required this.message,
    this.windowsErrorCode,
  });

  factory GlobalHotkeyFailure.fromException(GlobalHotkeyException error) {
    return GlobalHotkeyFailure(
      code: error.code,
      message: error.message,
      windowsErrorCode: error.windowsErrorCode,
    );
  }

  final String code;
  final String message;
  final int? windowsErrorCode;

  bool get isUnsupported => code == 'unsupported';
  bool get isMissingPlugin => code == 'missing_plugin';

  @override
  bool operator ==(Object other) =>
      other is GlobalHotkeyFailure &&
      other.code == code &&
      other.message == message &&
      other.windowsErrorCode == windowsErrorCode;

  @override
  int get hashCode => Object.hash(code, message, windowsErrorCode);

  @override
  String toString() => windowsErrorCode == null
      ? 'GlobalHotkeyFailure($code: $message)'
      : 'GlobalHotkeyFailure($code, win32=$windowsErrorCode: $message)';
}

/// Injectable boundary over the runner-owned Windows global hotkey channel.
///
/// `register` / `unregister` may throw [GlobalHotkeyException]; callers
/// (`GlobalHotkeyController` and the Settings UI) catch every error so a
/// conflicting hotkey or missing channel never crashes the UI.
abstract interface class GlobalHotkeyPlatform {
  /// Native `onHotkey` callbacks. Emits only while this platform is alive.
  Stream<void> get onHotkey;

  /// Registers Ctrl+Alt+Shift+B system-wide. Idempotent: calling it when this
  /// platform already holds the hotkey succeeds again.
  Future<void> register();

  /// Unregisters. Idempotent: calling it without an active registration is a
  /// successful no-op.
  Future<void> unregister();

  /// Removes the native callback handler, closes [onHotkey] and releases
  /// platform resources. Idempotent. Does not itself unregister the hotkey;
  /// the controller calls [unregister] first on shutdown.
  Future<void> dispose();
}

/// Real `MethodChannel` implementation over `baidupcs/global_hotkey`.
///
/// Only the Windows runner owns native `RegisterHotKey`; on other platforms
/// [register] reports `unsupported` without invoking a channel. Even on
/// Windows a missing native channel becomes a `missing_plugin` failure instead
/// of crashing. On exit the runner also destroys its own registration in
/// `FlutterWindow::OnDestroy`, so a hard process termination cannot leak the
/// OS hotkey.
class MethodChannelGlobalHotkeyPlatform implements GlobalHotkeyPlatform {
  MethodChannelGlobalHotkeyPlatform({
    MethodChannel nativeChannel = defaultChannel,
    bool Function()? isWindows,
  }) : _channel = nativeChannel,
       _isWindows = isWindows ?? _defaultIsWindows {
    _channel.setMethodCallHandler(_handleMethodCall);
  }

  static const MethodChannel defaultChannel = MethodChannel(
    kGlobalHotkeyChannelName,
  );

  final MethodChannel _channel;
  final bool Function() _isWindows;
  final StreamController<void> _hotkeyController =
      StreamController<void>.broadcast(sync: true);
  bool _disposed = false;

  static bool _defaultIsWindows() => !kIsWeb && Platform.isWindows;

  @override
  Stream<void> get onHotkey => _hotkeyController.stream;

  Future<Object?> _handleMethodCall(MethodCall call) async {
    if (_disposed) return null;
    if (call.method == 'onHotkey') {
      if (!_hotkeyController.isClosed) _hotkeyController.add(null);
      return null;
    }
    throw MissingPluginException(
      'Unknown global hotkey method: ${call.method}',
    );
  }

  @override
  Future<void> register() async {
    if (_disposed) {
      throw const GlobalHotkeyException(
        code: 'disposed',
        message: 'The global hotkey platform has already been disposed.',
      );
    }
    if (!_isWindows()) {
      throw const GlobalHotkeyException(
        code: 'unsupported',
        message: 'Global shortcuts are only available on Windows desktop.',
      );
    }
    final Map<Object?, Object?>? result;
    try {
      result = await _channel.invokeMapMethod<Object?, Object?>('register');
    } on MissingPluginException {
      throw const GlobalHotkeyException(
        code: 'missing_plugin',
        message:
            'The native global hotkey channel is unavailable. Rebuild or reinstall the Windows app.',
      );
    } on PlatformException catch (error) {
      throw GlobalHotkeyException(
        code: error.code,
        message: error.message ?? error.toString(),
      );
    } catch (error) {
      throw GlobalHotkeyException(
        code: 'platform_error',
        message: error.toString(),
      );
    }
    if (result == null || result['ok'] != true) {
      throw _failureFromResult(result, 'register_failed');
    }
  }

  @override
  Future<void> unregister() async {
    if (_disposed || !_isWindows()) return;
    final Map<Object?, Object?>? result;
    try {
      result = await _channel.invokeMapMethod<Object?, Object?>('unregister');
    } on MissingPluginException {
      // Nothing was registered on a platform without the runner channel.
      return;
    } on PlatformException catch (error) {
      throw GlobalHotkeyException(
        code: error.code,
        message: error.message ?? error.toString(),
      );
    } catch (error) {
      throw GlobalHotkeyException(
        code: 'platform_error',
        message: error.toString(),
      );
    }
    if (result == null) return;
    if (result['ok'] != true) {
      throw _failureFromResult(result, 'unregister_failed');
    }
  }

  GlobalHotkeyException _failureFromResult(
    Map<Object?, Object?>? result,
    String fallbackCode,
  ) {
    final Object? rawCode = result?['errorCode'];
    final int? windowsErrorCode = rawCode is int
        ? rawCode
        : rawCode is num && rawCode.isFinite
        ? rawCode.toInt()
        : rawCode is String
        ? int.tryParse(rawCode.trim())
        : null;
    final Object? rawMessage = result?['error'];
    final String message = rawMessage is String ? rawMessage.trim() : '';
    return GlobalHotkeyException(
      code: windowsErrorCode != null
          ? 'windows_error_$windowsErrorCode'
          : fallbackCode,
      message: message.isEmpty
          ? 'The global hotkey operation failed.'
          : message,
      windowsErrorCode: windowsErrorCode,
    );
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _channel.setMethodCallHandler(null);
    if (!_hotkeyController.isClosed) {
      await _hotkeyController.close();
    }
  }
}

/// Immutable render state of [GlobalHotkeyController].
@immutable
class GlobalHotkeyStatus {
  const GlobalHotkeyStatus({
    this.registered = false,
    this.busy = false,
    this.failure,
  });

  /// The OS hotkey is currently held by this app (callbacks are handled).
  final bool registered;

  /// A register/unregister operation is in flight; the switch/retry controls
  /// must be disabled to avoid duplicate native calls.
  final bool busy;

  /// Last registration failure, cleared on the next attempt/disable/success.
  final GlobalHotkeyFailure? failure;

  bool get hasError => failure != null;

  @override
  bool operator ==(Object other) =>
      other is GlobalHotkeyStatus &&
      other.registered == registered &&
      other.busy == busy &&
      other.failure == failure;

  @override
  int get hashCode => Object.hash(registered, busy, failure);

  @override
  String toString() =>
      'GlobalHotkeyStatus(registered: $registered, busy: $busy, failure: $failure)';
}

/// Result of `initialize` / `setEnabled` / `retry`, consumed by the Settings
/// row to present inline errors and save warnings.
@immutable
class GlobalHotkeyOperationResult {
  const GlobalHotkeyOperationResult({
    required this.registered,
    required this.preferenceEnabled,
    this.failure,
    this.saveFailed = false,
    this.ignored = false,
  });

  final bool registered;
  final bool preferenceEnabled;
  final GlobalHotkeyFailure? failure;

  /// Register/unregister succeeded but saving `ui_preferences.json` failed.
  /// The in-memory preference (and live registration) still reflect the new
  /// choice for this session.
  final bool saveFailed;

  /// The call was rejected because the controller is disposed or busy; no
  /// native call or persistence happened.
  final bool ignored;

  bool get succeeded => !ignored && failure == null && !saveFailed;
}

typedef GlobalHotkeyToggleWindow = Future<void> Function();
typedef GlobalHotkeyPersistPreference = Future<void> Function(bool enabled);
typedef GlobalHotkeyLog = void Function(String message);

/// Pure orchestration for the opt-in global hotkey.
///
/// * On startup (`initialize`) registers only when the persisted preference is
///   already true; failures keep the preference true (retryable, switch stays
///   on) and expose the system error through [statusListenable].
/// * Turning the switch on calls `register()` first. Only after success is the
///   preference set to true and persisted. Failure keeps the preference false,
///   records a [GlobalHotkeyFailure] and leaves the switch off (retry or toggle
///   again).
/// * Turning it off calls `unregister()` (a failure is logged, still safe) and
///   persists false.
/// * Native `onHotkey` events toggle the window only while registered and
///   alive; after [dispose] the subscription is cancelled, the native hotkey
///   unregistered, the channel callback removed and later events ignored.
class GlobalHotkeyController {
  GlobalHotkeyController({
    required GlobalHotkeyPlatform platform,
    required GlobalHotkeyToggleWindow windowToggler,
    required GlobalHotkeyPersistPreference preferencePersister,
    bool initialPreferenceEnabled = false,
    GlobalHotkeyLog? onLog,
  }) : _platform = platform,
       _toggleMainWindow = windowToggler,
       _persistPreference = preferencePersister,
       _preferenceEnabled = initialPreferenceEnabled,
       _log = onLog ?? _debugLog {
    _hotkeySubscription = platform.onHotkey.listen(
      _handleHotkey,
      onError: (Object error, StackTrace _) {
        _log('global hotkey event stream error: $error');
      },
    );
  }

  final GlobalHotkeyPlatform _platform;
  final GlobalHotkeyToggleWindow _toggleMainWindow;
  final GlobalHotkeyPersistPreference _persistPreference;
  final GlobalHotkeyLog _log;

  static void _debugLog(String message) =>
      debugPrint('[global_hotkey] $message');

  late final StreamSubscription<void> _hotkeySubscription;
  final ValueNotifier<GlobalHotkeyStatus> _statusNotifier =
      ValueNotifier<GlobalHotkeyStatus>(const GlobalHotkeyStatus());
  GlobalHotkeyStatus _status = const GlobalHotkeyStatus();
  bool _preferenceEnabled;
  bool _initialized = false;
  bool _registered = false;
  bool _cleanupNativeHotkey = false;
  bool _disposed = false;
  Future<void>? _operation;
  Future<void>? _disposeFuture;

  GlobalHotkeyStatus get status => _status;

  /// Listenable render state for the Settings row.
  ValueListenable<GlobalHotkeyStatus> get statusListenable => _statusNotifier;

  /// In-memory preference (mirrors the persisted value except while a save is
  /// failing; see [GlobalHotkeyOperationResult.saveFailed]).
  bool get preferenceEnabled => _preferenceEnabled;

  bool get isRegistered => _registered;
  bool get isDisposed => _disposed;
  bool get isBusy => _status.busy;

  void _setStatus(GlobalHotkeyStatus next) {
    _status = next;
    if (!_disposed) _statusNotifier.value = next;
  }

  GlobalHotkeyOperationResult _snapshot({bool ignored = false}) {
    return GlobalHotkeyOperationResult(
      registered: _registered,
      preferenceEnabled: _preferenceEnabled,
      failure: _status.failure,
      ignored: ignored,
    );
  }

  Future<GlobalHotkeyOperationResult> _track(
    Future<GlobalHotkeyOperationResult> run,
  ) {
    // Keep the latest native operation so dispose() can wait for an in-flight
    // register/unregister before requesting the final unregistration.
    _operation = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  /// Startup entry point. Registers only when the persisted preference is
  /// true; a failed registration is reported via status and never throws.
  Future<GlobalHotkeyOperationResult> initialize() {
    if (_initialized) {
      return Future<GlobalHotkeyOperationResult>.value(
        _snapshot(ignored: true),
      );
    }
    _initialized = true;
    if (_disposed || !_preferenceEnabled) {
      return Future<GlobalHotkeyOperationResult>.value(_snapshot());
    }
    if (_status.busy || _registered || _operation != null) {
      return Future<GlobalHotkeyOperationResult>.value(
        _snapshot(ignored: true),
      );
    }
    return _track(_doEnable());
  }

  /// Applies a user switch change.
  ///
  /// Enabling registers first and only then persists true. Disabling
  /// unregisters (best effort) and persists false. Concurrent calls while busy
  /// are ignored so the native layer is never double-registered.
  Future<GlobalHotkeyOperationResult> setEnabled(bool enabled) {
    if (_disposed || _status.busy) {
      return Future<GlobalHotkeyOperationResult>.value(
        _snapshot(ignored: true),
      );
    }
    if (enabled) {
      if (_registered) {
        if (_status.failure != null) {
          _setStatus(const GlobalHotkeyStatus(registered: true));
        }
        return Future<GlobalHotkeyOperationResult>.value(_snapshot());
      }
      return _track(_doEnable());
    }
    return _track(_doDisable());
  }

  /// Retries a failed registration. If the preference is already true (a
  /// startup failure), success leaves the persisted preference untouched; if
  /// it is false (a failed user enable), success persists true exactly like
  /// [setEnabled].
  Future<GlobalHotkeyOperationResult> retry() {
    if (_disposed || _status.busy) {
      return Future<GlobalHotkeyOperationResult>.value(
        _snapshot(ignored: true),
      );
    }
    if (_registered) {
      if (_status.failure != null) {
        _setStatus(const GlobalHotkeyStatus(registered: true));
      }
      return Future<GlobalHotkeyOperationResult>.value(_snapshot());
    }
    return _track(_doEnable());
  }

  Future<GlobalHotkeyOperationResult> _doEnable() async {
    _setStatus(GlobalHotkeyStatus(registered: _registered, busy: true));
    try {
      await _platform.register();
    } on GlobalHotkeyException catch (error) {
      return _failRegistration(GlobalHotkeyFailure.fromException(error));
    } catch (error) {
      return _failRegistration(
        GlobalHotkeyFailure(code: 'exception', message: error.toString()),
      );
    }
    _registered = true;
    _cleanupNativeHotkey = true;
    if (_disposed) return _snapshot(ignored: true);

    bool saveFailed = false;
    final bool wasPreferred = _preferenceEnabled;
    _preferenceEnabled = true;
    if (!wasPreferred) {
      try {
        await _persistPreference(true);
      } catch (error) {
        saveFailed = true;
        _log('saving global hotkey preference failed: $error');
      }
    }
    if (_disposed) return _snapshot(ignored: true);
    _setStatus(const GlobalHotkeyStatus(registered: true));
    return GlobalHotkeyOperationResult(
      registered: true,
      preferenceEnabled: true,
      saveFailed: saveFailed,
    );
  }

  GlobalHotkeyOperationResult _failRegistration(GlobalHotkeyFailure failure) {
    _registered = false;
    _log('register failed: $failure');
    if (_disposed) return _snapshot(ignored: true);
    _setStatus(GlobalHotkeyStatus(failure: failure));
    return _snapshot();
  }

  Future<GlobalHotkeyOperationResult> _doDisable() async {
    _setStatus(GlobalHotkeyStatus(registered: _registered, busy: true));
    if (_registered || _cleanupNativeHotkey) {
      try {
        await _platform.unregister();
        _cleanupNativeHotkey = false;
      } catch (error) {
        // Keep _cleanupNativeHotkey set so shutdown retries the unregister.
        _log('unregister failed: $error');
      }
    }
    _registered = false;
    if (_disposed) return _snapshot(ignored: true);

    bool saveFailed = false;
    final bool wasPreferred = _preferenceEnabled;
    _preferenceEnabled = false;
    if (wasPreferred) {
      try {
        await _persistPreference(false);
      } catch (error) {
        saveFailed = true;
        _log('saving global hotkey preference failed: $error');
      }
    }
    if (_disposed) return _snapshot(ignored: true);
    _setStatus(const GlobalHotkeyStatus());
    return GlobalHotkeyOperationResult(
      registered: false,
      preferenceEnabled: false,
      saveFailed: saveFailed,
    );
  }

  void _handleHotkey(void _) {
    if (_disposed || !_registered) return;
    unawaited(_toggleFromHotkey());
  }

  Future<void> _toggleFromHotkey() async {
    try {
      await _toggleMainWindow();
    } catch (error) {
      _log('global hotkey toggle failed: $error');
    }
  }

  /// Stops handling callbacks, waits for any in-flight native operation,
  /// unregisters the OS hotkey, removes the channel callback via
  /// [GlobalHotkeyPlatform.dispose] and releases listeners. Idempotent and
  /// safe to call from app exit, ProviderScope disposal or tests.
  Future<void> dispose() {
    final Future<void>? existing = _disposeFuture;
    if (existing != null) return existing;
    final Future<void> future = _dispose();
    _disposeFuture = future;
    return future;
  }

  Future<void> _dispose() async {
    _disposed = true;
    try {
      await _hotkeySubscription.cancel();
    } catch (_) {
      // Subscription cancellation is best-effort.
    }
    final Future<void>? operation = _operation;
    if (operation != null) {
      try {
        await operation;
      } catch (_) {
        // _doEnable/_doDisable already convert all expected errors to state.
      }
    }
    if (_cleanupNativeHotkey) {
      try {
        await _platform.unregister();
        _cleanupNativeHotkey = false;
      } catch (error) {
        _log('unregister on shutdown failed: $error');
      }
    }
    _registered = false;
    // The controller is inert now: keep the readable snapshot at rest without
    // notifying listeners that are being unmounted.
    _status = const GlobalHotkeyStatus();
    try {
      await _platform.dispose();
    } catch (error) {
      _log('global hotkey platform dispose failed: $error');
    }
    _statusNotifier.dispose();
  }
}
