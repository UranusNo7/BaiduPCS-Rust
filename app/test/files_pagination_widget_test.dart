import 'dart:async';

import 'package:baidupcs_app/data/fake_backend.dart';
import 'package:baidupcs_app/data/models.dart';
import 'package:baidupcs_app/data/providers.dart';
import 'package:baidupcs_app/features/files/files_controller.dart';
import 'package:baidupcs_app/features/files/files_page.dart';
import 'package:baidupcs_app/features/files/widgets/file_row.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'helpers/pagination_support.dart';
import 'helpers/test_app.dart';

const ValueKey<String> _footerKey = ValueKey<String>('files-pagination-footer');
const ValueKey<String> _summaryKey = ValueKey<String>(
  'files-pagination-summary',
);
const ValueKey<String> _loadMoreKey = ValueKey<String>(
  'files-load-more-button',
);
const ValueKey<String> _errorKey = ValueKey<String>('files-load-more-error');
const ValueKey<String> _retryKey = ValueKey<String>('files-load-more-retry');
const ValueKey<String> _listKey = ValueKey<String>('files-list');
const ValueKey<String> _searchKey = ValueKey<String>('files-search-field');
const ValueKey<String> _clearSearchKey = ValueKey<String>(
  'files-search-clear-icon',
);
const ValueKey<String> _refreshKey = ValueKey<String>('files-refresh-button');

Future<ControllableFilesRepository> _pumpFiles(
  WidgetTester tester, {
  int extras = 60,
  Size size = const Size(1440, 900),
}) async {
  final FakeBackend backend = FakeBackend(
    latency: Duration.zero,
    extraEntries: paginationExtraEntries(count: extras),
  );
  final ControllableFilesRepository repo = ControllableFilesRepository(backend);
  await pumpTestApp(
    tester,
    size: size,
    overrides: <Override>[filesRepositoryProvider.overrideWithValue(repo)],
  );
  return repo;
}

ProviderContainer _container(WidgetTester tester) {
  return ProviderScope.containerOf(
    tester.element(find.byType(FilesPage)),
    listen: false,
  );
}

FilesController _controller(WidgetTester tester) =>
    _container(tester).read(filesControllerProvider.notifier);

FilesState _state(WidgetTester tester) =>
    _container(tester).read(filesControllerProvider);

ScrollableState _filesScrollable(WidgetTester tester) {
  final Finder scrollable = find.descendant(
    of: find.byKey(_listKey),
    matching: find.byType(Scrollable),
  );
  return tester.state<ScrollableState>(scrollable);
}

Future<void> _jumpToBottom(WidgetTester tester, {bool settle = true}) async {
  final ScrollPosition position = _filesScrollable(tester).position;
  position.jumpTo(position.maxScrollExtent);
  await tester.pump();
  if (settle) await tester.pumpAndSettle();
}

String _summaryText(WidgetTester tester) {
  return tester.widget<Text>(find.byKey(_summaryKey)).data ?? '';
}

bool _enabled(WidgetTester tester, Key key) {
  final Widget widget = tester.widget(find.byKey(key));
  if (widget is OutlinedButton) return widget.onPressed != null;
  throw StateError('unexpected footer widget $widget');
}

