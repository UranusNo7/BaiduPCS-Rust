import 'dart:ui' show PointerDeviceKind;

import 'package:baidupcs_app/core/utils/app_formatters.dart';
import 'package:baidupcs_app/data/fake_share_repository.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/features/shares/share_paths.dart';
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/fake_app_clipboard.dart';
import 'helpers/test_app.dart';

typedef _FilesShareHarness = ({
  AppHarness harness,
  FakeShareRepository repo,
  FakeAppClipboard clip,
});

Future<_FilesShareHarness> _pumpFiles(
  WidgetTester tester, {
  FakeShareRepository? repo,
  FakeAppClipboard? clip,
  Size size = const Size(1440, 1000),
}) async {
  final FakeShareRepository repository =
      repo ?? FakeShareRepository(latency: Duration.zero);
  final FakeAppClipboard clipboard = clip ?? FakeAppClipboard();
  final AppHarness harness = await pumpTestApp(
    tester,
    size: size,
    overrides: <Override>[
      shareRepositoryProvider.overrideWithValue(repository),
      appClipboardProvider.overrideWithValue(clipboard),
    ],
  );
  return (harness: harness, repo: repository, clip: clipboard);
}

Future<void> _selectRows(WidgetTester tester, List<String> ids) async {
  final TestGesture mouse = await tester.createGesture(
    kind: PointerDeviceKind.mouse,
  );
  addTearDown(mouse.removePointer);
  await mouse.addPointer(location: Offset.zero);
  for (final String id in ids) {
    final Finder row = find.byKey(ValueKey<String>('file-row-$id'));
    await mouse.moveTo(tester.getCenter(row));
    await tester.pumpAndSettle();
    final Finder checkbox = find.descendant(
      of: row,
      matching: find.byType(Checkbox),
    );
    expect(checkbox, findsOneWidget, reason: 'checkbox for $id');
    await tester.tap(checkbox);
    await tester.pumpAndSettle();
  }
}

Future<void> _openCreateFromToolbar(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey<String>('files-toolbar-share')));
  await tester.pumpAndSettle();
  expect(
    find.byKey(const ValueKey<String>('share-create-dialog')),
    findsOneWidget,
  );
}

Future<void> _submitCreate(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey<String>('share-create-submit')));
  await tester.pumpAndSettle();
}

Future<void> _openCreateFromContextMenu(WidgetTester tester, Finder row) async {
  await tester.tapAt(tester.getCenter(row), buttons: kSecondaryMouseButton);
  await tester.pumpAndSettle();
  expect(find.text('分享'), findsWidgets);
  await tester.tap(find.text('分享').last);
  await tester.pumpAndSettle();
  expect(
    find.byKey(const ValueKey<String>('share-create-dialog')),
    findsOneWidget,
  );
}

String _textOfKey(WidgetTester tester, String key) {
  return tester.widget<Text>(find.byKey(ValueKey<String>(key))).data ?? '';
}

String _fieldText(WidgetTester tester, String key) {
  return tester
          .widget<TextField>(find.byKey(ValueKey<String>(key)))
          .controller
          ?.text ??
      '';
}

bool _optionSelected(WidgetTester tester, String key) {
  return find
      .descendant(
        of: find.byKey(ValueKey<String>(key)),
        matching: find.byIcon(Icons.radio_button_checked_rounded),
      )
      .evaluate()
      .isNotEmpty;
}

FileEntry _entry({
  required String name,
  required String location,
  String? path,
  String id = '1',
}) {
  return FileEntry(
    id: id,
    name: name,
    kind: FileKind.other,
    size: 1,
    modifiedAt: DateTime(2026, 12, 17),
    parentId: 'parent',
    path: path ?? '$location/$name',
    location: location,
  );
}

