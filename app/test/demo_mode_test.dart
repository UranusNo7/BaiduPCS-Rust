import 'package:baidupcs_app/data/ffi/ffi_files_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/data/repositories.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

void main() {
  testWidgets(
    'real-data mode hides demo tooling and the connected Core status rail',
    (tester) async {
      await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        overrides: [demoDataEnabledProvider.overrideWithValue(false)],
      );

      expect(
        find.byKey(const ValueKey<String>('demo-scenario-menu')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('live-data-chip')),
        findsNothing,
      );
      expect(find.text('实时数据'), findsNothing);
      expect(find.text('Core 已连接'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('core-reconnect')),
        findsNothing,
      );
      // This widget test still injects fake repositories; the flag only controls
      // whether demo UI is offered (main wires FFI repositories when live).
      expect(
        find.byKey(const ValueKey<String>('file-row-folder-resources')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('demo mode (default) keeps the scenario menu', (tester) async {
    await pumpTestApp(tester, size: const Size(1440, 900));

    expect(
      find.byKey(const ValueKey<String>('demo-scenario-menu')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey<String>('live-data-chip')), findsNothing);
  });

  testWidgets('live mode on a phone hides the connected status rail', (
    tester,
  ) async {
    await pumpTestApp(
      tester,
      size: const Size(400, 860),
      overrides: [demoDataEnabledProvider.overrideWithValue(false)],
    );

    expect(
      find.byKey(const ValueKey<String>('live-data-chip')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('demo-scenario-menu')),
      findsNothing,
    );
    expect(
      find.text('Core 已连接'),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('file-row-folder-resources')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'real Core error state is shown by the files page instead of demo data',
    (tester) async {
      // Simulates the fresh-data-directory behaviour: Core answers with
      // not_authenticated. Uses the real FfiFilesRepository over a fake API
      // function set, so no native library is needed.
      final FfiFilesRepository unauthenticated = FfiFilesRepository(
        api: FfiFilesApi(
          listFiles:
              ({
                required String dir,
                int? page,
                int? pageSize,
                String? order,
                bool? desc,
                BigInt? uid,
              }) async => throw const rust.BridgeError(
                code: 'not_authenticated',
                message: '尚未登录，请先登录百度网盘账号',
                retryable: false,
              ),
        ),
      );
      await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        overrides: [
          demoDataEnabledProvider.overrideWithValue(false),
          filesRepositoryProvider.overrideWithValue(unauthenticated),
        ],
      );

      expect(find.text('文件列表加载失败'), findsOneWidget);
      // Shown by both the primary error state and the secondary details pane.
      expect(find.text('尚未登录，请先登录百度网盘账号'), findsWidgets);
      expect(find.text('重试'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('file-row-folder-resources')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('demo-scenario-menu')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('live-data-chip')),
        findsNothing,
      );
      expect(find.text('实时数据'), findsNothing);
      expect(find.text('Core 已连接'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'live mode keeps the lifecycle rail while initializing and hides it on connected',
    (tester) async {
      await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        statusDelay: const Duration(milliseconds: 600),
        settle: false,
        overrides: [demoDataEnabledProvider.overrideWithValue(false)],
      );

      await tester.pump();
      expect(find.text('Core 初始化中'), findsOneWidget);
      expect(find.text('Core 已连接'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('live-data-chip')),
        findsOneWidget,
      );

      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Core 初始化中'), findsNothing);
      expect(find.text('Core 已连接'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('core-reconnect')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('file-row-folder-resources')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'live mode still shows a failed Core status with its retry action',
    (tester) async {
      await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        overrides: [
          demoDataEnabledProvider.overrideWithValue(false),
          coreStatusRepositoryProvider.overrideWithValue(
            _FailedCoreStatusRepository(),
          ),
        ],
      );

      expect(find.text('Core 连接失败'), findsOneWidget);
      expect(find.text('本地引擎启动失败'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('core-reconnect')),
        findsOneWidget,
      );
      expect(find.text('Core 已连接'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}

class _FailedCoreStatusRepository implements CoreStatusRepository {
  @override
  CoreStatus get current => const CoreStatus(
    state: CoreConnectionState.error,
    message: '本地引擎启动失败',
  );

  @override
  Stream<CoreStatus> watch() => const Stream<CoreStatus>.empty();

  @override
  Future<void> reconnect() async {}
}
