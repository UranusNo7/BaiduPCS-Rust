import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app_preferences.dart';

/// Persistence boundary for rebuildable UI preferences.
abstract interface class SettingsStore {
  Future<AppPreferences> load();

  Future<void> save(AppPreferences preferences);
}

/// In-memory store used by tests and as a safe fallback.
class InMemorySettingsStore implements SettingsStore {
  InMemorySettingsStore([this.value = const AppPreferences()]);

  AppPreferences value;

  /// Every save call, in order. Handy for asserting persistence in tests.
  final List<AppPreferences> saved = <AppPreferences>[];

  @override
  Future<AppPreferences> load() async => value;

  @override
  Future<void> save(AppPreferences preferences) async {
    value = preferences;
    saved.add(preferences);
  }
}

/// Persists theme + language as a tiny JSON file in the application support
/// directory. Failures are swallowed: preferences are a convenience and must
/// never prevent the app from starting.
class FileSettingsStore implements SettingsStore {
  FileSettingsStore({Future<Directory> Function()? directoryProvider})
    : _directoryProvider = directoryProvider ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directoryProvider;
  static const String _fileName = 'ui_preferences.json';

  Future<File> _file() async {
    final Directory dir = await _directoryProvider();
    return File(p.join(dir.path, _fileName));
  }

  @override
  Future<AppPreferences> load() async {
    try {
      final File file = await _file();
      if (!await file.exists()) return const AppPreferences();
      final Object? decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic>) {
        return AppPreferences.fromJson(decoded);
      }
    } catch (_) {
      return const AppPreferences();
    }
    return const AppPreferences();
  }

  @override
  Future<void> save(AppPreferences preferences) async {
    try {
      final File file = await _file();
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode(preferences.toJson()), flush: true);
    } catch (_) {
      return;
    }
  }
}
