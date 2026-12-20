import 'dart:convert';

import 'package:baidupcs_app/data/fake_auth_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/features/auth/auth_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AuthUser', () {
    test(
      'displayName prefers a non-empty nickname and falls back to username',
      () {
        const AuthUser nick = AuthUser(
          uid: '1',
          username: 'alice',
          nickname: '  小红  ',
        );
        expect(nick.displayName, '小红');
        expect(nick.initial, '小');
        expect(nick.isVip, isFalse);
        expect(nick.vipBadge, isNull);

        const AuthUser blankNick = AuthUser(
          uid: '1',
          username: 'alice',
          nickname: '   ',
        );
        expect(blankNick.displayName, 'alice');
        expect(blankNick.initial, 'A');
      },
    );

    test('VIP badge reflects vipLevel when available, otherwise vipType', () {
      const AuthUser level = AuthUser(
        uid: '1',
        username: 'a',
        vipType: 1,
        vipLevel: 5,
      );
      const AuthUser typeOnly = AuthUser(
        uid: '1',
        username: 'a',
        vipType: 2,
        vipLevel: 0,
      );
      const AuthUser zero = AuthUser(
        uid: '1',
        username: 'a',
        vipType: 0,
        vipLevel: 0,
      );
      expect(level.isVip, isTrue);
      expect(level.vipBadge, 'VIP 5');
      expect(typeOnly.isVip, isTrue);
      expect(typeOnly.vipBadge, 'VIP');
      expect(zero.isVip, isFalse);
      expect(zero.vipBadge, isNull);
    });

    test('storageUsage guards missing / zero totals and clamps to 0..1', () {
      const AuthUser missing = AuthUser(uid: '1', username: 'a');
      const AuthUser zero = AuthUser(
        uid: '1',
        username: 'a',
        totalSpace: 0,
        usedSpace: 100,
      );
      const AuthUser quarter = AuthUser(
        uid: '1',
        username: 'a',
        totalSpace: 1000,
        usedSpace: 250,
      );
      const AuthUser over = AuthUser(
        uid: '1',
        username: 'a',
        totalSpace: 1000,
        usedSpace: 2500,
      );
      expect(missing.storageUsage, isNull);
      expect(zero.storageUsage, isNull);
      expect(quarter.storageUsage, closeTo(0.25, 1e-9));
      expect(over.storageUsage, 1.0);
    });

    test('initial handles empty names and non-BMP runes', () {
      const AuthUser empty = AuthUser(uid: '1', username: '   ');
      const AuthUser emoji = AuthUser(uid: '1', username: '🚀 launch');
      expect(empty.initial, '?');
      expect(emoji.initial, '🚀');
    });
  });

  group('QR image decoding', () {
    test('accepts raw base64 and data URLs, ignoring whitespace', () {
      final List<int> raw = <int>[0, 1, 2, 3, 250, 251, 252, 253, 254, 255];
      final String encoded = base64Encode(raw);
      final String wrapped =
          '${encoded.substring(0, 6)}\n${encoded.substring(6)}  ';

      expect(decodeQrImageBytes(encoded), raw);
      expect(decodeQrImageBytes(wrapped), raw);
      expect(decodeQrImageBytes('data:image/png;base64,$encoded'), raw);
      expect(
        decodeQrImageBytes('data:image/png;charset=utf-8;base64,$wrapped'),
        raw,
      );
    });

    test('returns null for empty, malformed or unsupported payloads', () {
      expect(decodeQrImageBytes(null), isNull);
      expect(decodeQrImageBytes(''), isNull);
      expect(decodeQrImageBytes('   '), isNull);
      expect(decodeQrImageBytes('data:image/png;base64'), isNull);
      expect(decodeQrImageBytes('data:image/png;base64,'), isNull);
      expect(
        decodeQrImageBytes('data:image/png;base64,!!!not-base64!!!'),
        isNull,
      );
      expect(decodeQrImageBytes('not base64 @@@'), isNull);
    });

    test('fake QR asset and QrLoginSession decoder yield a PNG header', () {
      expect(fakeQrImageBase64.startsWith('data:'), isFalse);
      final List<int>? bytes = decodeQrImageBytes(fakeQrImageBase64);
      expect(bytes, isNotNull);
      expect(bytes!.sublist(0, 8), <int>[137, 80, 78, 71, 13, 10, 26, 10]);
      final QrLoginSession session = QrLoginSession(
        sign: 's',
        imageBase64: fakeQrImageBase64,
        qrcodeUrl: 'https://pan.baidu.com/',
        createdAt: DateTime.fromMillisecondsSinceEpoch(0),
      );
      expect(session.decodeImageBytes(), bytes);
    });
  });

  group('QR models & warm-up detection', () {
    test('QrLoginStatus exposes terminal / non-terminal states', () {
      expect(
        const QrLoginStatus(state: QrLoginState.waiting).isTerminal,
        isFalse,
      );
      expect(
        const QrLoginStatus(state: QrLoginState.scanned).isTerminal,
        isFalse,
      );
      expect(
        const QrLoginStatus(state: QrLoginState.success).isTerminal,
        isTrue,
      );
      expect(
        const QrLoginStatus(state: QrLoginState.expired).isTerminal,
        isTrue,
      );
      expect(
        const QrLoginStatus(state: QrLoginState.failed).isTerminal,
        isTrue,
      );
    });

    test('isWarmupWarningMessage matches Core warm-up notices only', () {
      expect(isWarmupWarningMessage('登录成功，但账号信息未预热：预热失败'), isTrue);
      expect(isWarmupWarningMessage('登录成功（未预热）'), isTrue);
      expect(isWarmupWarningMessage('账号预热失败，部分信息可能不可用'), isTrue);
      expect(isWarmupWarningMessage('登录成功，账号已预热'), isFalse);
      expect(isWarmupWarningMessage(''), isFalse);
      expect(isWarmupWarningMessage(null), isFalse);
    });
  });

  group('FakeAuthRepository', () {
    test('defaults to a signed-in demo account and logs out cleanly', () async {
      final FakeAuthRepository repo = FakeAuthRepository();
      final AuthUser? user = await repo.currentUser();
      expect(user!.uid, demoAuthUser.uid);
      expect(user.displayName, demoAuthUser.nickname);
      expect(user.isVip, isTrue);
      expect(user.storageUsage, isNotNull);

      await repo.logout();
      expect(await repo.currentUser(), isNull);
      expect(repo.logoutCalls, 1);
    });

    test(
      'initialUser: null starts signed out; currentUserError is thrown and clearable',
      () async {
        final FakeAuthRepository repo = FakeAuthRepository(
          initialUser: null,
          currentUserError: const CoreException(
            code: 'not_ready',
            message: 'Core 尚未初始化',
          ),
        );
        await expectLater(
          repo.currentUser(),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'not_ready',
            ),
          ),
        );
        repo.currentUserError = null;
        expect(await repo.currentUser(), isNull);
      },
    );

    test(
      'QR polling walks the scripted sequence and logs in on success',
      () async {
        final FakeAuthRepository repo = FakeAuthRepository(
          initialUser: null,
          qrSequence: const <QrLoginStatus>[
            QrLoginStatus(state: QrLoginState.waiting),
            QrLoginStatus(state: QrLoginState.scanned),
            QrLoginStatus(state: QrLoginState.success),
          ],
          qrPollDelay: const Duration(milliseconds: 2),
        );
        expect(await repo.currentUser(), isNull);
        final QrLoginSession first = await repo.startQrLogin();
        expect(first.sign, 'fake-sign-1');
        expect(first.qrcodeUrl, 'https://pan.baidu.com/');
        expect(first.decodeImageBytes(), isNotNull);
        expect(repo.qrStartCalls, 1);

        final List<QrLoginState> states = <QrLoginState>[];
        for (int i = 0; i < 4; i++) {
          final QrLoginStatus status = await repo.pollQrLogin(
            first.sign,
            addAccount: i == 0,
          );
          states.add(status.state);
          if (status.state == QrLoginState.success) {
            expect(status.user!.uid, demoAuthUser.uid);
          }
        }
        // Last scripted status repeats after the script is exhausted.
        expect(states, <QrLoginState>[
          QrLoginState.waiting,
          QrLoginState.scanned,
          QrLoginState.success,
          QrLoginState.success,
        ]);
        expect(repo.qrPollCalls, 4);
        expect(repo.maxConcurrentQrPolls, 1);
        expect((await repo.currentUser())!.uid, demoAuthUser.uid);

        final QrLoginSession second = await repo.startQrLogin();
        expect(second.sign, 'fake-sign-2');
        expect(repo.qrStartCalls, 2);
      },
    );

    test('QR refresh after expired continues the shared script', () async {
      final FakeAuthRepository repo = FakeAuthRepository(
        initialUser: null,
        qrSequence: const <QrLoginStatus>[
          QrLoginStatus(state: QrLoginState.expired),
          QrLoginStatus(state: QrLoginState.success),
        ],
      );
      final QrLoginSession first = await repo.startQrLogin();
      expect((await repo.pollQrLogin(first.sign)).state, QrLoginState.expired);
      final QrLoginSession second = await repo.startQrLogin();
      expect(second.sign, isNot(first.sign));
      expect((await repo.pollQrLogin(second.sign)).state, QrLoginState.success);
      expect(repo.polledSigns, <String>[first.sign, second.sign]);
      expect(repo.maxConcurrentQrPolls, 1);
    });

    test(
      'scripted failure / start / poll errors and latency are controllable',
      () async {
        final FakeAuthRepository failing = FakeAuthRepository(
          initialUser: null,
          qrSequence: const <QrLoginStatus>[
            QrLoginStatus(state: QrLoginState.failed, reason: '二维码已被使用'),
          ],
        );
        final QrLoginSession s1 = await failing.startQrLogin();
        final QrLoginStatus failed = await failing.pollQrLogin(s1.sign);
        expect(failed.state, QrLoginState.failed);
        expect(failed.reason, '二维码已被使用');

        final FakeAuthRepository startError = FakeAuthRepository(
          initialUser: null,
          startQrError: const CoreException(
            code: 'network_error',
            message: '无法连接',
          ),
        );
        await expectLater(
          startError.startQrLogin(),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'network_error',
            ),
          ),
        );

        final FakeAuthRepository pollError = FakeAuthRepository(
          initialUser: null,
          qrPollError: const CoreException(
            code: 'session_expired',
            message: '会话已过期',
          ),
        );
        await expectLater(
          pollError.pollQrLogin('fake-sign-1'),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'session_expired',
            ),
          ),
        );

        final FakeAuthRepository delayed = FakeAuthRepository(
          initialUser: null,
          latency: const Duration(milliseconds: 15),
          qrPollDelay: const Duration(milliseconds: 15),
        );
        final Stopwatch watch = Stopwatch()..start();
        final QrLoginSession session = await delayed.startQrLogin();
        await delayed.pollQrLogin(session.sign);
        watch.stop();
        expect(watch.elapsedMilliseconds, greaterThanOrEqualTo(25));
      },
    );

    test(
      'tracks concurrent polls for the non-overlapping polling test',
      () async {
        final FakeAuthRepository repo = FakeAuthRepository(
          initialUser: null,
          qrPollDelay: const Duration(milliseconds: 25),
          qrSequence: const <QrLoginStatus>[
            QrLoginStatus(state: QrLoginState.waiting),
          ],
        );
        await Future.wait<QrLoginStatus>(<Future<QrLoginStatus>>[
          repo.pollQrLogin('a'),
          repo.pollQrLogin('b'),
          repo.pollQrLogin('c'),
        ]);
        expect(repo.qrPollCalls, 3);
        expect(repo.maxConcurrentQrPolls, 3);
        await repo.pollQrLogin('d');
        expect(repo.maxConcurrentQrPolls, 3);
      },
    );

    test(
      'cookie login validates non-empty, maps errors/messages and activates a user',
      () async {
        final FakeAuthRepository repo = FakeAuthRepository(
          initialUser: null,
          cookieUser: const AuthUser(uid: '777', username: 'cookie-user'),
          cookieLoginMessage: '登录成功，但账号信息未预热：预热失败',
        );
        await expectLater(
          repo.loginWithCookies('   '),
          throwsA(
            isA<CoreException>().having(
              (CoreException e) => e.code,
              'code',
              'invalid_argument',
            ),
          ),
        );
        expect(await repo.currentUser(), isNull);

        final CookieLoginResult result = await repo.loginWithCookies(
          '  BDUSS=abc; PTOKEN=def  ',
        );
        expect(result.user.uid, '777');
        expect(result.user.username, 'cookie-user');
        expect(result.message, '登录成功，但账号信息未预热：预热失败');
        expect((await repo.currentUser())!.uid, '777');
        expect(repo.attemptedCookies, <String>['', 'BDUSS=abc; PTOKEN=def']);

        final FakeAuthRepository failing = FakeAuthRepository(
          initialUser: null,
          cookieLoginError: const CoreException(
            code: 'invalid_argument',
            message: 'Cookie 无效或已过期',
            retryable: false,
          ),
        );
        await expectLater(
          failing.loginWithCookies('BDUSS=bad'),
          throwsA(
            isA<CoreException>()
                .having((CoreException e) => e.code, 'code', 'invalid_argument')
                .having(
                  (CoreException e) => e.message,
                  'message',
                  'Cookie 无效或已过期',
                ),
          ),
        );
        expect(await failing.currentUser(), isNull);
        // The error is a mutable switch for retry tests.
        failing.cookieLoginError = null;
        expect(
          (await failing.loginWithCookies('BDUSS=good')).user.uid,
          demoAuthUser.uid,
        );
      },
    );

    test('account list / switch / delete mutate the active account', () async {
      const AuthUser second = AuthUser(
        uid: '200002',
        username: 'second',
        nickname: '二号',
      );
      final FakeAuthRepository repo = FakeAuthRepository(
        additionalAccounts: const <AuthUser>[second],
      );
      expect((await repo.currentUser())!.uid, demoAuthUser.uid);
      expect(
        (await repo.listAccountsForSwitch()).map((AuthUser u) => u.uid),
        <String>[demoAuthUser.uid, '200002'],
      );

      await repo.switchAccount('200002');
      expect((await repo.currentUser())!.uid, '200002');
      await expectLater(
        repo.switchAccount('missing'),
        throwsA(
          isA<CoreException>().having(
            (CoreException e) => e.code,
            'code',
            'not_found',
          ),
        ),
      );

      await repo.deleteAccount('200002');
      expect((await repo.currentUser())!.uid, demoAuthUser.uid);
      await repo.deleteAccount(demoAuthUser.uid, force: true);
      expect(await repo.currentUser(), isNull);
      await expectLater(
        repo.deleteAccount('missing'),
        throwsA(
          isA<CoreException>().having(
            (CoreException e) => e.code,
            'code',
            'not_found',
          ),
        ),
      );
    });
  });
}
