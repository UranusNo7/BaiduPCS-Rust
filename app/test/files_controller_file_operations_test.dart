import 'dart:async';

import 'package:baidupcs_app/data/fake_backend.dart';
import 'package:baidupcs_app/data/fake_repositories.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/data/repositories.dart';
import 'package:baidupcs_app/features/files/files_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

class _TestHarness {
  _TestHarness({required this.container, required this.backend});

  final ProviderContainer container;
  final FakeBackend backend;

  FilesController get controller =>
      container.read(filesControllerProvider.notifier);
  FilesState get state => container.read(filesControllerProvider);

  Future<FilesState> waitReady() async {
    for (int i = 0; i < 50; i++) {
      final FilesState current = state;
      if (current.status == FilesLoadStatus.ready) return current;
      await Future<void>.delayed(Duration.zero);
    }
    return state;
  }
}

Future<_TestHarness> _open({FilesRepository? repository}) async {
  final FakeBackend backend = FakeBackend(latency: Duration.zero);
  final FilesRepository repo = repository ?? FakeFilesRepository(backend);
  final ProviderContainer container = ProviderContainer(
    overrides: <Override>[filesRepositoryProvider.overrideWithValue(repo)],
  );
  addTearDown(container.dispose);
  container.listen(filesControllerProvider, (_, _) {});
  final _TestHarness harness = _TestHarness(
    container: container,
    backend: backend,
  );
  await harness.waitReady();
  return harness;
}

class _LegacyOnlyFilesRepository implements FilesRepository {
  _LegacyOnlyFilesRepository(this._inner);

