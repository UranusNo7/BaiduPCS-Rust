// 真实 FFI 数据仓库冒烟测试：在真实 Flutter 宿主进程中加载 Rust Core，
// 验证 FfiFilesRepository / FfiTransfersRepository 默认装配（生成函数）与
// 未登录、空下载/上传任务列表、缺失任务错误映射与上传已接入真实 FFI 的边界行为。
//
// 运行（需要 Windows 桌面构建工具链）：
//   cd app && flutter test integration_test/ffi_data_smoke_test.dart -d windows
import 'dart:io';

import 'package:baidupcs_app/data/ffi/ffi_files_repository.dart';
import 'package:baidupcs_app/data/ffi/ffi_backup_repository.dart';
import 'package:baidupcs_app/data/ffi/ffi_offline_repository.dart';
import 'package:baidupcs_app/data/ffi/ffi_share_repository.dart';
import 'package:baidupcs_app/data/ffi/ffi_share_sync_repository.dart';
import 'package:baidupcs_app/data/ffi/ffi_settings_repository.dart';
import 'package:baidupcs_app/data/ffi/ffi_system_repository.dart';
import 'package:baidupcs_app/data/ffi/ffi_transfers_repository.dart';
import 'package:baidupcs_app/data/ffi/ffi_transfer_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/repositories.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:baidupcs_app/src/rust/frb_generated.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await RustLib.init();
  });

  testWidgets('真实 Core 数据仓库：未登录错误、空下载列表与上传边界', (tester) async {
    await tester.runAsync(() async {
      final Directory tempRoot = await Directory.systemTemp.createTemp(
        'pcs_ffi_data_smoke_',
      );
      final String home = p.join(tempRoot.path, 'home');
      try {
        debugPrint('FFI-DATA step 1: initCore');
        final rust.CoreStatusDto status = await rust
            .initCore(homeDir: home)
            .timeout(const Duration(seconds: 90));
        expect(status.ready, isTrue);

        final FfiFilesRepository files = FfiFilesRepository();
        expect(files, isA<PagedFilesRepository>());

        // 全新数据目录未登录：Core 的 not_authenticated 必须映射成
        // CoreException，并由页面展示错误态。
        debugPrint('FFI-DATA step 2: files.listDirectory(root) without login');
        await expectLater(
          files.listDirectory('root').timeout(const Duration(seconds: 30)),
          throwsA(
            isA<CoreException>()
                .having(
                  (CoreException e) => e.code,
                  'code',
                  'not_authenticated',
                )
                .having((CoreException e) => e.message, 'message', isNotEmpty)
                .having((CoreException e) => e.retryable, 'retryable', isFalse),
          ),
        );
        await expectLater(
          files.search('报告').timeout(const Duration(seconds: 30)),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'not_authenticated',
            ),
          ),
        );
        // 分页能力走同一未登录保护：page 2 的目录/搜索调用仍应在 Core
        // 发起任何网络请求前以 not_authenticated 拒绝（只读，不登录）。
        debugPrint(
          'FFI-DATA step 2b: files.listDirectoryPage/searchPage without login',
        );
        await expectLater(
          files
              .listDirectoryPage('root', page: 2, pageSize: 50)
              .timeout(const Duration(seconds: 30)),
          throwsA(
            isA<CoreException>()
                .having(
                  (CoreException e) => e.code,
                  'code',
                  'not_authenticated',
                )
                .having((CoreException e) => e.retryable, 'retryable', isFalse),
          ),
        );
        await expectLater(
          files
              .searchPage('报告', page: 2, num: 20)
              .timeout(const Duration(seconds: 30)),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'not_authenticated',
            ),
          ),
        );

        // 本地缓存未命中的 id 不触及 FFI，直接 not_found。
        await expectLater(
          files.rename('123456789', 'x.pdf'),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'not_found',
            ),
          ),
        );

        // 真实 FFI 的网盘内复制/移动：验证生成绑定与 Core 的本地校验/未登录
        // 路径。有效但未登录的请求在 Core 取 active_client 时即返回
        // not_authenticated，不发起网络请求；不调用任何登录态或真实复制移动。
        debugPrint('FFI-DATA step 2c: real Core copy/move validation');
        await expectLater(
          rust
              .copyFiles(
                items: const <rust.FileOperationItemInput>[],
                ondup: 'fail',
              )
              .timeout(const Duration(seconds: 30)),
          throwsA(
            isA<rust.BridgeError>()
                .having((rust.BridgeError e) => e.code, 'code', 'invalid_argument')
                .having((rust.BridgeError e) => e.message, 'message', contains('items 不能为空')),
          ),
        );
        await expectLater(
          rust
              .moveFiles(
                items: <rust.FileOperationItemInput>[
                  rust.FileOperationItemInput(
                    path: '/smoke-folder',
                    dest: '/smoke-folder/child',
                    newname: 'smoke-folder',
                  ),
                ],
                ondup: 'overwrite',
              )
              .timeout(const Duration(seconds: 30)),
          throwsA(
            isA<rust.BridgeError>()
                .having((rust.BridgeError e) => e.code, 'code', 'invalid_argument')
                .having(
                  (rust.BridgeError e) => e.message,
                  'message',
                  contains('不能把文件夹移动到自己的子目录'),
                ),
          ),
        );
        final rust.FileOperationItemInput smokeItem =
            rust.FileOperationItemInput(
              path: '/smoke-source.txt',
              dest: '/smoke-target',
              newname: 'smoke-source.txt',
            );
        await expectLater(
          rust
              .copyFiles(items: <rust.FileOperationItemInput>[smokeItem], ondup: 'bogus')
              .timeout(const Duration(seconds: 30)),
          throwsA(
            isA<rust.BridgeError>()
                .having((rust.BridgeError e) => e.code, 'code', 'invalid_argument')
                .having((rust.BridgeError e) => e.message, 'message', contains('不支持的冲突策略')),
          ),
        );
        await expectLater(
          rust
              .copyFiles(
                items: <rust.FileOperationItemInput>[smokeItem],
                ondup: 'fail',
              )
              .timeout(const Duration(seconds: 30)),
          throwsA(
            isA<rust.BridgeError>()
                .having((rust.BridgeError e) => e.code, 'code', 'not_authenticated')
                .having((rust.BridgeError e) => e.message, 'message', isNotEmpty),
          ),
        );

        final FfiTransfersRepository transfers = FfiTransfersRepository();
        // 批量上传能力与本地空输入守卫：空 ids 在调用生成 FFI 之前即被
        // invalid_argument 拒绝，不触达 Core/登录态/网络；不使用非空 ids
        // 调用真实批量写操作。
        expect(transfers, isA<BatchUploadsRepository>());
        debugPrint('FFI-DATA step 3: upload batch empty ids validate locally');
        for (final Future<UploadBatchResult> call
            in <Future<UploadBatchResult>>[
              transfers.batchPauseUploads(const <String>[]),
              transfers.batchResumeUploads(const <String>[' ', '']),
              transfers.batchDeleteUploads(const <String>[]),
            ]) {
          await expectLater(
            call,
            throwsA(
              isA<CoreException>()
                  .having(
                    (CoreException e) => e.code,
                    'code',
                    'invalid_argument',
                  )
                  .having(
                    (CoreException e) => e.retryable,
                    'retryable',
                    isFalse,
                  )
                  .having(
                    (CoreException e) => e.message,
                    'message',
                    isNotEmpty,
                  ),
            ),
          );
        }
        // 批量下载能力与本地空/空白输入守卫：三类操作均在任何 FFI 前
        // 以 invalid_argument 拒绝；绝不使用真实非空/不存在 id 触发写操作。
        expect(transfers, isA<BatchDownloadsRepository>());
        debugPrint('FFI-DATA step 3a: download batch empty ids validate locally');
        for (final Future<DownloadBatchResult> call
            in <Future<DownloadBatchResult>>[
              transfers.batchPauseDownloads(const <String>[]),
              transfers.batchResumeDownloads(const <String>[' ', '\t']),
              transfers.batchDeleteDownloads(const <String>[]),
              transfers.batchDeleteDownloads(
                const <String>['', '   '],
                deleteFiles: true,
              ),
            ]) {
          await expectLater(
            call,
            throwsA(
              isA<CoreException>()
                  .having(
                    (CoreException e) => e.code,
                    'code',
                    'invalid_argument',
                  )
                  .having(
                    (CoreException e) => e.retryable,
                    'retryable',
                    isFalse,
                  )
                  .having(
                    (CoreException e) => e.message,
                    'message',
                    isNotEmpty,
                  ),
            ),
          );
        }
        // 离线下载已接入真实 FFI：未登录时 Core 在任何网络请求前拒绝，
        // FfiOfflineRepository 经 guardFfi 映射为 CoreException('not_authenticated')。
        // 只读列表，不创建任务、不联网。
        debugPrint('FFI-DATA step 3a: offline.list without login');
        final FfiOfflineRepository offline = FfiOfflineRepository();
        await expectLater(
          offline.list().timeout(const Duration(seconds: 30)),
          throwsA(
            isA<CoreException>()
                .having(
                  (CoreException e) => e.code,
                  'code',
                  'not_authenticated',
                )
                .having(
                  (CoreException e) => e.message,
                  'message',
                  contains('未登录'),
                )
                .having((CoreException e) => e.retryable, 'retryable', isFalse),
          ),
        );
        await expectLater(
          offline.list(refresh: true).timeout(const Duration(seconds: 30)),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'not_authenticated',
            ),
          ),
        );
        // 下载列表已切换为 Core 的混合接口 getAllDownloadsMixed（文件+文件夹）：
        // 未登录/无账号时 Core 返回空列表（不是 not_authenticated），不触网。
        debugPrint(
          'FFI-DATA step 3: transfers.list (mixed downloads + uploads)',
        );
        expect(
          await transfers
              .list(TransferKind.download)
              .timeout(const Duration(seconds: 30)),
          isEmpty,
        );
        expect(
          await transfers
              .list(TransferKind.upload)
              .timeout(const Duration(seconds: 30)),
          isEmpty,
        );

        // 上传域已接入真实 FFI：空目录列表为空（上面已断言）；对不存在的
        // 上传任务暂停/重试/移除都映射为结构化 not_found，不发起网络请求。
        // 不调用 createUploadFile / createFolderUpload（成功创建需要登录与网络）。
        await expectLater(
          transfers
              .pause('missing-upload', kind: TransferKind.upload)
              .timeout(const Duration(seconds: 30)),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'not_found')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  contains('上传任务不存在'),
                ),
          ),
        );
        await expectLater(
          transfers
              .retry('missing-upload', kind: TransferKind.upload)
              .timeout(const Duration(seconds: 30)),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'not_found')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  contains('上传任务不存在'),
                ),
          ),
        );
        await expectLater(
          transfers
              .remove('missing-upload', kind: TransferKind.upload)
              .timeout(const Duration(seconds: 30)),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'not_found')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  contains('上传任务不存在'),
                ),
          ),
        );

        // 真实 BridgeError（任务不存在）经仓库映射为 CoreException。
        debugPrint('FFI-DATA step 4: pause/retry missing download');
        await expectLater(
          transfers.pause('missing-task').timeout(const Duration(seconds: 30)),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'not_found')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  contains('下载任务不存在'),
                ),
          ),
        );
        await expectLater(
          transfers.retry('missing-task').timeout(const Duration(seconds: 30)),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'not_found',
            ),
          ),
        );
        // 分享管理已接入真实 FFI：未登录时 Core 在任何网络请求前返回旧
        // 401 业务码，桥接层解包为 not_authenticated，不创建/取消分享、不联网。
        debugPrint('FFI-DATA step 4b: shares.list without login');
        final FfiShareRepository shares = FfiShareRepository();
        await expectLater(
          shares.list().timeout(const Duration(seconds: 30)),
          throwsA(
            isA<CoreException>()
                .having(
                  (CoreException e) => e.code,
                  'code',
                  'not_authenticated',
                )
                .having((CoreException e) => e.message, 'message', isNotEmpty)
                .having((CoreException e) => e.retryable, 'retryable', isFalse),
          ),
        );
        // 传输与存储配置：getConfigJson 只读内存配置，不依赖登录/网络。
        // 仅验证 load 可读与关键字段合法；绝不调用 save/update/reset，避免
        // 改写配置或触发依赖账号/VIP 的重置。
        debugPrint('FFI-DATA step 4c: settings.load without login');
        final FfiSettingsRepository settings = FfiSettingsRepository();
        final ClientConfig clientConfig = await settings.load().timeout(
          const Duration(seconds: 30),
        );
        final TransferStorageConfig transfer = clientConfig.transferStorage;
        expect(transfer.downloadDir.trim(), isNotEmpty);
        expect(transfer.downloadMaxConcurrentTasks, greaterThan(0));
        expect(transfer.uploadMaxConcurrentTasks, greaterThan(0));
        expect(
          transfer.downloadConflictStrategy,
          isA<DownloadConflictStrategy>(),
        );
        expect(transfer.uploadConflictStrategy, isA<UploadConflictStrategy>());
        expect(clientConfig.rawMap['download'], isA<Map<String, dynamic>>());
        // 新可编辑传输参数也来自真实 Core 默认/当前配置（只读校验，不保存）。
        expect(
          transfer.downloadMaxGlobalThreads,
          inInclusiveRange(
            TransferStorageLimits.threadsMin,
            TransferStorageLimits.threadsMax,
          ),
        );
        expect(
          transfer.uploadMaxGlobalThreads,
          inInclusiveRange(
            TransferStorageLimits.threadsMin,
            TransferStorageLimits.threadsMax,
          ),
        );
        expect(
          transfer.downloadChunkSizeMb,
          inInclusiveRange(
            TransferStorageLimits.downloadChunkMinMb,
            TransferStorageLimits.downloadChunkMaxMb,
          ),
        );
        expect(
          transfer.uploadChunkSizeMb,
          inInclusiveRange(
            TransferStorageLimits.uploadChunkMinMb,
            TransferStorageLimits.uploadChunkMaxMb,
          ),
        );
        expect(
          transfer.downloadMaxRetries,
          inInclusiveRange(
            TransferStorageLimits.retriesMin,
            TransferStorageLimits.retriesMax,
          ),
        );
        expect(
          transfer.uploadMaxRetries,
          inInclusiveRange(
            TransferStorageLimits.retriesMin,
            TransferStorageLimits.retriesMax,
          ),
        );
        final Map<String, dynamic> rawDownload =
            clientConfig.rawMap['download'] as Map<String, dynamic>;
        final Map<String, dynamic> rawUpload =
            clientConfig.rawMap['upload'] as Map<String, dynamic>;
        expect(
          rawDownload['max_global_threads'],
          transfer.downloadMaxGlobalThreads,
        );
        expect(rawDownload['chunk_size_mb'], transfer.downloadChunkSizeMb);
        expect(rawDownload['max_retries'], transfer.downloadMaxRetries);
        expect(
          rawUpload['max_global_threads'],
          transfer.uploadMaxGlobalThreads,
        );
        expect(rawUpload['chunk_size_mb'], transfer.uploadChunkSizeMb);
        expect(rawUpload['max_retries'], transfer.uploadMaxRetries);
        expect(rawUpload['skip_hidden_files'], isA<bool>());
        expect(rawUpload['skip_rapid_upload'], isA<bool>());
        expect(rawUpload['skip_hidden_files'], transfer.uploadSkipHiddenFiles);
        expect(rawUpload['skip_rapid_upload'], transfer.uploadSkipRapidUpload);
        debugPrint(
          'FFI-DATA settings loaded: dir=${transfer.downloadDir}, '
          'downloadConcurrency=${transfer.downloadMaxConcurrentTasks}, '
          'uploadConcurrency=${transfer.uploadMaxConcurrentTasks}, '
          'downloadStrategy=${transfer.downloadConflictStrategy.wireValue}, '
          'uploadStrategy=${transfer.uploadConflictStrategy.wireValue}, '
          'downloadThreads=${transfer.downloadMaxGlobalThreads}, '
          'downloadChunk=${transfer.downloadChunkSizeMb}MB, '
          'downloadRetries=${transfer.downloadMaxRetries}, '
          'uploadThreads=${transfer.uploadMaxGlobalThreads}, '
          'uploadChunk=${transfer.uploadChunkSizeMb}MB, '
          'uploadRetries=${transfer.uploadMaxRetries}, '
          'skipHidden=${transfer.uploadSkipHiddenFiles}, '
          'skipRapid=${transfer.uploadSkipRapidUpload}',
        );
        // 转存任务列表已接入真实 FFI：getAllTransfers 跨账号聚合，未登录且
        // 没有任何转存管理器时不报未登录错误，而是安全返回空列表（只读，
        // 不发起预览/创建/取消/删除，不联网）。
        debugPrint('FFI-DATA step 4d: transfer jobs list without login');
        final FfiTransferRepository transferJobs = FfiTransferRepository();
        final List<TransferJob> transferJobList = await transferJobs
            .list()
            .timeout(const Duration(seconds: 30));
        expect(transferJobList, isEmpty);
        debugPrint(
          'FFI-DATA transfer jobs list: ${transferJobList.length} jobs',
        );
        // 自动备份只读检查（未登录、无写入/联网操作）：真实 Core 启动时会
        // 创建备份管理器单例，但无活跃账号时不注册到 per-uid 池，
        // autobackup_manager_for_active() 返回 None，因此三个只读入口
        // 均返回 CoreException(internal)「自动备份管理器未初始化」，
        // 而不是空列表/零状态。仓库完整保留 code/message/retryable。
        debugPrint('FFI-DATA step 4e: backup read-only APIs without login');
        final FfiBackupRepository backup = FfiBackupRepository();
        final Matcher autoBackupUninitialized = throwsA(
          isA<CoreException>()
              .having((CoreException e) => e.code, 'code', 'internal')
              .having((CoreException e) => e.message, 'message', '自动备份管理器未初始化')
              .having((CoreException e) => e.retryable, 'retryable', isFalse),
        );
        await expectLater(
          backup.managerStatus().timeout(const Duration(seconds: 30)),
          autoBackupUninitialized,
        );
        await expectLater(
          backup.encryptionStatus().timeout(const Duration(seconds: 30)),
          autoBackupUninitialized,
        );
          await expectLater(
            backup.listConfigs().timeout(const Duration(seconds: 30)),
            autoBackupUninitialized,
          );
          // 备份记录统计为只读入口：未登录/经理未初始化同样返回 Core 错误，
          // 不调用任何清理写操作。
          debugPrint(
            'FFI-DATA step 4e-b: backup record stats read-only '
            '(manager uninitialized)',
          );
          await expectLater(
            backup.getRecordStats().timeout(const Duration(seconds: 30)),
            autoBackupUninitialized,
          );
          // 密钥导入的本地空/空白守卫：在桥接 FFI 前即被 invalid_argument
          // 拒绝，不触达 Core/登录态/磁盘；绝不调用真实 generate/import(非空)/
          // export/delete/force 写操作或导出明文。
          expect(backup, isA<BackupRepository>());
          debugPrint('FFI-DATA step 4e-a: backup key import blank guard (local)');
          for (final String blank in <String>['', '   ', '\n\t ']) {
            await expectLater(
              backup.importEncryptionKey(
                key: blank,
                algorithm: 'ChaCha20-Poly1305',
              ),
              throwsA(
                isA<CoreException>()
                    .having(
                      (CoreException e) => e.code,
                      'code',
                      'invalid_argument',
                    )
                    .having(
                      (CoreException e) => e.message,
                      'message',
                      '请输入要导入的加密密钥',
                    )
                    .having(
                      (CoreException e) => e.retryable,
                      'retryable',
                      isFalse,
                    ),
              ),
            );
          }
          // 过期记录清理的本地非法天数守卫：0/负数在桥接 FFI 前即由
          // invalid_argument「清理天数必须至少为 1 天」拒绝；绝不调用
          // 真实 cleanup（即使 days:null/正数也不在这里调用）。
          debugPrint(
            'FFI-DATA step 4e-c: backup record cleanup invalid days '
            'guard (local, zero FFI)',
          );
          for (final int invalidDays in <int>[0, -1, -365]) {
            await expectLater(
              backup.cleanupRecords(days: invalidDays),
              throwsA(
                isA<CoreException>()
                    .having(
                      (CoreException e) => e.code,
                      'code',
                      'invalid_argument',
                    )
                    .having(
                      (CoreException e) => e.message,
                      'message',
                      '清理天数必须至少为 1 天',
                    )
                    .having(
                      (CoreException e) => e.retryable,
                      'retryable',
                      isFalse,
                    ),
              ),
            );
          }
          // 宿主文件管理器能力与安全错误路径：
          // - 仅查询 capability（真实 Windows 桌面应 supported=true）；
          // - 空路径 Core 本地拒绝 invalid_argument；
          // - 一个保证不存在的绝对路径触发 not_found（不创建/不使用真实
          //   目录，更不对任何存在路径调用 open，避免弹出 Explorer）。
          debugPrint(
            'FFI-DATA step 4e-d: open-folder capability + invalid/missing '
            'path guards (never opens an existing path)',
          );
          final FfiSystemRepository system = FfiSystemRepository();
          final OpenFolderCapability openFolderCapability = await system
              .getOpenFolderCapability()
              .timeout(const Duration(seconds: 30));
          debugPrint(
            'FFI-DATA open-folder capability: supported='
            '${openFolderCapability.supported} '
            'reason=${openFolderCapability.reason}',
          );
          expect(openFolderCapability.supported, isTrue);

          CoreException? emptyPathError;
          try {
            await system
                .openLocalFolder('')
                .timeout(const Duration(seconds: 30));
          } on CoreException catch (error) {
            emptyPathError = error;
          }
          debugPrint(
            'FFI-DATA open-folder empty path error: '
            'code=${emptyPathError?.code} '
            'message=${emptyPathError?.message} '
            'retryable=${emptyPathError?.retryable} '
            'details=${emptyPathError?.details}',
          );
          expect(emptyPathError, isNotNull);
          expect(emptyPathError!.code, 'invalid_argument');
          expect(emptyPathError.message, '路径不能为空');
          expect(emptyPathError.retryable, isFalse);
          // Real Core bridge details use numeric status codes (observed
          // status_code=400 for invalid_argument), not the symbolic code.
          expect(emptyPathError.details, startsWith('status_code='));

          String missingPath = '';
          int suffix = 0;
          while (true) {
            final int stamp =
                DateTime.now().microsecondsSinceEpoch + suffix;
            final String candidate =
                'D:\\TempReal\\__pcs_no_such_open_folder_$stamp';
            if (FileSystemEntity.typeSync(candidate, followLinks: false) ==
                FileSystemEntityType.notFound) {
              missingPath = candidate;
              break;
            }
            suffix++;
          }
          CoreException? missingPathError;
          try {
            await system
                .openLocalFolder(missingPath)
                .timeout(const Duration(seconds: 30));
          } on CoreException catch (error) {
            missingPathError = error;
          }
          debugPrint(
            'FFI-DATA open-folder missing path=$missingPath error: '
            'code=${missingPathError?.code} '
            'message=${missingPathError?.message} '
            'retryable=${missingPathError?.retryable} '
            'details=${missingPathError?.details}',
          );
          expect(missingPathError, isNotNull);
          expect(missingPathError!.code, 'not_found');
          expect(missingPathError.message, contains('路径不存在'));
          expect(missingPathError.message, contains(missingPath));
          expect(missingPathError.retryable, isFalse);
          expect(missingPathError.details, startsWith('status_code='));
          debugPrint(
          'FFI-DATA backup read-only checks: managerStatus/encryptionStatus/'
          'listConfigs/getRecordStats -> CoreException(internal: 自动备份管理器未初始化)',
        );
        // 分享同步只读/本地检查（未登录；不创建/更新/触发/取消/恢复/删除订阅，
        // 不调用 previewTree，不写盘不联网）。listSubscriptions 只读现有订阅；
        // previewCron 是纯本地解析/最小间隔校验（Core 从 Local::now 推下次时间）。
        debugPrint(
          'FFI-DATA step 4f: share-sync read-only/local APIs without login',
        );
        final FfiShareSyncRepository shareSync = FfiShareSyncRepository();
        // 实测：Core 启动时无条件初始化 ShareSyncManager（临时 home 的主库为空），
        // 未登录的 listSubscriptions 返回空数组而不是错误。
        final List<ShareSyncSubscription> subs = await shareSync
            .listSubscriptions()
            .timeout(const Duration(seconds: 30));
        expect(subs, isEmpty);
        debugPrint(
          'FFI-DATA share-sync listSubscriptions: ${subs.length} subscription(s)',
        );
        // 实测：*/10 * * * * 间隔恰为 600s 合法，返回 3 个下次时间（本地时区）。
        final ShareSyncCronPreview preview = await shareSync
            .previewCron('*/10 * * * *', count: 3)
            .timeout(const Duration(seconds: 30));
        expect(preview.valid, isTrue);
        expect(preview.description, isNotNull);
        expect(preview.error, isNull);
        expect(preview.nextRuns, hasLength(3));
        for (final String next in preview.nextRuns) {
          expect(next, matches(RegExp(r'^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$')));
        }
        debugPrint(
          'FFI-DATA share-sync previewCron */10: valid=${preview.valid} '
          'description=${preview.description} error=${preview.error} '
          'nextRuns=${preview.nextRuns} offset=${preview.utcOffsetMinutes}',
        );
        // 实测：每分钟触发过于频繁：valid=false + 最小间隔错误；Core 仍返回
        // upcoming 列表（3 条），因此既断言 valid/error 也断言 next_runs 数量。
        final ShareSyncCronPreview tooFrequent = await shareSync
            .previewCron('* * * * *', count: 3)
            .timeout(const Duration(seconds: 30));
        expect(tooFrequent.valid, isFalse);
        expect(tooFrequent.error, isNotNull);
        expect(tooFrequent.error, contains('至少需要 10 分钟'));
        expect(tooFrequent.nextRuns, hasLength(3));
        debugPrint(
          'FFI-DATA share-sync previewCron *: valid=${tooFrequent.valid} '
          'description=${tooFrequent.description} error=${tooFrequent.error} '
          'nextRuns=${tooFrequent.nextRuns}',
        );
        debugPrint('FFI-DATA step 5: all repository smoke checks passed');
      } finally {
        try {
          await rust.shutdownCore().timeout(const Duration(seconds: 60));
        } catch (_) {
          // Best-effort cleanup; the process exits after this test.
        }
        try {
          if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
        } catch (_) {
          // Temp directory cleanup is best-effort.
        }
      }
    });
  });
}
