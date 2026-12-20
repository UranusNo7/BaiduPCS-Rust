import 'package:flutter/material.dart';

/// Semantic colour tokens that complement Material's [ColorScheme].
///
/// [ColorScheme] feeds Material components; [AppPalette] holds the extra
/// surfaces, text tones and status colours our custom surfaces need.
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.canvas,
    required this.canvasAccent,
    required this.sidebar,
    required this.surface,
    required this.surfaceSubtle,
    required this.surfaceHover,
    required this.border,
    required this.borderStrong,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.primary,
    required this.onPrimary,
    required this.primarySoft,
    required this.primarySoftStrong,
    required this.teal,
    required this.tealSoft,
    required this.success,
    required this.successSoft,
    required this.warning,
    required this.warningSoft,
    required this.danger,
    required this.dangerSoft,
    required this.skeleton,
    required this.skeletonStrong,
    required this.shadow,
  });

  final Color canvas;
  final Color canvasAccent;
  final Color sidebar;
  final Color surface;
  final Color surfaceSubtle;
  final Color surfaceHover;
  final Color border;
  final Color borderStrong;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color primary;
  final Color onPrimary;
  final Color primarySoft;
  final Color primarySoftStrong;
  final Color teal;
  final Color tealSoft;
  final Color success;
  final Color successSoft;
  final Color warning;
  final Color warningSoft;
  final Color danger;
  final Color dangerSoft;
  final Color skeleton;
  final Color skeletonStrong;
  final Color shadow;

  static const AppPalette light = AppPalette(
    canvas: Color(0xFFF3F5FA),
    canvasAccent: Color(0xFFE8EEFB),
    sidebar: Color(0xFFFFFFFF),
    surface: Color(0xFFFFFFFF),
    surfaceSubtle: Color(0xFFF6F8FC),
    surfaceHover: Color(0xFFF0F4FA),
    border: Color(0xFFE4E9F2),
    borderStrong: Color(0xFFD2DAE7),
    textPrimary: Color(0xFF101B2E),
    textSecondary: Color(0xFF5A6A82),
    textTertiary: Color(0xFF8996AB),
    primary: Color(0xFF1F5FE0),
    onPrimary: Color(0xFFFFFFFF),
    primarySoft: Color(0xFFE9F0FF),
    primarySoftStrong: Color(0xFFD5E2FF),
    teal: Color(0xFF0C9384),
    tealSoft: Color(0xFFDDF4F0),
    success: Color(0xFF157F4A),
    successSoft: Color(0xFFE4F6EC),
    warning: Color(0xFFB0650A),
    warningSoft: Color(0xFFFFF2DA),
    danger: Color(0xFFC3323F),
    dangerSoft: Color(0xFFFDEBEC),
    skeleton: Color(0xFFECF0F6),
    skeletonStrong: Color(0xFFE1E7F0),
    shadow: Color(0xFF0B1B3A),
  );

  static const AppPalette dark = AppPalette(
    canvas: Color(0xFF0A0F17),
    canvasAccent: Color(0xFF111C2D),
    sidebar: Color(0xFF0E1520),
    surface: Color(0xFF121B28),
    surfaceSubtle: Color(0xFF172231),
    surfaceHover: Color(0xFF1C293B),
    border: Color(0xFF223247),
    borderStrong: Color(0xFF2E425C),
    textPrimary: Color(0xFFEAF0FA),
    textSecondary: Color(0xFFA3B2C8),
    textTertiary: Color(0xFF74859E),
    primary: Color(0xFF7BA8FF),
    onPrimary: Color(0xFF08255B),
    primarySoft: Color(0xFF172B4D),
    primarySoftStrong: Color(0xFF1E3966),
    teal: Color(0xFF5AD2C1),
    tealSoft: Color(0xFF103B37),
    success: Color(0xFF5FD08D),
    successSoft: Color(0xFF103326),
    warning: Color(0xFFF3B553),
    warningSoft: Color(0xFF3C2C12),
    danger: Color(0xFFFF8A93),
    dangerSoft: Color(0xFF401C23),
    skeleton: Color(0xFF1A2637),
    skeletonStrong: Color(0xFF233249),
    shadow: Color(0xFF000000),
  );

  @override
  AppPalette copyWith({
    Color? canvas,
    Color? canvasAccent,
    Color? sidebar,
    Color? surface,
    Color? surfaceSubtle,
    Color? surfaceHover,
    Color? border,
    Color? borderStrong,
    Color? textPrimary,
    Color? textSecondary,
    Color? textTertiary,
    Color? primary,
    Color? onPrimary,
    Color? primarySoft,
    Color? primarySoftStrong,
    Color? teal,
    Color? tealSoft,
    Color? success,
    Color? successSoft,
    Color? warning,
    Color? warningSoft,
    Color? danger,
    Color? dangerSoft,
    Color? skeleton,
    Color? skeletonStrong,
    Color? shadow,
  }) {
    return AppPalette(
      canvas: canvas ?? this.canvas,
      canvasAccent: canvasAccent ?? this.canvasAccent,
      sidebar: sidebar ?? this.sidebar,
      surface: surface ?? this.surface,
      surfaceSubtle: surfaceSubtle ?? this.surfaceSubtle,
      surfaceHover: surfaceHover ?? this.surfaceHover,
      border: border ?? this.border,
      borderStrong: borderStrong ?? this.borderStrong,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textTertiary: textTertiary ?? this.textTertiary,
      primary: primary ?? this.primary,
      onPrimary: onPrimary ?? this.onPrimary,
      primarySoft: primarySoft ?? this.primarySoft,
      primarySoftStrong: primarySoftStrong ?? this.primarySoftStrong,
      teal: teal ?? this.teal,
      tealSoft: tealSoft ?? this.tealSoft,
      success: success ?? this.success,
      successSoft: successSoft ?? this.successSoft,
      warning: warning ?? this.warning,
      warningSoft: warningSoft ?? this.warningSoft,
      danger: danger ?? this.danger,
      dangerSoft: dangerSoft ?? this.dangerSoft,
      skeleton: skeleton ?? this.skeleton,
      skeletonStrong: skeletonStrong ?? this.skeletonStrong,
      shadow: shadow ?? this.shadow,
    );
  }

  @override
  AppPalette lerp(covariant AppPalette? other, double t) {
    if (other == null) return this;
    return AppPalette(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      canvasAccent: Color.lerp(canvasAccent, other.canvasAccent, t)!,
      sidebar: Color.lerp(sidebar, other.sidebar, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceSubtle: Color.lerp(surfaceSubtle, other.surfaceSubtle, t)!,
      surfaceHover: Color.lerp(surfaceHover, other.surfaceHover, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textTertiary: Color.lerp(textTertiary, other.textTertiary, t)!,
      primary: Color.lerp(primary, other.primary, t)!,
      onPrimary: Color.lerp(onPrimary, other.onPrimary, t)!,
      primarySoft: Color.lerp(primarySoft, other.primarySoft, t)!,
      primarySoftStrong: Color.lerp(
        primarySoftStrong,
        other.primarySoftStrong,
        t,
      )!,
      teal: Color.lerp(teal, other.teal, t)!,
      tealSoft: Color.lerp(tealSoft, other.tealSoft, t)!,
      success: Color.lerp(success, other.success, t)!,
      successSoft: Color.lerp(successSoft, other.successSoft, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      warningSoft: Color.lerp(warningSoft, other.warningSoft, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      dangerSoft: Color.lerp(dangerSoft, other.dangerSoft, t)!,
      skeleton: Color.lerp(skeleton, other.skeleton, t)!,
      skeletonStrong: Color.lerp(skeletonStrong, other.skeletonStrong, t)!,
      shadow: Color.lerp(shadow, other.shadow, t)!,
    );
  }
}

extension AppPaletteContext on BuildContext {
  AppPalette get palette => Theme.of(this).extension<AppPalette>()!;

  bool get isDark => Theme.of(this).brightness == Brightness.dark;
}
