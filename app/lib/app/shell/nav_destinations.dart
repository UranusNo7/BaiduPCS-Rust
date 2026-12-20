import 'package:flutter/material.dart';

import '../../core/l10n/app_strings.dart';

/// Functional domains of the client. The order matches the branches of the
/// `StatefulShellRoute` below; [branchIndex] is the single source of truth for
/// navigation selection.
enum AppSection {
  files,
  transfers,
  shares,
  backup,
  shareSync,
  offline,
  more,
  settings,
}

@immutable
class NavDestinationSpec {
  const NavDestinationSpec({
    required this.section,
    required this.branchIndex,
    required this.path,
    required this.icon,
    required this.selectedIcon,
  });

  final AppSection section;
  final int branchIndex;
  final String path;
  final IconData icon;
  final IconData selectedIcon;

  String label(AppStrings s) => switch (section) {
    AppSection.files => s.navFiles,
    AppSection.transfers => s.navTransfers,
    AppSection.shares => s.navShares,
    AppSection.backup => s.navBackup,
    AppSection.shareSync => s.navShareSync,
    AppSection.offline => s.navOffline,
    AppSection.more => s.navMore,
    AppSection.settings => s.navSettings,
  };
}

const NavDestinationSpec filesDestination = NavDestinationSpec(
  section: AppSection.files,
  branchIndex: 0,
  path: '/files',
  icon: Icons.folder_outlined,
  selectedIcon: Icons.folder_rounded,
);

const NavDestinationSpec transfersDestination = NavDestinationSpec(
  section: AppSection.transfers,
  branchIndex: 1,
  path: '/transfers',
  icon: Icons.swap_vert_rounded,
  selectedIcon: Icons.swap_vert_rounded,
);

const NavDestinationSpec sharesDestination = NavDestinationSpec(
  section: AppSection.shares,
  branchIndex: 2,
  path: '/shares',
  icon: Icons.folder_shared_outlined,
  selectedIcon: Icons.folder_shared_rounded,
);

const NavDestinationSpec backupDestination = NavDestinationSpec(
  section: AppSection.backup,
  branchIndex: 3,
  path: '/backup',
  icon: Icons.backup_outlined,
  selectedIcon: Icons.backup_rounded,
);

const NavDestinationSpec shareSyncDestination = NavDestinationSpec(
  section: AppSection.shareSync,
  branchIndex: 4,
  path: '/share-sync',
  icon: Icons.sync_rounded,
  selectedIcon: Icons.sync_rounded,
);

const NavDestinationSpec offlineDestination = NavDestinationSpec(
  section: AppSection.offline,
  branchIndex: 5,
  path: '/offline',
  icon: Icons.download_for_offline_outlined,
  selectedIcon: Icons.download_for_offline_rounded,
);

/// Mobile-only hub for the automation domains; not shown in the desktop
/// sidebar because every domain is listed there directly.
const NavDestinationSpec moreDestination = NavDestinationSpec(
  section: AppSection.more,
  branchIndex: 6,
  path: '/more',
  icon: Icons.grid_view_outlined,
  selectedIcon: Icons.grid_view_rounded,
);

const NavDestinationSpec settingsDestination = NavDestinationSpec(
  section: AppSection.settings,
  branchIndex: 7,
  path: '/settings',
  icon: Icons.settings_outlined,
  selectedIcon: Icons.settings_rounded,
);

const List<NavDestinationSpec> workspaceDestinations = <NavDestinationSpec>[
  filesDestination,
  transfersDestination,
];

const List<NavDestinationSpec> automationDestinations = <NavDestinationSpec>[
  sharesDestination,
  backupDestination,
  shareSyncDestination,
  offlineDestination,
];

/// Bottom navigation on compact widths: Files, Transfers, More, Settings.
const List<NavDestinationSpec> mobileDestinations = <NavDestinationSpec>[
  filesDestination,
  transfersDestination,
  moreDestination,
  settingsDestination,
];

/// Maps a shell branch to the highlighted tab of the mobile navigation bar.
/// Shares / backup / share sync / offline all live under the "More" hub.
int mobileTabForBranch(int branchIndex) => switch (branchIndex) {
  0 => 0,
  1 => 1,
  7 => 3,
  _ => 2,
};

/// Maps a tapped mobile tab to its shell branch.
int branchForMobileTab(int tabIndex) => switch (tabIndex) {
  0 => 0,
  1 => 1,
  2 => 6,
  _ => 7,
};
