import 'package:baidupcs_app/app/router.dart';
import 'package:baidupcs_app/data/fake_transfer_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

const String _shareUrl = 'https://pan.baidu.com/s/1autoDownloadDemo';

typedef _AutoHarness = ({AppHarness app, FakeTransferRepository repo});

Future<_AutoHarness> _pumpFiles(
  WidgetTester tester, {
  FakeTransferRepository? repo,
  Size size = const Size(1440, 1000),
}) async {
  final FakeTransferRepository repository =
      repo ?? FakeTransferRepository(latency: Duration.zero);
  final AppHarness harness = await pumpTestApp(
    tester,
    size: size,
    overrides: <Override>[
      transferRepositoryProvider.overrideWithValue(repository),
    ],
  );
  await goTo(tester, harness, '/files');
  return (app: harness, repo: repository);
}

Finder _key(String key) => find.byKey(ValueKey<String>(key));

Future<void> _tapKey(WidgetTester tester, String key) async {
  final Finder finder = _key(key);
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _enterField(
  WidgetTester tester,
  String key,
  String text,
) async {
  final Finder finder = _key(key);
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.enterText(finder, text);
  await tester.pump();
}

Future<void> _openDialogAndPreview(WidgetTester tester) async {
  await _tapKey(tester, 'files-transfer-button');
  expect(_key('transfer-dialog'), findsOneWidget);
  await _enterField(tester, 'transfer-url-field', _shareUrl);
  await _tapKey(tester, 'transfer-preview-button');
  expect(_key('transfer-preview-section'), findsOneWidget);
}

bool _switchValue(WidgetTester tester) =>
    tester.widget<Switch>(_key('transfer-auto-download-switch')).value;

bool _createEnabled(WidgetTester tester) =>
    tester.widget<FilledButton>(_key('transfer-create-button')).onPressed !=
    null;

TextField _localField(WidgetTester tester) =>
    tester.widget<TextField>(_key('transfer-local-download-path-field'));

TransferJob _job({
  required String id,
  required String fileName,
  required bool autoDownload,
  String? localDownloadPath,
}) {
  return TransferJob(
    id: id,
    shareUrl: 'https://pan.baidu.com/s/1demo-$id',
    savePath: '/我的资源/接收',
    saveFsId: 1000,
    autoDownload: autoDownload,
    localDownloadPath: localDownloadPath,
    status: TransferJobStatus.transferring,
    rawStatus: 'transferring',
    fileName: fileName,
    files: <SharePreviewItem>[
      SharePreviewItem(
        fsId: 601,
        isDir: false,
        path: '/共享资料/$fileName',
        size: 1048576,
        name: fileName,
      ),
    ],
    transferredCount: 1,
    totalCount: 2,
    createdAtSeconds: 1797472800,
    updatedAtSeconds: 1797472860,
    ownerUid: 10001,
  );
}

Future<void> _openJobs(
  WidgetTester tester,
  FakeTransferRepository repo, {
  Size size = const Size(1440, 1100),
}) async {
  final AppHarness harness = await pumpTestApp(
    tester,
    size: size,
    overrides: <Override>[
      transferRepositoryProvider.overrideWithValue(repo),
    ],
  );
  await goTo(tester, harness, '/transfers/transfer');
}

Future<void> _scrollToCard(WidgetTester tester, String id) async {
  final Finder card = _key('transfer-job-card-$id');
  if (card.evaluate().isEmpty) {
    final Finder scrollable = find.descendant(
      of: _key('transfer-jobs-list'),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      card,
      280,
      scrollable: scrollable.first,
    );
  }
  await tester.ensureVisible(card);
  await tester.pumpAndSettle();
}

String _textOf(WidgetTester tester, String key) =>
    tester.widget<Text>(_key(key)).data ?? '';

void main() {
  group('Transfer auto-download option', () {
    testWidgets(
      'defaults off; local input hidden; invalid path while on shows inline error; turning off ignores it and submits explicit false/null',
      (tester) async {
        final _AutoHarness ctx = await _pumpFiles(tester);
        await _openDialogAndPreview(tester);
        expect(_switchValue(tester), isFalse);
        expect(_key('transfer-local-download-path-field'), findsNothing);
        expect(_key('transfer-auto-download-label'), findsOneWidget);
        expect(find.text('同时下载到本地'), findsOneWidget);
        expect(_createEnabled(tester), isTrue);

        await _tapKey(tester, 'transfer-auto-download-switch');
        expect(_switchValue(tester), isTrue);
        expect(_key('transfer-local-download-path-field'), findsOneWidget);
        expect(_localField(tester).controller?.text, isEmpty);
        expect(_localField(tester).decoration?.errorText, isNull);
        expect(
          _localField(tester).decoration?.hintText,
          contains('Core'),
        );
        expect(
          _localField(tester).decoration?.helperText,
          contains('每次询问'),
        );
        expect(_createEnabled(tester), isTrue);

        await _enterField(
          tester,
          'transfer-local-download-path-field',
          'relative/path',
        );
        expect(_localField(tester).decoration?.errorText, isNotNull);
        expect(_createEnabled(tester), isFalse);
        await tester.tap(_key('transfer-create-button'), warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 20));
        expect(ctx.repo.createCalls, 0);

        // Turning the switch off hides the field and ignores stale invalid
        // text; submit explicitly sends false/null.
        await _tapKey(tester, 'transfer-auto-download-switch');
        expect(_switchValue(tester), isFalse);
        expect(_key('transfer-local-download-path-field'), findsNothing);
        expect(_createEnabled(tester), isTrue);
        await _tapKey(tester, 'transfer-create-button');
        expect(ctx.repo.createCalls, 1);
        final FakeCreateTransferCall call = ctx.repo.createHistory.single;
        expect(call.autoDownload, isFalse);
        expect(call.localDownloadPath, isNull);
        expect(call.savePath, '/');
        expect(call.saveFsId, 0);
        expect(call.selectedFsIds, <int>[501, 502, 503, 504]);
        expect(ctx.repo.jobs.first.autoDownload, isFalse);
        expect(ctx.repo.jobs.first.localDownloadPath, isNull);
        expect(
          ctx.app.container.read(routerProvider).state.uri.path,
          '/transfers/transfer',
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('enabled with blank path submits true/null (Core default folder)', (tester) async {
      final _AutoHarness ctx = await _pumpFiles(tester);
      await _openDialogAndPreview(tester);
      await _tapKey(tester, 'transfer-auto-download-switch');
      expect(_switchValue(tester), isTrue);
      expect(_localField(tester).controller?.text, isEmpty);
      expect(_createEnabled(tester), isTrue);
      await _tapKey(tester, 'transfer-create-button');
      expect(ctx.repo.createCalls, 1);
      final FakeCreateTransferCall call = ctx.repo.createHistory.single;
      expect(call.autoDownload, isTrue);
      expect(call.localDownloadPath, isNull);
      expect(call.isShareDirectDownload, isFalse);
      final TransferJob job = ctx.repo.jobs.first;
      expect(job.autoDownload, isTrue);
      expect(job.localDownloadPath, isNull);
      expect(_key('transfer-dialog'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'validates absolute Windows/UNC/Unix paths, trims on submit, and keeps options/preview/selection/target after Core failure for retry',
      (tester) async {
        final _AutoHarness ctx = await _pumpFiles(tester);
        await _openDialogAndPreview(tester);
        await _tapKey(tester, 'transfer-auto-download-switch');

        for (final String invalid in <String>[
          'Downloads\\子目录',
          'C:relative\\path',
          r'\rootOnly',
          './relative',
          '~/Downloads',
        ]) {
          await _enterField(
            tester,
            'transfer-local-download-path-field',
            invalid,
          );
          expect(
            _localField(tester).decoration?.errorText,
            isNotNull,
            reason: 'invalid should be rejected: $invalid',
          );
          expect(_createEnabled(tester), isFalse, reason: invalid);
        }
        await tester.tap(_key('transfer-create-button'), warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 20));
        expect(ctx.repo.createCalls, 0);

        for (final String valid in <String>[
          r'D:\Downloads',
          r'D:/Downloads/接收',
          r'\\server\share\downloads',
          '/Users/name/Downloads',
          '  /tmp/downloads  ',
        ]) {
          await _enterField(
            tester,
            'transfer-local-download-path-field',
            valid,
          );
          expect(
            _localField(tester).decoration?.errorText,
            isNull,
            reason: 'valid absolute path: $valid',
          );
          expect(_createEnabled(tester), isTrue, reason: valid);
        }

        const String rawPath = r'  D:\Downloads\接收  ';
        await _enterField(
          tester,
          'transfer-local-download-path-field',
          rawPath,
        );
        expect(_localField(tester).controller?.text, rawPath);
        ctx.repo.createError = const CoreException(
          code: 'INSUFFICIENT_SPACE',
          message: '网盘空间不足',
          retryable: false,
        );
        await _tapKey(tester, 'transfer-create-button');
        expect(ctx.repo.createCalls, 1);
        final FakeCreateTransferCall first = ctx.repo.createHistory.single;
        expect(first.autoDownload, isTrue);
        expect(first.localDownloadPath, r'D:\Downloads\接收');
        expect(first.isShareDirectDownload, isFalse);
        expect(_key('transfer-dialog'), findsOneWidget);
        expect(_keyText(tester, 'transfer-error-text'), '网盘空间不足');
        expect(_switchValue(tester), isTrue);
        expect(_localField(tester).controller?.text, rawPath);
        expect(_key('transfer-preview-section'), findsOneWidget);
        expect(_keyText(tester, 'transfer-selected-count'), '已选 4/4 项');
        expect(_keyText(tester, 'transfer-target-path'), '目标目录：/');

        // Invalid edit after failure blocks resubmit; valid Unix path retry
        // succeeds with trimmed path.
        await _enterField(
          tester,
          'transfer-local-download-path-field',
          'not-absolute',
        );
        expect(_localField(tester).decoration?.errorText, isNotNull);
        expect(_createEnabled(tester), isFalse);
        await tester.tap(_key('transfer-create-button'), warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 20));
        expect(ctx.repo.createCalls, 1);

        await _enterField(
          tester,
          'transfer-local-download-path-field',
          '  /var/downloads/接收  ',
        );
        expect(_localField(tester).decoration?.errorText, isNull);
        expect(_createEnabled(tester), isTrue);
        ctx.repo.createError = null;
        await _tapKey(tester, 'transfer-create-button');
        expect(ctx.repo.createCalls, 2);
        final FakeCreateTransferCall second = ctx.repo.createHistory.last;
        expect(second.autoDownload, isTrue);
        expect(second.localDownloadPath, '/var/downloads/接收');
        expect(_key('transfer-dialog'), findsNothing);
        expect(ctx.repo.jobs.first.localDownloadPath, '/var/downloads/接收');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('phone 400x860: shows auto-download switch and validated local path without overflow', (tester) async {
      final _AutoHarness ctx = await _pumpFiles(
        tester,
        size: const Size(400, 860),
      );
      await _openDialogAndPreview(tester);
      expect(tester.takeException(), isNull);
      await _tapKey(tester, 'transfer-auto-download-switch');
      expect(_key('transfer-local-download-path-field'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _enterField(
        tester,
        'transfer-local-download-path-field',
        r'D:\Downloads\手机接收',
      );
      expect(tester.takeException(), isNull);
      await _tapKey(tester, 'transfer-create-button');
      expect(ctx.repo.createCalls, 1);
      final FakeCreateTransferCall call = ctx.repo.createHistory.single;
      expect(call.autoDownload, isTrue);
      expect(call.localDownloadPath, r'D:\Downloads\手机接收');
      expect(tester.takeException(), isNull);
    });
  });

  group('Transfer job card auto-download display', () {
    const String customPath =
        r'D:\Downloads\非常长的目录名称\项目资料\最终接收目录\子目录\文件接收位置\更深一层目录';
    List<TransferJob> jobs() => <TransferJob>[
      _job(
        id: 'tj-auto-custom',
        fileName: '自动下载任务.pdf',
        autoDownload: true,
        localDownloadPath: customPath,
      ),
      _job(
        id: 'tj-auto-default',
        fileName: '默认目录任务.pdf',
        autoDownload: true,
        localDownloadPath: null,
      ),
      _job(
        id: 'tj-auto-blank',
        fileName: '空白路径任务.pdf',
        autoDownload: true,
        localDownloadPath: '   ',
      ),
      _job(
        id: 'tj-no-auto',
        fileName: '未开启自动下载.pdf',
        autoDownload: false,
        localDownloadPath: r'D:\ShouldNotAppear',
      ),
    ];

    Future<void> assertCards(WidgetTester tester) async {
      await _scrollToCard(tester, 'tj-auto-custom');
      expect(_key('transfer-job-auto-download-tj-auto-custom'), findsOneWidget);
      expect(
        _textOf(tester, 'transfer-job-auto-download-badge-tj-auto-custom'),
        '自动下载',
      );
      expect(
        _textOf(tester, 'transfer-job-download-path-tj-auto-custom'),
        customPath,
      );
      expect(
        _key('transfer-job-download-default-tj-auto-custom'),
        findsNothing,
      );
      final Tooltip tip = tester.widget<Tooltip>(
        find
            .ancestor(
              of: _key('transfer-job-download-path-tj-auto-custom'),
              matching: find.byType(Tooltip),
            )
            .first,
      );
      expect(tip.message, customPath);

      await _scrollToCard(tester, 'tj-auto-default');
      expect(_key('transfer-job-auto-download-tj-auto-default'), findsOneWidget);
      expect(
        _textOf(tester, 'transfer-job-auto-download-badge-tj-auto-default'),
        '自动下载',
      );
      expect(
        _textOf(tester, 'transfer-job-download-default-tj-auto-default'),
        '默认下载目录',
      );
      expect(
        _key('transfer-job-download-path-tj-auto-default'),
        findsNothing,
      );

      await _scrollToCard(tester, 'tj-auto-blank');
      expect(_key('transfer-job-auto-download-tj-auto-blank'), findsOneWidget);
      expect(
        _textOf(tester, 'transfer-job-download-default-tj-auto-blank'),
        '默认下载目录',
      );
      expect(_key('transfer-job-download-path-tj-auto-blank'), findsNothing);

      await _scrollToCard(tester, 'tj-no-auto');
      final Finder noAutoCard = _key('transfer-job-card-tj-no-auto');
      expect(
        find.descendant(
          of: noAutoCard,
          matching: _key('transfer-job-auto-download-tj-no-auto'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: noAutoCard, matching: find.text('自动下载')),
        findsNothing,
      );
      expect(
        find.descendant(
          of: noAutoCard,
          matching: find.text(customPath),
        ),
        findsNothing,
      );
      expect(find.text(r'D:\ShouldNotAppear'), findsNothing);
    }

    testWidgets('desktop cards show badge + explicit path or default; off cards hide it even with a path', (tester) async {
      final FakeTransferRepository repo = FakeTransferRepository(
        latency: Duration.zero,
        initialJobs: jobs(),
      );
      await _openJobs(tester, repo);
      await assertCards(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('phone 400x860: cards show auto-download info with ellipsis + tooltip and no overflow', (tester) async {
      final FakeTransferRepository repo = FakeTransferRepository(
        latency: Duration.zero,
        initialJobs: jobs(),
      );
      await _openJobs(tester, repo, size: const Size(400, 860));
      await assertCards(tester);
      expect(tester.takeException(), isNull);
    });
  });
}

String _keyText(WidgetTester tester, String key) =>
    tester.widget<Text>(_key(key)).data ?? '';
