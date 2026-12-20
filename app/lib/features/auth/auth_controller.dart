import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../data/repositories.dart';
import '../files/files_controller.dart';
import '../offline/offline_controller.dart';
import '../shares/shares_controller.dart';
import '../transfers/transfers_controller.dart';
import '../transfers/download_batch_selection.dart';
import '../transfers/upload_batch_selection.dart';
import '../transfers/transfer_jobs_controller.dart';
import '../transfers/upload_scan_controller.dart';
import '../backup/backup_controller.dart';
import '../share_sync/share_sync_controller.dart';

/// Session state for the whole app.
///
/// * `AsyncLoading` → the gate shows a branded loading view.
/// * `AsyncError` → the gate shows Core's message with a retry button that
///   invalidates this provider.
/// * `AsyncData(null)` → nobody is signed in: the gate shows [LoginPage].
/// * `AsyncData(user)` → authenticated: the gate shows the routed app shell.
final authControllerProvider = AsyncNotifierProvider<AuthController, AuthUser?>(
  AuthController.new,
);

/// Convenience read-only projection for widgets inside the shell (sidebar,
/// settings account section, etc.). They never see loading/error states
/// because the gate only mounts the shell once a user is authenticated.
final authUserProvider = Provider<AuthUser?>(
  (Ref ref) => ref.watch(authControllerProvider).value,
);

/// One-shot notice shown inside the shell after authentication, e.g. Core's
/// 「未预热 / 预热失败」 cookie-login warning. Cleared on logout / next login
/// or when the user dismisses the notice bar.
final authNoticeProvider = NotifierProvider<AuthNoticeController, String?>(
  AuthNoticeController.new,
);

class AuthNoticeController extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? notice) {
    final String? next = switch (notice?.trim()) {
      final String value when value.isNotEmpty => value,
      _ => null,
    };
    if (state != next) state = next;
  }

  void clear() {
    if (state != null) state = null;
  }
}

/// Whether a cookie-login message is a warm-up warning that should be shown
/// prominently after entering the workspace.
bool isWarmupWarningMessage(String? message) {
  if (message == null) return false;
  return message.contains('未预热') || message.contains('预热失败');
}

/// Human-readable text for an auth failure: Core's message when available,
/// otherwise the localized generic error.
String authErrorText(Object? error, AppStrings s) {
  if (error is CoreException) {
    final String message = error.message.trim();
    if (message.isNotEmpty) return message;
  }
  return s.genericError;
}

class AuthController extends AsyncNotifier<AuthUser?> {
  AuthRepository get _repository => ref.read(authRepositoryProvider);

  @override
  Future<AuthUser?> build() {
    return ref.watch(authRepositoryProvider).currentUser();
  }

  /// Starts a QR login session. Errors propagate to the QR panel to display.
  Future<QrLoginSession> startQrLogin() {
    return _repository.startQrLogin();
  }

  /// Polls a QR session; on success stores the user so the gate swaps to the
  /// app shell. Returns the (possibly enriched) status to the QR panel.
  Future<QrLoginStatus> pollQrLogin(
    String sign, {
    bool addAccount = false,
  }) async {
    final QrLoginStatus status = await _repository.pollQrLogin(
      sign,
      addAccount: addAccount,
    );
    if (status.state != QrLoginState.success) return status;

    AuthUser? user = status.user;
    user ??= await _repository.currentUser();
    if (user == null) {
      throw const CoreException(
        code: 'auth_failed',
        message: '登录成功但未获取到账号信息，请重试。',
        retryable: true,
      );
    }
    if (!ref.mounted) return status;
    _setAuthenticated(user);
    return QrLoginStatus(
      state: QrLoginState.success,
      user: user,
      reason: status.reason,
    );
  }

  /// Logs in with a browser Cookie string. Failures throw [CoreException] to
  /// the login form without putting the gate into an error state.
  Future<CookieLoginResult> loginWithCookies(String cookies) async {
    final CookieLoginResult result = await _repository.loginWithCookies(
      cookies,
    );
    if (!ref.mounted) return result;
    _setAuthenticated(result.user);
    final String? message = result.message?.trim();
    if (isWarmupWarningMessage(message)) {
      ref.read(authNoticeProvider.notifier).set(message);
    }
    return result;
  }

  /// Lists accounts persisted by Core for the account manager sheet.
  Future<List<AuthUser>> listAccountsForSwitch() {
    return _repository.listAccountsForSwitch();
  }

