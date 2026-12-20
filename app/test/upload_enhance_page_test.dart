import 'dart:async';

import 'package:baidupcs_app/app/router.dart';
import 'package:baidupcs_app/data/fake_auth_repository.dart';
import 'package:baidupcs_app/data/fake_backend.dart';
import 'package:baidupcs_app/data/fake_repositories.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/features/auth/auth_controller.dart';
import 'package:baidupcs_app/features/files/upload_file_picker.dart';
import 'package:baidupcs_app/features/transfers/transfers_controller.dart';
import 'package:baidupcs_app/features/transfers/upload_scan_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

const AuthUser _secondUser = AuthUser(
  uid: '200002',
  username: 'second_account',
  nickname: '二号账号',
);

class _FakeUploadPicker implements UploadFilePicker {
  _FakeUploadPicker({this.files = const <String>[], this.folder});

  final List<String> files;
  final String? folder;
  int pickFilesCalls = 0;
  int pickFolderCalls = 0;

  @override
  Future<List<String>> pickFiles() async {
    pickFilesCalls++;
    return files;
  }

  @override
  Future<String?> pickFolder() async {
    pickFolderCalls++;
    return folder;
  }
}

/// Scripted fake repository: scan status responses are consumed in order
/// (last response repeats); errors can be scripted as [CoreException]; cancel
/// can be held by a completer and failed with [cancelError]; clear calls can
/// be gated / failed and otherwise delegate to the FakeBackend.
class _ScriptedTransfersRepository extends FakeTransfersRepository {
  _ScriptedTransfersRepository(super.backend, {this.scanScript});

  final Map<String, List<Object>>? scanScript;
  final Map<String, int> _scanIndices = <String, int>{};
  int scanStatusCalls = 0;
  int cancelScanCalls = 0;
  int listCalls = 0;
  Completer<void>? cancelGate;
  Object? cancelError;
  Completer<void>? clearCompletedGate;
  Completer<void>? clearFailedGate;
  Object? clearCompletedError;
  Object? clearFailedError;
  int clearCompletedCalls = 0;
  int clearFailedCalls = 0;

  @override
  Future<List<TransferTask>> list(TransferKind kind) {
    if (kind == TransferKind.upload) listCalls++;
    return super.list(kind);
  }

  @override
  Future<UploadScanStatus> getScanStatus({required String scanTaskId}) async {
    scanStatusCalls++;
    final Map<String, List<Object>>? script = scanScript;
    if (script == null) {
      return super.getScanStatus(scanTaskId: scanTaskId);
    }
    final List<Object> responses = script[scanTaskId] ?? const <Object>[];
    if (responses.isEmpty) {
      throw CoreException(
        code: 'not_found',
        message: '扫描任务不存在: $scanTaskId',
        retryable: false,
      );
    }
    final int index = _scanIndices[scanTaskId] ?? 0;
    _scanIndices[scanTaskId] = index + 1;
    final Object response =
        responses[index < responses.length ? index : responses.length - 1];
    if (response is CoreException) throw response;
    if (response is Error) throw response;
    return response as UploadScanStatus;
  }

  @override
  Future<void> cancelScan({required String scanTaskId}) async {
    cancelScanCalls++;
    final Completer<void>? gate = cancelGate;
    if (gate != null) await gate.future;
    final Object? failure = cancelError;
    if (failure != null) throw failure;
    return super.cancelScan(scanTaskId: scanTaskId);
  }

  @override
  Future<int> clearCompletedUploads() async {
    clearCompletedCalls++;
    final Completer<void>? gate = clearCompletedGate;
    if (gate != null) await gate.future;
    final Object? failure = clearCompletedError;
    if (failure != null) throw failure;
    return super.clearCompletedUploads();
  }

  @override
  Future<int> clearFailedUploads() async {
    clearFailedCalls++;
    final Completer<void>? gate = clearFailedGate;
    if (gate != null) await gate.future;
    final Object? failure = clearFailedError;
    if (failure != null) throw failure;
    return super.clearFailedUploads();
  }
}

UploadScanStatus _scan(
  String id, {
  String status = 'scanning',
  int scanned = 0,
  int created = 0,
  int skipped = 0,
  int size = 1024,
}) {
  return UploadScanStatus(
    scanTaskId: id,
    status: status,
    scannedFiles: scanned,
    createdTasks: created,
    skippedDuplicates: skipped,
    totalSize: size,
  );
}

CoreException _coreError(String message, {String code = 'internal'}) {
  return CoreException(code: code, message: message, retryable: false);
}

bool _optionSelected(WidgetTester tester, String key) {
  return tester.widget<ChoiceChip>(find.byKey(ValueKey<String>(key))).selected;
}

Future<void> _openUploadSheet(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey<String>('files-upload-button')));
  await tester.pumpAndSettle();
  expect(
    find.byKey(const ValueKey<String>('upload-options-section')),
    findsOneWidget,
  );
}

Future<void> _chooseSource(WidgetTester tester, String key) async {
  final Finder tile = find.byKey(ValueKey<String>(key));
  await tester.ensureVisible(tile);
  await tester.pumpAndSettle();
  await tester.tap(tile);
}

Future<void> _pumpMillis(WidgetTester tester, int ms) async {
  await tester.pump(Duration(milliseconds: ms));
  await tester.pump();
}

