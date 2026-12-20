import 'package:baidupcs_app/core/desktop/taskbar_progress.dart';
import 'package:baidupcs_app/core/desktop/windows_taskbar_progress.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// Windows desktop smoke for the runner-owned taskbar progress channel
/// (`windows/runner/taskbar_progress.cpp`). Launch separately on Windows:
///
///   cd app
///   flutter test integration_test/taskbar_progress_smoke_test.dart -d windows
///
/// Not part of `flutter test`. The native side returns the HRESULT result of
/// the ITaskbarList3 calls, so `true` proves COM accepted the clear (hidden),
/// determinate (normal) and indeterminate states for the real app window.
/// The visual fill itself still needs a human look at the taskbar button while
/// a real transfer is running (see README manual steps).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'runner taskbar_progress channel applies clear/normal/indeterminate',
    (tester) async {
      const MethodChannel channel = MethodChannel('baidupcs/taskbar_progress');

      expect(await channel.invokeMethod<bool>('setProgress', 0.42), isTrue);
      expect(await channel.invokeMethod<bool>('setProgress', 2.0), isTrue);
      expect(await channel.invokeMethod<bool>('setProgress', -1.0), isTrue);
      // Value semantics: <0 clears, 0..1 is determinate, >1 is indeterminate.
      expect(await channel.invokeMethod<bool>('setProgress', 0.0), isTrue);
      expect(await channel.invokeMethod<bool>('setProgress', 1.0), isTrue);

      // The production service uses the runner channel (no window_manager
      // fallback) when the channel is present.
      final WindowsTaskbarProgressService service =
          WindowsTaskbarProgressService(
            fallback: (double value) async {
              fail(
                'window_manager fallback must not be used when the runner '
                'channel is available (value=$value)',
              );
            },
          );
      await service.setProgress(TaskbarProgress.normal(0.5));
      expect(service.nativeChannelAvailable, isTrue);
      await service.setProgress(const TaskbarProgress.indeterminate());
      await service.setProgress(const TaskbarProgress.hidden());
    },
  );
}
