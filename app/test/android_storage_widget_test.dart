import 'dart:async';
import 'dart:convert';

import 'package:baidupcs_app/core/storage/android_storage.dart';
import 'package:baidupcs_app/core/storage/android_storage_controller.dart';
import 'package:baidupcs_app/data/fake_settings_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/data/repositories.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

const String _home = '/data/user/0/com.baidupcs.baidupcs_app/files/core';
const String _publicDir = '/storage/emulated/0/Download/BaiduPCS';
const String _legacyDir = '$_home/downloads';

Map<String, dynamic> _rawWithDir(String? dir) {
  final Map<String, dynamic> raw = jsonDecode(
    jsonEncode(defaultSettingsRawConfig()),
  ) as Map<String, dynamic>;
  final Map<String, dynamic> download = Map<String, dynamic>.from(
    raw['download'] as Map,
  );
  download['download_dir'] = dir;
  raw['download'] = download;
  return raw;
}

class _SharedStore implements SettingsRepository, AndroidStorageConfigApi {
  _SharedStore(String initialRaw) : rawJson = initialRaw;

  String rawJson;
  Object? getError;
  Object? updateError;
  Completer<void>? updateGate;
  int getConfigCalls = 0;
  int updateConfigCalls = 0;
  int loadCalls = 0;
  int saveCalls = 0;
  final List<TransferStorageConfig> savedConfigs = <TransferStorageConfig>[];

  Map<String, dynamic> get rawMap =>
      jsonDecode(rawJson) as Map<String, dynamic>;

  @override
  Future<String> getConfigJson() async {
    getConfigCalls++;
    final Object? error = getError;
    if (error != null) throw error;
    return rawJson;
  }

  @override
  Future<void> updateConfigJson(String configJson) async {
    updateConfigCalls++;
    final Completer<void>? gate = updateGate;
    if (gate != null) await gate.future;
    final Object? error = updateError;
    if (error != null) throw error;
    rawJson = configJson;
  }

  @override
  Future<ClientConfig> load() async {
    loadCalls++;
    return ClientConfig.fromRawJson(rawJson);
  }

  @override
  Future<ConfigSaveResult> save(TransferStorageConfig config) async {
    saveCalls++;
    savedConfigs.add(config);
    rawJson = config.buildUpdatedConfigJson();
    return const ConfigSaveResult(
      message: '配置保存成功',
      valid: true,
      exists: true,
      isWritable: true,
      isDirectory: true,
      isMount: false,
      validationMessage: '',
    );
  }

  @override
  Future<ConfigResetResult> resetToRecommended() async {
    throw UnimplementedError('not used in Android storage tests');
  }
}

class _Harness {
  _Harness({required this.app, required this.platform, required this.store});

  final AppHarness app;
  final FakeAndroidStoragePlatform platform;
  final _SharedStore store;

  AndroidStorageState get state =>
      app.container.read(androidStorageControllerProvider);
  AndroidStorageController get controller =>
      app.container.read(androidStorageControllerProvider.notifier);
}

Future<_Harness> _pumpAndroid(
  WidgetTester tester, {
  Size size = const Size(1440, 1100),
  bool permitted = false,
  bool writable = true,
  bool requestResult = true,
  FakeAndroidStoragePlatform? platform,
  _SharedStore? store,
  List<String?>? pickedPaths,
}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  final FakeAndroidStoragePlatform platformFake =
      platform ??
      FakeAndroidStoragePlatform(
        permitted: permitted,
        writable: writable,
        requestResult: requestResult,
        pickedPaths: pickedPaths,
      );
  final _SharedStore sharedStore =
      store ?? _SharedStore(jsonEncode(_rawWithDir(_legacyDir)));
  final AppHarness app = await pumpTestApp(
    tester,
    size: size,
    overrides: <Override>[
      androidStorageEnabledProvider.overrideWithValue(true),
      androidStoragePlatformProvider.overrideWithValue(platformFake),
      androidStorageConfigApiProvider.overrideWithValue(sharedStore),
      settingsRepositoryProvider.overrideWithValue(sharedStore),
      coreHomeDirectoryProvider.overrideWithValue(_home),
      downloadDirectoryPickerProvider.overrideWith((Ref ref) {
        final AndroidStoragePlatform current = ref.watch(
          androidStoragePlatformProvider,
        );
        return () => pickAndroidDownloadDirectory(current);
      }),
    ],
  );
  return _Harness(app: app, platform: platformFake, store: sharedStore);
}

