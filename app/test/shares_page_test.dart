import 'package:baidupcs_app/app/router.dart';
import 'package:baidupcs_app/core/utils/app_formatters.dart';
import 'package:baidupcs_app/data/fake_auth_repository.dart';
import 'package:baidupcs_app/data/fake_share_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/features/auth/auth_controller.dart';
import 'package:baidupcs_app/features/auth/login_page.dart';
import 'package:baidupcs_app/features/shares/shares_controller.dart';
import 'package:baidupcs_app/features/shares/shares_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Ref;
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/fake_app_clipboard.dart';
import 'helpers/test_app.dart';

const AuthUser _secondUser = AuthUser(
  uid: '200002',
  username: 'second_account',
  nickname: '二号账号',
);

ShareRecord _share({
  required String id,
  String path = '/资料/测试',
  String? shortLink,
  int status = 0,
  int public = 1,
  int expiredType = 0,
  int? expiredTimeSeconds,
  int viewCount = 0,
  int? downloadCount = 0,
  int? transferCount = 0,
  List<int> fsIds = const <int>[1],
}) {
  return ShareRecord(
    shareId: id,
    fsIds: fsIds,
    shortLink: shortLink ?? 'https://pan.baidu.com/s/1$id',
    status: status,
    public: public,
    typicalCategory: 0,
    typicalPath: path,
    expiredType: expiredType,
    expiredTimeSeconds:
        expiredTimeSeconds ??
        DateTime.now().add(const Duration(days: 10)).millisecondsSinceEpoch ~/
            1000,
    viewCount: viewCount,
    downloadCount: downloadCount,
    transferCount: transferCount,
  );
}

Future<AppHarness> _openShares(
  WidgetTester tester, {
  FakeShareRepository? repo,
  FakeAppClipboard? clipboard,
  Size size = const Size(1440, 1300),
  List<Override> extra = const <Override>[],
}) async {
  final FakeShareRepository repository = repo ?? FakeShareRepository();
  final FakeAppClipboard clip = clipboard ?? FakeAppClipboard();
  final AppHarness harness = await pumpTestApp(
    tester,
    size: size,
    overrides: <Override>[
      shareRepositoryProvider.overrideWithValue(repository),
      appClipboardProvider.overrideWithValue(clip),
      ...extra,
    ],
  );
  await goTo(tester, harness, '/shares');
  return harness;
}

Finder _card(String id) => find.byKey(ValueKey<String>('share-card-$id'));

String _textOfKey(WidgetTester tester, String key) {
  return tester.widget<Text>(find.byKey(ValueKey<String>(key))).data ?? '';
}

String _tagText(WidgetTester tester, String tagKey) {
  final Finder text = find.descendant(
    of: find.byKey(ValueKey<String>(tagKey)),
    matching: find.byType(Text),
  );
  return tester.widget<Text>(text.first).data ?? '';
}

Future<void> _openModifyDialog(WidgetTester tester, String id) async {
  await tester.tap(find.byKey(ValueKey<String>('share-modify-expire-$id')));
  await tester.pumpAndSettle();
  expect(
    find.byKey(const ValueKey<String>('share-expire-dialog')),
    findsOneWidget,
  );
}

