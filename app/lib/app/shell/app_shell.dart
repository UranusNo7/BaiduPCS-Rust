import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/desktop/desktop_notifications_bridge.dart';
import '../../core/desktop/taskbar_progress_bridge.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_tokens.dart';
import '../../features/auth/auth_gate_views.dart';
import '../../features/transfers/transfers_controller.dart';
import '../../shared/widgets/core_status_banner.dart';
import 'app_sidebar.dart';
import 'nav_destinations.dart';

/// Adaptive application shell.
///
/// * < 720 px: no sidebar, single column, bottom [NavigationBar].
/// * 720–1079 px: compact icon sidebar (rail), still single content column.
/// * ≥ 1080 px: extended sidebar with section labels and an account card.
///
/// The Core status banner spans the top of the content area; pages can add a
/// secondary pane on wide windows (see the Files and Transfers pages).
class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final double width = MediaQuery.sizeOf(context).width;
    final bool mobile = width < AppBreakpoints.compact;
    final bool extended = width >= AppBreakpoints.expanded;
    final AppPalette palette = context.palette;
    final int currentBranch = navigationShell.currentIndex;

    void selectBranch(int branchIndex) {
      // Re-tapping the current destination returns to its root route
      // (e.g. tapping Transfers while on the uploads tab goes to downloads).
      navigationShell.goBranch(
        branchIndex,
        initialLocation: branchIndex == currentBranch,
      );
    }

    final Widget content = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          stops: const <double>[0, 0.55],
          colors: <Color>[
            Color.alphaBlend(
              palette.primary.withValues(alpha: context.isDark ? 0.065 : 0.035),
              palette.canvas,
            ),
            palette.canvas,
          ],
        ),
      ),
      child: Column(
        children: <Widget>[
          // Invisible: mirrors running downloads/uploads/transfer jobs onto
          // the Windows taskbar progress overlay (no-op without a real
          // desktop controller) and clears it when the shell unmounts.
          const TaskbarProgressBridge(),
          // Invisible: maps terminal Core events to native Windows Toast
          // notifications while the authenticated shell is mounted (no-op
          // without a real platform; owns no UI).
          const DesktopNotificationsBridge(),
          const CoreStatusBanner(),
          const AuthNoticeBar(),
          Expanded(child: navigationShell),
        ],
      ),
    );

    return Scaffold(
      backgroundColor: palette.canvas,
      body: SafeArea(
        bottom: false,
        child: mobile
            ? content
            : Row(
                children: <Widget>[
                  AppSidebar(
                    extended: extended,
                    currentBranch: currentBranch,
                    onSelect: selectBranch,
                  ),
                  Expanded(child: content),
                ],
              ),
      ),
      bottomNavigationBar: mobile
          ? _MobileNavigationBar(
              currentBranch: currentBranch,
              onSelect: selectBranch,
            )
          : null,
    );
  }
}

class _MobileNavigationBar extends ConsumerWidget {
  const _MobileNavigationBar({
    required this.currentBranch,
    required this.onSelect,
  });

  final int currentBranch;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final int running = ref.watch(runningTransferCountProvider);
    final int selectedTab = mobileTabForBranch(currentBranch);

    Widget iconFor(NavDestinationSpec spec, {required bool selected}) {
      final IconData icon = selected ? spec.selectedIcon : spec.icon;
      final Widget inner = spec.section == AppSection.transfers && running > 0
          ? Badge.count(count: running, child: Icon(icon))
          : Icon(icon);
      return KeyedSubtree(
        key: ValueKey<String>(
          'nav-mobile-${spec.section.name}-${selected ? 'selected' : 'unselected'}',
        ),
        child: inner,
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.sidebar,
        border: Border(top: BorderSide(color: palette.border)),
      ),
            child: NavigationBar(
              selectedIndex: selectedTab,
              // Material defaults to a 500ms destination indicator sweep,
              // which makes bottom-tab switching feel sluggish on phones.
              animationDuration: AppMotion.normal,
              onDestinationSelected: (int tabIndex) {
          final int branch = branchForMobileTab(tabIndex);
          if (branch == currentBranch) {
            onSelect(currentBranch);
          } else {
            onSelect(branch);
          }
        },
        destinations: <NavigationDestination>[
          for (final NavDestinationSpec spec in mobileDestinations)
            NavigationDestination(
              icon: iconFor(spec, selected: false),
              selectedIcon: iconFor(spec, selected: true),
              label: spec.label(s),
            ),
        ],
      ),
    );
  }
}
