import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';

import '../../data/models.dart';

/// Channel used by the Android host storage bridge (see `MainActivity.kt` /
/// `AndroidStorageBridge.kt`). No third-party plugin is involved.
const String androidStorageChannelName = 'baidupcs/android_storage';

/// Default public folder under Android's shared Download directory.
const String defaultAndroidPublicDownloadDir =
    '/storage/emulated/0/Download/BaiduPCS';

/// Readable error surfaced by the Android storage bridge or its Dart wrapper.
///
/// [code] keeps the native/stable error code (for example
/// `permission_denied`, `unsupported_provider`, `directory_unwritable`,
/// `storage_busy`, `channel_unavailable`). [message] is always safe to show to
/// the user (Chinese-first); stack traces/details are never included.
class AndroidStorageException implements Exception {
  const AndroidStorageException(this.code, this.message, {this.details});

  final String code;
  final String message;
  final String? details;

  @override
  String toString() => 'AndroidStorageException($code): $message';
}

/// Host bridge contract used by the Android storage bootstrap and directory
/// picker. Implementations must never launch a real file picker until the
/// user taps the UI action.
abstract interface class AndroidStoragePlatform {
  /// Absolute path of `<shared Download>/BaiduPCS` (normally
  /// `/storage/emulated/0/Download/BaiduPCS`).
  Future<String> getPublicDownloadDir();

  /// SDK >= 30: `Environment.isExternalStorageManager()`;
  /// SDK <= 29: runtime WRITE_EXTERNAL_STORAGE permission.
  Future<bool> hasStoragePermission();

  /// SDK >= 30: opens the "all files access" system settings page and checks
  /// `isExternalStorageManager()` after returning.
  /// SDK <= 29: requests WRITE_EXTERNAL_STORAGE at runtime.
  /// Returns whether access is granted; false when the user backs out.
  Future<bool> requestStoragePermission();

  /// Creates/validates [path] under shared storage and verifies it is
  /// writable with a temporary probe file. Returns false on IO/mkdir failure;
  /// throws [AndroidStorageException] for invalid/unsupported paths.
  Future<bool> ensureDirectory(String path);

  /// Opens the system `ACTION_OPEN_DOCUMENT_TREE` picker. Returns the mapped
  /// real filesystem path, or null on cancel. Throws [AndroidStorageException]
  /// for unsupported providers or unmappable URIs.
  Future<String?> pickDirectory();
}

String _platformMessage(String code) {
  return switch (code) {
    'storage_busy' => '上一个系统授权或文件夹选择操作尚未完成，请稍候重试',
    'permission_denied' => '需要授予“所有文件访问权限”才能选择公共文件夹，请在系统设置中开启后重试',
    'unsupported_provider' => '请选择手机内部存储中的文件夹',
    'invalid_path' => '所选路径不在手机公共存储中，请选择手机内部存储中的文件夹',
    'directory_unwritable' => '所选文件夹不可写，请选择手机内部存储中的其他文件夹',
    'activity_unavailable' => '无法打开系统文件夹选择器或授权页面，请检查系统环境后重试',
    'activity_destroyed' => '页面已关闭，请重新尝试',
    'io_error' => '访问本地文件夹失败，请稍后重试',
    'channel_unavailable' => '当前设备不支持系统文件夹选择，请检查安装包是否完整或直接输入路径',
    _ => '系统文件夹操作失败，请稍后重试',
  };
}

bool _hasCjk(String value) => RegExp(r'[\u4e00-\u9fff]').hasMatch(value);

/// Maps a native `PlatformException` into a readable [AndroidStorageException].
AndroidStorageException androidStorageExceptionFromPlatform(
  PlatformException error,
) {
  final String code = error.code.trim().isEmpty ? 'io_error' : error.code;
  final String nativeMessage = error.message?.trim() ?? '';
  // Known codes use the curated Chinese hint; unknown codes may carry a
  // controlled native message, but never raw stack traces/English diagnostics.
  final String message = _platformMessage(code) != _platformMessage('')
      ? _platformMessage(code)
      : (_hasCjk(nativeMessage) && nativeMessage.length <= 240
            ? nativeMessage
            : _platformMessage(code));
  return AndroidStorageException(
    code,
    message,
    details: error.details?.toString(),
  );
}

/// MethodChannel implementation of [AndroidStoragePlatform].
///
/// Only constructed/called on the Android host (or with an injected mock
/// channel in tests); other platforms never invoke a method on this class from
/// the app root. All channel errors become readable [AndroidStorageException]s.
class MethodChannelAndroidStoragePlatform implements AndroidStoragePlatform {
  const MethodChannelAndroidStoragePlatform({
    this.channel = const MethodChannel(androidStorageChannelName),
  });

