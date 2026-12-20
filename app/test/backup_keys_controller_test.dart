import 'dart:async';

import 'package:baidupcs_app/data/fake_backup_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/features/backup/backup_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

Future<void> _flush() async {
  for (int i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// Extends the fake only to hold the *old* status snapshot returned to a
/// concurrent event-driven silent refresh while a key operation commits newer
/// state. Specific manager/encryption gates are one-shot.
class _GatedStatusBackupRepository extends FakeBackupRepository {
  _GatedStatusBackupRepository() : super(latency: Duration.zero);

  Completer<void>? holdNextEncryptionStatus;
  Completer<void>? holdNextManagerStatus;

  @override
  Future<BackupEncryptionStatus> encryptionStatus() async {
    final BackupEncryptionStatus snapshot = await super.encryptionStatus();
    final Completer<void>? gate = holdNextEncryptionStatus;
    if (gate != null) {
      holdNextEncryptionStatus = null;
      await gate.future;
    }
    return snapshot;
  }

  @override
  Future<BackupManagerStatus> managerStatus() async {
    final BackupManagerStatus snapshot = await super.managerStatus();
    final Completer<void>? gate = holdNextManagerStatus;
    if (gate != null) {
      holdNextManagerStatus = null;
      await gate.future;
    }
    return snapshot;
  }
}

class _Harness {
  _Harness({
    required this.repo,
    required this.container,
    required this.subscriptions,
    required this.encryptionStates,
    required this.managerStates,
  });

  final FakeBackupRepository repo;
  final ProviderContainer container;
  final List<ProviderSubscription<dynamic>> subscriptions;
  final List<AsyncValue<BackupEncryptionStatus>> encryptionStates;
  final List<AsyncValue<BackupManagerStatus>> managerStates;

  BackupEncryptionStatusController get encryption =>
      container.read(backupEncryptionStatusProvider.notifier);
  BackupManagerStatusController get manager =>
      container.read(backupManagerStatusProvider.notifier);

  BackupEncryptionStatus get status =>
      container.read(backupEncryptionStatusProvider).value!;
  BackupManagerStatus get managerStatus =>
      container.read(backupManagerStatusProvider).value!;
}

Future<_Harness> _open({FakeBackupRepository? repo}) async {
  final FakeBackupRepository fake =
      repo ?? FakeBackupRepository(latency: Duration.zero);
  final ProviderContainer container = ProviderContainer(
    overrides: <Override>[
      backupRepositoryProvider.overrideWithValue(fake),
    ],
  );
  final List<AsyncValue<BackupEncryptionStatus>> encryptionStates =
      <AsyncValue<BackupEncryptionStatus>>[];
  final List<AsyncValue<BackupManagerStatus>> managerStates =
      <AsyncValue<BackupManagerStatus>>[];
  final List<ProviderSubscription<dynamic>> subscriptions =
      <ProviderSubscription<dynamic>>[
        container.listen<AsyncValue<BackupEncryptionStatus>>(
          backupEncryptionStatusProvider,
          (_, AsyncValue<BackupEncryptionStatus>? next) {
            if (next != null) encryptionStates.add(next);
          },
          fireImmediately: true,
        ),
        container.listen<AsyncValue<BackupManagerStatus>>(
          backupManagerStatusProvider,
          (_, AsyncValue<BackupManagerStatus>? next) {
            if (next != null) managerStates.add(next);
          },
          fireImmediately: true,
        ),
      ];
  await container.read(backupEncryptionStatusProvider.future);
  await container.read(backupManagerStatusProvider.future);
  await _flush();
  // Remove the initial loading/data transitions from the recorded lists.
  encryptionStates.clear();
  managerStates.clear();
  final _Harness harness = _Harness(
    repo: fake,
    container: container,
    subscriptions: subscriptions,
    encryptionStates: encryptionStates,
    managerStates: managerStates,
  );
  addTearDown(() {
    for (final ProviderSubscription<dynamic> sub in subscriptions) {
      sub.close();
    }
    container.dispose();
  });
  return harness;
}

void main() {
  group('BackupEncryptionStatusController key operations', () {
    test(
      'generate with no key: AES default (algorithm null) -> key returned transiently, status + manager encryptionEnabled update with no loading/skeleton; ChaCha exact rotates old key and updates friendly algorithm',
      () async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        )
          ..encryptionHasKey = false
          ..encryptionEnabled = false
          ..currentKey = null
          ..encryptionKeyCreatedAt = null
          ..deprecatedKeys.clear();
        final _Harness h = await _open(repo: repo);
        expect(h.status.hasKey, isFalse);
        expect(h.status.enabled, isFalse);
        expect(h.managerStatus.encryptionEnabled, isFalse);
        h.encryptionStates.clear();
        h.managerStates.clear();

        const String generatedAes = 'Z2VuZXJhdGVkLWFlcy1jb250cm9sbGVyLWtleQ==';
        h.repo.generateKeyOverride = generatedAes;
        final BackupKeyMaterial aes = await h.encryption.generateKey();
        await _flush();
        expect(aes.key, generatedAes);
        expect(aes.toString(), 'BackupKeyMaterial([REDACTED])');
        expect(h.repo.generateCalls, <String?>[null]);
        expect(h.repo.currentKey, generatedAes);
        expect(h.repo.deprecatedKeys, isEmpty);
        expect(h.status.hasKey, isTrue);
        expect(h.status.enabled, isTrue);
        expect(h.status.algorithm, 'Aes256Gcm');
        expect(h.status.displayAlgorithm, 'AES-256-GCM');
        expect(h.status.keyCreatedAt, isNotNull);
        expect(h.managerStatus.encryptionEnabled, isTrue);
        expect(h.encryption.keyOperationBusy, isFalse);
        // No loading transitions after the initial snapshot (no skeleton flash).
        expect(
          h.encryptionStates.where((AsyncValue<BackupEncryptionStatus> s) => s.isLoading),
          isEmpty,
        );
        expect(
          h.managerStates.where((AsyncValue<BackupManagerStatus> s) => s.isLoading),
          isEmpty,
        );
        // The plaintext is not stored in provider state/debug strings.
        expect(h.status.toString(), isNot(contains(generatedAes)));
        expect(h.managerStatus.toString(), isNot(contains(generatedAes)));

        repo.generateKeyOverride = null;
        final BackupKeyMaterial chacha = await h.encryption.generateKey(
          algorithm: 'ChaCha20-Poly1305',
        );
        await _flush();
        expect(chacha.key, isNot(generatedAes));
        expect(h.repo.generateCalls, <String?>[null, 'ChaCha20-Poly1305']);
        expect(h.repo.deprecatedKeys, <String>[generatedAes]);
        expect(h.status.hasKey, isTrue);
        expect(h.status.enabled, isTrue);
        expect(h.status.algorithm, 'ChaCha20Poly1305');
        expect(h.status.displayAlgorithm, 'ChaCha20-Poly1305');
        expect(h.managerStatus.encryptionEnabled, isTrue);
        // Re-read from repository to confirm provider state is authoritative.
        expect(h.status.keyCreatedAt, h.repo.encryptionKeyCreatedAt);
        expect(h.status.keyCreatedAt, isNot(DateTime.utc(2026, 12, 10, 8)));
      },
    );

    test(
      'import trims/forwards key+algorithm, updates status/manager and moves old key to history; empty/blank rejects locally without repository call/state/busy change; failure keeps state and resets busy',
      () async {
        final _Harness h = await _open();
        final BackupEncryptionStatus before = h.status;
        final String oldKey = h.repo.currentKey!;
        final DateTime oldCreated = h.repo.encryptionKeyCreatedAt!;
        final int importCallsBefore = h.repo.importCalls.length;

        for (final String empty in <String>['', '   ', '\n\t']) {
          await expectLater(
            h.encryption.importKey(
              key: empty,
              algorithm: 'ChaCha20-Poly1305',
            ),
            throwsA(
              isA<CoreException>()
                  .having((CoreException e) => e.code, 'code', 'invalid_argument')
                  .having(
                    (CoreException e) => e.message,
                    'message',
                    '请输入要导入的加密密钥',
                  )
                  .having((CoreException e) => e.retryable, 'retryable', false),
            ),
          );
        }
        expect(h.repo.importCalls.length, importCallsBefore);
        expect(h.repo.currentKey, oldKey);
        expect(h.encryption.keyOperationBusy, isFalse);
        expect(h.status.hasKey, before.hasKey);
        expect(h.status.algorithm, before.algorithm);

        const String secret = 'aW1wb3J0ZWQta2V5LWNvbnRyb2xsZXI=';
        await h.encryption.importKey(
          key: '  $secret \n',
          algorithm: 'ChaCha20-Poly1305',
        );
        await _flush();
        expect(h.repo.importCalls.last.key, secret);
        expect(h.repo.importCalls.last.algorithm, 'ChaCha20-Poly1305');
        expect(h.repo.currentKey, secret);
        expect(h.repo.deprecatedKeys, <String>[oldKey]);
        expect(h.status.hasKey, isTrue);
        expect(h.status.enabled, isTrue);
        expect(h.status.algorithm, 'ChaCha20Poly1305');
        expect(h.status.keyCreatedAt!.isAfter(oldCreated), isTrue);
        expect(h.managerStatus.encryptionEnabled, isTrue);
        expect(h.status.toString(), isNot(contains(secret)));

        await h.encryption.importKey(
          key: 'YWVzLWltcG9ydGVkLWtleQ==',
          algorithm: 'AES-256-GCM',
        );
        await _flush();
        expect(h.repo.importCalls.last.algorithm, 'AES-256-GCM');
        expect(h.status.algorithm, 'Aes256Gcm');
        expect(h.repo.currentKey, 'YWVzLWltcG9ydGVkLWtleQ==');

        final BackupEncryptionStatus beforeFailure = h.status;
        final String keyBeforeFailure = h.repo.currentKey!;
        final List<String> historyBeforeFailure = List<String>.of(
          h.repo.deprecatedKeys,
        );
        final int callsBeforeFailure = h.repo.importCalls.length;
        h.repo.importError = const CoreException(
          code: 'invalid_argument',
          message: '密钥格式无效或长度不符合要求',
          retryable: false,
        );
        await expectLater(
          h.encryption.importKey(
            key: 'YmFkLWtleQ==',
            algorithm: 'ChaCha20-Poly1305',
          ),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'invalid_argument')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '密钥格式无效或长度不符合要求',
                )
                .having((CoreException e) => e.retryable, 'retryable', false),
          ),
        );
        await _flush();
        expect(h.repo.importCalls.length, callsBeforeFailure + 1);
        expect(h.repo.importCalls.last.key, 'YmFkLWtleQ==');
        expect(h.repo.currentKey, keyBeforeFailure);
        expect(h.repo.deprecatedKeys, historyBeforeFailure);
        expect(h.status.hasKey, beforeFailure.hasKey);
        expect(h.status.enabled, beforeFailure.enabled);
        expect(h.status.algorithm, beforeFailure.algorithm);
        expect(h.status.keyCreatedAt, beforeFailure.keyCreatedAt);
        expect(h.managerStatus.encryptionEnabled, true);
        expect(h.encryption.keyOperationBusy, isFalse);
        h.repo.importError = null;
      },
    );

    test(
      'export returns current material without status/manager mutations; export failure/disabled key propagates Core error and leaves state; delete and force-delete update status+manager; errors keep state',
      () async {
        final _Harness h = await _open();
        final BackupEncryptionStatus before = h.status;
        final int statusCallsBeforeExport = h.repo.encryptionStatusCalls;
        final int managerCallsBeforeExport = h.repo.managerStatusCalls;
        final BackupKeyMaterial exported = await h.encryption.exportKey();
        await _flush();
        expect(exported.key, h.repo.currentKey);
        expect(h.repo.exportCalls, 1);
        expect(h.repo.encryptionStatusCalls, statusCallsBeforeExport);
        expect(h.repo.managerStatusCalls, managerCallsBeforeExport);
        expect(h.status.hasKey, before.hasKey);
        expect(h.encryption.keyOperationBusy, isFalse);
        expect(exported.toString(), isNot(contains(exported.key)));

        h.repo.exportError = const CoreException(
          code: 'internal',
          message: '导出当前主密钥失败',
          retryable: true,
        );
        await expectLater(
          h.encryption.exportKey(),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'internal')
                .having((CoreException e) => e.message, 'message', '导出当前主密钥失败')
                .having((CoreException e) => e.retryable, 'retryable', true),
          ),
        );
        await _flush();
        expect(h.repo.exportCalls, 2);
        expect(h.status.hasKey, isTrue);
        expect(h.repo.currentKey, exported.key);
        expect(h.encryption.keyOperationBusy, isFalse);
        h.repo.exportError = null;

        // Deprecate current key.
        h.repo.encryptionKeyCreatedAt = DateTime.utc(2026, 12, 10, 8);
        await h.encryption.deleteKey();
        await _flush();
        expect(h.repo.deleteCalls, 1);
        expect(h.repo.currentKey, isNull);
        expect(h.repo.deprecatedKeys, <String>[exported.key]);
        expect(h.status.hasKey, isFalse);
        expect(h.status.enabled, isFalse);
        expect(h.status.keyCreatedAt, isNull);
        expect(h.managerStatus.encryptionEnabled, isFalse);
        expect(h.encryption.keyOperationBusy, isFalse);
        await expectLater(
          h.encryption.exportKey(),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'invalid_argument')
                .having((CoreException e) => e.message, 'message', '加密密钥未配置')
                .having((CoreException e) => e.retryable, 'retryable', false),
          ),
        );
        await _flush();
        expect(h.status.hasKey, isFalse);
        expect(h.status.enabled, isFalse);

        // Restore a key through import, then test delete failure keeps state.
        await h.encryption.importKey(key: 'cmVzdG9yZWQta2V5');
        await _flush();
        expect(h.status.hasKey, isTrue);
        expect(h.status.enabled, isTrue);
        expect(h.managerStatus.encryptionEnabled, isTrue);
        final BackupEncryptionStatus beforeDeleteFailure = h.status;
        final String keyBeforeDeleteFailure = h.repo.currentKey!;
        final List<String> historyBeforeDeleteFailure =
            List<String>.of(h.repo.deprecatedKeys);
        h.repo.deleteError = const CoreException(
          code: 'internal',
          message: '密钥删除失败：只读模式',
          retryable: false,
        );
        await expectLater(
          h.encryption.deleteKey(),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '密钥删除失败：只读模式',
            ),
          ),
        );
        await _flush();
        expect(h.repo.deleteCalls, 2);
        expect(h.repo.currentKey, keyBeforeDeleteFailure);
        expect(h.repo.deprecatedKeys, historyBeforeDeleteFailure);
        expect(h.status.hasKey, beforeDeleteFailure.hasKey);
        expect(h.status.enabled, beforeDeleteFailure.enabled);
        expect(h.status.keyCreatedAt, beforeDeleteFailure.keyCreatedAt);
        expect(h.managerStatus.encryptionEnabled, isTrue);
        expect(h.encryption.keyOperationBusy, isFalse);
        h.repo.deleteError = null;

        // Force delete failure keeps key + history; success clears all.
        h.repo.forceDeleteError = const CoreException(
          code: 'internal',
          message: '强制清除密钥失败',
          retryable: false,
        );
        await expectLater(
          h.encryption.forceDeleteKey(),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '强制清除密钥失败',
            ),
          ),
        );
        await _flush();
        expect(h.repo.forceDeleteCalls, 1);
        expect(h.repo.currentKey, keyBeforeDeleteFailure);
        expect(h.repo.deprecatedKeys, historyBeforeDeleteFailure);
        expect(h.status.hasKey, isTrue);
        expect(h.status.enabled, isTrue);
        expect(h.managerStatus.encryptionEnabled, isTrue);
        expect(h.encryption.keyOperationBusy, isFalse);
        h.repo.forceDeleteError = null;

        await h.encryption.forceDeleteKey();
        await _flush();
        expect(h.repo.forceDeleteCalls, 2);
        expect(h.repo.currentKey, isNull);
        expect(h.repo.deprecatedKeys, isEmpty);
        expect(h.status.hasKey, isFalse);
        expect(h.status.enabled, isFalse);
        expect(h.status.keyCreatedAt, isNull);
        expect(h.managerStatus.encryptionEnabled, isFalse);
        expect(h.encryption.keyOperationBusy, isFalse);
      },
    );

    test(
      'controller busy guard rejects overlapping key operations (no optimistic state); gate only releases state after commit; failure resets busy for retry',
      () async {
        final _Harness h = await _open();
        final BackupEncryptionStatus before = h.status;
        final Completer<void> gate = Completer<void>();
        h.repo.generateGate = gate;
        const String generatedKey = 'Z2F0ZWQtZ2VuZXJhdGVkLWtleQ==';
        h.repo.generateKeyOverride = generatedKey;
        final Future<BackupKeyMaterial> pending = h.encryption.generateKey();
        await _flush();
        expect(h.encryption.keyOperationBusy, isTrue);
        expect(h.repo.generateCalls, <String?>[null]);
        // No optimistic state before the gate/Core commits.
        expect(h.status.hasKey, before.hasKey);
        expect(h.status.algorithm, before.algorithm);
        expect(h.status.keyCreatedAt, before.keyCreatedAt);
        expect(h.status.enabled, before.enabled);
        expect(h.repo.currentKey, isNot(generatedKey));

        await expectLater(
          h.encryption.generateKey(),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'busy')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '密钥管理操作正在进行中，请稍候',
                )
                .having((CoreException e) => e.retryable, 'retryable', false),
          ),
        );
        await expectLater(
          h.encryption.importKey(key: 'b3RoZXIta2V5'),
          throwsA(isA<CoreException>().having((CoreException e) => e.code, 'code', 'busy')),
        );
        await expectLater(
          h.encryption.exportKey(),
          throwsA(isA<CoreException>().having((CoreException e) => e.code, 'code', 'busy')),
        );
        await expectLater(
          h.encryption.deleteKey(),
          throwsA(isA<CoreException>().having((CoreException e) => e.code, 'code', 'busy')),
        );
        await expectLater(
          h.encryption.forceDeleteKey(),
          throwsA(isA<CoreException>().having((CoreException e) => e.code, 'code', 'busy')),
        );
        expect(h.repo.generateCalls, hasLength(1));
        expect(h.repo.importCalls, isEmpty);
        expect(h.repo.exportCalls, 0);
        expect(h.repo.deleteCalls, 0);
        expect(h.repo.forceDeleteCalls, 0);

        gate.complete();
        final BackupKeyMaterial material = await pending;
        await _flush();
        expect(material.key, generatedKey);
        expect(h.encryption.keyOperationBusy, isFalse);
        expect(h.repo.currentKey, generatedKey);
        expect(h.status.hasKey, isTrue);
        expect(h.status.enabled, isTrue);
        expect(h.status.algorithm, 'Aes256Gcm');
        expect(h.status.keyCreatedAt, h.repo.encryptionKeyCreatedAt);
        expect(h.managerStatus.encryptionEnabled, isTrue);
        h.repo.generateGate = null;

        h.repo.generateError = const CoreException(
          code: 'readonly',
          message: '只读模式，无法生成密钥',
          retryable: false,
        );
        await expectLater(
          h.encryption.generateKey(),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '只读模式，无法生成密钥',
            ),
          ),
        );
        await _flush();
        expect(h.encryption.keyOperationBusy, isFalse);
        expect(h.repo.currentKey, generatedKey);
        expect(h.status.hasKey, isTrue);
        h.repo.generateError = null;
      },
    );

    test(
      'no optimistic fallback when post-commit status re-read fails: key material still returned, old status retained; manual refresh later publishes authoritative new state',
      () async {
        final _Harness h = await _open();
        final BackupEncryptionStatus before = h.status;
        const String newKey = 'bm8tb3B0aW1pc3RpYy1zdGF0dXM=';
        h.repo.generateKeyOverride = newKey;
        h.repo.encryptionStatusError = const CoreException(
          code: 'internal',
          message: '读取加密状态失败',
          retryable: true,
        );
        final BackupKeyMaterial material = await h.encryption.generateKey();
        await _flush();
        expect(material.key, newKey);
        expect(h.repo.currentKey, newKey);
        expect(h.repo.encryptionHasKey, isTrue);
        expect(h.repo.encryptionEnabled, isTrue);
        // Status was not optimistically mutated; old authoritative snapshot stays.
        expect(h.status.hasKey, before.hasKey);
        expect(h.status.enabled, before.enabled);
        expect(h.status.algorithm, before.algorithm);
        expect(h.status.keyCreatedAt, before.keyCreatedAt);
        expect(h.encryption.keyOperationBusy, isFalse);
        expect(h.managerStatus.encryptionEnabled, isTrue);
        h.repo.encryptionStatusError = null;
        await h.encryption.refresh();
        await _flush();
        expect(h.status.hasKey, isTrue);
        expect(h.status.enabled, isTrue);
        expect(h.status.keyCreatedAt, h.repo.encryptionKeyCreatedAt);
      },
    );

    test(
      'in-flight event silent refreshes with stale encryption/manager snapshots cannot roll back a completed key generation; final state and manager flag stay authoritative and no loading skeleton appears',
      () async {
        final _GatedStatusBackupRepository repo =
            _GatedStatusBackupRepository();
        final _Harness h = await _open(repo: repo);
        expect(h.status.hasKey, isTrue);
        expect(h.status.algorithm, 'Aes256Gcm');
        expect(h.managerStatus.encryptionEnabled, isTrue);
        h.encryptionStates.clear();
        h.managerStates.clear();

        // Start event-driven silent refreshes first; both capture OLD snapshots
        // and remain in flight behind one-shot gates.
        final Completer<void> staleEncryptionGate = Completer<void>();
        final Completer<void> staleManagerGate = Completer<void>();
        repo.holdNextEncryptionStatus = staleEncryptionGate;
        repo.holdNextManagerStatus = staleManagerGate;
        final Future<void> staleEncryptionRefresh =
            h.encryption.silentRefresh();
        final Future<void> staleManagerRefresh = h.manager.silentRefresh();
        await _flush();
        expect(repo.holdNextEncryptionStatus, isNull);
        expect(repo.holdNextManagerStatus, isNull);

        // Commit a ChaCha key while the old refreshes are still held.
        final BackupKeyMaterial generated = await h.encryption.generateKey(
          algorithm: 'ChaCha20-Poly1305',
        );
        await _flush();
        expect(h.status.hasKey, isTrue);
        expect(h.status.enabled, isTrue);
        expect(h.status.algorithm, 'ChaCha20Poly1305');
        expect(h.status.keyCreatedAt, h.repo.encryptionKeyCreatedAt);
        expect(h.managerStatus.encryptionEnabled, isTrue);
        expect(h.repo.currentKey, generated.key);

        // Release the old snapshots; sequence guards must drop them.
        staleEncryptionGate.complete();
        staleManagerGate.complete();
        await Future.wait(<Future<void>>[
          staleEncryptionRefresh,
          staleManagerRefresh,
        ]);
        await _flush();
        expect(h.status.hasKey, isTrue);
        expect(h.status.enabled, isTrue);
        expect(h.status.algorithm, 'ChaCha20Poly1305');
        expect(h.status.keyCreatedAt, h.repo.encryptionKeyCreatedAt);
        expect(h.managerStatus.encryptionEnabled, isTrue);
        expect(h.encryption.keyOperationBusy, isFalse);
        expect(
          h.encryptionStates.where((AsyncValue<BackupEncryptionStatus> s) => s.isLoading),
          isEmpty,
        );
        expect(
          h.managerStates.where((AsyncValue<BackupManagerStatus> s) => s.isLoading),
          isEmpty,
        );
      },
    );

    test(
      'invalidation/disposal drops old controller ownership: a gated operation finishing after invalidation cannot clear a new controller or leak plaintext; rebuilt provider reloads authoritative status and busy starts idle',
      () async {
        final _Harness h = await _open();
        final Completer<void> gate = Completer<void>();
        h.repo.generateGate = gate;
        const String key = 'aW52YWxpZGF0aW9uLWtleQ==';
        h.repo.generateKeyOverride = key;
        final BackupEncryptionStatusController oldController = h.encryption;
        final Future<BackupKeyMaterial> pending = oldController.generateKey();
        await _flush();
        expect(oldController.keyOperationBusy, isTrue);
        // Account/session cache refresh invalidates the provider while the
        // operation is still in flight.
        h.container.invalidate(backupEncryptionStatusProvider);
        await h.container.read(backupEncryptionStatusProvider.future);
        await _flush();
        final BackupEncryptionStatusController freshController =
            h.container.read(backupEncryptionStatusProvider.notifier);
        expect(freshController.keyOperationBusy, isFalse);
        expect(h.status.hasKey, isTrue);
        expect(h.status.toString(), isNot(contains(key)));
        gate.complete();
        final BackupKeyMaterial material = await pending;
        await _flush();
        expect(material.key, key);
        expect(h.repo.currentKey, key);
        expect(freshController.keyOperationBusy, isFalse);
        // The stale operation generation did not write the new provider state;
        // it remains the authoritative snapshot read at rebuild time.
        expect(
          h.status.keyCreatedAt,
          isNot(h.repo.encryptionKeyCreatedAt),
        );
        // Re-read now returns the committed authoritative key state.
        await freshController.refresh();
        await _flush();
        expect(h.status.keyCreatedAt, h.repo.encryptionKeyCreatedAt);
        expect(h.status.toString(), isNot(contains(key)));
        expect(h.container.read(backupEncryptionStatusProvider).toString(), isNot(contains(key)));
      },
    );
  });
}
