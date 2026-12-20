import 'package:flutter/material.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/utils/app_formatters.dart';
import '../../../data/models.dart';
import '../../../shared/widgets/state_views.dart';
import '../file_kind_style.dart';
import '../files_controller.dart';

/// Secondary pane on wide windows.
///
/// Shows details for a single selected file, or a folder overview with totals
/// and a usage tip when nothing (or more than one item) is selected.
class FileSidePanel extends StatelessWidget {
  const FileSidePanel({
    super.key,
    required this.state,
    required this.onDownloadEntry,
    required this.onShareEntry,
    required this.onRenameEntry,
    required this.onDeleteEntry,
  });

  final FilesState state;
  final ValueChanged<FileEntry> onDownloadEntry;
  final ValueChanged<FileEntry> onShareEntry;
  final ValueChanged<FileEntry> onRenameEntry;
  final ValueChanged<FileEntry> onDeleteEntry;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final AppStrings s = AppStrings.of(context);

    Widget content;
    if (state.isLoading) {
      content = const _PanelSkeleton();
    } else if (state.hasError) {
      content = _PanelMessage(
        icon: Icons.cloud_off_rounded,
        text: state.errorCode == 'DEMO_UNAVAILABLE'
            ? s.demoCoreError
            : (state.errorMessage ?? s.genericError),
      );
    } else {
      final List<FileEntry> selected = state.selectedEntries;
      if (selected.length == 1) {
        final FileEntry entry = selected.first;
        content = _FileDetails(
          key: ValueKey<String>('file-details-${entry.id}'),
          entry: entry,
          onDownload: () => onDownloadEntry(entry),
          onShare: () => onShareEntry(entry),
          onRename: () => onRenameEntry(entry),
          onDelete: () => onDeleteEntry(entry),
        );
      } else {
        content = _FolderOverview(
          key: ValueKey<String>('folder-overview-${state.folderId}'),
          state: state,
        );
      }
    }

    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.xl),
        border: Border.all(color: palette.border),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: palette.shadow.withValues(
              alpha: context.isDark ? 0.24 : 0.045,
            ),
            blurRadius: 28,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: content,
    );
  }
}

class _PanelHeading extends StatelessWidget {
  const _PanelHeading({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Row(
      children: <Widget>[
        Icon(icon, size: 14, color: palette.textTertiary),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              height: 1.3,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
              color: palette.textTertiary,
            ),
          ),
        ),
      ],
    );
  }
}

class _FileDetails extends StatelessWidget {
  const _FileDetails({
    super.key,
    required this.entry,
    required this.onDownload,
    required this.onShare,
    required this.onRename,
    required this.onDelete,
  });

