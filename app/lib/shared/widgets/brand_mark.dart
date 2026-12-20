import 'package:flutter/material.dart';

import '../../core/theme/app_palette.dart';

/// Gradient brand tile with the BaiduPCS cloud mark.
///
/// Shared by the sidebar, login / auth gate screens and the settings about
/// section so the product mark stays pixel-consistent everywhere.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 34});

  final double size;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            palette.primary,
            Color.lerp(palette.primary, palette.teal, 0.55)!,
          ],
        ),
        borderRadius: BorderRadius.circular(size * 0.3),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: palette.primary.withValues(
              alpha: context.isDark ? 0.22 : 0.28,
            ),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Icon(
        Icons.cloud_rounded,
        size: size * 0.56,
        color: context.isDark ? const Color(0xFF08255B) : Colors.white,
      ),
    );
  }
}
