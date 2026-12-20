import 'dart:async';

import 'package:baidupcs_app/app/router.dart';
import 'package:baidupcs_app/data/fake_transfer_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

const String _shareUrl = 'https://pan.baidu.com/s/1directoryDemo';

typedef _DrillHarness = ({AppHarness app, FakeTransferRepository repo});

class _GatedTransferRepository extends FakeTransferRepository {
  _GatedTransferRepository() : super(latency: Duration.zero);

  final Map<String, Completer<void>> previewDirGates =
      <String, Completer<void>>{};

  @override
  Future<SharePreview> previewShareDir({
    required String shortKey,
    required String shareid,
    required String uk,
    required String bdstoken,
    required String dir,
    int? page,
    int? num,
    String? kind,
    String? token,
  }) async {
    final Completer<void>? gate = previewDirGates.remove(dir);
    final SharePreview result = await super.previewShareDir(
      shortKey: shortKey,
      shareid: shareid,
      uk: uk,
      bdstoken: bdstoken,
      dir: dir,
      page: page,
      num: num,
      kind: kind,
      token: token,
    );
    if (gate != null) await gate.future;
    return result;
  }
}

SharePreviewItem _file(
  int id,
  String name, {
  String? path,
  int size = 1024,
}) => SharePreviewItem(
  fsId: id,
  isDir: false,
  path: path ?? '/$name',
  size: size,
  name: name,
);

SharePreviewItem _folder(
  int id,
  String name, {
  String? path,
}) => SharePreviewItem(
  fsId: id,
  isDir: true,
  path: path ?? '/$name',
  size: 0,
  name: name,
);

ShareInfo _info({
  String kind = 'personal',
  String? token = 'tok1',
}) => ShareInfo(
  shortKey: '1short',
  shareid: 'share-1',
  uk: '10086',
  bdstoken: 'token-bd',
  kind: kind,
  token: token,
);

SharePreview _mkPreview(
  List<SharePreviewItem> files, {
  ShareInfo? info,
}) => SharePreview(files: files, shareInfo: info);

Future<_DrillHarness> _pumpFiles(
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

Future<void> _tapKey(
  WidgetTester tester,
  String key, {
  bool settle = true,
}) async {
  await _tapFinder(tester, _key(key), settle: settle);
}

Future<void> _tapFinder(
  WidgetTester tester,
  Finder finder, {
  bool settle = true,
}) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
  }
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

Future<void> _openDialog(WidgetTester tester) async {
  await _tapKey(tester, 'files-transfer-button');
  expect(_key('transfer-dialog'), findsOneWidget);
}

Future<void> _preview(
  WidgetTester tester, {
  String url = _shareUrl,
  bool settle = true,
}) async {
  await _enterField(tester, 'transfer-url-field', url);
  await _tapKey(tester, 'transfer-preview-button', settle: settle);
}

String _keyText(WidgetTester tester, String key) {
  return tester.widget<Text>(_key(key)).data ?? '';
}

bool _checked(WidgetTester tester, int fsId) {
  return tester
          .widget<Checkbox>(_key('transfer-file-checkbox-$fsId'))
          .value ??
      false;
}

bool _enabled(WidgetTester tester, String key) {
  final Widget widget = tester.widget(_key(key));
  if (widget is FilledButton) return widget.onPressed != null;
  if (widget is OutlinedButton) return widget.onPressed != null;
  if (widget is TextButton) return widget.onPressed != null;
  if (widget is Checkbox) return widget.onChanged != null;
  if (widget is TextField) return widget.enabled ?? true;
  throw StateError('unsupported $widget for $key');
}

Future<void> _finishGate(
  WidgetTester tester,
  Completer<void> gate, {
  bool settle = true,
}) async {
  gate.complete();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 20));
  if (settle) await tester.pumpAndSettle();
}

