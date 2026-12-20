import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app/app.dart';
import 'core/desktop/desktop_notifications.dart';
import 'core/desktop/desktop_notifications_bridge.dart';
import 'core/desktop/desktop_providers.dart';
import 'core/desktop/desktop_shell_controller.dart';
import 'core/desktop/desktop_tray_labels.dart';
import 'core/desktop/global_hotkey.dart';
import 'core/desktop/global_hotkey_bridge.dart';
import 'core/desktop/taskbar_progress.dart';
import 'core/desktop/taskbar_progress_bridge.dart';
import 'core/desktop/window_state.dart';
import 'core/desktop/windows_desktop_platform.dart';
import 'core/desktop/windows_local_notifications.dart';
import 'core/desktop/windows_single_instance.dart';
import 'core/desktop/windows_taskbar_progress.dart';
import 'core/settings/app_preferences.dart';
import 'core/settings/preferences_controller.dart';
import 'core/settings/settings_store.dart';
import 'core/storage/android_storage.dart';
import 'core/storage/android_storage_controller.dart';
import 'data/core_events.dart';
import 'data/ffi/ffi_auth_repository.dart';
import 'data/ffi/ffi_backup_repository.dart';
import 'data/ffi/ffi_core_status_repository.dart';
import 'data/ffi/ffi_core_events_source.dart';
import 'data/ffi/ffi_files_repository.dart';
import 'data/ffi/ffi_offline_repository.dart';
import 'data/ffi/ffi_share_repository.dart';
import 'data/ffi/ffi_share_sync_repository.dart';
import 'data/ffi/ffi_settings_repository.dart';
import 'data/ffi/ffi_system_repository.dart';
import 'data/ffi/ffi_transfer_repository.dart';
import 'data/ffi/ffi_transfers_repository.dart';
import 'data/providers.dart';
import 'data/repositories.dart';
import 'src/rust/api/core_api.dart' as rust;
import 'src/rust/frb_generated.dart';

