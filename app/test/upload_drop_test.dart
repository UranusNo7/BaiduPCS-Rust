import 'dart:async';

import 'package:baidupcs_app/data/fake_backend.dart';
import 'package:baidupcs_app/data/fake_repositories.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/features/files/upload_drop_target.dart';
import 'package:baidupcs_app/features/files/upload_file_picker.dart';
import 'package:baidupcs_app/features/transfers/upload_scan_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

/// Fake drop-region builder: captures the callbacks supplied by FilesPage and
/// lets tests fire enter/exit/drop synchronously without any platform channel.
class _FakeDropRegion {
  UploadDropCallbacks? callbacks;
  int builds = 0;

  Widget build(Widget child, UploadDropCallbacks callbacks) {
    this.callbacks = callbacks;
    builds++;
    return KeyedSubtree(
      key: const ValueKey<String>('fake-upload-drop-region'),
      child: child,
    );
  }

  void enter() => callbacks!.onDragEntered();
  void exit() => callbacks!.onDragExited();
  void drop(List<String> paths) => callbacks!.onDrop(paths);
}

class _FakePathClassifier implements DroppedPathClassifier {
  _FakePathClassifier(this.kinds);

  final Map<String, DroppedPathKind> kinds;
  final Set<String> throwingPaths = <String>{};
  final List<String> classified = <String>[];

  @override
  Future<DroppedPathKind?> classify(String path) async {
    classified.add(path);
    if (throwingPaths.contains(path)) {
      throw StateError('access denied');
    }
    return kinds[path];
  }
}

class _StubUploadPicker implements UploadFilePicker {
  _StubUploadPicker({this.files = const <String>[]});

  List<String> files;
  Completer<List<String>>? filesCompleter;

  @override
  Future<List<String>> pickFiles() {
    final Completer<List<String>>? pending = filesCompleter;
    if (pending != null) return pending.future;
    return Future<List<String>>.value(files);
  }

  @override
  Future<String?> pickFolder() async => null;
}

typedef _FileCall = ({
  List<String> localPaths,
  String remoteDirectory,
  bool encrypt,
  String? conflictStrategy,
  bool? skipRapidUpload,
});

typedef _FolderCall = ({
  String localFolder,
  String remoteFolder,
  bool encrypt,
  String? conflictStrategy,
  bool? skipRapidUpload,
});

/// Fake-backend transfer repository that records upload enqueue calls and lets
/// tests script Core-style failures.
class _DropSpyTransfers extends FakeTransfersRepository {
  _DropSpyTransfers(super.backend);

  final List<_FileCall> fileCalls = <_FileCall>[];
  final List<_FolderCall> folderCalls = <_FolderCall>[];
  Future<UploadFilesResult> Function(
    List<String> localPaths,
    String remoteDirectory,
  )?
  onUploadFiles;
  Future<String> Function(String localFolder, String remoteFolder)?
  onUploadFolder;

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
    final handler = onUploadFiles;
    if (handler != null) return handler(localPaths, remoteDirectory);
    return super.enqueueUploadFiles(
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
    final handler = onUploadFolder;
    if (handler != null) return handler(localFolder, remoteFolder);
    return super.enqueueFolderUpload(
      localFolder: localFolder,
      remoteFolder: remoteFolder,
      encrypt: encrypt,
      conflictStrategy: conflictStrategy,
      skipRapidUpload: skipRapidUpload,
    );
  }
}

Future<void> _pumpDrop(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pumpAndSettle();
}

/// Pumps a short fixed amount without waiting for animations to stop (used
/// while the upload button spinner is intentionally busy).
Future<void> _pumpShort(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 50));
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

Finder _uploadButton() =>
    find.byKey(const ValueKey<String>('files-upload-button'));

bool _uploadButtonEnabled(WidgetTester tester) {
  final Widget button = tester.widget(_uploadButton());
  if (button is FilledButton) return button.onPressed != null;
  if (button is IconButton) return button.onPressed != null;
  return false;
}

