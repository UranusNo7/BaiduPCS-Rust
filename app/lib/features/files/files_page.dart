import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../data/remote_paths.dart';
import '../../data/repositories.dart';
import '../../shared/widgets/app_snackbar.dart';
import '../../shared/widgets/page_header.dart';
import '../../shared/widgets/state_views.dart';
import '../shares/share_create_dialog.dart';
import '../shares/share_paths.dart';
import '../shares/shares_controller.dart';
import '../shares/widgets/share_result_dialog.dart';
import '../transfers/transfers_controller.dart';
import '../transfers/transfer_jobs_controller.dart';
import '../transfers/upload_scan_controller.dart';
import 'files_controller.dart';
import 'file_operation_dialogs.dart';
import 'transfer_dialog.dart';
import 'transfer_target_picker.dart';
import 'upload_drop_target.dart';
import 'upload_file_picker.dart';
import 'widgets/file_row.dart';
import 'widgets/file_side_panel.dart';

enum _FileAction { open, download, share, copyTo, moveTo, rename, delete }

enum _UploadSource { files, folder }

/// Files domain: breadcrumbs + search, a virtualised list, multi-selection,
/// desktop toolbar / hover / context menu and a mobile bottom action bar.
/// On wide windows a second pane shows file details or a folder overview.
class FilesPage extends ConsumerStatefulWidget {
  const FilesPage({super.key});

  @override
  ConsumerState<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends ConsumerState<FilesPage> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final ScrollController _scrollController = ScrollController();
  Timer? _searchDebounce;
  Timer? _doubleClickTimer;
  String? _pendingTapId;
  int? _anchorIndex;
  bool _uploadBusy = false;
  bool _dropHovering = false;
  bool _shareOpen = false;
  bool _transferOpen = false;
  bool _fileOperationBusy = false;
  _UploadOptions _uploadOptions = const _UploadOptions();

