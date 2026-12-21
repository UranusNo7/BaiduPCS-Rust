import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models.dart';
import '../../data/remote_paths.dart';
import '../../data/repositories.dart';

/// Chosen cloud target folder returned by [showTransferTargetPicker].
@immutable
class TransferTargetSelection {
  const TransferTargetSelection({required this.path, required this.fsId});

  /// Normalised remote folder path (`/` for root, `/工作文档/子目录` below).
  final String path;

  /// Numeric Core `fs_id` (0 for the virtual root, otherwise a positive id).
  final int fsId;

  @override
  String toString() => 'TransferTargetSelection($path, fsId=$fsId)';
}

/// Optional copy/move destination rule. Receives the normalised current target
/// folder path; returns a localized invalid reason (confirm is disabled), or
/// null when acceptable.
typedef TransferDestinationValidator = String? Function(String targetPath);

/// Opens a modal picker that lists folders of the user's own netdisk via
/// [FilesRepository]. Returns `null` when cancelled; never changes the Files
/// page navigation and never calls transfer APIs.
Future<TransferTargetSelection?> showTransferTargetPicker(
  BuildContext context, {
  required FilesRepository repository,
  required String initialPath,
  required int initialFsId,
  String? initialFolderId,
  List<FolderCrumb>? initialBreadcrumbs,
  bool startAtInitial = false,
  String? title,
  IconData? icon,
  String? confirmLabel,
  TransferDestinationValidator? destinationValidator,
}) {
  return showDialog<TransferTargetSelection>(
    context: context,
    barrierDismissible: false,
    builder: (BuildContext dialogContext) => TransferTargetPickerDialog(
      repository: repository,
      initialPath: initialPath,
      initialFsId: initialFsId,
      initialFolderId: initialFolderId,
      initialBreadcrumbs: initialBreadcrumbs,
      startAtInitial: startAtInitial,
      title: title,
      icon: icon,
      confirmLabel: confirmLabel,
      destinationValidator: destinationValidator,
    ),
  );
}

class _PickerCrumb {
  const _PickerCrumb({
    required this.label,
    required this.folderId,
    required this.fsId,
  });

  final String label;
  final String folderId;

  /// Resolved numeric fs_id; 0 for root or unknown legacy data.
  final int fsId;

  _PickerCrumb copyWith({int? fsId}) => _PickerCrumb(
    label: label,
    folderId: folderId,
    fsId: fsId ?? this.fsId,
  );
}

class TransferTargetPickerDialog extends StatefulWidget {
  const TransferTargetPickerDialog({
    super.key,
    required this.repository,
    required this.initialPath,
    required this.initialFsId,
    this.initialFolderId,
    this.initialBreadcrumbs,
    this.startAtInitial = false,
    this.title,
    this.icon,
    this.confirmLabel,
    this.destinationValidator,
  });

  final FilesRepository repository;
  final String initialPath;
  final int initialFsId;
  final String? initialFolderId;
  final List<FolderCrumb>? initialBreadcrumbs;
  final bool startAtInitial;
  final String? title;
  final IconData? icon;
  final String? confirmLabel;
  final TransferDestinationValidator? destinationValidator;

  @override
  State<TransferTargetPickerDialog> createState() =>
      _TransferTargetPickerDialogState();
}