  final FakeFilesRepository _inner;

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

void main() {
  group('FilesController copyEntries/moveEntries', () {
    test('copy success refreshes current view and clears selection; copied item appears at target, source remains', () async {
      final _TestHarness h = await _open();
      expect(h.controller.supportsCloudFileOperations, isTrue);
      h.controller.selectOnly('file-plan');
      final FilesState before = h.state;
      final CloudFileOperationResult result = await h.controller.copyEntries(
        <String>['file-plan'],
        destPath: '/我的资源',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      expect(result.succeeded, 1);
      expect(result.failedItems, isEmpty);
      await h.waitReady();
      final FilesState after = h.state;
      expect(after.status, FilesLoadStatus.ready);
      expect(after.selectedIds, isEmpty);
      expect(after.entries.length, before.entries.length);
      final FileEntry source = after.entries.firstWhere((e) => e.id == 'file-plan');
      expect(source.path, '/项目计划书.pdf');
      expect(after.entries.any((e) => e.name == '项目计划书.pdf'), isTrue);
      final List<FileEntry> targetEntries =
          (await FakeFilesRepository(h.backend).listDirectory('folder-resources')).entries;
      expect(
        targetEntries.where((FileEntry e) => e.name == '项目计划书.pdf'),
        hasLength(1),
      );
      expect(h.backend.fileOperationCalls.single.kind, CloudFileOperationKind.copy);
      expect(h.backend.fileOperationCalls.single.policy, CloudFileConflictPolicy.keepBoth);
    });

    test('move success refreshes current folder, clears selection, and removed source is no longer listed', () async {
      final _TestHarness h = await _open();
      h.controller.toggleSelection('file-plan');
      expect(h.state.selectedIds, <String>{'file-plan'});
      final CloudFileOperationResult result = await h.controller.moveEntries(
        <String>['file-plan'],
        destPath: '/我的资源',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      expect(result.succeeded, 1);
      await h.waitReady();
      expect(h.state.status, FilesLoadStatus.ready);
      expect(h.state.selectedIds, isEmpty);
      expect(h.state.entries.any((e) => e.id == 'file-plan'), isFalse);
      final List<FileEntry> targetEntries =
          (await FakeFilesRepository(h.backend).listDirectory('folder-resources')).entries;
      expect(
        targetEntries.where((FileEntry e) => e.id == 'file-plan'),
        hasLength(1),
      );
      expect(h.backend.fileOperationCalls.single.kind, CloudFileOperationKind.move);
    });

    test('skipExisting all-conflict does not refresh or clear selection; destination/source unchanged', () async {
      final _TestHarness h = await _open();
      final FakeFilesRepository repo = FakeFilesRepository(h.backend);
      await repo.copyFiles(
        <String>['file-plan'],
        destPath: '/工作文档',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      h.controller.clearSelection();
      h.controller.selectOnly('file-plan');
      final FilesState before = h.state;
      final int listCallsBefore = h.backend.listDirectoryPageHistory.length;
      final CloudFileOperationResult result = await h.controller.copyEntries(
        <String>['file-plan'],
        destPath: '/工作文档',
        policy: CloudFileConflictPolicy.skipExisting,
      );
      expect(result.succeeded, 0);
      expect(result.failedItems.single.errorCode, -8);
      expect(result.failedItems.single.isConflict, isTrue);
      // Allow any accidental refresh microtask to run.
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(h.state.status, FilesLoadStatus.ready);
      expect(identical(h.state.entries, before.entries), isTrue);
      expect(h.state.selectedIds, <String>{'file-plan'});
      expect(h.backend.listDirectoryPageHistory.length, listCallsBefore);
      expect(h.state.entries.any((e) => e.id == 'file-plan'), isTrue);
    });

    test('partial skip copy refreshes but retains only failed source selection; successful item copied', () async {
      final _TestHarness h = await _open();
      final FakeFilesRepository repo = FakeFilesRepository(h.backend);
      await repo.copyFiles(
        <String>['file-plan'],
        destPath: '/工作文档',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      h.controller.toggleSelection('file-plan');
      h.controller.toggleSelection('file-annual');
      final CloudFileOperationResult result = await h.controller.copyEntries(
        <String>['file-plan', 'file-annual'],
        destPath: '/工作文档',
        policy: CloudFileConflictPolicy.skipExisting,
      );
      expect(result.succeeded, 1);
      expect(result.failedItems, hasLength(1));
      expect(result.failedItems.single.from, '/项目计划书.pdf');
      await h.waitReady();
      expect(h.state.status, FilesLoadStatus.ready);
      expect(h.state.selectedIds, <String>{'file-plan'});
      expect(h.state.selectedEntries.single.id, 'file-plan');
      expect(h.state.entries.any((e) => e.id == 'file-annual'), isTrue);
      final List<FileEntry> workEntries =
          (await repo.listDirectory('folder-work')).entries;
      expect(
        workEntries.where((FileEntry e) => e.name == '年度总结与规划.pptx'),
        hasLength(1),
      );
    });

    test('partial skip move refreshes current folder and keeps the conflicted source selected', () async {
      final _TestHarness h = await _open();
      final FakeFilesRepository repo = FakeFilesRepository(h.backend);
      await repo.copyFiles(
        <String>['file-plan'],
        destPath: '/工作文档',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      h.controller.toggleSelection('file-plan');
      h.controller.toggleSelection('file-annual');
      final CloudFileOperationResult result = await h.controller.moveEntries(
        <String>['file-plan', 'file-annual'],
        destPath: '/工作文档',
        policy: CloudFileConflictPolicy.skipExisting,
      );
      expect(result.succeeded, 1);
      expect(result.failedItems.single.from, '/项目计划书.pdf');
      await h.waitReady();
      expect(h.state.status, FilesLoadStatus.ready);
      expect(h.state.entries.any((e) => e.id == 'file-annual'), isFalse);
      expect(h.state.entries.any((e) => e.id == 'file-plan'), isTrue);
      expect(h.state.selectedIds, <String>{'file-plan'});
      expect(h.state.selectedEntries.single.path, '/项目计划书.pdf');
    });

    test('CoreException during copy/move propagates, preserves selection and does not refresh; no success result invented', () async {
      final _TestHarness h = await _open();
      h.backend.fileOperationError = const CoreException(
        code: 'forbidden',
        message: '无权限复制该目录',
        retryable: false,
      );
      h.controller.selectOnly('file-plan');
      final FilesState before = h.state;
      final int listCallsBefore = h.backend.listDirectoryPageHistory.length;
      for (final Future<CloudFileOperationResult> Function() call
          in <Future<CloudFileOperationResult> Function()>[
            () => h.controller.copyEntries(
              <String>['file-plan'],
              destPath: '/我的资源',
              policy: CloudFileConflictPolicy.keepBoth,
            ),
            () => h.controller.moveEntries(
              <String>['file-plan'],
              destPath: '/我的资源',
              policy: CloudFileConflictPolicy.keepBoth,
            ),
          ]) {
        try {
          await call();
          fail('expected CoreException');
        } on CoreException catch (error) {
          expect(error.code, 'forbidden');
          expect(error.message, '无权限复制该目录');
        }
      }
      await Future<void>.delayed(Duration.zero);
      expect(h.state.status, FilesLoadStatus.ready);
      expect(identical(h.state.entries, before.entries), isTrue);
      expect(h.state.selectedIds, <String>{'file-plan'});
      expect(h.backend.listDirectoryPageHistory.length, listCallsBefore);
      // No mutation happened in fake backend either.
      expect(h.state.entries.any((e) => e.id == 'file-plan'), isTrue);
    });

    test('controller busy guard rejects concurrent copy/move while one request is gated; first completes and refresh once', () async {
      final _TestHarness h = await _open();
      final Completer<void> gate = Completer<void>();
      h.backend.fileOperationGate = gate;
      h.controller.selectOnly('file-plan');
      final Future<CloudFileOperationResult> first = h.controller.copyEntries(
        <String>['file-plan'],
        destPath: '/我的资源',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      await Future<void>.delayed(Duration.zero);
      expect(h.backend.fileOperationCalls, hasLength(1));
      await expectLater(
        h.controller.moveEntries(
          <String>['file-annual'],
          destPath: '/我的资源',
          policy: CloudFileConflictPolicy.keepBoth,
        ),
        throwsA(
          isA<CoreException>()
              .having((CoreException e) => e.code, 'code', 'operation_busy')
              .having((CoreException e) => e.message, 'message', contains('正在处理')),
        ),
      );
      // Rejected second call never reached backend.
      expect(h.backend.fileOperationCalls, hasLength(1));
      gate.complete();
      final CloudFileOperationResult result = await first;
      expect(result.succeeded, 1);
      await h.waitReady();
      expect(h.state.status, FilesLoadStatus.ready);
      expect(h.state.selectedIds, isEmpty);
      expect(h.backend.fileOperationCalls, hasLength(1));
      // Guard released after completion.
      expect(h.controller.cloudOperationBusy, isFalse);
    });

    test('repository without CloudFileOperationsRepository capability is detected and rejected locally', () async {
      final _TestHarness h = await _open(
        repository: _LegacyOnlyFilesRepository(
          FakeFilesRepository(FakeBackend(latency: Duration.zero)),
        ),
      );
      expect(h.controller.supportsCloudFileOperations, isFalse);
      h.controller.selectOnly('file-plan');
      await expectLater(
        h.controller.copyEntries(
          <String>['file-plan'],
          destPath: '/我的资源',
          policy: CloudFileConflictPolicy.keepBoth,
        ),
        throwsA(
          isA<CoreException>().having(
            (CoreException e) => e.code,
            'code',
            'unsupported_operation',
          ),
        ),
      );
      expect(h.state.selectedIds, <String>{'file-plan'});
      expect(h.backend.fileOperationCalls, isEmpty);
    });
  });
}
