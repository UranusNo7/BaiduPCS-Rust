import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Default logical window size for the first launch (or when the saved
/// placement is unusable).
const Size kDefaultWindowSize = Size(1280, 820);

/// Smallest logical window size the desktop layout is designed for.
const Size kMinimumWindowSize = Size(1000, 680);

/// Title of the native main window.
const String kWindowTitle = 'BaiduPCS';

/// A window rectangle in logical pixels, persisted as part of the remembered
/// window placement.
@immutable
class WindowBounds {
  const WindowBounds({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  factory WindowBounds.fromRect(Rect rect) => WindowBounds(
    left: rect.left,
    top: rect.top,
    width: rect.width,
    height: rect.height,
  );

  final double left;
  final double top;
  final double width;
  final double height;

  Rect get rect => Rect.fromLTWH(left, top, width, height);

  Map<String, Object?> toJson() => <String, Object?>{
    'left': left,
    'top': top,
    'width': width,
    'height': height,
  };

  /// Tolerant parser: non-numeric, non-finite, zero or negative sizes yield
  /// `null` instead of throwing.
  static WindowBounds? tryParse(Object? value) {
    if (value is! Map) return null;
    final double? left = _finite(value['left']);
    final double? top = _finite(value['top']);
    final double? width = _finite(value['width']);
    final double? height = _finite(value['height']);
    if (left == null || top == null || width == null || height == null) {
      return null;
    }
    if (width <= 0 || height <= 0) return null;
    return WindowBounds(left: left, top: top, width: width, height: height);
  }

  static double? _finite(Object? value) {
    if (value is! num) return null;
    final double result = value.toDouble();
    return result.isFinite ? result : null;
  }

  @override
  bool operator ==(Object other) =>
      other is WindowBounds &&
      other.left == left &&
      other.top == top &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(left, top, width, height);

  @override
  String toString() => 'WindowBounds($left, $top, ${width}x$height)';
}

/// Remembered window placement: the normal (restored) bounds plus whether the
/// window was maximized.
@immutable
class DesktopWindowState {
  const DesktopWindowState({this.normalBounds, this.maximized = false});

  final WindowBounds? normalBounds;
  final bool maximized;

  Map<String, Object?> toJson() => <String, Object?>{
    'version': 1,
    'normalBounds': normalBounds?.toJson(),
    'maximized': maximized,
  };

  factory DesktopWindowState.fromJson(Map<String, dynamic> json) {
    return DesktopWindowState(
      normalBounds: WindowBounds.tryParse(json['normalBounds']),
      maximized: json['maximized'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DesktopWindowState &&
      other.normalBounds == normalBounds &&
      other.maximized == maximized;

  @override
  int get hashCode => Object.hash(normalBounds, maximized);

  @override
  String toString() =>
      'DesktopWindowState($normalBounds, maximized: $maximized)';
}

/// Concrete window placement handed to the native layer at startup.
///
/// [position] is `null` when no display information is available: the native
/// layer should then center the window on the primary display itself.
@immutable
class WindowLaunchPlacement {
  const WindowLaunchPlacement({
    required this.size,
    this.position,
    this.maximized = false,
  });

  final Size size;
  final Offset? position;
  final bool maximized;

  @override
  bool operator ==(Object other) =>
      other is WindowLaunchPlacement &&
      other.size == size &&
      other.position == position &&
      other.maximized == maximized;

  @override
  int get hashCode => Object.hash(size, position, maximized);

  @override
  String toString() =>
      'WindowLaunchPlacement($size at ${position ?? 'centered'}, '
      'maximized: $maximized)';
}

/// Resolves where the main window should appear.
///
/// * [workAreas] are display work areas (excluding the taskbar) in logical
///   pixels, with the primary display first.
/// * Saved bounds are restored when at least [minVisibleWidth] ×
///   [minVisibleHeight] of the window would still be visible on one of the
///   current displays; the result is clamped into that display and to the
///   minimum window size.
/// * Bounds on a now-disconnected display (or completely off-screen) fall back
///   to a default-sized window centered on the primary work area.
/// * The saved maximized flag is kept in every case.
WindowLaunchPlacement resolveWindowPlacement({
  required DesktopWindowState? saved,
  required List<Rect> workAreas,
  Size defaultSize = kDefaultWindowSize,
  Size minimumSize = kMinimumWindowSize,
  double minVisibleWidth = 160,
  double minVisibleHeight = 96,
}) {
  final bool wantsMaximized = saved?.maximized ?? false;
  final List<Rect> areas = workAreas
      .where(
        (Rect rect) =>
            rect.width.isFinite &&
            rect.height.isFinite &&
            rect.width > 0 &&
            rect.height > 0,
      )
      .toList(growable: false);

  final WindowBounds? normal = saved?.normalBounds;
  if (areas.isEmpty) {
    // No display information: keep the remembered/default size (clamped to
    // the minimum) and let the native layer center the window on the primary
    // display itself.
    final Size size = _clampSize(
      normal?.rect.size ?? defaultSize,
      minimumSize,
      const Rect.fromLTWH(0, 0, double.infinity, double.infinity),
    );
    return WindowLaunchPlacement(
      size: size,
      position: null,
      maximized: wantsMaximized,
    );
  }

  final Rect primary = areas.first;
  if (normal != null) {
    final Rect candidate = normal.rect;
    Rect? host;
    double bestVisibleArea = 0;
    for (final Rect area in areas) {
      final Rect visible = candidate.intersect(area);
      final double visibleArea = visible.width <= 0 || visible.height <= 0
          ? 0
          : visible.width * visible.height;
      if (visibleArea > bestVisibleArea) {
        bestVisibleArea = visibleArea;
        host = area;
      }
    }
    if (host != null) {
      final Rect visible = candidate.intersect(host);
      if (visible.width >= minVisibleWidth &&
          visible.height >= minVisibleHeight) {
        final Size size = _clampSize(candidate.size, minimumSize, host);
        final double left = _clamp(
          candidate.left.roundToDouble(),
          host.left,
          math.max(host.left, host.right - size.width),
        );
        final double top = _clamp(
          candidate.top.roundToDouble(),
          host.top,
          math.max(host.top, host.bottom - size.height),
        );
        return WindowLaunchPlacement(
          size: size,
          position: Offset(left, top),
          maximized: wantsMaximized,
        );
      }
    }
  }

  // No usable saved placement: default size centered on the primary work area
  // (and kept inside it when the display is smaller than the default size).
  final Size size = _clampSize(defaultSize, minimumSize, primary);
  final double left = _clamp(
    (primary.left + (primary.width - size.width) / 2).roundToDouble(),
    primary.left,
    math.max(primary.left, primary.right - size.width),
  );
  final double top = _clamp(
    (primary.top + (primary.height - size.height) / 2).roundToDouble(),
    primary.top,
    math.max(primary.top, primary.bottom - size.height),
  );
  return WindowLaunchPlacement(
    size: size,
    position: Offset(left, top),
    maximized: wantsMaximized,
  );
}

Size _clampSize(Size desired, Size minimum, Rect area) {
  final double maxWidth = math.max(minimum.width, area.width);
  final double maxHeight = math.max(minimum.height, area.height);
  final double width = _clamp(
    desired.width.isFinite ? desired.width : minimum.width,
    minimum.width,
    maxWidth,
  );
  final double height = _clamp(
    desired.height.isFinite ? desired.height : minimum.height,
    minimum.height,
    maxHeight,
  );
  return Size(width.roundToDouble(), height.roundToDouble());
}

double _clamp(double value, double lower, double upper) {
  if (value < lower) return lower;
  if (value > upper) return upper;
  return value;
}

/// Persistence boundary for the remembered window placement.
abstract interface class WindowStateStore {
  Future<DesktopWindowState?> load();

  Future<void> save(DesktopWindowState state);
}

/// In-memory store used by tests and as a safe fallback.
class InMemoryWindowStateStore implements WindowStateStore {
  InMemoryWindowStateStore([this.value]);

  DesktopWindowState? value;

  /// Every save call, in order. Handy for asserting persistence in tests.
  final List<DesktopWindowState> saved = <DesktopWindowState>[];

  @override
  Future<DesktopWindowState?> load() async => value;

  @override
  Future<void> save(DesktopWindowState state) async {
    value = state;
    saved.add(state);
  }
}

/// Persists window placement as a tiny JSON file in the application support
/// directory (`%APPDATA%\\com.baidupcs\\BaiduPCS\\window_state.json` on
/// Windows). Never touches the working directory. Failures are swallowed:
/// remembering the window is a convenience and must never block startup.
class FileWindowStateStore implements WindowStateStore {
  FileWindowStateStore({
    Future<Directory> Function()? directoryProvider,
    this.fileName = 'window_state.json',
  }) : _directoryProvider = directoryProvider ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directoryProvider;
  final String fileName;

  Future<File> _file() async {
    final Directory dir = await _directoryProvider();
    return File(p.join(dir.path, fileName));
  }

  @override
  Future<DesktopWindowState?> load() async {
    try {
      final File file = await _file();
      if (!await file.exists()) return null;
      final Object? decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic>) {
        return DesktopWindowState.fromJson(decoded);
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  @override
  Future<void> save(DesktopWindowState state) async {
    try {
      final File file = await _file();
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode(state.toJson()), flush: true);
    } catch (_) {
      return;
    }
  }
}
