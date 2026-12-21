import 'package:baidupcs_app/core/l10n/app_strings.dart';
import 'package:baidupcs_app/core/theme/app_theme.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/repositories.dart';
import 'package:baidupcs_app/features/files/file_operation_dialogs.dart';
import 'package:baidupcs_app/features/files/transfer_target_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

FileEntry _entry({
  required String id,
  required String name,
  required bool isFolder,
  required String parentId,
  required String path,
  required int fsId,
}) {
  final String location = path.substring(0, path.lastIndexOf('/'));
  return FileEntry(
    id: id,
    name: name,
    kind: isFolder ? FileKind.folder : FileKind.pdf,
    size: isFolder ? 0 : 100,
    modifiedAt: DateTime.fromMillisecondsSinceEpoch(0),
    parentId: parentId,
    path: path,
    location: location.isEmpty ? '/' : location,
    fsId: fsId,
  );
}

class _TreeRepo implements FilesRepository, PagedFilesRepository {
  _TreeRepo()
      : entries = <String, List<FileEntry>>{
          'root': <FileEntry>[
            _entry(
              id: 'f1',
              name: '资料',
              isFolder: true,
              parentId: 'root',
              path: '/资料',
              fsId: 11,
            ),
            _entry(
              id: 'f2',
              name: '工作文档',
              isFolder: true,
              parentId: 'root',
              path: '/工作文档',
              fsId: 12,
            ),
            _entry(
              id: 'file-root',
              name: '根目录文件.txt',
              isFolder: false,
              parentId: 'root',
              path: '/根目录文件.txt',
              fsId: 1001,
            ),
          ],
          'f1': <FileEntry>[
            _entry(
              id: 'f11',
              name: '子目录',
              isFolder: true,
              parentId: 'f1',
              path: '/资料/子目录',
              fsId: 111,
            ),
            _entry(
              id: 'f12',
              name: '另一目录',
              isFolder: true,
              parentId: 'f1',
              path: '/资料/另一目录',
              fsId: 112,
            ),
            _entry(
              id: 'file-report',
              name: '报告.pdf',
              isFolder: false,
              parentId: 'f1',
              path: '/资料/报告.pdf',
              fsId: 1002,
            ),
          ],
          'f11': <FileEntry>[
            _entry(
              id: 'f111',
              name: '深层',
              isFolder: true,
              parentId: 'f11',
              path: '/资料/子目录/深层',
              fsId: 1111,
            ),
            _entry(
              id: 'file-deep',
              name: '深层文件.txt',
              isFolder: false,
              parentId: 'f11',
              path: '/资料/子目录/深层文件.txt',
              fsId: 1003,
            ),
          ],
          'f12': <FileEntry>[],
          'f111': <FileEntry>[],
          'f2': <FileEntry>[
            _entry(
              id: 'f21',
              name: '一页',
              isFolder: true,
              parentId: 'f2',
              path: '/工作文档/一页',
              fsId: 121,
            ),
            _entry(
              id: 'f22',
              name: '二页',
              isFolder: true,
              parentId: 'f2',
              path: '/工作文档/二页',
              fsId: 122,
            ),
            _entry(
              id: 'f23',
              name: '三页',
              isFolder: true,
              parentId: 'f2',
              path: '/工作文档/三页',
              fsId: 123,
            ),
            _entry(
              id: 'file-work',
              name: '工作文件.docx',
              isFolder: false,
              parentId: 'f2',
              path: '/工作文档/工作文件.docx',
              fsId: 1004,
            ),
          ],
          'f21': <FileEntry>[],
          'f22': <FileEntry>[],
          'f23': <FileEntry>[],
        };

  final Map<String, List<FileEntry>> entries;
  final List<({String folderId, int page, int pageSize})> pageCalls =
      <({String folderId, int page, int pageSize})>[];
  int? pageLimitOverride;

