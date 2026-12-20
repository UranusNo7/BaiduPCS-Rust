import 'package:baidupcs_app/data/core_events.dart';
import 'package:baidupcs_app/data/fake_core_events_source.dart';
import 'package:baidupcs_app/data/ffi/ffi_transfers_repository.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/features/transfers/transfers_controller.dart';
import 'package:baidupcs_app/features/transfers/widgets/transfer_card.dart';
import 'package:baidupcs_app/shared/widgets/state_views.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/ffi_fixtures.dart';
import 'helpers/test_app.dart';

/// In-memory server-side mixed-download list wired into the real
/// [FfiTransfersRepository] through injected [FfiTransfersApi] closures.
class _FolderApiHarness {
  _FolderApiHarness(List<rust.MixedDownloadItemDto> initialItems)
    : items = List<rust.MixedDownloadItemDto>.of(initialItems);

  final List<rust.MixedDownloadItemDto> items;
  final List<String> calls = <String>[];
  int mixedCalls = 0;
  int uploadListCalls = 0;
  rust.BridgeError? pauseFolderError;
  rust.BridgeError? resumeFolderError;
  rust.BridgeError? cancelFolderError;
  rust.BridgeError? pauseDownloadError;
  int? resumeDownloadedSize;
  int? resumeCompletedFiles;
  int resumeSpeed = 2048;

  rust.MixedDownloadItemDto _find(String id) {
    return items.firstWhere(
      (rust.MixedDownloadItemDto item) => item.id == id,
      orElse: () => throw StateError('fixture not found: $id'),
    );
  }

  void _replace(rust.MixedDownloadItemDto updated) {
    final int index = items.indexWhere(
      (rust.MixedDownloadItemDto item) => item.id == updated.id,
    );
    if (index >= 0) items[index] = updated;
  }

  rust.MixedDownloadItemDto _copyItem(
    rust.MixedDownloadItemDto item, {
    String? status,
    BigInt? downloadedSize,
    BigInt? completedFiles,
    BigInt? speed,
    String? error,
    bool clearError = false,
    String? failureReason,
    bool clearFailureReason = false,
  }) {
    return rust.MixedDownloadItemDto(
      kind: item.kind,
      id: item.id,
      name: item.name,
      ownerUid: item.ownerUid,
      remotePath: item.remotePath,
      localPath: item.localPath,
      totalSize: item.totalSize,
      downloadedSize: downloadedSize ?? item.downloadedSize,
      status: status ?? item.status,
      speed: speed ?? item.speed,
      error: clearError ? null : (error ?? item.error),
      createdAt: item.createdAt,
      completedAt: item.completedAt,
      groupId: item.groupId,
      totalFiles: item.totalFiles,
      completedFiles: completedFiles ?? item.completedFiles,
      createdCount: item.createdCount,
      scanCompleted: item.scanCompleted,
      scanProgress: item.scanProgress,
      failureReason: clearFailureReason
          ? null
          : (failureReason ?? item.failureReason),
      startedAt: item.startedAt,
      transferTaskId: item.transferTaskId,
    );
  }

  rust.DownloadTaskDto _toDownloadDto(rust.MixedDownloadItemDto item) {
    return rust.DownloadTaskDto(
      id: item.id,
      fileName: item.name,
      ownerUid: item.ownerUid,
      remotePath: item.remotePath,
      localPath: item.localPath,
      totalSize: item.totalSize,
      downloadedSize: item.downloadedSize,
      status: item.status,
      speed: item.speed,
      error: item.error,
      createdAt: item.createdAt,
      completedAt: item.completedAt,
      groupId: item.groupId,
    );
  }

