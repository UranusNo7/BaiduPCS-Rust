import 'package:baidupcs_app/core/settings/app_preferences.dart';
import 'package:baidupcs_app/core/utils/app_formatters.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppFormatters', () {
    test('bytes', () {
      expect(AppFormatters.bytes(0), '0 B');
      expect(AppFormatters.bytes(-5), '0 B');
      expect(AppFormatters.bytes(512), '512 B');
      expect(AppFormatters.bytes(1024), '1.0 KB');
      expect(AppFormatters.bytes(1536), '1.5 KB');
      expect(AppFormatters.bytes(156 * 1024 * 1024), '156 MB');
      expect(AppFormatters.bytes((1228.8 * 1024 * 1024).round()), '1.2 GB');
    });

    test('speed, percent and volume', () {
      expect(AppFormatters.speed(0), '0 B/s');
      expect(AppFormatters.speed(8.6 * 1024 * 1024), '8.6 MB/s');
      expect(AppFormatters.percent(0.625), '63%');
      expect(AppFormatters.percent(1.2), '100%');
      expect(AppFormatters.percent(-1), '0%');
      expect(
        AppFormatters.volume(1024 * 1024, 2 * 1024 * 1024),
        '1.0 MB / 2.0 MB',
      );
    });

    test('date formatting pads values', () {
      expect(
        AppFormatters.dateTime(DateTime(2026, 12, 5, 9, 7)),
        '2026-12-05 09:07',
      );
      expect(
        AppFormatters.shortDateTime(DateTime(2026, 12, 5, 9, 7)),
        '12-05 09:07',
      );
    });
  });

  group('AppPreferences', () {
    test('JSON round-trip keeps theme + locale', () {
      const AppPreferences prefs = AppPreferences(
        themeMode: ThemeMode.dark,
        locale: AppLocalePreference.en,
      );
      final AppPreferences decoded = AppPreferences.fromJson(prefs.toJson());
      expect(decoded, prefs);
      expect(decoded.hashCode, prefs.hashCode);
    });

    test('unknown values fall back to system defaults', () {
      final AppPreferences prefs = AppPreferences.fromJson(<String, dynamic>{
        'themeMode': 'sepia',
        'locale': 'fr',
      });
      expect(prefs, const AppPreferences());
    });
  });
}