  final FileEntry entry;
  final VoidCallback onDownload;
  final VoidCallback onShare;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final ThemeData theme = Theme.of(context);
    final FileKindStyle style = fileKindStyle(entry.kind, dark: context.isDark);
    final String sizeText = entry.isFolder
        ? '—'
        : AppFormatters.bytes(entry.size);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _PanelHeading(
            icon: Icons.info_outline_rounded,
            label: s.filesInspectTitle,
          ),
          const SizedBox(height: AppSpacing.lg),
          KindBadge(kind: entry.kind, size: 58),
          const SizedBox(height: AppSpacing.lg),
          Text(
            entry.name,
            style: theme.textTheme.titleLarge?.copyWith(
              fontSize: 16,
              height: 1.4,
              fontWeight: FontWeight.w600,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: style.color.withValues(
                alpha: context.isDark ? 0.18 : 0.10,
              ),
              borderRadius: BorderRadius.circular(AppRadii.pill),
            ),
            child: Text(
              fileKindLabel(entry.kind, s),
              style: TextStyle(
                fontSize: 11,
                height: 1.2,
                fontWeight: FontWeight.w600,
                color: style.color,
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          Divider(color: palette.border.withValues(alpha: 0.8)),
          const SizedBox(height: 6),
          _InfoRow(label: s.filesFieldSize, value: sizeText, numeric: true),
          _InfoRow(
            label: s.filesFieldModified,
            value: AppFormatters.dateTime(entry.modifiedAt),
            numeric: true,
          ),
          _InfoRow(
            label: s.filesFieldLocation,
            value: entry.location,
            numeric: false,
          ),
          const SizedBox(height: AppSpacing.lg),
          SizedBox(
            width: double.infinity,
            child: FilledButton.tonalIcon(
              onPressed: onDownload,
              icon: const Icon(Icons.download_rounded, size: 17),
              label: Text(s.actionDownload),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const ValueKey<String>('file-details-share'),
              onPressed: onShare,
              icon: const Icon(Icons.share_rounded, size: 17),
              label: Text(s.actionShare),
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onRename,
                  icon: const Icon(
                    Icons.drive_file_rename_outline_rounded,
                    size: 16,
                  ),
                  label: Text(
                    s.actionRename,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: TextButton.icon(
                  onPressed: onDelete,
                  style: TextButton.styleFrom(foregroundColor: palette.danger),
                  icon: const Icon(Icons.delete_outline_rounded, size: 16),
                  label: Text(
                    s.actionDelete,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.label,
    required this.value,
    required this.numeric,
  });

  final String label;
  final String value;
  final bool numeric;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 68,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                height: 1.45,
                color: palette.textTertiary,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.45,
                fontWeight: FontWeight.w500,
                color: palette.textPrimary,
                fontFeatures: numeric ? AppTypography.tabular : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FolderOverview extends StatelessWidget {
  const _FolderOverview({super.key, required this.state});

  final FilesState state;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final ThemeData theme = Theme.of(context);

    int totalSize = 0;
    int folders = 0;
    int files = 0;
    for (final FileEntry entry in state.entries) {
      if (entry.isFolder) {
        folders++;
      } else {
        files++;
        totalSize += entry.size;
      }
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _PanelHeading(
            icon: Icons.donut_small_rounded,
            label: s.filesOverviewTitle,
          ),
          const SizedBox(height: AppSpacing.lg),
          Text(
            state.isSearching
                ? s.filesSearchResultCount(state.entries.length)
                : AppFormatters.bytes(totalSize),
            style: theme.textTheme.headlineMedium?.copyWith(
              fontSize: state.isSearching ? 24 : 27,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.5,
              color: palette.textPrimary,
              fontFeatures: AppTypography.tabular,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            state.isSearching
                ? s.filesOverviewSize
                : '${s.filesOverviewSize} · ${s.filesOverviewItems} ${state.entries.length}',
            style: TextStyle(
              fontSize: 12,
              height: 1.4,
              color: palette.textSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          Row(
            children: <Widget>[
              Expanded(
                child: _StatTile(
                  value: '${state.entries.length}',
                  label: s.filesOverviewItems,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: _StatTile(
                  value: '$folders',
                  label: s.filesOverviewFolders,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: _StatTile(value: '$files', label: s.filesOverviewFiles),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: palette.surfaceSubtle,
              borderRadius: BorderRadius.circular(AppRadii.lg),
              border: Border.all(color: palette.border.withValues(alpha: 0.7)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(
                      Icons.lightbulb_outline_rounded,
                      size: 15,
                      color: palette.primary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      s.filesOverviewTipTitle,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color: palette.textPrimary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  state.isSearching
                      ? s.filesOverviewSearchTip
                      : s.filesOverviewTip,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.65,
                    color: palette.textSecondary,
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

class _StatTile extends StatelessWidget {
  const _StatTile({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: palette.surfaceSubtle,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: palette.border.withValues(alpha: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            value,
            style: TextStyle(
              fontSize: 18,
              height: 1.15,
              fontWeight: FontWeight.w700,
              color: palette.textPrimary,
              fontFeatures: AppTypography.tabular,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              height: 1.25,
              color: palette.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _PanelMessage extends StatelessWidget {
  const _PanelMessage({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 28, color: palette.textTertiary),
            const SizedBox(height: AppSpacing.md),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                height: 1.6,
                color: palette.textTertiary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PanelSkeleton extends StatelessWidget {
  const _PanelSkeleton();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.all(AppSpacing.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SkeletonBox(width: 92, height: 11, radius: 5),
          SizedBox(height: AppSpacing.lg),
          SkeletonBox(width: 58, height: 58, radius: 16, strong: true),
          SizedBox(height: AppSpacing.lg),
          SkeletonBox(width: 180, height: 14, radius: 6, strong: true),
          SizedBox(height: AppSpacing.sm),
          SkeletonBox(width: 64, height: 20, radius: 10),
          SizedBox(height: AppSpacing.xxl),
          SkeletonBox(width: double.infinity, height: 1, radius: 0),
          SizedBox(height: AppSpacing.lg),
          SkeletonBox(width: double.infinity, height: 11),
          SizedBox(height: 14),
          SkeletonBox(width: double.infinity, height: 11),
          SizedBox(height: 14),
          SkeletonBox(width: 150, height: 11),
          SizedBox(height: AppSpacing.xl),
          SkeletonBox(
            width: double.infinity,
            height: 40,
            radius: 10,
            strong: true,
          ),
          SizedBox(height: AppSpacing.sm),
          Row(
            children: <Widget>[
              Expanded(child: SkeletonBox(height: 38, radius: 10)),
              SizedBox(width: AppSpacing.sm),
              Expanded(child: SkeletonBox(height: 38, radius: 10)),
            ],
          ),
        ],
      ),
    );
  }
}
