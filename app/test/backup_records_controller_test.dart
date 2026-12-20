import 'dart:async';

import 'package:baidupcs_app/data/fake_backup_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/data/repositories.dart';
import 'package:baidupcs_app/features/backup/backup_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

class _SwitchableBackupRepository extends Notifier<BackupRepository> {
  _SwitchableBackupRepository(this.initial);

  final BackupRepository initial;

  @override
  BackupRepository build() => initial;

  void switchTo(BackupRepository repository) {
    state = repository;
  }
}

final NotifierProvider<_SwitchableBackupRepository, BackupRepository>
_switchableBackupRepositoryProvider =
    NotifierProvider<_SwitchableBackupRepository, BackupRepository>(
      () => throw StateError('test repository not configured'),
    );

/// Scripted records repository: every stats/cleanup call returns a Completer
/// so controller races can be controlled precisely.
class _ScriptedRecordsRepository extends FakeBackupRepository {
  _ScriptedRecordsRepository()
    : super(seedDemo: false, latency: Duration.zero);

  final List<Completer<BackupRecordStats>> statsRequests =
      <Completer<BackupRecordStats>>[];
  final List<Completer<BackupCleanupResult>> cleanupRequests =
      <Completer<BackupCleanupResult>>[];
  final List<int?> requestedDays = <int?>[];

  @override
  Future<BackupRecordStats> getRecordStats() {
    statsCalls++;
    final Completer<BackupRecordStats> request =
        Completer<BackupRecordStats>();
    statsRequests.add(request);
    return request.future;
  }

  @override
  Future<BackupCleanupResult> cleanupRecords({int? days}) {
    cleanupCalls++;
    requestedDays.add(days);
    final Completer<BackupCleanupResult> request =
        Completer<BackupCleanupResult>();
    cleanupRequests.add(request);
    return request.future;
  }
}

Future<void> _flush() async {
  await pumpEventQueue();
}

