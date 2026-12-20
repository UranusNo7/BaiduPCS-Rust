import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_tokens.dart';
import '../../shared/widgets/page_header.dart';
import '../placeholders/section_content.dart';

/// Mobile "More" hub: lists the automation domains with the same visual language
/// as the desktop sidebar, leading to their independent routes.
class MorePage extends StatelessWidget {
  const MorePage({super.key});

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final bool desktop =
        MediaQuery.sizeOf(context).width >= AppBreakpoints.compact;
    final double horizontal = desktop
        ? AppSizes.desktopPageHPad
        : AppSizes.compactPageHPad;
    final double top = desktop ? AppSpacing.xxl : AppSpacing.md;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        horizontal,
        top,
        horizontal,
        AppSpacing.xxxl,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 920),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              PageHeader(
                title: s.moreTitle,
                subtitle: desktop ? s.moreSubtitle : null,
              ),
              const SizedBox(height: AppSpacing.xl),
              LayoutBuilder(
                builder: (BuildContext context, BoxConstraints constraints) {
                  final List<Widget> cards = <Widget>[
                    for (final SectionContent content
                        in SectionContent.automation)
                      _HubCard(
                        content: content,
                        onTap: () => context.go(content.path),
                      ),
                  ];
                  if (constraints.maxWidth < 680) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        for (int i = 0; i < cards.length; i++) ...<Widget>[
                          if (i > 0) const SizedBox(height: AppSpacing.md),
                          cards[i],
                        ],
                      ],
                    );
                  }
                  final double cardWidth =
                      (constraints.maxWidth - AppSpacing.lg) / 2;
                  return Wrap(
                    spacing: AppSpacing.lg,
                    runSpacing: AppSpacing.lg,
                    children: <Widget>[
                      for (final Widget card in cards)
                        SizedBox(width: cardWidth, child: card),
                    ],
                  );
                },
              ),
              const SizedBox(height: AppSpacing.xl),
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: context.palette.surfaceSubtle,
                  borderRadius: BorderRadius.circular(AppRadii.lg),
                  border: Border.all(
                    color: context.palette.border.withValues(alpha: 0.7),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(
                        Icons.science_outlined,
                        size: 15,
                        color: context.palette.textTertiary,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        s.moreFooterNote,
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.65,
                          color: context.palette.textSecondary,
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
    );
  }
}

class _HubCard extends StatefulWidget {
  const _HubCard({required this.content, required this.onTap});

  final SectionContent content;
  final VoidCallback onTap;

  @override
  State<_HubCard> createState() => _HubCardState();
}

class _HubCardState extends State<_HubCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool dark = context.isDark;
    final SectionContent content = widget.content;
    final Color accent = content.color(dark);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: AppMotion.fast,
        curve: AppMotion.standard,
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(AppRadii.xl),
          border: Border.all(
            color: _hovered ? accent.withValues(alpha: 0.42) : palette.border,
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: palette.shadow.withValues(
                alpha: dark
                    ? (_hovered ? 0.32 : 0.22)
                    : (_hovered ? 0.08 : 0.04),
              ),
              blurRadius: _hovered ? 24 : 18,
              offset: Offset(0, _hovered ? 9 : 6),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadii.xl),
          child: InkWell(
            key: ValueKey<String>('hub-${content.section.name}'),
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(AppRadii.xl),
            hoverColor: accent.withValues(alpha: 0.035),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    width: 44,
                    height: 44,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: dark ? 0.18 : 0.10),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(content.icon, size: 22, color: accent),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          content.title(s),
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: palette.textPrimary,
                              ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          content.description(s),
                          style: TextStyle(
                            fontSize: 12.5,
                            height: 1.6,
                            color: palette.textSecondary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                        Row(
                          children: <Widget>[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: accent.withValues(
                                  alpha: dark ? 0.16 : 0.09,
                                ),
                                borderRadius: BorderRadius.circular(
                                  AppRadii.pill,
                                ),
                              ),
                              child: Text(
                                s.placeholderBadge,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  height: 1.2,
                                  fontWeight: FontWeight.w600,
                                  color: accent,
                                ),
                              ),
                            ),
                            const Spacer(),
                            Icon(
                              Icons.arrow_forward_rounded,
                              size: 18,
                              color: _hovered ? accent : palette.textTertiary,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