void main() {
  group('Files pagination footer · auto scroll, manual button, search', () {
    testWidgets(
      'folder auto-loads near the bottom: loading disables the button/spinner, duplicate taps ignored, appends page 2 and shows shown/total summary after all loaded',
      (tester) async {
        final ControllableFilesRepository repo = await _pumpFiles(
          tester,
          extras: 60,
          size: const Size(1440, 900),
        );
        expect(_state(tester).entries, hasLength(50));
        expect(_state(tester).page, 1);
        expect(_state(tester).total, 67);
        expect(_state(tester).hasMore, isTrue);
        expect(_state(tester).loadingMore, isFalse);
        expect(repo.directoryRequests.map((e) => e.page), <int>[1]);
        // Footer is lazy content at the end of the 50-row list; not built at
        // the top, so the first screen stays unchanged until scrolling.
        expect(find.byKey(_footerKey), findsNothing);
        final String selectedId = _state(tester).entries.first.id;
        _controller(tester).selectOnly(selectedId);
        await tester.pump();

        final Completer<DirectoryListing> gate = Completer<DirectoryListing>();
        repo.gatedDirectoryPage = gate;
        final ScrollPosition position = _filesScrollable(tester).position;
        position.jumpTo(position.maxScrollExtent);
        await tester.pump();
        await tester.pump();
        final FilesState loadingState = _state(tester);
        expect(loadingState.loadingMore, isTrue);
        expect(loadingState.entries, hasLength(50));
        expect(loadingState.selectedIds, <String>{selectedId});
        expect(repo.directoryRequests.map((e) => e.page), <int>[1, 2]);
        expect(find.byKey(_footerKey), findsOneWidget);
        expect(find.byKey(_loadMoreKey), findsOneWidget);
        expect(_enabled(tester, _loadMoreKey), isFalse);
        expect(find.text('正在加载更多…'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(_loadMoreKey),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsOneWidget,
        );
        expect(_summaryText(tester), '已显示 50 / 共 67 项');
        // Disabled button / duplicate controller call are no-ops.
        await tester.tap(find.byKey(_loadMoreKey), warnIfMissed: false);
        await tester.pump();
        await _controller(tester).loadMore();
        expect(repo.directoryRequests.map((e) => e.page), <int>[1, 2]);
        expect(_state(tester).entries, hasLength(50));

        gate.complete(await repo.realDirectoryPage('root', page: 2));
        await tester.pumpAndSettle();
        final FilesState done = _state(tester);
        expect(done.entries, hasLength(67));
        expect(done.entries.map((FileEntry e) => e.id).toSet(), hasLength(67));
        expect(done.page, 2);
        expect(done.total, 67);
        expect(done.hasMore, isFalse);
        expect(done.loadingMore, isFalse);
        expect(done.loadMoreErrorCode, isNull);
        expect(done.loadMoreErrorMessage, isNull);
        expect(done.selectedIds, <String>{selectedId});
        expect(repo.directoryRequests.map((e) => e.page), <int>[1, 2]);

        // Scroll to the new bottom: no further request; completion summary.
        await _jumpToBottom(tester);
        expect(_state(tester).entries, hasLength(67));
        expect(find.byKey(_footerKey), findsOneWidget);
        expect(_summaryText(tester), '已显示 67 / 共 67 项');
        expect(find.byKey(_loadMoreKey), findsNothing);
        expect(find.byKey(_retryKey), findsNothing);
        expect(repo.directoryRequests.map((e) => e.page), <int>[1, 2]);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'tall viewport manual Load more works for folders and search; selection survives append; completion summaries are shown; clearing search returns to page 1',
      (tester) async {
        final ControllableFilesRepository repo = await _pumpFiles(
          tester,
          extras: 70,
          size: const Size(1440, 6000),
        );
        // Entire first page + footer fit in the tall viewport, so auto-load is
        // not triggered; the user can still click the button manually.
        expect(_filesScrollable(tester).position.maxScrollExtent, 0);
        expect(_state(tester).entries, hasLength(50));
        expect(_state(tester).total, 77);
        expect(_state(tester).hasMore, isTrue);
        expect(repo.directoryRequests.map((e) => e.page), <int>[1]);
        expect(find.byKey(_footerKey), findsOneWidget);
        expect(_enabled(tester, _loadMoreKey), isTrue);
        expect(find.text('加载更多'), findsOneWidget);
        expect(_summaryText(tester), '已显示 50 / 共 77 项');
        final String selectedRootId = _state(tester).entries.first.id;
        _controller(tester).selectOnly(selectedRootId);
        await tester.pump();

        await tester.tap(find.byKey(_loadMoreKey));
        await tester.pumpAndSettle();
        final FilesState folderDone = _state(tester);
        expect(folderDone.entries, hasLength(77));
        expect(folderDone.page, 2);
        expect(folderDone.total, 77);
        expect(folderDone.hasMore, isFalse);
        expect(folderDone.selectedIds, <String>{selectedRootId});
        expect(repo.directoryRequests.map((e) => e.page), <int>[1, 2]);
        expect(find.byKey(_loadMoreKey), findsNothing);
        expect(_summaryText(tester), '已显示 77 / 共 77 项');
        expect(
          tester
              .widget<FileRow>(
                find.byKey(ValueKey<String>('file-row-$selectedRootId')),
              )
              .selected,
          isTrue,
        );
        expect(tester.takeException(), isNull);

        // Search pagination with the same UI footer and button.
        await tester.enterText(find.byKey(_searchKey), '分页文件');
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();
        final FilesState searchFirst = _state(tester);
        expect(searchFirst.query, '分页文件');
        expect(searchFirst.entries, hasLength(50));
        expect(searchFirst.page, 1);
        expect(searchFirst.total, 0);
        expect(searchFirst.hasMore, isTrue);
        expect(repo.searchRequests.map((e) => e.page), <int>[1]);
        expect(find.byKey(_loadMoreKey), findsOneWidget);
        expect(find.text('加载更多'), findsOneWidget);
        expect(_summaryText(tester), '已加载 50 项');
        expect(
          find.text('已加载 50 项'),
          findsNWidgets(2),
        ); // header badge + footer
        final String selectedSearchId = searchFirst.entries.first.id;
        _controller(tester).selectOnly(selectedSearchId);
        await tester.pump();

        await tester.tap(find.byKey(_loadMoreKey));
        await tester.pumpAndSettle();
        final FilesState searchDone = _state(tester);
        expect(searchDone.query, '分页文件');
        expect(searchDone.entries, hasLength(70));
        expect(searchDone.page, 2);
        expect(searchDone.total, 0);
        expect(searchDone.hasMore, isFalse);
        expect(searchDone.selectedIds, <String>{selectedSearchId});
        expect(repo.searchRequests.map((e) => e.page), <int>[1, 2]);
        expect(find.byKey(_loadMoreKey), findsNothing);
        expect(_summaryText(tester), '已全部加载（共 70 项）');
        expect(find.text('已加载 70 项'), findsOneWidget); // header badge
        expect(
          tester
              .widget<FileRow>(
                find.byKey(ValueKey<String>('file-row-$selectedSearchId')),
              )
              .selected,
          isTrue,
        );
        expect(tester.takeException(), isNull);

        // Clearing search returns to the folder on page 1 (user's selection
        // and loaded search pages are cleared).
        await tester.tap(find.byKey(_clearSearchKey));
        await tester.pumpAndSettle();
        final FilesState cleared = _state(tester);
        expect(cleared.query, isEmpty);
        expect(cleared.entries, hasLength(50));
        expect(cleared.page, 1);
        expect(cleared.total, 77);
        expect(cleared.hasMore, isTrue);
        expect(cleared.selectedIds, isEmpty);
        expect(repo.directoryRequests.map((e) => e.page), <int>[1, 2, 1]);
        expect(find.byKey(_loadMoreKey), findsOneWidget);
        expect(_enabled(tester, _loadMoreKey), isTrue);
        expect(_summaryText(tester), '已显示 50 / 共 77 项');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'loadMore failure keeps existing rows and shows inline error + retry; tapping retry succeeds, clears error and eventually shows all loaded',
      (tester) async {
        final ControllableFilesRepository repo = await _pumpFiles(
          tester,
          extras: 60,
          size: const Size(1440, 900),
        );
        expect(_state(tester).entries, hasLength(50));
        final List<String> beforeIds = _state(
          tester,
        ).entries.map((FileEntry e) => e.id).toList();
        repo.nextDirectoryPageError = const CoreException(
          code: 'internal',
          message: '分页内容加载失败请重试',
          retryable: true,
        );
        final ScrollPosition position = _filesScrollable(tester).position;
        position.jumpTo(position.maxScrollExtent);
        await tester.pump();
        await tester.pumpAndSettle();
        final FilesState failed = _state(tester);
        expect(failed.entries.map((FileEntry e) => e.id), beforeIds);
        expect(failed.entries, hasLength(50));
        expect(failed.page, 1);
        expect(failed.total, 67);
        expect(failed.hasMore, isTrue);
        expect(failed.loadingMore, isFalse);
        expect(failed.loadMoreErrorCode, 'internal');
        expect(failed.loadMoreErrorMessage, '分页内容加载失败请重试');
        expect(failed.errorCode, isNull);
        expect(repo.directoryRequests.map((e) => e.page), <int>[1, 2]);
        expect(find.byKey(_errorKey), findsOneWidget);
        expect(find.byKey(_retryKey), findsOneWidget);
        expect(find.byKey(_loadMoreKey), findsNothing);
        expect(
          tester.widget<Text>(find.byKey(_errorKey)).data,
          contains('分页内容加载失败请重试'),
        );
        // Existing rows remain rendered near the bottom.
        expect(
          find.byKey(ValueKey<String>('file-row-${beforeIds.last}')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        await tester.ensureVisible(find.byKey(_retryKey));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(_retryKey));
        await tester.pumpAndSettle();
        final FilesState retried = _state(tester);
        expect(retried.entries, hasLength(67));
        expect(retried.page, 2);
        expect(retried.total, 67);
        expect(retried.hasMore, isFalse);
        expect(retried.loadingMore, isFalse);
        expect(retried.loadMoreErrorCode, isNull);
        expect(retried.loadMoreErrorMessage, isNull);
        expect(repo.directoryRequests.map((e) => e.page), <int>[1, 2, 2]);
        expect(find.byKey(_errorKey), findsNothing);
        expect(find.byKey(_retryKey), findsNothing);
        expect(find.byKey(_loadMoreKey), findsNothing);
        await _jumpToBottom(tester);
        expect(_summaryText(tester), '已显示 67 / 共 67 项');
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'UI race: pending folder loadMore is discarded when search starts; pending search loadMore is discarded on clear search; refresh discards a pending page and resets to page 1',
      (tester) async {
        final ControllableFilesRepository repo = await _pumpFiles(
          tester,
          extras: 70,
          size: const Size(1440, 6000),
        );
        expect(_state(tester).entries, hasLength(50));
        expect(repo.directoryRequests.map((e) => e.page), <int>[1]);
        // Start a folder loadMore and hold page 2.
        final Completer<DirectoryListing> folderGate =
            Completer<DirectoryListing>();
        repo.gatedDirectoryPage = folderGate;
        await tester.tap(find.byKey(_loadMoreKey));
        await tester.pump();
        expect(_state(tester).loadingMore, isTrue);
        expect(repo.directoryRequests.map((e) => e.page), <int>[1, 2]);

        // Type a search while the folder page is in flight.
        await tester.enterText(find.byKey(_searchKey), '分页文件');
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();
        FilesState searching = _state(tester);
        expect(searching.query, '分页文件');
        expect(searching.entries, hasLength(50));
        expect(searching.page, 1);
        expect(searching.hasMore, isTrue);
        expect(searching.loadingMore, isFalse);
        expect(searching.hasLoadMoreError, isFalse);
        expect(repo.searchRequests.map((e) => e.page), <int>[1]);
        final List<String> searchIds = searching.entries
            .map((FileEntry e) => e.id)
            .toList();

        folderGate.complete(await repo.realDirectoryPage('root', page: 2));
        await tester.pumpAndSettle();
        searching = _state(tester);
        expect(searching.query, '分页文件');
        expect(searching.entries.map((FileEntry e) => e.id), searchIds);
        expect(searching.entries, hasLength(50));
        expect(searching.page, 1);
        expect(searching.hasMore, isTrue);
        expect(searching.loadingMore, isFalse);
        expect(searching.loadMoreErrorMessage, isNull);
        expect(find.byKey(_loadMoreKey), findsOneWidget);
        expect(_enabled(tester, _loadMoreKey), isTrue);
        expect(tester.takeException(), isNull);

        // Start a search loadMore and hold search page 2.
        final Completer<FileSearchPage> searchGate =
            Completer<FileSearchPage>();
        repo.gatedSearchPage = searchGate;
        await tester.tap(find.byKey(_loadMoreKey));
        await tester.pump();
        expect(_state(tester).loadingMore, isTrue);
        expect(repo.searchRequests.map((e) => e.page), <int>[1, 2]);

        // Clear search while search page 2 is in flight.
        await tester.tap(find.byKey(_clearSearchKey));
        await tester.pumpAndSettle();
        FilesState cleared = _state(tester);
        expect(cleared.query, isEmpty);
        expect(cleared.entries, hasLength(50));
        expect(cleared.page, 1);
        expect(cleared.total, 77);
        expect(cleared.hasMore, isTrue);
        expect(cleared.loadingMore, isFalse);
        expect(cleared.hasLoadMoreError, isFalse);
        final List<String> rootIds = cleared.entries
            .map((FileEntry e) => e.id)
            .toList();

        searchGate.complete(await repo.realSearchPage('分页文件', page: 2));
        await tester.pumpAndSettle();
        cleared = _state(tester);
        expect(cleared.query, isEmpty);
        expect(cleared.entries.map((FileEntry e) => e.id), rootIds);
        expect(cleared.entries, hasLength(50));
        expect(cleared.page, 1);
        expect(cleared.total, 77);
        expect(cleared.hasMore, isTrue);
        expect(cleared.loadingMore, isFalse);
        expect(cleared.loadMoreErrorCode, isNull);
        expect(cleared.loadMoreErrorMessage, isNull);
        expect(tester.takeException(), isNull);

        // Hold another folder page, then press refresh.
        final Completer<DirectoryListing> refreshGate =
            Completer<DirectoryListing>();
        repo.gatedDirectoryPage = refreshGate;
        await tester.tap(find.byKey(_loadMoreKey));
        await tester.pump();
        expect(_state(tester).loadingMore, isTrue);
        expect(repo.directoryRequests.where((e) => e.page == 2).length, 2);
        await tester.tap(find.byKey(_refreshKey));
        await tester.pumpAndSettle();
        FilesState refreshed = _state(tester);
        expect(refreshed.status, FilesLoadStatus.ready);
        expect(refreshed.entries, hasLength(50));
        expect(refreshed.page, 1);
        expect(refreshed.total, 77);
        expect(refreshed.hasMore, isTrue);
        expect(refreshed.loadingMore, isFalse);
        expect(refreshed.loadMoreErrorMessage, isNull);
        final List<String> refreshedIds = refreshed.entries
            .map((FileEntry e) => e.id)
            .toList();

        refreshGate.complete(await repo.realDirectoryPage('root', page: 2));
        await tester.pumpAndSettle();
        refreshed = _state(tester);
        expect(refreshed.entries.map((FileEntry e) => e.id), refreshedIds);
        expect(refreshed.entries, hasLength(50));
        expect(refreshed.page, 1);
        expect(refreshed.total, 77);
        expect(refreshed.hasMore, isTrue);
        expect(refreshed.loadingMore, isFalse);
        expect(refreshed.loadMoreErrorCode, isNull);
        expect(refreshed.loadMoreErrorMessage, isNull);
        expect(find.byKey(_loadMoreKey), findsOneWidget);
        expect(_enabled(tester, _loadMoreKey), isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Files pagination footer · phone layout & offset', () {
    testWidgets(
      'phone 400x860: scrolling folder list auto-loads all pages, completion summary fits; search pagination also auto-loads and fits without overflow',
      (tester) async {
        final ControllableFilesRepository repo = await _pumpFiles(
          tester,
          extras: 60,
          size: const Size(400, 860),
        );
        expect(_state(tester).entries, hasLength(50));
        expect(_state(tester).page, 1);
        expect(_state(tester).total, 67);
        expect(_state(tester).hasMore, isTrue);
        expect(tester.takeException(), isNull);

        await _jumpToBottom(tester);
        final FilesState done = _state(tester);
        expect(done.entries, hasLength(67));
        expect(done.page, 2);
        expect(done.total, 67);
        expect(done.hasMore, isFalse);
        expect(done.loadingMore, isFalse);
        expect(done.loadMoreErrorMessage, isNull);
        expect(repo.directoryRequests.map((e) => e.page), <int>[1, 2]);
        await _jumpToBottom(tester);
        expect(find.byKey(_footerKey), findsOneWidget);
        expect(_summaryText(tester), '已显示 67 / 共 67 项');
        expect(find.byKey(_loadMoreKey), findsNothing);
        expect(tester.takeException(), isNull);

        // Search on the phone: auto-load second (last) page near the bottom.
        await tester.enterText(find.byKey(_searchKey), '分页文件');
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();
        final FilesState searchFirst = _state(tester);
        expect(searchFirst.query, '分页文件');
        expect(searchFirst.entries, hasLength(50));
        expect(searchFirst.page, 1);
        expect(searchFirst.hasMore, isTrue);
        expect(tester.takeException(), isNull);
        await _jumpToBottom(tester);
        final FilesState searchDone = _state(tester);
        expect(searchDone.entries, hasLength(60));
        expect(searchDone.page, 2);
        expect(searchDone.hasMore, isFalse);
        expect(searchDone.loadingMore, isFalse);
        expect(repo.searchRequests.map((e) => e.page), <int>[1, 2]);
        await _jumpToBottom(tester);
        expect(find.byKey(_footerKey), findsOneWidget);
        expect(_summaryText(tester), '已全部加载（共 60 项）');
        expect(find.byKey(_loadMoreKey), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
