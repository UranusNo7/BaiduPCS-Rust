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

/// Opens the edit dialog for an existing share-sync subscription. Returns the
/// updated model when Core accepted the partial patch, or `null` on cancel.
Future<ShareSyncSubscription?> showShareSyncEditDialog(
  BuildContext context, {
  required ShareSyncSubscription subscription,
}) {
  return showDialog<ShareSyncSubscription>(
    context: context,
    barrierDismissible: false,
    builder: (BuildContext dialogContext) =>
        ShareSyncEditDialog(subscription: subscription),
  );
}

class ShareSyncEditDialog extends ConsumerStatefulWidget {
  const ShareSyncEditDialog({super.key, required this.subscription});

  final ShareSyncSubscription subscription;

  @override
  ConsumerState<ShareSyncEditDialog> createState() =>
      _ShareSyncEditDialogState();
}

class _ShareSyncEditDialogState extends ConsumerState<ShareSyncEditDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _urlController;
  late final TextEditingController _passwordController;
  late final TextEditingController _pathController;
  late final ShareSyncAdvancedDraft _advanced;
  late ShareSyncConflictStrategy _conflict;
  late bool _deleteMissing;
  late ShareSyncTargetKind _targetKind;
  bool _clearPassword = false;
  bool _submitting = false;
  String? _submitError;

  ShareSyncSubscription get _sub => widget.subscription;

  /// Exactly one plain netdisk/local target can be edited. Multi-target and
  /// unknown targets stay read-only and are never sent in the patch.
  ShareSyncTarget? get _editableTarget {
    final List<ShareSyncTarget> targets = _sub.targets;
    if (targets.length != 1) return null;
    final ShareSyncTarget target = targets.single;
    if (target.isNetdisk || target.isLocal) return target;
    return null;
  }

  bool get _hasPassword => _sub.hasPassword;

  @override
  void initState() {
    super.initState();
    final ShareSyncTarget? target = _editableTarget;
    _nameController = TextEditingController(text: _sub.name);
    _urlController = TextEditingController(text: _sub.shareUrl);
    _passwordController = TextEditingController();
    _pathController = TextEditingController(
      text: target?.displayPath.trim() ?? '',
    );
    _advanced = ShareSyncAdvancedDraft.edit(
      previewCall: (String expr, {int? count}) => ref
          .read(shareSyncRepositoryProvider)
          .previewCron(expr, count: count),
      subscription: _sub,
    );
    _advanced.addListener(_onAdvancedChanged);
    _conflict = _sub.conflictStrategy;
    _deleteMissing = _sub.deleteMissing;
    _targetKind = target?.isLocal == true
        ? ShareSyncTargetKind.local
        : ShareSyncTargetKind.netdisk;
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
    _pathController.dispose();
    _advanced.removeListener(_onAdvancedChanged);
    _advanced.dispose();
    super.dispose();
  }

  bool get _nameChanged => _nameController.text.trim() != _sub.name.trim();

  bool get _passwordChanged {
    final String typed = _passwordController.text.trim();
    if (_hasPassword) {
      if (_clearPassword) return true;
      return typed.isNotEmpty && typed != (_sub.password?.trim() ?? '');
    }
    return typed.isNotEmpty;
  }

  bool get _targetChanged {
    final ShareSyncTarget? target = _editableTarget;
    if (target == null) return false;
    final ShareSyncTargetKind originalKind = target.isLocal
        ? ShareSyncTargetKind.local
        : ShareSyncTargetKind.netdisk;
    return _targetKind != originalKind ||
        _pathController.text.trim() != target.displayPath.trim();
  }

  bool get _pollChanged {
    return _advanced.pollChanged;
  }

  bool get _hasChanges =>
      _nameChanged ||
      _passwordChanged ||
      _targetChanged ||
      _conflict != _sub.conflictStrategy ||
      _deleteMissing != _sub.deleteMissing ||
      _pollChanged ||
      _advanced.hasFilterChanges;

  String? _nameError(AppStrings s) {
    if (!_nameChanged) return null;
    return _nameController.text.trim().isEmpty
        ? s.shareSyncCreateNameRequired
        : null;
  }

  String? _pathError(AppStrings s) {
    final ShareSyncTarget? target = _editableTarget;
    if (target == null) return null;
    final ShareSyncTargetKind originalKind = target.isLocal
        ? ShareSyncTargetKind.local
        : ShareSyncTargetKind.netdisk;
    final String path = _pathController.text.trim();
    final bool kindChanged = _targetKind != originalKind;
    final bool pathChanged = path != target.displayPath.trim();
    if (!kindChanged && !pathChanged) return null;
    if (_targetKind == ShareSyncTargetKind.netdisk) {
      if (path.isEmpty) return s.shareSyncCreateRemoteRequired;
      if (!path.startsWith('/')) return s.shareSyncCreateRemoteInvalid;
      return null;
    }
    if (path.isEmpty) return s.shareSyncCreateLocalRequired;
    if (!RegExp(r'^(/|[A-Za-z]:[\\/]|\\\\)').hasMatch(path)) {
      return s.shareSyncCreateLocalInvalid;
    }
    return null;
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

  String _conflictLabel(ShareSyncConflictStrategy strategy, AppStrings s) {
    return switch (strategy) {
      ShareSyncConflictStrategy.overwrite => s.shareSyncConflictOverwrite,
      ShareSyncConflictStrategy.versioned => s.shareSyncConflictVersioned,
      ShareSyncConflictStrategy.skip => s.shareSyncConflictSkip,
      ShareSyncConflictStrategy.unknown => s.shareSyncConflictUnknown(
        _sub.rawConflictStrategy,
      ),
    };
  }

  String _targetSummary(ShareSyncTarget target, AppStrings s) {
    final String path = target.displayPath.trim().isEmpty
        ? '—'
        : target.displayPath.trim();
    if (target.isNetdisk) return s.shareSyncTargetNetdisk(path);
    if (target.isLocal) {
      final String modeLabel = switch (target.mode) {
        ShareSyncLocalMode.shareDirect => s.shareSyncModeShareDirect,
        ShareSyncLocalMode.transferAndDownload =>
          s.shareSyncModeTransferAndDownload,
        ShareSyncLocalMode.unknown => s.shareSyncModeUnknown(target.rawMode),
      };
      return s.shareSyncTargetLocal(path, modeLabel);
    }
    return s.shareSyncTargetUnknown(target.rawKind, path);
  }

  ShareSyncSubscriptionPatch _buildPatch() {
    final String? name = _nameChanged ? _nameController.text.trim() : null;
    String? password;
    bool clearPassword = false;
    if (_hasPassword && _clearPassword) {
      clearPassword = true;
    } else if (_passwordChanged) {
      password = _passwordController.text.trim();
    }
    List<ShareSyncTarget>? targets;
    final ShareSyncTarget? target = _editableTarget;
    if (target != null && _targetChanged) {
      final ShareSyncTargetKind originalKind = target.isLocal
          ? ShareSyncTargetKind.local
          : ShareSyncTargetKind.netdisk;
      final String path = _pathController.text.trim();
      if (_targetKind == originalKind) {
        if (_targetKind == ShareSyncTargetKind.netdisk) {
          targets = <ShareSyncTarget>[
            ShareSyncTarget(
              kind: ShareSyncTargetKind.netdisk,
              rawKind: target.rawKind.trim().isEmpty
                  ? 'netdisk'
                  : target.rawKind,
              remotePath: path,
              saveFsId: 0,
              accountUid: target.accountUid,
              conflictStrategyRaw: target.conflictStrategyRaw,
              rawMap: target.rawMap,
            ),
          ];
        } else {
          targets = <ShareSyncTarget>[
            ShareSyncTarget(
              kind: ShareSyncTargetKind.local,
              rawKind: target.rawKind.trim().isEmpty ? 'local' : target.rawKind,
              localPath: path,
              downloadUid: target.downloadUid,
              useDefaultDownloadAccount: target.useDefaultDownloadAccount,
              conflictStrategyRaw: target.conflictStrategyRaw,
              mode: target.mode,
              rawMode: target.rawMode,
              rawMap: target.rawMap,
            ),
          ];
        }
      } else if (_targetKind == ShareSyncTargetKind.netdisk) {
        targets = <ShareSyncTarget>[
          ShareSyncTarget(
            kind: ShareSyncTargetKind.netdisk,
            rawKind: 'netdisk',
            remotePath: path,
          ),
        ];
      } else {
        targets = <ShareSyncTarget>[
          ShareSyncTarget(
            kind: ShareSyncTargetKind.local,
            rawKind: 'local',
            localPath: path,
            mode: ShareSyncLocalMode.shareDirect,
            rawMode: 'share_direct',
          ),
        ];
      }
    }
    ShareSyncPollConfig? pollConfig;
    if (_pollChanged) {
      pollConfig = _advanced.buildPollConfig();
    }
    final Map<ShareSyncFilterField, List<String>?> filters =
        _advanced.buildPatchFilters();
    return ShareSyncSubscriptionPatch(
      name: name,
      password: password,
      clearPassword: clearPassword,
      targets: targets,
      conflictStrategy: _conflict != _sub.conflictStrategy
          ? _conflict
          : null,
      deleteMissing: _deleteMissing != _sub.deleteMissing
          ? _deleteMissing
          : null,
      pollConfig: pollConfig,
      includePaths: filters[ShareSyncFilterField.includePaths],
      excludePatterns: filters[ShareSyncFilterField.excludePatterns],
      excludeRegexPatterns: filters[ShareSyncFilterField.excludeRegexPatterns],
      includePatterns: filters[ShareSyncFilterField.includePatterns],
      includeRegexPatterns: filters[ShareSyncFilterField.includeRegexPatterns],
      excludePaths: filters[ShareSyncFilterField.excludePaths],
    );
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final AppStrings s = AppStrings.of(context);
    final String? nameError = _nameError(s);
    final String? pathError = _pathError(s);
    final bool pollBasicError =
        _pollChanged && _advanced.hasBasicPollError;
    if (nameError != null || pathError != null || pollBasicError) {
      setState(() => _submitError = null);
      return;
    }
    if (!_hasChanges) return;
    setState(() {
      _submitting = true;
      _submitError = null;
    });
    if (_pollChanged && _advanced.mode == ShareSyncPollMode.cron) {
      final bool valid = await _advanced.ensureCronPreview(
        errorMessage: (Object error) => _errorMessage(error, s),
      );
      if (!mounted) return;
      if (!valid) {
        setState(() => _submitting = false);
        return;
      }
    }
    final ShareSyncSubscriptionPatch patch = _buildPatch();
    if (patch.isEmpty) {
      setState(() => _submitting = false);
      return;
    }
    try {
      final ShareSyncSubscription? updated = await ref
          .read(shareSyncSubscriptionsProvider.notifier)
          .updateSubscription(_sub.id, patch);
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

  Widget _readonlyBox({
    required Key key,
    required IconData icon,
    required Widget child,
    required AppPalette palette,
  }) {
    return Container(
      key: key,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: palette.surfaceSubtle,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: palette.border.withValues(alpha: 0.8)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 18, color: palette.primary),
          const SizedBox(width: 8),
          Expanded(child: child),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool dark = context.isDark;
    final bool narrow = MediaQuery.sizeOf(context).width < 520;
    final ShareSyncTarget? editableTarget = _editableTarget;
    final String? nameError = _nameError(s);
    final String? pathError = _pathError(s);
    final bool pollBasicError =
        _pollChanged && _advanced.hasBasicPollError;
    final bool canSave =
        !_submitting &&
        _hasChanges &&
        nameError == null &&
        pathError == null &&
        !pollBasicError;
    final bool isNetdisk = _targetKind == ShareSyncTargetKind.netdisk;
    final String passwordHint = _hasPassword
        ? s.shareSyncEditPasswordHintKeep
        : s.shareSyncEditPasswordHintNew;
    final String targetLockedHint = _sub.targets.isEmpty
        ? s.shareSyncEditTargetsEmpty
        : (_sub.targets.length > 1
              ? s.shareSyncEditTargetsLockedMulti
              : s.shareSyncEditTargetsLockedSingle);

    return PopScope(
      canPop: !_submitting,
      child: AlertDialog(
        key: const ValueKey<String>('share-sync-edit-dialog'),
        scrollable: true,
        insetPadding: EdgeInsets.symmetric(
          horizontal: narrow ? 12 : 40,
          vertical: 24,
        ),
        constraints: const BoxConstraints(maxWidth: 600),
        icon: Icon(Icons.edit_note_rounded, color: palette.primary),
        title: Text(s.shareSyncEditTitle),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                s.shareSyncEditSubtitle,
                style: TextStyle(
                  fontSize: 12.2,
                  height: 1.5,
                  color: palette.textSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                key: const ValueKey<String>('share-sync-edit-name-field'),
                controller: _nameController,
                enabled: !_submitting,
                onChanged: (_) => setState(() => _submitError = null),
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: s.shareSyncCreateNameLabel,
                  hintText: s.shareSyncCreateNameHint,
                  errorText: nameError,
                  prefixIcon: const Icon(
                    Icons.drive_file_rename_outline,
                    size: 18,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                key: const ValueKey<String>('share-sync-edit-url-field'),
                controller: _urlController,
                readOnly: true,
                enableInteractiveSelection: true,
                textInputAction: TextInputAction.none,
                decoration: InputDecoration(
                  labelText: s.shareSyncCreateUrlLabel,
                  helperText: s.shareSyncEditUrlReadonlyHint,
                  helperMaxLines: 2,
                  prefixIcon: const Icon(Icons.link_rounded, size: 18),
                  suffixIcon: const Icon(
                    Icons.lock_outline_rounded,
                    size: 16,
                  ),
                ),
              ),
              if (_sub.hasLinkWarning) ...<Widget>[
                const SizedBox(height: AppSpacing.sm),
                Container(
                  key: const ValueKey<String>('share-sync-edit-link-warning'),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: _sub.linkInvalid
                        ? palette.dangerSoft
                        : palette.warningSoft.withValues(
                            alpha: dark ? 0.5 : 0.75,
                          ),
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                  ),
                  child: Text(
                    _sub.linkInvalidReason?.trim().isNotEmpty == true
                        ? _sub.linkInvalidReason!.trim()
                        : s.shareSyncLinkInvalidDefault,
                    key: const ValueKey<String>(
                      'share-sync-edit-link-warning-text',
                    ),
                    style: TextStyle(
                      fontSize: 10.8,
                      height: 1.4,
                      color: palette.textSecondary,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              Text(
                _hasPassword
                    ? s.shareSyncEditPasswordStatusSet
                    : s.shareSyncEditPasswordStatusNone,
                key: const ValueKey<String>('share-sync-edit-password-status'),
                style: TextStyle(
                  fontSize: 10.9,
                  height: 1.4,
                  color: palette.textSecondary,
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                key: const ValueKey<String>('share-sync-edit-password-field'),
                controller: _passwordController,
                enabled: !_submitting && !(_hasPassword && _clearPassword),
                obscureText: true,
                onChanged: (_) => setState(() => _submitError = null),
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: s.shareSyncCreatePasswordLabel,
                  hintText: passwordHint,
                  prefixIcon: const Icon(Icons.key_rounded, size: 18),
                ),
              ),
              if (_hasPassword) ...<Widget>[
                const SizedBox(height: 4),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            s.shareSyncEditClearPassword,
                            style: TextStyle(
                              fontSize: 12.2,
                              fontWeight: FontWeight.w600,
                              color: palette.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            s.shareSyncEditClearPasswordDesc,
                            style: TextStyle(
                              fontSize: 10.7,
                              height: 1.35,
                              color: palette.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Switch(
                      key: const ValueKey<String>(
                        'share-sync-edit-clear-password-switch',
                      ),
                      value: _clearPassword,
                      onChanged: _submitting
                          ? null
                          : (bool value) => setState(() {
                              _clearPassword = value;
                              if (value) _passwordController.clear();
                              _submitError = null;
                            }),
                    ),
                  ],
                ),
              ],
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
              if (editableTarget != null) ...<Widget>[
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: <Widget>[
                    ChoiceChip(
                      key: const ValueKey<String>(
                        'share-sync-edit-target-netdisk',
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
                                  _pathController.text = '/';
                                  _submitError = null;
                                });
                              }
                            },
                      label: Text(s.shareSyncCreateTargetNetdisk),
                    ),
                    ChoiceChip(
                      key: const ValueKey<String>(
                        'share-sync-edit-target-local',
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
                                  _pathController.text = '';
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
                  key: const ValueKey<String>('share-sync-edit-path-field'),
                  controller: _pathController,
                  enabled: !_submitting,
                  onChanged: (_) => setState(() => _submitError = null),
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: isNetdisk
                        ? s.shareSyncCreateRemoteLabel
                        : s.shareSyncCreateLocalLabel,
                    hintText: isNetdisk
                        ? s.shareSyncCreateRemoteHint
                        : s.shareSyncCreateLocalHint,
                    errorText: pathError,
                    prefixIcon: Icon(
                      isNetdisk ? Icons.cloud_outlined : Icons.folder_outlined,
                      size: 18,
                    ),
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  s.shareSyncEditTargetExtraNote,
                  key: const ValueKey<String>(
                    'share-sync-edit-target-extra-note',
                  ),
                  style: TextStyle(
                    fontSize: 10.6,
                    height: 1.4,
                    color: palette.textTertiary,
                  ),
                ),
              ] else ...<Widget>[
                _readonlyBox(
                  key: const ValueKey<String>(
                    'share-sync-edit-targets-readonly',
                  ),
                  icon: Icons.lock_outline_rounded,
                  palette: palette,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      for (int i = 0; i < _sub.targets.length; i++)
                        Padding(
                          padding: EdgeInsets.only(
                            bottom: i == _sub.targets.length - 1 ? 0 : 4,
                          ),
                          child: Text(
                            _targetSummary(_sub.targets[i], s),
                            key: ValueKey<String>(
                              'share-sync-edit-target-readonly-$i',
                            ),
                            style: TextStyle(
                              fontSize: 11.8,
                              fontWeight: FontWeight.w600,
                              color: palette.textPrimary,
                            ),
                          ),
                        ),
                      if (_sub.targets.isNotEmpty) const SizedBox(height: 5),
                      Text(
                        targetLockedHint,
                        key: const ValueKey<String>(
                          'share-sync-edit-targets-readonly-note',
                        ),
                        style: TextStyle(
                          fontSize: 10.7,
                          height: 1.4,
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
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
                        'share-sync-edit-conflict-${strategy.wireValue}',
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
                key: const ValueKey<String>('share-sync-edit-conflict-note'),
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
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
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
                              fontSize: 12.2,
                              fontWeight: FontWeight.w700,
                              color: palette.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            s.shareSyncCreateDeleteMissingDesc,
                            style: TextStyle(
                              fontSize: 10.8,
                              height: 1.4,
                              color: palette.textSecondary,
                            ),
                          ),
                          if (_deleteMissing) ...<Widget>[
                            const SizedBox(height: 4),
                            Text(
                              s.shareSyncCreateDeleteMissingRisk,
                              key: const ValueKey<String>(
                                'share-sync-edit-delete-missing-risk',
                              ),
                              style: TextStyle(
                                fontSize: 10.5,
                                height: 1.4,
                                color: palette.warning,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    Switch(
                      key: const ValueKey<String>(
                        'share-sync-edit-delete-missing-switch',
                      ),
                      value: _deleteMissing,
                      onChanged: _submitting
                          ? null
                          : (bool value) => setState(() {
                              _deleteMissing = value;
                              _submitError = null;
                            }),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              ShareSyncAdvancedFields(
                draft: _advanced,
                keyPrefix: 'share-sync-edit',
                isEdit: true,
                enabled: !_submitting,
              ),
              if (_submitError != null) ...<Widget>[
                const SizedBox(height: AppSpacing.md),
                Container(
                  key: const ValueKey<String>('share-sync-edit-error'),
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
                            'share-sync-edit-error-text',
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
            key: const ValueKey<String>('share-sync-edit-cancel'),
            onPressed: _submitting ? null : () => Navigator.of(context).pop(),
            child: Text(s.shareSyncCreateCancel),
          ),
          FilledButton(
            key: const ValueKey<String>('share-sync-edit-submit'),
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
                  _submitting
                      ? s.shareSyncEditSubmitting
                      : s.shareSyncEditSubmit,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
