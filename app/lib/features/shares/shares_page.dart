import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/app_formatters.dart';
import '../../data/file_kind_inference.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../shared/widgets/app_snackbar.dart';
import '../../shared/widgets/page_header.dart';
import '../../shared/widgets/state_views.dart';
import 'shares_controller.dart';
import 'widgets/share_choice_tile.dart';

enum _ShareBusyKind { detail, modifyExpire, cancel }

/// Real issued-shares page (`/shares`): list with Baidu-style pagination,
/// on-demand passcode copy, expiry modification, cancellation and copy-link
/// actions for the active account.
class SharesPage extends ConsumerStatefulWidget {
  const SharesPage({super.key});

  @override
  ConsumerState<SharesPage> createState() => _SharesPageState();
}

class _SharesPageState extends ConsumerState<SharesPage> {
  bool _refreshing = false;
  bool _loadingMore = false;
  final Map<String, _ShareBusyKind> _busy = <String, _ShareBusyKind>{};

  bool get _locked => _refreshing || _loadingMore || _busy.isNotEmpty;

  String _errorMessage(Object error, AppStrings s) {
    if (error is CoreException) {
      final String message = error.message.trim();
      if (message.isNotEmpty) return message;
    }
    return s.genericError;
  }

  String _displayName(ShareRecord record, AppStrings s) {
    final String path = record.typicalPath.trim();
    if (path.isNotEmpty) return path;
    final String link = record.displayUrl;
    if (link.isNotEmpty) return link;
    return s.sharesUnnamed(record.shareId);
  }

  void _showMessage(String message, {bool isError = false}) {
    if (!mounted) return;
    AppSnackBar.show(context, message, isError: isError);
  }

