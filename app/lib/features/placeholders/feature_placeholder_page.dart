import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../app/shell/nav_destinations.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_tokens.dart';
import '../../shared/widgets/page_header.dart';
import 'section_content.dart';

/// Shared, polished empty state for automation domains whose Core use cases
/// are not wired yet. Every domain keeps its own route and accent colour.
class FeaturePlaceholderPage extends StatelessWidget {
  const FeaturePlaceholderPage({super.key, required this.section});

  final AppSection section;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool dark = context.isDark;
    final bool desktop =
        MediaQuery.sizeOf(context).width >= AppBreakpoints.compact;
    final SectionContent content = SectionContent.of(section);
    final Color accent = content.color(dark);
    final double horizontal = desktop
        ? AppSizes.desktopPageHPad
        : AppSizes.compactPageHPad;
    final double top = desktop ? AppSpacing.xxl : AppSpacing.md;
    final List<String> bullets = content.bullets(s);

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        horizontal,
        top,
        horizontal,
        AppSpacing.xxxl,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 880),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              PageHeader(
                title: content.title(s),
                subtitle: desktop ? s.placeholderPageSubtitle : null,
              ),
              SizedBox(height: desktop ? AppSpacing.xxl : AppSpacing.lg),
              Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    stops: const <double>[0, 0.62],
                    colors: <Color>[
                      Color.alphaBlend(
                        accent.withValues(alpha: dark ? 0.16 : 0.075),
                        palette.surface,
                      ),
                      palette.surface,
                    ],
                  ),
                  borderRadius: BorderRadius.circular(AppRadii.hero),
                  border: Border.all(color: palette.border),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: palette.shadow.withValues(
                        alpha: dark ? 0.28 : 0.045,
                      ),
                      blurRadius: 30,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: Stack(
                  children: <Widget>[
                    Positioned(
                      right: -54,
                      top: -64,
                      child: _SoftCircle(
                        size: 210,
                        color: accent.withValues(alpha: dark ? 0.12 : 0.075),
                      ),
                    ),
                    Positioned(
                      right: 92,
                      bottom: -72,
                      child: _SoftCircle(
                        size: 160,
                        color: accent.withValues(alpha: dark ? 0.08 : 0.05),
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.all(desktop ? 36 : AppSpacing.xxl),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: <Widget>[
                          _Illustration(
                            icon: content.icon,
                            accent: accent,
                            size: desktop ? 92 : 78,
                          ),
                          const SizedBox(height: AppSpacing.xxl),
                          Text(
                            content.title(s),
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.headlineSmall
                                ?.copyWith(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.3,
                                  color: palette.textPrimary,
                                ),
                          ),
                          const SizedBox(height: 10),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 520),
                            child: Text(
                              content.description(s),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13.5,
                                height: 1.7,
                                color: palette.textSecondary,
                              ),
                            ),
                          ),
                          const SizedBox(height: AppSpacing.xxl),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 520),
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(18),
                              decoration: BoxDecoration(
                                color: palette.surface.withValues(
                                  alpha: dark ? 0.58 : 0.80,
                                ),
                                borderRadius: BorderRadius.circular(
                                  AppRadii.xl,
                                ),
                                border: Border.all(
                                  color: palette.border.withValues(alpha: 0.85),
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    s.placeholderPlanned,
                                    style: TextStyle(
                                      fontSize: 11,
                                      height: 1.3,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.5,
                                      color: palette.textTertiary,
                                    ),
                                  ),
                                  const SizedBox(height: AppSpacing.md),
                                  for (int i = 0; i < bullets.length; i++)
                                    Padding(
                                      padding: EdgeInsets.only(
                                        bottom: i == bullets.length - 1
                                            ? 0
                                            : 10,
                                      ),
                                      child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: <Widget>[
                                          Container(
                                            width: 20,
                                            height: 20,
                                            alignment: Alignment.center,
                                            decoration: BoxDecoration(
                                              color: accent.withValues(
                                                alpha: 0.13,
                                              ),
                                              shape: BoxShape.circle,
                                            ),
                                            child: Icon(
                                              Icons.check_rounded,
                                              size: 13,
                                              color: accent,
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Padding(
                                              padding: const EdgeInsets.only(
                                                top: 1,
                                              ),
                                              child: Text(
                                                bullets[i],
                                                style: TextStyle(
                                                  fontSize: 13,
                                                  height: 1.45,
                                                  color: palette.textPrimary,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: AppSpacing.xl),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: accent.withValues(
                                alpha: dark ? 0.16 : 0.09,
                              ),
                              borderRadius: BorderRadius.circular(
                                AppRadii.pill,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(
                                  Icons.hourglass_top_rounded,
                                  size: 13,
                                  color: accent,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  s.placeholderBadge,
                                  style: TextStyle(
                                    fontSize: 11,
                                    height: 1.2,
                                    fontWeight: FontWeight.w600,
                                    color: accent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: AppSpacing.md),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 480),
                            child: Text(
                              s.placeholderNote,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.65,
                                color: palette.textTertiary,
                              ),
                            ),
                          ),
                          const SizedBox(height: AppSpacing.xxl),
                          Wrap(
                            alignment: WrapAlignment.center,
                            spacing: AppSpacing.sm,
                            runSpacing: AppSpacing.sm,
                            children: <Widget>[
                              FilledButton.tonalIcon(
                                key: const ValueKey<String>(
                                  'placeholder-browse-files',
                                ),
                                onPressed: () => context.go('/files'),
                                icon: const Icon(
                                  Icons.folder_open_rounded,
                                  size: 17,
                                ),
                                label: Text(s.actionBrowseFiles),
                              ),
                              OutlinedButton.icon(
                                key: const ValueKey<String>(
                                  'placeholder-all-features',
                                ),
                                onPressed: () => context.go('/more'),
                                icon: const Icon(
                                  Icons.grid_view_rounded,
                                  size: 16,
                                ),
                                label: Text(s.actionAllFeatures),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SoftCircle extends StatelessWidget {
  const _SoftCircle({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

class _Illustration extends StatelessWidget {
  const _Illustration({
    required this.icon,
    required this.accent,
    required this.size,
  });

  final IconData icon;
  final Color accent;
  final double size;

  @override
  Widget build(BuildContext context) {
    final bool dark = context.isDark;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.30),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            accent,
            Color.lerp(accent, Colors.white, dark ? 0.22 : 0.34)!,
          ],
        ),
        border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: accent.withValues(alpha: dark ? 0.26 : 0.28),
            blurRadius: 30,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: Icon(
        icon,
        size: size * 0.46,
        color: dark ? const Color(0xFF0B1220) : Colors.white,
      ),
    );
  }
}