  final MethodChannel channel;

  Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    try {
      return await channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      throw AndroidStorageException(
        'channel_unavailable',
        _platformMessage('channel_unavailable'),
      );
    } on PlatformException catch (error) {
      throw androidStorageExceptionFromPlatform(error);
    } on TypeError {
      throw const AndroidStorageException(
        'invalid_response',
        '系统返回了无效的本地目录信息，请稍后重试',
      );
    } on FormatException {
      throw const AndroidStorageException(
        'invalid_response',
        '系统返回了无效的本地目录信息，请稍后重试',
      );
    } catch (_) {
      throw AndroidStorageException(
        'io_error',
        _platformMessage('io_error'),
      );
    }
  }

  @override
  Future<String> getPublicDownloadDir() async {
    final String? value = await _invoke<String>('getPublicDownloadDir');
    final String path = value?.trim() ?? '';
    if (path.isEmpty) {
      throw const AndroidStorageException(
        'invalid_path',
        '无法获取手机公共下载目录，请稍后重试',
      );
    }
    return path;
  }

  @override
  Future<bool> hasStoragePermission() async {
    final bool? value = await _invoke<bool>('hasStoragePermission');
    if (value == null) {
      throw const AndroidStorageException(
        'invalid_response',
        '无法读取存储权限状态，请稍后重试',
      );
    }
    return value;
  }

  @override
  Future<bool> requestStoragePermission() async {
    final bool? value = await _invoke<bool>('requestStoragePermission');
    if (value == null) {
      throw const AndroidStorageException(
        'invalid_response',
        '系统未返回存储授权结果，请稍后重试',
      );
    }
    return value;
  }

  @override
  Future<bool> ensureDirectory(String path) async {
    final bool? value = await _invoke<bool>('ensureDirectory', <String, Object>{
      'path': path,
    });
    if (value == null) {
      throw const AndroidStorageException(
        'invalid_response',
        '系统未返回目录写入校验结果，请稍后重试',
      );
    }
    return value;
  }

  @override
  Future<String?> pickDirectory() async {
    final String? value = await _invoke<String>('pickDirectory');
    if (value == null) return null;
    final String path = value.trim();
    if (path.isEmpty) {
      throw const AndroidStorageException(
        'invalid_response',
        '系统未返回有效的文件夹路径，请重新选择',
      );
    }
    return path;
  }
}

/// In-memory fake host used by controller/widget tests. No channel, no real
/// file picker, no filesystem IO and no wall-clock latency by default.
class FakeAndroidStoragePlatform implements AndroidStoragePlatform {
  FakeAndroidStoragePlatform({
    this.publicDir = defaultAndroidPublicDownloadDir,
    this.permitted = false,
    this.writable = true,
    this.requestResult = true,
    List<String?>? pickedPaths,
    this.latency = Duration.zero,
    this.getPublicDirError,
    this.hasPermissionError,
    this.requestError,
    this.ensureError,
    this.pickError,
    this.getPublicDirGate,
    this.hasPermissionGate,
    this.requestGate,
    this.ensureGate,
    this.pickGate,
  }) : pickedPaths = pickedPaths ?? <String?>[];

  String publicDir;
  bool permitted;
  bool writable;
  bool requestResult;

  /// Queue consumed by [pickDirectory]; `null` entries simulate cancel. When
  /// empty, [pickDirectory] returns null (cancel).
  final List<String?> pickedPaths;
  Duration latency;

  Object? getPublicDirError;
  Object? hasPermissionError;
  Object? requestError;
  Object? ensureError;
  Object? pickError;

  Completer<void>? getPublicDirGate;
  Completer<void>? hasPermissionGate;
  Completer<void>? requestGate;
  Completer<void>? ensureGate;
  Completer<void>? pickGate;

  int getPublicDirCalls = 0;
  int hasPermissionCalls = 0;
  int requestPermissionCalls = 0;
  int ensureDirectoryCalls = 0;
  int pickDirectoryCalls = 0;

  int get getPublicDownloadDirCalls => getPublicDirCalls;
  int get hasStoragePermissionCalls => hasPermissionCalls;
  int get requestStoragePermissionCalls => requestPermissionCalls;

  /// Raw paths passed to [ensureDirectory] in order.
  final List<String> ensuredPaths = <String>[];

  /// Raw paths returned by [pickDirectory] in order (including null cancels
  /// only when [pickedPaths] contains explicit null? Kept as returned values).
  final List<String?> returnedPickedPaths = <String?>[];

  /// Method/call order log (e.g. `hasStoragePermission`, `pickDirectory`).
  final List<String> callLog = <String>[];

  Future<void> _wait() async {
    if (latency > Duration.zero) await Future<void>.delayed(latency);
  }

