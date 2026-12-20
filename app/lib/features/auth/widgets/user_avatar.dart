import 'package:flutter/material.dart';

import '../../../core/theme/app_palette.dart';
import '../../../data/models.dart';

/// Circular account avatar: network image when Core provides one, otherwise a
/// gradient initial tile derived from the account's display name.
class UserAvatar extends StatelessWidget {
  const UserAvatar({super.key, required this.user, this.size = 36});

  final AuthUser user;
  final double size;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final Widget fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            palette.primary,
            Color.lerp(palette.primary, palette.teal, 0.55)!,
          ],
        ),
      ),
      child: Text(
        user.initial,
        style: TextStyle(
          fontSize: size * 0.4,
          fontWeight: FontWeight.w700,
          color: context.isDark ? const Color(0xFF08255B) : Colors.white,
        ),
      ),
    );
    final String url = user.avatarUrl?.trim() ?? '';
    if (url.isEmpty) return fallback;
    return ClipOval(
      child: Image.network(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (BuildContext context, Object error, StackTrace? stack) =>
            fallback,
        loadingBuilder:
            (BuildContext context, Widget child, ImageChunkEvent? progress) =>
                progress == null ? child : fallback,
      ),
    );
  }
}
