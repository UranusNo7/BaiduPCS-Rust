import 'package:baidupcs_app/data/ffi/ffi_files_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/repositories.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/ffi_fixtures.dart';

class _OpsFixture {
  _OpsFixture({this.onCopy, this.onMove}) {
    repo = FfiFilesRepository(
      api: FfiFilesApi(
        listFiles: ({required String dir, int? page, int? pageSize, String? order, bool? desc, BigInt? uid}) async {
          return switch (dir) {
            '/' => ffiFileList(
              items: <rust.FileItemDto>[
                ffiFileItem(fsId: 200, path: '/工作文档', isDir: true),
                ffiFileItem(fsId: 201, path: '/我的资源', isDir: true),
                ffiFileItem(fsId: 1001, path: '/项目计划书.pdf', size: 100),
                ffiFileItem(fsId: 1005, path: '/另一个.pdf', size: 100),
              ],
            ),
            '/工作文档' => ffiFileList(
              dir: '/工作文档',
              items: <rust.FileItemDto>[
                ffiFileItem(fsId: 1002, path: '/工作文档/报告.pdf', size: 100),
                ffiFileItem(fsId: 300, path: '/工作文档/子目录', isDir: true),
                ffiFileItem(fsId: 1006, path: '/工作文档/待处理.pdf', size: 100),
              ],
            ),
            '/工作文档/子目录' => ffiFileList(
              dir: '/工作文档/子目录',
              items: <rust.FileItemDto>[
                ffiFileItem(fsId: 1004, path: '/工作文档/子目录/深层.png', size: 100),
              ],
            ),
            '/我的资源' => ffiFileList(
              dir: '/我的资源',
              items: <rust.FileItemDto>[
                ffiFileItem(fsId: 1007, path: '/我的资源/已有.pdf', size: 100),
              ],
            ),
            _ => ffiFileList(dir: dir),
          };
        },
        copyFiles: ({required List<rust.FileOperationItemInput> items, String? ondup}) {
          copyCalls++;
          copyItems.add(List<rust.FileOperationItemInput>.of(items));
          copyOndups.add(ondup);
          return onCopy?.call(items, ondup) ??
              Future<rust.FileOperationResultDto>.value(
                ffiOperationResult(
                  total: items.length,
                  items: <rust.FileOperationItemRefDto>[
                    for (final rust.FileOperationItemInput item in items)
                      ffiOpRef(item.path, '/我的资源/${item.newname}'),
                  ],
                ),
              );
        },
        moveFiles: ({required List<rust.FileOperationItemInput> items, String? ondup}) {
          moveCalls++;
          moveItems.add(List<rust.FileOperationItemInput>.of(items));
          moveOndups.add(ondup);
          return onMove?.call(items, ondup) ??
              Future<rust.FileOperationResultDto>.value(
                ffiOperationResult(
                  total: items.length,
                  items: <rust.FileOperationItemRefDto>[
                    for (final rust.FileOperationItemInput item in items)
                      ffiOpRef(item.path, '/我的资源/${item.newname}'),
                  ],
                ),
              );
        },
      ),
    );
  }

  late final FfiFilesRepository repo;
  final Future<rust.FileOperationResultDto> Function(
    List<rust.FileOperationItemInput>,
    String?,
  )? onCopy;
  final Future<rust.FileOperationResultDto> Function(
    List<rust.FileOperationItemInput>,
    String?,
  )? onMove;

  int copyCalls = 0;
  int moveCalls = 0;
  final List<List<rust.FileOperationItemInput>> copyItems =
      <List<rust.FileOperationItemInput>>[];
  final List<List<rust.FileOperationItemInput>> moveItems =
      <List<rust.FileOperationItemInput>>[];
  final List<String?> copyOndups = <String?>[];
  final List<String?> moveOndups = <String?>[];

  Future<void> seed() async {
    await repo.listDirectory(FilesRepository.rootFolderId);
    await repo.listDirectory('200');
    await repo.listDirectory('201');
    await repo.listDirectory('300');
  }
}