class _TransferTargetPickerDialogState
    extends State<TransferTargetPickerDialog> {
  static const int _pageSize = 50;

  late List<_PickerCrumb> _crumbs;
  DirectoryListing? _listing;
  bool _loading = true;
  String? _error;
  List<_PickerCrumb>? _failedCrumbs;
  bool _loadingMore = false;
  String? _loadMoreError;
  int _requestSeq = 0;

  bool get _startAtInitial =>
      widget.startAtInitial ||
      widget.destinationValidator != null ||
      widget.initialFolderId != null ||
      widget.initialBreadcrumbs != null;

  @override
  void initState() {
    super.initState();
    _crumbs = _initialCrumbs();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_loadTarget(List<_PickerCrumb>.of(_crumbs)));
    });
  }

  List<_PickerCrumb> _initialCrumbs() {
    final _PickerCrumb root = _PickerCrumb(
      label: '',
      folderId: FilesRepository.rootFolderId,
      fsId: 0,
    );
    if (!_startAtInitial) return <_PickerCrumb>[root];
    final List<_PickerCrumb> crumbs = <_PickerCrumb>[root];
    final List<FolderCrumb>? breadcrumbs = widget.initialBreadcrumbs;
    if (breadcrumbs != null && breadcrumbs.isNotEmpty) {
      for (int i = 0; i < breadcrumbs.length; i++) {
        final FolderCrumb crumb = breadcrumbs[i];
        final bool isLast = i == breadcrumbs.length - 1;
        crumbs.add(
          _PickerCrumb(
            label: crumb.name,
            folderId: isLast
                ? (widget.initialFolderId ?? crumb.id)
                : crumb.id,
            fsId: isLast ? widget.initialFsId : 0,
          ),
        );
      }
      return crumbs;
    }
    final String normalized = normalizeRemotePath(widget.initialPath);
    if (normalized == '/') return crumbs;
    final List<String> segments = normalized.substring(1).split('/');
    for (int i = 0; i < segments.length; i++) {
      final bool isLast = i == segments.length - 1;
      final String accumulated = '/${segments.sublist(0, i + 1).join('/')}';
      crumbs.add(
        _PickerCrumb(
          label: segments[i],
          folderId: isLast
              ? (widget.initialFolderId ??
                    (widget.initialFsId > 0
                        ? widget.initialFsId.toString()
                        : normalized))
              : accumulated,
          fsId: isLast ? widget.initialFsId : 0,
        ),
      );
    }
    return crumbs;
  }

  @override
  void dispose() {
    _requestSeq++;
    super.dispose();
  }

  bool _isRoot(_PickerCrumb crumb) =>
      crumb.folderId == FilesRepository.rootFolderId;

  String _message(Object error, AppStrings s) {
    if (error is CoreException) {
      final String message = error.message.trim();
      if (message.isNotEmpty) return message;
    }
    return s.genericError;
  }

  Future<DirectoryListing> _listPage(String folderId, int page) {
    final FilesRepository repository = widget.repository;
    if (repository is PagedFilesRepository) {
      return (repository as PagedFilesRepository).listDirectoryPage(
        folderId,
        page: page,
        pageSize: _pageSize,
      );
    }
    return repository.listDirectory(folderId);
  }

  Future<void> _loadTarget(List<_PickerCrumb> target) async {
    if (!mounted || target.isEmpty) return;
    final int seq = ++_requestSeq;
    setState(() {
      _loading = true;
      _error = null;
      _failedCrumbs = null;
      _loadingMore = false;
      _loadMoreError = null;
    });
    try {
      final DirectoryListing listing = await _listPage(
        target.last.folderId,
        1,
      );
      if (!mounted || seq != _requestSeq) return;
      final bool isRoot = _isRoot(target.last);
      final int resolvedFsId = isRoot
          ? 0
          : (listing.fsId != 0 ? listing.fsId : target.last.fsId);
      final List<_PickerCrumb> resolved = <_PickerCrumb>[
        ...target.take(target.length - 1),
        target.last.copyWith(fsId: resolvedFsId),
      ];
      setState(() {
        _loading = false;
        _error = null;
        _failedCrumbs = null;
        _crumbs = resolved;
        _listing = listing;
        _loadingMore = false;
        _loadMoreError = null;
      });
    } catch (error) {
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _loading = false;
        _failedCrumbs = target;
        _error = _message(error, AppStrings.of(context));
      });
    }
  }

  Future<void> _loadMore() async {
    final DirectoryListing? listing = _listing;
    final FilesRepository repository = widget.repository;
    if (_loading ||
        _loadingMore ||
        listing == null ||
        !listing.hasMore ||
        repository is! PagedFilesRepository) {
      return;
    }
    final int seq = _requestSeq;
    setState(() {
      _loadingMore = true;
      _loadMoreError = null;
    });
    try {
      final DirectoryListing next =
          await (repository as PagedFilesRepository).listDirectoryPage(
        _crumbs.last.folderId,
        page: listing.nextPage,
        pageSize: _pageSize,
      );
      if (!mounted || seq != _requestSeq) return;
      final List<FileEntry> combined = <FileEntry>[...listing.entries];
      final Set<String> seen = <String>{
        for (final FileEntry entry in combined) entry.id,
      };
      for (final FileEntry entry in next.entries) {
        if (seen.add(entry.id)) combined.add(entry);
      }
      final int total = next.total < combined.length
          ? combined.length
          : next.total;
      setState(() {
        _loadingMore = false;
        _loadMoreError = null;
        _listing = DirectoryListing(
          folderId: listing.folderId,
          fsId: listing.fsId,
          breadcrumbs: listing.breadcrumbs,
          entries: combined,
          page: next.page < 1 ? listing.nextPage : next.page,
          total: total,
          hasMore: next.hasMore,
        );
      });
    } catch (error) {
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _loadingMore = false;
        _loadMoreError = _message(error, AppStrings.of(context));
      });
    }
  }

  String get _currentPath {
    if (_crumbs.length <= 1) return '/';
    return '/${_crumbs.skip(1).map((_PickerCrumb c) => c.label).join('/')}';
  }

  int get _currentFsId => _crumbs.last.fsId;

  bool get _isRootCurrent => _isRoot(_crumbs.last);

  bool get _hasValidTargetFsId => _isRootCurrent || _currentFsId > 0;

  Widget _errorBox(AppStrings s, AppPalette palette, {bool loadMore = false}) {
    final String message = loadMore ? (_loadMoreError ?? '') : (_error ?? '');
    return Container(
      key: ValueKey<String>(
        loadMore ? 'transfer-target-load-more-error' : 'transfer-target-error',
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: palette.dangerSoft,
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.error_outline_rounded, size: 16, color: palette.danger),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              message,
              key: ValueKey<String>(
                loadMore
                    ? 'transfer-target-load-more-error-text'
                    : 'transfer-target-error-text',
              ),
              style: TextStyle(
                fontSize: 11.8,
                height: 1.4,
                color: palette.textPrimary,
              ),
            ),
          ),
          TextButton(
            key: ValueKey<String>(
              loadMore ? 'transfer-target-load-more-retry' : 'transfer-target-retry',
            ),
            onPressed: loadMore
                ? (_loadingMore ? null : () => unawaited(_loadMore()))
                : (_loading
                      ? null
                      : () {
                          final List<_PickerCrumb>? failed = _failedCrumbs;
                          unawaited(
                            _loadTarget(
                              failed != null
                                  ? List<_PickerCrumb>.of(failed)
                                  : List<_PickerCrumb>.of(_crumbs),
                            ),
                          );
                        }),
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 6),
            ),
            child: Text(s.actionRetry),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool narrow = MediaQuery.sizeOf(context).width < 520;
    final List<FileEntry> folders =
        _listing?.entries
            .where((FileEntry entry) => entry.isFolder)
            .toList(growable: false) ??
        const <FileEntry>[];
    final bool paged = widget.repository is PagedFilesRepository;
    final bool showEmpty =
        !_loading &&
        _error == null &&
        _listing != null &&
        folders.isEmpty;
    final String? invalidReason = widget.destinationValidator?.call(
      _currentPath,
    );
    final bool canConfirm =
        !_loading &&
        !_loadingMore &&
        _error == null &&
        _listing != null &&
        _hasValidTargetFsId &&
        invalidReason == null;

    return AlertDialog(
      key: const ValueKey<String>('transfer-target-picker-dialog'),
      scrollable: false,
      insetPadding: EdgeInsets.symmetric(
        horizontal: narrow ? 12 : 40,
        vertical: 24,
      ),
      constraints: const BoxConstraints(maxWidth: 540),
      icon: Icon(
        widget.icon ?? Icons.drive_file_move_outlined,
        color: palette.primary,
      ),
      title: Text(widget.title ?? s.transferTargetPickerTitle),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Tooltip(
              message: widget.initialPath,
              child: Text(
                s.transferTargetPickerInitial(
                  widget.initialPath,
                  widget.initialFsId,
                ),
                key: const ValueKey<String>('transfer-target-picker-initial'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.4,
                  height: 1.35,
                  color: palette.textSecondary,
                ),
              ),
            ),
            if (invalidReason != null) ...<Widget>[
              const SizedBox(height: 6),
              Container(
                key: const ValueKey<String>('file-op-target-invalid'),
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                decoration: BoxDecoration(
                  color: palette.dangerSoft,
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Icon(
                      Icons.block_rounded,
                      size: 15,
                      color: palette.danger,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        invalidReason,
                        style: TextStyle(
                          fontSize: 11.8,
                          height: 1.4,
                          fontWeight: FontWeight.w600,
                          color: palette.danger,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 6),
            Container(
              key: const ValueKey<String>('transfer-target-picker-selection'),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
              decoration: BoxDecoration(
                color: palette.primarySoft.withValues(alpha: 0.62),
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(
                  color: palette.primary.withValues(alpha: 0.4),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    s.transferTargetPickerCurrent(_currentPath),
                    key: const ValueKey<String>('transfer-target-picker-path'),
                    style: TextStyle(
                      fontSize: 12.4,
                      height: 1.35,
                      fontWeight: FontWeight.w700,
                      color: palette.primary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _hasValidTargetFsId
                        ? s.transferTargetPickerFsId(_currentFsId)
                        : s.transferTargetPickerFsIdMissing,
                    key: const ValueKey<String>('transfer-target-picker-fsid'),
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.35,
                      color: _hasValidTargetFsId
                          ? palette.textSecondary
                          : palette.warning,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: <Widget>[
                Expanded(
                  child: SingleChildScrollView(
                    key: const ValueKey<String>(
                      'transfer-target-breadcrumbs-scroll',
                    ),
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: <Widget>[
                        for (int i = 0; i < _crumbs.length; i++) ...<Widget>[
                          if (i > 0)
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 15,
                              color: palette.textTertiary,
                            ),
                          TextButton(
                            key: ValueKey<String>('transfer-target-crumb-$i'),
                            onPressed: _loading
                                ? null
                                : () => unawaited(
                                    _loadTarget(
                                      List<_PickerCrumb>.of(
                                        _crumbs.sublist(0, i + 1),
                                      ),
                                    ),
                                  ),
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(horizontal: 6),
                              minimumSize: const Size(0, 32),
                            ),
                            child: Text(
                              i == 0
                                  ? s.transferTargetPickerRoot
                                  : _crumbs[i].label,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey<String>('transfer-target-refresh'),
                  tooltip: s.transferDirRefresh,
                  onPressed: _loading
                      ? null
                      : () => unawaited(
                          _loadTarget(List<_PickerCrumb>.of(_crumbs)),
                        ),
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  visualDensity: VisualDensity.compact,
                ),
                IconButton(
                  key: const ValueKey<String>('transfer-target-root'),
                  tooltip: s.transferDirRootAction,
                  onPressed: _loading || _crumbs.length <= 1
                      ? null
                      : () => unawaited(
                          _loadTarget(<_PickerCrumb>[_crumbs.first]),
                        ),
                  icon: const Icon(Icons.home_outlined, size: 18),
                  visualDensity: VisualDensity.compact,
                ),
                TextButton.icon(
                  key: const ValueKey<String>('transfer-target-up'),
                  onPressed: _loading || _crumbs.length <= 1
                      ? null
                      : () => unawaited(
                          _loadTarget(
                            List<_PickerCrumb>.of(
                              _crumbs.sublist(0, _crumbs.length - 1),
                            ),
                          ),
                        ),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  icon: const Icon(Icons.arrow_upward_rounded, size: 15),
                  label: Text(s.transferDirUp),
                ),
              ],
            ),
            const Divider(height: 12),
            if (_loading && _listing == null)
              Padding(
                key: const ValueKey<String>('transfer-target-loading'),
                padding: const EdgeInsets.symmetric(vertical: 22),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      s.transferTargetPickerLoading,
                      style: TextStyle(
                        fontSize: 12,
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              )
            else if (_error != null && _listing == null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: _errorBox(s, palette),
              )
            else ...<Widget>[
              if (_loading) ...<Widget>[
                Padding(
                  key: const ValueKey<String>('transfer-target-loading'),
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: <Widget>[
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        s.transferTargetPickerLoading,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (_error != null) ...<Widget>[
                _errorBox(s, palette),
                const SizedBox(height: 6),
              ],
              if (showEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: Text(
                    s.transferTargetPickerEmpty,
                    key: const ValueKey<String>('transfer-target-empty'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12.2,
                      color: palette.textSecondary,
                    ),
                  ),
                )
              else if (folders.isNotEmpty)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 270),
                  child: ListView.separated(
                    key: const ValueKey<String>('transfer-target-folder-list'),
                    shrinkWrap: true,
                    itemCount: folders.length,
                    separatorBuilder: (BuildContext context, int index) =>
                        Divider(
                          height: 1,
                          color: palette.border.withValues(alpha: 0.55),
                        ),
                    itemBuilder: (BuildContext context, int index) {
                      final FileEntry entry = folders[index];
                      final bool enabled = !_loading && !_loadingMore;
                      return ListTile(
                        key: ValueKey<String>(
                          'transfer-target-folder-${entry.id}',
                        ),
                        dense: true,
                        visualDensity: VisualDensity.compact,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                        leading: Icon(
                          Icons.folder_rounded,
                          size: 20,
                          color: enabled
                              ? palette.warning
                              : palette.textTertiary,
                        ),
                        title: Text(
                          entry.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.6,
                            fontWeight: FontWeight.w600,
                            color: enabled
                                ? palette.textPrimary
                                : palette.textTertiary,
                          ),
                        ),
                        trailing: Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: palette.textTertiary,
                        ),
                        onTap: enabled
                            ? () => unawaited(
                                _loadTarget(<_PickerCrumb>[
                                  ..._crumbs,
                                  _PickerCrumb(
                                    label: entry.name,
                                    folderId: entry.id,
                                    fsId: entry.fsId,
                                  ),
                                ]),
                              )
                            : null,
                      );
                    },
                  ),
                ),
              if (_listing != null && _listing!.hasMore && paged) ...<Widget>[
                const SizedBox(height: 6),
                if (_loadMoreError != null) ...<Widget>[
                  _errorBox(s, palette, loadMore: true),
                  const SizedBox(height: 4),
                ],
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const ValueKey<String>('transfer-target-load-more'),
                    onPressed: _loading || _loadingMore
                        ? null
                        : () => unawaited(_loadMore()),
                    icon: _loadingMore
                        ? const SizedBox(
                            width: 13,
                            height: 13,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.expand_more_rounded, size: 17),
                    label: Text(
                      _loadingMore
                          ? s.transferTargetPickerLoadingMore
                          : s.transferTargetPickerLoadMore,
                    ),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('transfer-target-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(s.transferDialogCancel),
        ),
        FilledButton(
          key: const ValueKey<String>('transfer-target-confirm'),
          onPressed: canConfirm
              ? () => Navigator.of(context).pop(
                  TransferTargetSelection(
                    path: _currentPath,
                    fsId: _currentFsId,
                  ),
                )
              : null,
          child: Text(widget.confirmLabel ?? s.transferTargetPickerConfirm),
        ),
      ],
    );
  }
}
