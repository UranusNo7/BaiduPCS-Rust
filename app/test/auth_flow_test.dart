import 'package:baidupcs_app/app/router.dart';
import 'package:baidupcs_app/app/shell/app_sidebar.dart';
import 'package:baidupcs_app/core/settings/app_preferences.dart';
import 'package:baidupcs_app/data/fake_auth_repository.dart';
import 'package:baidupcs_app/data/fake_backend.dart';
import 'package:baidupcs_app/data/fake_repositories.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/data/repositories.dart';
import 'package:baidupcs_app/features/auth/login_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers/test_app.dart';

const String _cookieSample = 'BDUSS=good; PTOKEN=token; STOKEN=stoken';

Future<FakeAuthRepository> _pumpLoggedOut(
  WidgetTester tester, {
  FakeAuthRepository? auth,
  Size size = const Size(1440, 900),
  AppPreferences preferences = const AppPreferences(),
}) async {
  final FakeAuthRepository repository =
      auth ?? FakeAuthRepository(initialUser: null);
  await pumpTestApp(
    tester,
    size: size,
    preferences: preferences,
    overrides: [authRepositoryProvider.overrideWithValue(repository)],
  );
  return repository;
}

/// Advances the fake clock by one 2-second poll tick and flushes microtasks.
Future<void> _advancePoll(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 2));
  await tester.pump();
}

/// Unmounts the app so any pending login timer is cancelled before the test
/// ends (the binding checks for leaked timers).
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

