import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models.dart';
import 'backup_advanced_fields.dart';
import 'backup_controller.dart';

/// Opens the edit dialog for an existing auto-backup config. Returns the
/// updated config when Core accepted the patch (dialog closes), or `null` when
/// cancelled.
Future<BackupConfig?> showBackupEditDialog(
  BuildContext context, {
  required BackupConfig config,
  required bool hasEncryptionKey,
}) {
  return showDialog<BackupConfig>(
    context: context,
    barrierDismissible: false,
    builder: (BuildContext dialogContext) => BackupEditDialog(
      config: config,
      hasEncryptionKey: hasEncryptionKey,
    ),
  );
}

class BackupEditDialog extends ConsumerStatefulWidget {
  const BackupEditDialog({
    super.key,
    required this.config,
    required this.hasEncryptionKey,
  });

  final BackupConfig config;
  final bool hasEncryptionKey;

  @override
  ConsumerState<BackupEditDialog> createState() => _BackupEditDialogState();
}

class _BackupEditDialogState extends ConsumerState<BackupEditDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _localController;
  late final TextEditingController _remoteController;
  late final BackupAdvancedDraft _advanced;
  bool _submitting = false;
  String? _submitError;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.config.name);
    _localController = TextEditingController(text: widget.config.localPath);
    _remoteController = TextEditingController(text: widget.config.remotePath);
    _advanced = BackupAdvancedDraft.edit(widget.config);
    _advanced.addListener(_onAdvancedChanged);
  }

  void _onAdvancedChanged() {
    if (!mounted) return;
    setState(() => _submitError = null);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _localController.dispose();
    _remoteController.dispose();
    _advanced.removeListener(_onAdvancedChanged);
    _advanced.dispose();
    super.dispose();
  }

  bool get _nameChanged =>
      _nameController.text.trim() != widget.config.name.trim();
  bool get _localChanged =>
      _localController.text.trim() != widget.config.localPath.trim();
  bool get _remoteChanged =>
      _remoteController.text.trim() != widget.config.remotePath.trim();
  bool get _hasChanges =>
      _nameChanged || _localChanged || _remoteChanged || _advanced.hasChanges;

  String? _nameError(AppStrings s) {
    if (!_nameChanged) return null;
    return _nameController.text.trim().isEmpty
        ? s.backupCreateNameRequired
        : null;
  }

  String? _localError(AppStrings s) {
    if (!_localChanged) return null;
    final String local = _localController.text.trim();
    if (local.isEmpty) return s.backupCreateLocalRequired;
    if (!RegExp(r'^(/|[A-Za-z]:[\\/]|\\\\)').hasMatch(local)) {
      return s.backupCreateLocalInvalid;
    }
    return null;
  }

  String? _remoteError(AppStrings s) {
    if (!_remoteChanged) return null;
    final String remote = _remoteController.text.trim();
    if (remote.isEmpty) return s.backupCreateRemoteRequired;
    if (!remote.startsWith('/')) return s.backupCreateRemoteInvalid;
    return null;
  }

  BackupConfigPatch _buildPatch() {
    return BackupConfigPatch(
      name: _nameChanged ? _nameController.text.trim() : null,
      localPath: _localChanged ? _localController.text.trim() : null,
      remotePath: _remoteChanged ? _remoteController.text.trim() : null,
      watchConfig: _advanced.watchPatch,
      pollConfig: _advanced.pollPatch,
      filterConfig: _advanced.filterPatch,
      uploadConflictStrategy: _advanced.uploadStrategyPatch,
      downloadConflictStrategy: _advanced.downloadStrategyPatch,
      syncConflictStrategy: _advanced.syncStrategyPatch,
      syncInitMode: _advanced.syncInitModePatch,
    );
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

  String _directionLabel(BackupDirection direction, AppStrings s) {
    return switch (direction) {
      BackupDirection.upload => s.backupDirUpload,
      BackupDirection.download => s.backupDirDownload,
      BackupDirection.sync => s.backupDirSync,
      BackupDirection.unknown => s.backupDirUnknown(
        widget.config.rawDirection,
      ),
    };
  }

  IconData _directionIcon(BackupDirection direction) {
    return switch (direction) {
      BackupDirection.upload => Icons.cloud_upload_outlined,
      BackupDirection.download => Icons.cloud_download_outlined,
      BackupDirection.sync => Icons.sync_rounded,
      BackupDirection.unknown => Icons.help_outline_rounded,
    };
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final AppStrings s = AppStrings.of(context);
    final String? nameError = _nameError(s);
    final String? localError = _localError(s);
    final String? remoteError = _remoteError(s);
    final bool advancedError = _advanced.hasBlockingError(s);
    if (advancedError) _advanced.expand();
    if (nameError != null ||
        localError != null ||
        remoteError != null ||
        advancedError) {
      setState(() => _submitError = null);
      return;
    }
    final BackupConfigPatch patch = _buildPatch();
    if (patch.isEmpty) return;
    setState(() {
      _submitting = true;
      _submitError = null;
    });
    try {
      final BackupConfig? updated = await ref
          .read(backupConfigsProvider.notifier)
          .updateConfig(widget.config.id, patch);
      if (!mounted) return;
      if (updated == null) {
        setState(() => _submitting = false);
        return;
      }
      Navigator.of(context).pop(updated);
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
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool dark = context.isDark;
    final bool narrow = MediaQuery.sizeOf(context).width < 520;
    final String? nameError = _nameError(s);
    final String? localError = _localError(s);
    final String? remoteError = _remoteError(s);
    final bool advancedError = _advanced.hasBlockingError(s);
    final bool canSave =
        !_submitting &&
        _hasChanges &&
        nameError == null &&
        localError == null &&
        remoteError == null &&
        !advancedError;
    final bool encryptOn = widget.config.encryptEnabled;

    return PopScope(
      canPop: !_submitting,
      child: AlertDialog(
        key: const ValueKey<String>('backup-edit-dialog'),
        scrollable: true,
        insetPadding: EdgeInsets.symmetric(
          horizontal: narrow ? 12 : 40,
          vertical: 24,
        ),
        constraints: const BoxConstraints(maxWidth: 580),
        icon: Icon(Icons.edit_note_rounded, color: palette.primary),
        title: Text(s.backupEditTitle),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                s.backupEditSubtitle,
                style: TextStyle(
                  fontSize: 12.2,
                  height: 1.5,
                  color: palette.textSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                key: const ValueKey<String>('backup-edit-name-field'),
                controller: _nameController,
                enabled: !_submitting,
                onChanged: (_) => setState(() => _submitError = null),
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: s.backupCreateNameLabel,
                  hintText: s.backupCreateNameHint,
                  errorText: nameError,
                  prefixIcon: const Icon(
                    Icons.drive_file_rename_outline,
                    size: 18,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                key: const ValueKey<String>('backup-edit-local-path-field'),
                controller: _localController,
                enabled: !_submitting,
                onChanged: (_) => setState(() => _submitError = null),
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: s.backupCreateLocalLabel,
                  hintText: s.backupCreateLocalHint,
                  errorText: localError,
                  prefixIcon: const Icon(Icons.folder_outlined, size: 18),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                key: const ValueKey<String>('backup-edit-remote-path-field'),
                controller: _remoteController,
                enabled: !_submitting,
                onChanged: (_) => setState(() => _submitError = null),
                textInputAction: TextInputAction.done,
                onSubmitted: (_) {
                  if (!_submitting) unawaited(_submit());
                },
                decoration: InputDecoration(
                  labelText: s.backupCreateRemoteLabel,
                  hintText: s.backupCreateRemoteHint,
                  errorText: remoteError,
                  prefixIcon: const Icon(Icons.cloud_outlined, size: 18),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Container(
                key: const ValueKey<String>('backup-edit-paths-note'),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: palette.warningSoft.withValues(
                    alpha: dark ? 0.5 : 0.75,
                  ),
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Icon(
                      Icons.info_outline_rounded,
                      size: 15,
                      color: palette.warning,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        s.backupEditPathsNote,
                        style: TextStyle(
                          fontSize: 10.8,
                          height: 1.4,
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Container(
                key: const ValueKey<String>('backup-edit-direction-readonly'),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: palette.surfaceSubtle,
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  border: Border.all(
                    color: palette.border.withValues(alpha: 0.8),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Icon(
                      _directionIcon(widget.config.direction),
                      size: 18,
                      color: palette.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            s.backupCreateDirectionLabel,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: palette.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            _directionLabel(widget.config.direction, s),
                            key: const ValueKey<String>(
                              'backup-edit-direction-value',
                            ),
                            style: TextStyle(
                              fontSize: 11.8,
                              fontWeight: FontWeight.w600,
                              color: palette.primary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Icon(
                                Icons.lock_outline_rounded,
                                size: 13,
                                color: palette.textSecondary,
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  s.backupEditDirectionLockedHint,
                                  style: TextStyle(
                                    fontSize: 10.7,
                                    height: 1.35,
                                    color: palette.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Container(
                key: const ValueKey<String>('backup-edit-encrypt-readonly'),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: palette.surfaceSubtle,
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  border: Border.all(
                    color: palette.border.withValues(alpha: 0.8),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Icon(
                      encryptOn
                          ? Icons.lock_outline_rounded
                          : Icons.lock_open_outlined,
                      size: 18,
                      color: encryptOn
                          ? palette.primary
                          : palette.textSecondary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            s.backupCreateEncryptLabel,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: palette.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            encryptOn
                                ? s.backupEditEncryptOn
                                : s.backupEditEncryptOff,
                            key: const ValueKey<String>(
                              'backup-edit-encrypt-value',
                            ),
                            style: TextStyle(
                              fontSize: 11.8,
                              fontWeight: FontWeight.w600,
                              color: encryptOn
                                  ? palette.primary
                                  : palette.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Icon(
                                Icons.lock_outline_rounded,
                                size: 13,
                                color: palette.textSecondary,
                              ),
                              const SizedBox(width: 4),
                              Expanded(
                                child: Text(
                                  s.backupEditEncryptLockedHint,
                                  style: TextStyle(
                                    fontSize: 10.7,
                                    height: 1.35,
                                    color: palette.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (encryptOn && !widget.hasEncryptionKey) ...<Widget>[
                            const SizedBox(height: 7),
                            Container(
                              key: const ValueKey<String>(
                                'backup-edit-no-key-hint',
                              ),
                              padding: const EdgeInsets.all(7),
                              decoration: BoxDecoration(
                                color: palette.warningSoft.withValues(
                                  alpha: dark ? 0.5 : 0.8,
                                ),
                                borderRadius: BorderRadius.circular(
                                  AppRadii.sm,
                                ),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Icon(
                                    Icons.key_off_outlined,
                                    size: 15,
                                    color: palette.warning,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      s.backupEditNoKeyHint,
                                      style: TextStyle(
                                        fontSize: 10.7,
                                        height: 1.42,
                                        color: palette.textSecondary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              BackupAdvancedFields(
                draft: _advanced,
                keyPrefix: 'backup-edit',
                enabled: !_submitting,
              ),
              if (_submitError != null) ...<Widget>[
                const SizedBox(height: AppSpacing.md),
                Container(
                  key: const ValueKey<String>('backup-edit-error'),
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
                          _submitError!,
                          key: const ValueKey<String>(
                            'backup-edit-error-text',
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
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('backup-edit-cancel'),
            onPressed: _submitting ? null : () => Navigator.of(context).pop(),
            child: Text(s.backupEditCancel),
          ),
          FilledButton(
            key: const ValueKey<String>('backup-edit-submit'),
            onPressed: canSave ? () => unawaited(_submit()) : null,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (_submitting) ...<Widget>[
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: palette.onPrimary,
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Text(
                  _submitting ? s.backupEditSubmitting : s.backupEditSubmit,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
