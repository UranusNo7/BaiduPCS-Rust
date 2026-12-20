import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/app_formatters.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../shared/widgets/app_snackbar.dart';
import '../auth/auth_controller.dart';
import 'backup_controller.dart';

enum _KeyBusy { generate, import, export, deprecate }

/// Transient holder used only to move plaintext key material from the
/// management operation into the reveal dialog's State. The reveal dialog
/// consumes and nulls [value] in `initState`; nothing else retains it.
class _RevealSecret {
  _RevealSecret(this.value);
  String? value;
}

/// Shows the backup encryption key management dialog.
Future<void> showBackupKeyDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    routeSettings: const RouteSettings(name: 'backup-key-dialog'),
    builder: (BuildContext dialogContext) => const BackupKeyDialog(),
  );
}

bool _isKeyDialogRouteName(String? name) {
  if (name == null) return false;
  if (name == 'backup-key-dialog') return true;
  if (name.startsWith('backup-key-') && name.endsWith('-dialog')) return true;
  if (name == 'backup-key-deprecate-dialog') return true;
  if (name == 'backup-force-delete-dialog') return true;
  return false;
}

/// Pops every key-management dialog/reveal/confirmation route (used when the
/// active account changes or the user logs out) so no stale status, input or
/// plaintext key survives a session switch.
void _dismissKeyDialogsForAccountChange(BuildContext context) {
  final NavigatorState? navigator = Navigator.maybeOf(
    context,
    rootNavigator: true,
  );
  if (navigator == null || !navigator.mounted) return;
  navigator.popUntil((Route<dynamic> route) {
    return !_isKeyDialogRouteName(route.settings.name);
  });
}

/// Clears/dismisses key dialogs when the signed-in account uid changes or the
/// session logs out. The initial account is captured on the first build.
mixin _KeyDialogAccountGuard<T extends ConsumerStatefulWidget>
    on ConsumerState<T> {
  String? _accountUid;
  bool _accountCaptured = false;
  bool _dismissScheduled = false;

  void guardKeyDialogAccount(BuildContext context) {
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
      if (mounted) _dismissKeyDialogsForAccountChange(context);
    });
  }
}

String _keyErrorMessage(
  Object error,
  AppStrings s, {
  Iterable<String> secrets = const <String>[],
}) {
  String message;
  if (error is CoreException) {
    final String trimmed = error.message.trim();
    if (error.code == 'DEMO_UNAVAILABLE') {
      message = s.demoCoreError;
    } else if (trimmed.isNotEmpty) {
      message = trimmed;
    } else {
      message = s.genericError;
    }
  } else {
    message = s.genericError;
  }
  // Never echo imported/secret material through an error message, even if a
  // future/localized Core error includes it.
  for (final String secret in secrets) {
    final String raw = secret;
    final String trimmed = secret.trim();
    if (raw.isNotEmpty) message = message.replaceAll(raw, '[REDACTED]');
    if (trimmed.isNotEmpty && trimmed != raw) {
      message = message.replaceAll(trimmed, '[REDACTED]');
    }
  }
  return message;
}

class BackupKeyDialog extends ConsumerStatefulWidget {
  const BackupKeyDialog({super.key});

  @override
  ConsumerState<BackupKeyDialog> createState() => _BackupKeyDialogState();
}

