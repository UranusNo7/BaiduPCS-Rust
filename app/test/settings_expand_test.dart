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

bool _dirtyVisible() => _key(_dirtyKey).evaluate().isNotEmpty;

bool _warningVisible() => _key(_warningKey).evaluate().isNotEmpty;

String _buttonText(WidgetTester tester, String key) {
  final Finder text = find.descendant(
    of: _key(key),
    matching: find.byType(Text),
  );
  return tester.widget<Text>(text.first).data ?? '';
}

const String _dirKey = 'settings-transfer-dir-field';
const String _skipHiddenKey = 'settings-transfer-upload-skip-hidden-switch';
const String _skipRapidKey = 'settings-transfer-upload-skip-rapid-switch';
const String _saveKey = 'settings-transfer-save';
const String _revertKey = 'settings-transfer-revert';
const String _reloadKey = 'settings-transfer-reload';
const String _dirtyKey = 'settings-transfer-dirty-indicator';
const String _warningKey = 'settings-transfer-warning';
const String _resetButtonKey = 'settings-reset-recommended';
const String _resetDialogKey = 'settings-reset-recommended-dialog';
const String _resetConfirmKey = 'settings-reset-recommended-confirm';
const String _resetCancelKey = 'settings-reset-recommended-cancel';
const String _pickerButtonKey = 'settings-pick-download-dir';

const List<String> _hiddenLegacyKeys = <String>[
  'settings-transfer-download-concurrency-field',
  'settings-transfer-download-threads-field',
  'settings-transfer-download-chunk-size-field',
  'settings-transfer-download-retries-field',
  'settings-transfer-upload-concurrency-field',
  'settings-transfer-upload-threads-field',
  'settings-transfer-upload-chunk-size-field',
  'settings-transfer-upload-retries-field',
  'settings-transfer-download-strategy-overwrite',
  'settings-transfer-download-strategy-skip',
  'settings-transfer-download-strategy-auto_rename',
  'settings-transfer-upload-strategy-smart_dedup',
  'settings-transfer-upload-strategy-auto_rename',
  'settings-transfer-upload-strategy-overwrite',
];

Map<String, dynamic> _rawWithLegacyHiddenConfig({
  bool unknownConflictPolicies = false,
}) {
  final Map<String, dynamic> raw = defaultSettingsRawConfig();
  final Map<String, dynamic> download = raw['download'] as Map<String, dynamic>;
  download['max_concurrent_tasks'] = 4;
  download['max_global_threads'] = 11;
  download['chunk_size_mb'] = 9;
  download['max_retries'] = 7;
  final Map<String, dynamic> upload = raw['upload'] as Map<String, dynamic>;
  upload['max_concurrent_tasks'] = 6;
  upload['max_global_threads'] = 13;
  upload['chunk_size_mb'] = 8;
  upload['max_retries'] = 9;
  final Map<String, dynamic> conflict =
      raw['conflict_strategy'] as Map<String, dynamic>;
  conflict['default_download_strategy'] = unknownConflictPolicies
      ? 'future_download_policy'
      : 'skip';
  conflict['default_upload_strategy'] = unknownConflictPolicies
      ? 'future_upload_policy'
      : 'auto_rename';
  return raw;
}

/// Mirrors Core's reset: only the recommended download parameters change;
/// the saved directory, upload switches, conflict strategies and every other
/// field keep their persisted values.
Map<String, dynamic> _recommendedKeepingVisibleState(
  Map<String, dynamic> current,
) {
  final Map<String, dynamic> config = (jsonDecode(jsonEncode(current)) as Map)
      .cast<String, dynamic>();
  final Map<String, dynamic> download =
      config['download'] as Map<String, dynamic>;
  download['max_global_threads'] = kDefaultDownloadMaxGlobalThreads;
  download['chunk_size_mb'] = kDefaultDownloadChunkSizeMb;
  download['max_concurrent_tasks'] = 5;
  return config;
}

void _useRecommendedBasedOnCurrent(FakeSettingsRepository repo) {
  repo.setRecommendedRawConfig(
    _recommendedKeepingVisibleState(
      jsonDecode(repo.rawJson) as Map<String, dynamic>,
    ),
  );
}

void _expectHiddenLegacyAbsent(WidgetTester tester) {
  for (final String key in _hiddenLegacyKeys) {
    expect(_key(key), findsNothing, reason: 'hidden legacy control $key');
  }
}

void _expectOnlyVisibleTransferControls(WidgetTester tester) {
  final Finder section = _key('settings-transfer-section');
  expect(
    find.descendant(of: section, matching: find.byType(TextField)),
    findsOneWidget,
  );
  expect(
    find.descendant(of: section, matching: find.byType(Switch)),
    findsNWidgets(2),
  );
  expect(
    find.descendant(of: section, matching: find.byType(ChoiceChip)),
    findsNothing,
  );
  _expectHiddenLegacyAbsent(tester);
}