void main() {
  group('desktop file drop', () {
    testWidgets(
      'dropping multiple files uploads them into the current folder and refreshes the Uploads tab',
      (tester) async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        final _DropSpyTransfers transfers = _DropSpyTransfers(backend);
        final _FakeDropRegion drop = _FakeDropRegion();
        final _FakePathClassifier classifier =
            _FakePathClassifier(<String, DroppedPathKind>{
              r'C:\docs\报告.pdf': DroppedPathKind.file,
              r'C:\docs\封面.png': DroppedPathKind.file,
            });
        await pumpTestApp(
          tester,
          size: const Size(1440, 900),
          overrides: <Override>[
            uploadDropTargetBuilderProvider.overrideWithValue(drop.build),
            droppedPathClassifierProvider.overrideWithValue(classifier),
            transfersRepositoryProvider.overrideWithValue(transfers),
            demoDataEnabledProvider.overrideWithValue(false),
          ],
        );
        await _openWorkFolder(tester);
        expect(find.byKey(const ValueKey('files-drop-overlay')), findsNothing);

        // Drag enters: highlight explains the target directory.
        drop.enter();
        await tester.pump();
        expect(
          find.byKey(const ValueKey('files-drop-overlay')),
          findsOneWidget,
        );
        expect(find.text('松开以上传到 /工作文档'), findsOneWidget);
        expect(find.text('支持同时拖入多个文件或文件夹'), findsOneWidget);

        drop.drop(<String>[r'C:\docs\报告.pdf', r'C:\docs\封面.png']);
        await _pumpDrop(tester);

        expect(find.byKey(const ValueKey('files-drop-overlay')), findsNothing);
        expect(classifier.classified, <String>[
          r'C:\docs\报告.pdf',
          r'C:\docs\封面.png',
        ]);
        expect(transfers.fileCalls, hasLength(1));
        final _FileCall call = transfers.fileCalls.single;
        expect(call.localPaths, <String>[r'C:\docs\报告.pdf', r'C:\docs\封面.png']);
        expect(call.remoteDirectory, '/工作文档');
        expect(call.encrypt, isFalse);
        expect(call.conflictStrategy, isNull);
        expect(call.skipRapidUpload, isNull);
        expect(transfers.folderCalls, isEmpty);
        expect(find.text('已添加 2 个上传任务'), findsOneWidget);
        expect(_uploadButtonEnabled(tester), isTrue);
        expect(tester.takeException(), isNull);

        // The upload list was refreshed; opening Uploads shows the new tasks
        // under the current cloud folder.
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
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'drag enter/exit toggles the overlay; empty or vanished drops are ignored safely',
      (tester) async {
        final _DropSpyTransfers transfers = _DropSpyTransfers(
          FakeBackend(latency: Duration.zero),
        );
        final _FakeDropRegion drop = _FakeDropRegion();
        final _FakePathClassifier classifier = _FakePathClassifier(
          <String, DroppedPathKind>{},
        );
        await pumpTestApp(
          tester,
          size: const Size(1440, 900),
          overrides: <Override>[
            uploadDropTargetBuilderProvider.overrideWithValue(drop.build),
            droppedPathClassifierProvider.overrideWithValue(classifier),
            transfersRepositoryProvider.overrideWithValue(transfers),
            demoDataEnabledProvider.overrideWithValue(false),
          ],
        );

        drop.enter();
        await tester.pump();
        expect(find.text('松开以上传到 /'), findsOneWidget);
        drop.exit();
        await tester.pump();
        expect(find.byKey(const ValueKey('files-drop-overlay')), findsNothing);
        expect(transfers.fileCalls, isEmpty);

        // Empty/whitespace payloads are dropped without classification.
        drop.enter();
        await tester.pump();
        drop.drop(const <String>[]);
        await tester.pump();
        expect(find.byKey(const ValueKey('files-drop-overlay')), findsNothing);
        drop.enter();
        await tester.pump();
        drop.drop(<String>['   ', '']);
        await _pumpDrop(tester);
        expect(classifier.classified, isEmpty);
        expect(transfers.fileCalls, isEmpty);
        expect(transfers.folderCalls, isEmpty);

        // Paths that no longer exist / cannot be classified are ignored.
        classifier.throwingPaths.add(r'C:\denied.txt');
        drop.drop(<String>[r'C:\gone.txt', r'C:\denied.txt']);
        await _pumpDrop(tester);
        expect(classifier.classified, <String>[
          r'C:\gone.txt',
          r'C:\denied.txt',
        ]);
        expect(transfers.fileCalls, isEmpty);
        expect(transfers.folderCalls, isEmpty);
        expect(find.byType(SnackBar), findsNothing);
        expect(_uploadButtonEnabled(tester), isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'dropped files honour the current upload options from the sheet',
      (tester) async {
        final _DropSpyTransfers transfers = _DropSpyTransfers(
          FakeBackend(latency: Duration.zero),
        );
        final _FakeDropRegion drop = _FakeDropRegion();
        final _FakePathClassifier classifier = _FakePathClassifier(
          <String, DroppedPathKind>{r'D:\x\a.txt': DroppedPathKind.file},
        );
        final _StubUploadPicker picker = _StubUploadPicker(files: <String>[]);
        await pumpTestApp(
          tester,
          size: const Size(1440, 900),
          overrides: <Override>[
            uploadDropTargetBuilderProvider.overrideWithValue(drop.build),
            droppedPathClassifierProvider.overrideWithValue(classifier),
            transfersRepositoryProvider.overrideWithValue(transfers),
            uploadFilePickerProvider.overrideWithValue(picker),
            demoDataEnabledProvider.overrideWithValue(false),
          ],
        );

        // Open the sheet, change the options and confirm with an empty pick so
        // FilesPage remembers them without enqueueing anything yet.
        await tester.tap(_uploadButton());
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('upload-option-encrypt-switch')),
        );
        await tester.pump();
        final Finder overwrite = find.byKey(
          const ValueKey('upload-option-conflict-overwrite'),
        );
        await tester.ensureVisible(overwrite);
        await tester.tap(overwrite);
        await tester.pump();
        final Finder skipOff = find.byKey(
          const ValueKey('upload-option-skip-rapid-false'),
        );
        await tester.ensureVisible(skipOff);
        await tester.tap(skipOff);
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey<String>('upload-source-files')),
        );
        await tester.pumpAndSettle();
        expect(transfers.fileCalls, isEmpty);

        drop.enter();
        await tester.pump();
        drop.drop(<String>[r'D:\x\a.txt']);
        await _pumpDrop(tester);

        expect(transfers.fileCalls, hasLength(1));
        final _FileCall call = transfers.fileCalls.single;
        expect(call.localPaths, <String>[r'D:\x\a.txt']);
        expect(call.remoteDirectory, '/');
        expect(call.encrypt, isTrue);
        expect(
          call.conflictStrategy,
          UploadConflictStrategy.overwrite.wireValue,
        );
        expect(call.skipRapidUpload, isFalse);
        expect(find.text('已添加 1 个上传任务'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'a mixed drop uploads files and starts folder scans under the current folder',
      (tester) async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        final _DropSpyTransfers transfers = _DropSpyTransfers(backend);
        final _FakeDropRegion drop = _FakeDropRegion();
        final _FakePathClassifier classifier =
            _FakePathClassifier(<String, DroppedPathKind>{
              r'C:\drop\素材': DroppedPathKind.directory,
              r'C:\drop\说明.md': DroppedPathKind.file,
            });
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 900),
          overrides: <Override>[
            uploadDropTargetBuilderProvider.overrideWithValue(drop.build),
            droppedPathClassifierProvider.overrideWithValue(classifier),
            transfersRepositoryProvider.overrideWithValue(transfers),
            demoDataEnabledProvider.overrideWithValue(false),
          ],
        );
        await _openWorkFolder(tester);

        // Folder first, then file, a duplicate and a missing path: processing
        // order is files first, then folders; duplicates/missing are ignored.
        drop.drop(<String>[
          r'C:\drop\素材',
          r'C:\drop\说明.md',
          r'C:\drop\说明.md',
          r'C:\drop\missing.txt',
        ]);
        await _pumpDrop(tester);

        expect(classifier.classified, <String>[
          r'C:\drop\素材',
          r'C:\drop\说明.md',
          r'C:\drop\missing.txt',
        ]);
        expect(transfers.fileCalls, hasLength(1));
        expect(transfers.fileCalls.single.localPaths, <String>[
          r'C:\drop\说明.md',
        ]);
        expect(transfers.fileCalls.single.remoteDirectory, '/工作文档');
        expect(transfers.folderCalls, hasLength(1));
        final _FolderCall folder = transfers.folderCalls.single;
        expect(folder.localFolder, r'C:\drop\素材');
        expect(folder.remoteFolder, '/工作文档/素材');
        expect(folder.encrypt, isFalse);
        expect(folder.conflictStrategy, isNull);
        expect(folder.skipRapidUpload, isNull);
        expect(find.text('已开始扫描文件夹「素材」，任务创建后会自动上传'), findsOneWidget);

        // The folder scan is tracked exactly like a scan started by the
        // upload button (scan id from the repository + folder metadata).
        final List<UploadScanItem> scans = harness.container.read(
          uploadScansProvider,
        );
        expect(scans, hasLength(1));
        expect(scans.single.folderName, '素材');
        expect(scans.single.remoteFolder, '/工作文档/素材');
        expect(scans.single.localFolder, r'C:\drop\素材');
        expect(scans.single.phase, UploadScanPhase.scanning);

        // Polling completes the scan (fake backend finishes on the 2nd poll).
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        final UploadScanItem finished = harness.container
            .read(uploadScansProvider)
            .single;
        expect(finished.phase, UploadScanPhase.completed);

        // Both the file upload task and the folder upload placeholder exist.
        await tester.tap(
          find.byKey(const ValueKey<String>('nav-sidebar-transfers')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('transfer-tab-uploads')),
        );
        await tester.pumpAndSettle();
        expect(find.text('上传至 · /工作文档/说明.md'), findsOneWidget);
        expect(find.text('上传至 · /工作文档/素材'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('drop during an active upload is rejected with a SnackBar', (
      tester,
    ) async {
      final _DropSpyTransfers transfers = _DropSpyTransfers(
        FakeBackend(latency: Duration.zero),
      );
      final _FakeDropRegion drop = _FakeDropRegion();
      final _FakePathClassifier classifier = _FakePathClassifier(
        <String, DroppedPathKind>{r'C:\x\b.txt': DroppedPathKind.file},
      );
      final _StubUploadPicker picker = _StubUploadPicker()
        ..filesCompleter = Completer<List<String>>();
      await pumpTestApp(
        tester,
        size: const Size(1440, 900),
        overrides: <Override>[
          uploadDropTargetBuilderProvider.overrideWithValue(drop.build),
          droppedPathClassifierProvider.overrideWithValue(classifier),
          transfersRepositoryProvider.overrideWithValue(transfers),
          uploadFilePickerProvider.overrideWithValue(picker),
          demoDataEnabledProvider.overrideWithValue(false),
        ],
      );

      // Start the picker flow; it stays busy on the pending file picker.
      await tester.tap(_uploadButton());
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('upload-source-files')),
      );
      await _pumpShort(tester);
      expect(_uploadButtonEnabled(tester), isFalse);

      drop.enter();
      await tester.pump();
      expect(find.byKey(const ValueKey('files-drop-overlay')), findsOneWidget);
      drop.drop(<String>[r'C:\x\b.txt']);
      await _pumpShort(tester);

      expect(find.byKey(const ValueKey('files-drop-overlay')), findsNothing);
      expect(find.text('正在上传中，请等待当前上传完成后再拖入文件。'), findsOneWidget);
      expect(classifier.classified, isEmpty);
      expect(transfers.fileCalls, isEmpty);
      expect(transfers.folderCalls, isEmpty);

      // Finish the picker with no files: busy clears and a later drop works.
      picker.filesCompleter!.complete(const <String>[]);
      picker.filesCompleter = null;
      await tester.pumpAndSettle();
      expect(_uploadButtonEnabled(tester), isTrue);

      drop.drop(<String>[r'C:\x\b.txt']);
      await _pumpDrop(tester);
      expect(transfers.fileCalls, hasLength(1));
      expect(find.text('已添加 1 个上传任务'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'drop in demo/offline fallback is rejected with a clear message',
      (tester) async {
        final _DropSpyTransfers transfers = _DropSpyTransfers(
          FakeBackend(latency: Duration.zero),
        );
        final _FakeDropRegion drop = _FakeDropRegion();
        final _FakePathClassifier classifier = _FakePathClassifier(
          <String, DroppedPathKind>{r'C:\x\a.txt': DroppedPathKind.file},
        );
        await pumpTestApp(
          tester,
          size: const Size(1440, 900),
          overrides: <Override>[
            uploadDropTargetBuilderProvider.overrideWithValue(drop.build),
            droppedPathClassifierProvider.overrideWithValue(classifier),
            transfersRepositoryProvider.overrideWithValue(transfers),
          ],
        );

        drop.enter();
        await tester.pump();
        expect(
          find.byKey(const ValueKey('files-drop-overlay')),
          findsOneWidget,
        );
        drop.drop(<String>[r'C:\x\a.txt']);
        await _pumpDrop(tester);

        expect(find.byKey(const ValueKey('files-drop-overlay')), findsNothing);
        expect(find.text('当前处于演示或离线回退模式，拖入的文件不会上传。'), findsOneWidget);
        expect(classifier.classified, isEmpty);
        expect(transfers.fileCalls, isEmpty);
        expect(transfers.folderCalls, isEmpty);
        expect(_uploadButtonEnabled(tester), isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('drop errors and async states', () {
    testWidgets(
      'Core errors from a dropped file show the Core message and recover',
      (tester) async {
        final _DropSpyTransfers transfers =
            _DropSpyTransfers(FakeBackend(latency: Duration.zero))
              ..onUploadFiles = (List<String> _, String _) async {
                throw const CoreException(
                  code: 'invalid_argument',
                  message: '本地文件不存在或无法读取',
                  retryable: false,
                );
              };
        final _FakeDropRegion drop = _FakeDropRegion();
        final _FakePathClassifier classifier = _FakePathClassifier(
          <String, DroppedPathKind>{r'C:\docs\bad.pdf': DroppedPathKind.file},
        );
        await pumpTestApp(
          tester,
          size: const Size(1440, 900),
          overrides: <Override>[
            uploadDropTargetBuilderProvider.overrideWithValue(drop.build),
            droppedPathClassifierProvider.overrideWithValue(classifier),
            transfersRepositoryProvider.overrideWithValue(transfers),
            demoDataEnabledProvider.overrideWithValue(false),
          ],
        );

        drop.drop(<String>[r'C:\docs\bad.pdf']);
        await _pumpDrop(tester);

        expect(find.text('本地文件不存在或无法读取'), findsOneWidget);
        expect(_uploadButtonEnabled(tester), isTrue);
        expect(find.byKey(const ValueKey('files-drop-overlay')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'partial and all-failed file results keep the existing friendly reports',
      (tester) async {
        final _DropSpyTransfers transfers =
            _DropSpyTransfers(FakeBackend(latency: Duration.zero))
              ..onUploadFiles = (List<String> _, String _) async =>
                  const UploadFilesResult(
                    createdTaskIds: <String>['task-ok'],
                    failures: <UploadFailure>[
                      UploadFailure(
                        fileName: 'bad.pdf',
                        message: '无法读取本地文件',
                        code: 'invalid_argument',
                      ),
                    ],
                  );
        final _FakeDropRegion drop = _FakeDropRegion();
        final _FakePathClassifier classifier =
            _FakePathClassifier(<String, DroppedPathKind>{
              r'C:\docs\ok.pdf': DroppedPathKind.file,
              r'C:\docs\bad.pdf': DroppedPathKind.file,
            });
        await pumpTestApp(
          tester,
          size: const Size(1440, 900),
          overrides: <Override>[
            uploadDropTargetBuilderProvider.overrideWithValue(drop.build),
            droppedPathClassifierProvider.overrideWithValue(classifier),
            transfersRepositoryProvider.overrideWithValue(transfers),
            demoDataEnabledProvider.overrideWithValue(false),
          ],
        );

        drop.drop(<String>[r'C:\docs\ok.pdf', r'C:\docs\bad.pdf']);
        await _pumpDrop(tester);
        expect(
          find.text('已添加 1 个上传任务，1 个失败：bad.pdf (无法读取本地文件)'),
          findsOneWidget,
        );
        expect(_uploadButtonEnabled(tester), isTrue);

        // All-failed result for the next drop.
        transfers.onUploadFiles = (List<String> _, String _) async =>
            const UploadFilesResult(
              createdTaskIds: <String>[],
              failures: <UploadFailure>[
                UploadFailure(
                  fileName: 'bad.pdf',
                  message: '无法读取本地文件',
                  code: 'invalid_argument',
                ),
              ],
            );
        drop.drop(<String>[r'C:\docs\bad.pdf']);
        await _pumpDrop(tester);
        expect(find.text('上传失败：bad.pdf (无法读取本地文件)'), findsOneWidget);
        expect(_uploadButtonEnabled(tester), isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'folder scan start failure from a drop shows the Core message',
      (tester) async {
        final _DropSpyTransfers transfers =
            _DropSpyTransfers(FakeBackend(latency: Duration.zero))
              ..onUploadFolder = (String _, String _) async {
                throw const CoreException(
                  code: 'invalid_argument',
                  message: '无法访问所拖入的文件夹：权限不足',
                  retryable: false,
                );
              };
        final _FakeDropRegion drop = _FakeDropRegion();
        final _FakePathClassifier classifier = _FakePathClassifier(
          <String, DroppedPathKind>{r'E:\受限目录': DroppedPathKind.directory},
        );
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 900),
          overrides: <Override>[
            uploadDropTargetBuilderProvider.overrideWithValue(drop.build),
            droppedPathClassifierProvider.overrideWithValue(classifier),
            transfersRepositoryProvider.overrideWithValue(transfers),
            demoDataEnabledProvider.overrideWithValue(false),
          ],
        );

        drop.drop(<String>[r'E:\受限目录']);
        await _pumpDrop(tester);
        expect(find.text('无法访问所拖入的文件夹：权限不足'), findsOneWidget);
        expect(transfers.folderCalls.single.remoteFolder, '/受限目录');
        expect(harness.container.read(uploadScansProvider), isEmpty);
        expect(_uploadButtonEnabled(tester), isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'search mode keeps the current folder as the drop target and overlay path',
      (tester) async {
        final _DropSpyTransfers transfers = _DropSpyTransfers(
          FakeBackend(latency: Duration.zero),
        );
        final _FakeDropRegion drop = _FakeDropRegion();
        final _FakePathClassifier classifier = _FakePathClassifier(
          <String, DroppedPathKind>{r'C:\x\found.txt': DroppedPathKind.file},
        );
        await pumpTestApp(
          tester,
          size: const Size(1440, 900),
          overrides: <Override>[
            uploadDropTargetBuilderProvider.overrideWithValue(drop.build),
            droppedPathClassifierProvider.overrideWithValue(classifier),
            transfersRepositoryProvider.overrideWithValue(transfers),
            demoDataEnabledProvider.overrideWithValue(false),
          ],
        );
        await _openWorkFolder(tester);

        await tester.enterText(find.byType(TextField).first, '规范');
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('files-clear-search')),
          findsOneWidget,
        );

        drop.enter();
        await tester.pump();
        expect(find.text('松开以上传到 /工作文档'), findsOneWidget);
        drop.drop(<String>[r'C:\x\found.txt']);
        await _pumpDrop(tester);
        expect(transfers.fileCalls.single.remoteDirectory, '/工作文档');
        expect(find.text('已添加 1 个上传任务'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('phone-width window also accepts desktop drops safely', (
      tester,
    ) async {
      final FakeBackend backend = FakeBackend(latency: Duration.zero);
      final _DropSpyTransfers transfers = _DropSpyTransfers(backend);
      final _FakeDropRegion drop = _FakeDropRegion();
      final _FakePathClassifier classifier = _FakePathClassifier(
        <String, DroppedPathKind>{r'C:\phone\a.txt': DroppedPathKind.file},
      );
      await pumpTestApp(
        tester,
        size: const Size(400, 860),
        overrides: <Override>[
          uploadDropTargetBuilderProvider.overrideWithValue(drop.build),
          droppedPathClassifierProvider.overrideWithValue(classifier),
          transfersRepositoryProvider.overrideWithValue(transfers),
          demoDataEnabledProvider.overrideWithValue(false),
        ],
      );

      expect(find.byKey(const ValueKey('files-drop-overlay')), findsNothing);
      drop.enter();
      await tester.pump();
      expect(find.byKey(const ValueKey('files-drop-overlay')), findsOneWidget);
      expect(find.text('松开以上传到 /'), findsOneWidget);
      drop.drop(<String>[r'C:\phone\a.txt']);
      await _pumpDrop(tester);

      expect(find.byKey(const ValueKey('files-drop-overlay')), findsNothing);
      expect(transfers.fileCalls.single.remoteDirectory, '/');
      expect(transfers.fileCalls.single.localPaths, <String>[
        r'C:\phone\a.txt',
      ]);
      expect(find.text('已添加 1 个上传任务'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