Future<_Harness> _pumpPickerSettings(
  WidgetTester tester, {
  Size size = const Size(1440, 1100),
  FakeAndroidStoragePlatform? platform,
  List<String?>? pickedPaths,
}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  final FakeAndroidStoragePlatform platformFake =
      platform ??
      FakeAndroidStoragePlatform(permitted: true, pickedPaths: pickedPaths);
  final _SharedStore store = _SharedStore(jsonEncode(_rawWithDir(_legacyDir)));
  final AppHarness app = await pumpTestApp(
    tester,
    size: size,
    overrides: <Override>[
      // Picker-only visual tests: keep Android bootstrap/host disabled on the
      // Windows test host, exactly like injecting the picker directly in a
      // settings widget test. Android-enabled prompt/settings notice coverage
      // uses _pumpAndroid above.
      androidStoragePlatformProvider.overrideWithValue(platformFake),
      androidStorageConfigApiProvider.overrideWithValue(store),
      settingsRepositoryProvider.overrideWithValue(store),
      coreHomeDirectoryProvider.overrideWithValue(_home),
      downloadDirectoryPickerProvider.overrideWithValue(
        () => pickAndroidDownloadDirectory(platformFake),
      ),
    ],
  );
  await goTo(tester, app, '/settings');
  return _Harness(app: app, platform: platformFake, store: store);
}

Finder _key(String key) => find.byKey(ValueKey<String>(key));

