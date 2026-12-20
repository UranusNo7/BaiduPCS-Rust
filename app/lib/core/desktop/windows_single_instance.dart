import 'dart:async';

import 'package:flutter/services.dart' show MissingPluginException;
import 'package:windows_single_instance/windows_single_instance.dart';

/// Outcome of the single-instance handshake.
enum SingleInstanceOutcome {
  /// This process owns the instance and should continue starting up.
  primary,

  /// Another instance is already running; it was asked to show its window
  /// (when reachable) and this process must exit before creating any tray or
  /// window state of its own.
  secondary,
}

/// Injectable single-instance boundary so startup logic can be reasoned about
/// without launching native instances.
abstract interface class SingleInstanceGate {
  Future<SingleInstanceOutcome> acquire({
    List<String> arguments = const <String>[],
    required void Function(List<String> arguments) onActivated,
  });
}

class _SecondaryInstanceSignal implements Exception {
  const _SecondaryInstanceSignal();
}

/// Named-mutex + named-pipe single instance implemented by
/// `windows_single_instance` (mature native plugin, v1.2.0).
///
/// The first process creates a per-user-session named mutex and a reader
/// isolate on a named pipe. Later launches write their arguments to that pipe,
/// the primary's [onActivated] callback fires (showing/focusing its window),
/// and the new process leaves through [_SecondaryInstanceSignal] without
/// running `runApp` or touching the tray. The mutex is owned by the process and
/// released by Windows when it exits, so no stale lock file can be left behind.
///
/// `windows_single_instance` normally calls `exit(0)` for the second process;
/// we pass [exitFunction] that throws instead, so `main()` can simply return
/// (clean shutdown, exit code 0).
class WindowsSingleInstanceGate implements SingleInstanceGate {
  WindowsSingleInstanceGate({
    this.identifier = 'BaiduPCS-Rust-Desktop',
    this.maxAttempts = 6,
    this.retryDelay = const Duration(milliseconds: 120),
    this.bringWindowToFront = true,
  });

  /// Unique name used for the mutex and pipe (lowercase letters, digits,
  /// underscores and hyphens recommended by the plugin).
  final String identifier;
  final int maxAttempts;
  final Duration retryDelay;

  /// Also let the native plugin raise/restore the primary window. The Dart
  /// callback additionally runs `windowManager.show()/focus()` so hidden
  /// windows come back reliably.
  final bool bringWindowToFront;

  @override
  Future<SingleInstanceOutcome> acquire({
    List<String> arguments = const <String>[],
    required void Function(List<String> arguments) onActivated,
  }) async {
    for (int attempt = 0; attempt < maxAttempts; attempt++) {
      try {
        await WindowsSingleInstance.ensureSingleInstance(
          arguments,
          identifier,
          onSecondWindow: onActivated,
          bringWindowToFront: bringWindowToFront,
          exitFunction: () async => throw const _SecondaryInstanceSignal(),
        );
        return SingleInstanceOutcome.primary;
      } on _SecondaryInstanceSignal {
        return SingleInstanceOutcome.secondary;
      } on MissingPluginException {
        // Plugin missing (unsupported build/host): never block startup.
        return SingleInstanceOutcome.primary;
      } catch (_) {
        // Either the primary holds the mutex but its named pipe is not ready
        // yet (short startup race), or it is shutting down. Retry briefly; if
        // the pipe stays unreachable, do not open a duplicate window/tray.
        if (attempt + 1 >= maxAttempts) return SingleInstanceOutcome.secondary;
        await Future<void>.delayed(retryDelay);
      }
    }
    return SingleInstanceOutcome.secondary;
  }
}
