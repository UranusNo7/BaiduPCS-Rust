import 'dart:async';

import 'package:baidupcs_app/core/storage/android_storage.dart';
import 'package:baidupcs_app/core/storage/android_storage_controller.dart';
import 'package:baidupcs_app/data/ffi/ffi_settings_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<AndroidStorageException> _expectStorageError(
  Future<void> Function() call,
) async {
  try {
    await call();
  } on AndroidStorageException catch (error) {
    return error;
  }
  fail('Expected AndroidStorageException');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const MethodChannel channel = MethodChannel(androidStorageChannelName);
  final List<MethodCall> calls = <MethodCall>[];
  Future<Object?> Function(MethodCall call)? handler;

  setUp(() {
    calls.clear();
    handler = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          calls.add(call);
          final Future<Object?> Function(MethodCall)? current = handler;
          if (current == null) return null;
          return current(call);
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('MethodChannelAndroidStoragePlatform', () {
    test(
      'invokes the documented methods/arguments and maps results including cancel',
      () async {
        const MethodChannelAndroidStoragePlatform platform =
            MethodChannelAndroidStoragePlatform();
        handler = (MethodCall call) async {
          switch (call.method) {
            case 'getPublicDownloadDir':
              return '/storage/emulated/0/Download/BaiduPCS';
            case 'hasStoragePermission':
              return true;
            case 'requestStoragePermission':
              return false;
            case 'ensureDirectory':
              return (call.arguments as Map<Object?, Object?>)['path'] ==
                  '/storage/emulated/0/Download/BaiduPCS';
            case 'pickDirectory':
              return '/storage/emulated/0/Download/Picked';
          }
          return null;
        };
        expect(
          await platform.getPublicDownloadDir(),
          '/storage/emulated/0/Download/BaiduPCS',
        );
        expect(await platform.hasStoragePermission(), isTrue);
        expect(await platform.requestStoragePermission(), isFalse);
        expect(
          await platform.ensureDirectory('/storage/emulated/0/Download/BaiduPCS'),
          isTrue,
        );
        expect(
          await platform.ensureDirectory('/data/user/0/private'),
          isFalse,
        );
        expect(
          await platform.pickDirectory(),
          '/storage/emulated/0/Download/Picked',
        );
        expect(calls.map((MethodCall c) => c.method).toList(), <String>[
          'getPublicDownloadDir',
          'hasStoragePermission',
          'requestStoragePermission',
          'ensureDirectory',
          'ensureDirectory',
          'pickDirectory',
        ]);
        expect(calls[3].arguments, <String, Object>{
          'path': '/storage/emulated/0/Download/BaiduPCS',
        });
        expect(calls[4].arguments, <String, Object>{
          'path': '/data/user/0/private',
        });

        handler = (MethodCall call) async => null;
        expect(await platform.pickDirectory(), isNull);
      },
    );

    test(
      'PlatformException becomes readable AndroidStorageException without leaking raw details as message',
      () async {
        const MethodChannelAndroidStoragePlatform platform =
            MethodChannelAndroidStoragePlatform();
        handler = (MethodCall call) async {
          throw PlatformException(
            code: 'unsupported_provider',
            message: 'raw provider stack: com.google.android.documentsui.DocumentInfo',
            details: 'diagnostic=1',
          );
        };
        final AndroidStorageException unsupported = await _expectStorageError(
          platform.pickDirectory,
        );
        expect(unsupported.code, 'unsupported_provider');
        expect(unsupported.message, '请选择手机内部存储中的文件夹');
        expect(unsupported.message, isNot(contains('DocumentInfo')));
        expect(unsupported.details, 'diagnostic=1');

        handler = (MethodCall call) async {
          throw PlatformException(code: 'storage_busy', message: 'busy');
        };
        final AndroidStorageException busy = await _expectStorageError(
          platform.requestStoragePermission,
        );
        expect(busy.code, 'storage_busy');
        expect(busy.message, '上一个系统授权或文件夹选择操作尚未完成，请稍候重试');

        handler = (MethodCall call) async {
          throw PlatformException(
            code: 'some_oem_code',
            message: '请重新尝试打开系统文件夹选择器',
          );
        };
        final AndroidStorageException unknown = await _expectStorageError(
          platform.pickDirectory,
        );
        expect(unknown.code, 'some_oem_code');
        expect(unknown.message, '请重新尝试打开系统文件夹选择器');

        handler = (MethodCall call) async {
          throw PlatformException(
            code: 'some_oem_code',
            message: 'java.lang.IllegalStateException\n\tat foo.Bar',
          );
        };
        final AndroidStorageException hidden = await _expectStorageError(
          platform.pickDirectory,
        );
        expect(hidden.message, '系统文件夹操作失败，请稍后重试');
        expect(hidden.message, isNot(contains('IllegalStateException')));
      },
    );

    test(
      'missing plugin maps to channel_unavailable; null/wrong-type responses map to readable errors',
      () async {
        final MethodChannelAndroidStoragePlatform noHandler =
            MethodChannelAndroidStoragePlatform(
              channel: const MethodChannel('test/no_android_storage_handler'),
            );
        final AndroidStorageException missing = await _expectStorageError(
          noHandler.getPublicDownloadDir,
        );
        expect(missing.code, 'channel_unavailable');
        expect(missing.message, contains('当前设备不支持系统文件夹选择'));

        const MethodChannelAndroidStoragePlatform platform =
            MethodChannelAndroidStoragePlatform();
        handler = (MethodCall call) async => null;
        final AndroidStorageException noDir = await _expectStorageError(
          platform.getPublicDownloadDir,
        );
        expect(noDir.code, 'invalid_path');

        final AndroidStorageException noBool = await _expectStorageError(
          () async {
            await platform.ensureDirectory('/storage/emulated/0/Download/X');
          },
        );
        expect(noBool.code, 'invalid_response');

        handler = (MethodCall call) async => 'not-a-bool';
        final AndroidStorageException wrongType = await _expectStorageError(
          platform.hasStoragePermission,
        );
        expect(wrongType.code, 'invalid_response');

        handler = (MethodCall call) async => '   ';
        final AndroidStorageException emptyPath = await _expectStorageError(
          platform.pickDirectory,
        );
        expect(emptyPath.code, 'invalid_response');
      },
    );
  });

  group('FakeAndroidStoragePlatform', () {
    test(
      'defaults, recording, mutable permission/writability and pickedPaths queue',
      () async {
        final FakeAndroidStoragePlatform fake = FakeAndroidStoragePlatform(
          pickedPaths: <String?>[
            '  /storage/emulated/0/Download/Chosen  ',
            null,
          ],
        );
        expect(fake.publicDir, defaultAndroidPublicDownloadDir);
        expect(fake.publicDir, '/storage/emulated/0/Download/BaiduPCS');
        expect(fake.permitted, isFalse);
        expect(fake.writable, isTrue);
        expect(fake.requestResult, isTrue);
        expect(fake.latency, Duration.zero);

        expect(await fake.getPublicDownloadDir(), fake.publicDir);
        expect(await fake.hasStoragePermission(), isFalse);
        expect(await fake.requestStoragePermission(), isTrue);
        expect(fake.permitted, isTrue);
        expect(await fake.hasStoragePermission(), isTrue);
        expect(await fake.ensureDirectory('/storage/emulated/0/Download/A'), isTrue);
        fake.writable = false;
        expect(await fake.ensureDirectory('/storage/emulated/0/Download/B'), isFalse);
        expect(
          await fake.pickDirectory(),
          '  /storage/emulated/0/Download/Chosen  ',
        );
        expect(await fake.pickDirectory(), isNull);
        expect(await fake.pickDirectory(), isNull);
        expect(fake.getPublicDirCalls, 1);
        expect(fake.hasPermissionCalls, 2);
        expect(fake.requestPermissionCalls, 1);
        expect(fake.ensureDirectoryCalls, 2);
        expect(fake.pickDirectoryCalls, 3);
        expect(fake.ensuredPaths, <String>[
          '/storage/emulated/0/Download/A',
          '/storage/emulated/0/Download/B',
        ]);
        expect(fake.returnedPickedPaths, <String?>[
          '  /storage/emulated/0/Download/Chosen  ',
          null,
          null,
        ]);
        expect(fake.callLog, <String>[
          'getPublicDownloadDir',
          'hasStoragePermission',
          'requestStoragePermission',
          'hasStoragePermission',
          'ensureDirectory',
          'ensureDirectory',
          'pickDirectory',
          'pickDirectory',
          'pickDirectory',
        ]);
      },
    );

    test('gates hold calls after recording; scripted errors propagate', () async {
      final FakeAndroidStoragePlatform fake = FakeAndroidStoragePlatform();
      final Completer<void> requestGate = Completer<void>();
      fake.requestGate = requestGate;
      bool requestFinished = false;
      final Future<bool> pending = fake.requestStoragePermission().then((
        bool value,
      ) {
        requestFinished = true;
        return value;
      });
      await Future<void>.delayed(Duration.zero);
      expect(fake.requestPermissionCalls, 1);
      expect(requestFinished, isFalse);
      requestGate.complete();
      expect(await pending, isTrue);
      expect(fake.permitted, isTrue);

      final CoreException getError = const CoreException(
        code: 'io_error',
        message: '读取目录失败',
      );
      fake.getPublicDirError = getError;
      await expectLater(fake.getPublicDownloadDir(), throwsA(same(getError)));
      fake.getPublicDirError = null;

      final CoreException ensureError = const CoreException(
        code: 'directory_unwritable',
        message: '目录不可写',
      );
      fake.ensureError = ensureError;
      await expectLater(
        fake.ensureDirectory('/storage/emulated/0/Download/BaiduPCS'),
        throwsA(same(ensureError)),
      );
      expect(fake.ensuredPaths.single, '/storage/emulated/0/Download/BaiduPCS');

      final Completer<void> pickGate = Completer<void>();
      fake.pickGate = pickGate;
      fake.pickedPaths.add('/storage/emulated/0/Download/Gated');
      final Future<String?> pickFuture = fake.pickDirectory();
      await Future<void>.delayed(Duration.zero);
      expect(fake.pickDirectoryCalls, 1);
      pickGate.complete();
      expect(await pickFuture, '/storage/emulated/0/Download/Gated');
      fake.pickGate = null;
      fake.pickError = const AndroidStorageException(
        'unsupported_provider',
        '请选择手机内部存储中的文件夹',
      );
      await expectLater(fake.pickDirectory(), throwsA(isA<AndroidStorageException>()));
    });
  });

  group('pickAndroidDownloadDirectory', () {
    test(
      'permission refused throws readable permission error and never opens picker/ensure',
      () async {
        final FakeAndroidStoragePlatform fake = FakeAndroidStoragePlatform(
          permitted: false,
          requestResult: false,
          pickedPaths: <String?>['/storage/emulated/0/Download/Chosen'],
        );
        final AndroidStorageException error = await _expectStorageError(
          () async {
            await pickAndroidDownloadDirectory(fake);
          },
        );
        expect(error.code, 'permission_denied');
        expect(error.message, contains('所有文件访问权限'));
        expect(error.message, contains('选择公共文件夹'));
        expect(fake.callLog, <String>[
          'hasStoragePermission',
          'requestStoragePermission',
        ]);
        expect(fake.pickDirectoryCalls, 0);
        expect(fake.ensureDirectoryCalls, 0);
        expect(fake.permitted, isFalse);
      },
    );

    test(
      'already permitted: pick then ensure, return trimmed path, no request/save',
      () async {
        final FakeAndroidStoragePlatform fake = FakeAndroidStoragePlatform(
          permitted: true,
          pickedPaths: <String?>['/storage/emulated/0/Download/Chosen'],
        );
        final String? path = await pickAndroidDownloadDirectory(fake);
        expect(path, '/storage/emulated/0/Download/Chosen');
        expect(fake.callLog, <String>[
          'hasStoragePermission',
          'pickDirectory',
          'ensureDirectory',
        ]);
        expect(fake.requestPermissionCalls, 0);
        expect(fake.ensuredPaths, <String>['/storage/emulated/0/Download/Chosen']);
      },
    );

    test(
      'unauthorized then granted: request permission before picker/ensure',
      () async {
        final FakeAndroidStoragePlatform fake = FakeAndroidStoragePlatform(
          permitted: false,
          requestResult: true,
          pickedPaths: <String?>[' /storage/emulated/0/Download/Fresh '],
        );
        final String? path = await pickAndroidDownloadDirectory(fake);
        expect(path, '/storage/emulated/0/Download/Fresh');
        expect(fake.callLog, <String>[
          'hasStoragePermission',
          'requestStoragePermission',
          'pickDirectory',
          'ensureDirectory',
        ]);
        expect(fake.permitted, isTrue);
        expect(fake.ensuredPaths, <String>['/storage/emulated/0/Download/Fresh']);
      },
    );

    test(
      'cancel or whitespace selection returns null, keeps form untouched and does not ensure',
      () async {
        final FakeAndroidStoragePlatform fake = FakeAndroidStoragePlatform(
          permitted: true,
          pickedPaths: <String?>[null, '   '],
        );
        expect(await pickAndroidDownloadDirectory(fake), isNull);
        expect(await pickAndroidDownloadDirectory(fake), isNull);
        expect(fake.pickDirectoryCalls, 2);
        expect(fake.ensureDirectoryCalls, 0);
        expect(fake.ensuredPaths, isEmpty);
      },
    );

    test(
      'ensure false throws specific unwritable error; thrown pick/ensure errors keep readable code/message',
      () async {
        final FakeAndroidStoragePlatform unwritable = FakeAndroidStoragePlatform(
          permitted: true,
          writable: false,
          pickedPaths: <String?>['/storage/emulated/0/Download/Locked'],
        );
        final AndroidStorageException unwritableError = await _expectStorageError(
          () async {
            await pickAndroidDownloadDirectory(unwritable);
          },
        );
        expect(unwritableError.code, 'directory_unwritable');
        expect(unwritableError.message, contains('所选文件夹不可写'));
        expect(unwritableError.message, contains('所有文件访问权限'));
        expect(unwritable.ensuredPaths, <String>['/storage/emulated/0/Download/Locked']);

        final FakeAndroidStoragePlatform unsupported = FakeAndroidStoragePlatform(
          permitted: true,
          pickError: const AndroidStorageException(
            'unsupported_provider',
            '请选择手机内部存储中的文件夹',
          ),
        );
        final AndroidStorageException unsupportedError =
            await _expectStorageError(() async {
              await pickAndroidDownloadDirectory(unsupported);
            });
        expect(unsupportedError.code, 'unsupported_provider');
        expect(unsupportedError.message, '请选择手机内部存储中的文件夹');
        expect(unsupported.ensureDirectoryCalls, 0);

        final FakeAndroidStoragePlatform ensureThrows = FakeAndroidStoragePlatform(
          permitted: true,
          pickedPaths: <String?>['/storage/emulated/0/Other'],
          ensureError: const AndroidStorageException(
            'invalid_path',
            '所选路径不在手机公共存储中，请选择手机内部存储中的文件夹',
          ),
        );
        final AndroidStorageException invalid =
            await _expectStorageError(() async {
              await pickAndroidDownloadDirectory(ensureThrows);
            });
        expect(invalid.code, 'invalid_path');
        expect(invalid.message, contains('公共存储'));

        final FakeAndroidStoragePlatform genericError = FakeAndroidStoragePlatform(
          permitted: false,
          requestError: StateError('raw channel explosion'),
        );
        final AndroidStorageException generic =
            await _expectStorageError(() async {
              await pickAndroidDownloadDirectory(genericError);
            });
        expect(generic.code, 'storage_error');
        expect(generic.message, contains('请求存储权限失败'));
        expect(generic.message, isNot(contains('raw channel explosion')));
      },
    );
  });

  group('FfiAndroidStorageConfigApi', () {
    test('reads raw config and accepts a valid update', () async {
      final List<String> updated = <String>[];
      final FfiAndroidStorageConfigApi api = FfiAndroidStorageConfigApi(
        api: FfiSettingsApi(
          getConfigJson: () async => '{"download":{"download_dir":"/x"}}',
          updateConfigJson: ({required String configJson}) async {
            updated.add(configJson);
            return const rust.ConfigUpdateResultDto(
              message: '配置保存成功',
              valid: true,
              exists: true,
              isWritable: true,
              isDirectory: true,
              isMount: false,
              validationMessage: '',
            );
          },
          resetConfigToRecommended: () async => '',
        ),
      );
      expect(
        await api.getConfigJson(),
        '{"download":{"download_dir":"/x"}}',
      );
      await api.updateConfigJson('{"download":{"download_dir":"/y"}}');
      expect(updated, <String>['{"download":{"download_dir":"/y"}}']);
    });

    test('invalid result is a retryable error; BridgeError keeps code/message/retryable/details', () async {
      final FfiAndroidStorageConfigApi invalid = FfiAndroidStorageConfigApi(
        api: FfiSettingsApi(
          getConfigJson: () async => '{}',
          updateConfigJson: ({required String configJson}) async =>
              const rust.ConfigUpdateResultDto(
                message: '保存失败',
                valid: false,
                exists: true,
                isWritable: false,
                isDirectory: true,
                isMount: false,
                validationMessage: '下载目录不可写',
                details: 'validation=readonly',
              ),
          resetConfigToRecommended: () async => '',
        ),
      );
      try {
        await invalid.updateConfigJson('{}');
        fail('expected CoreException');
      } on CoreException catch (error) {
        expect(error.code, 'config_invalid');
        expect(error.message, '下载目录不可写');
        expect(error.retryable, isTrue);
        expect(error.details, 'validation=readonly');
      }

      final FfiAndroidStorageConfigApi bridgeError = FfiAndroidStorageConfigApi(
        api: FfiSettingsApi(
          getConfigJson: () async => '{}',
          updateConfigJson: ({required String configJson}) async {
            throw const rust.BridgeError(
              code: 'readonly',
              message: '配置为只读，无法保存',
              retryable: false,
              details: 'status_code=403',
            );
          },
          resetConfigToRecommended: () async => '',
        ),
      );
      try {
        await bridgeError.updateConfigJson('{}');
        fail('expected CoreException');
      } on CoreException catch (error) {
        expect(error.code, 'readonly');
        expect(error.message, '配置为只读，无法保存');
        expect(error.retryable, isFalse);
        expect(error.details, 'status_code=403');
      }
    });
  });
}
