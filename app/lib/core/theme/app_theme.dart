import 'package:flutter/material.dart';

import 'app_palette.dart';
import 'app_tokens.dart';

/// Complete Material 3 light & dark themes for the BaiduPCS client.
///
/// Material components are driven by [ColorScheme]; custom surfaces read the
/// companion [AppPalette] extension. Desktop compactness (density) is applied
/// by the app builder once the window width is known.
abstract final class AppTheme {
  static final ThemeData light = _build(
    brightness: Brightness.light,
    scheme: _lightScheme,
    palette: AppPalette.light,
  );

  static final ThemeData dark = _build(
    brightness: Brightness.dark,
    scheme: _darkScheme,
    palette: AppPalette.dark,
  );

  static final ColorScheme _lightScheme =
      ColorScheme.fromSeed(
        seedColor: AppPalette.light.primary,
        brightness: Brightness.light,
      ).copyWith(
        primary: AppPalette.light.primary,
        onPrimary: AppPalette.light.onPrimary,
        primaryContainer: AppPalette.light.primarySoft,
        onPrimaryContainer: const Color(0xFF103781),
        secondary: AppPalette.light.teal,
        onSecondary: Colors.white,
        secondaryContainer: AppPalette.light.tealSoft,
        onSecondaryContainer: const Color(0xFF074E46),
        tertiary: const Color(0xFF6A56C9),
        onTertiary: Colors.white,
        tertiaryContainer: const Color(0xFFEDE8FF),
        onTertiaryContainer: const Color(0xFF2E2170),
        error: AppPalette.light.danger,
        onError: Colors.white,
        errorContainer: AppPalette.light.dangerSoft,
        onErrorContainer: const Color(0xFF7A1B25),
        surface: AppPalette.light.surface,
        onSurface: AppPalette.light.textPrimary,
        onSurfaceVariant: AppPalette.light.textSecondary,
        surfaceContainerLowest: Colors.white,
        surfaceContainerLow: const Color(0xFFF9FAFD),
        surfaceContainer: const Color(0xFFF4F6FB),
        surfaceContainerHigh: const Color(0xFFEEF2F8),
        surfaceContainerHighest: const Color(0xFFE8EDF5),
        outline: AppPalette.light.borderStrong,
        outlineVariant: AppPalette.light.border,
        inverseSurface: const Color(0xFF162235),
        onInverseSurface: const Color(0xFFF0F4FA),
        inversePrimary: const Color(0xFF9DBCFF),
        surfaceTint: Colors.transparent,
        shadow: Colors.black,
        scrim: Colors.black,
      );

  static final ColorScheme _darkScheme =
      ColorScheme.fromSeed(
        seedColor: AppPalette.light.primary,
        brightness: Brightness.dark,
      ).copyWith(
        primary: AppPalette.dark.primary,
        onPrimary: AppPalette.dark.onPrimary,
        primaryContainer: AppPalette.dark.primarySoft,
        onPrimaryContainer: const Color(0xFFC9DCFF),
        secondary: AppPalette.dark.teal,
        onSecondary: const Color(0xFF043E37),
        secondaryContainer: AppPalette.dark.tealSoft,
        onSecondaryContainer: const Color(0xFFB2EEE5),
        tertiary: const Color(0xFFB3A6FF),
        onTertiary: const Color(0xFF27205B),
        tertiaryContainer: const Color(0xFF2A2458),
        onTertiaryContainer: const Color(0xFFE6E1FF),
        error: AppPalette.dark.danger,
        onError: const Color(0xFF5E0E14),
        errorContainer: AppPalette.dark.dangerSoft,
        onErrorContainer: const Color(0xFFFFDADB),
        surface: AppPalette.dark.surface,
        onSurface: AppPalette.dark.textPrimary,
        onSurfaceVariant: AppPalette.dark.textSecondary,
        surfaceContainerLowest: const Color(0xFF0B1018),
        surfaceContainerLow: const Color(0xFF0F1722),
        surfaceContainer: AppPalette.dark.surface,
        surfaceContainerHigh: const Color(0xFF192535),
        surfaceContainerHighest: const Color(0xFF203043),
        outline: AppPalette.dark.borderStrong,
        outlineVariant: AppPalette.dark.border,
        inverseSurface: const Color(0xFFE8EEF8),
        onInverseSurface: const Color(0xFF142033),
        inversePrimary: AppPalette.light.primary,
        surfaceTint: Colors.transparent,
        shadow: Colors.black,
        scrim: Colors.black,
      );

