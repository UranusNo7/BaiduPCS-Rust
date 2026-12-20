import 'package:flutter/material.dart';

import '../../../core/theme/app_palette.dart';
import '../../../core/theme/app_tokens.dart';

/// Selectable pill-like option used by the share create / modify-expiry
/// dialogs. Custom-drawn instead of RadioListTile to keep compact sizing and
/// deterministic keys on phones.
class ShareChoiceTile extends StatelessWidget {
  const ShareChoiceTile({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.enabled = true,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final bool dark = context.isDark;
    final Color accent = palette.primary;
    return Material(
      color: selected
          ? accent.withValues(alpha: dark ? 0.22 : 0.10)
          : palette.surfaceSubtle,
      borderRadius: BorderRadius.circular(AppRadii.lg),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadii.lg),
            border: Border.all(
              color: selected ? accent.withValues(alpha: 0.55) : palette.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 16,
                color: enabled
                    ? (selected ? accent : palette.textTertiary)
                    : palette.textTertiary.withValues(alpha: 0.5),
              ),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.3,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: enabled
                      ? (selected ? accent : palette.textSecondary)
                      : palette.textTertiary.withValues(alpha: 0.6),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
