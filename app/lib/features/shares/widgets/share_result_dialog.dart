import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../data/models.dart';
import '../../../data/providers.dart';
import '../../../shared/widgets/app_snackbar.dart';

/// Result dialog shown after a share is created: link + passcode with copy
/// actions. Reads the injectable clipboard provider so tests never touch the
/// platform channel.
class ShareResultDialog extends ConsumerWidget {
  const ShareResultDialog({super.key, required this.created});

  final ShareCreated created;

  Future<void> _copy(
    BuildContext context,
    WidgetRef ref, {
    required String text,
    required String successMessage,
    required AppStrings s,
  }) async {
    if (text.isEmpty) {
      AppSnackBar.show(context, s.shareCopyFailed, isError: true);
      return;
    }
    try {
      await ref.read(appClipboardProvider).setText(text);
      if (context.mounted) AppSnackBar.show(context, successMessage);
    } catch (_) {
      if (context.mounted) {
        AppSnackBar.show(context, s.shareCopyFailed, isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final String link = created.displayLink;
    final String pwd = created.pwd.trim();
    return AlertDialog(
      key: const ValueKey<String>('share-result-dialog'),
      scrollable: true,
      icon: Icon(Icons.check_circle_rounded, color: palette.success, size: 34),
      title: Text(s.shareCreatedTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            s.shareCreatedSubtitle,
            style: TextStyle(
              fontSize: 12.2,
              height: 1.5,
              color: palette.textSecondary,
            ),
          ),
          const SizedBox(height: 14),
          _ResultField(
            label: s.shareLinkLabel,
            value: link.isEmpty ? '—' : link,
            valueKey: const ValueKey<String>('share-result-link'),
          ),
          const SizedBox(height: 10),
          _ResultField(
            label: s.sharePwdLabel,
            value: pwd.isEmpty ? s.shareNoPwd : pwd,
            valueKey: const ValueKey<String>('share-result-pwd'),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton.icon(
          key: const ValueKey<String>('share-result-copy-link'),
          onPressed: () {
            unawaited(
              _copy(
                context,
                ref,
                text: link,
                successMessage: s.shareLinkCopied,
                s: s,
              ),
            );
          },
          icon: const Icon(Icons.link_rounded, size: 17),
          label: Text(s.shareCopyLink),
        ),
        FilledButton.tonalIcon(
          key: const ValueKey<String>('share-result-copy-pwd'),
          onPressed: () {
            unawaited(
              _copy(
                context,
                ref,
                text: buildShareCopyText(link, pwd),
                successMessage: pwd.isEmpty
                    ? s.shareLinkCopied
                    : s.shareLinkPwdCopied,
                s: s,
              ),
            );
          },
          icon: const Icon(Icons.key_rounded, size: 17),
          label: Text(s.shareCopyLinkPwd),
        ),
        TextButton(
          key: const ValueKey<String>('share-result-close'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(s.actionClose),
        ),
      ],
    );
  }
}

class _ResultField extends StatelessWidget {
  const _ResultField({
    required this.label,
    required this.value,
    required this.valueKey,
  });

  final String label;
  final String value;
  final Key valueKey;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: palette.surfaceSubtle,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: palette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              height: 1.3,
              fontWeight: FontWeight.w600,
              color: palette.textTertiary,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            key: valueKey,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              height: 1.4,
              fontWeight: FontWeight.w600,
              color: palette.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
