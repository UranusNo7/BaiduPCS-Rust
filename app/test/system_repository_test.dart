import 'dart:async';

import 'package:baidupcs_app/data/ffi/ffi_system_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/system_repository.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter_test/flutter_test.dart';

Future<CoreException> _captureCoreError(Future<void> Function() call) async {
  try {
    await call();
  } on CoreException catch (error) {
    return error;
  }
  fail('Expected CoreException');
}

void main() {
  group('FfiSystemRepository', () {
    test(
      'capability maps supported/reason and calls the injected callback once',
      () async {
        int calls = 0;
        final FfiSystemRepository supported = FfiSystemRepository(
          getOpenFolderCapability: () async {
            calls++;
            return const rust.OpenFolderCapabilityDto(supported: true);
          },
          openLocalFolder: ({required String path}) async {},
        );
        final OpenFolderCapability capable =
            await supported.getOpenFolderCapability();
        expect(capable.supported, isTrue);
        expect(capable.reason, isNull);
        expect(calls, 1);

        final FfiSystemRepository unsupported = FfiSystemRepository(
          getOpenFolderCapability: () async =>
              const rust.OpenFolderCapabilityDto(
                supported: false,
                reason: 'Android 不支持桌面文件管理器',
              ),
          openLocalFolder: ({required String path}) async {},
        );
        final OpenFolderCapability noDesktop =
            await unsupported.getOpenFolderCapability();
        expect(noDesktop.supported, isFalse);
        expect(noDesktop.reason, 'Android 不支持桌面文件管理器');

        // Api injection surface also maps the same DTO.
        final FfiSystemRepository viaApi = FfiSystemRepository(
          api: FfiSystemApi(
            getOpenFolderCapability: () async =>
                const rust.OpenFolderCapabilityDto(
                  supported: false,
                  reason: 'Linux 需要 DISPLAY 或 WAYLAND_DISPLAY',
                ),
            openLocalFolder: ({required String path}) async {},
          ),
        );
        final OpenFolderCapability headless =
            await viaApi.getOpenFolderCapability();
        expect(headless.supported, isFalse);
        expect(headless.reason, 'Linux 需要 DISPLAY 或 WAYLAND_DISPLAY');
      },
    );

    test(
      'openLocalFolder forwards the raw path verbatim (no trimming/validation)',
      () async {
        final List<String> paths = <String>[];
        final FfiSystemRepository repo = FfiSystemRepository(
          getOpenFolderCapability: () async =>
              const rust.OpenFolderCapabilityDto(supported: true),
          openLocalFolder: ({required String path}) async {
            paths.add(path);
          },
        );
        await repo.openLocalFolder(r'  D:\My Docs\report.pdf  ');
        await repo.openLocalFolder(r'relative\path\file.txt');
        await repo.openLocalFolder('');
        expect(paths, <String>[
          r'  D:\My Docs\report.pdf  ',
          r'relative\path\file.txt',
          '',
        ]);
      },
    );

    test(
      'BridgeError code/message/retryable/details are preserved for capability and every open failure class',
      () async {
        final FfiSystemRepository capabilityErrorRepo = FfiSystemRepository(
          getOpenFolderCapability: () async => throw const rust.BridgeError(
            code: 'forbidden',
            message: '当前宿主不支持弹出文件管理器',
            retryable: false,
            details: 'status_code=forbidden',
          ),
          openLocalFolder: ({required String path}) async {},
        );
        final CoreException capabilityError = await _captureCoreError(
          () async {
            await capabilityErrorRepo.getOpenFolderCapability();
          },
        );
        expect(capabilityError.code, 'forbidden');
        expect(capabilityError.message, '当前宿主不支持弹出文件管理器');
        expect(capabilityError.retryable, isFalse);
        expect(capabilityError.details, 'status_code=forbidden');

        final List<({String code, String message, bool retryable, String? details})>
        failures = <({String code, String message, bool retryable, String? details})>[
          (
            code: 'invalid_argument',
            message: '路径不能为空',
            retryable: false,
            details: 'status_code=invalid_argument',
          ),
          (
            code: 'not_found',
            message: r'路径不存在: C:\NoSuchDir\ghost.txt',
            retryable: false,
            details: 'status_code=not_found',
          ),
          (
            code: 'forbidden',
            message: '当前桌面环境不支持打开文件夹: headless',
            retryable: false,
            details: 'status_code=forbidden',
          ),
          (
            code: 'internal',
            message: '打开文件夹失败: explorer exited with status 1',
            retryable: false,
            details: 'status_code=internal',
          ),
        ];
        for (final ({String code, String message, bool retryable, String? details})
            failure in failures) {
          final FfiSystemRepository repo = FfiSystemRepository(
            getOpenFolderCapability: () async =>
                const rust.OpenFolderCapabilityDto(supported: true),
            openLocalFolder: ({required String path}) async {
              throw rust.BridgeError(
                code: failure.code,
                message: failure.message,
                retryable: failure.retryable,
                details: failure.details,
              );
            },
          );
          final CoreException error = await _captureCoreError(
            () => repo.openLocalFolder(r'D:\Docs\a.txt'),
          );
          expect(error.code, failure.code);
          expect(error.message, failure.message);
          expect(error.retryable, failure.retryable);
          expect(error.details, failure.details);
        }

        // CoreException carries optional details while keeping old call sites.
        const CoreException legacy = CoreException(
          code: 'readonly',
          message: '只读',
        );
        expect(legacy.details, isNull);
        expect(legacy.retryable, isTrue);
      },
    );
  });

  group('FakeSystemRepository', () {
    test(
      'defaults unsupported; records calls/raw paths; default open succeeds without side effects beyond counters',
      () async {
        final FakeSystemRepository repo = FakeSystemRepository();
        final OpenFolderCapability capability =
            await repo.getOpenFolderCapability();
        expect(capability.supported, isFalse);
        expect(capability.reason, isNull);
        expect(repo.capabilityCalls, 1);
        expect(repo.openCalls, 0);
        expect(repo.openedPaths, isEmpty);
        expect(repo.lastOpenedPath, isNull);

        await repo.openLocalFolder(r'  D:\Docs\a.txt  ');
        expect(repo.openCalls, 1);
        expect(repo.openedPaths, <String>[r'  D:\Docs\a.txt  ']);
        expect(repo.lastOpenedPath, r'  D:\Docs\a.txt  ');

        repo.supported = true;
        repo.reason = null;
        final OpenFolderCapability desktop =
            await repo.getOpenFolderCapability();
        expect(desktop.supported, isTrue);
        expect(desktop.reason, isNull);
        expect(repo.capabilityCalls, 2);
      },
    );

    test(
      'capability/open gates hold calls after recording; capabilityError/openError propagate',
      () async {
        final FakeSystemRepository repo = FakeSystemRepository(supported: true);
        final Completer<void> capabilityGate = Completer<void>();
        repo.capabilityGate = capabilityGate;
        bool capabilityDone = false;
        final Future<OpenFolderCapability> pendingCapability = repo
            .getOpenFolderCapability()
            .then((OpenFolderCapability value) {
              capabilityDone = true;
              return value;
            });
        await Future<void>.delayed(Duration.zero);
        expect(repo.capabilityCalls, 1);
        expect(capabilityDone, isFalse);
        capabilityGate.complete();
        expect((await pendingCapability).supported, isTrue);
        expect(capabilityDone, isTrue);

        final Completer<void> openGate = Completer<void>();
        repo.openGate = openGate;
        bool openDone = false;
        final Future<void> pendingOpen = repo
            .openLocalFolder(r'D:\Docs\waiting.pdf')
            .then((_) => openDone = true);
        await Future<void>.delayed(Duration.zero);
        expect(repo.openCalls, 1);
        expect(repo.openedPaths, <String>[r'D:\Docs\waiting.pdf']);
        expect(openDone, isFalse);
        openGate.complete();
        await pendingOpen;
        expect(openDone, isTrue);

        final CoreException scriptedCapabilityError = const CoreException(
          code: 'forbidden',
          message: '无桌面环境',
          retryable: false,
        );
        repo.capabilityGate = null;
        repo.capabilityError = scriptedCapabilityError;
        await expectLater(
          repo.getOpenFolderCapability(),
          throwsA(same(scriptedCapabilityError)),
        );
        expect(repo.capabilityCalls, 2);

        final CoreException scriptedOpenError = const CoreException(
          code: 'internal',
          message: '打开文件夹失败: 启动失败',
          retryable: false,
          details: 'status_code=internal',
        );
        repo.openGate = null;
        repo.openError = scriptedOpenError;
        await expectLater(
          repo.openLocalFolder(r'D:\Docs\fail.txt'),
          throwsA(same(scriptedOpenError)),
        );
        expect(repo.openCalls, 2);
        expect(repo.openedPaths.last, r'D:\Docs\fail.txt');
      },
    );

    test(
      'existingPaths simulation rejects blank paths and missing paths with Core-shaped errors',
      () async {
        final FakeSystemRepository repo = FakeSystemRepository(
          supported: true,
          existingPaths: <String>{r'D:\Docs\exists.txt'},
        );
        await repo.openLocalFolder(r'D:\Docs\exists.txt');

        final CoreException blank = await _captureCoreError(
          () => repo.openLocalFolder('   '),
        );
        expect(blank.code, 'invalid_argument');
        expect(blank.message, '路径不能为空');
        expect(blank.retryable, isFalse);

        final CoreException missing = await _captureCoreError(
          () => repo.openLocalFolder(r'D:\Docs\missing.txt'),
        );
        expect(missing.code, 'not_found');
        expect(missing.message, r'路径不存在: D:\Docs\missing.txt');
        expect(missing.retryable, isFalse);

        expect(repo.openCalls, 3);
        expect(repo.openedPaths, <String>[
          r'D:\Docs\exists.txt',
          '   ',
          r'D:\Docs\missing.txt',
        ]);
      },
    );
  });
}
