import 'package:flutter/material.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/utils/app_formatters.dart';
import '../../../data/models.dart';
import '../file_kind_style.dart';

/// A single virtualised row in the file list.
///
/// Desktop: hover reveals the checkbox and quick actions, right-click opens the
/// context menu, Ctrl/Shift multi-select is handled by the page.
/// Mobile: a compact two-line row with a selection check mark on the trailing
/// edge; long-press enters selection mode.
class FileRow extends StatefulWidget {
  const FileRow({
    super.key,
    required this.entry,
    required this.selected,
    required this.desktop,
    required this.selectionActive,
    required this.searching,
    required this.showSize,
    required this.showModified,
    required this.onTap,
    required this.onLongPress,
    required this.onToggleCheck,
    required this.onQuickDownload,
    required this.onMore,
    required this.onSecondaryTapDown,
  });

  final FileEntry entry;
  final bool selected;
  final bool desktop;
  final bool selectionActive;
  final bool searching;
  final bool showSize;
  final bool showModified;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onToggleCheck;
  final VoidCallback onQuickDownload;
  final ValueChanged<Offset> onMore;
  final ValueChanged<Offset>? onSecondaryTapDown;

  @override
  State<FileRow> createState() => _FileRowState();
}

class _FileRowState extends State<FileRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool dark = context.isDark;
    final bool desktop = widget.desktop;
    final bool showCheckbox = widget.selectionActive || _hovered;

    final Color background = widget.selected
        ? palette.primarySoft.withValues(alpha: dark ? 0.72 : 0.82)
        : Colors.transparent;

    final Widget leading = showCheckbox && desktop
        ? Align(
            alignment: Alignment.centerLeft,
            child: Checkbox(
              value: widget.selected,
              onChanged: (_) => widget.onToggleCheck(),
              semanticLabel: widget.entry.name,
            ),
          )
        : Align(
            alignment: Alignment.centerLeft,
            child: KindBadge(kind: widget.entry.kind, size: 34),
          );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      child: MouseRegion(
        onEnter: desktop ? (_) => setState(() => _hovered = true) : null,
        onExit: desktop ? (_) => setState(() => _hovered = false) : null,
        child: Material(
          color: background,
          borderRadius: BorderRadius.circular(AppRadii.md),
          child: InkWell(
            onTap: widget.onTap,
            onLongPress: widget.onLongPress,
            onSecondaryTapDown: desktop
                ? (TapDownDetails details) =>
                      widget.onSecondaryTapDown?.call(details.globalPosition)
                : null,
            onSecondaryTap: desktop ? () {} : null,
            borderRadius: BorderRadius.circular(AppRadii.md),
            hoverColor: widget.selected
                ? palette.primary.withValues(alpha: 0.06)
                : palette.primary.withValues(alpha: 0.045),
            child: SizedBox(
              height: desktop ? 52 : 64,
              child: desktop
                  ? _buildDesktopRow(context, s, palette, leading)
                  : _buildMobileRow(context, s, palette),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopRow(
    BuildContext context,
    AppStrings s,
    AppPalette palette,
    Widget leading,
  ) {
    final FileEntry entry = widget.entry;
    final bool showActions = _hovered || widget.selected;
    final ThemeData theme = Theme.of(context);

    return Row(
      children: <Widget>[
        const SizedBox(width: 8),
        SizedBox(width: 40, child: leading),
        const SizedBox(width: 4),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                entry.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontSize: 13.5,
                  height: 1.3,
                  fontWeight: widget.selected
                      ? FontWeight.w600
                      : FontWeight.w500,
                  color: palette.textPrimary,
                ),
              ),
              if (widget.searching) ...<Widget>[
                const SizedBox(height: 1),
                Text(
                  entry.location,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.25,
                    color: palette.textTertiary,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (widget.showSize)
          SizedBox(
            width: 88,
            child: Text(
              entry.isFolder ? '—' : AppFormatters.bytes(entry.size),
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.clip,
              style: TextStyle(
                fontSize: 12,
                color: palette.textSecondary,
                fontFeatures: AppTypography.tabular,
              ),
            ),
          ),
        if (widget.showModified)
          SizedBox(
            width: 132,
            child: Padding(
              padding: const EdgeInsets.only(left: 16),
              child: Text(
                AppFormatters.dateTime(entry.modifiedAt),
                maxLines: 1,
                overflow: TextOverflow.clip,
                style: TextStyle(
                  fontSize: 12,
                  color: palette.textSecondary,
                  fontFeatures: AppTypography.tabular,
                ),
              ),
            ),
          ),
        SizedBox(
          width: 84,
          child: showActions
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: <Widget>[
                    _QuickAction(
                      buttonKey: ValueKey<String>(
                        'file-quick-download-${entry.id}',
                      ),
                      tooltip: s.filesDownloadTooltip,
                      icon: Icons.download_rounded,
                      onPressed: widget.onQuickDownload,
                    ),
                    const SizedBox(width: 2),
                    Builder(
                      builder: (BuildContext buttonContext) => _QuickAction(
                        buttonKey: ValueKey<String>('file-more-${entry.id}'),
                        tooltip: s.filesMoreActions,
                        icon: Icons.more_horiz_rounded,
                        onPressed: () {
                          final RenderBox box =
                              buttonContext.findRenderObject()! as RenderBox;
                          widget.onMore(
                            box.localToGlobal(
                              box.size.bottomRight(Offset.zero),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                )
              : const SizedBox.shrink(),
        ),
        const SizedBox(width: 8),
      ],
    );
  }

  Widget _buildMobileRow(
    BuildContext context,
    AppStrings s,
    AppPalette palette,
  ) {
    final FileEntry entry = widget.entry;
    final ThemeData theme = Theme.of(context);
    final String sizeText = entry.isFolder
        ? s.filesFolder
        : AppFormatters.bytes(entry.size);
    final String subtitle = widget.searching
        ? '${entry.location} · $sizeText'
        : '$sizeText · ${AppFormatters.shortDateTime(entry.modifiedAt)}';

    return Row(
      children: <Widget>[
        const SizedBox(width: 10),
        KindBadge(kind: entry.kind, size: 36),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                entry.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontSize: 14,
                  height: 1.3,
                  fontWeight: widget.selected
                      ? FontWeight.w600
                      : FontWeight.w500,
                  color: palette.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.3,
                  color: palette.textSecondary,
                  fontFeatures: AppTypography.tabular,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        if (widget.selected)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Icon(
              Icons.check_circle_rounded,
              size: 20,
              color: palette.primary,
            ),
          )
        else if (entry.isFolder)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: palette.textTertiary,
            ),
          )
        else
          const SizedBox(width: 10),
      ],
    );
  }
}

class _QuickAction extends StatelessWidget {
  const _QuickAction({
    required this.buttonKey,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final Key buttonKey;
  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      key: buttonKey,
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 17),
      style: IconButton.styleFrom(
        minimumSize: const Size(32, 32),
        fixedSize: const Size(32, 32),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }
}