void main() {
  test(
    'buildSharePathsForEntries joins remote directory + name via remote_paths and deduplicates',
    () {
      expect(
        buildSharePathsForEntries(<FileEntry>[
          _entry(name: '项目计划书.pdf', location: '/', id: '1'),
          _entry(name: '我的资源', location: '/', id: '2'),
          _entry(name: '周报汇总.docx', location: '/工作文档', id: '3'),
          _entry(name: '项目计划书.pdf', location: '/', id: '1', path: '/项目计划书.pdf'),
          _entry(name: '路线图.pptx', location: '/工作文档', id: '4'),
          _entry(name: '', location: '/忽略我', id: '5', path: '//备用路径/文件.txt'),
        ]),
        <String>[
          '/项目计划书.pdf',
          '/我的资源',
          '/工作文档/周报汇总.docx',
          '/工作文档/路线图.pptx',
          '/备用路径/文件.txt',
        ],
      );
      expect(
        buildSharePathsForEntries(<FileEntry>[
          _entry(name: '目录外文件.txt', location: '', path: '/其他目录/目录外文件.txt'),
        ]),
        <String>['/其他目录/目录外文件.txt'],
      );
      expect(buildSharePathsForEntries(const <FileEntry>[]), isEmpty);
    },
  );

  testWidgets(
    'desktop multi-select folder + files opens create dialog with absolute deduped paths; default 7-day/blank passcode create shows result dialog with copy actions, then refreshes Shares',
    (tester) async {
      final _FilesShareHarness ctx = await _pumpFiles(tester);
      final FakeShareRepository repo = ctx.repo;
      final FakeAppClipboard clip = ctx.clip;
      await _selectRows(tester, <String>[
        'folder-resources',
        'file-plan',
        'file-annual',
      ]);
      expect(find.text('已选择 3 项'), findsOneWidget);
      final TextButton shareButton = tester.widget<TextButton>(
        find.byKey(const ValueKey<String>('files-toolbar-share')),
      );
      expect(shareButton.onPressed, isNotNull);
      await _openCreateFromToolbar(tester);

      expect(find.text('创建分享'), findsWidgets);
      expect(find.text('待分享内容（3 项）'), findsOneWidget);
      expect(_textOfKey(tester, 'share-create-path-0'), '/我的资源');
      expect(_textOfKey(tester, 'share-create-path-1'), '/项目计划书.pdf');
      expect(_textOfKey(tester, 'share-create-path-2'), '/年度总结与规划.pptx');
      expect(_fieldText(tester, 'share-create-pwd-field'), '');
      expect(_optionSelected(tester, 'share-create-period-7'), isTrue);
      expect(_optionSelected(tester, 'share-create-period-0'), isFalse);
      expect(repo.createCalls, 0);

      await _submitCreate(tester);
      expect(repo.createCalls, 1);
      expect(repo.createdPeriods, <int>[7]);
      expect(repo.createdPwds, <String?>[null]);
      expect(repo.createdPathsHistory.single, <String>[
        '/我的资源',
        '/项目计划书.pdf',
        '/年度总结与规划.pptx',
      ]);
      expect(
        find.byKey(const ValueKey<String>('share-create-dialog')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('share-result-dialog')),
        findsOneWidget,
      );
      // FakeShareRepository uses Future.delayed even at zero latency, so the
      // direct call must run in real async time (not inside the fake-async
      // test zone) or it would never complete without a pump.
      final ShareDetail seededDetail = (await tester.runAsync(
        () => repo.detail(shareId: repo.records.first.shareId),
      ))!;
      final ShareCreated created = ShareCreated(
        link: repo.records.first.shortLink,
        pwd: seededDetail.pwd,
        shareId: repo.records.first.shareId,
      );
      expect(repo.records, hasLength(4));
      expect(repo.records.first.shareId, '90001');
      expect(repo.lastCreatedShareId, '90001');
      expect(created.link, 'https://pan.baidu.com/s/1fake90001');
      expect(RegExp(r'^\d{4}$').hasMatch(created.pwd), isTrue);
      expect(_textOfKey(tester, 'share-result-link'), created.link);
      expect(_textOfKey(tester, 'share-result-pwd'), created.pwd);

      await tester.tap(
        find.byKey(const ValueKey<String>('share-result-copy-link')),
      );
      await tester.pumpAndSettle();
      expect(clip.texts.last, created.link);
      await tester.tap(
        find.byKey(const ValueKey<String>('share-result-copy-pwd')),
      );
      await tester.pumpAndSettle();
      expect(clip.texts.last, '${created.link} 提取码：${created.pwd}');

      await tester.tap(
        find.byKey(const ValueKey<String>('share-result-close')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('share-result-dialog')),
        findsNothing,
      );
      await goTo(tester, ctx.harness, '/shares');
      expect(
        find.byKey(const ValueKey<String>('share-card-90001')),
        findsOneWidget,
      );
      expect(_textOfKey(tester, 'share-path-90001'), '/我的资源');
      // Other seeded shares can expire in the same minute (the fake computes
      // default expiry relative to now), so scope the assertion to the card
      // that was just created.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('share-card-90001')),
          matching: find.text(
            '有效期至 ${AppFormatters.dateTime(repo.records.first.expiredAt!)}',
          ),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'right-click share works for root folder, nested file and search result with correct absolute paths; cancel makes no repository call',
    (tester) async {
      final _FilesShareHarness ctx = await _pumpFiles(tester);
      final FakeShareRepository repo = ctx.repo;

      // Root folder.
      await _openCreateFromContextMenu(
        tester,
        find.byKey(const ValueKey<String>('file-row-folder-resources')),
      );
      expect(find.text('待分享内容（1 项）'), findsOneWidget);
      expect(_textOfKey(tester, 'share-create-path-0'), '/我的资源');
      await tester.tap(
        find.byKey(const ValueKey<String>('share-create-cancel')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('share-create-dialog')),
        findsNothing,
      );

      // Nested folder file: current directory /工作文档.
      final Finder workFolder = find.byKey(
        const ValueKey<String>('file-row-folder-work'),
      );
      await tester.tap(workFolder);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(workFolder);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('breadcrumb-folder-work')),
        findsOneWidget,
      );
      await _openCreateFromContextMenu(
        tester,
        find.byKey(const ValueKey<String>('file-row-file-weekly')),
      );
      expect(_textOfKey(tester, 'share-create-path-0'), '/工作文档/周报汇总.docx');
      await tester.tap(
        find.byKey(const ValueKey<String>('share-create-cancel')),
      );
      await tester.pumpAndSettle();

      // Search result from another folder keeps its own parent path.
      await tester.enterText(
        find.byKey(const ValueKey<String>('files-search-field')),
        '路线图',
      );
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('file-row-file-roadmap')),
        findsOneWidget,
      );
      await _openCreateFromContextMenu(
        tester,
        find.byKey(const ValueKey<String>('file-row-file-roadmap')),
      );
      expect(
        _textOfKey(tester, 'share-create-path-0'),
        '/工作文档/2027 产品路线图.pptx',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('share-create-cancel')),
      );
      await tester.pumpAndSettle();

      expect(repo.createCalls, 0);
      expect(repo.records, hasLength(3));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'create dialog validates 4-char passcode client-side, forwards chosen period and custom passcode, and blank passcode as null',
    (tester) async {
      final _FilesShareHarness ctx = await _pumpFiles(tester);
      final FakeShareRepository repo = ctx.repo;
      await _selectRows(tester, <String>['file-plan']);
      await _openCreateFromToolbar(tester);
      for (final String key in <String>[
        'share-create-period-0',
        'share-create-period-1',
        'share-create-period-7',
        'share-create-period-30',
      ]) {
        expect(find.byKey(ValueKey<String>(key)), findsOneWidget);
      }
      final Finder pwdField = find.byKey(
        const ValueKey<String>('share-create-pwd-field'),
      );
      await tester.enterText(pwdField, 'abc');
      await tester.tap(
        find.byKey(const ValueKey<String>('share-create-submit')),
      );
      await tester.pumpAndSettle();
      expect(find.text('提取码需为 4 位字母或数字'), findsOneWidget);
      expect(repo.createCalls, 0);
      expect(
        find.byKey(const ValueKey<String>('share-create-dialog')),
        findsOneWidget,
      );

      await tester.enterText(pwdField, 'abcde');
      await tester.tap(
        find.byKey(const ValueKey<String>('share-create-submit')),
      );
      await tester.pumpAndSettle();
      expect(find.text('提取码需为 4 位字母或数字'), findsOneWidget);
      expect(repo.createCalls, 0);

      // Editing clears the field error; valid custom pwd + 30 days.
      await tester.enterText(pwdField, 'Ab12');
      await tester.pump();
      expect(find.text('提取码需为 4 位字母或数字'), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey<String>('share-create-period-30')),
      );
      await tester.pump();
      expect(_optionSelected(tester, 'share-create-period-30'), isTrue);
      expect(_optionSelected(tester, 'share-create-period-7'), isFalse);
      await _submitCreate(tester);
      expect(repo.createCalls, 1);
      expect(repo.createdPeriods, <int>[30]);
      expect(repo.createdPwds, <String?>['Ab12']);
      expect(_textOfKey(tester, 'share-result-pwd'), 'Ab12');
      expect(
        find.byKey(const ValueKey<String>('share-result-dialog')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('share-result-close')),
      );
      await tester.pumpAndSettle();

      // Permanent + blank passcode → pwd null, fake auto-generates.
      await _openCreateFromToolbar(tester);
      await tester.tap(
        find.byKey(const ValueKey<String>('share-create-period-0')),
      );
      await tester.pump();
      expect(_optionSelected(tester, 'share-create-period-0'), isTrue);
      await _submitCreate(tester);
      expect(repo.createCalls, 2);
      expect(repo.createdPeriods.last, 0);
      expect(repo.createdPwds.last, isNull);
      expect(repo.records.first.isPermanent, isTrue);
      expect(repo.records.first.expiredTimeSeconds, 0);
      expect(
        RegExp(r'^\d{4}$').hasMatch(_textOfKey(tester, 'share-result-pwd')),
        isTrue,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('share-result-close')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'create pending state disables fields/buttons and ignores duplicate submissions; success opens result once',
    (tester) async {
      final _FilesShareHarness ctx = await _pumpFiles(tester);
      final FakeShareRepository repo = ctx.repo;
      await _selectRows(tester, <String>['file-plan']);
      await _openCreateFromToolbar(tester);
      repo.latency = const Duration(milliseconds: 80);
      final Finder submit = find.byKey(
        const ValueKey<String>('share-create-submit'),
      );
      final Finder cancel = find.byKey(
        const ValueKey<String>('share-create-cancel'),
      );
      await tester.tap(submit);
      await tester.pump();
      expect(repo.createCalls, 1);
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      expect(tester.widget<TextButton>(cancel).onPressed, isNull);
      expect(find.text('正在创建…'), findsOneWidget);
      expect(
        find.descendant(
          of: submit,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('share-create-pwd-field')),
            )
            .enabled,
        isFalse,
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey<String>('share-create-pwd-field')),
            )
            .enabled,
        isFalse,
      );
      await tester.tap(submit, warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 20));
      expect(repo.createCalls, 1);
      expect(
        find.byKey(const ValueKey<String>('share-result-dialog')),
        findsNothing,
      );
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pumpAndSettle();
      expect(repo.createCalls, 1);
      expect(
        find.byKey(const ValueKey<String>('share-create-dialog')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('share-result-dialog')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('share-result-close')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'create failure keeps dialog, selected period and passcode input with inline Core message; retry succeeds',
    (tester) async {
      final _FilesShareHarness ctx = await _pumpFiles(tester);
      final FakeShareRepository repo = ctx.repo;
      repo.createError = const CoreException(
        code: 'invalid_argument',
        message: '创建分享失败: errno=115 参数错误',
        retryable: false,
      );
      await _selectRows(tester, <String>['file-annual']);
      await _openCreateFromToolbar(tester);
      await tester.tap(
        find.byKey(const ValueKey<String>('share-create-period-1')),
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('share-create-pwd-field')),
        'Ab12',
      );
      await tester.pump();
      await _submitCreate(tester);
      expect(repo.createCalls, 1);
      expect(
        find.byKey(const ValueKey<String>('share-create-dialog')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('share-create-error')),
        findsOneWidget,
      );
      expect(
        _textOfKey(tester, 'share-create-error-text'),
        '创建分享失败: errno=115 参数错误',
      );
      expect(_fieldText(tester, 'share-create-pwd-field'), 'Ab12');
      expect(_optionSelected(tester, 'share-create-period-1'), isTrue);
      expect(
        find.byKey(const ValueKey<String>('share-result-dialog')),
        findsNothing,
      );
      expect(repo.records, hasLength(3));

      repo.createError = null;
      await tester.tap(
        find.byKey(const ValueKey<String>('share-create-submit')),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('share-create-error')),
        findsNothing,
      );
      await tester.pumpAndSettle();
      expect(repo.createCalls, 2);
      expect(repo.createdPeriods.last, 1);
      expect(repo.createdPwds.last, 'Ab12');
      expect(
        find.byKey(const ValueKey<String>('share-create-dialog')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('share-result-dialog')),
        findsOneWidget,
      );
      expect(_textOfKey(tester, 'share-result-pwd'), 'Ab12');
      await tester.tap(
        find.byKey(const ValueKey<String>('share-result-close')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'result dialog reports clipboard failure without closing; cancel in create dialog makes no request; no-selection Share is disabled',
    (tester) async {
      final _FilesShareHarness ctx = await _pumpFiles(tester);
      final FakeShareRepository repo = ctx.repo;
      final FakeAppClipboard clip = ctx.clip;
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey<String>('files-toolbar-share')),
            )
            .onPressed,
        isNull,
      );

      await _selectRows(tester, <String>['file-annual']);
      await _openCreateFromToolbar(tester);
      await tester.enterText(
        find.byKey(const ValueKey<String>('share-create-pwd-field')),
        'ab12',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('share-create-period-1')),
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('share-create-cancel')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('share-create-dialog')),
        findsNothing,
      );
      expect(repo.createCalls, 0);
      expect(
        find.byKey(const ValueKey<String>('share-result-dialog')),
        findsNothing,
      );

      await _openCreateFromToolbar(tester);
      await _submitCreate(tester);
      expect(
        find.byKey(const ValueKey<String>('share-result-dialog')),
        findsOneWidget,
      );
      clip.error = Exception('clipboard unavailable');
      await tester.tap(
        find.byKey(const ValueKey<String>('share-result-copy-link')),
      );
      await tester.pumpAndSettle();
      expect(find.text('复制失败，请手动复制'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('share-result-copy-pwd')),
      );
      await tester.pumpAndSettle();
      expect(find.text('复制失败，请手动复制'), findsOneWidget);
      expect(clip.texts, isEmpty);
      expect(
        find.byKey(const ValueKey<String>('share-result-dialog')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('share-result-close')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'secondary pane Share button is reachable for a single selected file',
    (tester) async {
      final _FilesShareHarness ctx = await _pumpFiles(tester);
      await _selectRows(tester, <String>['file-plan']);
      expect(
        find.byKey(const ValueKey<String>('file-details-file-plan')),
        findsOneWidget,
      );
      final Finder share = find.byKey(
        const ValueKey<String>('file-details-share'),
      );
      expect(share, findsOneWidget);
      await tester.tap(share);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('share-create-dialog')),
        findsOneWidget,
      );
      expect(_textOfKey(tester, 'share-create-path-0'), '/项目计划书.pdf');
      await tester.tap(
        find.byKey(const ValueKey<String>('share-create-cancel')),
      );
      await tester.pumpAndSettle();
      expect(ctx.repo.createCalls, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'phone 400x860: long-press selection exposes Share in the bottom bar; create/result dialogs fit, submit succeeds and copy uses injected clipboard',
    (tester) async {
      final _FilesShareHarness ctx = await _pumpFiles(
        tester,
        size: const Size(400, 860),
      );
      final FakeShareRepository repo = ctx.repo;
      final FakeAppClipboard clip = ctx.clip;
      final Finder row = find.byKey(
        const ValueKey<String>('file-row-file-annual'),
      );
      await tester.longPress(row);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('files-mobile-action-bar')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('files-mobile-share')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await tester.tap(
        find.byKey(const ValueKey<String>('files-mobile-share')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey<String>('share-create-dialog')),
        findsOneWidget,
      );
      expect(_textOfKey(tester, 'share-create-path-0'), '/年度总结与规划.pptx');
      for (final String key in <String>[
        'share-create-period-0',
        'share-create-period-1',
        'share-create-period-7',
        'share-create-period-30',
      ]) {
        expect(find.byKey(ValueKey<String>(key)), findsOneWidget);
      }
      await tester.tap(
        find.byKey(const ValueKey<String>('share-create-period-0')),
      );
      await tester.pump();
      await _submitCreate(tester);
      expect(tester.takeException(), isNull);
      expect(repo.createCalls, 1);
      expect(repo.createdPeriods.single, 0);
      expect(
        find.byKey(const ValueKey<String>('share-result-dialog')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      final String createdLink = _textOfKey(tester, 'share-result-link');
      await tester.tap(
        find.byKey(const ValueKey<String>('share-result-copy-link')),
      );
      await tester.pumpAndSettle();
      expect(clip.lastText, createdLink);
      expect(tester.takeException(), isNull);
      await tester.tap(
        find.byKey(const ValueKey<String>('share-result-close')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('share-result-dialog')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('files-mobile-action-bar')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
