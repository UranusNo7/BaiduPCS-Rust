import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/settings/preferences_controller.dart';
import '../../data/core_events.dart';
import '../../data/models.dart';
import '../../data/providers.dart' show demoDataEnabledProvider;
import '../../features/transfers/transfer_jobs_controller.dart';
import '../../features/transfers/transfers_controller.dart';
import 'desktop_notifications.dart';
import 'desktop_providers.dart';
import 'desktop_shell_controller.dart';

/// Platform used to deliver desktop notifications.
///
/// Defaults to `null` so widget tests, Android/web, demo mode and a failed
/// desktop/Core start never touch the native notification channel. `main()`
/// overrides it with [WindowsLocalNotificationPlatform] only for a real
/// Windows desktop shell backed by the real Core.
final desktopNotificationPlatformProvider =
    Provider<DesktopNotificationPlatform?>((Ref ref) => null);

/// Optional override for the display-name lookup (used by widget tests). When
/// absent the controller reads the already-loaded task snapshots (see
/// [_resolveFromLoadedSnapshots]) and otherwise falls back to the task id.
final desktopNotificationNameResolverProvider =
    Provider<DesktopNotificationNameResolver?>((Ref ref) => null);

/// Process-wide notification listener, alive only while [DesktopNotificationsBridge]
/// (inside the authenticated [AppShell]) watches it.
///
/// * `null` when no real platform was injected or in demo/Core-unavailable
///   fallback (`demoDataEnabledProvider == true`): no event subscription, no
///   native setup/channel.
/// * Watches [coreEventsFeedProvider] so the shared event feed stays alive for
///   as long as the listener does.
/// * Watches the persisted `desktopNotificationsEnabled` preference; turning
///   the setting off/on rebuilds the controller, immediately cancelling the
///   old subscription and resubscribing with the new enabled flag.
/// * Auto-disposed together with the bridge on logout / auth-gate unmount:
///   `ref.onDispose` calls [DesktopNotificationController.dispose].
final desktopNotificationControllerProvider =
    Provider.autoDispose<DesktopNotificationController?>((Ref ref) {
      final DesktopNotificationPlatform? platform = ref.watch(
        desktopNotificationPlatformProvider,
      );
      if (platform == null) return null;
      // Defensive: even if a test/override injects a platform while the fake
      // data layer is active, demo/offline fallback never starts notifications.
      if (ref.watch(demoDataEnabledProvider)) return null;

      final bool enabled = ref.watch(desktopNotificationsEnabledProvider);
      final CoreEventsFeed feed = ref.watch(coreEventsFeedProvider);
      final DesktopNotificationNameResolver? overrideResolver = ref.watch(
        desktopNotificationNameResolverProvider,
      );
      final DesktopNotificationController controller =
          DesktopNotificationController(
            notificationPlatform: platform,
            events: feed.events,
            startEnabled: enabled,
            resolvedNameResolver:
                overrideResolver ??
                ((CoreEvent event) => _resolveFromLoadedSnapshots(ref, event)),
          );
      // Let a real tray "Quit"/Alt+F4 exit cancel the subscription too, not
      // only logout/gate unmount. A null shell (tests, no desktop) is a no-op.
      final DesktopShellController? shell = ref.read(
        desktopShellControllerProvider,
      );
      shell?.attachDesktopNotifications(controller);
      ref.onDispose(() {
        controller.dispose();
        shell?.detachDesktopNotifications(controller);
      });
      return controller;
    });

String? _resolveFromLoadedSnapshots(Ref ref, CoreEvent event) {
  switch (event.normalizedCategory) {
    case 'download':
    case 'folder':
      final List<TransferTask> downloads =
          ref.read(transferListProvider(TransferKind.download)).value ??
          const <TransferTask>[];
      return resolveDesktopNotificationName(event, downloads: downloads);
    case 'upload':
      final List<TransferTask> uploads =
          ref.read(transferListProvider(TransferKind.upload)).value ??
          const <TransferTask>[];
      return resolveDesktopNotificationName(event, uploads: uploads);
    case 'transfer':
      final List<TransferJob> jobs =
          ref.read(transferJobsProvider).value ?? const <TransferJob>[];
      return resolveDesktopNotificationName(event, jobs: jobs);
    default:
      return null;
  }
}

/// Invisible widget mounted by the authenticated shell. It only keeps
/// [desktopNotificationControllerProvider] listened to; subscribing, toggling
/// and disposing are owned by the provider so this widget has no native or
/// timer state of its own. Because [AppShell] stays mounted while the window
/// is hidden to the tray, notifications keep flowing in the background.
class DesktopNotificationsBridge extends ConsumerWidget {
  const DesktopNotificationsBridge({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(desktopNotificationControllerProvider);
    return const SizedBox.shrink();
  }
}
