import 'package:baidupcs_app/data/fake_offline_repository.dart';
import 'package:baidupcs_app/data/ffi/ffi_mappers.dart';
import 'package:baidupcs_app/data/ffi/ffi_offline_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter_test/flutter_test.dart';

rust.CloudDlTaskDto _dto({
  int taskId = 90001,
  int status = 1,
  String statusText = '下载进行中',
  BigInt? fileSize,
  BigInt? finishedSize,
  BigInt? createTime,
  BigInt? startTime,
  BigInt? finishTime,
  String savePath = '/离线下载',
  String sourceUrl = 'https://example.com/archive.zip',
  String taskName = '归档包.zip',
  int odType = 1,
  int result = 0,
  BigInt? ownerUid,
}) {
  return rust.CloudDlTaskDto(
    taskId: taskId,
    status: status,
    statusText: statusText,
    fileSize: fileSize ?? BigInt.from(1024),
    finishedSize: finishedSize ?? BigInt.from(512),
    createTime: createTime ?? BigInt.from(1765800000),
    startTime: startTime ?? BigInt.zero,
    finishTime: finishTime ?? BigInt.zero,
    savePath: savePath,
    sourceUrl: sourceUrl,
    taskName: taskName,
    odType: odType,
    result: result,
    ownerUid: ownerUid,
  );
}

CloudDlTask _task({
  int taskId = 1,
  OfflineTaskStatus status = OfflineTaskStatus.running,
  String statusText = '下载进行中',
  int fileSize = 100,
  int finishedSize = 25,
  int createTimeSeconds = 1765800000,
  String savePath = '/离线下载',
  String sourceUrl = 'https://example.com/archive.zip',
  String taskName = '归档包.zip',
}) {
  return CloudDlTask(
    taskId: taskId,
    status: status,
    statusText: statusText,
    fileSize: fileSize,
    finishedSize: finishedSize,
    createTimeSeconds: createTimeSeconds,
    savePath: savePath,
    sourceUrl: sourceUrl,
    taskName: taskName,
  );
}

FfiOfflineApi _throwingApi(Object error) {
  return FfiOfflineApi(
    listCloudDlTasks: () async => throw error,
    refreshCloudDlTasks: () async => throw error,
    clearCloudDlTasks: () async => throw error,
    addCloudDlTask:
        ({
          required String sourceUrl,
          required String savePath,
          required bool autoDownload,
          String? localDownloadPath,
          required bool askDownloadPath,
          BigInt? uid,
        }) async => throw error,
    cancelCloudDlTask: ({required int taskId}) async => throw error,
    deleteCloudDlTask: ({required int taskId}) async => throw error,
  );
}

