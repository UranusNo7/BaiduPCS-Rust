import 'dart:typed_data';

import 'package:win32_registry/win32_registry.dart';

/// Current-user "launch at startup" persistence boundary.
///
/// Injected into the desktop platform so tests can verify enable/disable calls
/// without touching the registry.
abstract interface class AutoStartService {
  Future<bool> enable();

  Future<bool> disable();

  Future<bool> isEnabled();
}

/// Registers the current executable under
/// `HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Run` and clears the
/// matching Windows "StartupApproved" override so Task Manager shows the entry
/// as enabled.
///
/// This is the same mechanism used by `launch_at_startup` (0.5.x). That
/// package currently cannot be combined with this app's dependency set:
/// 0.5.1 pins `win32_registry ^2.0.0` → `win32 ^5.x`, while `file_picker`'s
/// Windows implementation requires `win32 ^6.4.0`; 0.6.0 needs Flutter 3.50+.
/// Using `win32_registry` directly keeps the exact registry behaviour without
/// a dependency override. Only the current user hive is touched, so no
/// administrator rights are required.
class WindowsRegistryAutoStart implements AutoStartService {
  WindowsRegistryAutoStart({
    required this.valueName,
    required this.executablePath,
    this.runKeyPath = defaultRunKeyPath,
    this.approvedKeyPath = defaultApprovedKeyPath,
  });

  static const String defaultRunKeyPath =
      r'Software\Microsoft\Windows\CurrentVersion\Run';
  static const String defaultApprovedKeyPath =
      r'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run';

  /// Name of the registry value (shown in Task Manager → Startup apps).
  final String valueName;

  /// Command line stored in the Run value; the absolute path of the current
  /// executable.
  final String executablePath;

  final String runKeyPath;
  final String approvedKeyPath;

  @override
  Future<bool> enable() async {
    final RegistryKey runKey = CURRENT_USER.create(runKeyPath);
    try {
      runKey.setValue(valueName, RegistryValue.string(executablePath));
    } finally {
      runKey.close();
    }

    // Byte 0 == 2 marks the entry as enabled in the StartupApproved binary
    // value; Windows still starts entries whose approved value is missing, so
    // a failure here is not fatal.
    try {
      final RegistryKey approved = CURRENT_USER.create(approvedKeyPath);
      try {
        final Uint8List approvedBytes = Uint8List(12);
        approvedBytes[0] = 2;
        approved.setValue(valueName, RegistryValue.binary(approvedBytes));
      } finally {
        approved.close();
      }
    } catch (_) {
      // Advisory only.
    }

    return isEnabled();
  }

  @override
  Future<bool> disable() async {
    for (final String path in <String>[runKeyPath, approvedKeyPath]) {
      RegistryKey? key;
      try {
        key = CURRENT_USER.open(
          path,
          config: const RegistryOpenConfig(access: RegistryAccess.readWrite),
        );
        key.removeValue(valueName);
      } catch (_) {
        // Missing key/value (or an already clean entry): nothing to remove.
      } finally {
        if (key != null && !key.isClosed) key.close();
      }
    }
    return !await isEnabled();
  }

  @override
  Future<bool> isEnabled() async {
    RegistryKey? key;
    try {
      key = CURRENT_USER.open(runKeyPath);
      return key.getString(valueName) == executablePath;
    } catch (_) {
      return false;
    } finally {
      if (key != null && !key.isClosed) key.close();
    }
  }
}
