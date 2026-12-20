import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/providers.dart' show demoDataEnabledProvider;
import '../settings/preferences_controller.dart';
import 'desktop_providers.dart';
import 'global_hotkey.dart';

/// Real Windows runner global-hotkey platform for this process.
///
/// Defaults to `null` so Android/web, widget tests and demo/offline fallback
/// never touch the native `baidupcs/global_hotkey` channel. `main()` overrides
/// it with [MethodChannelGlobalHotkeyPlatform] only for a real Windows desktop
/// shell backed by the real Core. Constructing the real platform installs the
/// Dart callback handler but does not call `RegisterHotKey`.
final globalHotkeyPlatformProvider = Provider<GlobalHotkeyPlatform?>(
  (Ref ref) => null,
);

/// App-level global hotkey controller, alive for the entire ProviderScope
/// (including the login page and after logout), not scoped to the
/// authenticated shell.
///
/// * `null` unless both a platform and a [DesktopShellController] exist, or
///   while demo/offline fallback is active.
/// * Reads the persisted opt-in preference (`desktopGlobalShortcutEnabled`,
///   default false) once at creation and calls [GlobalHotkeyController.initialize]:
///   only `true` triggers a startup `register()`. A startup failure stays
///   retryable and keeps the preference untouched.
/// * Registers its shutdown callback with [DesktopShellController] so the tray
///   Quit/Alt+F4 exit path unregisters the OS hotkey and removes the channel
///   callback before destroying the window. Provider disposal performs the
///   same idempotent cleanup (tests / container teardown).
final globalHotkeyControllerProvider = Provider<GlobalHotkeyController?>((
  Ref ref,
) {
  final GlobalHotkeyPlatform? platform = ref.watch(
    globalHotkeyPlatformProvider,
  );
  final shell = ref.read(desktopShellControllerProvider);
  if (platform == null || shell == null) return null;
  // Defensive: a fake platform injected while demo data is active must never
  // trigger native registration.
  if (ref.watch(demoDataEnabledProvider)) return null;

  final bool preferred = ref.read(desktopGlobalShortcutEnabledProvider);
  final GlobalHotkeyController controller = GlobalHotkeyController(
    platform: platform,
    windowToggler: shell.toggleMainWindowFromHotkey,
    preferencePersister: (bool enabled) => ref
        .read(preferencesControllerProvider.notifier)
        .setDesktopGlobalShortcutEnabled(enabled),
    initialPreferenceEnabled: preferred,
    onLog: (String message) => debugPrint('[global_hotkey] $message'),
  );
  final Future<void> Function() cleanup = controller.dispose;
  shell.attachGlobalHotkeyCleanup(cleanup);
  ref.onDispose(() {
    shell.detachGlobalHotkeyCleanup(cleanup);
    unawaited(controller.dispose());
  });
  // Unawaited by design: registering is asynchronous and must never block the
  // first frame or app startup. initialize() only calls register() when the
  // persisted preference is true; failures are captured in controller status.
  unawaited(controller.initialize());
  return controller;
});
