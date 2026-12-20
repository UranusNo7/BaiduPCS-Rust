import 'dart:async';
import 'dart:convert';

import 'package:baidupcs_app/core/settings/app_preferences.dart';
import 'package:baidupcs_app/data/fake_settings_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

Future<AppHarness> _openSettings(
  WidgetTester tester, {
  required FakeSettingsRepository repo,
  DownloadDirectoryPicker? picker,
  Size size = const Size(1440, 1100),
  AppPreferences preferences = const AppPreferences(),
  bool navigate = true,
}) async {
  final AppHarness harness = await pumpTestApp(
    tester,
    size: size,
    preferences: preferences,
    overrides: <Override>[
      settingsRepositoryProvider.overrideWithValue(repo),
      if (picker != null)
        downloadDirectoryPickerProvider.overrideWithValue(picker),
    ],
  );
  if (navigate) await goTo(tester, harness, '/settings');
  return harness;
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

String _fieldText(WidgetTester tester, String key) {
  return tester.widget<TextField>(_key(key)).controller?.text ?? '';
}

String? _fieldError(WidgetTester tester, String key) {
  return tester.widget<TextField>(_key(key)).decoration?.errorText;
}

bool _fieldEnabled(WidgetTester tester, String key) {
  final TextField f = tester.widget<TextField>(_key(key));
  return f.enabled ?? true;
}

bool _buttonEnabled(WidgetTester tester, String key) {
  final Widget widget = tester.widget(_key(key));
  if (widget is FilledButton) return widget.onPressed != null;
  if (widget is OutlinedButton) return widget.onPressed != null;
  if (widget is TextButton) return widget.onPressed != null;
  if (widget is IconButton) return widget.onPressed != null;
  throw StateError('unsupported button $widget for $key');
}

bool _switchValue(WidgetTester tester, String key) {
  return tester.widget<Switch>(_key(key)).value;
}

bool _switchEnabled(WidgetTester tester, String key) {
  return tester.widget<Switch>(_key(key)).onChanged != null;
}

bool _chipSelected(WidgetTester tester, String key) {
  return tester.widget<ChoiceChip>(_key(key)).selected;
}

bool _dirtyVisible() =>
    _key('settings-transfer-dirty-indicator').evaluate().isNotEmpty;

bool _warningVisible() =>
    _key('settings-transfer-warning').evaluate().isNotEmpty;

String _buttonText(WidgetTester tester, String key) {
  final Finder text = find.descendant(
    of: _key(key),
    matching: find.byType(Text),
  );
  return tester.widget<Text>(text.first).data ?? '';
}

String _downloadThreadsKey = 'settings-transfer-download-threads-field';
String _downloadChunkKey = 'settings-transfer-download-chunk-size-field';
String _downloadRetriesKey = 'settings-transfer-download-retries-field';
String _uploadThreadsKey = 'settings-transfer-upload-threads-field';
String _uploadChunkKey = 'settings-transfer-upload-chunk-size-field';
String _uploadRetriesKey = 'settings-transfer-upload-retries-field';
String _skipHiddenKey = 'settings-transfer-upload-skip-hidden-switch';
String _skipRapidKey = 'settings-transfer-upload-skip-rapid-switch';
const String _resetButtonKey = 'settings-reset-recommended';
const String _resetDialogKey = 'settings-reset-recommended-dialog';
const String _resetConfirmKey = 'settings-reset-recommended-confirm';
const String _resetCancelKey = 'settings-reset-recommended-cancel';
const String _pickerButtonKey = 'settings-pick-download-dir';

void main() {
  group('Settings expanded fields rendering & editing', () {
    testWidgets(
      'new groups/fields/switches render defaults, localized ranges and reset button; picker button hidden when no picker injected',
      (tester) async {
        final FakeSettingsRepository repo = FakeSettingsRepository();
        await _openSettings(tester, repo: repo);
        expect(_key('settings-transfer-section'), findsOneWidget);
        expect(find.text('下载参数'), findsOneWidget);
        expect(find.text('上传参数'), findsOneWidget);
        expect(_fieldText(tester, _downloadThreadsKey), '8');
        expect(_fieldText(tester, _downloadChunkKey), '16');
        expect(_fieldText(tester, _downloadRetriesKey), '3');
        expect(_fieldText(tester, _uploadThreadsKey), '6');
        expect(_fieldText(tester, _uploadChunkKey), '4');
        expect(_fieldText(tester, _uploadRetriesKey), '3');
        expect(
          _fieldText(tester, 'settings-transfer-download-concurrency-field'),
          '3',
        );
        expect(
          _fieldText(tester, 'settings-transfer-upload-concurrency-field'),
          '2',
        );
        expect(
          _fieldText(tester, 'settings-transfer-dir-field'),
          r'D:\BaiduPCS\Downloads',
        );
        expect(_switchValue(tester, _skipHiddenKey), isFalse);
        expect(_switchValue(tester, _skipRapidKey), isFalse);
        expect(find.text('最大全局下载线程数'), findsOneWidget);
        expect(find.text('最大全局上传线程数'), findsOneWidget);
        expect(find.text('下载分片大小（MB）'), findsOneWidget);
        expect(find.text('上传分片大小（MB）'), findsOneWidget);
        expect(find.text('下载失败重试次数'), findsOneWidget);
        expect(find.text('上传失败重试次数'), findsOneWidget);
        expect(find.text('跳过隐藏文件'), findsOneWidget);
        expect(find.text('跳过秒传'), findsOneWidget);
        expect(find.text('范围 1–64'), findsNWidgets(2));
        expect(find.text('范围 1–32 MB'), findsOneWidget);
        expect(find.text('范围 4–32 MB'), findsOneWidget);
        expect(find.text('范围 0–100（0 表示不重试）'), findsNWidgets(2));
        expect(_key(_resetButtonKey), findsOneWidget);
        expect(_buttonEnabled(tester, _resetButtonKey), isTrue);
        expect(tester.widget(_key(_resetButtonKey)), isA<OutlinedButton>());
        expect(_buttonText(tester, _resetButtonKey), '恢复推荐配置');
        expect(_key(_pickerButtonKey), findsNothing);
        expect(_dirtyVisible(), isFalse);
        expect(_buttonEnabled(tester, 'settings-transfer-save'), isFalse);
        expect(_buttonEnabled(tester, 'settings-transfer-revert'), isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'editing all eight new fields marks dirty; save sends only whitelisted keys with new values and preserves unknown fields/read-only values; baseline clears dirty',
      (tester) async {
        final FakeSettingsRepository repo = FakeSettingsRepository();
        final Map<String, dynamic> original = defaultSettingsRawConfig();
        await _openSettings(tester, repo: repo);
        await _enterKey(tester, _downloadThreadsKey, '20');
        await _enterKey(tester, _downloadChunkKey, '10');
        await _enterKey(tester, _downloadRetriesKey, '5');
        await _enterKey(tester, _uploadThreadsKey, '14');
        await _enterKey(tester, _uploadChunkKey, '12');
        await _enterKey(tester, _uploadRetriesKey, '6');
        await _tapKey(tester, _skipHiddenKey);
        await _tapKey(tester, _skipRapidKey);
        expect(_switchValue(tester, _skipHiddenKey), isTrue);
        expect(_switchValue(tester, _skipRapidKey), isTrue);
        expect(_dirtyVisible(), isTrue);
        expect(_buttonEnabled(tester, 'settings-transfer-save'), isTrue);
        expect(_buttonEnabled(tester, 'settings-transfer-revert'), isTrue);
        await _tapKey(tester, 'settings-transfer-save');
        expect(repo.saveCalls, 1);
        expect(
          repo.loadCalls,
          1,
          reason: 'saving never reloads; uses submitted values',
        );
        final TransferStorageConfig saved = repo.savedConfigs.single;
        expect(saved.downloadMaxGlobalThreads, 20);
        expect(saved.downloadChunkSizeMb, 10);
        expect(saved.downloadMaxRetries, 5);
        expect(saved.uploadMaxGlobalThreads, 14);
        expect(saved.uploadChunkSizeMb, 12);
        expect(saved.uploadMaxRetries, 6);
        expect(saved.uploadSkipHiddenFiles, isTrue);
        expect(saved.uploadSkipRapidUpload, isTrue);
        // Existing five values remain at their baseline when not edited.
        expect(saved.downloadDir, r'D:\BaiduPCS\Downloads');
        expect(
          saved.downloadConflictStrategy,
          DownloadConflictStrategy.overwrite,
        );
        expect(
          saved.uploadConflictStrategy,
          UploadConflictStrategy.smartDedupe,
        );
        expect(saved.downloadMaxConcurrentTasks, 3);
        expect(saved.uploadMaxConcurrentTasks, 2);
        final Map<String, dynamic> sent =
            jsonDecode(repo.lastSavedConfigJson!) as Map<String, dynamic>;
        expect(sent['download']['max_global_threads'], 20);
        expect(sent['download']['chunk_size_mb'], 10);
        expect(sent['download']['max_retries'], 5);
        expect(sent['download']['max_concurrent_tasks'], 3);
        expect(sent['download']['download_dir'], r'D:\BaiduPCS\Downloads');
        expect(sent['download']['ask_each_time'], isTrue);
        expect(sent['download']['custom_download_flag'], 'keep-download-flag');
        expect(sent['upload']['max_global_threads'], 14);
        expect(sent['upload']['chunk_size_mb'], 12);
        expect(sent['upload']['max_retries'], 6);
        expect(sent['upload']['max_concurrent_tasks'], 2);
        expect(sent['upload']['skip_hidden_files'], isTrue);
        expect(sent['upload']['skip_rapid_upload'], isTrue);
        expect(sent['upload']['custom_upload_flag'], 42);
        expect(
          sent['conflict_strategy']['custom_conflict_note'],
          'keep-conflict-note',
        );
        for (final String key in <String>[
          'server',
          'network',
          'filesystem',
          'ui',
          'unknown_top_level',
        ]) {
          expect(sent[key], original[key], reason: 'preserved section $key');
        }
        expect(
          (sent['download'] as Map).keys.toSet(),
          (original['download'] as Map).keys.toSet(),
        );
        expect(
          (sent['upload'] as Map).keys.toSet(),
          (original['upload'] as Map).keys.toSet(),
        );
        expect(_dirtyVisible(), isFalse);
        expect(_buttonEnabled(tester, 'settings-transfer-save'), isFalse);
        expect(_buttonEnabled(tester, 'settings-transfer-revert'), isFalse);
        expect(_fieldText(tester, _downloadThreadsKey), '20');
        expect(_fieldText(tester, _downloadChunkKey), '10');
        expect(_fieldText(tester, _downloadRetriesKey), '5');
        expect(_fieldText(tester, _uploadThreadsKey), '14');
        expect(_fieldText(tester, _uploadChunkKey), '12');
        expect(_fieldText(tester, _uploadRetriesKey), '6');
        expect(_switchValue(tester, _skipHiddenKey), isTrue);
        expect(_switchValue(tester, _skipRapidKey), isTrue);
        expect(repo.currentConfig.downloadMaxGlobalThreads, 20);
        expect(repo.currentConfig.uploadSkipRapidUpload, isTrue);
        expect(repo.currentConfig.rawMap['network'], original['network']);
        expect(find.text('配置保存成功'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'revert restores all new fields and switches; reload discards unsaved new-field edits and restores persisted values',
      (tester) async {
        final FakeSettingsRepository repo = FakeSettingsRepository();
        await _openSettings(tester, repo: repo);
        // Revert after editing every new field/switch.
        await _enterKey(tester, _downloadThreadsKey, '64');
        await _enterKey(tester, _downloadChunkKey, '1');
        await _enterKey(tester, _downloadRetriesKey, '0');
        await _enterKey(tester, _uploadThreadsKey, '1');
        await _enterKey(tester, _uploadChunkKey, '32');
        await _enterKey(tester, _uploadRetriesKey, '100');
        await _tapKey(tester, _skipHiddenKey);
        await _tapKey(tester, _skipRapidKey);
        expect(_dirtyVisible(), isTrue);
        await _tapKey(tester, 'settings-transfer-revert');
        expect(_fieldText(tester, _downloadThreadsKey), '8');
        expect(_fieldText(tester, _downloadChunkKey), '16');
        expect(_fieldText(tester, _downloadRetriesKey), '3');
        expect(_fieldText(tester, _uploadThreadsKey), '6');
        expect(_fieldText(tester, _uploadChunkKey), '4');
        expect(_fieldText(tester, _uploadRetriesKey), '3');
        expect(_switchValue(tester, _skipHiddenKey), isFalse);
        expect(_switchValue(tester, _skipRapidKey), isFalse);
        expect(_dirtyVisible(), isFalse);
        expect(repo.saveCalls, 0);

        // Save a first change so reload has a persisted baseline to restore.
        await _enterKey(tester, _uploadRetriesKey, '9');
        await _tapKey(tester, 'settings-transfer-save');
        expect(repo.saveCalls, 1);
        expect(_fieldText(tester, _uploadRetriesKey), '9');
        // Edit new fields/switches then reload: edits discarded.
        await _enterKey(tester, _downloadThreadsKey, '33');
        await _enterKey(tester, _uploadChunkKey, '20');
        await _tapKey(tester, _skipHiddenKey);
        await _tapKey(tester, _skipRapidKey);
        expect(_dirtyVisible(), isTrue);
        await _tapKey(tester, 'settings-transfer-reload');
        expect(repo.loadCalls, 2);
        expect(_fieldText(tester, _downloadThreadsKey), '8');
        expect(_fieldText(tester, _uploadChunkKey), '4');
        expect(_fieldText(tester, _uploadRetriesKey), '9');
        expect(_switchValue(tester, _skipHiddenKey), isFalse);
        expect(_switchValue(tester, _skipRapidKey), isFalse);
        expect(_dirtyVisible(), isFalse);
        expect(_buttonEnabled(tester, 'settings-transfer-save'), isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Settings numeric local validation & save failures', () {
    testWidgets(
      'download new fields reject empty/non-numeric/zero/negative/over-limit with inline errors and no FFI call',
      (tester) async {
        final FakeSettingsRepository repo = FakeSettingsRepository();
        await _openSettings(tester, repo: repo);
        Future<void> expectInvalid(
          String key,
          List<String> values,
          String error,
        ) async {
          for (final String value in values) {
            await _enterKey(tester, key, value);
            expect(
              _dirtyVisible(),
              isTrue,
              reason: '$key=$value should be dirty',
            );
            await _tapKey(tester, 'settings-transfer-save');
            expect(
              repo.saveCalls,
              0,
              reason: 'invalid $key=$value must not save',
            );
            expect(
              _fieldError(tester, key),
              error,
              reason: '$key=$value error',
            );
            expect(_fieldText(tester, key), value, reason: 'input preserved');
          }
          await _tapKey(tester, 'settings-transfer-revert');
          expect(_fieldError(tester, key), isNull);
        }

        await expectInvalid(_downloadThreadsKey, <String>[
          '',
          'abc',
          '0',
          '-1',
          '65',
        ], '最大全局下载线程数必须为 1–64 的整数');
        await expectInvalid(_downloadChunkKey, <String>[
          '',
          '1.5',
          '0',
          '-2',
          '33',
        ], '下载分片大小必须为 1–32 的整数（MB）');
        await expectInvalid(_downloadRetriesKey, <String>[
          '',
          'x',
          '-1',
          '101',
        ], '下载失败重试次数必须为 0–100 的整数');
        expect(repo.saveCalls, 0);
        expect(_dirtyVisible(), isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'upload new fields reject empty/non-numeric/below-min/over-limit with inline errors and no FFI call',
      (tester) async {
        final FakeSettingsRepository repo = FakeSettingsRepository();
        await _openSettings(tester, repo: repo);
        Future<void> expectInvalid(
          String key,
          List<String> values,
          String error,
        ) async {
          for (final String value in values) {
            await _enterKey(tester, key, value);
            expect(
              _dirtyVisible(),
              isTrue,
              reason: '$key=$value should be dirty',
            );
            await _tapKey(tester, 'settings-transfer-save');
            expect(
              repo.saveCalls,
              0,
              reason: 'invalid $key=$value must not save',
            );
            expect(
              _fieldError(tester, key),
              error,
              reason: '$key=$value error',
            );
            expect(_fieldText(tester, key), value);
          }
          await _tapKey(tester, 'settings-transfer-revert');
        }

        await expectInvalid(_uploadThreadsKey, <String>[
          '',
          'abc',
          '0',
          '-3',
          '65',
        ], '最大全局上传线程数必须为 1–64 的整数');
        await expectInvalid(_uploadChunkKey, <String>[
          '',
          'z',
          '0',
          '3',
          '33',
        ], '上传分片大小必须为 4–32 的整数（MB）');
        await expectInvalid(_uploadRetriesKey, <String>[
          '',
          'NaN',
          '-1',
          '101',
        ], '上传失败重试次数必须为 0–100 的整数');
        expect(repo.saveCalls, 0);
        expect(_dirtyVisible(), isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'boundary-valid new values are accepted together and saved: threads 1/64, chunks lower/32, retries 0/100, switches true',
      (tester) async {
        final FakeSettingsRepository repo = FakeSettingsRepository();
        await _openSettings(tester, repo: repo);
        await _enterKey(tester, _downloadThreadsKey, '1');
        await _enterKey(tester, _downloadChunkKey, '1');
        await _enterKey(tester, _downloadRetriesKey, '0');
        await _enterKey(tester, _uploadThreadsKey, '64');
        await _enterKey(tester, _uploadChunkKey, '32');
        await _enterKey(tester, _uploadRetriesKey, '100');
        await _tapKey(tester, _skipHiddenKey);
        await _tapKey(tester, _skipRapidKey);
        await _tapKey(tester, 'settings-transfer-save');
        expect(repo.saveCalls, 1);
        expect(repo.savedConfigs.single.downloadMaxGlobalThreads, 1);
        expect(repo.savedConfigs.single.downloadChunkSizeMb, 1);
        expect(repo.savedConfigs.single.downloadMaxRetries, 0);
        expect(repo.savedConfigs.single.uploadMaxGlobalThreads, 64);
        expect(repo.savedConfigs.single.uploadChunkSizeMb, 32);
        expect(repo.savedConfigs.single.uploadMaxRetries, 100);
        expect(repo.savedConfigs.single.uploadSkipHiddenFiles, isTrue);
        expect(repo.savedConfigs.single.uploadSkipRapidUpload, isTrue);
        expect(_dirtyVisible(), isFalse);
        expect(_fieldError(tester, _downloadThreadsKey), isNull);
        expect(_fieldError(tester, _uploadChunkKey), isNull);
        expect(_fieldText(tester, _downloadRetriesKey), '0');
        expect(_fieldText(tester, _uploadRetriesKey), '100');
        expect(_switchValue(tester, _skipHiddenKey), isTrue);
        expect(_switchValue(tester, _skipRapidKey), isTrue);
        expect(find.text('配置保存成功'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'save failure keeps all new inputs/switches and dirty state, shows inline+SnackBar Core message; retry with same values succeeds',
      (tester) async {
        final FakeSettingsRepository repo = FakeSettingsRepository();
        await _openSettings(tester, repo: repo);
        await _enterKey(tester, _downloadThreadsKey, '25');
        await _enterKey(tester, _downloadChunkKey, '12');
        await _enterKey(tester, _downloadRetriesKey, '8');
        await _enterKey(tester, _uploadThreadsKey, '18');
        await _enterKey(tester, _uploadChunkKey, '20');
        await _enterKey(tester, _uploadRetriesKey, '7');
        await _tapKey(tester, _skipHiddenKey);
        await _tapKey(tester, _skipRapidKey);
        repo.saveError = const CoreException(
          code: 'readonly_mode',
          message: '只读模式禁止修改配置',
          retryable: false,
        );
        await _tapKey(tester, 'settings-transfer-save');
        expect(repo.saveCalls, 1);
        expect(_key('settings-transfer-save-error'), findsOneWidget);
        expect(
          tester.widget<Text>(_key('settings-transfer-save-error-text')).data,
          '只读模式禁止修改配置',
        );
        expect(find.text('只读模式禁止修改配置'), findsWidgets);
        expect(_dirtyVisible(), isTrue);
        expect(_buttonEnabled(tester, 'settings-transfer-save'), isTrue);
        expect(_buttonEnabled(tester, 'settings-transfer-revert'), isTrue);
        expect(_buttonEnabled(tester, 'settings-transfer-reload'), isTrue);
        expect(_fieldEnabled(tester, _downloadThreadsKey), isTrue);
        expect(_fieldText(tester, _downloadThreadsKey), '25');
        expect(_fieldText(tester, _downloadChunkKey), '12');
        expect(_fieldText(tester, _downloadRetriesKey), '8');
        expect(_fieldText(tester, _uploadThreadsKey), '18');
        expect(_fieldText(tester, _uploadChunkKey), '20');
        expect(_fieldText(tester, _uploadRetriesKey), '7');
        expect(_switchValue(tester, _skipHiddenKey), isTrue);
        expect(_switchValue(tester, _skipRapidKey), isTrue);
        expect(_switchEnabled(tester, _skipHiddenKey), isTrue);
        expect(repo.currentConfig.downloadMaxGlobalThreads, 8);
        // Retry (same inputs) succeeds.
        repo.saveError = null;
        await _tapKey(tester, 'settings-transfer-save');
        expect(repo.saveCalls, 2);
        expect(repo.savedConfigs.last.downloadMaxGlobalThreads, 25);
        expect(repo.savedConfigs.last.uploadSkipHiddenFiles, isTrue);
        expect(repo.savedConfigs.last.uploadSkipRapidUpload, isTrue);
        expect(_key('settings-transfer-save-error'), findsNothing);
        expect(_dirtyVisible(), isFalse);
        expect(find.text('配置保存成功'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'valid=false warning persists while editing other new fields/switches, then clears on a valid save and on reset',
      (tester) async {
        final FakeSettingsRepository repo = FakeSettingsRepository()
          ..saveResultOverride = const ConfigSaveResult(
            message: '配置保存成功',
            valid: false,
            exists: true,
            isWritable: true,
            isDirectory: true,
            isMount: false,
            validationMessage: '下载目录不可写，已保存配置',
            details: r'D:\BaiduPCS\Downloads',
          );
        await _openSettings(tester, repo: repo);
        await _enterKey(tester, _downloadThreadsKey, '20');
        await _tapKey(tester, 'settings-transfer-save');
        expect(repo.saveCalls, 1);
        expect(_warningVisible(), isTrue);
        expect(find.text('下载目录不可写，已保存配置'), findsOneWidget);
        expect(find.text('已保存，但有需要检查的警告'), findsOneWidget);
        expect(_dirtyVisible(), isFalse);
        expect(_fieldText(tester, _downloadThreadsKey), '20');
        // Editing another new field keeps the old directory warning.
        await _enterKey(tester, _uploadThreadsKey, '17');
        expect(_dirtyVisible(), isTrue);
        expect(_warningVisible(), isTrue);
        // Toggling a switch also keeps the warning; revert restores baseline+warning cleared per old behavior.
        await _tapKey(tester, _skipHiddenKey);
        expect(_warningVisible(), isTrue);
        await _tapKey(tester, 'settings-transfer-revert');
        expect(_fieldText(tester, _uploadThreadsKey), '6');
        expect(_switchValue(tester, _skipHiddenKey), isFalse);
        expect(_fieldText(tester, _downloadThreadsKey), '20');
        expect(_warningVisible(), isFalse);
        expect(_dirtyVisible(), isFalse);

        // Save warning again, edit a new field, then reset: warning + dirty clear.
        await _enterKey(tester, _uploadChunkKey, '12');
        await _tapKey(tester, 'settings-transfer-save');
        expect(repo.saveCalls, 2);
        expect(_warningVisible(), isTrue);
        await _enterKey(tester, _downloadRetriesKey, '9');
        await _tapKey(tester, _skipRapidKey);
        expect(_dirtyVisible(), isTrue);
        expect(_warningVisible(), isTrue);
        await _tapKey(tester, _resetButtonKey);
        expect(_key(_resetDialogKey), findsOneWidget);
        expect(find.textContaining('未保存的修改会丢失'), findsOneWidget);
        expect(find.textContaining('只读透传项'), findsOneWidget);
        expect(
          find.descendant(
            of: _key(_resetDialogKey),
            matching: find.textContaining('立即应用'),
          ),
          findsOneWidget,
        );
        await _tapKey(tester, _resetConfirmKey);
        expect(repo.resetCalls, 1);
        expect(_warningVisible(), isFalse);
        expect(_dirtyVisible(), isFalse);
        expect(_fieldText(tester, _downloadThreadsKey), '15');
        expect(_fieldText(tester, _uploadChunkKey), '4');
        expect(_fieldText(tester, _downloadRetriesKey), '3');
        expect(_switchValue(tester, _skipRapidKey), isFalse);
        expect(find.text('已恢复推荐配置并立即应用'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Settings reset to recommended', () {
    testWidgets(
      'reset button opens confirmation; cancel sends no request and keeps edits/dirty; confirm clears dirty/warning, applies full config and shows SnackBar',
      (tester) async {
        final FakeSettingsRepository repo = FakeSettingsRepository();
        await _openSettings(tester, repo: repo);
        await _enterKey(
          tester,
          'settings-transfer-dir-field',
          r'F:\Custom\Dir',
        );
        await _enterKey(tester, _downloadThreadsKey, '30');
        await _enterKey(tester, _downloadChunkKey, '20');
        await _enterKey(tester, _downloadRetriesKey, '9');
        await _enterKey(tester, _uploadThreadsKey, '30');
        await _enterKey(tester, _uploadChunkKey, '22');
        await _enterKey(tester, _uploadRetriesKey, '20');
        await _tapKey(tester, _skipHiddenKey);
        await _tapKey(tester, _skipRapidKey);
        await _tapKey(tester, 'settings-transfer-download-strategy-skip');
        await _tapKey(tester, 'settings-transfer-upload-strategy-auto_rename');
        await _enterKey(
          tester,
          'settings-transfer-download-concurrency-field',
          '10',
        );
        await _enterKey(
          tester,
          'settings-transfer-upload-concurrency-field',
          '9',
        );
        expect(_dirtyVisible(), isTrue);
        // Cancel path.
        await _tapKey(tester, _resetButtonKey);
        expect(_key(_resetDialogKey), findsOneWidget);
        expect(find.text('恢复推荐配置？'), findsOneWidget);
        expect(find.textContaining('未保存的修改会丢失'), findsOneWidget);
        expect(find.textContaining('只读透传项'), findsOneWidget);
        expect(_key(_resetCancelKey), findsOneWidget);
        await _tapKey(tester, _resetCancelKey);
        expect(_key(_resetDialogKey), findsNothing);
        expect(repo.resetCalls, 0);
        expect(_dirtyVisible(), isTrue);
        expect(
          _fieldText(tester, 'settings-transfer-dir-field'),
          r'F:\Custom\Dir',
        );
        expect(_fieldText(tester, _downloadThreadsKey), '30');
        expect(_fieldText(tester, _uploadChunkKey), '22');
        expect(_switchValue(tester, _skipHiddenKey), isTrue);
        // Confirm path.
        await _tapKey(tester, _resetButtonKey);
        await _tapKey(tester, _resetConfirmKey);
        expect(repo.resetCalls, 1);
        expect(find.text('已恢复推荐配置并立即应用'), findsOneWidget);
        expect(
          _fieldText(tester, 'settings-transfer-dir-field'),
          r'D:\BaiduPCS\Downloads',
        );
        expect(_fieldText(tester, _downloadThreadsKey), '15');
        expect(_fieldText(tester, _downloadChunkKey), '5');
        expect(_fieldText(tester, _downloadRetriesKey), '3');
        expect(_fieldText(tester, _uploadThreadsKey), '10');
        expect(_fieldText(tester, _uploadChunkKey), '4');
        expect(_fieldText(tester, _uploadRetriesKey), '3');
        expect(
          _fieldText(tester, 'settings-transfer-download-concurrency-field'),
          '5',
        );
        expect(
          _fieldText(tester, 'settings-transfer-upload-concurrency-field'),
          '5',
        );
        expect(_switchValue(tester, _skipHiddenKey), isFalse);
        expect(_switchValue(tester, _skipRapidKey), isFalse);
        expect(
          _chipSelected(
            tester,
            'settings-transfer-download-strategy-overwrite',
          ),
          isTrue,
        );
        expect(
          _chipSelected(
            tester,
            'settings-transfer-upload-strategy-smart_dedup',
          ),
          isTrue,
        );
        expect(_dirtyVisible(), isFalse);
        expect(_buttonEnabled(tester, 'settings-transfer-save'), isFalse);
        expect(_buttonEnabled(tester, 'settings-transfer-revert'), isFalse);
        expect(_buttonEnabled(tester, _resetButtonKey), isTrue);
        expect(_warningVisible(), isFalse);
        expect(repo.saveCalls, 0);
        expect(repo.loadCalls, 1);
        expect(repo.resetCalls, 1);
        // Read-only passthrough fields now follow the full returned recommended config:
        // save one new edit and inspect the sent JSON.
        await _enterKey(tester, _downloadThreadsKey, '16');
        await _tapKey(tester, 'settings-transfer-save');
        final Map<String, dynamic> sent =
            jsonDecode(repo.lastSavedConfigJson!) as Map<String, dynamic>;
        expect(sent['download']['max_global_threads'], 16);
        expect(sent['download']['chunk_size_mb'], 5);
        expect(
          sent['download']['custom_download_flag'],
          'recommended-download-flag',
        );
        expect(sent['server']['port'], 18888);
        expect(sent['unknown_top_level']['label'], '推荐配置默认透传值');
        expect(sent['download']['ask_each_time'], isTrue);
        expect(sent['download']['max_retries'], 3);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'reset confirm disables everything and ignores duplicate taps while loading; success updates baseline/inputs after latency',
      (tester) async {
        final FakeSettingsRepository repo = FakeSettingsRepository();
        await _openSettings(tester, repo: repo);
        await _enterKey(tester, _downloadThreadsKey, '40');
        await _tapKey(tester, _skipRapidKey);
        expect(_dirtyVisible(), isTrue);
        repo.latency = const Duration(milliseconds: 500);
        await _ensureVisible(tester, _key(_resetButtonKey));
        await tester.tap(_key(_resetButtonKey));
        await tester.pumpAndSettle();
        expect(_key(_resetDialogKey), findsOneWidget);
        await tester.tap(_key(_resetConfirmKey));
        await tester.pump();
        // Dialog dismissal + pending reset (500ms timer, two 100ms pumps).
        await tester.pump(const Duration(milliseconds: 250));
        expect(_key(_resetDialogKey), findsNothing);
        expect(repo.resetCalls, 1);
        expect(_buttonEnabled(tester, _resetButtonKey), isFalse);
        expect(
          tester
              .widget<Text>(
                find
                    .descendant(
                      of: _key(_resetButtonKey),
                      matching: find.byType(Text),
                    )
                    .first,
              )
              .data,
          '正在恢复推荐配置…',
        );
        expect(
          find.descendant(
            of: _key(_resetButtonKey),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        expect(_fieldEnabled(tester, 'settings-transfer-dir-field'), isFalse);
        expect(_fieldEnabled(tester, _downloadThreadsKey), isFalse);
        expect(_fieldEnabled(tester, _uploadChunkKey), isFalse);
        expect(_switchEnabled(tester, _skipHiddenKey), isFalse);
        expect(_switchEnabled(tester, _skipRapidKey), isFalse);
        expect(_buttonEnabled(tester, 'settings-transfer-save'), isFalse);
        expect(_buttonEnabled(tester, 'settings-transfer-revert'), isFalse);
        expect(_buttonEnabled(tester, 'settings-transfer-reload'), isFalse);
        expect(_buttonEnabled(tester, _resetButtonKey), isFalse);
        expect(
          _chipSelected(
            tester,
            'settings-transfer-download-strategy-overwrite',
          ),
          isTrue,
        );
        final ChoiceChip skipChip = tester.widget<ChoiceChip>(
          _key('settings-transfer-download-strategy-skip'),
        );
        expect(skipChip.onSelected, isNull);
        // Duplicate taps while busy must not start another reset.
        await tester.tap(_key(_resetButtonKey), warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 10));
        expect(repo.resetCalls, 1);
        // Input still shows the unsaved edit during loading.
        expect(_fieldText(tester, _downloadThreadsKey), '40');
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(repo.resetCalls, 1);
        expect(_dirtyVisible(), isFalse);
        expect(_fieldText(tester, _downloadThreadsKey), '15');
        expect(_switchValue(tester, _skipRapidKey), isFalse);
        expect(_fieldEnabled(tester, _downloadThreadsKey), isTrue);
        expect(_buttonEnabled(tester, _resetButtonKey), isTrue);
        expect(_buttonEnabled(tester, 'settings-transfer-save'), isFalse);
        expect(find.text('已恢复推荐配置并立即应用'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'reset failure keeps inputs/dirty/warning, shows inline+SnackBar Core message; retry succeeds and clears the reset error',
      (tester) async {
        final FakeSettingsRepository repo = FakeSettingsRepository()
          ..saveResultOverride = const ConfigSaveResult(
            message: '配置保存成功',
            valid: false,
            exists: true,
            isWritable: true,
            isDirectory: true,
            isMount: false,
            validationMessage: '下载目录告警保留',
            details: null,
          );
        await _openSettings(tester, repo: repo);
        // Establish a saved-with-warning baseline first.
        await _enterKey(tester, 'settings-transfer-dir-field', r'E:\Saved\Dir');
        await _tapKey(tester, 'settings-transfer-save');
        expect(_warningVisible(), isTrue);
        // Unsaved edits across new fields/switches.
        await _enterKey(tester, _downloadThreadsKey, '33');
        await _enterKey(tester, _uploadChunkKey, '18');
        await _tapKey(tester, _skipHiddenKey);
        expect(_dirtyVisible(), isTrue);
        repo.resetError = const CoreException(
          code: 'readonly_mode',
          message: '只读模式禁止恢复推荐配置',
          retryable: false,
        );
        await _tapKey(tester, _resetButtonKey);
        await _tapKey(tester, _resetConfirmKey);
        expect(repo.resetCalls, 1);
        expect(_key('settings-transfer-reset-error'), findsOneWidget);
        expect(
          tester.widget<Text>(_key('settings-transfer-reset-error-text')).data,
          '只读模式禁止恢复推荐配置',
        );
        expect(find.text('只读模式禁止恢复推荐配置'), findsWidgets);
        expect(_buttonEnabled(tester, _resetButtonKey), isTrue);
        expect(_dirtyVisible(), isTrue);
        expect(_warningVisible(), isTrue);
        expect(
          _fieldText(tester, 'settings-transfer-dir-field'),
          r'E:\Saved\Dir',
        );
        expect(_fieldText(tester, _downloadThreadsKey), '33');
        expect(_fieldText(tester, _uploadChunkKey), '18');
        expect(_switchValue(tester, _skipHiddenKey), isTrue);
        expect(_fieldEnabled(tester, _downloadThreadsKey), isTrue);
        expect(_switchEnabled(tester, _skipHiddenKey), isTrue);
        expect(_buttonEnabled(tester, 'settings-transfer-save'), isTrue);
        expect(_buttonEnabled(tester, 'settings-transfer-revert'), isTrue);
        expect(repo.currentConfig.downloadMaxGlobalThreads, 8);
        // Retry after clearing error.
        repo.resetError = null;
        await _tapKey(tester, _resetButtonKey);
        await _tapKey(tester, _resetConfirmKey);
        expect(repo.resetCalls, 2);
        expect(_key('settings-transfer-reset-error'), findsNothing);
        expect(_dirtyVisible(), isFalse);
        expect(_warningVisible(), isFalse);
        expect(_fieldText(tester, _downloadThreadsKey), '15');
        expect(_fieldText(tester, _uploadChunkKey), '4');
        expect(
          _fieldText(tester, 'settings-transfer-dir-field'),
          r'D:\BaiduPCS\Downloads',
        );
        expect(_switchValue(tester, _skipHiddenKey), isFalse);
        expect(find.text('已恢复推荐配置并立即应用'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Settings directory picker', () {
    testWidgets(
      'picker button only appears with injected picker; selecting trims/fills dir, marks dirty, no direct save; manual save sends picked path',
      (tester) async {
        int pickerCalls = 0;
        final FakeSettingsRepository repo = FakeSettingsRepository();
        await _openSettings(
          tester,
          repo: repo,
          picker: () async {
            pickerCalls++;
            return '  E:\\Picked\\Shared Folder  ';
          },
        );
        expect(_key(_pickerButtonKey), findsOneWidget);
        expect(tester.widget(_key(_pickerButtonKey)), isA<OutlinedButton>());
        expect(_buttonEnabled(tester, _pickerButtonKey), isTrue);
        expect(_buttonText(tester, _pickerButtonKey).trim(), isNotEmpty);
        expect(_dirtyVisible(), isFalse);
        expect(repo.saveCalls, 0);
        await _tapKey(tester, _pickerButtonKey);
        expect(pickerCalls, 1);
        expect(repo.saveCalls, 0, reason: 'picking never saves directly');
        expect(
          repo.loadCalls,
          1,
          reason: 'picking never reloads/replaces baseline',
        );
        expect(
          _fieldText(tester, 'settings-transfer-dir-field'),
          r'E:\Picked\Shared Folder',
        );
        expect(_dirtyVisible(), isTrue);
        expect(_buttonEnabled(tester, 'settings-transfer-save'), isTrue);
        expect(_buttonEnabled(tester, 'settings-transfer-revert'), isTrue);
        expect(_fieldError(tester, 'settings-transfer-dir-field'), isNull);
        // Cancel/undo still restores the loaded dir without any FFI call.
        await _tapKey(tester, 'settings-transfer-revert');
        expect(
          _fieldText(tester, 'settings-transfer-dir-field'),
          r'D:\BaiduPCS\Downloads',
        );
        expect(_dirtyVisible(), isFalse);
        expect(repo.saveCalls, 0);
        // Pick again and manually save: the picked trimmed path is sent.
        await _tapKey(tester, _pickerButtonKey);
        expect(pickerCalls, 2);
        expect(_dirtyVisible(), isTrue);
        await _tapKey(tester, 'settings-transfer-save');
        expect(repo.saveCalls, 1);
        expect(
          repo.savedConfigs.single.downloadDir,
          r'E:\Picked\Shared Folder',
        );
        final Map<String, dynamic> sent =
            jsonDecode(repo.lastSavedConfigJson!) as Map<String, dynamic>;
        expect(sent['download']['download_dir'], r'E:\Picked\Shared Folder');
        expect(sent['download']['custom_download_flag'], 'keep-download-flag');
        expect(_dirtyVisible(), isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'picker cancel/null, whitespace and throwing callback keep original dir/dirty state, show SnackBar on error and never touch save',
      (tester) async {
        String? result;
        Object? error;
        int pickerCalls = 0;
        final FakeSettingsRepository repo = FakeSettingsRepository();
        await _openSettings(
          tester,
          repo: repo,
          picker: () async {
            pickerCalls++;
            if (error != null) throw error;
            return result;
          },
        );
        // Clean baseline: cancel leaves input and dirty unchanged.
        result = null;
        await _tapKey(tester, _pickerButtonKey);
        expect(pickerCalls, 1);
        expect(
          _fieldText(tester, 'settings-transfer-dir-field'),
          r'D:\BaiduPCS\Downloads',
        );
        expect(_dirtyVisible(), isFalse);
        expect(repo.saveCalls, 0);
        // Whitespace-only selection is ignored like cancel.
        result = '   \n';
        await _tapKey(tester, _pickerButtonKey);
        expect(pickerCalls, 2);
        expect(
          _fieldText(tester, 'settings-transfer-dir-field'),
          r'D:\BaiduPCS\Downloads',
        );
        expect(_dirtyVisible(), isFalse);
        // Dirty from another new field; cancel keeps that dirty state.
        await _enterKey(tester, _downloadThreadsKey, '22');
        result = null;
        await _tapKey(tester, _pickerButtonKey);
        expect(pickerCalls, 3);
        expect(_fieldText(tester, _downloadThreadsKey), '22');
        expect(_dirtyVisible(), isTrue);
        // Picker exception: SnackBar localized, original dir and dirty/input preserved.
        error = StateError('permission denied by fake native picker');
        await _tapKey(tester, _pickerButtonKey);
        expect(pickerCalls, 4);
        expect(find.text('无法打开目录选择器，请检查系统权限或直接输入路径'), findsOneWidget);
        expect(
          _fieldText(tester, 'settings-transfer-dir-field'),
          r'D:\BaiduPCS\Downloads',
        );
        expect(_fieldText(tester, _downloadThreadsKey), '22');
        expect(_dirtyVisible(), isTrue);
        expect(_buttonEnabled(tester, _pickerButtonKey), isTrue);
        expect(_buttonEnabled(tester, 'settings-transfer-save'), isTrue);
        expect(_fieldEnabled(tester, 'settings-transfer-dir-field'), isTrue);
        expect(repo.saveCalls, 0);
        // After error, picking a valid path still works.
        error = null;
        result = r'  G:\After\Error  ';
        await _tapKey(tester, _pickerButtonKey);
        expect(pickerCalls, 5);
        expect(
          _fieldText(tester, 'settings-transfer-dir-field'),
          r'G:\After\Error',
        );
        expect(_dirtyVisible(), isTrue);
        expect(repo.saveCalls, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'picker loading disables controls and ignores duplicate taps until the completer resolves; selected path marks dirty after',
      (tester) async {
        final Completer<String?> completer = Completer<String?>();
        int pickerCalls = 0;
        final FakeSettingsRepository repo = FakeSettingsRepository();
        await _openSettings(
          tester,
          repo: repo,
          picker: () {
            pickerCalls++;
            return completer.future;
          },
        );
        await _ensureVisible(tester, _key(_pickerButtonKey));
        await tester.tap(_key(_pickerButtonKey));
        await tester.pump();
        expect(pickerCalls, 1);
        expect(_buttonEnabled(tester, _pickerButtonKey), isFalse);
        expect(_fieldEnabled(tester, 'settings-transfer-dir-field'), isFalse);
        expect(_fieldEnabled(tester, _downloadThreadsKey), isFalse);
        expect(_fieldEnabled(tester, _uploadChunkKey), isFalse);
        expect(_switchEnabled(tester, _skipHiddenKey), isFalse);
        expect(_switchEnabled(tester, _skipRapidKey), isFalse);
        expect(_buttonEnabled(tester, 'settings-transfer-save'), isFalse);
        expect(_buttonEnabled(tester, 'settings-transfer-revert'), isFalse);
        expect(_buttonEnabled(tester, 'settings-transfer-reload'), isFalse);
        expect(_buttonEnabled(tester, _resetButtonKey), isFalse);
        expect(
          tester
              .widget<ChoiceChip>(
                _key('settings-transfer-upload-strategy-overwrite'),
              )
              .onSelected,
          isNull,
        );
        expect(
          tester
              .widget<Text>(
                find
                    .descendant(
                      of: _key(_pickerButtonKey),
                      matching: find.byType(Text),
                    )
                    .first,
              )
              .data,
          '正在选择…',
        );
        expect(
          find.descendant(
            of: _key(_pickerButtonKey),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        // Duplicate taps while picking are ignored.
        await tester.tap(_key(_pickerButtonKey), warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 20));
        expect(pickerCalls, 1);
        expect(repo.saveCalls, 0);
        // Original value remains until the picker resolves.
        expect(
          _fieldText(tester, 'settings-transfer-dir-field'),
          r'D:\BaiduPCS\Downloads',
        );
        completer.complete(r'  H:\Resolved\Folder  ');
        await tester.pumpAndSettle();
        expect(pickerCalls, 1);
        expect(
          _fieldText(tester, 'settings-transfer-dir-field'),
          r'H:\Resolved\Folder',
        );
        expect(_dirtyVisible(), isTrue);
        expect(_fieldEnabled(tester, 'settings-transfer-dir-field'), isTrue);
        expect(_buttonEnabled(tester, _pickerButtonKey), isTrue);
        expect(_buttonEnabled(tester, 'settings-transfer-save'), isTrue);
        expect(_buttonEnabled(tester, _resetButtonKey), isTrue);
        expect(repo.saveCalls, 0);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Settings expanded layout', () {
    testWidgets(
      'phone 400x860 with picker shows new groups/fields/switches without overflow; invalid range inline, reset dialog usable, valid save works',
      (tester) async {
        final FakeSettingsRepository repo = FakeSettingsRepository();
        await _openSettings(
          tester,
          repo: repo,
          size: const Size(400, 860),
          picker: () async => r'I:\Phone\Picked',
        );
        expect(_key('settings-transfer-section'), findsOneWidget);
        expect(_key(_pickerButtonKey), findsOneWidget);
        expect(tester.takeException(), isNull);

        // All new fields/switch keys are reachable in the narrow layout.
        for (final String key in <String>[
          _downloadThreadsKey,
          _downloadChunkKey,
          _downloadRetriesKey,
          _uploadThreadsKey,
          _uploadChunkKey,
          _uploadRetriesKey,
          _skipHiddenKey,
          _skipRapidKey,
        ]) {
          await _ensureVisible(tester, _key(key));
          expect(_key(key), findsOneWidget);
          expect(
            tester.takeException(),
            isNull,
            reason: 'phone layout at $key',
          );
        }
        // Picker layout on phone: selecting fills the field.
        await _tapKey(tester, _pickerButtonKey);
        expect(
          _fieldText(tester, 'settings-transfer-dir-field'),
          r'I:\Phone\Picked',
        );
        expect(_dirtyVisible(), isTrue);
        expect(tester.takeException(), isNull);
        // Invalid new field inline error at phone width (no overflow with range/error text).
        await _enterKey(tester, _downloadThreadsKey, '65');
        await _enterKey(tester, _uploadChunkKey, '3');
        await _tapKey(tester, 'settings-transfer-save');
        expect(repo.saveCalls, 0);
        expect(
          _fieldError(tester, _downloadThreadsKey),
          '最大全局下载线程数必须为 1–64 的整数',
        );
        expect(_fieldError(tester, _uploadChunkKey), '上传分片大小必须为 4–32 的整数（MB）');
        expect(tester.takeException(), isNull);
        // Fix values, toggle switches, save successfully on phone.
        await _enterKey(tester, _downloadThreadsKey, '4');
        await _enterKey(tester, _uploadChunkKey, '24');
        await _tapKey(tester, _skipHiddenKey);
        await _tapKey(tester, _skipRapidKey);
        await _tapKey(tester, 'settings-transfer-save');
        expect(repo.saveCalls, 1);
        expect(repo.savedConfigs.single.downloadDir, r'I:\Phone\Picked');
        expect(repo.savedConfigs.single.downloadMaxGlobalThreads, 4);
        expect(repo.savedConfigs.single.uploadChunkSizeMb, 24);
        expect(repo.savedConfigs.single.uploadSkipHiddenFiles, isTrue);
        expect(repo.savedConfigs.single.uploadSkipRapidUpload, isTrue);
        expect(_dirtyVisible(), isFalse);
        expect(tester.takeException(), isNull);
        // Reset dialog + confirm fits and works on phone.
        await _enterKey(tester, _uploadRetriesKey, '80');
        expect(_dirtyVisible(), isTrue);
        await _tapKey(tester, _resetButtonKey);
        expect(_key(_resetDialogKey), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _ensureVisible(tester, _key(_resetConfirmKey));
        expect(_key(_resetConfirmKey), findsOneWidget);
        await tester.tap(_key(_resetConfirmKey));
        await tester.pumpAndSettle();
        expect(repo.resetCalls, 1);
        expect(_dirtyVisible(), isFalse);
        expect(_fieldText(tester, _uploadRetriesKey), '3');
        expect(_fieldText(tester, _downloadThreadsKey), '15');
        expect(
          _fieldText(tester, 'settings-transfer-dir-field'),
          r'D:\BaiduPCS\Downloads',
        );
        expect(find.text('已恢复推荐配置并立即应用'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'English locale renders new labels/ranges/reset/picker labels and validation messages',
      (tester) async {
        final FakeSettingsRepository repo = FakeSettingsRepository();
        await _openSettings(
          tester,
          repo: repo,
          preferences: const AppPreferences(locale: AppLocalePreference.en),
          picker: () async => null,
        );
        expect(find.text('Download settings'), findsOneWidget);
        expect(find.text('Upload settings'), findsOneWidget);
        expect(find.text('Max global download threads'), findsOneWidget);
        expect(find.text('Max global upload threads'), findsOneWidget);
        expect(find.text('Download chunk size (MB)'), findsOneWidget);
        expect(find.text('Upload chunk size (MB)'), findsOneWidget);
        expect(find.text('Download retries'), findsOneWidget);
        expect(find.text('Upload retries'), findsOneWidget);
        expect(find.text('Skip hidden files'), findsOneWidget);
        expect(find.text('Skip rapid upload'), findsOneWidget);
        expect(find.text('Range 1–64'), findsNWidgets(2));
        expect(find.text('Range 1–32 MB'), findsOneWidget);
        expect(find.text('Range 4–32 MB'), findsOneWidget);
        expect(find.text('Restore recommended'), findsOneWidget);
        expect(find.text('Choose folder…'), findsOneWidget);
        await _enterKey(tester, _uploadThreadsKey, '65');
        await _tapKey(tester, 'settings-transfer-save');
        expect(repo.saveCalls, 0);
        expect(
          find.text(
            'Max global upload threads must be an integer from 1 to 64',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