  FilesController get _controller => ref.read(filesControllerProvider.notifier);

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_maybeLoadMore);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _doubleClickTimer?.cancel();
    _searchController.dispose();
    _searchFocus.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// Announces the near-bottom state to the controller via a microtask so
  /// scrolling/layout never mutates provider state during build. The
  /// controller itself ignores duplicate calls while a page is in flight;
  /// errors require an explicit retry (button) instead of an auto-retry loop.
  void _maybeLoadMore() {
    if (!mounted || !_scrollController.hasClients) return;
    final FilesState state = ref.read(filesControllerProvider);
    if (state.status != FilesLoadStatus.ready ||
        !state.hasMore ||
        state.loadingMore ||
        state.hasLoadMoreError) {
      return;
    }
    final ScrollPosition position = _scrollController.position;
    if (!position.hasContentDimensions ||
        position.maxScrollExtent <= 0 ||
        position.pixels <= 0 ||
        position.pixels < position.maxScrollExtent - 180) {
      return;
    }
    Future<void>.microtask(() {
      if (!mounted) return;
      final FilesState latest = ref.read(filesControllerProvider);
      if (latest.status != FilesLoadStatus.ready ||
          !latest.hasMore ||
          latest.loadingMore ||
          latest.hasLoadMoreError) {
        return;
      }
      unawaited(_controller.loadMore());
    });
  }

  // ---------------------------------------------------------------------------
  // Search & breadcrumbs
  // ---------------------------------------------------------------------------

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 220), () {
      if (!mounted) return;
      _controller.setQuery(value);
    });
  }

  void _submitSearch(String value) {
    _searchDebounce?.cancel();
    _controller.setQuery(value);
  }

  void _clearSearch() {
    _searchDebounce?.cancel();
    _searchController.clear();
    _searchFocus.unfocus();
    _controller.clearSearch();
  }

  void _openFolder(String folderId) {
    _cancelPendingTap();
    _anchorIndex = null;
    _controller.openFolder(folderId);
  }

  void _cancelPendingTap() {
    _doubleClickTimer?.cancel();
    _pendingTapId = null;
  }

  // ---------------------------------------------------------------------------
  // Selection & row gestures
  // ---------------------------------------------------------------------------

  void _handleDesktopTap(FileEntry entry, FilesState state) {
    final bool ctrl =
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    final bool shift = HardwareKeyboard.instance.isShiftPressed;
    final int index = state.entries.indexWhere(
      (FileEntry item) => item.id == entry.id,
    );

    if (shift && _anchorIndex != null && index >= 0) {
      _controller.selectRange(_anchorIndex!, index);
      return;
    }
    if (ctrl) {
      _controller.toggleSelection(entry.id);
      _anchorIndex = index;
      _cancelPendingTap();
      return;
    }

    // The first click selects immediately; a second click on the same row
    // within the double-click window opens folders. This avoids the ~300 ms
    // delay Flutter's onDoubleTap recogniser would add to every selection.
    if (_pendingTapId == entry.id) {
      _cancelPendingTap();
      if (entry.isFolder) {
        _openFolder(entry.id);
      } else {
        _controller.selectOnly(entry.id);
      }
      return;
    }

    _controller.selectOnly(entry.id);
    _anchorIndex = index;
    _pendingTapId = entry.id;
    _doubleClickTimer?.cancel();
    _doubleClickTimer = Timer(const Duration(milliseconds: 360), () {
      if (mounted) _pendingTapId = null;
    });
  }

  void _handleMobileTap(FileEntry entry, FilesState state) {
    if (state.selectedIds.isEmpty) {
      if (entry.isFolder) {
        _openFolder(entry.id);
      } else {
        _controller.toggleSelection(entry.id);
        _anchorIndex = state.entries.indexWhere(
          (FileEntry item) => item.id == entry.id,
        );
      }
      return;
    }
    _controller.toggleSelection(entry.id);
  }

  void _handleLongPress(FileEntry entry) {
    final FilesState state = ref.read(filesControllerProvider);
    if (!state.selectedIds.contains(entry.id)) {
      _controller.toggleSelection(entry.id);
    }
    _anchorIndex = state.entries.indexWhere(
      (FileEntry item) => item.id == entry.id,
    );
  }

  void _handleToggleCheck(FileEntry entry) {
    _cancelPendingTap();
    _controller.toggleSelection(entry.id);
    _anchorIndex = ref
        .read(filesControllerProvider)
        .entries
        .indexWhere((FileEntry item) => item.id == entry.id);
  }

  // ---------------------------------------------------------------------------
  // Context menu
  // ---------------------------------------------------------------------------

  Future<void> _showContextMenu(
    BuildContext context,
    FileEntry entry,
    Offset globalPosition,
  ) async {
    final FilesState current = ref.read(filesControllerProvider);
    if (current.selectedIds.length != 1 ||
        !current.selectedIds.contains(entry.id)) {
      _controller.selectOnly(entry.id);
      _anchorIndex = current.entries.indexWhere(
        (FileEntry item) => item.id == entry.id,
      );
    }
    _cancelPendingTap();

    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final RenderBox overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final RelativeRect position = RelativeRect.fromRect(
      Rect.fromPoints(globalPosition, globalPosition),
      Offset.zero & overlay.size,
    );
    final bool canOperate =
        ref.read(filesRepositoryProvider) is CloudFileOperationsRepository;

    final _FileAction? action = await showMenu<_FileAction>(
      context: context,
      position: position,
      popUpAnimationStyle: AppMotion.popupMenu,
      color: palette.surface,
      items: <PopupMenuEntry<_FileAction>>[
        if (entry.isFolder)
          _menuItem(
            _FileAction.open,
            Icons.folder_open_rounded,
            s.actionOpen,
            palette,
          ),
        _menuItem(
          _FileAction.download,
          Icons.download_rounded,
          s.actionDownload,
          palette,
        ),
        _menuItem(
          _FileAction.share,
          Icons.share_rounded,
          s.actionShare,
          palette,
        ),
        if (canOperate) ...<PopupMenuEntry<_FileAction>>[
          _menuItem(
            _FileAction.copyTo,
            Icons.copy_all_rounded,
            s.fileOpCopyAction,
            palette,
            enabled: !_fileOperationBusy,
          ),
          _menuItem(
            _FileAction.moveTo,
            Icons.drive_file_move_outlined,
            s.fileOpMoveAction,
            palette,
            enabled: !_fileOperationBusy,
          ),
        ],
        _menuItem(
          _FileAction.rename,
          Icons.drive_file_rename_outline_rounded,
          s.actionRename,
          palette,
        ),
        const PopupMenuDivider(height: 8),
        _menuItem(
          _FileAction.delete,
          Icons.delete_outline_rounded,
          s.actionDelete,
          palette,
          color: palette.danger,
        ),
      ],
    );
    if (action == null || !mounted || !context.mounted) return;

    switch (action) {
      case _FileAction.open:
        _openFolder(entry.id);
      case _FileAction.download:
        await _downloadEntries(context, <FileEntry>[entry]);
      case _FileAction.share:
        await _shareEntries(context, <FileEntry>[entry]);
      case _FileAction.copyTo:
        await _beginFileOperation(
          context,
          <FileEntry>[entry],
          CloudFileOperationKind.copy,
        );
      case _FileAction.moveTo:
        await _beginFileOperation(
          context,
          <FileEntry>[entry],
          CloudFileOperationKind.move,
        );
      case _FileAction.rename:
        await _renameEntry(context, entry);
      case _FileAction.delete:
        await _confirmDelete(context, <String>[entry.id]);
    }
  }

  PopupMenuItem<_FileAction> _menuItem(
    _FileAction value,
    IconData icon,
    String label,
    AppPalette palette, {
    Color? color,
    bool enabled = true,
  }) {
    return PopupMenuItem<_FileAction>(
      value: value,
      key: ValueKey<String>('files-context-${value.name}'),
      enabled: enabled,
      height: 38,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 17, color: color ?? palette.textSecondary),
          const SizedBox(width: 10),
          Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: color ?? palette.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Operations
  // ---------------------------------------------------------------------------

  String _messageFor(CoreException error, AppStrings s) =>
      error.code == 'DEMO_UNAVAILABLE' ? s.demoCoreError : error.message;

  Future<void> _downloadSelected(BuildContext context) async {
    final List<FileEntry> selected = ref
        .read(filesControllerProvider)
        .selectedEntries;
    await _downloadEntries(context, selected);
  }

  Future<void> _downloadEntries(
    BuildContext context,
    List<FileEntry> entries,
  ) async {
    if (entries.isEmpty) return;
    final AppStrings s = AppStrings.of(context);
    try {
      final List<TransferTask> created = await ref
          .read(transfersRepositoryProvider)
          .enqueueDownloads(entries);
      if (!mounted || !context.mounted) return;
      ref.invalidate(transferListProvider(TransferKind.download));
      AppSnackBar.show(context, s.filesDownloadQueued(created.length));
    } on CoreException catch (error) {
      if (!mounted || !context.mounted) return;
      AppSnackBar.show(context, _messageFor(error, s), isError: true);
    }
  }

  // ---------------------------------------------------------------------------
  // Share-link transfer dialog (转存)
  // ---------------------------------------------------------------------------

  Future<void> _openTransferDialog(BuildContext context) async {
    if (_transferOpen) return;
    final FilesState state = ref.read(filesControllerProvider);
    setState(() => _transferOpen = true);
    try {
      final AppStrings s = AppStrings.of(context);
      final String savePath;
      try {
        savePath = await ref
            .read(filesRepositoryProvider)
            .remotePathForFolder(state.folderId);
      } catch (error) {
        if (!mounted || !context.mounted) return;
        final String message = error is CoreException
            ? _messageFor(error, s)
            : s.genericError;
        AppSnackBar.show(context, message, isError: true);
        return;
      }
      if (!mounted || !context.mounted) return;
      // Prefer the fs_id reported by the directory listing; fall back to a
      // numeric folder id (real Core cache) or 0 for root/unknown fake ids.
      final int saveFsId = state.folderFsId != 0
          ? state.folderFsId
          : (int.tryParse(state.folderId) ?? 0);
      final CreatedTransfer? created = await showTransferDialog(
        context,
        savePath: savePath,
        saveFsId: saveFsId,
      );
      if (created == null || !mounted || !context.mounted) return;
      final String? taskId = created.taskId?.trim();
      AppSnackBar.show(
        context,
        taskId != null && taskId.isNotEmpty
            ? s.transferCreatedToastWithTask(taskId)
            : s.transferCreatedToast,
      );
      ref.invalidate(transferJobsProvider);
      context.go('/transfers/transfer');
    } finally {
      if (mounted) setState(() => _transferOpen = false);
    }
  }

  // ---------------------------------------------------------------------------
  // Share selected entries (create share → result dialog → refresh shares)
  // ---------------------------------------------------------------------------

  Future<void> _shareSelected(BuildContext context) async {
    final List<FileEntry> selected = ref
        .read(filesControllerProvider)
        .selectedEntries;
    await _shareEntries(context, selected);
  }

  Future<void> _shareEntries(
    BuildContext context,
    List<FileEntry> entries,
  ) async {
    if (_shareOpen || entries.isEmpty) return;
    final List<String> paths = buildSharePathsForEntries(entries);
    if (paths.isEmpty) return;
    _shareOpen = true;
    try {
      final ShareCreated? created = await showShareCreateDialog(
        context,
        paths: paths,
      );
      if (created == null || !mounted || !context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (BuildContext dialogContext) =>
            ShareResultDialog(created: created),
      );
      if (!mounted || !context.mounted) return;
      // Reset the shares list after the result dialog closes so the next visit
      // to /shares reloads page 1 containing the newly created share.
      ref.invalidate(sharesProvider);
    } finally {
      _shareOpen = false;
    }
  }

  // ---------------------------------------------------------------------------
  // Upload from local files / folders
  // ---------------------------------------------------------------------------

  Future<void> _startUploadFlow(BuildContext context) async {
    if (_uploadBusy) return;
    final AppStrings s = AppStrings.of(context);
    final String? remoteDirectory = await _resolveRemoteDirectory(context, s);
    if (remoteDirectory == null || !mounted || !context.mounted) return;
    final _UploadSelection? selection =
    await showModalBottomSheet<_UploadSelection>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      sheetAnimationStyle: AppMotion.bottomSheet,
      backgroundColor: context.palette.surface,
          constraints: BoxConstraints(
            maxWidth: 520,
            maxHeight: MediaQuery.sizeOf(context).height * 0.9,
          ),
          builder: (BuildContext sheetContext) => _UploadSourceSheet(
            remoteDirectory: remoteDirectory,
            initialOptions: _uploadOptions,
          ),
        );
    if (selection == null || !mounted || !context.mounted) return;
    _uploadOptions = selection.options;
    await _runUpload(
      context,
      source: selection.source,
      remoteDirectory: remoteDirectory,
      options: selection.options,
    );
  }

  /// Resolves the current cloud folder path; failures use the existing upload
  /// error SnackBars and return `null`.
  Future<String?> _resolveRemoteDirectory(
    BuildContext context,
    AppStrings s,
  ) async {
    final String folderId = ref.read(filesControllerProvider).folderId;
    try {
      return await ref
          .read(filesRepositoryProvider)
          .remotePathForFolder(folderId);
    } on CoreException catch (error) {
      if (!mounted || !context.mounted) return null;
      AppSnackBar.show(context, _messageFor(error, s), isError: true);
      return null;
    } catch (error) {
      if (!mounted || !context.mounted) return null;
      AppSnackBar.show(
        context,
        s.filesUploadFailed(error.toString()),
        isError: true,
      );
      return null;
    }
  }

  Future<void> _runUpload(
    BuildContext context, {
    required _UploadSource source,
    required String remoteDirectory,
    required _UploadOptions options,
  }) async {
    if (_uploadBusy) return;
    final AppStrings s = AppStrings.of(context);
    final UploadFilePicker picker = ref.read(uploadFilePickerProvider);
    setState(() => _uploadBusy = true);
    try {
      if (source == _UploadSource.files) {
        final List<String> localPaths = await picker.pickFiles();
        if (!mounted || !context.mounted) return;
        if (localPaths.isEmpty) return;
        await _enqueueUploads(
          context,
          remoteDirectory: remoteDirectory,
          localPaths: localPaths,
          localFolders: const <String>[],
          options: options,
        );
        return;
      }

      final String? localFolder = await picker.pickFolder();
      if (!mounted || !context.mounted) return;
      if (localFolder == null || localFolder.trim().isEmpty) return;
      await _enqueueUploads(
        context,
        remoteDirectory: remoteDirectory,
        localPaths: const <String>[],
        localFolders: <String>[localFolder],
        options: options,
      );
    } on CoreException catch (error) {
      if (!mounted || !context.mounted) return;
      AppSnackBar.show(context, _messageFor(error, s), isError: true);
    } catch (error) {
      if (!mounted || !context.mounted) return;
      AppSnackBar.show(
        context,
        s.filesUploadFailed(error.toString()),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _uploadBusy = false);
    }
  }

  /// Shared upload enqueue path for the picker flow and desktop drag-and-drop:
  /// files go through `enqueueUploadFiles`, folders through
  /// `enqueueFolderUpload` + scan tracking. The caller owns `_uploadBusy` and
  /// converts thrown errors into SnackBars.
  Future<void> _enqueueUploads(
    BuildContext context, {
    required String remoteDirectory,
    required List<String> localPaths,
    required List<String> localFolders,
    required _UploadOptions options,
  }) async {
    final AppStrings s = AppStrings.of(context);
    final TransfersRepository repository = ref.read(
      transfersRepositoryProvider,
    );

    if (localPaths.isNotEmpty) {
      final UploadFilesResult result = await repository.enqueueUploadFiles(
        localPaths: localPaths,
        remoteDirectory: remoteDirectory,
        encrypt: options.encrypt,
        conflictStrategy: options.conflictStrategy?.wireValue,
        skipRapidUpload: options.skipRapidUpload,
      );
      if (!mounted || !context.mounted) return;
      if (result.createdCount > 0) {
        ref.invalidate(transferListProvider(TransferKind.upload));
      }
      if (result.failures.isEmpty) {
        if (result.createdCount > 0) {
          AppSnackBar.show(context, s.filesUploadQueued(result.createdCount));
        }
      } else {
        final String details = result.failures
            .map(
              (UploadFailure failure) =>
                  '${failure.fileName} (${failure.message})',
            )
            .join('; ');
        if (result.createdCount == 0) {
          AppSnackBar.show(
            context,
            s.filesUploadFailed(details),
            isError: true,
          );
        } else {
          AppSnackBar.show(
            context,
            s.filesUploadPartial(
              result.createdCount,
              result.failedCount,
              details,
            ),
            isError: true,
          );
        }
      }
    }

    for (final String rawFolder in localFolders) {
      final String trimmedFolder = rawFolder.trim();
      if (trimmedFolder.isEmpty) continue;
      final String folderName = localBaseName(trimmedFolder);
      final String remoteFolder = remoteChildPath(
        remoteDirectory,
        folderName.isEmpty ? 'upload' : folderName,
      );
      final String scanTaskId = await repository.enqueueFolderUpload(
        localFolder: trimmedFolder,
        remoteFolder: remoteFolder,
        encrypt: options.encrypt,
        conflictStrategy: options.conflictStrategy?.wireValue,
        skipRapidUpload: options.skipRapidUpload,
      );
      if (!mounted || !context.mounted) return;
      final String displayName = folderName.isEmpty
          ? trimmedFolder
          : folderName;
      ref
          .read(uploadScansProvider.notifier)
          .startScan(
            scanTaskId: scanTaskId,
            folderName: displayName,
            remoteFolder: remoteFolder,
            localFolder: trimmedFolder,
          );
      ref.invalidate(transferListProvider(TransferKind.upload));
      AppSnackBar.show(context, s.filesUploadFolderStarted(displayName));
    }
  }

  // ---------------------------------------------------------------------------
  // Desktop drag-and-drop upload
  // ---------------------------------------------------------------------------

  void _handleDragEntered() {
    if (!mounted || _dropHovering) return;
    setState(() => _dropHovering = true);
  }

  void _handleDragExited() {
    if (!mounted || !_dropHovering) return;
    setState(() => _dropHovering = false);
  }

  /// Handles a desktop drop: classifies each local path (files, folders or a
  /// mix), then uploads files to the current cloud folder and starts folder
  /// scans for directories using the same shared enqueue path as the upload
  /// button. Drops while busy or in demo/offline fallback are rejected with a
  /// SnackBar; empty or vanished paths are ignored safely.
  Future<void> _handleDrop(List<String> rawPaths) async {
    if (!mounted) return;
    if (_dropHovering) setState(() => _dropHovering = false);
    final List<String> paths = <String>[
      for (final String raw in rawPaths)
        if (raw.trim().isNotEmpty) raw.trim(),
    ];
    if (paths.isEmpty) return;
    final AppStrings s = AppStrings.of(context);
    if (_uploadBusy) {
      AppSnackBar.show(context, s.filesDropBusy, isError: true);
      return;
    }
    if (ref.read(demoDataEnabledProvider)) {
      AppSnackBar.show(context, s.filesDropUnavailable, isError: true);
      return;
    }
    final _UploadOptions options = _uploadOptions;
    final String? remoteDirectory = await _resolveRemoteDirectory(context, s);
    if (remoteDirectory == null || !mounted || !context.mounted) return;
    // Re-check after the async resolution: a picker/upload may have started.
    if (_uploadBusy) {
      AppSnackBar.show(context, s.filesDropBusy, isError: true);
      return;
    }
    setState(() => _uploadBusy = true);
    try {
      final DroppedPathClassifier classifier = ref.read(
        droppedPathClassifierProvider,
      );
      final List<String> files = <String>[];
      final List<String> folders = <String>[];
      final Set<String> seen = <String>{};
      for (final String path in paths) {
        if (!seen.add(path)) continue;
        DroppedPathKind? kind;
        try {
          kind = await classifier.classify(path);
        } catch (_) {
          kind = null;
        }
        if (!mounted) return;
        if (kind == DroppedPathKind.file) {
          files.add(path);
        } else if (kind == DroppedPathKind.directory) {
          folders.add(path);
        }
      }
      if (!mounted || !context.mounted) return;
      if (files.isEmpty && folders.isEmpty) return;
      await _enqueueUploads(
        context,
        remoteDirectory: remoteDirectory,
        localPaths: files,
        localFolders: folders,
        options: options,
      );
    } on CoreException catch (error) {
      if (!mounted || !context.mounted) return;
      AppSnackBar.show(context, _messageFor(error, s), isError: true);
    } catch (error) {
      if (!mounted || !context.mounted) return;
      AppSnackBar.show(
        context,
        s.filesUploadFailed(error.toString()),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _uploadBusy = false);
    }
  }

  String _dropRemotePath(FilesState state) {
    if (state.breadcrumbs.isEmpty) return '/';
    return '/${state.breadcrumbs.map((FolderCrumb crumb) => crumb.name).join('/')}';
  }

  Future<void> _renameSelected(BuildContext context) async {
    final List<FileEntry> selected = ref
        .read(filesControllerProvider)
        .selectedEntries;
    if (selected.length != 1) return;
    await _renameEntry(context, selected.first);
  }

  Future<void> _renameEntry(BuildContext context, FileEntry entry) async {
    final AppStrings s = AppStrings.of(context);
    final String? newName = await showDialog<String>(
      context: context,
      builder: (BuildContext dialogContext) => _NameDialog(
        title: s.filesRenameTitle,
        hint: s.filesRenameHint,
        initialValue: entry.name,
        confirmLabel: s.actionSave,
        emptyError: s.filesNameRequired,
      ),
    );
    if (newName == null || !mounted || !context.mounted) return;
    final String trimmed = newName.trim();
    if (trimmed.isEmpty || trimmed == entry.name) return;
    try {
      await _controller.rename(entry.id, trimmed);
      if (!mounted || !context.mounted) return;
      AppSnackBar.show(context, '${s.filesRenamed} · $trimmed');
    } on CoreException catch (error) {
      if (!mounted || !context.mounted) return;
      AppSnackBar.show(context, _messageFor(error, s), isError: true);
    }
  }

  Future<void> _deleteSelected(BuildContext context) async {
    final List<String> ids = ref
        .read(filesControllerProvider)
        .selectedIds
        .toList(growable: false);
    await _confirmDelete(context, ids);
  }

  Future<void> _confirmDelete(BuildContext context, List<String> ids) async {
    if (ids.isEmpty) return;
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool dark = context.isDark;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          icon: Icon(
            Icons.delete_outline_rounded,
            color: palette.danger,
            size: 26,
          ),
          title: Text(s.filesDeleteTitle(ids.length)),
          content: Text(s.filesDeleteBody),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(s.actionCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: FilledButton.styleFrom(
                backgroundColor: dark
                    ? const Color(0xFFE56772)
                    : const Color(0xFFC3323F),
                foregroundColor: dark ? const Color(0xFF3A0A10) : Colors.white,
              ),
              child: Text(s.actionDelete),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted || !context.mounted) return;
    try {
      await _controller.deleteEntries(ids);
      if (!mounted || !context.mounted) return;
      AppSnackBar.show(context, s.filesDeleted(ids.length));
    } on CoreException catch (error) {
      if (!mounted || !context.mounted) return;
      AppSnackBar.show(context, _messageFor(error, s), isError: true);
    }
  }

  // ---------------------------------------------------------------------------
  // Cloud-internal copy / move
  // ---------------------------------------------------------------------------

  List<FileEntry> _snapshotFileOperationSources(Iterable<FileEntry> sources) {
    final List<FileEntry> snapshot = <FileEntry>[];
    final Set<String> seen = <String>{};
    for (final FileEntry entry in sources) {
      if (seen.add(entry.id)) snapshot.add(entry);
    }
    return List<FileEntry>.unmodifiable(snapshot);
  }

  Future<void> _beginFileOperation(
    BuildContext context,
    List<FileEntry> rawSources,
    CloudFileOperationKind kind,
  ) async {
    if (_fileOperationBusy) return;
    final List<FileEntry> sources = _snapshotFileOperationSources(rawSources);
    if (sources.isEmpty) return;
    final FilesRepository repository = ref.read(filesRepositoryProvider);
    if (repository is! CloudFileOperationsRepository) return;
    if (!mounted) return;
    final AppStrings s = AppStrings.of(context);
    final List<String> ids = sources
        .map((FileEntry entry) => entry.id)
        .toList(growable: false);
    final bool isCopy = kind == CloudFileOperationKind.copy;
    setState(() => _fileOperationBusy = true);
    try {
      final FilesState current = ref.read(filesControllerProvider);
      final String currentPath = current.breadcrumbs.isEmpty
          ? '/'
          : normalizeRemotePath(
              '/${current.breadcrumbs.map((FolderCrumb crumb) => crumb.name).join('/')}',
            );
      final int currentFsId = current.folderFsId != 0
          ? current.folderFsId
          : (current.folderId == FilesRepository.rootFolderId ||
                    current.folderId == '/'
                ? 0
                : (int.tryParse(current.folderId) ?? 0));
      final TransferTargetSelection? target = await showTransferTargetPicker(
        context,
        repository: repository,
        initialPath: currentPath,
        initialFsId: currentFsId,
        initialFolderId: current.folderId,
        initialBreadcrumbs: current.breadcrumbs,
        startAtInitial: true,
        title: isCopy ? s.fileOpCopyTargetTitle : s.fileOpMoveTargetTitle,
        icon: isCopy ? Icons.copy_all_rounded : Icons.drive_file_move_outlined,
        confirmLabel: s.fileOpTargetConfirmLabel,
        destinationValidator: (String targetPath) =>
            fileOperationDestinationError(
              sources: sources,
              targetPath: targetPath,
              kind: kind,
              s: s,
            ),
      );
      if (target == null || !mounted || !context.mounted) return;
      final CloudFileOperationResult? result =
          await showDialog<CloudFileOperationResult>(
            context: context,
            barrierDismissible: false,
            builder: (BuildContext dialogContext) => FileOperationConfirmDialog(
              kind: kind,
              sources: sources,
              targetPath: target.path,
              onConfirm: (CloudFileConflictPolicy policy) =>
                  _runFileOperation(
                    context,
                    ids,
                    kind,
                    target.path,
                    policy,
                    s,
                  ),
            ),
          );
      if (result == null || !mounted || !context.mounted) return;
      AppSnackBar.show(
        context,
        fileOperationFeedbackMessage(
          result: result,
          kind: kind,
          targetPath: target.path,
          s: s,
        ),
        isError: result.failedItems.isNotEmpty,
      );
    } finally {
      if (mounted) setState(() => _fileOperationBusy = false);
    }
  }

  Future<CloudFileOperationResult> _runFileOperation(
    BuildContext pageContext,
    List<String> ids,
    CloudFileOperationKind kind,
    String destPath,
    CloudFileConflictPolicy policy,
    AppStrings s,
  ) async {
    try {
      return kind == CloudFileOperationKind.copy
          ? await _controller.copyEntries(
              ids,
              destPath: destPath,
              policy: policy,
            )
          : await _controller.moveEntries(
              ids,
              destPath: destPath,
              policy: policy,
            );
    } on CoreException catch (error) {
      if (mounted && pageContext.mounted) {
        AppSnackBar.show(pageContext, _messageFor(error, s), isError: true);
      }
      rethrow;
    } catch (_) {
      if (mounted && pageContext.mounted) {
        AppSnackBar.show(pageContext, s.genericError, isError: true);
      }
      rethrow;
    }
  }

  Future<void> _createFolder(BuildContext context) async {
    final AppStrings s = AppStrings.of(context);
    final String? name = await showDialog<String>(
      context: context,
      builder: (BuildContext dialogContext) => _NameDialog(
        title: s.actionNewFolder,
        hint: s.filesNewFolderHint,
        initialValue: '',
        confirmLabel: s.actionCreate,
        emptyError: s.filesNameRequired,
      ),
    );
    if (name == null || !mounted || !context.mounted) return;
    try {
      await _controller.createFolder(name);
      if (!mounted || !context.mounted) return;
      AppSnackBar.show(context, '${s.filesNewFolderCreated} · $name');
    } on CoreException catch (error) {
      if (!mounted || !context.mounted) return;
      AppSnackBar.show(context, _messageFor(error, s), isError: true);
    }
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final FilesState state = ref.watch(filesControllerProvider);
    // Keep auto-disposed folder-scan polling alive while the Files page is
    // mounted, so a scan started here keeps progressing until the user
    // opens the Uploads tab (which also watches the controller).
    ref.watch(uploadScansProvider);
    final AppStrings s = AppStrings.of(context);
    final bool desktop =
        MediaQuery.sizeOf(context).width >= AppBreakpoints.compact;
    final double horizontal = desktop
        ? AppSizes.desktopPageHPad
        : AppSizes.compactPageHPad;
    final double top = desktop ? AppSpacing.xxl : AppSpacing.md;
    final double bottom = desktop ? AppSpacing.xl : AppSpacing.sm;

    ref.listen<FilesState>(filesControllerProvider, (
      FilesState? previous,
      FilesState next,
    ) {
      if (previous == null) return;
      if (next.query.isEmpty && _searchController.text.isNotEmpty) {
        // External reset (e.g. account switch invalidated FilesController) or
        // leaving search via an open folder: drop the stale search text and
        // any pending debounce so the old query cannot be re-applied to the
        // new account / folder.
        _searchDebounce?.cancel();
        _searchDebounce = null;
        _searchController.clear();
        _searchFocus.unfocus();
      }
      if (previous.folderId != next.folderId || previous.query != next.query) {
        _anchorIndex = null;
        _cancelPendingTap();
        if (_scrollController.hasClients) _scrollController.jumpTo(0);
      }
    });

    final List<Widget> headerActions = desktop
        ? <Widget>[
            FilledButton.icon(
              key: const ValueKey<String>('files-upload-button'),
              onPressed: _uploadBusy
                  ? null
                  : () {
                      unawaited(_startUploadFlow(context));
                    },
              icon: _uploadBusy
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.upload_file_rounded, size: 17),
              label: Text(_uploadBusy ? s.filesUploading : s.actionUpload),
            ),
            const SizedBox(width: AppSpacing.sm),
            OutlinedButton.icon(
              key: const ValueKey<String>('files-transfer-button'),
              onPressed: _transferOpen
                  ? null
                  : () {
                      unawaited(_openTransferDialog(context));
                    },
              icon: const Icon(Icons.swap_horiz_rounded, size: 17),
              label: Text(s.actionTransfer),
            ),
            const SizedBox(width: AppSpacing.sm),
            OutlinedButton.icon(
              key: const ValueKey<String>('files-new-folder-button'),
              onPressed: () => _createFolder(context),
              icon: const Icon(Icons.create_new_folder_outlined, size: 17),
              label: Text(s.actionNewFolder),
            ),
            const SizedBox(width: AppSpacing.sm),
            IconButton(
              key: const ValueKey<String>('files-refresh-button'),
              tooltip: s.actionRefresh,
              onPressed: _controller.refresh,
              icon: const Icon(Icons.refresh_rounded, size: 19),
            ),
          ]
        : <Widget>[
            IconButton(
              key: const ValueKey<String>('files-upload-button'),
              tooltip: s.actionUpload,
              onPressed: _uploadBusy
                  ? null
                  : () {
                      unawaited(_startUploadFlow(context));
                    },
              icon: _uploadBusy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.upload_file_rounded, size: 20),
            ),
            IconButton(
              key: const ValueKey<String>('files-transfer-button'),
              tooltip: s.actionTransfer,
              onPressed: _transferOpen
                  ? null
                  : () {
                      unawaited(_openTransferDialog(context));
                    },
              icon: const Icon(Icons.swap_horiz_rounded, size: 20),
            ),
            IconButton(
              key: const ValueKey<String>('files-new-folder-button'),
              tooltip: s.actionNewFolder,
              onPressed: () => _createFolder(context),
              icon: const Icon(Icons.create_new_folder_outlined, size: 20),
            ),
            IconButton(
              key: const ValueKey<String>('files-refresh-button'),
              tooltip: s.actionRefresh,
              onPressed: _controller.refresh,
              icon: const Icon(Icons.refresh_rounded, size: 20),
            ),
          ];

    final UploadDropTargetBuilder buildDropTarget = ref.watch(
      uploadDropTargetBuilderProvider,
    );
    final Widget page = Padding(
      padding: EdgeInsets.fromLTRB(horizontal, top, horizontal, bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          PageHeader(
            title: s.filesTitle,
            subtitle: desktop ? s.filesSubtitle : null,
            actions: headerActions,
          ),
          SizedBox(height: desktop ? AppSpacing.xl : AppSpacing.md),
          Expanded(
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final Widget panel = _buildPanel(context, state, desktop);
                if (!desktop ||
                    constraints.maxWidth < AppSizes.inspectorMinWidth) {
                  return panel;
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Expanded(child: panel),
                    const SizedBox(width: AppSpacing.lg),
                    SizedBox(
                      width: AppSizes.secondaryPaneWidth,
                      child: FileSidePanel(
                        state: state,
                        onDownloadEntry: (FileEntry entry) =>
                            _downloadEntries(context, <FileEntry>[entry]),
                        onShareEntry: (FileEntry entry) =>
                            _shareEntries(context, <FileEntry>[entry]),
                        onRenameEntry: (FileEntry entry) =>
                            _renameEntry(context, entry),
                        onDeleteEntry: (FileEntry entry) =>
                            _confirmDelete(context, <String>[entry.id]),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
    // Native drag-and-drop target around the whole Files page. The builder is
    // injectable: production uses desktop_drop's DropTarget, tests a fake.
    return buildDropTarget(page, (
      onDragEntered: _handleDragEntered,
      onDragExited: _handleDragExited,
      onDrop: (List<String> paths) {
        unawaited(_handleDrop(paths));
      },
    ));
  }

  Widget _buildPanel(BuildContext context, FilesState state, bool desktop) {
    final AppPalette palette = context.palette;
    final bool hasSelection = state.selectedIds.isNotEmpty;
    final bool canOperate =
        ref.read(filesRepositoryProvider) is CloudFileOperationsRepository;

    final Widget searchField = _SearchField(
      searchController: _searchController,
      focusNode: _searchFocus,
      onChanged: _onSearchChanged,
      onSubmitted: _submitSearch,
      onCleared: _clearSearch,
    );
    final Widget locationBar = _LocationBar(
      state: state,
      onOpenFolder: _openFolder,
      onClearSearch: _clearSearch,
    );

    return Stack(
      children: <Widget>[
        Positioned.fill(
          child: Container(
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(AppRadii.xl),
              border: Border.all(color: palette.border),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: palette.shadow.withValues(
                    alpha: context.isDark ? 0.28 : 0.045,
                  ),
                  blurRadius: 28,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final double panelWidth = constraints.maxWidth;
                final bool showSize = desktop && panelWidth >= 520;
                final bool showModified = desktop && panelWidth >= 650;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        desktop ? 16 : 12,
                        10,
                        desktop ? 16 : 12,
                        0,
                      ),
                      child: desktop
                          ? Row(
                              children: <Widget>[
                                Expanded(child: locationBar),
                                const SizedBox(width: AppSpacing.md),
                                SizedBox(width: 280, child: searchField),
                              ],
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                searchField,
                                const SizedBox(height: 4),
                                locationBar,
                              ],
                            ),
                    ),
                    if (desktop)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                        child: _buildToolbar(context, state),
                      ),
                    if (desktop && state.isReady && state.entries.isNotEmpty)
                      _ListHeader(
                        showSize: showSize,
                        showModified: showModified,
                      ),
                    Expanded(
                      child: _buildListBody(
                        context,
                        state,
                        desktop: desktop,
                        showSize: showSize,
                        showModified: showModified,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
        if (!desktop && hasSelection)
          Positioned(
            left: 0,
            right: 0,
            bottom: 10,
            child: _MobileSelectionBar(
              selectedCount: state.selectedIds.length,
              onDownload: () => _downloadSelected(context),
              onShare: () => _shareSelected(context),
              onDelete: () => _deleteSelected(context),
              showFileOperations: canOperate,
              operationBusy: _fileOperationBusy,
              onCopy: () => _beginFileOperation(
                context,
                ref.read(filesControllerProvider).selectedEntries,
                CloudFileOperationKind.copy,
              ),
              onMove: () => _beginFileOperation(
                context,
                ref.read(filesControllerProvider).selectedEntries,
                CloudFileOperationKind.move,
              ),
              onClear: () {
                _anchorIndex = null;
                _controller.clearSelection();
              },
            ),
          ),
        if (_dropHovering)
          Positioned.fill(
            child: IgnorePointer(
              child: _DropUploadOverlay(
                remoteDirectory: _dropRemotePath(state),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildToolbar(BuildContext context, FilesState state) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool hasSelection = state.selectedIds.isNotEmpty;
    final bool canRename = state.selectedIds.length == 1;
    final bool canOperate =
        ref.read(filesRepositoryProvider) is CloudFileOperationsRepository;

    final ButtonStyle compactTonal = FilledButton.styleFrom(
      minimumSize: const Size(0, 32),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
    );
    final ButtonStyle compactText = TextButton.styleFrom(
      minimumSize: const Size(0, 32),
      padding: const EdgeInsets.symmetric(horizontal: 9),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
    );

    return Container(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: palette.border.withValues(alpha: 0.65)),
          bottom: BorderSide(color: palette.border.withValues(alpha: 0.65)),
        ),
      ),
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: <Widget>[
          if (hasSelection) ...<Widget>[
            Icon(Icons.check_circle_rounded, size: 15, color: palette.primary),
            const SizedBox(width: 6),
            Text(
              s.filesSelectedCount(state.selectedIds.length),
              key: const ValueKey<String>('files-selected-count'),
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: palette.primary,
              ),
            ),
            const SizedBox(width: 2),
            TextButton(
              key: const ValueKey<String>('files-clear-selection'),
              onPressed: () {
                _cancelPendingTap();
                _anchorIndex = null;
                _controller.clearSelection();
              },
              style: compactText.copyWith(
                foregroundColor: WidgetStatePropertyAll<Color>(
                  palette.textSecondary,
                ),
              ),
              child: Text(s.filesClearSelection),
            ),
          ] else ...<Widget>[
            Icon(
              Icons.touch_app_outlined,
              size: 14,
              color: palette.textTertiary,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                s.filesSelectHint,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: palette.textTertiary),
              ),
            ),
            const Spacer(),
          ],
          FilledButton.tonalIcon(
            key: const ValueKey<String>('files-toolbar-download'),
            onPressed: hasSelection ? () => _downloadSelected(context) : null,
            icon: const Icon(Icons.download_rounded, size: 16),
            label: Text(s.actionDownload),
            style: compactTonal,
          ),
          const SizedBox(width: 2),
          TextButton.icon(
            key: const ValueKey<String>('files-toolbar-share'),
            onPressed: hasSelection ? () => _shareSelected(context) : null,
            icon: const Icon(Icons.share_rounded, size: 16),
            label: Text(s.actionShare),
            style: compactText,
          ),
          if (canOperate) ...<Widget>[
            const SizedBox(width: 2),
            TextButton.icon(
              key: const ValueKey<String>('files-toolbar-copy'),
              onPressed: hasSelection && !_fileOperationBusy
                  ? () => _beginFileOperation(
                      context,
                      ref.read(filesControllerProvider).selectedEntries,
                      CloudFileOperationKind.copy,
                    )
                  : null,
              icon: const Icon(Icons.copy_all_rounded, size: 16),
              label: Text(s.fileOpCopyShort),
              style: compactText,
            ),
            const SizedBox(width: 2),
            TextButton.icon(
              key: const ValueKey<String>('files-toolbar-move'),
              onPressed: hasSelection && !_fileOperationBusy
                  ? () => _beginFileOperation(
                      context,
                      ref.read(filesControllerProvider).selectedEntries,
                      CloudFileOperationKind.move,
                    )
                  : null,
              icon: const Icon(Icons.drive_file_move_outlined, size: 16),
              label: Text(s.fileOpMoveShort),
              style: compactText,
            ),
          ],
          const SizedBox(width: 2),
          TextButton.icon(
            key: const ValueKey<String>('files-toolbar-rename'),
            onPressed: canRename ? () => _renameSelected(context) : null,
            icon: const Icon(Icons.drive_file_rename_outline_rounded, size: 16),
            label: Text(s.actionRename),
            style: compactText,
          ),
          const SizedBox(width: 2),
          TextButton.icon(
            key: const ValueKey<String>('files-toolbar-delete'),
            onPressed: hasSelection ? () => _deleteSelected(context) : null,
            icon: const Icon(Icons.delete_outline_rounded, size: 16),
            label: Text(s.actionDelete),
            style: compactText.copyWith(
              foregroundColor: WidgetStateProperty.resolveWith<Color>(
                (Set<WidgetState> states) =>
                    states.contains(WidgetState.disabled)
                    ? palette.textTertiary.withValues(alpha: 0.45)
                    : palette.danger,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildListBody(
    BuildContext context,
    FilesState state, {
    required bool desktop,
    required bool showSize,
    required bool showModified,
  }) {
    final AppStrings s = AppStrings.of(context);

    if (state.isLoading) {
      return _FileListSkeleton(
        desktop: desktop,
        showSize: showSize,
        showModified: showModified,
      );
    }
    if (state.hasError) {
      return AppErrorState(
        title: s.filesErrorTitle,
        message: state.errorCode == 'DEMO_UNAVAILABLE'
            ? s.demoCoreError
            : (state.errorMessage ?? s.genericError),
        retryLabel: s.actionRetry,
        onRetry: _controller.refresh,
      );
    }
    if (state.entries.isEmpty) {
      if (state.isSearching) {
        return AppEmptyState(
          icon: Icons.search_off_rounded,
          title: s.filesSearchEmptyTitle,
          message: s.filesSearchEmptyBody,
          actionLabel: s.filesClearSearch,
          actionIcon: Icons.close_rounded,
          onAction: _clearSearch,
        );
      }
      return AppEmptyState(
        icon: Icons.folder_open_rounded,
        title: s.filesEmptyTitle,
        message: s.filesEmptyBody,
        actionLabel: s.actionNewFolder,
        actionIcon: Icons.create_new_folder_outlined,
        onAction: () => _createFolder(context),
      );
    }

    final List<FileEntry> entries = state.entries;
    final Widget? footer = _buildPaginationFooter(context, state);
    final double rowExtent = desktop ? 54 : 66;
    final Widget list = ListView.builder(
      key: const ValueKey<String>('files-list'),
      controller: _scrollController,
      padding: EdgeInsets.only(
        top: 2,
        bottom: !desktop && state.selectedIds.isNotEmpty ? 96 : 10,
      ),
      itemCount: entries.length + (footer == null ? 0 : 1),
      itemBuilder: (BuildContext context, int index) {
        if (index >= entries.length) return footer!;
        final FileEntry entry = entries[index];
        return SizedBox(
          height: rowExtent,
          child: FileRow(
            key: ValueKey<String>('file-row-${entry.id}'),
            entry: entry,
            selected: state.selectedIds.contains(entry.id),
            desktop: desktop,
            selectionActive: state.selectedIds.isNotEmpty,
            searching: state.isSearching,
            showSize: showSize,
            showModified: showModified,
            onTap: () => desktop
                ? _handleDesktopTap(entry, state)
                : _handleMobileTap(entry, state),
            onLongPress: () => _handleLongPress(entry),
            onToggleCheck: () => _handleToggleCheck(entry),
            onQuickDownload: () =>
                _downloadEntries(context, <FileEntry>[entry]),
            onMore: (Offset position) =>
                _showContextMenu(context, entry, position),
            onSecondaryTapDown: desktop
                ? (Offset position) =>
                      _showContextMenu(context, entry, position)
                : null,
          ),
        );
      },
    );
    if (!desktop) return list;
    return Scrollbar(controller: _scrollController, child: list);
  }

  /// Bottom pagination footer for both folders and search results. The
  /// default small folder/search (no more pages, first page) intentionally
  /// renders nothing so existing screens stay unchanged; paginated views show
  /// an action row while more pages exist and a light completion summary once
  /// everything is loaded (folders show shown/total, search shows loaded count
  /// because Core has no search total).
  Widget? _buildPaginationFooter(BuildContext context, FilesState state) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool hasError = state.hasLoadMoreError;
    final bool loading = state.loadingMore;
    final bool hasMore = state.hasMore;
    final bool searching = state.isSearching;
    if (!hasError && !loading && !hasMore) {
      if (searching) {
        if (state.page > 1 && state.entries.isNotEmpty) {
          return Padding(
            key: const ValueKey<String>('files-pagination-footer'),
            padding: const EdgeInsets.fromLTRB(8, 12, 8, 16),
            child: Center(
              child: Text(
                s.filesAllLoadedWithTotal(state.entries.length),
                key: const ValueKey<String>('files-pagination-summary'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11.5,
                  color: palette.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          );
        }
        return null;
      }
      final bool relevant =
          state.total > kFilesPageSize ||
          state.page > 1 ||
          state.total > state.entries.length;
      if (!relevant || state.entries.isEmpty) return null;
      return Padding(
        key: const ValueKey<String>('files-pagination-footer'),
        padding: const EdgeInsets.fromLTRB(8, 12, 8, 16),
        child: Center(
          child: Text(
            s.filesLoadedCount(state.entries.length, state.total),
            key: const ValueKey<String>('files-pagination-summary'),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11.5,
              color: palette.textSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
    }

    final String summary = searching
        ? s.filesSearchLoadedCount(state.entries.length)
        : s.filesLoadedCount(
            state.entries.length,
            state.total > 0 ? state.total : state.entries.length,
          );
    final Widget spinner = SizedBox(
      width: 14,
      height: 14,
      child: CircularProgressIndicator(strokeWidth: 2, color: palette.primary),
    );
    final Widget footerBody;
    if (hasError) {
      final String message = state.loadMoreErrorMessage ?? s.genericError;
      footerBody = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(
                Icons.error_outline_rounded,
                size: 16,
                color: palette.danger,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  '${s.filesLoadMoreFailed}：$message',
                  key: const ValueKey<String>('files-load-more-error'),
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color: palette.danger,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              key: const ValueKey<String>('files-load-more-retry'),
              onPressed: loading
                  ? null
                  : () {
                      unawaited(_controller.loadMore());
                    },
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: Text(s.filesLoadMoreRetry),
            ),
          ),
        ],
      );
    } else {
      footerBody = Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 6,
        children: <Widget>[
          Text(
            summary,
            key: const ValueKey<String>('files-pagination-summary'),
            style: TextStyle(
              fontSize: 11.5,
              color: palette.textSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
          OutlinedButton.icon(
            key: const ValueKey<String>('files-load-more-button'),
            onPressed: loading
                ? null
                : () {
                    unawaited(_controller.loadMore());
                  },
            icon: loading
                ? spinner
                : const Icon(Icons.expand_more_rounded, size: 18),
            label: Text(loading ? s.filesLoadingMore : s.filesLoadMore),
          ),
        ],
      );
    }
    return Padding(
      key: const ValueKey<String>('files-pagination-footer'),
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 16),
      child: footerBody,
    );
  }
}

// -----------------------------------------------------------------------------
// Small presentational widgets used by the Files page
// -----------------------------------------------------------------------------

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.searchController,
    required this.focusNode,
    required this.onChanged,
    required this.onSubmitted,
    required this.onCleared,
  });

  final TextEditingController searchController;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onCleared;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: searchController,
      builder: (BuildContext context, TextEditingValue value, Widget? child) {
        return TextField(
          key: const ValueKey<String>('files-search-field'),
          controller: searchController,
          focusNode: focusNode,
          onChanged: onChanged,
          onSubmitted: onSubmitted,
          textInputAction: TextInputAction.search,
          style: TextStyle(fontSize: 13, color: palette.textPrimary),
          decoration: InputDecoration(
            hintText: s.filesSearchHint,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 4,
              vertical: 10,
            ),
            prefixIcon: Padding(
              padding: const EdgeInsets.only(left: 10, right: 6),
              child: Icon(
                Icons.search_rounded,
                size: 18,
                color: palette.textTertiary,
              ),
            ),
            prefixIconConstraints: const BoxConstraints(
              minWidth: 34,
              minHeight: 20,
            ),
            suffixIcon: value.text.isEmpty
                ? null
                : Padding(
                    padding: const EdgeInsets.only(right: 3),
                    child: IconButton(
                      key: const ValueKey<String>('files-search-clear-icon'),
                      tooltip: s.actionClear,
                      onPressed: onCleared,
                      icon: const Icon(Icons.close_rounded, size: 15),
                      style: IconButton.styleFrom(
                        minimumSize: const Size(28, 28),
                        fixedSize: const Size(28, 28),
                        padding: EdgeInsets.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        foregroundColor: palette.textSecondary,
                      ),
                    ),
                  ),
            suffixIconConstraints: const BoxConstraints(
              minWidth: 32,
              minHeight: 20,
            ),
          ),
        );
      },
    );
  }
}

class _LocationBar extends StatelessWidget {
  const _LocationBar({
    required this.state,
    required this.onOpenFolder,
    required this.onClearSearch,
  });

  final FilesState state;
  final ValueChanged<String> onOpenFolder;
  final VoidCallback onClearSearch;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;

    if (state.isSearching) {
      return SizedBox(
        height: 32,
        child: Row(
          children: <Widget>[
            Icon(Icons.search_rounded, size: 15, color: palette.primary),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                s.filesSearchSummary(state.query),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: palette.textPrimary,
                ),
              ),
            ),
            if (state.isReady) ...<Widget>[
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: palette.primarySoft,
                  borderRadius: BorderRadius.circular(AppRadii.pill),
                ),
                child: Text(
                  state.hasMore || state.page > 1
                      ? s.filesSearchLoadedCount(state.entries.length)
                      : s.filesSearchResultCount(state.entries.length),
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.25,
                    fontWeight: FontWeight.w600,
                    color: palette.primary,
                  ),
                ),
              ),
            ],
            const Spacer(),
            TextButton(
              key: const ValueKey<String>('files-clear-search'),
              onPressed: onClearSearch,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 30),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
                textStyle: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              child: Text(s.filesClearSearch),
            ),
          ],
        ),
      );
    }

    final List<FolderCrumb> crumbs = state.breadcrumbs;
    return SizedBox(
      height: 32,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: <Widget>[
            _CrumbButton(
              key: const ValueKey<String>('breadcrumb-root'),
              label: s.filesRootCrumb,
              icon: Icons.home_rounded,
              active: crumbs.isEmpty,
              onTap: () => onOpenFolder(FilesRepository.rootFolderId),
            ),
            for (int i = 0; i < crumbs.length; i++) ...<Widget>[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 1),
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 15,
                  color: palette.textTertiary,
                ),
              ),
              _CrumbButton(
                key: ValueKey<String>('breadcrumb-${crumbs[i].id}'),
                label: crumbs[i].name,
                active: i == crumbs.length - 1,
                onTap: () => onOpenFolder(crumbs[i].id),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CrumbButton extends StatelessWidget {
  const _CrumbButton({
    super.key,
    required this.label,
    this.icon,
    required this.active,
    required this.onTap,
  });

  final String label;
  final IconData? icon;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        hoverColor: palette.primary.withValues(alpha: 0.055),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (icon != null) ...<Widget>[
                Icon(
                  icon,
                  size: 15,
                  color: active ? palette.primary : palette.textSecondary,
                ),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.2,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  color: active ? palette.textPrimary : palette.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ListHeader extends StatelessWidget {
  const _ListHeader({required this.showSize, required this.showModified});

  final bool showSize;
  final bool showModified;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final TextStyle style = TextStyle(
      fontSize: 11,
      height: 1.2,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.2,
      color: palette.textTertiary,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 4),
      child: SizedBox(
        height: 28,
        child: Row(
          children: <Widget>[
            const SizedBox(width: 44),
            Expanded(child: Text(s.filesColName, style: style)),
            if (showSize)
              SizedBox(
                width: 88,
                child: Text(
                  s.filesColSize,
                  textAlign: TextAlign.right,
                  style: style,
                ),
              ),
            if (showModified)
              SizedBox(
                width: 132,
                child: Padding(
                  padding: const EdgeInsets.only(left: 16),
                  child: Text(s.filesColModified, style: style),
                ),
              ),
            const SizedBox(width: 84),
          ],
        ),
      ),
    );
  }
}

class _FileListSkeleton extends StatelessWidget {
  const _FileListSkeleton({
    required this.desktop,
    required this.showSize,
    required this.showModified,
  });

  final bool desktop;
  final bool showSize;
  final bool showModified;

  static const List<double> _nameWidths = <double>[
    0.46,
    0.62,
    0.36,
    0.54,
    0.42,
    0.58,
    0.33,
    0.50,
    0.40,
  ];

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return ListView.builder(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.only(top: 4),
      itemExtent: desktop ? 54 : 66,
      itemCount: 9,
      itemBuilder: (BuildContext context, int index) {
        final double factor = _nameWidths[index % _nameWidths.length];
        if (!desktop) {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: <Widget>[
                const SkeletonBox(
                  width: 36,
                  height: 36,
                  radius: 10,
                  strong: true,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      FractionallySizedBox(
                        widthFactor: factor,
                        alignment: Alignment.centerLeft,
                        child: const SkeletonBox(
                          height: 12,
                          radius: 5,
                          strong: true,
                        ),
                      ),
                      const SizedBox(height: 8),
                      FractionallySizedBox(
                        widthFactor: 0.34,
                        alignment: Alignment.centerLeft,
                        child: SkeletonBox(
                          height: 9,
                          radius: 4,
                          color: palette.skeleton,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: <Widget>[
              const SkeletonBox(
                width: 34,
                height: 34,
                radius: 10,
                strong: true,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: FractionallySizedBox(
                  widthFactor: factor,
                  alignment: Alignment.centerLeft,
                  child: const SkeletonBox(height: 11, radius: 5, strong: true),
                ),
              ),
              if (showSize)
                SizedBox(
                  width: 88,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: SkeletonBox(
                      width: index.isEven ? 44 : 36,
                      height: 9,
                      radius: 4,
                      color: palette.skeleton,
                    ),
                  ),
                ),
              if (showModified)
                SizedBox(
                  width: 132,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 16),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: SkeletonBox(
                        width: 96,
                        height: 9,
                        radius: 4,
                        color: palette.skeleton,
                      ),
                    ),
                  ),
                ),
              const SizedBox(width: 84),
            ],
          ),
        );
      },
    );
  }
}

