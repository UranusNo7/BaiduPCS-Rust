import 'dart:async';

import 'package:baidupcs_app/data/fake_backend.dart';
import 'package:baidupcs_app/data/fake_repositories.dart';
import 'package:baidupcs_app/data/ffi/ffi_transfers_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/data/repositories.dart';
import 'package:baidupcs_app/features/files/upload_file_picker.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/ffi_fixtures.dart';
import 'helpers/test_app.dart';

class _FakeUploadFilePicker implements UploadFilePicker {
  _FakeUploadFilePicker({this.files = const <String>[], this.folder});

  List<String> files;
  String? folder;
  Completer<List<String>>? filesCompleter;
  Object? error;
  int pickFilesCalls = 0;
  int pickFolderCalls = 0;

  @override
  Future<List<String>> pickFiles() {
    pickFilesCalls++;
    final Object? failure = error;
    if (failure != null) return Future<List<String>>.error(failure);
    final Completer<List<String>>? pending = filesCompleter;
    if (pending != null) return pending.future;
    return Future<List<String>>.value(files);
  }

  @override
  Future<String?> pickFolder() {
    pickFolderCalls++;
    final Object? failure = error;
    if (failure != null) return Future<String?>.error(failure);
    return Future<String?>.value(folder);
  }
}

/// Delegating repository stub that records upload-creation calls and lets a
/// test script outcomes (partial failure, CoreException, pending future).
class _UploadSpyRepository implements TransfersRepository {
  _UploadSpyRepository(this._inner, {this.onUploadFiles, this.onUploadFolder});

  final TransfersRepository _inner;
  Future<UploadFilesResult> Function(
    List<String> localPaths,
    String remoteDirectory,
  )?
  onUploadFiles;
  Future<String> Function(String localFolder, String remoteFolder)?
  onUploadFolder;

  final List<
    ({
      List<String> localPaths,
      String remoteDirectory,
      bool encrypt,
      String? conflictStrategy,
      bool? skipRapidUpload,
    })
  >
  fileCalls =
      <
        ({
          List<String> localPaths,
          String remoteDirectory,
          bool encrypt,
          String? conflictStrategy,
          bool? skipRapidUpload,
        })
      >[];
  final List<
    ({
      String localFolder,
      String remoteFolder,
      bool encrypt,
      String? conflictStrategy,
      bool? skipRapidUpload,
    })
  >
  folderCalls =
      <
        ({
          String localFolder,
          String remoteFolder,
          bool encrypt,
          String? conflictStrategy,
          bool? skipRapidUpload,
        })
      >[];

  @override
  Future<List<TransferTask>> list(TransferKind kind) => _inner.list(kind);

  @override
  Future<TransferTask> pause(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) => _inner.pause(taskId, kind: kind, isFolder: isFolder);

  @override
  Future<TransferTask> resume(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) => _inner.resume(taskId, kind: kind, isFolder: isFolder);

  @override
  Future<TransferTask> retry(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) => _inner.retry(taskId, kind: kind, isFolder: isFolder);

  @override
  Future<void> remove(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) => _inner.remove(taskId, kind: kind, isFolder: isFolder);

  @override
  Future<List<TransferTask>> enqueueDownloads(List<FileEntry> entries) =>
      _inner.enqueueDownloads(entries);

  @override
  Future<UploadFilesResult> enqueueUploadFiles({
    required List<String> localPaths,
    required String remoteDirectory,
    bool encrypt = false,
    String? conflictStrategy,
    bool? skipRapidUpload,
  }) {
    fileCalls.add((
      localPaths: List<String>.of(localPaths),
      remoteDirectory: remoteDirectory,
      encrypt: encrypt,
      conflictStrategy: conflictStrategy,
      skipRapidUpload: skipRapidUpload,
    ));
    final Future<UploadFilesResult> Function(List<String>, String)? handler =
        onUploadFiles;
    if (handler != null) return handler(localPaths, remoteDirectory);
    return _inner.enqueueUploadFiles(
      localPaths: localPaths,
      remoteDirectory: remoteDirectory,
      encrypt: encrypt,
      conflictStrategy: conflictStrategy,
      skipRapidUpload: skipRapidUpload,
    );
  }

