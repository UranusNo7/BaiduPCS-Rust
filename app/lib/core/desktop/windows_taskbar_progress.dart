import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import 'taskbar_progress.dart';

/// Real Windows taskbar-progress service.
///
/// Uses a tiny method channel implemented by this app's Windows runner
/// (`windows/runner/taskbar_progress.cpp`) because `window_manager` 0.5.2's
/// native `SetProgressBar` has a bug: for determinate values (`0..1`) its
/// Windows implementation sets `TBPF_INDETERMINATE` instead of `TBPF_NORMAL`,
/// so a fraction would render as an endless marquee instead of a progress
/// fill. The runner channel applies `TBPF_NOPROGRESS` / `TBPF_NORMAL` /
/// `TBPF_INDETERMINATE` correctly and re-applies the last value when Explorer
/// recreates the taskbar button.
///
/// When the runner channel is unavailable (missing plugin/older runner) the
/// service falls back to `windowManager.setProgressBar` so hidden/indeterminate
/// states still work and no startup or teardown breaks. Failures propagate to
/// [TaskbarProgressController], which swallows and logs them without spam.
class WindowsTaskbarProgressService implements TaskbarProgressService {
  WindowsTaskbarProgressService({
    MethodChannel nativeChannel = defaultChannel,
    Future<void> Function(double progress)? fallback,
  }) : _channel = nativeChannel,
       _fallback = fallback ?? windowManager.setProgressBar;

  static const MethodChannel defaultChannel = MethodChannel(
    'baidupcs/taskbar_progress',
  );

  final MethodChannel _channel;
  final Future<void> Function(double progress) _fallback;
  bool _nativeChannelMissing = false;

  /// Whether the runner channel is considered present.
  bool get nativeChannelAvailable => !_nativeChannelMissing;

  @override
  Future<void> setProgress(TaskbarProgress progress) async {
    if (!_nativeChannelMissing) {
      try {
        final bool? applied = await _channel.invokeMethod<bool>(
          'setProgress',
          progress.value,
        );
        if (applied ?? false) return;
        // Native call reached the runner but the COM call failed (e.g. a
        // transient taskbar state): keep the channel for next time and try the
        // window_manager fallback for this update.
      } on MissingPluginException {
        _nativeChannelMissing = true;
      } on PlatformException {
        // Malformed/unavailable channel handler: fall back for this update.
      }
    }
    await _fallback(progress.value);
  }
}