void main() {
  group('Share folder drill-down', () {
    testWidgets(
      'personal share sends sharelink dir + credentials; refreshes/token updates, cache navigation and root refresh',
      (tester) async {
        final _DrillHarness ctx = await _pumpFiles(tester);
        final String dirA = '/sharelink10086-share-1/设计稿';
        final String dirDeep = '$dirA/深层';
        final String dirMore = '$dirDeep/更内';
        ctx.repo.previewResult = _mkPreview(
          <SharePreviewItem>[
            _folder(502, '设计稿', path: '/设计稿'),
            _file(501, '根文件.txt'),
            _folder(503, '文档', path: '/文档'),
          ],
          info: _info(token: 'tok1'),
        );
        ctx.repo.previewDirResultsByDir[dirA] = _mkPreview(
          <SharePreviewItem>[
            _file(601, '子文件.txt', path: '$dirA/子文件.txt'),
            _folder(602, '深层', path: dirDeep),
          ],
          info: _info(token: 'tok2'),
        );
        ctx.repo.previewDirResultsByDir[dirDeep] = _mkPreview(
          <SharePreviewItem>[
            _file(603, '旧文件.txt', path: '$dirDeep/旧文件.txt'),
          ],
        );
        ctx.repo.previewDirResultsByDir[dirMore] = _mkPreview(
          <SharePreviewItem>[
            _file(606, '更内文件.txt', path: '$dirMore/更内文件.txt'),
          ],
        );

        await _openDialog(tester);
        await _preview(tester);
        expect(_key('transfer-file-item-502'), findsOneWidget);
        expect(_key('transfer-file-item-501'), findsOneWidget);
        expect(_keyText(tester, 'transfer-selected-count'), '已选 3/3 项');
        expect(_key('transfer-dir-crumb-0'), findsOneWidget);
        expect(_enabled(tester, 'transfer-dir-up'), isFalse);
        expect(_enabled(tester, 'transfer-dir-root'), isFalse);
        expect(
          tester.widget<Text>(_key('transfer-file-path-502')).data,
          '/设计稿',
        );

        // Folder row tap enters the directory (checkbox tap would only select).
        await _tapKey(tester, 'transfer-file-item-502');
        expect(ctx.repo.previewDirCalls, 1);
        final FakePreviewDirCall first = ctx.repo.previewDirRequests.single;
        expect(first.shortKey, '1short');
        expect(first.shareid, 'share-1');
        expect(first.uk, '10086');
        expect(first.bdstoken, 'token-bd');
        expect(first.dir, dirA);
        expect(first.page, 1);
        expect(first.num, 100);
        expect(first.kind, 'personal');
        expect(first.token, 'tok1');

        expect(find.text('选择要转存的文件（2）'), findsOneWidget);
        expect(_key('transfer-file-item-601'), findsOneWidget);
        expect(_key('transfer-file-item-501'), findsNothing);
        expect(_keyText(tester, 'transfer-selected-count'), '已选 3 项');
        expect(_key('transfer-dir-crumb-1'), findsOneWidget);
        expect(_enabled(tester, 'transfer-dir-up'), isTrue);
        expect(_enabled(tester, 'transfer-dir-root'), isTrue);
        // Parent folder 502 was auto-selected; its children show as included.
        expect(_checked(tester, 601), isTrue);
        expect(_enabled(tester, 'transfer-file-checkbox-601'), isFalse);
        expect(_key('transfer-file-included-601'), findsOneWidget);
        expect(_key('transfer-file-included-602'), findsOneWidget);

        // Enter nested folder by row tap even while it is marked included;
        // response without share_info keeps the previous token.
        await _tapKey(tester, 'transfer-file-item-602');
        expect(ctx.repo.previewDirCalls, 2);
        expect(ctx.repo.previewDirRequests.last.dir, dirDeep);
        expect(ctx.repo.previewDirRequests.last.token, 'tok2');
        expect(_key('transfer-file-item-603'), findsOneWidget);
        expect(_key('transfer-dir-crumb-2'), findsOneWidget);
        expect(_keyText(tester, 'transfer-selected-count'), '已选 3 项');

        // Refreshing the nested dir uses the same requestDir, returns new
        // contents and a refreshed token; selection is preserved.
        ctx.repo.previewDirResultsByDir[dirDeep] = _mkPreview(
          <SharePreviewItem>[
            _file(604, '新文件.txt', path: '$dirDeep/新文件.txt'),
            _folder(605, '更内', path: dirMore),
          ],
          info: _info(token: 'tok3'),
        );
        await _tapKey(tester, 'transfer-dir-refresh');
        expect(ctx.repo.previewDirCalls, 3);
        expect(ctx.repo.previewDirRequests.last.dir, dirDeep);
        expect(ctx.repo.previewDirRequests.last.token, 'tok2');
        expect(_key('transfer-file-item-604'), findsOneWidget);
        expect(_key('transfer-file-item-603'), findsNothing);
        expect(_keyText(tester, 'transfer-selected-count'), '已选 3 项');

        // New token from refresh is used by the next folder request.
        await _tapKey(tester, 'transfer-file-item-605');
        expect(ctx.repo.previewDirCalls, 4);
        expect(ctx.repo.previewDirRequests.last.dir, dirMore);
        expect(ctx.repo.previewDirRequests.last.token, 'tok3');
        expect(_key('transfer-file-item-606'), findsOneWidget);
        expect(_key('transfer-dir-crumb-3'), findsOneWidget);

        // Up returns to the cached refreshed parent without another request.
        await _tapKey(tester, 'transfer-dir-up');
        expect(ctx.repo.previewDirCalls, 4);
        expect(_key('transfer-file-item-605'), findsOneWidget);
        expect(_key('transfer-file-item-606'), findsNothing);
        expect(_key('transfer-dir-crumb-3'), findsNothing);

        // Root button returns to cached root with no preview/dir requests.
        await _tapKey(tester, 'transfer-dir-root');
        expect(ctx.repo.previewDirCalls, 4);
        expect(ctx.repo.previewCalls, 1);
        expect(_key('transfer-file-item-501'), findsOneWidget);
        expect(_key('transfer-file-item-605'), findsNothing);
        expect(_key('transfer-dir-crumb-1'), findsNothing);
        expect(_keyText(tester, 'transfer-selected-count'), '已选 3/3 项');

        // Root refresh re-runs previewShareFiles and retains selections.
        ctx.repo.previewResult = _mkPreview(
          <SharePreviewItem>[_file(901, '新根文件.txt')],
          info: _info(token: 'tok4'),
        );
        await _tapKey(tester, 'transfer-dir-refresh');
        expect(ctx.repo.previewCalls, 2);
        expect(ctx.repo.previewHistory.last.shareUrl, _shareUrl);
        expect(_key('transfer-file-item-901'), findsOneWidget);
        expect(_key('transfer-file-item-501'), findsNothing);
        expect(_keyText(tester, 'transfer-selected-count'), '已选 3 项');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'apaas folder paths pass through raw; missing kind/token stays consistent; personal sharelink path is not doubled',
      (tester) async {
        final _DrillHarness ctx = await _pumpFiles(tester);
        const String dirA = '/企业根/企业目录';
        const String dirB = '$dirA/子目录';
        ctx.repo.previewResult = _mkPreview(
          <SharePreviewItem>[
            _folder(701, '企业目录', path: dirA),
            _file(700, '企业根文件.txt'),
            _folder(702, '个人目录', path: '/sharelink9-8/已带前缀'),
          ],
          info: _info(kind: 'apaas', token: 'spwd'),
        );
        ctx.repo.previewDirResultsByDir[dirA] = _mkPreview(
          <SharePreviewItem>[
            _folder(703, '子目录', path: dirB),
            _file(704, '企业子文件.txt'),
          ],
        );
        ctx.repo.previewDirResultsByDir[dirB] = _mkPreview(
          <SharePreviewItem>[_file(705, '企业深层文件.txt')],
        );

        await _openDialog(tester);
        await _preview(tester);
        await _tapKey(tester, 'transfer-file-item-701');
        expect(ctx.repo.previewDirCalls, 1);
        expect(ctx.repo.previewDirRequests.single.dir, dirA);
        expect(ctx.repo.previewDirRequests.single.kind, 'apaas');
        expect(ctx.repo.previewDirRequests.single.token, 'spwd');
        expect(_key('transfer-file-item-703'), findsOneWidget);

        await _tapKey(tester, 'transfer-file-item-703');
        expect(ctx.repo.previewDirCalls, 2);
        expect(ctx.repo.previewDirRequests.last.dir, dirB);
        expect(ctx.repo.previewDirRequests.last.kind, 'apaas');
        expect(ctx.repo.previewDirRequests.last.token, 'spwd');
        expect(_key('transfer-file-item-705'), findsOneWidget);

        // Back to root, then check personal raw path already starting with
        // /sharelink is sent unchanged instead of double-prefixed.
        await _tapKey(tester, 'transfer-dir-crumb-0');
        ctx.repo.previewDirResultsByDir['/sharelink9-8/已带前缀'] = _mkPreview(
          <SharePreviewItem>[_file(706, '个人字文件.txt')],
        );
        await _tapKey(tester, 'transfer-file-item-702');
        expect(ctx.repo.previewDirCalls, 3);
        expect(
          ctx.repo.previewDirRequests.last.dir,
          '/sharelink9-8/已带前缀',
        );
      },
    );

    testWidgets(
      'directory failure keeps list/selection and offers retry; empty directory and loading state',
      (tester) async {
        final _DrillHarness ctx = await _pumpFiles(tester);
        ctx.repo.previewResult = _mkPreview(
          <SharePreviewItem>[
            _folder(502, '目录A', path: '/目录A'),
            _folder(503, '目录B', path: '/目录B'),
            _file(501, '根文件.txt'),
          ],
          info: _info(),
        );
        const String dirA = '/sharelink10086-share-1/目录A';
        const String dirB = '/sharelink10086-share-1/目录B';
        ctx.repo.previewDirResultsByDir[dirA] = _mkPreview(
          <SharePreviewItem>[_file(601, '子A.txt')],
        );
        ctx.repo.previewDirResultsByDir[dirB] = _mkPreview(
          const <SharePreviewItem>[],
        );
        ctx.repo.previewDirErrorsByDir[dirA] = const CoreException(
          code: 'NOT_FOUND',
          message: '子目录不存在',
          retryable: false,
        );

        await _openDialog(tester);
        await _preview(tester);
        expect(_keyText(tester, 'transfer-selected-count'), '已选 3/3 项');

        await _tapKey(tester, 'transfer-file-item-502');
        expect(_key('transfer-dir-error-text'), findsOneWidget);
        expect(_keyText(tester, 'transfer-dir-error-text'), '子目录不存在');
        expect(_key('transfer-file-item-501'), findsOneWidget);
        expect(_key('transfer-file-item-601'), findsNothing);
        expect(_key('transfer-dir-crumb-1'), findsNothing);
        expect(_keyText(tester, 'transfer-selected-count'), '已选 3/3 项');
        expect(ctx.repo.previewDirCalls, 1);

        ctx.repo.previewDirErrorsByDir.remove(dirA);
        await _tapKey(tester, 'transfer-dir-retry');
        expect(_key('transfer-dir-error'), findsNothing);
        expect(_key('transfer-file-item-601'), findsOneWidget);
        expect(_key('transfer-dir-crumb-1'), findsOneWidget);
        expect(_keyText(tester, 'transfer-selected-count'), '已选 3 项');
        expect(ctx.repo.previewDirCalls, 2);
        expect(ctx.repo.previewDirRequests.last.dir, dirA);

        // Empty directory: global selection survives, create remains possible.
        await _tapKey(tester, 'transfer-dir-crumb-0');
        await _tapKey(tester, 'transfer-file-item-503');
        expect(_key('transfer-preview-empty'), findsOneWidget);
        expect(find.text('此文件夹为空'), findsOneWidget);
        expect(find.text('选择要转存的文件（0）'), findsOneWidget);
        expect(_enabled(tester, 'transfer-create-button'), isTrue);
        expect(_keyText(tester, 'transfer-selected-count'), '已选 3 项');
        await _tapKey(tester, 'transfer-dir-crumb-0');
        expect(_key('transfer-file-item-501'), findsOneWidget);
        expect(_keyText(tester, 'transfer-selected-count'), '已选 3/3 项');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'selection spans directories by fsId, parent selection clears descendants and disables/checks child rows, unselect parent keeps others, create dedups',
      (tester) async {
        final _DrillHarness ctx = await _pumpFiles(tester);
        const String dirA = '/sharelink10086-share-1/目录A';
        const String dirB = '/sharelink10086-share-1/目录B';
        ctx.repo.previewResult = _mkPreview(
          <SharePreviewItem>[
            _file(501, '根文件A.txt'),
            _folder(502, '目录A', path: '/目录A'),
            _folder(503, '目录B', path: '/目录B'),
            _file(504, '根文件B.txt'),
          ],
          info: _info(),
        );
        ctx.repo.previewDirResultsByDir[dirA] = _mkPreview(
          <SharePreviewItem>[
            _file(601, '子A1.txt', path: '$dirA/子A1.txt'),
            _file(602, '子A2.txt', path: '$dirA/子A2.txt'),
          ],
        );
        ctx.repo.previewDirResultsByDir[dirB] = _mkPreview(
          <SharePreviewItem>[
            _file(701, '子B1.txt', path: '$dirB/子B1.txt'),
            _file(702, '子B2.txt', path: '$dirB/子B2.txt'),
          ],
        );

        await _openDialog(tester);
        await _preview(tester);
        expect(_keyText(tester, 'transfer-selected-count'), '已选 4/4 项');
        expect(_checked(tester, 502), isTrue);
        expect(_checked(tester, 503), isTrue);

        // Uncheck both parent folders at root; files stay selected.
        await _tapKey(tester, 'transfer-file-checkbox-502');
        await _tapKey(tester, 'transfer-file-checkbox-503');
        expect(_keyText(tester, 'transfer-selected-count'), '已选 2/4 项');
        expect(_checked(tester, 501), isTrue);
        expect(_checked(tester, 504), isTrue);

        // Select one child in dir A.
        await _tapKey(tester, 'transfer-file-item-502');
        expect(_keyText(tester, 'transfer-selected-count'), '已选 2 项');
        expect(_enabled(tester, 'transfer-file-checkbox-601'), isTrue);
        expect(_checked(tester, 601), isFalse);
        await _tapKey(tester, 'transfer-file-checkbox-601');
        expect(_keyText(tester, 'transfer-selected-count'), '已选 3 项');
        expect(_checked(tester, 601), isTrue);

        // Select in dir B, verify select-all/clear acts only on dir B.
        await _tapKey(tester, 'transfer-dir-crumb-0');
        await _tapKey(tester, 'transfer-file-item-503');
        expect(_keyText(tester, 'transfer-selected-count'), '已选 3 项');
        expect(_checked(tester, 701), isFalse);
        expect(_checked(tester, 702), isFalse);
        await _tapKey(tester, 'transfer-file-checkbox-701');
        expect(_keyText(tester, 'transfer-selected-count'), '已选 4 项');
        await _tapKey(tester, 'transfer-toggle-all');
        expect(_keyText(tester, 'transfer-selected-count'), '已选 5 项');
        expect(_checked(tester, 701), isTrue);
        expect(_checked(tester, 702), isTrue);
        expect(find.text('取消全选'), findsOneWidget);
        await _tapKey(tester, 'transfer-toggle-all');
        expect(_keyText(tester, 'transfer-selected-count'), '已选 3 项');
        expect(_checked(tester, 701), isFalse);
        expect(_checked(tester, 702), isFalse);
        await _tapKey(tester, 'transfer-file-checkbox-701');
        expect(_keyText(tester, 'transfer-selected-count'), '已选 4 项');

        // Selecting parent folder 502 removes its previously selected child
        // 601, while dir B's 701 remains selected.
        await _tapKey(tester, 'transfer-dir-crumb-0');
        await _tapKey(tester, 'transfer-file-checkbox-502');
        expect(_checked(tester, 502), isTrue);
        expect(_keyText(tester, 'transfer-selected-count'), '已选 4 项');
        await _tapKey(tester, 'transfer-file-item-502');
        expect(_checked(tester, 601), isTrue);
        expect(_checked(tester, 602), isTrue);
        expect(_enabled(tester, 'transfer-file-checkbox-601'), isFalse);
        expect(_enabled(tester, 'transfer-file-checkbox-602'), isFalse);
        expect(_key('transfer-file-included-601'), findsOneWidget);
        expect(_key('transfer-file-included-602'), findsOneWidget);
        expect(_enabled(tester, 'transfer-toggle-all'), isFalse);
        expect(_keyText(tester, 'transfer-selected-count'), '已选 4 项');
        // Tapping an included file row does nothing.
        await tester.tap(_key('transfer-file-item-601'), warnIfMissed: false);
        await tester.pump();
        expect(_keyText(tester, 'transfer-selected-count'), '已选 4 项');

        // Clearing the parent does not touch other selections nor restore the
        // cleared descendant; child rows become selectable again.
        await _tapKey(tester, 'transfer-dir-crumb-0');
        await _tapKey(tester, 'transfer-file-checkbox-502');
        expect(_keyText(tester, 'transfer-selected-count'), '已选 3 项');
        await _tapKey(tester, 'transfer-file-item-502');
        expect(_checked(tester, 601), isFalse);
        expect(_checked(tester, 602), isFalse);
        expect(_enabled(tester, 'transfer-file-checkbox-601'), isTrue);
        expect(_key('transfer-file-included-601'), findsNothing);
        expect(_keyText(tester, 'transfer-selected-count'), '已选 3 项');

        // Create from inside dir A with selections across root and dir B.
        await _tapKey(tester, 'transfer-create-button');
        expect(ctx.repo.createCalls, 1);
        final FakeCreateTransferCall call = ctx.repo.createHistory.single;
        expect(call.selectedFsIds, <int>[501, 504, 701]);
        expect(call.selectedFsIds!.toSet().length, 3);
        expect(call.savePath, '/');
        expect(call.saveFsId, 0);
        expect(call.autoDownload, isFalse);
        expect(call.localDownloadPath, isNull);
        final TransferJob job = ctx.repo.jobs.first;
        expect(job.totalCount, 3);
        expect(job.files.map((SharePreviewItem f) => f.fsId), <int>[
          501,
          504,
          701,
        ]);
        expect(
          ctx.app.container.read(routerProvider).state.uri.path,
          '/transfers/transfer',
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'global empty selection blocks submit after cross-dir browsing',
      (tester) async {
        final _DrillHarness ctx = await _pumpFiles(tester);
        ctx.repo.previewResult = _mkPreview(
          <SharePreviewItem>[
            _file(501, '根文件.txt'),
            _folder(502, '目录A', path: '/目录A'),
          ],
          info: _info(),
        );
        ctx.repo.previewDirResultsByDir['/sharelink10086-share-1/目录A'] =
            _mkPreview(<SharePreviewItem>[_file(601, '子文件.txt')]);
        await _openDialog(tester);
        await _preview(tester);
        await _tapKey(tester, 'transfer-toggle-all');
        expect(_keyText(tester, 'transfer-selected-count'), '已选 0/2 项');
        expect(_enabled(tester, 'transfer-create-button'), isFalse);
        await _tapKey(tester, 'transfer-file-item-502');
        expect(_key('transfer-file-item-601'), findsOneWidget);
        expect(_keyText(tester, 'transfer-selected-count'), '已选 0 项');
        expect(_enabled(tester, 'transfer-create-button'), isFalse);
        await tester.tap(
          _key('transfer-create-button'),
          warnIfMissed: false,
        );
        await tester.pump(const Duration(milliseconds: 20));
        expect(ctx.repo.createCalls, 0);
      },
    );

    testWidgets(
      'stale directory response is dropped on rapid navigation while loading',
      (tester) async {
        const String dirA = '/sharelink10086-share-1/目录A';
        const String dirB = '/sharelink10086-share-1/目录B';
        final _GatedTransferRepository repo = _GatedTransferRepository();
        await _pumpFiles(tester, repo: repo);
        repo.previewResult = _mkPreview(
          <SharePreviewItem>[
            _folder(502, '目录A', path: '/目录A'),
            _folder(503, '目录B', path: '/目录B'),
            _file(501, '根文件.txt'),
          ],
          info: _info(),
        );
        repo.previewDirResultsByDir[dirA] = _mkPreview(
          <SharePreviewItem>[_file(601, 'A子文件.txt')],
        );
        repo.previewDirResultsByDir[dirB] = _mkPreview(
          <SharePreviewItem>[_file(701, 'B子文件.txt')],
        );
        final Completer<void> gateA = Completer<void>();
        final Completer<void> gateB = Completer<void>();
        repo.previewDirGates[dirA] = gateA;

        await _openDialog(tester);
        await _preview(tester);
        await _tapFinder(tester, _key('transfer-file-item-502'), settle: false);
        expect(_key('transfer-dir-loading'), findsOneWidget);
        // Loading disables selection/create/target editing but keeps current
        // list and selection visible; nav/refresh/url stay available.
        expect(_key('transfer-file-item-501'), findsOneWidget);
        expect(_enabled(tester, 'transfer-create-button'), isFalse);
        expect(_enabled(tester, 'transfer-toggle-all'), isFalse);
        expect(_enabled(tester, 'transfer-file-checkbox-501'), isFalse);
        expect(_enabled(tester, 'transfer-target-change'), isFalse);
        expect(_enabled(tester, 'transfer-url-field'), isTrue);
        expect(_keyText(tester, 'transfer-selected-count'), '已选 3/3 项');
        expect(repo.previewDirRequests, hasLength(1));
        expect(repo.previewDirRequests.single.dir, dirA);

        // Rapidly tap folder B while A is still pending.
        repo.previewDirGates[dirB] = gateB;
        await _tapFinder(tester, _key('transfer-file-item-503'), settle: false);
        expect(repo.previewDirRequests, hasLength(2));
        expect(repo.previewDirRequests.last.dir, dirB);
        expect(_key('transfer-dir-loading'), findsOneWidget);

        // Late A response is ignored; still loading B at root view.
        await _finishGate(tester, gateA, settle: false);
        expect(_key('transfer-file-item-601'), findsNothing);
        expect(_key('transfer-file-item-501'), findsOneWidget);
        expect(_key('transfer-dir-loading'), findsOneWidget);
        expect(_key('transfer-dir-error'), findsNothing);

        await _finishGate(tester, gateB);
        expect(_key('transfer-dir-loading'), findsNothing);
        expect(_key('transfer-file-item-701'), findsOneWidget);
        expect(_key('transfer-file-item-601'), findsNothing);
        expect(_key('transfer-file-item-501'), findsNothing);
        expect(_key('transfer-dir-crumb-1'), findsOneWidget);
        expect(
          tester
              .widget<Text>(
                find.descendant(
                  of: _key('transfer-dir-crumb-1'),
                  matching: find.byType(Text),
                ),
              )
              .data,
          '目录B',
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'back/root crumb while pending cancels the directory navigation',
      (tester) async {
        const String dirA = '/sharelink10086-share-1/目录A';
        final _GatedTransferRepository repo = _GatedTransferRepository();
        await _pumpFiles(tester, repo: repo);
        repo.previewResult = _mkPreview(
          <SharePreviewItem>[
            _folder(502, '目录A', path: '/目录A'),
            _file(501, '根文件.txt'),
          ],
          info: _info(),
        );
        repo.previewDirResultsByDir[dirA] = _mkPreview(
          <SharePreviewItem>[_file(601, 'A子文件.txt')],
        );
        final Completer<void> gateBack = Completer<void>();
        repo.previewDirGates[dirA] = gateBack;
        await _openDialog(tester);
        await _preview(tester);
        await _tapFinder(tester, _key('transfer-file-item-502'), settle: false);
        expect(_key('transfer-dir-loading'), findsOneWidget);
        await _tapFinder(tester, _key('transfer-dir-crumb-0'), settle: false);
        expect(_key('transfer-dir-loading'), findsNothing);
        await _finishGate(tester, gateBack);
        expect(_key('transfer-file-item-501'), findsOneWidget);
        expect(_key('transfer-file-item-601'), findsNothing);
        expect(_key('transfer-dir-error'), findsNothing);
        expect(repo.previewDirRequests, hasLength(1));
        expect(repo.previewCalls, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'changing params and re-parsing while pending invalidates old directory response',
      (tester) async {
        const String dirA = '/sharelink10086-share-1/目录A';
        final _GatedTransferRepository repo = _GatedTransferRepository();
        await _pumpFiles(tester, repo: repo);
        repo.previewResult = _mkPreview(
          <SharePreviewItem>[
            _folder(502, '目录A', path: '/目录A'),
            _file(501, '旧根文件.txt'),
          ],
          info: _info(),
        );
        repo.previewDirResultsByDir[dirA] = _mkPreview(
          <SharePreviewItem>[_file(601, '旧子文件.txt')],
        );
        final Completer<void> gateReparse = Completer<void>();
        repo.previewDirGates[dirA] = gateReparse;
        await _openDialog(tester);
        await _preview(tester);
        await _tapFinder(tester, _key('transfer-file-item-502'), settle: false);
        expect(_key('transfer-dir-loading'), findsOneWidget);

        const String newUrl = 'https://pan.baidu.com/s/1newDirectoryShare';
        repo.previewResult = _mkPreview(
          <SharePreviewItem>[_file(901, '新根文件.txt')],
          info: _info(token: 'newtok'),
        );
        await _enterField(tester, 'transfer-url-field', newUrl);
        await tester.pump();
        expect(_key('transfer-dir-loading'), findsNothing);
        expect(_key('transfer-preview-stale'), findsOneWidget);
        expect(_enabled(tester, 'transfer-preview-button'), isTrue);
        await _finishGate(tester, gateReparse);
        expect(_key('transfer-file-item-601'), findsNothing);
        expect(_key('transfer-preview-stale'), findsOneWidget);

        await _tapKey(tester, 'transfer-preview-button');
        expect(repo.previewCalls, 2);
        expect(repo.previewHistory.last.shareUrl, newUrl);
        expect(_key('transfer-file-item-901'), findsOneWidget);
        expect(_key('transfer-file-item-601'), findsNothing);
        expect(_key('transfer-dir-crumb-1'), findsNothing);
        expect(_keyText(tester, 'transfer-selected-count'), '已选 1/1 项');
        expect(tester.takeException(), isNull);
      },
    );
  });
}
