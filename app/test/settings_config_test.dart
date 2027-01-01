import 'dart:convert';

import 'package:baidupcs_app/app/router.dart';
import 'package:baidupcs_app/core/settings/app_preferences.dart';
import 'package:baidupcs_app/data/fake_settings_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

const ValueKey<String> _sectionKey = ValueKey<String>(
  'settings-transfer-section',
);
const ValueKey<String> _dirFieldKey = ValueKey<String>(
  'settings-transfer-dir-field',
);
const ValueKey<String> _saveKey = ValueKey<String>('settings-transfer-save');
const ValueKey<String> _revertKey = ValueKey<String>(
  'settings-transfer-revert',
);
const ValueKey<String> _reloadKey = ValueKey<String>(
  'settings-transfer-reload',
);
const ValueKey<String> _dirtyKey = ValueKey<String>(
  'settings-transfer-dirty-indicator',
);

const List<String> _hiddenLegacyFieldKeys = <String>[
  'settings-transfer-download-concurrency-field',
  'settings-transfer-download-threads-field',
  'settings-transfer-download-chunk-size-field',
  'settings-transfer-download-retries-field',
  'settings-transfer-upload-concurrency-field',
  'settings-transfer-upload-threads-field',
  'settings-transfer-upload-chunk-size-field',
  'settings-transfer-upload-retries-field',
];

const List<String> _hiddenLegacyStrategyKeys = <String>[
  'settings-transfer-download-strategy-overwrite',
  'settings-transfer-download-strategy-skip',
  'settings-transfer-download-strategy-auto_rename',
  'settings-transfer-upload-strategy-smart_dedup',
  'settings-transfer-upload-strategy-auto_rename',
  'settings-transfer-upload-strategy-overwrite',
];

Map<String, dynamic> _rawWithLegacyHiddenConfig() {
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
  conflict['default_download_strategy'] = 'skip';
  conflict['default_upload_strategy'] = 'auto_rename';
  return raw;
}

void _expectHiddenLegacyAbsent(WidgetTester tester) {
  for (final String key in _hiddenLegacyFieldKeys) {
    expect(find.byKey(ValueKey<String>(key)), findsNothing, reason: key);
  }
  for (final String key in _hiddenLegacyStrategyKeys) {
    expect(find.byKey(ValueKey<String>(key)), findsNothing, reason: key);
  }
}

