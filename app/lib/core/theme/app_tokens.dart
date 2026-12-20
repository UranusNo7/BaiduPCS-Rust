import 'package:flutter/material.dart';

/// Spacing scale (logical pixels). Keep all paddings and gaps on this scale so
/// desktop and mobile surfaces breathe consistently.
abstract final class AppSpacing {
  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;
  static const double huge = 40;
  static const double giant = 56;
}

/// Corner radii.
abstract final class AppRadii {
  static const double xs = 6;
  static const double sm = 8;
  static const double md = 10;
  static const double lg = 12;
  static const double xl = 16;
  static const double xxl = 20;
  static const double hero = 28;
  static const double pill = 999;

  static const BorderRadius xsAll = BorderRadius.all(Radius.circular(xs));
  static const BorderRadius smAll = BorderRadius.all(Radius.circular(sm));
  static const BorderRadius mdAll = BorderRadius.all(Radius.circular(md));
  static const BorderRadius lgAll = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius xlAll = BorderRadius.all(Radius.circular(xl));
  static const BorderRadius xxlAll = BorderRadius.all(Radius.circular(xxl));
  static const BorderRadius heroAll = BorderRadius.all(Radius.circular(hero));
  static const BorderRadius pillAll = BorderRadius.all(Radius.circular(pill));
}

/// Motion durations and curves. Short and calm: the UI should feel responsive,
/// never bouncy.
abstract final class AppMotion {
  static const Duration instant = Duration(milliseconds: 80);
  static const Duration fast = Duration(milliseconds: 140);
  static const Duration normal = Duration(milliseconds: 220);
  static const Duration slow = Duration(milliseconds: 340);
  /// Overlays that follow a pointer/keyboard action must appear immediately:
  /// the framework's 300ms popup-menu entrance was noticeably laggy on Windows.
  static const Duration menu = Duration(milliseconds: 110);
  static const Duration menuOut = Duration(milliseconds: 70);
  static const Duration sheet = Duration(milliseconds: 160);
  static const Duration sheetOut = Duration(milliseconds: 100);
  static const Duration page = Duration(milliseconds: 160);
  static const Curve standard = Curves.easeOutCubic;
  static const Curve emphasized = Curves.easeInOutCubic;
  static const Curve exit = Curves.easeInCubic;

  /// Fast, calm popup menu motion shared by desktop context menus and the demo
  /// scenario picker. Dismissal is quicker than entrance so clicks never wait.
  static const AnimationStyle popupMenu = AnimationStyle(
    duration: menu,
    reverseDuration: menuOut,
    curve: standard,
    reverseCurve: exit,
  );

  /// Bottom sheets are shortcuts for quick choices; keep them brisker than the
  /// framework's 250ms default without making them feel abrupt.
  static const AnimationStyle bottomSheet = AnimationStyle(
    duration: sheet,
    reverseDuration: sheetOut,
    curve: standard,
    reverseCurve: exit,
  );
}

/// Window-width breakpoints used by the adaptive shell and pages.
abstract final class AppBreakpoints {
  /// Below this width the app uses a single column and a bottom navigation bar.
  static const double compact = 720;

  /// From this width the sidebar expands to show labels.
  static const double expanded = 1080;

  /// Content-width threshold for optional secondary panes (inspector, overview).
  static const double secondaryPane = 920;
}

/// Fixed layout sizes shared between shell and pages.
abstract final class AppSizes {
  static const double sidebarExtended = 232;
  static const double sidebarRail = 76;
  static const double statusBannerHeight = 38;
  static const double desktopPageHPad = 28;
  static const double compactPageHPad = 16;
  static const double secondaryPaneWidth = 288;
  static const double inspectorMinWidth = 880;
}

/// Typography scale. Sizes stay deliberately compact for dense desktop
/// information while remaining readable on phones.
abstract final class AppTypography {
  static const List<FontFeature> tabular = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  static TextTheme textTheme(Color color) {
    return TextTheme(
      displayLarge: TextStyle(
        fontSize: 40,
        height: 1.18,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.9,
        color: color,
      ),
      displayMedium: TextStyle(
        fontSize: 34,
        height: 1.2,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.7,
        color: color,
      ),
      displaySmall: TextStyle(
        fontSize: 30,
        height: 1.22,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.6,
        color: color,
      ),
      headlineLarge: TextStyle(
        fontSize: 28,
        height: 1.25,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
        color: color,
      ),
      headlineMedium: TextStyle(
        fontSize: 24,
        height: 1.3,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
        color: color,
      ),
      headlineSmall: TextStyle(
        fontSize: 19,
        height: 1.35,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.1,
        color: color,
      ),
      titleLarge: TextStyle(
        fontSize: 16,
        height: 1.4,
        fontWeight: FontWeight.w600,
        color: color,
      ),
      titleMedium: TextStyle(
        fontSize: 14.5,
        height: 1.45,
        fontWeight: FontWeight.w600,
        color: color,
      ),
      titleSmall: TextStyle(
        fontSize: 13.5,
        height: 1.45,
        fontWeight: FontWeight.w500,
        color: color,
      ),
      bodyLarge: TextStyle(
        fontSize: 15,
        height: 1.6,
        fontWeight: FontWeight.w400,
        color: color,
      ),
      bodyMedium: TextStyle(
        fontSize: 13.5,
        height: 1.6,
        fontWeight: FontWeight.w400,
        color: color,
      ),
      bodySmall: TextStyle(
        fontSize: 12,
        height: 1.5,
        fontWeight: FontWeight.w400,
        color: color,
      ),
      labelLarge: TextStyle(
        fontSize: 13,
        height: 1.3,
        fontWeight: FontWeight.w600,
        color: color,
      ),
      labelMedium: TextStyle(
        fontSize: 12,
        height: 1.3,
        fontWeight: FontWeight.w500,
        color: color,
      ),
      labelSmall: TextStyle(
        fontSize: 11,
        height: 1.3,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.1,
        color: color,
      ),
    );
  }
}