class _BackupKeyDialogState extends ConsumerState<BackupKeyDialog>
    with _KeyDialogAccountGuard<BackupKeyDialog> {
  final TextEditingController _importController = TextEditingController();
  _KeyBusy? _busy;
  String? _error;
  String? _importError;
  bool _useChaCha = false;

  bool get _isBusy => _busy != null;
  String? get _algorithm =>
      _useChaCha ? kBackupKeyAlgorithmChaCha : null;

  @override
  void dispose() {
    _importController.value = const TextEditingValue();
    _importController.dispose();
    _error = null;
    _importError = null;
    super.dispose();
  }

  void _presentReveal(BackupKeyMaterial? material, {required bool exported}) {
    if (material == null || material.key.isEmpty) return;
    final _RevealSecret secret = _RevealSecret(material.key);
    material = null;
        unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        routeSettings: const RouteSettings(name: 'backup-key-reveal-dialog'),
        builder: (BuildContext dialogContext) =>
            _BackupKeyRevealDialog(secret: secret, exported: exported),
      ),
    );
  }

  Future<bool> _confirm({
    required String dialogKey,
    required String cancelKey,
    required String confirmKey,
    required String title,
    required String body,
    required String confirmLabel,
    bool danger = false,
  }) async {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool? result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      routeSettings: RouteSettings(name: dialogKey),
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          key: ValueKey<String>(dialogKey),
          scrollable: true,
          icon: danger
              ? Icon(Icons.warning_amber_rounded, color: palette.danger)
              : Icon(Icons.key_rounded, color: palette.primary),
          title: Text(title),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Text(
              body,
              style: TextStyle(
                fontSize: 13,
                height: 1.5,
                color: palette.textSecondary,
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              key: ValueKey<String>(cancelKey),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(s.actionCancel),
            ),
            FilledButton(
              key: ValueKey<String>(confirmKey),
              style: danger
                  ? FilledButton.styleFrom(
                      backgroundColor: palette.danger,
                      foregroundColor: Colors.white,
                    )
                  : null,
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(confirmLabel),
            ),
          ],
        );
      },
    );
    return result == true;
  }

  Future<void> _generate() async {
    if (_isBusy) return;
    final AppStrings s = AppStrings.of(context);
    final BackupEncryptionStatus? status =
        ref.read(backupEncryptionStatusProvider).value;
    final bool hasKey = status?.hasKey ?? false;
    final bool confirmed = await _confirm(
      dialogKey: 'backup-key-generate-confirm-dialog',
      cancelKey: 'backup-key-generate-cancel',
      confirmKey: 'backup-key-generate-confirm',
      title: s.backupKeyGenerateConfirmTitle,
      body: hasKey
          ? s.backupKeyGenerateConfirmExistingBody
          : s.backupKeyGenerateConfirmNewBody,
      confirmLabel: s.backupKeyGenerateConfirm,
    );
    if (!confirmed || !mounted) return;
    setState(() {
      _busy = _KeyBusy.generate;
      _error = null;
    });
    BackupKeyMaterial? material;
    try {
      material = await ref
          .read(backupEncryptionStatusProvider.notifier)
          .generateKey(algorithm: _algorithm);
    } catch (error) {
      if (mounted) {
        setState(() => _error = _keyErrorMessage(error, s));
      }
      return;
    } finally {
      if (mounted) setState(() => _busy = null);
    }
    if (!mounted) return;
    _presentReveal(material, exported: false);
    material = null;
  }

  Future<void> _import() async {
    if (_isBusy) return;
    final AppStrings s = AppStrings.of(context);
    final String raw = _importController.text;
    final String trimmed = raw.trim();
    if (trimmed.isEmpty) {
      setState(() {
        _importError = s.backupKeyImportEmptyError;
        _error = null;
      });
      return;
    }
    setState(() {
      _importError = null;
      _error = null;
    });
    final BackupEncryptionStatus? status =
        ref.read(backupEncryptionStatusProvider).value;
    if (status?.hasKey ?? false) {
      final bool confirmed = await _confirm(
        dialogKey: 'backup-key-import-confirm-dialog',
        cancelKey: 'backup-key-import-cancel',
        confirmKey: 'backup-key-import-confirm',
        title: s.backupKeyImportConfirmTitle,
        body: s.backupKeyImportConfirmBody,
        confirmLabel: s.backupKeyImportConfirm,
      );
      if (!confirmed || !mounted) return;
    }
    if (!mounted) return;
    setState(() {
      _busy = _KeyBusy.import;
      _error = null;
    });
    bool succeeded = false;
    try {
      await ref
          .read(backupEncryptionStatusProvider.notifier)
          .importKey(key: trimmed, algorithm: _algorithm);
      if (!mounted) return;
      _importController.clear();
      setState(() => _importError = null);
      succeeded = true;
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = _keyErrorMessage(
            error,
            s,
            secrets: <String>[raw, trimmed],
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
    if (succeeded && mounted) {
      AppSnackBar.show(context, s.backupKeyImportSuccessToast);
    }
  }

  Future<void> _export() async {
    if (_isBusy) return;
    final BackupEncryptionStatus? status =
        ref.read(backupEncryptionStatusProvider).value;
    if (status == null || !status.hasKey) return;
    final AppStrings s = AppStrings.of(context);
    final bool confirmed = await _confirm(
      dialogKey: 'backup-key-export-confirm-dialog',
      cancelKey: 'backup-key-export-cancel',
      confirmKey: 'backup-key-export-confirm',
      title: s.backupKeyExportConfirmTitle,
      body: s.backupKeyExportConfirmBody,
      confirmLabel: s.backupKeyExportConfirm,
    );
    if (!confirmed || !mounted) return;
    setState(() {
      _busy = _KeyBusy.export;
      _error = null;
    });
    BackupKeyMaterial? material;
    try {
      material = await ref
          .read(backupEncryptionStatusProvider.notifier)
          .exportKey();
    } catch (error) {
      if (mounted) {
        setState(() => _error = _keyErrorMessage(error, s));
      }
      return;
    } finally {
      if (mounted) setState(() => _busy = null);
    }
    if (!mounted) return;
    _presentReveal(material, exported: true);
    material = null;
  }

  Future<void> _deprecate() async {
    if (_isBusy) return;
    final BackupEncryptionStatus? status =
        ref.read(backupEncryptionStatusProvider).value;
    if (status == null || !status.hasKey) return;
    final AppStrings s = AppStrings.of(context);
    final bool confirmed = await _confirm(
      dialogKey: 'backup-key-deprecate-dialog',
      cancelKey: 'backup-key-deprecate-cancel',
      confirmKey: 'backup-key-deprecate-confirm',
      title: s.backupKeyDeprecateTitle,
      body: s.backupKeyDeprecateBody,
      confirmLabel: s.backupKeyDeprecateConfirm,
      danger: true,
    );
    if (!confirmed || !mounted) return;
    setState(() {
      _busy = _KeyBusy.deprecate;
      _error = null;
    });
    bool succeeded = false;
    try {
      await ref.read(backupEncryptionStatusProvider.notifier).deleteKey();
      succeeded = true;
    } catch (error) {
      if (mounted) {
        setState(() => _error = _keyErrorMessage(error, s));
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
    if (succeeded && mounted) {
      AppSnackBar.show(context, s.backupKeyDeprecatedToast);
    }
  }

  Future<void> _openForceDelete() async {
    if (_isBusy) return;
    final AppStrings s = AppStrings.of(context);
    final bool? cleared = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      routeSettings: const RouteSettings(name: 'backup-force-delete-dialog'),
      builder: (BuildContext dialogContext) =>
          const _ForceDeleteBackupKeyDialog(),
    );
    if (cleared == true && mounted) {
      AppSnackBar.show(context, s.backupKeyForceDeletedToast);
    }
  }

  Widget _statusLine(
    String label,
    String valueKey,
    String value, {
    Color? valueColor,
  }) {
    final AppPalette palette = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            flex: 2,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                height: 1.4,
                color: palette.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 3,
            child: Text(
              value,
              key: ValueKey<String>(valueKey),
              style: TextStyle(
                fontSize: 12.5,
                height: 1.4,
                fontWeight: FontWeight.w700,
                color: valueColor ?? palette.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String text) {
    final AppPalette palette = context.palette;
    return Text(
      text,
      style: TextStyle(
        fontSize: 13,
        height: 1.35,
        fontWeight: FontWeight.w700,
        color: palette.textPrimary,
      ),
    );
  }

  Widget _bodyText(String text) {
    final AppPalette palette = context.palette;
    return Text(
      text,
      style: TextStyle(
        fontSize: 11.8,
        height: 1.45,
        color: palette.textSecondary,
      ),
    );
  }

  Widget _errorBox(String key, String textKey, String message) {
    final AppPalette palette = context.palette;
    return Container(
      key: ValueKey<String>(key),
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: palette.danger.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppRadii.sm),
        border: Border.all(color: palette.danger.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.error_outline_rounded, size: 16, color: palette.danger),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              message,
              key: ValueKey<String>(textKey),
              style: TextStyle(
                fontSize: 12,
                height: 1.4,
                fontWeight: FontWeight.w600,
                color: palette.danger,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    guardKeyDialogAccount(context);
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final AsyncValue<BackupEncryptionStatus> async = ref.watch(
      backupEncryptionStatusProvider,
    );
    final BackupEncryptionStatus? status = async.value;
    final bool hasKey = status?.hasKey ?? false;
    final bool busy = _isBusy;
    final Widget spinner = SizedBox(
      width: 14,
      height: 14,
      child: CircularProgressIndicator(strokeWidth: 2, color: palette.primary),
    );

    Widget statusSection() {
      if (async.isLoading && status == null) {
        return Row(
          children: <Widget>[
            spinner,
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                s.backupKeyStatusLoading,
                key: const ValueKey<String>('backup-key-status-loading'),
                style: TextStyle(
                  fontSize: 12,
                  color: palette.textSecondary,
                ),
              ),
            ),
          ],
        );
      }
      if (status == null) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              async.hasError
                  ? _keyErrorMessage(async.error!, s)
                  : s.genericError,
              key: const ValueKey<String>('backup-key-status-error'),
              style: TextStyle(fontSize: 12, color: palette.danger),
            ),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const ValueKey<String>('backup-key-status-retry'),
                onPressed: busy
                    ? null
                    : () => ref.invalidate(backupEncryptionStatusProvider),
                child: Text(s.backupRetryAction),
              ),
            ),
          ],
        );
      }
      final DateTime? createdAt = status.keyCreatedAt;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _statusLine(
            s.backupStatusEncryptionEnabled,
            'backup-key-status-enabled',
            status.enabled
                ? s.backupStatusEncryptionOn
                : s.backupStatusEncryptionOff,
            valueColor: status.enabled ? palette.success : palette.textSecondary,
          ),
          _statusLine(
            s.backupKeyStatusHasKeyLabel,
            'backup-key-status-key',
            status.hasKey
                ? s.backupKeyStatusHasKeyYes
                : s.backupKeyStatusHasKeyNo,
            valueColor: status.hasKey ? palette.success : palette.warning,
          ),
          _statusLine(
            s.backupStatusEncryptionAlgorithm,
            'backup-key-status-algorithm',
            status.displayAlgorithm.isEmpty
                ? s.backupStatusNotAvailable
                : status.displayAlgorithm,
          ),
          _statusLine(
            s.backupStatusKeyCreatedAt,
            'backup-key-status-created',
            createdAt == null
                ? s.backupStatusNotAvailable
                : AppFormatters.dateTime(createdAt),
          ),
        ],
      );
    }

    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        key: const ValueKey<String>('backup-key-dialog'),
        scrollable: true,
        icon: Icon(Icons.key_rounded, color: palette.primary, size: 30),
        title: Text(s.backupKeyDialogTitle),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _bodyText(s.backupKeyDialogSubtitle),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                decoration: BoxDecoration(
                  color: palette.surfaceSubtle.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  border: Border.all(color: palette.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    _sectionTitle(s.backupKeyStatusSectionTitle),
                    const SizedBox(height: 5),
                    statusSection(),
                  ],
                ),
              ),
              if (status != null && !hasKey) ...<Widget>[
                const SizedBox(height: 8),
                Container(
                  key: const ValueKey<String>('backup-key-no-key-hint'),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: palette.warningSoft.withValues(alpha: 0.75),
                    borderRadius: BorderRadius.circular(AppRadii.sm),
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
                          s.backupKeyNoKeyHint,
                          style: TextStyle(
                            fontSize: 11,
                            height: 1.4,
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (_error != null) ...<Widget>[
                const SizedBox(height: 10),
                _errorBox('backup-key-error', 'backup-key-error-text', _error!),
              ],
              const SizedBox(height: 14),
              _sectionTitle(s.backupKeyAlgorithmSectionTitle),
              const SizedBox(height: 2),
              _bodyText(s.backupKeyAlgorithmNote),
              const SizedBox(height: 7),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: <Widget>[
                  ChoiceChip(
                    key: const ValueKey<String>('backup-key-algorithm-aes'),
                    label: const Text(kBackupKeyAlgorithmAes),
                    selected: !_useChaCha,
                    onSelected: busy
                        ? null
                        : (bool selected) {
                            if (!selected) return;
                            setState(() {
                              _useChaCha = false;
                              _error = null;
                            });
                          },
                  ),
                  ChoiceChip(
                    key: const ValueKey<String>('backup-key-algorithm-chacha'),
                    label: const Text(kBackupKeyAlgorithmChaCha),
                    selected: _useChaCha,
                    onSelected: busy
                        ? null
                        : (bool selected) {
                            if (!selected) return;
                            setState(() {
                              _useChaCha = true;
                              _error = null;
                            });
                          },
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const Divider(height: 1),
              const SizedBox(height: 12),
              _sectionTitle(s.backupKeyGenerateSectionTitle),
              const SizedBox(height: 3),
              _bodyText(s.backupKeyGenerateBody),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  key: const ValueKey<String>('backup-key-generate'),
                  onPressed: busy ? null : () => unawaited(_generate()),
                  icon: _busy == _KeyBusy.generate
                      ? spinner
                      : const Icon(Icons.auto_awesome_outlined, size: 17),
                  label: Text(
                    _busy == _KeyBusy.generate
                        ? s.backupKeyGenerating
                        : s.backupKeyGenerateAction,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Divider(height: 1),
              const SizedBox(height: 12),
              _sectionTitle(s.backupKeyImportSectionTitle),
              const SizedBox(height: 3),
              _bodyText(s.backupKeyImportBody),
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey<String>('backup-key-import-input'),
                controller: _importController,
                enabled: !busy,
                minLines: 3,
                maxLines: 5,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.multiline,
                style: const TextStyle(
                  fontSize: 12.5,
                  height: 1.4,
                  fontFamily: 'monospace',
                ),
                decoration: InputDecoration(
                  labelText: s.backupKeyImportLabel,
                  hintText: s.backupKeyImportHint,
                  errorText: _importError,
                  errorMaxLines: 3,
                  alignLabelWithHint: true,
                  border: const OutlineInputBorder(),
                ),
                onChanged: (_) {
                  if (_importError != null || _error != null) {
                    setState(() {
                      _importError = null;
                      _error = null;
                    });
                  }
                },
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  key: const ValueKey<String>('backup-key-import'),
                  onPressed: busy ? null : () => unawaited(_import()),
                  icon: _busy == _KeyBusy.import
                      ? spinner
                      : const Icon(Icons.download_rounded, size: 17),
                  label: Text(
                    _busy == _KeyBusy.import
                        ? s.backupKeyImporting
                        : s.backupKeyImportAction,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Divider(height: 1),
              const SizedBox(height: 12),
              _sectionTitle(s.backupKeyCurrentActionsTitle),
              const SizedBox(height: 3),
              _bodyText(s.backupKeyExportBody),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  OutlinedButton.icon(
                    key: const ValueKey<String>('backup-key-export'),
                    onPressed: busy || !hasKey
                        ? null
                        : () => unawaited(_export()),
                    icon: _busy == _KeyBusy.export
                        ? spinner
                        : const Icon(Icons.visibility_outlined, size: 17),
                    label: Text(
                      _busy == _KeyBusy.export
                          ? s.backupKeyExporting
                          : s.backupKeyExportAction,
                    ),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey<String>('backup-key-deprecate'),
                    onPressed: busy || !hasKey
                        ? null
                        : () => unawaited(_deprecate()),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: palette.danger,
                    ),
                    icon: _busy == _KeyBusy.deprecate
                        ? spinner
                        : const Icon(Icons.key_off_outlined, size: 17),
                    label: Text(
                      _busy == _KeyBusy.deprecate
                          ? s.backupKeyDeprecating
                          : s.backupKeyDeprecateAction,
                    ),
                  ),
                ],
              ),
              if (!hasKey && status != null) ...<Widget>[
                const SizedBox(height: 6),
                _bodyText(s.backupKeyExportDisabledHint),
              ],
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: palette.danger.withValues(alpha: 0.07),
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  border: Border.all(
                    color: palette.danger.withValues(alpha: 0.35),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      s.backupKeyDangerSectionTitle,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.35,
                        fontWeight: FontWeight.w700,
                        color: palette.danger,
                      ),
                    ),
                    const SizedBox(height: 4),
                    _bodyText(s.backupKeyForceDeleteBody),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FilledButton.icon(
                        key: const ValueKey<String>('backup-key-force-delete'),
                        style: FilledButton.styleFrom(
                          backgroundColor: palette.danger,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: busy
                            ? null
                            : () => unawaited(_openForceDelete()),
                        icon: const Icon(
                          Icons.delete_forever_outlined,
                          size: 17,
                        ),
                        label: Text(s.backupKeyForceDeleteAction),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('backup-key-close'),
            onPressed: busy ? null : () => Navigator.of(context).pop(),
            child: Text(s.backupKeyCloseAction),
          ),
        ],
      ),
    );
  }
}

