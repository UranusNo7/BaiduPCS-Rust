import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/demo_scenario.dart';
import '../../data/models.dart';
import '../../data/providers.dart';

/// Slim status rail showing the abstract lifecycle of the local Core when it
/// needs attention.
///
/// Real live mode (`demoDataEnabledProvider == false`) hides the rail once the
/// Core is connected: a permanent "connected / live data" strip is distracting
/// chrome in daily use. Initializing and error states still show the rail with
/// the retry action so a failed startup is never silent.
///
/// Demo mode keeps the connected rail because its trailing scenario menu is a
/// development tool for switching loading/empty/error fixtures; initializing
/// and error states in live mode keep the non-interactive live-data chip.
class CoreStatusBanner extends ConsumerWidget {
  const CoreStatusBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final CoreStatus status = ref.watch(coreStatusProvider);
    final DemoScenario scenario = ref.watch(demoScenarioProvider);
    final bool demoEnabled = ref.watch(demoDataEnabledProvider);
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool showDetail = MediaQuery.sizeOf(context).width >= 560;

    // Daily real-Core use: no persistent status strip when everything is fine.
    // Keep it for initializing/error (retryable) and for demo tooling.
    if (!demoEnabled && status.state == CoreConnectionState.connected) {
      return const SizedBox.shrink();
    }

    final (String label, String detail, Color accent) = switch (status.state) {
      CoreConnectionState.connected => (
        s.coreConnected,
        status.version == null
            ? s.coreReadyDetail
            : '${s.coreReadyDetail} · v${status.version}',
        palette.success,
      ),
      CoreConnectionState.initializing => (
        s.coreInitializing,
        s.coreInitializingDetail,
        palette.primary,
      ),
      CoreConnectionState.error => (
        s.coreFailed,
        status.message ?? s.coreFailedDetail,
        palette.danger,
      ),
    };

    final Color tint = Color.alphaBlend(
      accent.withValues(alpha: context.isDark ? 0.11 : 0.06),
      palette.surface,
    );

    return Semantics(
      container: true,
      liveRegion: true,
      label: '$label. $detail',
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tint,
          border: Border(
            bottom: BorderSide(color: palette.border.withValues(alpha: 0.75)),
          ),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: showDetail ? 24 : 14),
          child: SizedBox(
            height: AppSizes.statusBannerHeight,
            child: Row(
              children: <Widget>[
                _StatusIndicator(state: status.state, color: accent),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                    color: accent,
                  ),
                ),
                if (showDetail) ...<Widget>[
                  const SizedBox(width: AppSpacing.sm),
                  Flexible(
                    child: Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.2,
                        color: palette.textSecondary,
                      ),
                    ),
                  ),
                ],
                const Spacer(),
                if (demoEnabled) ...<Widget>[
                  _DemoScenarioMenu(scenario: scenario),
                  const SizedBox(width: AppSpacing.xs),
                ] else ...<Widget>[
                  const _LiveDataChip(),
                  const SizedBox(width: AppSpacing.xs),
                ],
                IconButton(
                  key: const ValueKey<String>('core-reconnect'),
                  tooltip: s.reconnectCore,
                  onPressed: status.state == CoreConnectionState.initializing
                      ? null
                      : () => ref.read(coreStatusProvider.notifier).reconnect(),
                  icon: Icon(
                    Icons.refresh_rounded,
                    size: 16,
                    color: status.state == CoreConnectionState.error
                        ? accent
                        : null,
                  ),
                  style: IconButton.styleFrom(
                    minimumSize: const Size(30, 30),
                    fixedSize: const Size(30, 30),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusIndicator extends StatelessWidget {
  const _StatusIndicator({required this.state, required this.color});

  final CoreConnectionState state;
  final Color color;

  @override
  Widget build(BuildContext context) {
    switch (state) {
      case CoreConnectionState.initializing:
        return const SizedBox(
          width: 12,
          height: 12,
          child: CircularProgressIndicator(strokeWidth: 1.8),
        );
      case CoreConnectionState.error:
        return Icon(Icons.error_outline_rounded, size: 15, color: color);
      case CoreConnectionState.connected:
        return Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: color.withValues(alpha: 0.35),
                blurRadius: 5,
                spreadRadius: 1.5,
              ),
            ],
          ),
        );
    }
  }
}

class _DemoScenarioMenu extends ConsumerWidget {
  const _DemoScenarioMenu({required this.scenario});

  final DemoScenario scenario;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;

    String labelFor(DemoScenario value) => switch (value) {
      DemoScenario.normal => s.demoNormal,
      DemoScenario.empty => s.demoEmpty,
      DemoScenario.error => s.demoError,
    };

    return PopupMenuButton<DemoScenario>(
      key: const ValueKey<String>('demo-scenario-menu'),
      tooltip: s.demoMenuTooltip,
      popUpAnimationStyle: AppMotion.popupMenu,
      position: PopupMenuPosition.under,
      offset: const Offset(0, 6),
      onSelected: (DemoScenario value) =>
          ref.read(demoScenarioProvider.notifier).select(value),
      itemBuilder: (BuildContext context) => <PopupMenuEntry<DemoScenario>>[
        PopupMenuItem<DemoScenario>(
          enabled: false,
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            s.demoMenuTitle,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.3,
              color: palette.textTertiary,
            ),
          ),
        ),
        for (final DemoScenario option in DemoScenario.values)
          CheckedPopupMenuItem<DemoScenario>(
            value: option,
            checked: scenario == option,
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              labelFor(option),
              style: TextStyle(
                fontSize: 13,
                fontWeight: scenario == option
                    ? FontWeight.w600
                    : FontWeight.w500,
                color: scenario == option
                    ? palette.primary
                    : palette.textPrimary,
              ),
            ),
          ),
      ],
      child: Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: palette.surface.withValues(alpha: 0.86),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: palette.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.science_outlined,
              size: 14,
              color: palette.textSecondary,
            ),
            const SizedBox(width: 5),
            Text(
              s.demoChipLabel,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.1,
                fontWeight: FontWeight.w600,
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(width: 1),
            Icon(
              Icons.expand_more_rounded,
              size: 15,
              color: palette.textTertiary,
            ),
          ],
        ),
      ),
    );
  }
}

/// Shown instead of the demo-scenario menu when real Core data is active.
class _LiveDataChip extends StatelessWidget {
  const _LiveDataChip();

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    return Container(
      key: const ValueKey<String>('live-data-chip'),
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: palette.surface.withValues(alpha: 0.86),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.verified_outlined, size: 14, color: palette.teal),
          const SizedBox(width: 5),
          Text(
            s.liveDataChipLabel,
            style: TextStyle(
              fontSize: 11.5,
              height: 1.1,
              fontWeight: FontWeight.w600,
              color: palette.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
