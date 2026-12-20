import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../shared/widgets/state_views.dart';
import '../auth/auth_controller.dart';
import 'backup_controller.dart';

/// Shows the expired backup-record cleanup dialog. The dialog owns its own
/// days input/acknowledgement/result state and its own header statistics
/// loading (independent from the page card's AsyncValue).
Future<void> showBackupRecordsCleanupDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    routeSettings: const RouteSettings(
      name: 'backup-records-cleanup-dialog',
    ),
    builder: (BuildContext dialogContext) =>
        const BackupRecordsCleanupDialog(),
  );
}

const String _kCleanupDialogRouteName = 'backup-records-cleanup-dialog';

/// Closes the cleanup dialog if the signed-in account changes or the session
/// logs out. Uses removeRoute so it also dismisses while a cleanup request is
/// busy (PopScope prevents ordinary back/barrier dismissal, not session
/// invalidation).
mixin _CleanupDialogAccountGuard<T extends ConsumerStatefulWidget>
    on ConsumerState<T> {
  String? _accountUid;
  bool _accountCaptured = false;
  bool _dismissScheduled = false;

  void guardCleanupDialogAccount(BuildContext context) {
    final AsyncValue<AuthUser?> auth = ref.watch(authControllerProvider);
    if (!_accountCaptured) {
      if (auth.hasValue) {
        _accountUid = auth.value?.uid;
        _accountCaptured = true;
      }
      return;
    }
    if (!auth.hasValue || auth.value?.uid == _accountUid) return;
    if (_dismissScheduled) return;
    _dismissScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final NavigatorState? navigator = Navigator.maybeOf(
        context,
        rootNavigator: true,
      );
      if (navigator == null || !navigator.mounted) return;
      final ModalRoute<dynamic>? route = ModalRoute.of(context);
      if (route != null &&
          route.isActive &&
          route.settings.name == _kCleanupDialogRouteName) {
        navigator.removeRoute(route);
        return;
      }
      navigator.popUntil(
        (Route<dynamic> candidate) =>
            candidate.settings.name != _kCleanupDialogRouteName,
      );
    });
  }
}

class BackupRecordsCleanupDialog extends ConsumerStatefulWidget {
  const BackupRecordsCleanupDialog({super.key});

  @override
  ConsumerState<BackupRecordsCleanupDialog> createState() =>
      _BackupRecordsCleanupDialogState();
}

