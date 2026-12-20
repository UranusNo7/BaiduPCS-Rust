import 'package:baidupcs_app/data/fake_backend.dart';
import 'package:baidupcs_app/data/fake_repositories.dart';
import 'package:baidupcs_app/data/fake_transfer_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/repositories.dart';
import 'package:flutter_test/flutter_test.dart';

SharePreviewItem _file(int id, String name, {String? path}) {
  return SharePreviewItem(
    fsId: id,
    isDir: false,
    path: path ?? '/共享/$name',
    size: 1024,
    name: name,
  );
}

SharePreviewItem _folder(int id, String name, {String? path}) {
  return SharePreviewItem(
    fsId: id,
    isDir: true,
    path: path ?? '/$name',
    size: 0,
    name: name,
  );
}

void main() {
  group('FileEntry.fsId data plumbing', () {
    test('FakeBackend seeds stable nonzero folder/file fsIds matching listings', () async {
      final FakeBackend backend = FakeBackend(latency: Duration.zero);
      final DirectoryListing root = await backend.listDirectory(
        FilesRepository.rootFolderId,
      );
      expect(root.fsId, 0);
      final FileEntry work = root.entries.firstWhere(
        (FileEntry entry) => entry.id == 'folder-work',
      );
      expect(work.isFolder, isTrue);
      expect(work.fsId, greaterThan(0));

      final DirectoryListing workListing = await backend.listDirectory(work.id);
      expect(workListing.fsId, work.fsId);
      expect(workListing.entries, isNotEmpty);
      for (final FileEntry entry in workListing.entries) {
        expect(entry.fsId, greaterThan(0), reason: entry.id);
      }

      final DirectoryListing rootFile = root;
      for (final FileEntry entry in rootFile.entries) {
        expect(entry.fsId, greaterThan(0), reason: entry.id);
      }

      // Extra test folders receive stable generated ids too.
      final FakeBackend withExtra = FakeBackend(
        latency: Duration.zero,
        extraEntries: <FileEntry>[
          FileEntry(
            id: 'folder-extra-target',
            name: '额外目标',
            kind: FileKind.folder,
            size: 0,
            modifiedAt: DateTime.fromMillisecondsSinceEpoch(0),
            parentId: 'root',
            path: '/额外目标',
            location: '/',
          ),
        ],
      );
      final DirectoryListing extraRoot = await withExtra.listDirectory(
        FilesRepository.rootFolderId,
      );
      final FileEntry extra = extraRoot.entries.firstWhere(
        (FileEntry entry) => entry.id == 'folder-extra-target',
      );
      expect(extra.fsId, greaterThan(0));
      expect((await withExtra.listDirectory(extra.id)).fsId, extra.fsId);
    });

    test('FakeFilesRepository pages preserve folder fsId and expose root 0', () async {
      final FakeFilesRepository repo = FakeFilesRepository(
        FakeBackend(latency: Duration.zero),
      );
      final DirectoryListing root = await repo.listDirectoryPage(
        FilesRepository.rootFolderId,
        page: 1,
        pageSize: 50,
      );
      expect(root.fsId, 0);
      final FileEntry work = root.entries.firstWhere(
        (FileEntry entry) => entry.id == 'folder-work',
      );
      final DirectoryListing child = await repo.listDirectoryPage(
        work.id,
        page: 1,
        pageSize: 50,
      );
      expect(child.fsId, work.fsId);
    });
  });

  group('FakeTransferRepository enhanced recording', () {
    test('previewShareDir supports per-dir contents/errors and records every argument', () async {
      final FakeTransferRepository repo = FakeTransferRepository(
        latency: Duration.zero,
      );
      final SharePreview personalDir = SharePreview(
        files: <SharePreviewItem>[_file(601, '子文件.txt')],
      );
      repo.previewDirResultsByDir['/sharelink100-share1/目录A'] = personalDir;
      repo.previewDirErrorsByDir['/sharelink100-share1/坏目录'] =
          const CoreException(
            code: 'NOT_FOUND',
            message: '子目录不存在',
            retryable: false,
          );

      final SharePreview first = await repo.previewShareDir(
        shortKey: '1short',
        shareid: 'share1',
        uk: '100',
        bdstoken: 'bd',
        dir: '/sharelink100-share1/目录A',
        page: 1,
        num: 100,
        kind: 'personal',
        token: 'tok',
      );
      expect(first.files.single.fsId, 601);
      expect(repo.previewDirRequests, hasLength(1));
      final FakePreviewDirCall call = repo.previewDirRequests.single;
      expect(call.shortKey, '1short');
      expect(call.shareid, 'share1');
      expect(call.uk, '100');
      expect(call.bdstoken, 'bd');
      expect(call.dir, '/sharelink100-share1/目录A');
      expect(call.page, 1);
      expect(call.num, 100);
      expect(call.kind, 'personal');
      expect(call.token, 'tok');
      // Legacy compatibility fields stay populated.
      expect(repo.previewDirCalls, 1);
      expect(repo.previewDirHistory.single.password, 'tok');

      await expectLater(
        repo.previewShareDir(
          shortKey: '1short',
          shareid: 'share1',
          uk: '100',
          bdstoken: 'bd',
          dir: '/sharelink100-share1/坏目录',
          kind: 'personal',
          token: 'tok',
        ),
        throwsA(
          isA<CoreException>().having(
            (CoreException e) => e.message,
            'message',
            '子目录不存在',
          ),
        ),
      );
      expect(repo.previewDirRequests, hasLength(2));
      expect(repo.previewDirCalls, 2);
      // A different dir still works after a per-dir failure.
      final SharePreview second = await repo.previewShareDir(
        shortKey: '1short',
        shareid: 'share1',
        uk: '100',
        bdstoken: 'bd',
        dir: '/企业根/企业子目录',
        kind: 'apaas',
        token: 'spwd',
      );
      expect(second.files.single.fsId, 703);
      expect(repo.previewDirRequests.last.kind, 'apaas');
      expect(repo.previewDirRequests.last.dir, '/企业根/企业子目录');
    });

    test('createTransfer records auto-download fields and maps cross-directory selected files', () async {
      final FakeTransferRepository repo = FakeTransferRepository(
        latency: Duration.zero,
      );
      repo.previewResult = SharePreview(
        files: <SharePreviewItem>[
          _file(501, '根文件.txt'),
          _folder(502, '目录A'),
        ],
        shareInfo: const ShareInfo(
          shortKey: '1short',
          shareid: 'share1',
          uk: '100',
          bdstoken: 'bd',
          kind: 'personal',
          token: 'tok',
        ),
      );
      await repo.previewShareFiles(
        shareUrl: 'https://pan.baidu.com/s/1short',
        num: 100,
      );
      final String childDir = '/sharelink100-share1/目录A';
      repo.previewDirResultsByDir[childDir] = SharePreview(
        files: <SharePreviewItem>[_file(601, '子文件.txt')],
      );
      await repo.previewShareDir(
        shortKey: '1short',
        shareid: 'share1',
        uk: '100',
        bdstoken: 'bd',
        dir: childDir,
        kind: 'personal',
        token: 'tok',
      );

      final CreatedTransfer created = await repo.createTransfer(
        shareUrl: 'https://pan.baidu.com/s/1short',
        password: null,
        savePath: '/目标',
        saveFsId: 1001,
        autoDownload: true,
        localDownloadPath: r'D:\Downloads\接收',
        isShareDirectDownload: false,
        selectedFsIds: const <int>[501, 601],
      );
      expect(created.taskId, isNotNull);
      final FakeCreateTransferCall call = repo.createHistory.single;
      expect(call.autoDownload, isTrue);
      expect(call.localDownloadPath, r'D:\Downloads\接收');
      expect(call.selectedFsIds, <int>[501, 601]);
      final TransferJob job = repo.jobs.first;
      expect(job.autoDownload, isTrue);
      expect(job.localDownloadPath, r'D:\Downloads\接收');
      expect(job.savePath, '/目标');
      expect(job.saveFsId, 1001);
      expect(job.files.map((SharePreviewItem f) => f.fsId), <int>[501, 601]);
      expect(job.files.map((SharePreviewItem f) => f.displayName), <String>[
        '根文件.txt',
        '子文件.txt',
      ]);
      expect(job.totalCount, 2);
      expect(job.fileName, '根文件.txt');
    });
  });
}
