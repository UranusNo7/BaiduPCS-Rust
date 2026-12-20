import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models.dart';
import '../../features/auth/account_manager_sheet.dart';
import '../../features/auth/auth_controller.dart';
import '../../features/auth/widgets/user_avatar.dart';
import '../../features/transfers/transfers_controller.dart';
import '../../shared/widgets/brand_mark.dart';
import 'nav_destinations.dart';

/// Desktop navigation sidebar. [extended] switches between the icon rail and
/// the full sidebar with section labels and the current account card.
class AppSidebar extends ConsumerWidget {
  const AppSidebar({
    super.key,
    required this.extended,
    required this.currentBranch,
    required this.onSelect,
  });

  final bool extended;
  final int currentBranch;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final int running = ref.watch(runningTransferCountProvider);
    final EdgeInsets tilePadding = EdgeInsets.symmetric(
      horizontal: extended ? 14 : 12,
    );

    Widget tile(NavDestinationSpec spec) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: _SidebarNavTile(
          destination: spec,
          selected: currentBranch == spec.branchIndex,
          extended: extended,
          badgeCount: spec.section == AppSection.transfers ? running : 0,
          onTap: () => onSelect(spec.branchIndex),
        ),
      );
    }

    return Container(
      width: extended ? AppSizes.sidebarExtended : AppSizes.sidebarRail,
      decoration: BoxDecoration(
        color: palette.sidebar,
        border: Border(right: BorderSide(color: palette.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const SizedBox(height: 18),
          _Brand(extended: extended),
          const SizedBox(height: 22),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  if (extended)
                    _SectionLabel(s.navSectionWorkspace)
                  else
                    const SizedBox(height: 2),
                  for (final NavDestinationSpec spec in workspaceDestinations)
                    tile(spec),
                  SizedBox(height: extended ? 14 : 6),
                  if (extended)
                    _SectionLabel(s.navSectionAutomation)
                  else
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Divider(
                        height: 16,
                        color: palette.border.withValues(alpha: 0.8),
                      ),
                    ),
                  for (final NavDestinationSpec spec in automationDestinations)
                    tile(spec),
                ],
              ),
            ),
          ),
          Padding(
            padding: tilePadding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Divider(
                  height: 16,
                  color: palette.border.withValues(alpha: 0.8),
                ),
                const SizedBox(height: 4),
                tile(settingsDestination),
                const SizedBox(height: 8),
                _AccountCard(extended: extended),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Brand extends StatelessWidget {
  const _Brand({required this.extended});

  final bool extended;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    if (!extended) {
      return const Center(child: BrandMark(size: 36));
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        children: <Widget>[
          const BrandMark(size: 34),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  'BaiduPCS',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16.5,
                    height: 1.15,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'RUST CORE',
                  style: TextStyle(
                    fontSize: 9.5,
                    height: 1.1,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.25,
                    color: palette.textTertiary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          height: 1.2,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.7,
          color: context.palette.textTertiary,
        ),
      ),
    );
  }
}

class _SidebarNavTile extends StatelessWidget {
  const _SidebarNavTile({
    required this.destination,
    required this.selected,
    required this.extended,
    required this.badgeCount,
    required this.onTap,
  });

  final NavDestinationSpec destination;
  final bool selected;
  final bool extended;
  final int badgeCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final String label = destination.label(s);
    final bool hasBadge = badgeCount > 0;

    final Widget icon = Icon(
      selected ? destination.selectedIcon : destination.icon,
      size: 19,
      color: selected ? palette.primary : palette.textSecondary,
    );

    final Widget leading = hasBadge && !extended
        ? Badge.count(count: badgeCount, child: icon)
        : icon;

    final Widget tile = Material(
      color: selected ? palette.primarySoft : Colors.transparent,
      borderRadius: BorderRadius.circular(AppRadii.md),
      child: InkWell(
        key: ValueKey<String>('nav-sidebar-${destination.section.name}'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.md),
        hoverColor: selected
            ? palette.primary.withValues(alpha: 0.07)
            : palette.surfaceHover,
        child: SizedBox(
          height: 40,
          child: extended
              ? Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(
                    children: <Widget>[
                      leading,
                      const SizedBox(width: 11),
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.2,
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: selected
                                ? palette.primary
                                : palette.textSecondary,
                          ),
                        ),
                      ),
                      if (hasBadge) ...<Widget>[
                        const SizedBox(width: 6),
                        _CountPill(count: badgeCount, selected: selected),
                      ],
                    ],
                  ),
                )
              : Center(child: leading),
        ),
      ),
    );

    if (extended) return tile;
    return Tooltip(
      message: hasBadge ? '$label · $badgeCount' : label,
      waitDuration: const Duration(milliseconds: 350),
      child: tile,
    );
  }
}

class _CountPill extends StatelessWidget {
  const _CountPill({required this.count, required this.selected});

  final int count;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Container(
      height: 18,
      constraints: const BoxConstraints(minWidth: 20),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: selected ? palette.primary : palette.primarySoft,
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Text(
        '$count',
        style: TextStyle(
          fontSize: 10.5,
          height: 1.1,
          fontWeight: FontWeight.w700,
          fontFeatures: AppTypography.tabular,
          color: selected ? palette.onPrimary : palette.primary,
        ),
      ),
    );
  }
}

class _AccountCard extends ConsumerWidget {
  const _AccountCard({required this.extended});

  final bool extended;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AuthUser? user = ref.watch(authUserProvider);
    if (user == null) return const SizedBox.shrink();
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final Widget avatar = UserAvatar(user: user, size: 32);
    final String meta = user.vipBadge == null
        ? 'UID ${user.uid}'
        : '${user.vipBadge} · UID ${user.uid}';
    void openManager() => unawaited(showAccountManagerSheet(context));

    if (!extended) {
      return Center(
        child: Tooltip(
          message: '${user.displayName} · $meta\n${s.accountManagerTooltip}',
          waitDuration: const Duration(milliseconds: 350),
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            child: InkWell(
              key: const ValueKey<String>('sidebar-account-card'),
              customBorder: const CircleBorder(),
              onTap: openManager,
              child: Padding(padding: const EdgeInsets.all(3), child: avatar),
            ),
          ),
        ),
      );
    }

    return Tooltip(
      message: s.accountManagerTooltip,
      waitDuration: const Duration(milliseconds: 350),
      child: Material(
        color: palette.surfaceSubtle,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        child: InkWell(
          key: const ValueKey<String>('sidebar-account-card'),
          onTap: openManager,
          borderRadius: BorderRadius.circular(AppRadii.lg),
          hoverColor: palette.surfaceHover,
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadii.lg),
              border: Border.all(color: palette.border.withValues(alpha: 0.8)),
            ),
            child: Row(
              children: <Widget>[
                avatar,
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        user.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.3,
                          fontWeight: FontWeight.w600,
                          color: palette.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          height: 1.3,
                          color: palette.textTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.expand_more_rounded,
                  size: 16,
                  color: palette.textTertiary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
