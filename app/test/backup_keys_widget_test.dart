import 'dart:async';
import 'dart:convert';

import 'package:baidupcs_app/core/utils/app_formatters.dart';
import 'package:baidupcs_app/data/core_events.dart';
import 'package:baidupcs_app/data/fake_backup_repository.dart';
import 'package:baidupcs_app/data/fake_core_events_source.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/features/auth/auth_controller.dart';
import 'package:baidupcs_app/features/backup/backup_key_dialog.dart';
import 'package:baidupcs_app/features/backup/backup_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/fake_app_clipboard.dart';
import 'helpers/test_app.dart';

typedef _KeyUi = ({
  AppHarness app,
  FakeBackupRepository repo,
  FakeAppClipboard clip,
  FakeCoreEventsSource events,
});

Future<_KeyUi> _open(
  WidgetTester tester,
  FakeBackupRepository repo, {
  Size size = const Size(1440, 1300),
  FakeAppClipboard? clip,
  FakeCoreEventsSource? events,
}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  final FakeAppClipboard clipboard = clip ?? FakeAppClipboard();
  final FakeCoreEventsSource source = events ?? FakeCoreEventsSource();
  final AppHarness app = await pumpTestApp(
    tester,
    size: size,
    overrides: <Override>[
      backupRepositoryProvider.overrideWithValue(repo),
      appClipboardProvider.overrideWithValue(clipboard),
      coreEventsSourceProvider.overrideWithValue(source),
    ],
  );
  await goTo(tester, app, '/backup');
  return (app: app, repo: repo, clip: clipboard, events: source);
}

FakeBackupRepository _repoNoKey() {
  return FakeBackupRepository(latency: Duration.zero)
    ..encryptionHasKey = false
    ..encryptionEnabled = false
    ..currentKey = null
    ..encryptionKeyCreatedAt = null
    ..deprecatedKeys.clear();
}

Finder _key(String key) => find.byKey(ValueKey<String>(key));

String _textOfKey(WidgetTester tester, String key) =>
    tester.widget<Text>(_key(key)).data ?? '';

bool _enabled(WidgetTester tester, String key) {
  final Widget widget = tester.widget(_key(key));
  if (widget is TextButton) return widget.onPressed != null;
  if (widget is OutlinedButton) return widget.onPressed != null;
  if (widget is FilledButton) return widget.onPressed != null;
  if (widget is IconButton) return widget.onPressed != null;
  if (widget is Checkbox) return widget.onChanged != null;
  if (widget is ChoiceChip) return widget.onSelected != null;
  if (widget is TextField) return widget.enabled ?? true;
  throw StateError('unsupported widget $widget for $key');
}

bool _chipSelected(WidgetTester tester, String key) =>
    tester.widget<ChoiceChip>(_key(key)).selected;

