import 'dart:async';

import 'package:baidupcs_app/data/fake_backend.dart';
import 'package:baidupcs_app/data/fake_repositories.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/features/files/files_controller.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

class _FilesFixture {
  _FilesFixture({required this.app, required this.backend});

  final AppHarness app;
  final FakeBackend backend;

  FilesController get controller =>
      app.container.read(filesControllerProvider.notifier);
  FilesState get state => app.container.read(filesControllerProvider);
  FakeFilesRepository get repo => FakeFilesRepository(backend);
}

Future<_FilesFixture> _pumpFiles(
  WidgetTester tester, {
  Size size = const Size(1440, 1100),
  FakeBackend? backend,
}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  final FakeBackend fake = backend ?? FakeBackend(latency: Duration.zero);
  final FakeFilesRepository repo = FakeFilesRepository(fake);
  final AppHarness app = await pumpTestApp(
    tester,
    size: size,
    overrides: <Override>[filesRepositoryProvider.overrideWithValue(repo)],
  );
  await goTo(tester, app, '/files');
  return _FilesFixture(app: app, backend: fake);
}

Finder _key(String key) => find.byKey(ValueKey<String>(key));

Future<void> _tapKey(WidgetTester tester, String key) async {
  final Finder finder = _key(key);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _selectIds(
  WidgetTester tester,
  _FilesFixture h,
  List<String> ids,
) async {
  h.controller.clearSelection();
  for (final String id in ids) {
    h.controller.toggleSelection(id);
  }
  await tester.pump();
}

Future<void> _rightClickRow(WidgetTester tester, String rowId) async {
  final Finder row = _key('file-row-$rowId');
  await tester.ensureVisible(row);
  await tester.pumpAndSettle();
  await tester.tapAt(
    tester.getCenter(row),
    buttons: kSecondaryMouseButton,
  );
  await tester.pumpAndSettle();
}

String _fieldText(WidgetTester tester, String key) =>
    tester.widget<TextField>(_key(key)).controller?.text ?? '';

bool _enabled(WidgetTester tester, String key) {
  final Widget widget = tester.widget(_key(key));
  if (widget is FilledButton) return widget.onPressed != null;
  if (widget is OutlinedButton) return widget.onPressed != null;
  if (widget is TextButton) return widget.onPressed != null;
  if (widget is IconButton) return widget.onPressed != null;
  if (widget is InkWell) return widget.onTap != null;
  throw StateError('unsupported widget $widget for $key');
}

void main() {
  group('FilesPage copy/move entries and target validation', () {
    testWidgets(
      'desktop context menu offers copy/move for files and folders; invalid current target disables confirm and sends zero requests; cancel exits cleanly',
      (tester) async {
        final _FilesFixture h = await _pumpFiles(tester);

        // File context menu.
        await _rightClickRow(tester, 'file-plan');
        expect(_key('files-context-copyTo'), findsOneWidget);
        expect(_key('files-context-moveTo'), findsOneWidget);
        expect(find.text('复制到…'), findsOneWidget);
        expect(find.text('移动到…'), findsOneWidget);
        await _tapKey(tester, 'files-context-copyTo');
        expect(_key('transfer-target-picker-dialog'), findsOneWidget);
        expect(find.text('选择复制目标文件夹'), findsOneWidget);
        // Starting at the current folder (root) = source parent -> invalid.
        expect(_key('file-op-target-invalid'), findsOneWidget);
        expect(find.textContaining('不能复制到原文件夹'), findsOneWidget);
        expect(_enabled(tester, 'transfer-target-confirm'), isFalse);
        await tester.tap(_key('transfer-target-confirm'), warnIfMissed: false);
        await tester.pump();
        expect(_key('transfer-target-picker-dialog'), findsOneWidget);
        expect(h.backend.fileOperationCalls, isEmpty);
        await _tapKey(tester, 'transfer-target-cancel');
        expect(_key('transfer-target-picker-dialog'), findsNothing);

        // Folder context menu also offers both actions.
        await _selectIds(tester, h, <String>[]);
        await _rightClickRow(tester, 'folder-resources');
        expect(_key('files-context-copyTo'), findsOneWidget);
        expect(_key('files-context-moveTo'), findsOneWidget);
        await _tapKey(tester, 'files-context-moveTo');
        expect(_key('transfer-target-picker-dialog'), findsOneWidget);
        expect(find.text('选择移动目标文件夹'), findsOneWidget);
        expect(find.textContaining('不能移动到原文件夹'), findsOneWidget);
        expect(_enabled(tester, 'transfer-target-confirm'), isFalse);
        await _tapKey(tester, 'transfer-target-cancel');
        expect(h.backend.fileOperationCalls, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'right-click single item in a multi-selection acts only on that item; copy to another folder confirms source/target, succeeds and refresh clears selection',
      (tester) async {
        final _FilesFixture h = await _pumpFiles(tester);
        await _selectIds(tester, h, <String>['file-plan', 'file-annual']);
        expect(h.state.selectedIds, <String>{'file-plan', 'file-annual'});
        await _rightClickRow(tester, 'file-plan');
        await _tapKey(tester, 'files-context-copyTo');
        expect(_key('transfer-target-picker-dialog'), findsOneWidget);
        expect(find.text('当前选择：/'), findsOneWidget);
        expect(_key('file-op-target-invalid'), findsOneWidget);
        await _tapKey(tester, 'transfer-target-folder-folder-work');
        expect(find.text('当前选择：/工作文档'), findsOneWidget);
        expect(_key('file-op-target-invalid'), findsNothing);
        expect(_enabled(tester, 'transfer-target-confirm'), isTrue);
        await _tapKey(tester, 'transfer-target-confirm');

        // Confirmation step: only clicked source, destination, default keepBoth.
        expect(_key('file-op-confirm-dialog'), findsOneWidget);
        expect(find.text('复制到 /工作文档'), findsOneWidget);
        expect(find.text('源项目（1 项）'), findsOneWidget);
        expect(
          find.descendant(
            of: _key('file-op-confirm-sources'),
            matching: find.text('项目计划书.pdf'),
          ),
          findsOneWidget,
        );
        expect(
          tester.widget<Text>(_key('file-op-confirm-target')).data,
          '/工作文档',
        );
        expect(_key('file-op-overwrite-warning'), findsNothing);
        expect(
          find.descendant(
            of: _key('file-op-policy-keepBoth'),
            matching: find.byIcon(Icons.radio_button_checked_rounded),
          ),
          findsOneWidget,
        );
        await _tapKey(tester, 'file-op-confirm-submit');
        await tester.pumpAndSettle();
        expect(_key('file-op-confirm-dialog'), findsNothing);
        expect(find.text('已复制 1 项到 /工作文档'), findsOneWidget);
        expect(h.backend.fileOperationCalls, hasLength(1));
        expect(h.backend.fileOperationCalls.single.kind, CloudFileOperationKind.copy);
        expect(h.backend.fileOperationCalls.single.fileIds, <String>['file-plan']);
        expect(h.backend.fileOperationCalls.single.policy, CloudFileConflictPolicy.keepBoth);
        // Full success refresh cleared selection; the untouched multi-selected
        // sibling remains in root and was not submitted.
        expect(h.state.selectedIds, isEmpty);
        final List<FileEntry> rootEntries = h.state.entries;
        expect(rootEntries.any((e) => e.id == 'file-plan'), isTrue);
        expect(rootEntries.any((e) => e.id == 'file-annual'), isTrue);
        final List<FileEntry> workEntries =
            (await h.repo.listDirectory('folder-work')).entries;
        expect(
          workEntries.where((e) => e.name == '项目计划书.pdf'),
          hasLength(1),
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'desktop toolbar multi-select (file + folder) -> picker -> keepBoth copy -> visible copies under target folder; source entries remain; selection cleared',
      (tester) async {
        final _FilesFixture h = await _pumpFiles(tester);
        await _selectIds(tester, h, <String>['folder-resources', 'file-plan']);
        expect(_enabled(tester, 'files-toolbar-copy'), isTrue);
        expect(_enabled(tester, 'files-toolbar-move'), isTrue);
        await _tapKey(tester, 'files-toolbar-copy');
        expect(_key('transfer-target-picker-dialog'), findsOneWidget);
        await _tapKey(tester, 'transfer-target-folder-folder-work');
        await _tapKey(tester, 'transfer-target-confirm');
        expect(_key('file-op-confirm-dialog'), findsOneWidget);
        expect(find.text('源项目（2 项）'), findsOneWidget);
        expect(find.text('我的资源'), findsWidgets);
        expect(find.text('项目计划书.pdf'), findsWidgets);
        await _tapKey(tester, 'file-op-confirm-submit');
        await tester.pumpAndSettle();
        expect(find.text('已复制 2 项到 /工作文档'), findsOneWidget);
        expect(h.backend.fileOperationCalls.single.kind, CloudFileOperationKind.copy);
        expect(
          h.backend.fileOperationCalls.single.fileIds.toSet(),
          <String>{'folder-resources', 'file-plan'},
        );
        expect(h.backend.fileOperationCalls.single.policy, CloudFileConflictPolicy.keepBoth);
        expect(h.state.selectedIds, isEmpty);
        expect(h.state.entries.any((e) => e.id == 'folder-resources'), isTrue);
        expect(h.state.entries.any((e) => e.id == 'file-plan'), isTrue);

        // Open target folder in the UI and see both copied entries.
        await tester.tap(_key('file-row-folder-work'));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(_key('file-row-folder-work'));
        await tester.pumpAndSettle();
        expect(_key('breadcrumb-folder-work'), findsOneWidget);
        expect(find.text('我的资源'), findsWidgets);
        expect(find.text('项目计划书.pdf'), findsWidgets);
        // Copied folder is a deep clone visible when opened.
        final List<FileEntry> workEntries =
            (await h.repo.listDirectory('folder-work')).entries;
        final FileEntry copiedFolder = workEntries.firstWhere(
          (FileEntry e) => e.name == '我的资源',
        );
        expect(copiedFolder.id, isNot('folder-resources'));
        final List<FileEntry> copiedChildren =
            (await h.repo.listDirectory(copiedFolder.id)).entries;
        expect(copiedChildren.map((e) => e.name).toSet(),
            containsAll(<String>['设计稿', '资料收藏', '封面主视觉.png']));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'desktop context menu move relocates a file: success SnackBar, source row gone, target listing contains moved item',
      (tester) async {
        final _FilesFixture h = await _pumpFiles(tester);
        await _rightClickRow(tester, 'file-expense');
        await _tapKey(tester, 'files-context-moveTo');
        expect(find.text('选择移动目标文件夹'), findsOneWidget);
        await _tapKey(tester, 'transfer-target-folder-folder-resources');
        await _tapKey(tester, 'transfer-target-confirm');
        expect(find.text('移动到 /我的资源'), findsOneWidget);
        expect(find.text('源项目（1 项）'), findsOneWidget);
        await _tapKey(tester, 'file-op-confirm-submit');
        await tester.pumpAndSettle();
        expect(find.text('已移动 1 项到 /我的资源'), findsOneWidget);
        expect(h.backend.fileOperationCalls.single.kind, CloudFileOperationKind.move);
        expect(h.backend.fileOperationCalls.single.fileIds, <String>['file-expense']);
        expect(_key('file-row-file-expense'), findsNothing);
        expect(h.state.entries.any((e) => e.id == 'file-expense'), isFalse);
        expect(h.state.selectedIds, isEmpty);
        final List<FileEntry> targetEntries =
            (await h.repo.listDirectory('folder-resources')).entries;
        final FileEntry moved = targetEntries.firstWhere(
          (FileEntry e) => e.id == 'file-expense',
        );
        expect(moved.name, '差旅报销明细.xlsx');
        expect(moved.path, '/我的资源/差旅报销明细.xlsx');
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('FilesPage conflict policy flows', () {
    testWidgets(
      'keepBoth default copy with existing name creates a visible renamed copy while keeping the existing target item',
      (tester) async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        final FakeFilesRepository repo = FakeFilesRepository(backend);
        await repo.copyFiles(
          <String>['file-plan'],
          destPath: '/工作文档',
          policy: CloudFileConflictPolicy.keepBoth,
        );
        final _FilesFixture h = await _pumpFiles(tester, backend: backend);
        await _selectIds(tester, h, <String>['file-plan']);
        await _tapKey(tester, 'files-toolbar-copy');
        await _tapKey(tester, 'transfer-target-folder-folder-work');
        await _tapKey(tester, 'transfer-target-confirm');
        expect(_key('file-op-overwrite-warning'), findsNothing);
        await _tapKey(tester, 'file-op-confirm-submit');
        await tester.pumpAndSettle();
        expect(find.text('已复制 1 项到 /工作文档'), findsOneWidget);
        expect(h.backend.fileOperationCalls.last.policy, CloudFileConflictPolicy.keepBoth);
        final List<FileEntry> workEntries =
            (await repo.listDirectory('folder-work')).entries;
        expect(
          workEntries
              .where((FileEntry e) => e.name.startsWith('项目计划书'))
              .map((FileEntry e) => e.name)
              .toSet(),
          <String>{'项目计划书.pdf', '项目计划书(1).pdf'},
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'skipExisting all conflicts keeps selection and does not refresh; retry with overwrite shows red warning and replaces target',
      (tester) async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        final FakeFilesRepository repo = FakeFilesRepository(backend);
        await repo.copyFiles(
          <String>['file-plan'],
          destPath: '/工作文档',
          policy: CloudFileConflictPolicy.keepBoth,
        );
        final FileEntry oldTarget = (await repo.listDirectory('folder-work')).entries
            .firstWhere((FileEntry e) => e.name == '项目计划书.pdf');
        final _FilesFixture h = await _pumpFiles(tester, backend: backend);
        await _selectIds(tester, h, <String>['file-plan']);
        await _tapKey(tester, 'files-toolbar-copy');
        await _tapKey(tester, 'transfer-target-folder-folder-work');
        await _tapKey(tester, 'transfer-target-confirm');
        await _tapKey(tester, 'file-op-policy-skipExisting');
        expect(_key('file-op-overwrite-warning'), findsNothing);
        final int listCallsBefore = backend.listDirectoryPageHistory.length;
        await _tapKey(tester, 'file-op-confirm-submit');
        await tester.pumpAndSettle();
        expect(find.text('目标目录已有同名项，已跳过 1 项'), findsOneWidget);
        expect(backend.fileOperationCalls.last.policy, CloudFileConflictPolicy.skipExisting);
        expect(h.state.selectedIds, <String>{'file-plan'});
        expect(find.text('已选择 1 项'), findsOneWidget);
        expect(backend.listDirectoryPageHistory.length, listCallsBefore);
        expect(_key('file-row-file-plan'), findsOneWidget);

        // Retry using overwrite from the preserved selection.
        await _tapKey(tester, 'files-toolbar-copy');
        await _tapKey(tester, 'transfer-target-folder-folder-work');
        await _tapKey(tester, 'transfer-target-confirm');
        await _tapKey(tester, 'file-op-policy-overwrite');
        expect(_key('file-op-overwrite-warning'), findsOneWidget);
        expect(find.textContaining('覆盖后不可恢复'), findsOneWidget);
        expect(find.textContaining('同名文件夹会被整个替换（不是合并）'), findsOneWidget);
        await _tapKey(tester, 'file-op-confirm-submit');
        await tester.pumpAndSettle();
        expect(find.text('已复制 1 项到 /工作文档'), findsOneWidget);
        expect(backend.fileOperationCalls.last.policy, CloudFileConflictPolicy.overwrite);
        expect(h.state.selectedIds, isEmpty);
        final List<FileEntry> workEntries =
            (await repo.listDirectory('folder-work')).entries;
        final List<FileEntry> plans = workEntries
            .where((FileEntry e) => e.name == '项目计划书.pdf')
            .toList();
        expect(plans, hasLength(1));
        expect(plans.single.id, isNot(oldTarget.id));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'skipExisting partial copy reports succeeded + failed count with conflict detail and retains failed source selection after refresh',
      (tester) async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        final FakeFilesRepository repo = FakeFilesRepository(backend);
        await repo.copyFiles(
          <String>['file-plan'],
          destPath: '/工作文档',
          policy: CloudFileConflictPolicy.keepBoth,
        );
        final _FilesFixture h = await _pumpFiles(tester, backend: backend);
        await _selectIds(tester, h, <String>['file-plan', 'file-annual']);
        await _tapKey(tester, 'files-toolbar-copy');
        await _tapKey(tester, 'transfer-target-folder-folder-work');
        await _tapKey(tester, 'transfer-target-confirm');
        await _tapKey(tester, 'file-op-policy-skipExisting');
        await _tapKey(tester, 'file-op-confirm-submit');
        await tester.pumpAndSettle();
        expect(
          find.text('已复制 1 项，1 项未完成（同名冲突）'),
          findsOneWidget,
        );
        expect(h.state.selectedIds, <String>{'file-plan'});
        expect(h.state.selectedEntries.single.path, '/项目计划书.pdf');
        expect(find.text('已选择 1 项'), findsOneWidget);
        final List<FileEntry> workEntries =
            (await repo.listDirectory('folder-work')).entries;
        expect(
          workEntries.where((FileEntry e) => e.name == '年度总结与规划.pptx'),
          hasLength(1),
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'overwrite folder replaces an existing same-name folder wholly (old-only child gone, new clone id), keeping source folder',
      (tester) async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        final FakeFilesRepository repo = FakeFilesRepository(backend);
        await repo.copyFiles(
          <String>['folder-resources'],
          destPath: '/工作文档',
          policy: CloudFileConflictPolicy.keepBoth,
        );
        final FileEntry oldClone = (await repo.listDirectory('folder-work')).entries
            .firstWhere((FileEntry e) => e.name == '我的资源');
        await repo.createFolder(oldClone.id, '仅旧克隆的目录');
        final _FilesFixture h = await _pumpFiles(tester, backend: backend);
        await _selectIds(tester, h, <String>['folder-resources']);
        await _tapKey(tester, 'files-toolbar-copy');
        await _tapKey(tester, 'transfer-target-folder-folder-work');
        await _tapKey(tester, 'transfer-target-confirm');
        expect(find.text('源项目（1 项）'), findsOneWidget);
        await _tapKey(tester, 'file-op-policy-overwrite');
        expect(_key('file-op-overwrite-warning'), findsOneWidget);
        await _tapKey(tester, 'file-op-confirm-submit');
        await tester.pumpAndSettle();
        expect(find.text('已复制 1 项到 /工作文档'), findsOneWidget);
        final List<FileEntry> workEntries =
            (await repo.listDirectory('folder-work')).entries;
        final List<FileEntry> folders = workEntries
            .where((FileEntry e) => e.name == '我的资源')
            .toList();
        expect(folders, hasLength(1));
        expect(folders.single.id, isNot(oldClone.id));
        final List<FileEntry> newChildren =
            (await repo.listDirectory(folders.single.id)).entries;
        expect(
          newChildren.any((FileEntry e) => e.name == '仅旧克隆的目录'),
          isFalse,
        );
        expect(newChildren.any((FileEntry e) => e.name == '设计稿'), isTrue);
        // Source root folder remains.
        final List<FileEntry> rootEntries =
            (await repo.listDirectory('root')).entries;
        expect(rootEntries.any((FileEntry e) => e.id == 'folder-resources'), isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('FilesPage operation busy/error/search/mobile', () {
    testWidgets(
      'cancel picker/confirm sends zero requests and keeps selection; gated confirm shows busy disabled state, duplicate tap ignored, then completes once',
      (tester) async {
        final _FilesFixture h = await _pumpFiles(tester);
        await _selectIds(tester, h, <String>['file-plan']);
        // Cancel picker.
        await _tapKey(tester, 'files-toolbar-copy');
        await _tapKey(tester, 'transfer-target-cancel');
        expect(h.backend.fileOperationCalls, isEmpty);
        expect(h.state.selectedIds, <String>{'file-plan'});
        // Cancel confirmation after navigating to a valid target.
        await _tapKey(tester, 'files-toolbar-copy');
        await _tapKey(tester, 'transfer-target-folder-folder-work');
        await _tapKey(tester, 'transfer-target-confirm');
        expect(_key('file-op-confirm-dialog'), findsOneWidget);
        await _tapKey(tester, 'file-op-confirm-cancel');
        expect(_key('file-op-confirm-dialog'), findsNothing);
        expect(h.backend.fileOperationCalls, isEmpty);
        expect(h.state.selectedIds, <String>{'file-plan'});

        final Completer<void> gate = Completer<void>();
        h.backend.fileOperationGate = gate;
        await _tapKey(tester, 'files-toolbar-copy');
        await _tapKey(tester, 'transfer-target-folder-folder-work');
        await _tapKey(tester, 'transfer-target-confirm');
        await tester.tap(_key('file-op-confirm-submit'));
        await tester.pump();
        expect(h.backend.fileOperationCalls, hasLength(1));
        expect(_buttonEnabled(tester, 'file-op-confirm-submit'), isFalse);
        expect(_buttonEnabled(tester, 'file-op-confirm-cancel'), isFalse);
        expect(find.text('正在复制…'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsWidgets);
        await tester.tap(
          _key('file-op-confirm-submit'),
          warnIfMissed: false,
        );
        await tester.pump();
        expect(h.backend.fileOperationCalls, hasLength(1));
        gate.complete();
        await tester.pumpAndSettle();
        expect(_key('file-op-confirm-dialog'), findsNothing);
        expect(find.text('已复制 1 项到 /工作文档'), findsOneWidget);
        expect(h.state.selectedIds, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'CoreException shows original message SnackBar/inline error, preserves selection and no refresh; confirm can retry and then succeed',
      (tester) async {
        final _FilesFixture h = await _pumpFiles(tester);
        h.backend.fileOperationError = const CoreException(
          code: 'forbidden',
          message: '没有权限执行该移动操作（errno=403）',
          retryable: false,
        );
        await _selectIds(tester, h, <String>['file-plan']);
        await _tapKey(tester, 'files-toolbar-move');
        await _tapKey(tester, 'transfer-target-folder-folder-work');
        await _tapKey(tester, 'transfer-target-confirm');
        final int listCallsBefore = h.backend.listDirectoryPageHistory.length;
        await _tapKey(tester, 'file-op-confirm-submit');
        expect(_key('file-op-confirm-dialog'), findsOneWidget);
        expect(find.text('没有权限执行该移动操作（errno=403）'), findsWidgets);
        expect(_key('file-op-confirm-error'), findsOneWidget);
        expect(h.state.selectedIds, <String>{'file-plan'});
        expect(h.backend.listDirectoryPageHistory.length, listCallsBefore);
        expect(h.backend.fileOperationCalls, hasLength(1));
        expect(_buttonEnabled(tester, 'file-op-confirm-submit'), isTrue);
        expect(_buttonEnabled(tester, 'file-op-confirm-cancel'), isTrue);
        // Selection UI behind the dialog still shows the preserved selection.
        expect(find.text('已选择 1 项'), findsOneWidget);

        h.backend.fileOperationError = null;
        await _tapKey(tester, 'file-op-confirm-submit');
        await tester.pumpAndSettle();
        expect(_key('file-op-confirm-dialog'), findsNothing);
        expect(find.text('已移动 1 项到 /工作文档'), findsOneWidget);
        expect(h.backend.fileOperationCalls, hasLength(2));
        expect(h.state.selectedIds, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'search result selection: picker starts at current Files folder (not root), move completes, search view refreshes while query remains',
      (tester) async {
        final _FilesFixture h = await _pumpFiles(tester);
        h.controller.openFolder('folder-work');
        await tester.pumpAndSettle();
        expect(h.state.folderId, 'folder-work');
        await tester.enterText(_key('files-search-field'), '项目计划书');
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();
        expect(h.state.isSearching, isTrue);
        expect(h.state.entries.any((e) => e.id == 'file-plan'), isTrue);
        await _selectIds(tester, h, <String>['file-plan']);
        await _tapKey(tester, 'files-toolbar-copy');
        expect(_key('transfer-target-picker-dialog'), findsOneWidget);
        // Current folder is /工作文档; root file source is valid in this target.
        expect(find.text('当前选择：/工作文档'), findsOneWidget);
        expect(_key('file-op-target-invalid'), findsNothing);
        expect(_enabled(tester, 'transfer-target-confirm'), isTrue);
        await _tapKey(tester, 'transfer-target-confirm');
        expect(find.text('复制到 /工作文档'), findsOneWidget);
        await _tapKey(tester, 'file-op-confirm-submit');
        await tester.pumpAndSettle();
        expect(find.text('已复制 1 项到 /工作文档'), findsOneWidget);
        expect(h.state.isSearching, isTrue);
        expect(_fieldText(tester, 'files-search-field'), '项目计划书');
        expect(h.state.selectedIds, isEmpty);
        expect(h.state.query, '项目计划书');
        final List<FileEntry> workEntries =
            (await h.repo.listDirectory('folder-work')).entries;
        expect(workEntries.any((e) => e.name == '项目计划书.pdf'), isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'phone 400x860 and narrow 360x800 bottom bar exposes labeled copy/move + old keys without overflow; copy flow works and overwrite warning fits',
      (tester) async {
        for (final Size size in <Size>[
          const Size(400, 860),
          const Size(360, 800),
        ]) {
          final _FilesFixture h = await _pumpFiles(tester, size: size);
          await _selectIds(tester, h, <String>['file-plan', 'folder-resources']);
          expect(_key('files-mobile-action-bar'), findsOneWidget);
          for (final String key in <String>[
            'files-mobile-download',
            'files-mobile-share',
            'files-mobile-copy',
            'files-mobile-move',
            'files-mobile-delete',
            'files-mobile-clear',
          ]) {
            expect(_key(key), findsOneWidget, reason: '$size $key');
            expect(_enabled(tester, key), isTrue, reason: '$size $key enabled');
          }
          expect(find.text('复制'), findsOneWidget);
          expect(find.text('移动'), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'bar $size');

          await tester.tap(_key('files-mobile-copy'));
          await tester.pumpAndSettle();
          expect(_key('transfer-target-picker-dialog'), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'picker $size');
          await _tapKey(tester, 'transfer-target-folder-folder-work');
          await _tapKey(tester, 'transfer-target-confirm');
          expect(_key('file-op-confirm-dialog'), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'confirm $size');
          await _tapKey(tester, 'file-op-policy-overwrite');
          expect(_key('file-op-overwrite-warning'), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'warning $size');
          // Switch back to default and complete a real copy on phone sizes.
          await _tapKey(tester, 'file-op-policy-keepBoth');
          await _tapKey(tester, 'file-op-confirm-submit');
          await tester.pumpAndSettle();
          expect(find.text('已复制 2 项到 /工作文档'), findsOneWidget);
          expect(h.state.selectedIds, isEmpty);
          expect(h.backend.fileOperationCalls.single.kind, CloudFileOperationKind.copy);
          expect(tester.takeException(), isNull, reason: 'done $size');
        }
      },
    );
  });
}

bool _buttonEnabled(WidgetTester tester, String key) {
  final Widget widget = tester.widget(_key(key));
  if (widget is FilledButton) return widget.onPressed != null;
  if (widget is OutlinedButton) return widget.onPressed != null;
  if (widget is TextButton) return widget.onPressed != null;
  if (widget is IconButton) return widget.onPressed != null;
  if (widget is InkWell) return widget.onTap != null;
  throw StateError('unsupported widget $widget for $key');
}