/// Real native folder picker used only on Windows desktop (see the provider
/// override in `main`). Returns null on cancel; exceptions are intentionally
/// allowed to propagate so the settings UI can show its localized SnackBar
/// and keep the previous input value.
Future<String?> _pickDownloadDirectoryOnWindows() async {
  // file_picker 13 exposes static `pickDirectory` (returns a Uri); the old
  // `FilePicker.platform.getDirectoryPath` API is deprecated. We only invoke
  // this on Windows, where the returned Uri is a `file:` path that converts
  // losslessly to the native filesystem path Core expects.
  final Uri? uri = await FilePicker.pickDirectory(dialogTitle: '选择下载目录');
  if (uri == null) return null;
  return uri.toFilePath();
}

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  // Windows desktop shell (tray/window/startup/single instance). The native
  // plugins are only touched here and inside WindowsDesktopPlatform's async
  // methods: Android launches skip this block entirely, and importing this
  // file never calls a platform channel.
  DesktopShellController? desktop;
  if (!kIsWeb && Platform.isWindows) {
    final DesktopShellController controller = DesktopShellController(
      desktopPlatform: WindowsDesktopPlatform(),
      windowStateStore: FileWindowStateStore(),
      log: debugPrint,
    );
    // Decide single-instance BEFORE loading preferences or creating any
    // window/tray state: a second launch just notifies the primary instance
    // and returns here without creating a tray icon or running the app.
    final SingleInstanceOutcome outcome = await WindowsSingleInstanceGate()
        .acquire(
          arguments: args,
          onActivated: (List<String> arguments) =>
              controller.handleSecondInstance(arguments),
        );
    if (outcome != SingleInstanceOutcome.primary) {
      // The handshake already asked the primary instance to show its window.
      // Simply returning from main() is not enough on Windows (the runner's
      // message loop keeps the process alive), so end this short-lived second
      // process immediately — no window, tray, preferences or Core were set up.
      exit(0);
    }
    desktop = controller;
  }

  // Load UI preferences (theme, language, desktop preferences) before the
  // first frame. The store degrades to defaults if the platform directory is
  // unavailable. On Windows this is %APPDATA%\com.baidupcs\BaiduPCS\.
  final SettingsStore store = FileSettingsStore();
  final AppPreferences preferences = await store.load();

  if (desktop != null) {
    final DesktopShellController shell = desktop;
    shell.setCloseToTray(preferences.closeToTray);
    try {
      // Restore the remembered window placement, create the hidden-tray
      // window + tray icon/menu, then make the current-user startup entry
      // match the persisted preference.
      await shell.initialize(
        trayLabels: desktopTrayLabelsFor(
          preferences.locale,
          systemLocale: PlatformDispatcher.instance.locale,
        ),
      );
      await shell.syncAutoStart(preferences.launchAtStartup);
    } catch (error) {
      // The Flutter window still works (the runner shows it after the first
      // frame); simply fall back to a plain window without desktop extras.
      debugPrint('[desktop] shell initialization failed: $error');
      await shell.dispose();
      desktop = null;
    }
  }

  // Boot the in-process Rust Core before the first frame. The repository
  // reports initializing → connected / error through CoreStatusRepository;
  // the shell renders that state as a non-blocking status banner.
  final ({
    CoreStatusRepository status,
    bool available,
    String? homeDirectory,
  }) core =
      await _bootstrapCore();

  // Taskbar progress only exists for a real Windows desktop shell backed by
  // the real Core (never for the demo/fake fallback). It shares the taskbar
  // controller with DesktopShellController so quitting clears the overlay.
  TaskbarProgressController? taskbarProgress;
  if (desktop != null && core.available) {
    taskbarProgress = TaskbarProgressController(
      platformService: WindowsTaskbarProgressService(),
      onLog: debugPrint,
    );
    desktop.attachTaskbarProgress(taskbarProgress);
  }

  // Native Windows Toast notifications only for a real Windows desktop shell
  // backed by the real Core. The platform object is lazy: no `LocalNotifier`
  // setup/channel call happens here or at startup; setup runs on the first
  // terminal task event after the authenticated shell has mounted (and only
  // when the persisted notification preference is on). Demo/Core-unavailable
  // fallback and non-Windows platforms get null → no listener, no toast code.
  DesktopNotificationPlatform? desktopNotifications;
  if (desktop != null && core.available) {
    desktopNotifications = WindowsLocalNotificationPlatform();
  }

  // System-wide Ctrl+Alt+Shift+B show/hide hotkey. Only real Windows desktop
  // shell + real Core get the runner channel; constructing the platform merely
  // installs the Dart callback handler. The controller is created at the app
  // root (BaiduPcsApp) so it stays alive across logout/login; it registers the
  // OS hotkey only when the persisted opt-in preference is true (default off).
  GlobalHotkeyPlatform? globalHotkeyPlatform;
  if (desktop != null && core.available) {
    globalHotkeyPlatform = MethodChannelGlobalHotkeyPlatform();
  }

  runApp(
    ProviderScope(
      overrides: [
        settingsStoreProvider.overrideWithValue(store),
        initialPreferencesProvider.overrideWithValue(preferences),
        coreStatusRepositoryProvider.overrideWithValue(core.status),
        coreHomeDirectoryProvider.overrideWithValue(core.homeDirectory),
        // Null on Android/web/tests or when desktop initialization failed;
        // the settings page hides the desktop section when no controller is
        // present.
        desktopShellControllerProvider.overrideWithValue(desktop),
        // Null on Android/web/tests, the demo fallback or when the desktop
        // shell failed to initialize: the taskbar bridge then does nothing.
        taskbarProgressControllerProvider.overrideWithValue(taskbarProgress),
        // Null on Android/web/tests, the demo fallback or a failed desktop/Core
        // startup: no notification listener is created and no native setup is
        // attempted. The authenticated AppShell only mounts the bridge later.
        desktopNotificationPlatformProvider.overrideWithValue(
          desktopNotifications,
        ),
        // Null on Android/web/tests, the demo fallback or a failed desktop/Core
        // startup: no global hotkey channel handler/register call is made.
        globalHotkeyPlatformProvider.overrideWithValue(globalHotkeyPlatform),
        // Real Core available: use FFI auth/data repositories and hide all
        // demo UI. Bridge or Core init failure: keep the error banner + fake
        // auth/data fallback (the fake starts signed in as the demo account).
        demoDataEnabledProvider.overrideWithValue(!core.available),
        if (core.available)
          authRepositoryProvider.overrideWithValue(FfiAuthRepository()),
        // Event-driven auto refresh is enabled only with the real Core; the
        // default (null source) keeps widget/demo mode free of native streams.
        if (core.available)
          coreEventsSourceProvider.overrideWithValue(
            const FfiCoreEventsSource(),
          ),
        // Factories (not overrideWithValue): AuthController invalidates these
        // providers after account switch / login / active-account deletion /
        // logout so each session gets a fresh FfiFilesRepository (its in-memory
        // fs_id↔path cache must never leak across accounts) and a fresh
        // FfiTransfersRepository.
        if (core.available)
          filesRepositoryProvider.overrideWith(
            (Ref ref) => FfiFilesRepository(),
          ),
        if (core.available)
          transfersRepositoryProvider.overrideWith(
            (Ref ref) => FfiTransfersRepository(),
          ),
        // Offline-download tasks are strictly scoped to the active account;
        // a factory override lets AuthController invalidate the repository and
        // controller on account switch / login / logout so no old tasks show.
        if (core.available)
          offlineRepositoryProvider.overrideWith(
            (Ref ref) => FfiOfflineRepository(),
          ),
        // Issued shares are scoped to the active account too: a factory
        // override lets AuthController invalidate repository + list controller
        // on account switch / login / logout.
        if (core.available)
          shareRepositoryProvider.overrideWith(
            (Ref ref) => FfiShareRepository(),
          ),
        // Real Core only: transfer & storage settings are read/written as the
        // complete AppConfig JSON. Demo/fallback mode leaves the provider null
        // so the settings section stays hidden.
        if (core.available)
          settingsRepositoryProvider.overrideWith(
            (Ref ref) => FfiSettingsRepository(),
          ),
        // Android public Download/BaiduPCS default-dir bootstrap: only real
        // Core + Android get the config API/platform. Demo/fallback/non-Android
        // never touch the channel or migrate config.
        if (core.available)
          androidStorageConfigApiProvider.overrideWithValue(
            FfiAndroidStorageConfigApi(),
          ),
        // Native folder picker for real Windows desktop and Android + Core.
        // Other platforms keep the default null provider (manual path entry).
        if (core.available && !kIsWeb && Platform.isWindows)
          downloadDirectoryPickerProvider.overrideWithValue(
            _pickDownloadDirectoryOnWindows,
          ),
        if (core.available && !kIsWeb && Platform.isAndroid) ...[
          androidStorageEnabledProvider.overrideWithValue(true),
          androidStoragePlatformProvider.overrideWithValue(
            const MethodChannelAndroidStoragePlatform(),
          ),
          downloadDirectoryPickerProvider.overrideWith((Ref ref) {
            final AndroidStoragePlatform platform = ref.watch(
              androidStoragePlatformProvider,
            );
            return () => pickAndroidDownloadDirectory(platform);
          }),
        ],
        // Share-link transfer jobs are scoped to the active account session;
        // a factory override lets AuthController rebuild repository + jobs.
        if (core.available)
          transferRepositoryProvider.overrideWith(
            (Ref ref) => FfiTransferRepository(),
          ),
        // Auto-backup configs/tasks are scoped by owner_uid; a factory override
        // lets AuthController rebuild repository + page providers per account.
        if (core.available)
          backupRepositoryProvider.overrideWith(
            (Ref ref) => FfiBackupRepository(),
          ),
        // Share-sync subscriptions are scoped per owner_uid; a factory lets
        // AuthController rebuild repository + page providers on account change.
        if (core.available)
          shareSyncRepositoryProvider.overrideWith(
            (Ref ref) => FfiShareSyncRepository(),
          ),
        // Host file-manager integration is a desktop capability; real Core
        // returns unsupported on Android/headless hosts so the UI hides it.
        if (core.available)
          systemRepositoryProvider.overrideWithValue(FfiSystemRepository()),
      ],
      child: const BaiduPcsApp(),
    ),
  );
}