void main() {
  group('BackupRecordStatsController loading/refresh', () {
    test(
      'loads stats, refresh updates while keeping previous on failure, silentRefresh swallows failures, and retry recovers from initial error',
      () async {
        final FakeBackupRepository repo = FakeBackupRepository(
          seedDemo: false,
          latency: Duration.zero,
        );
        final ProviderContainer container = ProviderContainer(
          overrides: <Override>[
            backupRepositoryProvider.overrideWithValue(repo),
          ],
        );
        addTearDown(container.dispose);
        final ProviderSubscription<AsyncValue<BackupRecordStats>> sub =
            container.listen<AsyncValue<BackupRecordStats>>(
              backupRecordStatsProvider,
              (_, AsyncValue<BackupRecordStats>? next) {},
            );
        addTearDown(sub.close);

        final BackupRecordStats initial = await container.read(
          backupRecordStatsProvider.future,
        );
        expect(initial.uploadCount, 12);
        expect(initial.downloadCount, 5);
        expect(initial.snapshotCount, 3);
        expect(initial.total, 20);
        expect(repo.statsCalls, 1);
        expect(container.read(backupRecordStatsProvider).hasValue, isTrue);

        repo.recordStatsOverride = const BackupRecordStats(
          uploadCount: 30,
          downloadCount: 2,
          snapshotCount: 4,
        );
        await container.read(backupRecordStatsProvider.notifier).refresh();
        expect(container.read(backupRecordStatsProvider).value?.total, 36);
        expect(repo.statsCalls, 2);

        // Refresh error keeps the previous snapshot and propagates to caller.
        repo.recordStatsError = const CoreException(
          code: 'internal',
          message: '自动备份管理器未初始化',
          retryable: false,
        );
        await expectLater(
          container.read(backupRecordStatsProvider.notifier).refresh(),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '自动备份管理器未初始化',
            ),
          ),
        );
        expect(container.read(backupRecordStatsProvider).value?.total, 36);
        expect(container.read(backupRecordStatsProvider).hasError, isFalse);
        expect(repo.statsCalls, 3);

        // Silent refresh reads once more and swallows failure, keeping data.
        await container
            .read(backupRecordStatsProvider.notifier)
            .silentRefresh();
        expect(repo.statsCalls, 4);
        expect(container.read(backupRecordStatsProvider).value?.total, 36);
        expect(container.read(backupRecordStatsProvider).hasError, isFalse);

        // Silent refresh success updates without loading.
        repo.recordStatsError = null;
        repo.recordStatsOverride = const BackupRecordStats(
          uploadCount: 7,
          downloadCount: 3,
          snapshotCount: 1,
        );
        await container
            .read(backupRecordStatsProvider.notifier)
            .silentRefresh();
        expect(repo.statsCalls, 5);
        expect(container.read(backupRecordStatsProvider).value?.total, 11);
        expect(container.read(backupRecordStatsProvider).isLoading, isFalse);

        // Initial error container: retry via refresh recovers.
        final FakeBackupRepository failingRepo = FakeBackupRepository(
          seedDemo: false,
          latency: Duration.zero,
        )..recordStatsError = const CoreException(
          code: 'internal',
          message: '自动备份管理器未初始化',
          retryable: false,
        );
        final ProviderContainer errorContainer = ProviderContainer(
          overrides: <Override>[
            backupRepositoryProvider.overrideWithValue(failingRepo),
          ],
        );
        addTearDown(errorContainer.dispose);
        final ProviderSubscription<AsyncValue<BackupRecordStats>> errorSub =
            errorContainer.listen<AsyncValue<BackupRecordStats>>(
              backupRecordStatsProvider,
              (_, AsyncValue<BackupRecordStats>? next) {},
            );
        addTearDown(errorSub.close);
        await expectLater(
          errorContainer.read(backupRecordStatsProvider.future),
          throwsA(isA<CoreException>()),
        );
        await _flush();
        expect(errorContainer.read(backupRecordStatsProvider).hasError, isTrue);
        expect(
          errorContainer.read(backupRecordStatsProvider).error,
          isA<CoreException>(),
        );
        final int callsAfterError = failingRepo.statsCalls;
        await errorContainer
            .read(backupRecordStatsProvider.notifier)
            .silentRefresh();
        expect(failingRepo.statsCalls, callsAfterError);
        expect(errorContainer.read(backupRecordStatsProvider).hasError, isTrue);

        failingRepo.recordStatsError = null;
        await errorContainer
            .read(backupRecordStatsProvider.notifier)
            .refresh();
        final AsyncValue<BackupRecordStats> recovered = errorContainer.read(
          backupRecordStatsProvider,
        );
        expect(recovered.hasError, isFalse);
        expect(recovered.value?.total, 20);
      },
    );

    test(
      'repository switch/invalidation rebuilds provider with the new account repository',
      () async {
        final FakeBackupRepository repoA = FakeBackupRepository(
          seedDemo: false,
          latency: Duration.zero,
        )..recordStatsOverride = const BackupRecordStats(
          uploadCount: 11,
          downloadCount: 4,
          snapshotCount: 2,
        );
        final FakeBackupRepository repoB = FakeBackupRepository(
          seedDemo: false,
          latency: Duration.zero,
        )..recordStatsOverride = const BackupRecordStats(
          uploadCount: 7,
          downloadCount: 3,
          snapshotCount: 1,
        );
        final ProviderContainer container = ProviderContainer(
          overrides: <Override>[
            _switchableBackupRepositoryProvider.overrideWith(
              () => _SwitchableBackupRepository(repoA),
            ),
            backupRepositoryProvider.overrideWith(
              (Ref ref) => ref.watch(_switchableBackupRepositoryProvider),
            ),
          ],
        );
        addTearDown(container.dispose);
        final ProviderSubscription<AsyncValue<BackupRecordStats>> sub =
            container.listen<AsyncValue<BackupRecordStats>>(
              backupRecordStatsProvider,
              (_, AsyncValue<BackupRecordStats>? next) {},
            );
        addTearDown(sub.close);
        expect(
          (await container.read(backupRecordStatsProvider.future)).total,
          17,
        );
        expect(repoA.statsCalls, 1);
        expect(repoB.statsCalls, 0);

        container
            .read(_switchableBackupRepositoryProvider.notifier)
            .switchTo(repoB);
        await _flush();
        final AsyncValue<BackupRecordStats> switched = container.read(
          backupRecordStatsProvider,
        );
        expect(switched.value?.total, 11);
        expect(switched.value?.uploadCount, 7);
        expect(repoB.statsCalls, greaterThanOrEqualTo(1));
        final int oldCalls = repoA.statsCalls;

        repoB.recordStatsOverride = const BackupRecordStats(
          uploadCount: 1,
          downloadCount: 1,
          snapshotCount: 1,
        );
        container.invalidate(backupRecordStatsProvider);
        await _flush();
        expect(container.read(backupRecordStatsProvider).value?.total, 3);
        expect(repoA.statsCalls, oldCalls);
      },
    );
  });

  group('BackupRecordStatsController cleanup/races', () {
    test(
      'cleanup success invalidates pre-cleanup stats reads and refreshes; auto/manual refresh is skipped while cleanup is in progress; stale refresh cannot overwrite the new snapshot',
      () async {
        final _ScriptedRecordsRepository repo = _ScriptedRecordsRepository();
        final ProviderContainer container = ProviderContainer(
          overrides: <Override>[
            backupRepositoryProvider.overrideWithValue(repo),
          ],
        );
        addTearDown(container.dispose);
        final ProviderSubscription<AsyncValue<BackupRecordStats>> sub =
            container.listen<AsyncValue<BackupRecordStats>>(
              backupRecordStatsProvider,
              (_, AsyncValue<BackupRecordStats>? next) {},
            );
        addTearDown(sub.close);
        await _flush();
        expect(repo.statsRequests, hasLength(1));
        const BackupRecordStats oldStats = BackupRecordStats(
          uploadCount: 12,
          downloadCount: 5,
          snapshotCount: 3,
        );
        repo.statsRequests[0].complete(oldStats);
        await _flush();
        expect(container.read(backupRecordStatsProvider).value, oldStats);

        // Start a manual refresh that stays pending (captures old epoch).
        final Future<void> pendingRefresh = container
            .read(backupRecordStatsProvider.notifier)
            .refresh();
        await _flush();
        expect(repo.statsRequests, hasLength(2));

        // Start cleanup; it holds busy while its repo cleanup is pending.
        final Future<BackupCleanupResult> cleanupFuture = container
            .read(backupRecordStatsProvider.notifier)
            .cleanupRecords(days: 30);
        await _flush();
        expect(repo.cleanupRequests, hasLength(1));
        expect(repo.requestedDays, <int?>[30]);
        expect(repo.cleanupCalls, 1);
        expect(
          container.read(backupRecordStatsProvider.notifier).cleanupInProgress,
          isTrue,
        );

        // Neither manual nor event-driven refresh fetches/overwrites while
        // cleanup is in progress.
        await container.read(backupRecordStatsProvider.notifier).refresh();
        await container
            .read(backupRecordStatsProvider.notifier)
            .silentRefresh();
        expect(repo.statsRequests, hasLength(2));

        // Complete cleanup -> controller reloads authoritative stats.
        final BackupCleanupResult result = const BackupCleanupResult(
          uploadDeleted: 8,
          downloadDeleted: 4,
          snapshotDeleted: 2,
        );
        repo.cleanupRequests[0].complete(result);
        await _flush();
        expect(repo.statsRequests, hasLength(3));
        const BackupRecordStats newStats = BackupRecordStats(
          uploadCount: 4,
          downloadCount: 1,
          snapshotCount: 1,
        );
        repo.statsRequests[2].complete(newStats);
        expect(await cleanupFuture, result);
        await _flush();
        expect(container.read(backupRecordStatsProvider).value, newStats);
        expect(
          container.read(backupRecordStatsProvider.notifier).cleanupInProgress,
          isFalse,
        );

        // Pre-cleanup pending refresh finishes late with a stale snapshot.
        repo.statsRequests[1].complete(
          const BackupRecordStats(
            uploadCount: 99,
            downloadCount: 99,
            snapshotCount: 99,
          ),
        );
        await pendingRefresh;
        await _flush();
        expect(container.read(backupRecordStatsProvider).value, newStats);
      },
    );

    test(
      'initial build still pending while cleanup completes is not allowed to overwrite post-cleanup stats',
      () async {
        final _ScriptedRecordsRepository repo = _ScriptedRecordsRepository();
        final ProviderContainer container = ProviderContainer(
          overrides: <Override>[
            backupRepositoryProvider.overrideWithValue(repo),
          ],
        );
        addTearDown(container.dispose);
        final ProviderSubscription<AsyncValue<BackupRecordStats>> sub =
            container.listen<AsyncValue<BackupRecordStats>>(
              backupRecordStatsProvider,
              (_, AsyncValue<BackupRecordStats>? next) {},
            );
        addTearDown(sub.close);
        await _flush();
        expect(repo.statsRequests, hasLength(1));

        // Call cleanup while the initial stats build is still loading.
        final Future<BackupCleanupResult> cleanupFuture = container
            .read(backupRecordStatsProvider.notifier)
            .cleanupRecords(days: 7);
        await _flush();
        expect(repo.cleanupRequests, hasLength(1));
        expect(repo.requestedDays, <int?>[7]);
        final BackupCleanupResult result = const BackupCleanupResult(
          uploadDeleted: 10,
          downloadDeleted: 5,
          snapshotDeleted: 2,
        );
        repo.cleanupRequests[0].complete(result);
        await _flush();
        expect(repo.statsRequests, hasLength(2));
        const BackupRecordStats newStats = BackupRecordStats(
          uploadCount: 2,
          downloadCount: 0,
          snapshotCount: 1,
        );
        repo.statsRequests[1].complete(newStats);
        expect(await cleanupFuture, result);
        await _flush();
        expect(container.read(backupRecordStatsProvider).value, newStats);

        // Now the original initial build resolves with its stale snapshot.
        repo.statsRequests[0].complete(
          const BackupRecordStats(
            uploadCount: 12,
            downloadCount: 5,
            snapshotCount: 3,
          ),
        );
        await _flush();
        await _flush();
        expect(container.read(backupRecordStatsProvider).value, newStats);
      },
    );

    test(
      'cleanup error propagates without changing stats; forced stats refresh failure after cleanup keeps previous snapshot and still returns cleanup result',
      () async {
        final _ScriptedRecordsRepository repo = _ScriptedRecordsRepository();
        final ProviderContainer container = ProviderContainer(
          overrides: <Override>[
            backupRepositoryProvider.overrideWithValue(repo),
          ],
        );
        addTearDown(container.dispose);
        final ProviderSubscription<AsyncValue<BackupRecordStats>> sub =
            container.listen<AsyncValue<BackupRecordStats>>(
              backupRecordStatsProvider,
              (_, AsyncValue<BackupRecordStats>? next) {},
            );
        addTearDown(sub.close);
        await _flush();
        const BackupRecordStats oldStats = BackupRecordStats(
          uploadCount: 12,
          downloadCount: 5,
          snapshotCount: 3,
        );
        repo.statsRequests[0].complete(oldStats);
        await _flush();

        // Cleanup itself fails: error propagates, no reload, state unchanged.
        final CoreException cleanupError = const CoreException(
          code: 'readonly',
          message: '备份存储为只读模式，无法清理过期记录',
          retryable: false,
        );
        final Future<BackupCleanupResult> failedCleanup = container
            .read(backupRecordStatsProvider.notifier)
            .cleanupRecords(days: 30);
        await _flush();
        repo.cleanupRequests[0].completeError(cleanupError);
        await expectLater(failedCleanup, throwsA(same(cleanupError)));
        await _flush();
        expect(container.read(backupRecordStatsProvider).value, oldStats);
        expect(repo.statsRequests, hasLength(1));
        expect(
          container.read(backupRecordStatsProvider.notifier).cleanupInProgress,
          isFalse,
        );

        // Cleanup succeeds but forced stats reload fails: cleanup result is
        // still returned as success; previous stats snapshot is retained.
        final Future<BackupCleanupResult> cleanupFuture = container
            .read(backupRecordStatsProvider.notifier)
            .cleanupRecords(days: 7);
        await _flush();
        expect(repo.cleanupRequests, hasLength(2));
        final BackupCleanupResult result = const BackupCleanupResult(
          uploadDeleted: 2,
          downloadDeleted: 1,
          snapshotDeleted: 1,
        );
        repo.cleanupRequests[1].complete(result);
        await _flush();
        expect(repo.statsRequests, hasLength(2));
        final CoreException statsError = const CoreException(
          code: 'internal',
          message: '读取记录统计失败',
          retryable: false,
        );
        repo.statsRequests[1].completeError(statsError);
        expect(await cleanupFuture, result);
        await _flush();
        expect(container.read(backupRecordStatsProvider).value, oldStats);
        expect(container.read(backupRecordStatsProvider).hasError, isFalse);
        expect(repo.requestedDays, <int?>[30, 7]);
        expect(
          container.read(backupRecordStatsProvider.notifier).cleanupInProgress,
          isFalse,
        );
      },
    );

    test(
      'concurrent cleanup is rejected with busy; invalid days flows through repository invalid_argument; cleanupInProgress resets after gate',
      () async {
        final FakeBackupRepository repo = FakeBackupRepository(
          seedDemo: false,
          latency: Duration.zero,
        );
        final ProviderContainer container = ProviderContainer(
          overrides: <Override>[
            backupRepositoryProvider.overrideWithValue(repo),
          ],
        );
        addTearDown(container.dispose);
        final ProviderSubscription<AsyncValue<BackupRecordStats>> sub =
            container.listen<AsyncValue<BackupRecordStats>>(
              backupRecordStatsProvider,
              (_, AsyncValue<BackupRecordStats>? next) {},
            );
        addTearDown(sub.close);
        expect(
          (await container.read(backupRecordStatsProvider.future)).total,
          20,
        );
        final BackupRecordStatsController notifier = container.read(
          backupRecordStatsProvider.notifier,
        );

        // Invalid days: repository rejects locally, no gate/call, no busy leak.
        await expectLater(
          notifier.cleanupRecords(days: 0),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'invalid_argument')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '清理天数必须至少为 1 天',
                ),
          ),
        );
        expect(repo.cleanupCalls, 0);
        expect(notifier.cleanupInProgress, isFalse);
        expect(container.read(backupRecordStatsProvider).value?.total, 20);

        final Completer<void> gate = Completer<void>();
        repo.cleanupGate = gate;
        final Future<BackupCleanupResult> pending = notifier.cleanupRecords(
          days: 30,
        );
        await _flush();
        expect(repo.cleanupCalls, 1);
        expect(notifier.cleanupInProgress, isTrue);
        await expectLater(
          notifier.cleanupRecords(days: 30),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'busy')
                .having((CoreException e) => e.message, 'message', '清理操作正在进行中，请稍候'),
          ),
        );
        expect(repo.cleanupCalls, 1);
        gate.complete();
        final BackupCleanupResult result = await pending;
        expect(result.uploadDeleted, 8);
        await _flush();
        expect(notifier.cleanupInProgress, isFalse);
        expect(container.read(backupRecordStatsProvider).value?.total, 6);
        expect(repo.cleanupDays, <int?>[30]);
      },
    );

    test(
      'disposing provider/page while cleanup is in flight does not write stats or throw; result is still returned',
      () async {
        final _ScriptedRecordsRepository repo = _ScriptedRecordsRepository();
        final ProviderContainer container = ProviderContainer(
          overrides: <Override>[
            backupRepositoryProvider.overrideWithValue(repo),
          ],
        );
        final ProviderSubscription<AsyncValue<BackupRecordStats>> sub =
            container.listen<AsyncValue<BackupRecordStats>>(
              backupRecordStatsProvider,
              (_, AsyncValue<BackupRecordStats>? next) {},
            );
        await _flush();
        repo.statsRequests[0].complete(
          const BackupRecordStats(
            uploadCount: 12,
            downloadCount: 5,
            snapshotCount: 3,
          ),
        );
        await _flush();
        final Future<BackupCleanupResult> cleanupFuture = container
            .read(backupRecordStatsProvider.notifier)
            .cleanupRecords(days: 30);
        await _flush();
        expect(repo.cleanupRequests, hasLength(1));

        sub.close();
        container.dispose();
        final BackupCleanupResult result = const BackupCleanupResult(
          uploadDeleted: 8,
          downloadDeleted: 4,
          snapshotDeleted: 2,
        );
        repo.cleanupRequests[0].complete(result);
        expect(await cleanupFuture, result);
        await _flush();
        // Disposed controller must not issue post-cleanup stats reload.
        expect(repo.statsRequests, hasLength(1));
      },
    );
  });
}