  FfiTransfersApi get api => FfiTransfersApi(
    getAllDownloadsMixed: ({BigInt? filterUid}) async {
      mixedCalls++;
      return List<rust.MixedDownloadItemDto>.of(items);
    },
    listUploads: ({BigInt? uid}) async {
      uploadListCalls++;
      return const <rust.UploadTaskDto>[];
    },
    pauseDownload: ({required String taskId}) async {
      calls.add('pauseDownload:$taskId');
      final rust.BridgeError? error = pauseDownloadError;
      if (error != null) throw error;
      final rust.MixedDownloadItemDto updated = _copyItem(
        _find(taskId),
        status: 'paused',
        speed: BigInt.zero,
      );
      _replace(updated);
      return _toDownloadDto(updated);
    },
    resumeDownload: ({required String taskId}) async {
      calls.add('resumeDownload:$taskId');
      final rust.MixedDownloadItemDto updated = _copyItem(
        _find(taskId),
        status: 'downloading',
        speed: BigInt.from(100),
        error: null,
        clearFailureReason: true,
      );
      _replace(updated);
      return _toDownloadDto(updated);
    },
    deleteDownload: ({required String taskId, required bool deleteFile}) async {
      calls.add('deleteDownload:$taskId:$deleteFile');
      items.removeWhere(
        (rust.MixedDownloadItemDto item) =>
            item.id == taskId && item.kind == 'file',
      );
    },
    pauseFolderDownload: ({required String folderId}) async {
      calls.add('pauseFolder:$folderId');
      final rust.BridgeError? error = pauseFolderError;
      if (error != null) throw error;
      _replace(
        _copyItem(_find(folderId), status: 'paused', speed: BigInt.zero),
      );
    },
    resumeFolderDownload: ({required String folderId}) async {
      calls.add('resumeFolder:$folderId');
      final rust.BridgeError? error = resumeFolderError;
      if (error != null) throw error;
      final rust.MixedDownloadItemDto item = _find(folderId);
      _replace(
        _copyItem(
          item,
          status: 'downloading',
          speed: BigInt.from(resumeSpeed),
          downloadedSize: resumeDownloadedSize == null
              ? item.downloadedSize
              : BigInt.from(resumeDownloadedSize!),
          completedFiles: resumeCompletedFiles == null
              ? item.completedFiles
              : BigInt.from(resumeCompletedFiles!),
          clearError: true,
          clearFailureReason: true,
        ),
      );
    },
    cancelFolderDownload:
        ({required String folderId, required bool deleteFiles}) async {
          calls.add('cancelFolder:$folderId:deleteFiles=$deleteFiles');
          final rust.BridgeError? error = cancelFolderError;
          if (error != null) throw error;
          items.removeWhere(
            (rust.MixedDownloadItemDto item) =>
                item.id == folderId && item.kind == 'folder',
          );
        },
  );
}

CoreEvent _folderEvent(
  int seq, {
  String taskId = 'folder-run',
  String eventType = 'progress',
  bool isActive = true,
}) {
  return CoreEvent(
    seq: seq,
    category: 'folder',
    eventType: eventType,
    taskId: taskId,
    isActive: isActive,
    payloadJson: '{}',
  );
}

Future<AppHarness> _openDownloads(
  WidgetTester tester,
  _FolderApiHarness api,
  FakeCoreEventsSource source, {
  Size size = const Size(1440, 1200),
}) async {
  final FfiTransfersRepository repository = FfiTransfersRepository(
    api: api.api,
  );
  final AppHarness harness = await pumpTestApp(
    tester,
    size: size,
    overrides: <Override>[
      transfersRepositoryProvider.overrideWithValue(repository),
      coreEventsSourceProvider.overrideWithValue(source),
    ],
  );
  await goTo(tester, harness, '/transfers/downloads');
  return harness;
}

Finder _card(String id) => find.byKey(ValueKey<String>('transfer-task-$id'));

String _textOfKey(WidgetTester tester, String key) {
  return tester.widget<Text>(find.byKey(ValueKey<String>(key))).data ?? '';
}

