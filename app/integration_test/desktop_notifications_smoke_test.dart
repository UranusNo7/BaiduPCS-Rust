import 'dart:io';

import 'package:baidupcs_app/core/desktop/windows_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// Windows desktop smoke for the real `local_notifier` (WinToast) platform.
/// Run separately on Windows (not part of `flutter test`):
///
///   cd app
///   flutter test integration_test/desktop_notifications_smoke_test.dart -d windows --no-pub
///
/// What it proves:
/// * the production [WindowsLocalNotificationPlatform] reaches the native
///   `local_notifier` plugin and `localNotifier.setup(appName: 'BaiduPCS')`
///   + `LocalNotification(...).show()` complete without exceptions twice;
/// * WinToast created its AUMID Start Menu shortcut (`BaiduPCS.lnk`) for the
///   test executable, which only happens inside native `setup`.
///
/// Cleanup after a smoke run: the generated per-user shortcut
/// `%APPDATA%\Microsoft\Windows\Start Menu\Programs\BaiduPCS.lnk` points at the
/// test build. Remove it when no real app installation owns it.
///
/// This cannot assert that the Windows shell actually painted the toast:
/// Focus Assist / notifications being disabled or notification permissions are
/// OS policy. Visibility is verified manually per README.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('production platform initializes WinToast and shows toasts', (
    tester,
  ) async {
    final WindowsLocalNotificationPlatform platform =
        WindowsLocalNotificationPlatform();
    // Constructing the platform must stay lazy: no setup/channel call yet.
    expect(platform.isInitialized, isFalse);

    // Downloads / uploads title and body shape (Chinese title + file name).
    await platform.show(title: '下载完成', body: '桌面通知冒烟测试 · 冒烟测试文件.bin');
    expect(platform.isInitialized, isTrue);

    if (Platform.isWindows) {
      final String? appData = Platform.environment['APPDATA'];
      if (appData != null) {
        final File shortcut = File(
          '$appData\\Microsoft\\Windows\\Start Menu\\Programs\\BaiduPCS.lnk',
        );
        expect(
          shortcut.existsSync(),
          isTrue,
          reason:
              'WinToast (requireCreate) should have created the BaiduPCS AUMID '
              'shortcut for the current test executable during setup',
        );
      }
    }

    // A second show must reuse the initialized plugin (no second setup call)
    // and accept a multi-line failure body.
    await platform.show(
      title: '上传失败',
      body: '桌面通知冒烟测试 · 冒烟测试文件.pdf\n错误：模拟网络超时',
    );

    // Keep the integration app alive briefly so Windows has time to present
    // the toast(s) and the native show callbacks settle before exit.
    await Future<void>.delayed(const Duration(seconds: 3));
  });
}