void main() {
  group('FfiFilesRepository copy/move mapping', () {
    test('empty ids returns empty local result with zero FFI', () async {
      final _OpsFixture f = _OpsFixture();
      await f.seed();
      for (final CloudFileConflictPolicy policy in CloudFileConflictPolicy.values) {
        final CloudFileOperationResult result = await f.repo.copyFiles(
          const <String>[],
          destPath: '//我的资源/',
          policy: policy,
        );
        expect(result.total, 0);
        expect(result.succeeded, 0);
        expect(result.failedItems, isEmpty);
        expect(result.items, isEmpty);
        expect(result.policy, policy);
        expect(result.stillRunning, isFalse);
      }
      final CloudFileOperationResult moved = await f.repo.moveFiles(
        const <String>[],
        destPath: '/我的资源',
        policy: CloudFileConflictPolicy.skipExisting,
      );
      expect(moved.total, 0);
      expect(moved.succeeded, 0);
      expect(f.copyCalls, 0);
      expect(f.moveCalls, 0);
    });

    test('unknown/stale id throws exact not_found before any FFI call', () async {
      final _OpsFixture f = _OpsFixture();
      await f.seed();
      for (final Future<CloudFileOperationResult> Function() call
          in <Future<CloudFileOperationResult> Function()>[
            () => f.repo.copyFiles(
              <String>['1002', '999999'],
              destPath: '/我的资源',
              policy: CloudFileConflictPolicy.keepBoth,
            ),
            () => f.repo.moveFiles(
              <String>['999999', '1002'],
              destPath: '/我的资源',
              policy: CloudFileConflictPolicy.overwrite,
            ),
          ]) {
        try {
          await call();
          fail('expected not_found');
        } on CoreException catch (error) {
          expect(error.code, 'not_found');
          expect(error.message, '文件不存在或列表已过期，请刷新后重试');
          expect(error.retryable, isFalse);
        }
      }
      expect(f.copyCalls, 0);
      expect(f.moveCalls, 0);
    });

    test('dedupes ids preserving order; normalizes dest; basename becomes newname', () async {
      final _OpsFixture f = _OpsFixture();
      await f.seed();
      await f.repo.copyFiles(
        <String>['1002', ' 1002 ', '300', '1002', '300'],
        destPath: '//我的资源///',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      expect(f.copyCalls, 1);
      expect(f.copyItems.single, hasLength(2));
      expect(f.copyItems.single[0].path, '/工作文档/报告.pdf');
      expect(f.copyItems.single[0].newname, '报告.pdf');
      expect(f.copyItems.single[0].dest, '/我的资源');
      expect(f.copyItems.single[1].path, '/工作文档/子目录');
      expect(f.copyItems.single[1].newname, '子目录');
      expect(f.copyItems.single[1].dest, '/我的资源');
      expect(f.copyOndups.single, 'newcopy');
    });

    test('policy maps ondup newcopy/fail/overwrite for copy and move', () async {
      final _OpsFixture f = _OpsFixture();
      await f.seed();
      for (final CloudFileConflictPolicy policy in CloudFileConflictPolicy.values) {
        await f.repo.copyFiles(
          <String>['1002'],
          destPath: '/我的资源',
          policy: policy,
        );
        await f.repo.moveFiles(
          <String>['1002'],
          destPath: '/我的资源',
          policy: policy,
        );
      }
      expect(f.copyOndups, <String>['newcopy', 'fail', 'overwrite']);
      expect(f.moveOndups, <String>['newcopy', 'fail', 'overwrite']);
      expect(CloudFileConflictPolicy.keepBoth.ondup, 'newcopy');
      expect(CloudFileConflictPolicy.skipExisting.ondup, 'fail');
      expect(CloudFileConflictPolicy.overwrite.ondup, 'overwrite');
    });

    test('success maps total/succeeded/items/policy and preserves raw optional fields', () async {
      final _OpsFixture f = _OpsFixture(
        onCopy: (List<rust.FileOperationItemInput> items, String? ondup) async =>
            ffiOperationResult(
              kind: 'success',
              total: 2,
              errno: 0,
              taskErrno: 7,
              message: '复制完成',
              items: <rust.FileOperationItemRefDto>[
                ffiOpRef('/工作文档/报告.pdf', '/我的资源/报告.pdf'),
                ffiOpRef('/工作文档/子目录', '/我的资源/子目录'),
              ],
            ),
      );
      await f.seed();
      final CloudFileOperationResult result = await f.repo.copyFiles(
        <String>['1002', '300'],
        destPath: '/我的资源',
        policy: CloudFileConflictPolicy.skipExisting,
      );
      expect(result.total, 2);
      expect(result.succeeded, 2);
      expect(result.failedItems, isEmpty);
      expect(result.items.map((CloudFileOperationItem i) => '${i.from}>${i.to}'), <String>[
        '/工作文档/报告.pdf>/我的资源/报告.pdf',
        '/工作文档/子目录>/我的资源/子目录',
      ]);
      expect(result.message, '复制完成');
      expect(result.errno, 0);
      expect(result.taskErrno, 7);
      expect(result.stillRunning, isFalse);
      expect(result.policy, CloudFileConflictPolicy.skipExisting);
      expect(result.isConflict, isFalse);
      expect(result.hasFailures, isFalse);

      // total=0 in a success DTO falls back to the input item count.
      final _OpsFixture zeroTotal = _OpsFixture(
        onCopy: (List<rust.FileOperationItemInput> items, String? ondup) async =>
            ffiOperationResult(kind: 'success', total: 0),
      );
      await zeroTotal.seed();
      final CloudFileOperationResult fallback = await zeroTotal.repo.copyFiles(
        <String>['1002', '300'],
        destPath: '/我的资源',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      expect(fallback.total, 2);
      expect(fallback.succeeded, 2);
    });

    test('failed kind with failedItems is partial: succeeded=total-failed clamped, raw message/errno/stillRunning kept; conflict helper', () async {
      final _OpsFixture f = _OpsFixture(
        onMove: (List<rust.FileOperationItemInput> items, String? ondup) async =>
            ffiOperationResult(
              kind: 'failed',
              total: 3,
              message: '部分项目未完成',
              errno: 115,
              taskErrno: -8,
              stillRunning: true,
              failedItems: <rust.FileOperationFailedItemDto>[
                ffiOpFailed(
                  from: '/工作文档/报告.pdf',
                  to: '/我的资源/报告.pdf',
                  errorCode: -8,
                ),
                ffiOpFailed(
                  from: '/工作文档/子目录',
                  to: '/我的资源/子目录',
                  errorCode: -6,
                  isDir: true,
                ),
              ],
              items: <rust.FileOperationItemRefDto>[
                ffiOpRef('/工作文档/待处理.pdf', '/我的资源/待处理.pdf'),
              ],
            ),
      );
      await f.seed();
      final CloudFileOperationResult result = await f.repo.moveFiles(
        <String>['1002', '300', '1006'],
        destPath: '/我的资源',
        policy: CloudFileConflictPolicy.skipExisting,
      );
      expect(result.total, 3);
      expect(result.succeeded, 1);
      expect(result.failedItems, hasLength(2));
      expect(result.failedItems[0].from, '/工作文档/报告.pdf');
      expect(result.failedItems[0].to, '/我的资源/报告.pdf');
      expect(result.failedItems[0].errorCode, -8);
      expect(result.failedItems[0].isDir, isFalse);
      expect(result.failedItems[0].isConflict, isTrue);
      expect(result.failedItems[1].errorCode, -6);
      expect(result.failedItems[1].isDir, isTrue);
      expect(result.failedItems[1].isConflict, isFalse);
      expect(result.isConflict, isFalse);
      expect(result.hasConflict, isTrue);
      expect(result.message, '部分项目未完成');
      expect(result.errno, 115);
      expect(result.taskErrno, -8);
      expect(result.stillRunning, isTrue);
      expect(result.policy, CloudFileConflictPolicy.skipExisting);

      // Clamp lower bound when failures exceed total.
      final _OpsFixture over = _OpsFixture(
        onCopy: (List<rust.FileOperationItemInput> items, String? ondup) async =>
            ffiOperationResult(
              kind: 'failed',
              total: 1,
              failedItems: <rust.FileOperationFailedItemDto>[
                ffiOpFailed(from: '/项目计划书.pdf', errorCode: -8),
                ffiOpFailed(from: '/另一个.pdf', errorCode: -8),
              ],
            ),
      );
      await over.seed();
      final CloudFileOperationResult clamped = await over.repo.copyFiles(
        <String>['1001', '1005'],
        destPath: '/我的资源',
        policy: CloudFileConflictPolicy.skipExisting,
      );
      expect(clamped.succeeded, 0);
      expect(clamped.isConflict, isTrue);
    });

    test('kind failed without failedItems or abnormal kind throws CoreException with raw/fallback message', () async {
      Future<rust.FileOperationResultDto> Function(
        List<rust.FileOperationItemInput>,
        String?,
      )
      responder(rust.FileOperationResultDto dto) =>
          (List<rust.FileOperationItemInput> items, String? ondup) async => dto;

      for (final ({String kind, String? rawMessage, String expected}) testCase
          in <({String kind, String? rawMessage, String expected})>[
            (kind: 'failed', rawMessage: '接口返回失败：errno=115', expected: '接口返回失败：errno=115'),
            (kind: 'failed', rawMessage: '   ', expected: '复制失败'),
            (kind: 'unexpected', rawMessage: '奇怪状态', expected: '奇怪状态'),
            (kind: '', rawMessage: null, expected: '复制失败'),
          ]) {
        final _OpsFixture f = _OpsFixture(
          onCopy: responder(
            ffiOperationResult(
              kind: testCase.kind,
              message: testCase.rawMessage,
              failedItems: testCase.kind == 'unexpected'
                  ? <rust.FileOperationFailedItemDto>[ffiOpFailed()]
                  : const <rust.FileOperationFailedItemDto>[],
            ),
          ),
        );
        await f.seed();
        try {
          await f.repo.copyFiles(
            <String>['1002'],
            destPath: '/我的资源',
            policy: CloudFileConflictPolicy.keepBoth,
          );
          fail('expected error for ${testCase.kind}');
        } on CoreException catch (error) {
          expect(error.message, testCase.expected);
          expect(error.code, 'copy_failed');
          expect(error.retryable, isFalse);
        }
      }

      final _OpsFixture moveFail = _OpsFixture(
        onMove: responder(ffiOperationResult(kind: 'failed')),
      );
      await moveFail.seed();
      try {
        await moveFail.repo.moveFiles(
          <String>['1002'],
          destPath: '/我的资源',
          policy: CloudFileConflictPolicy.overwrite,
        );
        fail('expected move failure');
      } on CoreException catch (error) {
        expect(error.code, 'move_failed');
        expect(error.message, '移动失败');
      }
    });

    test('BridgeError from copy/move maps through guardFfi preserving code/message/retryable/details', () async {
      for (final bool isCopy in <bool>[true, false]) {
        final _OpsFixture f = _OpsFixture(
          onCopy: isCopy
              ? (List<rust.FileOperationItemInput> items, String? ondup) async => throw const rust.BridgeError(
                  code: 'forbidden',
                  message: '没有复制权限',
                  retryable: false,
                  details: 'status_code=403',
                )
              : null,
          onMove: !isCopy
              ? (List<rust.FileOperationItemInput> items, String? ondup) async => throw const rust.BridgeError(
                  code: 'invalid_argument',
                  message: '不能移动到原文件夹',
                  retryable: false,
                  details: 'status_code=400',
                )
              : null,
        );
        await f.seed();
        try {
          if (isCopy) {
            await f.repo.copyFiles(
              <String>['1002'],
              destPath: '/我的资源',
              policy: CloudFileConflictPolicy.keepBoth,
            );
          } else {
            await f.repo.moveFiles(
              <String>['1002'],
              destPath: '/我的资源',
              policy: CloudFileConflictPolicy.keepBoth,
            );
          }
          fail('expected CoreException');
        } on CoreException catch (error) {
          expect(error.code, isCopy ? 'forbidden' : 'invalid_argument');
          expect(error.message, isCopy ? '没有复制权限' : '不能移动到原文件夹');
          expect(error.retryable, isFalse);
          expect(error.details, isCopy ? 'status_code=403' : 'status_code=400');
        }
      }
    });
  });

  group('FfiFilesRepository cache after copy/move', () {
    test('copy never changes source cache (nor invents copied destination ids)', () async {
      final _OpsFixture f = _OpsFixture();
      await f.seed();
      final CloudFileOperationResult result = await f.repo.copyFiles(
        <String>['1001'],
        destPath: '/我的资源',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      expect(result.succeeded, 1);
      expect(f.copyItems.single.single.path, '/项目计划书.pdf');
      await f.repo.copyFiles(
        <String>['1001'],
        destPath: '/我的资源',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      expect(f.copyItems.last.single.path, '/项目计划书.pdf');
      // Copied destination did not get a synthetic cache id; using that path
      // as a folder/id fails locally without an FFI call.
      final int before = f.copyCalls;
      try {
        await f.repo.copyFiles(
          <String>['/我的资源/项目计划书.pdf'],
          destPath: '/工作文档',
          policy: CloudFileConflictPolicy.keepBoth,
        );
        fail('expected not_found');
      } on CoreException catch (error) {
        expect(error.code, 'not_found');
      }
      expect(f.copyCalls, before);
    });

    test('move updates cached file path from result.items; stale old id resolves to new path', () async {
      final _OpsFixture f = _OpsFixture(
        onMove: (List<rust.FileOperationItemInput> items, String? ondup) async =>
            ffiOperationResult(
              total: 1,
              items: <rust.FileOperationItemRefDto>[
                ffiOpRef('/工作文档/报告.pdf', '/我的资源/报告.pdf'),
              ],
            ),
      );
      await f.seed();
      await f.repo.moveFiles(
        <String>['1002'],
        destPath: '/我的资源',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      expect(f.moveItems.single.single.path, '/工作文档/报告.pdf');
      // The same fs_id 1002 now resolves to the new location for the next op.
      await f.repo.copyFiles(
        <String>['1002'],
        destPath: '/我的资源',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      expect(f.copyItems.single.single.path, '/我的资源/报告.pdf');
    });

    test('move of a folder updates cached descendants using from→to subtree prefix', () async {
      final _OpsFixture f = _OpsFixture(
        onMove: (List<rust.FileOperationItemInput> items, String? ondup) async =>
            ffiOperationResult(
              total: 1,
              items: <rust.FileOperationItemRefDto>[
                ffiOpRef('/工作文档/子目录', '/我的资源/子目录'),
              ],
            ),
      );
      await f.seed();
      await f.repo.moveFiles(
        <String>['300'],
        destPath: '/我的资源',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      // Descendant id 1004 remains valid but now points under the new subtree.
      await f.repo.copyFiles(
        <String>['1004'],
        destPath: '/我的资源/子目录',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      expect(f.copyItems.single.single.path, '/我的资源/子目录/深层.png');
      expect(f.copyItems.single.single.newname, '深层.png');
    });

    test('move partial without items evicts only non-failed sources; failed source remains retryable', () async {
      final _OpsFixture f = _OpsFixture(
        onMove: (List<rust.FileOperationItemInput> items, String? ondup) async =>
            ffiOperationResult(
              kind: 'failed',
              total: 2,
              items: const <rust.FileOperationItemRefDto>[],
              message: '部分失败',
              failedItems: <rust.FileOperationFailedItemDto>[
                ffiOpFailed(
                  from: '/项目计划书.pdf',
                  to: '/我的资源/项目计划书.pdf',
                  errorCode: -8,
                ),
              ],
            ),
      );
      await f.seed();
      final CloudFileOperationResult result = await f.repo.moveFiles(
        <String>['1001', '1005'],
        destPath: '/我的资源',
        policy: CloudFileConflictPolicy.skipExisting,
      );
      expect(result.succeeded, 1);
      expect(result.failedItems.single.isConflict, isTrue);
      // Failed 1001 still cached at its old path.
      await f.repo.copyFiles(
        <String>['1001'],
        destPath: '/工作文档',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      expect(f.copyItems.single.single.path, '/项目计划书.pdf');
      // Successful 1005 with no items was evicted -> local not_found, no FFI.
      final int copyCallsBefore = f.copyCalls;
      final int moveCallsBefore = f.moveCalls;
      try {
        await f.repo.moveFiles(
          <String>['1005'],
          destPath: '/我的资源',
          policy: CloudFileConflictPolicy.keepBoth,
        );
        fail('expected evicted id to be unknown');
      } on CoreException catch (error) {
        expect(error.code, 'not_found');
      }
      expect(f.copyCalls, copyCallsBefore);
      expect(f.moveCalls, moveCallsBefore);
    });

    test('move with some items updates those subtrees but keeps failed source id; later operation uses updated path for moved id', () async {
      final _OpsFixture f = _OpsFixture(
        onMove: (List<rust.FileOperationItemInput> items, String? ondup) async =>
            ffiOperationResult(
              kind: 'failed',
              total: 2,
              items: <rust.FileOperationItemRefDto>[
                ffiOpRef('/工作文档/报告.pdf', '/我的资源/报告.pdf'),
              ],
              failedItems: <rust.FileOperationFailedItemDto>[
                ffiOpFailed(
                  from: '/工作文档/子目录',
                  to: '/我的资源/子目录',
                  errorCode: -8,
                  isDir: true,
                ),
              ],
              stillRunning: true,
            ),
      );
      await f.seed();
      final CloudFileOperationResult result = await f.repo.moveFiles(
        <String>['1002', '300'],
        destPath: '/我的资源',
        policy: CloudFileConflictPolicy.skipExisting,
      );
      expect(result.succeeded, 1);
      expect(result.stillRunning, isTrue);
      await f.repo.copyFiles(
        <String>['1002', '300'],
        destPath: '/我的资源',
        policy: CloudFileConflictPolicy.keepBoth,
      );
      expect(
        f.copyItems.single.map((rust.FileOperationItemInput i) => i.path),
        <String>['/我的资源/报告.pdf', '/工作文档/子目录'],
      );
    });
  });
}