void main() {
  testWidgets(
    'Downloads tab renders mixed file + folder cards in Core order with folder icon/badge, aggregate progress, file counts, scanning text and localized failure reason',
    (tester) async {
      final FakeCoreEventsSource source = FakeCoreEventsSource();
      addTearDown(source.dispose);
      final _FolderApiHarness api =
          _FolderApiHarness(<rust.MixedDownloadItemDto>[
            ffiMixedDownloadItem(
              kind: 'file',
              id: 'file-1',
              name: '报告.pdf',
              remotePath: '/资料/报告.pdf',
              localPath: r'C:\Downloads\报告.pdf',
              totalSize: 2048,
              downloadedSize: 512,
              speed: 256,
              status: 'downloading',
              createdAt: 1765725000,
            ),
            ffiMixedDownloadItem(
              kind: 'folder',
              id: 'folder-run',
              name: '项目资料',
              remotePath: '/资料/项目资料',
              localPath: r'C:\Downloads\项目资料',
              totalSize: 16384,
              downloadedSize: 4096,
              speed: 1024,
              status: 'downloading',
              createdAt: 1765724900,
              totalFiles: 12,
              completedFiles: 3,
              createdCount: 10,
              scanCompleted: true,
              scanProgress: '/资料/项目资料/子目录',
            ),
            ffiMixedDownloadItem(
              kind: 'folder',
              id: 'folder-scan',
              name: '扫描资料',
              remotePath: '/资料/扫描中的资料',
              totalSize: 0,
              downloadedSize: 0,
              speed: 0,
              status: 'scanning',
              createdAt: 1765724800,
              createdCount: 2,
              scanCompleted: false,
              scanProgress: '/资料/扫描中的资料/子目录',
            ),
            ffiMixedDownloadItem(
              kind: 'folder',
              id: 'folder-failed',
              name: '失败资料',
              remotePath: '/资料/失败资料',
              totalSize: 8192,
              downloadedSize: 2048,
              speed: 0,
              status: 'failed',
              createdAt: 1765724700,
              totalFiles: 6,
              completedFiles: 1,
              scanCompleted: true,
              failureReason: 'account_deleted',
            ),
          ]);
      final AppHarness harness = await _openDownloads(tester, api, source);

      // Core order is preserved across kinds: not grouped into files/folders.
      final List<TransferCard> cards = tester
          .widgetList<TransferCard>(find.byType(TransferCard))
          .toList(growable: false);
      expect(cards.map((TransferCard c) => c.task.id), <String>[
        'file-1',
        'folder-run',
        'folder-scan',
        'folder-failed',
      ]);
      expect(cards.map((TransferCard c) => c.task.isFolder), <bool>[
        false,
        true,
        true,
        true,
      ]);
      expect(api.mixedCalls, 1);
      expect(source.isSubscribed, isTrue);
      // Running count includes running folders (scanning/downloading).
      expect(harness.container.read(runningTransferCountProvider), 3);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('nav-sidebar-transfers')),
          matching: find.text('3'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('transfer-tab-downloads')),
          matching: find.text('4'),
        ),
        findsOneWidget,
      );

      // File task keeps the original icon/location/actions and no folder badge.
      expect(
        find.descendant(
          of: _card('file-1'),
          matching: find.byIcon(Icons.download_rounded),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _card('file-1'),
          matching: find.byKey(
            const ValueKey<String>('transfer-folder-badge-file-1'),
          ),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: _card('file-1'),
          matching: find.text(r'保存到 · C:\Downloads\报告.pdf'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _card('file-1'),
          matching: find.byKey(const ValueKey<String>('task-action-file-1')),
        ),
        findsOneWidget,
      );

      // Running folder: folder icon + badge, cloud-folder location, aggregate
      // progress/speed, file counters.
      expect(
        find.descendant(
          of: _card('folder-run'),
          matching: find.byIcon(Icons.folder_rounded),
        ),
        findsWidgets,
      );
      expect(
        find.byKey(const ValueKey<String>('transfer-folder-badge-folder-run')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(
            const ValueKey<String>('transfer-folder-badge-folder-run'),
          ),
          matching: find.text('文件夹'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _card('folder-run'),
          matching: find.text('网盘文件夹 · /资料/项目资料'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: _card('folder-run'), matching: find.text('进行中')),
        findsOneWidget,
      );
      final LinearProgressIndicator runBar = tester
          .widget<LinearProgressIndicator>(
            find.descendant(
              of: _card('folder-run'),
              matching: find.byType(LinearProgressIndicator),
            ),
          );
      expect(runBar.value, closeTo(0.25, 0.0001));
      expect(
        find.descendant(of: _card('folder-run'), matching: find.text('25%')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _card('folder-run'),
          matching: find.text('4.0 KB / 16.0 KB'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _card('folder-run'),
          matching: find.text('1.0 KB/s'),
        ),
        findsOneWidget,
      );
      expect(
        _textOfKey(tester, 'transfer-folder-files-folder-run'),
        '3 / 12 个文件',
      );
      expect(
        find.byKey(const ValueKey<String>('transfer-folder-scan-folder-run')),
        findsNothing,
      );
      final IconButton runAction = tester.widget<IconButton>(
        find.byKey(const ValueKey<String>('task-action-folder-run')),
      );
      expect(runAction.tooltip, '暂停');

      // Scanning folder: running status pill + scanning progress/current dir,
      // no bogus 0 / 0 file counter when counts are unknown.
      expect(
        find.descendant(of: _card('folder-scan'), matching: find.text('进行中')),
        findsOneWidget,
      );
      expect(
        _textOfKey(tester, 'transfer-folder-scan-folder-scan'),
        '正在扫描… · /资料/扫描中的资料/子目录',
      );
      expect(
        find.byKey(const ValueKey<String>('transfer-folder-files-folder-scan')),
        findsNothing,
      );
      expect(
        tester
            .widget<IconButton>(
              find.byKey(const ValueKey<String>('task-action-folder-scan')),
            )
            .tooltip,
        '暂停',
      );

      // Failed folder: failureReason fallback is localized, files counter is
      // shown and both retry + remove are available.
      expect(
        find.descendant(of: _card('folder-failed'), matching: find.text('失败')),
        findsWidgets,
      );
      expect(
        _textOfKey(tester, 'transfer-error-folder-failed'),
        '所属账号已删除，无法继续下载',
      );
      expect(find.text('account_deleted'), findsNothing);
      expect(
        _textOfKey(tester, 'transfer-folder-files-folder-failed'),
        '1 / 6 个文件',
      );
      expect(
        tester
            .widget<IconButton>(
              find.byKey(const ValueKey<String>('task-action-folder-failed')),
            )
            .tooltip,
        '重试',
      );
      expect(
        find.byKey(const ValueKey<String>('task-remove-folder-failed')),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey<String>('transfer-folder-badge-folder-failed'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'folder pause/resume dispatch to folder FFI, update optimistically, and folder events silently refresh progress/counts without skeleton',
    (tester) async {
      final FakeCoreEventsSource source = FakeCoreEventsSource();
      addTearDown(source.dispose);
      final _FolderApiHarness api =
          _FolderApiHarness(<rust.MixedDownloadItemDto>[
            ffiMixedDownloadItem(
              kind: 'folder',
              id: 'folder-run',
              name: '项目资料',
              remotePath: '/资料/项目资料',
              totalSize: 16384,
              downloadedSize: 1024,
              speed: 1024,
              status: 'downloading',
              totalFiles: 12,
              completedFiles: 2,
              createdCount: 10,
              scanCompleted: true,
            ),
          ])..resumeDownloadedSize = 4096;
      api.resumeCompletedFiles = 4;
      api.resumeSpeed = 2048;

      await _openDownloads(tester, api, source);
      expect(api.mixedCalls, 1);
      expect(
        _textOfKey(tester, 'transfer-folder-files-folder-run'),
        '2 / 12 个文件',
      );

      // --- Pause folder ---
      await tester.tap(
        find.byKey(const ValueKey<String>('task-action-folder-run')),
      );
      await tester.pumpAndSettle();
      expect(api.calls, <String>['pauseFolder:folder-run']);
      expect(
        find.descendant(of: _card('folder-run'), matching: find.text('已暂停')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _card('folder-run'),
          matching: find.textContaining('KB/s'),
        ),
        findsNothing,
      );
      // Optimistic update does not refetch by itself.
      expect(api.mixedCalls, 1);

      // A folder event refreshes silently after the 400ms window (paused
      // server snapshot), keeping the card and never showing the skeleton.
      source.emit(_folderEvent(1));
      await tester.pump(const Duration(milliseconds: 100));
      expect(api.mixedCalls, 1);
      expect(find.byType(SkeletonBox), findsNothing);
      await tester.pump(const Duration(milliseconds: 320));
      await tester.pump();
      await tester.pump();
      expect(api.mixedCalls, 2);
      expect(find.byType(SkeletonBox), findsNothing);
      expect(_card('folder-run'), findsOneWidget);
      expect(
        find.descendant(of: _card('folder-run'), matching: find.text('已暂停')),
        findsOneWidget,
      );
      final IconButton pausedAction = tester.widget<IconButton>(
        find.byKey(const ValueKey<String>('task-action-folder-run')),
      );
      expect(pausedAction.tooltip, '继续');

      // --- Resume folder (optimistic) ---
      await tester.tap(
        find.byKey(const ValueKey<String>('task-action-folder-run')),
      );
      await tester.pumpAndSettle();
      expect(api.calls, <String>[
        'pauseFolder:folder-run',
        'resumeFolder:folder-run',
      ]);
      expect(
        find.descendant(of: _card('folder-run'), matching: find.text('进行中')),
        findsOneWidget,
      );
      // Server-side resume callback advanced progress/counts; until the folder
      // event arrives the optimistic snapshot still has old aggregate data.
      expect(api.mixedCalls, 2);
      expect(
        _textOfKey(tester, 'transfer-folder-files-folder-run'),
        '2 / 12 个文件',
      );

      // --- Folder event: multiple events coalesce, then update to server progress ---
      source.emit(_folderEvent(2, eventType: 'progress'));
      source.emit(_folderEvent(3, eventType: 'folder.progress'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(api.mixedCalls, 2);
      expect(find.byType(SkeletonBox), findsNothing);
      expect(_card('folder-run'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 320));
      await tester.pump();
      await tester.pump();
      expect(api.mixedCalls, 3);
      expect(find.byType(SkeletonBox), findsNothing);
      expect(_card('folder-run'), findsOneWidget);
      expect(
        _textOfKey(tester, 'transfer-folder-files-folder-run'),
        '4 / 12 个文件',
      );
      expect(
        find.descendant(
          of: _card('folder-run'),
          matching: find.text('4.0 KB / 16.0 KB'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: _card('folder-run'), matching: find.text('25%')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _card('folder-run'),
          matching: find.text('2.0 KB/s'),
        ),
        findsOneWidget,
      );
      final IconButton runningAction = tester.widget<IconButton>(
        find.byKey(const ValueKey<String>('task-action-folder-run')),
      );
      expect(runningAction.tooltip, '暂停');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'folder failed retry routes to resumeFolderDownload; Core errors show a snackbar and keep the failed card; retry success clears the error',
    (tester) async {
      final FakeCoreEventsSource source = FakeCoreEventsSource();
      addTearDown(source.dispose);
      final _FolderApiHarness api =
          _FolderApiHarness(<rust.MixedDownloadItemDto>[
              ffiMixedDownloadItem(
                kind: 'folder',
                id: 'folder-failed',
                name: '失败资料',
                remotePath: '/资料/失败资料',
                totalSize: 8192,
                downloadedSize: 2048,
                speed: 0,
                status: 'failed',
                totalFiles: 6,
                completedFiles: 1,
                scanCompleted: true,
                failureReason: 'account_deleted',
              ),
            ])
            ..resumeFolderError = const rust.BridgeError(
              code: 'internal',
              message: '恢复文件夹下载失败: 文件夹状态不正确',
              retryable: false,
            );
      await _openDownloads(tester, api, source);
      expect(
        _textOfKey(tester, 'transfer-error-folder-failed'),
        '所属账号已删除，无法继续下载',
      );
      final Finder retryButton = find.byKey(
        const ValueKey<String>('task-action-folder-failed'),
      );
      expect(retryButton, findsOneWidget);

      // Failed retry → resumeFolderDownload throws internal BridgeError →
      // CoreException shown verbatim, task remains failed/unmodified.
      await tester.tap(retryButton);
      await tester.pumpAndSettle();
      expect(api.calls, <String>['resumeFolder:folder-failed']);
      expect(find.text('恢复文件夹下载失败: 文件夹状态不正确'), findsOneWidget);
      expect(api.mixedCalls, 1);
      expect(
        find.descendant(of: _card('folder-failed'), matching: find.text('失败')),
        findsWidgets,
      );
      expect(
        _textOfKey(tester, 'transfer-error-folder-failed'),
        '所属账号已删除，无法继续下载',
      );
      expect(retryButton, findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('task-remove-folder-failed')),
        findsOneWidget,
      );

      // Retry again after the transient error clears: optimistic running UI,
      // errors/failureReason cleared, metadata kept.
      api.resumeFolderError = null;
      await tester.tap(retryButton);
      await tester.pumpAndSettle();
      expect(api.calls, <String>[
        'resumeFolder:folder-failed',
        'resumeFolder:folder-failed',
      ]);
      expect(
        find.descendant(of: _card('folder-failed'), matching: find.text('进行中')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('transfer-error-folder-failed')),
        findsNothing,
      );
      expect(
        tester
            .widget<IconButton>(
              find.byKey(const ValueKey<String>('task-action-folder-failed')),
            )
            .tooltip,
        '暂停',
      );
      expect(
        find.byKey(const ValueKey<String>('task-remove-folder-failed')),
        findsNothing,
      );
      expect(api.mixedCalls, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'folder failure text prefers error over failureReason, shows unknown failureReason raw, and cancelled folders never render as running',
    (tester) async {
      final FakeCoreEventsSource source = FakeCoreEventsSource();
      addTearDown(source.dispose);
      final _FolderApiHarness api =
          _FolderApiHarness(<rust.MixedDownloadItemDto>[
            ffiMixedDownloadItem(
              kind: 'folder',
              id: 'folder-error',
              name: '错误优先资料',
              remotePath: '/资料/错误优先',
              totalSize: 8192,
              downloadedSize: 2048,
              speed: 0,
              status: 'failed',
              totalFiles: 4,
              completedFiles: 1,
              scanCompleted: true,
              error: '磁盘空间不足，请清理后重试',
              failureReason: 'account_deleted',
            ),
            ffiMixedDownloadItem(
              kind: 'folder',
              id: 'folder-unknown',
              name: '未知原因资料',
              remotePath: '/资料/未知原因',
              totalSize: 4096,
              downloadedSize: 1024,
              speed: 0,
              status: 'failed',
              totalFiles: 3,
              completedFiles: 1,
              scanCompleted: true,
              failureReason: 'future_reason_code',
            ),
            ffiMixedDownloadItem(
              kind: 'folder',
              id: 'folder-cancelled',
              name: '已取消的遗留资料',
              remotePath: '/资料/已取消',
              totalSize: 2048,
              downloadedSize: 512,
              speed: 0,
              status: 'cancelled',
              totalFiles: null,
              completedFiles: null,
              scanCompleted: false,
            ),
          ]);
      final AppHarness harness = await _openDownloads(tester, api, source);
      expect(harness.container.read(runningTransferCountProvider), 0);
      expect(
        _textOfKey(tester, 'transfer-error-folder-error'),
        '磁盘空间不足，请清理后重试',
      );
      expect(find.text('所属账号已删除，无法继续下载'), findsNothing);
      expect(
        _textOfKey(tester, 'transfer-error-folder-unknown'),
        'future_reason_code',
      );
      expect(_textOfKey(tester, 'transfer-error-folder-cancelled'), '已取消');
      expect(
        find.descendant(
          of: _card('folder-cancelled'),
          matching: find.text('失败'),
        ),
        findsWidgets,
      );
      expect(
        find.descendant(
          of: _card('folder-cancelled'),
          matching: find.text('进行中'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: _card('folder-cancelled'),
          matching: find.byKey(
            const ValueKey<String>('transfer-folder-badge-folder-cancelled'),
          ),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<IconButton>(
              find.byKey(
                const ValueKey<String>('task-action-folder-cancelled'),
              ),
            )
            .tooltip,
        '重试',
      );
      expect(
        find.byKey(const ValueKey<String>('task-remove-folder-cancelled')),
        findsOneWidget,
      );
      // No folder card offers pause while none is running.
      expect(find.byTooltip('暂停'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'completed folder remove asks to cancel while keeping files, calls cancelFolderDownload(deleteFiles:false); dismiss keeps it; failure shows Core message and keeps it; file remove stays legacy',
    (tester) async {
      final FakeCoreEventsSource source = FakeCoreEventsSource();
      addTearDown(source.dispose);
      final _FolderApiHarness api =
          _FolderApiHarness(<rust.MixedDownloadItemDto>[
            ffiMixedDownloadItem(
              kind: 'folder',
              id: 'folder-done',
              name: '完成的资料',
              remotePath: '/资料/完成的资料',
              totalSize: 4096,
              downloadedSize: 4096,
              speed: 0,
              status: 'completed',
              totalFiles: 5,
              completedFiles: 5,
              scanCompleted: true,
              completedAt: 1765725500,
            ),
            ffiMixedDownloadItem(
              kind: 'folder',
              id: 'folder-other',
              name: '出错的资料',
              remotePath: '/资料/出错的资料',
              totalSize: 4096,
              downloadedSize: 1024,
              speed: 0,
              status: 'failed',
              totalFiles: 4,
              completedFiles: 1,
              scanCompleted: true,
              failureReason: 'account_deleted',
            ),
            ffiMixedDownloadItem(
              kind: 'file',
              id: 'file-done',
              name: '报告.pdf',
              remotePath: '/资料/报告.pdf',
              localPath: r'C:\Downloads\报告.pdf',
              totalSize: 2048,
              downloadedSize: 2048,
              speed: 0,
              status: 'completed',
            ),
          ]);
      await _openDownloads(tester, api, source);

      // --- Dismiss the folder cancel confirmation: nothing changes. ---
      await tester.tap(
        find.byKey(const ValueKey<String>('task-remove-folder-done')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('folder-cancel-dialog')),
        findsOneWidget,
      );
      expect(find.text('取消文件夹下载？'), findsOneWidget);
      expect(find.text('将取消文件夹下载「完成的资料」。已下载的文件会保留。'), findsOneWidget);
      expect(find.text('保留'), findsOneWidget);
      expect(find.text('取消下载'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('folder-cancel-dismiss')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('folder-cancel-dialog')),
        findsNothing,
      );
      expect(api.calls, isEmpty);
      expect(_card('folder-done'), findsOneWidget);

      // --- Confirm: cancelFolderDownload(deleteFiles:false), remove optimistic,
      // snackbar says downloaded files were kept. ---
      await tester.tap(
        find.byKey(const ValueKey<String>('task-remove-folder-done')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('folder-cancel-confirm')),
      );
      await tester.pumpAndSettle();
      expect(api.calls, <String>['cancelFolder:folder-done:deleteFiles=false']);
      expect(_card('folder-done'), findsNothing);
      expect(_card('folder-other'), findsOneWidget);
      expect(find.text('已取消文件夹下载「完成的资料」，已下载的文件已保留'), findsOneWidget);
      expect(api.mixedCalls, 1);

      // --- Cancel failure: Core message in snackbar, card stays. ---
      api.cancelFolderError = const rust.BridgeError(
        code: 'internal',
        message: '取消文件夹下载失败: 文件夹记录已结束',
        retryable: false,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('task-remove-folder-other')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('folder-cancel-confirm')),
      );
      await tester.pumpAndSettle();
      expect(api.calls, <String>[
        'cancelFolder:folder-done:deleteFiles=false',
        'cancelFolder:folder-other:deleteFiles=false',
      ]);
      expect(find.text('取消文件夹下载失败: 文件夹记录已结束'), findsOneWidget);
      expect(_card('folder-other'), findsOneWidget);
      expect(api.mixedCalls, 1);

      // --- File remove keeps the original immediate removeDownload path
      // (no folder confirmation dialog). ---
      await tester.tap(
        find.byKey(const ValueKey<String>('task-remove-file-done')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('folder-cancel-dialog')),
        findsNothing,
      );
      expect(api.calls.last, 'deleteDownload:file-done:false');
      expect(_card('file-done'), findsNothing);
      expect(find.text('已移除「报告.pdf」'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'folder pause failure shows Core message and keeps running state; a later retry can pause',
    (tester) async {
      final FakeCoreEventsSource source = FakeCoreEventsSource();
      addTearDown(source.dispose);
      final _FolderApiHarness api =
          _FolderApiHarness(<rust.MixedDownloadItemDto>[
              ffiMixedDownloadItem(
                kind: 'folder',
                id: 'folder-run',
                name: '项目资料',
                remotePath: '/资料/项目资料',
                totalSize: 16384,
                downloadedSize: 4096,
                speed: 1024,
                status: 'downloading',
                totalFiles: 12,
                completedFiles: 3,
                scanCompleted: true,
              ),
            ])
            ..pauseFolderError = const rust.BridgeError(
              code: 'internal',
              message: '暂停文件夹下载失败: 文件夹不在运行中',
              retryable: false,
            );
      await _openDownloads(tester, api, source);
      final Finder action = find.byKey(
        const ValueKey<String>('task-action-folder-run'),
      );
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(api.calls, <String>['pauseFolder:folder-run']);
      expect(find.text('暂停文件夹下载失败: 文件夹不在运行中'), findsOneWidget);
      expect(
        find.descendant(of: _card('folder-run'), matching: find.text('进行中')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _card('folder-run'),
          matching: find.text('1.0 KB/s'),
        ),
        findsOneWidget,
      );
      expect(tester.widget<IconButton>(action).tooltip, '暂停');
      expect(api.mixedCalls, 1);

      api.pauseFolderError = null;
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(api.calls, <String>[
        'pauseFolder:folder-run',
        'pauseFolder:folder-run',
      ]);
      expect(
        find.descendant(of: _card('folder-run'), matching: find.text('已暂停')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'file task controls in a mixed list still use legacy file FFI (pause/resume/remove)',
    (tester) async {
      final FakeCoreEventsSource source = FakeCoreEventsSource();
      addTearDown(source.dispose);
      final _FolderApiHarness api =
          _FolderApiHarness(<rust.MixedDownloadItemDto>[
            ffiMixedDownloadItem(
              kind: 'file',
              id: 'file-1',
              name: '报告.pdf',
              totalSize: 2048,
              downloadedSize: 1024,
              speed: 512,
              status: 'downloading',
            ),
            ffiMixedDownloadItem(
              kind: 'folder',
              id: 'folder-run',
              name: '项目资料',
              totalSize: 4096,
              downloadedSize: 1024,
              speed: 256,
              status: 'downloading',
            ),
          ]);
      await _openDownloads(tester, api, source);
      await tester.tap(
        find.byKey(const ValueKey<String>('task-action-file-1')),
      );
      await tester.pumpAndSettle();
      expect(api.calls, <String>['pauseDownload:file-1']);
      expect(
        find.descendant(of: _card('file-1'), matching: find.text('已暂停')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('task-action-file-1')),
      );
      await tester.pumpAndSettle();
      expect(api.calls, <String>[
        'pauseDownload:file-1',
        'resumeDownload:file-1',
      ]);
      expect(
        find.descendant(of: _card('file-1'), matching: find.text('进行中')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('task-action-folder-run')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'phone 400x860 mixed folder cards, long scanning text, localized failure reason and cancel dialog fit without overflow',
    (tester) async {
      final FakeCoreEventsSource source = FakeCoreEventsSource();
      addTearDown(source.dispose);
      final _FolderApiHarness api =
          _FolderApiHarness(<rust.MixedDownloadItemDto>[
            ffiMixedDownloadItem(
              kind: 'folder',
              id: 'folder-scan',
              name: '2027 年度产品设计与用户研究全部原始素材归档文件夹',
              remotePath: '/资料/2027 年度产品设计与用户研究全部原始素材',
              totalSize: 0,
              downloadedSize: 0,
              speed: 0,
              status: 'scanning',
              createdCount: 1,
              scanCompleted: false,
              scanProgress: '/资料/2027 年度产品设计与用户研究全部原始素材/归档/子目录/超长目录名称',
            ),
            ffiMixedDownloadItem(
              kind: 'folder',
              id: 'folder-failed',
              name: '2027 年度产品设计与用户研究失败归档文件夹',
              remotePath: '/资料/失败归档',
              totalSize: 8192,
              downloadedSize: 1024,
              speed: 0,
              status: 'failed',
              totalFiles: 18,
              completedFiles: 2,
              scanCompleted: true,
              failureReason: 'account_deleted',
            ),
          ]);
      await _openDownloads(tester, api, source, size: const Size(400, 860));
      expect(tester.takeException(), isNull);
      expect(_card('folder-scan'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('transfer-folder-badge-folder-scan')),
        findsOneWidget,
      );
      expect(
        _textOfKey(tester, 'transfer-folder-scan-folder-scan'),
        contains('正在扫描… · '),
      );
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Scroll to the failed folder, verify the localized error/counters fit,
      // then open and confirm the cancel dialog on the phone size.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey<String>('task-remove-folder-failed')),
        280,
        scrollable: find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        _textOfKey(tester, 'transfer-error-folder-failed'),
        '所属账号已删除，无法继续下载',
      );
      expect(
        _textOfKey(tester, 'transfer-folder-files-folder-failed'),
        '2 / 18 个文件',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('task-remove-folder-failed')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey<String>('folder-cancel-dialog')),
        findsOneWidget,
      );
      expect(find.text('取消文件夹下载？'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('folder-cancel-confirm')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(api.calls, <String>[
        'cancelFolder:folder-failed:deleteFiles=false',
      ]);
      expect(_card('folder-failed'), findsNothing);
      expect(
        find.text('已取消文件夹下载「2027 年度产品设计与用户研究失败归档文件夹」，已下载的文件已保留'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
