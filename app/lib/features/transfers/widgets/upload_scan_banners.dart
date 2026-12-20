import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/utils/app_formatters.dart';
import '../../../data/models.dart';
import '../../../shared/widgets/app_snackbar.dart';
import '../upload_scan_controller.dart';

/// Top-of-tab scan tracker for folder uploads. Shows progress for active scans
/// and dismissible result/error cards; auto-disposes with [uploadScansProvider].
class UploadScanBanners extends ConsumerWidget {
  const UploadScanBanners({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<UploadScanItem> scans = ref.watch(uploadScansProvider);
    if (scans.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (final UploadScanItem scan in scans)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: _UploadScanCard(
                key: ValueKey<String>('upload-scan-card-${scan.scanTaskId}'),
                scan: scan,
              ),
            ),
        ],
      ),
    );
  }
}

class _UploadScanCard extends ConsumerWidget {
  const _UploadScanCard({super.key, required this.scan});

  final UploadScanItem scan;

  Future<void> _cancel(
    BuildContext context,
    WidgetRef ref,
    AppStrings s,
  ) async {
    try {
      await ref.read(uploadScansProvider.notifier).cancelScan(scan.scanTaskId);
      if (context.mounted) {
        AppSnackBar.show(context, s.uploadScanCancelledToast);
      }
    } catch (error) {
      if (!context.mounted) return;
      final String message =
          error is CoreException && error.message.trim().isNotEmpty
          ? error.message.trim()
          : s.genericError;
      AppSnackBar.show(context, message, isError: true);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool dark = context.isDark;
    final String id = scan.scanTaskId;
    final Color accent = switch (scan.phase) {
      UploadScanPhase.scanning => palette.teal,
      UploadScanPhase.completed => palette.success,
      UploadScanPhase.failed => palette.danger,
      UploadScanPhase.cancelled => palette.textSecondary,
      UploadScanPhase.error => palette.danger,
    };
    final String size = AppFormatters.bytes(scan.totalSize);
    final String? errorText = scan.errorMessage?.trim();

    final Widget leading;
    if (scan.phase == UploadScanPhase.scanning) {
      leading = SizedBox(
        width: 18,
        height: 18,
        child: CircularProgressIndicator(strokeWidth: 2, color: accent),
      );
    } else {
      final IconData icon = switch (scan.phase) {
        UploadScanPhase.completed => Icons.check_circle_rounded,
        UploadScanPhase.failed => Icons.error_rounded,
        UploadScanPhase.cancelled => Icons.cancel_rounded,
        UploadScanPhase.error => Icons.sync_problem_rounded,
        UploadScanPhase.scanning => Icons.sync_rounded,
      };
      leading = Icon(icon, size: 19, color: accent);
    }

    Widget? primaryText;
    Widget? secondaryError;
    switch (scan.phase) {
      case UploadScanPhase.scanning:
        primaryText = Text(
          s.uploadScanProgress(
            scan.scannedFiles,
            scan.createdTasks,
            scan.skippedDuplicates,
            size,
          ),
          key: ValueKey<String>('upload-scan-progress-$id'),
          style: TextStyle(
            fontSize: 11.8,
            height: 1.42,
            color: palette.textSecondary,
          ),
        );
        if (errorText != null && errorText.isNotEmpty) {
          secondaryError = Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              errorText,
              key: ValueKey<String>('upload-scan-warning-$id'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                height: 1.35,
                color: palette.warning,
              ),
            ),
          );
        }
      case UploadScanPhase.completed:
        primaryText = Text(
          s.uploadScanCompleted(
            scan.scannedFiles,
            scan.createdTasks,
            scan.skippedDuplicates,
            size,
          ),
          key: ValueKey<String>('upload-scan-result-$id'),
          style: TextStyle(
            fontSize: 11.8,
            height: 1.42,
            color: palette.textSecondary,
          ),
        );
      case UploadScanPhase.failed:
        primaryText = Text(
          s.uploadScanFailed,
          key: ValueKey<String>('upload-scan-result-$id'),
          style: TextStyle(
            fontSize: 11.8,
            height: 1.42,
            color: palette.textSecondary,
          ),
        );
      case UploadScanPhase.cancelled:
        primaryText = Text(
          s.uploadScanCancelled,
          key: ValueKey<String>('upload-scan-result-$id'),
          style: TextStyle(
            fontSize: 11.8,
            height: 1.42,
            color: palette.textSecondary,
          ),
        );
      case UploadScanPhase.error:
        final String raw = scan.rawStatus.trim().toLowerCase();
        final String fallback =
            raw.isEmpty ||
                raw == 'scanning' ||
                raw == 'completed' ||
                raw == 'failed' ||
                raw == 'cancelled'
            ? s.uploadScanPollingFailed
            : s.uploadScanUnknownStatus(scan.rawStatus);
        primaryText = Text(
          (errorText != null && errorText.isNotEmpty) ? errorText : fallback,
          key: ValueKey<String>('upload-scan-error-$id'),
          style: TextStyle(
            fontSize: 11.8,
            height: 1.42,
            fontWeight: FontWeight.w500,
            color: palette.danger,
          ),
        );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: accent.withValues(alpha: 0.32)),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: palette.shadow.withValues(alpha: dark ? 0.20 : 0.035),
            blurRadius: 14,
            offset: const Offset(0, 4),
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
              Padding(padding: const EdgeInsets.only(top: 1), child: leading),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      scan.folderName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.8,
                        height: 1.3,
                        fontWeight: FontWeight.w700,
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      s.uploadScanTarget(scan.remoteFolder),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.8,
                        height: 1.35,
                        color: palette.textTertiary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    primaryText,
                    ?secondaryError,
                  ],
                ),
              ),
              if (scan.canDismiss)
                IconButton(
                  key: ValueKey<String>('upload-scan-dismiss-$id'),
                  tooltip: s.uploadScanDismiss,
                  onPressed: () =>
                      ref.read(uploadScansProvider.notifier).dismissScan(id),
                  icon: Icon(
                    Icons.close_rounded,
                    size: 17,
                    color: palette.textTertiary,
                  ),
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(
                    width: 30,
                    height: 30,
                  ),
                  padding: EdgeInsets.zero,
                ),
            ],
          ),
          if (scan.canRetry || scan.canCancel) ...<Widget>[
            const SizedBox(height: 4),
            Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 4,
              runSpacing: 4,
              children: <Widget>[
                if (scan.canRetry)
                  TextButton.icon(
                    key: ValueKey<String>('upload-scan-retry-$id'),
                    onPressed: scan.cancelling
                        ? null
                        : () => ref
                              .read(uploadScansProvider.notifier)
                              .retryScan(id),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      minimumSize: const Size(0, 32),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      textStyle: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    icon: const Icon(Icons.refresh_rounded, size: 15),
                    label: Text(s.uploadScanRetry),
                  ),
                if (scan.canCancel)
                  TextButton.icon(
                    key: ValueKey<String>('upload-scan-cancel-$id'),
                    onPressed: scan.cancelling
                        ? null
                        : () {
                            unawaited(_cancel(context, ref, s));
                          },
                    style: TextButton.styleFrom(
                      foregroundColor: palette.danger,
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      minimumSize: const Size(0, 32),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      textStyle: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    icon: scan.cancelling
                        ? const SizedBox(
                            width: 13,
                            height: 13,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.stop_circle_outlined, size: 15),
                    label: Text(
                      scan.cancelling
                          ? s.uploadScanCancelling
                          : s.uploadScanCancel,
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
