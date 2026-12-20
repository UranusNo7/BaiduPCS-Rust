import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models.dart';
import 'backup_advanced_fields.dart';
import 'backup_controller.dart';

/// Opens the create-backup-config dialog. Returns the created config + warnings
/// when creation succeeds (dialog closes), or `null` when cancelled.
Future<BackupCreateOutcome?> showBackupCreateDialog(
  BuildContext context, {
  required bool hasEncryptionKey,
}) {
  return showDialog<BackupCreateOutcome>(
    context: context,
    barrierDismissible: false,
    builder: (BuildContext dialogContext) =>
        BackupCreateDialog(hasEncryptionKey: hasEncryptionKey),
  );
}

class BackupCreateDialog extends ConsumerStatefulWidget {
  const BackupCreateDialog({super.key, required this.hasEncryptionKey});

  /// Whether Core reports an existing backup encryption key. When false the
  /// dialog warns that encrypted backups need a key generated elsewhere; this
  /// dialog never generates/imports keys.
  final bool hasEncryptionKey;

  @override
  ConsumerState<BackupCreateDialog> createState() => _BackupCreateDialogState();
}

class _BackupCreateDialogState extends ConsumerState<BackupCreateDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _localController;
  late final TextEditingController _remoteController;
  BackupDirection _direction = BackupDirection.upload;
  bool _encryptEnabled = false;
  bool _submitting = false;
  late final BackupAdvancedDraft _advanced;
  String? _nameError;
  String? _localError;
  String? _remoteError;
  String? _submitError;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController();
    _localController = TextEditingController();
    _remoteController = TextEditingController(text: '/');
    _advanced = BackupAdvancedDraft.create();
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

  IconData _directionIcon(BackupDirection direction) {
    return switch (direction) {
      BackupDirection.upload => Icons.cloud_upload_outlined,
      BackupDirection.download => Icons.cloud_download_outlined,
      BackupDirection.sync => Icons.sync_rounded,
      BackupDirection.unknown => Icons.help_outline_rounded,
    };
  }

  String _directionLabel(BackupDirection direction, AppStrings s) {
    return switch (direction) {
      BackupDirection.upload => s.backupDirUpload,
      BackupDirection.download => s.backupDirDownload,
      BackupDirection.sync => s.backupDirSync,
      BackupDirection.unknown => s.backupCreateDefaultsNote,
    };
  }

  String _directionDescription(BackupDirection direction, AppStrings s) {
    return switch (direction) {
      BackupDirection.upload => s.backupCreateDirectionUploadDesc,
      BackupDirection.download => s.backupCreateDirectionDownloadDesc,
      BackupDirection.sync => s.backupCreateDirectionSyncDesc,
      BackupDirection.unknown => '',
    };
  }

  bool _isAbsoluteLocalPath(String path) {
    return RegExp(r'^(/|[A-Za-z]:[\\/]|\\\\)').hasMatch(path);
  }

  bool _validate(AppStrings s) {
    final String name = _nameController.text.trim();
    final String localPath = _localController.text.trim();
    final String remotePath = _remoteController.text.trim();
    final String? nameError = name.isEmpty ? s.backupCreateNameRequired : null;
    final String? localError = localPath.isEmpty
        ? s.backupCreateLocalRequired
        : (_isAbsoluteLocalPath(localPath) ? null : s.backupCreateLocalInvalid);
    final String? remoteError = remotePath.isEmpty
        ? s.backupCreateRemoteRequired
        : (remotePath.startsWith('/') ? null : s.backupCreateRemoteInvalid);
    final bool advancedInvalid = _advanced.hasBlockingError(s);
    if (advancedInvalid) _advanced.expand();
    setState(() {
      _nameError = nameError;
      _localError = localError;
      _remoteError = remoteError;
      _submitError = null;
    });
    return nameError == null &&
        localError == null &&
        remoteError == null &&
        !advancedInvalid;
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

  Future<void> _submit() async {
    if (_submitting) return;
    final AppStrings s = AppStrings.of(context);
    if (!_validate(s)) return;
    setState(() {
      _submitting = true;
      _submitError = null;
    });
    try {
      final BackupCreateOutcome? outcome = await ref
          .read(backupConfigsProvider.notifier)
          .createConfig(
            name: _nameController.text.trim(),
            localPath: _localController.text.trim(),
            remotePath: _remoteController.text.trim(),
            direction: _direction,
            encryptEnabled: _encryptEnabled,
            watchConfig: _advanced.buildWatchConfig(),
            pollConfig: _advanced.buildPollConfig(),
            filterConfig: _advanced.buildFilterConfig(),
            uploadConflictStrategy: _direction == BackupDirection.upload
                ? _advanced.createUploadConflictStrategy
                : null,
            downloadConflictStrategy: _direction == BackupDirection.download
                ? _advanced.createDownloadConflictStrategy
                : null,
            syncConflictStrategy: _direction == BackupDirection.sync
                ? _advanced.createSyncConflictStrategy
                : null,
            syncInitMode: _direction == BackupDirection.sync
                ? _advanced.createSyncInitMode
                : null,
          );
      if (!mounted) return;
      if (outcome == null) {
        setState(() => _submitting = false);
        return;
      }
      Navigator.of(context).pop(outcome);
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
    final bool narrow = MediaQuery.sizeOf(context).width < 520;
    final bool dark = context.isDark;
    return PopScope(
      canPop: !_submitting,
      child: AlertDialog(
        key: const ValueKey<String>('backup-create-dialog'),
        scrollable: true,
        insetPadding: EdgeInsets.symmetric(
          horizontal: narrow ? 12 : 40,
          vertical: 24,
        ),
        constraints: const BoxConstraints(maxWidth: 580),
        icon: Icon(Icons.backup_outlined, color: palette.primary),
        title: Text(s.backupCreateTitle),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                s.backupCreateSubtitle,
                style: TextStyle(
                  fontSize: 12.2,
                  height: 1.5,
                  color: palette.textSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                key: const ValueKey<String>('backup-create-name-field'),
                controller: _nameController,
                enabled: !_submitting,
                onChanged: (_) {
                  if (_nameError != null || _submitError != null) {
                    setState(() {
                      _nameError = null;
                      _submitError = null;
                    });
                  }
                },
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: s.backupCreateNameLabel,
                  hintText: s.backupCreateNameHint,
                  errorText: _nameError,
                  prefixIcon: const Icon(
                    Icons.drive_file_rename_outline,
                    size: 18,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                key: const ValueKey<String>('backup-create-local-path-field'),
                controller: _localController,
                enabled: !_submitting,
                onChanged: (_) {
                  if (_localError != null || _submitError != null) {
                    setState(() {
                      _localError = null;
                      _submitError = null;
                    });
                  }
                },
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: s.backupCreateLocalLabel,
                  hintText: s.backupCreateLocalHint,
                  errorText: _localError,
                  prefixIcon: const Icon(Icons.folder_outlined, size: 18),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                key: const ValueKey<String>('backup-create-remote-path-field'),
                controller: _remoteController,
                enabled: !_submitting,
                onChanged: (_) {
                  if (_remoteError != null || _submitError != null) {
                    setState(() {
                      _remoteError = null;
                      _submitError = null;
                    });
                  }
                },
                textInputAction: TextInputAction.done,
                onSubmitted: (_) {
                  if (!_submitting) unawaited(_submit());
                },
                decoration: InputDecoration(
                  labelText: s.backupCreateRemoteLabel,
                  hintText: s.backupCreateRemoteHint,
                  errorText: _remoteError,
                  prefixIcon: const Icon(Icons.cloud_outlined, size: 18),
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              Text(
                s.backupCreateDirectionLabel,
                style: TextStyle(
                  fontSize: 12.2,
                  fontWeight: FontWeight.w700,
                  color: palette.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                children: <Widget>[
                  for (final BackupDirection direction in <BackupDirection>[
                    BackupDirection.upload,
                    BackupDirection.download,
                    BackupDirection.sync,
                  ])
                    ChoiceChip(
                      key: ValueKey<String>(
                        'backup-create-direction-${direction.wireValue}',
                      ),
                      selected: _direction == direction,
                      showCheckmark: false,
                      onSelected: _submitting
                          ? null
                          : (bool selected) {
                              if (selected) {
                                setState(() {
                                  _direction = direction;
                                });
                                _advanced.setDirection(direction);
                              }
                            },
                      avatar: Icon(
                        _directionIcon(direction),
                        size: 16,
                        color: _direction == direction
                            ? palette.primary
                            : palette.textSecondary,
                      ),
                      label: Text(_directionLabel(direction, s)),
                    ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                _directionDescription(_direction, s),
                key: const ValueKey<String>('backup-create-direction-desc'),
                style: TextStyle(
                  fontSize: 11.3,
                  fontWeight: FontWeight.w600,
                  color: palette.primary,
                ),
              ),
              const SizedBox(height: 5),
              Container(
                key: const ValueKey<String>('backup-create-sync-note'),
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
                        s.backupCreateSyncNote,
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
                padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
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
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Icon(
                        Icons.lock_outline_rounded,
                        size: 18,
                        color: palette.primary,
                      ),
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
                              fontSize: 12.4,
                              fontWeight: FontWeight.w700,
                              color: palette.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            s.backupCreateEncryptDesc,
                            style: TextStyle(
                              fontSize: 10.9,
                              height: 1.4,
                              color: palette.textSecondary,
                            ),
                          ),
                          if (!widget.hasEncryptionKey) ...<Widget>[
                            const SizedBox(height: 7),
                            Container(
                              key: const ValueKey<String>(
                                'backup-create-no-key-hint',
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
                                      s.backupCreateNoKeyHint,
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
                    Switch(
                      key: const ValueKey<String>(
                        'backup-create-encrypt-switch',
                      ),
                      value: _encryptEnabled,
                      onChanged: _submitting
                          ? null
                          : (bool value) =>
                                setState(() => _encryptEnabled = value),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              BackupAdvancedFields(
                draft: _advanced,
                keyPrefix: 'backup-create',
                enabled: !_submitting,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                s.backupCreateDefaultsNote,
                style: TextStyle(
                  fontSize: 10.8,
                  height: 1.4,
                  color: palette.textTertiary,
                ),
              ),
              if (_submitError != null) ...<Widget>[
                const SizedBox(height: AppSpacing.md),
                Container(
                  key: const ValueKey<String>('backup-create-error'),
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
                            'backup-create-error-text',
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
            key: const ValueKey<String>('backup-create-cancel'),
            onPressed: _submitting ? null : () => Navigator.of(context).pop(),
            child: Text(s.backupCreateCancel),
          ),
          FilledButton(
            key: const ValueKey<String>('backup-create-submit'),
            onPressed: _submitting ? null : () => unawaited(_submit()),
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
                  _submitting ? s.backupCreateSubmitting : s.backupCreateSubmit,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