  @override
  Future<String> enqueueFolderUpload({
    required String localFolder,
    required String remoteFolder,
    bool encrypt = false,
    String? conflictStrategy,
    bool? skipRapidUpload,
  }) {
    folderCalls.add((
      localFolder: localFolder,
      remoteFolder: remoteFolder,
      encrypt: encrypt,
      conflictStrategy: conflictStrategy,
      skipRapidUpload: skipRapidUpload,
    ));
    final Future<String> Function(String, String)? handler = onUploadFolder;
    if (handler != null) return handler(localFolder, remoteFolder);
    return _inner.enqueueFolderUpload(
      localFolder: localFolder,
      remoteFolder: remoteFolder,
      encrypt: encrypt,
      conflictStrategy: conflictStrategy,
      skipRapidUpload: skipRapidUpload,
    );
  }

  @override
  Future<UploadScanStatus> getScanStatus({required String scanTaskId}) =>
      _inner.getScanStatus(scanTaskId: scanTaskId);

  @override
  Future<void> cancelScan({required String scanTaskId}) =>
      _inner.cancelScan(scanTaskId: scanTaskId);

  @override
  Future<int> clearCompletedUploads() => _inner.clearCompletedUploads();

  @override
  Future<int> clearFailedUploads() => _inner.clearFailedUploads();
}

Future<void> _openWorkFolder(WidgetTester tester) async {
  final Finder folder = find.byKey(
    const ValueKey<String>('file-row-folder-work'),
  );
  await tester.tap(folder);
  await tester.pump(const Duration(milliseconds: 50));
  await tester.tap(folder);
  await tester.pumpAndSettle();
  expect(
    find.byKey(const ValueKey<String>('breadcrumb-folder-work')),
    findsOneWidget,
  );
}

Future<void> _openUploadSheet(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey<String>('files-upload-button')));
  await tester.pumpAndSettle();
  expect(find.text('上传到网盘'), findsOneWidget);
}

Future<void> _chooseUploadSource(WidgetTester tester, String sourceKey) async {
  final Finder tile = find.byKey(ValueKey<String>(sourceKey));
  expect(tile, findsOneWidget);
  await tester.tap(tile);
  await tester.pumpAndSettle();
}