Future<void> _tapAndSettle(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pump();
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

Future<void> _tapOnly(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pump();
  await tester.tap(_key(key));
  await tester.pump();
}

Future<void> _enterImport(WidgetTester tester, String text) async {
  final Finder field = _key('backup-key-import-input');
  await tester.ensureVisible(field);
  await tester.pump();
  await tester.enterText(field, text);
  await tester.pump();
}

String _importText(WidgetTester tester) =>
    tester.widget<TextField>(_key('backup-key-import-input')).controller?.text ??
    '';

String _revealValue(WidgetTester tester) =>
    tester.widget<SelectableText>(_key('backup-key-reveal-value')).data ?? '';

Future<void> _openKeys(WidgetTester tester, {bool settle = true}) async {
  await tester.ensureVisible(_key('backup-manage-keys'));
  await tester.pump();
  await tester.tap(_key('backup-manage-keys'));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
  expect(_key('backup-key-dialog'), findsOneWidget);
}

CoreEvent _backupEvent({int seq = 1}) {
  return CoreEvent(
    seq: seq,
    category: 'backup',
    eventType: 'progress',
    taskId: 'bt-1',
    isActive: true,
    payloadJson: jsonEncode(<String, Object?>{
      'category': 'backup',
      'event': <String, Object?>{
        'event_type': 'progress',
        'task_id': 'bt-1',
        'config_id': demoBackupUploadConfigId,
      },
    }),
  );
}

void main() {
  group('Backup key management dialog · entry & status', () {
    testWidgets(
      'encryption panel shows manage button; dialog displays enabled/key/friendly algorithm/created time with default AES; plaintext never in page tree; close works',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        await _open(tester, repo);
        final String repoKey = repo.currentKey!;
        expect(_key('backup-encryption-status-panel'), findsOneWidget);
        expect(_key('backup-manage-keys'), findsOneWidget);
        expect(find.text('管理加密密钥'), findsOneWidget);
        expect(find.textContaining(repoKey), findsNothing);
        expect(_key('backup-key-dialog'), findsNothing);

        await _openKeys(tester);
        expect(_key('backup-key-dialog'), findsOneWidget);
        expect(find.text('管理加密密钥'), findsWidgets);
        expect(_textOfKey(tester, 'backup-key-status-enabled'), '已启用');
        expect(_textOfKey(tester, 'backup-key-status-key'), '已有当前密钥');
        expect(_textOfKey(tester, 'backup-key-status-algorithm'), 'AES-256-GCM');
        expect(
          _textOfKey(tester, 'backup-key-status-created'),
          AppFormatters.dateTime(DateTime.utc(2026, 12, 10, 8)),
        );
        expect(_key('backup-key-no-key-hint'), findsNothing);
        expect(_key('backup-key-status-loading'), findsNothing);
        expect(_chipSelected(tester, 'backup-key-algorithm-aes'), isTrue);
        expect(_chipSelected(tester, 'backup-key-algorithm-chacha'), isFalse);
        for (final String key in <String>[
          'backup-key-generate',
          'backup-key-import',
          'backup-key-export',
          'backup-key-deprecate',
          'backup-key-force-delete',
          'backup-key-close',
        ]) {
          expect(_key(key), findsOneWidget, reason: key);
        }
        expect(_enabled(tester, 'backup-key-generate'), isTrue);
        expect(_enabled(tester, 'backup-key-import'), isTrue);
        expect(_enabled(tester, 'backup-key-export'), isTrue);
        expect(_enabled(tester, 'backup-key-deprecate'), isTrue);
        expect(_enabled(tester, 'backup-key-force-delete'), isTrue);
        expect(_enabled(tester, 'backup-key-close'), isTrue);
        expect(find.textContaining(repoKey), findsNothing);
        expect(_key('backup-key-reveal-dialog'), findsNothing);

        await _tapAndSettle(tester, 'backup-key-close');
        expect(_key('backup-key-dialog'), findsNothing);
        expect(find.textContaining(repoKey), findsNothing);
        expect(_key('backup-manage-keys'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'no-key state shows disabled/no key/unknown raw algorithm/dash creation time + no-key hint; export/deprecate disabled, generate/import/force available',
      (tester) async {
        final FakeBackupRepository repo = _repoNoKey()
          ..encryptionAlgorithm = 'FutureCipher-9';
        await _open(tester, repo);
        expect(_key('backup-encryption-no-key-hint'), findsOneWidget);
        expect(
          find.textContaining('点击「管理加密密钥」生成或导入密钥'),
          findsOneWidget,
        );
        await _openKeys(tester);
        expect(_textOfKey(tester, 'backup-key-status-enabled'), '未启用');
        expect(_textOfKey(tester, 'backup-key-status-key'), '无当前密钥');
        expect(_textOfKey(tester, 'backup-key-status-algorithm'), 'FutureCipher-9');
        expect(_textOfKey(tester, 'backup-key-status-created'), '—');
        expect(_key('backup-key-no-key-hint'), findsOneWidget);
        expect(_enabled(tester, 'backup-key-generate'), isTrue);
        expect(_enabled(tester, 'backup-key-import'), isTrue);
        expect(_enabled(tester, 'backup-key-export'), isFalse);
        expect(_enabled(tester, 'backup-key-deprecate'), isFalse);
        expect(_enabled(tester, 'backup-key-force-delete'), isTrue);
        await _tapAndSettle(tester, 'backup-key-close');
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Generate new key', () {
    testWidgets(
      'no-key default AES: confirmation required with backup warning, cancel sends nothing; gated generation shows loading/prevents duplicates; reveal warning/key/copy multiple times; close removes plaintext from tree and updates status; reopen never restores plaintext',
      (tester) async {
        final FakeBackupRepository repo = _repoNoKey();
        const String generatedKey = 'Z2VuZXJhdGVkLWFlcy1sb25nLWtleS1mb3Itd2lkZ2V0LXRlc3Q=';
        repo.generateKeyOverride = generatedKey;
        final _KeyUi h = await _open(tester, repo);
        await _openKeys(tester);

        await _tapAndSettle(tester, 'backup-key-generate');
        expect(_key('backup-key-generate-confirm-dialog'), findsOneWidget);
        expect(find.text('生成新的加密主密钥？'), findsOneWidget);
        expect(
          find.textContaining('生成后仅在结果中显示'),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: _key('backup-key-generate-confirm-dialog'),
            matching: find.textContaining('旧当前密钥会转入历史'),
          ),
          findsNothing,
        );
        await _tapAndSettle(tester, 'backup-key-generate-cancel');
        expect(_key('backup-key-generate-confirm-dialog'), findsNothing);
        expect(repo.generateCalls, isEmpty);
        expect(_key('backup-key-reveal-dialog'), findsNothing);

        final Completer<void> gate = Completer<void>();
        repo.generateGate = gate;
        await _tapAndSettle(tester, 'backup-key-generate');
        await _tapOnly(tester, 'backup-key-generate-confirm');
        await tester.pump();
        expect(repo.generateCalls, <String?>[null]);
        expect(_enabled(tester, 'backup-key-generate'), isFalse);
        expect(_enabled(tester, 'backup-key-import'), isFalse);
        expect(_enabled(tester, 'backup-key-export'), isFalse);
        expect(_enabled(tester, 'backup-key-deprecate'), isFalse);
        expect(_enabled(tester, 'backup-key-force-delete'), isFalse);
        expect(_enabled(tester, 'backup-key-close'), isFalse);
        expect(_enabled(tester, 'backup-key-algorithm-aes'), isFalse);
        expect(_enabled(tester, 'backup-key-algorithm-chacha'), isFalse);
        expect(
          _enabled(tester, 'backup-key-import-input'),
          isFalse,
        );
        expect(find.text('正在生成…'), findsOneWidget);
        expect(
          find.descendant(
            of: _key('backup-key-generate'),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        expect(_key('backup-key-reveal-dialog'), findsNothing);
        expect(_key('backup-key-error'), findsNothing);
        // Disabled generate ignores duplicate taps.
        await tester.tap(_key('backup-key-generate'), warnIfMissed: false);
        await tester.pump();
        expect(repo.generateCalls, hasLength(1));

        gate.complete();
        await tester.pumpAndSettle();
        expect(_key('backup-key-reveal-dialog'), findsOneWidget);
        expect(_key('backup-key-dialog'), findsOneWidget);
        expect(_key('backup-key-reveal-title'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-key-reveal-title'), '请立即保存新的加密主密钥');
        final String warning = _textOfKey(tester, 'backup-key-reveal-warning');
        expect(warning, contains('请立即复制并妥善保存主密钥'));
        expect(warning, contains('任何人获得该密钥都能解密你的加密备份'));
        expect(warning, contains('此密钥不会再次自动显示'));
        expect(_revealValue(tester), generatedKey);
        expect(repo.currentKey, generatedKey);
        expect(repo.encryptionHasKey, isTrue);
        expect(repo.encryptionEnabled, isTrue);
        expect(repo.generateCalls, <String?>[null]);

        // Copy can be repeated; SnackBar never contains the key.
        await _tapAndSettle(tester, 'backup-key-copy');
        expect(h.clip.texts, <String>[generatedKey]);
        expect(find.text('密钥已复制到剪贴板'), findsOneWidget);
        await _tapAndSettle(tester, 'backup-key-copy');
        expect(h.clip.texts, <String>[generatedKey, generatedKey]);
        expect(find.textContaining(generatedKey), findsWidgets); // selectable value only
        // No SnackBar/message displays the plaintext itself.
        expect(
          find.descendant(
            of: find.byType(SnackBar),
            matching: find.textContaining(generatedKey),
          ),
          findsNothing,
        );

        await _tapAndSettle(tester, 'backup-key-reveal-close');
        expect(_key('backup-key-reveal-dialog'), findsNothing);
        expect(_key('backup-key-dialog'), findsOneWidget);
        expect(find.textContaining(generatedKey), findsNothing);
        expect(_key('backup-key-status-key'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-key-status-key'), '已有当前密钥');
        expect(_textOfKey(tester, 'backup-key-status-enabled'), '已启用');
        expect(_textOfKey(tester, 'backup-key-status-algorithm'), 'AES-256-GCM');
        expect(
          _textOfKey(tester, 'backup-key-status-created'),
          isNot('—'),
        );
        expect(_key('backup-key-no-key-hint'), findsNothing);
        expect(_enabled(tester, 'backup-key-export'), isTrue);
        expect(_enabled(tester, 'backup-key-deprecate'), isTrue);
        expect(_enabled(tester, 'backup-key-generate'), isTrue);

        await _tapAndSettle(tester, 'backup-key-close');
        expect(_key('backup-key-dialog'), findsNothing);
        expect(find.textContaining(generatedKey), findsNothing);
        // Page panel is authoritative-updated too.
        expect(_textOfKey(tester, 'backup-status-encryption-key'), '已有密钥');
        expect(_textOfKey(tester, 'backup-status-encryption-enabled'), '已启用');
        expect(_textOfKey(tester, 'backup-status-encryption-algorithm'), 'AES-256-GCM');
        expect(_key('backup-encryption-no-key-hint'), findsNothing);

        // Reopening never restores the previous plaintext result.
        await _openKeys(tester);
        expect(_key('backup-key-reveal-dialog'), findsNothing);
        expect(find.textContaining(generatedKey), findsNothing);
        expect(_textOfKey(tester, 'backup-key-status-key'), '已有当前密钥');
        expect(_key('backup-key-import-input'), findsOneWidget);
        expect(_importText(tester), isEmpty);
        await _tapAndSettle(tester, 'backup-key-close');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'existing-key confirmation includes rotation warning; ChaCha selection sends exact algorithm; failure keeps management dialog + algorithm selection + inline Core message without reveal or blank result, retry succeeds',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        final _KeyUi h = await _open(tester, repo);
        final String oldKey = repo.currentKey!;
        await _openKeys(tester);
        expect(_chipSelected(tester, 'backup-key-algorithm-aes'), isTrue);
        await _tapAndSettle(tester, 'backup-key-algorithm-chacha');
        expect(_chipSelected(tester, 'backup-key-algorithm-aes'), isFalse);
        expect(_chipSelected(tester, 'backup-key-algorithm-chacha'), isTrue);

        await _tapAndSettle(tester, 'backup-key-generate');
        expect(_key('backup-key-generate-confirm-dialog'), findsOneWidget);
        final String body = tester
            .widget<Text>(
              find.descendant(
                of: _key('backup-key-generate-confirm-dialog'),
                matching: find.byType(Text),
              ).at(1),
            )
            .data ?? '';
        expect(body, contains('将生成新的当前主密钥'));
        expect(body, contains('旧当前密钥会转入历史仅用于解密旧文件'));
        expect(body, contains('新密钥关闭后只能再次导出查看'));
        expect(body, contains('请立即安全备份'));
        await _tapAndSettle(tester, 'backup-key-generate-cancel');
        expect(repo.generateCalls, isEmpty);

        repo.generateError = const CoreException(
          code: 'internal',
          message: '只读模式，无法生成加密密钥',
          retryable: false,
        );
        await _tapAndSettle(tester, 'backup-key-generate');
        await _tapAndSettle(tester, 'backup-key-generate-confirm');
        expect(_key('backup-key-dialog'), findsOneWidget);
        expect(_key('backup-key-reveal-dialog'), findsNothing);
        expect(_key('backup-key-error'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-key-error-text'), '只读模式，无法生成加密密钥');
        expect(_chipSelected(tester, 'backup-key-algorithm-chacha'), isTrue);
        expect(repo.generateCalls, <String?>['ChaCha20-Poly1305']);
        expect(repo.currentKey, oldKey);
        expect(repo.deprecatedKeys, isEmpty);
        expect(_textOfKey(tester, 'backup-key-status-key'), '已有当前密钥');
        expect(_enabled(tester, 'backup-key-generate'), isTrue);
        expect(_enabled(tester, 'backup-key-close'), isTrue);
        expect(tester.takeException(), isNull);

        // Clear failure; retry with ChaCha succeeds and rotates old key.
        repo.generateError = null;
        const String newKey = 'Y2hhY2hhLWdlbmVyYXRlZC1rZXktZm9yLXdpZGdldA==';
        repo.generateKeyOverride = newKey;
        await _tapAndSettle(tester, 'backup-key-generate');
        await _tapAndSettle(tester, 'backup-key-generate-confirm');
        expect(_key('backup-key-reveal-dialog'), findsOneWidget);
        expect(_revealValue(tester), newKey);
        expect(repo.generateCalls, <String?>[
          'ChaCha20-Poly1305',
          'ChaCha20-Poly1305',
        ]);
        expect(repo.deprecatedKeys, <String>[oldKey]);
        await _tapAndSettle(tester, 'backup-key-reveal-close');
        expect(_key('backup-key-reveal-dialog'), findsNothing);
        expect(_textOfKey(tester, 'backup-key-status-algorithm'), 'ChaCha20-Poly1305');
        expect(_textOfKey(tester, 'backup-key-status-key'), '已有当前密钥');
        expect(_key('backup-key-error'), findsNothing);
        await _tapAndSettle(tester, 'backup-key-close');
        expect(_textOfKey(tester, 'backup-status-encryption-algorithm'), 'ChaCha20-Poly1305');
        expect(find.textContaining(newKey), findsNothing);
        expect(h.clip.texts, isEmpty); // generation does not auto-copy
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Import key', () {
    testWidgets(
      'empty/blank rejected inline with zero calls before confirmation; existing key requires rotation confirm; gated ChaCha import trims, disables controls/prevents duplicate, clears input, refreshes status/manager and toasts',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        )..encryptionEnabled = true;
        final _KeyUi h = await _open(tester, repo);
        final String oldKey = repo.currentKey!;
        final DateTime oldCreated = repo.encryptionKeyCreatedAt!;
        await _openKeys(tester);
        await _tapAndSettle(tester, 'backup-key-algorithm-chacha');

        await _tapAndSettle(tester, 'backup-key-import');
        expect(_key('backup-key-import-confirm-dialog'), findsNothing);
        expect(find.text('请输入要导入的加密密钥'), findsOneWidget);
        expect(repo.importCalls, isEmpty);
        await _enterImport(tester, '   \n  ');
        await _tapAndSettle(tester, 'backup-key-import');
        expect(find.text('请输入要导入的加密密钥'), findsOneWidget);
        expect(repo.importCalls, isEmpty);
        expect(_key('backup-key-import-confirm-dialog'), findsNothing);
        expect(_key('backup-key-error'), findsNothing);

        const String secret = 'aW1wb3J0LXNlY3JldC1rZXktZm9yLXdpZGdldA==';
        await _enterImport(tester, '  $secret \n');
        await _tapAndSettle(tester, 'backup-key-import');
        expect(_key('backup-key-import-confirm-dialog'), findsOneWidget);
        expect(find.text('导入新密钥并替换当前密钥？'), findsOneWidget);
        expect(
          find.textContaining('旧当前密钥会转入历史仅用于解密旧文件'),
          findsOneWidget,
        );
        expect(repo.importCalls, isEmpty);
        await _tapAndSettle(tester, 'backup-key-import-cancel');
        expect(_key('backup-key-import-confirm-dialog'), findsNothing);
        expect(repo.importCalls, isEmpty);
        expect(_importText(tester), '  $secret \n');
        expect(_key('backup-key-dialog'), findsOneWidget);

        final Completer<void> gate = Completer<void>();
        repo.importGate = gate;
        await _tapAndSettle(tester, 'backup-key-import');
        await _tapOnly(tester, 'backup-key-import-confirm');
        await tester.pump();
        expect(repo.importCalls, hasLength(1));
        expect(repo.importCalls.single.key, secret);
        expect(repo.importCalls.single.algorithm, 'ChaCha20-Poly1305');
        expect(repo.currentKey, oldKey);
        expect(find.text('正在导入…'), findsOneWidget);
        for (final String key in <String>[
          'backup-key-generate',
          'backup-key-import',
          'backup-key-export',
          'backup-key-deprecate',
          'backup-key-force-delete',
          'backup-key-close',
          'backup-key-algorithm-aes',
          'backup-key-algorithm-chacha',
          'backup-key-import-input',
        ]) {
          expect(_enabled(tester, key), isFalse, reason: key);
        }
        await tester.tap(_key('backup-key-import'), warnIfMissed: false);
        await tester.pump();
        expect(repo.importCalls, hasLength(1));
        expect(_importText(tester), '  $secret \n');

        gate.complete();
        await tester.pumpAndSettle();
        expect(repo.importCalls, hasLength(1));
        expect(repo.currentKey, secret);
        expect(repo.deprecatedKeys, <String>[oldKey]);
        expect(repo.encryptionHasKey, isTrue);
        expect(repo.encryptionEnabled, isTrue);
        expect(repo.encryptionAlgorithm, 'ChaCha20Poly1305');
        expect(repo.encryptionKeyCreatedAt!.isAfter(oldCreated), isTrue);
        expect(_key('backup-key-dialog'), findsOneWidget);
        expect(_importText(tester), isEmpty);
        expect(find.text('加密密钥已导入并设为当前密钥'), findsOneWidget);
        expect(find.textContaining(secret), findsNothing);
        expect(_textOfKey(tester, 'backup-key-status-enabled'), '已启用');
        expect(_textOfKey(tester, 'backup-key-status-key'), '已有当前密钥');
        expect(_textOfKey(tester, 'backup-key-status-algorithm'), 'ChaCha20-Poly1305');
        expect(
          _textOfKey(tester, 'backup-key-status-created'),
          AppFormatters.dateTime(repo.encryptionKeyCreatedAt!),
        );
        expect(_key('backup-key-error'), findsNothing);
        expect(_enabled(tester, 'backup-key-import'), isTrue);
        expect(_enabled(tester, 'backup-key-close'), isTrue);
        expect(_chipSelected(tester, 'backup-key-algorithm-chacha'), isTrue);
        expect(find.byType(SelectableText), findsNothing);
        await _tapAndSettle(tester, 'backup-key-close');
        expect(find.textContaining(secret), findsNothing);
        expect(_textOfKey(tester, 'backup-status-encryption-key'), '已有密钥');
        expect(_textOfKey(tester, 'backup-status-encryption-algorithm'), 'ChaCha20-Poly1305');
        expect(h.clip.texts, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'no-current-key import skips rotation confirm and sets state; failure keeps input/management dialog, shows sanitized Core message (never echoes key) and resets busy; no reveal/plaintext leak',
      (tester) async {
        final FakeBackupRepository repo = _repoNoKey();
        final _KeyUi h = await _open(tester, repo);
        await _openKeys(tester);
        const String firstSecret = 'Zmlyc3QtaW1wb3J0ZWQta2V5LWZvci10ZXN0';
        await _enterImport(tester, '  $firstSecret  ');
        await _tapAndSettle(tester, 'backup-key-import');
        expect(_key('backup-key-import-confirm-dialog'), findsNothing);
        expect(repo.importCalls, hasLength(1));
        expect(repo.importCalls.single.key, firstSecret);
        expect(repo.importCalls.single.algorithm, isNull);
        expect(repo.currentKey, firstSecret);
        expect(repo.encryptionHasKey, isTrue);
        expect(repo.encryptionEnabled, isTrue);
        expect(repo.encryptionAlgorithm, 'Aes256Gcm');
        expect(_importText(tester), isEmpty);
        expect(find.text('加密密钥已导入并设为当前密钥'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-key-status-key'), '已有当前密钥');
        expect(find.textContaining(firstSecret), findsNothing);
        expect(_key('backup-key-reveal-dialog'), findsNothing);

        const String badSecret = 'YmFkLWtleS1mYWlsdXJlLXNlY3JldA==';
        final String keyBefore = repo.currentKey!;
        repo.importError = CoreException(
          code: 'invalid_argument',
          message: '密钥格式无效：$badSecret',
          retryable: false,
        );
        await _enterImport(tester, '  $badSecret  ');
        await _tapAndSettle(tester, 'backup-key-import');
        // Existing current key -> confirm dialog first.
        expect(_key('backup-key-import-confirm-dialog'), findsOneWidget);
        await _tapAndSettle(tester, 'backup-key-import-confirm');
        expect(_key('backup-key-dialog'), findsOneWidget);
        expect(_key('backup-key-error'), findsOneWidget);
        final String errorText = _textOfKey(tester, 'backup-key-error-text');
        expect(errorText, contains('密钥格式无效'));
        expect(errorText, isNot(contains(badSecret)));
        expect(errorText, contains('[REDACTED]'));
        expect(_importText(tester), '  $badSecret  ');
        expect(repo.importCalls, hasLength(2));
        expect(repo.currentKey, keyBefore);
        expect(repo.encryptionHasKey, isTrue);
        expect(_textOfKey(tester, 'backup-key-status-key'), '已有当前密钥');
        expect(_enabled(tester, 'backup-key-import'), isTrue);
        expect(_enabled(tester, 'backup-key-close'), isTrue);
        expect(_key('backup-key-reveal-dialog'), findsNothing);
        expect(h.clip.texts, isEmpty);

        // Editing clears the inline error; clearing the error script allows retry.
        await _enterImport(tester, '  c2Vjb25kLWdvb2Qta2V5  ');
        expect(_key('backup-key-error'), findsNothing);
        repo.importError = null;
        await _tapAndSettle(tester, 'backup-key-import');
        await _tapAndSettle(tester, 'backup-key-import-confirm');
        expect(repo.currentKey, 'c2Vjb25kLWdvb2Qta2V5');
        expect(repo.deprecatedKeys, <String>[firstSecret]);
        expect(_importText(tester), isEmpty);
        expect(_key('backup-key-error'), findsNothing);
        expect(find.text('加密密钥已导入并设为当前密钥'), findsOneWidget);
        expect(find.textContaining('c2Vjb25kLWdvb2Qta2V5'), findsNothing);
        await _tapAndSettle(tester, 'backup-key-close');
        expect(find.textContaining(badSecret), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Export, deprecate and force-delete', () {
    testWidgets(
      'export requires plaintext warning confirmation; cancel sends nothing; gated export shows loading/disables controls/prevents duplicate; reveal shows current key/title/warning, copy works, close clears plaintext; failure shows inline Core message and management survives',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        final String currentKey = repo.currentKey!;
        final _KeyUi h = await _open(tester, repo);
        await _openKeys(tester);

        await _tapAndSettle(tester, 'backup-key-export');
        expect(_key('backup-key-export-confirm-dialog'), findsOneWidget);
        expect(find.text('显示明文主密钥？'), findsOneWidget);
        expect(find.textContaining('接下来将显示当前主密钥的明文'), findsOneWidget);
        expect(find.textContaining('请确认周围无人窥屏'), findsOneWidget);
        expect(find.textContaining('不会写入磁盘'), findsOneWidget);
        await _tapAndSettle(tester, 'backup-key-export-cancel');
        expect(_key('backup-key-export-confirm-dialog'), findsNothing);
        expect(repo.exportCalls, 0);
        expect(_key('backup-key-reveal-dialog'), findsNothing);

        final Completer<void> gate = Completer<void>();
        repo.exportGate = gate;
        await _tapAndSettle(tester, 'backup-key-export');
        await _tapOnly(tester, 'backup-key-export-confirm');
        await tester.pump();
        expect(repo.exportCalls, 1);
        expect(find.text('正在导出…'), findsOneWidget);
        for (final String key in <String>[
          'backup-key-generate',
          'backup-key-import',
          'backup-key-export',
          'backup-key-deprecate',
          'backup-key-force-delete',
          'backup-key-close',
          'backup-key-algorithm-aes',
          'backup-key-algorithm-chacha',
          'backup-key-import-input',
        ]) {
          expect(_enabled(tester, key), isFalse, reason: key);
        }
        expect(_key('backup-key-reveal-dialog'), findsNothing);
        await tester.tap(_key('backup-key-export'), warnIfMissed: false);
        await tester.pump();
        expect(repo.exportCalls, 1);
        gate.complete();
        await tester.pumpAndSettle();

        expect(_key('backup-key-reveal-dialog'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-key-reveal-title'), '当前加密主密钥');
        expect(_revealValue(tester), currentKey);
        expect(
          _textOfKey(tester, 'backup-key-reveal-warning'),
          contains('任何人获得该密钥都能解密你的加密备份'),
        );
        await _tapAndSettle(tester, 'backup-key-copy');
        expect(h.clip.lastText, currentKey);
        expect(find.text('密钥已复制到剪贴板'), findsOneWidget);
        await _tapAndSettle(tester, 'backup-key-reveal-close');
        expect(_key('backup-key-reveal-dialog'), findsNothing);
        expect(_key('backup-key-dialog'), findsOneWidget);
        expect(find.textContaining(currentKey), findsNothing);
        // Export itself didn't change status.
        expect(_textOfKey(tester, 'backup-key-status-key'), '已有当前密钥');
        expect(_textOfKey(tester, 'backup-key-status-algorithm'), 'AES-256-GCM');
        expect(repo.currentKey, currentKey);
        expect(repo.encryptionStatusCalls, 1); // only initial; export doesn't mutate status

        // Failure path: inline Core message, management dialog survives,
        // no reveal dialog, controls re-enabled.
        repo.exportError = const CoreException(
          code: 'internal',
          message: '读取当前主密钥失败',
          retryable: true,
        );
        await _tapAndSettle(tester, 'backup-key-export');
        await _tapAndSettle(tester, 'backup-key-export-confirm');
        expect(_key('backup-key-reveal-dialog'), findsNothing);
        expect(_key('backup-key-dialog'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-key-error-text'), '读取当前主密钥失败');
        expect(_enabled(tester, 'backup-key-export'), isTrue);
        expect(_enabled(tester, 'backup-key-close'), isTrue);
        expect(find.textContaining(currentKey), findsNothing);
        expect(repo.exportCalls, 2);
        expect(repo.currentKey, currentKey);
        repo.exportError = null;
        await _tapAndSettle(tester, 'backup-key-close');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'deprecate current key requires confirmation; cancel sends nothing; gated action shows loading/disables all/prevents duplicate; success disables encryption/export and preserves history; failure keeps management/state and shows Core message',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        final _KeyUi h = await _open(tester, repo);
        final String oldKey = repo.currentKey!;
        await _openKeys(tester);

        await _tapAndSettle(tester, 'backup-key-deprecate');
        expect(_key('backup-key-deprecate-dialog'), findsOneWidget);
        expect(find.text('废弃当前加密密钥？'), findsOneWidget);
        expect(find.textContaining('将停用自动备份加密并把当前密钥移入历史'), findsOneWidget);
        expect(find.textContaining('历史密钥保留用于解密旧加密文件'), findsOneWidget);
        expect(find.textContaining('之后加密备份需重新生成或导入密钥'), findsOneWidget);
        await _tapAndSettle(tester, 'backup-key-deprecate-cancel');
        expect(_key('backup-key-deprecate-dialog'), findsNothing);
        expect(repo.deleteCalls, 0);
        expect(repo.encryptionHasKey, isTrue);
        expect(_key('backup-key-dialog'), findsOneWidget);

        final Completer<void> gate = Completer<void>();
        repo.deleteGate = gate;
        await _tapAndSettle(tester, 'backup-key-deprecate');
        await _tapOnly(tester, 'backup-key-deprecate-confirm');
        await tester.pump();
        expect(repo.deleteCalls, 1);
        expect(find.text('正在废弃…'), findsOneWidget);
        for (final String key in <String>[
          'backup-key-generate',
          'backup-key-import',
          'backup-key-export',
          'backup-key-deprecate',
          'backup-key-force-delete',
          'backup-key-close',
          'backup-key-algorithm-aes',
          'backup-key-algorithm-chacha',
          'backup-key-import-input',
        ]) {
          expect(_enabled(tester, key), isFalse, reason: key);
        }
        expect(repo.encryptionHasKey, isTrue);
        await tester.tap(_key('backup-key-deprecate'), warnIfMissed: false);
        await tester.pump();
        expect(repo.deleteCalls, 1);
        gate.complete();
        await tester.pumpAndSettle();
        expect(_key('backup-key-dialog'), findsOneWidget);
        expect(repo.deleteCalls, 1);
        expect(repo.currentKey, isNull);
        expect(repo.encryptionHasKey, isFalse);
        expect(repo.encryptionEnabled, isFalse);
        expect(repo.deprecatedKeys, <String>[oldKey]);
        expect(_textOfKey(tester, 'backup-key-status-enabled'), '未启用');
        expect(_textOfKey(tester, 'backup-key-status-key'), '无当前密钥');
        expect(_textOfKey(tester, 'backup-key-status-created'), '—');
        expect(_key('backup-key-no-key-hint'), findsOneWidget);
        expect(_enabled(tester, 'backup-key-export'), isFalse);
        expect(_enabled(tester, 'backup-key-deprecate'), isFalse);
        expect(_enabled(tester, 'backup-key-generate'), isTrue);
        expect(_enabled(tester, 'backup-key-import'), isTrue);
        expect(_enabled(tester, 'backup-key-force-delete'), isTrue);
        expect(_enabled(tester, 'backup-key-close'), isTrue);
        expect(find.text('已废弃当前加密密钥，历史密钥已保留用于解密旧文件'), findsOneWidget);
        expect(_key('backup-key-error'), findsNothing);

        // Restore key via import, then scripted deprecate failure.
        await _enterImport(tester, 'cmVzdG9yZWQta2V5LWZvci1kZXByZWNhdGU=');
        await _tapAndSettle(tester, 'backup-key-import');
        expect(repo.encryptionHasKey, isTrue);
        final String restoredKey = repo.currentKey!;
        final List<String> historyBefore = List<String>.of(repo.deprecatedKeys);
        repo.deleteError = const CoreException(
          code: 'internal',
          message: '废弃密钥失败：只读模式',
          retryable: false,
        );
        await _tapAndSettle(tester, 'backup-key-deprecate');
        await _tapAndSettle(tester, 'backup-key-deprecate-confirm');
        expect(_key('backup-key-dialog'), findsOneWidget);
        expect(_key('backup-key-error'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-key-error-text'), '废弃密钥失败：只读模式');
        expect(repo.deleteCalls, 2);
        expect(repo.currentKey, restoredKey);
        expect(repo.deprecatedKeys, historyBefore);
        expect(_textOfKey(tester, 'backup-key-status-key'), '已有当前密钥');
        expect(_textOfKey(tester, 'backup-key-status-enabled'), '已启用');
        expect(_enabled(tester, 'backup-key-export'), isTrue);
        expect(_enabled(tester, 'backup-key-deprecate'), isTrue);
        expect(_enabled(tester, 'backup-key-close'), isTrue);
        expect(_enabled(tester, 'backup-key-import-input'), isTrue);
        repo.deleteError = null;
        await _tapAndSettle(tester, 'backup-key-close');
        expect(h.clip.texts, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'force-delete requires strong confirmation with unchecked-by-default acknowledgement; unacked/cancel send zero; gated confirm shows loading/disables/prevents duplicate; success clears current+history, toast and no-key state',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        final String oldKey = repo.currentKey!;
        // Seed a rotated current key + history synchronously (no fake timer
        // awaits inside testWidgets); force-delete must clear both.
        const String currentKey = 'Y2hhY2hhLXNlZWRlZC1oaXN0b3J5LWtleQ==';
        repo.currentKey = currentKey;
        repo.deprecatedKeys.add(oldKey);
        repo.encryptionAlgorithm = 'ChaCha20Poly1305';
        repo.encryptionKeyCreatedAt = DateTime.utc(2026, 12, 19, 4);
        expect(repo.deprecatedKeys, <String>[oldKey]);
        final _KeyUi h = await _open(tester, repo);
        await _openKeys(tester);

        await _tapAndSettle(tester, 'backup-key-force-delete');
        expect(_key('backup-force-delete-dialog'), findsOneWidget);
        expect(find.text('永久清除全部加密密钥？'), findsOneWidget);
        final String warning = _textOfKey(tester, 'backup-force-delete-warning');
        expect(warning, contains('永久删除当前及所有历史加密密钥'));
        expect(warning, contains('所有已加密备份文件将永远无法解密'));
        expect(warning, contains('不可恢复'));
        expect(
          tester.widget<Checkbox>(_key('backup-force-delete-ack')).value,
          isFalse,
        );
        expect(_enabled(tester, 'backup-force-delete-confirm'), isFalse);
        await tester.tap(
          _key('backup-force-delete-confirm'),
          warnIfMissed: false,
        );
        await tester.pump();
        expect(repo.forceDeleteCalls, 0);
        expect(repo.encryptionHasKey, isTrue);
        await _tapAndSettle(tester, 'backup-force-delete-cancel');
        expect(_key('backup-force-delete-dialog'), findsNothing);
        expect(repo.forceDeleteCalls, 0);
        expect(_key('backup-key-dialog'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-key-status-key'), '已有当前密钥');

        await _tapAndSettle(tester, 'backup-key-force-delete');
        expect(
          tester.widget<Checkbox>(_key('backup-force-delete-ack')).value,
          isFalse,
        );
        await _tapAndSettle(tester, 'backup-force-delete-ack');
        expect(
          tester.widget<Checkbox>(_key('backup-force-delete-ack')).value,
          isTrue,
        );
        expect(_enabled(tester, 'backup-force-delete-confirm'), isTrue);
        final Completer<void> gate = Completer<void>();
        repo.forceDeleteGate = gate;
        await _tapOnly(tester, 'backup-force-delete-confirm');
        await tester.pump();
        expect(repo.forceDeleteCalls, 1);
        expect(find.text('正在永久清除…'), findsOneWidget);
        expect(_key('backup-force-delete-dialog'), findsOneWidget);
        expect(_enabled(tester, 'backup-force-delete-confirm'), isFalse);
        expect(_enabled(tester, 'backup-force-delete-cancel'), isFalse);
        expect(_enabled(tester, 'backup-force-delete-ack'), isFalse);
        expect(repo.currentKey, currentKey);
        expect(repo.deprecatedKeys, <String>[oldKey]);
        await tester.tap(
          _key('backup-force-delete-confirm'),
          warnIfMissed: false,
        );
        await tester.pump();
        expect(repo.forceDeleteCalls, 1);

        gate.complete();
        await tester.pumpAndSettle();
        expect(_key('backup-force-delete-dialog'), findsNothing);
        expect(_key('backup-key-dialog'), findsOneWidget);
        expect(find.text('已永久清除全部加密密钥'), findsOneWidget);
        expect(repo.forceDeleteCalls, 1);
        expect(repo.currentKey, isNull);
        expect(repo.deprecatedKeys, isEmpty);
        expect(repo.encryptionHasKey, isFalse);
        expect(repo.encryptionEnabled, isFalse);
        expect(_textOfKey(tester, 'backup-key-status-enabled'), '未启用');
        expect(_textOfKey(tester, 'backup-key-status-key'), '无当前密钥');
        expect(_textOfKey(tester, 'backup-key-status-created'), '—');
        expect(_key('backup-key-no-key-hint'), findsOneWidget);
        expect(_enabled(tester, 'backup-key-export'), isFalse);
        expect(_enabled(tester, 'backup-key-deprecate'), isFalse);
        expect(_enabled(tester, 'backup-key-generate'), isTrue);
        expect(_enabled(tester, 'backup-key-import'), isTrue);
        expect(_enabled(tester, 'backup-key-force-delete'), isTrue);
        expect(_enabled(tester, 'backup-key-close'), isTrue);
        expect(_key('backup-key-error'), findsNothing);
        await _tapAndSettle(tester, 'backup-key-close');
        expect(_textOfKey(tester, 'backup-status-encryption-key'), '无密钥');
        expect(_key('backup-encryption-no-key-hint'), findsOneWidget);
        expect(find.textContaining(currentKey), findsNothing);
        expect(h.clip.texts, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'force-delete failure keeps dialog open with checkbox checked and error message; state/history intact and busy reset; retry after clearing error succeeds',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        final String currentKey = repo.currentKey!;
        final _KeyUi h = await _open(tester, repo);
        await _openKeys(tester);
        await _tapAndSettle(tester, 'backup-key-force-delete');
        await _tapAndSettle(tester, 'backup-force-delete-ack');
        repo.forceDeleteError = const CoreException(
          code: 'internal',
          message: '强制清除密钥失败：密钥文件被占用',
          retryable: false,
        );
        await _tapAndSettle(tester, 'backup-force-delete-confirm');
        await tester.pumpAndSettle();
        expect(_key('backup-force-delete-dialog'), findsOneWidget);
        expect(_key('backup-force-delete-error'), findsOneWidget);
        expect(
          _textOfKey(tester, 'backup-force-delete-error-text'),
          '强制清除密钥失败：密钥文件被占用',
        );
        expect(
          tester.widget<Checkbox>(_key('backup-force-delete-ack')).value,
          isTrue,
        );
        expect(_enabled(tester, 'backup-force-delete-confirm'), isTrue);
        expect(_enabled(tester, 'backup-force-delete-cancel'), isTrue);
        expect(_enabled(tester, 'backup-force-delete-ack'), isTrue);
        expect(repo.forceDeleteCalls, 1);
        expect(repo.currentKey, currentKey);
        expect(repo.encryptionHasKey, isTrue);
        expect(repo.encryptionEnabled, isTrue);
        expect(repo.deprecatedKeys, isEmpty);
        expect(find.text('已永久清除全部加密密钥'), findsNothing);
        expect(_key('backup-key-dialog'), findsOneWidget);

        repo.forceDeleteError = null;
        await _tapAndSettle(tester, 'backup-force-delete-confirm');
        expect(_key('backup-force-delete-dialog'), findsNothing);
        expect(repo.forceDeleteCalls, 2);
        expect(repo.currentKey, isNull);
        expect(repo.encryptionHasKey, isFalse);
        expect(find.text('已永久清除全部加密密钥'), findsOneWidget);
        expect(_key('backup-key-dialog'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-key-status-key'), '无当前密钥');
        await _tapAndSettle(tester, 'backup-key-close');
        expect(h.clip.texts, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Events, session cleanup and phone layout', () {
    testWidgets(
      'event-driven silent refresh updates the open management dialog in place without closing it or showing loading skeleton; session logout dismisses key dialogs and clears reveal plaintext/input',
      (tester) async {
        final FakeCoreEventsSource events = FakeCoreEventsSource();
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        final _KeyUi h = await _open(tester, repo, events: events);
        final String originalKey = repo.currentKey!;
        await _openKeys(tester);
        expect(_textOfKey(tester, 'backup-key-status-algorithm'), 'AES-256-GCM');

        // Core changes from another path (rotated key) + backup event arrives.
        // Mutate synchronously so no fake timer is awaited outside pumping.
        const String rotatedKey = 'cm90YXRlZC1ldmVudC1rZXktZm9yLXRlc3Q=';
        final DateTime rotatedCreatedAt = DateTime.utc(2026, 12, 19, 4);
        repo.currentKey = rotatedKey;
        repo.deprecatedKeys.add(originalKey);
        repo.encryptionAlgorithm = 'ChaCha20Poly1305';
        repo.encryptionKeyCreatedAt = rotatedCreatedAt;
        events.emit(_backupEvent(seq: 1));
        await tester.pump(const Duration(milliseconds: 460));
        await tester.pumpAndSettle();
        expect(_key('backup-key-dialog'), findsOneWidget);
        expect(_key('backup-key-status-loading'), findsNothing);
        expect(_textOfKey(tester, 'backup-key-status-algorithm'), 'ChaCha20-Poly1305');
        expect(_textOfKey(tester, 'backup-key-status-key'), '已有当前密钥');
        expect(
          _textOfKey(tester, 'backup-key-status-created'),
          AppFormatters.dateTime(rotatedCreatedAt),
        );
        expect(find.textContaining(repo.currentKey!), findsNothing);
        expect(repo.deprecatedKeys, <String>[originalKey]);
        await _enterImport(tester, 'dW5zYXZlZC1pbnB1dC1rZXk=');

        // Copy an export into the reveal dialog, then log out while it is open:
        // the reveal route must be dismissed and its plaintext cleared from tree.
        await _tapAndSettle(tester, 'backup-key-export');
        await _tapAndSettle(tester, 'backup-key-export-confirm');
        expect(_key('backup-key-reveal-dialog'), findsOneWidget);
        final String revealed = _revealValue(tester);
        expect(revealed, repo.currentKey);
        await h.app.container.read(authControllerProvider.notifier).logout();
        await tester.pumpAndSettle();
        expect(_key('backup-key-reveal-dialog'), findsNothing);
        expect(_key('backup-key-dialog'), findsNothing);
        expect(find.byType(BackupKeyDialog), findsNothing);
        expect(find.byType(BackupPage), findsNothing);
        expect(find.textContaining(revealed), findsNothing);
        expect(find.textContaining('dW5zYXZlZC1pbnB1dC1rZXk='), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'phone 400x860: long management dialog, long generated-key reveal, copy/close, deprecate and force confirm dialogs fit/scroll without overflow and keep working',
      (tester) async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        final String longKey =
            'TG9uZ0dlbmVyYXRlZEtleUZvclBob25lTGF5b3V0VGVzdFdpdGhNb3JlQ2hhcmFjdGVyc1RoYW5Vc3VhbA==';
        repo.generateKeyOverride = longKey;
        final _KeyUi h = await _open(
          tester,
          repo,
          size: const Size(400, 860),
        );
        expect(_key('backup-manage-keys'), findsOneWidget);
        await _openKeys(tester);
        expect(tester.takeException(), isNull);
        for (final String key in <String>[
          'backup-key-status-enabled',
          'backup-key-status-key',
          'backup-key-status-algorithm',
          'backup-key-algorithm-aes',
          'backup-key-algorithm-chacha',
          'backup-key-generate',
          'backup-key-import-input',
          'backup-key-import',
          'backup-key-export',
          'backup-key-deprecate',
          'backup-key-force-delete',
        ]) {
          await tester.ensureVisible(_key(key));
          await tester.pump();
          expect(_key(key), findsOneWidget, reason: key);
        }
        expect(tester.takeException(), isNull);

        await _tapAndSettle(tester, 'backup-key-generate');
        expect(_key('backup-key-generate-confirm-dialog'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _tapAndSettle(tester, 'backup-key-generate-confirm');
        expect(_key('backup-key-reveal-dialog'), findsOneWidget);
        expect(_revealValue(tester), longKey);
        expect(tester.takeException(), isNull);
        await _tapAndSettle(tester, 'backup-key-copy');
        expect(h.clip.lastText, longKey);
        await _tapAndSettle(tester, 'backup-key-reveal-close');
        expect(_key('backup-key-reveal-dialog'), findsNothing);
        expect(_key('backup-key-dialog'), findsOneWidget);
        expect(_textOfKey(tester, 'backup-key-status-key'), '已有当前密钥');
        expect(find.textContaining(longKey), findsNothing);
        expect(tester.takeException(), isNull);

        // Phone deprecate confirmation + cancel fits.
        await _tapAndSettle(tester, 'backup-key-deprecate');
        expect(_key('backup-key-deprecate-dialog'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _tapAndSettle(tester, 'backup-key-deprecate-cancel');
        expect(_key('backup-key-deprecate-dialog'), findsNothing);
        expect(tester.takeException(), isNull);

        // Phone strong confirm dialog: warning/ack/confirm/cancel fit.
        await _tapAndSettle(tester, 'backup-key-force-delete');
        expect(_key('backup-force-delete-dialog'), findsOneWidget);
        await tester.ensureVisible(_key('backup-force-delete-ack'));
        await tester.pump();
        expect(tester.takeException(), isNull);
        await _tapAndSettle(tester, 'backup-force-delete-confirm');
        expect(_key('backup-force-delete-dialog'), findsOneWidget);
        expect(repo.forceDeleteCalls, 0);
        await _tapAndSettle(tester, 'backup-force-delete-cancel');
        expect(_key('backup-force-delete-dialog'), findsNothing);
        expect(_key('backup-key-dialog'), findsOneWidget);
        await _tapAndSettle(tester, 'backup-key-close');
        expect(_key('backup-key-dialog'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