void main() {
  group('Upload options sheet', () {
    testWidgets(
      'desktop: options default to global/off; toggling encrypt/conflict/skip is forwarded to enqueueUploadFiles and remembered on reopen',
      (tester) async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        final FakeTransfersRepository transfers = FakeTransfersRepository(
          backend,
        );
        final _FakeUploadPicker picker = _FakeUploadPicker(
          files: <String>[r'C:\Users\demo\报告.pdf', r'D:\设计\封面.png'],
        );
        await pumpTestApp(
          tester,
          size: const Size(1440, 1000),
          overrides: <Override>[
            uploadFilePickerProvider.overrideWithValue(picker),
            transfersRepositoryProvider.overrideWithValue(transfers),
          ],
        );
        await _openUploadSheet(tester);
        expect(find.text('上传选项'), findsOneWidget);
        expect(
          tester
              .widget<Switch>(
                find.byKey(
                  const ValueKey<String>('upload-option-encrypt-switch'),
                ),
              )
              .value,
          isFalse,
        );
        expect(
          _optionSelected(tester, 'upload-option-conflict-global'),
          isTrue,
        );
        expect(
          _optionSelected(tester, 'upload-option-skip-rapid-global'),
          isTrue,
        );
        for (final String key in <String>[
          'upload-option-conflict-smart_dedup',
          'upload-option-conflict-auto_rename',
          'upload-option-conflict-overwrite',
          'upload-option-skip-rapid-true',
          'upload-option-skip-rapid-false',
        ]) {
          expect(
            find.byKey(ValueKey<String>(key)),
            findsOneWidget,
            reason: key,
          );
        }
        await tester.tap(
          find.byKey(const ValueKey<String>('upload-option-encrypt-switch')),
        );
        await tester.tap(
          find.byKey(
            const ValueKey<String>('upload-option-conflict-auto_rename'),
          ),
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('upload-option-skip-rapid-true')),
        );
        await tester.pump();
        expect(
          tester
              .widget<Switch>(
                find.byKey(
                  const ValueKey<String>('upload-option-encrypt-switch'),
                ),
              )
              .value,
          isTrue,
        );
        expect(
          _optionSelected(tester, 'upload-option-conflict-auto_rename'),
          isTrue,
        );
        expect(
          _optionSelected(tester, 'upload-option-skip-rapid-true'),
          isTrue,
        );
        await _chooseSource(tester, 'upload-source-files');
        await tester.pumpAndSettle();
        expect(backend.uploadFileEnqueueCalls, hasLength(1));
        final FakeUploadFileEnqueueCall call =
            backend.uploadFileEnqueueCalls.single;
        expect(call.localPaths, <String>[
          r'C:\Users\demo\报告.pdf',
          r'D:\设计\封面.png',
        ]);
        expect(call.remoteDirectory, '/');
        expect(call.encrypt, isTrue);
        expect(call.conflictStrategy, 'auto_rename');
        expect(call.skipRapidUpload, isTrue);
        expect(find.text('已添加 2 个上传任务'), findsOneWidget);

        // Reopen the sheet: last choices are remembered in page state.
        await _openUploadSheet(tester);
        expect(
          tester
              .widget<Switch>(
                find.byKey(
                  const ValueKey<String>('upload-option-encrypt-switch'),
                ),
              )
              .value,
          isTrue,
        );
        expect(
          _optionSelected(tester, 'upload-option-conflict-auto_rename'),
          isTrue,
        );
        expect(
          _optionSelected(tester, 'upload-option-skip-rapid-true'),
          isTrue,
        );
        await tester.tap(
          find.byKey(
            const ValueKey<String>('upload-option-conflict-overwrite'),
          ),
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('upload-option-skip-rapid-false')),
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('upload-option-encrypt-switch')),
        );
        await tester.pump();
        await _chooseSource(tester, 'upload-source-files');
        await tester.pumpAndSettle();
        expect(backend.uploadFileEnqueueCalls.last.encrypt, isFalse);
        expect(
          backend.uploadFileEnqueueCalls.last.conflictStrategy,
          'overwrite',
        );
        expect(backend.uploadFileEnqueueCalls.last.skipRapidUpload, isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'folder upload shares the same options: forwarded to enqueueFolderUpload, starts polling and shows scan tracker on Uploads tab',
      (tester) async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        final _ScriptedTransfersRepository transfers =
            _ScriptedTransfersRepository(
              backend,
              scanScript: <String, List<Object>>{
                'scan-local-100': <Object>[
                  _scan(
                    'scan-local-100',
                    scanned: 4,
                    created: 2,
                    skipped: 1,
                    size: 2048,
                  ),
                ],
              },
            );
        final _FakeUploadPicker picker = _FakeUploadPicker(
          folder: r'D:\素材\加密相册',
        );
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1000),
          overrides: <Override>[
            uploadFilePickerProvider.overrideWithValue(picker),
            transfersRepositoryProvider.overrideWithValue(transfers),
            uploadScanPollIntervalProvider.overrideWithValue(
              const Duration(milliseconds: 50),
            ),
          ],
        );
        await _openUploadSheet(tester);
        await tester.tap(
          find.byKey(const ValueKey<String>('upload-option-encrypt-switch')),
        );
        await tester.tap(
          find.byKey(
            const ValueKey<String>('upload-option-conflict-smart_dedup'),
          ),
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('upload-option-skip-rapid-false')),
        );
        await tester.pump();
        await _chooseSource(tester, 'upload-source-folder');
        for (int i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 1));
        }
        expect(picker.pickFolderCalls, 1);
        expect(backend.uploadFolderEnqueueCalls, hasLength(1));
        final FakeUploadFolderEnqueueCall call =
            backend.uploadFolderEnqueueCalls.single;
        expect(call.localFolder, r'D:\素材\加密相册');
        expect(call.remoteFolder, '/加密相册');
        expect(call.encrypt, isTrue);
        expect(call.conflictStrategy, 'smart_dedup');
        expect(call.skipRapidUpload, isFalse);
        expect(find.textContaining('已开始扫描文件夹「加密相册」'), findsOneWidget);
        expect(transfers.scanStatusCalls, 1);

        // Navigate to Uploads tab without advancing the 50ms poll timer.
        harness.container.read(routerProvider).go('/transfers/uploads');
        await _pumpMillis(tester, 1);
        expect(
          find.byKey(const ValueKey<String>('upload-scan-card-scan-local-100')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(
                  const ValueKey<String>('upload-scan-progress-scan-local-100'),
                ),
              )
              .data,
          contains('已扫描 4 个文件，已创建 2 个任务，跳过 1 个重复'),
        );
        // Cancel/dismiss it so no spinner/timer remains; state cleanup verified
        // in dedicated scan tests.
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'phone 400x860: upload options sheet fits, choices work and upload succeeds without overflow',
      (tester) async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        final FakeTransfersRepository transfers = FakeTransfersRepository(
          backend,
        );
        final _FakeUploadPicker picker = _FakeUploadPicker(
          files: <String>[r'C:\Users\me\mobile-secret.txt'],
        );
        await pumpTestApp(
          tester,
          size: const Size(400, 860),
          overrides: <Override>[
            uploadFilePickerProvider.overrideWithValue(picker),
            transfersRepositoryProvider.overrideWithValue(transfers),
          ],
        );
        await _openUploadSheet(tester);
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey<String>('upload-options-section')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('upload-option-encrypt-switch')),
        );
        await tester.tap(
          find.byKey(
            const ValueKey<String>('upload-option-conflict-overwrite'),
          ),
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('upload-option-skip-rapid-false')),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        await _chooseSource(tester, 'upload-source-files');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final FakeUploadFileEnqueueCall call =
            backend.uploadFileEnqueueCalls.single;
        expect(call.encrypt, isTrue);
        expect(call.conflictStrategy, 'overwrite');
        expect(call.skipRapidUpload, isFalse);
        expect(find.text('已添加 1 个上传任务'), findsOneWidget);
        expect(find.byType(NavigationBar), findsOneWidget);
      },
    );
  });

  group('UploadScanController unit behaviour', () {
    ProviderContainer makeContainer(_ScriptedTransfersRepository repo) {
      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          transfersRepositoryProvider.overrideWithValue(repo),
          uploadScanPollIntervalProvider.overrideWithValue(
            const Duration(milliseconds: 50),
          ),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    testWidgets(
      'tracks multiple scans independently, terminal status refreshes uploads and stops only that scan',
      (tester) async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        final _ScriptedTransfersRepository repo = _ScriptedTransfersRepository(
          backend,
          scanScript: <String, List<Object>>{
            's1': <Object>[
              _scan('s1', scanned: 2, created: 1, size: 100),
              _scan(
                's1',
                status: 'completed',
                scanned: 9,
                created: 7,
                skipped: 2,
                size: 500,
              ),
            ],
            's2': <Object>[
              _scan('s2', scanned: 1, created: 0, size: 10),
              _scan('s2', scanned: 4, created: 2, skipped: 1, size: 80),
              _scan(
                's2',
                status: 'completed',
                scanned: 5,
                created: 3,
                skipped: 1,
                size: 90,
              ),
            ],
          },
        );
        final ProviderContainer container = makeContainer(repo);
        final sub = container.listen(uploadScansProvider, (_, _) {});
        addTearDown(sub.close);
        // Observe the upload list so terminal invalidation actually reloads it.
        final transferSub = container.listen(
          transferListProvider(TransferKind.upload),
          (_, _) {},
        );
        addTearDown(transferSub.close);
        UploadScanController controller() =>
            container.read(uploadScansProvider.notifier);
        controller().startScan(
          scanTaskId: 's1',
          folderName: '相册一',
          remoteFolder: '/相册一',
        );
        await tester.pump();
        controller().startScan(
          scanTaskId: 's2',
          folderName: '相册二',
          remoteFolder: '/相册二',
        );
        await tester.pump();
        List<UploadScanItem> items() => container.read(uploadScansProvider);
        expect(items().map((e) => e.scanTaskId), <String>['s2', 's1']);
        expect(items().first.scannedFiles, 1);
        expect(items().last.scannedFiles, 2);
        expect(repo.scanStatusCalls, 2);
        final int listBefore = repo.listCalls;

        await _pumpMillis(tester, 50);
        expect(repo.scanStatusCalls, 4);
        expect(
          items().firstWhere((e) => e.scanTaskId == 's1').phase,
          UploadScanPhase.completed,
        );
        expect(items().firstWhere((e) => e.scanTaskId == 's1').scannedFiles, 9);
        expect(
          items().firstWhere((e) => e.scanTaskId == 's2').phase,
          UploadScanPhase.scanning,
        );
        // Completed s1 refreshed the upload list; s2 keeps polling.
        expect(repo.listCalls, greaterThan(listBefore));
        await _pumpMillis(tester, 50);
        expect(
          repo.scanStatusCalls,
          5,
          reason: 'only s2 polls after s1 completed',
        );
        expect(
          items().firstWhere((e) => e.scanTaskId == 's2').phase,
          UploadScanPhase.completed,
        );
        final int callsAtEnd = repo.scanStatusCalls;
        await _pumpMillis(tester, 300);
        expect(repo.scanStatusCalls, callsAtEnd, reason: 'all scans terminal');
        controller().dismissScan('s1');
        await tester.pump();
        expect(items().map((e) => e.scanTaskId), <String>['s2']);
      },
    );

    testWidgets(
      'unknown status keeps polling up to 3 polls then stops; consecutive polling failures stop at 3 with error/retry; disposal cancels timer',
      (tester) async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        final _ScriptedTransfersRepository repo = _ScriptedTransfersRepository(
          backend,
          scanScript: <String, List<Object>>{
            'unknown': <Object>[
              _scan('unknown', status: 'future_state_a'),
              _scan('unknown', status: 'future_state_b'),
              _scan('unknown', status: 'future_state_c'),
            ],
            'flaky': <Object>[
              _coreError('扫描状态接口超时'),
              _coreError('扫描状态接口超时'),
              _coreError('扫描状态接口超时'),
              _coreError('第四次错误'),
              _coreError('第五次错误'),
              _coreError('第六次错误'),
              _scan('flaky', status: 'completed', scanned: 3, created: 2),
            ],
          },
        );
        final ProviderContainer container = makeContainer(repo);
        final sub = container.listen(uploadScansProvider, (_, _) {});
        addTearDown(sub.close);
        final UploadScanController controller = container.read(
          uploadScansProvider.notifier,
        );
        List<UploadScanItem> items() => container.read(uploadScansProvider);
        UploadScanItem item(String id) =>
            items().firstWhere((e) => e.scanTaskId == id);

        controller.startScan(
          scanTaskId: 'unknown',
          folderName: '未知状态',
          remoteFolder: '/未知',
        );
        await tester.pump();
        expect(item('unknown').phase, UploadScanPhase.scanning);
        expect(item('unknown').rawStatus, 'future_state_a');
        await _pumpMillis(tester, 50);
        expect(item('unknown').phase, UploadScanPhase.scanning);
        expect(item('unknown').rawStatus, 'future_state_b');
        await _pumpMillis(tester, 50);
        expect(item('unknown').phase, UploadScanPhase.error);
        expect(item('unknown').errorMessage, isNull);
        expect(item('unknown').rawStatus, 'future_state_c');
        expect(item('unknown').canCancel, isTrue);
        expect(repo.scanStatusCalls, 3);
        await _pumpMillis(tester, 300);
        expect(
          repo.scanStatusCalls,
          3,
          reason: 'unknown status bounded at 3 polls',
        );

        controller.startScan(
          scanTaskId: 'flaky',
          folderName: '重试扫描',
          remoteFolder: '/重试',
        );
        await tester.pump();
        expect(item('flaky').phase, UploadScanPhase.scanning);
        expect(item('flaky').errorMessage, '扫描状态接口超时');
        await _pumpMillis(tester, 50);
        expect(item('flaky').phase, UploadScanPhase.scanning);
        expect(item('flaky').errorMessage, '扫描状态接口超时');
        await _pumpMillis(tester, 50);
        expect(item('flaky').phase, UploadScanPhase.error);
        expect(item('flaky').errorMessage, '扫描状态接口超时');
        expect(item('flaky').canRetry, isTrue);
        expect(item('flaky').canCancel, isTrue);
        expect(repo.scanStatusCalls, 6);
        await _pumpMillis(tester, 300);
        expect(
          repo.scanStatusCalls,
          6,
          reason: 'polling stopped after 3 failures',
        );

        // Retry starts a fresh failure budget; another 3 errors stop again.
        controller.retryScan('flaky');
        await tester.pump();
        expect(item('flaky').phase, UploadScanPhase.scanning);
        expect(item('flaky').errorMessage, '第四次错误');
        await _pumpMillis(tester, 50);
        await _pumpMillis(tester, 50);
        expect(item('flaky').phase, UploadScanPhase.error);
        expect(item('flaky').errorMessage, '第六次错误');
        expect(repo.scanStatusCalls, 9);
        // Retry again reaches the scripted completed status.
        controller.retryScan('flaky');
        await tester.pump();
        await tester.pump();
        expect(item('flaky').phase, UploadScanPhase.completed);
        expect(item('flaky').scannedFiles, 3);
        expect(item('flaky').createdTasks, 2);
        expect(repo.scanStatusCalls, 10);
        final int callsAtEnd = repo.scanStatusCalls;

        // A fresh active scan + container disposal cancels its timer forever.
        final _ScriptedTransfersRepository secondRepo =
            _ScriptedTransfersRepository(
              backend,
              scanScript: <String, List<Object>>{
                'disposed': <Object>[_scan('disposed')],
              },
            );
        final ProviderContainer second = makeContainer(secondRepo);
        final sub2 = second.listen(uploadScansProvider, (_, _) {});
        second
            .read(uploadScansProvider.notifier)
            .startScan(
              scanTaskId: 'disposed',
              folderName: '销毁',
              remoteFolder: '/销毁',
            );
        await tester.pump();
        expect(secondRepo.scanStatusCalls, 1);
        sub2.close();
        second.dispose();
        await _pumpMillis(tester, 300);
        expect(secondRepo.scanStatusCalls, 1);
        expect(repo.scanStatusCalls, callsAtEnd);
      },
    );

    testWidgets(
      'cancelScan marks cancelling, success marks cancelled and stops polling; failure rethrows, keeps scanning with Core error and timer continues; dismiss rules',
      (tester) async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        final _ScriptedTransfersRepository repo = _ScriptedTransfersRepository(
          backend,
          scanScript: <String, List<Object>>{
            's1': <Object>[_scan('s1', scanned: 1)],
            's2': <Object>[_scan('s2', scanned: 2)],
          },
        );
        backend.setScanStatus(_scan('s1'));
        backend.setScanStatus(_scan('s2'));
        repo.cancelGate = Completer<void>();
        final ProviderContainer container = makeContainer(repo);
        final sub = container.listen(uploadScansProvider, (_, _) {});
        addTearDown(sub.close);
        final UploadScanController controller = container.read(
          uploadScansProvider.notifier,
        );
        List<UploadScanItem> items() => container.read(uploadScansProvider);
        UploadScanItem item(String id) =>
            items().firstWhere((e) => e.scanTaskId == id);

        controller.startScan(
          scanTaskId: 's1',
          folderName: '一',
          remoteFolder: '/一',
        );
        await tester.pump();
        expect(repo.scanStatusCalls, 1);
        unawaited(controller.cancelScan('s1'));
        await tester.pump();
        expect(item('s1').cancelling, isTrue);
        // Duplicate cancel while in flight is ignored.
        unawaited(controller.cancelScan('s1'));
        await tester.pump();
        expect(repo.cancelScanCalls, 1);
        expect(item('s1').canDismiss, isFalse);
        repo.cancelGate!.complete();
        await _pumpMillis(tester, 1);
        await _pumpMillis(tester, 1);
        expect(item('s1').phase, UploadScanPhase.cancelled);
        expect(item('s1').cancelling, isFalse);
        expect(item('s1').rawStatus, 'cancelled');
        final int callsAfterCancel = repo.scanStatusCalls;
        await _pumpMillis(tester, 300);
        expect(
          repo.scanStatusCalls,
          callsAfterCancel,
          reason: 'cancelled scan never polls again',
        );
        expect(item('s1').canCancel, isFalse);
        expect(item('s1').canDismiss, isTrue);
        controller.dismissScan('s1');
        await tester.pump();
        expect(items().where((e) => e.scanTaskId == 's1'), isEmpty);

        // Failure path: keeps scanning, exposes Core message and keeps timer.
        repo
          ..cancelGate = null
          ..cancelError = _coreError('取消扫描失败: 扫描已结束', code: 'conflict');
        controller.startScan(
          scanTaskId: 's2',
          folderName: '二',
          remoteFolder: '/二',
        );
        await tester.pump();
        final int callsBeforeFail = repo.scanStatusCalls;
        Object? cancelFailure;
        unawaited(
          controller
              .cancelScan('s2')
              .then<void>(
                (_) {},
                onError: (Object error) {
                  cancelFailure = error;
                },
              ),
        );
        await tester.pump();
        await tester.pump();
        expect(
          cancelFailure,
          isA<CoreException>()
              .having((CoreException e) => e.code, 'code', 'conflict')
              .having(
                (CoreException e) => e.message,
                'message',
                '取消扫描失败: 扫描已结束',
              ),
        );
        expect(item('s2').phase, UploadScanPhase.scanning);
        expect(item('s2').cancelling, isFalse);
        expect(item('s2').errorMessage, '取消扫描失败: 扫描已结束');
        expect(item('s2').canCancel, isTrue);
        controller.dismissScan('s2');
        await tester.pump();
        expect(
          items().where((e) => e.scanTaskId == 's2'),
          hasLength(1),
          reason: 'active scans cannot be dismissed',
        );
        await _pumpMillis(tester, 50);
        expect(
          repo.scanStatusCalls,
          greaterThan(callsBeforeFail),
          reason: 'polling continues after failed cancel',
        );
        // Clean terminal state, then dismiss works and no timers remain.
        repo.cancelError = null;
        unawaited(controller.cancelScan('s2'));
        await _pumpMillis(tester, 1);
        await _pumpMillis(tester, 1);
        expect(item('s2').phase, UploadScanPhase.cancelled);
        controller.dismissScan('s2');
        await tester.pump();
        expect(items(), isEmpty);
      },
    );
  });

  group('Scan banner UI', () {
    testWidgets(
      'Uploads tab shows scan progress counts, stops polling at completed and refreshes list; result card can be dismissed',
      (tester) async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        final _ScriptedTransfersRepository repo = _ScriptedTransfersRepository(
          backend,
          scanScript: <String, List<Object>>{
            'ui-scan': <Object>[
              _scan('ui-scan', scanned: 4, created: 2, skipped: 1, size: 2048),
              _scan('ui-scan', scanned: 10, created: 6, skipped: 3, size: 4096),
              _scan(
                'ui-scan',
                status: 'completed',
                scanned: 12,
                created: 8,
                skipped: 3,
                size: 8192,
              ),
            ],
          },
        );
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1000),
          overrides: <Override>[
            transfersRepositoryProvider.overrideWithValue(repo),
            uploadScanPollIntervalProvider.overrideWithValue(
              const Duration(milliseconds: 50),
            ),
          ],
        );
        await goTo(tester, harness, '/transfers/uploads');
        final int listBeforeScan = repo.listCalls;
        harness.container
            .read(uploadScansProvider.notifier)
            .startScan(
              scanTaskId: 'ui-scan',
              folderName: '发布会素材',
              remoteFolder: '/工作文档/发布会素材',
            );
        await tester.pump();
        await tester.pump();
        expect(
          find.byKey(const ValueKey<String>('upload-scan-card-ui-scan')),
          findsOneWidget,
        );
        expect(find.text('发布会素材'), findsOneWidget);
        expect(find.text('目标：/工作文档/发布会素材'), findsOneWidget);
        final Text first = tester.widget<Text>(
          find.byKey(const ValueKey<String>('upload-scan-progress-ui-scan')),
        );
        expect(first.data, contains('正在扫描… 已扫描 4 个文件，已创建 2 个任务，跳过 1 个重复'));
        expect(
          find.byKey(const ValueKey<String>('upload-scan-cancel-ui-scan')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('upload-scan-dismiss-ui-scan')),
          findsNothing,
        );
        expect(repo.scanStatusCalls, 1);

        await _pumpMillis(tester, 50);
        final Text second = tester.widget<Text>(
          find.byKey(const ValueKey<String>('upload-scan-progress-ui-scan')),
        );
        expect(second.data, contains('已扫描 10 个文件，已创建 6 个任务，跳过 3 个重复'));
        expect(repo.scanStatusCalls, 2);
        await _pumpMillis(tester, 50);
        // Terminal → result card replaces spinner and list refresh is requested.
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('upload-scan-progress-ui-scan')),
          findsNothing,
        );
        final Text result = tester.widget<Text>(
          find.byKey(const ValueKey<String>('upload-scan-result-ui-scan')),
        );
        expect(result.data, contains('扫描完成：共 12 个文件，已创建 8 个任务，跳过 3 个重复'));
        expect(
          find.byKey(const ValueKey<String>('upload-scan-cancel-ui-scan')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('upload-scan-dismiss-ui-scan')),
          findsOneWidget,
        );
        expect(repo.listCalls, greaterThan(listBeforeScan));
        final int callsAtComplete = repo.scanStatusCalls;
        await _pumpMillis(tester, 300);
        expect(repo.scanStatusCalls, callsAtComplete);
        await tester.tap(
          find.byKey(const ValueKey<String>('upload-scan-dismiss-ui-scan')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('upload-scan-card-ui-scan')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'polling failures show warning then error card with retry/cancel; retry resumes to completion',
      (tester) async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        final _ScriptedTransfersRepository repo = _ScriptedTransfersRepository(
          backend,
          scanScript: <String, List<Object>>{
            'flaky-ui': <Object>[
              _coreError('读取扫描进度失败: 网络超时'),
              _coreError('读取扫描进度失败: 网络超时'),
              _coreError('读取扫描进度失败: 网络超时'),
              _scan(
                'flaky-ui',
                status: 'completed',
                scanned: 6,
                created: 4,
                skipped: 1,
                size: 2048,
              ),
            ],
          },
        );
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1000),
          overrides: <Override>[
            transfersRepositoryProvider.overrideWithValue(repo),
            uploadScanPollIntervalProvider.overrideWithValue(
              const Duration(milliseconds: 50),
            ),
          ],
        );
        await goTo(tester, harness, '/transfers/uploads');
        harness.container
            .read(uploadScansProvider.notifier)
            .startScan(
              scanTaskId: 'flaky-ui',
              folderName: '失败重试',
              remoteFolder: '/失败重试',
            );
        await tester.pump();
        await tester.pump();
        expect(
          find.byKey(const ValueKey<String>('upload-scan-warning-flaky-ui')),
          findsOneWidget,
        );
        expect(find.text('读取扫描进度失败: 网络超时'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('upload-scan-cancel-flaky-ui')),
          findsOneWidget,
        );
        await _pumpMillis(tester, 50);
        expect(
          find.byKey(const ValueKey<String>('upload-scan-warning-flaky-ui')),
          findsOneWidget,
        );
        await _pumpMillis(tester, 50);
        // Third consecutive failure → error phase, polling stops, retry+cancel.
        expect(
          find.byKey(const ValueKey<String>('upload-scan-error-flaky-ui')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(
                  const ValueKey<String>('upload-scan-error-flaky-ui'),
                ),
              )
              .data,
          '读取扫描进度失败: 网络超时',
        );
        expect(
          find.byKey(const ValueKey<String>('upload-scan-retry-flaky-ui')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('upload-scan-cancel-flaky-ui')),
          findsOneWidget,
        );
        expect(repo.scanStatusCalls, 3);
        await _pumpMillis(tester, 300);
        expect(repo.scanStatusCalls, 3);
        await tester.tap(
          find.byKey(const ValueKey<String>('upload-scan-retry-flaky-ui')),
        );
        await tester.pump();
        await tester.pump();
        expect(repo.scanStatusCalls, 4);
        expect(
          find.byKey(const ValueKey<String>('upload-scan-progress-flaky-ui')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('upload-scan-result-flaky-ui')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(
                  const ValueKey<String>('upload-scan-result-flaky-ui'),
                ),
              )
              .data,
          contains('已创建 4 个任务'),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'banner cancel shows loading/prevents duplicates, success marks cancelled and stops polling; failure shows Core message and keeps scanning card',
      (tester) async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        final _ScriptedTransfersRepository repo = _ScriptedTransfersRepository(
          backend,
          scanScript: <String, List<Object>>{
            'cancel-ui': <Object>[_scan('cancel-ui', scanned: 2, created: 1)],
          },
        );
        backend.setScanStatus(_scan('cancel-ui'));
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1000),
          overrides: <Override>[
            transfersRepositoryProvider.overrideWithValue(repo),
            uploadScanPollIntervalProvider.overrideWithValue(
              const Duration(milliseconds: 50),
            ),
          ],
        );
        await goTo(tester, harness, '/transfers/uploads');
        repo.cancelGate = Completer<void>();
        harness.container
            .read(uploadScansProvider.notifier)
            .startScan(
              scanTaskId: 'cancel-ui',
              folderName: '可取消扫描',
              remoteFolder: '/可取消',
            );
        await tester.pump();
        await tester.pump();
        final Finder cancelButton = find.byKey(
          const ValueKey<String>('upload-scan-cancel-cancel-ui'),
        );
        final int listBefore = repo.listCalls;
        await tester.tap(cancelButton);
        await tester.pump();
        expect(repo.cancelScanCalls, 1);
        expect(tester.widget<TextButton>(cancelButton).onPressed, isNull);
        expect(find.text('正在取消…'), findsOneWidget);
        expect(
          find.descendant(
            of: cancelButton,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        await tester.tap(cancelButton, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 10));
        expect(repo.cancelScanCalls, 1);
        repo.cancelGate!.complete();
        await _pumpMillis(tester, 1);
        await _pumpMillis(tester, 1);
        await _pumpMillis(tester, 1);
        expect(
          find.byKey(const ValueKey<String>('upload-scan-result-cancel-ui')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(
                  const ValueKey<String>('upload-scan-result-cancel-ui'),
                ),
              )
              .data,
          '扫描已取消，已创建的任务不受影响',
        );
        expect(
          find.byKey(const ValueKey<String>('upload-scan-cancel-cancel-ui')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('upload-scan-dismiss-cancel-ui')),
          findsOneWidget,
        );
        expect(find.text('已取消扫描'), findsOneWidget);
        expect(repo.listCalls, greaterThan(listBefore));
        final int callsAtCancel = repo.scanStatusCalls;
        await _pumpMillis(tester, 300);
        expect(repo.scanStatusCalls, callsAtCancel);
        await tester.tap(
          find.byKey(const ValueKey<String>('upload-scan-dismiss-cancel-ui')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('upload-scan-card-cancel-ui')),
          findsNothing,
        );

        // Failure path on a fresh scan.
        repo
          ..cancelGate = null
          ..cancelError = _coreError('取消扫描失败: 扫描已经结束', code: 'conflict');
        harness.container
            .read(uploadScansProvider.notifier)
            .startScan(
              scanTaskId: 'cancel-ui',
              folderName: '取消失败扫描',
              remoteFolder: '/取消失败',
            );
        await tester.pump();
        await tester.pump();
        final Finder cancelButton2 = find.byKey(
          const ValueKey<String>('upload-scan-cancel-cancel-ui'),
        );
        await tester.tap(cancelButton2);
        await tester.pump();
        await tester.pump();
        expect(repo.cancelScanCalls, 2);
        expect(find.text('取消扫描失败: 扫描已经结束'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('upload-scan-card-cancel-ui')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('upload-scan-progress-cancel-ui')),
          findsOneWidget,
        );
        expect(tester.widget<TextButton>(cancelButton2).onPressed, isNotNull);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Upload cleanup and badges', () {
    testWidgets(
      'upload tab cleanup requires confirm, shows pending/duplicate guard, success count + refresh; failure keeps list and shows Core message; badges shown on cards',
      (tester) async {
        const TransferTask failed = TransferTask(
          id: 'up-failed-extra',
          name: '失败的加密上传.bin',
          kind: TransferKind.upload,
          status: TransferStatus.failed,
          bytesDone: 0,
          bytesTotal: 100,
          speedBytesPerSecond: 0,
          location: '/资料',
          errorMessage: '上传失败',
          encryptEnabled: true,
        );
        const TransferTask rapid = TransferTask(
          id: 'up-rapid-extra',
          name: '秒传完成.bin',
          kind: TransferKind.upload,
          status: TransferStatus.completed,
          bytesDone: 100,
          bytesTotal: 100,
          speedBytesPerSecond: 0,
          location: '/资料',
          isRapidUpload: true,
        );
        final FakeBackend backend = FakeBackend(
          latency: Duration.zero,
          extraTasks: const <TransferTask>[failed, rapid],
        );
        final _ScriptedTransfersRepository repo = _ScriptedTransfersRepository(
          backend,
        );
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1100),
          overrides: <Override>[
            transfersRepositoryProvider.overrideWithValue(repo),
          ],
        );
        await goTo(tester, harness, '/transfers/uploads');
        expect(
          find.byKey(
            const ValueKey<String>('transfer-rapid-badge-up-rapid-extra'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(
              const ValueKey<String>('transfer-rapid-badge-up-rapid-extra'),
            ),
            matching: find.text('秒传'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(
            const ValueKey<String>('transfer-encrypt-badge-up-rapid-extra'),
          ),
          findsNothing,
        );
        expect(
          find.byKey(
            const ValueKey<String>('transfer-encrypt-badge-up-failed-extra'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(
              const ValueKey<String>('transfer-encrypt-badge-up-failed-extra'),
            ),
            matching: find.text('加密'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-rapid-badge-up-1')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-encrypt-badge-up-1')),
          findsNothing,
        );
        final Finder clearCompleted = find.byKey(
          const ValueKey<String>('upload-clear-completed-button'),
        );
        final Finder clearFailed = find.byKey(
          const ValueKey<String>('upload-clear-failed-button'),
        );
        expect(
          tester.widget<OutlinedButton>(clearCompleted).onPressed,
          isNotNull,
        );
        expect(tester.widget<OutlinedButton>(clearFailed).onPressed, isNotNull);

        // Dismiss confirmation keeps tasks and makes no repo call.
        await tester.tap(clearCompleted);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('upload-clear-dialog')),
          findsOneWidget,
        );
        expect(find.text('清理已完成的上传任务？'), findsOneWidget);
        expect(find.textContaining('2 个已完成任务记录'), findsOneWidget);
        expect(find.textContaining('不会删除本地文件或网盘中的文件'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey<String>('upload-clear-dismiss')),
        );
        await tester.pumpAndSettle();
        expect(repo.clearCompletedCalls, 0);
        expect(
          find.byKey(const ValueKey<String>('transfer-task-up-rapid-extra')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-task-up-4')),
          findsOneWidget,
        );

        // Confirm with a gated clear: pending disables both and ignores duplicate.
        repo.clearCompletedGate = Completer<void>();
        await tester.tap(clearCompleted);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('upload-clear-confirm')),
        );
        await tester.pump();
        expect(repo.clearCompletedCalls, 1);
        expect(tester.widget<OutlinedButton>(clearCompleted).onPressed, isNull);
        expect(tester.widget<OutlinedButton>(clearFailed).onPressed, isNull);
        expect(find.text('正在清理…'), findsOneWidget);
        expect(
          find.descendant(
            of: clearCompleted,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        await tester.tap(clearCompleted, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 10));
        expect(repo.clearCompletedCalls, 1);
        repo.clearCompletedGate!.complete();
        await tester.pumpAndSettle();
        expect(find.text('已清理 2 个已完成的上传任务记录'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('transfer-task-up-rapid-extra')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-task-up-4')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('transfer-task-up-1')),
          findsOneWidget,
        );
        expect(tester.widget<OutlinedButton>(clearCompleted).onPressed, isNull);
        expect(tester.widget<OutlinedButton>(clearFailed).onPressed, isNotNull);

        // Failure keeps list + shows Core message, button re-enabled for retry.
        repo
          ..clearCompletedGate = null
          ..clearFailedError = _coreError('清理上传任务失败: 上传管理器不可用');
        await tester.tap(clearFailed);
        await tester.pumpAndSettle();
        expect(find.text('清理失败的上传任务？'), findsOneWidget);
        expect(find.textContaining('1 个失败任务记录'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey<String>('upload-clear-confirm')),
        );
        await tester.pumpAndSettle();
        expect(repo.clearFailedCalls, 1);
        expect(find.text('清理上传任务失败: 上传管理器不可用'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('transfer-task-up-failed-extra')),
          findsOneWidget,
        );
        expect(tester.widget<OutlinedButton>(clearFailed).onPressed, isNotNull);

        repo.clearFailedError = null;
        await tester.tap(clearFailed);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('upload-clear-confirm')),
        );
        await tester.pumpAndSettle();
        expect(repo.clearFailedCalls, 2);
        expect(find.text('已清理 1 个失败的上传任务记录'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('transfer-task-up-failed-extra')),
          findsNothing,
        );
        expect(tester.widget<OutlinedButton>(clearFailed).onPressed, isNull);

        // Cleanup actions/badges are upload-tab only.
        await goTo(tester, harness, '/transfers/downloads');
        expect(
          find.byKey(const ValueKey<String>('upload-clear-completed-button')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('upload-clear-failed-button')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'phone 400x860: badges, cleanup buttons and confirmation dialog fit without overflow',
      (tester) async {
        const TransferTask failed = TransferTask(
          id: 'up-failed-phone',
          name: '一个名字特别长的失败加密上传文件用于测试手机布局.bin',
          kind: TransferKind.upload,
          status: TransferStatus.failed,
          bytesDone: 0,
          bytesTotal: 100,
          speedBytesPerSecond: 0,
          location: '/一个名字特别长的目录',
          errorMessage: '上传失败',
          encryptEnabled: true,
        );
        const TransferTask rapid = TransferTask(
          id: 'up-rapid-phone',
          name: '手机秒传加密.bin',
          kind: TransferKind.upload,
          status: TransferStatus.completed,
          bytesDone: 100,
          bytesTotal: 100,
          speedBytesPerSecond: 0,
          location: '/资料',
          isRapidUpload: true,
          encryptEnabled: true,
        );
        final FakeBackend backend = FakeBackend(
          latency: Duration.zero,
          extraTasks: const <TransferTask>[failed, rapid],
        );
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(400, 860),
          overrides: <Override>[
            transfersRepositoryProvider.overrideWithValue(
              _ScriptedTransfersRepository(backend),
            ),
          ],
        );
        await goTo(tester, harness, '/transfers/uploads');
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(
            const ValueKey<String>('transfer-rapid-badge-up-rapid-phone'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(
            const ValueKey<String>('transfer-encrypt-badge-up-rapid-phone'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(
            const ValueKey<String>('transfer-encrypt-badge-up-failed-phone'),
          ),
          findsOneWidget,
        );
        final Finder clearCompleted = find.byKey(
          const ValueKey<String>('upload-clear-completed-button'),
        );
        final Finder clearFailed = find.byKey(
          const ValueKey<String>('upload-clear-failed-button'),
        );
        expect(clearCompleted, findsOneWidget);
        expect(clearFailed, findsOneWidget);
        expect(
          tester.widget<OutlinedButton>(clearCompleted).onPressed,
          isNotNull,
        );
        expect(tester.widget<OutlinedButton>(clearFailed).onPressed, isNotNull);
        await tester.tap(clearCompleted);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey<String>('upload-clear-dialog')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('upload-clear-dismiss')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  });

  testWidgets(
    'phone 400x860: scan banner with long names/path and cancel action fits without overflow',
    (tester) async {
      final FakeBackend backend = FakeBackend(latency: Duration.zero);
      final _ScriptedTransfersRepository repo = _ScriptedTransfersRepository(
        backend,
        scanScript: <String, List<Object>>{
          'phone-scan': <Object>[
            _scan(
              'phone-scan',
              scanned: 123,
              created: 45,
              skipped: 6,
              size: 987654321,
            ),
          ],
        },
      );
      backend.setScanStatus(_scan('phone-scan'));
      final AppHarness harness = await pumpTestApp(
        tester,
        size: const Size(400, 860),
        overrides: <Override>[
          transfersRepositoryProvider.overrideWithValue(repo),
          uploadScanPollIntervalProvider.overrideWithValue(
            const Duration(seconds: 1),
          ),
        ],
      );
      await goTo(tester, harness, '/transfers/uploads');
      harness.container
          .read(uploadScansProvider.notifier)
          .startScan(
            scanTaskId: 'phone-scan',
            folderName: '一个名字特别长的待扫描文件夹名称用于验证手机布局是否会溢出',
            remoteFolder: '/一个名字特别长的目录/另一个很长的子目录/最终的扫描目标文件夹',
          );
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey<String>('upload-scan-card-phone-scan')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(
                const ValueKey<String>('upload-scan-progress-phone-scan'),
              ),
            )
            .data,
        contains('已扫描 123 个文件，已创建 45 个任务，跳过 6 个重复'),
      );
      final Finder cancelButton = find.byKey(
        const ValueKey<String>('upload-scan-cancel-phone-scan'),
      );
      expect(cancelButton, findsOneWidget);
      await tester.ensureVisible(cancelButton);
      await tester.tap(cancelButton);
      await _pumpMillis(tester, 1);
      await _pumpMillis(tester, 1);
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey<String>('upload-scan-result-phone-scan')),
        findsOneWidget,
      );
      expect(find.text('已取消扫描'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('upload-scan-dismiss-phone-scan')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('upload-scan-card-phone-scan')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  group('Upload scan account isolation', () {
    testWidgets(
      'switching accounts invalidates/disposes upload scans, stops old polling timer and clears cards',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          additionalAccounts: const <AuthUser>[_secondUser],
        );
        final List<_ScriptedTransfersRepository> repos =
            <_ScriptedTransfersRepository>[];
        final List<bool> disposed = <bool>[];
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1000),
          overrides: <Override>[
            authRepositoryProvider.overrideWithValue(auth),
            transfersRepositoryProvider.overrideWith((Ref ref) {
              final int index = repos.length;
              final _ScriptedTransfersRepository repo =
                  _ScriptedTransfersRepository(
                    FakeBackend(latency: Duration.zero),
                    scanScript: <String, List<Object>>{
                      'scan-$index': <Object>[
                        _scan('scan-$index', scanned: 1 + index),
                      ],
                    },
                  );
              repos.add(repo);
              disposed.add(false);
              ref.onDispose(() {
                disposed[index] = true;
              });
              return repo;
            }),
            uploadScanPollIntervalProvider.overrideWithValue(
              const Duration(milliseconds: 50),
            ),
          ],
        );
        await goTo(tester, harness, '/transfers/uploads');
        harness.container
            .read(uploadScansProvider.notifier)
            .startScan(
              scanTaskId: 'scan-0',
              folderName: '旧账号扫描',
              remoteFolder: '/旧账号',
            );
        await tester.pump();
        await tester.pump();
        expect(
          find.byKey(const ValueKey<String>('upload-scan-card-scan-0')),
          findsOneWidget,
        );
        expect(repos.first.scanStatusCalls, 1);
        expect(disposed.first, isFalse);

        await tester.tap(
          find.byKey(const ValueKey<String>('sidebar-account-card')),
        );
        // The scan spinner keeps animating under the account sheet, so advance
        // a fixed amount instead of waiting for all animations to settle.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        await tester.tap(
          find.byKey(const ValueKey<String>('account-switch-button-200002')),
        );
        await tester.pump();
        await tester.pumpAndSettle();
        expect(harness.container.read(authUserProvider)?.uid, '200002');
        expect(disposed.first, isTrue);
        final int oldCalls = repos.first.scanStatusCalls;
        expect(oldCalls, greaterThanOrEqualTo(1));
        await goTo(tester, harness, '/transfers/uploads');
        expect(
          find.byKey(const ValueKey<String>('upload-scan-card-scan-0')),
          findsNothing,
        );
        expect(find.text('旧账号扫描'), findsNothing);
        await _pumpMillis(tester, 300);
        expect(
          repos.first.scanStatusCalls,
          oldCalls,
          reason: 'old account timer stopped',
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