/// Highlight shown over the file panel while a desktop drag hovers the page.
class _DropUploadOverlay extends StatelessWidget {
  const _DropUploadOverlay({required this.remoteDirectory});

  final String remoteDirectory;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    return Container(
      key: const ValueKey<String>('files-drop-overlay'),
      decoration: BoxDecoration(
        color: palette.primary.withValues(alpha: context.isDark ? 0.28 : 0.10),
        borderRadius: BorderRadius.circular(AppRadii.xl),
        border: Border.all(color: palette.primary, width: 2),
      ),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 420),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.xxl,
          vertical: AppSpacing.xl,
        ),
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(AppRadii.lg),
          border: Border.all(color: palette.primary.withValues(alpha: 0.3)),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: palette.shadow.withValues(
                alpha: context.isDark ? 0.3 : 0.08,
              ),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.cloud_upload_rounded, size: 36, color: palette.primary),
            const SizedBox(height: 10),
            Text(
              s.filesDropHint(remoteDirectory),
              key: const ValueKey<String>('files-drop-hint'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                height: 1.35,
                fontWeight: FontWeight.w700,
                color: palette.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              s.filesDropSubhint,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.45,
                color: palette.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _UploadOptions {
  const _UploadOptions({
    this.encrypt = false,
    this.conflictStrategy,
    this.skipRapidUpload,
  });

  final bool encrypt;
  final UploadConflictStrategy? conflictStrategy;
  final bool? skipRapidUpload;
}

class _UploadSelection {
  const _UploadSelection({required this.source, required this.options});

  final _UploadSource source;
  final _UploadOptions options;
}

/// Bottom sheet with source tiles and per-upload options. The chosen options
/// are returned with the picked source and remembered by FilesPage for the next
/// sheet opening (page/session state; reset on logout/unmount).
class _UploadSourceSheet extends StatefulWidget {
  const _UploadSourceSheet({
    required this.remoteDirectory,
    required this.initialOptions,
  });

  final String remoteDirectory;
  final _UploadOptions initialOptions;

  @override
  State<_UploadSourceSheet> createState() => _UploadSourceSheetState();
}

class _UploadSourceSheetState extends State<_UploadSourceSheet> {
  late bool _encrypt;
  late UploadConflictStrategy? _conflict;
  late bool? _skipRapid;

  @override
  void initState() {
    super.initState();
    _encrypt = widget.initialOptions.encrypt;
    _conflict = widget.initialOptions.conflictStrategy;
    _skipRapid = widget.initialOptions.skipRapidUpload;
  }

  _UploadSelection _selection(_UploadSource source) {
    return _UploadSelection(
      source: source,
      options: _UploadOptions(
        encrypt: _encrypt,
        conflictStrategy: _conflict,
        skipRapidUpload: _skipRapid,
      ),
    );
  }

  String _conflictLabel(AppStrings s, UploadConflictStrategy? value) {
    return switch (value) {
      null => s.uploadFollowGlobal,
      UploadConflictStrategy.smartDedupe => s.uploadConflictSmartDedupe,
      UploadConflictStrategy.autoRename => s.uploadConflictAutoRename,
      UploadConflictStrategy.overwrite => s.uploadConflictOverwrite,
    };
  }

  String _skipLabel(AppStrings s, bool? value) {
    return switch (value) {
      null => s.uploadFollowGlobal,
      true => s.uploadSkipRapidOn,
      false => s.uploadSkipRapidOff,
    };
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 2, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: palette.primarySoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.cloud_upload_outlined,
                    size: 21,
                    color: palette.primary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        s.filesUploadSheetTitle,
                        style: TextStyle(
                          fontSize: 16,
                          height: 1.25,
                          fontWeight: FontWeight.w700,
                          color: palette.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        s.filesUploadTargetLabel(widget.remoteDirectory),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.8,
                          height: 1.35,
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              key: const ValueKey<String>('upload-options-section'),
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              decoration: BoxDecoration(
                color: palette.surfaceSubtle,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: palette.border.withValues(alpha: 0.8),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Icon(
                        Icons.tune_rounded,
                        size: 15,
                        color: palette.primary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        s.uploadOptionsTitle,
                        style: TextStyle(
                          fontSize: 12.2,
                          fontWeight: FontWeight.w700,
                          color: palette.textPrimary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              s.uploadEncryptLabel,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: palette.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              s.uploadEncryptHint,
                              style: TextStyle(
                                fontSize: 10.5,
                                height: 1.3,
                                color: palette.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        key: const ValueKey<String>(
                          'upload-option-encrypt-switch',
                        ),
                        value: _encrypt,
                        onChanged: (bool value) =>
                            setState(() => _encrypt = value),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    s.uploadConflictLabel,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: palette.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: <Widget>[
                      ChoiceChip(
                        key: const ValueKey<String>(
                          'upload-option-conflict-global',
                        ),
                        label: Text(_conflictLabel(s, null)),
                        selected: _conflict == null,
                        showCheckmark: false,
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        labelStyle: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                        onSelected: (_) => setState(() => _conflict = null),
                      ),
                      for (final UploadConflictStrategy value
                          in UploadConflictStrategy.values)
                        ChoiceChip(
                          key: ValueKey<String>(
                            'upload-option-conflict-${value.wireValue}',
                          ),
                          label: Text(_conflictLabel(s, value)),
                          selected: _conflict == value,
                          showCheckmark: false,
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          labelStyle: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                          onSelected: (_) => setState(() => _conflict = value),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    s.uploadSkipRapidLabel,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: palette.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: <Widget>[
                      for (final bool? value in <bool?>[null, true, false])
                        ChoiceChip(
                          key: ValueKey<String>(
                            'upload-option-skip-rapid-${value == null ? 'global' : '$value'}',
                          ),
                          label: Text(_skipLabel(s, value)),
                          selected: _skipRapid == value,
                          showCheckmark: false,
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          labelStyle: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                          onSelected: (_) => setState(() => _skipRapid = value),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            _UploadSourceTile(
              key: const ValueKey<String>('upload-source-files'),
              icon: Icons.upload_file_rounded,
              accent: palette.primary,
              soft: palette.primarySoft,
              title: s.filesUploadChooseFiles,
              subtitle: s.filesUploadChooseFilesHint,
              onTap: () =>
                  Navigator.of(context).pop(_selection(_UploadSource.files)),
            ),
            const SizedBox(height: 10),
            _UploadSourceTile(
              key: const ValueKey<String>('upload-source-folder'),
              icon: Icons.drive_folder_upload_outlined,
              accent: palette.teal,
              soft: palette.tealSoft,
              title: s.filesUploadChooseFolder,
              subtitle: s.filesUploadChooseFolderHint,
              onTap: () =>
                  Navigator.of(context).pop(_selection(_UploadSource.folder)),
            ),
          ],
        ),
      ),
    );
  }
}

class _UploadSourceTile extends StatelessWidget {
  const _UploadSourceTile({
    super.key,
    required this.icon,
    required this.accent,
    required this.soft,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color accent;
  final Color soft;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Material(
      color: palette.surfaceSubtle,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: palette.border.withValues(alpha: 0.9)),
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: soft,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, size: 20, color: accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.45,
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: palette.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileSelectionBar extends StatelessWidget {
  const _MobileSelectionBar({
    required this.selectedCount,
    required this.onDownload,
    required this.onShare,
    required this.onDelete,
    required this.onClear,
    this.showFileOperations = false,
    this.operationBusy = false,
    this.onCopy,
    this.onMove,
  });

  final int selectedCount;
  final VoidCallback onDownload;
  final VoidCallback onShare;
  final VoidCallback onDelete;
  final VoidCallback onClear;
  final bool showFileOperations;
  final bool operationBusy;
  final VoidCallback? onCopy;
  final VoidCallback? onMove;

  Widget _actionButton(
    BuildContext context,
    AppPalette palette, {
    required Key buttonKey,
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
    Color? foreground,
    bool tonal = false,
  }) {
    final Color color = foreground ?? palette.primary;
    final Widget content = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(icon, size: 16, color: onPressed == null
            ? palette.textTertiary.withValues(alpha: 0.45)
            : color),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: onPressed == null
                ? palette.textTertiary.withValues(alpha: 0.45)
                : color,
          ),
        ),
      ],
    );
    final RoundedRectangleBorder shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
    );
    if (tonal) {
      return FilledButton(
        key: buttonKey,
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 36),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          visualDensity: VisualDensity.compact,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          backgroundColor: palette.primarySoft,
          foregroundColor: palette.primary,
          disabledBackgroundColor: palette.surfaceSubtle,
          disabledForegroundColor: palette.textTertiary.withValues(alpha: 0.45),
          shape: shape,
        ),
        child: content,
      );
    }
    return OutlinedButton(
      key: buttonKey,
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        foregroundColor: color,
        disabledForegroundColor: palette.textTertiary.withValues(alpha: 0.45),
        side: BorderSide(color: palette.border),
        shape: shape,
      ),
      child: content,
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final ThemeData theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540),
        child: Container(
          key: const ValueKey<String>('files-mobile-action-bar'),
          padding: const EdgeInsets.fromLTRB(10, 5, 10, 8),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(AppRadii.xl),
            border: Border.all(color: palette.border),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: palette.shadow.withValues(
                  alpha: context.isDark ? 0.45 : 0.16,
                ),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      s.filesSelectedCount(selectedCount),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey<String>('files-mobile-clear'),
                    tooltip: s.filesClearSelection,
                    onPressed: onClear,
                    icon: const Icon(Icons.close_rounded, size: 18),
                    style: IconButton.styleFrom(
                      minimumSize: const Size(32, 32),
                      fixedSize: const Size(32, 32),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  _actionButton(
                    context,
                    palette,
                    buttonKey: const ValueKey<String>(
                      'files-mobile-download',
                    ),
                    icon: Icons.download_rounded,
                    label: s.actionDownload,
                    onPressed: onDownload,
                    tonal: true,
                  ),
                  _actionButton(
                    context,
                    palette,
                    buttonKey: const ValueKey<String>('files-mobile-share'),
                    icon: Icons.share_rounded,
                    label: s.actionShare,
                    onPressed: onShare,
                  ),
                  if (showFileOperations)
                    _actionButton(
                      context,
                      palette,
                      buttonKey: const ValueKey<String>('files-mobile-copy'),
                      icon: Icons.copy_all_rounded,
                      label: s.fileOpCopyShort,
                      onPressed: operationBusy ? null : onCopy,
                    ),
                  if (showFileOperations)
                    _actionButton(
                      context,
                      palette,
                      buttonKey: const ValueKey<String>('files-mobile-move'),
                      icon: Icons.drive_file_move_outlined,
                      label: s.fileOpMoveShort,
                      onPressed: operationBusy ? null : onMove,
                    ),
                  _actionButton(
                    context,
                    palette,
                    buttonKey: const ValueKey<String>('files-mobile-delete'),
                    icon: Icons.delete_outline_rounded,
                    label: s.actionDelete,
                    foreground: palette.danger,
                    onPressed: onDelete,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.hint,
    required this.initialValue,
    required this.confirmLabel,
    required this.emptyError,
  });

  final String title;
  final String hint;
  final String initialValue;
  final String confirmLabel;
  final String emptyError;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialValue)
        ..selection = TextSelection(
          baseOffset: 0,
          extentOffset: widget.initialValue.length,
        );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final String value = _controller.text.trim();
    if (value.isEmpty) {
      setState(() => _error = widget.emptyError);
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 340,
        child: TextField(
          key: const ValueKey<String>('name-dialog-field'),
          controller: _controller,
          autofocus: true,
          onSubmitted: (_) => _submit(),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          decoration: InputDecoration(hintText: widget.hint, errorText: _error),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(s.actionCancel),
        ),
        FilledButton(
          key: const ValueKey<String>('name-dialog-confirm'),
          onPressed: _submit,
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
