import 'package:baidupcs_app/app/router.dart';
import 'package:baidupcs_app/data/fake_transfer_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/features/files/files_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/fake_app_clipboard.dart';
import 'helpers/test_app.dart';

typedef _TransferHarness = ({
  AppHarness harness,
  FakeTransferRepository repo,
  FakeAppClipboard clip,
});

Future<_TransferHarness> _pumpFiles(
  WidgetTester tester, {
  FakeTransferRepository? repo,
  FakeAppClipboard? clip,
  Size size = const Size(1440, 1000),
}) async {
  final FakeTransferRepository repository =
      repo ?? FakeTransferRepository(latency: Duration.zero);
  final FakeAppClipboard clipboard = clip ?? FakeAppClipboard();
  final AppHarness harness = await pumpTestApp(
    tester,
    size: size,
    overrides: <Override>[
      transferRepositoryProvider.overrideWithValue(repository),
      appClipboardProvider.overrideWithValue(clipboard),
    ],
  );
  return (harness: harness, repo: repository, clip: clipboard);
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
}

Future<void> _openDialog(WidgetTester tester) async {
  await _tapVisible(
    tester,
    find.byKey(const ValueKey<String>('files-transfer-button')),
  );
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey<String>('transfer-dialog')), findsOneWidget);
}

