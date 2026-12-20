import 'package:baidupcs_app/data/ffi/ffi_auth_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/src/rust/api/core_api.dart' as rust;
import 'package:flutter_test/flutter_test.dart';

rust.AuthUserDto _authUserDto({
  BigInt? uid,
  String username = 'alice',
  String? nickname = '小红',
  String? avatarUrl = 'https://example.invalid/avatar.png',
  int? vipType = 1,
  int? vipLevel = 4,
  BigInt? totalSpace,
  BigInt? usedSpace,
  int loginTime = 1765724400,
}) {
  return rust.AuthUserDto(
    uid: uid ?? BigInt.from(100001),
    username: username,
    nickname: nickname,
    avatarUrl: avatarUrl,
    vipType: vipType,
    vipLevel: vipLevel,
    totalSpace: totalSpace,
    usedSpace: usedSpace,
    loginTime: loginTime,
  );
}

rust.AccountInfoDto _accountInfoDto({
  required BigInt uid,
  required String username,
  String? nickname,
  bool isActive = false,
  int loginTime = 1765724400,
  BigInt? totalSpace,
  BigInt? usedSpace,
}) {
  return rust.AccountInfoDto(
    uid: uid,
    username: username,
    nickname: nickname,
    isActive: isActive,
    loginTime: loginTime,
    totalSpace: totalSpace,
    usedSpace: usedSpace,
    vipType: 1,
    vipLevel: 2,
  );
}

