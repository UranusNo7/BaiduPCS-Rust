import 'dart:async';

import 'package:baidupcs_app/app/router.dart';
import 'package:baidupcs_app/data/fake_transfer_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/data/repositories.dart';
import 'package:baidupcs_app/features/files/files_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

const String _shareUrl = 'https://pan.baidu.com/s/1targetPicker';

class _TreeFilesRepository implements FilesRepository, PagedFilesRepository {
  _TreeFilesRepository({
    required this.entries,
    required this.fsIds,
    required this.crumbs,
    required this.paths,
  });

  final Map<String, List<FileEntry>> entries;
  final Map<String, int> fsIds;
  final Map<String, List<FolderCrumb>> crumbs;
  final Map<String, String> paths;
  final List<({String folderId, int page, int pageSize})> pageCalls =
      <({String folderId, int page, int pageSize})>[];
  final Map<String, Object> errors = <String, Object>{};
  final Map<String, Completer<void>> gates = <String, Completer<void>>{};
  int? pageLimitOverride;

  @override
  Future<DirectoryListing> listDirectoryPage(
    String folderId, {
    required int page,
    int pageSize = kFilesPageSize,
  }) async {
    pageCalls.add((folderId: folderId, page: page, pageSize: pageSize));
    final Completer<void>? gate = gates[folderId];
    if (gate != null) {
      gates.remove(folderId);
      await gate.future;
    }
    final Object? error = errors[folderId];
    if (error != null) throw error;
    final List<FileEntry> all = entries[folderId] ?? const <FileEntry>[];
    final int limit = pageLimitOverride ?? pageSize;
    final int start = (page - 1) * limit;
    final List<FileEntry> pageEntries;
    if (start >= all.length) {
      pageEntries = const <FileEntry>[];
    } else {
      final int end = (start + limit).clamp(0, all.length);
      pageEntries = all.sublist(start, end);
    }
    return DirectoryListing(
      folderId: folderId,
      fsId: folderId == FilesRepository.rootFolderId ? 0 : (fsIds[folderId] ?? 0),
      breadcrumbs:
          crumbs[folderId] ?? const <FolderCrumb>[],
      entries: pageEntries,
      page: page,
      total: all.length,
      hasMore: start + pageEntries.length < all.length,
    );
  }

  @override
  Future<DirectoryListing> listDirectory(String folderId) =>
      listDirectoryPage(folderId, page: 1, pageSize: kFilesPageSize);

  @override
  Future<FileSearchPage> searchPage(
    String query, {
    required int page,
    int num = kFilesPageSize,
  }) async => FileSearchPage(entries: const <FileEntry>[], hasMore: false, page: page);

  @override
  Future<List<FileEntry>> search(String query) async => const <FileEntry>[];

  @override
  Future<void> rename(String fileId, String newName) async {}

  @override
  Future<void> delete(List<String> fileIds) async {}

  @override
  Future<void> createFolder(String parentId, String name) async {}

  @override
  Future<String> remotePathForFolder(String folderId) async =>
      paths[folderId] ?? (folderId == FilesRepository.rootFolderId ? '/' : '/$folderId');
}

/// Deliberately exposes only the legacy non-paged FilesRepository surface to
/// verify picker/dialog fallback behavior for older test doubles.
class _LegacyFilesRepository implements FilesRepository {
  _LegacyFilesRepository(this._inner);

  final _TreeFilesRepository _inner;

  @override
  Future<DirectoryListing> listDirectory(String folderId) =>
      _inner.listDirectory(folderId);

  @override
  Future<List<FileEntry>> search(String query) => _inner.search(query);

  @override
  Future<void> rename(String fileId, String newName) =>
      _inner.rename(fileId, newName);

  @override
  Future<void> delete(List<String> fileIds) => _inner.delete(fileIds);

  @override
  Future<void> createFolder(String parentId, String name) =>
      _inner.createFolder(parentId, name);

  @override
  Future<String> remotePathForFolder(String folderId) =>
      _inner.remotePathForFolder(folderId);
}

