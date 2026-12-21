import 'dart:async';

import 'package:baidupcs_app/data/fake_backend.dart';
import 'package:baidupcs_app/data/fake_repositories.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/repositories.dart';
import 'package:flutter_test/flutter_test.dart';

class _Fixture {
  _Fixture() : backend = FakeBackend(latency: Duration.zero) {
    repo = FakeFilesRepository(backend);
  }

  final FakeBackend backend;
  late final FakeFilesRepository repo;

  Future<List<FileEntry>> root() async =>
      (await repo.listDirectory(FilesRepository.rootFolderId)).entries;

  Future<FileEntry> rootEntry(String name) async =>
      (await root()).firstWhere((FileEntry e) => e.name == name);

  Future<List<FileEntry>> entriesIn(String folderId) async =>
      (await repo.listDirectory(folderId)).entries;

  Future<List<FileEntry>> search(String query) => repo.search(query);
}

void main() {
  group('FakeBackend copy', () {
    test('copies a file into another folder, deep-cloned with new id; original remains; records call', () async {
      final _Fixture f = _Fixture();
      final FileEntry source = await f.rootEntry('项目计划书.pdf');
      final FileEntry target = await f.rootEntry('我的资源');
      final CloudFileOperationResult result = await f.repo.copyFiles(
        <String>[source.id, ' ${source.id} '],
        destPath: '//${target.name}/',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      expect(result.total, 1);
      expect(result.succeeded, 1);
      expect(result.failedItems, isEmpty);
      expect(result.items, hasLength(1));
      expect(result.items.single.from, '/项目计划书.pdf');
      expect(result.items.single.to, '/我的资源/项目计划书.pdf');
      expect(result.policy, CloudFileConflictPolicy.keepBoth);
      final List<FileEntry> destination = await f.entriesIn(target.id);
      final FileEntry clone = destination.firstWhere(
        (FileEntry e) => e.name == '项目计划书.pdf',
      );
      expect(clone.id, isNot(source.id));
      expect(clone.kind, source.kind);
      expect(clone.size, source.size);
      expect(clone.parentId, target.id);
      expect(clone.path, '/我的资源/项目计划书.pdf');
      expect(clone.location, '/我的资源');
      expect((await f.entriesIn('root')).where((e) => e.id == source.id), hasLength(1));
      final ({CloudFileOperationKind kind, List<String> fileIds, String destPath, CloudFileConflictPolicy policy}) call =
          f.backend.fileOperationCalls.single;
      expect(call.kind, CloudFileOperationKind.copy);
      expect(call.fileIds, <String>[source.id, ' ${source.id} ']);
      expect(call.destPath, '//我的资源/');
      expect(call.policy, CloudFileConflictPolicy.keepBoth);
    });

    test('copies a folder folder with its whole subtree, generating distinct ids without touching the source tree', () async {
      final _Fixture f = _Fixture();
      final FileEntry sourceFolder = await f.rootEntry('我的资源');
      final FileEntry targetFolder = await f.rootEntry('工作文档');
      final List<FileEntry> sourceChildrenBefore = await f.entriesIn(sourceFolder.id);
      final CloudFileOperationResult result = await f.repo.copyFiles(
        <String>[sourceFolder.id],
        destPath: '/工作文档',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      expect(result.total, 1);
      expect(result.succeeded, 1);
      expect(result.items.single.to, '/工作文档/我的资源');
      final List<FileEntry> destination = await f.entriesIn(targetFolder.id);
      final FileEntry clone = destination.firstWhere(
        (FileEntry e) => e.name == '我的资源',
      );
      expect(clone.id, isNot(sourceFolder.id));
      expect(clone.isFolder, isTrue);
      expect(clone.path, '/工作文档/我的资源');
      final List<FileEntry> cloneChildren = await f.entriesIn(clone.id);
      expect(
        cloneChildren.map((FileEntry e) => e.name).toList()..sort(),
        sourceChildrenBefore.map((FileEntry e) => e.name).toList()..sort(),
      );
      for (final FileEntry sourceChild in sourceChildrenBefore) {
        final FileEntry cloneChild = cloneChildren.firstWhere(
          (FileEntry e) => e.name == sourceChild.name,
        );
        expect(cloneChild.id, isNot(sourceChild.id));
        expect(cloneChild.kind, sourceChild.kind);
        expect(cloneChild.size, sourceChild.size);
        expect(cloneChild.parentId, clone.id);
        expect(cloneChild.path, '/工作文档/我的资源/${sourceChild.name}');
      }
      // Deep nested file is cloned as well and original paths remain intact.
      final List<FileEntry> matches = await f.search('品牌视觉规范');
      expect(matches, hasLength(2));
      expect(
        matches.map((FileEntry e) => e.path).toSet(),
        <String>{
          '/我的资源/设计稿/品牌视觉规范.fig',
          '/工作文档/我的资源/设计稿/品牌视觉规范.fig',
        },
      );
      expect(matches.map((FileEntry e) => e.id).toSet(), hasLength(2));
      final List<FileEntry> sourceChildrenAfter = await f.entriesIn(sourceFolder.id);
      expect(
        sourceChildrenAfter.map((FileEntry e) => e.id).toSet(),
        sourceChildrenBefore.map((FileEntry e) => e.id).toSet(),
      );
    });

    test('keepBoth auto-renames same-name file and folder collisions with (n), case-insensitively, without overwriting', () async {
      final _Fixture f = _Fixture();
      final FileEntry source = await f.rootEntry('项目计划书.pdf');
      final FileEntry target = await f.rootEntry('我的资源');
      // Create a case-insensitive conflicting folder at the target.
      await f.repo.createFolder(target.id, '项目计划书.PDF');
      final CloudFileOperationResult first = await f.repo.copyFiles(
        <String>[source.id],
        destPath: '/我的资源',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      expect(first.items.single.to, '/我的资源/项目计划书(1).pdf');
      final CloudFileOperationResult second = await f.repo.copyFiles(
        <String>[source.id],
        destPath: '/我的资源',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      expect(second.items.single.to, '/我的资源/项目计划书(2).pdf');
      final List<FileEntry> dest = await f.entriesIn(target.id);
      expect(
        dest.where((FileEntry e) => e.name.startsWith('项目计划书')).map((FileEntry e) => e.name).toSet(),
        <String>{'项目计划书.PDF', '项目计划书(1).pdf', '项目计划书(2).pdf'},
      );
      expect(dest.where((FileEntry e) => e.name == '项目计划书.PDF').single.isFolder, isTrue);

      // Folder collision: copy folder twice -> dir(1) with full clone subtree.
      final FileEntry sourceFolder = await f.rootEntry('我的资源');
      final FileEntry work = await f.rootEntry('工作文档');
      final CloudFileOperationResult folder1 = await f.repo.copyFiles(
        <String>[sourceFolder.id],
        destPath: '/工作文档',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      expect(folder1.items.single.to, '/工作文档/我的资源');
      final CloudFileOperationResult folder2 = await f.repo.copyFiles(
        <String>[sourceFolder.id],
        destPath: '/工作文档',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      expect(folder2.items.single.to, '/工作文档/我的资源(1)');
      final List<FileEntry> workEntries = await f.entriesIn(work.id);
      final FileEntry renamedFolder = workEntries.firstWhere(
        (FileEntry e) => e.name == '我的资源(1)',
      );
      expect(renamedFolder.isFolder, isTrue);
      expect((await f.entriesIn(renamedFolder.id)), isNotEmpty);
    });

    test('skipExisting all conflicts preserves destination and reports -8 failedItems; partial skip processes the rest', () async {
      final _Fixture f = _Fixture();
      final FileEntry plan = await f.rootEntry('项目计划书.pdf');
      final FileEntry work = await f.rootEntry('工作文档');
      await f.repo.copyFiles(
        <String>[plan.id],
        destPath: '/工作文档',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      final List<FileEntry> beforeConflict = await f.entriesIn(work.id);
      final FileEntry existingCopy = beforeConflict.firstWhere(
        (FileEntry e) => e.name == '项目计划书.pdf',
      );
      final CloudFileOperationResult allConflict = await f.repo.copyFiles(
        <String>[plan.id],
        destPath: '/工作文档',
        policy: CloudFileConflictPolicy.skipExisting,
      );
      expect(allConflict.total, 1);
      expect(allConflict.succeeded, 0);
      expect(allConflict.items, isEmpty);
      expect(allConflict.failedItems, hasLength(1));
      final CloudFileFailedItem failed = allConflict.failedItems.single;
      expect(failed.from, '/项目计划书.pdf');
      expect(failed.to, '/工作文档/项目计划书.pdf');
      expect(failed.errorCode, -8);
      expect(failed.isConflict, isTrue);
      expect(failed.isDir, isFalse);
      expect(allConflict.isConflict, isTrue);
      expect(allConflict.message, isNotEmpty);
      final List<FileEntry> afterConflict = await f.entriesIn(work.id);
      expect(afterConflict.length, beforeConflict.length);
      expect(
        afterConflict.firstWhere((FileEntry e) => e.name == '项目计划书.pdf').id,
        existingCopy.id,
      );

      // Partial: plan conflicts, another item succeeds.
      final FileEntry other = await f.rootEntry('年度总结与规划.pptx');
      final CloudFileOperationResult partial = await f.repo.copyFiles(
        <String>[plan.id, other.id],
        destPath: '/工作文档',
        policy: CloudFileConflictPolicy.skipExisting,
      );
      expect(partial.total, 2);
      expect(partial.succeeded, 1);
      expect(partial.failedItems, hasLength(1));
      expect(partial.failedItems.single.from, '/项目计划书.pdf');
      expect(partial.failedItems.single.errorCode, -8);
      expect(partial.items, hasLength(1));
      expect(partial.items.single.from, '/年度总结与规划.pptx');
      expect(partial.items.single.to, '/工作文档/年度总结与规划.pptx');
      expect(partial.isConflict, isTrue);
      expect(
        (await f.entriesIn(work.id)).any((FileEntry e) => e.name == '年度总结与规划.pptx'),
        isTrue,
      );
      expect(
        (await f.entriesIn(work.id)).firstWhere((FileEntry e) => e.name == '项目计划书.pdf').id,
        existingCopy.id,
      );
    });

    test('overwrite replaces a same-name file and entirely replaces (not merges) a same-name folder subtree', () async {
      final _Fixture f = _Fixture();
      final FileEntry source = await f.rootEntry('项目计划书.pdf');
      final FileEntry target = await f.rootEntry('我的资源');
      await f.repo.copyFiles(
        <String>[source.id],
        destPath: '/我的资源',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      final FileEntry oldCopy = (await f.entriesIn(target.id)).firstWhere(
        (FileEntry e) => e.name == '项目计划书.pdf',
      );
      final CloudFileOperationResult overwritten = await f.repo.copyFiles(
        <String>[source.id],
        destPath: '/我的资源',
        policy: CloudFileConflictPolicy.overwrite,
      );
      expect(overwritten.succeeded, 1);
      expect(overwritten.failedItems, isEmpty);
      final List<FileEntry> afterFileOverwrite = await f.entriesIn(target.id);
      expect(
        afterFileOverwrite.where((FileEntry e) => e.name == '项目计划书.pdf'),
        hasLength(1),
      );
      final FileEntry newCopy = afterFileOverwrite.firstWhere(
        (FileEntry e) => e.name == '项目计划书.pdf',
      );
      expect(newCopy.id, isNot(oldCopy.id));

      // Folder overwrite: first copy source folder into work, add an extra
      // child to the destination clone, then copy again with overwrite.
      final FileEntry folder = await f.rootEntry('我的资源');
      final FileEntry work = await f.rootEntry('工作文档');
      await f.repo.copyFiles(
        <String>[folder.id],
        destPath: '/工作文档',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      final FileEntry oldClone = (await f.entriesIn(work.id)).firstWhere(
        (FileEntry e) => e.name == '我的资源',
      );
      await f.repo.createFolder(oldClone.id, '仅存在于旧克隆中的目录');
      final List<FileEntry> oldCloneChildren = await f.entriesIn(oldClone.id);
      expect(oldCloneChildren.any((e) => e.name == '仅存在于旧克隆中的目录'), isTrue);
      final CloudFileOperationResult folderOverwrite = await f.repo.copyFiles(
        <String>[folder.id],
        destPath: '/工作文档',
        policy: CloudFileConflictPolicy.overwrite,
      );
      expect(folderOverwrite.succeeded, 1);
      final List<FileEntry> workAfter = await f.entriesIn(work.id);
      expect(workAfter.where((FileEntry e) => e.name == '我的资源'), hasLength(1));
      final FileEntry newClone = workAfter.firstWhere(
        (FileEntry e) => e.name == '我的资源',
      );
      expect(newClone.id, isNot(oldClone.id));
      final List<FileEntry> newCloneChildren = await f.entriesIn(newClone.id);
      expect(
        newCloneChildren.any((FileEntry e) => e.name == '仅存在于旧克隆中的目录'),
        isFalse,
        reason: 'overwrite replaces the whole folder, it must not merge old content',
      );
      expect(newCloneChildren.length, oldCloneChildren.length - 1);
      // Source folder and its children were untouched.
      expect((await f.entriesIn(folder.id)).isNotEmpty, isTrue);
    });

    test('rejects same-parent, self/descendant, missing target/source before mutating (invalid_argument/not_found)', () async {
      final _Fixture f = _Fixture();
      final List<FileEntry> rootBefore = await f.root();
      final FileEntry folder = await f.rootEntry('我的资源');
      final FileEntry work = await f.rootEntry('工作文档');

      Future<void> expectInvalid(
        Future<void> Function() call,
        String expectedSubstring,
      ) async {
        try {
          await call();
          fail('expected invalid_argument');
        } on CoreException catch (error) {
          expect(error.code, 'invalid_argument');
          expect(error.message, contains(expectedSubstring));
          expect(error.retryable, isFalse);
        }
      }

      await expectInvalid(
        () => f.repo.copyFiles(
          <String>[folder.id],
          destPath: '/',
          policy: CloudFileConflictPolicy.keepBoth,
        ),
        '原文件夹',
      );
      await expectInvalid(
        () => f.repo.moveFiles(
          <String>[folder.id],
          destPath: '/',
          policy: CloudFileConflictPolicy.overwrite,
        ),
        '原文件夹',
      );
      await expectInvalid(
        () => f.repo.copyFiles(
          <String>[folder.id],
          destPath: '/我的资源',
          policy: CloudFileConflictPolicy.keepBoth,
        ),
        '自身或其子文件夹',
      );
      await expectInvalid(
        () => f.repo.copyFiles(
          <String>[folder.id],
          destPath: '/我的资源/设计稿',
          policy: CloudFileConflictPolicy.keepBoth,
        ),
        '自身或其子文件夹',
      );
      await expectInvalid(
        () => f.repo.moveFiles(
          <String>[folder.id],
          destPath: '/我的资源',
          policy: CloudFileConflictPolicy.overwrite,
        ),
        '自身或其子文件夹',
      );
      await expectInvalid(
        () => f.repo.moveFiles(
          <String>[folder.id],
          destPath: '/我的资源/设计稿',
          policy: CloudFileConflictPolicy.overwrite,
        ),
        '自身或其子文件夹',
      );
      // Mixed batch: any same-parent source rejects the entire call.
      final FileEntry rootFile = await f.rootEntry('项目计划书.pdf');
      await expectInvalid(
        () => f.repo.copyFiles(
          <String>[rootFile.id, folder.id],
          destPath: '/',
          policy: CloudFileConflictPolicy.overwrite,
        ),
        '原文件夹',
      );
      // Missing target/source.
      for (final Future<void> Function() call in <Future<void> Function()>[
        () => f.repo.copyFiles(
          <String>[folder.id],
          destPath: '/不存在目录',
          policy: CloudFileConflictPolicy.keepBoth,
        ),
        () => f.repo.copyFiles(
          <String>['ghost-id'],
          destPath: '/工作文档',
          policy: CloudFileConflictPolicy.keepBoth,
        ),
      ]) {
        try {
          await call();
          fail('expected not_found');
        } on CoreException catch (error) {
          expect(error.code, 'not_found');
          expect(error.message, isNotEmpty);
        }
      }
      final List<FileEntry> rootAfter = await f.root();
      expect(
        rootAfter.map((FileEntry e) => e.id).toSet(),
        rootBefore.map((FileEntry e) => e.id).toSet(),
      );
      expect((await f.entriesIn(work.id)).map((e) => e.id).toSet(),
          (await f.entriesIn(work.id)).map((e) => e.id).toSet());
    });
  });

  group('FakeBackend move', () {
    test('moves a file preserving id/parent/name/path; source disappears from old parent and result refs from→to', () async {
      final _Fixture f = _Fixture();
      final FileEntry work = await f.rootEntry('工作文档');
      final FileEntry target = await f.rootEntry('我的资源');
      final FileEntry source = (await f.entriesIn(work.id)).firstWhere(
        (FileEntry e) => !e.isFolder,
      );
      final CloudFileOperationResult result = await f.repo.moveFiles(
        <String>[source.id],
        destPath: '/我的资源',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      expect(result.total, 1);
      expect(result.succeeded, 1);
      expect(result.failedItems, isEmpty);
      expect(result.items.single.from, source.path);
      expect(result.items.single.to, '/我的资源/${source.name}');
      expect(
        (await f.entriesIn(work.id)).any((FileEntry e) => e.id == source.id),
        isFalse,
      );
      final FileEntry moved = (await f.entriesIn(target.id)).firstWhere(
        (FileEntry e) => e.id == source.id,
      );
      expect(moved.name, source.name);
      expect(moved.kind, source.kind);
      expect(moved.size, source.size);
      expect(moved.parentId, target.id);
      expect(moved.path, '/我的资源/${source.name}');
      expect(moved.location, '/我的资源');
      expect(f.backend.fileOperationCalls.single.kind, CloudFileOperationKind.move);
    });

    test('moves a folder preserving all subtree ids and updating their paths', () async {
      final _Fixture f = _Fixture();
      final FileEntry source = await f.rootEntry('我的资源');
      final List<FileEntry> childrenBefore = await f.entriesIn(source.id);
      final FileEntry nestedFolder = childrenBefore.firstWhere((e) => e.name == '设计稿');
      final List<FileEntry> nestedBefore = await f.entriesIn(nestedFolder.id);
      final CloudFileOperationResult result = await f.repo.moveFiles(
        <String>[source.id],
        destPath: '/工作文档',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      expect(result.items.single.from, '/我的资源');
      expect(result.items.single.to, '/工作文档/我的资源');
      final List<FileEntry> rootEntries = await f.root();
      expect(rootEntries.any((FileEntry e) => e.id == source.id), isFalse);
      final FileEntry moved = (await f.entriesIn('folder-work')).firstWhere(
        (FileEntry e) => e.id == source.id,
      );
      expect(moved.name, '我的资源');
      expect(moved.parentId, 'folder-work');
      expect(moved.path, '/工作文档/我的资源');
      final List<FileEntry> movedChildren = await f.entriesIn(source.id);
      expect(
        movedChildren.map((FileEntry e) => e.id).toSet(),
        childrenBefore.map((FileEntry e) => e.id).toSet(),
      );
      for (final FileEntry child in movedChildren) {
        expect(child.path, '/工作文档/我的资源/${child.name}');
        expect(child.parentId, source.id);
      }
      final List<FileEntry> movedNested = await f.entriesIn(nestedFolder.id);
      expect(
        movedNested.map((FileEntry e) => e.id).toSet(),
        nestedBefore.map((FileEntry e) => e.id).toSet(),
      );
      expect(
        movedNested.every((FileEntry e) => e.path.startsWith('/工作文档/我的资源/设计稿/')),
        isTrue,
      );
    });

    test('move keepBoth on name conflict renames the moved source folder and preserves its subtree', () async {
      final _Fixture f = _Fixture();
      final FileEntry source = await f.rootEntry('我的资源');
      final FileEntry work = await f.rootEntry('工作文档');
      // Copy once so target already has a folder named 我的资源.
      await f.repo.copyFiles(
        <String>[source.id],
        destPath: '/工作文档',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      final List<FileEntry> childrenBefore = await f.entriesIn(source.id);
      final CloudFileOperationResult moved = await f.repo.moveFiles(
        <String>[source.id],
        destPath: '/工作文档',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      expect(moved.items.single.from, '/我的资源');
      expect(moved.items.single.to, '/工作文档/我的资源(1)');
      final FileEntry movedFolder = (await f.entriesIn(work.id)).firstWhere(
        (FileEntry e) => e.id == source.id,
      );
      expect(movedFolder.name, '我的资源(1)');
      expect(movedFolder.parentId, work.id);
      expect(movedFolder.path, '/工作文档/我的资源(1)');
      final List<FileEntry> movedChildren = await f.entriesIn(source.id);
      expect(
        movedChildren.map((FileEntry e) => e.id).toSet(),
        childrenBefore.map((FileEntry e) => e.id).toSet(),
      );
      expect(
        (await f.entriesIn(work.id)).where((e) => e.name == '我的资源'),
        hasLength(1),
        reason: 'existing target clone remains untouched when keeping both',
      );
    });

    test('move overwrite replaces an existing same-name folder wholly (not merged) and preserves source subtree ids', () async {
      final _Fixture f = _Fixture();
      final FileEntry source = await f.rootEntry('我的资源');
      final FileEntry work = await f.rootEntry('工作文档');
      await f.repo.copyFiles(
        <String>[source.id],
        destPath: '/工作文档',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      final FileEntry oldClone = (await f.entriesIn(work.id)).firstWhere(
        (e) => e.name == '我的资源',
      );
      await f.repo.createFolder(oldClone.id, '旧目录内容');
      final CloudFileOperationResult result = await f.repo.moveFiles(
        <String>[source.id],
        destPath: '/工作文档',
        policy: CloudFileConflictPolicy.overwrite,
      );
      expect(result.succeeded, 1);
      expect(result.failedItems, isEmpty);
      final List<FileEntry> workEntries = await f.entriesIn(work.id);
      expect(workEntries.where((e) => e.name == '我的资源'), hasLength(1));
      final FileEntry moved = workEntries.firstWhere((e) => e.id == source.id);
      expect(moved.parentId, work.id);
      expect(moved.path, '/工作文档/我的资源');
      final List<FileEntry> movedChildren = await f.entriesIn(source.id);
      expect(
        movedChildren.any((FileEntry e) => e.name == '旧目录内容'),
        isFalse,
        reason: 'the overwritten destination folder must be replaced, not merged',
      );
      expect((await f.root()).any((FileEntry e) => e.id == source.id), isFalse);
      expect(
        (await f.entriesIn(source.id)).every((FileEntry e) => e.parentId == source.id),
        isTrue,
      );
    });
  });

  group('FakeBackend hooks and no-op boundaries', () {
    test('empty ids returns empty result; scripted error throws with no mutation; gate holds without timers', () async {
      final _Fixture f = _Fixture();
      final List<FileEntry> before = await f.root();
      final CloudFileOperationResult empty = await f.repo.copyFiles(
        const <String>[],
        destPath: '/工作文档',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      expect(empty.total, 0);
      expect(empty.succeeded, 0);
      expect(empty.failedItems, isEmpty);
      expect(empty.policy, CloudFileConflictPolicy.keepBoth);

      final CoreException scripted = const CoreException(
        code: 'core_busy',
        message: '网盘正在处理其他任务，请稍后重试',
        retryable: true,
      );
      f.backend.fileOperationError = scripted;
      await expectLater(
        f.repo.moveFiles(
          <String>['file-plan'],
          destPath: '/工作文档',
          policy: CloudFileConflictPolicy.overwrite,
        ),
        throwsA(same(scripted)),
      );
      expect(
        (await f.root()).map((e) => e.id).toSet(),
        before.map((e) => e.id).toSet(),
      );

      f.backend.fileOperationError = null;
      final Completer<void> gate = Completer<void>();
      f.backend.fileOperationGate = gate;
      bool done = false;
      final Future<CloudFileOperationResult> pending = f.repo
          .copyFiles(
            <String>['file-plan'],
            destPath: '/工作文档',
            policy: CloudFileConflictPolicy.keepBoth,
          )
          .then((CloudFileOperationResult value) {
            done = true;
            return value;
          });
      await Future<void>.delayed(Duration.zero);
      expect(done, isFalse);
      expect(f.backend.fileOperationCalls.last.kind, CloudFileOperationKind.copy);
      gate.complete();
      final CloudFileOperationResult result = await pending;
      expect(result.succeeded, 1);
      expect(done, isTrue);
      expect(
        (await f.entriesIn('folder-work')).any((e) => e.name == '项目计划书.pdf'),
        isTrue,
      );
    });
  });
}