void main() {
  group('Files page upload initiation (fake backend)', () {
    testWidgets(
      'desktop: uploads multiple files into the current folder, builds remote paths and refreshes the Uploads tab',
      (tester) async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        final _UploadSpyRepository transfers = _UploadSpyRepository(
          FakeTransfersRepository(backend),
        );
        final _FakeUploadFilePicker picker = _FakeUploadFilePicker(
          files: <String>[r'C:\Users\demo\报告.pdf', r'D:\设计\封面.png'],
        );
        await pumpTestApp(
          tester,
          size: const Size(1440, 900),
          overrides: [
            uploadFilePickerProvider.overrideWithValue(picker),
            transfersRepositoryProvider.overrideWithValue(transfers),
          ],
        );

        final Finder uploadButton = find.byKey(
          const ValueKey<String>('files-upload-button'),
        );
        expect(uploadButton, findsOneWidget);
        expect(tester.widget<FilledButton>(uploadButton).onPressed, isNotNull);

        await _openWorkFolder(tester);
        await _openUploadSheet(tester);
        expect(find.text('目标目录：/工作文档'), findsOneWidget);
        expect(find.text('选择文件'), findsOneWidget);
        expect(find.text('选择文件夹'), findsOneWidget);
        expect(find.text('可多选，将逐个创建上传任务'), findsOneWidget);
        expect(find.text('递归扫描文件夹，并自动创建上传任务'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await _chooseUploadSource(tester, 'upload-source-files');
        expect(picker.pickFilesCalls, 1);
        expect(picker.pickFolderCalls, 0);
        expect(transfers.fileCalls, hasLength(1));
        expect(transfers.fileCalls.single.remoteDirectory, '/工作文档');
        expect(transfers.fileCalls.single.localPaths, <String>[
          r'C:\Users\demo\报告.pdf',
          r'D:\设计\封面.png',
        ]);
        expect(find.text('已添加 2 个上传任务'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // The upload list provider was invalidated; opening Uploads shows the
        // freshly created fake tasks with paths derived from the current folder.
        await tester.tap(
          find.byKey(const ValueKey<String>('nav-sidebar-transfers')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('transfer-tab-uploads')),
        );
        await tester.pumpAndSettle();
        expect(find.text('上传至 · /工作文档/报告.pdf'), findsOneWidget);
        expect(find.text('上传至 · /工作文档/封面.png'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('transfer-task-up-local-100')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-task-up-local-101')),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.upload_file_rounded), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'uploading from the root uses a single slash and reports a singular count',
      (tester) async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        final _UploadSpyRepository transfers = _UploadSpyRepository(
          FakeTransfersRepository(backend),
        );
        final _FakeUploadFilePicker picker = _FakeUploadFilePicker(
          files: <String>[r'D:\tmp\root-file.txt'],
        );
        await pumpTestApp(
          tester,
          size: const Size(1440, 900),
          overrides: [
            uploadFilePickerProvider.overrideWithValue(picker),
            transfersRepositoryProvider.overrideWithValue(transfers),
          ],
        );

        await _openUploadSheet(tester);
        expect(find.text('目标目录：/'), findsOneWidget);
        await _chooseUploadSource(tester, 'upload-source-files');
        expect(transfers.fileCalls.single.remoteDirectory, '/');
        expect(find.text('已添加 1 个上传任务'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey<String>('nav-sidebar-transfers')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('transfer-tab-uploads')),
        );
        await tester.pumpAndSettle();
        expect(find.text('上传至 · /root-file.txt'), findsOneWidget);
        expect(find.text('上传至 · //root-file.txt'), findsNothing);
        expect(transfers.fileCalls.single.localPaths, <String>[
          r'D:\tmp\root-file.txt',
        ]);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'choosing a folder starts a folder upload with the joined remote folder path',
      (tester) async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        final _UploadSpyRepository transfers = _UploadSpyRepository(
          FakeTransfersRepository(backend),
        );
        final _FakeUploadFilePicker picker = _FakeUploadFilePicker(
          folder: r'D:\素材\发布会资料',
        );
        await pumpTestApp(
          tester,
          size: const Size(1440, 900),
          overrides: [
            uploadFilePickerProvider.overrideWithValue(picker),
            transfersRepositoryProvider.overrideWithValue(transfers),
          ],
        );

        await _openWorkFolder(tester);
        await _openUploadSheet(tester);
        expect(find.text('目标目录：/工作文档'), findsOneWidget);
        await _chooseUploadSource(tester, 'upload-source-folder');

        expect(picker.pickFolderCalls, 1);
        expect(picker.pickFilesCalls, 0);
        expect(transfers.folderCalls, hasLength(1));
        expect(transfers.folderCalls.single.localFolder, r'D:\素材\发布会资料');
        expect(transfers.folderCalls.single.remoteFolder, '/工作文档/发布会资料');
        expect(transfers.fileCalls, isEmpty);
        expect(find.text('已开始扫描文件夹「发布会资料」，任务创建后会自动上传'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey<String>('nav-sidebar-transfers')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('transfer-tab-uploads')),
        );
        await tester.pumpAndSettle();
        expect(find.text('上传至 · /工作文档/发布会资料'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('transfer-task-up-folder-100')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'folder scan start failure shows Core message and re-enables the upload button',
      (tester) async {
        final _UploadSpyRepository transfers = _UploadSpyRepository(
          FakeTransfersRepository(FakeBackend(latency: Duration.zero)),
          onUploadFolder: (String localFolder, String remoteFolder) async {
            throw const CoreException(
              code: 'invalid_argument',
              message: '无法访问所选文件夹：权限不足',
              retryable: false,
            );
          },
        );
        final _FakeUploadFilePicker picker = _FakeUploadFilePicker(
          folder: r'E:\受限目录',
        );
        await pumpTestApp(
          tester,
          size: const Size(1440, 900),
          overrides: [
            uploadFilePickerProvider.overrideWithValue(picker),
            transfersRepositoryProvider.overrideWithValue(transfers),
          ],
        );

        await _openUploadSheet(tester);
        expect(find.text('目标目录：/'), findsOneWidget);
        await _chooseUploadSource(tester, 'upload-source-folder');

        expect(transfers.folderCalls.single.localFolder, r'E:\受限目录');
        expect(transfers.folderCalls.single.remoteFolder, '/受限目录');
        expect(find.text('无法访问所选文件夹：权限不足'), findsOneWidget);
        expect(find.textContaining('已开始扫描文件夹'), findsNothing);
        final FilledButton button = tester.widget<FilledButton>(
          find.byKey(const ValueKey<String>('files-upload-button')),
        );
        expect(button.onPressed, isNotNull);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'partial failure reports success/failure counts with the Core message',
      (tester) async {
        final _UploadSpyRepository transfers = _UploadSpyRepository(
          FakeTransfersRepository(FakeBackend(latency: Duration.zero)),
          onUploadFiles:
              (List<String> localPaths, String remoteDirectory) async =>
                  const UploadFilesResult(
                    createdTaskIds: <String>['task-ok'],
                    failures: <UploadFailure>[
                      UploadFailure(
                        fileName: 'bad.pdf',
                        message: '本地文件不存在或无法读取',
                        code: 'invalid_argument',
                      ),
                    ],
                  ),
        );
        final _FakeUploadFilePicker picker = _FakeUploadFilePicker(
          files: <String>[r'C:\docs\ok.pdf', r'C:\docs\bad.pdf'],
        );
        await pumpTestApp(
          tester,
          size: const Size(1440, 900),
          overrides: [
            uploadFilePickerProvider.overrideWithValue(picker),
            transfersRepositoryProvider.overrideWithValue(transfers),
          ],
        );

        await _openUploadSheet(tester);
        await _chooseUploadSource(tester, 'upload-source-files');

        expect(transfers.fileCalls, hasLength(1));
        expect(
          find.text('已添加 1 个上传任务，1 个失败：bad.pdf (本地文件不存在或无法读取)'),
          findsOneWidget,
        );
        expect(find.textContaining('已添加 1 个上传任务，1 个失败'), findsOneWidget);
        final FilledButton button = tester.widget<FilledButton>(
          find.byKey(const ValueKey<String>('files-upload-button')),
        );
        expect(button.onPressed, isNotNull);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'all-failed result and thrown CoreException show explicit error messages',
      (tester) async {
        final _UploadSpyRepository transfers = _UploadSpyRepository(
          FakeTransfersRepository(FakeBackend(latency: Duration.zero)),
        );
        final _FakeUploadFilePicker picker = _FakeUploadFilePicker(
          files: <String>[r'C:\docs\big.bin'],
        );
        await pumpTestApp(
          tester,
          size: const Size(1440, 900),
          overrides: [
            uploadFilePickerProvider.overrideWithValue(picker),
            transfersRepositoryProvider.overrideWithValue(transfers),
          ],
        );

        transfers.onUploadFiles =
            (List<String> localPaths, String remoteDirectory) async =>
                const UploadFilesResult(
                  failures: <UploadFailure>[
                    UploadFailure(fileName: 'big.bin', message: '文件超过单文件上限'),
                  ],
                );
        await _openUploadSheet(tester);
        await _chooseUploadSource(tester, 'upload-source-files');
        expect(find.text('上传失败：big.bin (文件超过单文件上限)'), findsOneWidget);
        expect(find.textContaining('已添加'), findsNothing);

        // A repository-level CoreException (e.g. permission / not logged in)
        // surfaces Core's message unchanged and re-enables the button.
        transfers.onUploadFiles =
            (List<String> localPaths, String remoteDirectory) async {
              throw const CoreException(
                code: 'permission_denied',
                message: '没有权限上传到该目录',
                retryable: false,
              );
            };
        await _openUploadSheet(tester);
        await _chooseUploadSource(tester, 'upload-source-files');
        expect(find.text('没有权限上传到该目录'), findsOneWidget);
        expect(picker.pickFilesCalls, 2);
        expect(transfers.fileCalls, hasLength(2));
        final FilledButton button = tester.widget<FilledButton>(
          find.byKey(const ValueKey<String>('files-upload-button')),
        );
        expect(button.onPressed, isNotNull);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'upload button is disabled while creation is pending and duplicate triggers are ignored',
      (tester) async {
        final Completer<UploadFilesResult> pending =
            Completer<UploadFilesResult>();
        final _UploadSpyRepository transfers = _UploadSpyRepository(
          FakeTransfersRepository(FakeBackend(latency: Duration.zero)),
          onUploadFiles: (List<String> localPaths, String remoteDirectory) =>
              pending.future,
        );
        final _FakeUploadFilePicker picker = _FakeUploadFilePicker(
          files: <String>[r'C:\big\slow.bin'],
        );
        await pumpTestApp(
          tester,
          size: const Size(1440, 900),
          overrides: [
            uploadFilePickerProvider.overrideWithValue(picker),
            transfersRepositoryProvider.overrideWithValue(transfers),
          ],
        );

        await _openUploadSheet(tester);
        await tester.tap(
          find.byKey(const ValueKey<String>('upload-source-files')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pump();

        expect(transfers.fileCalls, hasLength(1));
        expect(picker.pickFilesCalls, 1);
        expect(find.text('正在上传…'), findsOneWidget);
        final FilledButton busyButton = tester.widget<FilledButton>(
          find.byKey(const ValueKey<String>('files-upload-button')),
        );
        expect(busyButton.onPressed, isNull);

        // A second tap on the disabled button must not open the sheet again or
        // call the picker / repository.
        await tester.tap(
          find.byKey(const ValueKey<String>('files-upload-button')),
          warnIfMissed: false,
        );
        await tester.pump(const Duration(milliseconds: 150));
        expect(find.text('上传到网盘'), findsNothing);
        expect(picker.pickFilesCalls, 1);
        expect(transfers.fileCalls, hasLength(1));
        expect(tester.takeException(), isNull);

        pending.complete(
          const UploadFilesResult(createdTaskIds: <String>['task-1']),
        );
        await tester.pump();
        await tester.pumpAndSettle();
        expect(find.text('已添加 1 个上传任务'), findsOneWidget);
        final FilledButton idleButton = tester.widget<FilledButton>(
          find.byKey(const ValueKey<String>('files-upload-button')),
        );
        expect(idleButton.onPressed, isNotNull);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'canceling the file picker shows no error and re-enables the upload button',
      (tester) async {
        final _UploadSpyRepository transfers = _UploadSpyRepository(
          FakeTransfersRepository(FakeBackend(latency: Duration.zero)),
        );
        final _FakeUploadFilePicker picker = _FakeUploadFilePicker(
          files: const <String>[],
        );
        await pumpTestApp(
          tester,
          size: const Size(1440, 900),
          overrides: [
            uploadFilePickerProvider.overrideWithValue(picker),
            transfersRepositoryProvider.overrideWithValue(transfers),
          ],
        );
        await _openUploadSheet(tester);
        await _chooseUploadSource(tester, 'upload-source-files');
        expect(picker.pickFilesCalls, 1);
        expect(transfers.fileCalls, isEmpty);
        expect(find.textContaining('上传失败'), findsNothing);
        expect(find.textContaining('已添加'), findsNothing);
        final FilledButton button = tester.widget<FilledButton>(
          find.byKey(const ValueKey<String>('files-upload-button')),
        );
        expect(button.onPressed, isNotNull);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Files page upload on phones', () {
    testWidgets(
      'phone: upload button opens the sheet and creates a root upload visible on the Uploads tab',
      (tester) async {
        final _UploadSpyRepository transfers = _UploadSpyRepository(
          FakeTransfersRepository(FakeBackend(latency: Duration.zero)),
        );
        final _FakeUploadFilePicker picker = _FakeUploadFilePicker(
          files: <String>[r'C:\Users\me\mobile-note.txt'],
        );
        await pumpTestApp(
          tester,
          size: const Size(400, 860),
          overrides: [
            uploadFilePickerProvider.overrideWithValue(picker),
            transfersRepositoryProvider.overrideWithValue(transfers),
          ],
        );

        final Finder uploadButton = find.byKey(
          const ValueKey<String>('files-upload-button'),
        );
        expect(uploadButton, findsOneWidget);
        expect(tester.widget(uploadButton), isA<IconButton>());
        expect(tester.takeException(), isNull);

        await _openUploadSheet(tester);
        expect(find.text('目标目录：/'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('upload-source-files')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('upload-source-folder')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        await _chooseUploadSource(tester, 'upload-source-files');
        expect(picker.pickFilesCalls, 1);
        expect(transfers.fileCalls.single.remoteDirectory, '/');
        expect(find.text('已添加 1 个上传任务'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(
          find.byKey(const ValueKey<String>('nav-mobile-transfers-unselected')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('transfer-tab-uploads')),
        );
        await tester.pumpAndSettle();
        expect(find.text('上传至 · /mobile-note.txt'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('transfer-task-up-local-100')),
          findsOneWidget,
        );
        expect(find.byType(NavigationBar), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('FfiTransfersRepository wired to the Transfers page', () {
    testWidgets(
      'lists real upload DTOs and dispatches pause / resume / retry / remove to upload FFI',
      (tester) async {
        final List<String> calls = <String>[];
        final List<rust.UploadTaskDto> tasks = <rust.UploadTaskDto>[
          ffiUploadTask(
            id: 'up-ffi-1',
            fileName: '报告.pdf',
            remotePath: '/工作文档/报告.pdf',
            status: 'uploading',
            totalSize: 2048,
            uploadedSize: 1024,
            speed: 512,
          ),
          ffiUploadTask(
            id: 'up-ffi-2',
            fileName: '归档.zip',
            remotePath: '/归档/归档.zip',
            status: 'paused',
            totalSize: 4096,
            uploadedSize: 1024,
            speed: 0,
          ),
          ffiUploadTask(
            id: 'up-ffi-3',
            fileName: '损坏.bin',
            remotePath: '/工作文档/损坏.bin',
            status: 'failed',
            totalSize: 1024,
            uploadedSize: 0,
            speed: 0,
            error: '远端空间不足',
          ),
          ffiUploadTask(
            id: 'up-ffi-4',
            fileName: '完成.txt',
            remotePath: '/完成.txt',
            status: 'rapid_upload_success',
            totalSize: 1024,
            uploadedSize: 1024,
            speed: 0,
          ),
        ];
        final FfiTransfersRepository repository = FfiTransfersRepository(
          api: FfiTransfersApi(
            getAllDownloadsMixed: ({BigInt? filterUid}) async =>
                const <rust.MixedDownloadItemDto>[],
            listUploads: ({BigInt? uid}) async => tasks,
            pauseUpload: ({required String taskId}) async {
              calls.add('pause:$taskId');
              return ffiUploadTask(id: taskId, status: 'paused', speed: 0);
            },
            resumeUpload: ({required String taskId}) async {
              calls.add('resume:$taskId');
              return ffiUploadTask(id: taskId, status: 'uploading');
            },
            deleteUpload: ({required String taskId}) async {
              calls.add('delete:$taskId');
            },
          ),
        );
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1100),
          overrides: [
            transfersRepositoryProvider.overrideWithValue(repository),
          ],
        );
        await goTo(tester, harness, '/transfers/uploads');

        Finder card(String id) =>
            find.byKey(ValueKey<String>('transfer-task-$id'));
        expect(card('up-ffi-1'), findsOneWidget);
        expect(card('up-ffi-2'), findsOneWidget);
        expect(card('up-ffi-3'), findsOneWidget);
        expect(card('up-ffi-4'), findsOneWidget);
        expect(find.text('上传至 · /工作文档/报告.pdf'), findsOneWidget);
        expect(
          find.descendant(of: card('up-ffi-1'), matching: find.text('进行中')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: card('up-ffi-3'), matching: find.text('远端空间不足')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: card('up-ffi-4'), matching: find.text('已完成')),
          findsOneWidget,
        );

        // Pause the running upload, then resume it.
        await tester.tap(
          find.byKey(const ValueKey<String>('task-action-up-ffi-1')),
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: card('up-ffi-1'), matching: find.text('已暂停')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('task-action-up-ffi-1')),
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: card('up-ffi-1'), matching: find.text('进行中')),
          findsOneWidget,
        );

        // Resume a paused upload.
        await tester.tap(
          find.byKey(const ValueKey<String>('task-action-up-ffi-2')),
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: card('up-ffi-2'), matching: find.text('进行中')),
          findsOneWidget,
        );

        // Retry a failed upload (uses resumeUpload) and confirm the error clears.
        await tester.tap(
          find.byKey(const ValueKey<String>('task-action-up-ffi-3')),
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: card('up-ffi-3'), matching: find.text('进行中')),
          findsOneWidget,
        );

        // Remove a completed upload (deleteUpload, not deleteDownload).
        await tester.tap(
          find.byKey(const ValueKey<String>('task-remove-up-ffi-4')),
        );
        await tester.pumpAndSettle();
        expect(card('up-ffi-4'), findsNothing);
        expect(card('up-ffi-1'), findsOneWidget);

        expect(calls, <String>[
          'pause:up-ffi-1',
          'resume:up-ffi-1',
          'resume:up-ffi-2',
          'resume:up-ffi-3',
          'delete:up-ffi-4',
        ]);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