FileEntry _entry({
  required String id,
  required String name,
  required FileKind kind,
  required String parentId,
  required String path,
  required String location,
  required int fsId,
  int size = 0,
}) {
  return FileEntry(
    id: id,
    name: name,
    kind: kind,
    size: size,
    modifiedAt: DateTime.fromMillisecondsSinceEpoch(0),
    parentId: parentId,
    path: path,
    location: location,
    fsId: fsId,
  );
}

_TreeFilesRepository _makeTree() {
  final FileEntry f1 = _entry(
    id: 'f1',
    name: '资料',
    kind: FileKind.folder,
    parentId: FilesRepository.rootFolderId,
    path: '/资料',
    location: '/',
    fsId: 11,
  );
  final FileEntry f2 = _entry(
    id: 'f2',
    name: '空目录',
    kind: FileKind.folder,
    parentId: FilesRepository.rootFolderId,
    path: '/空目录',
    location: '/',
    fsId: 12,
  );
  final FileEntry f3 = _entry(
    id: 'f3',
    name: '第三目录',
    kind: FileKind.folder,
    parentId: FilesRepository.rootFolderId,
    path: '/第三目录',
    location: '/',
    fsId: 13,
  );
  final FileEntry rootFile = _entry(
    id: 'file-r',
    name: '根文件.txt',
    kind: FileKind.other,
    parentId: FilesRepository.rootFolderId,
    path: '/根文件.txt',
    location: '/',
    fsId: 990,
    size: 10,
  );
  final FileEntry f11 = _entry(
    id: 'f11',
    name: '子目录',
    kind: FileKind.folder,
    parentId: 'f1',
    path: '/资料/子目录',
    location: '/资料',
    fsId: 111,
  );
  final FileEntry f1File = _entry(
    id: 'f1-file',
    name: '资料文件.txt',
    kind: FileKind.other,
    parentId: 'f1',
    path: '/资料/资料文件.txt',
    location: '/资料',
    fsId: 991,
    size: 20,
  );
  final FileEntry f11File = _entry(
    id: 'f11-file',
    name: '深层文件.txt',
    kind: FileKind.other,
    parentId: 'f11',
    path: '/资料/子目录/深层文件.txt',
    location: '/资料/子目录',
    fsId: 992,
    size: 30,
  );
  return _TreeFilesRepository(
    entries: <String, List<FileEntry>>{
      FilesRepository.rootFolderId: <FileEntry>[f1, f2, f3, rootFile],
      'f1': <FileEntry>[f11, f1File],
      'f11': <FileEntry>[f11File],
      'f2': const <FileEntry>[],
      'f3': const <FileEntry>[],
    },
    fsIds: <String, int>{'f1': 11, 'f2': 12, 'f3': 13, 'f11': 111},
    crumbs: <String, List<FolderCrumb>>{
      FilesRepository.rootFolderId: const <FolderCrumb>[],
      'f1': const <FolderCrumb>[FolderCrumb(id: 'f1', name: '资料')],
      'f2': const <FolderCrumb>[FolderCrumb(id: 'f2', name: '空目录')],
      'f3': const <FolderCrumb>[FolderCrumb(id: 'f3', name: '第三目录')],
      'f11': const <FolderCrumb>[
        FolderCrumb(id: 'f1', name: '资料'),
        FolderCrumb(id: 'f11', name: '子目录'),
      ],
    },
    paths: <String, String>{
      FilesRepository.rootFolderId: '/',
      'f1': '/资料',
      'f2': '/空目录',
      'f3': '/第三目录',
      'f11': '/资料/子目录',
    },
  );
}

typedef _PickerHarness = ({
  AppHarness app,
  _TreeFilesRepository files,
  FakeTransferRepository transfers,
});