void main() {
  group('auth gate', () {
    testWidgets('signed-out users see LoginPage instead of the app shell', (
      tester,
    ) async {
      final FakeAuthRepository auth = await _pumpLoggedOut(tester);

      expect(find.byType(LoginPage), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('login-page')), findsOneWidget);
      expect(find.byType(AppSidebar), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('file-row-folder-resources')),
        findsNothing,
      );
      // QR tab auto-starts and shows the waiting hint + QR image.
      expect(
        find.byKey(const ValueKey<String>('login-qr-panel')),
        findsOneWidget,
      );
      expect(find.text('请使用百度网盘 App 扫码登录'), findsOneWidget);
      expect(find.text('打开 App → 右上角「+」→ 扫一扫'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('login-qr-image')),
        findsOneWidget,
      );
      expect(find.text('刷新二维码'), findsOneWidget);
      expect(find.text('打开登录链接'), findsOneWidget);
      expect(find.text('BaiduPCS'), findsOneWidget);
      expect(auth.qrStartCalls, 1);
      expect(auth.qrPollCalls, 0);
      expect(tester.takeException(), isNull);

      await _unmount(tester);
    });

    testWidgets('shows a branded loading view while currentUser is pending', (
      tester,
    ) async {
      final FakeAuthRepository auth = FakeAuthRepository(
        latency: const Duration(milliseconds: 300),
      );
      await pumpTestApp(
        tester,
        settle: false,
        overrides: [authRepositoryProvider.overrideWithValue(auth)],
      );

      expect(
        find.byKey(const ValueKey<String>('auth-gate-loading')),
        findsOneWidget,
      );
      expect(find.text('正在确认登录状态…'), findsOneWidget);
      expect(find.byType(AppSidebar), findsNothing);
      expect(find.byType(LoginPage), findsNothing);

      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('auth-gate-loading')),
        findsNothing,
      );
      expect(find.byType(AppSidebar), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('file-row-folder-resources')),
        findsOneWidget,
      );
      expect(find.text('示例账号'), findsOneWidget);
    });

    testWidgets(
      'auth gate error shows Core message and retry re-checks the session',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          initialUser: null,
          currentUserError: const CoreException(
            code: 'not_ready',
            message: 'Core 尚未初始化',
            retryable: true,
          ),
        );
        await pumpTestApp(
          tester,
          overrides: [authRepositoryProvider.overrideWithValue(auth)],
        );

        expect(
          find.byKey(const ValueKey<String>('auth-gate-error')),
          findsOneWidget,
        );
        expect(find.text('无法读取账号状态'), findsOneWidget);
        expect(find.text('Core 尚未初始化'), findsOneWidget);
        expect(find.text('请确认本地 Core 已正常启动，然后重试。'), findsOneWidget);
        expect(find.byType(LoginPage), findsNothing);
        expect(find.byType(AppSidebar), findsNothing);

        auth.currentUserError = null;
        await tester.tap(find.byKey(const ValueKey<String>('auth-gate-retry')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('auth-gate-error')),
          findsNothing,
        );
        expect(find.byType(LoginPage), findsOneWidget);
        expect(find.text('请使用百度网盘 App 扫码登录'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await _unmount(tester);
      },
    );
  });

  group('QR login', () {
    testWidgets(
      'waiting → scanned → success enters the workspace and stops polling',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          initialUser: null,
          qrSequence: const <QrLoginStatus>[
            QrLoginStatus(state: QrLoginState.scanned),
            QrLoginStatus(state: QrLoginState.success),
          ],
        );
        await _pumpLoggedOut(tester, auth: auth);

        expect(find.text('请使用百度网盘 App 扫码登录'), findsOneWidget);
        expect(auth.qrPollCalls, 0);

        await _advancePoll(tester);
        await tester.pumpAndSettle();
        expect(auth.qrPollCalls, 1);
        expect(find.text('已扫码，请在手机上确认登录'), findsOneWidget);
        expect(find.text('已扫码'), findsOneWidget);
        expect(find.byType(LoginPage), findsOneWidget);

        await _advancePoll(tester);
        await tester.pumpAndSettle();
        expect(auth.qrPollCalls, 2);
        expect(find.byType(LoginPage), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('auth-gate-loading')),
          findsNothing,
        );
        expect(find.byType(AppSidebar), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('file-row-folder-resources')),
          findsOneWidget,
        );
        expect(find.text('示例账号'), findsWidgets);
        expect(find.text('VIP 2 · UID 100001'), findsOneWidget);

        // Success is terminal: no more polls even after several intervals.
        await tester.pump(const Duration(seconds: 6));
        await tester.pump();
        expect(auth.qrPollCalls, 2);
        expect(auth.qrStartCalls, 1);
        expect(auth.maxConcurrentQrPolls, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'expired stops polling, refresh starts a new session and can succeed',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          initialUser: null,
          qrSequence: const <QrLoginStatus>[
            QrLoginStatus(state: QrLoginState.expired),
            QrLoginStatus(state: QrLoginState.success),
          ],
        );
        await _pumpLoggedOut(tester, auth: auth);

        await _advancePoll(tester);
        await tester.pumpAndSettle();
        expect(auth.qrPollCalls, 1);
        expect(find.text('二维码已过期，请刷新后重试'), findsOneWidget);
        expect(find.text('已过期'), findsOneWidget);
        expect(find.byType(LoginPage), findsOneWidget);

        // Auto-polling really stopped while expired.
        await tester.pump(const Duration(seconds: 5));
        await tester.pump();
        expect(auth.qrPollCalls, 1);

        final Finder refresh = find.byKey(
          const ValueKey<String>('login-qr-refresh'),
        );
        expect(refresh, findsOneWidget);
        final FilledButton refreshButton = tester.widget<FilledButton>(refresh);
        expect(refreshButton.onPressed, isNotNull);
        await tester.tap(refresh);
        await tester.pumpAndSettle();

        expect(auth.qrStartCalls, 2);
        expect(auth.qrPollCalls, 1);
        expect(find.text('请使用百度网盘 App 扫码登录'), findsOneWidget);
        expect(find.text('已过期'), findsNothing);

        await _advancePoll(tester);
        await tester.pumpAndSettle();
        expect(auth.qrPollCalls, 2);
        expect(find.byType(LoginPage), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('file-row-folder-resources')),
          findsOneWidget,
        );
        expect(auth.polledSigns, <String>['fake-sign-1', 'fake-sign-2']);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('failed status shows Core reason and stops polling', (
      tester,
    ) async {
      final FakeAuthRepository auth = FakeAuthRepository(
        initialUser: null,
        qrSequence: const <QrLoginStatus>[
          QrLoginStatus(state: QrLoginState.failed, reason: '二维码已被使用，请刷新二维码'),
        ],
      );
      await _pumpLoggedOut(tester, auth: auth);

      await _advancePoll(tester);
      await tester.pumpAndSettle();
      expect(auth.qrPollCalls, 1);
      expect(find.text('二维码已被使用，请刷新二维码'), findsOneWidget);
      expect(find.text('登录失败'), findsOneWidget);
      expect(find.byType(LoginPage), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('login-cookie-field')),
        findsNothing,
      );

      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(auth.qrPollCalls, 1);

      await tester.tap(find.byKey(const ValueKey<String>('login-qr-refresh')));
      await tester.pumpAndSettle();
      expect(auth.qrStartCalls, 2);
      expect(find.text('请使用百度网盘 App 扫码登录'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _unmount(tester);
    });

    testWidgets(
      'start failure shows Core message and retry generates a QR code',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          initialUser: null,
          startQrError: const CoreException(
            code: 'network_error',
            message: '无法连接百度服务器，请检查网络',
            retryable: true,
          ),
          qrSequence: const <QrLoginStatus>[
            QrLoginStatus(state: QrLoginState.success),
          ],
        );
        await _pumpLoggedOut(tester, auth: auth);

        expect(find.byType(LoginPage), findsOneWidget);
        expect(find.text('无法连接百度服务器，请检查网络'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('login-qr-image')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('login-qr-open-link')),
          findsNothing,
        );
        expect(auth.qrPollCalls, 0);

        auth.startQrError = null;
        await tester.tap(
          find.byKey(const ValueKey<String>('login-qr-refresh')),
        );
        await tester.pumpAndSettle();
        expect(auth.qrStartCalls, 2);
        expect(find.text('无法连接百度服务器，请检查网络'), findsNothing);
        expect(find.text('请使用百度网盘 App 扫码登录'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('login-qr-image')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('login-qr-open-link')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        await _unmount(tester);
      },
    );

    testWidgets(
      'invalid QR image shows a placeholder with refresh and open-link actions',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          initialUser: null,
          qrImageBase64: 'data:image/png;base64,@@@not-an-image@@@',
        );
        await _pumpLoggedOut(tester, auth: auth);

        expect(find.byType(LoginPage), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('login-qr-image')),
          findsNothing,
        );
        expect(find.text('二维码图片加载失败，请刷新或打开链接'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('login-qr-refresh')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('login-qr-open-link')),
          findsOneWidget,
        );
        expect(find.text('请使用百度网盘 App 扫码登录'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await _unmount(tester);
      },
    );

    testWidgets('Core PNG data URI is rendered by Image.memory', (
      tester,
    ) async {
      final FakeAuthRepository auth = FakeAuthRepository(
        initialUser: null,
        qrImageBase64: 'data:image/png;base64,$fakeQrImageBase64',
      );
      await _pumpLoggedOut(tester, auth: auth);

      expect(
        find.byKey(const ValueKey<String>('login-qr-image')),
        findsOneWidget,
      );
      expect(find.text('二维码图片加载失败，请刷新或打开链接'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);

      await _unmount(tester);
    });

    testWidgets(
      'polling never overlaps and a slow poll is awaited before the next one',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          initialUser: null,
          qrSequence: const <QrLoginStatus>[
            QrLoginStatus(state: QrLoginState.waiting),
            QrLoginStatus(state: QrLoginState.waiting),
            QrLoginStatus(state: QrLoginState.success),
          ],
          qrPollDelay: const Duration(seconds: 5),
        );
        await _pumpLoggedOut(tester, auth: auth);
        expect(auth.qrPollCalls, 0);

        // t=2s: first poll starts and stays in flight until t=7s.
        await tester.pump(const Duration(seconds: 2));
        await tester.pump();
        expect(auth.qrPollCalls, 1);
        expect(auth.maxConcurrentQrPolls, 1);
        await tester.pump(const Duration(seconds: 3)); // t=5s
        await tester.pump();
        expect(auth.qrPollCalls, 1);
        expect(auth.maxConcurrentQrPolls, 1);

        // t=7s: first poll completes (waiting); next tick is scheduled for t=9s.
        await tester.pump(const Duration(seconds: 2));
        await tester.pump();
        expect(auth.qrPollCalls, 1);
        expect(find.text('请使用百度网盘 App 扫码登录'), findsOneWidget);

        // t=9s → second poll starts; completes at t=14s; third starts at t=16s.
        await tester.pump(const Duration(seconds: 2));
        await tester.pump();
        expect(auth.qrPollCalls, 2);
        expect(auth.maxConcurrentQrPolls, 1);
        await tester.pump(const Duration(seconds: 5));
        await tester.pump();
        expect(auth.qrPollCalls, 2);
        await tester.pump(const Duration(seconds: 2));
        await tester.pump();
        expect(auth.qrPollCalls, 3);
        expect(auth.maxConcurrentQrPolls, 1);

        // Third poll succeeds at t=21s → workspace.
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        expect(auth.qrPollCalls, 3);
        expect(auth.maxConcurrentQrPolls, 1);
        expect(find.byType(LoginPage), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('file-row-folder-resources')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'switching to the Cookie tab cancels the pending QR timer; coming back starts fresh',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(initialUser: null);
        await _pumpLoggedOut(tester, auth: auth);
        expect(auth.qrStartCalls, 1);

        await tester.tap(
          find.byKey(const ValueKey<String>('login-tab-cookie')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('login-cookie-field')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('login-qr-panel')),
          findsNothing,
        );

        await tester.pump(const Duration(seconds: 6));
        await tester.pump();
        expect(auth.qrPollCalls, 0);

        await tester.tap(find.byKey(const ValueKey<String>('login-tab-qr')));
        await tester.pumpAndSettle();
        expect(auth.qrStartCalls, 2);
        expect(find.text('请使用百度网盘 App 扫码登录'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('login-qr-image')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        await _unmount(tester);
      },
    );
  });

  group('Cookie login', () {
    testWidgets(
      'empty or whitespace input is rejected without calling the repository',
      (tester) async {
        final FakeAuthRepository auth = await _pumpLoggedOut(tester);
        await tester.tap(
          find.byKey(const ValueKey<String>('login-tab-cookie')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('login-cookie-panel')),
          findsOneWidget,
        );
        expect(
          find.text('从浏览器 DevTools 复制完整 Cookie，包含 BDUSS、PTOKEN、STOKEN 等字段'),
          findsOneWidget,
        );
        expect(find.text('Cookie 仅用于登录百度网盘账号，并保存在本机 Core 中。'), findsOneWidget);
        expect(find.text('粘贴'), findsOneWidget);
        expect(find.text('登录'), findsOneWidget);

        final Finder submit = find.byKey(
          const ValueKey<String>('login-cookie-submit'),
        );
        await tester.tap(submit);
        await tester.pump();
        expect(find.text('请先粘贴或输入 Cookie'), findsOneWidget);
        expect(auth.attemptedCookies, isEmpty);
        expect(
          find.byKey(const ValueKey<String>('login-cookie-error')),
          findsNothing,
        );
        expect(find.byType(LoginPage), findsOneWidget);

        await tester.enterText(
          find.byKey(const ValueKey<String>('login-cookie-field')),
          '   ',
        );
        await tester.tap(submit);
        await tester.pump();
        expect(find.text('请先粘贴或输入 Cookie'), findsOneWidget);
        expect(auth.attemptedCookies, isEmpty);

        // Typing clears the validation error.
        await tester.enterText(
          find.byKey(const ValueKey<String>('login-cookie-field')),
          'BDUSS=draft',
        );
        await tester.pump();
        expect(find.text('请先粘贴或输入 Cookie'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('paste button fills the field from the system clipboard', (
      tester,
    ) async {
      final TestDefaultBinaryMessenger messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const String clipboard =
          'BDUSS=from-clipboard; PTOKEN=token; STOKEN=stoken';
      messenger.setMockMethodCallHandler(SystemChannels.platform, (
        MethodCall call,
      ) async {
        if (call.method == 'Clipboard.getData') {
          return <String, dynamic>{'text': clipboard};
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final FakeAuthRepository auth = await _pumpLoggedOut(tester);
      await tester.tap(find.byKey(const ValueKey<String>('login-tab-cookie')));
      await tester.pumpAndSettle();
      final Finder field = find.byKey(
        const ValueKey<String>('login-cookie-field'),
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('login-cookie-submit')),
      );
      await tester.pump();
      expect(find.text('请先粘贴或输入 Cookie'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('login-cookie-paste')),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, clipboard);
      expect(find.text('请先粘贴或输入 Cookie'), findsNothing);
      expect(auth.attemptedCookies, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'failed cookie login shows Core message, clears on edit and retry succeeds',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          initialUser: null,
          cookieLoginError: const CoreException(
            code: 'invalid_argument',
            message: 'Cookie 无效或已过期，请从浏览器重新复制',
            retryable: false,
          ),
        );
        await _pumpLoggedOut(tester, auth: auth);
        await tester.tap(
          find.byKey(const ValueKey<String>('login-tab-cookie')),
        );
        await tester.pumpAndSettle();
        final Finder field = find.byKey(
          const ValueKey<String>('login-cookie-field'),
        );
        final Finder submit = find.byKey(
          const ValueKey<String>('login-cookie-submit'),
        );

        await tester.enterText(field, 'BDUSS=bad; PTOKEN=bad');
        await tester.tap(submit);
        await tester.pumpAndSettle();

        expect(auth.attemptedCookies, <String>['BDUSS=bad; PTOKEN=bad']);
        expect(
          find.byKey(const ValueKey<String>('login-cookie-error')),
          findsOneWidget,
        );
        expect(find.text('Cookie 无效或已过期，请从浏览器重新复制'), findsOneWidget);
        expect(find.byType(LoginPage), findsOneWidget);
        expect(find.byType(AppSidebar), findsNothing);
        final FilledButton failedButton = tester.widget<FilledButton>(submit);
        expect(failedButton.onPressed, isNotNull);
        expect(find.text('正在登录…'), findsNothing);

        // Editing clears the server error banner.
        await tester.enterText(field, _cookieSample);
        await tester.pump();
        expect(
          find.byKey(const ValueKey<String>('login-cookie-error')),
          findsNothing,
        );
        expect(find.text('Cookie 无效或已过期，请从浏览器重新复制'), findsNothing);

        auth.cookieLoginError = null;
        await tester.tap(submit);
        await tester.pumpAndSettle();
        expect(auth.attemptedCookies, <String>[
          'BDUSS=bad; PTOKEN=bad',
          _cookieSample,
        ]);
        expect(find.byType(LoginPage), findsNothing);
        expect(find.byType(AppSidebar), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('file-row-folder-resources')),
          findsOneWidget,
        );
        expect(find.text('示例账号'), findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'submit shows a loading state, trims cookies and normal success has no warning bar',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          initialUser: null,
          latency: const Duration(milliseconds: 300),
          cookieLoginMessage: '登录成功，账号已预热',
        );
        await _pumpLoggedOut(tester, auth: auth);
        await tester.tap(
          find.byKey(const ValueKey<String>('login-tab-cookie')),
        );
        await tester.pumpAndSettle();

        final Finder field = find.byKey(
          const ValueKey<String>('login-cookie-field'),
        );
        final Finder submit = find.byKey(
          const ValueKey<String>('login-cookie-submit'),
        );
        await tester.enterText(field, '  $_cookieSample  ');
        await tester.tap(submit);
        await tester.pump();

        expect(find.text('正在登录…'), findsOneWidget);
        expect(find.text('登录'), findsNothing);
        final FilledButton busyButton = tester.widget<FilledButton>(submit);
        expect(busyButton.onPressed, isNull);
        expect(find.byType(LoginPage), findsOneWidget);

        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        expect(auth.attemptedCookies, <String>[_cookieSample]);
        expect(find.byType(LoginPage), findsNothing);
        expect(find.byType(AppSidebar), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('file-row-folder-resources')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('auth-warmup-notice')),
          findsNothing,
        );
        expect(find.text('示例账号'), findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'warm-up warning message is shown as a dismissible notice bar in the workspace',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          initialUser: null,
          cookieLoginMessage: '登录成功，但账号信息未预热：预热失败',
        );
        await _pumpLoggedOut(tester, auth: auth);
        await tester.tap(
          find.byKey(const ValueKey<String>('login-tab-cookie')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey<String>('login-cookie-field')),
          _cookieSample,
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('login-cookie-submit')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(LoginPage), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('file-row-folder-resources')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('auth-warmup-notice')),
          findsOneWidget,
        );
        expect(find.text('登录成功，但账号信息未预热：预热失败'), findsOneWidget);
        expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey<String>('auth-warmup-dismiss')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('auth-warmup-notice')),
          findsNothing,
        );
        expect(find.text('登录成功，但账号信息未预热：预热失败'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('account & layout', () {
    testWidgets(
      'settings account section shows avatar, name, VIP, UID and storage; logout confirms and returns to login',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository();
        final AppHarness harness = await pumpTestApp(
          tester,
          overrides: [authRepositoryProvider.overrideWithValue(auth)],
        );

        // Sidebar account card now renders the real AuthUser instead of a static label.
        expect(find.text('示例账号'), findsOneWidget);
        expect(find.text('VIP 2 · UID 100001'), findsOneWidget);

        await goTo(tester, harness, '/settings');
        expect(find.text('账号'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('settings-account-avatar')),
          findsOneWidget,
        );
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey<String>('settings-account-name')),
              )
              .data,
          '示例账号',
        );
        expect(
          find.byKey(const ValueKey<String>('settings-account-vip')),
          findsOneWidget,
        );
        expect(find.text('VIP 2'), findsOneWidget);
        expect(
          tester
              .widget<Text>(
                find.byKey(const ValueKey<String>('settings-account-meta')),
              )
              .data,
          '@baidupcs_demo · UID 100001',
        );
        expect(
          find.byKey(const ValueKey<String>('settings-account-storage')),
          findsOneWidget,
        );
        expect(find.text('存储空间'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('settings-account-storage-bar')),
          findsOneWidget,
        );
        expect(find.text('退出登录'), findsOneWidget);
        expect(auth.logoutCalls, 0);

        // Open dialog → cancel keeps the session.
        await tester.tap(
          find.byKey(const ValueKey<String>('settings-logout-button')),
        );
        await tester.pumpAndSettle();
        expect(find.text('退出当前账号？'), findsOneWidget);
        expect(find.textContaining('退出后需要重新登录'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey<String>('logout-cancel')));
        await tester.pumpAndSettle();
        expect(auth.logoutCalls, 0);
        expect(
          find.byKey(const ValueKey<String>('settings-logout-button')),
          findsOneWidget,
        );
        expect(find.byType(LoginPage), findsNothing);

        // Open dialog → confirm logs out and returns to the login page.
        await tester.tap(
          find.byKey(const ValueKey<String>('settings-logout-button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey<String>('logout-confirm')));
        await tester.pumpAndSettle();
        expect(auth.logoutCalls, 1);
        expect(find.byType(LoginPage), findsOneWidget);
        expect(find.byType(AppSidebar), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('settings-logout-button')),
          findsNothing,
        );
        expect(find.text('请使用百度网盘 App 扫码登录'), findsOneWidget);
        expect(auth.qrStartCalls, 1);
        expect(tester.takeException(), isNull);

        await _unmount(tester);
      },
    );

    testWidgets(
      'logout then cookie login as another user lands on files, refreshes data and updates the account card',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          cookieUser: const AuthUser(
            uid: '777',
            username: 'cookie-user',
            nickname: 'Cookie 用户',
            vipType: 1,
            vipLevel: 0,
          ),
        );
        final FakeBackend backend = FakeBackend(latency: Duration.zero);
        final _CountingFilesRepository files = _CountingFilesRepository(
          FakeFilesRepository(backend),
        );
        final _CountingTransfersRepository transfers =
            _CountingTransfersRepository(FakeTransfersRepository(backend));
        final AppHarness harness = await pumpTestApp(
          tester,
          overrides: [
            authRepositoryProvider.overrideWithValue(auth),
            filesRepositoryProvider.overrideWithValue(files),
            transfersRepositoryProvider.overrideWithValue(transfers),
          ],
        );

        expect(
          find.byKey(const ValueKey<String>('file-row-folder-resources')),
          findsOneWidget,
        );
        final int filesBefore = files.listDirectoryCalls;
        final int transfersBefore = transfers.listCalls;
        expect(filesBefore, greaterThanOrEqualTo(1));
        expect(transfersBefore, greaterThanOrEqualTo(1));

        await goTo(tester, harness, '/settings');
        await tester.tap(
          find.byKey(const ValueKey<String>('settings-logout-button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey<String>('logout-confirm')));
        await tester.pumpAndSettle();
        expect(find.byType(LoginPage), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey<String>('login-tab-cookie')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey<String>('login-cookie-field')),
          _cookieSample,
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('login-cookie-submit')),
        );
        await tester.pumpAndSettle();

        // A new session always lands on the files workspace, even though the
        // router's previous location was /settings.
        expect(
          find.byKey(const ValueKey<String>('file-row-folder-resources')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('settings-logout-button')),
          findsNothing,
        );
        expect(find.byType(AppSidebar), findsOneWidget);
        expect(harness.container.read(routerProvider).state.uri.path, '/files');

        // Files & transfers controllers were invalidated on logout/login and
        // the remounted pages refetched from the repositories.
        expect(files.listDirectoryCalls, greaterThan(filesBefore));
        expect(transfers.listCalls, greaterThan(transfersBefore));

        // Account card reflects the new user rather than the previous demo one.
        expect(find.text('Cookie 用户'), findsOneWidget);
        expect(find.text('VIP · UID 777'), findsOneWidget);
        expect(find.text('示例账号'), findsNothing);
        expect(find.text('VIP 2 · UID 100001'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'phone-width login page works end-to-end (single column, no overflow)',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(initialUser: null);
        await _pumpLoggedOut(tester, auth: auth, size: const Size(400, 860));

        expect(find.byType(LoginPage), findsOneWidget);
        expect(find.text('让云端文件，\n触手可及。'), findsNothing);
        expect(find.text('BaiduPCS'), findsOneWidget);
        expect(find.text('登录百度网盘'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('login-qr-image')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('login-qr-refresh')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        await tester.tap(
          find.byKey(const ValueKey<String>('login-tab-cookie')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('login-cookie-field')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        await tester.enterText(
          find.byKey(const ValueKey<String>('login-cookie-field')),
          'BDUSS=mobile; PTOKEN=mobile',
        );
        final Finder submit = find.byKey(
          const ValueKey<String>('login-cookie-submit'),
        );
        await tester.ensureVisible(submit);
        await tester.pumpAndSettle();
        await tester.tap(submit);
        await tester.pumpAndSettle();

        expect(find.byType(LoginPage), findsNothing);
        expect(find.byType(AppSidebar), findsNothing);
        expect(find.byType(NavigationBar), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('file-row-folder-resources')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'small phone (360×640) can scroll to submit a cookie login without overflow',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(initialUser: null);
        await _pumpLoggedOut(tester, auth: auth, size: const Size(360, 640));
        await tester.tap(
          find.byKey(const ValueKey<String>('login-tab-cookie')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('登录百度网盘'), findsOneWidget);
        await tester.ensureVisible(
          find.byKey(const ValueKey<String>('login-cookie-submit')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await _unmount(tester);
      },
    );

    testWidgets('login page uses English copy and respects the dark theme', (
      tester,
    ) async {
      final FakeAuthRepository auth = FakeAuthRepository(initialUser: null);
      await _pumpLoggedOut(
        tester,
        auth: auth,
        preferences: const AppPreferences(
          themeMode: ThemeMode.dark,
          locale: AppLocalePreference.en,
        ),
      );

      expect(find.text('Sign in to Baidu Netdisk'), findsOneWidget);
      expect(find.text('QR code'), findsOneWidget);
      expect(find.text('Cookie'), findsOneWidget);
      expect(
        find.text('Scan with the Baidu Netdisk app to sign in'),
        findsOneWidget,
      );
      expect(
        find.text('Open the app → “+” at the top right → Scan'),
        findsOneWidget,
      );
      expect(find.text('Refresh code'), findsOneWidget);
      expect(find.text('Open sign-in link'), findsOneWidget);
      expect(find.text('RUST CORE'), findsOneWidget);
      final BuildContext context = tester.element(find.byType(LoginPage));
      expect(Theme.of(context).brightness, Brightness.dark);

      await tester.tap(find.byKey(const ValueKey<String>('login-tab-cookie')));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Paste the full Cookie header from your browser DevTools, including BDUSS, PTOKEN, STOKEN and more',
        ),
        findsOneWidget,
      );
      expect(find.text('Paste'), findsOneWidget);
      expect(find.text('Sign in'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _unmount(tester);
    });
  });
}

class _CountingFilesRepository implements FilesRepository {
  _CountingFilesRepository(this._inner);

  final FilesRepository _inner;
  int listDirectoryCalls = 0;

  @override
  Future<DirectoryListing> listDirectory(String folderId) {
    listDirectoryCalls++;
    return _inner.listDirectory(folderId);
  }

  @override
  Future<List<FileEntry>> search(String query) => _inner.search(query);

  @override
  Future<void> rename(String fileId, String newName) =>
      _inner.rename(fileId, newName);

  @override
  Future<void> delete(List<String> fileIds) => _inner.delete(fileIds);

  @override
  Future<void> createFolder(String parentId, String name) =>
      _inner.createFolder(parentId, name);

  @override
  Future<String> remotePathForFolder(String folderId) =>
      _inner.remotePathForFolder(folderId);
}

class _CountingTransfersRepository implements TransfersRepository {
  _CountingTransfersRepository(this._inner);

  final TransfersRepository _inner;
  int listCalls = 0;

  @override
  Future<List<TransferTask>> list(TransferKind kind) {
    listCalls++;
    return _inner.list(kind);
  }

  @override
  Future<TransferTask> pause(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) => _inner.pause(taskId, kind: kind, isFolder: isFolder);

  @override
  Future<TransferTask> resume(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) => _inner.resume(taskId, kind: kind, isFolder: isFolder);

  @override
  Future<TransferTask> retry(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) => _inner.retry(taskId, kind: kind, isFolder: isFolder);

  @override
  Future<void> remove(
    String taskId, {
    TransferKind kind = TransferKind.download,
    bool isFolder = false,
  }) => _inner.remove(taskId, kind: kind, isFolder: isFolder);

  @override
  Future<List<TransferTask>> enqueueDownloads(List<FileEntry> entries) =>
      _inner.enqueueDownloads(entries);

  @override
  Future<UploadFilesResult> enqueueUploadFiles({
    required List<String> localPaths,
    required String remoteDirectory,
    bool encrypt = false,
    String? conflictStrategy,
    bool? skipRapidUpload,
  }) => _inner.enqueueUploadFiles(
    localPaths: localPaths,
    remoteDirectory: remoteDirectory,
    encrypt: encrypt,
    conflictStrategy: conflictStrategy,
    skipRapidUpload: skipRapidUpload,
  );

  @override
  Future<String> enqueueFolderUpload({
    required String localFolder,
    required String remoteFolder,
    bool encrypt = false,
    String? conflictStrategy,
    bool? skipRapidUpload,
  }) => _inner.enqueueFolderUpload(
    localFolder: localFolder,
    remoteFolder: remoteFolder,
    encrypt: encrypt,
    conflictStrategy: conflictStrategy,
    skipRapidUpload: skipRapidUpload,
  );

  @override
  Future<UploadScanStatus> getScanStatus({required String scanTaskId}) =>
      _inner.getScanStatus(scanTaskId: scanTaskId);

  @override
  Future<void> cancelScan({required String scanTaskId}) =>
      _inner.cancelScan(scanTaskId: scanTaskId);

  @override
  Future<int> clearCompletedUploads() => _inner.clearCompletedUploads();

  @override
  Future<int> clearFailedUploads() => _inner.clearFailedUploads();
}