  Future<void> _refresh() async {
    if (_locked) return;
    final SharePage? current = ref.read(sharesProvider).value;
    if (current == null) return;
    setState(() => _refreshing = true);
    try {
      await ref.read(sharesProvider.notifier).refresh();
    } catch (error) {
      if (!mounted) return;
      _showMessage(_errorMessage(error, AppStrings.of(context)), isError: true);
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _loadMore() async {
    if (_locked) return;
    setState(() => _loadingMore = true);
    try {
      await ref.read(sharesProvider.notifier).loadMore();
    } catch (error) {
      if (!mounted) return;
      _showMessage(_errorMessage(error, AppStrings.of(context)), isError: true);
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _copyLink(ShareRecord record) async {
    final AppStrings s = AppStrings.of(context);
    final String link = record.displayUrl;
    if (link.isEmpty) {
      _showMessage(s.shareCopyFailed, isError: true);
      return;
    }
    try {
      await ref.read(appClipboardProvider).setText(link);
      if (mounted) _showMessage(s.shareLinkCopied);
    } catch (_) {
      if (mounted) _showMessage(s.shareCopyFailed, isError: true);
    }
  }

  Future<void> _copyWithPwd(ShareRecord record) async {
    final String id = record.shareId;
    if (_busy.containsKey(id)) return;
    final AppStrings s = AppStrings.of(context);
    setState(() => _busy[id] = _ShareBusyKind.detail);
    try {
      final ShareDetail detail = await ref
          .read(sharesProvider.notifier)
          .detail(id);
      if (!mounted) return;
      final String link = record.displayUrl;
      if (link.isEmpty) {
        _showMessage(s.shareCopyFailed, isError: true);
        return;
      }
      final String pwd = detail.pwd.trim();
      try {
        await ref
            .read(appClipboardProvider)
            .setText(buildShareCopyText(link, pwd));
      } catch (_) {
        if (mounted) _showMessage(s.shareCopyFailed, isError: true);
        return;
      }
      if (mounted) {
        _showMessage(pwd.isEmpty ? s.shareLinkCopied : s.shareLinkPwdCopied);
      }
    } catch (error) {
      if (!mounted) return;
      _showMessage(_errorMessage(error, s), isError: true);
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _confirmCancelShare(ShareRecord record) async {
    final String id = record.shareId;
    if (_busy.containsKey(id)) return;
    final AppStrings s = AppStrings.of(context);
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        final AppStrings ds = AppStrings.of(dialogContext);
        final AppPalette palette = dialogContext.palette;
        return AlertDialog(
          key: const ValueKey<String>('share-cancel-dialog'),
          icon: Icon(Icons.link_off_rounded, color: palette.danger),
          title: Text(ds.shareCancelDialogTitle),
          content: Text(ds.shareCancelDialogBody(_displayName(record, ds))),
          actions: <Widget>[
            TextButton(
              key: const ValueKey<String>('share-cancel-dismiss'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(ds.shareCancelDismiss),
            ),
            FilledButton(
              key: const ValueKey<String>('share-cancel-confirm'),
              style: FilledButton.styleFrom(
                backgroundColor: palette.danger,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(ds.shareCancelConfirm),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy[id] = _ShareBusyKind.cancel);
    try {
      final bool ok = await ref.read(sharesProvider.notifier).cancelShare(id);
      if (!mounted) return;
      if (ok) {
        _showMessage(s.shareCancelled(_displayName(record, s)));
      } else {
        _showMessage(s.shareOperationFailed, isError: true);
      }
    } catch (error) {
      if (!mounted) return;
      _showMessage(_errorMessage(error, s), isError: true);
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _openModifyExpire(ShareRecord record) async {
    final String id = record.shareId;
    if (_busy.containsKey(id)) return;
    // The modal dialog's barrier already blocks every card action, and the
    // dialog itself owns loading/disabled state while modifyExpire runs.
    final ShareExpireResult? result = await showDialog<ShareExpireResult>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dialogContext) =>
          _ModifyExpireDialog(record: record),
    );
    if (!mounted || result == null) return;
    final AppStrings s = AppStrings.of(context);
    if (!result.hasFailures) {
      _showMessage(s.shareExpireUpdated);
      return;
    }
    final List<String> errors = <String>[
      for (final ShareExpireItemResult item in result.results)
        if (!item.success)
          item.error?.trim().isNotEmpty == true
              ? item.error!.trim()
              : s.shareOperationFailed,
    ];
    final String reason = errors.isEmpty
        ? s.shareOperationFailed
        : errors.join('；');
    if (result.successCount == 0) {
      _showMessage(s.shareExpireAllFailed(reason), isError: true);
    } else {
      _showMessage(s.shareExpirePartialFailed(reason), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AsyncValue<SharePage> async = ref.watch(sharesProvider);
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool desktop =
        MediaQuery.sizeOf(context).width >= AppBreakpoints.compact;
    final double horizontal = desktop
        ? AppSizes.desktopPageHPad
        : AppSizes.compactPageHPad;
    final double top = desktop ? AppSpacing.xxl : AppSpacing.md;
    final double bottom = desktop ? AppSpacing.xl : AppSpacing.sm;
    final bool loading = async.isLoading;
    final bool hasData = !loading && !async.hasError && async.value != null;
    final bool locked = _locked;

    final List<Widget> headerActions = desktop
        ? <Widget>[
            OutlinedButton.icon(
              key: const ValueKey<String>('shares-refresh-button'),
              onPressed: locked || !hasData
                  ? null
                  : () {
                      unawaited(_refresh());
                    },
              icon: _refreshing
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded, size: 17),
              label: Text(s.actionRefresh),
            ),
          ]
        : <Widget>[
            IconButton(
              key: const ValueKey<String>('shares-refresh-button'),
              tooltip: s.actionRefresh,
              onPressed: locked || !hasData
                  ? null
                  : () {
                      unawaited(_refresh());
                    },
              icon: _refreshing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded, size: 20),
            ),
          ];

    return Padding(
      key: const ValueKey<String>('shares-page'),
      padding: EdgeInsets.fromLTRB(horizontal, top, horizontal, bottom),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              PageHeader(
                title: s.sharesPageTitle,
                subtitle: desktop ? s.sharesPageSubtitle : null,
                actions: headerActions,
              ),
              SizedBox(height: desktop ? AppSpacing.xl : AppSpacing.md),
              Expanded(child: _buildBody(context, s, palette, async, desktop)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    AppStrings s,
    AppPalette palette,
    AsyncValue<SharePage> async,
    bool desktop,
  ) {
    // Loading (initial load or provider invalidation on account change) always
    // shows the skeleton before considering a possibly retained previous value.
    if (async.isLoading) {
      return _SharesSkeleton(desktop: desktop);
    }
    if (async.hasError) {
      final Object? error = async.error;
      final String message = error is CoreException
          ? (error.message.trim().isEmpty ? s.genericError : error.message)
          : s.genericError;
      return Container(
        key: const ValueKey<String>('shares-error-state'),
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(AppRadii.xl),
          border: Border.all(color: palette.border),
        ),
        child: AppErrorState(
          title: s.sharesErrorTitle,
          message: message,
          retryLabel: s.actionRetry,
          onRetry: () => ref.invalidate(sharesProvider),
        ),
      );
    }
    final SharePage page =
        async.value ??
        const SharePage(
          items: <ShareRecord>[],
          page: 1,
          hasMore: false,
          nextPage: 0,
        );
    if (page.items.isEmpty) {
      return RefreshIndicator(
        color: palette.primary,
        backgroundColor: palette.surface,
        onRefresh: _refresh,
        child: CustomScrollView(
          key: const ValueKey<String>('shares-list'),
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: <Widget>[
            SliverFillRemaining(
              hasScrollBody: false,
              child: Container(
                key: const ValueKey<String>('shares-empty-state'),
                decoration: BoxDecoration(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(AppRadii.xl),
                  border: Border.all(color: palette.border),
                ),
                child: AppEmptyState(
                  icon: Icons.folder_shared_outlined,
                  title: s.sharesEmptyTitle,
                  message: s.sharesEmptyBody,
                  accent: palette.primary,
                  actionLabel: s.sharesShareFromFiles,
                  actionIcon: Icons.share_rounded,
                  onAction: () => context.go('/files'),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final bool showLoadMore = page.canLoadMore;
    return RefreshIndicator(
      color: palette.primary,
      backgroundColor: palette.surface,
      onRefresh: _refresh,
      child: ListView.builder(
        key: const ValueKey<String>('shares-list'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: AppSpacing.xl),
        itemCount: page.items.length + (showLoadMore ? 1 : 0),
        itemBuilder: (BuildContext context, int index) {
          if (index >= page.items.length) {
            return _LoadMoreFooter(
              loading: _loadingMore,
              enabled: !_locked,
              onTap: () {
                unawaited(_loadMore());
              },
            );
          }
          final ShareRecord record = page.items[index];
          final _ShareBusyKind? busy = _busy[record.shareId];
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _ShareRecordCard(
              record: record,
              desktop: desktop,
              busy: busy,
              actionsLocked: _locked,
              onCopyLink: () {
                unawaited(_copyLink(record));
              },
              onCopyWithPwd: () {
                unawaited(_copyWithPwd(record));
              },
              onModifyExpire: () {
                unawaited(_openModifyExpire(record));
              },
              onCancel: () {
                unawaited(_confirmCancelShare(record));
              },
            ),
          );
        },
      ),
    );
  }
}

class _ShareRecordCard extends StatelessWidget {
  const _ShareRecordCard({
    required this.record,
    required this.desktop,
    required this.busy,
    required this.actionsLocked,
    required this.onCopyLink,
    required this.onCopyWithPwd,
    required this.onModifyExpire,
    required this.onCancel,
  });

  final ShareRecord record;
  final bool desktop;
  final _ShareBusyKind? busy;
  final bool actionsLocked;
  final VoidCallback onCopyLink;
  final VoidCallback onCopyWithPwd;
  final VoidCallback onModifyExpire;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool dark = context.isDark;
    final String displayPath = record.typicalPath.trim().isEmpty
        ? s.sharesUnnamed(record.shareId)
        : record.typicalPath.trim();
    final FileKind fileKind = inferFileKind(displayPath);
    final String leaf = displayPath.split('/').last;
    final bool looksLikeFolder =
        displayPath.endsWith('/') ||
        (fileKind == FileKind.other && !leaf.contains('.'));
    final IconData leadingIcon;
    if (fileKind == FileKind.video) {
      leadingIcon = Icons.play_circle_fill_rounded;
    } else if (looksLikeFolder) {
      leadingIcon = Icons.folder_rounded;
    } else {
      leadingIcon = Icons.insert_drive_file_outlined;
    }
    final Color accent = palette.primary;
    final bool normal = record.isNormal;
    final Color statusColor = normal ? palette.success : palette.danger;
    final String statusLabel = normal
        ? s.sharesStatusNormal
        : s.sharesStatusAbnormal;

    final String expiryLabel;
    final Color expiryColor;
    if (record.isExpired) {
      expiryLabel = s.sharesExpired;
      expiryColor = palette.danger;
    } else if (record.isPermanent) {
      expiryLabel = s.sharesPermanent;
      expiryColor = palette.success;
    } else {
      final DateTime? expiry = record.expiredAt;
      expiryLabel = expiry == null
          ? s.sharesLimited
          : s.sharesValidUntil(AppFormatters.dateTime(expiry));
      expiryColor = palette.warning;
    }
    final String visibilityLabel = record.isPublic
        ? s.sharesPublic
        : s.sharesPrivate;
    final Color visibilityColor = record.isPublic
        ? palette.primary
        : palette.textSecondary;
    final String fileCountLabel = s.shareFileCount(record.fsIds.length);
    final String link = record.displayUrl;
    final bool disabled = actionsLocked || busy != null;

    final ButtonStyle compactText = TextButton.styleFrom(
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      minimumSize: const Size(0, 34),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
    );

    return Container(
      key: ValueKey<String>('share-card-${record.shareId}'),
      padding: EdgeInsets.all(desktop ? 16 : 14),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.xl),
        border: Border.all(color: palette.border),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: palette.shadow.withValues(alpha: dark ? 0.24 : 0.04),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: dark ? 0.18 : 0.10),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(leadingIcon, size: 21, color: accent),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Tooltip(
                      message: displayPath,
                      waitDuration: const Duration(milliseconds: 400),
                      child: Text(
                        displayPath,
                        key: ValueKey<String>('share-path-${record.shareId}'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14.5,
                          height: 1.32,
                          fontWeight: FontWeight.w600,
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: <Widget>[
                        Icon(
                          Icons.link_rounded,
                          size: 14,
                          color: palette.textTertiary,
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Tooltip(
                            message: link.isEmpty ? '—' : link,
                            waitDuration: const Duration(milliseconds: 400),
                            child: Text(
                              link.isEmpty ? '—' : link,
                              key: ValueKey<String>(
                                'share-link-${record.shareId}',
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.8,
                                height: 1.35,
                                color: palette.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _ShareTag(
                key: ValueKey<String>('share-status-${record.shareId}'),
                label: statusLabel,
                color: statusColor,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 7,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              _ShareTag(
                key: ValueKey<String>('share-expiry-${record.shareId}'),
                label: expiryLabel,
                color: expiryColor,
                icon: Icons.schedule_rounded,
              ),
              _ShareTag(
                key: ValueKey<String>('share-visibility-${record.shareId}'),
                label: visibilityLabel,
                color: visibilityColor,
                icon: record.isPublic
                    ? Icons.public_rounded
                    : Icons.lock_outline_rounded,
              ),
              _ShareTag(
                key: ValueKey<String>('share-file-count-${record.shareId}'),
                label: fileCountLabel,
                color: palette.textSecondary,
                icon: Icons.insert_drive_file_outlined,
              ),
            ],
          ),
          const SizedBox(height: 9),
          Wrap(
            spacing: 15,
            runSpacing: 5,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              _ShareStat(
                icon: Icons.visibility_outlined,
                textKey: ValueKey<String>('share-view-count-${record.shareId}'),
                label: s.shareStatViews(record.viewCount),
                color: palette.textSecondary,
              ),
              _ShareStat(
                icon: Icons.download_outlined,
                textKey: ValueKey<String>(
                  'share-download-count-${record.shareId}',
                ),
                label: s.shareStatDownloads(record.downloadCountValue),
                color: palette.textSecondary,
              ),
              _ShareStat(
                icon: Icons.bookmark_add_outlined,
                textKey: ValueKey<String>('share-save-count-${record.shareId}'),
                label: s.shareStatSaves(record.transferCountValue),
                color: palette.textSecondary,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Divider(height: 14, color: palette.border.withValues(alpha: 0.65)),
          Wrap(
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 2,
            runSpacing: 2,
            children: <Widget>[
              TextButton.icon(
                key: ValueKey<String>('share-copy-link-${record.shareId}'),
                onPressed: disabled ? null : onCopyLink,
                style: compactText,
                icon: const Icon(Icons.link_rounded, size: 16),
                label: Text(s.shareCopyLink),
              ),
              TextButton.icon(
                key: ValueKey<String>('share-copy-pwd-${record.shareId}'),
                onPressed: disabled ? null : onCopyWithPwd,
                style: compactText,
                icon: busy == _ShareBusyKind.detail
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.key_rounded, size: 16),
                label: Text(s.shareCopyLinkPwd),
              ),
              TextButton.icon(
                key: ValueKey<String>('share-modify-expire-${record.shareId}'),
                onPressed: disabled ? null : onModifyExpire,
                style: compactText,
                icon: busy == _ShareBusyKind.modifyExpire
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.edit_calendar_outlined, size: 16),
                label: Text(s.shareModifyExpireAction),
              ),
              TextButton.icon(
                key: ValueKey<String>('share-cancel-${record.shareId}'),
                onPressed: disabled ? null : onCancel,
                style: compactText.copyWith(
                  foregroundColor: WidgetStateProperty.resolveWith<Color>(
                    (Set<WidgetState> states) =>
                        states.contains(WidgetState.disabled)
                        ? palette.textTertiary.withValues(alpha: 0.45)
                        : palette.danger,
                  ),
                ),
                icon: busy == _ShareBusyKind.cancel
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.link_off_rounded, size: 16),
                label: Text(s.shareCancelAction),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ShareTag extends StatelessWidget {
  const _ShareTag({
    super.key,
    required this.label,
    required this.color,
    this.icon,
  });

  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final bool dark = context.isDark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: dark ? 0.18 : 0.09),
        borderRadius: BorderRadius.circular(AppRadii.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (icon != null)
            Icon(icon, size: 12, color: color)
          else
            Container(
              width: 5,
              height: 5,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              height: 1.25,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _ShareStat extends StatelessWidget {
  const _ShareStat({
    required this.icon,
    required this.textKey,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final Key textKey;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(icon, size: 13.5, color: color),
        const SizedBox(width: 4),
        Text(
          label,
          key: textKey,
          style: TextStyle(
            fontSize: 11.3,
            height: 1.3,
            color: color,
            fontFeatures: AppTypography.tabular,
          ),
        ),
      ],
    );
  }
}

class _LoadMoreFooter extends StatelessWidget {
  const _LoadMoreFooter({
    required this.loading,
    required this.enabled,
    required this.onTap,
  });

  final bool loading;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    return Center(
      child: Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 10),
        child: TextButton.icon(
          key: const ValueKey<String>('shares-load-more-button'),
          onPressed: enabled && !loading ? onTap : null,
          icon: loading
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(
                  Icons.expand_more_rounded,
                  size: 18,
                  color: palette.primary,
                ),
          label: Text(loading ? s.sharesLoadingMore : s.sharesLoadMore),
          style: TextButton.styleFrom(
            foregroundColor: palette.primary,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            textStyle: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

class _SharesSkeleton extends StatelessWidget {
  const _SharesSkeleton({required this.desktop});

  final bool desktop;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return ListView.separated(
      key: const ValueKey<String>('shares-skeleton'),
      physics: const NeverScrollableScrollPhysics(),
      itemCount: 4,
      separatorBuilder: (BuildContext context, int index) =>
          const SizedBox(height: 10),
      itemBuilder: (BuildContext context, int index) {
        return Container(
          padding: EdgeInsets.all(desktop ? 16 : 14),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(AppRadii.xl),
            border: Border.all(color: palette.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const SkeletonBox(width: 40, height: 40, radius: 11),
                  const SizedBox(width: 11),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        SkeletonBox(
                          width: 190,
                          height: 13,
                          radius: 5,
                          strong: true,
                        ),
                        SizedBox(height: 8),
                        SkeletonBox(width: 140, height: 10, radius: 4),
                      ],
                    ),
                  ),
                  SizedBox(width: 8),
                  SkeletonBox(width: 50, height: 19, radius: 10),
                ],
              ),
              SizedBox(height: 12),
              SkeletonBox(width: 190, height: 10, radius: 4),
              SizedBox(height: 10),
              SkeletonBox(width: 230, height: 10, radius: 4),
              SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: const <Widget>[
                  SkeletonBox(width: 70, height: 24, radius: 8),
                  SizedBox(width: 8),
                  SkeletonBox(width: 100, height: 24, radius: 8),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ModifyExpireDialog extends ConsumerStatefulWidget {
  const _ModifyExpireDialog({required this.record});

  final ShareRecord record;

  @override
  ConsumerState<_ModifyExpireDialog> createState() =>
      _ModifyExpireDialogState();
}

class _ModifyExpireDialogState extends ConsumerState<_ModifyExpireDialog> {
  late int _selected;
  bool _submitting = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _selected = widget.record.isPermanent ? -1 : 7;
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final AppStrings s = AppStrings.of(context);
    setState(() {
      _submitting = true;
      _errorText = null;
    });
    try {
      final ShareExpireResult result = await ref
          .read(sharesProvider.notifier)
          .modifyExpire(
            shareIds: <String>[widget.record.shareId],
            days: _selected,
          );
      if (!mounted) return;
      Navigator.of(context).pop(result);
    } catch (error) {
      if (!mounted) return;
      final String message =
          error is CoreException && error.message.trim().isNotEmpty
          ? error.message.trim()
          : s.genericError;
      setState(() {
        _submitting = false;
        _errorText = message;
      });
    }
  }

  String _displayName(AppStrings s) {
    final String path = widget.record.typicalPath.trim();
    if (path.isNotEmpty) return path;
    final String link = widget.record.displayUrl;
    if (link.isNotEmpty) return link;
    return s.sharesUnnamed(widget.record.shareId);
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    return PopScope(
      canPop: !_submitting,
      child: AlertDialog(
        key: const ValueKey<String>('share-expire-dialog'),
        scrollable: true,
        icon: Icon(Icons.edit_calendar_outlined, color: palette.primary),
        title: Text(s.shareModifyTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              s.shareModifySubtitle(_displayName(s)),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.2,
                height: 1.5,
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final int days in kShareModifyDays)
                  ShareChoiceTile(
                    key: ValueKey<String>(
                      'share-expire-option-${days == -1 ? 'permanent' : '$days'}',
                    ),
                    label: days == -1 ? s.sharesPermanent : s.shareDays(days),
                    selected: _selected == days,
                    enabled: !_submitting,
                    onTap: () => setState(() => _selected = days),
                  ),
              ],
            ),
            if (_errorText != null) ...<Widget>[
              const SizedBox(height: 12),
              Container(
                key: const ValueKey<String>('share-expire-error'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: palette.dangerSoft,
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Icon(
                      Icons.error_outline_rounded,
                      size: 17,
                      color: palette.danger,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        _errorText!,
                        key: const ValueKey<String>('share-expire-error-text'),
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.45,
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('share-expire-cancel'),
            onPressed: _submitting ? null : () => Navigator.of(context).pop(),
            child: Text(s.actionCancel),
          ),
          FilledButton(
            key: const ValueKey<String>('share-expire-confirm'),
            onPressed: _submitting
                ? null
                : () {
                    unawaited(_submit());
                  },
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (_submitting) ...<Widget>[
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 8),
                ],
                Text(_submitting ? s.shareUpdating : s.shareExpireConfirm),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
