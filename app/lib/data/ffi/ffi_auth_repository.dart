import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;

import '../models.dart';
import '../repositories.dart';
import 'ffi_errors.dart';
import 'ffi_mappers.dart';

typedef GenerateQrLoginCall = Future<rust.QrLoginSessionDto> Function();
typedef PollQrLoginCall =
    Future<rust.QrLoginStatusDto> Function({
      required String sign,
      required bool addAccount,
    });
typedef GetCurrentUserCall = Future<rust.AuthUserDto> Function();
typedef CookieLoginCall =
    Future<rust.CookieLoginResultDto> Function({required String cookies});
typedef LogoutCall = Future<void> Function();
typedef ListAccountsCall = Future<rust.AccountListDto> Function();
typedef SwitchAccountCall =
    Future<rust.SwitchAccountResultDto> Function({required BigInt uid});
typedef DeleteAccountCall =
    Future<rust.DeleteAccountResultDto> Function({
      required BigInt uid,
      required bool force,
    });

/// The set of generated FFI functions used by [FfiAuthRepository].
///
/// Defaults point at the generated top-level functions. Unit tests inject a
/// fake instance so they never load the native Rust library.
class FfiAuthApi {
  const FfiAuthApi({
    this.generateQrLogin = rust.generateQrLogin,
    this.pollQrLogin = rust.pollQrLogin,
    this.getCurrentUser = rust.getCurrentUser,
    this.cookieLogin = rust.cookieLogin,
    this.logout = rust.logout,
    this.listAccounts = rust.listAccounts,
    this.switchAccount = rust.switchAccount,
    this.deleteAccount = rust.deleteAccount,
  });

  final GenerateQrLoginCall generateQrLogin;
  final PollQrLoginCall pollQrLogin;
  final GetCurrentUserCall getCurrentUser;
  final CookieLoginCall cookieLogin;
  final LogoutCall logout;
  final ListAccountsCall listAccounts;
  final SwitchAccountCall switchAccount;
  final DeleteAccountCall deleteAccount;
}

/// Authentication repository backed by the in-process Rust Core over FFI.
///
/// * [currentUser] returns `null` only for Core's `not_authenticated` error
///   (fresh data directory / logged out). Any other bridge error — including
///   `session_expired` and Core-not-initialized errors — is mapped onto
///   [CoreException] so the app gate can show its message with a retry.
/// * [startQrLogin] / [pollQrLogin] / [loginWithCookies] / [logout] and the
///   account-management calls forward to the generated functions via
///   [FfiAuthApi], translating every `BridgeError` to [CoreException].
/// * QR `imageBase64` is returned untouched (Core sends a PNG data URI); the
///   model's decoder accepts both data URIs and raw base64.
/// * Account UIDs are decimal strings in the UI layer; writes validate them
///   with `BigInt.tryParse` before crossing the bridge.
class FfiAuthRepository implements AuthRepository {
  FfiAuthRepository({FfiAuthApi? api}) : _api = api ?? const FfiAuthApi();

  final FfiAuthApi _api;

  @override
  Future<AuthUser?> currentUser() async {
    try {
      final rust.AuthUserDto dto = await _api.getCurrentUser();
      return mapAuthUser(dto);
    } on rust.BridgeError catch (error) {
      if (error.code == 'not_authenticated') return null;
      throw mapBridgeError(error);
    }
  }

  @override
  Future<QrLoginSession> startQrLogin() async {
    final rust.QrLoginSessionDto dto = await guardFfi(
      () => _api.generateQrLogin(),
    );
    return QrLoginSession(
      sign: dto.sign,
      imageBase64: dto.imageBase64,
      qrcodeUrl: dto.qrcodeUrl,
      createdAt: DateTime.fromMillisecondsSinceEpoch(dto.createdAt * 1000),
    );
  }

  @override
  Future<QrLoginStatus> pollQrLogin(
    String sign, {
    bool addAccount = false,
  }) async {
    final rust.QrLoginStatusDto dto = await guardFfi(
      () => _api.pollQrLogin(sign: sign, addAccount: addAccount),
    );
    final QrLoginState state = mapQrLoginState(dto.status);
    final rust.AuthUserDto? user = dto.user;
    return QrLoginStatus(
      state: state,
      user: user == null ? null : mapAuthUser(user),
      reason: dto.reason,
    );
  }

  @override
  Future<CookieLoginResult> loginWithCookies(String cookies) async {
    final rust.CookieLoginResultDto dto = await guardFfi(
      () => _api.cookieLogin(cookies: cookies),
    );
    final String message = dto.message.trim();
    return CookieLoginResult(
      user: mapAuthUser(dto.user),
      message: message.isEmpty ? null : message,
    );
  }

  @override
  Future<void> logout() async {
    await guardFfi(() => _api.logout());
  }

  @override
  Future<List<AuthUser>> listAccountsForSwitch() async {
    final rust.AccountListDto dto = await guardFfi(() => _api.listAccounts());
    return dto.accounts.map<AuthUser>(mapAccountInfo).toList(growable: false);
  }

  @override
  Future<void> switchAccount(String uid) async {
    final BigInt parsed = _parseUid(uid);
    await guardFfi(() => _api.switchAccount(uid: parsed));
  }

  @override
  Future<void> deleteAccount(String uid, {bool force = false}) async {
    final BigInt parsed = _parseUid(uid);
    await guardFfi(() => _api.deleteAccount(uid: parsed, force: force));
  }

  BigInt _parseUid(String uid) {
    final String trimmed = uid.trim();
    final BigInt? parsed = BigInt.tryParse(trimmed);
    if (parsed == null || parsed.isNegative) {
      throw CoreException(
        code: 'invalid_argument',
        message: '无法识别的账号 UID：$uid',
        retryable: false,
      );
    }
    return parsed;
  }
}