  /// Switches the active account to [uid].
  ///
  /// The local state stays untouched until Core accepts the switch and the new
  /// current user has been read back, so a rejected switch (stale session /
  /// network failure / unavailable account) leaves the original account,
  /// files and transfer lists intact and lets the caller show Core's message.
  /// On success every per-account repository is rebuilt and all file /
  /// transfer controllers are invalidated; the returned user is the fresh
  /// active account.
  Future<AuthUser> switchAccount(String uid) async {
    await _repository.switchAccount(uid);
    final AuthUser? user = await _repository.currentUser();
    if (user == null) {
      throw const CoreException(
        code: 'auth_failed',
        message: '切换账号后未获取到账号信息，请重试。',
        retryable: true,
      );
    }
    if (!ref.mounted) return user;
    ref.read(authNoticeProvider.notifier).clear();
    _refreshDataCaches();
    state = AsyncData<AuthUser?>(user);
    return user;
  }

  /// Deletes [uid] from Core's persisted accounts.
  ///
  /// A `conflict` error (running tasks) propagates unchanged so the sheet can
  /// ask for confirmation and retry with `force: true`. Deleting the active
  /// account may make Core activate another saved account or leave nobody
  /// signed in; in that case the current user is re-read and caches are reset
  /// (nobody signed in → the app gate falls back to the login page).
  Future<void> deleteAccount(String uid, {bool force = false}) async {
    await _repository.deleteAccount(uid, force: force);
    final AuthUser? before = state.value;
    final AuthUser? current = await _repository.currentUser();
    if (!ref.mounted) return;
    final bool activeChanged =
        before?.uid == uid || before?.uid != current?.uid;
    if (current == null) {
      ref.read(authNoticeProvider.notifier).clear();
    }
    if (activeChanged) {
      _refreshDataCaches();
      state = AsyncData<AuthUser?>(current);
    }
  }

  /// Reconciles local auth state with Core after an external flow such as the
  /// add-account login page. Login success already updates state and caches via
  /// [_setAuthenticated]; this confirms Core's actual active account and
  /// refreshes data caches if it differs (also covers same active UID switches
  /// performed outside the app).
  Future<AuthUser?> reconcileAfterExternalAuth() async {
    final AuthUser? previous = state.value;
    final AuthUser? current = await _repository.currentUser();
    if (!ref.mounted) return current;
    if (previous?.uid != current?.uid) {
      if (current == null) {
        ref.read(authNoticeProvider.notifier).clear();
      }
      _refreshDataCaches();
      state = AsyncData<AuthUser?>(current);
    }
    return current;
  }

  /// Signs out, clears cached data state and returns the gate to the login
  /// page. Errors propagate so the settings card can surface Core's message.
  Future<void> logout() async {
    await _repository.logout();
    if (!ref.mounted) return;
    ref.read(authNoticeProvider.notifier).clear();
    _refreshDataCaches();
    state = const AsyncData<AuthUser?>(null);
  }

  void _setAuthenticated(AuthUser user) {
    ref.read(authNoticeProvider.notifier).clear();
    _refreshDataCaches();
    state = AsyncData<AuthUser?>(user);
  }

  /// Drops all per-account in-memory data on login / account switch / active
  /// account deletion / logout.
  ///
  /// The file, transfer and offline repositories are invalidated first: real builds
  /// override them with factories, so this discards the old
  /// `FfiFilesRepository` (including its fs_id↔path cache) and the old
  /// `FfiTransfersRepository` instance and creates fresh ones for the new
  /// session (plus `FfiOfflineRepository` and `FfiShareRepository`, which have
  /// no cross-account cache of their own).
  /// Then the files controller (reset to the root folder with an empty listing
  /// + loading state), both transfer list controllers, the offline task
  /// controller and the issued-shares controller are invalidated so nothing
  /// from the previous account can linger in the UI. The shared Core event
  /// feed stays alive with the active controllers.
  void _refreshDataCaches() {
    ref.invalidate(filesRepositoryProvider);
    ref.invalidate(transfersRepositoryProvider);
    ref.invalidate(offlineRepositoryProvider);
    ref.invalidate(shareRepositoryProvider);
    ref.invalidate(filesControllerProvider);
    ref.invalidate(transferListProvider(TransferKind.download));
    ref.invalidate(transferListProvider(TransferKind.upload));
    ref.invalidate(uploadBatchSelectionProvider);
    ref.invalidate(uploadBatchBusyProvider);
    ref.invalidate(downloadBatchSelectionProvider);
    ref.invalidate(downloadBatchBusyProvider);
    ref.invalidate(offlineTasksProvider);
    ref.invalidate(sharesProvider);
    ref.invalidate(uploadScansProvider);
    ref.invalidate(transferRepositoryProvider);
    ref.invalidate(transferJobsProvider);
    ref.invalidate(backupRepositoryProvider);
    ref.invalidate(backupManagerStatusProvider);
    ref.invalidate(backupEncryptionStatusProvider);
    ref.invalidate(backupConfigsProvider);
    ref.invalidate(backupTasksProvider);
    ref.invalidate(backupRecordStatsProvider);
    ref.invalidate(shareSyncRepositoryProvider);
    ref.invalidate(shareSyncSubscriptionsProvider);
  }
}