Future<_PickerHarness> _pumpFiles(
  WidgetTester tester, {
  _TreeFilesRepository? files,
  FakeTransferRepository? transfers,
  Size size = const Size(1440, 1000),
}) async {
  final _TreeFilesRepository repo = files ?? _makeTree();
  final FakeTransferRepository transferRepo =
      transfers ?? FakeTransferRepository(latency: Duration.zero);
  final AppHarness harness = await pumpTestApp(
    tester,
    size: size,
    overrides: <Override>[
      filesRepositoryProvider.overrideWithValue(repo),
      transferRepositoryProvider.overrideWithValue(transferRepo),
    ],
  );
  await goTo(tester, harness, '/files');
  return (app: harness, files: repo, transfers: transferRepo);
}

Finder _key(String key) => find.byKey(ValueKey<String>(key));

Future<void> _tapKey(
  WidgetTester tester,
  String key, {
  bool settle = true,
}) async {
  final Finder finder = _key(key);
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

Future<void> _preview(WidgetTester tester) async {
  await _enterField(tester, 'transfer-url-field', _shareUrl);
  await _tapKey(tester, 'transfer-preview-button');
}

Future<void> _openPicker(WidgetTester tester) async {
  await _tapKey(tester, 'transfer-target-change');
  expect(_key('transfer-target-picker-dialog'), findsOneWidget);
}

String _keyText(WidgetTester tester, String key) {
  return tester.widget<Text>(_key(key)).data ?? '';
}

String _crumbText(WidgetTester tester, int index) {
  return tester
          .widget<Text>(
            find.descendant(
              of: _key('transfer-target-crumb-$index'),
              matching: find.byType(Text),
            ),
          )
          .data ??
      '';
}

bool _enabled(WidgetTester tester, String key) {
  final Widget widget = tester.widget(_key(key));
  if (widget is FilledButton) return widget.onPressed != null;
  if (widget is OutlinedButton) return widget.onPressed != null;
  if (widget is TextButton) return widget.onPressed != null;
  if (widget is IconButton) return widget.onPressed != null;
  throw StateError('unsupported $widget for $key');
}

void main() {
  group('Transfer target folder picker', () {
    testWidgets(
      'default target stays Files page directory; cancel preserves target/preview/selection and Files navigation',
      (tester) async {
        final _PickerHarness ctx = await _pumpFiles(tester);
        ctx.app.container
            .read(filesControllerProvider.notifier)
            .openFolder('f1');
        await tester.pumpAndSettle();
        final FilesState filesState = ctx.app.container.read(
          filesControllerProvider,
        );
        expect(filesState.folderId, 'f1');
        expect(filesState.folderFsId, 11);
        expect(
          await ctx.files.remotePathForFolder(filesState.folderId),
          '/资料',
        );

        await _openDialog(tester);
        expect(_keyText(tester, 'transfer-target-path'), '目标目录：/资料');
        expect(find.text('保存到当前网盘目录'), findsOneWidget);
        expect(_key('transfer-target-change'), findsOneWidget);
        expect(tester.widget(_key('transfer-target-change')), isA<OutlinedButton>());

        await _preview(tester);
        expect(_keyText(tester, 'transfer-selected-count'), '已选 4/4 项');
        ctx.files.pageCalls.clear();

        await _openPicker(tester);
        expect(_keyText(tester, 'transfer-target-picker-path'), '当前选择：/');
        expect(
          _keyText(tester, 'transfer-target-picker-fsid'),
          '目录标识（fs_id）：0',
        );
        expect(_key('transfer-target-picker-selection'), findsOneWidget);
        expect(_key('transfer-target-picker-initial'), findsOneWidget);
        expect(ctx.files.pageCalls, hasLength(1));
        expect(ctx.files.pageCalls.single.folderId, FilesRepository.rootFolderId);
        expect(ctx.files.pageCalls.single.page, 1);
        expect(ctx.files.pageCalls.single.pageSize, 50);
        expect(_key('transfer-target-folder-f1'), findsOneWidget);
        expect(_key('transfer-target-folder-f2'), findsOneWidget);
        // Only folders are listed, not the file entry in root.
        expect(_key('transfer-target-folder-file-r'), findsNothing);
        expect(
          find.descendant(
            of: _key('transfer-target-picker-dialog'),
            matching: find.text('根文件.txt'),
          ),
          findsNothing,
        );
        expect(_crumbText(tester, 0), '网盘根目录');
        expect(_enabled(tester, 'transfer-target-up'), isFalse);
        expect(_enabled(tester, 'transfer-target-root'), isFalse);
        expect(_enabled(tester, 'transfer-target-confirm'), isTrue);

        await _tapKey(tester, 'transfer-target-cancel');
        expect(_key('transfer-target-picker-dialog'), findsNothing);
        expect(_keyText(tester, 'transfer-target-path'), '目标目录：/资料');
        expect(find.text('保存到当前网盘目录'), findsOneWidget);
        expect(_key('transfer-preview-section'), findsOneWidget);
        expect(_keyText(tester, 'transfer-selected-count'), '已选 4/4 项');
        final FilesState afterCancel = ctx.app.container.read(
          filesControllerProvider,
        );
        expect(afterCancel.folderId, 'f1');
        expect(afterCancel.folderFsId, 11);

        await _tapKey(tester, 'transfer-create-button');
        expect(ctx.transfers.createCalls, 1);
        final FakeCreateTransferCall call = ctx.transfers.createHistory.single;
        expect(call.savePath, '/资料');
        expect(call.saveFsId, 11);
        expect(call.selectedFsIds, <int>[501, 502, 503, 504]);
        expect(call.autoDownload, isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'picker navigates folders, confirms new target with fsId, create uses it, and choice is not persisted next dialog',
      (tester) async {
        final _PickerHarness ctx = await _pumpFiles(tester);
        await _openDialog(tester);
        await _preview(tester);
        ctx.files.pageCalls.clear();
        await _openPicker(tester);
        expect(ctx.files.pageCalls, hasLength(1));
        expect(ctx.files.pageCalls.single.folderId, FilesRepository.rootFolderId);

        await _tapKey(tester, 'transfer-target-folder-f1');
        expect(_keyText(tester, 'transfer-target-picker-path'), '当前选择：/资料');
        expect(
          _keyText(tester, 'transfer-target-picker-fsid'),
          '目录标识（fs_id）：11',
        );
        expect(_crumbText(tester, 0), '网盘根目录');
        expect(_crumbText(tester, 1), '资料');
        expect(_key('transfer-target-crumb-1'), findsOneWidget);
        expect(_enabled(tester, 'transfer-target-up'), isTrue);
        expect(_enabled(tester, 'transfer-target-root'), isTrue);
        expect(_key('transfer-target-folder-f11'), findsOneWidget);
        expect(_key('transfer-target-folder-f1-file'), findsNothing);
        expect(ctx.files.pageCalls.last.folderId, 'f1');
        expect(ctx.files.pageCalls.last.page, 1);
        expect(ctx.files.pageCalls.last.pageSize, 50);

        await _tapKey(tester, 'transfer-target-folder-f11');
        expect(
          _keyText(tester, 'transfer-target-picker-path'),
          '当前选择：/资料/子目录',
        );
        expect(
          _keyText(tester, 'transfer-target-picker-fsid'),
          '目录标识（fs_id）：111',
        );
        expect(_crumbText(tester, 2), '子目录');
        expect(_key('transfer-target-empty'), findsOneWidget);
        expect(_enabled(tester, 'transfer-target-confirm'), isTrue);

        await _tapKey(tester, 'transfer-target-confirm');
        expect(_key('transfer-target-picker-dialog'), findsNothing);
        expect(
          _keyText(tester, 'transfer-target-path'),
          '目标目录：/资料/子目录',
        );
        expect(find.text('保存到所选网盘目录'), findsOneWidget);
        expect(find.text('保存到当前网盘目录'), findsNothing);
        // Preview/selection and Files page state were untouched.
        expect(_keyText(tester, 'transfer-selected-count'), '已选 4/4 项');
        final FilesState duringDialog = ctx.app.container.read(
          filesControllerProvider,
        );
        expect(duringDialog.folderId, FilesRepository.rootFolderId);
        expect(duringDialog.folderFsId, 0);

        await _tapKey(tester, 'transfer-create-button');
        expect(ctx.transfers.createCalls, 1);
        final FakeCreateTransferCall call = ctx.transfers.createHistory.single;
        expect(call.savePath, '/资料/子目录');
        expect(call.saveFsId, 111);
        expect(call.selectedFsIds, <int>[501, 502, 503, 504]);
        expect(call.autoDownload, isFalse);
        expect(
          ctx.app.container.read(routerProvider).state.uri.path,
          '/transfers/transfer',
        );

        // A fresh dialog starts from the current Files page directory again,
        // not from the picker choice of the previous dialog.
        await goTo(tester, ctx.app, '/files');
        expect(
          ctx.app.container.read(filesControllerProvider).folderId,
          FilesRepository.rootFolderId,
        );
        await _openDialog(tester);
        expect(_keyText(tester, 'transfer-target-path'), '目标目录：/');
        expect(find.text('保存到当前网盘目录'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'picker loading, root error retry, nested error retry, breadcrumbs/root/up/refresh and empty state',
      (tester) async {
        final _PickerHarness ctx = await _pumpFiles(tester);
        ctx.files.pageCalls.clear();

        // Initial root load failure -> retry.
        ctx.files.errors[FilesRepository.rootFolderId] = const CoreException(
          code: 'NOT_FOUND',
          message: '目录读取失败',
          retryable: false,
        );
        await _openDialog(tester);
        await _openPicker(tester);
        expect(_key('transfer-target-error'), findsOneWidget);
        expect(_keyText(tester, 'transfer-target-error-text'), '目录读取失败');
        expect(_key('transfer-target-folder-f1'), findsNothing);
        expect(_enabled(tester, 'transfer-target-confirm'), isFalse);
        expect(ctx.files.pageCalls.single.folderId, FilesRepository.rootFolderId);

        ctx.files.errors.clear();
        await _tapKey(tester, 'transfer-target-retry');
        expect(_key('transfer-target-error'), findsNothing);
        expect(_key('transfer-target-folder-f1'), findsOneWidget);
        expect(_enabled(tester, 'transfer-target-confirm'), isTrue);
        expect(ctx.files.pageCalls, hasLength(2));
        expect(ctx.files.pageCalls.last.folderId, FilesRepository.rootFolderId);

        // Slow child navigation shows loading while keeping the root list.
        final Completer<void> gate = Completer<void>();
        ctx.files.gates['f1'] = gate;
        await _tapKey(tester, 'transfer-target-folder-f1', settle: false);
        expect(_key('transfer-target-loading'), findsOneWidget);
        expect(_key('transfer-target-folder-f1'), findsOneWidget);
        expect(_enabled(tester, 'transfer-target-confirm'), isFalse);
        expect(_enabled(tester, 'transfer-target-cancel'), isTrue);
        gate.complete();
        await tester.pump();
        await tester.pumpAndSettle();
        expect(_key('transfer-target-loading'), findsNothing);
        expect(_keyText(tester, 'transfer-target-picker-path'), '当前选择：/资料');
        expect(
          _keyText(tester, 'transfer-target-picker-fsid'),
          '目录标识（fs_id）：11',
        );

        // Nested load error keeps the old location/list and retry recovers.
        ctx.files.errors['f11'] = const CoreException(
          code: 'NOT_FOUND',
          message: '子目录加载失败',
          retryable: false,
        );
        await _tapKey(tester, 'transfer-target-folder-f11');
        expect(_key('transfer-target-error'), findsOneWidget);
        expect(_keyText(tester, 'transfer-target-error-text'), '子目录加载失败');
        expect(_keyText(tester, 'transfer-target-picker-path'), '当前选择：/资料');
        expect(_key('transfer-target-folder-f11'), findsOneWidget);
        expect(_enabled(tester, 'transfer-target-confirm'), isFalse);

        ctx.files.errors.clear();
        await _tapKey(tester, 'transfer-target-retry');
        expect(_key('transfer-target-error'), findsNothing);
        expect(
          _keyText(tester, 'transfer-target-picker-path'),
          '当前选择：/资料/子目录',
        );
        expect(
          _keyText(tester, 'transfer-target-picker-fsid'),
          '目录标识（fs_id）：111',
        );
        expect(_key('transfer-target-empty'), findsOneWidget);
        expect(_enabled(tester, 'transfer-target-confirm'), isTrue);

        // Refresh reloads the current folder; up/root navigate.
        final int beforeRefresh = ctx.files.pageCalls.length;
        await _tapKey(tester, 'transfer-target-refresh');
        expect(ctx.files.pageCalls.length, beforeRefresh + 1);
        expect(ctx.files.pageCalls.last.folderId, 'f11');
        expect(ctx.files.pageCalls.last.page, 1);
        expect(ctx.files.pageCalls.last.pageSize, 50);
        expect(
          _keyText(tester, 'transfer-target-picker-path'),
          '当前选择：/资料/子目录',
        );

        await _tapKey(tester, 'transfer-target-up');
        expect(_keyText(tester, 'transfer-target-picker-path'), '当前选择：/资料');
        expect(
          _keyText(tester, 'transfer-target-picker-fsid'),
          '目录标识（fs_id）：11',
        );
        await _tapKey(tester, 'transfer-target-root');
        expect(_keyText(tester, 'transfer-target-picker-path'), '当前选择：/');
        expect(
          _keyText(tester, 'transfer-target-picker-fsid'),
          '目录标识（fs_id）：0',
        );
        expect(_enabled(tester, 'transfer-target-up'), isFalse);
        expect(_enabled(tester, 'transfer-target-root'), isFalse);

        await _tapKey(tester, 'transfer-target-folder-f2');
        expect(
          _keyText(tester, 'transfer-target-picker-path'),
          '当前选择：/空目录',
        );
        expect(
          _keyText(tester, 'transfer-target-picker-fsid'),
          '目录标识（fs_id）：12',
        );
        expect(_key('transfer-target-empty'), findsOneWidget);
        expect(find.text('此目录下没有子文件夹'), findsOneWidget);
        expect(_enabled(tester, 'transfer-target-confirm'), isTrue);
        await _tapKey(tester, 'transfer-target-crumb-0');
        expect(_keyText(tester, 'transfer-target-picker-path'), '当前选择：/');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'picker loads additional folder pages with PagedFilesRepository',
      (tester) async {
        final _TreeFilesRepository files = _makeTree();
        final _PickerHarness ctx = await _pumpFiles(tester, files: files);
        // Simulate a backend page limit of two while still asserting the
        // picker requests the standard 50-item page size.
        files.pageLimitOverride = 2;
        files.pageCalls.clear();
        await _openDialog(tester);
        await _openPicker(tester);
        expect(ctx.files.pageCalls.last.page, 1);
        expect(ctx.files.pageCalls.last.pageSize, 50);
        expect(_key('transfer-target-folder-f1'), findsOneWidget);
        expect(_key('transfer-target-folder-f2'), findsOneWidget);
        expect(_key('transfer-target-folder-f3'), findsNothing);
        expect(_key('transfer-target-load-more'), findsOneWidget);
        expect(_enabled(tester, 'transfer-target-confirm'), isTrue);

        await _tapKey(tester, 'transfer-target-load-more');
        expect(ctx.files.pageCalls.last.folderId, FilesRepository.rootFolderId);
        expect(ctx.files.pageCalls.last.page, 2);
        expect(ctx.files.pageCalls.last.pageSize, 50);
        expect(_key('transfer-target-folder-f1'), findsOneWidget);
        expect(_key('transfer-target-folder-f2'), findsOneWidget);
        expect(_key('transfer-target-folder-f3'), findsOneWidget);
        expect(_key('transfer-target-folder-file-r'), findsNothing);
        expect(
          find.descendant(
            of: _key('transfer-target-picker-dialog'),
            matching: find.text('根文件.txt'),
          ),
          findsNothing,
        );
        expect(_key('transfer-target-load-more'), findsNothing);
        expect(_keyText(tester, 'transfer-target-picker-path'), '当前选择：/');

        // Cancel keeps existing dialog target untouched.
        await _tapKey(tester, 'transfer-target-cancel');
        expect(_key('transfer-target-picker-dialog'), findsNothing);
        expect(_keyText(tester, 'transfer-target-path'), '目标目录：/');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'phone 400x860: picker fits and returns a chosen target without overflow',
      (tester) async {
        final _PickerHarness ctx = await _pumpFiles(
          tester,
          size: const Size(400, 860),
        );
        await _openDialog(tester);
        await _preview(tester);
        await _openPicker(tester);
        expect(tester.takeException(), isNull);
        await _tapKey(tester, 'transfer-target-folder-f1');
        expect(tester.takeException(), isNull);
        await _tapKey(tester, 'transfer-target-folder-f11');
        expect(tester.takeException(), isNull);
        expect(
          _keyText(tester, 'transfer-target-picker-path'),
          '当前选择：/资料/子目录',
        );
        await _tapKey(tester, 'transfer-target-confirm');
        expect(tester.takeException(), isNull);
        expect(
          _keyText(tester, 'transfer-target-path'),
          '目标目录：/资料/子目录',
        );
        expect(_key('transfer-preview-section'), findsOneWidget);
        expect(ctx.files.pageCalls.last.folderId, 'f11');
      },
    );

    testWidgets(
      'works with legacy FilesRepository only (no PagedFilesRepository): lists via listDirectory and confirms root/child targets',
      (tester) async {
        final _TreeFilesRepository tree = _makeTree();
        final _LegacyFilesRepository legacy = _LegacyFilesRepository(tree);
        final FakeTransferRepository transfers = FakeTransferRepository(
          latency: Duration.zero,
        );
        final AppHarness app = await pumpTestApp(
          tester,
          size: const Size(1440, 1000),
          overrides: <Override>[
            filesRepositoryProvider.overrideWithValue(legacy),
            transferRepositoryProvider.overrideWithValue(transfers),
          ],
        );
        await goTo(tester, app, '/files');
        tree.pageCalls.clear();
        await _openDialog(tester);
        await _openPicker(tester);
        expect(tree.pageCalls, hasLength(1));
        expect(tree.pageCalls.single.folderId, FilesRepository.rootFolderId);
        expect(tree.pageCalls.single.page, 1);
        expect(tree.pageCalls.single.pageSize, 50);
        expect(_key('transfer-target-folder-f1'), findsOneWidget);
        expect(_key('transfer-target-load-more'), findsNothing);

        await _tapKey(tester, 'transfer-target-folder-f1');
        expect(_keyText(tester, 'transfer-target-picker-path'), '当前选择：/资料');
        expect(
          _keyText(tester, 'transfer-target-picker-fsid'),
          '目录标识（fs_id）：11',
        );
        expect(tree.pageCalls.last.folderId, 'f1');
        await _tapKey(tester, 'transfer-target-confirm');
        expect(
          _keyText(tester, 'transfer-target-path'),
          '目标目录：/资料',
        );
        // Cancel/reopen still works (button wasn't left disabled), and cancel
        // keeps the previously confirmed target.
        await _openPicker(tester);
        await _tapKey(tester, 'transfer-target-root');
        await _tapKey(tester, 'transfer-target-cancel');
        expect(_key('transfer-target-picker-dialog'), findsNothing);
        expect(
          _keyText(tester, 'transfer-target-path'),
          '目标目录：/资料',
        );
        await _openPicker(tester);
        await _tapKey(tester, 'transfer-target-folder-f1');
        await _tapKey(tester, 'transfer-target-confirm');
        expect(
          _keyText(tester, 'transfer-target-path'),
          '目标目录：/资料',
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
