// FFI 冒烟测试：在真实 Flutter 宿主进程中加载 Rust Core，验证初始化、账号用例与关闭。
//
// 运行（需要 Windows 桌面构建工具链）：
//   cd app && flutter test integration_test/core_smoke_test.dart -d windows
import 'dart:io';

import 'package:baidupcs_app/src/rust/api/core_api.dart';
import 'package:baidupcs_app/src/rust/frb_generated.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await RustLib.init();
  });

  testWidgets('Core 通过 FFI 启动、列出账号并幂等关闭', (tester) async {
    await tester.runAsync(() async {
      final tempRoot = await Directory.systemTemp.createTemp('pcs_ffi_smoke_');
      final home = Directory('${tempRoot.path}${Platform.pathSeparator}home');

      debugPrint('SMOKE step 1: initCore');
      final status = await initCore(
        homeDir: home.path,
      ).timeout(const Duration(seconds: 90));
      debugPrint('SMOKE step 2: initCore returned ready=${status.ready}');
      expect(status.ready, isTrue);
      expect(status.version, isNotEmpty);
      expect(status.homeDir, isNotNull);
      expect(status.activeUid, isNull);
      expect(status.readonly, isFalse);

      // 幂等初始化：返回同一 Core 的状态
      final again = await initCore(
        homeDir: home.path,
      ).timeout(const Duration(seconds: 30));
      expect(again.ready, isTrue);
      expect(again.latestEventSeq, greaterThanOrEqualTo(status.latestEventSeq));

      // 账号用例：空数据目录下无账号
      debugPrint('SMOKE step 3: listAccounts');
      final accounts = await listAccounts().timeout(
        const Duration(seconds: 30),
      );
      expect(accounts.accounts, isEmpty);
      expect(accounts.activeUid, isNull);
      debugPrint('SMOKE step 4: accounts empty as expected');

      // 下载任务域：空数据目录无任务；查询不存在的任务应返回结构化错误
      final downloads = await listDownloads().timeout(
        const Duration(seconds: 30),
      );
      expect(downloads, isEmpty);
      await expectLater(
        getDownload(
          taskId: 'missing-task',
        ).timeout(const Duration(seconds: 30)),
        throwsA(isA<BridgeError>()),
      );
      // 未登录时创建下载应返回结构化 not_authenticated（验证 BigInt/字符串参数过桥）
      try {
        await createDownload(
          fsId: BigInt.one,
          remotePath: '/smoke-test.bin',
          filename: 'smoke-test.bin',
          totalSize: BigInt.from(3),
        ).timeout(const Duration(seconds: 30));
        fail('未登录时 createDownload 应失败');
      } on BridgeError catch (error) {
        expect(error.code, 'not_authenticated');
      }
      debugPrint(
        'SMOKE step 4b: downloads API works (empty list + typed error)',
      );

      // 上传域：空数据目录无任务；暂停不存在的上传任务应返回结构化 not_found
      final uploads = await listUploads().timeout(const Duration(seconds: 30));
      expect(uploads, isEmpty);
      try {
        await pauseUpload(
          taskId: 'missing-upload',
        ).timeout(const Duration(seconds: 30));
        fail('暂停不存在的上传任务应失败');
      } on BridgeError catch (error) {
        expect(error.code, 'not_found');
      }
      debugPrint(
        'SMOKE step 4b2: uploads API works (empty list + typed not_found)',
      );

      // 文件域：未登录时列目录应返回结构化 not_authenticated 错误
      try {
        await listFiles(dir: '/').timeout(const Duration(seconds: 30));
        fail('未登录时 listFiles 应失败');
      } on BridgeError catch (error) {
        expect(error.code, 'not_authenticated');
      }
      debugPrint('SMOKE step 4c: files API returns typed not_authenticated');

      // 事件流可订阅（暂无事件，确认生成 Stream 不抛错）
      final events = subscribeCoreEvents();
      final subscription = events.listen((_) {});
      await Future<void>.delayed(const Duration(milliseconds: 100));
      debugPrint('SMOKE step 5: cancelling event subscription');
      await subscription.cancel().timeout(const Duration(seconds: 15));
      debugPrint('SMOKE step 6: event subscription cancelled');

      await shutdownCore().timeout(const Duration(seconds: 60));
      debugPrint('SMOKE step 7: shutdownCore returned');
      // 幂等关闭
      await shutdownCore().timeout(const Duration(seconds: 30));
      debugPrint('SMOKE step 8: second shutdownCore returned');

      // 关闭后状态查询返回错误（Core 已不在运行）
      await expectLater(
        getCoreStatus().timeout(const Duration(seconds: 30)),
        throwsA(isA<BridgeError>()),
      );
      debugPrint('SMOKE step 9: getCoreStatus rejected after shutdown');
    });
  });
}
