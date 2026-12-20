import 'dart:async';
import 'dart:convert';

import 'package:baidupcs_app/core/storage/android_storage.dart';
import 'package:baidupcs_app/core/storage/android_storage_controller.dart';
import 'package:baidupcs_app/data/fake_settings_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/data/repositories.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

const String _home = '/data/user/0/com.baidupcs.baidupcs_app/files/core';
const String _publicDir = '/storage/emulated/0/Download/BaiduPCS';

Map<String, dynamic> _rawWithDir(
  String? dir, {
  bool removeDownload = false,
  bool removeDirKey = false,
}) {
  final Map<String, dynamic> raw =
      jsonDecode(jsonEncode(defaultSettingsRawConfig()))
          as Map<String, dynamic>;
  if (removeDownload) {
    raw.remove('download');
    return raw;
  }
  final Map<String, dynamic> download = Map<String, dynamic>.from(
    raw['download'] as Map,
  );
  if (removeDirKey) {
    download.remove('download_dir');
  } else {
    download['download_dir'] = dir;
  }
  raw['download'] = download;
  return raw;
}

class _FakeConfigApi implements AndroidStorageConfigApi {
  _FakeConfigApi(String initialRaw) : rawJson = initialRaw;

  String rawJson;
  Object? getError;
  Object? updateError;
  Completer<void>? getGate;
  Completer<void>? updateGate;
  int getCalls = 0;
  int updateCalls = 0;
  final List<String> updatedJsons = <String>[];

  Future<void> _wait() async {}

  @override
  Future<String> getConfigJson() async {
    getCalls++;
    await _wait();
    final Completer<void>? gate = getGate;
    if (gate != null) await gate.future;
    final Object? error = getError;
    if (error != null) throw error;
    return rawJson;
  }

  @override
  Future<void> updateConfigJson(String configJson) async {
    updateCalls++;
    updatedJsons.add(configJson);
    await _wait();
    final Completer<void>? gate = updateGate;
    if (gate != null) await gate.future;
    final Object? error = updateError;
    if (error != null) throw error;
    rawJson = configJson;
  }
}

class _Harness {
  _Harness({
    required this.container,
    required this.platform,
    required this.config,
  });

  final ProviderContainer container;
  final FakeAndroidStoragePlatform platform;
  final _FakeConfigApi config;

  AndroidStorageController get controller =>
      container.read(androidStorageControllerProvider.notifier);
  AndroidStorageState get state =>
      container.read(androidStorageControllerProvider);
}

_Harness _create({
  bool enabled = true,
  bool injectConfig = true,
  bool injectSettings = true,
  bool permitted = false,
  bool writable = true,
  bool requestResult = true,
  FakeAndroidStoragePlatform? platform,
  String? rawJson,
  String? home = _home,
  Object? configGetError,
  Object? configUpdateError,
  Object? requestError,
}) {
  final FakeAndroidStoragePlatform platformFake =
      platform ??
      FakeAndroidStoragePlatform(
        permitted: permitted,
        writable: writable,
        requestResult: requestResult,
      );
  final _FakeConfigApi configFake = _FakeConfigApi(
    rawJson ?? jsonEncode(_rawWithDir('$_home/downloads')),
  );
  configFake.getError = configGetError;
  configFake.updateError = configUpdateError;
  if (requestError != null) platformFake.requestError = requestError;
  final FakeSettingsRepository settings = FakeSettingsRepository();
  final ProviderContainer container = ProviderContainer(
    overrides: <Override>[
      androidStorageEnabledProvider.overrideWithValue(enabled),
      androidStoragePlatformProvider.overrideWithValue(platformFake),
      if (injectConfig)
        androidStorageConfigApiProvider.overrideWithValue(configFake),
      if (injectSettings) settingsRepositoryProvider.overrideWithValue(settings),
      coreHomeDirectoryProvider.overrideWithValue(home),
    ],
  );
  addTearDown(container.dispose);
  return _Harness(
    container: container,
    platform: platformFake,
    config: configFake,
  );
}

Future<AndroidStorageState> _init(_Harness h) =>
    h.controller.initialize();

