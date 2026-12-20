// 真实 FFI 事件流冒烟测试：在真实 Flutter 宿主进程中加载 Rust Core，
// 验证 `subscribeCoreEvents()` 可被 FfiCoreEventsSource 订阅、心跳不会外泄为
// 应用层事件、取消订阅能够完成。
//
// 不登录、不调用任何百度网络接口、不创建下载/上传任务；只观察 Core 自身的
// 心跳（约每 2 秒一次）。运行（需要 Windows 桌面构建工具链）：
//   cd app && flutter test integration_test/ffi_events_smoke_test.dart -d windows
import 'dart:async';
import 'dart:io';

import 'package:baidupcs_app/data/core_events.dart';
import 'package:baidupcs_app/data/ffi/ffi_core_events_source.dart';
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

  testWidgets('真实 Core 事件桥：订阅、过滤心跳、取消订阅', (tester) async {
    await tester.runAsync(() async {
      final Directory tempRoot = await Directory.systemTemp.createTemp(
        'pcs_ffi_events_smoke_',
      );
      final String home = p.join(tempRoot.path, 'home');
      try {
        debugPrint('FFI-EVENTS step 1: initCore');
        final rust.CoreStatusDto status = await rust
            .initCore(homeDir: home)
            .timeout(const Duration(seconds: 90));
        expect(status.ready, isTrue);

        // Raw generated stream: proves Core actually emits heartbeats inside the
        // observation window. No account / network / task activity is created.
        final List<rust.CoreEventDto> rawEvents = <rust.CoreEventDto>[];
        final List<Object> rawErrors = <Object>[];
        final StreamSubscription<rust.CoreEventDto> rawSubscription = rust
            .subscribeCoreEvents()
            .listen(
              rawEvents.add,
              onError: (Object error) => rawErrors.add(error),
            );

        // Application-facing bridge: maps DTOs and must hide heartbeats.
        final FfiCoreEventsSource source = const FfiCoreEventsSource();
        final List<CoreEvent> normalizedEvents = <CoreEvent>[];
        final List<Object> bridgeErrors = <Object>[];
        final StreamSubscription<CoreEvent> bridgeSubscription = source
            .watch()
            .listen(
              normalizedEvents.add,
              onError: (Object error) => bridgeErrors.add(error),
            );
        debugPrint(
          'FFI-EVENTS step 2: subscribed; observing heartbeats for ~3s',
        );

        await Future<void>.delayed(
          const Duration(seconds: 3, milliseconds: 200),
        );

        final int rawHeartbeats = rawEvents
            .where(
              (rust.CoreEventDto dto) =>
                  dto.category == 'core' && dto.eventType == 'heartbeat',
            )
            .length;
        debugPrint(
          'FFI-EVENTS observed raw=${rawEvents.length} heartbeats=$rawHeartbeats '
          'normalized=${normalizedEvents.length}',
        );
        expect(rawErrors, isEmpty);
        expect(bridgeErrors, isEmpty);
        expect(
          rawHeartbeats,
          greaterThanOrEqualTo(1),
          reason: 'Core should emit a heartbeat within the 3.2s window',
        );
        expect(
          normalizedEvents.where((CoreEvent event) => event.isHeartbeat),
          isEmpty,
          reason: 'heartbeats must never leak through the FFI event bridge',
        );
        expect(
          normalizedEvents,
          isEmpty,
          reason:
              'no account/network/task activity was requested, so only '
              'heartbeats can appear upstream and they are filtered',
        );

        // Cancellation of the bridge subscription must complete (Rust notices
        // at the next heartbeat, ≤ ~2s; allow a generous bound).
        debugPrint('FFI-EVENTS step 3: cancelling normalized subscription');
        final Stopwatch cancelWatch = Stopwatch()..start();
        await bridgeSubscription.cancel().timeout(const Duration(seconds: 5));
        cancelWatch.stop();
        debugPrint(
          'FFI-EVENTS normalized cancel completed in '
          '${cancelWatch.elapsedMilliseconds}ms',
        );
        expect(cancelWatch.elapsed, lessThan(const Duration(seconds: 5)));

        // Cancel the observation-only raw subscription as well before shutdown.
        await rawSubscription.cancel().timeout(const Duration(seconds: 5));
        debugPrint('FFI-EVENTS step 4: all event bridge smoke checks passed');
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
