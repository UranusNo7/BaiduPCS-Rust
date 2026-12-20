import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../data/repositories.dart';
import 'widgets/share_choice_tile.dart';

/// Opens the create-share dialog (validity + optional passcode).
///
/// Returns the created share when Core/fake created one, or null when the
/// user cancelled. On failure the dialog stays open with an inline Core
/// message and preserved inputs.
Future<ShareCreated?> showShareCreateDialog(
  BuildContext context, {
  required List<String> paths,
}) {
  return showDialog<ShareCreated>(
    context: context,
    barrierDismissible: false,
    builder: (BuildContext dialogContext) =>
        ShareCreateDialog(paths: List<String>.of(paths)),
  );
}

class ShareCreateDialog extends ConsumerStatefulWidget {
  const ShareCreateDialog({super.key, required this.paths});

  final List<String> paths;

  @override
  ConsumerState<ShareCreateDialog> createState() => _ShareCreateDialogState();
}

class _ShareCreateDialogState extends ConsumerState<ShareCreateDialog> {
  final TextEditingController _pwdController = TextEditingController();
  int _period = 7;
  bool _submitting = false;
  String? _pwdError;
  String? _errorText;

  @override
  void dispose() {
    _pwdController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final AppStrings s = AppStrings.of(context);
    final String rawPwd = _pwdController.text.trim();
    String? pwdError;
    if (rawPwd.isNotEmpty && !RegExp(r'^[A-Za-z0-9]{4}$').hasMatch(rawPwd)) {
      pwdError = s.sharePwdInvalid;
    }
    if (pwdError != null) {
      setState(() {
        _pwdError = pwdError;
        _errorText = null;
      });
      return;
    }
    setState(() {
      _submitting = true;
      _pwdError = null;
      _errorText = null;
    });
    final ShareRepository repository = ref.read(shareRepositoryProvider);
    try {
      final ShareCreated created = await repository.create(
        paths: List<String>.of(widget.paths),
        period: _period,
        pwd: rawPwd.isEmpty ? null : rawPwd,
      );
      if (!mounted) return;
      Navigator.of(context).pop(created);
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

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    return PopScope(
      canPop: !_submitting,
      child: AlertDialog(
        key: const ValueKey<String>('share-create-dialog'),
        scrollable: true,
        icon: Icon(Icons.share_rounded, color: palette.primary),
        title: Text(s.shareCreateTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              s.shareCreateSubtitle,
              style: TextStyle(
                fontSize: 12.2,
                height: 1.5,
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              s.shareSelectedPathsTitle(widget.paths.length),
              style: TextStyle(
                fontSize: 11,
                height: 1.3,
                fontWeight: FontWeight.w600,
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            Container(
              key: const ValueKey<String>('share-create-paths'),
              constraints: const BoxConstraints(maxHeight: 150),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: palette.surfaceSubtle,
                borderRadius: BorderRadius.circular(AppRadii.lg),
                border: Border.all(color: palette.border),
              ),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    for (int i = 0; i < widget.paths.length; i++)
                      Padding(
                        padding: EdgeInsets.only(top: i == 0 ? 0 : 6),
                        child: Row(
                          children: <Widget>[
                            Icon(
                              Icons.insert_drive_file_outlined,
                              size: 14,
                              color: palette.textTertiary,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Tooltip(
                                message: widget.paths[i],
                                child: Text(
                                  widget.paths[i],
                                  key: ValueKey<String>('share-create-path-$i'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    height: 1.35,
                                    color: palette.textPrimary,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              s.shareValidityLabel,
              style: TextStyle(
                fontSize: 11,
                height: 1.3,
                fontWeight: FontWeight.w600,
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final int period in kShareCreatePeriods)
                  ShareChoiceTile(
                    key: ValueKey<String>('share-create-period-$period'),
                    label: period == 0
                        ? s.sharesPermanent
                        : s.shareDays(period),
                    selected: _period == period,
                    enabled: !_submitting,
                    onTap: () => setState(() => _period = period),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              key: const ValueKey<String>('share-create-pwd-field'),
              controller: _pwdController,
              enabled: !_submitting,
              autocorrect: false,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) {
                if (!_submitting) unawaited(_submit());
              },
              decoration: InputDecoration(
                labelText: s.sharePwdFieldLabel,
                hintText: s.sharePwdFieldHint,
                errorText: _pwdError,
                errorMaxLines: 2,
                prefixIcon: const Icon(Icons.key_rounded, size: 18),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onChanged: (_) {
                if (_pwdError != null || _errorText != null) {
                  setState(() {
                    _pwdError = null;
                    _errorText = null;
                  });
                }
              },
            ),
            if (_errorText != null) ...<Widget>[
              const SizedBox(height: 10),
              Container(
                key: const ValueKey<String>('share-create-error'),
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
                        key: const ValueKey<String>('share-create-error-text'),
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
            key: const ValueKey<String>('share-create-cancel'),
            onPressed: _submitting ? null : () => Navigator.of(context).pop(),
            child: Text(s.actionCancel),
          ),
          FilledButton(
            key: const ValueKey<String>('share-create-submit'),
            onPressed: _submitting ? null : () => unawaited(_submit()),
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
                Text(_submitting ? s.shareCreating : s.shareCreateSubmit),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
