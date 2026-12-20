import 'package:baidupcs_app/data/fake_transfer_repository.dart';
import 'package:baidupcs_app/data/ffi/ffi_mappers.dart';
import 'package:baidupcs_app/data/ffi/ffi_transfer_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';

rust.SharedFileDto _file({
  int fsId = 501,
  bool isDir = false,
  String path = '/项目计划书.pdf',
  int size = 2048,
  String name = '项目计划书.pdf',
}) {
  return rust.SharedFileDto(
    fsId: BigInt.from(fsId),
    isDir: isDir,
    path: path,
    size: BigInt.from(size),
    name: name,
  );
}

rust.PreviewShareInfoDto _info({String kind = 'personal', String? token}) {
  return rust.PreviewShareInfoDto(
    shortKey: 'short-key',
    shareid: 'share-id',
    uk: 'uk-value',
    bdstoken: 'sensitive-bdstoken',
    kind: kind,
    token: token,
  );
}

rust.TransferTaskDto _taskDto({
  String id = 'job-1',
  String shareUrl = 'https://pan.baidu.com/s/1abc',
  String? password = ' ab12 ',
  String savePath = '/我的资源',
  BigInt? saveFsId,
  bool autoDownload = true,
  String? localDownloadPath = r'D:\Downloads',
  String status = 'transferring',
  String? error,
  List<String> downloadTaskIds = const <String>['dl-1', '  ', 'dl-2'],
  List<rust.SharedFileDto>? files,
  int transferredCount = 2,
  int totalCount = 5,
  int createdAt = 1766000000,
  int updatedAt = 1766000060,
  List<String> failedDownloadIds = const <String>['dl-2'],
  List<String> completedDownloadIds = const <String>['dl-1'],
  int? downloadStartedAt,
  String? fileName = '  路线图.pptx  ',
  bool isShareDirectDownload = false,
  String? tempDir,
  List<BigInt>? selectedFsIds,
  BigInt? ownerUid,
  String? shareRootPath,
  bool isInternal = false,
  String? backupConfigId,
}) {
  return rust.TransferTaskDto(
    id: id,
    shareUrl: shareUrl,
    password: password,
    savePath: savePath,
    saveFsId: saveFsId ?? BigInt.from(1000),
    autoDownload: autoDownload,
    localDownloadPath: localDownloadPath,
    status: status,
    error: error,
    downloadTaskIds: downloadTaskIds,
    files: files ?? <rust.SharedFileDto>[_file()],
    transferredCount: transferredCount,
    totalCount: totalCount,
    createdAt: createdAt,
    updatedAt: updatedAt,
    failedDownloadIds: failedDownloadIds,
    completedDownloadIds: completedDownloadIds,
    downloadStartedAt: downloadStartedAt,
    fileName: fileName,
    isShareDirectDownload: isShareDirectDownload,
    tempDir: tempDir,
    selectedFsIds: Uint64List.fromList(
      selectedFsIds ?? <BigInt>[BigInt.from(501), BigInt.from(502)],
    ),
    ownerUid: ownerUid ?? BigInt.from(200002),
    shareRootPath: shareRootPath,
    isInternal: isInternal,
    backupConfigId: backupConfigId,
  );
}

CoreException _err(
  String message, {
  String code = 'internal',
  bool retryable = false,
}) {
  return CoreException(code: code, message: message, retryable: retryable);
}

