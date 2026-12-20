import 'package:baidupcs_app/app/router.dart';
import 'package:baidupcs_app/data/core_events.dart';
import 'package:baidupcs_app/data/fake_auth_repository.dart';
import 'package:baidupcs_app/data/fake_core_events_source.dart';
import 'package:baidupcs_app/data/ffi/ffi_files_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/data/repositories.dart';
import 'package:baidupcs_app/features/auth/auth_controller.dart';
import 'package:baidupcs_app/features/auth/login_page.dart';
import 'package:baidupcs_app/features/auth/widgets/user_avatar.dart';
import 'package:baidupcs_app/features/files/files_controller.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/ffi_fixtures.dart';
import 'helpers/test_app.dart';

const AuthUser _secondUser = AuthUser(
  uid: '200002',
  username: 'second_account',
  nickname: '二号账号',
  vipType: 1,
  vipLevel: 3,
  totalSpace: 1073741824,
  usedSpace: 268435456,
  loginTime: 1765810800,
);

const AuthUser _addedUser = AuthUser(
  uid: '400004',
  username: 'added_account',
  nickname: '新添加账号',
  vipType: 1,
  vipLevel: 1,
);

FileEntry _probeFile(String id, String name) {
  return FileEntry(
    id: id,
    name: name,
    kind: FileKind.document,
    size: 1234,
    modifiedAt: DateTime.utc(2026, 1, 1),
    parentId: FilesRepository.rootFolderId,
    path: '/$name',
    location: '/',
  );
}

TransferTask _probeTask({
  required String id,
  required String name,
  required TransferKind kind,
}) {
  return TransferTask(
    id: id,
    name: name,
    kind: kind,
    status: TransferStatus.running,
    bytesDone: 20,
    bytesTotal: 100,
    speedBytesPerSecond: 10,
    location: kind == TransferKind.download ? r'C:\Downloads' : '/文档',
  );
}

class _ProbeFilesRepository implements FilesRepository {
  _ProbeFilesRepository({
    required this.label,
    required this.entries,
    required this.log,
  });

  final String label;
  final List<FileEntry> entries;
  final List<String> log;
  int listDirectoryCalls = 0;
  int searchCalls = 0;
  bool disposed = false;

  @override
  Future<DirectoryListing> listDirectory(String folderId) async {
    listDirectoryCalls++;
    log.add('$label.listDirectory:$folderId');
    return DirectoryListing(
      folderId: FilesRepository.rootFolderId,
      breadcrumbs: const <FolderCrumb>[],
      entries: entries,
    );
  }

  @override
  Future<List<FileEntry>> search(String query) async {
    searchCalls++;
    log.add('$label.search:$query');
    return entries;
  }

  @override
  Future<void> rename(String fileId, String newName) async {}

  @override
  Future<void> delete(List<String> fileIds) async {}

  @override
  Future<void> createFolder(String parentId, String name) async {}

  @override
  Future<String> remotePathForFolder(String folderId) async => '/';
}

class _ProbeTransfersRepository implements TransfersRepository {
  _ProbeTransfersRepository({
    required this.label,
    required this.tasksByKind,
    required this.log,
  });

  final String label;
  final Map<TransferKind, List<TransferTask>> tasksByKind;
  final List<String> log;
  final Map<TransferKind, int> listCalls = <TransferKind, int>{
    TransferKind.download: 0,
    TransferKind.upload: 0,
  };
  bool disposed = false;

  @override
  Future<List<TransferTask>> list(TransferKind kind) async {
    listCalls[kind] = listCalls[kind]! + 1;
    log.add('$label.list:${kind.name}');
    return List<TransferTask>.of(tasksByKind[kind] ?? const <TransferTask>[]);
  }

  @override
  Future<TransferTask> pause(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) async => throw UnimplementedError();

  @override
  Future<TransferTask> resume(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) async => throw UnimplementedError();

  @override
  Future<TransferTask> retry(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) async => throw UnimplementedError();

  @override
  Future<void> remove(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) async => throw UnimplementedError();

  @override
  Future<List<TransferTask>> enqueueDownloads(List<FileEntry> entries) async =>
      const <TransferTask>[];

  @override
  Future<UploadFilesResult> enqueueUploadFiles({
    required List<String> localPaths,
    required String remoteDirectory,
    bool encrypt = false,
    String? conflictStrategy,
    bool? skipRapidUpload,
  }) async => const UploadFilesResult();

  @override
  Future<String> enqueueFolderUpload({
    required String localFolder,
    required String remoteFolder,
    bool encrypt = false,
    String? conflictStrategy,
    bool? skipRapidUpload,
  }) async => 'scan-test';

  @override
  Future<UploadScanStatus> getScanStatus({required String scanTaskId}) async =>
      throw UnimplementedError();

  @override
  Future<void> cancelScan({required String scanTaskId}) async =>
      throw UnimplementedError();

  @override
  Future<int> clearCompletedUploads() async => 0;

  @override
  Future<int> clearFailedUploads() async => 0;
}

/// Factory-probe wiring: each repository provider evaluation creates a fresh
/// instance with account-specific data and logs its lifecycle + list calls.
class _AccountRepoProbe {
  _AccountRepoProbe(this.log);

