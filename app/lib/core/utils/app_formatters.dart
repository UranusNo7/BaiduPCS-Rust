/// Display formatting helpers shared across pages.
///
/// Numeric formats are locale-independent on purpose: sizes, speeds and
/// timestamps stay compact and predictable in both Chinese and English, and
/// need no async locale-data initialisation. Swap in `intl` patterns here if
/// locale-specific dates become a requirement.
abstract final class AppFormatters {
  static const List<String> _byteUnits = <String>['B', 'KB', 'MB', 'GB', 'TB'];

  static String bytes(int value) {
    if (value <= 0) return '0 B';
    double size = value.toDouble();
    int unit = 0;
    while (size >= 1024 && unit < _byteUnits.length - 1) {
      size /= 1024;
      unit++;
    }
    if (unit == 0) return '${size.round()} B';
    final String number = size >= 100
        ? size.toStringAsFixed(0)
        : size.toStringAsFixed(1);
    return '$number ${_byteUnits[unit]}';
  }

  static String speed(double bytesPerSecond) {
    if (bytesPerSecond <= 0) return '0 B/s';
    return '${bytes(bytesPerSecond.round())}/s';
  }

  static String percent(double fraction) {
    final int value = (fraction * 100).round().clamp(0, 100);
    return '$value%';
  }

  static String volume(int doneBytes, int totalBytes) =>
      '${bytes(doneBytes)} / ${bytes(totalBytes)}';

  /// `2026-12-14 18:40`
  static String dateTime(DateTime value) {
    final DateTime local = value.toLocal();
    return '${_four(local.year)}-${_two(local.month)}-${_two(local.day)} '
        '${_two(local.hour)}:${_two(local.minute)}';
  }

  /// `12-14 18:40`
  static String shortDateTime(DateTime value) {
    final DateTime local = value.toLocal();
    return '${_two(local.month)}-${_two(local.day)} '
        '${_two(local.hour)}:${_two(local.minute)}';
  }

  static String _two(int value) => value.toString().padLeft(2, '0');
  static String _four(int value) => value.toString().padLeft(4, '0');
}
