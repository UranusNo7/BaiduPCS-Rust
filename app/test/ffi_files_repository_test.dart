import 'package:baidupcs_app/data/ffi/ffi_files_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/repositories.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/ffi_fixtures.dart';

void main() {
  group('FfiFilesRepository · listDirectory', () {
    test('maps DTOs, caches ids and returns a reusable folderId', () async {
      final List<String> listDirs = <String>[];
      final Map<String, rust.FileListDto> responses =
          <String, rust.FileListDto>{
            '/': ffiFileList(
              items: <rust.FileItemDto>[
                ffiFileItem(
                  fsId: 200,
                  path: '/工作文档',
                  isDir: true,
                  serverMtime: 1765724400,
                ),
                ffiFileItem(
                  fsId: 1001,
                  path: '/报告.pdf',
                  size: 2048,
                  serverMtime: 1765724400,
                ),
                ffiFileItem(
                  fsId: 1002,
                  path: '/秘密.bin',
                  name: '秘密.bin',
                  originalName: '机密合同.pdf',
                  isEncrypted: true,
                ),
              ],
            ),
            '/工作文档': ffiFileList(
              dir: '/工作文档',
              items: <rust.FileItemDto>[
                ffiFileItem(fsId: 300, path: '/工作文档/子目录', isDir: true),
                ffiFileItem(fsId: 1003, path: '/工作文档/a.txt', size: 512),
              ],
            ),
            '/工作文档/子目录': ffiFileList(
              dir: '/工作文档/子目录',
              items: <rust.FileItemDto>[
                ffiFileItem(fsId: 1004, path: '/工作文档/子目录/b.png', size: 100),
              ],
            ),
            '/陌生目录': ffiFileList(
              dir: '/陌生目录',
              items: <rust.FileItemDto>[
                ffiFileItem(fsId: 1005, path: '/陌生目录/design.fig'),
              ],
            ),
          };

      final FfiFilesRepository repo = FfiFilesRepository(
        api: FfiFilesApi(
          listFiles:
              ({
                required String dir,
                int? page,
                int? pageSize,
                String? order,
                bool? desc,
                BigInt? uid,
              }) async {
                listDirs.add(dir);
                // listDirectory is the page-1 convenience API: explicit
                // page=1/pageSize=50 (Core's default first-page size).
                expect(page, 1);
                expect(pageSize, 50);
                expect(order, isNull);
                expect(desc, isNull);
                expect(uid, isNull);
                return responses[dir] ?? ffiFileList(dir: dir);
              },
        ),
      );

      // Root: 'root' → '/' and stays 'root' in the response.
      final DirectoryListing root = await repo.listDirectory(
        FilesRepository.rootFolderId,
      );
      expect(listDirs, <String>['/']);
      expect(root.folderId, FilesRepository.rootFolderId);
      expect(root.breadcrumbs, isEmpty);
      expect(root.entries, hasLength(3));

      final FileEntry folder = root.entries[0];
      expect(folder.id, '200');
      expect(folder.name, '工作文档');
      expect(folder.kind, FileKind.folder);
      expect(folder.isFolder, isTrue);
      expect(folder.fsId, 200);
      expect(folder.parentId, 'root');
      expect(folder.location, '/');
      expect(folder.path, '/工作文档');
      expect(
        folder.modifiedAt,
        DateTime.fromMillisecondsSinceEpoch(1765724400 * 1000),
      );

      final FileEntry pdf = root.entries[1];
      expect(pdf.id, '1001');
      expect(pdf.name, '报告.pdf');
      expect(pdf.kind, FileKind.pdf);
      expect(pdf.size, 2048);
      expect(pdf.parentId, 'root');
      expect(pdf.location, '/');
      expect(pdf.path, '/报告.pdf');
      expect(pdf.fsId, 1001);

      final FileEntry encrypted = root.entries[2];
      expect(encrypted.id, '1002');
      expect(encrypted.name, '机密合同.pdf');
      expect(encrypted.kind, FileKind.pdf);
      expect(encrypted.path, '/秘密.bin');

      // Opening a child by fs_id (the entry id) calls listFiles with its path.
      final DirectoryListing docs = await repo.listDirectory('200');
      expect(listDirs, <String>['/', '/工作文档']);
      expect(docs.folderId, '200');
      expect(
        docs.breadcrumbs.map((FolderCrumb c) => '${c.id}:${c.name}'),
        <String>['200:工作文档'],
      );
      expect(docs.entries[0].id, '300');
      expect(docs.entries[0].kind, FileKind.folder);
      expect(docs.entries[0].parentId, '200');
      expect(docs.entries[0].location, '/工作文档');
      expect(docs.entries[1].id, '1003');
      expect(docs.entries[1].kind, FileKind.document);
      expect(docs.entries[1].parentId, '200');

      // An absolute path (even messy) is accepted and its fs_id recovered from
      // the cache; breadcrumbs use cached fs_ids for ancestors and the leaf.
      final DirectoryListing nested = await repo.listDirectory('//工作文档//子目录/');
      expect(listDirs.last, '/工作文档/子目录');
      expect(nested.folderId, '300');
      expect(
        nested.breadcrumbs.map((FolderCrumb c) => '${c.id}:${c.name}'),
        <String>['200:工作文档', '300:子目录'],
      );
      expect(nested.entries.single.id, '1004');
      expect(nested.entries.single.kind, FileKind.image);
      expect(nested.entries.single.parentId, '300');
      expect(nested.entries.single.location, '/工作文档/子目录');

      // A never-seen absolute path falls back to the path itself as its id.
      final DirectoryListing unknown = await repo.listDirectory('/陌生目录/');
      expect(listDirs.last, '/陌生目录');
      expect(unknown.folderId, '/陌生目录');
      expect(
        unknown.breadcrumbs.map((FolderCrumb c) => '${c.id}:${c.name}'),
        <String>['/陌生目录:陌生目录'],
      );
      expect(unknown.entries.single.parentId, '/陌生目录');
      expect(unknown.entries.single.location, '/陌生目录');
      expect(unknown.entries.single.kind, FileKind.other);
    });
  });

  group('FfiFilesRepository · search', () {
    test(
      'trims the key, maps parent paths and caches results for actions',
      () async {
        final List<String> keys = <String>[];
        final List<String> listDirs = <String>[];
        final List<({String path, String newname, BigInt id})> renames =
            <({String path, String newname, BigInt id})>[];

        final FfiFilesRepository repo = FfiFilesRepository(
          api: FfiFilesApi(
            searchFiles:
                ({
                  required String key,
                  int? page,
                  int? num,
                  int? recursion,
                }) async {
                  keys.add(key);
                  expect(page, 1);
                  expect(num, 50);
                  expect(recursion, isNull);
                  return ffiFileSearch(
                    items: <rust.FileItemDto>[
                      ffiFileItem(fsId: 1001, path: '/工作文档/报告.pdf'),
                      ffiFileItem(fsId: 200, path: '/工作文档', isDir: true),
                      ffiFileItem(fsId: 1002, path: '/顶层.txt'),
                    ],
                  );
                },
            listFiles:
                ({
                  required String dir,
                  int? page,
                  int? pageSize,
                  String? order,
                  bool? desc,
                  BigInt? uid,
                }) async {
                  listDirs.add(dir);
                  return ffiFileList(dir: dir);
                },
            renameFile:
                ({
                  required String path,
                  required String newname,
                  required BigInt id,
                }) async {
                  renames.add((path: path, newname: newname, id: id));
                  final String parent = path.substring(
                    0,
                    path.lastIndexOf('/'),
                  );
                  return ffiOperationResult(
                    items: <rust.FileOperationItemRefDto>[
                      ffiOpRef(
                        path,
                        parent.isEmpty ? '/$newname' : '$parent/$newname',
                      ),
                    ],
                  );
                },
          ),
        );

        // Blank queries short-circuit without touching FFI.
        expect(await repo.search('   '), isEmpty);
        expect(keys, isEmpty);

        final List<FileEntry> results = await repo.search('  报告  ');
        expect(keys, <String>['报告']);
        expect(results, hasLength(3));

        expect(results[0].id, '1001');
        expect(results[0].path, '/工作文档/报告.pdf');
        expect(results[0].parentId, '/工作文档');
        expect(results[0].location, '/工作文档');
        expect(results[0].kind, FileKind.pdf);

        expect(results[1].id, '200');
        expect(results[1].isFolder, isTrue);
        expect(results[1].parentId, '/');
        expect(results[1].location, '/');
        expect(results[1].path, '/工作文档');

        expect(results[2].parentId, '/');
        expect(results[2].location, '/');
        expect(results[2].kind, FileKind.document);

        // Search results populate the directory cache too: the folder can be
        // opened by its fs_id and breadcrumbs resolve to that fs_id.
        final DirectoryListing docs = await repo.listDirectory('200');
        expect(listDirs, <String>['/工作文档']);
        expect(docs.folderId, '200');
        expect(docs.breadcrumbs.single.id, '200');

        // Rename by the cached id; the cache follows the new path for the next
        // operation.
        await repo.rename('1001', '年度报告.pdf');
        await repo.rename('1001', '最终版.pdf');
        expect(renames, hasLength(2));
        expect(renames[0].path, '/工作文档/报告.pdf');
        expect(renames[0].newname, '年度报告.pdf');
        expect(renames[0].id, BigInt.from(1001));
        expect(renames[1].path, '/工作文档/年度报告.pdf');
        expect(renames[1].newname, '最终版.pdf');
      },
    );
  });

  group('FfiFilesRepository · rename', () {
    test(
      'maps failures to CoreException and rejects unknown ids locally',
      () async {
        final List<String> calls = <String>[];
        rust.FileOperationResultDto next = ffiOperationResult(
          kind: 'failed',
          message: '同名文件已存在',
        );
        rust.BridgeError? throwError;

        final FfiFilesRepository repo = FfiFilesRepository(
          api: FfiFilesApi(
            listFiles:
                ({
                  required String dir,
                  int? page,
                  int? pageSize,
                  String? order,
                  bool? desc,
                  BigInt? uid,
                }) async => ffiFileList(
                  items: <rust.FileItemDto>[
                    ffiFileItem(fsId: 1001, path: '/a.pdf', name: 'a.pdf'),
                  ],
                ),
            renameFile:
                ({
                  required String path,
                  required String newname,
                  required BigInt id,
                }) async {
                  calls.add('$path|$newname|$id');
                  final rust.BridgeError? error = throwError;
                  if (error != null) throw error;
                  return next;
                },
          ),
        );

        await repo.listDirectory('root');

        await expectLater(
          repo.rename('1001', 'b.pdf'),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'rename_failed')
                .having((CoreException e) => e.message, 'message', '同名文件已存在'),
          ),
        );
        expect(calls.single, '/a.pdf|b.pdf|1001');

        // kind == success but failedItems non-empty = partial failure.
        next = ffiOperationResult(
          failedItems: <rust.FileOperationFailedItemDto>[
            ffiOpFailed(from: '/a.pdf', to: '/b.pdf'),
          ],
        );
        await expectLater(
          repo.rename('1001', 'b.pdf'),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'rename_failed')
                .having((CoreException e) => e.message, 'message', '重命名失败'),
          ),
        );

        // Failed result without a usable message uses the localized fallback.
        next = ffiOperationResult(kind: 'failed', message: '   ');
        await expectLater(
          repo.rename('1001', 'b.pdf'),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '重命名失败',
            ),
          ),
        );
        expect(calls, hasLength(3));

        // Unknown id never reaches FFI.
        await expectLater(
          repo.rename('999', 'x.pdf'),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'not_found',
            ),
          ),
        );
        expect(calls, hasLength(3));

        // The cache still holds the original path because no rename succeeded.
        throwError = const rust.BridgeError(
          code: 'not_authenticated',
          message: '尚未登录',
          retryable: false,
          details: 'no active client',
        );
        await expectLater(
          repo.rename('1001', 'c.pdf'),
          throwsA(
            isA<CoreException>()
                .having(
                  (CoreException e) => e.code,
                  'code',
                  'not_authenticated',
                )
                .having((CoreException e) => e.message, 'message', '尚未登录')
                .having((CoreException e) => e.retryable, 'retryable', isFalse),
          ),
        );
        expect(calls, hasLength(4));
        expect(calls.last, '/a.pdf|c.pdf|1001');
      },
    );
  });

  group('FfiFilesRepository · delete', () {
    test(
      'maps ids to paths, surfaces partial failures and evicts success cache',
      () async {
        final List<List<String>> deleteCalls = <List<String>>[];
        final List<String> renameCalls = <String>[];
        rust.DeleteFilesResultDto nextDelete = ffiDeleteResult(deletedCount: 2);

        final FfiFilesRepository repo = FfiFilesRepository(
          api: FfiFilesApi(
            listFiles:
                ({
                  required String dir,
                  int? page,
                  int? pageSize,
                  String? order,
                  bool? desc,
                  BigInt? uid,
                }) async {
                  if (dir == '/folder') {
                    return ffiFileList(
                      dir: '/folder',
                      items: <rust.FileItemDto>[
                        ffiFileItem(fsId: 3, path: '/folder/child.txt'),
                      ],
                    );
                  }
                  return ffiFileList(
                    dir: dir,
                    items: <rust.FileItemDto>[
                      ffiFileItem(fsId: 1, path: '/a.txt'),
                      ffiFileItem(fsId: 2, path: '/folder', isDir: true),
                      ffiFileItem(fsId: 10, path: '/x.txt'),
                      ffiFileItem(fsId: 11, path: '/y.txt'),
                    ],
                  );
                },
            deleteFiles: ({required List<String> paths}) async {
              deleteCalls.add(List<String>.from(paths));
              return nextDelete;
            },
            renameFile:
                ({
                  required String path,
                  required String newname,
                  required BigInt id,
                }) async {
                  renameCalls.add('$path|$newname|$id');
                  return ffiOperationResult();
                },
          ),
        );

        await repo.delete(<String>[]);
        expect(deleteCalls, isEmpty);

        await repo.listDirectory('root');
        await repo.listDirectory('2');

        // Deleting a file + folder maps to their cached paths.
        await repo.delete(<String>['1', '2']);
        expect(deleteCalls, <List<String>>[
          <String>['/a.txt', '/folder'],
        ]);

        // Successful deletes are evicted from the cache (file, folder and its
        // previously listed child).
        await expectLater(
          repo.rename('1', 'a2.txt'),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'not_found',
            ),
          ),
        );
        await expectLater(
          repo.listDirectory('2'),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'not_found',
            ),
          ),
        );
        await expectLater(
          repo.rename('3', 'child2.txt'),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'not_found',
            ),
          ),
        );
        expect(renameCalls, isEmpty);

        // Re-list to cache the remaining entries, then simulate a partial failure.
        await repo.listDirectory('root');
        nextDelete = ffiDeleteResult(
          deletedCount: 1,
          failedPaths: <String>['/y.txt'],
        );
        await expectLater(
          repo.delete(<String>['10', '11']),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'delete_failed')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  contains('部分项目删除失败'),
                )
                .having(
                  (CoreException e) => e.message,
                  'message',
                  contains('/y.txt'),
                ),
          ),
        );
        expect(deleteCalls.last, <String>['/x.txt', '/y.txt']);

        // The successfully deleted item is evicted; the failed item stays usable.
        await expectLater(
          repo.rename('10', 'x2.txt'),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'not_found',
            ),
          ),
        );
        await repo.rename('11', 'y2.txt');
        expect(renameCalls, <String>['/y.txt|y2.txt|11']);

        // All items failed → "删除失败" message with the failed path.
        nextDelete = ffiDeleteResult(
          deletedCount: 0,
          failedPaths: <String>['/y2.txt'],
        );
        await expectLater(
          repo.delete(<String>['11']),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'delete_failed')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '删除失败：/y2.txt',
                ),
          ),
        );

        // Unknown ids are rejected before FFI.
        final int callsBefore = deleteCalls.length;
        await expectLater(
          repo.delete(<String>['404']),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'not_found',
            ),
          ),
        );
        expect(deleteCalls.length, callsBefore);
      },
    );
  });

  group('FfiFilesRepository · createFolder', () {
    test(
      'joins parent paths safely, caches the new folder and maps errors',
      () async {
        final List<String> createdPaths = <String>[];
        final List<String> listDirs = <String>[];

        final FfiFilesRepository repo = FfiFilesRepository(
          api: FfiFilesApi(
            listFiles:
                ({
                  required String dir,
                  int? page,
                  int? pageSize,
                  String? order,
                  bool? desc,
                  BigInt? uid,
                }) async {
                  listDirs.add(dir);
                  if (dir == '/') {
                    return ffiFileList(
                      items: <rust.FileItemDto>[
                        ffiFileItem(fsId: 200, path: '/工作文档', isDir: true),
                      ],
                    );
                  }
                  return ffiFileList(dir: dir);
                },
            createFolder: ({required String path, BigInt? uid}) async {
              createdPaths.add(path);
              if (path == '/失败') {
                throw const rust.BridgeError(
                  code: 'conflict',
                  message: '已存在同名文件夹',
                  retryable: false,
                );
              }
              // Unique fsIds per created folder: first is 501.
              return ffiCreateFolder(
                fsId: 500 + createdPaths.length,
                path: path,
              );
            },
          ),
        );

        await repo.createFolder(FilesRepository.rootFolderId, '新建');
        await repo.createFolder('/', '另一个');
        await repo.listDirectory('root');
        await repo.createFolder('200', '2026');
        await repo.createFolder('/工作文档/', '子目录');
        expect(createdPaths, <String>[
          '/新建',
          '/另一个',
          '/工作文档/2026',
          '/工作文档/子目录',
        ]);

        // The created folder's fsId was cached: opening it by id resolves the
        // right directory and breadcrumbs carry that id.
        final DirectoryListing created = await repo.listDirectory('501');
        expect(listDirs.last, '/新建');
        expect(created.folderId, '501');
        expect(created.breadcrumbs.single.id, '501');
        expect(created.breadcrumbs.single.name, '新建');

        // BridgeError from createFolder is mapped and preserves the message.
        await expectLater(
          repo.createFolder('root', '失败'),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'conflict')
                .having((CoreException e) => e.message, 'message', '已存在同名文件夹')
                .having((CoreException e) => e.retryable, 'retryable', isFalse),
          ),
        );

        final int apiCalls = createdPaths.length;
        await expectLater(
          repo.createFolder('root', '   '),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'invalid_name',
            ),
          ),
        );
        await expectLater(
          repo.createFolder('999', '子目录'),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'not_found',
            ),
          ),
        );
        expect(createdPaths.length, apiCalls);
      },
    );
  });

  group('FfiFilesRepository · errors', () {
    test(
      'maps BridgeError from list/search and rejects unknown folder ids locally',
      () async {
        int calls = 0;
        final FfiFilesRepository repo = FfiFilesRepository(
          api: FfiFilesApi(
            listFiles:
                ({
                  required String dir,
                  int? page,
                  int? pageSize,
                  String? order,
                  bool? desc,
                  BigInt? uid,
                }) async {
                  calls++;
                  throw const rust.BridgeError(
                    code: 'not_authenticated',
                    message: '尚未登录，请先登录百度网盘账号',
                    retryable: false,
                    details: 'no active account',
                  );
                },
            searchFiles:
                ({
                  required String key,
                  int? page,
                  int? num,
                  int? recursion,
                }) async {
                  calls++;
                  throw const rust.BridgeError(
                    code: 'session_expired',
                    message: '会话已过期，请重新登录',
                    retryable: false,
                  );
                },
          ),
        );

        // A fresh data directory has no logged-in account: Core's error is
        // surfaced verbatim so the UI can show its error state.
        await expectLater(
          repo.listDirectory('root'),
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
                  '尚未登录，请先登录百度网盘账号',
                )
                .having((CoreException e) => e.retryable, 'retryable', isFalse),
          ),
        );
        await expectLater(
          repo.search('报告'),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'session_expired')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '会话已过期，请重新登录',
                ),
          ),
        );
        expect(calls, 2);

        // An fs_id that was never seen in a listing/search cannot be resolved.
        await expectLater(
          repo.listDirectory('123456'),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'not_found',
            ),
          ),
        );
        expect(calls, 2);
      },
    );
  });
}