  @override
  Future<DirectoryListing> listDirectoryPage(
    String folderId, {
    required int page,
    int pageSize = kFilesPageSize,
  }) async {
    pageCalls.add((folderId: folderId, page: page, pageSize: pageSize));
    final List<FileEntry> all = entries[folderId] ?? const <FileEntry>[];
    final int limit = pageLimitOverride ?? pageSize;
    final int start = (page - 1) * limit;
    final List<FileEntry> pageEntries = start >= all.length
        ? const <FileEntry>[]
        : all.sublist(
            start,
            start + limit > all.length ? all.length : start + limit,
          );
    return DirectoryListing(
      folderId: folderId,
      breadcrumbs: const <FolderCrumb>[],
      fsId: folderId == 'f1'
          ? 11
          : folderId == 'f2'
                ? 12
                : folderId == 'f11'
                ? 111
                : folderId == 'f111'
                ? 1111
                : folderId == 'f12'
                ? 112
                : 0,
      entries: pageEntries,
      page: page,
      total: all.length,
      hasMore: start + pageEntries.length < all.length,
    );
  }

  @override
  Future<DirectoryListing> listDirectory(String folderId) =>
      listDirectoryPage(folderId, page: 1);

  @override
  Future<List<FileEntry>> search(String query) async => const <FileEntry>[];

  @override
  Future<FileSearchPage> searchPage(
    String query, {
    required int page,
    int num = kFilesPageSize,
  }) async => FileSearchPage(entries: const <FileEntry>[], hasMore: false, page: page);

  @override
  Future<void> rename(String fileId, String newName) async {}

  @override
  Future<void> delete(List<String> fileIds) async {}

  @override
  Future<void> createFolder(String parentId, String name) async {}

  @override
  Future<String> remotePathForFolder(String folderId) async {
    for (final FileEntry folder in entries.values.expand((e) => e)) {
      if (folder.id == folderId) return folder.path;
    }
    return folderId == 'root' ? '/' : '/$folderId';
  }
}

class _PickerHost {
  TransferTargetSelection? value;
  bool done = false;
}

class _OpenConfig {
  const _OpenConfig({
    required this.initialPath,
    required this.initialFsId,
    this.initialFolderId,
    this.initialBreadcrumbs,
    this.startAtInitial = false,
    this.title,
    this.icon,
    this.confirmLabel,
    this.destinationValidator,
  });

  final String initialPath;
  final int initialFsId;
  final String? initialFolderId;
  final List<FolderCrumb>? initialBreadcrumbs;
  final bool startAtInitial;
  final String? title;
  final IconData? icon;
  final String? confirmLabel;
  final TransferDestinationValidator? destinationValidator;
}