Future<void> _enter(WidgetTester tester, String key, String text) async {
  final Finder finder = find.byKey(ValueKey<String>(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.enterText(finder, text);
  await tester.pump();
}

Future<void> _preview(WidgetTester tester) async {
  await _tapVisible(
    tester,
    find.byKey(const ValueKey<String>('transfer-preview-button')),
  );
  await tester.pumpAndSettle();
}

Future<void> _create(WidgetTester tester) async {
  await _tapVisible(
    tester,
    find.byKey(const ValueKey<String>('transfer-create-button')),
  );
  await tester.pumpAndSettle();
}

String _fieldText(WidgetTester tester, String key) {
  return tester
          .widget<TextField>(find.byKey(ValueKey<String>(key)))
          .controller
          ?.text ??
      '';
}

String _keyText(WidgetTester tester, String key) {
  return tester.widget<Text>(find.byKey(ValueKey<String>(key))).data ?? '';
}

bool _checked(WidgetTester tester, int fsId) {
  return tester
          .widget<Checkbox>(
            find.byKey(ValueKey<String>('transfer-file-checkbox-$fsId')),
          )
          .value ??
      false;
}

bool _enabled(WidgetTester tester, String key) {
  final Widget widget = tester.widget(find.byKey(ValueKey<String>(key)));
  if (widget is FilledButton) return widget.onPressed != null;
  if (widget is OutlinedButton) return widget.onPressed != null;
  if (widget is TextButton) return widget.onPressed != null;
  if (widget is Checkbox) return widget.onChanged != null;
  throw StateError('unsupported $widget');
}

void main() {
  group('Transfer dialog entry & validation', () {
    testWidgets(
      'desktop & phone entry buttons open a responsive dialog; cancel closes without requests',
      (tester) async {
        final _TransferHarness desktop = await _pumpFiles(tester);
        final Finder desktopButton = find.byKey(
          const ValueKey<String>('files-transfer-button'),
        );
        expect(desktopButton, findsOneWidget);
        expect(tester.widget(desktopButton), isA<OutlinedButton>());
        await _openDialog(tester);
        expect(find.text('转存分享链接'), findsOneWidget);
        expect(find.text('保存到当前网盘目录'), findsOneWidget);
        expect(_keyText(tester, 'transfer-target-path'), '目标目录：/');
        expect(_enabled(tester, 'transfer-create-button'), isFalse);
        expect(_enabled(tester, 'transfer-preview-button'), isTrue);
        await tester.tap(
          find.byKey(const ValueKey<String>('transfer-dialog-cancel')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('transfer-dialog')),
          findsNothing,
        );
        expect(desktop.repo.previewCalls, 0);
        expect(desktop.repo.createCalls, 0);
        expect(tester.takeException(), isNull);

        // Fresh app in phone size; header entry is an IconButton and dialog fits.
        final _TransferHarness phone = await _pumpFiles(
          tester,
          size: const Size(400, 860),
        );
        final Finder phoneButton = find.byKey(
          const ValueKey<String>('files-transfer-button'),
        );
        expect(phoneButton, findsOneWidget);
        expect(tester.widget(phoneButton), isA<IconButton>());
        await _openDialog(tester);
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey<String>('transfer-url-field')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-target-section')),
          findsOneWidget,
        );
        await _tapVisible(
          tester,
          find.byKey(const ValueKey<String>('transfer-dialog-cancel')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('transfer-dialog')),
          findsNothing,
        );
        expect(phone.repo.previewCalls, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'URL validation blocks empty/invalid links locally; paste button uses clipboard and shows empty/failure feedback',
      (tester) async {
        final FakeAppClipboard clip = FakeAppClipboard();
        final _TransferHarness ctx = await _pumpFiles(tester, clip: clip);
        await _openDialog(tester);
        await _preview(tester);
        expect(find.text('请输入分享链接'), findsOneWidget);
        expect(ctx.repo.previewCalls, 0);
        await _enter(tester, 'transfer-url-field', 'not-a-link');
        await _preview(tester);
        expect(
          find.text('请输入有效的百度网盘分享链接（http/https 或 pan.baidu.com）'),
          findsOneWidget,
        );
        expect(ctx.repo.previewCalls, 0);

        // Clipboard empty.
        await _tapVisible(
          tester,
          find.byKey(const ValueKey<String>('transfer-paste-button')),
        );
        await tester.pumpAndSettle();
        expect(find.text('剪贴板为空'), findsOneWidget);
        expect(_fieldText(tester, 'transfer-url-field'), 'not-a-link');

        // Clipboard read failure.
        clip.error = Exception('clipboard unavailable');
        await _tapVisible(
          tester,
          find.byKey(const ValueKey<String>('transfer-paste-button')),
        );
        await tester.pumpAndSettle();
        expect(find.text('无法读取剪贴板，请手动粘贴'), findsOneWidget);

        // Clipboard success fills URL; preview then works.
        clip
          ..error = null
          ..clipboardText = '  https://pan.baidu.com/s/1pasted  ';
        await _tapVisible(
          tester,
          find.byKey(const ValueKey<String>('transfer-paste-button')),
        );
        await tester.pumpAndSettle();
        expect(
          _fieldText(tester, 'transfer-url-field'),
          'https://pan.baidu.com/s/1pasted',
        );
        expect(
          find.text('请输入有效的百度网盘分享链接（http/https 或 pan.baidu.com）'),
          findsNothing,
        );
        await _preview(tester);
        expect(ctx.repo.previewCalls, 1);
        expect(
          ctx.repo.previewHistory.single.shareUrl,
          'https://pan.baidu.com/s/1pasted',
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-preview-section')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Preview selection & create', () {
    testWidgets(
      'preview defaults to all checked, supports toggle-all and subset; create forwards exact args with loading guard, closes, shows SnackBar, refreshes jobs and navigates to transfer tab',
      (tester) async {
        final _TransferHarness ctx = await _pumpFiles(tester);
        final FakeTransferRepository repo = ctx.repo;
        await _openDialog(tester);
        await _enter(
          tester,
          'transfer-url-field',
          '  https://pan.baidu.com/s/1abc  ',
        );
        await _preview(tester);
        expect(repo.previewCalls, 1);
        expect(
          repo.previewHistory.single.shareUrl,
          'https://pan.baidu.com/s/1abc',
        );
        expect(repo.previewHistory.single.password, isNull);
        expect(repo.previewHistory.single.num, 100);
        expect(
          find.byKey(const ValueKey<String>('transfer-preview-section')),
          findsOneWidget,
        );
        expect(find.text('选择要转存的文件（4）'), findsOneWidget);
        expect(_keyText(tester, 'transfer-selected-count'), '已选 4/4 项');
        for (final int fsId in <int>[501, 502, 503, 504]) {
          expect(_checked(tester, fsId), isTrue, reason: 'fsId $fsId');
        }
        expect(_enabled(tester, 'transfer-toggle-all'), isTrue);
        expect(find.text('取消全选'), findsOneWidget);
        expect(_enabled(tester, 'transfer-create-button'), isTrue);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey<String>('transfer-preview-section')),
            matching: find.text('文件夹'),
          ),
          findsOneWidget,
        );

        // Deselect all → create disabled, empty-selection message if forced.
        await _tapVisible(
          tester,
          find.byKey(const ValueKey<String>('transfer-toggle-all')),
        );
        await tester.pumpAndSettle();
        expect(_keyText(tester, 'transfer-selected-count'), '已选 0/4 项');
        for (final int fsId in <int>[501, 502, 503, 504]) {
          expect(_checked(tester, fsId), isFalse);
        }
        expect(_enabled(tester, 'transfer-create-button'), isFalse);
        expect(find.text('全选'), findsOneWidget);
        // Select all again, then uncheck 502 and 504 to create a subset.
        await _tapVisible(
          tester,
          find.byKey(const ValueKey<String>('transfer-toggle-all')),
        );
        await tester.pumpAndSettle();
        expect(_keyText(tester, 'transfer-selected-count'), '已选 4/4 项');
        for (final int fsId in <int>[502, 504]) {
          final Finder checkbox = find.byKey(
            ValueKey<String>('transfer-file-checkbox-$fsId'),
          );
          await tester.ensureVisible(checkbox);
          await tester.pumpAndSettle();
          await tester.tap(checkbox);
          await tester.pump();
        }
        expect(_keyText(tester, 'transfer-selected-count'), '已选 2/4 项');
        expect(_checked(tester, 501), isTrue);
        expect(_checked(tester, 503), isTrue);
        expect(_enabled(tester, 'transfer-create-button'), isTrue);

        // Create with latency: loading disables dialog controls and ignores duplicate taps.
        repo.latency = const Duration(milliseconds: 80);
        final Finder createButton = find.byKey(
          const ValueKey<String>('transfer-create-button'),
        );
        await _tapVisible(tester, createButton);
        await tester.pump();
        expect(repo.createCalls, 1);
        expect(tester.widget<FilledButton>(createButton).onPressed, isNull);
        expect(find.text('正在创建…'), findsOneWidget);
        expect(
          find.descendant(
            of: createButton,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        expect(
          tester
              .widget<TextField>(
                find.byKey(const ValueKey<String>('transfer-url-field')),
              )
              .enabled,
          isFalse,
        );
        expect(
          tester
              .widget<TextField>(
                find.byKey(const ValueKey<String>('transfer-password-field')),
              )
              .enabled,
          isFalse,
        );
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey<String>('transfer-dialog-cancel')),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<OutlinedButton>(
                find.byKey(const ValueKey<String>('transfer-preview-button')),
              )
              .onPressed,
          isNull,
        );
        expect(_enabled(tester, 'transfer-file-checkbox-501'), isFalse);
        await tester.tap(createButton, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 20));
        expect(repo.createCalls, 1);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pumpAndSettle();

        expect(repo.createCalls, 1);
        final FakeCreateTransferCall call = repo.createHistory.single;
        expect(call.shareUrl, 'https://pan.baidu.com/s/1abc');
        expect(call.password, isNull);
        expect(call.savePath, '/');
        expect(call.saveFsId, 0);
        expect(call.autoDownload, isFalse);
        expect(call.localDownloadPath, isNull);
        expect(call.isShareDirectDownload, isFalse);
        expect(call.selectedFsIds, <int>[501, 503]);
        expect(
          find.byKey(const ValueKey<String>('transfer-dialog')),
          findsNothing,
        );
        expect(find.text('转存任务已创建（tj-93001）'), findsOneWidget);
        expect(
          ctx.harness.container.read(routerProvider).state.uri.path,
          '/transfers/transfer',
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-tab-transfer')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-job-card-tj-93001')),
          findsOneWidget,
        );
        expect(find.text('项目计划书.pdf'), findsOneWidget);
        expect(find.text('排队中'), findsOneWidget);
        expect(find.text('已转存 0/2 个文件'), findsOneWidget);
        expect(
          repo.listCalls,
          1,
          reason: 'new tab loads fresh job list with created job',
        );
        expect(repo.jobs, hasLength(7));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'editing URL/passcode invalidates old preview (must re-preview); stale hint shown; creates only after fresh preview',
      (tester) async {
        final _TransferHarness ctx = await _pumpFiles(tester);
        await _openDialog(tester);
        await _enter(
          tester,
          'transfer-url-field',
          'https://pan.baidu.com/s/1abc',
        );
        await _enter(tester, 'transfer-password-field', 'ab12');
        await _preview(tester);
        expect(ctx.repo.previewCalls, 1);
        expect(ctx.repo.previewHistory.single.password, 'ab12');
        expect(
          find.byKey(const ValueKey<String>('transfer-preview-section')),
          findsOneWidget,
        );
        expect(_enabled(tester, 'transfer-create-button'), isTrue);

        await _enter(
          tester,
          'transfer-url-field',
          'https://pan.baidu.com/s/1changed',
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-preview-section')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-preview-stale')),
          findsOneWidget,
        );
        expect(_enabled(tester, 'transfer-create-button'), isFalse);
        expect(_fieldText(tester, 'transfer-password-field'), 'ab12');
        await _preview(tester);
        expect(ctx.repo.previewCalls, 2);
        expect(
          ctx.repo.previewHistory.last.shareUrl,
          'https://pan.baidu.com/s/1changed',
        );
        expect(ctx.repo.previewHistory.last.password, 'ab12');
        expect(
          find.byKey(const ValueKey<String>('transfer-preview-stale')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-preview-section')),
          findsOneWidget,
        );

        await _enter(tester, 'transfer-password-field', 'zz99');
        expect(
          find.byKey(const ValueKey<String>('transfer-preview-section')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-preview-stale')),
          findsOneWidget,
        );
        expect(_enabled(tester, 'transfer-create-button'), isFalse);
        await _preview(tester);
        expect(ctx.repo.previewCalls, 3);
        expect(ctx.repo.previewHistory.last.password, 'zz99');
        expect(_enabled(tester, 'transfer-create-button'), isTrue);
        expect(
          ctx.repo.createCalls,
          0,
          reason: 'stale preview was never submitted',
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'empty preview shows no-files message, hides toggle and disables create',
      (tester) async {
        final FakeTransferRepository repo =
            FakeTransferRepository(latency: Duration.zero)
              ..previewResult = const SharePreview(
                files: <SharePreviewItem>[],
                shareInfo: null,
              );
        await _pumpFiles(tester, repo: repo);
        await _openDialog(tester);
        await _enter(
          tester,
          'transfer-url-field',
          'https://pan.baidu.com/s/1empty',
        );
        await _preview(tester);
        expect(
          find.byKey(const ValueKey<String>('transfer-preview-section')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-preview-empty')),
          findsOneWidget,
        );
        expect(find.text('分享中没有可转存的文件'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('transfer-toggle-all')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-create-button')),
          findsOneWidget,
        );
        expect(_enabled(tester, 'transfer-create-button'), isFalse);
        expect(find.byType(Checkbox), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Preview & create failures', () {
    testWidgets(
      'need_password highlights passcode and keeps input; retry with password succeeds; invalid_password shows Core message and keeps inputs',
      (tester) async {
        final FakeTransferRepository repo =
            FakeTransferRepository(latency: Duration.zero)
              ..previewErrorWithoutPassword = const CoreException(
                code: 'need_password',
                message: '该分享需要提取码',
                retryable: false,
              );
        await _pumpFiles(tester, repo: repo);
        await _openDialog(tester);
        await _enter(
          tester,
          'transfer-url-field',
          'https://pan.baidu.com/s/1secret',
        );
        await _preview(tester);
        expect(repo.previewCalls, 1);
        expect(
          find.byKey(const ValueKey<String>('transfer-error')),
          findsOneWidget,
        );
        expect(_keyText(tester, 'transfer-error-text'), '该分享需要提取码');
        expect(find.text('该分享需要提取码，请输入提取码'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('transfer-preview-section')),
          findsNothing,
        );
        expect(_enabled(tester, 'transfer-create-button'), isFalse);
        expect(
          _fieldText(tester, 'transfer-url-field'),
          'https://pan.baidu.com/s/1secret',
        );

        // Wrong password: Core invalid_password message preserved in inline +
        // passcode field; input kept.
        repo
          ..previewErrorWithoutPassword = null
          ..previewError = const CoreException(
            code: 'invalid_password',
            message: '提取码不正确，请重新输入',
            retryable: false,
          );
        await _enter(tester, 'transfer-password-field', 'wrong');
        await _preview(tester);
        expect(repo.previewCalls, 2);
        expect(_keyText(tester, 'transfer-error-text'), '提取码不正确，请重新输入');
        expect(find.text('提取码不正确，请重新输入'), findsNWidgets(2));
        expect(_fieldText(tester, 'transfer-password-field'), 'wrong');
        expect(
          find.byKey(const ValueKey<String>('transfer-preview-section')),
          findsNothing,
        );

        repo.previewError = null;
        await _enter(tester, 'transfer-password-field', 'ab12');
        await _preview(tester);
        expect(repo.previewCalls, 3);
        expect(repo.previewHistory.last.password, 'ab12');
        expect(
          find.byKey(const ValueKey<String>('transfer-error')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-preview-section')),
          findsOneWidget,
        );
        expect(_enabled(tester, 'transfer-create-button'), isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'expired/not-found preview errors show Core message inline and retain link/passcode',
      (tester) async {
        final FakeTransferRepository repo =
            FakeTransferRepository(latency: Duration.zero)
              ..previewError = const CoreException(
                code: 'share_expired',
                message: '分享已过期或已被取消',
                retryable: false,
              );
        await _pumpFiles(tester, repo: repo);
        await _openDialog(tester);
        await _enter(
          tester,
          'transfer-url-field',
          'https://pan.baidu.com/s/1expired',
        );
        await _enter(tester, 'transfer-password-field', 'ab12');
        await _preview(tester);
        expect(_keyText(tester, 'transfer-error-text'), '分享已过期或已被取消');
        expect(
          _fieldText(tester, 'transfer-url-field'),
          'https://pan.baidu.com/s/1expired',
        );
        expect(_fieldText(tester, 'transfer-password-field'), 'ab12');
        expect(_enabled(tester, 'transfer-create-button'), isFalse);

        repo.previewError = const CoreException(
          code: 'share_not_found',
          message: '分享不存在或已被删除',
          retryable: false,
        );
        await _preview(tester);
        expect(_keyText(tester, 'transfer-error-text'), '分享不存在或已被删除');
        expect(
          _fieldText(tester, 'transfer-url-field'),
          'https://pan.baidu.com/s/1expired',
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-preview-section')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'create insufficient_space keeps dialog, inline Core message, preview selection and inputs; retry succeeds; create need_password requires passcode and fresh preview',
      (tester) async {
        final _TransferHarness ctx = await _pumpFiles(tester);
        final FakeTransferRepository repo = ctx.repo;
        await _openDialog(tester);
        await _enter(
          tester,
          'transfer-url-field',
          'https://pan.baidu.com/s/1abc',
        );
        await _preview(tester);
        // Uncheck 504, keep [501,502,503].
        await _tapVisible(
          tester,
          find.byKey(const ValueKey<String>('transfer-file-checkbox-504')),
        );
        await tester.pump();
        expect(_keyText(tester, 'transfer-selected-count'), '已选 3/4 项');
        repo.createError = const CoreException(
          code: 'insufficient_space',
          message: '网盘空间不足，无法转存',
          retryable: false,
        );
        await _create(tester);
        expect(repo.createCalls, 1);
        expect(
          find.byKey(const ValueKey<String>('transfer-dialog')),
          findsOneWidget,
        );
        expect(_keyText(tester, 'transfer-error-text'), '网盘空间不足，无法转存');
        expect(
          find.byKey(const ValueKey<String>('transfer-preview-section')),
          findsOneWidget,
        );
        expect(_keyText(tester, 'transfer-selected-count'), '已选 3/4 项');
        expect(_checked(tester, 504), isFalse);
        expect(
          _fieldText(tester, 'transfer-url-field'),
          'https://pan.baidu.com/s/1abc',
        );
        expect(_enabled(tester, 'transfer-create-button'), isTrue);
        expect(_enabled(tester, 'transfer-dialog-cancel'), isTrue);
        expect(repo.jobs, hasLength(6));
        expect(
          ctx.harness.container.read(routerProvider).state.uri.path,
          '/files',
        );

        // Retry same selection succeeds.
        repo.createError = null;
        await _create(tester);
        expect(repo.createCalls, 2);
        expect(repo.createHistory.last.selectedFsIds, <int>[501, 502, 503]);
        expect(
          find.byKey(const ValueKey<String>('transfer-dialog')),
          findsNothing,
        );
        expect(
          ctx.harness.container.read(routerProvider).state.uri.path,
          '/transfers/transfer',
        );

        // Return to Files and test create-time need_password.
        await goTo(tester, ctx.harness, '/files');
        await _openDialog(tester);
        await _enter(
          tester,
          'transfer-url-field',
          'https://pan.baidu.com/s/1createpwd',
        );
        await _preview(tester);
        await _tapVisible(
          tester,
          find.byKey(const ValueKey<String>('transfer-file-checkbox-502')),
        );
        await tester.pump();
        expect(_keyText(tester, 'transfer-selected-count'), '已选 3/4 项');
        repo
          ..latency = Duration.zero
          ..createErrorWithoutPassword = const CoreException(
            code: 'need_password',
            message: '创建转存需要提取码',
            retryable: false,
          );
        await _create(tester);
        expect(repo.createCalls, 3);
        expect(
          find.byKey(const ValueKey<String>('transfer-dialog')),
          findsOneWidget,
        );
        expect(_keyText(tester, 'transfer-error-text'), '创建转存需要提取码');
        expect(find.text('该分享需要提取码，请输入提取码'), findsOneWidget);
        // Preview/selection remain until inputs change.
        expect(
          find.byKey(const ValueKey<String>('transfer-preview-section')),
          findsOneWidget,
        );
        expect(_keyText(tester, 'transfer-selected-count'), '已选 3/4 项');

        // Editing passcode invalidates preview as designed; re-preview then create.
        await _enter(tester, 'transfer-password-field', 'ab12');
        expect(
          find.byKey(const ValueKey<String>('transfer-preview-stale')),
          findsOneWidget,
        );
        expect(_enabled(tester, 'transfer-create-button'), isFalse);
        await _preview(tester);
        expect(repo.previewHistory.last.password, 'ab12');
        await _create(tester);
        expect(repo.createCalls, 4);
        expect(repo.createHistory.last.password, 'ab12');
        // Re-preview after changing the passcode resets selection to all files.
        expect(repo.createHistory.last.selectedFsIds, <int>[
          501,
          502,
          503,
          504,
        ]);
        expect(
          find.byKey(const ValueKey<String>('transfer-dialog')),
          findsNothing,
        );
        expect(
          ctx.harness.container.read(routerProvider).state.uri.path,
          '/transfers/transfer',
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Target directory & mobile flow', () {
    testWidgets(
      'subfolder target uses current remote path and listing fsId for createTransfer',
      (tester) async {
        final _TransferHarness ctx = await _pumpFiles(tester);
        final Finder workFolder = find.byKey(
          const ValueKey<String>('file-row-folder-work'),
        );
        await tester.tap(workFolder);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(workFolder);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('breadcrumb-folder-work')),
          findsOneWidget,
        );
        final FilesState filesState = ctx.harness.container.read(
          filesControllerProvider,
        );
        expect(filesState.folderFsId, greaterThan(0));
        final int expectedFsId = filesState.folderFsId;
        await _openDialog(tester);
        expect(_keyText(tester, 'transfer-target-path'), '目标目录：/工作文档');
        await _enter(
          tester,
          'transfer-url-field',
          'https://pan.baidu.com/s/1subfolder',
        );
        await _preview(tester);
        await _create(tester);
        expect(ctx.repo.createCalls, 1);
        final FakeCreateTransferCall call = ctx.repo.createHistory.single;
        expect(call.savePath, '/工作文档');
        expect(call.saveFsId, expectedFsId);
        expect(call.selectedFsIds, <int>[501, 502, 503, 504]);
        final TransferJob fresh = ctx.repo.jobs.first;
        expect(fresh.savePath, '/工作文档');
        expect(fresh.saveFsId, expectedFsId);
        expect(
          ctx.harness.container.read(routerProvider).state.uri.path,
          '/transfers/transfer',
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-job-card-tj-93001')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'phone 400x860: full parse/select/password/create flow fits without overflow and lands on transfer tab',
      (tester) async {
        final FakeTransferRepository repo = FakeTransferRepository(
          latency: Duration.zero,
        );
        await _pumpFiles(tester, repo: repo, size: const Size(400, 860));
        await _openDialog(tester);
        expect(tester.takeException(), isNull);
        await _enter(
          tester,
          'transfer-url-field',
          'https://pan.baidu.com/s/1mobileTransfer',
        );
        await _enter(tester, 'transfer-password-field', 'Ab12');
        await _preview(tester);
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey<String>('transfer-preview-section')),
          findsOneWidget,
        );
        expect(_keyText(tester, 'transfer-selected-count'), '已选 4/4 项');
        expect(
          find.byKey(const ValueKey<String>('transfer-create-button')),
          findsOneWidget,
        );
        // Toggle one item, ensure the create action remains reachable in the scrolling dialog.
        final Finder checkbox = find.byKey(
          const ValueKey<String>('transfer-file-checkbox-503'),
        );
        await tester.ensureVisible(checkbox);
        await tester.tap(checkbox);
        await tester.pump();
        expect(_keyText(tester, 'transfer-selected-count'), '已选 3/4 项');
        expect(tester.takeException(), isNull);
        await _create(tester);
        expect(tester.takeException(), isNull);
        expect(repo.createCalls, 1);
        expect(repo.createHistory.single.password, 'Ab12');
        expect(repo.createHistory.single.selectedFsIds, <int>[501, 502, 504]);
        expect(
          find.byKey(const ValueKey<String>('transfer-dialog')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-job-card-tj-93001')),
          findsOneWidget,
        );
        expect(find.byType(NavigationBar), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