class _BackupRecordsCleanupDialogState
    extends ConsumerState<BackupRecordsCleanupDialog>
    with _CleanupDialogAccountGuard<BackupRecordsCleanupDialog> {
  static const int _minDays = 1;
  static const int _maxDays = 36500;

  final TextEditingController _daysController = TextEditingController(
    text: '30',
  );
  bool _ack = false;
  bool _submitting = false;
  String? _submitError;
  BackupCleanupResult? _result;

  BackupRecordStats? _stats;
  bool _statsLoading = true;
  Object? _statsError;
  int _statsSeq = 0;

  @override
  void initState() {
    super.initState();
    _loadDialogStats();
  }

  @override
  void dispose() {
    _statsSeq++;
    _daysController.dispose();
    super.dispose();
  }

  String _errorMessage(Object error, AppStrings s) {
    if (error is CoreException) {
      final String message = error.message.trim();
      if (message.isNotEmpty) {
        return error.code == 'DEMO_UNAVAILABLE' ? s.demoCoreError : message;
      }
    }
    return s.genericError;
  }

  int? _validDays() {
    final int? parsed = int.tryParse(_daysController.text.trim());
    if (parsed == null || parsed < _minDays || parsed > _maxDays) return null;
    return parsed;
  }

  String? _daysError(AppStrings s) =>
      _validDays() == null ? s.backupRecordsCleanupDaysInvalid : null;

  String _daysTextForCopy(AppStrings s) {
    final int? valid = _validDays();
    if (valid != null) return '$valid';
    final String raw = _daysController.text.trim();
    return raw.isEmpty ? s.backupRecordsCleanupDaysPlaceholder : raw;
  }

  Future<void> _loadDialogStats() async {
    final int seq = ++_statsSeq;
    try {
      final BackupRecordStats next = await ref
          .read(backupRepositoryProvider)
          .getRecordStats();
      if (!mounted || seq != _statsSeq) return;
      setState(() {
        _stats = next;
        _statsLoading = false;
        _statsError = null;
      });
    } catch (error) {
      if (!mounted || seq != _statsSeq) return;
      setState(() {
        _statsLoading = false;
        _statsError = error;
      });
    }
  }

  void _retryStats() {
    if (_submitting) return;
    setState(() {
      _statsLoading = true;
      _statsError = null;
    });
    unawaited(_loadDialogStats());
  }

  void _onDaysChanged(String _) {
    if (_submitting) return;
    setState(() {
      if (_result != null) _result = null;
      if (_submitError != null) _submitError = null;
    });
  }

  void _setAck(bool value) {
    if (_submitting) return;
    setState(() {
      _ack = value;
      if (_submitError != null) _submitError = null;
    });
  }

  void _close() {
    if (_submitting) return;
    Navigator.of(context).pop();
  }

  Future<void> _confirm() async {
    if (_submitting) return;
    final int? days = _validDays();
    if (days == null || !_ack) return;
    final AppStrings s = AppStrings.of(context);
    setState(() {
      _submitting = true;
      _submitError = null;
      _result = null;
    });
    try {
      final BackupCleanupResult result = await ref
          .read(backupRecordStatsProvider.notifier)
          .cleanupRecords(days: days);
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _result = result;
        // Require a fresh acknowledgement for any subsequent cleanup.
        _ack = false;
        _submitError = null;
        // Refresh this dialog's independent header stats after cleanup.
        _statsLoading = true;
        _statsError = null;
      });
      unawaited(_loadDialogStats());
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _submitError = _errorMessage(error, s);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    guardCleanupDialogAccount(context);
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool dark = context.isDark;
    final bool narrow = MediaQuery.sizeOf(context).width < 520;
    final String? daysError = _daysError(s);
    final bool canConfirm = !_submitting && _ack && daysError == null;
    final String daysText = _daysTextForCopy(s);

    return PopScope(
      canPop: !_submitting,
      child: AlertDialog(
        key: const ValueKey<String>('backup-records-cleanup-dialog'),
        scrollable: true,
        insetPadding: EdgeInsets.symmetric(
          horizontal: narrow ? 12 : 40,
          vertical: 24,
        ),
        constraints: const BoxConstraints(maxWidth: 560),
        icon: Icon(Icons.cleaning_services_outlined, color: palette.danger),
        title: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(child: Text(s.backupRecordsCleanupTitle)),
            IconButton(
              key: const ValueKey<String>('backup-records-cleanup-close'),
              tooltip: s.actionClose,
              onPressed: _submitting ? null : _close,
              icon: const Icon(Icons.close_rounded, size: 20),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _buildHeaderStats(context, s, palette),
              const SizedBox(height: 11),
              Text(
                s.backupRecordsCleanupIntro,
                style: TextStyle(
                  fontSize: 12.2,
                  height: 1.45,
                  color: palette.textSecondary,
                ),
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: palette.dangerSoft.withValues(
                    alpha: dark ? 0.5 : 0.75,
                  ),
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  border: Border.all(
                    color: palette.danger.withValues(alpha: 0.38),
                  ),
                ),
                child: Text(
                  s.backupRecordsCleanupWarning(daysText),
                  key: const ValueKey<String>(
                    'backup-records-cleanup-warning',
                  ),
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.5,
                    fontWeight: FontWeight.w600,
                    color: palette.danger,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey<String>('backup-records-cleanup-days'),
                controller: _daysController,
                enabled: !_submitting,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                onChanged: _onDaysChanged,
                decoration: InputDecoration(
                  labelText: s.backupRecordsCleanupDaysLabel,
                  suffixText: s.backupRecordsCleanupDaysSuffix,
                  helperText: s.backupRecordsCleanupDaysHelper(daysText),
                  helperMaxLines: 2,
                  errorText: daysError,
                  errorMaxLines: 2,
                  prefixIcon: const Icon(Icons.event_busy_outlined, size: 18),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  SizedBox(
                    width: 32,
                    height: 30,
                    child: Checkbox(
                      key: const ValueKey<String>(
                        'backup-records-cleanup-ack',
                      ),
                      value: _ack,
                      onChanged: _submitting
                          ? null
                          : (bool? value) => _setAck(value ?? false),
                      activeColor: palette.danger,
                      checkColor: Colors.white,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _submitting ? null : () => _setAck(!_ack),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 5, bottom: 5),
                        child: Text(
                          s.backupRecordsCleanupAckLabel,
                          style: TextStyle(
                            fontSize: 12.4,
                            height: 1.45,
                            fontWeight: FontWeight.w600,
                            color: palette.textPrimary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              if (_submitError != null) ...<Widget>[
                const SizedBox(height: 10),
                Container(
                  key: const ValueKey<String>('backup-records-cleanup-error'),
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: palette.dangerSoft.withValues(
                      alpha: dark ? 0.5 : 0.75,
                    ),
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                    border: Border.all(
                      color: palette.danger.withValues(alpha: 0.35),
                    ),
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
                          _submitError!,
                          key: const ValueKey<String>(
                            'backup-records-cleanup-error-text',
                          ),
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
              if (_result != null) ...<Widget>[
                const SizedBox(height: 10),
                Container(
                  key: const ValueKey<String>(
                    'backup-records-cleanup-result-box',
                  ),
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: palette.successSoft.withValues(
                      alpha: dark ? 0.4 : 0.65,
                    ),
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                    border: Border.all(
                      color: palette.success.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        s.backupRecordsCleanupResultTitle,
                        style: TextStyle(
                          fontSize: 11.8,
                          fontWeight: FontWeight.w700,
                          color: palette.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        s.backupRecordsCleanupResult(
                          _result!.uploadDeleted,
                          _result!.downloadDeleted,
                          _result!.snapshotDeleted,
                        ),
                        key: const ValueKey<String>(
                          'backup-records-cleanup-result',
                        ),
                        style: TextStyle(
                          fontSize: 12.2,
                          height: 1.45,
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('backup-records-cleanup-cancel'),
            onPressed: _submitting ? null : _close,
            child: Text(s.backupRecordsCleanupCancel),
          ),
          FilledButton(
            key: const ValueKey<String>('backup-records-cleanup-confirm'),
            style: FilledButton.styleFrom(
              backgroundColor: palette.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: canConfirm ? () => unawaited(_confirm()) : null,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (_submitting) ...<Widget>[
                  const Icon(Icons.hourglass_top_rounded, size: 16),
                  const SizedBox(width: 6),
                ],
                Text(
                  _submitting
                      ? s.backupRecordsCleanupSubmitting
                      : s.backupRecordsCleanupConfirm,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderStats(
    BuildContext context,
    AppStrings s,
    AppPalette palette,
  ) {
    if (_statsLoading) {
      return Container(
        key: const ValueKey<String>('backup-records-cleanup-stats'),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: palette.surfaceSubtle,
          borderRadius: BorderRadius.circular(AppRadii.md),
          border: Border.all(color: palette.border.withValues(alpha: 0.75)),
        ),
        child: Column(
          key: const ValueKey<String>(
            'backup-records-cleanup-stats-loading',
          ),
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: const <Widget>[
                Expanded(child: SkeletonBox(height: 34, radius: 9)),
                SizedBox(width: 8),
                Expanded(child: SkeletonBox(height: 34, radius: 9)),
                SizedBox(width: 8),
                Expanded(child: SkeletonBox(height: 34, radius: 9)),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Icon(
                  Icons.hourglass_empty_rounded,
                  size: 14,
                  color: palette.textTertiary,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    s.backupRecordsCleanupStatsLoading,
                    style: TextStyle(
                      fontSize: 10.8,
                      color: palette.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }
    if (_statsError != null) {
      return Container(
        key: const ValueKey<String>('backup-records-cleanup-stats'),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: palette.surfaceSubtle,
          borderRadius: BorderRadius.circular(AppRadii.md),
          border: Border.all(color: palette.border.withValues(alpha: 0.75)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(Icons.cloud_off_rounded, size: 17, color: palette.danger),
                const SizedBox(width: 7),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        s.backupRecordsCleanupStatsErrorTitle,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: palette.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _errorMessage(_statsError!, s),
                        key: const ValueKey<String>(
                          'backup-records-cleanup-stats-error-text',
                        ),
                        style: TextStyle(
                          fontSize: 11.4,
                          height: 1.42,
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 7),
            OutlinedButton.icon(
              key: const ValueKey<String>(
                'backup-records-cleanup-stats-retry',
              ),
              onPressed: _submitting ? null : _retryStats,
              icon: const Icon(Icons.refresh_rounded, size: 15),
              label: Text(s.backupRetryAction),
            ),
          ],
        ),
      );
    }
    final BackupRecordStats stats =
        _stats ??
        const BackupRecordStats(uploadCount: 0, downloadCount: 0, snapshotCount: 0);
    return Container(
      key: const ValueKey<String>('backup-records-cleanup-stats'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: palette.surfaceSubtle,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: palette.border.withValues(alpha: 0.75)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            s.backupRecordsCleanupStatsTitle,
            style: TextStyle(
              fontSize: 11.8,
              fontWeight: FontWeight.w700,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: 7),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              _CleanupCountTile(
                label: s.backupRecordsUploadLabel,
                value: stats.uploadCount,
                valueKey: 'backup-records-cleanup-upload-count',
              ),
              _CleanupCountTile(
                label: s.backupRecordsDownloadLabel,
                value: stats.downloadCount,
                valueKey: 'backup-records-cleanup-download-count',
              ),
              _CleanupCountTile(
                label: s.backupRecordsSnapshotLabel,
                value: stats.snapshotCount,
                valueKey: 'backup-records-cleanup-snapshot-count',
              ),
              _CleanupCountTile(
                label: s.backupRecordsTotalLabel,
                value: stats.total,
                valueKey: 'backup-records-cleanup-total-count',
                emphasize: true,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CleanupCountTile extends StatelessWidget {
  const _CleanupCountTile({
    required this.label,
    required this.value,
    required this.valueKey,
    this.emphasize = false,
  });

  final String label;
  final int value;
  final String valueKey;
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Container(
      width: 112,
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: palette.border.withValues(alpha: 0.65)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10.3,
              height: 1.3,
              color: palette.textTertiary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '$value',
            key: ValueKey<String>(valueKey),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13.5,
              height: 1.25,
              fontWeight: FontWeight.w700,
              color: emphasize ? palette.primary : palette.textPrimary,
              fontFeatures: AppTypography.tabular,
            ),
          ),
        ],
      ),
    );
  }
}
