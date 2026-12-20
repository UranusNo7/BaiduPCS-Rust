// 真实 FFI 认证冒烟测试：在真实 Flutter 宿主进程中加载 Rust Core，验证
// FfiAuthRepository 默认装配（生成函数）在「全新数据目录、未登录」下的边界行为。
//
// 仅覆盖不联网的路径：未登录 currentUser、空白 Cookie 校验、空账号列表、
// 幂等 logout。**不要**在这里调用 generateQrLogin / pollQrLogin，也不要用
// 假 Cookie 触发真实网络校验。
//
// 运行（需要 Windows 桌面构建工具链）：
//   cd app && flutter test integration_test/ffi_auth_smoke_test.dart -d windows
import 'dart:io';

import 'package:baidupcs_app/data/ffi/ffi_auth_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:baidupcs_app/src/rust/frb_generated.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await RustLib.init();
  });

  testWidgets('真实 Core 认证边界：未登录、空白 Cookie、空账号、幂等登出', (tester) async {
    await tester.runAsync(() async {
      final Directory tempRoot = await Directory.systemTemp.createTemp(
        'pcs_ffi_auth_smoke_',
      );
      final String home = p.join(tempRoot.path, 'home');
      try {
        debugPrint('FFI-AUTH step 1: initCore');
        final rust.CoreStatusDto status = await rust
            .initCore(homeDir: home)
            .timeout(const Duration(seconds: 90));
        expect(status.ready, isTrue);

        // 原始生成函数：全新数据目录没有活跃账号 → 结构化 not_authenticated。
        debugPrint('FFI-AUTH step 2: raw getCurrentUser without login');
        try {
          await rust.getCurrentUser().timeout(const Duration(seconds: 30));
          fail('未登录时 getCurrentUser 应抛出 BridgeError');
        } on rust.BridgeError catch (error) {
          expect(error.code, 'not_authenticated');
          expect(error.message, isNotEmpty);
        }

        final FfiAuthRepository repo = FfiAuthRepository();

        // 仓库层：只有 not_authenticated 映射为 null（门禁据此显示登录页）。
        debugPrint('FFI-AUTH step 3: repository currentUser');
        expect(
          await repo.currentUser().timeout(const Duration(seconds: 30)),
          isNull,
        );

        // 空白 Cookie 在 Core 侧被拒绝为 invalid_argument，不触发任何网络校验；
        // 仓库映射为 CoreException 并保留可展示的 message。
        debugPrint('FFI-AUTH step 4: cookieLogin with blank cookies');
        await expectLater(
          repo.loginWithCookies('   ').timeout(const Duration(seconds: 30)),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'invalid_argument')
                .having((CoreException e) => e.message, 'message', isNotEmpty)
                .having((CoreException e) => e.retryable, 'retryable', false),
          ),
        );
        // 失败后仍未登录。
        expect(
          await repo.currentUser().timeout(const Duration(seconds: 30)),
          isNull,
        );

        // 账号列表为空；原始 listAccounts 与仓库映射一致。
        debugPrint('FFI-AUTH step 5: listAccounts / listAccountsForSwitch');
        final rust.AccountListDto rawAccounts = await rust
            .listAccounts()
            .timeout(const Duration(seconds: 30));
        expect(rawAccounts.accounts, isEmpty);
        expect(rawAccounts.activeUid, isNull);
        expect(
          await repo.listAccountsForSwitch().timeout(
            const Duration(seconds: 30),
          ),
          isEmpty,
        );

        // 本地 uid 校验：非数字 UID 不触达 FFI。
        await expectLater(
          repo.switchAccount('not-a-uid'),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'invalid_argument',
            ),
          ),
        );
        await expectLater(
          repo.deleteAccount('-1', force: true),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'invalid_argument',
            ),
          ),
        );

        // logout 幂等：空账号下连续调用不崩溃，之后依然处于未登录。
        debugPrint('FFI-AUTH step 6: idempotent logout');
        await repo.logout().timeout(const Duration(seconds: 30));
        await repo.logout().timeout(const Duration(seconds: 30));
        expect(
          await repo.currentUser().timeout(const Duration(seconds: 30)),
          isNull,
        );

        debugPrint('FFI-AUTH step 7: all auth smoke checks passed');
      } finally {
        try {
          await rust.shutdownCore().timeout(const Duration(seconds: 60));
        } catch (_) {
          // Best-effort cleanup; the process exits after this test.
        }
        try {
          if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
        } catch (_) {
          // Temp directory cleanup is best-effort.
        }
      }
    });
  });
}
