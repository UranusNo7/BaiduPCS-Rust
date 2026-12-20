import 'dart:async';
import 'dart:convert';

import 'package:baidupcs_app/data/fake_backup_repository.dart';
import 'package:baidupcs_app/data/ffi/ffi_backup_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/repositories.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter_test/flutter_test.dart';

rust.BackupKeyMaterialDto _material(String key) =>
    rust.BackupKeyMaterialDto(key: key);

void main() {
  group('BackupKeyMaterial / algorithm helpers', () {
    test('toString is permanently redacted and never exposes plaintext', () {
      const String secret = 'c2VjcmV0LWtleS1tdXN0LW5vdC1sZWFr';
      const BackupKeyMaterial material = BackupKeyMaterial(key: secret);
      expect(material.key, secret);
      expect(material.toString(), 'BackupKeyMaterial([REDACTED])');
      expect(material.toString(), isNot(contains(secret)));
      expect(material.toString(), isNot(contains('c2VjcmV0')));
      expect('$material', isNot(contains(secret)));
    });

    test('normalizeBackupKeyAlgorithm: AES spellings -> null, ChaCha -> exact wire string, unknown passes through trimmed', () {
      expect(normalizeBackupKeyAlgorithm(null), isNull);
      expect(normalizeBackupKeyAlgorithm(''), isNull);
      expect(normalizeBackupKeyAlgorithm('   '), isNull);
      expect(normalizeBackupKeyAlgorithm('AES-256-GCM'), isNull);
      expect(normalizeBackupKeyAlgorithm('aes256gcm'), isNull);
      expect(normalizeBackupKeyAlgorithm('  Aes256Gcm  '), isNull);
      expect(
        normalizeBackupKeyAlgorithm('ChaCha20-Poly1305'),
        'ChaCha20-Poly1305',
      );
      expect(
        normalizeBackupKeyAlgorithm('  chacha20poly1305 '),
        'ChaCha20-Poly1305',
      );
      expect(normalizeBackupKeyAlgorithm(' future-alg '), 'future-alg');
    });
  });

  group('FfiBackupRepository key FFI', () {
    test('generate sends normalized algorithm (AES null, ChaCha exact), returns raw material and defends against empty plaintext', () async {
      final List<String?> algorithms = <String?>[];
      String nextKey = 'Z2VuZXJhdGVkLWFlcy1rZXk=';
      final FfiBackupRepository repo = FfiBackupRepository(
        api: FfiBackupApi(
          generateEncryptionKey: ({String? algorithm}) async {
            algorithms.add(algorithm);
            return _material(nextKey);
          },
        ),
      );
      expect(repo, isA<BackupRepository>());
      final BackupKeyMaterial aes = await repo.generateEncryptionKey();
      expect(aes.key, nextKey);
      expect(aes.toString(), isNot(contains(nextKey)));
      expect(aes.toString(), contains('[REDACTED]'));
      await repo.generateEncryptionKey(algorithm: 'AES-256-GCM');
      await repo.generateEncryptionKey(algorithm: '  Aes256Gcm ');
      await repo.generateEncryptionKey(algorithm: 'ChaCha20-Poly1305');
      await repo.generateEncryptionKey(algorithm: 'chacha20poly1305');
      await repo.generateEncryptionKey(algorithm: ' future-alg ');
      expect(algorithms, <String?>[
        null,
        null,
        null,
        'ChaCha20-Poly1305',
        'ChaCha20-Poly1305',
        'future-alg',
      ]);
      // Core-provided key is returned directly (not altered/trimmed).
      nextKey = 'Z2VuZXJhdGVkLXNwYWNlZA==';
      final BackupKeyMaterial direct = await repo.generateEncryptionKey();
      expect(direct.key, nextKey);

      for (final String empty in <String>['', '   ', '\n\t']) {
        nextKey = empty;
        await expectLater(
          repo.generateEncryptionKey(),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'invalid_argument')
                .having((CoreException e) => e.retryable, 'retryable', false)
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '生成的加密密钥为空',
                ),
          ),
        );
      }
    });

    test('import trims non-empty key, maps algorithm, rejects empty/blank locally with zero FFI; BridgeError preserved', () async {
      final List<({String key, String? algorithm})> calls =
          <({String key, String? algorithm})>[];
      Object? nextError;
      final FfiBackupRepository repo = FfiBackupRepository(
        api: FfiBackupApi(
          importEncryptionKey:
              ({required String key, String? algorithm}) async {
                calls.add((key: key, algorithm: algorithm));
                final Object? error = nextError;
                if (error != null) throw error;
              },
        ),
      );
      const String secret = 'aW1wb3J0LXNlY3JldC1rZXk=';
      await repo.importEncryptionKey(
        key: '  $secret \n',
        algorithm: 'ChaCha20-Poly1305',
      );
      await repo.importEncryptionKey(key: secret);
      await repo.importEncryptionKey(
        key: secret,
        algorithm: 'AES-256-GCM',
      );
      expect(calls, <({String key, String? algorithm})>[
        (key: secret, algorithm: 'ChaCha20-Poly1305'),
        (key: secret, algorithm: null),
        (key: secret, algorithm: null),
      ]);

      final int beforeEmpty = calls.length;
      for (final String empty in <String>['', '   ', '\n\t ']) {
        await expectLater(
          repo.importEncryptionKey(key: empty, algorithm: 'ChaCha20-Poly1305'),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'invalid_argument')
                .having((CoreException e) => e.retryable, 'retryable', false)
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '请输入要导入的加密密钥',
                ),
          ),
        );
      }
      expect(calls.length, beforeEmpty, reason: 'empty import must not reach FFI');
      expect(secret, isNot(contains('请输入')));

      nextError = const rust.BridgeError(
        code: 'invalid_argument',
        message: '密钥格式无效或长度不符合要求',
        retryable: false,
      );
      await expectLater(
        repo.importEncryptionKey(key: secret),
        throwsA(
          isA<CoreException>()
              .having((CoreException e) => e.code, 'code', 'invalid_argument')
              .having((CoreException e) => e.message, 'message', '密钥格式无效或长度不符合要求')
              .having((CoreException e) => e.retryable, 'retryable', false),
        ),
      );
    });

    test('export returns raw material/defends empty; delete and force-delete each call distinct FFI; BridgeError code/message/retryable preserved', () async {
      int exportCalls = 0;
      int deleteCalls = 0;
      int forceCalls = 0;
      Object? exportError;
      Object? deleteError;
      Object? forceError;
      String exportKey = 'ZXhwb3J0ZWQtc2VjcmV0LWtleQ==';
      final FfiBackupRepository repo = FfiBackupRepository(
        api: FfiBackupApi(
          exportEncryptionKey: () async {
            exportCalls++;
            final Object? error = exportError;
            if (error != null) throw error;
            return _material(exportKey);
          },
          deleteEncryptionKey: () async {
            deleteCalls++;
            final Object? error = deleteError;
            if (error != null) throw error;
          },
          forceDeleteEncryptionKey: () async {
            forceCalls++;
            final Object? error = forceError;
            if (error != null) throw error;
          },
        ),
      );
      final BackupKeyMaterial exported = await repo.exportEncryptionKey();
      expect(exported.key, exportKey);
      expect(exported.toString(), isNot(contains(exportKey)));
      expect(exported.toString(), contains('[REDACTED]'));
      expect(exportCalls, 1);

      exportKey = '   ';
      await expectLater(
        repo.exportEncryptionKey(),
        throwsA(
          isA<CoreException>()
              .having((CoreException e) => e.code, 'code', 'invalid_argument')
              .having((CoreException e) => e.message, 'message', '导出的加密密钥为空')
              .having((CoreException e) => e.retryable, 'retryable', false),
        ),
      );
      expect(exportCalls, 2);
      exportError = const rust.BridgeError(
        code: 'invalid_argument',
        message: '加密密钥未配置',
        retryable: false,
      );
      await expectLater(
        repo.exportEncryptionKey(),
        throwsA(
          isA<CoreException>()
              .having((CoreException e) => e.code, 'code', 'invalid_argument')
              .having((CoreException e) => e.message, 'message', '加密密钥未配置')
              .having((CoreException e) => e.retryable, 'retryable', false),
        ),
      );
      expect(exportCalls, 3);

      await repo.deleteEncryptionKey();
      expect(deleteCalls, 1);
      await repo.forceDeleteEncryptionKey();
      expect(forceCalls, 1);
      expect(deleteCalls, 1);

      deleteError = const rust.BridgeError(
        code: 'internal',
        message: '只读模式，无法修改密钥',
        retryable: true,
      );
      forceError = const rust.BridgeError(
        code: 'internal',
        message: '强制清除密钥失败',
        retryable: false,
      );
      await expectLater(
        repo.deleteEncryptionKey(),
        throwsA(
          isA<CoreException>()
              .having((CoreException e) => e.code, 'code', 'internal')
              .having((CoreException e) => e.message, 'message', '只读模式，无法修改密钥')
              .having((CoreException e) => e.retryable, 'retryable', true),
        ),
      );
      await expectLater(
        repo.forceDeleteEncryptionKey(),
        throwsA(
          isA<CoreException>()
              .having((CoreException e) => e.code, 'code', 'internal')
              .having((CoreException e) => e.message, 'message', '强制清除密钥失败')
              .having((CoreException e) => e.retryable, 'retryable', false),
        ),
      );
      expect(deleteCalls, 2);
      expect(forceCalls, 2);
    });
  });

  group('FakeBackupRepository key state machine', () {
    test(
      'default demo key exports; generate/null->AES, ChaCha exact->ChaCha; rotates old current to history, updates timestamps and calls; export returns generated key; toString redacted',
      () async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        expect(repo.encryptionHasKey, isTrue);
        expect(repo.encryptionEnabled, isTrue);
        expect(repo.encryptionAlgorithm, 'Aes256Gcm');
        expect(repo.currentKey, isNotNull);
        expect(repo.deprecatedKeys, isEmpty);
        final DateTime initialCreatedAt = repo.encryptionKeyCreatedAt!;
        final String demoKey = (await repo.encryptionStatus()).hasKey
            ? (await repo.exportEncryptionKey()).key
            : '';
        expect(demoKey, isNotEmpty);
        expect(repo.exportCalls, 1);
        expect(base64Decode(demoKey), isNotEmpty);

        const String fixedAes = 'Z2VuZXJhdGVkLWFlcy1rZXktZm9yLXRlc3Q=';
        repo.generateKeyOverride = fixedAes;
        final BackupKeyMaterial first = await repo.generateEncryptionKey();
        expect(first.key, fixedAes);
        expect(first.toString(), 'BackupKeyMaterial([REDACTED])');
        expect(first.toString(), isNot(contains(fixedAes)));
        expect(repo.generateCalls, <String?>[null]);
        expect(repo.currentKey, fixedAes);
        expect(repo.deprecatedKeys, <String>[demoKey]);
        expect(repo.historyKeyCount, 1);
        expect(repo.encryptionHasKey, isTrue);
        expect(repo.encryptionEnabled, isTrue);
        expect(repo.encryptionAlgorithm, 'Aes256Gcm');
        expect(repo.encryptionKeyCreatedAt, isNotNull);
        expect(
          repo.encryptionKeyCreatedAt!.isAfter(initialCreatedAt),
          isTrue,
        );
        final BackupEncryptionStatus aesStatus = await repo.encryptionStatus();
        expect(aesStatus.enabled, isTrue);
        expect(aesStatus.hasKey, isTrue);
        expect(aesStatus.algorithm, 'Aes256Gcm');
        expect(aesStatus.keyCreatedAt, repo.encryptionKeyCreatedAt);
        expect((await repo.exportEncryptionKey()).key, fixedAes);
        expect(repo.exportCalls, 2);

        repo.generateKeyOverride = null;
        final BackupKeyMaterial chacha = await repo.generateEncryptionKey(
          algorithm: 'ChaCha20-Poly1305',
        );
        expect(chacha.key, isNot(fixedAes));
        expect(chacha.key, isNotEmpty);
        expect(base64Decode(chacha.key), isNotEmpty);
        expect(utf8.decode(base64Decode(chacha.key)), contains('fake-backup-key'));
        expect(repo.generateCalls, <String?>[null, 'ChaCha20-Poly1305']);
        expect(repo.currentKey, chacha.key);
        expect(repo.deprecatedKeys, <String>[demoKey, fixedAes]);
        expect(repo.historyKeyCount, 2);
        final BackupEncryptionStatus chachaStatus =
            await repo.encryptionStatus();
        expect(chachaStatus.algorithm, 'ChaCha20Poly1305');
        expect(chachaStatus.enabled, isTrue);
        expect(chachaStatus.hasKey, isTrue);
        expect((await repo.exportEncryptionKey()).key, chacha.key);
        expect(repo.exportCalls, 3);
      },
    );

    test(
      'import trims key, records args, rotates old current to history & sets algorithm/enabled/createdAt; empty/blank rejected locally with zero recorded calls/state change',
      () async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        final String oldDemoKey = repo.currentKey!;
        final DateTime oldCreated = repo.encryptionKeyCreatedAt!;
        const String rawKey = '  aW1wb3J0ZWQta2V5LWZvci10ZXN0ICA= \n';
        const String importedKey = 'aW1wb3J0ZWQta2V5LWZvci10ZXN0ICA=';
        await repo.importEncryptionKey(
          key: rawKey,
          algorithm: 'ChaCha20-Poly1305',
        );
        expect(repo.importCalls, hasLength(1));
        expect(repo.importCalls.single.key, importedKey);
        expect(repo.importCalls.single.algorithm, 'ChaCha20-Poly1305');
        expect(repo.currentKey, importedKey);
        expect(repo.deprecatedKeys, <String>[oldDemoKey]);
        expect(repo.historyKeyCount, 1);
        expect(repo.encryptionHasKey, isTrue);
        expect(repo.encryptionEnabled, isTrue);
        expect(repo.encryptionAlgorithm, 'ChaCha20Poly1305');
        expect(repo.encryptionKeyCreatedAt!.isAfter(oldCreated), isTrue);
        expect((await repo.exportEncryptionKey()).key, importedKey);
        final BackupEncryptionStatus status1 = await repo.encryptionStatus();
        expect(status1.algorithm, 'ChaCha20Poly1305');
        expect(status1.enabled, isTrue);
        expect(status1.hasKey, isTrue);

        final String previousKey = repo.currentKey!;
        await repo.importEncryptionKey(
          key: 'aes-imported-key',
          algorithm: 'AES-256-GCM',
        );
        expect(repo.importCalls, hasLength(2));
        expect(repo.importCalls.last.key, 'aes-imported-key');
        expect(repo.importCalls.last.algorithm, 'AES-256-GCM');
        expect(repo.currentKey, 'aes-imported-key');
        expect(repo.deprecatedKeys, <String>[oldDemoKey, previousKey]);
        expect(repo.encryptionAlgorithm, 'Aes256Gcm');
        expect((await repo.encryptionStatus()).algorithm, 'Aes256Gcm');

        final String beforeEmpty = repo.currentKey!;
        final int callsBeforeEmpty = repo.importCalls.length;
        final List<String> historyBefore = List<String>.of(repo.deprecatedKeys);
        for (final String empty in <String>['', '   ', '\n\t']) {
          await expectLater(
            repo.importEncryptionKey(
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
        expect(repo.importCalls.length, callsBeforeEmpty);
        expect(repo.currentKey, beforeEmpty);
        expect(repo.deprecatedKeys, historyBefore);
        expect(repo.encryptionHasKey, isTrue);
        expect(repo.encryptionEnabled, isTrue);
      },
    );

    test(
      'delete deprecates current (history preserved, encryption disabled, export fails until new key); generate/import after deprecate keeps history; force clears current+history; defaults/overrides behave',
      () async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        final String firstKey = repo.currentKey!;
        await repo.deleteEncryptionKey();
        expect(repo.deleteCalls, 1);
        expect(repo.currentKey, isNull);
        expect(repo.deprecatedKeys, <String>[firstKey]);
        expect(repo.historyKeyCount, 1);
        expect(repo.encryptionHasKey, isFalse);
        expect(repo.encryptionEnabled, isFalse);
        expect(repo.encryptionKeyCreatedAt, isNull);
        final BackupEncryptionStatus deprecated = await repo.encryptionStatus();
        expect(deprecated.enabled, isFalse);
        expect(deprecated.hasKey, isFalse);
        expect(deprecated.keyCreatedAt, isNull);
        await expectLater(
          repo.exportEncryptionKey(),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'invalid_argument')
                .having((CoreException e) => e.message, 'message', '加密密钥未配置')
                .having((CoreException e) => e.retryable, 'retryable', false),
          ),
        );
        // Delete when already absent succeeds and does not alter history.
        await repo.deleteEncryptionKey();
        expect(repo.deleteCalls, 2);
        expect(repo.deprecatedKeys, <String>[firstKey]);

        // Generate after deprecate keeps history and does not archive null.
        repo.generateKeyOverride = 'bmV3LWtleS1hZnRlci1kZXByZWNhdGU=';
        final BackupKeyMaterial next = await repo.generateEncryptionKey();
        expect(next.key, 'bmV3LWtleS1hZnRlci1kZXByZWNhdGU=');
        expect(repo.currentKey, next.key);
        expect(repo.deprecatedKeys, <String>[firstKey]);
        expect(repo.encryptionHasKey, isTrue);
        expect(repo.encryptionEnabled, isTrue);
        expect(repo.exportKeyOverride, isNull);

        // Force delete clears all history/current/enabled.
        await repo.forceDeleteEncryptionKey();
        expect(repo.forceDeleteCalls, 1);
        expect(repo.currentKey, isNull);
        expect(repo.deprecatedKeys, isEmpty);
        expect(repo.historyKeyCount, 0);
        expect(repo.encryptionHasKey, isFalse);
        expect(repo.encryptionEnabled, isFalse);
        expect(repo.encryptionKeyCreatedAt, isNull);
        await expectLater(
          repo.exportEncryptionKey(),
          throwsA(isA<CoreException>()),
        );
        // Repeated force delete is safe.
        await repo.forceDeleteEncryptionKey();
        expect(repo.forceDeleteCalls, 2);

        // Explicit export override can supply material even without hasKey;
        // clearing it returns to the default invalid_argument error.
        repo.exportKeyOverride = 'ZXhwb3J0LW92ZXJyaWRl';
        final BackupKeyMaterial exported = await repo.exportEncryptionKey();
        expect(exported.key, 'ZXhwb3J0LW92ZXJyaWRl');
        repo.exportKeyOverride = null;
        await expectLater(
          repo.exportEncryptionKey(),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '加密密钥未配置',
            ),
          ),
        );
      },
    );

    test(
      'scripted errors for every key operation leave state and history unchanged; specific and shared gates hold calls after recording; no optimistic mutation before gate release',
      () async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        final String originalKey = repo.currentKey!;
        final DateTime originalCreated = repo.encryptionKeyCreatedAt!;
        final BackupEncryptionStatus originalStatus =
            await repo.encryptionStatus();

        Future<void> expectUnchanged() async {
          expect(repo.currentKey, originalKey);
          expect(repo.encryptionHasKey, originalStatus.hasKey);
          expect(repo.encryptionEnabled, originalStatus.enabled);
          expect(repo.encryptionAlgorithm, originalStatus.algorithm);
          expect(repo.encryptionKeyCreatedAt, originalCreated);
          expect(repo.deprecatedKeys, isEmpty);
        }

        const CoreException generateFailure = CoreException(
          code: 'internal',
          message: '生成密钥失败：只读模式',
          retryable: false,
        );
        repo.generateError = generateFailure;
        await expectLater(
          repo.generateEncryptionKey(),
          throwsA(same(generateFailure)),
        );
        expect(repo.generateCalls, <String?>[null]);
        await expectUnchanged();
        repo.generateError = null;

        const CoreException importFailure = CoreException(
          code: 'invalid_argument',
          message: '密钥格式无效',
          retryable: false,
        );
        repo.importError = importFailure;
        await expectLater(
          repo.importEncryptionKey(key: 'aW52YWxpZA=='),
          throwsA(same(importFailure)),
        );
        expect(repo.importCalls, hasLength(1));
        await expectUnchanged();
        repo.importError = null;

        const CoreException exportFailure = CoreException(
          code: 'internal',
          message: '导出密钥失败',
          retryable: true,
        );
        repo.exportError = exportFailure;
        await expectLater(
          repo.exportEncryptionKey(),
          throwsA(same(exportFailure)),
        );
        expect(repo.exportCalls, 1);
        await expectUnchanged();
        repo.exportError = null;

        const CoreException deleteFailure = CoreException(
          code: 'internal',
          message: '废弃密钥失败',
          retryable: false,
        );
        repo.deleteError = deleteFailure;
        await expectLater(
          repo.deleteEncryptionKey(),
          throwsA(same(deleteFailure)),
        );
        expect(repo.deleteCalls, 1);
        await expectUnchanged();
        repo.deleteError = null;

        // Establish some history to prove failed force delete preserves it.
        await repo.generateEncryptionKey();
        final String afterRotateKey = repo.currentKey!;
        final List<String> historyAfterRotate = List<String>.of(
          repo.deprecatedKeys,
        );
        expect(historyAfterRotate, hasLength(1));
        const CoreException forceFailure = CoreException(
          code: 'internal',
          message: '强制清除密钥失败',
          retryable: false,
        );
        repo.forceDeleteError = forceFailure;
        await expectLater(
          repo.forceDeleteEncryptionKey(),
          throwsA(same(forceFailure)),
        );
        expect(repo.forceDeleteCalls, 1);
        expect(repo.currentKey, afterRotateKey);
        expect(repo.deprecatedKeys, historyAfterRotate);
        expect(repo.encryptionHasKey, isTrue);
        expect(repo.encryptionEnabled, isTrue);
        repo.forceDeleteError = null;

        // Specific gate: call is recorded before waiting; state mutates only
        // after gate completion; a shared gate also covers operations without
        // a specific gate override.
        final Completer<void> specificGate = Completer<void>();
        repo.generateGate = specificGate;
        final int generateCount = repo.generateCalls.length;
        final Future<BackupKeyMaterial> pendingGenerate = repo
            .generateEncryptionKey(algorithm: 'ChaCha20-Poly1305');
        await Future<void>.delayed(Duration.zero);
        expect(repo.generateCalls.length, generateCount + 1);
        expect(repo.generateCalls.last, 'ChaCha20-Poly1305');
        expect(repo.currentKey, afterRotateKey);
        expect(repo.encryptionAlgorithm, originalStatus.algorithm);
        specificGate.complete();
        final BackupKeyMaterial generated = await pendingGenerate;
        expect(repo.currentKey, generated.key);
        expect(repo.encryptionAlgorithm, 'ChaCha20Poly1305');
        repo.generateGate = null;

        final Completer<void> sharedGate = Completer<void>();
        repo.keyOperationGate = sharedGate;
        final int forceBefore = repo.forceDeleteCalls;
        final Future<void> pendingForce = repo.forceDeleteEncryptionKey();
        await Future<void>.delayed(Duration.zero);
        expect(repo.forceDeleteCalls, forceBefore + 1);
        expect(repo.encryptionHasKey, isTrue);
        expect(repo.currentKey, generated.key);
        sharedGate.complete();
        await pendingForce;
        expect(repo.encryptionHasKey, isFalse);
        expect(repo.deprecatedKeys, isEmpty);
        expect(repo.currentKey, isNull);
        repo.keyOperationGate = null;
      },
    );
  });
}
