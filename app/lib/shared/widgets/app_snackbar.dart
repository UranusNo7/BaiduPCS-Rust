import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';

/// Consistent floating snack bar used for lightweight operation feedback.
abstract final class AppSnackBar {
  static void show(
    BuildContext context,
    String message, {
    bool isError = false,
  }) {
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    if (messenger == null) return;
    final ThemeData theme = Theme.of(context);
    final bool desktop =
        MediaQuery.sizeOf(context).width >= AppBreakpoints.compact;
    final Color foreground =
        theme.snackBarTheme.contentTextStyle?.color ??
        theme.colorScheme.onInverseSurface;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        width: desktop ? 460 : null,
        duration: Duration(milliseconds: isError ? 3600 : 2400),
        content: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              isError
                  ? Icons.error_outline_rounded
                  : Icons.check_circle_outline_rounded,
              size: 17,
              color: isError
                  ? const Color(0xFFFF9AA2)
                  : const Color(0xFF7FE0AA),
            ),
            const SizedBox(width: AppSpacing.sm),
            Flexible(
              child: Text(message, style: TextStyle(color: foreground)),
            ),
          ],
        ),
      ),
    );
  }
}