  final List<String> log;
  final List<_ProbeFilesRepository> filesRepos = <_ProbeFilesRepository>[];
  final List<_ProbeTransfersRepository> transfersRepos =
      <_ProbeTransfersRepository>[];

  List<Override> get overrides => <Override>[
    filesRepositoryProvider.overrideWith((Ref ref) {
      final int index = filesRepos.length;
      final _ProbeFilesRepository repo = _ProbeFilesRepository(
        label: index == 0 ? 'old-files' : 'new-files',
        entries: index == 0
            ? <FileEntry>[_probeFile('old-file', '旧账号专属.txt')]
            : <FileEntry>[_probeFile('new-file', '新账号专属.txt')],
        log: log,
      );
      filesRepos.add(repo);
      ref.onDispose(() {
        repo.disposed = true;
        log.add('${repo.label}.disposed');
      });
      return repo;
    }),
    transfersRepositoryProvider.overrideWith((Ref ref) {
      final int index = transfersRepos.length;
      final _ProbeTransfersRepository repo = _ProbeTransfersRepository(
        label: index == 0 ? 'old-transfers' : 'new-transfers',
        tasksByKind: index == 0
            ? <TransferKind, List<TransferTask>>{
                TransferKind.download: <TransferTask>[
                  _probeTask(
                    id: 'old-download',
                    name: '旧账号下载.bin',
                    kind: TransferKind.download,
                  ),
                ],
                TransferKind.upload: <TransferTask>[
                  _probeTask(
                    id: 'old-upload',
                    name: '旧账号上传.bin',
                    kind: TransferKind.upload,
                  ),
                ],
              }
            : <TransferKind, List<TransferTask>>{
                TransferKind.download: <TransferTask>[
                  _probeTask(
                    id: 'new-download',
                    name: '新账号下载.bin',
                    kind: TransferKind.download,
                  ),
                ],
                TransferKind.upload: <TransferTask>[
                  _probeTask(
                    id: 'new-upload',
                    name: '新账号上传.bin',
                    kind: TransferKind.upload,
                  ),
                ],
              },
        log: log,
      );
      transfersRepos.add(repo);
      ref.onDispose(() {
        repo.disposed = true;
        log.add('${repo.label}.disposed');
      });
      return repo;
    }),
  ];
}

Future<void> _openFromSidebar(WidgetTester tester) async {
  final Finder card = find.byKey(
    const ValueKey<String>('sidebar-account-card'),
  );
  expect(card, findsOneWidget);
  await tester.tap(card);
  await tester.pumpAndSettle();
  expect(
    find.byKey(const ValueKey<String>('account-manager-sheet')),
    findsOneWidget,
  );
}

