import 'models.dart';
import 'repositories.dart';

/// Default demo account. Existing widget tests and demo flows start signed in
/// as this user so files / transfers keep their previous behaviour.
const AuthUser demoAuthUser = AuthUser(
  uid: '100001',
  username: 'baidupcs_demo',
  nickname: '示例账号',
  vipType: 1,
  vipLevel: 2,
  totalSpace: 2199023255552, // 2 TiB
  usedSpace: 414409359360, // ~386 GiB
  loginTime: 1765724400,
);

/// A deterministic, QR-like 264×264 PNG (base64) used by the fake repository.
/// It is decorative only — it does not encode a scannable login URL.
const String fakeQrImageBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAQgAAAEICAIAAAAslP2oAAAEWElEQVR42u3dwY3UQBCG0X8RKZAAgRA8gZAAQZgzh5Ww1EVV2e+dYZjxzqdeuWj3x3VdAf72xSUAYYAwQBggDBAGCAOEAcIAYYAwQBggDBAGIAz43Ne7f+Hb9x8rPtjvXz+PvP/PXqfLZ+//7uet/vNbvg9WDBAGCAOEAcIAYYAwII+aY2TY/f5Tc4m7r9N1v7/r/T/1+2DFAGGAMEAYIAwQBggD8oo5RorvK1ffFz/1+tM+7925R/V8Y8v3wYoBwgBhgDBAGCAMEAbkFXOMaU7t3+h6ztK0fR1WDBAGCAMQBggDhAHCgJhj5KnnadzdF9G1f8OKAQgDhAHCAGGAMEAYkAfOMZ56X/zUOdldz7nq+rls+T5YMUAYIAwQBggDhAHCgDxqjuF5RGl9Lta0ucf274MVA4QBwgBhgDBAGCAMGOHjui5XIX3nbJyaJ1T/eSsGIAwQBggDhAHCAGFAFuzH6Pp/9tX346ufB9V13sW0eUXXfo+7r2/FAGGAMEAYIAwQBggD8or9GKfmHl1ziS3Pg+q6/tPmSKdex4oBwgBhgDBAGCAMEAZk5RzjqfsxnnoexbR9DlvmP1YMEAYIA4QBwgBhgDAgj9qPsf18hmlzgC3Xs+uckOq5ihUDhAHCAGGAMEAYIAzIo87H2D5/6DrXomu/R4r3yWzfl2LFAGGAMEAYIAwQBggDsnKOkaZ9Ghk2N5h2XkT1Podp53VUv38rBggDhAHCAGGAMEAYkJVzjFPzh2n//z5N+xOmXc9p85bq62bFAGGAMEAYIAwQBggD8ornSqVp/0bXvKL6PIfq+cNTzz9xPgb4VQqEAcIAYYAwQBgQ53xnznOlMuw86e3nbVfPK7bsw7FigDBAGCAMEAYIA4QBedQco+u86rfNQ6btx+h6HlT157VigDBAGCAMEAYIA4QBedRzpbrmCdVzg65zJ6rnP2k6J6T6+3Pq52XFAGGAMEAYIAwQBggDsnI/Rtc+h2mq5wNd+0C27MNxPgb4VQqEAcIAYYAwQBgQ+zHy/++vb3ke1Pb5QPW/W/3+q8/fsGKAMEAYIAwQBggDhAFZOcdI8X39Lfs0tpzz0DWH2TJvsWKAMEAYIAwQBggDhAF5xfkYWT5nOHVuRtf+gS0/x7uft/rcFSsGCAOEAcIAYYAwQBiQV+zH6NpXsGWecOq++5bnbnXNZ6wYIAwQBggDhAHCAGFAzDHyvHPBq/dvbD+vo3oeMm2+YcUAYYAwQBggDBAGCAPyijnGNF3nT2fYuRbTzvGYdr64FQOEAcIAYYAwQBggDIg5RvaeY119PkP1/fvq69B1vrtzvsGvUiAMEAYIA4QBwoCYY2T+/oQ07UM49Ryqrn0Ld69D17zCigHCAGGAMEAYIAwQBsQcI3P2J2TJ85ey5HlZp+Yq1fMcz5UCv0qBMEAYIAwQBggDXu3jui5XAawYIAwQBggDhAHCAGGAMEAYIAwQBggDhAEIA4QB/+4P0fFKnh3OcCEAAAAASUVORK5CYII=';

const List<QrLoginStatus> _defaultQrSequence = <QrLoginStatus>[
  QrLoginStatus(state: QrLoginState.waiting),
  QrLoginStatus(state: QrLoginState.scanned),
  QrLoginStatus(state: QrLoginState.success),
];