  static ThemeData _build({
    required Brightness brightness,
    required ColorScheme scheme,
    required AppPalette palette,
  }) {
    final bool isDark = brightness == Brightness.dark;
    final TextTheme text = AppTypography.textTheme(palette.textPrimary);
    final Color inverseSurface = isDark
        ? const Color(0xFFE8EEF8)
        : const Color(0xFF14233B);
    final Color onInverse = isDark
        ? const Color(0xFF14233B)
        : const Color(0xFFF3F7FD);

    final ThemeData base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: palette.canvas,
      canvasColor: palette.canvas,
      splashFactory: InkRipple.splashFactory,
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      textTheme: text,
      primaryTextTheme: text,
      extensions: <ThemeExtension<dynamic>>[palette],
    );

    return base.copyWith(
      primaryColor: palette.primary,
      dividerColor: palette.border,
      hintColor: palette.textTertiary,
      disabledColor: palette.textTertiary.withValues(alpha: 0.55),
      splashColor: palette.primary.withValues(alpha: 0.08),
      highlightColor: palette.primary.withValues(alpha: 0.05),
      hoverColor: palette.surfaceHover,
      focusColor: palette.primary.withValues(alpha: 0.10),
      // Desktop route transitions use the framework's 300ms zoom by default;
      // a short calm fade keeps navigation responsive without removing motion.
      // Mobile keeps its platform-native (predictive-back) transition.
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: <TargetPlatform, PageTransitionsBuilder>{
          TargetPlatform.windows: _QuickFadePageTransitionsBuilder(),
          TargetPlatform.linux: _QuickFadePageTransitionsBuilder(),
          TargetPlatform.macOS: _QuickFadePageTransitionsBuilder(),
        },
      ),
      dividerTheme: DividerThemeData(
        color: palette.border,
        thickness: 1,
        space: 1,
      ),
      iconTheme: IconThemeData(color: palette.textSecondary, size: 20),
      primaryIconTheme: IconThemeData(color: palette.onPrimary, size: 20),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: palette.primary,
        selectionColor: palette.primary.withValues(alpha: 0.24),
        selectionHandleColor: palette.primary,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: palette.canvas,
        foregroundColor: palette.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        titleTextStyle: text.titleLarge,
      ),
      cardTheme: CardThemeData(
        color: palette.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xl),
          side: BorderSide(color: palette.border),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: palette.surfaceSubtle,
        isDense: true,
        hintStyle: TextStyle(
          color: palette.textTertiary,
          fontSize: 13,
          fontWeight: FontWeight.w400,
        ),
        labelStyle: TextStyle(color: palette.textSecondary, fontSize: 13),
        floatingLabelStyle: TextStyle(color: palette.primary, fontSize: 13),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 11,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
          borderSide: BorderSide(color: palette.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
          borderSide: BorderSide(color: palette.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
          borderSide: BorderSide(color: palette.primary, width: 1.4),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
          borderSide: BorderSide(color: palette.danger),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
          borderSide: BorderSide(color: palette.danger, width: 1.4),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll<Size>(Size(0, 40)),
          padding: const WidgetStatePropertyAll<EdgeInsetsGeometry>(
            EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          ),
          shape: WidgetStatePropertyAll<OutlinedBorder>(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadii.md),
            ),
          ),
          textStyle: const WidgetStatePropertyAll<TextStyle>(
            TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.05,
            ),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style:
            OutlinedButton.styleFrom(
              foregroundColor: palette.textPrimary,
              backgroundColor: palette.surface,
              side: BorderSide(color: palette.borderStrong),
              minimumSize: const Size(0, 40),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              shape: const RoundedRectangleBorder(borderRadius: AppRadii.mdAll),
              textStyle: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.05,
              ),
            ).copyWith(
              overlayColor: WidgetStatePropertyAll<Color>(
                palette.primary.withValues(alpha: 0.06),
              ),
            ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: palette.primary,
          minimumSize: const Size(0, 36),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          textStyle: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.05,
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStateProperty.resolveWith<Color>((
            Set<WidgetState> states,
          ) {
            if (states.contains(WidgetState.disabled)) {
              return palette.textTertiary.withValues(alpha: 0.45);
            }
            if (states.contains(WidgetState.hovered) ||
                states.contains(WidgetState.pressed)) {
              return palette.textPrimary;
            }
            return palette.textSecondary;
          }),
          shape: const WidgetStatePropertyAll<OutlinedBorder>(
            RoundedRectangleBorder(borderRadius: AppRadii.mdAll),
          ),
          overlayColor: WidgetStateProperty.resolveWith<Color?>((
            Set<WidgetState> states,
          ) {
            if (states.contains(WidgetState.pressed)) {
              return palette.primary.withValues(alpha: 0.12);
            }
            if (states.contains(WidgetState.hovered)) {
              return palette.primary.withValues(alpha: 0.07);
            }
            return null;
          }),
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith<Color?>((
          Set<WidgetState> states,
        ) {
          if (states.contains(WidgetState.disabled)) {
            return states.contains(WidgetState.selected)
                ? palette.primary.withValues(alpha: 0.35)
                : null;
          }
          if (states.contains(WidgetState.selected)) return palette.primary;
          if (states.contains(WidgetState.hovered)) {
            return palette.primary.withValues(alpha: 0.07);
          }
          return null;
        }),
        checkColor: WidgetStatePropertyAll<Color>(palette.onPrimary),
        side: BorderSide(color: palette.borderStrong, width: 1.5),
        shape: const RoundedRectangleBorder(borderRadius: AppRadii.xsAll),
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith<Color?>((
            Set<WidgetState> states,
          ) {
            if (states.contains(WidgetState.disabled)) {
              return Colors.transparent;
            }
            if (states.contains(WidgetState.selected)) {
              return palette.primarySoft;
            }
            return palette.surface;
          }),
          foregroundColor: WidgetStateProperty.resolveWith<Color>((
            Set<WidgetState> states,
          ) {
            if (states.contains(WidgetState.disabled)) {
              return palette.textTertiary.withValues(alpha: 0.55);
            }
            if (states.contains(WidgetState.selected)) return palette.primary;
            return palette.textSecondary;
          }),
          iconColor: WidgetStateProperty.resolveWith<Color>((
            Set<WidgetState> states,
          ) {
            if (states.contains(WidgetState.selected)) return palette.primary;
            return palette.textSecondary;
          }),
          side: WidgetStateProperty.resolveWith<BorderSide>((
            Set<WidgetState> states,
          ) {
            if (states.contains(WidgetState.selected)) {
              return BorderSide(color: palette.primary.withValues(alpha: 0.5));
            }
            return BorderSide(color: palette.border);
          }),
          shape: const WidgetStatePropertyAll<OutlinedBorder>(
            RoundedRectangleBorder(borderRadius: AppRadii.mdAll),
          ),
          minimumSize: const WidgetStatePropertyAll<Size>(Size(0, 36)),
          padding: const WidgetStatePropertyAll<EdgeInsetsGeometry>(
            EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          ),
          textStyle: const WidgetStatePropertyAll<TextStyle>(
            TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 0,
            ),
          ),
          visualDensity: VisualDensity.compact,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          animationDuration: AppMotion.fast,
          overlayColor: WidgetStatePropertyAll<Color>(
            palette.primary.withValues(alpha: 0.05),
          ),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: palette.primary,
        linearTrackColor: palette.skeleton,
        circularTrackColor: Colors.transparent,
        refreshBackgroundColor: palette.surface,
        linearMinHeight: 6,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: palette.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 10,
        shadowColor: palette.shadow.withValues(alpha: isDark ? 0.45 : 0.16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
          side: BorderSide(color: palette.border),
        ),
        menuPadding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        labelTextStyle: WidgetStatePropertyAll<TextStyle>(
          text.labelSmall?.copyWith(
                color: palette.textTertiary,
                fontWeight: FontWeight.w600,
              ) ??
              const TextStyle(fontSize: 11),
        ),
        textStyle: text.bodyMedium?.copyWith(
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
        iconColor: palette.textSecondary,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 18,
        shadowColor: palette.shadow.withValues(alpha: isDark ? 0.5 : 0.2),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.xxl),
          side: BorderSide(color: palette.border),
        ),
        titleTextStyle: text.titleLarge?.copyWith(
          fontSize: 17,
          fontWeight: FontWeight.w700,
        ),
        contentTextStyle: text.bodyMedium?.copyWith(
          color: palette.textSecondary,
          height: 1.6,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: inverseSurface,
        elevation: 8,
        insetPadding: const EdgeInsets.all(AppSpacing.lg),
        shape: const RoundedRectangleBorder(borderRadius: AppRadii.lgAll),
        contentTextStyle: TextStyle(
          color: onInverse,
          fontSize: 13,
          fontWeight: FontWeight.w500,
          height: 1.4,
        ),
        actionTextColor: isDark
            ? const Color(0xFF1F5FE0)
            : const Color(0xFF9DBCFF),
        closeIconColor: onInverse,
        showCloseIcon: false,
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 420),
        decoration: BoxDecoration(
          color: inverseSurface,
          borderRadius: BorderRadius.circular(7),
        ),
        textStyle: TextStyle(
          color: onInverse,
          fontSize: 11.5,
          fontWeight: FontWeight.w500,
          height: 1.3,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: const WidgetStatePropertyAll<double>(6),
        radius: const Radius.circular(6),
        thumbColor: WidgetStatePropertyAll<Color>(
          palette.textTertiary.withValues(alpha: 0.35),
        ),
        crossAxisMargin: 3,
        mainAxisMargin: 4,
      ),
      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        iconColor: palette.textSecondary,
        textColor: palette.textPrimary,
        titleTextStyle: text.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
        subtitleTextStyle: text.bodySmall?.copyWith(
          color: palette.textSecondary,
        ),
        shape: const RoundedRectangleBorder(borderRadius: AppRadii.lgAll),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 66,
        backgroundColor: palette.sidebar,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        indicatorColor: palette.primarySoft,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        iconTheme: WidgetStateProperty.resolveWith<IconThemeData>((
          Set<WidgetState> states,
        ) {
          final bool selected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 23,
            color: selected ? palette.primary : palette.textSecondary,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith<TextStyle>((
          Set<WidgetState> states,
        ) {
          final bool selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? palette.primary : palette.textSecondary,
          );
        }),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: palette.sidebar,
        indicatorColor: palette.primarySoft,
        selectedIconTheme: IconThemeData(color: palette.primary),
        unselectedIconTheme: IconThemeData(color: palette.textSecondary),
        selectedLabelTextStyle: text.labelMedium?.copyWith(
          color: palette.primary,
        ),
        unselectedLabelTextStyle: text.labelMedium?.copyWith(
          color: palette.textSecondary,
        ),
      ),
      badgeTheme: BadgeThemeData(
        backgroundColor: palette.primary,
        textColor: palette.onPrimary,
        smallSize: 6,
        largeSize: 16,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        textStyle: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          height: 1.1,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: palette.surface,
        showDragHandle: true,
        dragHandleColor: palette.borderStrong,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadii.xxl),
          ),
        ),
      ),
    );
  }
}

/// Short cross-fade for desktop route pushes. The framework defaults to a
/// 300ms zoom on Windows/Linux and 450ms fades in newer Material versions,
/// which makes opening secondary pages feel sluggish on desktop.
class _QuickFadePageTransitionsBuilder extends PageTransitionsBuilder {
  const _QuickFadePageTransitionsBuilder();

  @override
  Duration get transitionDuration => AppMotion.page;

  @override
  Duration get reverseTransitionDuration => AppMotion.sheetOut;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return FadeTransition(
      opacity: CurvedAnimation(
        parent: animation,
        curve: AppMotion.standard,
        reverseCurve: AppMotion.exit,
      ),
      child: child,
    );
  }
}
