import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import 'share_sync_advanced_fields.dart';
import 'share_sync_controller.dart';

/// Opens the create-subscription dialog. Returns the created subscription on
/// success (dialog closes) or `null` when cancelled.
Future<ShareSyncSubscription?> showShareSyncCreateDialog(BuildContext context) {
  return showDialog<ShareSyncSubscription>(
    context: context,
    barrierDismissible: false,
    builder: (BuildContext dialogContext) => const ShareSyncCreateDialog(),
  );
}

class ShareSyncCreateDialog extends ConsumerStatefulWidget {
  const ShareSyncCreateDialog({super.key});

  @override
  ConsumerState<ShareSyncCreateDialog> createState() =>
      _ShareSyncCreateDialogState();
}

class _ShareSyncCreateDialogState extends ConsumerState<ShareSyncCreateDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _urlController;
  late final TextEditingController _passwordController;
  late final TextEditingController _remotePathController;
  late final TextEditingController _localPathController;
  late final ShareSyncAdvancedDraft _advanced;

  ShareSyncTargetKind _targetKind = ShareSyncTargetKind.netdisk;
  ShareSyncConflictStrategy _conflict = ShareSyncConflictStrategy.versioned;
  bool _deleteMissing = false;
  bool _submitting = false;
  String? _nameError;
  String? _urlError;
  String? _pathError;
  String? _submitError;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController();
    _urlController = TextEditingController();
    _passwordController = TextEditingController();
    _remotePathController = TextEditingController(text: '/');
    _localPathController = TextEditingController();
    _advanced = ShareSyncAdvancedDraft.create(
      previewCall: (String expr, {int? count}) => ref
          .read(shareSyncRepositoryProvider)
          .previewCron(expr, count: count),
    );
    _advanced.addListener(_onAdvancedChanged);
  }

  void _onAdvancedChanged() {
    if (!mounted) return;
    setState(() => _submitError = null);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _urlController.dispose();
    _passwordController.dispose();
    _remotePathController.dispose();
    _localPathController.dispose();
    _advanced.removeListener(_onAdvancedChanged);
    _advanced.dispose();
    super.dispose();
  }

  bool _isValidShareUrl(String value) {
    final String lower = value.toLowerCase();
    return lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.contains('pan.baidu.com') ||
        lower.contains('baidu.com/s/');
  }

  bool _isAbsoluteLocalPath(String path) {
    return RegExp(r'^(/|[A-Za-z]:[\\/]|\\\\)').hasMatch(path);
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

  bool _validate(AppStrings s) {
    final String name = _nameController.text.trim();
    final String url = _urlController.text.trim();
    final String path =
        (_targetKind == ShareSyncTargetKind.netdisk
                ? _remotePathController.text
                : _localPathController.text)
            .trim();

    final String? nameError = name.isEmpty
        ? s.shareSyncCreateNameRequired
        : null;
    final String? urlError = url.isEmpty
        ? s.shareSyncCreateUrlRequired
        : (_isValidShareUrl(url) ? null : s.shareSyncCreateUrlInvalid);
    String? pathError;
    if (_targetKind == ShareSyncTargetKind.netdisk) {
      pathError = path.isEmpty
          ? s.shareSyncCreateRemoteRequired
          : (path.startsWith('/') ? null : s.shareSyncCreateRemoteInvalid);
    } else {
      pathError = path.isEmpty
          ? s.shareSyncCreateLocalRequired
          : (_isAbsoluteLocalPath(path) ? null : s.shareSyncCreateLocalInvalid);
    }
    setState(() {
      _nameError = nameError;
      _urlError = urlError;
      _pathError = pathError;
      _submitError = null;
    });
    return nameError == null &&
        urlError == null &&
        pathError == null &&
        !_advanced.hasBasicPollError;
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final AppStrings s = AppStrings.of(context);
    if (!_validate(s)) return;
    setState(() {
      _submitting = true;
      _submitError = null;
    });
    if (_advanced.mode == ShareSyncPollMode.cron) {
      final bool valid = await _advanced.ensureCronPreview(
        errorMessage: (Object error) => _errorMessage(error, s),
      );
      if (!mounted) return;
      if (!valid) {
        setState(() => _submitting = false);
        return;
      }
    }
    final String name = _nameController.text.trim();
    final String url = _urlController.text.trim();
    final String password = _passwordController.text.trim();
    final ShareSyncTarget target = _targetKind == ShareSyncTargetKind.netdisk
        ? ShareSyncTarget(
            kind: ShareSyncTargetKind.netdisk,
            rawKind: 'netdisk',
            remotePath: _remotePathController.text.trim(),
          )
        : ShareSyncTarget(
            kind: ShareSyncTargetKind.local,
            rawKind: 'local',
            localPath: _localPathController.text.trim(),
            mode: ShareSyncLocalMode.shareDirect,
            rawMode: 'share_direct',
          );
    final ShareSyncPollConfig pollConfig = _advanced.buildPollConfig();
    final Map<ShareSyncFilterField, List<String>?> filters =
        _advanced.buildCreateFilters();
    try {
      final ShareSyncSubscription? created = await ref
          .read(shareSyncSubscriptionsProvider.notifier)
          .createSubscription(
            name: name,
            shareUrl: url,
            password: password.isEmpty ? null : password,
            target: target,
            conflictStrategy: _conflict,
            deleteMissing: _deleteMissing,
            pollConfig: pollConfig,
            includePaths: filters[ShareSyncFilterField.includePaths],
            excludePatterns: filters[ShareSyncFilterField.excludePatterns],
            excludeRegexPatterns:
                filters[ShareSyncFilterField.excludeRegexPatterns],
            includePatterns: filters[ShareSyncFilterField.includePatterns],
            includeRegexPatterns:
                filters[ShareSyncFilterField.includeRegexPatterns],
            excludePaths: filters[ShareSyncFilterField.excludePaths],
          );
      if (!mounted) return;
      if (created == null) {
        setState(() => _submitting = false);
        return;
      }
      Navigator.of(context).pop(created);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _submitError = _errorMessage(error, s);
      });
    }
  }

  String _conflictLabel(ShareSyncConflictStrategy strategy, AppStrings s) {
    return switch (strategy) {
      ShareSyncConflictStrategy.overwrite => s.shareSyncConflictOverwrite,
      ShareSyncConflictStrategy.versioned => s.shareSyncConflictVersioned,
      ShareSyncConflictStrategy.skip => s.shareSyncConflictSkip,
      ShareSyncConflictStrategy.unknown => s.shareSyncConflictUnknown(
        'unknown',
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool dark = context.isDark;
    final bool narrow = MediaQuery.sizeOf(context).width < 520;
    final bool isNetdisk = _targetKind == ShareSyncTargetKind.netdisk;
    final TextEditingController pathController = isNetdisk
        ? _remotePathController
        : _localPathController;

    return PopScope(
      canPop: !_submitting,
      child: AlertDialog(
        key: const ValueKey<String>('share-sync-create-dialog'),
        scrollable: true,
        insetPadding: EdgeInsets.symmetric(
          horizontal: narrow ? 12 : 40,
          vertical: 24,
        ),
        constraints: const BoxConstraints(maxWidth: 600),
        icon: Icon(Icons.sync_alt_rounded, color: palette.primary),
        title: Text(s.shareSyncCreateTitle),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                s.shareSyncCreateSubtitle,
                style: TextStyle(
                  fontSize: 12.2,
                  height: 1.5,
                  color: palette.textSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                key: const ValueKey<String>('share-sync-create-name-field'),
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
                  labelText: s.shareSyncCreateNameLabel,
                  hintText: s.shareSyncCreateNameHint,
                  errorText: _nameError,
                  prefixIcon: const Icon(
                    Icons.drive_file_rename_outline,
                    size: 18,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                key: const ValueKey<String>('share-sync-create-url-field'),
                controller: _urlController,
                enabled: !_submitting,
                onChanged: (_) {
                  if (_urlError != null || _submitError != null) {
                    setState(() {
                      _urlError = null;
                      _submitError = null;
                    });
                  }
                },
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: s.shareSyncCreateUrlLabel,
                  hintText: s.shareSyncCreateUrlHint,
                  errorText: _urlError,
                  prefixIcon: const Icon(Icons.link_rounded, size: 18),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                key: const ValueKey<String>('share-sync-create-password-field'),
                controller: _passwordController,
                enabled: !_submitting,
                onChanged: (_) {
                  if (_submitError != null) {
                    setState(() => _submitError = null);
                  }
                },
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: s.shareSyncCreatePasswordLabel,
                  hintText: s.shareSyncCreatePasswordHint,
                  prefixIcon: const Icon(Icons.key_rounded, size: 18),
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              Text(
                s.shareSyncCreateTargetLabel,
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
                  ChoiceChip(
                    key: const ValueKey<String>(
                      'share-sync-create-target-netdisk',
                    ),
                    avatar: const Icon(Icons.cloud_outlined, size: 16),
                    showCheckmark: false,
                    selected: isNetdisk,
                    onSelected: _submitting
                        ? null
                        : (bool selected) {
                            if (selected) {
                              setState(() {
                                _targetKind = ShareSyncTargetKind.netdisk;
                                _pathError = null;
                                _submitError = null;
                              });
                            }
                          },
                    label: Text(s.shareSyncCreateTargetNetdisk),
                  ),
                  ChoiceChip(
                    key: const ValueKey<String>(
                      'share-sync-create-target-local',
                    ),
                    avatar: const Icon(Icons.folder_outlined, size: 16),
                    showCheckmark: false,
                    selected: !isNetdisk,
                    onSelected: _submitting
                        ? null
                        : (bool selected) {
                            if (selected) {
                              setState(() {
                                _targetKind = ShareSyncTargetKind.local;
                                _pathError = null;
                                _submitError = null;
                              });
                            }
                          },
                    label: Text(s.shareSyncCreateTargetLocal),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              TextField(
                key: const ValueKey<String>('share-sync-create-path-field'),
                controller: pathController,
                enabled: !_submitting,
                onChanged: (_) {
                  if (_pathError != null || _submitError != null) {
                    setState(() {
                      _pathError = null;
                      _submitError = null;
                    });
                  }
                },
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: isNetdisk
                      ? s.shareSyncCreateRemoteLabel
                      : s.shareSyncCreateLocalLabel,
                  hintText: isNetdisk
                      ? s.shareSyncCreateRemoteHint
                      : s.shareSyncCreateLocalHint,
                  errorText: _pathError,
                  prefixIcon: Icon(
                    isNetdisk ? Icons.cloud_outlined : Icons.folder_outlined,
                    size: 18,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              Text(
                s.shareSyncCreateConflictLabel,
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
                  for (final ShareSyncConflictStrategy strategy
                      in <ShareSyncConflictStrategy>[
                        ShareSyncConflictStrategy.overwrite,
                        ShareSyncConflictStrategy.versioned,
                        ShareSyncConflictStrategy.skip,
                      ])
                    ChoiceChip(
                      key: ValueKey<String>(
                        'share-sync-create-conflict-${strategy.wireValue}',
                      ),
                      showCheckmark: false,
                      selected: _conflict == strategy,
                      onSelected: _submitting
                          ? null
                          : (bool selected) {
                              if (selected) {
                                setState(() {
                                  _conflict = strategy;
                                  _submitError = null;
                                });
                              }
                            },
                      label: Text(_conflictLabel(strategy, s)),
                    ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                s.shareSyncCreateConflictNote,
                key: const ValueKey<String>('share-sync-create-conflict-note'),
                style: TextStyle(
                  fontSize: 10.8,
                  height: 1.4,
                  color: palette.textSecondary,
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
                        Icons.delete_sweep_outlined,
                        size: 18,
                        color: palette.warning,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            s.shareSyncCreateDeleteMissingLabel,
                            style: TextStyle(
                              fontSize: 12.4,
                              fontWeight: FontWeight.w700,
                              color: palette.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            s.shareSyncCreateDeleteMissingDesc,
                            style: TextStyle(
                              fontSize: 10.9,
                              height: 1.4,
                              color: palette.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Container(
                            key: const ValueKey<String>(
                              'share-sync-create-delete-missing-risk',
                            ),
                            padding: const EdgeInsets.all(7),
                            decoration: BoxDecoration(
                              color: palette.warningSoft.withValues(
                                alpha: dark ? 0.45 : 0.75,
                              ),
                              borderRadius: BorderRadius.circular(AppRadii.sm),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Icon(
                                  Icons.warning_amber_rounded,
                                  size: 15,
                                  color: palette.warning,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    s.shareSyncCreateDeleteMissingRisk,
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
                      ),
                    ),
                    Switch(
                      key: const ValueKey<String>(
                        'share-sync-create-delete-missing-switch',
                      ),
                      value: _deleteMissing,
                      onChanged: _submitting
                          ? null
                          : (bool value) =>
                                setState(() => _deleteMissing = value),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              ShareSyncAdvancedFields(
                draft: _advanced,
                keyPrefix: 'share-sync-create',
                isEdit: false,
                enabled: !_submitting,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                s.shareSyncCreateDefaultsNote,
                style: TextStyle(
                  fontSize: 10.8,
                  height: 1.4,
                  color: palette.textTertiary,
                ),
              ),
              if (_submitError != null) ...<Widget>[
                const SizedBox(height: AppSpacing.md),
                Container(
                  key: const ValueKey<String>('share-sync-create-error'),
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
                            'share-sync-create-error-text',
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
            key: const ValueKey<String>('share-sync-create-cancel'),
            onPressed: _submitting ? null : () => Navigator.of(context).pop(),
            child: Text(s.shareSyncCreateCancel),
          ),
          FilledButton(
            key: const ValueKey<String>('share-sync-create-submit'),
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
                  _submitting
                      ? s.shareSyncCreateSubmitting
                      : s.shareSyncCreateSubmit,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