Future<_PickerHost> _openPicker(
  WidgetTester tester,
  _TreeRepo repo,
  _OpenConfig config,
) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  final _PickerHost host = _PickerHost();
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('zh'),
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        AppStrings.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: AppTheme.light,
      home: Scaffold(
        body: Builder(
          builder: (BuildContext context) => Center(
            child: ElevatedButton(
              key: const ValueKey<String>('open-picker-test'),
              onPressed: () async {
                host.value = await showTransferTargetPicker(
                  context,
                  repository: repo,
                  initialPath: config.initialPath,
                  initialFsId: config.initialFsId,
                  initialFolderId: config.initialFolderId,
                  initialBreadcrumbs: config.initialBreadcrumbs,
                  startAtInitial: config.startAtInitial,
                  title: config.title,
                  icon: config.icon,
                  confirmLabel: config.confirmLabel,
                  destinationValidator: config.destinationValidator,
                );
                host.done = true;
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(const ValueKey<String>('open-picker-test')));
  await tester.pump();
  await tester.pumpAndSettle();
  return host;
}

Finder _key(String key) => find.byKey(ValueKey<String>(key));

bool _enabled(WidgetTester tester, String key) {
  final Widget widget = tester.widget(_key(key));
  if (widget is FilledButton) return widget.onPressed != null;
  if (widget is OutlinedButton) return widget.onPressed != null;
  if (widget is TextButton) return widget.onPressed != null;
  if (widget is IconButton) return widget.onPressed != null;
  throw StateError('unsupported $widget');
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

String _invalidText(WidgetTester tester) {
  final Finder text = find.descendant(
    of: _key('file-op-target-invalid'),
    matching: find.byType(Text),
  );
  return tester.widget<Text>(text).data ?? '';
}

void main() {
  group('fileOperationDestinationError rules', () {
    late AppStrings zh;
    setUp(() {
      zh = AppStrings(const Locale('zh'));
    });

    FileEntry file(String path) => _entry(
      id: 'source-$path',
      name: path.split('/').last,
      isFolder: false,
      parentId: 'p',
      path: path,
      fsId: 1,
    );

    FileEntry folder(String path) => _entry(
      id: 'source-$path',
      name: path.split('/').last,
      isFolder: true,
      parentId: 'p',
      path: path,
      fsId: 2,
    );

    test('same parent invalid for copy and move with distinct localized messages', () {
      final List<FileEntry> sources = <FileEntry>[file('/资料/报告.pdf')];
      final String? copy = fileOperationDestinationError(
        sources: sources,
        targetPath: '//资料//',
        kind: CloudFileOperationKind.copy,
        s: zh,
      );
      final String? move = fileOperationDestinationError(
        sources: sources,
        targetPath: '/资料',
        kind: CloudFileOperationKind.move,
        s: zh,
      );
      expect(copy, zh.fileOpTargetSameParentCopy);
      expect(copy, contains('不能复制到原文件夹'));
      expect(move, zh.fileOpTargetSameParentMove);
      expect(move, contains('不能移动到原文件夹'));
      expect(copy, isNot(move));
      expect(
        fileOperationDestinationError(
          sources: sources,
          targetPath: '/资料/新目录',
          kind: CloudFileOperationKind.copy,
          s: zh,
        ),
        isNull,
      );
    });

    test('selected folder itself and any descendant invalid for both operations; copy/move wording differs', () {
      final List<FileEntry> sources = <FileEntry>[
        file('/资料/报告.pdf'),
        folder('/资料/子目录'),
      ];
      for (final String target in <String>[
        '/资料/子目录',
        '/资料/子目录/深层',
        '/资料/子目录/深层/更深',
      ]) {
        final String? copy = fileOperationDestinationError(
          sources: sources,
          targetPath: target,
          kind: CloudFileOperationKind.copy,
          s: zh,
        );
        final String? move = fileOperationDestinationError(
          sources: sources,
          targetPath: target,
          kind: CloudFileOperationKind.move,
          s: zh,
        );
        expect(copy, zh.fileOpTargetCopyIntoSelf, reason: target);
        expect(move, zh.fileOpTargetMoveIntoSelf, reason: target);
        expect(copy, contains('不能复制到所选文件夹自身或其子目录'));
        expect(move, contains('不能移动到所选文件夹自身或其子目录'));
      }
      // A sibling or the parent (already caught for file same-parent) is not
      // rejected by the folder-self rule itself; unrelated target is valid.
      expect(
        fileOperationDestinationError(
          sources: sources,
          targetPath: '/工作文档',
          kind: CloudFileOperationKind.move,
          s: zh,
        ),
        isNull,
      );
      // Folder-only selection into its own parent is same-parent invalid, not
      // the descendant message.
      final String? parent = fileOperationDestinationError(
        sources: <FileEntry>[folder('/资料/子目录')],
        targetPath: '/资料',
        kind: CloudFileOperationKind.copy,
        s: zh,
      );
      expect(parent, zh.fileOpTargetSameParentCopy);
    });

    test('root is allowed unless some source already lives in root; any selected source same-parent invalidates', () {
      expect(
        fileOperationDestinationError(
          sources: <FileEntry>[file('/资料/报告.pdf')],
          targetPath: '/',
          kind: CloudFileOperationKind.move,
          s: zh,
        ),
        isNull,
      );
      expect(
        fileOperationDestinationError(
          sources: <FileEntry>[file('/根文件.txt')],
          targetPath: '/',
          kind: CloudFileOperationKind.copy,
          s: zh,
        ),
        zh.fileOpTargetSameParentCopy,
      );
      expect(
        fileOperationDestinationError(
          sources: <FileEntry>[
            folder('/资料/子目录'),
            file('/工作文档/工作文件.docx'),
          ],
          targetPath: '/工作文档',
          kind: CloudFileOperationKind.move,
          s: zh,
        ),
        zh.fileOpTargetSameParentMove,
      );
    });
  });

  group('TransferTargetPickerDialog copy/move configuration', () {
    testWidgets(
      'copy mode starts at the current folder/breadcrumbs, uses custom title/icon/confirm, lists only folders, shows copy same-parent invalid and disables confirm; navigating root enables and confirms',
      (tester) async {
        final _TreeRepo repo = _TreeRepo();
        final List<FileEntry> sources = <FileEntry>[
          repo.entries['f1']!.firstWhere((e) => e.id == 'file-report'),
        ];
        final _PickerHost host = await _openPicker(
          tester,
          repo,
          _OpenConfig(
            initialPath: '/资料',
            initialFsId: 11,
            initialFolderId: 'f1',
            initialBreadcrumbs: const <FolderCrumb>[
              FolderCrumb(id: 'f1', name: '资料'),
            ],
            startAtInitial: true,
            title: '选择复制目标文件夹',
            icon: Icons.copy_all_rounded,
            confirmLabel: '选择此文件夹',
            destinationValidator: (String targetPath) =>
                fileOperationDestinationError(
                  sources: sources,
                  targetPath: targetPath,
                  kind: CloudFileOperationKind.copy,
                  s: AppStrings(const Locale('zh')),
                ),
          ),
        );
        // loadTarget initial target directly from FilesState folder id.
        expect(repo.pageCalls.first.folderId, 'f1');
        expect(repo.pageCalls.first.page, 1);
        expect(
          find.descendant(
            of: _key('transfer-target-picker-dialog'),
            matching: find.text('选择复制目标文件夹'),
          ),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.copy_all_rounded), findsWidgets);
        expect(find.text('选择此文件夹'), findsOneWidget);
        expect(find.text('当前选择：/资料'), findsOneWidget);
        expect(_key('transfer-target-crumb-1'), findsOneWidget);
        expect(_key('transfer-target-folder-f11'), findsOneWidget);
        expect(_key('transfer-target-folder-f12'), findsOneWidget);
        // Files are never listed as destination folders.
        expect(_key('transfer-target-folder-file-report'), findsNothing);
        // Current target /资料 is the source's parent -> invalid for copy.
        expect(_invalidText(tester), '不能复制到原文件夹，请选择其他目标文件夹');
        expect(_enabled(tester, 'transfer-target-confirm'), isFalse);
        // Disabled confirm cannot return a selection.
        await tester.tap(_key('transfer-target-confirm'), warnIfMissed: false);
        await tester.pump();
        expect(_key('transfer-target-picker-dialog'), findsOneWidget);
        expect(host.done, isFalse);

        // Enter child f11; still valid for a file (not same parent / not folder).
        await _tap(tester, 'transfer-target-folder-f11');
        expect(_key('transfer-target-picker-path'), findsOneWidget);
        expect(find.text('当前选择：/资料/子目录'), findsOneWidget);
        expect(_key('file-op-target-invalid'), findsNothing);
        expect(_enabled(tester, 'transfer-target-confirm'), isTrue);
        // Breadcrumb back to parent -> invalid again.
        await _tap(tester, 'transfer-target-crumb-1');
        expect(find.text('当前选择：/资料'), findsOneWidget);
        expect(_invalidText(tester), '不能复制到原文件夹，请选择其他目标文件夹');
        expect(_enabled(tester, 'transfer-target-confirm'), isFalse);
        // Root is valid (source lives under /资料, not root).
        await _tap(tester, 'transfer-target-root');
        expect(find.text('当前选择：/'), findsOneWidget);
        expect(_key('file-op-target-invalid'), findsNothing);
        expect(_enabled(tester, 'transfer-target-confirm'), isTrue);
        expect(repo.pageCalls.map((c) => c.folderId).toList(), <String>[
          'f1',
          'f11',
          'f1',
          'root',
        ]);
        await _tap(tester, 'transfer-target-confirm');
        expect(_key('transfer-target-picker-dialog'), findsNothing);
        expect(host.done, isTrue);
        expect(host.value?.path, '/');
        expect(host.value?.fsId, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'move mode shows move wording for same-parent and folder self/descendant; up/enter/breadcrumb/root navigation updates validity; root confirm succeeds',
      (tester) async {
        final _TreeRepo repo = _TreeRepo();
        final FileEntry sourceFolder = repo.entries['f1']!
            .firstWhere((FileEntry e) => e.id == 'f11');
        final List<FileEntry> sources = <FileEntry>[sourceFolder];
        final _PickerHost host = await _openPicker(
          tester,
          repo,
          _OpenConfig(
            initialPath: '/资料',
            initialFsId: 11,
            initialFolderId: 'f1',
            initialBreadcrumbs: const <FolderCrumb>[
              FolderCrumb(id: 'f1', name: '资料'),
            ],
            startAtInitial: true,
            title: '选择移动目标文件夹',
            icon: Icons.drive_file_move_outlined,
            confirmLabel: '选择此文件夹',
            destinationValidator: (String targetPath) =>
                fileOperationDestinationError(
                  sources: sources,
                  targetPath: targetPath,
                  kind: CloudFileOperationKind.move,
                  s: AppStrings(const Locale('zh')),
                ),
          ),
        );
        expect(repo.pageCalls.first.folderId, 'f1');
        expect(find.text('选择移动目标文件夹'), findsOneWidget);
        expect(find.text('当前选择：/资料'), findsOneWidget);
        // /资料 is the source folder's parent -> same-parent invalid for move.
        expect(_invalidText(tester), '不能移动到原文件夹，请选择其他目标文件夹');
        expect(_enabled(tester, 'transfer-target-confirm'), isFalse);

        // Enter the sibling folder -> valid.
        await _tap(tester, 'transfer-target-folder-f12');
        expect(find.text('当前选择：/资料/另一目录'), findsOneWidget);
        expect(_key('file-op-target-invalid'), findsNothing);
        expect(_enabled(tester, 'transfer-target-confirm'), isTrue);

        // Up returns to parent (/资料) -> same-parent invalid again.
        await _tap(tester, 'transfer-target-up');
        expect(find.text('当前选择：/资料'), findsOneWidget);
        expect(_invalidText(tester), '不能移动到原文件夹，请选择其他目标文件夹');

        // Enter the source folder itself -> self invalid.
        await _tap(tester, 'transfer-target-folder-f11');
        expect(find.text('当前选择：/资料/子目录'), findsOneWidget);
        expect(_invalidText(tester), '不能移动到所选文件夹自身或其子目录');
        expect(_enabled(tester, 'transfer-target-confirm'), isFalse);

        // Enter its descendant -> descendant invalid with move wording.
        await _tap(tester, 'transfer-target-folder-f111');
        expect(find.text('当前选择：/资料/子目录/深层'), findsOneWidget);
        expect(_invalidText(tester), '不能移动到所选文件夹自身或其子目录');
        expect(_enabled(tester, 'transfer-target-confirm'), isFalse);

        // Breadcrumb back to /资料 then root -> root is valid.
        await _tap(tester, 'transfer-target-crumb-1');
        expect(find.text('当前选择：/资料'), findsOneWidget);
        await _tap(tester, 'transfer-target-root');
        expect(find.text('当前选择：/'), findsOneWidget);
        expect(_key('file-op-target-invalid'), findsNothing);
        expect(_enabled(tester, 'transfer-target-confirm'), isTrue);
        await _tap(tester, 'transfer-target-confirm');
        expect(host.value?.path, '/');
        expect(host.value?.fsId, 0);
        expect(host.done, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'copy mode folder self/descendant shows copy wording and disables confirm; cancel returns null with no selection',
      (tester) async {
        final _TreeRepo repo = _TreeRepo();
        final FileEntry sourceFolder = repo.entries['f1']!
            .firstWhere((FileEntry e) => e.id == 'f11');
        final List<FileEntry> sources = <FileEntry>[sourceFolder];
        final _PickerHost host = await _openPicker(
          tester,
          repo,
          _OpenConfig(
            initialPath: '/资料/子目录',
            initialFsId: 111,
            initialFolderId: 'f11',
            initialBreadcrumbs: const <FolderCrumb>[
              FolderCrumb(id: 'f1', name: '资料'),
              FolderCrumb(id: 'f11', name: '子目录'),
            ],
            startAtInitial: true,
            title: '选择复制目标文件夹',
            icon: Icons.copy_all_rounded,
            confirmLabel: '选择此文件夹',
            destinationValidator: (String targetPath) =>
                fileOperationDestinationError(
                  sources: sources,
                  targetPath: targetPath,
                  kind: CloudFileOperationKind.copy,
                  s: AppStrings(const Locale('zh')),
                ),
          ),
        );
        expect(repo.pageCalls.first.folderId, 'f11');
        expect(find.text('当前选择：/资料/子目录'), findsOneWidget);
        expect(_invalidText(tester), '不能复制到所选文件夹自身或其子目录');
        expect(_enabled(tester, 'transfer-target-confirm'), isFalse);
        await _tap(tester, 'transfer-target-folder-f111');
        expect(find.text('当前选择：/资料/子目录/深层'), findsOneWidget);
        expect(_invalidText(tester), '不能复制到所选文件夹自身或其子目录');
        expect(_enabled(tester, 'transfer-target-confirm'), isFalse);
        // Up to parent is same-parent invalid for copy (not self wording).
        await _tap(tester, 'transfer-target-up');
        expect(find.text('当前选择：/资料/子目录'), findsOneWidget);
        await _tap(tester, 'transfer-target-up');
        expect(find.text('当前选择：/资料'), findsOneWidget);
        expect(_invalidText(tester), '不能复制到原文件夹，请选择其他目标文件夹');
        expect(_enabled(tester, 'transfer-target-confirm'), isFalse);
        await _tap(tester, 'transfer-target-cancel');
        expect(_key('transfer-target-picker-dialog'), findsNothing);
        expect(host.done, isTrue);
        expect(host.value, isNull);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'custom target picker pagination load-more lists only folders across pages; cancel returns null; default config keeps old title/confirm/icon keys',
      (tester) async {
        final _TreeRepo repo = _TreeRepo()..pageLimitOverride = 2;
        final List<FileEntry> sources = <FileEntry>[
          _entry(
            id: 'source-elsewhere',
            name: '待移动.pdf',
            isFolder: false,
            parentId: 'f1',
            path: '/资料/待移动.pdf',
            fsId: 9,
          ),
        ];
        final _PickerHost host = await _openPicker(
          tester,
          repo,
          _OpenConfig(
            initialPath: '/工作文档',
            initialFsId: 12,
            initialFolderId: 'f2',
            initialBreadcrumbs: const <FolderCrumb>[
              FolderCrumb(id: 'f2', name: '工作文档'),
            ],
            startAtInitial: true,
            title: '选择移动目标文件夹',
            icon: Icons.drive_file_move_outlined,
            confirmLabel: '选择此文件夹',
            destinationValidator: (String targetPath) =>
                fileOperationDestinationError(
                  sources: sources,
                  targetPath: targetPath,
                  kind: CloudFileOperationKind.move,
                  s: AppStrings(const Locale('zh')),
                ),
          ),
        );
        expect(repo.pageCalls.first.folderId, 'f2');
        expect(find.text('当前选择：/工作文档'), findsOneWidget);
        expect(_key('transfer-target-folder-f21'), findsOneWidget);
        expect(_key('transfer-target-folder-f22'), findsOneWidget);
        expect(_key('transfer-target-folder-f23'), findsNothing);
        expect(_key('transfer-target-folder-file-work'), findsNothing);
        expect(_key('transfer-target-load-more'), findsOneWidget);
        await _tap(tester, 'transfer-target-load-more');
        expect(_key('transfer-target-folder-f23'), findsOneWidget);
        expect(_key('transfer-target-load-more'), findsNothing);
        expect(_key('transfer-target-folder-file-work'), findsNothing);
        expect(_key('file-op-target-invalid'), findsNothing);
        expect(_enabled(tester, 'transfer-target-confirm'), isTrue);
        await _tap(tester, 'transfer-target-cancel');
        expect(_key('transfer-target-picker-dialog'), findsNothing);
        expect(host.value, isNull);
        expect(host.done, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'without custom configuration the default transfer picker title/confirm/root start behavior is unchanged',
      (tester) async {
        final _TreeRepo repo = _TreeRepo();
        final _PickerHost host = await _openPicker(
          tester,
          repo,
          const _OpenConfig(
            initialPath: '/资料',
            initialFsId: 11,
          ),
        );
        expect(repo.pageCalls.first.folderId, 'root');
        expect(find.text('选择网盘目标目录'), findsOneWidget);
        expect(find.text('当前选择：/'), findsOneWidget);
        expect(find.text('选择此目录'), findsOneWidget);
        expect(_key('file-op-target-invalid'), findsNothing);
        await _tap(tester, 'transfer-target-confirm');
        expect(host.value?.path, '/');
        expect(host.done, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
