import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/utils/app_clipboard.dart';
import 'demo_scenario.dart';
import 'fake_auth_repository.dart';
import 'fake_backend.dart';
import 'fake_backup_repository.dart';
import 'fake_share_sync_repository.dart';
import 'fake_offline_repository.dart';
import 'fake_repositories.dart';
import 'fake_share_repository.dart';
import 'fake_transfer_repository.dart';
import 'models.dart';
import 'repositories.dart';
import 'system_repository.dart';

// -----------------------------------------------------------------------------
// Demo scenario & fake Core wiring
// -----------------------------------------------------------------------------

/// Whether file & transfer repositories are backed by the in-memory demo Core.
///
/// Defaults to `true` so widget tests exercise the fake Core. `main()` flips it
/// to `false` when the real Rust Core loaded successfully, overriding the two
/// data repository providers with FFI implementations at the same time.
final demoDataEnabledProvider = Provider<bool>((Ref ref) => true);

// -----------------------------------------------------------------------------
// Authentication
// -----------------------------------------------------------------------------

/// Authentication repository. Defaults to the in-memory fake (already signed
/// in as the demo account) so widget tests and demo mode keep their existing
/// flows. Once the Rust auth bindings are generated, `main()` overrides this
/// with `FfiAuthRepository` when the real Core is available.
final authRepositoryProvider = Provider<AuthRepository>(
  (Ref ref) => FakeAuthRepository(),
);

final demoScenarioProvider =
    NotifierProvider<DemoScenarioController, DemoScenario>(
      DemoScenarioController.new,
    );

class DemoScenarioController extends Notifier<DemoScenario> {
  @override
  DemoScenario build() => DemoScenario.normal;

  void select(DemoScenario scenario) {
    if (state != scenario) state = scenario;
  }
}

/// In-memory latency for repository calls. Tests override these with
/// `Duration.zero`; production defaults keep skeleton states observable.
final fakeLatencyProvider = Provider<Duration>(
  (Ref ref) => const Duration(milliseconds: 420),
);

final fakeStatusDelayProvider = Provider<Duration>(
  (Ref ref) => const Duration(milliseconds: 1100),
);

/// The fake Core instance for the active demo scenario. Changing the scenario
/// rebuilds this provider, so file and transfer repositories (and the
/// controllers watching them) reload from a fresh seed.
final fakeBackendProvider = Provider<FakeBackend>((Ref ref) {
  return FakeBackend(
    scenario: ref.watch(demoScenarioProvider),
    latency: ref.watch(fakeLatencyProvider),
  );
});

final coreStatusRepositoryProvider = Provider<CoreStatusRepository>((Ref ref) {
  final Duration delay = ref.watch(fakeStatusDelayProvider);
  final FakeCoreStatusRepository repository = FakeCoreStatusRepository(
    initialDelay: delay,
    reconnectDelay: delay,
  );
  ref.onDispose(repository.dispose);
  return repository;
});

/// In-memory default (widget tests and FFI-unavailable fallback). When the real
/// Core boots, `main()` overrides this with an `FfiFilesRepository` and flips
/// [demoDataEnabledProvider] to false.
final filesRepositoryProvider = Provider<FilesRepository>(
  (Ref ref) => FakeFilesRepository(ref.watch(fakeBackendProvider)),
);

/// In-memory default (widget tests and FFI-unavailable fallback). When the real
/// Core boots, `main()` overrides this with an `FfiTransfersRepository` and
/// flips [demoDataEnabledProvider] to false.
final transfersRepositoryProvider = Provider<TransfersRepository>(
  (Ref ref) => FakeTransfersRepository(ref.watch(fakeBackendProvider)),
);

/// Offline-download tasks for the active account.
///
/// Defaults to the in-memory fake (demo tasks with every user-facing status).
/// `main()` overrides it with a factory producing `FfiOfflineRepository` when
/// the real Core is available; `AuthController` invalidates it together with
/// `offlineTasksProvider` on account switch / login / logout so old-account
/// tasks never remain on screen.
final offlineRepositoryProvider = Provider<OfflineRepository>((Ref ref) {
  return FakeOfflineRepository(latency: ref.watch(fakeLatencyProvider));
});

