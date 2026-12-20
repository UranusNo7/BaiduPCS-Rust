import 'package:baidupcs_app/data/ffi/ffi_core_status_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter_test/flutter_test.dart';

rust.CoreStatusDto _connectedStatus({String version = '2.4.2'}) {
  return rust.CoreStatusDto(
    version: version,
    homeDir: r'C:\data\core',
    ready: true,
    readonly: false,
    eventSubscribers: 0,
    latestEventSeq: BigInt.zero,
  );
}

void main() {
  test('connects through the injected init call and exposes version', () async {
    String? capturedHome;
    final FfiCoreStatusRepository repository = FfiCoreStatusRepository(
      homeDir: r'C:\data\core',
      init: ({String? homeDir}) async {
        capturedHome = homeDir;
        return _connectedStatus();
      },
    );
    addTearDown(repository.dispose);
    expect(repository.current.state, CoreConnectionState.initializing);

    final List<CoreStatus> events = <CoreStatus>[];
    final subscription = repository.watch().listen(events.add);
    await Future<void>.delayed(Duration.zero);

    expect(capturedHome, r'C:\data\core');
    expect(repository.current.isConnected, isTrue);
    expect(repository.current.version, '2.4.2');
    expect(events.isNotEmpty, isTrue);
    expect(events.last.isConnected, isTrue);
    await subscription.cancel();
  });

  test('maps BridgeError to an error status and can reconnect', () async {
    int attempts = 0;
    final FfiCoreStatusRepository repository = FfiCoreStatusRepository(
      homeDir: r'C:\data\core',
      init: ({String? homeDir}) async {
        attempts += 1;
        if (attempts == 1) {
          throw const rust.BridgeError(
            code: 'conflict',
            message: 'Core 已在本进程启动',
            retryable: false,
          );
        }
        return _connectedStatus(version: '9.9.9');
      },
    );
    addTearDown(repository.dispose);

    await Future<void>.delayed(Duration.zero);
    expect(repository.current.state, CoreConnectionState.error);
    expect(repository.current.message, contains('conflict'));
    expect(repository.current.message, contains('Core 已在本进程启动'));

    await repository.reconnect();
    expect(attempts, 2);
    expect(repository.current.isConnected, isTrue);
    expect(repository.current.version, '9.9.9');
  });

  test('unavailable repository reports the startup failure without FFI', () {
    final FfiCoreStatusRepository repository =
        FfiCoreStatusRepository.unavailable('Rust Core 加载失败：dll missing');
    addTearDown(repository.dispose);

    expect(repository.current.state, CoreConnectionState.error);
    expect(repository.current.message, contains('dll missing'));
    expect(repository.homeDir, isNull);
  });
}