void main() {
  group('SharesPage list / states', () {
    testWidgets(
      'renders demo cards with path/link, normal/abnormal, expiry, visibility, file count, stats and per-card actions; detail is never fetched eagerly',
      (tester) async {
        final FakeShareRepository repo = FakeShareRepository();
        await _openShares(tester, repo: repo);

        expect(find.byType(SharesPage), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('shares-page')),
          findsOneWidget,
        );
        expect(find.text('我的分享'), findsOneWidget);
        expect(find.text('管理已发出的分享链接、提取码与有效期'), findsOneWidget);
        expect(repo.listPages, <int>[1]);
        expect(repo.detailCalls, 0);
        expect(
          find.byKey(const ValueKey<String>('shares-refresh-button')),
          findsOneWidget,
        );

        for (final String id in <String>['10001', '10002', '10003']) {
          expect(_card(id), findsOneWidget);
        }
        final List<ShareRecord> records = repo.records;
        final ShareRecord limited = records[0];

        // Record 1: normal, limited (shows formatted expiry time), public.
        expect(_textOfKey(tester, 'share-path-10001'), limited.typicalPath);
        expect(_textOfKey(tester, 'share-link-10001'), limited.displayUrl);
        expect(_tagText(tester, 'share-status-10001'), '正常');
        expect(
          _tagText(tester, 'share-expiry-10001'),
          '有效期至 ${AppFormatters.dateTime(limited.expiredAt!)}',
        );
        expect(_tagText(tester, 'share-visibility-10001'), '公开');
        expect(_tagText(tester, 'share-file-count-10001'), '2 个文件');
        expect(_textOfKey(tester, 'share-view-count-10001'), '浏览 128');
        expect(_textOfKey(tester, 'share-download-count-10001'), '下载 12');
        expect(_textOfKey(tester, 'share-save-count-10001'), '保存 5');
        for (final String key in <String>[
          'share-copy-link-10001',
          'share-copy-pwd-10001',
          'share-modify-expire-10001',
          'share-cancel-10001',
        ]) {
          expect(find.byKey(ValueKey<String>(key)), findsOneWidget);
        }
        expect(
          find.descendant(
            of: _card('10001'),
            matching: find.byIcon(Icons.folder_rounded),
          ),
          findsOneWidget,
          reason: 'path without extension renders a folder icon',
        );

        // Record 2: normal/permanent/private, normalized bare link, null
        // downloadCount shown as 0.
        expect(
          _textOfKey(tester, 'share-link-10002'),
          'https://pan.baidu.com/s/1demoPermanent',
        );
        expect(_tagText(tester, 'share-status-10002'), '正常');
        expect(_tagText(tester, 'share-expiry-10002'), '永久有效');
        expect(_tagText(tester, 'share-visibility-10002'), '私密');
        expect(_tagText(tester, 'share-file-count-10002'), '1 个文件');
        expect(_textOfKey(tester, 'share-download-count-10002'), '下载 0');
        expect(_textOfKey(tester, 'share-save-count-10002'), '保存 3');
        expect(
          find.descendant(
            of: _card('10002'),
            matching: find.byIcon(Icons.insert_drive_file_outlined),
          ),
          findsWidgets,
        );

        // Record 3: abnormal + expired, private, null transferCount shown as 0,
        // video path uses the play icon.
        expect(_tagText(tester, 'share-status-10003'), '异常');
        expect(_tagText(tester, 'share-expiry-10003'), '已过期');
        expect(_tagText(tester, 'share-visibility-10003'), '私密');
        expect(_tagText(tester, 'share-file-count-10003'), '3 个文件');
        expect(_textOfKey(tester, 'share-view-count-10003'), '浏览 9');
        expect(_textOfKey(tester, 'share-download-count-10003'), '下载 0');
        expect(_textOfKey(tester, 'share-save-count-10003'), '保存 0');
        expect(
          find.descendant(
            of: _card('10003'),
            matching: find.byIcon(Icons.play_circle_fill_rounded),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'shows skeleton during initial load and when invalidated, hiding retained old shares until new data arrives',
      (tester) async {
        final FakeShareRepository repo = FakeShareRepository()
          ..latency = const Duration(milliseconds: 100);
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1200),
          overrides: <Override>[
            shareRepositoryProvider.overrideWithValue(repo),
            appClipboardProvider.overrideWithValue(FakeAppClipboard()),
          ],
        );
        harness.container.read(routerProvider).go('/shares');
        await tester.pump();
        await tester.pump();
        expect(
          find.byKey(const ValueKey<String>('shares-skeleton')),
          findsOneWidget,
        );
        expect(_card('10001'), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('shares-empty-state')),
          findsNothing,
        );

        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('shares-skeleton')),
          findsNothing,
        );
        expect(_card('10001'), findsOneWidget);
        expect(repo.listCalls, 1);

        // Provider invalidation (account change) hides the old snapshot behind
        // the skeleton until the new repository/page data resolves.
        repo
          ..latency = const Duration(milliseconds: 100)
          ..replaceRecords(<ShareRecord>[
            _share(
              id: '777',
              path: '/新账号/新分享',
              expiredType: 1,
              expiredTimeSeconds: 0,
            ),
          ]);
        harness.container.invalidate(sharesProvider);
        await tester.pump();
        expect(
          find.byKey(const ValueKey<String>('shares-skeleton')),
          findsOneWidget,
        );
        expect(_card('10001'), findsNothing);
        expect(_card('777'), findsNothing);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('shares-skeleton')),
          findsNothing,
        );
        expect(_card('777'), findsOneWidget);
        expect(_card('10001'), findsNothing);
        expect(repo.listCalls, 2);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'empty state guides to the Files page and header refresh works on an empty snapshot',
      (tester) async {
        final FakeShareRepository repo = FakeShareRepository(
          initialRecords: const <ShareRecord>[],
        );
        final AppHarness harness = await _openShares(tester, repo: repo);
        expect(
          find.byKey(const ValueKey<String>('shares-empty-state')),
          findsOneWidget,
        );
        expect(find.text('还没有分享'), findsOneWidget);
        expect(find.textContaining('在文件页选择文件或文件夹并点击「分享」'), findsOneWidget);
        expect(find.text('去文件页分享'), findsOneWidget);
        expect(repo.listCalls, 1);

        final Finder refresh = find.byKey(
          const ValueKey<String>('shares-refresh-button'),
        );
        expect(tester.widget<OutlinedButton>(refresh).onPressed, isNotNull);
        await tester.tap(refresh);
        await tester.pumpAndSettle();
        expect(repo.listCalls, 2);
        expect(repo.listPages, <int>[1, 1]);
        expect(
          find.byKey(const ValueKey<String>('shares-empty-state')),
          findsOneWidget,
        );

        await tester.tap(find.text('去文件页分享'));
        await tester.pumpAndSettle();
        expect(harness.container.read(routerProvider).state.uri.path, '/files');
        expect(
          find.byKey(const ValueKey<String>('file-row-folder-resources')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'initial load failure shows Core message + retry; retry reloads and shows records',
      (tester) async {
        final FakeShareRepository repo = FakeShareRepository()
          ..listError = const CoreException(
            code: 'internal',
            message: '获取分享列表失败: 上游超时',
            retryable: true,
          );
        await _openShares(tester, repo: repo);
        expect(
          find.byKey(const ValueKey<String>('shares-error-state')),
          findsOneWidget,
        );
        expect(find.text('分享列表加载失败'), findsOneWidget);
        expect(find.text('获取分享列表失败: 上游超时'), findsOneWidget);
        expect(find.text('重试'), findsOneWidget);
        expect(_card('10001'), findsNothing);
        expect(
          tester
              .widget<OutlinedButton>(
                find.byKey(const ValueKey<String>('shares-refresh-button')),
              )
              .onPressed,
          isNull,
        );
        expect(repo.listCalls, 1);

        repo.listError = null;
        await tester.tap(find.text('重试'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('shares-error-state')),
          findsNothing,
        );
        expect(_card('10001'), findsOneWidget);
        expect(repo.listCalls, 2);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('SharesPage refresh / copy', () {
    testWidgets(
      'refresh button shows loading/prevents duplicate taps, keeps list + SnackBar on failure, updates on success; pull-to-refresh also reloads page 1',
      (tester) async {
        final FakeShareRepository repo = FakeShareRepository();
        await _openShares(tester, repo: repo);
        expect(repo.listCalls, 1);
        final Finder refresh = find.byKey(
          const ValueKey<String>('shares-refresh-button'),
        );
        repo
          ..replaceRecords(<ShareRecord>[
            _share(
              id: '9001',
              path: '/刷新后的分享',
              expiredType: 1,
              expiredTimeSeconds: 0,
            ),
          ])
          ..latency = const Duration(milliseconds: 80);
        await tester.tap(refresh);
        await tester.pump();
        expect(repo.listCalls, 2);
        expect(tester.widget<OutlinedButton>(refresh).onPressed, isNull);
        expect(
          find.descendant(
            of: refresh,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        // All cards are temporarily read-only while refreshing.
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey<String>('share-cancel-10001')),
              )
              .onPressed,
          isNull,
        );
        await tester.tap(refresh, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 20));
        expect(repo.listCalls, 2);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pumpAndSettle();
        expect(repo.listCalls, 2);
        expect(_card('9001'), findsOneWidget);
        expect(_card('10001'), findsNothing);
        expect(tester.widget<OutlinedButton>(refresh).onPressed, isNotNull);

        repo.listError = const CoreException(
          code: 'internal',
          message: '刷新分享列表失败: 网络不可用',
          retryable: true,
        );
        await tester.tap(refresh);
        await tester.pumpAndSettle();
        expect(repo.listCalls, 3);
        expect(find.text('刷新分享列表失败: 网络不可用'), findsOneWidget);
        expect(_card('9001'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('shares-error-state')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('shares-skeleton')),
          findsNothing,
        );

        // Pull-to-refresh calls page 1 and replaces records.
        repo
          ..listError = null
          ..latency = Duration.zero
          ..replaceRecords(<ShareRecord>[
            _share(
              id: '9002',
              path: '/下拉刷新后的分享',
              expiredType: 1,
              expiredTimeSeconds: 0,
            ),
          ]);
        await tester.drag(
          find.byKey(const ValueKey<String>('shares-list')),
          const Offset(0, 350),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(repo.listCalls, 4);
        expect(repo.listPages.last, 1);
        expect(_card('9002'), findsOneWidget);
        expect(_card('9001'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'copy link writes normalized URL via injected clipboard, reports success/failure and never calls detail',
      (tester) async {
        final FakeShareRepository repo = FakeShareRepository();
        final FakeAppClipboard clip = FakeAppClipboard();
        await _openShares(tester, repo: repo, clipboard: clip);

        await tester.tap(
          find.byKey(const ValueKey<String>('share-copy-link-10002')),
        );
        await tester.pump();
        expect(clip.texts, <String>['https://pan.baidu.com/s/1demoPermanent']);
        expect(find.text('已复制分享链接'), findsOneWidget);
        expect(repo.detailCalls, 0);

        clip.error = Exception('clipboard unavailable');
        await tester.tap(
          find.byKey(const ValueKey<String>('share-copy-link-10001')),
        );
        await tester.pumpAndSettle();
        expect(find.text('复制失败，请手动复制'), findsOneWidget);
        expect(clip.texts, hasLength(1));
        expect(repo.detailCalls, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'copy link+passcode calls detail on demand with loading/disabled duplicate guard, writes link+code; detail failure shows Core message and re-enables',
      (tester) async {
        final FakeShareRepository repo = FakeShareRepository();
        final FakeAppClipboard clip = FakeAppClipboard();
        await _openShares(tester, repo: repo, clipboard: clip);
        expect(repo.detailCalls, 0);
        expect(clip.texts, isEmpty);

        repo.latency = const Duration(milliseconds: 80);
        final Finder copyPwd = find.byKey(
          const ValueKey<String>('share-copy-pwd-10001'),
        );
        await tester.tap(copyPwd);
        await tester.pump();
        expect(repo.detailCalls, 1);
        expect(repo.detailShareIds, <String>['10001']);
        expect(tester.widget<TextButton>(copyPwd).onPressed, isNull);
        expect(
          find.descendant(
            of: copyPwd,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        // Other operations on the same card are disabled while detail loads.
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey<String>('share-copy-link-10001')),
              )
              .onPressed,
          isNull,
        );
        await tester.tap(copyPwd, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 20));
        expect(repo.detailCalls, 1);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pumpAndSettle();
        expect(clip.texts, <String>[
          'https://pan.baidu.com/s/1demoActive 提取码：ab12',
        ]);
        expect(find.text('已复制分享链接和提取码'), findsOneWidget);
        expect(tester.widget<TextButton>(copyPwd).onPressed, isNotNull);

        repo
          ..latency = Duration.zero
          ..detailError = const CoreException(
            code: 'internal',
            message: '获取分享详情失败: errno=-62 分享已失效',
            retryable: false,
          );
        final Finder copyPwd2 = find.byKey(
          const ValueKey<String>('share-copy-pwd-10002'),
        );
        await tester.tap(copyPwd2);
        await tester.pumpAndSettle();
        expect(repo.detailCalls, 2);
        expect(repo.detailShareIds.last, '10002');
        expect(find.text('获取分享详情失败: errno=-62 分享已失效'), findsOneWidget);
        expect(clip.texts, hasLength(1));
        expect(tester.widget<TextButton>(copyPwd2).onPressed, isNotNull);
        expect(_card('10002'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('SharesPage modify expiry', () {
    testWidgets(
      'modify dialog offers 1/3/7/30/permanent with 7-day default; loading prevents duplicates; permanent update refreshes card/list and shows SnackBar',
      (tester) async {
        final FakeShareRepository repo = FakeShareRepository();
        await _openShares(tester, repo: repo);
        await _openModifyDialog(tester, '10001');
        expect(find.text('修改有效期'), findsWidgets);
        for (final String key in <String>[
          'share-expire-option-1',
          'share-expire-option-3',
          'share-expire-option-7',
          'share-expire-option-30',
          'share-expire-option-permanent',
        ]) {
          expect(
            find.byKey(ValueKey<String>(key)),
            findsOneWidget,
            reason: key,
          );
        }
        expect(
          find.descendant(
            of: find.byKey(const ValueKey<String>('share-expire-option-7')),
            matching: find.byIcon(Icons.radio_button_checked_rounded),
          ),
          findsOneWidget,
          reason: 'default selection is 7 days',
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('share-expire-option-permanent')),
        );
        await tester.pump();
        repo.latency = const Duration(milliseconds: 80);
        final Finder confirm = find.byKey(
          const ValueKey<String>('share-expire-confirm'),
        );
        await tester.tap(confirm);
        await tester.pump();
        expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
        expect(find.text('正在更新…'), findsOneWidget);
        expect(
          find.descendant(
            of: confirm,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        await tester.tap(confirm, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 20));
        expect(repo.modifyExpireCalls, 1);
        // First latency: modifyExpire; second latency: controller page-1 reload.
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        await tester.pumpAndSettle();

        expect(repo.modifyExpireCalls, 1);
        expect(repo.modifiedShareIds, <List<String>>[
          <String>['10001'],
        ]);
        expect(repo.modifiedDays, <int>[-1]);
        expect(
          find.byKey(const ValueKey<String>('share-expire-dialog')),
          findsNothing,
        );
        expect(_tagText(tester, 'share-expiry-10001'), '永久有效');
        expect(find.text('分享有效期已更新'), findsOneWidget);
        expect(
          repo.listCalls,
          2,
          reason: 'initial load + silent page-1 reload',
        );
        expect(repo.listPages.last, 1);
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey<String>('share-modify-expire-10001')),
              )
              .onPressed,
          isNotNull,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'modify expiry partial failure shows failed item error while successful item is refreshed; all-failed result shows failure message',
      (tester) async {
        final ShareRecord a = _share(
          id: '10001',
          path: '/资料/项目 A',
          expiredType: 0,
        );
        final ShareRecord b = _share(
          id: '10002',
          path: '/资料/项目 B',
          expiredType: 0,
        );
        final FakeShareRepository repo = FakeShareRepository(
          initialRecords: <ShareRecord>[a, b],
        );
        await _openShares(tester, repo: repo);
        final DateTime newExpiry = DateTime.now().add(const Duration(days: 30));
        final int newSeconds = newExpiry.millisecondsSinceEpoch ~/ 1000;
        repo
          ..replaceRecords(<ShareRecord>[
            a.copyWith(expiredType: 0, expiredTimeSeconds: newSeconds),
            b,
          ])
          ..modifyExpireResultOverride = ShareExpireResult(
            results: <ShareExpireItemResult>[
              ShareExpireItemResult(
                shareId: '10001',
                success: true,
                expiredType: 0,
                expiredTimeSeconds: newSeconds,
                expireDate: '2027-01-16',
              ),
              const ShareExpireItemResult(
                shareId: '10002',
                success: false,
                error: '该分享不支持修改有效期',
              ),
            ],
            successCount: 1,
            failedCount: 1,
          );
        final String oldBExpiry = _tagText(tester, 'share-expiry-10002');

        await _openModifyDialog(tester, '10001');
        await tester.tap(
          find.byKey(const ValueKey<String>('share-expire-option-30')),
        );
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey<String>('share-expire-confirm')),
        );
        await tester.pumpAndSettle();
        expect(repo.modifyExpireCalls, 1);
        expect(repo.modifiedDays, <int>[30]);
        expect(
          find.byKey(const ValueKey<String>('share-expire-dialog')),
          findsNothing,
        );
        expect(find.textContaining('部分分享修改失败：该分享不支持修改有效期'), findsOneWidget);
        expect(
          _tagText(tester, 'share-expiry-10001'),
          '有效期至 ${AppFormatters.dateTime(DateTime.fromMillisecondsSinceEpoch(newSeconds * 1000))}',
        );
        expect(_tagText(tester, 'share-expiry-10002'), oldBExpiry);
        expect(
          repo.listCalls,
          2,
          reason: 'partial success still reloads page 1',
        );

        // All-failed result for the single-share action from modifyFailures.
        repo
          ..modifyExpireResultOverride = null
          ..modifyFailures['10002'] = '该分享已失效，无法修改';
        await _openModifyDialog(tester, '10002');
        await tester.tap(
          find.byKey(const ValueKey<String>('share-expire-confirm')),
        );
        await tester.pumpAndSettle();
        expect(repo.modifyExpireCalls, 2);
        expect(find.text('修改有效期失败：该分享已失效，无法修改'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('share-expire-dialog')),
          findsNothing,
        );
        expect(_tagText(tester, 'share-expiry-10002'), oldBExpiry);
        expect(repo.listCalls, 3);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'modify expiry Core error stays inline in the dialog with loading/duplicate guard, keeps list unchanged; cancel closes and restores actions',
      (tester) async {
        final FakeShareRepository repo = FakeShareRepository();
        await _openShares(tester, repo: repo);
        final String originalExpiry = _tagText(tester, 'share-expiry-10001');
        await _openModifyDialog(tester, '10001');
        await tester.tap(
          find.byKey(const ValueKey<String>('share-expire-option-30')),
        );
        await tester.pump();
        repo
          ..latency = const Duration(milliseconds: 80)
          ..modifyExpireError = const CoreException(
            code: 'internal',
            message: '修改分享有效期失败: errno=115 参数错误',
            retryable: false,
          );
        final Finder confirm = find.byKey(
          const ValueKey<String>('share-expire-confirm'),
        );
        await tester.tap(confirm);
        await tester.pump();
        expect(repo.modifyExpireCalls, 1);
        expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
        expect(find.text('正在更新…'), findsOneWidget);
        await tester.tap(confirm, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 20));
        expect(repo.modifyExpireCalls, 1);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pumpAndSettle();

        expect(repo.modifyExpireCalls, 1);
        expect(
          find.byKey(const ValueKey<String>('share-expire-dialog')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('share-expire-error')),
          findsOneWidget,
        );
        expect(
          _textOfKey(tester, 'share-expire-error-text'),
          '修改分享有效期失败: errno=115 参数错误',
        );
        expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey<String>('share-expire-cancel')),
              )
              .onPressed,
          isNotNull,
        );
        expect(repo.listCalls, 1, reason: 'error keeps list without reload');
        expect(_tagText(tester, 'share-expiry-10001'), originalExpiry);

        await tester.tap(
          find.byKey(const ValueKey<String>('share-expire-cancel')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('share-expire-dialog')),
          findsNothing,
        );
        expect(_tagText(tester, 'share-expiry-10001'), originalExpiry);
        expect(
          tester
              .widget<TextButton>(
                find.byKey(const ValueKey<String>('share-modify-expire-10001')),
              )
              .onPressed,
          isNotNull,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('SharesPage cancel / pagination / isolation / layout', () {
    testWidgets(
      'cancel asks confirm, dismiss keeps; confirm shows loading/prevents duplicates, removes card and reloads; false result & exceptions keep it; last card yields empty state',
      (tester) async {
        final FakeShareRepository repo = FakeShareRepository(
          initialRecords: <ShareRecord>[
            _share(id: 'a', path: '/资料/待取消 A'),
            _share(id: 'b', path: '/资料/待取消 B'),
          ],
        );
        await _openShares(tester, repo: repo);
        await tester.tap(find.byKey(const ValueKey<String>('share-cancel-a')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('share-cancel-dialog')),
          findsOneWidget,
        );
        expect(find.text('取消分享？'), findsOneWidget);
        expect(find.textContaining('分享「/资料/待取消 A」将失效'), findsOneWidget);
        expect(find.text('保留'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey<String>('share-cancel-dismiss')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('share-cancel-dialog')),
          findsNothing,
        );
        expect(repo.cancelCalls, 0);
        expect(_card('a'), findsOneWidget);

        repo.latency = const Duration(milliseconds: 80);
        final Finder cancelA = find.byKey(
          const ValueKey<String>('share-cancel-a'),
        );
        await tester.tap(cancelA);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('share-cancel-confirm')),
        );
        await tester.pump();
        expect(repo.cancelCalls, 1);
        expect(repo.cancelledShareIds, <List<String>>[
          <String>['a'],
        ]);
        expect(tester.widget<TextButton>(cancelA).onPressed, isNull);
        expect(
          find.descendant(
            of: cancelA,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        await tester.tap(cancelA, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 20));
        expect(repo.cancelCalls, 1);
        // cancel (80ms) then best-effort page-1 reload (80ms)
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        await tester.pumpAndSettle();
        expect(repo.cancelCalls, 1);
        expect(_card('a'), findsNothing);
        expect(_card('b'), findsOneWidget);
        expect(find.text('已取消分享「/资料/待取消 A」'), findsOneWidget);
        expect(repo.listCalls, 2);
        expect(repo.listPages.last, 1);

        // Backend success=false: keep card and show generic error, no reload.
        repo
          ..latency = Duration.zero
          ..cancelSuccess = false;
        await tester.tap(find.byKey(const ValueKey<String>('share-cancel-b')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('share-cancel-confirm')),
        );
        await tester.pumpAndSettle();
        expect(repo.cancelCalls, 2);
        expect(find.text('操作失败，请稍后重试'), findsOneWidget);
        expect(_card('b'), findsOneWidget);
        expect(repo.listCalls, 2);

        // Core exception: exact message, card kept.
        repo
          ..cancelSuccess = true
          ..cancelError = const CoreException(
            code: 'internal',
            message: '取消分享失败: errno=-62 分享已失效',
            retryable: false,
          );
        await tester.tap(find.byKey(const ValueKey<String>('share-cancel-b')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('share-cancel-confirm')),
        );
        await tester.pumpAndSettle();
        expect(repo.cancelCalls, 3);
        expect(find.text('取消分享失败: errno=-62 分享已失效'), findsOneWidget);
        expect(_card('b'), findsOneWidget);
        expect(repo.listCalls, 2);

        // Final successful cancel of the last card → empty state.
        repo.cancelError = null;
        await tester.tap(find.byKey(const ValueKey<String>('share-cancel-b')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('share-cancel-confirm')),
        );
        await tester.pumpAndSettle();
        expect(repo.cancelCalls, 4);
        expect(repo.records, isEmpty);
        expect(_card('b'), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('shares-empty-state')),
          findsOneWidget,
        );
        expect(find.text('已取消分享「/资料/待取消 B」'), findsOneWidget);
        expect(repo.listCalls, 3);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'pagination load more appends de-duplicated pages with loading/disabled guard; failure keeps items + SnackBar; refresh resets to page 1; button hides at end',
      (tester) async {
        final FakeShareRepository repo = FakeShareRepository(
          pageSize: 2,
          initialRecords: <ShareRecord>[
            for (int i = 1; i <= 5; i++)
              _share(
                id: '$i',
                path: '/资料/分页 $i',
                expiredType: 1,
                expiredTimeSeconds: 0,
              ),
          ],
        );
        await _openShares(tester, repo: repo);
        expect(repo.listPages, <int>[1]);
        for (final String id in <String>['1', '2']) {
          expect(_card(id), findsOneWidget);
        }
        expect(_card('3'), findsNothing);
        final Finder loadMore = find.byKey(
          const ValueKey<String>('shares-load-more-button'),
        );
        expect(loadMore, findsOneWidget);
        expect(find.text('加载更多'), findsOneWidget);

        repo.latency = const Duration(milliseconds: 80);
        await tester.tap(loadMore);
        await tester.pump();
        expect(repo.listPages, <int>[1, 2]);
        expect(tester.widget<TextButton>(loadMore).onPressed, isNull);
        expect(find.text('正在加载…'), findsOneWidget);
        expect(
          find.descendant(
            of: loadMore,
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        await tester.tap(loadMore, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 20));
        expect(repo.listPages, <int>[
          1,
          2,
        ], reason: 'duplicate load more ignored');
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pumpAndSettle();
        expect(repo.listCalls, 2);
        for (final String id in <String>['1', '2', '3', '4']) {
          expect(_card(id), findsOneWidget);
        }
        expect(_card('5'), findsNothing);
        expect(loadMore, findsOneWidget);
        expect(tester.widget<TextButton>(loadMore).onPressed, isNotNull);

        // Third page fails: existing four cards stay + SnackBar; retry works.
        repo
          ..latency = Duration.zero
          ..pageErrors[3] = const CoreException(
            code: 'internal',
            message: '加载第 3 页失败: 网络超时',
            retryable: true,
          );
        await tester.tap(loadMore);
        await tester.pumpAndSettle();
        expect(repo.listCalls, 3);
        expect(find.text('加载第 3 页失败: 网络超时'), findsOneWidget);
        for (final String id in <String>['1', '2', '3', '4']) {
          expect(_card(id), findsOneWidget);
        }
        expect(_card('5'), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('shares-error-state')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('shares-skeleton')),
          findsNothing,
        );
        expect(tester.widget<TextButton>(loadMore).onPressed, isNotNull);

        repo.pageErrors.remove(3);
        await tester.tap(loadMore);
        await tester.pumpAndSettle();
        expect(repo.listCalls, 4);
        expect(repo.listPages, <int>[1, 2, 3, 3]);
        for (final String id in <String>['1', '2', '3', '4', '5']) {
          expect(_card(id), findsOneWidget);
        }
        // hasMore=false: the footer disappears.
        expect(
          find.byKey(const ValueKey<String>('shares-load-more-button')),
          findsNothing,
        );

        // Refresh after loading 3 pages resets to page 1 (page size 2).
        repo.replaceRecords(<ShareRecord>[
          _share(
            id: '1',
            path: '/资料/刷新 1',
            expiredType: 1,
            expiredTimeSeconds: 0,
          ),
          _share(
            id: '6',
            path: '/资料/刷新 6',
            expiredType: 1,
            expiredTimeSeconds: 0,
          ),
          _share(
            id: '7',
            path: '/资料/刷新 7',
            expiredType: 1,
            expiredTimeSeconds: 0,
          ),
        ]);
        await tester.tap(
          find.byKey(const ValueKey<String>('shares-refresh-button')),
        );
        await tester.pumpAndSettle();
        expect(repo.listCalls, 5);
        expect(repo.listPages.last, 1);
        expect(_card('1'), findsOneWidget);
        expect(_card('6'), findsOneWidget);
        expect(_card('2'), findsNothing);
        expect(_card('5'), findsNothing);
        expect(
          find.byKey(const ValueKey<String>('shares-load-more-button')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'More hub card and bottom navigation reach the real shares page on a phone; narrow layout and dialogs do not overflow',
      (tester) async {
        final FakeShareRepository repo = FakeShareRepository(
          initialRecords: <ShareRecord>[
            _share(
              id: 'phone-1',
              path: '/资料/2027 年度产品设计与用户研究全部原始素材归档/最终交付版本/超长文件夹名称',
              shortLink: 'https://pan.baidu.com/s/1phoneLongLinkForLayout',
              expiredType: 0,
              public: 1,
              viewCount: 123456,
              downloadCount: 789,
              transferCount: 12,
              fsIds: const <int>[1, 2, 3, 4, 5],
            ),
            _share(
              id: 'phone-2',
              path: '/旅行照片/超长视频文件名称与素材合集.mp4',
              status: 2,
              public: 0,
              expiredType: -1,
              expiredTimeSeconds: 0,
              downloadCount: null,
              transferCount: null,
              fsIds: const <int>[9],
            ),
          ],
        );
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(400, 860),
          overrides: <Override>[
            shareRepositoryProvider.overrideWithValue(repo),
            appClipboardProvider.overrideWithValue(FakeAppClipboard()),
          ],
        );
        await goTo(tester, harness, '/more');
        await tester.tap(find.byKey(const ValueKey<String>('hub-shares')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey<String>('shares-page')),
          findsOneWidget,
        );
        expect(_card('phone-1'), findsOneWidget);
        expect(find.byType(NavigationBar), findsOneWidget);
        expect(find.byType(IconButton).evaluate().isNotEmpty, isTrue);
        expect(
          tester.widget(
            find.byKey(const ValueKey<String>('shares-refresh-button')),
          ),
          isA<IconButton>(),
        );
        expect(find.text('我的分享'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Modify dialog on a phone: all 5 options + buttons fit and cancel works.
        await tester.tap(
          find.byKey(const ValueKey<String>('share-modify-expire-phone-1')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey<String>('share-expire-dialog')),
          findsOneWidget,
        );
        for (final String key in <String>[
          'share-expire-option-1',
          'share-expire-option-3',
          'share-expire-option-7',
          'share-expire-option-30',
          'share-expire-option-permanent',
        ]) {
          expect(find.byKey(ValueKey<String>(key)), findsOneWidget);
        }
        await tester.tap(
          find.byKey(const ValueKey<String>('share-expire-cancel')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Scroll to the second card and open the cancel confirmation dialog.
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey<String>('share-cancel-phone-2')),
          260,
          scrollable: find.descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(_tagText(tester, 'share-status-phone-2'), '异常');
        expect(_tagText(tester, 'share-expiry-phone-2'), '已过期');
        await tester.tap(
          find.byKey(const ValueKey<String>('share-cancel-phone-2')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey<String>('share-cancel-dialog')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('share-cancel-dismiss')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(_card('phone-2'), findsOneWidget);
      },
    );

    testWidgets(
      'switching accounts invalidates share repository + controller, disposes old repo and shows only the new account shares',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          additionalAccounts: const <AuthUser>[_secondUser],
        );
        final List<FakeShareRepository> repos = <FakeShareRepository>[];
        final List<bool> disposed = <bool>[];
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1200),
          overrides: <Override>[
            authRepositoryProvider.overrideWithValue(auth),
            shareRepositoryProvider.overrideWith((Ref ref) {
              final int index = repos.length;
              final FakeShareRepository repo = FakeShareRepository(
                initialRecords: <ShareRecord>[
                  _share(
                    id: '6000$index',
                    path: index == 0 ? '/旧账号/旧账号分享.iso' : '/新账号/新账号分享.iso',
                    expiredType: 1,
                    expiredTimeSeconds: 0,
                  ),
                ],
              );
              repos.add(repo);
              disposed.add(false);
              ref.onDispose(() {
                disposed[index] = true;
              });
              return repo;
            }),
          ],
        );
        await goTo(tester, harness, '/shares');
        expect(find.text('/旧账号/旧账号分享.iso'), findsOneWidget);
        expect(find.text('/新账号/新账号分享.iso'), findsNothing);
        expect(repos, hasLength(1));
        final FakeShareRepository oldRepo = repos.first;
        expect(oldRepo.listCalls, 1);

        await tester.tap(
          find.byKey(const ValueKey<String>('sidebar-account-card')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('account-switch-button-200002')),
        );
        await tester.pumpAndSettle();
        expect(harness.container.read(authUserProvider)?.uid, '200002');
        expect(harness.container.read(routerProvider).state.uri.path, '/files');
        expect(find.text('/旧账号/旧账号分享.iso'), findsNothing);
        expect(repos.length, greaterThanOrEqualTo(2));
        expect(disposed[0], isTrue);
        expect(oldRepo.listCalls, 1, reason: 'old repository not reused');

        await goTo(tester, harness, '/shares');
        expect(find.text('/新账号/新账号分享.iso'), findsOneWidget);
        expect(find.text('/旧账号/旧账号分享.iso'), findsNothing);
        final FakeShareRepository activeRepo =
            harness.container.read(shareRepositoryProvider)
                as FakeShareRepository;
        expect(activeRepo, isNot(same(oldRepo)));
        expect(activeRepo.records.single.typicalPath, '/新账号/新账号分享.iso');
        expect(
          find.byKey(
            ValueKey<String>('share-card-${activeRepo.records.single.shareId}'),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'logout and re-login invalidate shares, release old repo and reload fresh data for the new session',
      (tester) async {
        final FakeAuthRepository auth = FakeAuthRepository(
          cookieUser: demoAuthUser,
        );
        final List<FakeShareRepository> repos = <FakeShareRepository>[];
        final List<bool> disposed = <bool>[];
        final AppHarness harness = await pumpTestApp(
          tester,
          size: const Size(1440, 1200),
          overrides: <Override>[
            authRepositoryProvider.overrideWithValue(auth),
            shareRepositoryProvider.overrideWith((Ref ref) {
              final int index = repos.length;
              final FakeShareRepository repo = FakeShareRepository(
                initialRecords: <ShareRecord>[
                  _share(
                    id: '7000$index',
                    path: index == 0 ? '/登出前分享.iso' : '/重登后分享.iso',
                    expiredType: 1,
                    expiredTimeSeconds: 0,
                  ),
                ],
              );
              repos.add(repo);
              disposed.add(false);
              ref.onDispose(() {
                disposed[index] = true;
              });
              return repo;
            }),
          ],
        );
        await goTo(tester, harness, '/shares');
        expect(find.text('/登出前分享.iso'), findsOneWidget);
        expect(repos, hasLength(1));

        await harness.container.read(authControllerProvider.notifier).logout();
        await tester.pumpAndSettle();
        expect(find.byType(LoginPage), findsOneWidget);
        expect(disposed[0], isTrue);
        expect(repos.first.listCalls, 1);

        await tester.tap(
          find.byKey(const ValueKey<String>('login-tab-cookie')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey<String>('login-cookie-field')),
          'BDUSS=relogin-shares',
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('login-cookie-submit')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(LoginPage), findsNothing);
        expect(repos.length, greaterThan(1));
        await goTo(tester, harness, '/shares');
        expect(find.text('/重登后分享.iso'), findsOneWidget);
        expect(find.text('/登出前分享.iso'), findsNothing);
        final FakeShareRepository activeRepo =
            harness.container.read(shareRepositoryProvider)
                as FakeShareRepository;
        expect(activeRepo.records.single.typicalPath, '/重登后分享.iso');
        expect(
          find.byKey(
            ValueKey<String>('share-card-${activeRepo.records.single.shareId}'),
          ),
          findsOneWidget,
        );
        expect(repos.first.listCalls, 1);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
