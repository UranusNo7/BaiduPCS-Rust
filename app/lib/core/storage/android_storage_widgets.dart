import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/widgets/app_snackbar.dart';
import '../l10n/app_strings.dart';
import '../theme/app_palette.dart';
import '../theme/app_tokens.dart';
import 'android_storage_controller.dart';

/// Root-level modal prompt for the Android public-download permission/bootstrap.
///
/// It is mounted in `MaterialApp.builder` above every route (login or shell) so
/// the first launch can ask for storage access without touching the forbidden
/// shell/animation files. On non-Android hosts or when the controller is
/// disabled it returns [child] unchanged and never invokes a platform channel.
class AndroidStoragePermissionHost extends ConsumerStatefulWidget {
  const AndroidStoragePermissionHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AndroidStoragePermissionHost> createState() =>
      _AndroidStoragePermissionHostState();
}

class _AndroidStoragePermissionHostState
    extends ConsumerState<AndroidStoragePermissionHost> {
  bool _dialogOpen = false;
  bool _dismissed = false;
  bool _operating = false;

  Future<void> _requestPermission() async {
    if (_operating) return;
    setState(() {
      _operating = true;
      _dialogOpen = true;
    });
    AndroidStorageState result;
    try {
      result = await ref
          .read(androidStorageControllerProvider.notifier)
          .requestPermission();
    } catch (_) {
      result = ref.read(androidStorageControllerProvider);
    }
    if (!mounted) return;
    final bool stillNeedsDialog =
        !result.isReady &&
        result.status != AndroidStorageStatus.disabled;
    setState(() {
      _operating = false;
      _dialogOpen = stillNeedsDialog && _dialogOpen;
    });
    _showSuccessIfMigrated(result);
  }

  Future<void> _retry() async {
    if (_operating) return;
    setState(() {
      _operating = true;
      _dialogOpen = true;
    });
    AndroidStorageState result;
    try {
      result = await ref.read(androidStorageControllerProvider.notifier).retry();
    } catch (_) {
      result = ref.read(androidStorageControllerProvider);
    }
    if (!mounted) return;
    final bool stillNeedsDialog =
        !result.isReady &&
        result.status != AndroidStorageStatus.disabled;
    setState(() {
      _operating = false;
      _dialogOpen = stillNeedsDialog && _dialogOpen;
    });
    _showSuccessIfMigrated(result);
  }

  void _showSuccessIfMigrated(AndroidStorageState result) {
    if (!mounted || !result.isReady || !result.migrated) return;
    AppSnackBar.show(context, AppStrings.of(context).androidStorageReadySnack);
  }

  void _later() {
    setState(() {
      _dismissed = true;
      _dialogOpen = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final bool enabled = ref.watch(androidStorageEnabledProvider);
    if (!enabled) return widget.child;
    final AndroidStorageState state = ref.watch(androidStorageControllerProvider);
    final bool autoOpen =
        !_dismissed &&
        !_operating &&
        (state.needsPermission || state.hasError);
    final bool visible =
        state.enabled &&
        !state.isReady &&
        !state.isBusy &&
        ((_dialogOpen && _operating) || autoOpen || (_dialogOpen && (state.needsPermission || state.hasError)));
    // During an in-flight request/retry the dialog stays open even though the
    // state is busy; after the await completes it closes on ready or stays for
    // denied/error feedback.
    final bool keepForBusy =
        _dialogOpen &&
        _operating &&
        state.status != AndroidStorageStatus.disabled &&
        !state.isReady;
    final bool show = visible || keepForBusy;
    if (!show) return widget.child;

    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool busy = _operating || state.isBusy;
    final bool hasError = state.hasError;
    final bool permissionRequestFailed = state.permissionRequestFailed;
    final bool permissionAction = state.needsPermission || permissionRequestFailed;
    final String primaryLabel;
    if (state.needsPermission) {
      primaryLabel = state.permissionDenied
          ? s.androidStorageRetryGrant
          : s.androidStorageGrant;
    } else if (permissionRequestFailed) {
      primaryLabel = s.androidStorageRetryGrant;
    } else if (hasError) {
      primaryLabel = s.androidStorageRetry;
    } else {
      primaryLabel = s.androidStorageGrant;
    }
    final String busyLabel = switch (state.status) {
      AndroidStorageStatus.requestingPermission => s.androidStorageRequesting,
      AndroidStorageStatus.preparing => s.androidStoragePreparing,
      AndroidStorageStatus.checking => s.androidStorageChecking,
      _ => _operating ? s.androidStorageRequesting : s.androidStorageChecking,
    };
    VoidCallback? primaryAction;
    if (!busy) {
      if (permissionAction) {
        primaryAction = () => unawaited(_requestPermission());
      } else if (hasError) {
        primaryAction = () => unawaited(_retry());
      }
    }

    final Widget dialog = AlertDialog(
      key: const ValueKey<String>('android-storage-permission-dialog'),
      insetPadding: EdgeInsets.zero,
      scrollable: true,
      icon: Icon(
        hasError
            ? Icons.folder_off_outlined
            : Icons.folder_shared_outlined,
        color: hasError ? palette.danger : palette.primary,
      ),
      title: Text(
        hasError
            ? s.androidStorageErrorTitle
            : s.androidStoragePermissionTitle,
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (hasError) ...<Widget>[
              Text(
                state.errorMessage ?? s.genericError,
                key: const ValueKey<String>('android-storage-dialog-error'),
                style: TextStyle(
                  fontSize: 13,
                  height: 1.5,
                  color: palette.danger,
                ),
              ),
            ] else
              Text(
                s.androidStoragePermissionBody,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.55,
                  color: palette.textSecondary,
                ),
              ),
            if (state.needsPermission && state.permissionDenied) ...<Widget>[
              const SizedBox(height: AppSpacing.md),
              Text(
                s.androidStoragePermissionDenied,
                key: const ValueKey<String>(
                  'android-storage-permission-denied',
                ),
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.5,
                  fontWeight: FontWeight.w600,
                  color: palette.danger,
                ),
              ),
            ],
            if (busy) ...<Widget>[
              const SizedBox(height: AppSpacing.md),
              Row(
                children: <Widget>[
                  SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: palette.primary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      busyLabel,
                      key: const ValueKey<String>('android-storage-busy-label'),
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.4,
                        color: palette.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('android-storage-later-button'),
          onPressed: busy ? null : _later,
          child: Text(s.androidStorageLater),
        ),
        FilledButton(
          key: const ValueKey<String>('android-storage-primary-button'),
          onPressed: busy ? null : primaryAction,
          child: Text(primaryLabel),
        ),
      ],
    );

    return Stack(
      children: <Widget>[
        widget.child,
        const Positioned.fill(
          child: ModalBarrier(dismissible: false, color: Color(0x99000000)),
        ),
        Positioned.fill(
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: dialog,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Settings-page status/retry notice for the Android public Download folder.
/// Renders only when the Android integration is enabled (real Android + Core,
/// or an explicit widget-test override); old/non-Android settings are unchanged.
class AndroidStorageSettingsNotice extends ConsumerWidget {
  const AndroidStorageSettingsNotice({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool enabled = ref.watch(androidStorageEnabledProvider);
    if (!enabled) return const SizedBox.shrink();
    final AndroidStorageState state = ref.watch(androidStorageControllerProvider);
    if (!state.enabled) return const SizedBox.shrink();
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool busy = state.isBusy;
    final bool permissionRequestFailed = state.permissionRequestFailed;

    String? actionKey;
    String? actionLabel;
    Future<AndroidStorageState> Function()? action;
    if (state.needsPermission) {
      actionKey = 'android-storage-settings-authorize';
      actionLabel = state.permissionDenied
          ? s.androidStorageRetryGrant
          : s.androidStorageAuthorize;
      action = () => ref
          .read(androidStorageControllerProvider.notifier)
          .requestPermission();
    } else if (state.hasError) {
      actionKey = 'android-storage-settings-retry';
      actionLabel = permissionRequestFailed
          ? s.androidStorageRetryGrant
          : s.androidStorageRetry;
      action = permissionRequestFailed
          ? () => ref
                .read(androidStorageControllerProvider.notifier)
                .requestPermission()
          : () => ref.read(androidStorageControllerProvider.notifier).retry();
    }

    final Color accent = state.hasError
        ? palette.danger
        : (state.isReady ? palette.success : palette.primary);

    return Container(
      key: const ValueKey<String>('android-storage-settings-notice'),
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: accent.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                state.isReady
                    ? Icons.folder_shared_outlined
                    : (state.hasError
                          ? Icons.folder_off_outlined
                          : Icons.folder_special_outlined),
                size: 17,
                color: accent,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  s.androidStorageSettingsTitle,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: palette.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (busy) ...<Widget>[
            Row(
              children: <Widget>[
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: accent,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    state.status == AndroidStorageStatus.requestingPermission
                        ? s.androidStorageRequesting
                        : (state.status == AndroidStorageStatus.preparing
                              ? s.androidStoragePreparing
                              : s.androidStorageChecking),
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.45,
                      color: palette.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ] else if (state.isReady) ...<Widget>[
            Text(
              s.androidStorageReadyHint,
              style: TextStyle(
                fontSize: 12,
                height: 1.5,
                color: palette.textSecondary,
              ),
            ),
            if (state.publicDirectory != null &&
                state.publicDirectory!.isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                s.androidStoragePublicFolderPath(state.publicDirectory!),
                key: const ValueKey<String>('android-storage-public-path'),
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.45,
                  color: palette.textTertiary,
                ),
              ),
            ],
          ] else if (state.hasError) ...<Widget>[
            Text(
              state.errorMessage ?? s.genericError,
              key: const ValueKey<String>('android-storage-settings-error'),
              style: TextStyle(
                fontSize: 12,
                height: 1.5,
                color: palette.danger,
              ),
            ),
          ] else ...<Widget>[
            Text(
              s.androidStoragePermissionNeededHint,
              style: TextStyle(
                fontSize: 12,
                height: 1.5,
                color: palette.textSecondary,
              ),
            ),
            if (state.needsPermission && state.permissionDenied) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                s.androidStoragePermissionDenied,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.45,
                  fontWeight: FontWeight.w600,
                  color: palette.danger,
                ),
              ),
            ],
          ],
          if (actionKey != null && actionLabel != null && action != null) ...<Widget>[
            const SizedBox(height: AppSpacing.sm),
            OutlinedButton(
              key: ValueKey<String>(actionKey),
              onPressed: busy
                  ? null
                  : () {
                      unawaited(action!());
                    },
              child: Text(actionLabel),
            ),
          ],
        ],
      ),
    );
  }
}