  @override
  Future<String> getPublicDownloadDir() async {
    getPublicDirCalls++;
    callLog.add('getPublicDownloadDir');
    await _wait();
    final Completer<void>? gate = getPublicDirGate;
    if (gate != null) await gate.future;
    final Object? error = getPublicDirError;
    if (error != null) throw error;
    return publicDir;
  }

  @override
  Future<bool> hasStoragePermission() async {
    hasPermissionCalls++;
    callLog.add('hasStoragePermission');
    await _wait();
    final Completer<void>? gate = hasPermissionGate;
    if (gate != null) await gate.future;
    final Object? error = hasPermissionError;
    if (error != null) throw error;
    return permitted;
  }

  @override
  Future<bool> requestStoragePermission() async {
    requestPermissionCalls++;
    callLog.add('requestStoragePermission');
    await _wait();
    final Completer<void>? gate = requestGate;
    if (gate != null) await gate.future;
    final Object? error = requestError;
    if (error != null) throw error;
    permitted = requestResult;
    return requestResult;
  }

  @override
  Future<bool> ensureDirectory(String path) async {
    ensureDirectoryCalls++;
    ensuredPaths.add(path);
    callLog.add('ensureDirectory');
    await _wait();
    final Completer<void>? gate = ensureGate;
    if (gate != null) await gate.future;
    final Object? error = ensureError;
    if (error != null) throw error;
    return writable;
  }

  @override
  Future<String?> pickDirectory() async {
    pickDirectoryCalls++;
    callLog.add('pickDirectory');
    await _wait();
    final Completer<void>? gate = pickGate;
    if (gate != null) await gate.future;
    final Object? error = pickError;
    if (error != null) throw error;
    final String? value = pickedPaths.isEmpty ? null : pickedPaths.removeAt(0);
    returnedPickedPaths.add(value);
    return value;
  }
}

AndroidStorageException _normalizeStorageError(
  Object error, {
  String fallback = '系统文件夹操作失败，请稍后重试',
}) {
  if (error is AndroidStorageException) return error;
  if (error is CoreException) {
    final String message = error.message.trim();
    return AndroidStorageException(
      error.code,
      message.isEmpty ? fallback : message,
      details: error.details,
    );
  }
  return AndroidStorageException('storage_error', fallback);
}

/// Android settings download-directory picker flow:
/// 1. ensure storage permission (request it if needed; refusal -> readable
///    permission error);
/// 2. launch the system tree picker (cancel -> null, leaving form untouched);
/// 3. validate the picked real path is writable via [ensureDirectory].
///
/// Never saves config by itself; the settings form only fills the input and
/// marks dirty. Existing Windows/other behavior is untouched.
Future<String?> pickAndroidDownloadDirectory(
  AndroidStoragePlatform platform,
) async {
  try {
    bool permitted;
    try {
      permitted = await platform.hasStoragePermission();
    } catch (error) {
      throw _normalizeStorageError(
        error,
        fallback: '无法检查存储权限，请稍后重试',
      );
    }
    if (!permitted) {
      bool granted;
      try {
        granted = await platform.requestStoragePermission();
      } catch (error) {
        final AndroidStorageException mapped = _normalizeStorageError(
          error,
          fallback: '请求存储权限失败，请稍后重试',
        );
        throw AndroidStorageException(
          mapped.code,
          mapped.message.trim().isEmpty
              ? '请求存储权限失败，请稍后重试'
              : mapped.message,
          details: mapped.details,
        );
      }
      if (!granted) {
        throw const AndroidStorageException(
          'permission_denied',
          '需要授予“所有文件访问权限”才能选择公共文件夹，请在系统设置中开启后重试',
        );
      }
    }
    String? raw;
    try {
      raw = await platform.pickDirectory();
    } catch (error) {
      throw _normalizeStorageError(
        error,
        fallback: '无法打开系统文件夹选择器，请稍后重试',
      );
    }
    if (raw == null) return null;
    final String picked = raw.trim();
    if (picked.isEmpty) return null;
    bool writable;
    try {
      writable = await platform.ensureDirectory(picked);
    } catch (error) {
      throw _normalizeStorageError(
        error,
        fallback: '无法验证所选文件夹是否可写，请重新选择',
      );
    }
    if (!writable) {
      throw const AndroidStorageException(
        'directory_unwritable',
        '所选文件夹不可写，请选择手机内部存储中的其他文件夹，并确认已授予“所有文件访问权限”',
      );
    }
    return picked;
  } catch (error) {
    final AndroidStorageException mapped = _normalizeStorageError(error);
    debugPrint(
      '[android-storage] directory picker failed: ${mapped.code}',
    );
    throw mapped;
  }
}