/// Issued-share repository for the active account.
///
/// Defaults to the in-memory fake (demo share records); `main()` overrides it
/// with a factory producing `FfiShareRepository` when the real Core is
/// available. `AuthController` invalidates both this provider and the share
/// list controller on account switch / login / logout.
final shareRepositoryProvider = Provider<ShareRepository>((Ref ref) {
  return FakeShareRepository(latency: ref.watch(fakeLatencyProvider));
});

/// Clipboard abstraction used by share copy actions; override in tests.
final appClipboardProvider = Provider<AppClipboard>(
  (Ref ref) => const SystemAppClipboard(),
);

// -----------------------------------------------------------------------------
// Core lifecycle status
// -----------------------------------------------------------------------------

final coreStatusProvider = NotifierProvider<CoreStatusController, CoreStatus>(
  CoreStatusController.new,
);

/// Core home directory (`<app support>/core`) for the real Rust Core; null in
/// demo/tests. `main()` overrides this with the bootstrapped home so Android
/// storage migration can recognize old `<home>/downloads` defaults.
final coreHomeDirectoryProvider = Provider<String?>((Ref ref) => null);

/// Mirrors the repository's lifecycle stream. The banner and any other
/// consumer watch this provider instead of talking to FFI directly.
class CoreStatusController extends Notifier<CoreStatus> {
  @override
  CoreStatus build() {
    final CoreStatusRepository repository = ref.watch(
      coreStatusRepositoryProvider,
    );
    final StreamSubscription<CoreStatus> subscription = repository
        .watch()
        .listen((CoreStatus status) {
          if (ref.mounted) state = status;
        });
    ref.onDispose(subscription.cancel);
    return repository.current;
  }

  Future<void> reconnect() =>
      ref.read(coreStatusRepositoryProvider).reconnect();
}

/// Transfer & storage config repository. Defaults to null so demo fallback
/// mode and existing widget tests keep the section hidden; `main()` overrides
/// it with an `FfiSettingsRepository` factory only when Core is available.
final settingsRepositoryProvider = Provider<SettingsRepository?>(
  (Ref ref) => null,
);

/// Injectable native directory picker for the settings download-dir field.
///
/// A non-null callback makes the "Choose folder…" button appear next to the
/// directory input. Default null (tests/demo/Android/Linux/other platforms)
/// hides the button and keeps manual path entry + Core validation.
///
/// `main()` overrides this with `FilePicker.platform.getDirectoryPath` only on
/// real Windows desktop builds with Core available. The picker returns the
/// selected filesystem path, or null when the user cancels; thrown errors are
/// caught by the UI and reported with a SnackBar while keeping the input.
typedef DownloadDirectoryPicker = Future<String?> Function();

final downloadDirectoryPickerProvider = Provider<DownloadDirectoryPicker?>(
  (Ref ref) => null,
);

/// Share-link transfer jobs repository. Defaults to the in-memory fake so
/// demo mode/widget tests work; `main()` overrides with an FFI-backed factory
/// when the real Core is available. AuthController invalidates this provider
/// and `transferJobsProvider` on account changes.
final transferRepositoryProvider = Provider<TransferRepository>(
  (Ref ref) => FakeTransferRepository(latency: ref.watch(fakeLatencyProvider)),
);

/// Auto-backup configs/tasks repository. Defaults to in-memory demo data;
/// `main()` overrides with an FFI factory when real Core is available.
/// AuthController invalidates this provider plus all backup page providers on
/// account switch / login / logout so configs and tasks never leak across UIDs.
final backupRepositoryProvider = Provider<BackupRepository>(
  (Ref ref) => FakeBackupRepository(latency: ref.watch(fakeLatencyProvider)),
);

/// Share-link subscription sync repository. Defaults to demo fake data;
/// `main()` overrides with an FFI factory when real Core is available.
/// AuthController invalidates this and every share-sync page provider so
/// subscriptions/runs/subtasks never leak across accounts.
final shareSyncRepositoryProvider = Provider<ShareSyncRepository>(
  (Ref ref) => FakeShareSyncRepository(latency: ref.watch(fakeLatencyProvider)),
);

/// Host system integration (reveal local file/folder in the OS file manager).
/// Defaults to an unsupported fake so demo mode/tests never launch a real file
/// manager; [main] overrides with [FfiSystemRepository] when Core is available.
/// Capability is a host constant and not tied to the signed-in account.
final systemRepositoryProvider = Provider<SystemRepository>(
  (Ref ref) => FakeSystemRepository(latency: ref.watch(fakeLatencyProvider)),
);