void _expectOnlyVisibleTransferControls(WidgetTester tester) {
  final Finder section = find.byKey(_sectionKey);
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

Future<AppHarness> _openSettings(
  WidgetTester tester, {
  required FakeSettingsRepository repo,
  Size size = const Size(1440, 1100),
  AppPreferences preferences = const AppPreferences(),
  bool settle = true,
  bool navigate = true,
}) async {
  final AppHarness harness = await pumpTestApp(
    tester,
    size: size,
    preferences: preferences,
    settle: settle,
    overrides: <Override>[settingsRepositoryProvider.overrideWithValue(repo)],
  );
  if (settle && navigate) await goTo(tester, harness, '/settings');
  return harness;
}

Future<void> _ensureVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final Finder finder = find.byKey(ValueKey<String>(key));
  await _ensureVisible(tester, finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _enterKey(WidgetTester tester, String key, String text) async {
  final Finder finder = find.byKey(ValueKey<String>(key));
  await _ensureVisible(tester, finder);
  await tester.enterText(finder, text);
  await tester.pump();
}

String _fieldText(WidgetTester tester, String key) {
  final TextField field = tester.widget<TextField>(
    find.byKey(ValueKey<String>(key)),
  );
  return field.controller?.text ?? '';
}

bool _fieldEnabled(WidgetTester tester, String key) {
  return tester.widget<TextField>(find.byKey(ValueKey<String>(key))).enabled ??
      true;
}

bool _switchValue(WidgetTester tester, String key) {
  return tester.widget<Switch>(find.byKey(ValueKey<String>(key))).value;
}

bool _switchEnabled(WidgetTester tester, String key) {
  return tester.widget<Switch>(find.byKey(ValueKey<String>(key))).onChanged !=
      null;
}

bool _buttonEnabled(WidgetTester tester, ValueKey<String> key) {
  final Widget widget = tester.widget(find.byKey(key));
  if (widget is FilledButton) return widget.onPressed != null;
  if (widget is OutlinedButton) return widget.onPressed != null;
  if (widget is TextButton) return widget.onPressed != null;
  throw StateError('unsupported button $widget');
}

void main() {
  testWidgets(
    'default null settings repository hides transfer & storage and keeps legacy sections',
    (tester) async {
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(1440, 1100),
      );
      await goTo(tester, harness, '/settings');
      expect(find.byKey(_sectionKey), findsNothing);
      expect(find.text('传输与存储'), findsNothing);
      expect(find.text('外观'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('settings-theme-mode')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('settings-account-name')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('settings-logout-button')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'injected repository shows loading state then only directory + switches with hidden legacy controls absent and clean baseline controls',
    (tester) async {
      final FakeSettingsRepository repo = FakeSettingsRepository(
        latency: const Duration(milliseconds: 100),
      );
      final AppHarness harness = await _openSettings(
        tester,
        repo: repo,
        settle: false,
      );
      expect(find.byKey(_sectionKey), findsNothing);
      harness.container.read(routerProvider).go('/settings');
      await tester.pump();
      await tester.pump();
      expect(find.byKey(_sectionKey), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('settings-transfer-loading')),
        findsOneWidget,
      );
      expect(find.text('正在加载传输与存储配置…'), findsOneWidget);
      expect(find.byKey(_dirFieldKey), findsNothing);
      // Legacy content is still visible while loading this section.
      expect(
        find.byKey(const ValueKey<String>('settings-theme-mode')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(repo.loadCalls, 1);
      expect(
        find.byKey(const ValueKey<String>('settings-transfer-loading')),
        findsNothing,
      );
      expect(
        _fieldText(tester, 'settings-transfer-dir-field'),
        r'D:\BaiduPCS\Downloads',
      );
      _expectOnlyVisibleTransferControls(tester);
      expect(
        _switchValue(tester, 'settings-transfer-upload-skip-hidden-switch'),
        isFalse,
      );
      expect(
        _switchValue(tester, 'settings-transfer-upload-skip-rapid-switch'),
        isFalse,
      );
      expect(
        _switchEnabled(tester, 'settings-transfer-upload-skip-hidden-switch'),
        isTrue,
      );
      expect(
        _switchEnabled(tester, 'settings-transfer-upload-skip-rapid-switch'),
        isTrue,
      );
      expect(find.byKey(_dirtyKey), findsNothing);
      expect(_buttonEnabled(tester, _saveKey), isFalse);
      expect(_buttonEnabled(tester, _revertKey), isFalse);
      expect(_buttonEnabled(tester, _reloadKey), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'editing only the directory marks dirty and save preserves hidden legacy numbers, conflict strategies and unknown fields; baseline resets controls',
    (tester) async {
      final Map<String, dynamic> original = _rawWithLegacyHiddenConfig();
      final FakeSettingsRepository repo = FakeSettingsRepository(
        rawConfig: original,
      );
      await _openSettings(tester, repo: repo);
      await _enterKey(
        tester,
        'settings-transfer-dir-field',
        r'F:\New Downloads\目录',
      );
      expect(find.byKey(_dirtyKey), findsOneWidget);
      expect(_buttonEnabled(tester, _saveKey), isTrue);
      expect(_buttonEnabled(tester, _revertKey), isTrue);
      await _tapKey(tester, 'settings-transfer-save');
      expect(repo.saveCalls, 1);
      expect(repo.loadCalls, 1);
      final TransferStorageConfig saved = repo.savedConfigs.single;
      expect(saved.downloadDir, r'F:\New Downloads\目录');
      expect(saved.uploadSkipHiddenFiles, isFalse);
      expect(saved.uploadSkipRapidUpload, isFalse);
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
      expect(sent['download']['download_dir'], r'F:\New Downloads\目录');
      expect(sent['download']['max_concurrent_tasks'], 4);
      expect(sent['download']['max_global_threads'], 11);
      expect(sent['download']['chunk_size_mb'], 9);
      expect(sent['download']['max_retries'], 7);
      expect(sent['upload']['max_concurrent_tasks'], 6);
      expect(sent['upload']['max_global_threads'], 13);
      expect(sent['upload']['chunk_size_mb'], 8);
      expect(sent['upload']['max_retries'], 9);
      expect(sent['upload']['skip_hidden_files'], isFalse);
      expect(sent['upload']['skip_rapid_upload'], isFalse);
      expect(sent['conflict_strategy']['default_download_strategy'], 'skip');
      expect(
        sent['conflict_strategy']['default_upload_strategy'],
        'auto_rename',
      );
      for (final String key in <String>[
        'server',
        'network',
        'filesystem',
        'ui',
        'unknown_top_level',
      ]) {
        expect(sent[key], original[key], reason: key);
      }
      expect(sent['download']['custom_download_flag'], 'keep-download-flag');
      expect(sent['download']['ask_each_time'], isTrue);
      expect(sent['upload']['custom_upload_flag'], 42);
      expect(
        sent['conflict_strategy']['custom_conflict_note'],
        'keep-conflict-note',
      );
      expect(find.text('配置保存成功'), findsOneWidget);
      expect(find.byKey(_dirtyKey), findsNothing);
      expect(_buttonEnabled(tester, _saveKey), isFalse);
      expect(_buttonEnabled(tester, _revertKey), isFalse);
      expect(_buttonEnabled(tester, _reloadKey), isTrue);
      expect(_fieldEnabled(tester, 'settings-transfer-dir-field'), isTrue);
      expect(
        _fieldText(tester, 'settings-transfer-dir-field'),
        r'F:\New Downloads\目录',
      );
      expect(
        _switchValue(tester, 'settings-transfer-upload-skip-hidden-switch'),
        isFalse,
      );
      expect(
        _switchValue(tester, 'settings-transfer-upload-skip-rapid-switch'),
        isFalse,
      );
      expect(repo.currentConfig.downloadDir, r'F:\New Downloads\目录');
      expect(repo.currentConfig.downloadMaxConcurrentTasks, 4);
      expect(repo.currentConfig.uploadMaxConcurrentTasks, 6);
      expect(
        repo.currentConfig.downloadConflictStrategy,
        DownloadConflictStrategy.skip,
      );
      expect(
        repo.currentConfig.uploadConflictStrategy,
        UploadConflictStrategy.autoRename,
      );
      expect(
        repo.currentConfig.rawMap['unknown_top_level'],
        original['unknown_top_level'],
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'revert restores loaded baseline and clears dirty/errors; blank directory blocks repository save with inline error',
    (tester) async {
      final FakeSettingsRepository repo = FakeSettingsRepository();
      await _openSettings(tester, repo: repo);
      final String beforeJson = repo.rawJson;
      // Revert path.
      await _enterKey(tester, 'settings-transfer-dir-field', r'X:\Temp');
      expect(find.byKey(_dirtyKey), findsOneWidget);
      await _tapKey(tester, 'settings-transfer-revert');
      expect(
        _fieldText(tester, 'settings-transfer-dir-field'),
        r'D:\BaiduPCS\Downloads',
      );
      expect(find.byKey(_dirtyKey), findsNothing);
      expect(repo.saveCalls, 0);

      // Invalid local value: whitespace-only directory.
      await _enterKey(tester, 'settings-transfer-dir-field', '   ');
      expect(find.byKey(_dirtyKey), findsOneWidget);
      expect(_buttonEnabled(tester, _saveKey), isTrue);
      await _tapKey(tester, 'settings-transfer-save');
      expect(repo.saveCalls, 0);
      expect(find.text('下载目录不能为空'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('settings-transfer-save-error')),
        findsNothing,
      );
      expect(_fieldText(tester, 'settings-transfer-dir-field'), '   ');
      expect(find.byKey(_dirtyKey), findsOneWidget);
      expect(repo.saveCalls, 0);
      expect(repo.rawJson, beforeJson);

      // Fixing the directory clears the inline error and saves.
      await _enterKey(
        tester,
        'settings-transfer-dir-field',
        '/valid/downloads',
      );
      expect(find.text('下载目录不能为空'), findsNothing);
      await _tapKey(tester, 'settings-transfer-save');
      expect(repo.saveCalls, 1);
      expect(repo.savedConfigs.single.downloadDir, '/valid/downloads');
      expect(find.text('下载目录不能为空'), findsNothing);
      expect(find.byKey(_dirtyKey), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'valid=false save updates baseline, shows persistent warning with validation message/details + warning SnackBar; switch edit keeps warning; directory edit clears old warning; valid save clears it',
    (tester) async {
      final FakeSettingsRepository repo = FakeSettingsRepository()
        ..saveResultOverride = const ConfigSaveResult(
          message: '配置已保存（下载目录校验警告）',
          valid: false,
          exists: false,
          isWritable: false,
          isDirectory: false,
          isMount: false,
          validationMessage: '下载目录不存在，已按原样保存',
          details: r'路径 Z:\Missing\Downloads 不存在或不可访问',
        );
      await _openSettings(tester, repo: repo);
      await _enterKey(
        tester,
        'settings-transfer-dir-field',
        r'Z:\Missing\Downloads',
      );
      expect(_buttonEnabled(tester, _saveKey), isTrue);
      await _tapKey(tester, 'settings-transfer-save');
      expect(repo.saveCalls, 1);
      expect(repo.lastSavedDownloadDir, r'Z:\Missing\Downloads');
      expect(repo.currentConfig.downloadDir, r'Z:\Missing\Downloads');
      expect(
        find.byKey(const ValueKey<String>('settings-transfer-warning')),
        findsOneWidget,
      );
      expect(find.text('下载目录警告'), findsOneWidget);
      expect(find.text('下载目录不存在，已按原样保存'), findsOneWidget);
      expect(
        find.textContaining(r'路径 Z:\Missing\Downloads 不存在或不可访问'),
        findsOneWidget,
      );
      expect(find.text('已保存，但有需要检查的警告'), findsOneWidget);
      // Saved-with-warning still updates baseline → not dirty, save disabled.
      expect(find.byKey(_dirtyKey), findsNothing);
      expect(_buttonEnabled(tester, _saveKey), isFalse);
      expect(_buttonEnabled(tester, _revertKey), isFalse);
      expect(
        _fieldText(tester, 'settings-transfer-dir-field'),
        r'Z:\Missing\Downloads',
      );
      // Warning remains while editing a switch.
      await _tapKey(tester, 'settings-transfer-upload-skip-hidden-switch');
      expect(
        find.byKey(const ValueKey<String>('settings-transfer-warning')),
        findsOneWidget,
      );
      expect(find.byKey(_dirtyKey), findsOneWidget);
      expect(
        _switchValue(tester, 'settings-transfer-upload-skip-hidden-switch'),
        isTrue,
      );
      // Editing the directory invalidates the old warning.
      await _enterKey(
        tester,
        'settings-transfer-dir-field',
        r'Z:\Missing\Downloads2',
      );
      expect(
        find.byKey(const ValueKey<String>('settings-transfer-warning')),
        findsNothing,
      );
      expect(find.byKey(_dirtyKey), findsOneWidget);
      // Revert returns to the saved warning baseline (saved dir, switch off).
      await _tapKey(tester, 'settings-transfer-revert');
      expect(
        _fieldText(tester, 'settings-transfer-dir-field'),
        r'Z:\Missing\Downloads',
      );
      expect(
        _switchValue(tester, 'settings-transfer-upload-skip-hidden-switch'),
        isFalse,
      );
      expect(find.byKey(_dirtyKey), findsNothing);
      expect(repo.saveCalls, 1);

      // A later valid save clears warnings and shows Core message.
      repo.saveResultOverride = null;
      await _enterKey(
        tester,
        'settings-transfer-dir-field',
        r'F:\Valid\Downloads',
      );
      await _tapKey(tester, 'settings-transfer-save');
      expect(repo.saveCalls, 2);
      expect(
        find.byKey(const ValueKey<String>('settings-transfer-warning')),
        findsNothing,
      );
      expect(find.text('配置保存成功'), findsOneWidget);
      expect(find.byKey(_dirtyKey), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'save failure keeps directory and switch edits and dirty state, shows inline + SnackBar Core message; retry succeeds',
    (tester) async {
      final FakeSettingsRepository repo = FakeSettingsRepository();
      await _openSettings(tester, repo: repo);
      final String beforeJson = repo.rawJson;
      repo.saveError = const CoreException(
        code: 'readonly_mode',
        message: '只读模式禁止修改配置',
        retryable: false,
      );
      await _enterKey(
        tester,
        'settings-transfer-dir-field',
        r'E:\Keep\Downloads',
      );
      await _tapKey(tester, 'settings-transfer-upload-skip-hidden-switch');
      await _tapKey(tester, 'settings-transfer-save');
      expect(repo.saveCalls, 1);
      expect(
        find.byKey(const ValueKey<String>('settings-transfer-save-error')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(
                const ValueKey<String>('settings-transfer-save-error-text'),
              ),
            )
            .data,
        '只读模式禁止修改配置',
      );
      expect(find.text('只读模式禁止修改配置'), findsWidgets);
      expect(
        _fieldText(tester, 'settings-transfer-dir-field'),
        r'E:\Keep\Downloads',
      );
      expect(
        _switchValue(tester, 'settings-transfer-upload-skip-hidden-switch'),
        isTrue,
      );
      expect(find.byKey(_dirtyKey), findsOneWidget);
      expect(_buttonEnabled(tester, _saveKey), isTrue);
      expect(_buttonEnabled(tester, _revertKey), isTrue);
      expect(_fieldEnabled(tester, 'settings-transfer-dir-field'), isTrue);
      expect(repo.rawJson, beforeJson);

      repo.saveError = null;
      await _tapKey(tester, 'settings-transfer-save');
      expect(repo.saveCalls, 2);
      expect(
        find.byKey(const ValueKey<String>('settings-transfer-save-error')),
        findsNothing,
      );
      expect(find.byKey(_dirtyKey), findsNothing);
      expect(_buttonEnabled(tester, _saveKey), isFalse);
      expect(find.text('配置保存成功'), findsOneWidget);
      expect(repo.currentConfig.downloadDir, r'E:\Keep\Downloads');
      expect(repo.currentConfig.uploadSkipHiddenFiles, isTrue);
      expect(repo.currentConfig.downloadMaxGlobalThreads, 8);
      expect(repo.currentConfig.downloadMaxConcurrentTasks, 3);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'load failure shows inline Core message + retry; skeleton/loading hides form; retry shows loading then fields; other sections unaffected',
    (tester) async {
      final FakeSettingsRepository repo = FakeSettingsRepository()
        ..loadError = const CoreException(
          code: 'internal',
          message: '读取配置失败: 配置文件损坏',
          retryable: true,
        );
      await _openSettings(tester, repo: repo);
      expect(repo.loadCalls, 1);
      expect(
        find.byKey(const ValueKey<String>('settings-transfer-load-error')),
        findsOneWidget,
      );
      expect(find.text('传输与存储配置加载失败'), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.byKey(
                const ValueKey<String>('settings-transfer-load-error-text'),
              ),
            )
            .data,
        '读取配置失败: 配置文件损坏',
      );
      expect(find.byKey(_dirFieldKey), findsNothing);
      expect(find.byKey(_saveKey), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('settings-theme-mode')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('settings-account-name')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      repo
        ..loadError = null
        ..latency = const Duration(milliseconds: 80);
      final Finder retryButton = find.byKey(
        const ValueKey<String>('settings-transfer-retry'),
      );
      await _ensureVisible(tester, retryButton);
      await tester.tap(retryButton);
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('settings-transfer-loading')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('settings-transfer-load-error')),
        findsNothing,
      );
      expect(find.byKey(_dirFieldKey), findsNothing);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.pumpAndSettle();
      expect(repo.loadCalls, 2);
      expect(
        find.byKey(const ValueKey<String>('settings-transfer-loading')),
        findsNothing,
      );
      expect(find.byKey(_dirFieldKey), findsOneWidget);
      expect(
        _fieldText(tester, 'settings-transfer-dir-field'),
        r'D:\BaiduPCS\Downloads',
      );
      expect(
        find.byKey(const ValueKey<String>('settings-transfer-load-error')),
        findsNothing,
      );
      _expectOnlyVisibleTransferControls(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'saving disables all fields/switches/buttons and ignores duplicate taps until save resolves; reload discards edits with loading state',
    (tester) async {
      final FakeSettingsRepository repo = FakeSettingsRepository();
      await _openSettings(tester, repo: repo);
      await _enterKey(
        tester,
        'settings-transfer-dir-field',
        r'E:\Slow\Downloads',
      );
      await _tapKey(tester, 'settings-transfer-upload-skip-hidden-switch');
      repo.latency = const Duration(milliseconds: 100);
      await _ensureVisible(tester, find.byKey(_saveKey));
      await tester.tap(find.byKey(_saveKey));
      await tester.pump();
      expect(repo.saveCalls, 1);
      expect(find.text('正在保存…'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(_saveKey),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(_buttonEnabled(tester, _saveKey), isFalse);
      expect(_buttonEnabled(tester, _revertKey), isFalse);
      expect(_buttonEnabled(tester, _reloadKey), isFalse);
      expect(_fieldEnabled(tester, 'settings-transfer-dir-field'), isFalse);
      expect(
        _switchEnabled(tester, 'settings-transfer-upload-skip-hidden-switch'),
        isFalse,
      );
      expect(
        _switchEnabled(tester, 'settings-transfer-upload-skip-rapid-switch'),
        isFalse,
      );
      expect(
        _switchValue(tester, 'settings-transfer-upload-skip-hidden-switch'),
        isTrue,
      );
      await tester.tap(find.byKey(_saveKey), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 20));
      expect(repo.saveCalls, 1);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.pumpAndSettle();
      expect(repo.saveCalls, 1);
      expect(find.text('正在保存…'), findsNothing);
      expect(find.text('配置保存成功'), findsOneWidget);
      expect(_fieldEnabled(tester, 'settings-transfer-dir-field'), isTrue);
      expect(
        _switchEnabled(tester, 'settings-transfer-upload-skip-hidden-switch'),
        isTrue,
      );
      expect(_buttonEnabled(tester, _saveKey), isFalse);
      expect(
        _fieldText(tester, 'settings-transfer-dir-field'),
        r'E:\Slow\Downloads',
      );

      // Edit again, then reload: loading state shows, edits are discarded and
      // the saved baseline comes back.
      repo.latency = Duration.zero;
      await _enterKey(tester, 'settings-transfer-dir-field', r'E:\Unsaved');
      expect(find.byKey(_dirtyKey), findsOneWidget);
      repo.latency = const Duration(milliseconds: 100);
      await _ensureVisible(tester, find.byKey(_reloadKey));
      await tester.tap(find.byKey(_reloadKey));
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('settings-transfer-loading')),
        findsOneWidget,
      );
      expect(find.byKey(_dirFieldKey), findsNothing);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(repo.loadCalls, 2);
      expect(
        _fieldText(tester, 'settings-transfer-dir-field'),
        r'E:\Slow\Downloads',
      );
      expect(
        _switchValue(tester, 'settings-transfer-upload-skip-hidden-switch'),
        isTrue,
      );
      expect(find.byKey(_dirtyKey), findsNothing);
      expect(_buttonEnabled(tester, _saveKey), isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'English locale renders transfer & storage labels and states in English',
    (tester) async {
      final FakeSettingsRepository repo = FakeSettingsRepository();
      await _openSettings(
        tester,
        repo: repo,
        preferences: const AppPreferences(locale: AppLocalePreference.en),
      );
      expect(find.text('Settings'), findsWidgets);
      expect(find.text('Transfers & storage'), findsOneWidget);
      expect(find.text('Download directory'), findsWidgets);
      expect(find.text('Upload options'), findsOneWidget);
      expect(find.text('Skip hidden files'), findsOneWidget);
      expect(find.text('Skip rapid upload'), findsOneWidget);
      expect(find.text('Discard changes'), findsOneWidget);
      expect(find.text('Save'), findsOneWidget);
      expect(find.text('Restore recommended'), findsOneWidget);
      _expectOnlyVisibleTransferControls(tester);
      expect(find.text('Default download conflict strategy'), findsNothing);
      expect(find.text('Max concurrent downloads'), findsNothing);
      expect(find.text('Download settings'), findsNothing);
      expect(find.text('Upload settings'), findsNothing);
      await _enterKey(tester, 'settings-transfer-dir-field', '   ');
      await _tapKey(tester, 'settings-transfer-save');
      expect(repo.saveCalls, 0);
      expect(find.text('Download directory is required'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'phone 400x860 layout and long warning/details fit without overflow; controls scroll into view and save works',
    (tester) async {
      final FakeSettingsRepository repo =
          FakeSettingsRepository(
              rawConfig: defaultSettingsRawConfig(
                downloadDir:
                    r'D:\非常长的下载目录名称\2027年度全部项目资料与归档\最终交付版本\Downloads\Complete',
              ),
            )
            ..saveResultOverride = const ConfigSaveResult(
              message: '已保存',
              valid: false,
              exists: false,
              isWritable: false,
              isDirectory: false,
              isMount: false,
              validationMessage:
                  '下载目录不存在或当前账号没有访问权限，请检查路径后重试（配置本身已保存，不会阻止后续保存）',
              details: r'不存在：D:\非常长的下载目录名称\2027年度全部项目资料与归档\最终交付版本\Downloads\Complete；建议使用存在的绝对目录',
            );
      await _openSettings(tester, repo: repo, size: const Size(400, 860));
      expect(find.byKey(_sectionKey), findsOneWidget);
      expect(find.text('传输与存储'), findsOneWidget);
      expect(tester.takeException(), isNull);
      _expectOnlyVisibleTransferControls(tester);
      for (final String key in <String>[
        'settings-transfer-upload-skip-hidden-switch',
        'settings-transfer-upload-skip-rapid-switch',
        'settings-reset-recommended',
      ]) {
        await _ensureVisible(tester, find.byKey(ValueKey<String>(key)));
        expect(tester.takeException(), isNull, reason: key);
      }
      await _tapKey(tester, 'settings-transfer-upload-skip-hidden-switch');
      await _tapKey(tester, 'settings-transfer-upload-skip-rapid-switch');
      await _tapKey(tester, 'settings-transfer-save');
      expect(tester.takeException(), isNull);
      expect(repo.saveCalls, 1);
      expect(repo.savedConfigs.single.uploadSkipHiddenFiles, isTrue);
      expect(repo.savedConfigs.single.uploadSkipRapidUpload, isTrue);
      expect(
        find.byKey(const ValueKey<String>('settings-transfer-warning')),
        findsOneWidget,
      );
      await _ensureVisible(
        tester,
        find.byKey(const ValueKey<String>('settings-transfer-warning-details')),
      );
      expect(tester.takeException(), isNull);
      expect(find.textContaining('建议使用存在的绝对目录'), findsOneWidget);
      expect(find.byKey(_dirtyKey), findsNothing);
      // Invalid local directory error on phone also renders without overflow.
      await _enterKey(tester, 'settings-transfer-dir-field', '   ');
      await _tapKey(tester, 'settings-transfer-save');
      expect(repo.saveCalls, 1);
      expect(tester.takeException(), isNull);
      expect(find.text('下载目录不能为空'), findsOneWidget);
    },
  );
}