void main() {
  group('FfiAuthRepository · currentUser', () {
    test(
      'maps AuthUserDto, preserves large uids and clamps space values',
      () async {
        final FfiAuthRepository repo = FfiAuthRepository(
          api: FfiAuthApi(
            getCurrentUser: () async => _authUserDto(
              uid: BigInt.parse('9007199254740993'),
              totalSpace: BigInt.parse('2199023255552'),
              usedSpace: BigInt.parse('99999999999999999999999999'),
            ),
          ),
        );

        final AuthUser? user = await repo.currentUser();
        expect(user, isNotNull);
        expect(user!.uid, '9007199254740993');
        expect(user.username, 'alice');
        expect(user.nickname, '小红');
        expect(user.displayName, '小红');
        expect(user.avatarUrl, 'https://example.invalid/avatar.png');
        expect(user.vipType, 1);
        expect(user.vipLevel, 4);
        expect(user.vipBadge, 'VIP 4');
        expect(user.totalSpace, 2199023255552);
        expect(user.usedSpace, 0x7fffffffffffffff);
        expect(user.loginTime, 1765724400);
      },
    );

    test(
      'missing optional fields and zero / negative loginTime map safely',
      () async {
        final FfiAuthRepository repo = FfiAuthRepository(
          api: FfiAuthApi(
            getCurrentUser: () async => _authUserDto(
              username: 'plain',
              nickname: null,
              avatarUrl: null,
              vipType: null,
              vipLevel: null,
              totalSpace: null,
              usedSpace: null,
              loginTime: -5,
            ),
          ),
        );
        final AuthUser user = (await repo.currentUser())!;
        expect(user.displayName, 'plain');
        expect(user.initial, 'P');
        expect(user.isVip, isFalse);
        expect(user.vipBadge, isNull);
        expect(user.totalSpace, isNull);
        expect(user.usedSpace, isNull);
        expect(user.loginTime, 0);
      },
    );

    test(
      'not_authenticated returns null; other bridge errors stay CoreException',
      () async {
        rust.BridgeError next = const rust.BridgeError(
          code: 'not_authenticated',
          message: '尚未登录，请先登录百度网盘账号',
          retryable: false,
        );
        final FfiAuthRepository repo = FfiAuthRepository(
          api: FfiAuthApi(getCurrentUser: () async => throw next),
        );

        expect(await repo.currentUser(), isNull);

        next = const rust.BridgeError(
          code: 'session_expired',
          message: '登录会话已过期，请重新登录',
          retryable: false,
          details: 'cookie expired',
        );
        await expectLater(
          repo.currentUser(),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'session_expired')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '登录会话已过期，请重新登录',
                )
                .having((CoreException e) => e.retryable, 'retryable', isFalse),
          ),
        );

        next = const rust.BridgeError(
          code: 'not_ready',
          message: 'Core 尚未初始化',
          retryable: true,
        );
        await expectLater(
          repo.currentUser(),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'not_ready')
                .having((CoreException e) => e.message, 'message', 'Core 尚未初始化')
                .having((CoreException e) => e.retryable, 'retryable', isTrue),
          ),
        );
      },
    );
  });

  group('FfiAuthRepository · startQrLogin', () {
    test('maps session fields and accepts the Core PNG data URI', () async {
      final FfiAuthRepository repo = FfiAuthRepository(
        api: FfiAuthApi(
          generateQrLogin: () async => const rust.QrLoginSessionDto(
            sign: 'sign-abc',
            imageBase64: 'data:image/png;base64,AAAA',
            qrcodeUrl: 'https://pan.baidu.com/qr/sign-abc',
            createdAt: 1765724400,
          ),
        ),
      );
      final QrLoginSession session = await repo.startQrLogin();
      expect(session.sign, 'sign-abc');
      expect(session.imageBase64, 'data:image/png;base64,AAAA');
      expect(session.qrcodeUrl, 'https://pan.baidu.com/qr/sign-abc');
      expect(
        session.createdAt,
        DateTime.fromMillisecondsSinceEpoch(1765724400 * 1000),
      );
      expect(session.decodeImageBytes(), <int>[0, 0, 0]);
    });

    test('maps BridgeError from generateQrLogin', () async {
      final FfiAuthRepository repo = FfiAuthRepository(
        api: FfiAuthApi(
          generateQrLogin: () async => throw const rust.BridgeError(
            code: 'network_error',
            message: '无法连接百度服务器，请检查网络后重试',
            retryable: true,
          ),
        ),
      );
      await expectLater(
        repo.startQrLogin(),
        throwsA(
          isA<CoreException>()
              .having((CoreException e) => e.code, 'code', 'network_error')
              .having(
                (CoreException e) => e.message,
                'message',
                '无法连接百度服务器，请检查网络后重试',
              )
              .having((CoreException e) => e.retryable, 'retryable', isTrue),
        ),
      );
    });
  });

  group('FfiAuthRepository · pollQrLogin', () {
    test(
      'passes sign / addAccount and maps every status plus user and reason',
      () async {
        final List<String> calls = <String>[];
        final List<rust.QrLoginStatusDto> queue = <rust.QrLoginStatusDto>[
          const rust.QrLoginStatusDto(status: 'waiting'),
          const rust.QrLoginStatusDto(status: 'scanned'),
          rust.QrLoginStatusDto(
            status: 'success',
            user: _authUserDto(uid: BigInt.from(100001)),
          ),
          const rust.QrLoginStatusDto(status: 'expired'),
          const rust.QrLoginStatusDto(status: 'failed', reason: '二维码已被使用'),
          const rust.QrLoginStatusDto(status: 'something_new', reason: '未知状态'),
        ];
        int index = 0;
        final FfiAuthRepository repo = FfiAuthRepository(
          api: FfiAuthApi(
            pollQrLogin:
                ({required String sign, required bool addAccount}) async {
                  calls.add('$sign|$addAccount');
                  final int current = index < queue.length
                      ? index
                      : queue.length - 1;
                  index++;
                  return queue[current];
                },
          ),
        );

        final QrLoginStatus waiting = await repo.pollQrLogin('sign-1');
        expect(waiting.state, QrLoginState.waiting);
        expect(waiting.user, isNull);
        expect(waiting.reason, isNull);

        final QrLoginStatus scanned = await repo.pollQrLogin('sign-1');
        expect(scanned.state, QrLoginState.scanned);

        final QrLoginStatus success = await repo.pollQrLogin('sign-1');
        expect(success.state, QrLoginState.success);
        expect(success.user!.uid, '100001');
        expect(success.user!.username, 'alice');

        final QrLoginStatus expired = await repo.pollQrLogin('sign-1');
        expect(expired.state, QrLoginState.expired);

        final QrLoginStatus failed = await repo.pollQrLogin('sign-1');
        expect(failed.state, QrLoginState.failed);
        expect(failed.reason, '二维码已被使用');

        // Unknown backend states stop polling by mapping to failed.
        final QrLoginStatus unknown = await repo.pollQrLogin('sign-1');
        expect(unknown.state, QrLoginState.failed);
        expect(unknown.reason, '未知状态');

        // Adding a second account passes addAccount=true straight through.
        final QrLoginStatus added = await repo.pollQrLogin(
          'sign-2',
          addAccount: true,
        );
        expect(added.state, QrLoginState.failed);

        expect(calls, <String>[
          'sign-1|false',
          'sign-1|false',
          'sign-1|false',
          'sign-1|false',
          'sign-1|false',
          'sign-1|false',
          'sign-2|true',
        ]);
      },
    );

    test('maps BridgeError from pollQrLogin', () async {
      final FfiAuthRepository repo = FfiAuthRepository(
        api: FfiAuthApi(
          pollQrLogin:
              ({required String sign, required bool addAccount}) async =>
                  throw const rust.BridgeError(
                    code: 'not_found',
                    message: '二维码会话不存在或已过期',
                    retryable: false,
                  ),
        ),
      );
      await expectLater(
        repo.pollQrLogin('missing'),
        throwsA(
          isA<CoreException>()
              .having((CoreException e) => e.code, 'code', 'not_found')
              .having((CoreException e) => e.message, 'message', '二维码会话不存在或已过期')
              .having((CoreException e) => e.retryable, 'retryable', isFalse),
        ),
      );
    });
  });

  group('FfiAuthRepository · loginWithCookies', () {
    test(
      'forwards raw cookie, maps user and preserves warm-up message',
      () async {
        String? captured;
        final FfiAuthRepository repo = FfiAuthRepository(
          api: FfiAuthApi(
            cookieLogin: ({required String cookies}) async {
              captured = cookies;
              return rust.CookieLoginResultDto(
                user: _authUserDto(uid: BigInt.from(200002), username: 'bob'),
                message: '登录成功，但账号信息未预热：预热失败',
                warmupOk: false,
              );
            },
          ),
        );
        final CookieLoginResult result = await repo.loginWithCookies(
          'BDUSS=abc; PTOKEN=def; STOKEN=ghi',
        );
        expect(captured, 'BDUSS=abc; PTOKEN=def; STOKEN=ghi');
        expect(result.user.uid, '200002');
        expect(result.user.username, 'bob');
        expect(result.message, '登录成功，但账号信息未预热：预热失败');
      },
    );

    test('blank message becomes null', () async {
      final FfiAuthRepository repo = FfiAuthRepository(
        api: FfiAuthApi(
          cookieLogin: ({required String cookies}) async =>
              rust.CookieLoginResultDto(
                user: _authUserDto(),
                message: '   ',
                warmupOk: true,
              ),
        ),
      );
      final CookieLoginResult result = await repo.loginWithCookies('BDUSS=x');
      expect(result.message, isNull);
    });

    test('maps BridgeError with Core message intact', () async {
      final FfiAuthRepository repo = FfiAuthRepository(
        api: FfiAuthApi(
          cookieLogin: ({required String cookies}) async =>
              throw const rust.BridgeError(
                code: 'invalid_argument',
                message: 'Cookie 无效或已过期，请从浏览器重新复制',
                retryable: false,
              ),
        ),
      );
      await expectLater(
        repo.loginWithCookies('BDUSS=expired'),
        throwsA(
          isA<CoreException>()
              .having((CoreException e) => e.code, 'code', 'invalid_argument')
              .having(
                (CoreException e) => e.message,
                'message',
                'Cookie 无效或已过期，请从浏览器重新复制',
              )
              .having((CoreException e) => e.retryable, 'retryable', isFalse),
        ),
      );
    });
  });

  group('FfiAuthRepository · logout and accounts', () {
    test('logout delegates to Core and maps BridgeError', () async {
      int calls = 0;
      bool fail = false;
      final FfiAuthRepository repo = FfiAuthRepository(
        api: FfiAuthApi(
          logout: () async {
            calls++;
            if (fail) {
              throw const rust.BridgeError(
                code: 'not_ready',
                message: 'Core 尚未初始化',
                retryable: true,
              );
            }
          },
        ),
      );
      await repo.logout();
      expect(calls, 1);

      fail = true;
      await expectLater(
        repo.logout(),
        throwsA(
          isA<CoreException>()
              .having((CoreException e) => e.code, 'code', 'not_ready')
              .having((CoreException e) => e.message, 'message', 'Core 尚未初始化')
              .having((CoreException e) => e.retryable, 'retryable', isTrue),
        ),
      );
      expect(calls, 2);
    });

    test(
      'listAccountsForSwitch maps AccountInfoDto list without losing uids',
      () async {
        final FfiAuthRepository repo = FfiAuthRepository(
          api: FfiAuthApi(
            listAccounts: () async => rust.AccountListDto(
              activeUid: BigInt.from(100001),
              accounts: <rust.AccountInfoDto>[
                _accountInfoDto(
                  uid: BigInt.from(100001),
                  username: 'alice',
                  nickname: '小红',
                  isActive: true,
                  totalSpace: BigInt.parse('2199023255552'),
                  usedSpace: BigInt.parse('414409359360'),
                ),
                _accountInfoDto(
                  uid: BigInt.parse('9007199254740993'),
                  username: 'bob',
                  loginTime: 0,
                ),
              ],
            ),
          ),
        );

        final List<AuthUser> accounts = await repo.listAccountsForSwitch();
        expect(accounts, hasLength(2));
        expect(accounts[0].uid, '100001');
        expect(accounts[0].displayName, '小红');
        expect(accounts[0].vipBadge, 'VIP 2');
        expect(accounts[0].totalSpace, 2199023255552);
        expect(accounts[0].usedSpace, 414409359360);
        expect(accounts[1].uid, '9007199254740993');
        expect(accounts[1].displayName, 'bob');
        expect(accounts[1].loginTime, 0);
      },
    );

    test(
      'switchAccount / deleteAccount parse BigInt uid and forward force',
      () async {
        final List<String> calls = <String>[];
        final FfiAuthRepository repo = FfiAuthRepository(
          api: FfiAuthApi(
            switchAccount: ({required BigInt uid}) async {
              calls.add('switch:$uid');
              return rust.SwitchAccountResultDto(activeUid: uid);
            },
            deleteAccount: ({required BigInt uid, required bool force}) async {
              calls.add('delete:$uid:$force');
              return rust.DeleteAccountResultDto(
                deletedUid: uid,
                newActiveUid: BigInt.from(100001),
              );
            },
          ),
        );
        await repo.switchAccount('9007199254740993');
        await repo.deleteAccount('9007199254740993');
        await repo.deleteAccount(' 42 ', force: true);
        expect(calls, <String>[
          'switch:9007199254740993',
          'delete:9007199254740993:false',
          'delete:42:true',
        ]);
      },
    );

    test(
      'invalid uids are rejected locally; bridge errors are mapped',
      () async {
        int calls = 0;
        final FfiAuthRepository repo = FfiAuthRepository(
          api: FfiAuthApi(
            switchAccount: ({required BigInt uid}) async {
              calls++;
              throw const rust.BridgeError(
                code: 'conflict',
                message: '存在运行中的下载任务，无法切换账号',
                retryable: false,
              );
            },
            deleteAccount: ({required BigInt uid, required bool force}) async {
              calls++;
              throw const rust.BridgeError(
                code: 'conflict',
                message: '该账号存在进行中的任务，请先暂停或强制删除',
                retryable: false,
              );
            },
            listAccounts: () async => throw const rust.BridgeError(
              code: 'not_ready',
              message: 'Core 尚未初始化',
              retryable: true,
            ),
          ),
        );

        for (final String bad in <String>['', '   ', 'abc', '-1', '12.5']) {
          await expectLater(
            repo.switchAccount(bad),
            throwsA(
              isA<CoreException>().having(
                (CoreException e) => e.code,
                'code',
                'invalid_argument',
              ),
            ),
          );
          await expectLater(
            repo.deleteAccount(bad, force: true),
            throwsA(
              isA<CoreException>().having(
                (CoreException e) => e.code,
                'code',
                'invalid_argument',
              ),
            ),
          );
        }
        expect(calls, 0);

        await expectLater(
          repo.switchAccount('100001'),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'conflict')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '存在运行中的下载任务，无法切换账号',
                ),
          ),
        );
        await expectLater(
          repo.deleteAccount('100001'),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'conflict')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  '该账号存在进行中的任务，请先暂停或强制删除',
                ),
          ),
        );
        await expectLater(
          repo.listAccountsForSwitch(),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'not_ready')
                .having((CoreException e) => e.retryable, 'retryable', isTrue),
          ),
        );
        expect(calls, 2);
      },
    );
  });
}