void main() {
  group('OfflineTaskStatus', () {
    test('classifies every backend CloudDlTaskStatus code', () {
      expect(OfflineTaskStatus.fromStatusCode(0), OfflineTaskStatus.completed);
      expect(OfflineTaskStatus.fromStatusCode(1), OfflineTaskStatus.running);
      for (final int code in <int>[2, 3, 4, 5, 6]) {
        expect(
          OfflineTaskStatus.fromStatusCode(code),
          OfflineTaskStatus.failed,
          reason: 'code $code is a failure state',
        );
      }
      expect(OfflineTaskStatus.fromStatusCode(7), OfflineTaskStatus.cancelled);
      for (final int code in <int>[-1, 8, 99, 1000]) {
        expect(
          OfflineTaskStatus.fromStatusCode(code),
          OfflineTaskStatus.unknown,
          reason: 'unknown code $code must not throw',
        );
      }

      // Only Running is active/cancellable; everything else is terminal and
      // offered for record deletion.
      expect(OfflineTaskStatus.running.isActive, isTrue);
      expect(OfflineTaskStatus.running.canCancel, isTrue);
      expect(OfflineTaskStatus.running.canDelete, isFalse);
      for (final OfflineTaskStatus status in <OfflineTaskStatus>[
        OfflineTaskStatus.completed,
        OfflineTaskStatus.failed,
        OfflineTaskStatus.cancelled,
        OfflineTaskStatus.unknown,
      ]) {
        expect(status.isActive, isFalse);
        expect(status.isTerminal, isTrue);
        expect(status.canCancel, isFalse);
        expect(status.canDelete, isTrue);
      }
    });
  });

  group('CloudDlTask model / mapCloudDlTask', () {
    test(
      'maps every DTO field and keeps safe counters, timestamps and owner uid',
      () {
        final CloudDlTask mapped = mapCloudDlTask(
          _dto(
            taskId: 90001,
            status: 1,
            statusText: '  下载进行中  ',
            fileSize: BigInt.from(4294967296),
            finishedSize: BigInt.from(1073741824),
            createTime: BigInt.from(1765800000),
            startTime: BigInt.from(1765800010),
            finishTime: BigInt.from(1765800090),
            savePath: '/离线下载/影视',
            sourceUrl: 'https://example.com/movie.mkv',
            taskName: '  4K 纪录片  ',
            odType: 2,
            result: 5,
            ownerUid: BigInt.parse('9007199254740993'),
          ),
        );
        expect(mapped.taskId, 90001);
        expect(mapped.status, OfflineTaskStatus.running);
        expect(mapped.statusText, '下载进行中');
        expect(mapped.fileSize, 4294967296);
        expect(mapped.finishedSize, 1073741824);
        expect(mapped.createTimeSeconds, 1765800000);
        expect(mapped.startTimeSeconds, 1765800010);
        expect(mapped.finishTimeSeconds, 1765800090);
        expect(mapped.savePath, '/离线下载/影视');
        expect(mapped.sourceUrl, 'https://example.com/movie.mkv');
        expect(mapped.taskName, '  4K 纪录片  ');
        expect(mapped.displayName, '4K 纪录片');
        expect(mapped.odType, 2);
        expect(mapped.result, 5);
        expect(mapped.ownerUid, '9007199254740993');
        expect(mapped.progress, 0.25);
        expect(mapped.canCancel, isTrue);
        expect(mapped.canDelete, isFalse);
        expect(
          mapped.createdAt,
          DateTime.fromMillisecondsSinceEpoch(1765800000 * 1000),
        );
        expect(
          mapped.startedAt,
          DateTime.fromMillisecondsSinceEpoch(1765800010 * 1000),
        );
        expect(
          mapped.finishedAt,
          DateTime.fromMillisecondsSinceEpoch(1765800090 * 1000),
        );
      },
    );

    test(
      'clamps oversized / negative BigInt counters and rejects invalid timestamps',
      () {
        final BigInt huge = BigInt.parse('99999999999999999999999999');
        final CloudDlTask mapped = mapCloudDlTask(
          _dto(
            fileSize: huge,
            finishedSize: BigInt.from(-10),
            createTime: huge,
            startTime: BigInt.from(-1),
            finishTime: BigInt.zero,
            status: 0,
            statusText: '',
          ),
        );
        expect(mapped.fileSize, 0x7fffffffffffffff);
        expect(mapped.finishedSize, 0);
        expect(mapped.createTimeSeconds, 0x7fffffffffffffff);
        expect(mapped.startTimeSeconds, 0);
        expect(mapped.finishTimeSeconds, 0);
        expect(mapped.createdAt, isNull);
        expect(mapped.startedAt, isNull);
        expect(mapped.finishedAt, isNull);
        expect(mapped.status, OfflineTaskStatus.completed);
        expect(mapped.progress, 1, reason: 'completed with known total ⇒ 100%');
        expect(mapped.canDelete, isTrue);
      },
    );

    test(
      'progress is null without a known file size and clamps partial ratios',
      () {
        expect(_task(fileSize: 0, finishedSize: 0).progress, isNull);
        expect(_task(fileSize: -1, finishedSize: 5).progress, isNull);
        expect(_task(finishedSize: 0).progress, 0);
        expect(_task(finishedSize: 50).progress, 0.5);
        expect(_task(finishedSize: 200).progress, 1);
        expect(
          _task(status: OfflineTaskStatus.completed, finishedSize: 10).progress,
          1,
        );
        expect(
          _task(status: OfflineTaskStatus.cancelled, finishedSize: 25).progress,
          0.25,
        );
      },
    );

    test(
      'displayName falls back to source filename, magnet dn, ed2k name or save-path basename',
      () {
        expect(
          _task(
            taskName: '',
            sourceUrl: 'https://example.com/files/财报 2026.pdf?token=1',
          ).displayName,
          '财报 2026.pdf',
        );
        expect(
          _task(
            taskName: '  ',
            sourceUrl:
                'magnet:?xt=urn:btih:0123456789abcdef&dn=%E7%BA%AA%E5%BD%95%E7%89%87',
          ).displayName,
          '纪录片',
        );
        expect(
          _task(
            taskName: '',
            sourceUrl: 'ed2k://|file|ubuntu.iso|4294967296|ABCD|/',
          ).displayName,
          'ubuntu.iso',
        );
        expect(
          _task(taskName: '', sourceUrl: '', savePath: '/离线下载/资料').displayName,
          '资料',
        );
        final CloudDlTask unnamed = _task(
          taskName: '',
          sourceUrl: '',
          savePath: '/',
        );
        // Pure model gives empty when nothing can be inferred; the page applies
        // the localized "离线任务 #id" fallback.
        expect(unnamed.displayName, '');
        expect(_task(savePath: '  ').displaySavePath, '/');
      },
    );
  });

  group('FfiOfflineRepository', () {
    test(
      'list and refresh dispatch to the right generated functions and map DTOs',
      () async {
        final List<String> calls = <String>[];
        final FfiOfflineRepository repo = FfiOfflineRepository(
          api: FfiOfflineApi(
            listCloudDlTasks: () async {
              calls.add('list');
              return <rust.CloudDlTaskDto>[
                _dto(taskId: 1, status: 1, taskName: '进行中.bin'),
                _dto(taskId: 2, status: 0, taskName: '已完成.bin'),
                _dto(taskId: 3, status: 5, taskName: '失败.bin'),
                _dto(taskId: 4, status: 7, taskName: '已取消.bin'),
                _dto(taskId: 5, status: 42, taskName: '未知.bin', statusText: ''),
              ];
            },
            refreshCloudDlTasks: () async {
              calls.add('refresh');
              return <rust.CloudDlTaskDto>[
                _dto(taskId: 7, status: 0, taskName: '刷新后.bin'),
              ];
            },
          ),
        );

        final List<CloudDlTask> listed = await repo.list();
        expect(calls, <String>['list']);
        expect(listed.map((CloudDlTask t) => t.taskId), <int>[1, 2, 3, 4, 5]);
        expect(listed.map((CloudDlTask t) => t.status), <OfflineTaskStatus>[
          OfflineTaskStatus.running,
          OfflineTaskStatus.completed,
          OfflineTaskStatus.failed,
          OfflineTaskStatus.cancelled,
          OfflineTaskStatus.unknown,
        ]);
        expect(listed.last.statusText, '');
        expect(listed.last.canCancel, isFalse);
        expect(listed.last.canDelete, isTrue);

        final List<CloudDlTask> refreshed = await repo.list(refresh: true);
        expect(calls, <String>['list', 'refresh']);
        expect(refreshed.single.taskId, 7);
        expect(refreshed.single.taskName, '刷新后.bin');
      },
    );

    test(
      'add forwards source/savePath with auto-download disabled and returns the task id',
      () async {
        final List<String> calls = <String>[];
        final FfiOfflineRepository repo = FfiOfflineRepository(
          api: FfiOfflineApi(
            addCloudDlTask:
                ({
                  required String sourceUrl,
                  required String savePath,
                  required bool autoDownload,
                  String? localDownloadPath,
                  required bool askDownloadPath,
                  BigInt? uid,
                }) async {
                  calls.add(
                    '$sourceUrl|$savePath|auto=$autoDownload|local=$localDownloadPath|'
                    'ask=$askDownloadPath|uid=$uid',
                  );
                  return const rust.CloudDlAddResultDto(taskId: 91024);
                },
          ),
        );
        final int id = await repo.add(
          sourceUrl: 'magnet:?xt=urn:btih:abc&dn=Test',
          savePath: '/离线下载',
        );
        expect(id, 91024);
        expect(calls, <String>[
          'magnet:?xt=urn:btih:abc&dn=Test|/离线下载|auto=false|local=null|ask=false|uid=null',
        ]);
      },
    );

    test(
      'cancel / delete / clear forward ids and map operation results / cleared count',
      () async {
        final List<String> calls = <String>[];
        final FfiOfflineRepository repo = FfiOfflineRepository(
          api: FfiOfflineApi(
            cancelCloudDlTask: ({required int taskId}) async {
              calls.add('cancel:$taskId');
              return const rust.CloudDlOperationDto(success: true);
            },
            deleteCloudDlTask: ({required int taskId}) async {
              calls.add('delete:$taskId');
              return rust.CloudDlOperationDto(
                success: taskId != 66,
                message: taskId == 66 ? '  任务仍在进行  ' : '   ',
              );
            },
            clearCloudDlTasks: () async {
              calls.add('clear');
              return 4;
            },
          ),
        );
        final OfflineOperationResult cancelled = await repo.cancel(
          1234567890123,
        );
        expect(cancelled.success, isTrue);
        expect(cancelled.message, isNull);

        final OfflineOperationResult deleted = await repo.delete(66);
        expect(deleted.success, isFalse);
        expect(deleted.message, '任务仍在进行');
        final OfflineOperationResult deletedOk = await repo.delete(67);
        expect(deletedOk.success, isTrue);
        expect(deletedOk.message, isNull);
        expect(await repo.clear(), 4);
        expect(calls, <String>[
          'cancel:1234567890123',
          'delete:66',
          'delete:67',
          'clear',
        ]);
      },
    );

    test(
      'every bridge error maps to CoreException through guardFfi; non-bridge errors pass through',
      () async {
        const rust.BridgeError bridge = rust.BridgeError(
          code: 'not_authenticated',
          message: '未登录或客户端未初始化',
          retryable: false,
        );
        final FfiOfflineRepository failing = FfiOfflineRepository(
          api: _throwingApi(bridge),
        );
        final List<Future<Object?> Function()> calls =
            <Future<Object?> Function()>[
              () => failing.list(),
              () => failing.list(refresh: true),
              () => failing.add(
                sourceUrl: 'https://example.com/a',
                savePath: '/',
              ),
              () => failing.cancel(1),
              () => failing.delete(1),
              () => failing.clear(),
            ];
        for (final Future<Object?> Function() call in calls) {
          await expectLater(
            call(),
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
                    '未登录或客户端未初始化',
                  )
                  .having(
                    (CoreException e) => e.retryable,
                    'retryable',
                    isFalse,
                  ),
            ),
          );
        }

        final FfiOfflineRepository plain = FfiOfflineRepository(
          api: _throwingApi(StateError('plain failure')),
        );
        await expectLater(plain.list(), throwsA(isA<StateError>()));
      },
    );

    test(
      'invalid_argument / not_found / internal messages survive mapping',
      () async {
        for (final ({String code, String message}) error
            in <({String code, String message})>[
              (code: 'invalid_argument', message: '离线下载只能在当前账号下创建'),
              (code: 'not_found', message: '任务不存在: 42'),
              (code: 'internal', message: '取消离线下载任务失败: 上游超时'),
            ]) {
          final FfiOfflineRepository repo = FfiOfflineRepository(
            api: _throwingApi(
              rust.BridgeError(
                code: error.code,
                message: error.message,
                retryable: error.code == 'internal',
              ),
            ),
          );
          await expectLater(
            repo.list(),
            throwsA(
              isA<CoreException>()
                  .having((CoreException e) => e.code, 'code', error.code)
                  .having(
                    (CoreException e) => e.message,
                    'message',
                    error.message,
                  )
                  .having(
                    (CoreException e) => e.retryable,
                    'retryable',
                    error.code == 'internal',
                  ),
            ),
          );
        }
      },
    );
  });

  group('FakeOfflineRepository', () {
    test(
      'default demo tasks cover running / completed / failed / cancelled with deterministic ids',
      () {
        final FakeOfflineRepository repo = FakeOfflineRepository();
        expect(repo.tasks, hasLength(4));
        expect(
          repo.tasks.map((CloudDlTask t) => t.status).toSet(),
          <OfflineTaskStatus>{
            OfflineTaskStatus.running,
            OfflineTaskStatus.completed,
            OfflineTaskStatus.failed,
            OfflineTaskStatus.cancelled,
          },
        );
        expect(repo.tasks.map((CloudDlTask t) => t.taskId), <int>[
          90001,
          90002,
          90003,
          90004,
        ]);
        expect(
          FakeOfflineRepository(initialTasks: const <CloudDlTask>[]).tasks,
          isEmpty,
        );
      },
    );

    test(
      'list / refresh / add / cancel / delete / clear mutate state and record calls',
      () async {
        final FakeOfflineRepository repo = FakeOfflineRepository();
        expect((await repo.list()).length, 4);
        expect(repo.listCalls, 1);
        expect(repo.refreshCalls, 0);
        expect((await repo.list(refresh: true)).length, 4);
        expect(repo.listCalls, 2);
        expect(repo.refreshCalls, 1);

        final int id = await repo.add(
          sourceUrl: '  https://example.com/new.pdf  ',
          savePath: '/离线下载',
        );
        expect(id, 91000);
        expect(repo.addCalls, 1);
        expect(repo.lastAddedTaskId, id);
        expect(repo.addedSourceUrls, <String>[
          '  https://example.com/new.pdf  ',
        ]);
        expect(repo.addedSavePaths, <String>['/离线下载']);
        final CloudDlTask added = repo.tasks.first;
        expect(added.taskId, id);
        expect(added.status, OfflineTaskStatus.running);
        expect(added.displayName, 'new.pdf');
        expect(added.savePath, '/离线下载');
        expect(added.sourceUrl, 'https://example.com/new.pdf');
        expect(added.canCancel, isTrue);
        expect(repo.tasks, hasLength(5));

        final OfflineOperationResult cancelled = await repo.cancel(90001);
        expect(cancelled.success, isTrue);
        expect(repo.cancelCalls, 1);
        expect(repo.cancelledTaskIds, <int>[90001]);
        expect(
          repo.tasks.firstWhere((CloudDlTask t) => t.taskId == 90001).status,
          OfflineTaskStatus.cancelled,
        );
        expect(
          (await repo.cancel(90001)).success,
          isFalse,
          reason: 'cancelled task can no longer be cancelled',
        );
        expect((await repo.cancel(12345)).success, isFalse);

        final OfflineOperationResult deleted = await repo.delete(90002);
        expect(deleted.success, isTrue);
        expect(repo.deleteCalls, 1);
        expect(repo.deletedTaskIds, <int>[90002]);
        expect(repo.tasks.any((CloudDlTask t) => t.taskId == 90002), isFalse);
        expect((await repo.delete(90002)).success, isFalse);

        final int cleared = await repo.clear();
        expect(cleared, 4);
        expect(repo.clearCalls, 1);
        expect(repo.tasks, isEmpty);
        expect(await repo.list(), isEmpty);
      },
    );

    test(
      'add errors: pre-create error keeps list, half-success error inserts task then throws',
      () async {
        final FakeOfflineRepository repo = FakeOfflineRepository();
        const CoreException invalid = CoreException(
          code: 'invalid_argument',
          message: '源链接格式无效',
          retryable: false,
        );
        repo.addError = invalid;
        await expectLater(
          repo.add(sourceUrl: 'bad', savePath: '/'),
          throwsA(same(invalid)),
        );
        expect(repo.tasks, hasLength(4));
        expect(repo.addedSourceUrls, <String>['bad']);

        repo.addError = null;
        const CoreException half = CoreException(
          code: 'internal',
          message: '离线下载任务创建成功 (task_id=91000)，但自动下载监控初始化失败，请稍后重试自动下载注册',
          retryable: false,
        );
        repo.addAfterCreateError = half;
        await expectLater(
          repo.add(sourceUrl: 'https://example.com/half.zip', savePath: '/'),
          throwsA(same(half)),
        );
        expect(repo.tasks, hasLength(5));
        expect(repo.tasks.first.taskId, 91000);
        expect(repo.tasks.first.displayName, 'half.zip');
      },
    );

    test(
      'refreshError / listError / operation errors and result overrides are scriptable',
      () async {
        final FakeOfflineRepository repo = FakeOfflineRepository();
        const CoreException refreshFailure = CoreException(
          code: 'internal',
          message: '手动刷新离线下载任务列表失败: 网络不可用',
          retryable: true,
        );
        repo.listError = const CoreException(
          code: 'internal',
          message: '离线下载任务列表读取失败',
        );
        await expectLater(repo.list(), throwsA(isA<CoreException>()));
        await expectLater(
          repo.list(refresh: true),
          throwsA(isA<CoreException>()),
        );
        repo.listError = null;
        await repo.list();
        repo.refreshError = refreshFailure;
        await expectLater(
          repo.list(refresh: true),
          throwsA(same(refreshFailure)),
        );

        final CloudDlTask running = repo.tasks.first;
        repo.cancelResultOverride = const OfflineOperationResult(
          success: false,
          message: '取消失败：任务已完成',
        );
        final OfflineOperationResult cancel = await repo.cancel(running.taskId);
        expect(cancel.success, isFalse);
        expect(cancel.message, '取消失败：任务已完成');
        expect(
          repo.tasks
              .firstWhere((CloudDlTask t) => t.taskId == running.taskId)
              .status,
          OfflineTaskStatus.running,
        );
        // The one-shot override is consumed; the next cancel succeeds normally.
        expect((await repo.cancel(running.taskId)).success, isTrue);

        repo.deleteResultOverride = const OfflineOperationResult(
          success: false,
          message: '删除失败：任务被占用',
        );
        expect((await repo.delete(90002)).success, isFalse);
        expect(repo.tasks.any((CloudDlTask t) => t.taskId == 90002), isTrue);
        expect((await repo.delete(90002)).success, isTrue);

        repo.cancelError = const CoreException(
          code: 'internal',
          message: '取消离线下载任务失败: 上游超时',
        );
        await expectLater(repo.cancel(90004), throwsA(isA<CoreException>()));
        repo.deleteError = const CoreException(
          code: 'internal',
          message: '删除离线下载任务失败: 上游超时',
        );
        await expectLater(repo.delete(90004), throwsA(isA<CoreException>()));
        repo.clearError = const CoreException(
          code: 'internal',
          message: '清空离线下载任务记录失败: 上游超时',
        );
        await expectLater(repo.clear(), throwsA(isA<CoreException>()));
        expect(repo.tasks, isNotEmpty);
      },
    );
  });
}
