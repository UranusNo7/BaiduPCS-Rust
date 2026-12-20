import 'dart:async';

import 'package:baidupcs_app/data/fake_backup_repository.dart';
import 'package:baidupcs_app/data/ffi/ffi_backup_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Backup record models', () {
    test('const stats/result totals and negative-value clamp', () {
      const BackupRecordStats stats = BackupRecordStats(
        uploadCount: 12,
        downloadCount: 5,
        snapshotCount: 3,
      );
      expect(stats.uploadCount, 12);
      expect(stats.downloadCount, 5);
      expect(stats.snapshotCount, 3);
      expect(stats.total, 20);
      expect(const BackupRecordStats().total, 0);

      const BackupRecordStats negative = BackupRecordStats(
        uploadCount: -1,
        downloadCount: -8,
        snapshotCount: -3,
      );
      expect(negative.uploadCount, 0);
      expect(negative.downloadCount, 0);
      expect(negative.snapshotCount, 0);
      expect(negative.total, 0);

      const BackupCleanupResult result = BackupCleanupResult(
        uploadDeleted: 4,
        downloadDeleted: 2,
        snapshotDeleted: 1,
      );
      expect(result.deletedTotal, 7);
      expect(result.isEmpty, isFalse);
      expect(const BackupCleanupResult().isEmpty, isTrue);
      expect(const BackupCleanupResult().deletedTotal, 0);
      const BackupCleanupResult negativeResult = BackupCleanupResult(
        uploadDeleted: -2,
        downloadDeleted: -1,
        snapshotDeleted: -3,
      );
      expect(negativeResult.uploadDeleted, 0);
      expect(negativeResult.downloadDeleted, 0);
      expect(negativeResult.snapshotDeleted, 0);
      expect(negativeResult.isEmpty, isTrue);
    });
  });

  group('FfiBackupRepository record stats/cleanup', () {
    test(
      'getRecordStats maps DTO fields/total, defensive-clamps negative DTO values, and preserves BridgeError',
      () async {
        final FfiBackupRepository repo = FfiBackupRepository(
          api: FfiBackupApi(
            getRecordStats: () async => const rust.BackupRecordStatsDto(
              uploadCount: 12,
              downloadCount: 5,
              snapshotCount: 3,
            ),
          ),
        );
        final BackupRecordStats stats = await repo.getRecordStats();
        expect(stats.uploadCount, 12);
        expect(stats.downloadCount, 5);
        expect(stats.snapshotCount, 3);
        expect(stats.total, 20);

        final FfiBackupRepository negativeRepo = FfiBackupRepository(
          api: FfiBackupApi(
            getRecordStats: () async => const rust.BackupRecordStatsDto(
              uploadCount: -4,
              downloadCount: -2,
              snapshotCount: -1,
            ),
          ),
        );
        final BackupRecordStats clamped = await negativeRepo.getRecordStats();
        expect(clamped.uploadCount, 0);
        expect(clamped.downloadCount, 0);
        expect(clamped.snapshotCount, 0);
        expect(clamped.total, 0);

        final FfiBackupRepository errorRepo = FfiBackupRepository(
          api: FfiBackupApi(
            getRecordStats: () async => throw const rust.BridgeError(
              code: 'internal',
              message: '自动备份管理器未初始化',
              retryable: false,
            ),
          ),
        );
        await expectLater(
          errorRepo.getRecordStats(),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'internal')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '自动备份管理器未初始化',
                )
                .having((CoreException e) => e.retryable, 'retryable', isFalse),
          ),
        );
      },
    );

    test(
      'cleanupRecords passes explicit days or null through to Core, maps result and defensive-clamps negatives',
      () async {
        final List<int?> passedDays = <int?>[];
        final FfiBackupRepository repo = FfiBackupRepository(
          api: FfiBackupApi(
            cleanupRecords: ({int? days}) async {
              passedDays.add(days);
              return const rust.BackupCleanupResultDto(
                uploadDeleted: 8,
                downloadDeleted: 4,
                snapshotDeleted: 2,
              );
            },
          ),
        );
        final BackupCleanupResult explicit = await repo.cleanupRecords(
          days: 7,
        );
        expect(explicit.uploadDeleted, 8);
        expect(explicit.downloadDeleted, 4);
        expect(explicit.snapshotDeleted, 2);
        expect(explicit.deletedTotal, 14);
        expect(explicit.isEmpty, isFalse);

        final BackupCleanupResult omitted = await repo.cleanupRecords();
        expect(omitted.deletedTotal, 14);
        expect(passedDays, <int?>[7, null]);

        final BackupCleanupResult maximum = await repo.cleanupRecords(
          days: 36500,
        );
        expect(maximum.deletedTotal, 14);
        expect(passedDays, <int?>[7, null, 36500]);

        final FfiBackupRepository negativeRepo = FfiBackupRepository(
          api: FfiBackupApi(
            cleanupRecords: ({int? days}) async =>
                const rust.BackupCleanupResultDto(
                  uploadDeleted: -5,
                  downloadDeleted: -1,
                  snapshotDeleted: -2,
                ),
          ),
        );
        final BackupCleanupResult clamped = await negativeRepo.cleanupRecords(
          days: 30,
        );
        expect(clamped.uploadDeleted, 0);
        expect(clamped.downloadDeleted, 0);
        expect(clamped.snapshotDeleted, 0);
        expect(clamped.deletedTotal, 0);
        expect(clamped.isEmpty, isTrue);
      },
    );

    test(
      'cleanupRecords rejects days 0/negative locally with invalid_argument and zero FFI calls',
      () async {
        int calls = 0;
        final FfiBackupRepository repo = FfiBackupRepository(
          api: FfiBackupApi(
            cleanupRecords: ({int? days}) async {
              calls++;
              return const rust.BackupCleanupResultDto(
                uploadDeleted: 1,
                downloadDeleted: 1,
                snapshotDeleted: 1,
              );
            },
          ),
        );
        for (final int invalid in <int>[0, -1, -36500]) {
          await expectLater(
            repo.cleanupRecords(days: invalid),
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
                  .having((CoreException e) => e.retryable, 'retryable', isFalse),
            ),
            reason: 'days=$invalid',
          );
        }
        expect(calls, 0);
      },
    );

    test(
      'cleanupRecords preserves BridgeError code/message/retryable from FFI',
      () async {
        final FfiBackupRepository repo = FfiBackupRepository(
          api: FfiBackupApi(
            cleanupRecords: ({int? days}) async => throw const rust.BridgeError(
              code: 'readonly',
              message: '当前核心为只读模式，无法清理记录',
              retryable: false,
            ),
          ),
        );
        await expectLater(
          repo.cleanupRecords(days: 30),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'readonly')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '当前核心为只读模式，无法清理记录',
                )
                .having((CoreException e) => e.retryable, 'retryable', isFalse),
          ),
        );
      },
    );
  });

  group('FakeBackupRepository record stats/cleanup', () {
    test(
      'default stats are 12/5/3; statsGate delays response, override/error/retry work, and calls are counted',
      () async {
        final FakeBackupRepository repo = FakeBackupRepository(
          seedDemo: false,
          latency: Duration.zero,
        );
        final Completer<void> gate = Completer<void>();
        repo.statsGate = gate;
        bool completed = false;
        final Future<BackupRecordStats> pending = repo.getRecordStats().then(
          (BackupRecordStats value) {
            completed = true;
            return value;
          },
        );
        await Future<void>.delayed(Duration.zero);
        expect(repo.statsCalls, 1);
        expect(completed, isFalse);
        gate.complete();
        final BackupRecordStats stats = await pending;
        expect(stats.uploadCount, 12);
        expect(stats.downloadCount, 5);
        expect(stats.snapshotCount, 3);
        expect(stats.total, 20);

        repo.recordStatsOverride = const BackupRecordStats(
          uploadCount: 2,
          downloadCount: 1,
          snapshotCount: 1,
        );
        final BackupRecordStats overridden = await repo.getRecordStats();
        expect(overridden.total, 4);
        expect(repo.recordStats.total, 4);

        repo.recordStatsOverride = null;
        repo.recordStatsError = const CoreException(
          code: 'internal',
          message: '自动备份管理器未初始化',
          retryable: false,
        );
        await expectLater(
          repo.getRecordStats(),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.message,
              'message',
              '自动备份管理器未初始化',
            ),
          ),
        );
        repo.recordStatsError = null;
        final BackupRecordStats recovered = await repo.getRecordStats();
        expect(recovered.total, 20);
        expect(repo.statsCalls, 4);
      },
    );

    test(
      'default cleanup is days-predictable (null -> 30), reduces stats without going negative, leaves completed/incomplete snapshot policy and does not touch configs/tasks',
      () async {
        final FakeBackupRepository repo = FakeBackupRepository(
          latency: Duration.zero,
        );
        final List<BackupConfig> configsBefore = repo.configs;
        final int taskCountBefore = repo.tasksOf('backup-upload').length;

        // Default 30 days: upload ages >30 => 8, download ages >30 => 4,
        // completed snapshot ages >30 => 2 (incomplete snapshot stays).
        final BackupCleanupResult first = await repo.cleanupRecords(days: 30);
        expect(first.uploadDeleted, 8);
        expect(first.downloadDeleted, 4);
        expect(first.snapshotDeleted, 2);
        expect(first.deletedTotal, 14);
        expect(repo.cleanupCalls, 1);
        expect(repo.cleanupDays, <int?>[30]);
        expect(repo.cleanupDaysHistory, <int?>[30]);
        BackupRecordStats stats = await repo.getRecordStats();
        expect(stats.uploadCount, 4);
        expect(stats.downloadCount, 1);
        expect(stats.snapshotCount, 1);
        expect(stats.total, 6);

        // Second 30-day cleanup has no remaining records older than 30 days.
        final BackupCleanupResult second = await repo.cleanupRecords(days: 30);
        expect(second.deletedTotal, 0);
        expect(second.isEmpty, isTrue);
        stats = await repo.getRecordStats();
        expect(stats.uploadCount, 4);
        expect(stats.downloadCount, 1);
        expect(stats.snapshotCount, 1);

        // Omitted days is recorded as null and applies Core's default 30.
        final FakeBackupRepository defaultRepo = FakeBackupRepository(
          seedDemo: false,
          latency: Duration.zero,
        );
        final BackupCleanupResult defaultResult =
            await defaultRepo.cleanupRecords();
        expect(defaultRepo.cleanupDays, <int?>[null]);
        expect(defaultResult.uploadDeleted, 8);
        expect(defaultResult.downloadDeleted, 4);
        expect(defaultResult.snapshotDeleted, 2);
        expect((await defaultRepo.getRecordStats()).total, 6);

        // Day thresholds are strict (older than N days): 90-day-old upload
        // remains for days=90; fresh 1-day record is removed for days=1.
        final FakeBackupRepository thresholdRepo = FakeBackupRepository(
          seedDemo: false,
          latency: Duration.zero,
        );
        final BackupCleanupResult at90 = await thresholdRepo.cleanupRecords(
          days: 90,
        );
        expect(at90.uploadDeleted, 5); // 120,200,365,500,1000
        expect(at90.downloadDeleted, 3); // 100,400,1000
        expect(at90.snapshotDeleted, 2); // completed 120,500
        final FakeBackupRepository dayOneRepo = FakeBackupRepository(
          seedDemo: false,
          latency: Duration.zero,
        );
        final BackupCleanupResult at1 = await dayOneRepo.cleanupRecords(
          days: 1,
        );
        expect(at1.uploadDeleted, 11); // all but age 1
        expect(at1.downloadDeleted, 5);
        expect(at1.snapshotDeleted, 2);
        final BackupRecordStats dayOneLeft = await dayOneRepo.getRecordStats();
        expect(dayOneLeft.uploadCount, 1);
        expect(dayOneLeft.downloadCount, 0);
        expect(dayOneLeft.snapshotCount, 1);

        // Only record stats changed; configs/tasks are untouched.
        expect(repo.configs.length, configsBefore.length);
        expect(repo.configs.first, same(configsBefore.first));
        expect(repo.tasksOf('backup-upload').length, taskCountBefore);
      },
    );

    test(
      'cleanupResultOverride/cleanupDefaultResult control deleted counts, clamp stats, precedence and cleanupDays recording; recordStatsOverride also shrinks',
      () async {
        final FakeBackupRepository repo = FakeBackupRepository(
          seedDemo: false,
          latency: Duration.zero,
        );
        repo.cleanupDefaultResult = const BackupCleanupResult(
          uploadDeleted: 2,
          downloadDeleted: 0,
          snapshotDeleted: 1,
        );
        final BackupCleanupResult first = await repo.cleanupRecords(days: 7);
        expect(first.uploadDeleted, 2);
        expect(first.downloadDeleted, 0);
        expect(first.snapshotDeleted, 1);
        expect((await repo.getRecordStats()).uploadCount, 10);
        expect((await repo.getRecordStats()).downloadCount, 5);
        expect((await repo.getRecordStats()).snapshotCount, 2);

        repo.cleanupResultOverride = const BackupCleanupResult(
          uploadDeleted: 1,
          downloadDeleted: 1,
          snapshotDeleted: 1,
        );
        final BackupCleanupResult second = await repo.cleanupRecords();
        expect(second.deletedTotal, 3);
        expect(repo.cleanupDays, <int?>[7, null]);
        BackupRecordStats stats = await repo.getRecordStats();
        expect(stats.uploadCount, 9);
        expect(stats.downloadCount, 4);
        expect(stats.snapshotCount, 1);

        // Override result larger than current stats clamps to zero.
        repo.cleanupResultOverride = const BackupCleanupResult(
          uploadDeleted: 999,
          downloadDeleted: 999,
          snapshotDeleted: 999,
        );
        final BackupCleanupResult clamped = await repo.cleanupRecords(days: 1);
        expect(clamped.uploadDeleted, 999);
        expect(repo.cleanupDays.last, 1);
        stats = await repo.getRecordStats();
        expect(stats.total, 0);
        expect(stats.uploadCount, 0);
        expect(stats.downloadCount, 0);
        expect(stats.snapshotCount, 0);

        // Explicit recordStatsOverride is returned and reduced by cleanup.
        final FakeBackupRepository overrideRepo = FakeBackupRepository(
          seedDemo: false,
          latency: Duration.zero,
        );
        overrideRepo.recordStatsOverride = const BackupRecordStats(
          uploadCount: 20,
          downloadCount: 10,
          snapshotCount: 5,
        );
        // Default cleanup with an override uses its proportional policy:
        // days>=1000 deletes nothing and keeps one incomplete snapshot.
        final BackupCleanupResult noDelete = await overrideRepo.cleanupRecords(
          days: 1000,
        );
        expect(noDelete.deletedTotal, 0);
        expect(overrideRepo.recordStats.total, 35);
        final BackupCleanupResult overriddenDefault = await overrideRepo
            .cleanupRecords(days: 30);
        expect(overriddenDefault.uploadDeleted, 20);
        expect(overriddenDefault.downloadDeleted, 10);
        expect(overriddenDefault.snapshotDeleted, 4); // one incomplete stays
        expect(overrideRepo.recordStats.uploadCount, 0);
        expect(overrideRepo.recordStats.downloadCount, 0);
        expect(overrideRepo.recordStats.snapshotCount, 1);
      },
    );

    test(
      'non-positive days are rejected locally with invalid_argument, zero cleanupCalls/history/gate/error and no stats change',
      () async {
        final FakeBackupRepository repo = FakeBackupRepository(
          seedDemo: false,
          latency: Duration.zero,
        );
        final Completer<void> gate = Completer<void>();
        repo.cleanupGate = gate;
        repo.cleanupError = const CoreException(
          code: 'readonly',
          message: 'scripted cleanup error should not be reached',
          retryable: false,
        );
        for (final int invalid in <int>[0, -1, -999]) {
          await expectLater(
            repo.cleanupRecords(days: invalid),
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
                  .having((CoreException e) => e.retryable, 'retryable', isFalse),
            ),
            reason: 'days=$invalid',
          );
        }
        // Gate was never awaited and nothing was recorded.
        expect(gate.isCompleted, isFalse);
        expect(repo.cleanupCalls, 0);
        expect(repo.cleanupDays, isEmpty);
        expect((await repo.getRecordStats()).total, 20);
      },
    );

    test(
      'cleanupGate holds call/state, cleanupError propagates after gate without changing stats; success later updates stats',
      () async {
        final FakeBackupRepository repo = FakeBackupRepository(
          seedDemo: false,
          latency: Duration.zero,
        );
        final Completer<void> gate = Completer<void>();
        repo.cleanupGate = gate;
        bool finished = false;
        final Future<BackupCleanupResult> pending = repo
            .cleanupRecords(days: 30)
            .then((BackupCleanupResult value) {
              finished = true;
              return value;
            });
        await Future<void>.delayed(Duration.zero);
        expect(finished, isFalse);
        expect(repo.cleanupCalls, 1);
        expect(repo.cleanupDays, <int?>[30]);
        expect((await repo.getRecordStats()).total, 20);
        gate.complete();
        final BackupCleanupResult first = await pending;
        expect(first.deletedTotal, 14);
        expect(finished, isTrue);
        expect((await repo.getRecordStats()).total, 6);

        repo.cleanupError = const CoreException(
          code: 'readonly',
          message: '备份存储为只读模式，无法清理过期记录',
          retryable: false,
        );
        await expectLater(
          repo.cleanupRecords(days: 30),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'readonly')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '备份存储为只读模式，无法清理过期记录',
                ),
          ),
        );
        expect(repo.cleanupCalls, 2);
        expect(repo.cleanupDays, <int?>[30, 30]);
        expect((await repo.getRecordStats()).total, 6);

        repo.cleanupError = null;
        repo.cleanupGate = null;
        final BackupCleanupResult second = await repo.cleanupRecords(days: 1);
        expect(second.uploadDeleted, 3);
        expect(second.downloadDeleted, 1);
        expect(second.snapshotDeleted, 0); // only incomplete snapshot remains
        expect((await repo.getRecordStats()).total, 2);
      },
    );
  });
}
