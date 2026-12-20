import 'package:baidupcs_app/data/fake_backend.dart';
import 'package:baidupcs_app/data/fake_repositories.dart';
import 'package:baidupcs_app/data/ffi/ffi_files_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/repositories.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/ffi_fixtures.dart';
import 'helpers/pagination_support.dart';

typedef _ListCall = ({
  String dir,
  int? page,
  int? pageSize,
  String? order,
  bool? desc,
  BigInt? uid,
});

typedef _SearchCall = ({String key, int? page, int? num, int? recursion});

void main() {
  group('FfiFilesRepository pagination', () {
    test(
      'listDirectory is page 1 with pageSize 50; listDirectoryPage maps page/total/hasMore and reuses the cached folder target',
      () async {
        final List<_ListCall> calls = <_ListCall>[];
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
                  calls.add((
                    dir: dir,
                    page: page,
                    pageSize: pageSize,
                    order: order,
                    desc: desc,
                    uid: uid,
                  ));
                  if (dir == '/') {
                    return ffiFileList(
                      dir: '/',
                      page: 1,
                      total: 1,
                      items: <rust.FileItemDto>[
                        ffiFileItem(fsId: 200, path: '/工作文档', isDir: true),
                      ],
                    );
                  }
                  if (dir == '/工作文档' && page == 2) {
                    return ffiFileList(
                      dir: '/工作文档',
                      page: 2,
                      total: 120,
                      hasMore: true,
                      items: <rust.FileItemDto>[
                        ffiFileItem(
                          fsId: 1010,
                          path: '/工作文档/页二报告.pdf',
                          size: 100,
                        ),
                        ffiFileItem(
                          fsId: 1011,
                          path: '/工作文档/页二表格.xlsx',
                          size: 200,
                        ),
                      ],
                    );
                  }
                  if (dir == '/工作文档' && page == 3) {
                    return ffiFileList(
                      dir: '/工作文档',
                      page: 3,
                      total: 120,
                      hasMore: false,
                      items: <rust.FileItemDto>[
                        ffiFileItem(
                          fsId: 1012,
                          path: '/工作文档/末页.txt',
                          size: 300,
                        ),
                      ],
                    );
                  }
                  if (dir == '/陌生目录' && page == 2) {
                    return ffiFileList(
                      dir: '/陌生目录',
                      page: 2,
                      total: 30,
                      hasMore: true,
                      items: <rust.FileItemDto>[
                        ffiFileItem(
                          fsId: 1020,
                          path: '/陌生目录/design.fig',
                          size: 400,
                        ),
                      ],
                    );
                  }
                  return ffiFileList(dir: dir, page: page ?? 1);
                },
          ),
        );
        expect(repo, isA<PagedFilesRepository>());
        expect(repo, isA<FilesRepository>());

        final DirectoryListing root = await repo.listDirectory('root');
        expect(root.entries, hasLength(1));
        expect(root.entries.single.id, '200');
        expect(root.folderId, FilesRepository.rootFolderId);
        expect(root.page, 1);
        expect(root.total, 1);
        expect(root.hasMore, isFalse);
        expect(root.nextPage, 2);
        expect(calls, hasLength(1));
        expect(calls.single.dir, '/');
        expect(calls.single.page, 1);
        expect(calls.single.pageSize, 50);
        expect(calls.single.order, isNull);
        expect(calls.single.desc, isNull);
        expect(calls.single.uid, isNull);

        // Page 2 opens by the fs_id returned in page 1; the cached fs_id→path
        // mapping resolves the same target directory used by page 1.
        final DirectoryListing page2 = await repo.listDirectoryPage(
          '200',
          page: 2,
          pageSize: 25,
        );
        expect(calls, hasLength(2));
        final _ListCall call2 = calls[1];
        expect(call2.dir, '/工作文档');
        expect(call2.page, 2);
        expect(call2.pageSize, 25);
        expect(call2.order, isNull);
        expect(page2.folderId, '200');
        expect(page2.fsId, 200);
        expect(page2.breadcrumbs.single.id, '200');
        expect(page2.breadcrumbs.single.name, '工作文档');
        expect(page2.page, 2);
        expect(page2.total, 120);
        expect(page2.hasMore, isTrue);
        expect(page2.nextPage, 3);
        expect(page2.entries.map((FileEntry e) => e.id), <String>[
          '1010',
          '1011',
        ]);
        expect(page2.entries.first.parentId, '200');
        expect(page2.entries.first.location, '/工作文档');
        expect(page2.entries.first.path, '/工作文档/页二报告.pdf');
        expect(page2.entries.first.kind, FileKind.pdf);
        expect(page2.entries[1].kind, FileKind.spreadsheet);

        // The returned folderId can be fed directly into the next page.
        final DirectoryListing page3 = await repo.listDirectoryPage(
          page2.folderId,
          page: 3,
          pageSize: 25,
        );
        expect(calls, hasLength(3));
        expect(calls[2].dir, '/工作文档');
        expect(calls[2].page, 3);
        expect(calls[2].pageSize, 25);
        expect(page3.folderId, '200');
        expect(page3.page, 3);
        expect(page3.total, 120);
        expect(page3.hasMore, isFalse);
        expect(page3.entries.single.id, '1012');

        // A previously unseen absolute path works without a cache entry.
        final DirectoryListing unknown = await repo.listDirectoryPage(
          '//陌生目录/',
          page: 2,
          pageSize: 10,
        );
        expect(calls, hasLength(4));
        expect(calls[3].dir, '/陌生目录');
        expect(calls[3].page, 2);
        expect(calls[3].pageSize, 10);
        expect(unknown.folderId, '/陌生目录');
        expect(unknown.fsId, 0);
        expect(unknown.page, 2);
        expect(unknown.total, 30);
        expect(unknown.hasMore, isTrue);
        expect(unknown.entries.single.parentId, '/陌生目录');
        expect(unknown.entries.single.location, '/陌生目录');
        expect(unknown.entries.single.id, '1020');
      },
    );

    test(
      'listDirectory tolerates DTO total=0/empty missing counts via entries fallback and keeps DTO page/hasMore',
      () async {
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
                  return rust.FileListDto(
                    items: <rust.FileItemDto>[
                      ffiFileItem(fsId: 1, path: '/a.txt', size: 1),
                      ffiFileItem(fsId: 2, path: '/b.txt', size: 2),
                    ],
                    dir: '/',
                    page: 1,
                    total: 0,
                    hasMore: false,
                  );
                },
          ),
        );
        final DirectoryListing listing = await repo.listDirectory('root');
        expect(listing.page, 1);
        expect(
          listing.total,
          2,
          reason: 'total=0 with items falls back to actual entries',
        );
        expect(listing.hasMore, isFalse);
        expect(listing.entries, hasLength(2));
      },
    );

    test(
      'listDirectoryPage rejects invalid page/pageSize locally without calling FFI',
      () async {
        int listCalls = 0;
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
                  listCalls++;
                  return ffiFileList(dir: dir);
                },
          ),
        );
        Future<void> expectInvalid(Future<Object?> future) async {
          await expectLater(
            future,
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
                  ),
            ),
          );
        }

        await expectInvalid(repo.listDirectoryPage('root', page: 0));
        await expectInvalid(repo.listDirectoryPage('root', page: -1));
        await expectInvalid(
          repo.listDirectoryPage('root', page: 1, pageSize: 0),
        );
        await expectInvalid(
          repo.listDirectoryPage('root', page: 1, pageSize: -20),
        );
        await expectInvalid(
          repo.listDirectoryPage('root', page: -3, pageSize: 0),
        );
        expect(listCalls, 0);
      },
    );

    test(
      'search is page 1/num 50; searchPage trims query, maps page/num/hasMore/entries, populates folder cache and passes FFI errors through',
      () async {
        final List<_SearchCall> calls = <_SearchCall>[];
        final List<_ListCall> listCalls = <_ListCall>[];
        final FfiFilesRepository repo = FfiFilesRepository(
          api: FfiFilesApi(
            searchFiles:
                ({
                  required String key,
                  int? page,
                  int? num,
                  int? recursion,
                }) async {
                  calls.add((
                    key: key,
                    page: page,
                    num: num,
                    recursion: recursion,
                  ));
                  if (key == 'BOOM') {
                    throw const rust.BridgeError(
                      code: 'network_error',
                      message: '搜索服务暂时不可用',
                      retryable: true,
                    );
                  }
                  if (page == 2 && num == 20) {
                    return ffiFileSearch(
                      hasMore: true,
                      items: <rust.FileItemDto>[
                        ffiFileItem(fsId: 1001, path: '/工作文档/报告.pdf'),
                        ffiFileItem(fsId: 200, path: '/工作文档', isDir: true),
                      ],
                    );
                  }
                  if (page == 3 && num == 20) {
                    return ffiFileSearch(
                      hasMore: false,
                      items: <rust.FileItemDto>[
                        ffiFileItem(fsId: 1002, path: '/顶层.txt'),
                      ],
                    );
                  }
                  if (page == 1 && num == 50) {
                    return ffiFileSearch(
                      hasMore: false,
                      items: <rust.FileItemDto>[
                        ffiFileItem(fsId: 1003, path: '/工作文档/报告.pdf'),
                      ],
                    );
                  }
                  return ffiFileSearch(items: const <rust.FileItemDto>[]);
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
                  listCalls.add((
                    dir: dir,
                    page: page,
                    pageSize: pageSize,
                    order: order,
                    desc: desc,
                    uid: uid,
                  ));
                  return ffiFileList(
                    dir: dir,
                    items: <rust.FileItemDto>[
                      ffiFileItem(fsId: 1005, path: '/工作文档/页一.txt'),
                    ],
                  );
                },
          ),
        );

        // Blank/whitespace queries short-circuit without FFI.
        expect(await repo.search('   '), isEmpty);
        final FileSearchPage blankPage = await repo.searchPage(
          '   ',
          page: 2,
          num: 20,
        );
        expect(blankPage.entries, isEmpty);
        expect(blankPage.hasMore, isFalse);
        expect(blankPage.page, 2);
        expect(calls, isEmpty);

        final List<FileEntry> legacy = await repo.search('  报告  ');
        expect(calls, hasLength(1));
        expect(calls.single.key, '报告');
        expect(calls.single.page, 1);
        expect(calls.single.num, 50);
        expect(calls.single.recursion, isNull);
        expect(legacy, hasLength(1));
        expect(legacy.single.id, '1003');

        final FileSearchPage page2 = await repo.searchPage(
          '  报告  ',
          page: 2,
          num: 20,
        );
        expect(calls, hasLength(2));
        final _SearchCall call2 = calls[1];
        expect(call2.key, '报告');
        expect(call2.page, 2);
        expect(call2.num, 20);
        expect(call2.recursion, isNull);
        expect(page2.page, 2);
        expect(page2.nextPage, 3);
        expect(page2.hasMore, isTrue);
        expect(page2.entries.map((FileEntry e) => e.id), <String>[
          '1001',
          '200',
        ]);
        expect(page2.entries[0].parentId, '/工作文档');
        expect(page2.entries[0].location, '/工作文档');
        expect(page2.entries[0].kind, FileKind.pdf);
        expect(page2.entries[1].isFolder, isTrue);
        expect(page2.entries[1].parentId, '/');
        expect(page2.entries[1].location, '/');
        expect(page2.entries[1].path, '/工作文档');

        // Search results (including page 2) populate the cache so the folder
        // can be opened directly by fs_id.
        final DirectoryListing docs = await repo.listDirectory('200');
        expect(listCalls, hasLength(1));
        expect(listCalls.single.dir, '/工作文档');
        expect(listCalls.single.page, 1);
        expect(listCalls.single.pageSize, 50);
        expect(docs.folderId, '200');
        expect(docs.breadcrumbs.single.id, '200');
        expect(docs.entries.single.id, '1005');

        final FileSearchPage page3 = await repo.searchPage(
          '报告',
          page: 3,
          num: 20,
        );
        expect(page3.page, 3);
        expect(page3.hasMore, isFalse);
        expect(page3.entries.single.id, '1002');
        expect(page3.entries.single.parentId, '/');
        expect(page3.entries.single.location, '/');

        await expectLater(
          repo.searchPage('BOOM', page: 1, num: 20),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'network_error')
                .having((CoreException e) => e.message, 'message', '搜索服务暂时不可用')
                .having((CoreException e) => e.retryable, 'retryable', isTrue),
          ),
        );
      },
    );

    test(
      'searchPage rejects invalid page/num locally without calling FFI',
      () async {
        int searchCalls = 0;
        final FfiFilesRepository repo = FfiFilesRepository(
          api: FfiFilesApi(
            searchFiles:
                ({
                  required String key,
                  int? page,
                  int? num,
                  int? recursion,
                }) async {
                  searchCalls++;
                  return ffiFileSearch(items: const <rust.FileItemDto>[]);
                },
          ),
        );
        Future<void> expectInvalid(Future<Object?> future) async {
          await expectLater(
            future,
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
                  ),
            ),
          );
        }

        await expectInvalid(repo.searchPage('报告', page: 0));
        await expectInvalid(repo.searchPage('报告', page: -2, num: 50));
        await expectInvalid(repo.searchPage('报告', page: 1, num: 0));
        await expectInvalid(repo.searchPage('报告', page: 1, num: -5));
        expect(searchCalls, 0);
      },
    );

    test(
      'listDirectoryPage propagates listFiles BridgeError unchanged with code/message/retryable',
      () async {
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
                  throw const rust.BridgeError(
                    code: 'session_expired',
                    message: '会话已过期，请重新登录',
                    retryable: false,
                  );
                },
          ),
        );
        await expectLater(
          repo.listDirectoryPage('root', page: 2),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'session_expired')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '会话已过期，请重新登录',
                )
                .having((CoreException e) => e.retryable, 'retryable', isFalse),
          ),
        );
      },
    );
  });

  group('FakeBackend / FakeFilesRepository pagination', () {
    test(
      'default small seeds keep legacy listDirectory/search results and now expose page=1/total/hasMore=false',
      () async {
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        final FakeFilesRepository repo = FakeFilesRepository(backend);
        expect(backend, isA<PagedFilesRepository>());
        expect(repo, isA<PagedFilesRepository>());

        final DirectoryListing root = await backend.listDirectory('root');
        expect(root.entries, hasLength(7));
        expect(root.page, 1);
        expect(root.total, 7);
        expect(root.hasMore, isFalse);
        expect(root.folderId, 'root');
        expect(root.breadcrumbs, isEmpty);
        final DirectoryListing rootPage1 = await backend.listDirectoryPage(
          'root',
          page: 1,
        );
        expect(
          rootPage1.entries.map((FileEntry e) => e.id),
          root.entries.map((FileEntry e) => e.id),
        );
        expect(rootPage1.page, 1);
        expect(rootPage1.total, 7);
        expect(rootPage1.hasMore, isFalse);
        expect(backend.listDirectoryPageHistory.last.page, 1);
        expect(backend.listDirectoryPageHistory.last.pageSize, 50);

        final DirectoryListing work = await backend.listDirectory(
          'folder-work',
        );
        expect(work.entries, hasLength(4));
        expect(work.page, 1);
        expect(work.total, 4);
        expect(work.hasMore, isFalse);
        expect(work.folderId, 'folder-work');

        final List<FileEntry> legacySearch = await backend.search('规范');
        final FileSearchPage searchPage1 = await backend.searchPage(
          '规范',
          page: 1,
        );
        expect(
          legacySearch.map((FileEntry e) => e.id),
          searchPage1.entries.map((FileEntry e) => e.id),
        );
        expect(legacySearch, isNotEmpty);
        expect(searchPage1.page, 1);
        expect(searchPage1.hasMore, isFalse);
        expect(backend.searchPageHistory.last.num, 50);
        expect(await backend.search('   '), isEmpty);
        final FileSearchPage blankPage = await backend.searchPage(
          '   ',
          page: 2,
        );
        expect(blankPage.entries, isEmpty);
        expect(blankPage.hasMore, isFalse);
        expect(blankPage.page, 2);

        // The FakeFilesRepository wrapper forwards explicit pagination args.
        final DirectoryListing wrapped = await repo.listDirectoryPage(
          'root',
          page: 1,
          pageSize: 3,
        );
        expect(wrapped.entries, hasLength(3));
        expect(wrapped.page, 1);
        expect(wrapped.total, 7);
        expect(wrapped.hasMore, isTrue);
        expect(backend.listDirectoryPageHistory.last.pageSize, 3);
        final FileSearchPage wrappedSearch = await repo.searchPage(
          '规范',
          page: 1,
          num: 1,
        );
        expect(wrappedSearch.entries, hasLength(1));
        expect(wrappedSearch.hasMore, legacySearch.length > 1);
        expect(backend.searchPageHistory.last.num, 1);
      },
    );

    test(
      'extra root entries slice correctly across pages with exact total/hasMore/page; out-of-range page is empty',
      () async {
        final List<FileEntry> extras = paginationExtraEntries(count: 65);
        final FakeBackend backend = FakeBackend(
          latency: Duration.zero,
          extraEntries: extras,
        );
        final DirectoryListing first = await backend.listDirectory('root');
        expect(first.entries, hasLength(50));
        expect(first.page, 1);
        expect(first.total, 72);
        expect(first.hasMore, isTrue);

        final DirectoryListing page2 = await backend.listDirectoryPage(
          'root',
          page: 2,
        );
        expect(page2.entries, hasLength(22));
        expect(page2.page, 2);
        expect(page2.total, 72);
        expect(page2.hasMore, isFalse);
        expect(page2.folderId, 'root');

        final List<String> combinedIds = <String>[
          ...first.entries.map((FileEntry e) => e.id),
          ...page2.entries.map((FileEntry e) => e.id),
        ];
        expect(combinedIds.toSet(), hasLength(72));
        expect(
          combinedIds.where((String id) => id.startsWith('pagination-item-')),
          hasLength(65),
        );

        final DirectoryListing beyond = await backend.listDirectoryPage(
          'root',
          page: 3,
        );
        expect(beyond.entries, isEmpty);
        expect(beyond.page, 3);
        expect(beyond.total, 72);
        expect(beyond.hasMore, isFalse);

        final List<String> customIds = <String>[];
        for (int page = 1; page <= 4; page++) {
          final DirectoryListing p = await backend.listDirectoryPage(
            'root',
            page: page,
            pageSize: 20,
          );
          expect(p.page, page);
          expect(p.total, 72);
          expect(p.entries, hasLength(page == 4 ? 12 : 20));
          expect(p.hasMore, page < 4);
          customIds.addAll(p.entries.map((FileEntry e) => e.id));
        }
        expect(customIds.toSet(), hasLength(72));
      },
    );

    test(
      'extra subfolder entries and searchPage slice with hasMore/page; blank search returns empty page',
      () async {
        final List<FileEntry> extras = <FileEntry>[
          ...paginationExtraEntries(count: 12),
          ...paginationExtraEntries(
            count: 55,
            prefix: '子目录分页',
            parentId: 'folder-work',
            location: '/工作文档',
          ),
        ];
        final FakeBackend backend = FakeBackend(
          latency: Duration.zero,
          extraEntries: extras,
        );

        // The work folder has 4 seed entries + 55 extras = 59 total.
        final DirectoryListing work1 = await backend.listDirectoryPage(
          'folder-work',
          page: 1,
        );
        final DirectoryListing work2 = await backend.listDirectoryPage(
          'folder-work',
          page: 2,
        );
        expect(work1.entries, hasLength(50));
        expect(work1.page, 1);
        expect(work1.total, 59);
        expect(work1.hasMore, isTrue);
        expect(work1.folderId, 'folder-work');
        expect(work2.entries, hasLength(9));
        expect(work2.page, 2);
        expect(work2.total, 59);
        expect(work2.hasMore, isFalse);
        expect(<String>{
          ...work1.entries.map((FileEntry e) => e.id),
          ...work2.entries.map((FileEntry e) => e.id),
        }, hasLength(59));
        expect(
          work1.entries
              .where((FileEntry e) => e.id.startsWith('pagination-item-'))
              .every((FileEntry e) => e.location == '/工作文档'),
          isTrue,
        );

        final FileSearchPage s1 = await backend.searchPage(
          '子目录分页',
          page: 1,
          num: 20,
        );
        final FileSearchPage s2 = await backend.searchPage(
          '子目录分页',
          page: 2,
          num: 20,
        );
        final FileSearchPage s3 = await backend.searchPage(
          '子目录分页',
          page: 3,
          num: 20,
        );
        expect(s1.entries, hasLength(20));
        expect(s1.hasMore, isTrue);
        expect(s1.page, 1);
        expect(s2.entries, hasLength(20));
        expect(s2.hasMore, isTrue);
        expect(s2.page, 2);
        expect(s3.entries, hasLength(15));
        expect(s3.hasMore, isFalse);
        expect(s3.page, 3);
        expect(<String>{
          ...s1.entries.map((FileEntry e) => e.id),
          ...s2.entries.map((FileEntry e) => e.id),
          ...s3.entries.map((FileEntry e) => e.id),
        }, hasLength(55));
        expect(s1.entries.first.name, contains('子目录分页'));

        final FileSearchPage beyond = await backend.searchPage(
          '子目录分页',
          page: 4,
          num: 20,
        );
        expect(beyond.entries, isEmpty);
        expect(beyond.hasMore, isFalse);
        expect(beyond.page, 4);

        final FileSearchPage blank = await backend.searchPage('   ', page: 1);
        expect(blank.entries, isEmpty);
        expect(blank.hasMore, isFalse);
        expect(blank.page, 1);

        // Legacy search uses the configured default page size (50 here).
        final List<FileEntry> legacy = await backend.search('子目录分页');
        expect(legacy, hasLength(50));
        final FileSearchPage ten = await backend.searchPage(
          '子目录分页',
          page: 1,
          num: 10,
        );
        expect(ten.entries, hasLength(10));
        expect(ten.hasMore, isTrue);
      },
    );

    test(
      'custom defaultPageSize drives legacy listDirectory/search; explicit pageSize/num wins; invalid args rejected locally with no history',
      () async {
        final FakeBackend backend = FakeBackend(
          latency: Duration.zero,
          extraEntries: paginationExtraEntries(count: 70),
          defaultPageSize: 10,
        );
        final DirectoryListing legacy = await backend.listDirectory('root');
        expect(legacy.entries, hasLength(10));
        expect(legacy.page, 1);
        expect(legacy.total, 77);
        expect(legacy.hasMore, isTrue);

        final DirectoryListing explicit = await backend.listDirectoryPage(
          'root',
          page: 1,
          pageSize: 25,
        );
        expect(explicit.entries, hasLength(25));
        expect(explicit.page, 1);
        expect(explicit.total, 77);
        expect(explicit.hasMore, isTrue);

        final List<FileEntry> legacySearch = await backend.search('分页文件');
        expect(legacySearch, hasLength(10));
        final FileSearchPage explicitSearch = await backend.searchPage(
          '分页文件',
          page: 1,
          num: 25,
        );
        expect(explicitSearch.entries, hasLength(25));
        expect(explicitSearch.hasMore, isTrue);

        final int listHistory = backend.listDirectoryPageHistory.length;
        final int searchHistory = backend.searchPageHistory.length;
        Future<void> expectInvalid(Future<Object?> future, String part) async {
          await expectLater(
            future,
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
                    contains(part),
                  ),
            ),
          );
        }

        await expectInvalid(backend.listDirectoryPage('root', page: 0), '页码');
        await expectInvalid(backend.listDirectoryPage('root', page: -1), '页码');
        await expectInvalid(
          backend.listDirectoryPage('root', page: 1, pageSize: 0),
          'pageSize',
        );
        await expectInvalid(backend.searchPage('分页文件', page: 0), '页码');
        await expectInvalid(backend.searchPage('分页文件', page: 1, num: 0), 'num');
        expect(backend.listDirectoryPageHistory.length, listHistory);
        expect(backend.searchPageHistory.length, searchHistory);

        await expectLater(
          backend.listDirectoryPage('missing-folder', page: 1),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'NOT_FOUND',
            ),
          ),
        );
      },
    );
  });
}
