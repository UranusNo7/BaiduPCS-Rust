import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models.dart';
import '../../data/providers.dart' show demoDataEnabledProvider;
import '../../features/transfers/transfer_jobs_controller.dart';
import '../../features/transfers/transfers_controller.dart';
import 'taskbar_progress.dart';

/// Taskbar-progress controller for the current process.
///
/// Defaults to `null` (Android, web and the widget-test environment) so no
/// native taskbar work happens unless a real Windows desktop launch wired a
/// [TaskbarProgressController] (or a test injects a fake-backed one).
final taskbarProgressControllerProvider = Provider<TaskbarProgressController?>(
  (Ref ref) => null,
);

/// Current aggregate taskbar progress derived from the same lists the shell
/// shows. Kept alive only while listened to (normally by
/// [TaskbarProgressBridge] inside the authenticated shell).
///
/// * Demo/Core-unavailable fallback (`demoDataEnabledProvider == true`) never
///   displays progress: it resolves to hidden and does not subscribe to the
///   fake task lists.
/// * Loading/error states without a value count as empty lists; a later error
///   after data was received keeps the last `AsyncValue.value` (Riverpod
///   preserves it), so progress does not flicker while data is stale.
/// * Logout / auth-gate unmount disposes the listener chain; the bridge clears
///   the taskbar overlay.
final taskbarProgressProvider = Provider.autoDispose<TaskbarProgress>((
  Ref ref,
) {
  if (ref.watch(demoDataEnabledProvider)) {
    return const TaskbarProgress.hidden();
  }
  final List<TransferTask> downloads =
      ref.watch(transferListProvider(TransferKind.download)).value ??
      const <TransferTask>[];
  final List<TransferTask> uploads =
      ref.watch(transferListProvider(TransferKind.upload)).value ??
      const <TransferTask>[];
  final List<TransferJob> jobs =
      ref.watch(transferJobsProvider).value ?? const <TransferJob>[];
  return computeTaskbarProgress(downloads, uploads, transferJobs: jobs);
});

/// Invisible widget mounted by [AppShell] that publishes the aggregate
/// [taskbarProgressProvider] value to the taskbar and clears it when the shell
/// unmounts (logout, account gate, app teardown).
///
/// The taskbar overlay keeps updating while the window is hidden to the tray
/// because the shell stays mounted; only app exit/quit clears it (also enforced
/// by `DesktopShellController.exitApplication`).
class TaskbarProgressBridge extends ConsumerStatefulWidget {
  const TaskbarProgressBridge({super.key});

  @override
  ConsumerState<TaskbarProgressBridge> createState() =>
      _TaskbarProgressBridgeState();
}

class _TaskbarProgressBridgeState extends ConsumerState<TaskbarProgressBridge> {
  TaskbarProgressController? _controller;

  @override
  void dispose() {
    // Clear on unmount: logout returns to the login gate, removing the shell.
    // The controller stays reusable if the shell is mounted again later.
    final TaskbarProgressController? controller = _controller;
    if (controller != null) unawaited(controller.clear());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final TaskbarProgressController? controller = ref.watch(
      taskbarProgressControllerProvider,
    );
    _controller = controller;
    if (controller == null) return const SizedBox.shrink();

    ref.listen<TaskbarProgress>(taskbarProgressProvider, (
      TaskbarProgress? previous,
      TaskbarProgress next,
    ) {
      unawaited(controller.update(next));
    });
    // Publish the current aggregate for this build (including the first one).
    // The controller de-duplicates and serialises, so repeated builds and
    // unchanged lists never re-invoke the platform.
    unawaited(controller.update(ref.read(taskbarProgressProvider)));
    return const SizedBox.shrink();
  }
}