/// In-memory [AuthRepository] for widget tests and demo mode.
///
/// * Starts signed in as [demoAuthUser] unless `initialUser: null` is passed.
/// * QR polling walks a scripted [qrSequence] (one status per poll, the last
///   status repeats). The sequence is not reset by [startQrLogin], so a refresh
///   after `expired` can be scripted as `[expired, success]`.
/// * Optional latency / poll delay make loading and non-overlapping polling
///   observable in tests; all counters are exposed for assertions.
class FakeAuthRepository implements AuthRepository {
  FakeAuthRepository({
    AuthUser? initialUser = demoAuthUser,
    List<AuthUser> additionalAccounts = const <AuthUser>[],
    AuthUser? loginUser,
    this.cookieUser,
    List<QrLoginStatus>? qrSequence,
    this.qrImageBase64 = fakeQrImageBase64,
    this.qrCodeUrl = 'https://pan.baidu.com/',
    this.latency = Duration.zero,
    this.qrPollDelay = Duration.zero,
    this.cookieLoginMessage,
    this.cookieLoginError,
    this.currentUserError,
    this.startQrError,
    this.qrPollError,
    this.switchAccountError,
    this.deleteAccountError,
    this.listAccountsError,
    this.switchDelay = Duration.zero,
    this.deleteDelay = Duration.zero,
    Set<String> runningTaskAccountUids = const <String>{},
  }) : _loginUser = loginUser ?? initialUser ?? demoAuthUser,
       _accounts = <AuthUser>[?initialUser, ...additionalAccounts],
       _activeUid = initialUser?.uid,
       _qrSequence = qrSequence ?? _defaultQrSequence,
       runningTaskAccountUids = <String>{...runningTaskAccountUids};

  /// Account returned by a successful QR / Cookie login when the scripted
  /// status does not carry a user of its own.
  final AuthUser _loginUser;
  final AuthUser? cookieUser;
  final List<AuthUser> _accounts;
  String? _activeUid;
  final List<QrLoginStatus> _qrSequence;

  final String qrImageBase64;
  final String qrCodeUrl;

  /// Simulated latency for currentUser / startQrLogin / loginWithCookies /
  /// logout / account operations.
  final Duration latency;

  /// Extra latency applied only to [pollQrLogin].
  final Duration qrPollDelay;

  /// Optional notice returned by [loginWithCookies] on success.
  final String? cookieLoginMessage;

  /// When non-null, [loginWithCookies] throws this (e.g. a [CoreException]).
  Object? cookieLoginError;

  /// When non-null, [currentUser] throws this (e.g. Core not initialized).
  Object? currentUserError;

  /// When non-null, [startQrLogin] throws this.
  Object? startQrError;

  /// When non-null, [pollQrLogin] throws this.
  Object? qrPollError;

  /// When non-null, [switchAccount] throws this (e.g. a [CoreException]
  /// carrying Core's session health-check / network message).
  Object? switchAccountError;

  /// When non-null, [deleteAccount] throws this for every call.
  Object? deleteAccountError;

  /// When non-null, [listAccountsForSwitch] throws this.
  Object? listAccountsError;

  /// Extra delay applied only to [switchAccount] / [deleteAccount] (added on
  /// top of [latency]) so tests can observe their in-flight loading state.
  Duration switchDelay;
  Duration deleteDelay;

  /// Accounts that report running tasks: deleting one without `force` throws
  /// `CoreException(code: 'conflict')`, while `force: true` succeeds.
  final Set<String> runningTaskAccountUids;

  int _signCounter = 0;
  int _qrStartCalls = 0;
  int _qrPollCalls = 0;
  int _activePolls = 0;
  int _maxConcurrentPolls = 0;
  int _logoutCalls = 0;
  final List<String> _cookieAttempts = <String>[];
  final List<String> _startedSigns = <String>[];
  final List<String> _polledSigns = <String>[];
  final List<bool> _qrAddAccountFlags = <bool>[];
  final List<String> _switchedUids = <String>[];
  final List<String> _deleteAttempts = <String>[];

  /// Number of [startQrLogin] calls (refresh increments this).
  int get qrStartCalls => _qrStartCalls;

  /// Number of [pollQrLogin] calls (across sessions).
  int get qrPollCalls => _qrPollCalls;

  /// Highest number of polls that were in flight at the same time.
  int get maxConcurrentQrPolls => _maxConcurrentPolls;

  int get logoutCalls => _logoutCalls;

  List<String> get attemptedCookies =>
      List<String>.unmodifiable(_cookieAttempts);
  List<String> get startedSigns => List<String>.unmodifiable(_startedSigns);
  List<String> get polledSigns => List<String>.unmodifiable(_polledSigns);

  /// `addAccount` flag recorded for each [pollQrLogin] call, in call order.
  List<bool> get qrAddAccountFlags =>
      List<bool>.unmodifiable(_qrAddAccountFlags);

  /// UID passed to each [switchAccount] call, in call order (including failed).
  List<String> get switchedUids => List<String>.unmodifiable(_switchedUids);

  /// Delete attempts recorded as `'<uid>|force=<bool>'` in call order.
  List<String> get deleteAttempts => List<String>.unmodifiable(_deleteAttempts);

  /// Accounts currently known to the fake (for assertions).
  List<AuthUser> get accounts => List<AuthUser>.unmodifiable(_accounts);