Future<void> _ensureVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final Finder finder = _key(key);
  await _ensureVisible(tester, finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _enterKey(WidgetTester tester, String key, String text) async {
  final Finder finder = _key(key);
  await _ensureVisible(tester, finder);
  await tester.enterText(finder, text);
  await tester.pump();
}

String _fieldText(WidgetTester tester, String key) =>
    tester.widget<TextField>(_key(key)).controller?.text ?? '';

bool _buttonEnabled(WidgetTester tester, String key) {
  final Widget widget = tester.widget(_key(key));
  if (widget is FilledButton) return widget.onPressed != null;
  if (widget is OutlinedButton) return widget.onPressed != null;
  if (widget is TextButton) return widget.onPressed != null;
  throw StateError('unsupported button $widget for $key');
}

bool _dirtyVisible() =>
    _key('settings-transfer-dirty-indicator').evaluate().isNotEmpty;

bool _switchValue(WidgetTester tester, String key) =>
    tester.widget<Switch>(_key(key)).value;

String _buttonText(WidgetTester tester, String key) {
  final Finder text = find.descendant(
    of: _key(key),
    matching: find.byType(Text),
  );
  return tester.widget<Text>(text.first).data ?? '';
}

String _storeDownloadDir(_SharedStore store) {
  return ((store.rawMap['download'] as Map)['download_dir'] as String?)
          ?.trim() ??
      '';
}

void main() {
  group('Android startup permission prompt and migration', () {
    testWidgets(
      'first launch unauthorized shows explanation dialog with Download/BaiduPCS and grant/later actions; no ensure/config calls yet; app shell still present',
      (tester) async {
        final _Harness h = await _pumpAndroid(tester, permitted: false);
        expect(_key('android-storage-permission-dialog'), findsOneWidget);
        expect(
          find.descendant(
            of: _key('android-storage-permission-dialog'),
            matching: find.text('允许访问下载文件夹'),
          ),
          findsOneWidget,
        );
        expect(find.textContaining('Download/BaiduPCS'), findsWidgets);
        expect(find.textContaining('所有文件访问权限'), findsWidgets);
        expect(find.text('去授权'), findsOneWidget);
        expect(find.text('稍后'), findsOneWidget);
        expect(_key('android-storage-primary-button'), findsOneWidget);
        expect(_key('android-storage-later-button'), findsOneWidget);
        expect(h.state.status, AndroidStorageStatus.needsPermission);
        expect(h.state.publicDirectory, _publicDir);
        expect(h.platform.callLog, <String>[
          'getPublicDownloadDir',
          'hasStoragePermission',
        ]);
        expect(h.platform.ensureDirectoryCalls, 0);
        expect(h.store.getConfigCalls, 0);
        expect(h.store.updateConfigCalls, 0);
        expect(_storeDownloadDir(h.store), _legacyDir);
        // The authenticated app router is mounted underneath; the modal only
        // covers it and does not replace the app with a blocking gate.
        expect(find.byType(Navigator), findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'grant with gated request shows disabled busy dialog/spinner; after returning granted it ensures public dir, migrates raw config, closes and refreshes settings',
      (tester) async {
        final Completer<void> gate = Completer<void>();
        final FakeAndroidStoragePlatform platform = FakeAndroidStoragePlatform(
          permitted: false,
          requestResult: true,
          requestGate: gate,
        );
        final _Harness h = await _pumpAndroid(tester, platform: platform);
        expect(_key('android-storage-permission-dialog'), findsOneWidget);

        await tester.tap(_key('android-storage-primary-button'));
        await tester.pump();
        expect(platform.requestPermissionCalls, 1);
        expect(h.state.status, AndroidStorageStatus.requestingPermission);
        expect(
          _buttonEnabled(tester, 'android-storage-primary-button'),
          isFalse,
        );
        expect(_buttonEnabled(tester, 'android-storage-later-button'), isFalse);
        expect(_key('android-storage-busy-label'), findsOneWidget);
        expect(find.text('正在打开系统授权页面…'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsWidgets);
        expect(platform.ensureDirectoryCalls, 0);
        expect(h.store.updateConfigCalls, 0);
        // Repeated click while busy/disabled must not start another request.
        await tester.tap(
          _key('android-storage-primary-button'),
          warnIfMissed: false,
        );
        await tester.pump();
        expect(platform.requestPermissionCalls, 1);

        gate.complete();
        await tester.pumpAndSettle();
        expect(_key('android-storage-permission-dialog'), findsNothing);
        expect(h.state.status, AndroidStorageStatus.ready);
        expect(h.state.migrated, isTrue);
        expect(h.state.publicDirectory, _publicDir);
        expect(platform.permitted, isTrue);
        expect(platform.callLog, <String>[
          'getPublicDownloadDir',
          'hasStoragePermission',
          'requestStoragePermission',
          'ensureDirectory',
        ]);
        expect(platform.ensuredPaths, <String>[_publicDir]);
        expect(h.store.updateConfigCalls, 1);
        expect(h.store.getConfigCalls, 1);
        expect(_storeDownloadDir(h.store), _publicDir);
        expect(
          h.app.container.read(settingsRefreshVersionProvider),
          greaterThanOrEqualTo(1),
        );
        // The success SnackBar appears when the root has a ScaffoldMessenger.
        expect(find.text('已授予存储权限，下载目录已设为 Download/BaiduPCS'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'denied request shows retry-grant state; Later dismisses and leaves app browsable; settings notice can grant later, migrate and reload the form field to publicDir',
      (tester) async {
        final FakeAndroidStoragePlatform platform = FakeAndroidStoragePlatform(
          permitted: false,
          requestResult: false,
        );
        final _Harness h = await _pumpAndroid(tester, platform: platform);
        await tester.tap(_key('android-storage-primary-button'));
        await tester.pumpAndSettle();
        expect(platform.requestPermissionCalls, 1);
        expect(h.state.status, AndroidStorageStatus.needsPermission);
        expect(h.state.permissionDenied, isTrue);
        expect(h.state.publicDirectory, _publicDir);
        expect(platform.ensureDirectoryCalls, 0);
        expect(h.store.getConfigCalls, 0);
        expect(h.store.updateConfigCalls, 0);
        expect(_key('android-storage-permission-dialog'), findsOneWidget);
        expect(_key('android-storage-permission-denied'), findsOneWidget);
        expect(find.textContaining('尚未获得「所有文件访问权限」'), findsOneWidget);
        expect(_buttonText(tester, 'android-storage-primary-button'), '重试授权');
        expect(find.text('重试授权'), findsOneWidget);

        await tester.tap(_key('android-storage-later-button'));
        await tester.pumpAndSettle();
        expect(_key('android-storage-permission-dialog'), findsNothing);
        expect(h.state.status, AndroidStorageStatus.needsPermission);

        // App remains browsable/useful after Later.
        await goTo(tester, h.app, '/files');
        await tester.pumpAndSettle();
        expect(find.byType(Navigator), findsWidgets);
        expect(_key('android-storage-permission-dialog'), findsNothing);

        await goTo(tester, h.app, '/settings');
        await tester.pumpAndSettle();
        expect(_key('android-storage-settings-notice'), findsOneWidget);
        expect(find.text('公共下载目录'), findsWidgets);
        expect(find.textContaining('所有文件访问权限'), findsWidgets);
        expect(_key('android-storage-settings-authorize'), findsOneWidget);
        await _ensureVisible(tester, _key('settings-transfer-dir-field'));
        expect(_fieldText(tester, 'settings-transfer-dir-field'), _legacyDir);

        platform.requestResult = true;
        await _tapKey(tester, 'android-storage-settings-authorize');
        expect(platform.requestPermissionCalls, 2);
        expect(h.state.status, AndroidStorageStatus.ready);
        expect(h.state.migrated, isTrue);
        expect(platform.ensuredPaths, <String>[_publicDir]);
        expect(h.store.updateConfigCalls, 1);
        expect(_storeDownloadDir(h.store), _publicDir);
        // Settings form reloaded from Core's updated raw config.
        await _ensureVisible(tester, _key('settings-transfer-dir-field'));
        expect(_fieldText(tester, 'settings-transfer-dir-field'), _publicDir);
        expect(_key('android-storage-settings-retry'), findsNothing);
        expect(_key('android-storage-settings-authorize'), findsNothing);
        final String readyNotice = tester
            .widgetList<Text>(
              find.descendant(
                of: _key('android-storage-settings-notice'),
                matching: find.byType(Text),
              ),
            )
            .map((Text t) => t.data ?? '')
            .join('\n');
        expect(readyNotice, contains('已获得公共存储访问权限'));
        expect(readyNotice, contains('Download/BaiduPCS'));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'permission request exception keeps dialog open with readable error; retry-grant clears error and completes migration',
      (tester) async {
        final FakeAndroidStoragePlatform platform = FakeAndroidStoragePlatform(
          permitted: false,
          requestResult: true,
          requestError: const AndroidStorageException(
            'activity_unavailable',
            '无法打开系统授权页面，请检查系统环境后重试',
          ),
        );
        final _Harness h = await _pumpAndroid(tester, platform: platform);
        await tester.tap(_key('android-storage-primary-button'));
        await tester.pumpAndSettle();
        expect(platform.requestPermissionCalls, 1);
        expect(h.state.status, AndroidStorageStatus.error);
        expect(
          h.state.failureStage,
          AndroidStorageFailureStage.permissionRequest,
        );
        expect(h.state.errorCode, 'activity_unavailable');
        expect(_key('android-storage-permission-dialog'), findsOneWidget);
        expect(find.text('下载文件夹尚未就绪'), findsOneWidget);
        expect(
          tester.widget<Text>(_key('android-storage-dialog-error')).data,
          contains('无法打开系统授权页面'),
        );
        expect(_buttonText(tester, 'android-storage-primary-button'), '重试授权');
        expect(platform.ensureDirectoryCalls, 0);
        expect(h.store.updateConfigCalls, 0);

        platform.requestError = null;
        await tester.tap(_key('android-storage-primary-button'));
        await tester.pumpAndSettle();
        expect(platform.requestPermissionCalls, 2);
        expect(h.state.status, AndroidStorageStatus.ready);
        expect(h.state.migrated, isTrue);
        expect(_key('android-storage-permission-dialog'), findsNothing);
        expect(platform.ensureDirectoryCalls, 1);
        expect(h.store.updateConfigCalls, 1);
        expect(_storeDownloadDir(h.store), _publicDir);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'migration config failure after granted auto-shows error dialog with Core text, keeps old config, and retry succeeds; ensure false follows same retry path',
      (tester) async {
        final _SharedStore store = _SharedStore(
          jsonEncode(_rawWithDir(_legacyDir)),
        );
        store.updateError = const CoreException(
          code: 'readonly',
          message: '配置为只读，无法保存',
          retryable: false,
        );
        final _Harness h = await _pumpAndroid(
          tester,
          permitted: true,
          store: store,
        );
        expect(h.state.status, AndroidStorageStatus.error);
        expect(h.state.failureStage, AndroidStorageFailureStage.config);
        expect(h.state.errorCode, 'readonly');
        expect(store.updateConfigCalls, 1);
        expect(_storeDownloadDir(store), _legacyDir);
        expect(_key('android-storage-permission-dialog'), findsOneWidget);
        expect(find.text('下载文件夹尚未就绪'), findsOneWidget);
        expect(find.textContaining('配置为只读，无法保存'), findsOneWidget);
        expect(_buttonText(tester, 'android-storage-primary-button'), '重试');

        store.updateError = null;
        await tester.tap(_key('android-storage-primary-button'));
        await tester.pumpAndSettle();
        expect(store.updateConfigCalls, 2);
        expect(h.state.status, AndroidStorageStatus.ready);
        expect(h.state.migrated, isTrue);
        expect(_key('android-storage-permission-dialog'), findsNothing);
        expect(_storeDownloadDir(store), _publicDir);
        expect(
          h.app.container.read(settingsRefreshVersionProvider),
          greaterThanOrEqualTo(1),
        );
        expect(tester.takeException(), isNull);

        // ensureDirectory false (permission/writability not effective) -> error
        // dialog; after it becomes writable retry migrates successfully.
        final FakeAndroidStoragePlatform platform = FakeAndroidStoragePlatform(
          permitted: true,
          writable: false,
        );
        final _Harness blocked = await _pumpAndroid(tester, platform: platform);
        expect(blocked.state.status, AndroidStorageStatus.error);
        expect(
          blocked.state.failureStage,
          AndroidStorageFailureStage.directory,
        );
        expect(blocked.state.errorCode, 'directory_unwritable');
        expect(_key('android-storage-permission-dialog'), findsOneWidget);
        expect(
          find.textContaining('无法创建或写入公共下载目录 Download/BaiduPCS'),
          findsOneWidget,
        );
        expect(blocked.store.getConfigCalls, 0);
        expect(platform.ensureDirectoryCalls, 1);
        expect(_buttonText(tester, 'android-storage-primary-button'), '重试');

        platform.writable = true;
        await tester.tap(_key('android-storage-primary-button'));
        await tester.pumpAndSettle();
        expect(blocked.state.status, AndroidStorageStatus.ready);
        expect(blocked.state.migrated, isTrue);
        expect(platform.ensureDirectoryCalls, 2);
        expect(blocked.store.updateConfigCalls, 1);
        expect(_storeDownloadDir(blocked.store), _publicDir);
        expect(_key('android-storage-permission-dialog'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'phone 400x860: prompt, Later, Settings notice, grant-driven reload, Android folder picker button/ready notice fit without overflow',
      (tester) async {
        final FakeAndroidStoragePlatform platform = FakeAndroidStoragePlatform(
          permitted: false,
          requestResult: true,
          pickedPaths: <String?>['/storage/emulated/0/Download/PhoneDocs'],
        );
        final _Harness h = await _pumpAndroid(
          tester,
          size: const Size(400, 860),
          platform: platform,
        );
        expect(_key('android-storage-permission-dialog'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.ensureVisible(_key('android-storage-later-button'));
        await tester.pumpAndSettle();
        await tester.tap(_key('android-storage-later-button'));
        await tester.pumpAndSettle();
        expect(_key('android-storage-permission-dialog'), findsNothing);

        await goTo(tester, h.app, '/settings');
        await tester.pumpAndSettle();
        expect(_key('android-storage-settings-notice'), findsOneWidget);
        expect(_key('settings-pick-download-dir'), findsOneWidget);
        await _ensureVisible(tester, _key('settings-pick-download-dir'));
        expect(tester.takeException(), isNull);

        // Grant from the settings notice: migration refreshes form to publicDir.
        await _tapKey(tester, 'android-storage-settings-authorize');
        expect(h.state.status, AndroidStorageStatus.ready);
        await _ensureVisible(tester, _key('settings-transfer-dir-field'));
        expect(_fieldText(tester, 'settings-transfer-dir-field'), _publicDir);
        expect(tester.takeException(), isNull);

        // Now the injected Android picker fills a new chosen path; still no
        // direct save and no overflow on phone.
        await _tapKey(tester, 'settings-pick-download-dir');
        expect(platform.pickDirectoryCalls, 1);
        expect(platform.ensuredPaths, <String>[
          _publicDir,
          '/storage/emulated/0/Download/PhoneDocs',
        ]);
        await _ensureVisible(tester, _key('settings-transfer-dir-field'));
        expect(
          _fieldText(tester, 'settings-transfer-dir-field'),
          '/storage/emulated/0/Download/PhoneDocs',
        );
        expect(_dirtyVisible(), isTrue);
        expect(h.store.saveCalls, 0);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Android settings directory picker', () {
    testWidgets(
      'button shown for Android picker at desktop/phone; denied permission shows specific SnackBar, keeps old value/not dirty, no picker/ensure/save',
      (tester) async {
        final FakeAndroidStoragePlatform platform = FakeAndroidStoragePlatform(
          permitted: false,
          requestResult: false,
          pickedPaths: <String?>['/storage/emulated/0/Download/ShouldNotPick'],
        );
        final _Harness h = await _pumpPickerSettings(
          tester,
          size: const Size(400, 860),
          platform: platform,
        );
        expect(_key('settings-pick-download-dir'), findsOneWidget);
        expect(
          tester.widget(_key('settings-pick-download-dir')),
          isA<OutlinedButton>(),
        );
        expect(_buttonEnabled(tester, 'settings-pick-download-dir'), isTrue);
        await _ensureVisible(tester, _key('settings-transfer-dir-field'));
        expect(_fieldText(tester, 'settings-transfer-dir-field'), _legacyDir);
        expect(_dirtyVisible(), isFalse);
        expect(_buttonEnabled(tester, 'settings-transfer-save'), isFalse);

        await _tapKey(tester, 'settings-pick-download-dir');
        expect(platform.callLog, <String>[
          'hasStoragePermission',
          'requestStoragePermission',
        ]);
        expect(platform.pickDirectoryCalls, 0);
        expect(platform.ensureDirectoryCalls, 0);
        expect(h.store.saveCalls, 0);
        expect(find.textContaining('需要授予“所有文件访问权限”才能选择公共文件夹'), findsOneWidget);
        expect(find.text('无法打开目录选择器，请检查系统权限或直接输入路径'), findsNothing);
        await _ensureVisible(tester, _key('settings-transfer-dir-field'));
        expect(_fieldText(tester, 'settings-transfer-dir-field'), _legacyDir);
        expect(_dirtyVisible(), isFalse);
        expect(_buttonEnabled(tester, 'settings-transfer-save'), isFalse);
        expect(_buttonEnabled(tester, 'settings-pick-download-dir'), isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'grant in picker flow requests permission before picking/ensuring, fills trimmed path and marks dirty only; manual save still goes through Core',
      (tester) async {
        final FakeAndroidStoragePlatform platform = FakeAndroidStoragePlatform(
          permitted: false,
          requestResult: true,
          pickedPaths: <String?>['  /storage/emulated/0/Download/PickedDocs  '],
        );
        final _Harness h = await _pumpPickerSettings(
          tester,
          platform: platform,
        );
        final int loadCallsBefore = h.store.loadCalls;
        await _tapKey(tester, 'settings-pick-download-dir');
        expect(platform.callLog, <String>[
          'hasStoragePermission',
          'requestStoragePermission',
          'pickDirectory',
          'ensureDirectory',
        ]);
        expect(platform.permitted, isTrue);
        expect(platform.ensuredPaths, <String>[
          '/storage/emulated/0/Download/PickedDocs',
        ]);
        expect(h.store.saveCalls, 0, reason: 'picking never saves directly');
        expect(h.store.loadCalls, loadCallsBefore);
        await _ensureVisible(tester, _key('settings-transfer-dir-field'));
        expect(
          _fieldText(tester, 'settings-transfer-dir-field'),
          '/storage/emulated/0/Download/PickedDocs',
        );
        expect(_dirtyVisible(), isTrue);
        expect(_buttonEnabled(tester, 'settings-transfer-save'), isTrue);
        expect(_buttonEnabled(tester, 'settings-transfer-revert'), isTrue);

        await _tapKey(tester, 'settings-transfer-save');
        expect(h.store.saveCalls, 1);
        expect(
          h.store.savedConfigs.single.downloadDir,
          '/storage/emulated/0/Download/PickedDocs',
        );
        expect(
          _storeDownloadDir(h.store),
          '/storage/emulated/0/Download/PickedDocs',
        );
        expect(_dirtyVisible(), isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'cancel keeps value and dirty state; ensure false reports unwritable error; unsupported provider error is shown specifically; save untouched',
      (tester) async {
        final FakeAndroidStoragePlatform platform = FakeAndroidStoragePlatform(
          permitted: true,
          pickedPaths: <String?>[null],
        );
        final _Harness h = await _pumpPickerSettings(
          tester,
          platform: platform,
        );
        await _tapKey(tester, 'settings-pick-download-dir');
        expect(platform.callLog, <String>[
          'hasStoragePermission',
          'pickDirectory',
        ]);
        expect(platform.ensureDirectoryCalls, 0);
        await _ensureVisible(tester, _key('settings-transfer-dir-field'));
        expect(_fieldText(tester, 'settings-transfer-dir-field'), _legacyDir);
        expect(_dirtyVisible(), isFalse);
        expect(h.store.saveCalls, 0);

        // ensureDirectory false.
        platform.writable = false;
        platform.pickedPaths.add('/storage/emulated/0/Download/Locked');
        await _tapKey(tester, 'settings-pick-download-dir');
        expect(platform.pickDirectoryCalls, 2);
        expect(platform.ensureDirectoryCalls, 1);
        expect(find.textContaining('所选文件夹不可写'), findsOneWidget);
        await _ensureVisible(tester, _key('settings-transfer-dir-field'));
        expect(_fieldText(tester, 'settings-transfer-dir-field'), _legacyDir);
        expect(_dirtyVisible(), isFalse);
        expect(_buttonEnabled(tester, 'settings-transfer-save'), isFalse);

        // Dirty from another visible control must survive unsupported provider error.
        await _tapKey(tester, 'settings-transfer-upload-skip-hidden-switch');
        platform.pickedPaths.add('/storage/emulated/0/Download/Unsupported');
        platform.pickError = const AndroidStorageException(
          'unsupported_provider',
          '请选择手机内部存储中的文件夹',
        );
        await _tapKey(tester, 'settings-pick-download-dir');
        expect(find.text('请选择手机内部存储中的文件夹'), findsOneWidget);
        expect(find.text('无法打开目录选择器，请检查系统权限或直接输入路径'), findsNothing);
        await _ensureVisible(tester, _key('settings-transfer-dir-field'));
        expect(_fieldText(tester, 'settings-transfer-dir-field'), _legacyDir);
        expect(
          _switchValue(tester, 'settings-transfer-upload-skip-hidden-switch'),
          isTrue,
        );
        expect(_dirtyVisible(), isTrue);
        expect(_buttonEnabled(tester, 'settings-transfer-save'), isTrue);
        expect(h.store.saveCalls, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'manual input remains usable alongside Android picker/notice; save uses Core repository unchanged',
      (tester) async {
        final _Harness h = await _pumpPickerSettings(
          tester,
          size: const Size(400, 860),
          platform: FakeAndroidStoragePlatform(permitted: true),
        );
        await _enterKey(
          tester,
          'settings-transfer-dir-field',
          '  /storage/emulated/0/ManualDocs  ',
        );
        expect(_dirtyVisible(), isTrue);
        expect(_buttonEnabled(tester, 'settings-transfer-save'), isTrue);
        await _tapKey(tester, 'settings-transfer-save');
        expect(h.store.saveCalls, 1);
        expect(
          h.store.savedConfigs.single.downloadDir,
          '/storage/emulated/0/ManualDocs',
        );
        // Saving the visible directory must not disturb the hidden legacy
        // transfer parameters or conflict strategies.
        final Map<String, dynamic> savedRaw = h.store.rawMap;
        final Map<String, dynamic> download =
            savedRaw['download'] as Map<String, dynamic>;
        final Map<String, dynamic> upload =
            savedRaw['upload'] as Map<String, dynamic>;
        final Map<String, dynamic> conflict =
            savedRaw['conflict_strategy'] as Map<String, dynamic>;
        expect(download['max_concurrent_tasks'], 3);
        expect(download['max_global_threads'], 8);
        expect(download['chunk_size_mb'], 16);
        expect(download['max_retries'], 3);
        expect(download['custom_download_flag'], 'keep-download-flag');
        expect(upload['max_concurrent_tasks'], 2);
        expect(upload['max_global_threads'], 6);
        expect(upload['chunk_size_mb'], 4);
        expect(upload['max_retries'], 3);
        expect(upload['skip_hidden_files'], isFalse);
        expect(upload['skip_rapid_upload'], isFalse);
        expect(conflict['default_download_strategy'], 'overwrite');
        expect(conflict['default_upload_strategy'], 'smart_dedup');
        expect(_dirtyVisible(), isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