void main() {
  group('Settings visible controls rendering & editing', () {
    testWidgets(
      'legacy numeric inputs and conflict strategy chips are absent; directory, upload switches and reset render defaults; picker hidden when not injected',
      (tester) async {
        final FakeSettingsRepository repo = FakeSettingsRepository();
        await _openSettings(tester, repo: repo);
        expect(_key('settings-transfer-section'), findsOneWidget);
        expect(find.text('上传选项'), findsOneWidget);
        expect(find.text('跳过隐藏文件'), findsOneWidget);
        expect(find.text('跳过秒传'), findsOneWidget);
        expect(find.text('下载参数'), findsNothing);
        expect(find.text('上传参数'), findsNothing);
        expect(find.text('默认下载冲突策略'), findsNothing);
        expect(find.text('最大同时下载任务数'), findsNothing);
        _expectOnlyVisibleTransferControls(tester);
        expect(_fieldText(tester, _dirKey), r'D:\BaiduPCS\Downloads');
        expect(_switchValue(tester, _skipHiddenKey), isFalse);
        expect(_switchValue(tester, _skipRapidKey), isFalse);
        expect(_switchEnabled(tester, _skipHiddenKey), isTrue);
        expect(_switchEnabled(tester, _skipRapidKey), isTrue);
        expect(_key(_resetButtonKey), findsOneWidget);
        expect(_buttonEnabled(tester, _resetButtonKey), isTrue);
        expect(tester.widget(_key(_resetButtonKey)), isA<OutlinedButton>());
        expect(_buttonText(tester, _resetButtonKey), '恢复推荐配置');
        expect(_key(_pickerButtonKey), findsNothing);
        expect(_dirtyVisible(), isFalse);
        expect(_buttonEnabled(tester, _saveKey), isFalse);
        expect(_buttonEnabled(tester, _revertKey), isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'editing directory and both switches marks dirty; save sends visible values only while hidden legacy numbers, newer conflict policies and unknown fields survive; baseline clears dirty',
      (tester) async {
        final Map<String, dynamic> original = _rawWithLegacyHiddenConfig(
          unknownConflictPolicies: true,
        );
        final FakeSettingsRepository repo = FakeSettingsRepository(
          rawConfig: original,
        );
        await _openSettings(tester, repo: repo);
        await _enterKey(tester, _dirKey, r'F:\New Downloads\目录');
        await _tapKey(tester, _skipHiddenKey);
        await _tapKey(tester, _skipRapidKey);
        expect(_switchValue(tester, _skipHiddenKey), isTrue);
        expect(_switchValue(tester, _skipRapidKey), isTrue);
        expect(_dirtyVisible(), isTrue);
        expect(_buttonEnabled(tester, _saveKey), isTrue);
        expect(_buttonEnabled(tester, _revertKey), isTrue);
        await _tapKey(tester, _saveKey);
        expect(repo.saveCalls, 1);
        expect(
          repo.loadCalls,
          1,
          reason: 'saving never reloads; uses submitted values',
        );
        final TransferStorageConfig saved = repo.savedConfigs.single;
        expect(saved.downloadDir, r'F:\New Downloads\目录');
        expect(saved.uploadSkipHiddenFiles, isTrue);
        expect(saved.uploadSkipRapidUpload, isTrue);
        expect(saved.downloadMaxConcurrentTasks, 4);
        expect(saved.downloadMaxGlobalThreads, 11);
        expect(saved.downloadChunkSizeMb, 9);
        expect(saved.downloadMaxRetries, 7);
        expect(saved.uploadMaxConcurrentTasks, 6);
        expect(saved.uploadMaxGlobalThreads, 13);
        expect(saved.uploadChunkSizeMb, 8);
        expect(saved.uploadMaxRetries, 9);
        final Map<String, dynamic> sent =
            jsonDecode(repo.lastSavedConfigJson!) as Map<String, dynamic>;
        expect(sent['download']['download_dir'], r'F:\New Downloads\目录');
        expect(sent['upload']['skip_hidden_files'], isTrue);
        expect(sent['upload']['skip_rapid_upload'], isTrue);
        expect(sent['download']['max_concurrent_tasks'], 4);
        expect(sent['download']['max_global_threads'], 11);
        expect(sent['download']['chunk_size_mb'], 9);
        expect(sent['download']['max_retries'], 7);
        expect(sent['upload']['max_concurrent_tasks'], 6);
        expect(sent['upload']['max_global_threads'], 13);
        expect(sent['upload']['chunk_size_mb'], 8);
        expect(sent['upload']['max_retries'], 9);
        expect(
          sent['conflict_strategy']['default_download_strategy'],
          'future_download_policy',
        );
        expect(
          sent['conflict_strategy']['default_upload_strategy'],
          'future_upload_policy',
        );
        expect(sent['download']['custom_download_flag'], 'keep-download-flag');
        expect(sent['download']['ask_each_time'], isTrue);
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
        expect(_buttonEnabled(tester, _saveKey), isFalse);
        expect(_buttonEnabled(tester, _revertKey), isFalse);
        expect(_fieldText(tester, _dirKey), r'F:\New Downloads\目录');
        expect(_switchValue(tester, _skipHiddenKey), isTrue);
        expect(_switchValue(tester, _skipRapidKey), isTrue);
        expect(repo.currentConfig.downloadMaxGlobalThreads, 11);
        expect(repo.currentConfig.downloadMaxConcurrentTasks, 4);
        expect(repo.currentConfig.uploadSkipRapidUpload, isTrue);
        expect(
          repo.currentConfig.rawMap['conflict_strategy'],
          original['conflict_strategy'],
        );
        expect(repo.currentConfig.rawMap['network'], original['network']);
        expect(
          repo.currentConfig.rawMap['unknown_top_level'],
          original['unknown_top_level'],
        );
        expect(find.text('配置保存成功'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'saving only one upload switch keeps the directory, the other switch and every hidden legacy value untouched',
      (tester) async {
        final Map<String, dynamic> original = _rawWithLegacyHiddenConfig();
        final FakeSettingsRepository repo = FakeSettingsRepository(
          rawConfig: original,
        );
        await _openSettings(tester, repo: repo);
        await _tapKey(tester, _skipRapidKey);
        expect(_switchValue(tester, _skipHiddenKey), isFalse);
        expect(_switchValue(tester, _skipRapidKey), isTrue);
        expect(_dirtyVisible(), isTrue);
        await _tapKey(tester, _saveKey);
        expect(repo.saveCalls, 1);
        final TransferStorageConfig saved = repo.savedConfigs.single;
        expect(saved.downloadDir, r'D:\BaiduPCS\Downloads');
        expect(saved.uploadSkipHiddenFiles, isFalse);
        expect(saved.uploadSkipRapidUpload, isTrue);
        expect(saved.downloadMaxConcurrentTasks, 4);
        expect(saved.downloadMaxGlobalThreads, 11);
        expect(saved.downloadChunkSizeMb, 9);
        expect(saved.downloadMaxRetries, 7);
        expect(saved.uploadMaxConcurrentTasks, 6);
        expect(saved.uploadMaxGlobalThreads, 13);
        expect(saved.uploadChunkSizeMb, 8);
        expect(saved.uploadMaxRetries, 9);
        expect(saved.downloadConflictStrategy, DownloadConflictStrategy.skip);
        expect(saved.uploadConflictStrategy, UploadConflictStrategy.autoRename);
        final Map<String, dynamic> sent =
            jsonDecode(repo.lastSavedConfigJson!) as Map<String, dynamic>;
        expect(sent['download']['download_dir'], r'D:\BaiduPCS\Downloads');
        expect(sent['upload']['skip_hidden_files'], isFalse);
        expect(sent['upload']['skip_rapid_upload'], isTrue);
        expect(sent['download']['max_concurrent_tasks'], 4);
        expect(sent['download']['max_global_threads'], 11);
        expect(sent['download']['chunk_size_mb'], 9);
        expect(sent['download']['max_retries'], 7);
        expect(sent['upload']['max_concurrent_tasks'], 6);
        expect(sent['upload']['max_global_threads'], 13);
        expect(sent['upload']['chunk_size_mb'], 8);
        expect(sent['upload']['max_retries'], 9);
        expect(sent['conflict_strategy']['default_download_strategy'], 'skip');
        expect(
          sent['conflict_strategy']['default_upload_strategy'],
          'auto_rename',
        );
        expect(sent['download']['custom_download_flag'], 'keep-download-flag');
        expect(sent['upload']['custom_upload_flag'], 42);
        expect(
          sent['conflict_strategy']['custom_conflict_note'],
          'keep-conflict-note',
        );
        expect(_dirtyVisible(), isFalse);
        expect(_buttonEnabled(tester, _saveKey), isFalse);
        expect(_buttonEnabled(tester, _revertKey), isFalse);
        expect(
          repo.currentConfig.downloadConflictStrategy,
          DownloadConflictStrategy.skip,
        );
        expect(
          repo.currentConfig.uploadConflictStrategy,
          UploadConflictStrategy.autoRename,
        );
        expect(find.text('配置保存成功'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'revert restores directory and switches; reload discards unsaved edits and restores persisted values',
      (tester) async {
        final FakeSettingsRepository repo = FakeSettingsRepository();
        await _openSettings(tester, repo: repo);
        // Revert after editing visible fields.
        await _enterKey(tester, _dirKey, r'X:\Edited');
        await _tapKey(tester, _skipHiddenKey);
        expect(_switchValue(tester, _skipHiddenKey), isTrue);
        expect(_dirtyVisible(), isTrue);
        await _tapKey(tester, _revertKey);
        expect(_fieldText(tester, _dirKey), r'D:\BaiduPCS\Downloads');
        expect(_switchValue(tester, _skipHiddenKey), isFalse);
        expect(_switchValue(tester, _skipRapidKey), isFalse);
        expect(_dirtyVisible(), isFalse);
        expect(repo.saveCalls, 0);

        // Save a first change so reload has a persisted baseline to restore.
        await _enterKey(tester, _dirKey, r'E:\Saved\Dir');
        await _tapKey(tester, _skipHiddenKey);
        await _tapKey(tester, _saveKey);
        expect(repo.saveCalls, 1);
        expect(_fieldText(tester, _dirKey), r'E:\Saved\Dir');
        expect(_switchValue(tester, _skipHiddenKey), isTrue);
        expect(_switchValue(tester, _skipRapidKey), isFalse);
        expect(repo.currentConfig.downloadMaxGlobalThreads, 8);
        // Edit visible fields then reload: edits discarded.
        await _enterKey(tester, _dirKey, r'E:\Unsaved');
        await _tapKey(tester, _skipRapidKey);
        await _tapKey(tester, _skipHiddenKey);
        expect(_switchValue(tester, _skipHiddenKey), isFalse);
        expect(_switchValue(tester, _skipRapidKey), isTrue);
        expect(_dirtyVisible(), isTrue);
        await _tapKey(tester, _reloadKey);
        expect(repo.loadCalls, 2);
        expect(_fieldText(tester, _dirKey), r'E:\Saved\Dir');
        expect(_switchValue(tester, _skipHiddenKey), isTrue);
        expect(_switchValue(tester, _skipRapidKey), isFalse);
        expect(_dirtyVisible(), isFalse);
        expect(_buttonEnabled(tester, _saveKey), isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Settings save failures & warnings', () {
    testWidgets(
      'save failure keeps directory and switch inputs and dirty state, shows inline+SnackBar Core message; retry with same values succeeds without touching hidden config',
      (tester) async {
        final FakeSettingsRepository repo = FakeSettingsRepository();
        await _openSettings(tester, repo: repo);
        final String beforeJson = repo.rawJson;
        await _enterKey(tester, _dirKey, r'E:\Keep\Downloads');
        await _tapKey(tester, _skipHiddenKey);
        await _tapKey(tester, _skipRapidKey);
        repo.saveError = const CoreException(
          code: 'readonly_mode',
          message: '只读模式禁止修改配置',
          retryable: false,
        );
        await _tapKey(tester, _saveKey);
        expect(repo.saveCalls, 1);
        expect(_key('settings-transfer-save-error'), findsOneWidget);
        expect(
          tester.widget<Text>(_key('settings-transfer-save-error-text')).data,
          '只读模式禁止修改配置',
        );
        expect(find.text('只读模式禁止修改配置'), findsWidgets);
        expect(_dirtyVisible(), isTrue);
        expect(_buttonEnabled(tester, _saveKey), isTrue);
        expect(_buttonEnabled(tester, _revertKey), isTrue);
        expect(_buttonEnabled(tester, _reloadKey), isTrue);
        expect(_fieldEnabled(tester, _dirKey), isTrue);
        expect(_switchEnabled(tester, _skipHiddenKey), isTrue);
        expect(_fieldText(tester, _dirKey), r'E:\Keep\Downloads');
        expect(_switchValue(tester, _skipHiddenKey), isTrue);
        expect(_switchValue(tester, _skipRapidKey), isTrue);
        expect(repo.rawJson, beforeJson);
        expect(repo.currentConfig.downloadMaxGlobalThreads, 8);
        // Retry (same inputs) succeeds.
        repo.saveError = null;
        await _tapKey(tester, _saveKey);
        expect(repo.saveCalls, 2);
        expect(repo.savedConfigs.last.downloadDir, r'E:\Keep\Downloads');
        expect(repo.savedConfigs.last.uploadSkipHiddenFiles, isTrue);
        expect(repo.savedConfigs.last.uploadSkipRapidUpload, isTrue);
        expect(repo.savedConfigs.last.downloadMaxConcurrentTasks, 3);
        expect(repo.savedConfigs.last.downloadMaxGlobalThreads, 8);
        expect(repo.savedConfigs.last.uploadMaxGlobalThreads, 6);
        expect(_key('settings-transfer-save-error'), findsNothing);
        expect(_dirtyVisible(), isFalse);
        expect(find.text('配置保存成功'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'valid=false warning persists while editing switches, clears on revert and on reset; reset keeps the saved directory and switches while applying only recommended download parameters',
      (tester) async {
        final Map<String, dynamic> original = _rawWithLegacyHiddenConfig();
        final FakeSettingsRepository repo =
            FakeSettingsRepository(rawConfig: original)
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
        await _tapKey(tester, _skipHiddenKey);
        await _tapKey(tester, _saveKey);
        expect(repo.saveCalls, 1);
        expect(_warningVisible(), isTrue);
        expect(find.text('下载目录不可写，已保存配置'), findsOneWidget);
        expect(find.text('已保存，但有需要检查的警告'), findsOneWidget);
        expect(_dirtyVisible(), isFalse);
        expect(_switchValue(tester, _skipHiddenKey), isTrue);
        // Editing another switch keeps the old directory warning.
        await _tapKey(tester, _skipRapidKey);
        expect(_dirtyVisible(), isTrue);
        expect(_warningVisible(), isTrue);
        // Revert restores the saved baseline and clears the warning.
        await _tapKey(tester, _revertKey);
        expect(_switchValue(tester, _skipRapidKey), isFalse);
        expect(_switchValue(tester, _skipHiddenKey), isTrue);
        expect(_warningVisible(), isFalse);
        expect(_dirtyVisible(), isFalse);

        // Save warning again with both switches, then edit one without saving.
        await _tapKey(tester, _skipRapidKey);
        await _tapKey(tester, _saveKey);
        expect(repo.saveCalls, 2);
        expect(_warningVisible(), isTrue);
        expect(_switchValue(tester, _skipHiddenKey), isTrue);
        expect(_switchValue(tester, _skipRapidKey), isTrue);
        await _tapKey(tester, _skipHiddenKey);
        expect(_dirtyVisible(), isTrue);
        expect(_warningVisible(), isTrue);
        _useRecommendedBasedOnCurrent(repo);
        await _tapKey(tester, _resetButtonKey);
        expect(_key(_resetDialogKey), findsOneWidget);
        expect(find.text('恢复推荐配置？'), findsOneWidget);
        expect(_key(_resetCancelKey), findsOneWidget);
        expect(_key(_resetConfirmKey), findsOneWidget);
        await _tapKey(tester, _resetConfirmKey);
        expect(repo.resetCalls, 1);
        expect(_warningVisible(), isFalse);
        expect(_dirtyVisible(), isFalse);
        // Persisted directory and switches are preserved; the unsaved switch
        // toggle is discarded and the old warning is cleared.
        expect(_fieldText(tester, _dirKey), r'D:\BaiduPCS\Downloads');
        expect(_switchValue(tester, _skipHiddenKey), isTrue);
        expect(_switchValue(tester, _skipRapidKey), isTrue);
        expect(
          repo.currentConfig.downloadMaxGlobalThreads,
          kDefaultDownloadMaxGlobalThreads,
        );
        expect(
          repo.currentConfig.downloadChunkSizeMb,
          kDefaultDownloadChunkSizeMb,
        );
        expect(repo.currentConfig.downloadMaxConcurrentTasks, 5);
        expect(repo.currentConfig.downloadMaxRetries, 7);
        expect(
          repo.currentConfig.downloadConflictStrategy,
          DownloadConflictStrategy.skip,
        );
        expect(
          repo.currentConfig.uploadConflictStrategy,
          UploadConflictStrategy.autoRename,
        );
        expect(find.text('已恢复推荐配置并立即应用'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Settings reset to recommended', () {
    testWidgets(
      'reset button opens confirmation; cancel sends no request and keeps edits/dirty; confirm applies only recommended download params and keeps saved directory/switches/conflict rules; a later save keeps hidden values',
      (tester) async {
        final Map<String, dynamic> original = _rawWithLegacyHiddenConfig();
        final FakeSettingsRepository repo = FakeSettingsRepository(
          rawConfig: original,
        );
        await _openSettings(tester, repo: repo);
        // Persist a custom directory and switch so reset has a visible saved
        // baseline to preserve.
        await _enterKey(tester, _dirKey, r'F:\Custom\Dir');
        await _tapKey(tester, _skipHiddenKey);
        await _tapKey(tester, _saveKey);
        expect(repo.saveCalls, 1);
        expect(repo.currentConfig.downloadDir, r'F:\Custom\Dir');
        expect(repo.currentConfig.uploadSkipHiddenFiles, isTrue);
        // Unsaved edits across the visible controls.
        await _enterKey(tester, _dirKey, r'F:\Unsaved\Dir');
        await _tapKey(tester, _skipRapidKey);
        expect(_dirtyVisible(), isTrue);
        // Cancel path.
        await _tapKey(tester, _resetButtonKey);
        expect(_key(_resetDialogKey), findsOneWidget);
        expect(find.text('恢复推荐配置？'), findsOneWidget);
        expect(_key(_resetCancelKey), findsOneWidget);
        expect(_key(_resetConfirmKey), findsOneWidget);
        await _tapKey(tester, _resetCancelKey);
        expect(_key(_resetDialogKey), findsNothing);
        expect(repo.resetCalls, 0);
        expect(_dirtyVisible(), isTrue);
        expect(_fieldText(tester, _dirKey), r'F:\Unsaved\Dir');
        expect(_switchValue(tester, _skipHiddenKey), isTrue);
        expect(_switchValue(tester, _skipRapidKey), isTrue);
        // Confirm path.
        _useRecommendedBasedOnCurrent(repo);
        await _tapKey(tester, _resetButtonKey);
        await _tapKey(tester, _resetConfirmKey);
        expect(repo.resetCalls, 1);
        expect(find.text('已恢复推荐配置并立即应用'), findsOneWidget);
        expect(_fieldText(tester, _dirKey), r'F:\Custom\Dir');
        expect(_switchValue(tester, _skipHiddenKey), isTrue);
        expect(_switchValue(tester, _skipRapidKey), isFalse);
        expect(_dirtyVisible(), isFalse);
        expect(_buttonEnabled(tester, _saveKey), isFalse);
        expect(_buttonEnabled(tester, _revertKey), isFalse);
        expect(_buttonEnabled(tester, _resetButtonKey), isTrue);
        expect(_warningVisible(), isFalse);
        expect(repo.saveCalls, 1);
        expect(repo.loadCalls, 1);
        expect(repo.resetCalls, 1);
        // Hidden download recommended parameters changed; all other hidden
        // values (including conflict strategies) stay untouched.
        expect(
          repo.currentConfig.downloadMaxGlobalThreads,
          kDefaultDownloadMaxGlobalThreads,
        );
        expect(
          repo.currentConfig.downloadChunkSizeMb,
          kDefaultDownloadChunkSizeMb,
        );
        expect(repo.currentConfig.downloadMaxConcurrentTasks, 5);
        expect(repo.currentConfig.downloadMaxRetries, 7);
        expect(repo.currentConfig.uploadMaxGlobalThreads, 13);
        expect(repo.currentConfig.uploadMaxConcurrentTasks, 6);
        expect(repo.currentConfig.uploadChunkSizeMb, 8);
        expect(repo.currentConfig.uploadMaxRetries, 9);
        expect(
          repo.currentConfig.downloadConflictStrategy,
          DownloadConflictStrategy.skip,
        );
        expect(
          repo.currentConfig.uploadConflictStrategy,
          UploadConflictStrategy.autoRename,
        );
        // A later save of a visible edit serializes the reset hidden baseline
        // plus the new visible values, leaving unknown fields intact.
        await _tapKey(tester, _skipRapidKey);
        await _tapKey(tester, _saveKey);
        expect(repo.saveCalls, 2);
        final Map<String, dynamic> sent =
            jsonDecode(repo.lastSavedConfigJson!) as Map<String, dynamic>;
        expect(sent['download']['download_dir'], r'F:\Custom\Dir');
        expect(sent['upload']['skip_hidden_files'], isTrue);
        expect(sent['upload']['skip_rapid_upload'], isTrue);
        expect(
          sent['download']['max_global_threads'],
          kDefaultDownloadMaxGlobalThreads,
        );
        expect(sent['download']['chunk_size_mb'], kDefaultDownloadChunkSizeMb);
        expect(sent['download']['max_concurrent_tasks'], 5);
        expect(sent['download']['max_retries'], 7);
        expect(sent['download']['custom_download_flag'], 'keep-download-flag');
        expect(sent['upload']['max_global_threads'], 13);
        expect(sent['upload']['max_concurrent_tasks'], 6);
        expect(sent['upload']['chunk_size_mb'], 8);
        expect(sent['upload']['max_retries'], 9);
        expect(sent['upload']['custom_upload_flag'], 42);
        expect(sent['conflict_strategy']['default_download_strategy'], 'skip');
        expect(
          sent['conflict_strategy']['default_upload_strategy'],
          'auto_rename',
        );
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
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'reset confirm disables everything and ignores duplicate taps while loading; success updates baseline/inputs after latency',
      (tester) async {
        final FakeSettingsRepository repo = FakeSettingsRepository();
        await _openSettings(tester, repo: repo);
        await _enterKey(tester, _dirKey, r'E:\Unsaved\Dir');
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
        expect(_fieldEnabled(tester, _dirKey), isFalse);
        expect(_switchEnabled(tester, _skipHiddenKey), isFalse);
        expect(_switchEnabled(tester, _skipRapidKey), isFalse);
        expect(_buttonEnabled(tester, _saveKey), isFalse);
        expect(_buttonEnabled(tester, _revertKey), isFalse);
        expect(_buttonEnabled(tester, _reloadKey), isFalse);
        expect(_buttonEnabled(tester, _resetButtonKey), isFalse);
        // Duplicate taps while busy must not start another reset.
        await tester.tap(_key(_resetButtonKey), warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 10));
        expect(repo.resetCalls, 1);
        // Visible edits still show during loading.
        expect(_fieldText(tester, _dirKey), r'E:\Unsaved\Dir');
        expect(_switchValue(tester, _skipRapidKey), isTrue);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();
        expect(repo.resetCalls, 1);
        expect(_dirtyVisible(), isFalse);
        expect(_fieldText(tester, _dirKey), r'D:\BaiduPCS\Downloads');
        expect(_switchValue(tester, _skipRapidKey), isFalse);
        expect(_fieldEnabled(tester, _dirKey), isTrue);
        expect(_switchEnabled(tester, _skipRapidKey), isTrue);
        expect(_buttonEnabled(tester, _resetButtonKey), isTrue);
        expect(_buttonEnabled(tester, _saveKey), isFalse);
        expect(find.text('已恢复推荐配置并立即应用'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'reset failure keeps inputs/dirty/warning and hidden config, shows inline+SnackBar Core message; retry succeeds and clears the reset error',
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
        await _enterKey(tester, _dirKey, r'E:\Saved\Dir');
        await _tapKey(tester, _saveKey);
        expect(_warningVisible(), isTrue);
        // Unsaved edits across both switches (directory edits would clear the
        // warning).
        await _tapKey(tester, _skipHiddenKey);
        await _tapKey(tester, _skipRapidKey);
        expect(_dirtyVisible(), isTrue);
        final String rawBeforeReset = repo.rawJson;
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
        expect(_fieldText(tester, _dirKey), r'E:\Saved\Dir');
        expect(_switchValue(tester, _skipHiddenKey), isTrue);
        expect(_switchValue(tester, _skipRapidKey), isTrue);
        expect(_fieldEnabled(tester, _dirKey), isTrue);
        expect(_switchEnabled(tester, _skipHiddenKey), isTrue);
        expect(_buttonEnabled(tester, _saveKey), isTrue);
        expect(_buttonEnabled(tester, _revertKey), isTrue);
        expect(repo.rawJson, rawBeforeReset);
        expect(repo.currentConfig.downloadMaxGlobalThreads, 8);
        // Retry after clearing error.
        repo.resetError = null;
        _useRecommendedBasedOnCurrent(repo);
        await _tapKey(tester, _resetButtonKey);
        await _tapKey(tester, _resetConfirmKey);
        expect(repo.resetCalls, 2);
        expect(_key('settings-transfer-reset-error'), findsNothing);
        expect(_dirtyVisible(), isFalse);
        expect(_warningVisible(), isFalse);
        // Saved directory and saved switches stay; unsaved switch edits are
        // discarded. Hidden recommended download values now follow the reset.
        expect(_fieldText(tester, _dirKey), r'E:\Saved\Dir');
        expect(_switchValue(tester, _skipHiddenKey), isFalse);
        expect(_switchValue(tester, _skipRapidKey), isFalse);
        expect(
          repo.currentConfig.downloadMaxGlobalThreads,
          kDefaultDownloadMaxGlobalThreads,
        );
        expect(
          repo.currentConfig.downloadChunkSizeMb,
          kDefaultDownloadChunkSizeMb,
        );
        expect(repo.currentConfig.downloadMaxConcurrentTasks, 5);
        expect(repo.currentConfig.downloadMaxRetries, 3);
        expect(repo.currentConfig.uploadMaxGlobalThreads, 6);
        expect(repo.currentConfig.uploadMaxConcurrentTasks, 2);
        expect(repo.currentConfig.uploadChunkSizeMb, 4);
        expect(repo.currentConfig.uploadMaxRetries, 3);
        expect(
          repo.currentConfig.downloadConflictStrategy,
          DownloadConflictStrategy.overwrite,
        );
        expect(
          repo.currentConfig.uploadConflictStrategy,
          UploadConflictStrategy.smartDedupe,
        );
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
        expect(_fieldText(tester, _dirKey), r'E:\Picked\Shared Folder');
        expect(_dirtyVisible(), isTrue);
        expect(_buttonEnabled(tester, _saveKey), isTrue);
        expect(_buttonEnabled(tester, _revertKey), isTrue);
        expect(_fieldError(tester, _dirKey), isNull);
        // Cancel/undo still restores the loaded dir without any FFI call.
        await _tapKey(tester, _revertKey);
        expect(_fieldText(tester, _dirKey), r'D:\BaiduPCS\Downloads');
        expect(_dirtyVisible(), isFalse);
        expect(repo.saveCalls, 0);
        // Pick again and manually save: the picked trimmed path is sent while
        // hidden legacy settings stay at their loaded values.
        await _tapKey(tester, _pickerButtonKey);
        expect(pickerCalls, 2);
        expect(_dirtyVisible(), isTrue);
        await _tapKey(tester, _saveKey);
        expect(repo.saveCalls, 1);
        expect(
          repo.savedConfigs.single.downloadDir,
          r'E:\Picked\Shared Folder',
        );
        final Map<String, dynamic> sent =
            jsonDecode(repo.lastSavedConfigJson!) as Map<String, dynamic>;
        expect(sent['download']['download_dir'], r'E:\Picked\Shared Folder');
        expect(sent['download']['max_concurrent_tasks'], 3);
        expect(sent['download']['max_global_threads'], 8);
        expect(sent['download']['chunk_size_mb'], 16);
        expect(sent['download']['max_retries'], 3);
        expect(sent['upload']['max_concurrent_tasks'], 2);
        expect(sent['upload']['max_global_threads'], 6);
        expect(sent['upload']['chunk_size_mb'], 4);
        expect(sent['upload']['max_retries'], 3);
        expect(sent['upload']['skip_hidden_files'], isFalse);
        expect(sent['upload']['skip_rapid_upload'], isFalse);
        expect(
          sent['conflict_strategy']['default_download_strategy'],
          'overwrite',
        );
        expect(
          sent['conflict_strategy']['default_upload_strategy'],
          'smart_dedup',
        );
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
        expect(_fieldText(tester, _dirKey), r'D:\BaiduPCS\Downloads');
        expect(_dirtyVisible(), isFalse);
        expect(repo.saveCalls, 0);
        // Whitespace-only selection is ignored like cancel.
        result = '   \n';
        await _tapKey(tester, _pickerButtonKey);
        expect(pickerCalls, 2);
        expect(_fieldText(tester, _dirKey), r'D:\BaiduPCS\Downloads');
        expect(_dirtyVisible(), isFalse);
        // Dirty from another visible field; cancel keeps that dirty state.
        await _tapKey(tester, _skipHiddenKey);
        result = null;
        await _tapKey(tester, _pickerButtonKey);
        expect(pickerCalls, 3);
        expect(_switchValue(tester, _skipHiddenKey), isTrue);
        expect(_dirtyVisible(), isTrue);
        // Picker exception: SnackBar localized, original dir and dirty/input preserved.
        error = StateError('permission denied by fake native picker');
        await _tapKey(tester, _pickerButtonKey);
        expect(pickerCalls, 4);
        expect(find.text('无法打开目录选择器，请检查系统权限或直接输入路径'), findsOneWidget);
        expect(_fieldText(tester, _dirKey), r'D:\BaiduPCS\Downloads');
        expect(_switchValue(tester, _skipHiddenKey), isTrue);
        expect(_dirtyVisible(), isTrue);
        expect(_buttonEnabled(tester, _pickerButtonKey), isTrue);
        expect(_buttonEnabled(tester, _saveKey), isTrue);
        expect(_fieldEnabled(tester, _dirKey), isTrue);
        expect(repo.saveCalls, 0);
        // After error, picking a valid path still works.
        error = null;
        result = r'  G:\After\Error  ';
        await _tapKey(tester, _pickerButtonKey);
        expect(pickerCalls, 5);
        expect(_fieldText(tester, _dirKey), r'G:\After\Error');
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
        expect(_fieldEnabled(tester, _dirKey), isFalse);
        expect(_switchEnabled(tester, _skipHiddenKey), isFalse);
        expect(_switchEnabled(tester, _skipRapidKey), isFalse);
        expect(_buttonEnabled(tester, _saveKey), isFalse);
        expect(_buttonEnabled(tester, _revertKey), isFalse);
        expect(_buttonEnabled(tester, _reloadKey), isFalse);
        expect(_buttonEnabled(tester, _resetButtonKey), isFalse);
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
        expect(_fieldText(tester, _dirKey), r'D:\BaiduPCS\Downloads');
        completer.complete(r'  H:\Resolved\Folder  ');
        await tester.pumpAndSettle();
        expect(pickerCalls, 1);
        expect(_fieldText(tester, _dirKey), r'H:\Resolved\Folder');
        expect(_dirtyVisible(), isTrue);
        expect(_fieldEnabled(tester, _dirKey), isTrue);
        expect(_switchEnabled(tester, _skipHiddenKey), isTrue);
        expect(_buttonEnabled(tester, _pickerButtonKey), isTrue);
        expect(_buttonEnabled(tester, _saveKey), isTrue);
        expect(_buttonEnabled(tester, _resetButtonKey), isTrue);
        expect(repo.saveCalls, 0);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Settings responsive layout', () {
    testWidgets(
      'phone 400x860 with picker shows directory/upload options/switches/reset without overflow; blank-dir inline error, reset dialog usable, valid save works and reset preserves visible state',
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
        _expectOnlyVisibleTransferControls(tester);

        // Visible controls are reachable in the narrow layout.
        for (final String key in <String>[
          _dirKey,
          _skipHiddenKey,
          _skipRapidKey,
          _resetButtonKey,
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
        expect(_fieldText(tester, _dirKey), r'I:\Phone\Picked');
        expect(_dirtyVisible(), isTrue);
        expect(tester.takeException(), isNull);
        // Invalid blank directory at phone width shows inline error and does
        // not save.
        await _enterKey(tester, _dirKey, '   ');
        await _tapKey(tester, _saveKey);
        expect(repo.saveCalls, 0);
        expect(_fieldError(tester, _dirKey), '下载目录不能为空');
        expect(find.text('下载目录不能为空'), findsOneWidget);
        expect(tester.takeException(), isNull);
        // Fix directory, toggle switches, save successfully on phone.
        await _enterKey(tester, _dirKey, r'I:\Phone\Picked');
        expect(_fieldError(tester, _dirKey), isNull);
        await _tapKey(tester, _skipHiddenKey);
        await _tapKey(tester, _skipRapidKey);
        await _tapKey(tester, _saveKey);
        expect(repo.saveCalls, 1);
        expect(repo.savedConfigs.single.downloadDir, r'I:\Phone\Picked');
        expect(repo.savedConfigs.single.uploadSkipHiddenFiles, isTrue);
        expect(repo.savedConfigs.single.uploadSkipRapidUpload, isTrue);
        expect(repo.savedConfigs.single.downloadMaxConcurrentTasks, 3);
        expect(repo.savedConfigs.single.uploadMaxGlobalThreads, 6);
        expect(_dirtyVisible(), isFalse);
        expect(tester.takeException(), isNull);
        // Reset dialog + confirm fits and works on phone; visible saved state
        // stays and hidden recommended download params follow the reset.
        await _tapKey(tester, _skipHiddenKey);
        expect(_dirtyVisible(), isTrue);
        _useRecommendedBasedOnCurrent(repo);
        await _tapKey(tester, _resetButtonKey);
        expect(_key(_resetDialogKey), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _ensureVisible(tester, _key(_resetConfirmKey));
        expect(_key(_resetConfirmKey), findsOneWidget);
        await tester.tap(_key(_resetConfirmKey));
        await tester.pumpAndSettle();
        expect(repo.resetCalls, 1);
        expect(_dirtyVisible(), isFalse);
        expect(_fieldText(tester, _dirKey), r'I:\Phone\Picked');
        expect(_switchValue(tester, _skipHiddenKey), isTrue);
        expect(_switchValue(tester, _skipRapidKey), isTrue);
        expect(
          repo.currentConfig.downloadMaxGlobalThreads,
          kDefaultDownloadMaxGlobalThreads,
        );
        expect(
          repo.currentConfig.downloadChunkSizeMb,
          kDefaultDownloadChunkSizeMb,
        );
        expect(repo.currentConfig.downloadMaxConcurrentTasks, 5);
        expect(repo.currentConfig.downloadMaxRetries, 3);
        expect(repo.currentConfig.uploadMaxGlobalThreads, 6);
        expect(find.text('已恢复推荐配置并立即应用'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'English locale renders visible labels, hides legacy fields/strategies and validates an empty directory in English',
      (tester) async {
        final FakeSettingsRepository repo = FakeSettingsRepository();
        await _openSettings(
          tester,
          repo: repo,
          preferences: const AppPreferences(locale: AppLocalePreference.en),
          picker: () async => null,
        );
        expect(find.text('Transfers & storage'), findsOneWidget);
        expect(find.text('Upload options'), findsOneWidget);
        expect(find.text('Download directory'), findsWidgets);
        expect(find.text('Skip hidden files'), findsOneWidget);
        expect(find.text('Skip rapid upload'), findsOneWidget);
        expect(find.text('Restore recommended'), findsOneWidget);
        expect(find.text('Choose folder…'), findsOneWidget);
        _expectOnlyVisibleTransferControls(tester);
        expect(find.text('Download settings'), findsNothing);
        expect(find.text('Upload settings'), findsNothing);
        expect(find.text('Default download conflict strategy'), findsNothing);
        expect(find.text('Max concurrent downloads'), findsNothing);
        await _enterKey(tester, _dirKey, '   ');
        await _tapKey(tester, _saveKey);
        expect(repo.saveCalls, 0);
        expect(_fieldError(tester, _dirKey), 'Download directory is required');
        expect(find.text('Download directory is required'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