Future<void> _confirmNormalDelete(
  WidgetTester tester, {
  required String uid,
  required bool expectActiveWarning,
}) async {
  await tester.tap(find.byKey(ValueKey<String>('account-delete-button-$uid')));
  await tester.pumpAndSettle();
  expect(find.text('删除账号？'), findsOneWidget);
  final Finder warning = find.byKey(
    const ValueKey<String>('account-delete-active-warning'),
  );
  expect(warning, expectActiveWarning ? findsOneWidget : findsNothing);
  await tester.tap(
    find.byKey(const ValueKey<String>('account-delete-confirm')),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('FakeAuthRepository account scripts', () {
    test(
      'switch delay / failure, conflict→force delete and list error are scriptable',
      () async {
        final FakeAuthRepository repo = FakeAuthRepository(
          additionalAccounts: const <AuthUser>[_secondUser],
          switchDelay: const Duration(milliseconds: 15),
        );
        expect(await repo.currentUser(), demoAuthUser);

        repo.switchAccountError = const CoreException(
          code: 'invalid_argument',
          message: '切换账号失败: 会话体检未通过',
          retryable: false,
        );
        final Stopwatch watch = Stopwatch()..start();
        await expectLater(
          repo.switchAccount('200002'),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'invalid_argument')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  contains('会话体检未通过'),
                ),
          ),
        );
        watch.stop();
        expect(watch.elapsedMilliseconds, greaterThanOrEqualTo(10));
        expect((await repo.currentUser())!.uid, demoAuthUser.uid);
        expect(repo.switchedUids, <String>['200002']);

        repo.switchAccountError = null;
        repo.runningTaskAccountUids.add('200002');
        await expectLater(
          repo.deleteAccount('200002'),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'conflict',
            ),
          ),
        );
        expect((await repo.listAccountsForSwitch()).length, 2);
        await repo.deleteAccount('200002', force: true);
        expect(repo.deleteAttempts, <String>[
          '200002|force=false',
          '200002|force=true',
        ]);
        expect(
          (await repo.listAccountsForSwitch()).map((AuthUser u) => u.uid),
          <String>[demoAuthUser.uid],
        );

        repo.listAccountsError = const CoreException(
          code: 'not_ready',
          message: '账号存储尚未就绪',
        );
        await expectLater(
          repo.listAccountsForSwitch(),
          throwsA(isA<CoreException>()),
        );
      },
    );

    test('QR polling records the addAccount flag for each call', () async {
      final FakeAuthRepository repo = FakeAuthRepository(
        initialUser: null,
        qrSequence: const <QrLoginStatus>[
          QrLoginStatus(state: QrLoginState.waiting),
          QrLoginStatus(state: QrLoginState.success),
        ],
      );
      final QrLoginSession session = await repo.startQrLogin();
      await repo.pollQrLogin(session.sign);
      await repo.pollQrLogin(session.sign, addAccount: true);
      expect(repo.qrAddAccountFlags, <bool>[false, true]);
    });
  });

  group('Repository cache isolation on account changes', () {
    test(
      'fresh FfiFilesRepository instances do not share the fs_id↔path cache',
      () async {
        final List<String> calls = <String>[];
        FfiFilesRepository makeRepo(String label) {
          return FfiFilesRepository(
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
                    calls.add('$label.list:$dir');
                    if (dir == '/') {
                      return ffiFileList(
                        dir: '/',
                        items: <rust.FileItemDto>[
                          ffiFileItem(
                            fsId: 501,
                            path: label == 'old'
                                ? '/old-folder'
                                : '/new-folder',
                            name: label == 'old' ? 'old-folder' : 'new-folder',
                            isDir: true,
                          ),
                        ],
                      );
                    }
                    return ffiFileList(dir: dir);
                  },
            ),
          );
        }

        final FfiFilesRepository oldRepo = makeRepo('old');
        final DirectoryListing oldListing = await oldRepo.listDirectory('root');
        final String fsId = oldListing.entries.single.id;
        expect(await oldRepo.remotePathForFolder(fsId), '/old-folder');

        // A brand-new repository instance (as created by the factory override
        // after an account change) knows nothing about the old account's ids.
        final FfiFilesRepository newRepo = makeRepo('new');
        expect(await newRepo.remotePathForFolder('root'), '/');
        await expectLater(
          newRepo.remotePathForFolder(fsId),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'not_found',
            ),
          ),
        );
        expect(calls, <String>['old.list:/']);

        // New account's own snapshot re-populates its cache with its own path;
        // the old instance keeps its old path.
        await newRepo.listDirectory('root');
        expect(await newRepo.remotePathForFolder(fsId), '/new-folder');
        expect(await oldRepo.remotePathForFolder(fsId), '/old-folder');
        expect(calls, <String>['old.list:/', 'new.list:/']);
      },
    );

    testWidgets(
      'switching account succeeds: closes sheet, updates user everywhere, resets caches with fresh repositories and navigates to files root',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          additionalAccounts: const <AuthUser>[_secondUser],
        );
        final List<String> log = <String>[];
        final _AccountRepoProbe probe = _AccountRepoProbe(log);
        final FakeCoreEventsSource eventsSource = FakeCoreEventsSource();
        addTearDown(eventsSource.dispose);
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1100),
          overrides: <Override>[
            authRepositoryProvider.overrideWithValue(auth),
            coreEventsSourceProvider.overrideWithValue(eventsSource),
            ...probe.overrides,
          ],
        );
        await goTo(tester, harness, '/files');
        expect(find.text('旧账号专属.txt'), findsOneWidget);
        expect(probe.filesRepos, hasLength(1));
        expect(probe.transfersRepos, hasLength(1));
        final _ProbeFilesRepository oldFiles = probe.filesRepos.single;
        final _ProbeTransfersRepository oldTransfers =
            probe.transfersRepos.single;
        expect(oldFiles.listDirectoryCalls, 1);
        expect(oldTransfers.listCalls[TransferKind.download], 1);
        expect(oldTransfers.listCalls[TransferKind.upload], 1);
        expect(eventsSource.watchCalls, 1);
        expect(eventsSource.isSubscribed, isTrue);

        await goTo(tester, harness, '/transfers/downloads');
        expect(find.text('旧账号下载.bin'), findsOneWidget);
        await _openFromSidebar(tester);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey<String>('account-item-100001')),
            matching: find.text('当前账号'),
          ),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey<String>('account-switch-button-200002')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('account-manager-sheet')),
          findsNothing,
        );
        expect(find.text('已切换到 二号账号'), findsOneWidget);
        expect(harness.container.read(authUserProvider)?.uid, '200002');
        expect((await auth.currentUser())!.uid, '200002');
        expect(auth.switchedUids, <String>['200002']);
        expect(harness.container.read(routerProvider).state.uri.path, '/files');

        // Fresh repositories were built and used; old instances were released
        // and never queried again after the switch.
        expect(probe.filesRepos, hasLength(2));
        expect(probe.transfersRepos, hasLength(2));
        expect(identical(probe.filesRepos[0], probe.filesRepos[1]), isFalse);
        expect(
          identical(probe.transfersRepos[0], probe.transfersRepos[1]),
          isFalse,
        );
        expect(oldFiles.disposed, isTrue);
        expect(oldTransfers.disposed, isTrue);
        expect(oldFiles.listDirectoryCalls, 1);
        expect(oldTransfers.listCalls[TransferKind.download], 1);
        expect(oldTransfers.listCalls[TransferKind.upload], 1);
        // The shared Core event feed subscription survives the account switch
        // (controllers were rebuilt, but there is still exactly one upstream).
        expect(eventsSource.watchCalls, 1);
        expect(eventsSource.isSubscribed, isTrue);
        final _ProbeFilesRepository newFiles = probe.filesRepos[1];
        final _ProbeTransfersRepository newTransfers = probe.transfersRepos[1];
        expect(newFiles.listDirectoryCalls, 1);
        expect(newTransfers.listCalls[TransferKind.download], 1);
        expect(newTransfers.listCalls[TransferKind.upload], 1);
        expect(
          identical(harness.container.read(filesRepositoryProvider), newFiles),
          isTrue,
        );
        expect(
          identical(
            harness.container.read(transfersRepositoryProvider),
            newTransfers,
          ),
          isTrue,
        );

        // New account's file list is shown at the root; old entries are gone.
        expect(find.text('新账号专属.txt'), findsOneWidget);
        expect(find.text('旧账号专属.txt'), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('breadcrumb-root')),
          findsOneWidget,
        );
        expect(find.text('二号账号'), findsWidgets);
        expect(find.text('示例账号'), findsNothing);

        // Uploads/downloads were reloaded from the new repository instance.
        await goTo(tester, harness, '/transfers/downloads');
        expect(find.text('新账号下载.bin'), findsOneWidget);
        expect(find.text('旧账号下载.bin'), findsNothing);
        expect(newTransfers.listCalls[TransferKind.download], 1);
        expect(oldTransfers.listCalls[TransferKind.download], 1);
        await goTo(tester, harness, '/transfers/uploads');
        expect(find.text('新账号上传.bin'), findsOneWidget);
        expect(find.text('旧账号上传.bin'), findsNothing);

        // Settings account section reflects the new active account.
        await goTo(tester, harness, '/settings');
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey<String>('settings-account-name')),
              )
              .data,
          '二号账号',
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey<String>('settings-account-meta')),
              )
              .data,
          contains('UID 200002'),
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'switching from a nested folder or active search resets FilesController to the files root and clears the old query',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          additionalAccounts: const <AuthUser>[_secondUser],
        );
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 900),
          overrides: <Override>[authRepositoryProvider.overrideWithValue(auth)],
        );
        expect(
          find.byKey(const ValueKey<String>('breadcrumb-root')),
          findsOneWidget,
        );

        final Finder workFolder = find.byKey(
          const ValueKey<String>('file-row-folder-work'),
        );
        await tester.tap(workFolder);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(workFolder);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('breadcrumb-folder-work')),
          findsOneWidget,
        );

        final Finder search = find.byKey(
          const ValueKey<String>('files-search-field'),
        );
        await tester.enterText(search, '路线图');
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();
        expect(find.textContaining('搜索 “路线图”'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('file-row-file-roadmap')),
          findsOneWidget,
        );

        await _openFromSidebar(tester);
        await tester.tap(
          find.byKey(const ValueKey<String>('account-switch-button-200002')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('account-manager-sheet')),
          findsNothing,
        );
        expect(harness.container.read(authUserProvider)?.uid, '200002');
        final FilesState state = harness.container.read(
          filesControllerProvider,
        );
        expect(state.folderId, FilesRepository.rootFolderId);
        expect(state.query, isEmpty);
        expect(state.isReady, isTrue);
        expect(
          find.byKey(const ValueKey<String>('breadcrumb-root')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('breadcrumb-folder-work')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('file-row-folder-work')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('file-row-file-roadmap')),
          findsNothing,
        );
        // The search field no longer shows the previous account's query.
        expect(find.text('路线图'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'login and logout also rebuild fresh repositories so caches never cross sessions',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          initialUser: null,
          cookieUser: demoAuthUser,
        );
        final List<String> log = <String>[];
        final _AccountRepoProbe probe = _AccountRepoProbe(log);
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 900),
          overrides: <Override>[
            authRepositoryProvider.overrideWithValue(auth),
            ...probe.overrides,
          ],
        );
        expect(find.byType(LoginPage), findsOneWidget);
        expect(probe.filesRepos, isEmpty);
        expect(probe.transfersRepos, isEmpty);

        await tester.tap(
          find.byKey(const ValueKey<String>('login-tab-cookie')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey<String>('login-cookie-field')),
          'BDUSS=first-session',
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('login-cookie-submit')),
        );
        await tester.pumpAndSettle();
        expect(probe.filesRepos, hasLength(1));
        expect(probe.transfersRepos, hasLength(1));
        expect(find.text('旧账号专属.txt'), findsOneWidget);
        expect(probe.filesRepos[0].listDirectoryCalls, 1);

        await harness.container.read(authControllerProvider.notifier).logout();
        await tester.pumpAndSettle();
        expect(find.byType(LoginPage), findsOneWidget);
        final int filesAfterLogout = probe.filesRepos.length;
        final int transfersAfterLogout = probe.transfersRepos.length;
        expect(filesAfterLogout, greaterThanOrEqualTo(1));
        expect(transfersAfterLogout, greaterThanOrEqualTo(1));
        // The first session's repositories were released (and never queried
        // again); any repository instantiated while the shell was tearing down
        // is already a fresh instance, not the old cached one.
        expect(probe.filesRepos[0].disposed, isTrue);
        expect(probe.transfersRepos[0].disposed, isTrue);
        expect(probe.filesRepos[0].listDirectoryCalls, 1);
        await tester.pump(const Duration(milliseconds: 50));

        await tester.tap(
          find.byKey(const ValueKey<String>('login-tab-cookie')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey<String>('login-cookie-field')),
          'BDUSS=second-session',
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('login-cookie-submit')),
        );
        await tester.pumpAndSettle();
        expect(probe.filesRepos.length, greaterThan(filesAfterLogout));
        expect(probe.transfersRepos.length, greaterThan(transfersAfterLogout));
        expect(probe.filesRepos[0].listDirectoryCalls, 1);
        expect(probe.filesRepos.last.listDirectoryCalls, 1);
        expect(probe.filesRepos.last.disposed, isFalse);
        expect(find.text('新账号专属.txt'), findsOneWidget);
        expect(find.text('旧账号专属.txt'), findsNothing);
        expect(auth.logoutCalls, 1);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Account manager sheet', () {
    testWidgets(
      'desktop sidebar card opens the sheet listing all accounts with avatar, names, VIP, UID and active marker',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          additionalAccounts: const <AuthUser>[_secondUser],
        );
        await pumpTestApp(
          tester,
          size: const Size(1440, 1100),
          overrides: <Override>[authRepositoryProvider.overrideWithValue(auth)],
        );
        await _openFromSidebar(tester);

        expect(find.text('账号管理'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('account-item-100001')),
          findsOneWidget,
        );
        final Finder secondItem = find.byKey(
          const ValueKey<String>('account-item-200002'),
        );
        expect(secondItem, findsOneWidget);
        expect(
          find.descendant(of: secondItem, matching: find.byType(UserAvatar)),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('account-name-100001')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey<String>('account-name-200002')),
              )
              .data,
          '二号账号',
        );
        expect(find.textContaining('@baidupcs_demo'), findsOneWidget);
        expect(find.textContaining('UID 100001'), findsWidgets);
        expect(
          find.descendant(
            of: secondItem,
            matching: find.textContaining('@second_account'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: secondItem,
            matching: find.textContaining('UID 200002'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: secondItem, matching: find.text('VIP 3')),
          findsOneWidget,
        );
        expect(find.text('VIP 2'), findsOneWidget);
        // Only the active account gets the badge and loses its switch button.
        expect(
          find.byKey(const ValueKey<String>('account-active-badge-100001')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('account-active-badge-200002')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('account-switch-button-100001')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('account-switch-button-200002')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('account-delete-button-100001')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('account-delete-button-200002')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('account-add-button')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'compact sidebar icon card (with tooltip) and the settings account entry both open the sheet',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          additionalAccounts: const <AuthUser>[_secondUser],
        );
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(960, 800),
          overrides: <Override>[authRepositoryProvider.overrideWithValue(auth)],
        );
        expect(
          find.byWidgetPredicate(
            (Widget widget) =>
                widget is Tooltip && (widget.message ?? '').contains('管理账号'),
          ),
          findsWidgets,
        );
        await _openFromSidebar(tester);
        expect(
          find.byKey(const ValueKey<String>('account-item-100001')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('account-manager-close')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('account-manager-sheet')),
          findsNothing,
        );

        await goTo(tester, harness, '/settings');
        final Finder manage = find.byKey(
          const ValueKey<String>('settings-account-manage-button'),
        );
        await tester.ensureVisible(manage);
        await tester.pumpAndSettle();
        await tester.tap(manage);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('account-manager-sheet')),
          findsOneWidget,
        );
        expect(find.text('账号管理'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('account-item-200002')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'switch shows loading, disables duplicate switches / other actions, then succeeds and updates the sidebar',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          additionalAccounts: const <AuthUser>[_secondUser],
          switchDelay: const Duration(milliseconds: 100),
        );
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1100),
          overrides: <Override>[authRepositoryProvider.overrideWithValue(auth)],
        );
        await _openFromSidebar(tester);
        final Finder switchButton = find.byKey(
          const ValueKey<String>('account-switch-button-200002'),
        );

        await tester.tap(switchButton);
        await tester.pump();
        expect(auth.switchedUids, <String>['200002']);
        expect(tester.widget<OutlinedButton>(switchButton).onPressed, isNull);
        expect(
          find.descendant(
            of: switchButton,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        expect(
          tester
              .widget<IconButton>(
                find.byKey(
                  const ValueKey<String>('account-delete-button-100001'),
                ),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<IconButton>(
                find.byKey(
                  const ValueKey<String>('account-delete-button-200002'),
                ),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<FilledButton>(
                find.byKey(const ValueKey<String>('account-add-button')),
              )
              .onPressed,
          isNull,
        );
        // Still the old account while the switch is in flight.
        expect(harness.container.read(authUserProvider)?.uid, demoAuthUser.uid);
        // Duplicate taps on the disabled switch do nothing.
        await tester.tap(switchButton, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 20));
        expect(auth.switchedUids, <String>['200002']);
        expect(harness.container.read(authUserProvider)?.uid, demoAuthUser.uid);

        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('account-manager-sheet')),
          findsNothing,
        );
        expect(harness.container.read(authUserProvider)?.uid, '200002');
        expect(find.text('已切换到 二号账号'), findsOneWidget);
        expect(harness.container.read(routerProvider).state.uri.path, '/files');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'switch failure shows the Core message and keeps the original account and cached repositories',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          additionalAccounts: const <AuthUser>[_secondUser],
          switchAccountError: const CoreException(
            code: 'invalid_argument',
            message: '切换账号失败: 会话已过期，请重新登录该账号',
            retryable: false,
          ),
        );
        final _AccountRepoProbe probe = _AccountRepoProbe(<String>[]);
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1100),
          overrides: <Override>[
            authRepositoryProvider.overrideWithValue(auth),
            ...probe.overrides,
          ],
        );
        expect(find.text('旧账号专属.txt'), findsOneWidget);
        await _openFromSidebar(tester);
        await tester.tap(
          find.byKey(const ValueKey<String>('account-switch-button-200002')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('account-manager-sheet')),
          findsOneWidget,
        );
        final Finder error = find.byKey(
          const ValueKey<String>('account-manager-error'),
        );
        expect(error, findsOneWidget);
        expect(
          find.descendant(
            of: error,
            matching: find.text('切换账号失败: 会话已过期，请重新登录该账号'),
          ),
          findsOneWidget,
        );
        expect(harness.container.read(authUserProvider)?.uid, demoAuthUser.uid);
        expect((await auth.currentUser())!.uid, demoAuthUser.uid);
        expect(auth.switchedUids, <String>['200002']);
        expect(
          find.byKey(const ValueKey<String>('account-active-badge-100001')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('account-active-badge-200002')),
          findsNothing,
        );
        expect(
          tester
              .widget<OutlinedButton>(
                find.byKey(
                  const ValueKey<String>('account-switch-button-200002'),
                ),
              )
              .onPressed,
          isNotNull,
        );
        expect(find.textContaining('已切换到'), findsNothing);
        // No cache rebuilds, no reloads: old account data is intact.
        expect(probe.filesRepos, hasLength(1));
        expect(probe.transfersRepos, hasLength(1));
        expect(probe.filesRepos.single.listDirectoryCalls, 1);
        expect(probe.transfersRepos.single.listCalls[TransferKind.download], 1);
        await tester.tap(
          find.byKey(const ValueKey<String>('account-manager-close')),
        );
        await tester.pumpAndSettle();
        expect(find.text('旧账号专属.txt'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'add account opens LoginPage in add mode, polls QR with addAccount=true, refreshes accounts and caches after success',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          additionalAccounts: const <AuthUser>[_secondUser],
          loginUser: _addedUser,
          qrSequence: const <QrLoginStatus>[
            QrLoginStatus(state: QrLoginState.success),
          ],
        );
        final List<String> log = <String>[];
        final _AccountRepoProbe probe = _AccountRepoProbe(log);
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1100),
          overrides: <Override>[
            authRepositoryProvider.overrideWithValue(auth),
            ...probe.overrides,
          ],
        );
        expect(find.text('旧账号专属.txt'), findsOneWidget);
        expect(probe.filesRepos, hasLength(1));
        await _openFromSidebar(tester);

        await tester.tap(
          find.byKey(const ValueKey<String>('account-add-button')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(LoginPage), findsOneWidget);
        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey<String>('login-title')))
              .data,
          '添加账号',
        );
        expect(
          find.byKey(const ValueKey<String>('login-add-account-back')),
          findsOneWidget,
        );
        expect(find.text('返回'), findsOneWidget);
        expect(find.text('登录百度网盘'), findsNothing);
        expect(auth.qrStartCalls, 1);
        expect(auth.qrAddAccountFlags, isEmpty);

        // First poll after the 2s interval succeeds and adds+activates the user.
        await tester.pump(const Duration(seconds: 2));
        await tester.pump();
        await tester.pumpAndSettle();
        expect(auth.qrPollCalls, 1);
        expect(auth.qrAddAccountFlags, <bool>[true]);
        expect(find.byType(LoginPage), findsNothing);
        expect((await auth.currentUser())!.uid, '400004');
        expect(harness.container.read(authUserProvider)?.uid, '400004');
        expect(
          find.byKey(const ValueKey<String>('account-manager-sheet')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('account-item-400004')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('account-active-badge-400004')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('account-active-badge-100001')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('account-active-badge-200002')),
          findsNothing,
        );
        expect(find.text('已添加账号 新添加账号，并切换到该账号'), findsOneWidget);
        expect(auth.accounts.map((AuthUser u) => u.uid), contains('400004'));
        expect(harness.container.read(routerProvider).state.uri.path, '/files');

        // Adding an active account also rebuilt repository instances and
        // reloaded data for the new session.
        expect(probe.filesRepos, hasLength(2));
        expect(probe.transfersRepos, hasLength(2));
        expect(probe.filesRepos[0].disposed, isTrue);
        expect(probe.filesRepos[0].listDirectoryCalls, 1);
        expect(probe.filesRepos[1].listDirectoryCalls, 1);
        expect(probe.transfersRepos[1].listCalls[TransferKind.download], 1);
        expect(probe.transfersRepos[1].listCalls[TransferKind.upload], 1);
        await tester.tap(
          find.byKey(const ValueKey<String>('account-manager-close')),
        );
        await tester.pumpAndSettle();
        expect(find.text('新账号专属.txt'), findsOneWidget);
        expect(find.text('旧账号专属.txt'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'add-account QR page can be canceled with the back button and the sheet refreshes without changing account',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          additionalAccounts: const <AuthUser>[_secondUser],
        );
        await pumpTestApp(
          tester,
          size: const Size(1440, 1100),
          overrides: <Override>[authRepositoryProvider.overrideWithValue(auth)],
        );
        await _openFromSidebar(tester);
        await tester.tap(
          find.byKey(const ValueKey<String>('account-add-button')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(LoginPage), findsOneWidget);
        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey<String>('login-title')))
              .data,
          '添加账号',
        );
        // Leave before the first QR poll fires.
        await tester.tap(
          find.byKey(const ValueKey<String>('login-add-account-back')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(LoginPage), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('account-manager-sheet')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('account-item-100001')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('account-item-200002')),
          findsOneWidget,
        );
        expect(auth.qrPollCalls, 0);
        expect(auth.qrAddAccountFlags, isEmpty);
        expect((await auth.currentUser())!.uid, demoAuthUser.uid);
        expect(
          tester
              .widget<OutlinedButton>(
                find.byKey(
                  const ValueKey<String>('account-switch-button-200002'),
                ),
              )
              .onPressed,
          isNotNull,
        );
        // No stray 2s poll timer remains after the add-account page is gone.
        await tester.pump(const Duration(seconds: 3));
        await tester.pump();
        expect(auth.qrPollCalls, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Cookie add mode uses existing cookie login semantics, then returns to the sheet with the new active account',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          additionalAccounts: const <AuthUser>[_secondUser],
          cookieUser: _addedUser,
        );
        await pumpTestApp(
          tester,
          size: const Size(1440, 1100),
          overrides: <Override>[authRepositoryProvider.overrideWithValue(auth)],
        );
        await _openFromSidebar(tester);
        await tester.tap(
          find.byKey(const ValueKey<String>('account-add-button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('login-tab-cookie')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey<String>('login-cookie-field')),
          'BDUSS=added-cookie; PTOKEN=token',
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('login-cookie-submit')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(LoginPage), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('account-manager-sheet')),
          findsOneWidget,
        );
        expect(auth.attemptedCookies.last, 'BDUSS=added-cookie; PTOKEN=token');
        expect((await auth.currentUser())!.uid, '400004');
        expect(
          find.byKey(const ValueKey<String>('account-item-400004')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('account-active-badge-400004')),
          findsOneWidget,
        );
        expect(find.text('已添加账号 新添加账号，并切换到该账号'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'delete non-active account calls deleteAccount(uid) without force and refreshes the list',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          additionalAccounts: const <AuthUser>[_secondUser],
        );
        await pumpTestApp(
          tester,
          size: const Size(1440, 1100),
          overrides: <Override>[authRepositoryProvider.overrideWithValue(auth)],
        );
        await _openFromSidebar(tester);
        await _confirmNormalDelete(
          tester,
          uid: '200002',
          expectActiveWarning: false,
        );

        expect(
          find.byKey(const ValueKey<String>('account-item-200002')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('account-item-100001')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('account-active-badge-100001')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('account-manager-sheet')),
          findsOneWidget,
        );
        expect(auth.deleteAttempts, <String>['200002|force=false']);
        expect(auth.accounts.map((AuthUser u) => u.uid), <String>['100001']);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'delete active account with another saved account switches to it and resets data to the files root',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          additionalAccounts: const <AuthUser>[_secondUser],
        );
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1100),
          overrides: <Override>[authRepositoryProvider.overrideWithValue(auth)],
        );
        await goTo(tester, harness, '/transfers/downloads');
        await _openFromSidebar(tester);
        await tester.tap(
          find.byKey(const ValueKey<String>('account-delete-button-100001')),
        );
        await tester.pumpAndSettle();
        expect(find.text('删除账号？'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('account-delete-active-warning')),
          findsOneWidget,
        );
        expect(find.textContaining('当前登录账号'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey<String>('account-delete-confirm')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('account-manager-sheet')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('account-item-100001')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('account-item-200002')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('account-active-badge-200002')),
          findsOneWidget,
        );
        expect(harness.container.read(authUserProvider)?.uid, '200002');
        expect(auth.deleteAttempts, <String>['100001|force=false']);
        expect(find.text('已切换到 二号账号'), findsOneWidget);
        expect(harness.container.read(routerProvider).state.uri.path, '/files');
        await tester.tap(
          find.byKey(const ValueKey<String>('account-manager-close')),
        );
        await tester.pumpAndSettle();
        expect(find.text('二号账号'), findsWidgets);
        expect(
          find.byKey(const ValueKey<String>('breadcrumb-root')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'deleting the last active account falls back to the login page without an error state',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository();
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1100),
          overrides: <Override>[authRepositoryProvider.overrideWithValue(auth)],
        );
        await _openFromSidebar(tester);
        await _confirmNormalDelete(
          tester,
          uid: '100001',
          expectActiveWarning: true,
        );

        expect(find.byType(LoginPage), findsOneWidget);
        expect(auth.accounts, isEmpty);
        expect(auth.deleteAttempts, <String>['100001|force=false']);
        expect(harness.container.read(authControllerProvider).value, isNull);
        expect(
          find.byKey(const ValueKey<String>('account-manager-sheet')),
          findsNothing,
        );
        expect(find.text('任务列表加载失败'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'delete conflict asks for force confirmation; cancel keeps the account, confirm calls deleteAccount(force: true)',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          additionalAccounts: const <AuthUser>[_secondUser],
          runningTaskAccountUids: const <String>{'200002'},
        );
        await pumpTestApp(
          tester,
          size: const Size(1440, 1100),
          overrides: <Override>[authRepositoryProvider.overrideWithValue(auth)],
        );
        await _openFromSidebar(tester);
        await _confirmNormalDelete(
          tester,
          uid: '200002',
          expectActiveWarning: false,
        );

        // First delete(uid) returned CoreException(conflict): second dialog.
        expect(find.text('该账号仍有运行中的任务'), findsOneWidget);
        final Finder detail = find.byKey(
          const ValueKey<String>('account-force-delete-detail'),
        );
        expect(detail, findsOneWidget);
        expect(
          find.descendant(of: detail, matching: find.textContaining('运行中任务')),
          findsOneWidget,
        );
        expect(auth.deleteAttempts, <String>['200002|force=false']);
        await tester.tap(
          find.byKey(const ValueKey<String>('account-force-delete-cancel')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('account-item-200002')),
          findsOneWidget,
        );
        expect(auth.deleteAttempts, <String>['200002|force=false']);

        await _confirmNormalDelete(
          tester,
          uid: '200002',
          expectActiveWarning: false,
        );
        expect(find.text('该账号仍有运行中的任务'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey<String>('account-force-delete-confirm')),
        );
        await tester.pumpAndSettle();

        expect(auth.deleteAttempts, <String>[
          '200002|force=false',
          '200002|force=false',
          '200002|force=true',
        ]);
        expect(
          find.byKey(const ValueKey<String>('account-item-200002')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('account-item-100001')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('account-active-badge-100001')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('account-manager-sheet')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'other delete errors show the Core message inline and keep the account',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          additionalAccounts: const <AuthUser>[_secondUser],
          deleteAccountError: const CoreException(
            code: 'internal',
            message: '删除账号失败：无法写入账号存储',
            retryable: false,
          ),
        );
        await pumpTestApp(
          tester,
          size: const Size(1440, 1100),
          overrides: <Override>[authRepositoryProvider.overrideWithValue(auth)],
        );
        await _openFromSidebar(tester);
        await _confirmNormalDelete(
          tester,
          uid: '200002',
          expectActiveWarning: false,
        );

        final Finder error = find.byKey(
          const ValueKey<String>('account-manager-error'),
        );
        expect(error, findsOneWidget);
        expect(
          find.descendant(of: error, matching: find.text('删除账号失败：无法写入账号存储')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('account-item-200002')),
          findsOneWidget,
        );
        expect(auth.deleteAttempts, <String>['200002|force=false']);
        expect(
          tester
              .widget<OutlinedButton>(
                find.byKey(
                  const ValueKey<String>('account-switch-button-200002'),
                ),
              )
              .onPressed,
          isNotNull,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'phone layout: settings entry opens a non-overflowing sheet and switching lands on the files root with the new account',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          additionalAccounts: const <AuthUser>[_secondUser],
        );
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(400, 860),
          overrides: <Override>[authRepositoryProvider.overrideWithValue(auth)],
        );
        await goTo(tester, harness, '/settings');
        final Finder manage = find.byKey(
          const ValueKey<String>('settings-account-manage-button'),
        );
        await tester.ensureVisible(manage);
        await tester.pumpAndSettle();
        await tester.tap(manage);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey<String>('account-manager-sheet')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('account-item-100001')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('account-item-200002')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('account-add-button')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        await tester.tap(
          find.byKey(const ValueKey<String>('account-switch-button-200002')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey<String>('account-manager-sheet')),
          findsNothing,
        );
        expect(find.text('已切换到 二号账号'), findsOneWidget);
        expect(harness.container.read(authUserProvider)?.uid, '200002');
        expect(harness.container.read(routerProvider).state.uri.path, '/files');
        expect(
          find.byKey(const ValueKey<String>('breadcrumb-root')),
          findsOneWidget,
        );

        await goTo(tester, harness, '/settings');
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey<String>('settings-account-name')),
              )
              .data,
          '二号账号',
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
