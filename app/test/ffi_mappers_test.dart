import 'package:baidupcs_app/data/ffi/ffi_errors.dart';
import 'package:baidupcs_app/data/ffi/ffi_mappers.dart';
import 'package:baidupcs_app/data/file_kind_inference.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/remote_paths.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/ffi_fixtures.dart';

void main() {
  group('inferFileKind', () {
    test('maps known extensions case-insensitively', () {
      expect(inferFileKind('报告.PDF'), FileKind.pdf);
      expect(inferFileKind('notes.md'), FileKind.document);
      expect(inferFileKind('deck.pptx'), FileKind.presentation);
      expect(inferFileKind('预算表.xlsx'), FileKind.spreadsheet);
      expect(inferFileKind('照片.JPEG'), FileKind.image);
      expect(inferFileKind('movie.mkv'), FileKind.video);
      expect(inferFileKind('录音.m4a'), FileKind.audio);
      expect(inferFileKind('backup.tar.gz'), FileKind.archive);
      expect(inferFileKind('design.fig'), FileKind.other);
      expect(inferFileKind('README'), FileKind.other);
      expect(inferFileKind('.gitignore'), FileKind.other);
      expect(inferFileKind('trailing.'), FileKind.other);
    });
  });

  group('remote path helpers', () {
    test('normalizes separators, duplicate and trailing slashes', () {
      expect(normalizeRemotePath(''), '/');
      expect(normalizeRemotePath('/'), '/');
      expect(normalizeRemotePath('///'), '/');
      expect(normalizeRemotePath('/工作文档/'), '/工作文档');
      expect(normalizeRemotePath('//工作文档//2026//'), '/工作文档/2026');
      expect(normalizeRemotePath(r'\工作文档\2026'), '/工作文档/2026');
    });

    test('parent and child path helpers never produce double slashes', () {
      expect(remoteParentPath('/'), '/');
      expect(remoteParentPath('/工作文档'), '/');
      expect(remoteParentPath('/工作文档/2026'), '/工作文档');
      expect(remoteChildPath('/', '新建'), '/新建');
      expect(remoteChildPath('/工作文档/', '2026'), '/工作文档/2026');
      expect(remoteChildPath('//工作文档//', '2026'), '/工作文档/2026');
    });
  });

  group('bigIntToSafeInt', () {
    test('keeps in-range values and clamps negatives / oversized values', () {
      expect(bigIntToSafeInt(null), 0);
      expect(bigIntToSafeInt(BigInt.from(-5)), 0);
      expect(bigIntToSafeInt(BigInt.from(1024)), 1024);
      expect(
        bigIntToSafeInt(BigInt.parse('99999999999999999999999999')),
        0x7fffffffffffffff,
      );
    });
  });

  group('mapFileItemToEntry', () {
    test('maps ids, timestamps, parent, location and inferred kinds', () {
      final rust.FileItemDto folder = ffiFileItem(
        fsId: 200,
        path: '/工作文档',
        isDir: true,
        serverMtime: 1765724400,
      );
      final FileEntry entry = mapFileItemToEntry(
        folder,
        parentId: 'root',
        location: '/',
      );
      expect(entry.id, '200');
      expect(entry.name, '工作文档');
      expect(entry.kind, FileKind.folder);
      expect(entry.isFolder, isTrue);
      expect(entry.parentId, 'root');
      expect(entry.location, '/');
      expect(entry.path, '/工作文档');
      expect(entry.size, 1024);
      expect(
        entry.modifiedAt,
        DateTime.fromMillisecondsSinceEpoch(1765724400 * 1000),
      );
    });

    test(
      'prefers originalName for encrypted entries and keeps large fsIds',
      () {
        final rust.FileItemDto encrypted = ffiFileItem(
          fsId: 9007199254740993,
          path: '/私密/加密文件.bin',
          name: '加密文件.bin',
          originalName: '机密合同.pdf',
          size: 4096,
          serverMtime: 1700000000,
          isEncrypted: true,
        );
        final FileEntry entry = mapFileItemToEntry(
          encrypted,
          parentId: '/私密',
          location: '/私密',
        );
        expect(entry.id, '9007199254740993');
        expect(entry.name, '机密合同.pdf');
        expect(
          entry.kind,
          FileKind.pdf,
        ); // inferred from the decrypted display name
        expect(entry.path, '/私密/加密文件.bin');
        expect(entry.size, 4096);
      },
    );

    test('falls back to name when originalName is null or empty', () {
      final FileEntry nullName = mapFileItemToEntry(
        ffiFileItem(path: '/a/photo.png', originalName: null),
        parentId: '/a',
        location: '/a',
      );
      final FileEntry emptyName = mapFileItemToEntry(
        ffiFileItem(path: '/a/photo.png', name: 'photo.png', originalName: ''),
        parentId: '/a',
        location: '/a',
      );
      expect(nullName.name, 'photo.png');
      expect(nullName.kind, FileKind.image);
      expect(emptyName.name, 'photo.png');
      expect(emptyName.kind, FileKind.image);
    });
  });

  group('download mapping', () {
    test('maps every Core status', () {
      expect(downloadStatusToTransferStatus('pending'), TransferStatus.queued);
      expect(
        downloadStatusToTransferStatus('downloading'),
        TransferStatus.running,
      );
      expect(
        downloadStatusToTransferStatus('decrypting'),
        TransferStatus.running,
      );
      expect(downloadStatusToTransferStatus('paused'), TransferStatus.paused);
      expect(
        downloadStatusToTransferStatus('completed'),
        TransferStatus.completed,
      );
      expect(downloadStatusToTransferStatus('failed'), TransferStatus.failed);
      expect(
        downloadStatusToTransferStatus(' DOWNLOADING '),
        TransferStatus.running,
      );
      expect(
        downloadStatusToTransferStatus('some_future_status'),
        TransferStatus.queued,
      );
    });

    test('maps DTO fields to TransferTask', () {
      final TransferTask task = mapDownloadTask(
        ffiDownloadTask(
          id: 'dl-9',
          fileName: '报告.pdf',
          localPath: r'D:\Downloads\报告.pdf',
          totalSize: 2048,
          downloadedSize: 1024,
          speed: 512,
          status: 'failed',
          error: '链接已过期',
        ),
      );
      expect(task.id, 'dl-9');
      expect(task.name, '报告.pdf');
      expect(task.kind, TransferKind.download);
      expect(task.status, TransferStatus.failed);
      expect(task.bytesDone, 1024);
      expect(task.bytesTotal, 2048);
      expect(task.speedBytesPerSecond, 512.0);
      expect(task.location, r'D:\Downloads\报告.pdf');
      expect(task.errorMessage, '链接已过期');
      expect(task.progress, closeTo(0.5, 1e-9));
    });

    test('clamps oversized BigInt counters and speeds', () {
      const String huge = '99999999999999999999999999';
      final rust.DownloadTaskDto dto = rust.DownloadTaskDto(
        id: 'huge',
        fileName: 'huge.bin',
        ownerUid: BigInt.one,
        remotePath: '/huge.bin',
        localPath: '/tmp/huge.bin',
        totalSize: BigInt.parse(huge),
        downloadedSize: BigInt.parse(huge),
        status: 'downloading',
        speed: BigInt.parse(huge),
        createdAt: 0,
      );
      final TransferTask task = mapDownloadTask(dto);
      expect(task.bytesDone, 0x7fffffffffffffff);
      expect(task.bytesTotal, 0x7fffffffffffffff);
      expect(task.speedBytesPerSecond, 0x7fffffffffffffff.toDouble());
      expect(task.progress, closeTo(1, 1e-9));
    });
  });

  group('localBaseName & upload mapping', () {
    test('extracts names from Windows / POSIX paths and edge cases', () {
      expect(localBaseName(r'C:\Users\demo\报告.pdf'), '报告.pdf');
      expect(localBaseName(r'D:\资料\项目\'), '项目');
      expect(localBaseName('/home/me/photo.png'), 'photo.png');
      expect(
        localBaseName(r'C:\dir\name with spaces.docx'),
        'name with spaces.docx',
      );
      expect(localBaseName(r'C:/mixed\path\file.txt'), 'file.txt');
      expect(localBaseName(r'\\server\share\'), 'share');
      expect(localBaseName(r'C:\'), 'C');
      expect(localBaseName('/'), '');
      expect(localBaseName(''), '');
      expect(localBaseName('   '), '');
    });

    test('uploadStatusToTransferStatus maps every Core status', () {
      expect(uploadStatusToTransferStatus('pending'), TransferStatus.queued);
      expect(
        uploadStatusToTransferStatus('checking_rapid'),
        TransferStatus.running,
      );
      expect(
        uploadStatusToTransferStatus('encrypting'),
        TransferStatus.running,
      );
      expect(uploadStatusToTransferStatus('uploading'), TransferStatus.running);
      expect(uploadStatusToTransferStatus('paused'), TransferStatus.paused);
      expect(
        uploadStatusToTransferStatus('completed'),
        TransferStatus.completed,
      );
      expect(
        uploadStatusToTransferStatus('rapid_upload_success'),
        TransferStatus.completed,
      );
      expect(uploadStatusToTransferStatus('failed'), TransferStatus.failed);
      expect(
        uploadStatusToTransferStatus(' UPLOADING '),
        TransferStatus.running,
      );
      expect(
        uploadStatusToTransferStatus('some_future_state'),
        TransferStatus.queued,
      );
    });

    test('mapUploadTask maps DTO fields to TransferTask', () {
      final TransferTask task = mapUploadTask(
        ffiUploadTask(
          id: 'up-9',
          fileName: '发布会资料.zip',
          remotePath: '/工作文档/发布会/发布会资料.zip',
          totalSize: 2048,
          uploadedSize: 1024,
          speed: 512,
          status: 'uploading',
          error: null,
        ),
      );
      expect(task.id, 'up-9');
      expect(task.name, '发布会资料.zip');
      expect(task.kind, TransferKind.upload);
      expect(task.status, TransferStatus.running);
      expect(task.bytesDone, 1024);
      expect(task.bytesTotal, 2048);
      expect(task.speedBytesPerSecond, 512.0);
      expect(task.location, '/工作文档/发布会/发布会资料.zip');
      expect(task.errorMessage, isNull);
      expect(task.progress, closeTo(0.5, 1e-9));

      final TransferTask failed = mapUploadTask(
        ffiUploadTask(status: 'failed', error: '远端空间不足'),
      );
      expect(failed.status, TransferStatus.failed);
      expect(failed.errorMessage, '远端空间不足');
    });
  });

  group('bridge error mapping', () {
    test('preserves code, message and retryable', () {
      const rust.BridgeError error = rust.BridgeError(
        code: 'not_authenticated',
        message: '尚未登录，请先登录百度网盘账号',
        retryable: false,
        details: 'no active client',
      );
      final CoreException mapped = mapBridgeError(error);
      expect(mapped.code, 'not_authenticated');
      expect(mapped.message, '尚未登录，请先登录百度网盘账号');
      expect(mapped.retryable, isFalse);
    });

    test(
      'guardFfi translates BridgeError and passes other errors through',
      () async {
        await expectLater(
          guardFfi<void>(() async {
            throw const rust.BridgeError(
              code: 'not_ready',
              message: 'Core 尚未初始化',
              retryable: true,
            );
          }),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'not_ready')
                .having((CoreException e) => e.message, 'message', 'Core 尚未初始化')
                .having((CoreException e) => e.retryable, 'retryable', isTrue),
          ),
        );

        await expectLater(
          guardFfi<void>(() async => throw StateError('programming bug')),
          throwsA(isA<StateError>()),
        );
        expect(await guardFfi<int>(() async => 7), 7);
      },
    );
  });
}