/// Loads the Rust bridge library, initializes Core and creates the FFI-backed
/// status repository.
///
/// `available` is true once the bridge library is loaded, the Core home
/// directory prepared and `initCore` succeeded. Awaiting `initCore` here makes
/// sure the auth gate's first `getCurrentUser()` call never races Core startup
/// (a fresh data directory then cleanly yields `not_authenticated` → login
/// page). Failures are surfaced as an unavailable status repository instead of
/// crashing the UI, so the user still gets the error banner and auth/data fall
/// back to the in-memory demo Core. `FfiCoreStatusRepository` calls `initCore`
/// again; Core's init is idempotent while alive.
Future<({CoreStatusRepository status, bool available, String? homeDirectory})>
_bootstrapCore() async {
  try {
    await RustLib.init();
    final Directory support = await getApplicationSupportDirectory();
    final String home = p.join(support.path, 'core');
    await Directory(home).create(recursive: true);
    await rust.initCore(homeDir: home);
    return (
      status: FfiCoreStatusRepository(homeDir: home),
      available: true,
      homeDirectory: home,
    );
  } catch (error) {
    final String detail = error is rust.BridgeError
        ? '${error.message}（${error.code}）'
        : '$error';
    return (
      status: FfiCoreStatusRepository.unavailable('Rust Core 加载失败：$detail'),
      available: false,
      homeDirectory: null,
    );
  }
}