void main() {
  group('transfer model mapping', () {
    test('mapTransferJob maps every field, lists and safe integers', () {
      final TransferJob job = mapTransferJob(
        _taskDto(
          id: 'job-42',
          shareUrl: 'https://pan.baidu.com/s/1abc',
          password: ' ab12 ',
          savePath: '/工作文档/接收',
          saveFsId: BigInt.from(1234567890123),
          autoDownload: true,
          localDownloadPath: r' D:\Downloads ',
          status: 'downloading',
          error: '  下载较慢  ',
          downloadTaskIds: const <String>['dl-1', '  ', 'dl-2 '],
          files: <rust.SharedFileDto>[
            _file(fsId: 501, name: '报告.pdf', size: 2048),
            _file(fsId: 502, isDir: true, path: '/设计稿', size: 0, name: ''),
          ],
          transferredCount: 3,
          totalCount: 5,
          createdAt: 1766000000,
          updatedAt: 1766000060,
          downloadStartedAt: 1766000030,
          fileName: '  路线图.pptx  ',
          isShareDirectDownload: true,
          tempDir: ' /tmp/dir ',
          selectedFsIds: <BigInt>[
            BigInt.from(501),
            BigInt.from(9007199254740993),
          ],
          ownerUid: BigInt.from(200002),
          shareRootPath: ' /共享 ',
          isInternal: true,
          backupConfigId: ' backup-1 ',
        ),
      );
      expect(job.id, 'job-42');
      expect(job.shareUrl, 'https://pan.baidu.com/s/1abc');
      expect(job.password, 'ab12');
      expect(job.savePath, '/工作文档/接收');
      expect(job.saveFsId, 1234567890123);
      expect(job.autoDownload, isTrue);
      expect(job.localDownloadPath, r'D:\Downloads');
      expect(job.status, TransferJobStatus.downloading);
      expect(job.rawStatus, 'downloading');
      expect(job.error, '下载较慢');
      expect(job.downloadTaskIds, <String>['dl-1', 'dl-2']);
      expect(job.files, hasLength(2));
      expect(job.files[0].fsId, 501);
      expect(job.files[0].displayName, '报告.pdf');
      expect(job.files[1].isDir, isTrue);
      expect(job.files[1].displayName, '设计稿');
      expect(job.transferredCount, 3);
      expect(job.totalCount, 5);
      expect(
        job.createdAt,
        DateTime.fromMillisecondsSinceEpoch(1766000000 * 1000),
      );
      expect(
        job.updatedAt,
        DateTime.fromMillisecondsSinceEpoch(1766000060 * 1000),
      );
      expect(
        job.downloadStartedAt,
        DateTime.fromMillisecondsSinceEpoch(1766000030 * 1000),
      );
      expect(job.failedDownloadIds, <String>['dl-2']);
      expect(job.completedDownloadIds, <String>['dl-1']);
      expect(job.fileName, '路线图.pptx');
      expect(job.isShareDirectDownload, isTrue);
      expect(job.tempDir, '/tmp/dir');
      expect(job.selectedFsIds, <int>[501, 9007199254740993]);
      expect(job.ownerUid, 200002);
      expect(job.shareRootPath, '/共享');
      expect(job.isInternal, isTrue);
      expect(job.backupConfigId, 'backup-1');
      expect(job.progress, closeTo(0.6, 1e-9));
      expect(job.failedDownloadsCount, 1);
      expect(job.hasDownloadTasks, isTrue);
    });

    test(
      'TransferJob status enum covers all wire values and grouping helpers',
      () {
        expect(TransferJobStatus.values.map((e) => e.wireValue), <String>[
          'queued',
          'checking_share',
          'transferring',
          'transfer_failed',
          'transferred',
          'downloading',
          'download_failed',
          'cleaning',
          'completed',
          'unknown',
        ]);
        for (final TransferJobStatus status in <TransferJobStatus>[
          TransferJobStatus.queued,
          TransferJobStatus.checkingShare,
          TransferJobStatus.transferring,
          TransferJobStatus.downloading,
          TransferJobStatus.cleaning,
        ]) {
          expect(status.isActive, isTrue, reason: status.wireValue);
          expect(status.isTerminal, isFalse, reason: status.wireValue);
        }
        for (final TransferJobStatus status in <TransferJobStatus>[
          TransferJobStatus.transferFailed,
          TransferJobStatus.transferred,
          TransferJobStatus.downloadFailed,
          TransferJobStatus.completed,
          TransferJobStatus.unknown,
        ]) {
          expect(status.isActive, isFalse, reason: status.wireValue);
          expect(status.isTerminal, isTrue, reason: status.wireValue);
        }
        expect(TransferJobStatus.transferFailed.isFailed, isTrue);
        expect(TransferJobStatus.downloadFailed.isFailed, isTrue);
        expect(TransferJobStatus.completed.isFailed, isFalse);
        expect(TransferJobStatus.transferred.isSuccessful, isTrue);
        expect(TransferJobStatus.completed.isSuccessful, isTrue);
        expect(TransferJobStatus.downloadFailed.isSuccessful, isFalse);
        expect(
          TransferJobStatus.fromWire('  TRANSFERRING '),
          TransferJobStatus.transferring,
        );
        expect(
          TransferJobStatus.fromWire('future_status'),
          TransferJobStatus.unknown,
        );
        expect(TransferJobStatus.fromWire(''), TransferJobStatus.unknown);
        final TransferJob unknown = mapTransferJob(
          _taskDto(status: 'future_status'),
        );
        expect(unknown.status, TransferJobStatus.unknown);
        expect(unknown.rawStatus, 'future_status');
        expect(unknown.status.isTerminal, isTrue);
      },
    );

    test(
      'mapping clamps negative/over-range values and tolerates missing optional fields',
      () {
        final TransferJob job = mapTransferJob(
          _taskDto(
            status: 'transfer_failed',
            password: '   ',
            error: '   ',
            localDownloadPath: null,
            saveFsId: BigInt.parse('999999999999999999999999'),
            transferredCount: -3,
            totalCount: -1,
            createdAt: -5,
            updatedAt: 253402300800,
            downloadStartedAt: 0,
            downloadTaskIds: const <String>[],
            files: const <rust.SharedFileDto>[],
            fileName: '   ',
            selectedFsIds: const <BigInt>[],
            ownerUid: BigInt.parse('999999999999999999999999'),
            tempDir: null,
            shareRootPath: null,
            backupConfigId: null,
            failedDownloadIds: const <String>[],
            completedDownloadIds: const <String>[],
          ),
        );
        expect(job.saveFsId, 0x7fffffffffffffff);
        expect(job.ownerUid, 0x7fffffffffffffff);
        expect(job.transferredCount, 0);
        expect(job.totalCount, 0);
        expect(job.hasTotal, isFalse);
        expect(job.progress, 0);
        expect(job.createdAt, isNull);
        expect(job.updatedAt, isNull);
        expect(job.downloadStartedAt, isNull);
        expect(job.password, isNull);
        expect(job.error, isNull);
        expect(job.localDownloadPath, isNull);
        expect(job.fileName, isNull);
        expect(job.downloadTaskIds, isEmpty);
        expect(job.files, isEmpty);
        expect(job.selectedFsIds, isEmpty);
        expect(job.hasDownloadTasks, isFalse);
        expect(job.displayName, 'https://pan.baidu.com/s/1abc');
        expect(job.failedDownloadsCount, 0);
        final TransferJob noName = mapTransferJob(
          _taskDto(
            shareUrl: '  ',
            fileName: null,
            files: <rust.SharedFileDto>[_file(name: '', path: '/a/b/c.txt')],
          ),
        );
        expect(noName.displayName, 'c.txt');
      },
    );

    test(
      'SharePreview mapping preserves files and in-memory ShareInfo; toString redacts credentials',
      () {
        final SharePreview preview = mapSharePreview(
          rust.PreviewShareResultDto(
            files: <rust.SharedFileDto>[
              _file(fsId: 501, name: '项目计划书.pdf', size: 2516582),
              _file(fsId: 502, isDir: true, path: '/设计稿', size: 0, name: '设计稿'),
            ],
            shareInfo: _info(kind: 'apaas', token: 'secret-token'),
          ),
        );
        expect(preview.files, hasLength(2));
        expect(preview.files.first.fsId, 501);
        expect(preview.files.first.size, 2516582);
        expect(preview.files.first.isDir, isFalse);
        expect(preview.files.first.path, '/项目计划书.pdf');
        expect(preview.shareInfo, isNotNull);
        expect(preview.shareInfo!.shortKey, 'short-key');
        expect(preview.shareInfo!.shareid, 'share-id');
        expect(preview.shareInfo!.uk, 'uk-value');
        expect(preview.shareInfo!.bdstoken, 'sensitive-bdstoken');
        expect(preview.shareInfo!.kind, 'apaas');
        expect(preview.shareInfo!.token, 'secret-token');
        final String text = preview.shareInfo.toString();
        expect(text, contains('ShareInfo'));
        expect(text, isNot(contains('sensitive-bdstoken')));
        expect(text, isNot(contains('secret-token')));
        expect(text, isNot(contains('uk-value')));

        final SharePreview empty = mapSharePreview(
          const rust.PreviewShareResultDto(
            files: <rust.SharedFileDto>[],
            shareInfo: null,
          ),
        );
        expect(empty.files, isEmpty);
        expect(empty.shareInfo, isNull);
      },
    );
  });

  group('FfiTransferRepository', () {
    test(
      'previewShareFiles trims url/password, forwards page/num and maps result',
      () async {
        final List<String> calls = <String>[];
        final FfiTransferRepository repo = FfiTransferRepository(
          api: FfiTransferApi(
            previewShareFiles:
                ({
                  required String shareUrl,
                  String? password,
                  int? page,
                  int? num,
                }) async {
                  calls.add('url=$shareUrl|pwd=$password|page=$page|num=$num');
                  return rust.PreviewShareResultDto(
                    files: <rust.SharedFileDto>[
                      _file(fsId: 501, name: '报告.pdf'),
                    ],
                    shareInfo: _info(token: 'tok'),
                  );
                },
          ),
        );
        final SharePreview preview = await repo.previewShareFiles(
          shareUrl: '  https://pan.baidu.com/s/1abc  ',
          password: ' ab12 ',
          page: 2,
          num: 100,
        );
        expect(calls, <String>[
          'url=https://pan.baidu.com/s/1abc|pwd=ab12|page=2|num=100',
        ]);
        expect(preview.files.single.name, '报告.pdf');
        expect(preview.shareInfo!.token, 'tok');
        await repo.previewShareFiles(
          shareUrl: 'https://pan.baidu.com/s/1abc',
          password: '   ',
        );
        expect(
          calls.last,
          'url=https://pan.baidu.com/s/1abc|pwd=null|page=null|num=null',
        );
        await expectLater(
          repo.previewShareFiles(shareUrl: '   '),
          throwsA(
            isA<CoreException>()
                .having((e) => e.code, 'code', 'invalid_argument')
                .having((e) => e.retryable, 'retryable', isFalse),
          ),
        );
        expect(calls, hasLength(2));
      },
    );

    test(
      'previewShareFiles preserves custom transfer error codes/messages and retryable',
      () async {
        for (final ({String code, String message}) spec
            in <({String code, String message})>[
              (code: 'need_password', message: '请输入提取码'),
              (code: 'invalid_password', message: '提取码错误'),
              (code: 'share_expired', message: '分享已过期'),
              (code: 'share_not_found', message: '分享不存在或已被取消'),
              (code: 'manager_not_ready', message: '转存管理器未初始化'),
              (code: 'internal', message: '解析分享失败: 上游超时'),
            ]) {
          final FfiTransferRepository repo = FfiTransferRepository(
            api: FfiTransferApi(
              previewShareFiles:
                  ({
                    required String shareUrl,
                    String? password,
                    int? page,
                    int? num,
                  }) async => throw rust.BridgeError(
                    code: spec.code,
                    message: spec.message,
                    retryable: false,
                  ),
            ),
          );
          await expectLater(
            repo.previewShareFiles(shareUrl: 'https://pan.baidu.com/s/1abc'),
            throwsA(
              isA<CoreException>()
                  .having((e) => e.code, 'code', spec.code)
                  .having((e) => e.message, 'message', spec.message)
                  .having((e) => e.retryable, 'retryable', isFalse),
            ),
            reason: spec.code,
          );
        }
      },
    );

    test(
      'previewShareDir forwards credentials/dir/paging and maps; incomplete credentials rejected locally',
      () async {
        final List<String> calls = <String>[];
        final FfiTransferRepository repo = FfiTransferRepository(
          api: FfiTransferApi(
            previewShareDir:
                ({
                  required String shortKey,
                  required String shareid,
                  required String uk,
                  required String bdstoken,
                  required String dir,
                  int? page,
                  int? num,
                  String? kind,
                  String? token,
                }) async {
                  calls.add(
                    '$shortKey|$shareid|$uk|$bdstoken|$dir|$page|$num|$kind|$token',
                  );
                  return rust.PreviewShareResultDto(
                    files: <rust.SharedFileDto>[
                      _file(fsId: 777, name: '子目录文件.pdf'),
                    ],
                    shareInfo: _info(kind: 'personal'),
                  );
                },
          ),
        );
        final SharePreview sub = await repo.previewShareDir(
          shortKey: ' short ',
          shareid: ' share ',
          uk: ' uk ',
          bdstoken: ' token-b ',
          dir: '/设计稿',
          page: 2,
          num: 50,
          kind: 'personal',
          token: 'opaque',
        );
        expect(
          calls.single,
          'short|share|uk|token-b|/设计稿|2|50|personal|opaque',
        );
        expect(sub.files.single.fsId, 777);
        await expectLater(
          repo.previewShareDir(
            shortKey: '  ',
            shareid: 's',
            uk: 'u',
            bdstoken: 'b',
            dir: '/',
          ),
          throwsA(
            isA<CoreException>().having(
              (e) => e.code,
              'code',
              'invalid_argument',
            ),
          ),
        );
        expect(calls, hasLength(1));
      },
    );

    test(
      'createTransfer forwards complete parameters including typed selectedFsIds and maps result',
      () async {
        final List<String> calls = <String>[];
        final FfiTransferRepository repo = FfiTransferRepository(
          api: FfiTransferApi(
            createTransfer:
                ({
                  required String shareUrl,
                  String? password,
                  required String savePath,
                  required BigInt saveFsId,
                  bool? autoDownload,
                  String? localDownloadPath,
                  required bool isShareDirectDownload,
                  Uint64List? selectedFsIds,
                  BigInt? uid,
                }) async {
                  calls.add(
                    'url=$shareUrl|pwd=$password|path=$savePath|fsId=$saveFsId|'
                    'auto=$autoDownload|local=$localDownloadPath|direct=$isShareDirectDownload|'
                    'ids=${selectedFsIds?.toList()}|uid=$uid',
                  );
                  return const rust.CreateTransferResultDto(
                    taskId: ' job-9 ',
                    status: ' queued ',
                    needPassword: false,
                  );
                },
          ),
        );
        final CreatedTransfer created = await repo.createTransfer(
          shareUrl: ' https://pan.baidu.com/s/1abc ',
          password: ' ab12 ',
          savePath: ' /工作文档/接收 ',
          saveFsId: 1234567890123,
          autoDownload: null,
          localDownloadPath: null,
          isShareDirectDownload: false,
          selectedFsIds: <int>[501, 9007199254740993],
        );
        expect(
          calls.single,
          contains(
            'url=https://pan.baidu.com/s/1abc|pwd=ab12|path=/工作文档/接收|fsId=1234567890123|auto=null|local=null|direct=false|',
          ),
        );
        expect(calls.single, contains('ids=[501, 9007199254740993]|uid=null'));
        expect(created.taskId, 'job-9');
        expect(created.status, 'queued');
        expect(created.needPassword, isFalse);

        await repo.createTransfer(
          shareUrl: 'https://pan.baidu.com/s/1abc',
          savePath: '/',
          saveFsId: 0,
          isShareDirectDownload: false,
          selectedFsIds: null,
        );
        expect(
          calls.last,
          contains(
            'pwd=null|path=/|fsId=0|auto=null|local=null|direct=false|ids=null|uid=null',
          ),
        );
        final CreatedTransfer needPwd =
            await (FfiTransferRepository(
              api: FfiTransferApi(
                createTransfer:
                    ({
                      required String shareUrl,
                      String? password,
                      required String savePath,
                      required BigInt saveFsId,
                      bool? autoDownload,
                      String? localDownloadPath,
                      required bool isShareDirectDownload,
                      Uint64List? selectedFsIds,
                      BigInt? uid,
                    }) async => const rust.CreateTransferResultDto(
                      taskId: null,
                      status: null,
                      needPassword: true,
                    ),
              ),
            )).createTransfer(
              shareUrl: 'u',
              savePath: '/',
              saveFsId: 0,
              isShareDirectDownload: false,
            );
        expect(needPwd.needPassword, isTrue);
        expect(needPwd.taskId, isNull);
        expect(needPwd.status, isNull);
      },
    );

    test(
      'createTransfer validates locally and preserves business error codes',
      () async {
        int calls = 0;
        final FfiTransferRepository repo = FfiTransferRepository(
          api: FfiTransferApi(
            createTransfer:
                ({
                  required String shareUrl,
                  String? password,
                  required String savePath,
                  required BigInt saveFsId,
                  bool? autoDownload,
                  String? localDownloadPath,
                  required bool isShareDirectDownload,
                  Uint64List? selectedFsIds,
                  BigInt? uid,
                }) async {
                  calls++;
                  return const rust.CreateTransferResultDto(
                    taskId: 'job',
                    status: 'queued',
                    needPassword: false,
                  );
                },
          ),
        );
        final List<Future<CreatedTransfer> Function()> invalid =
            <Future<CreatedTransfer> Function()>[
              () => repo.createTransfer(
                shareUrl: ' ',
                savePath: '/',
                saveFsId: 0,
                isShareDirectDownload: false,
              ),
              () => repo.createTransfer(
                shareUrl: 'u',
                savePath: '  ',
                saveFsId: 0,
                isShareDirectDownload: false,
              ),
              () => repo.createTransfer(
                shareUrl: 'u',
                savePath: '/',
                saveFsId: -1,
                isShareDirectDownload: false,
              ),
              () => repo.createTransfer(
                shareUrl: 'u',
                savePath: '/',
                saveFsId: 0,
                isShareDirectDownload: false,
                selectedFsIds: const <int>[],
              ),
              () => repo.createTransfer(
                shareUrl: 'u',
                savePath: '/',
                saveFsId: 0,
                isShareDirectDownload: false,
                selectedFsIds: const <int>[1, -2],
              ),
            ];
        for (final Future<CreatedTransfer> Function() call in invalid) {
          await expectLater(
            call(),
            throwsA(
              isA<CoreException>().having(
                (e) => e.code,
                'code',
                'invalid_argument',
              ),
            ),
          );
        }
        expect(calls, 0);
        for (final ({String code, String message, bool retryable}) spec
            in <({String code, String message, bool retryable})>[
              (code: 'need_password', message: '该分享需要提取码', retryable: false),
              (code: 'invalid_password', message: '提取码不正确', retryable: false),
              (code: 'share_expired', message: '分享已过期', retryable: false),
              (code: 'share_not_found', message: '分享不存在', retryable: false),
              (
                code: 'manager_not_ready',
                message: '未登录，无法创建转存任务',
                retryable: false,
              ),
              (code: 'insufficient_space', message: '网盘空间不足', retryable: false),
              (
                code: 'transfer_failed',
                message: '转存失败: 违反分享协议',
                retryable: false,
              ),
              (code: 'download_failed', message: '下载失败', retryable: true),
              (code: 'internal', message: '转存服务异常', retryable: true),
            ]) {
          final FfiTransferRepository failing = FfiTransferRepository(
            api: FfiTransferApi(
              createTransfer:
                  ({
                    required String shareUrl,
                    String? password,
                    required String savePath,
                    required BigInt saveFsId,
                    bool? autoDownload,
                    String? localDownloadPath,
                    required bool isShareDirectDownload,
                    Uint64List? selectedFsIds,
                    BigInt? uid,
                  }) async => throw rust.BridgeError(
                    code: spec.code,
                    message: spec.message,
                    retryable: spec.retryable,
                  ),
            ),
          );
          await expectLater(
            failing.createTransfer(
              shareUrl: 'u',
              savePath: '/',
              saveFsId: 0,
              isShareDirectDownload: false,
            ),
            throwsA(
              isA<CoreException>()
                  .having((e) => e.code, 'code', spec.code)
                  .having((e) => e.message, 'message', spec.message)
                  .having((e) => e.retryable, 'retryable', spec.retryable),
            ),
            reason: spec.code,
          );
        }
      },
    );

    test(
      'list/get/cancel/delete forward ids, map jobs, validate empty ids and preserve errors',
      () async {
        final List<String> calls = <String>[];
        Object? error;
        final FfiTransferRepository repo = FfiTransferRepository(
          api: FfiTransferApi(
            getAllTransfers:
                ({bool? isShareDirectDownload, BigInt? uid}) async {
                  calls.add('list|direct=$isShareDirectDownload|uid=$uid');
                  if (error != null) throw error;
                  return <rust.TransferTaskDto>[
                    _taskDto(id: 'job-1', status: 'queued'),
                    _taskDto(id: 'job-2', status: 'completed', error: null),
                  ];
                },
            getTransfer: ({required String taskId}) async {
              calls.add('get:$taskId');
              if (error != null) throw error;
              return _taskDto(id: taskId, status: 'transferred');
            },
            cancelTransfer: ({required String taskId}) async {
              calls.add('cancel:$taskId');
              if (error != null) throw error;
            },
            deleteTransfer: ({required String taskId}) async {
              calls.add('delete:$taskId');
              if (error != null) throw error;
            },
          ),
        );
        final List<TransferJob> jobs = await repo.list();
        expect(calls.single, 'list|direct=null|uid=null');
        expect(jobs.map((j) => j.id), <String>['job-1', 'job-2']);
        expect(jobs.first.status, TransferJobStatus.queued);
        expect(jobs.last.status, TransferJobStatus.completed);
        final TransferJob one = await repo.get(' job-2 ');
        expect(calls.last, 'get:job-2');
        expect(one.status, TransferJobStatus.transferred);
        await repo.cancel(' job-1 ');
        await repo.delete(' job-2 ');
        expect(calls.sublist(1), <String>[
          'get:job-2',
          'cancel:job-1',
          'delete:job-2',
        ]);
        for (final Future<void> Function() call in <Future<void> Function()>[
          () => repo.get('  '),
          () => repo.cancel(''),
          () => repo.delete('   '),
        ]) {
          await expectLater(
            call(),
            throwsA(
              isA<CoreException>().having(
                (e) => e.code,
                'code',
                'invalid_argument',
              ),
            ),
          );
        }
        expect(calls, hasLength(4));

        error = _err('任务不存在: job-x', code: 'not_found');
        for (final Future<void> Function() call in <Future<void> Function()>[
          () async {
            await repo.list();
          },
          () async {
            await repo.get('job-x');
          },
          () => repo.cancel('job-x'),
          () => repo.delete('job-x'),
        ]) {
          await expectLater(
            call(),
            throwsA(
              isA<CoreException>()
                  .having((e) => e.code, 'code', 'not_found')
                  .having((e) => e.message, 'message', '任务不存在: job-x'),
            ),
          );
        }
        error = _err('转存管理器未初始化', code: 'manager_not_ready');
        await expectLater(
          repo.list(),
          throwsA(
            isA<CoreException>().having(
              (e) => e.code,
              'code',
              'manager_not_ready',
            ),
          ),
        );
      },
    );
  });

  group('FakeTransferRepository', () {
    test(
      'default demo data spans active/terminal statuses; preview/create/list/get/cancel/delete record args and mutate state',
      () async {
        final FakeTransferRepository repo = FakeTransferRepository(
          latency: Duration.zero,
        );
        expect(
          repo.jobs.map((j) => j.status).toSet(),
          containsAll(<TransferJobStatus>[
            TransferJobStatus.transferring,
            TransferJobStatus.checkingShare,
            TransferJobStatus.transferred,
            TransferJobStatus.downloadFailed,
            TransferJobStatus.transferFailed,
            TransferJobStatus.completed,
          ]),
        );
        final List<TransferJob> listed = await repo.list();
        expect(listed, hasLength(6));
        expect(repo.listCalls, 1);

        final SharePreview preview = await repo.previewShareFiles(
          shareUrl: 'https://pan.baidu.com/s/1abc',
          password: ' ab12 ',
          num: 100,
        );
        expect(preview.files, hasLength(4));
        expect(repo.previewCalls, 1);
        expect(
          repo.previewHistory.single.shareUrl,
          'https://pan.baidu.com/s/1abc',
        );
        expect(repo.previewHistory.single.password, ' ab12 ');
        expect(repo.previewHistory.single.num, 100);
        final SharePreview dir = await repo.previewShareDir(
          shortKey: 'short',
          shareid: 'id',
          uk: 'uk',
          bdstoken: 'bdstoken',
          dir: '/设计稿',
          page: 2,
          num: 50,
          kind: 'personal',
          token: 'tok',
        );
        expect(repo.previewDirCalls, 1);
        expect(dir.files, hasLength(1));
        expect(repo.previewDirHistory.single.password, 'tok');

        final CreatedTransfer created = await repo.createTransfer(
          shareUrl: ' https://pan.baidu.com/s/1abc ',
          password: ' ab12 ',
          savePath: ' /我的资源/接收 ',
          saveFsId: 1000,
          autoDownload: null,
          localDownloadPath: null,
          isShareDirectDownload: false,
          selectedFsIds: const <int>[501, 503],
        );
        expect(repo.createCalls, 1);
        final FakeCreateTransferCall call = repo.createHistory.single;
        expect(call.shareUrl, ' https://pan.baidu.com/s/1abc ');
        expect(call.password, ' ab12 ');
        expect(call.savePath, ' /我的资源/接收 ');
        expect(call.saveFsId, 1000);
        expect(call.autoDownload, isNull);
        expect(call.localDownloadPath, isNull);
        expect(call.isShareDirectDownload, isFalse);
        expect(call.selectedFsIds, <int>[501, 503]);
        expect(created.taskId, 'tj-93001');
        expect(created.status, 'queued');
        expect(created.needPassword, isFalse);
        expect(repo.lastCreatedTaskId, 'tj-93001');
        final List<TransferJob> afterCreate = await repo.list();
        expect(afterCreate, hasLength(7));
        final TransferJob fresh = afterCreate.first;
        expect(fresh.id, 'tj-93001');
        expect(fresh.status, TransferJobStatus.queued);
        expect(fresh.shareUrl, 'https://pan.baidu.com/s/1abc');
        expect(fresh.password, 'ab12');
        expect(fresh.savePath, '/我的资源/接收');
        expect(fresh.saveFsId, 1000);
        expect(fresh.files.map((f) => f.fsId), <int>[501, 503]);
        expect(fresh.totalCount, 2);
        expect(fresh.transferredCount, 0);
        expect(fresh.selectedFsIds, <int>[501, 503]);
        expect(fresh.createdAt, isNotNull);
        final TransferJob got = await repo.get('tj-93001');
        expect(got.id, 'tj-93001');
        expect(repo.getIds, <String>['tj-93001']);
        await expectLater(
          repo.get('missing'),
          throwsA(
            isA<CoreException>().having((e) => e.code, 'code', 'not_found'),
          ),
        );

        await repo.cancel('tj-93001');
        expect(repo.cancelCalls, 1);
        expect(repo.cancelIds, <String>['tj-93001']);
        final TransferJob cancelled = await repo.get('tj-93001');
        expect(cancelled.status, TransferJobStatus.transferFailed);
        expect(cancelled.rawStatus, 'transfer_failed');
        expect(cancelled.error, '用户取消');
        await expectLater(
          repo.cancel('tj-93001'),
          throwsA(
            isA<CoreException>().having(
              (e) => e.code,
              'code',
              'transfer_failed',
            ),
          ),
        );

        await repo.delete('tj-93001');
        expect(repo.deleteCalls, 1);
        expect(repo.deleteIds, <String>['tj-93001']);
        expect((await repo.list()).where((j) => j.id == 'tj-93001'), isEmpty);
        await expectLater(
          repo.delete('tj-93001'),
          throwsA(
            isA<CoreException>().having((e) => e.code, 'code', 'not_found'),
          ),
        );
      },
    );

    test(
      'scripted preview/create/list/cancel/delete errors and need_password flows work; replaceJobs resets data',
      () async {
        final FakeTransferRepository repo = FakeTransferRepository(
          latency: Duration.zero,
        );
        final CoreException needPwd = _err('请输入提取码', code: 'need_password');
        repo.previewErrorWithoutPassword = needPwd;
        await expectLater(
          repo.previewShareFiles(shareUrl: 'https://pan.baidu.com/s/1abc'),
          throwsA(same(needPwd)),
        );
        expect(
          (await repo.previewShareFiles(
            shareUrl: 'https://pan.baidu.com/s/1abc',
            password: 'ab12',
          )).files,
          hasLength(4),
        );
        final CoreException invalidPwd = _err(
          '提取码错误',
          code: 'invalid_password',
        );
        repo.previewError = invalidPwd;
        await expectLater(
          repo.previewShareFiles(shareUrl: 'u', password: 'bad'),
          throwsA(same(invalidPwd)),
        );
        repo
          ..previewError = null
          ..previewErrorWithoutPassword = null
          ..previewResultsByPassword['9999'] = const SharePreview(
            files: <SharePreviewItem>[
              SharePreviewItem(
                fsId: 999,
                isDir: false,
                path: '/vip.pdf',
                size: 10,
                name: 'vip.pdf',
              ),
            ],
          );
        expect(
          (await repo.previewShareFiles(
            shareUrl: 'u',
            password: '9999',
          )).files.single.fsId,
          999,
        );

        final CoreException createPwd = _err('需要提取码', code: 'need_password');
        repo.createErrorWithoutPassword = createPwd;
        await expectLater(
          repo.createTransfer(
            shareUrl: 'u',
            savePath: '/',
            saveFsId: 0,
            isShareDirectDownload: false,
          ),
          throwsA(same(createPwd)),
        );
        repo.createErrorWithoutPassword = null;
        repo.createResultOverride = const CreatedTransfer(
          taskId: null,
          status: null,
          needPassword: true,
        );
        final CreatedTransfer needs = await repo.createTransfer(
          shareUrl: 'u',
          savePath: '/',
          saveFsId: 0,
          isShareDirectDownload: false,
        );
        expect(needs.needPassword, isTrue);
        expect(needs.taskId, isNull);
        repo
          ..createResultOverride = null
          ..createError = _err('网盘空间不足', code: 'insufficient_space');
        await expectLater(
          repo.createTransfer(
            shareUrl: 'u',
            savePath: '/',
            saveFsId: 0,
            isShareDirectDownload: false,
          ),
          throwsA(
            isA<CoreException>().having(
              (e) => e.code,
              'code',
              'insufficient_space',
            ),
          ),
        );
        expect(repo.jobs, hasLength(6));

        repo
          ..createError = null
          ..listError = _err('读取转存任务失败', code: 'internal')
          ..getError = _err('任务不存在', code: 'not_found')
          ..cancelError = _err('取消失败', code: 'transfer_failed')
          ..deleteError = _err('删除失败', code: 'internal')
          ..previewDirError = _err('目录预览失败', code: 'internal');
        await expectLater(repo.list(), throwsA(isA<CoreException>()));
        await expectLater(repo.get('any'), throwsA(isA<CoreException>()));
        await expectLater(repo.cancel('any'), throwsA(isA<CoreException>()));
        await expectLater(repo.delete('any'), throwsA(isA<CoreException>()));
        await expectLater(
          repo.previewShareDir(
            shortKey: 's',
            shareid: 'i',
            uk: 'u',
            bdstoken: 'b',
            dir: '/',
          ),
          throwsA(isA<CoreException>()),
        );
        repo
          ..listError = null
          ..getError = null
          ..cancelError = null
          ..deleteError = null
          ..previewDirError = null
          ..replaceJobs(<TransferJob>[
            TransferJob(
              id: 'custom',
              shareUrl: 'u',
              savePath: '/',
              status: TransferJobStatus.completed,
              rawStatus: 'completed',
              transferredCount: 1,
              totalCount: 1,
            ),
          ]);
        expect(repo.jobs.single.id, 'custom');
        await repo.delete('custom');
        expect(repo.jobs, isEmpty);
      },
    );
  });
}