  Future<void> _wait([Duration extra = Duration.zero]) async {
    final Duration total = latency + extra;
    if (total > Duration.zero) {
      await Future<void>.delayed(total);
    }
  }

  AuthUser? _accountByUid(String? uid) {
    if (uid == null) return null;
    for (final AuthUser account in _accounts) {
      if (account.uid == uid) return account;
    }
    return null;
  }

  AuthUser? get _activeUser => _accountByUid(_activeUid);

  void _upsertAndActivate(AuthUser user) {
    final int index = _accounts.indexWhere(
      (AuthUser account) => account.uid == user.uid,
    );
    if (index >= 0) {
      _accounts[index] = user;
    } else {
      _accounts.add(user);
    }
    _activeUid = user.uid;
  }

  @override
  Future<AuthUser?> currentUser() async {
    await _wait();
    final Object? error = currentUserError;
    if (error != null) throw error;
    return _activeUser;
  }

  @override
  Future<QrLoginSession> startQrLogin() async {
    _qrStartCalls++;
    await _wait();
    final Object? error = startQrError;
    if (error != null) throw error;
    final String sign = 'fake-sign-${++_signCounter}';
    _startedSigns.add(sign);
    return QrLoginSession(
      sign: sign,
      imageBase64: qrImageBase64,
      qrcodeUrl: qrCodeUrl,
      createdAt: DateTime.now(),
    );
  }

  @override
  Future<QrLoginStatus> pollQrLogin(
    String sign, {
    bool addAccount = false,
  }) async {
    _qrPollCalls++;
    _qrAddAccountFlags.add(addAccount);
    _polledSigns.add(sign);
    _activePolls++;
    if (_activePolls > _maxConcurrentPolls) {
      _maxConcurrentPolls = _activePolls;
    }
    try {
      await _wait(qrPollDelay);
      final Object? error = qrPollError;
      if (error != null) throw error;

      if (_qrSequence.isEmpty) {
        return const QrLoginStatus(state: QrLoginState.waiting);
      }
      int index;
      if (_qrPollCalls <= _qrSequence.length) {
        index = _qrPollCalls - 1;
      } else {
        index = _qrSequence.length - 1;
      }
      final QrLoginStatus scripted = _qrSequence[index];
      if (scripted.state != QrLoginState.success) return scripted;

      final AuthUser user = scripted.user ?? _loginUser;
      _upsertAndActivate(user);
      return QrLoginStatus(
        state: QrLoginState.success,
        user: user,
        reason: scripted.reason,
      );
    } finally {
      _activePolls--;
    }
  }

  @override
  Future<CookieLoginResult> loginWithCookies(String cookies) async {
    final String trimmed = cookies.trim();
    _cookieAttempts.add(trimmed);
    await _wait();
    final Object? error = cookieLoginError;
    if (error != null) throw error;
    if (trimmed.isEmpty) {
      throw const CoreException(
        code: 'invalid_argument',
        message: 'Cookie 不能为空',
        retryable: false,
      );
    }
    final AuthUser user = cookieUser ?? _loginUser;
    _upsertAndActivate(user);
    return CookieLoginResult(user: user, message: cookieLoginMessage);
  }

  @override
  Future<void> logout() async {
    await _wait();
    _logoutCalls++;
    _activeUid = null;
  }

  @override
  Future<List<AuthUser>> listAccountsForSwitch() async {
    await _wait();
    final Object? error = listAccountsError;
    if (error != null) throw error;
    return List<AuthUser>.unmodifiable(_accounts);
  }

  @override
  Future<void> switchAccount(String uid) async {
    _switchedUids.add(uid);
    await _wait(switchDelay);
    final Object? error = switchAccountError;
    if (error != null) throw error;
    final AuthUser? account = _accountByUid(uid);
    if (account == null) {
      throw CoreException(
        code: 'not_found',
        message: '账号不存在：$uid',
        retryable: false,
      );
    }
    _activeUid = account.uid;
  }

  @override
  Future<void> deleteAccount(String uid, {bool force = false}) async {
    _deleteAttempts.add('$uid|force=$force');
    await _wait(deleteDelay);
    final Object? error = deleteAccountError;
    if (error != null) throw error;
    final int index = _accounts.indexWhere((AuthUser a) => a.uid == uid);
    if (index < 0) {
      throw CoreException(
        code: 'not_found',
        message: '账号不存在：$uid',
        retryable: false,
      );
    }
    if (runningTaskAccountUids.contains(uid) && !force) {
      throw CoreException(
        code: 'conflict',
        message: '账号 uid=$uid 存在运行中任务（下载中 1 个），删除前请先停止或重试时附 ?force=true',
        retryable: false,
      );
    }
    _accounts.removeAt(index);
    runningTaskAccountUids.remove(uid);
    if (_activeUid == uid) {
      _activeUid = _accounts.isEmpty ? null : _accounts.first.uid;
    }
  }
}