/// Strong confirmation for irreversible force-delete of all keys. The action
/// is performed inside this dialog so failures retain the dialog, the checked
/// acknowledgement and the Core error message.
class _ForceDeleteBackupKeyDialog extends ConsumerStatefulWidget {
  const _ForceDeleteBackupKeyDialog();

  @override
  ConsumerState<_ForceDeleteBackupKeyDialog> createState() =>
      _ForceDeleteBackupKeyDialogState();
}

class _ForceDeleteBackupKeyDialogState
    extends ConsumerState<_ForceDeleteBackupKeyDialog>
    with _KeyDialogAccountGuard<_ForceDeleteBackupKeyDialog> {
  bool _ack = false;
  bool _busy = false;
  String? _error;

  void _setAck(bool value) {
    if (_busy) return;
    setState(() => _ack = value);
  }

  Future<void> _confirm() async {
    if (_busy || !_ack) return;
    final AppStrings s = AppStrings.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(backupEncryptionStatusProvider.notifier).forceDeleteKey();
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _keyErrorMessage(error, s);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    guardKeyDialogAccount(context);
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final Widget spinner = SizedBox(
      width: 14,
      height: 14,
      child: CircularProgressIndicator(
        strokeWidth: 2,
        color: Colors.white,
      ),
    );
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        key: const ValueKey<String>('backup-force-delete-dialog'),
        scrollable: true,
        icon: Icon(Icons.delete_forever_outlined, color: palette.danger),
        title: Text(s.backupKeyForceDeleteTitle),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: palette.danger.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  border: Border.all(
                    color: palette.danger.withValues(alpha: 0.45),
                  ),
                ),
                child: Text(
                  s.backupKeyForceDeleteWarning,
                  key: const ValueKey<String>('backup-force-delete-warning'),
                  style: TextStyle(
                    fontSize: 12.8,
                    height: 1.5,
                    fontWeight: FontWeight.w600,
                    color: palette.danger,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  SizedBox(
                    width: 32,
                    height: 30,
                    child: Checkbox(
                      key: const ValueKey<String>('backup-force-delete-ack'),
                      value: _ack,
                      onChanged: _busy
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
                      onTap: _busy ? null : () => _setAck(!_ack),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 5, bottom: 5),
                        child: Text(
                          s.backupKeyForceDeleteAckLabel,
                          style: TextStyle(
                            fontSize: 12.5,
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
              if (_error != null) ...<Widget>[
                const SizedBox(height: 10),
                Container(
                  key: const ValueKey<String>('backup-force-delete-error'),
                  padding: const EdgeInsets.all(9),
                  decoration: BoxDecoration(
                    color: palette.danger.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                    border: Border.all(
                      color: palette.danger.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    _error!,
                    key: const ValueKey<String>(
                      'backup-force-delete-error-text',
                    ),
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      fontWeight: FontWeight.w600,
                      color: palette.danger,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('backup-force-delete-cancel'),
            onPressed:
                _busy ? null : () => Navigator.of(context).pop(false),
            child: Text(s.actionCancel),
          ),
          FilledButton(
            key: const ValueKey<String>('backup-force-delete-confirm'),
            style: FilledButton.styleFrom(
              backgroundColor: palette.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: (!_ack || _busy) ? null : () => unawaited(_confirm()),
            child: _busy
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      spinner,
                      const SizedBox(width: 6),
                      Text(s.backupKeyForceDeleting),
                    ],
                  )
                : Text(s.backupKeyForceDeleteConfirm),
          ),
        ],
      ),
    );
  }
}

/// Reveal-only dialog. Plaintext lives solely in [_key] in this State; it is
/// consumed from the one-shot holder at init and nulled before pop/dispose.
class _BackupKeyRevealDialog extends ConsumerStatefulWidget {
  const _BackupKeyRevealDialog({
    required this.secret,
    required this.exported,
  });

  final _RevealSecret secret;
  final bool exported;

  @override
  ConsumerState<_BackupKeyRevealDialog> createState() =>
      _BackupKeyRevealDialogState();
}

class _BackupKeyRevealDialogState extends ConsumerState<_BackupKeyRevealDialog>
    with _KeyDialogAccountGuard<_BackupKeyRevealDialog> {
  String? _key;
  bool _copying = false;

  @override
  void initState() {
    super.initState();
    _key = widget.secret.value;
    widget.secret.value = null;
  }

  @override
  void dispose() {
    _key = null;
    _copying = false;
    super.dispose();
  }

  Future<void> _copy() async {
    final String? key = _key;
    if (key == null || _copying) return;
    final AppStrings s = AppStrings.of(context);
    setState(() => _copying = true);
    try {
      await ref.read(appClipboardProvider).setText(key);
      if (mounted) AppSnackBar.show(context, s.backupKeyCopiedToast);
    } catch (_) {
      if (mounted) {
        AppSnackBar.show(context, s.backupKeyCopyFailedToast, isError: true);
      }
    } finally {
      if (mounted) setState(() => _copying = false);
    }
  }

  void _close() {
    if (_copying) return;
    _key = null;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    guardKeyDialogAccount(context);
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final Widget spinner = SizedBox(
      width: 14,
      height: 14,
      child: CircularProgressIndicator(strokeWidth: 2),
    );
    return PopScope(
      canPop: !_copying,
      child: AlertDialog(
        key: const ValueKey<String>('backup-key-reveal-dialog'),
        scrollable: true,
        icon: Icon(
          Icons.warning_amber_rounded,
          color: palette.warning,
          size: 34,
        ),
        title: Text(
          widget.exported
              ? s.backupKeyRevealExportTitle
              : s.backupKeyRevealGeneratedTitle,
          key: const ValueKey<String>('backup-key-reveal-title'),
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: palette.warningSoft.withValues(alpha: 0.8),
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  border: Border.all(
                    color: palette.warning.withValues(alpha: 0.55),
                  ),
                ),
                child: Text(
                  s.backupKeyRevealWarning,
                  key: const ValueKey<String>('backup-key-reveal-warning'),
                  style: TextStyle(
                    fontSize: 12.8,
                    height: 1.5,
                    fontWeight: FontWeight.w700,
                    color: palette.textPrimary,
                  ),
                ),
              ),
              const SizedBox(height: 9),
              Text(
                s.backupKeyRevealMemoryNote,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.45,
                  color: palette.textSecondary,
                ),
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: palette.surfaceSubtle.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  border: Border.all(color: palette.border),
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SelectableText(
                    _key ?? '',
                    key: const ValueKey<String>('backup-key-reveal-value'),
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.5,
                      fontFamily: 'monospace',
                      color: palette.textPrimary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: <Widget>[
          OutlinedButton.icon(
            key: const ValueKey<String>('backup-key-copy'),
            onPressed: (_copying || _key == null) ? null : () => unawaited(_copy()),
            icon: _copying
                ? spinner
                : const Icon(Icons.copy_rounded, size: 17),
            label: Text(
              _copying ? s.backupKeyCopying : s.backupKeyCopyAction,
            ),
          ),
          FilledButton(
            key: const ValueKey<String>('backup-key-reveal-close'),
            onPressed: _copying ? null : _close,
            child: Text(s.backupKeyRevealClose),
          ),
        ],
      ),
    );
  }
}