void main() {
  group('AndroidDownloadDirectoryMigrator', () {
    test(
      'migrates home/downloads to public dir while preserving every other raw field/nested unknown',
      () async {
        final Map<String, dynamic> original = _rawWithDir('$_home/downloads');
        original['unknown_top_level'] = <String, Object?>{
          'nested': <String, Object?>{'flag': true, 'number': 42.5},
          'list': <Object?>[1, 'two', null, <String, Object?>{'deep': '值'}],
        };
        final Map<String, dynamic> expected =
            jsonDecode(jsonEncode(original)) as Map<String, dynamic>;
        (expected['download'] as Map<String, dynamic>)['download_dir'] =
            _publicDir;
        final _FakeConfigApi api = _FakeConfigApi(jsonEncode(original));
        final AndroidDownloadDirectoryMigrator migrator =
            AndroidDownloadDirectoryMigrator(
              configApi: api,
              homeDirectory: _home,
            );
        final AndroidDownloadDirMigrationResult result = await migrator.migrate(
          publicDirectory: _publicDir,
        );
        expect(result.outcome, AndroidDownloadDirMigrationOutcome.migrated);
        expect(result.migrated, isTrue);
        expect(result.currentDirectory, '$_home/downloads');
        expect(api.getCalls, 1);
        expect(api.updateCalls, 1);
        final Map<String, dynamic> sent =
            jsonDecode(api.updatedJsons.single) as Map<String, dynamic>;
        expect(sent, equals(expected));
        expect(sent['unknown_top_level'], equals(original['unknown_top_level']));
        final Map<String, Object?> download =
            sent['download'] as Map<String, Object?>;
        expect(download['download_dir'], _publicDir);
        // Non-target keys in download (and other top-level sections) survive.
        final Map<String, dynamic> originalDownload =
            original['download'] as Map<String, dynamic>;
        for (final MapEntry<String, dynamic> entry in originalDownload.entries) {
          if (entry.key == 'download_dir') continue;
          expect(download[entry.key], equals(entry.value), reason: entry.key);
        }
        for (final String key in original.keys) {
          if (key == 'download' || key == 'unknown_top_level') continue;
          expect(sent[key], equals(original[key]), reason: key);
        }
        expect(
          original['unknown_top_level'],
          isA<Map<String, dynamic>>(),
          reason: 'caller/source map is untouched by deep-copy migration',
        );
        expect(
          (original['download'] as Map)['download_dir'],
          '$_home/downloads',
        );

        // Second run is idempotent: target already public -> no second write.
        final AndroidDownloadDirMigrationResult again = await migrator.migrate(
          publicDirectory: _publicDir,
        );
        expect(again.outcome, AndroidDownloadDirMigrationOutcome.alreadyPublic);
        expect(again.migrated, isFalse);
        expect(api.getCalls, 2);
        expect(api.updateCalls, 1);
      },
    );

    test(
      'migrates empty/missing download dir, missing download object, other home paths, and /data/user|/data/data private paths',
      () async {
        Future<void> expectMigrated(Map<String, dynamic> raw, {String? home = _home}) async {
          final _FakeConfigApi api = _FakeConfigApi(jsonEncode(raw));
          final AndroidDownloadDirMigrationResult result =
              await AndroidDownloadDirectoryMigrator(
                configApi: api,
                homeDirectory: home,
              ).migrate(publicDirectory: _publicDir);
          expect(result.outcome, AndroidDownloadDirMigrationOutcome.migrated);
          expect(api.updateCalls, 1);
          final Map<String, dynamic> sent =
              jsonDecode(api.updatedJsons.single) as Map<String, dynamic>;
          expect(
            ((sent['download'] as Map)['download_dir']),
            _publicDir,
          );
          if (raw.containsKey('download') &&
              raw['download'] is Map &&
              (raw['download'] as Map).containsKey('download_dir')) {
            expect(
              ((raw['download'] as Map)['download_dir']),
              isNot(_publicDir),
              reason: 'source raw map remains untouched',
            );
          }
        }

        await expectMigrated(_rawWithDir(''));
        await expectMigrated(_rawWithDir(null, removeDirKey: true));
        await expectMigrated(_rawWithDir(null, removeDownload: true));
        final Map<String, dynamic> nullDownload = _rawWithDir(null);
        nullDownload['download'] = null;
        await expectMigrated(nullDownload);
        await expectMigrated(_rawWithDir('$_home/downloads'));
        await expectMigrated(_rawWithDir(_home));
        await expectMigrated(_rawWithDir('$_home/another/internal/path'));
        await expectMigrated(
          _rawWithDir('/data/user/0/com.baidupcs.baidupcs_app/files/old'),
          home: null,
        );
        await expectMigrated(
          _rawWithDir('/data/data/com.baidupcs.baidupcs_app/app_flutter/downloads'),
          home: null,
        );
        await expectMigrated(_rawWithDir('   $_home/downloads   '));
      },
    );

    test(
      'already-public target and non-internal custom external paths are never rewritten',
      () async {
        for (final MapEntry<String, AndroidDownloadDirMigrationOutcome> entry
            in <String, AndroidDownloadDirMigrationOutcome>{
              _publicDir: AndroidDownloadDirMigrationOutcome.alreadyPublic,
              '$_publicDir/': AndroidDownloadDirMigrationOutcome.alreadyPublic,
              '/storage/emulated/0/MyDownloads':
                  AndroidDownloadDirMigrationOutcome.preservedCustom,
              '/storage/emulated/0/Download/Chosen Folder':
                  AndroidDownloadDirMigrationOutcome.preservedCustom,
              '/sdcard/MyDownloads':
                  AndroidDownloadDirMigrationOutcome.preservedCustom,
              '/storage/emulated/0/core_other/downloads':
                  AndroidDownloadDirMigrationOutcome.preservedCustom,
            }.entries) {
          final _FakeConfigApi api = _FakeConfigApi(
            jsonEncode(_rawWithDir(entry.key)),
          );
          final AndroidDownloadDirMigrationResult result =
              await AndroidDownloadDirectoryMigrator(
                configApi: api,
                homeDirectory: _home,
              ).migrate(publicDirectory: _publicDir);
          expect(result.outcome, entry.value, reason: entry.key);
          expect(result.migrated, isFalse);
          expect(api.getCalls, 1);
          expect(api.updateCalls, 0, reason: entry.key);
          expect(api.rawJson, contains(entry.key.trim()));
        }
      },
    );

    test(
      'invalid JSON/shape and read errors fail without update; update errors preserve Core text/code/details',
      () async {
        Future<AndroidStorageException> expectFailure(_FakeConfigApi api) async {
          try {
            await AndroidDownloadDirectoryMigrator(
              configApi: api,
              homeDirectory: _home,
            ).migrate(publicDirectory: _publicDir);
          } on AndroidStorageException catch (error) {
            return error;
          }
          fail('Expected AndroidStorageException');
        }

        final _FakeConfigApi invalidJson = _FakeConfigApi('{not json');
        final AndroidStorageException parseError = await expectFailure(
          invalidJson,
        );
        expect(parseError.code, 'config_read_failed');
        expect(parseError.message, contains('读取下载配置失败'));
        expect(invalidJson.updateCalls, 0);

        final _FakeConfigApi notObject = _FakeConfigApi('[]');
        expect((await expectFailure(notObject)).code, 'config_read_failed');
        expect(notObject.updateCalls, 0);

        final _FakeConfigApi badDownload = _FakeConfigApi('{"download":"oops"}');
        expect((await expectFailure(badDownload)).code, 'config_read_failed');
        expect(badDownload.updateCalls, 0);

        final _FakeConfigApi badDir = _FakeConfigApi(
          '{"download":{"download_dir":42}}',
        );
        expect((await expectFailure(badDir)).code, 'config_read_failed');
        expect(badDir.updateCalls, 0);

        final _FakeConfigApi readError = _FakeConfigApi('{}')
          ..getError = const CoreException(
            code: 'io_error',
            message: '读取配置文件失败',
            retryable: true,
            details: 'status_code=500',
          );
        final AndroidStorageException readFailure = await expectFailure(
          readError,
        );
        expect(readFailure.code, 'io_error');
        expect(readFailure.message, contains('读取下载配置失败'));
        expect(readFailure.message, contains('读取配置文件失败'));
        expect(readFailure.details, 'status_code=500');
        expect(readError.updateCalls, 0);

        final _FakeConfigApi updateError = _FakeConfigApi(
          jsonEncode(_rawWithDir('$_home/downloads')),
        )..updateError = const CoreException(
          code: 'readonly',
          message: '配置为只读，无法保存',
          retryable: false,
          details: 'status_code=403',
        );
        final String before = updateError.rawJson;
        final AndroidStorageException updateFailure = await expectFailure(
          updateError,
        );
        expect(updateFailure.code, 'readonly');
        expect(updateFailure.message, contains('写入下载目录配置失败'));
        expect(updateFailure.message, contains('配置为只读，无法保存'));
        expect(updateFailure.details, 'status_code=403');
        expect(updateError.updateCalls, 1);
        expect(updateError.rawJson, before);
      },
    );
  });

  group('AndroidStorageController', () {
    test('disabled when not enabled, without settings repo, or without injected config API', () async {
      final _Harness disabled = _create(enabled: false, permitted: true);
      expect((await _init(disabled)).status, AndroidStorageStatus.disabled);
      expect(disabled.platform.callLog, isEmpty);
      expect(disabled.config.getCalls, 0);

      final _Harness noSettings = _create(
        injectSettings: false,
        permitted: true,
      );
      expect((await _init(noSettings)).status, AndroidStorageStatus.disabled);
      expect(noSettings.platform.callLog, isEmpty);
      expect(noSettings.config.getCalls, 0);

      final _Harness noConfig = _create(
        injectConfig: false,
        permitted: true,
      );
      expect((await _init(noConfig)).status, AndroidStorageStatus.disabled);
      expect(noConfig.platform.callLog, isEmpty);
    });

    test(
      'unauthorized: fetches public dir + checks permission only, needsPermission with publicDir and no ensure/migration',
      () async {
        final _Harness h = _create(permitted: false);
        final AndroidStorageState state = await _init(h);
        expect(state.status, AndroidStorageStatus.needsPermission);
        expect(state.needsPermission, isTrue);
        expect(state.publicDirectory, _publicDir);
        expect(state.permissionDenied, isFalse);
        expect(state.errorMessage, isNull);
        expect(state.migrated, isFalse);
        expect(h.platform.callLog, <String>[
          'getPublicDownloadDir',
          'hasStoragePermission',
        ]);
        expect(h.platform.ensureDirectoryCalls, 0);
        expect(h.config.getCalls, 0);
        expect(h.config.updateCalls, 0);
        expect(h.container.read(settingsRefreshVersionProvider), 0);
        expect(h.platform.ensuredPaths, isEmpty);
      },
    );

    test(
      'denied request sets permissionDenied; concurrent requestPermission single-flight only calls platform once; retry grant completes ensure+migrate+refresh',
      () async {
        final _Harness h = _create(
          permitted: false,
          requestResult: false,
          rawJson: jsonEncode(_rawWithDir('$_home/downloads')),
        );
        final AndroidStorageState initial = await _init(h);
        expect(initial.status, AndroidStorageStatus.needsPermission);
        final Completer<void> gate = Completer<void>();
        h.platform.requestGate = gate;
        final List<AndroidStorageState> seen = <AndroidStorageState>[];
        final ProviderSubscription<AndroidStorageState> sub = h.container.listen(
          androidStorageControllerProvider,
          (AndroidStorageState? previous, AndroidStorageState next) {
            seen.add(next);
          },
        );
        addTearDown(sub.close);

        final Future<AndroidStorageState> first =
            h.controller.requestPermission();
        final Future<AndroidStorageState> second =
            h.controller.requestPermission();
        await Future<void>.delayed(Duration.zero);
        expect(h.platform.requestPermissionCalls, 1);
        expect(h.state.status, AndroidStorageStatus.requestingPermission);
        expect(h.state.isBusy, isTrue);
        gate.complete();
        final List<AndroidStorageState> results = await Future.wait(
          <Future<AndroidStorageState>>[first, second],
        );
        expect(h.platform.requestPermissionCalls, 1);
        expect(results[0].status, AndroidStorageStatus.needsPermission);
        expect(results[1].status, AndroidStorageStatus.needsPermission);
        expect(h.state.permissionDenied, isTrue);
        expect(h.state.publicDirectory, _publicDir);
        expect(h.platform.ensureDirectoryCalls, 0);
        expect(h.config.getCalls, 0);
        expect(h.config.updateCalls, 0);
        expect(h.container.read(settingsRefreshVersionProvider), 0);
        expect(seen.any((AndroidStorageState s) => s.isBusy), isTrue);

        // Retry-grant from settings/dialog: request -> ensure -> migrate -> ready.
        h.platform.requestGate = null;
        h.platform.requestResult = true;
        final AndroidStorageState ready = await h.controller.requestPermission();
        expect(h.platform.requestPermissionCalls, 2);
        expect(h.platform.permitted, isTrue);
        expect(ready.status, AndroidStorageStatus.ready);
        expect(ready.isReady, isTrue);
        expect(ready.migrated, isTrue);
        expect(ready.publicDirectory, _publicDir);
        expect(ready.permissionDenied, isFalse);
        expect(h.platform.ensuredPaths, <String>[_publicDir]);
        expect(h.config.getCalls, 1);
        expect(h.config.updateCalls, 1);
        expect(
          ((jsonDecode(h.config.rawJson) as Map)['download'] as Map)['download_dir'],
          _publicDir,
        );
        expect(h.container.read(settingsRefreshVersionProvider), 1);
        // initialize() remains idempotent and does not re-run once ready.
        expect((await h.controller.initialize()).status, AndroidStorageStatus.ready);
        expect(h.platform.getPublicDirCalls, 1);
        expect(h.platform.hasPermissionCalls, 1);
      },
    );

    test(
      'already permitted legacy config: ready + migrated; retry re-checks idempotently without second config update; custom external preserved',
      () async {
        final _Harness legacy = _create(
          permitted: true,
          rawJson: jsonEncode(_rawWithDir('$_home/downloads')),
        );
        final AndroidStorageState ready = await _init(legacy);
        expect(ready.status, AndroidStorageStatus.ready);
        expect(ready.migrated, isTrue);
        expect(ready.alreadyPublicDirectory, isFalse);
        expect(ready.preservedCustomDirectory, isFalse);
        expect(legacy.platform.ensuredPaths, <String>[_publicDir]);
        expect(legacy.config.updateCalls, 1);
        expect(legacy.container.read(settingsRefreshVersionProvider), 1);

        final AndroidStorageState again = await legacy.controller.retry();
        expect(again.status, AndroidStorageStatus.ready);
        expect(again.migrated, isFalse);
        expect(again.alreadyPublicDirectory, isTrue);
        expect(legacy.platform.getPublicDirCalls, 2);
        expect(legacy.platform.hasPermissionCalls, 2);
        expect(legacy.platform.ensureDirectoryCalls, 2);
        expect(legacy.config.getCalls, 2);
        expect(legacy.config.updateCalls, 1, reason: 'target already public');
        expect(legacy.container.read(settingsRefreshVersionProvider), 2);

        final _Harness custom = _create(
          permitted: true,
          rawJson: jsonEncode(
            _rawWithDir('/storage/emulated/0/MyDownloads'),
          ),
        );
        final AndroidStorageState preserved = await _init(custom);
        expect(preserved.status, AndroidStorageStatus.ready);
        expect(preserved.migrated, isFalse);
        expect(preserved.preservedCustomDirectory, isTrue);
        expect(preserved.alreadyPublicDirectory, isFalse);
        expect(custom.platform.ensureDirectoryCalls, 1);
        expect(custom.config.getCalls, 1);
        expect(custom.config.updateCalls, 0);
        expect(
          ((jsonDecode(custom.config.rawJson) as Map)['download'] as Map)['download_dir'],
          '/storage/emulated/0/MyDownloads',
        );
      },
    );

    test(
      'startup initialization is single-flight; requestPermission while initialization is gated joins then requests once',
      () async {
        final _Harness h = _create(permitted: false, requestResult: true);
        final Completer<void> getDirGate = Completer<void>();
        h.platform.getPublicDirGate = getDirGate;
        // Trigger build/initialization without awaiting it.
        expect(h.state.status, AndroidStorageStatus.checking);
        final Future<AndroidStorageState> init1 = h.controller.initialize();
        final Future<AndroidStorageState> init2 = h.controller.initialize();
        final Future<AndroidStorageState> req = h.controller.requestPermission();
        await Future<void>.delayed(Duration.zero);
        expect(h.platform.getPublicDirCalls, 1);
        expect(h.platform.hasPermissionCalls, 0);
        expect(h.platform.requestPermissionCalls, 0);
        getDirGate.complete();
        final List<AndroidStorageState> states = await Future.wait(
          <Future<AndroidStorageState>>[init1, init2, req],
        );
        expect(h.platform.getPublicDirCalls, 1);
        expect(h.platform.hasPermissionCalls, 1);
        expect(h.platform.requestPermissionCalls, 1);
        expect(states[0].status, AndroidStorageStatus.needsPermission);
        expect(states[1].status, AndroidStorageStatus.needsPermission);
        expect(states[2].status, AndroidStorageStatus.ready);
        expect(h.platform.ensureDirectoryCalls, 1);
        expect(h.config.updateCalls, 1);
      },
    );

    test(
      'ensureDirectory false or throw -> directory error with no config read/write; retry after writable succeeds; refresh bumps only on ready',
      () async {
        final _Harness h = _create(permitted: true, writable: false);
        final AndroidStorageState failed = await _init(h);
        expect(failed.status, AndroidStorageStatus.error);
        expect(failed.failureStage, AndroidStorageFailureStage.directory);
        expect(failed.errorCode, 'directory_unwritable');
        expect(failed.publicDirectory, _publicDir);
        expect(failed.errorMessage, contains('Download/BaiduPCS'));
        expect(failed.errorMessage, contains('所有文件访问权限'));
        expect(h.platform.ensureDirectoryCalls, 1);
        expect(h.config.getCalls, 0);
        expect(h.config.updateCalls, 0);
        expect(h.container.read(settingsRefreshVersionProvider), 0);

        h.platform.writable = true;
        final AndroidStorageState ready = await h.controller.retry();
        expect(ready.status, AndroidStorageStatus.ready);
        expect(ready.migrated, isTrue);
        expect(h.platform.ensureDirectoryCalls, 2);
        expect(h.config.updateCalls, 1);
        expect(h.container.read(settingsRefreshVersionProvider), 1);

        final _Harness throwing = _create(permitted: true);
        throwing.platform.ensureError = const AndroidStorageException(
          'io_error',
          '无法创建目录',
        );
        final AndroidStorageState thrown = await _init(throwing);
        expect(thrown.status, AndroidStorageStatus.error);
        expect(thrown.failureStage, AndroidStorageFailureStage.directory);
        expect(thrown.errorCode, 'io_error');
        expect(thrown.errorMessage, contains('准备公共下载目录失败'));
        expect(thrown.errorMessage, contains('无法创建目录'));
        expect(throwing.config.getCalls, 0);
        expect(throwing.config.updateCalls, 0);
      },
    );

    test(
      'Core update/read failure -> config error (Core text/code preserved), old config not overwritten, retry succeeds and refreshes settings',
      () async {
        final Map<String, dynamic> raw = _rawWithDir('$_home/downloads');
        final _Harness updateFail = _create(
          permitted: true,
          rawJson: jsonEncode(raw),
          configUpdateError: const CoreException(
            code: 'readonly',
            message: '配置为只读，无法保存',
            retryable: false,
            details: 'status_code=403',
          ),
        );
        final AndroidStorageState error = await _init(updateFail);
        expect(error.status, AndroidStorageStatus.error);
        expect(error.failureStage, AndroidStorageFailureStage.config);
        expect(error.errorCode, 'readonly');
        expect(error.errorMessage, contains('写入下载目录配置失败'));
        expect(error.errorMessage, contains('配置为只读，无法保存'));
        expect(error.migrated, isFalse);
        expect(error.publicDirectory, _publicDir);
        expect(updateFail.platform.ensureDirectoryCalls, 1);
        expect(updateFail.config.getCalls, 1);
        expect(updateFail.config.updateCalls, 1);
        expect(jsonDecode(updateFail.config.rawJson), equals(raw));
        expect(updateFail.container.read(settingsRefreshVersionProvider), 0);

        updateFail.config.updateError = null;
        final AndroidStorageState ready = await updateFail.controller.retry();
        expect(ready.status, AndroidStorageStatus.ready);
        expect(ready.migrated, isTrue);
        expect(updateFail.config.getCalls, 2);
        expect(updateFail.config.updateCalls, 2);
        expect(
          ((jsonDecode(updateFail.config.rawJson) as Map)['download'] as Map)['download_dir'],
          _publicDir,
        );
        expect(updateFail.container.read(settingsRefreshVersionProvider), 1);

        final _Harness readFail = _create(
          permitted: true,
          rawJson: jsonEncode(raw),
          configGetError: const CoreException(
            code: 'io_error',
            message: '读取配置失败',
            retryable: true,
          ),
        );
        final AndroidStorageState readError = await _init(readFail);
        expect(readError.status, AndroidStorageStatus.error);
        expect(readError.failureStage, AndroidStorageFailureStage.config);
        expect(readError.errorCode, 'io_error');
        expect(readError.errorMessage, contains('读取下载配置失败'));
        expect(readError.errorMessage, contains('读取配置失败'));
        expect(readFail.config.updateCalls, 0);
      },
    );

    test(
      'requestStoragePermission exception -> permission error; re-entry permitted and retries grant flow',
      () async {
        final _Harness h = _create(
          permitted: false,
          requestError: const AndroidStorageException(
            'activity_unavailable',
            '无法打开系统授权页面',
          ),
        );
        await _init(h);
        final AndroidStorageState failed = await h.controller.requestPermission();
        expect(failed.status, AndroidStorageStatus.error);
        expect(failed.failureStage, AndroidStorageFailureStage.permissionRequest);
        expect(failed.errorCode, 'activity_unavailable');
        expect(failed.permissionRequestFailed, isTrue);
        expect(failed.errorMessage, contains('请求存储权限失败'));
        expect(failed.errorMessage, contains('无法打开系统授权页面'));
        expect(h.platform.requestPermissionCalls, 1);
        expect(h.platform.ensureDirectoryCalls, 0);
        expect(h.config.updateCalls, 0);

        h.platform.requestError = null;
        h.platform.requestResult = true;
        final AndroidStorageState ready = await h.controller.requestPermission();
        expect(ready.status, AndroidStorageStatus.ready);
        expect(ready.migrated, isTrue);
        expect(h.platform.requestPermissionCalls, 2);
        expect(h.platform.ensureDirectoryCalls, 1);
        expect(h.config.updateCalls, 1);
      },
    );

    test(
      'replacing settings repository during account changes does not rebuild/re-migrate; same ready state remains',
      () async {
        final FakeAndroidStoragePlatform platform = FakeAndroidStoragePlatform(
          permitted: true,
        );
        final _FakeConfigApi config = _FakeConfigApi(
          jsonEncode(_rawWithDir('$_home/downloads')),
        );
        final _SwitchableSettingsRepository switchable =
            _SwitchableSettingsRepository(FakeSettingsRepository());
        final ProviderContainer container = ProviderContainer(
          overrides: <Override>[
            androidStorageEnabledProvider.overrideWithValue(true),
            androidStoragePlatformProvider.overrideWithValue(platform),
            androidStorageConfigApiProvider.overrideWithValue(config),
            settingsRepositoryProvider.overrideWith(
              (Ref ref) => ref.watch(_switchableSettingsRepositoryProvider),
            ),
            _switchableSettingsRepositoryProvider.overrideWith(
              () => switchable,
            ),
            coreHomeDirectoryProvider.overrideWithValue(_home),
          ],
        );
        addTearDown(container.dispose);
        final AndroidStorageController controller = container.read(
          androidStorageControllerProvider.notifier,
        );
        final AndroidStorageState ready = await controller.initialize();
        expect(ready.status, AndroidStorageStatus.ready);
        expect(ready.migrated, isTrue);
        expect(platform.getPublicDirCalls, 1);
        expect(config.updateCalls, 1);

        container
            .read(_switchableSettingsRepositoryProvider.notifier)
            .switchTo(FakeSettingsRepository());
        await Future<void>.delayed(Duration.zero);
        expect(container.read(androidStorageControllerProvider).status, AndroidStorageStatus.ready);
        expect(platform.getPublicDirCalls, 1);
        expect(platform.ensureDirectoryCalls, 1);
        expect(config.getCalls, 1);
        expect(config.updateCalls, 1);
        expect(platform.requestPermissionCalls, 0);
      },
    );
  });
}

class _SwitchableSettingsRepository extends Notifier<SettingsRepository?> {
  _SwitchableSettingsRepository(this.initial);

  final SettingsRepository? initial;

  @override
  SettingsRepository? build() => initial;

  void switchTo(SettingsRepository? repository) {
    state = repository;
  }
}

final NotifierProvider<_SwitchableSettingsRepository, SettingsRepository?>
_switchableSettingsRepositoryProvider =
    NotifierProvider<_SwitchableSettingsRepository, SettingsRepository?>(
      () => throw StateError('test settings repository not configured'),
    );
