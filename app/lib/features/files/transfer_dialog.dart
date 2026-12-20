import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/app_formatters.dart';
import '../../data/file_kind_inference.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../data/repositories.dart';
import '../../shared/widgets/app_snackbar.dart';
import '../transfers/transfer_jobs_controller.dart';
import 'transfer_target_picker.dart';

/// Opens the share-link transfer dialog. Returns the created transfer when the
/// user successfully creates one (dialog closes); `null` for cancel/dismiss.
///
/// [savePath] and [saveFsId] describe the current Files page directory and are
/// passed unchanged to `createTransfer`. On success the caller is responsible
/// for the SnackBar, invalidating [transferJobsProvider] and navigating to
/// `/transfers/transfer`.
Future<CreatedTransfer?> showTransferDialog(
  BuildContext context, {
  required String savePath,
  required int saveFsId,
  FilesRepository? filesRepository,
}) {
  return showDialog<CreatedTransfer>(
    context: context,
    barrierDismissible: false,
    builder: (BuildContext dialogContext) =>
        TransferDialog(
          savePath: savePath,
          saveFsId: saveFsId,
          filesRepository: filesRepository,
        ),
  );
}

class _TransferDirNode {
  const _TransferDirNode({
    required this.label,
    required this.requestDir,
    required this.items,
    required this.folderFsId,
  });

  const _TransferDirNode.root(this.items)
    : label = '',
      requestDir = '',
      folderFsId = 0;

  final String label;

  /// Exact `dir` argument sent to `previewShareDir` to (re)load this folder.
  final String requestDir;
  final List<SharePreviewItem> items;

  /// Numeric fs_id of the folder item that opened this node (0 for root).
  final int folderFsId;

  _TransferDirNode copyWithItems(List<SharePreviewItem> nextItems) =>
      _TransferDirNode(
        label: label,
        requestDir: requestDir,
        items: nextItems,
        folderFsId: folderFsId,
      );
}

class _DirRequest {
  const _DirRequest._({
    required this.dir,
    this.isRootRefresh = false,
    this.shareUrl,
    this.password,
    this.shareInfo,
    this.enterFolder,
  });

  factory _DirRequest.rootRefresh({
    required String shareUrl,
    String? password,
  }) => _DirRequest._(
    dir: '',
    isRootRefresh: true,
    shareUrl: shareUrl,
    password: password,
  );

  factory _DirRequest.enter({
    required ShareInfo shareInfo,
    required String dir,
    required SharePreviewItem folder,
  }) => _DirRequest._(
    dir: dir,
    shareInfo: shareInfo,
    enterFolder: folder,
  );

  factory _DirRequest.refresh({
    required ShareInfo shareInfo,
    required String dir,
  }) => _DirRequest._(dir: dir, shareInfo: shareInfo);

  final String dir;
  final bool isRootRefresh;
  final String? shareUrl;
  final String? password;
  final ShareInfo? shareInfo;
  final SharePreviewItem? enterFolder;
}

class TransferDialog extends ConsumerStatefulWidget {
  const TransferDialog({
    super.key,
    required this.savePath,
    required this.saveFsId,
    this.filesRepository,
  });

  final String savePath;
  final int saveFsId;
  final FilesRepository? filesRepository;

  @override
  ConsumerState<TransferDialog> createState() => _TransferDialogState();
}

class _TransferDialogState extends ConsumerState<TransferDialog> {
  late final TextEditingController _urlController;
  late final TextEditingController _pwdController;
  late final TextEditingController _localPathController;

  bool _previewing = false;
  bool _creating = false;
  bool _needsPassword = false;
  bool _previewStale = false;
  bool _autoDownload = false;
  String? _urlError;
  String? _pwdError;
  String? _localPathError;
  String? _errorText;
  SharePreview? _preview;
  ShareInfo? _shareInfo;
  final Map<int, SharePreviewItem> _selectedItems = <int, SharePreviewItem>{};
  final Map<int, List<int>> _itemAncestors = <int, List<int>>{};
  final List<_TransferDirNode> _dirStack = <_TransferDirNode>[];
  late String _targetPath;
  late int _targetFsId;
  bool _targetChanged = false;
  bool _dirLoading = false;
  String? _dirError;
  _DirRequest? _pendingDirRequest;
  bool _pickerOpen = false;
  int _requestSeq = 0;

  /// Root preview / create in flight: disables parameter editing and cancel.
  bool get _paramsBusy => _previewing || _creating;

  /// Any in-flight work that must block selection/create/target edits.
  bool get _selectionLocked => _paramsBusy || _dirLoading;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController();
    _pwdController = TextEditingController();
    _localPathController = TextEditingController();
    _targetPath = widget.savePath;
    _targetFsId = widget.saveFsId;
  }

  @override
  void dispose() {
    _requestSeq++;
    _urlController.dispose();
    _pwdController.dispose();
    _localPathController.dispose();
    super.dispose();
  }

  String? _normalizedPassword() {
    final String trimmed = _pwdController.text.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  bool _isValidUrl(String value) {
    final String lower = value.toLowerCase();
    return lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.contains('pan.baidu.com') ||
        lower.contains('baidu.com/s/');
  }

  void _onParamsChanged() {
    if (_paramsBusy) return;
    _requestSeq++;
    setState(() {
      if (_preview != null ||
          _previewStale ||
          _dirStack.isNotEmpty ||
          _shareInfo != null) {
        _preview = null;
        _selectedItems.clear();
        _previewStale = true;
      }
      _shareInfo = null;
      _dirStack.clear();
      _itemAncestors.clear();
      _dirLoading = false;
      _dirError = null;
      _pendingDirRequest = null;
      _urlError = null;
      _pwdError = null;
      _errorText = null;
      _needsPassword = false;
    });
  }

  static final RegExp _driveAbsolutePath = RegExp(r'^[A-Za-z]:[\\/]');

  String? _validateLocalPath(String raw) {
    final String trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final bool absolute =
        _driveAbsolutePath.hasMatch(trimmed) ||
        trimmed.startsWith('\\\\') ||
        trimmed.startsWith('/');
    if (!absolute) return AppStrings.of(context).transferLocalPathInvalid;
    return null;
  }

  void _setAutoDownload(bool value) {
    if (_selectionLocked || value == _autoDownload) return;
    setState(() {
      _autoDownload = value;
      _localPathError = value
          ? _validateLocalPath(_localPathController.text)
          : null;
      _errorText = null;
    });
  }

  void _onLocalPathChanged(String value) {
    if (!_autoDownload) return;
    setState(() {
      _localPathError = _validateLocalPath(value);
      _errorText = null;
    });
  }

  void _resetPreviewState() {
    _preview = null;
    _shareInfo = null;
    _selectedItems.clear();
    _itemAncestors.clear();
    _dirStack.clear();
    _dirLoading = false;
    _dirError = null;
    _pendingDirRequest = null;
  }

  Future<void> _paste() async {
    if (_paramsBusy) return;
    final AppStrings s = AppStrings.of(context);
    try {
      final String? raw = await ref.read(appClipboardProvider).readText();
      if (!mounted) return;
      final String text = raw?.trim() ?? '';
      if (text.isEmpty) {
        AppSnackBar.show(context, s.transferClipboardEmpty, isError: true);
        return;
      }
      _urlController.text = text;
      _onParamsChanged();
    } catch (_) {
      if (!mounted) return;
      AppSnackBar.show(context, s.transferClipboardFailed, isError: true);
    }
  }

  Future<void> _previewShare() async {
    if (_paramsBusy) return;
    final AppStrings s = AppStrings.of(context);
    final String url = _urlController.text.trim();
    if (url.isEmpty) {
      setState(() => _urlError = s.transferUrlRequired);
      return;
    }
    if (!_isValidUrl(url)) {
      setState(() => _urlError = s.transferUrlInvalid);
      return;
    }
    final String? pwd = _normalizedPassword();
    final int seq = ++_requestSeq;
    setState(() {
      _previewing = true;
      _urlError = null;
      _pwdError = null;
      _errorText = null;
      _needsPassword = false;
      _previewStale = false;
      _resetPreviewState();
    });
    try {
      final SharePreview preview = await ref
          .read(transferRepositoryProvider)
          .previewShareFiles(shareUrl: url, password: pwd, num: 100);
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _previewing = false;
        _preview = preview;
        _shareInfo = preview.shareInfo;
        _dirStack
          ..clear()
          ..add(_TransferDirNode.root(preview.files));
        _selectedItems
          ..clear()
          ..addEntries(
            preview.files.map(
              (SharePreviewItem f) => MapEntry<int, SharePreviewItem>(
                f.fsId,
                f,
              ),
            ),
          );
        _itemAncestors.clear();
        _registerListedItems(preview.files, const <int>[]);
        _previewStale = false;
      });
    } on CoreException catch (error) {
      if (!mounted || seq != _requestSeq) return;
      final String message = error.message.trim().isNotEmpty
          ? error.message.trim()
          : s.genericError;
      setState(() {
        _previewing = false;
        _resetPreviewState();
        _errorText = message;
        if (error.code == 'need_password') {
          _needsPassword = true;
          _pwdError = s.transferPasswordRequiredHint;
        } else if (error.code == 'invalid_password') {
          _pwdError = message;
        }
      });
    } catch (_) {
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _previewing = false;
        _resetPreviewState();
        _errorText = s.genericError;
      });
    }
  }

  List<int> get _currentAncestorFolderIds => <int>[
    for (int i = 1; i < _dirStack.length; i++) _dirStack[i].folderFsId,
  ];

  void _registerListedItems(
    List<SharePreviewItem> items,
    List<int> ancestors,
  ) {
    final List<int> frozen = List<int>.unmodifiable(ancestors);
    for (final SharePreviewItem item in items) {
      _itemAncestors[item.fsId] = frozen;
    }
  }

  bool _isInheritedIncluded(SharePreviewItem item) {
    final List<int> ancestors = _currentAncestorFolderIds;
    return ancestors.any(_selectedItems.containsKey);
  }

  String _dirRequestFor(SharePreviewItem folder) {
    final ShareInfo info = _shareInfo!;
    final String kind = info.kind.trim().toLowerCase();
    final String rawPath = folder.path.trim();
    if (kind == 'apaas') {
      return rawPath.isNotEmpty ? rawPath : '/${folder.displayName}';
    }
    // Personal shares address child folders through the sharelink virtual
    // prefix. Root entries usually carry physical paths; subdirectory entries
    // returned by Core already include the prefix.
    if (rawPath.startsWith('/sharelink')) return rawPath;
    final String name = folder.name.trim().isNotEmpty
        ? folder.name.trim()
        : folder.displayName;
    return '/sharelink${info.uk}-${info.shareid}/$name';
  }

  void _enterFolder(SharePreviewItem folder) {
    if (!folder.isDir || _paramsBusy) return;
    final ShareInfo? info = _shareInfo;
    if (info == null) {
      setState(() => _dirError = AppStrings.of(context).transferDirUnavailable);
      return;
    }
    unawaited(
      _runDirRequest(
        _DirRequest.enter(
          shareInfo: info,
          dir: _dirRequestFor(folder),
          folder: folder,
        ),
      ),
    );
  }

  void _refreshCurrentDirectory() {
    if (_paramsBusy || _preview == null) return;
    final _DirRequest request;
    if (_dirStack.length <= 1) {
      request = _DirRequest.rootRefresh(
        shareUrl: _urlController.text.trim(),
        password: _normalizedPassword(),
      );
    } else {
      final ShareInfo? info = _shareInfo;
      if (info == null) {
        setState(
          () => _dirError = AppStrings.of(context).transferDirUnavailable,
        );
        return;
      }
      request = _DirRequest.refresh(
        shareInfo: info,
        dir: _dirStack.last.requestDir,
      );
    }
    unawaited(_runDirRequest(request));
  }

  Future<void> _runDirRequest(_DirRequest request) async {
    final AppStrings s = AppStrings.of(context);
    final int seq = ++_requestSeq;
    setState(() {
      _dirLoading = true;
      _dirError = null;
      _pendingDirRequest = request;
    });
    try {
      final SharePreview response;
      if (request.isRootRefresh) {
        response = await ref
            .read(transferRepositoryProvider)
            .previewShareFiles(
              shareUrl: request.shareUrl!,
              password: request.password,
              num: 100,
            );
      } else {
        final ShareInfo info = request.shareInfo!;
        response = await ref
            .read(transferRepositoryProvider)
            .previewShareDir(
              shortKey: info.shortKey,
              shareid: info.shareid,
              uk: info.uk,
              bdstoken: info.bdstoken,
              dir: request.dir,
              page: 1,
              num: 100,
              kind: info.kind,
              token: info.token,
            );
      }
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _shareInfo = response.shareInfo ?? _shareInfo;
        _dirLoading = false;
        _dirError = null;
        _pendingDirRequest = null;
        if (request.isRootRefresh) {
          _preview = SharePreview(
            files: response.files,
            shareInfo: _shareInfo,
          );
          final _TransferDirNode root = _TransferDirNode.root(response.files);
          if (_dirStack.isEmpty) {
            _dirStack.add(root);
          } else {
            _dirStack[0] = root;
          }
          _registerListedItems(response.files, const <int>[]);
        } else if (request.enterFolder != null) {
          _dirStack.add(
            _TransferDirNode(
              label: request.enterFolder!.displayName,
              requestDir: request.dir,
              items: response.files,
              folderFsId: request.enterFolder!.fsId,
            ),
          );
          _registerListedItems(response.files, _currentAncestorFolderIds);
        } else {
          _dirStack[_dirStack.length - 1] = _dirStack.last.copyWithItems(
            response.files,
          );
          _registerListedItems(response.files, _currentAncestorFolderIds);
        }
      });
    } on CoreException catch (error) {
      if (!mounted || seq != _requestSeq) return;
      final String message = error.message.trim().isNotEmpty
          ? error.message.trim()
          : s.genericError;
      setState(() {
        _dirLoading = false;
        _dirError = message;
      });
    } catch (_) {
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _dirLoading = false;
        _dirError = s.genericError;
      });
    }
  }

  void _navigateToDepth(int index) {
    if (_paramsBusy || index < 0 || index >= _dirStack.length) return;
    _requestSeq++;
    setState(() {
      _pendingDirRequest = null;
      _dirLoading = false;
      _dirError = null;
      if (_dirStack.length > index + 1) {
        _dirStack.removeRange(index + 1, _dirStack.length);
      }
    });
  }

  void _removeSelectedDescendantsOf(int folderFsId) {
    final List<int> descendants = <int>[
      for (final MapEntry<int, List<int>> entry in _itemAncestors.entries)
        if (entry.key != folderFsId &&
            entry.value.contains(folderFsId) &&
            _selectedItems.containsKey(entry.key))
          entry.key,
    ];
    for (final int id in descendants) {
      _selectedItems.remove(id);
    }
  }

  void _setItemSelected(SharePreviewItem item, bool selected) {
    if (_selectionLocked || _isInheritedIncluded(item)) return;
    setState(() {
      if (selected) {
        _selectedItems[item.fsId] = item;
        if (item.isDir) _removeSelectedDescendantsOf(item.fsId);
      } else {
        _selectedItems.remove(item.fsId);
      }
      _errorText = null;
    });
  }

  void _toggleAllVisible(List<SharePreviewItem> files) {
    if (_selectionLocked) return;
    final List<SharePreviewItem> selectable = <SharePreviewItem>[
      for (final SharePreviewItem item in files)
        if (!_isInheritedIncluded(item)) item,
    ];
    if (selectable.isEmpty) return;
    final bool allSelected = selectable.every(
      (SharePreviewItem item) => _selectedItems.containsKey(item.fsId),
    );
    setState(() {
      if (allSelected) {
        for (final SharePreviewItem item in selectable) {
          _selectedItems.remove(item.fsId);
        }
      } else {
        for (final SharePreviewItem item in selectable) {
          _selectedItems[item.fsId] = item;
          if (item.isDir) _removeSelectedDescendantsOf(item.fsId);
        }
      }
      _errorText = null;
    });
  }

  Future<void> _openTargetPicker() async {
    if (_selectionLocked || _pickerOpen) return;
    _pickerOpen = true;
    final TransferTargetSelection? chosen;
    try {
      chosen = await showTransferTargetPicker(
        context,
        repository: widget.filesRepository ?? ref.read(filesRepositoryProvider),
        initialPath: _targetPath,
        initialFsId: _targetFsId,
      );
    } finally {
      _pickerOpen = false;
      if (mounted) setState(() {});
    }
    if (chosen == null || !mounted) return;
    final TransferTargetSelection selection = chosen;
    setState(() {
      _targetPath = selection.path;
      _targetFsId = selection.fsId;
      _targetChanged = true;
      _errorText = null;
    });
  }

  Future<void> _create() async {
    if (_selectionLocked) return;
    final AppStrings s = AppStrings.of(context);
    final SharePreview? preview = _preview;
    if (preview == null) return;
    final List<int> selectedIds = List<int>.of(_selectedItems.keys);
    if (selectedIds.isEmpty) {
      setState(() => _errorText = s.transferNoSelectionError);
      return;
    }
    final bool autoDownload = _autoDownload;
    String? localPath;
    if (autoDownload) {
      final String raw = _localPathController.text.trim();
      if (raw.isNotEmpty) {
        final String? error = _validateLocalPath(raw);
        if (error != null) {
          setState(() => _localPathError = error);
          return;
        }
        localPath = raw;
      }
    }
    final String url = _urlController.text.trim();
    final String targetPath = _targetPath;
    final int targetFsId = _targetFsId;
    setState(() {
      _creating = true;
      _errorText = null;
      _pwdError = null;
      _needsPassword = false;
      if (!autoDownload) _localPathError = null;
    });
    try {
      final CreatedTransfer created = await ref
          .read(transferRepositoryProvider)
          .createTransfer(
            shareUrl: url,
            password: _normalizedPassword(),
            savePath: targetPath,
            saveFsId: targetFsId,
            autoDownload: autoDownload,
            localDownloadPath: localPath,
            isShareDirectDownload: false,
            selectedFsIds: selectedIds,
          );
      if (!mounted) return;
      if (created.needPassword) {
        setState(() {
          _creating = false;
          _needsPassword = true;
          _pwdError = s.transferPasswordRequiredHint;
          _errorText = s.transferPasswordRequiredHint;
        });
        return;
      }
      Navigator.of(context).pop(created);
    } on CoreException catch (error) {
      if (!mounted) return;
      final String message = error.message.trim().isNotEmpty
          ? error.message.trim()
          : s.genericError;
      setState(() {
        _creating = false;
        _errorText = message;
        if (error.code == 'need_password') {
          _needsPassword = true;
          _pwdError = s.transferPasswordRequiredHint;
        } else if (error.code == 'invalid_password') {
          _pwdError = message;
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _creating = false;
        _errorText = s.genericError;
      });
    }
  }

  IconData _itemIcon(SharePreviewItem item) {
    if (item.isDir) return Icons.folder_rounded;
    return switch (inferFileKind(item.displayName)) {
      FileKind.video => Icons.play_circle_fill_rounded,
      FileKind.audio => Icons.audio_file_rounded,
      FileKind.image => Icons.image_outlined,
      FileKind.pdf || FileKind.document => Icons.description_outlined,
      FileKind.archive => Icons.folder_zip_outlined,
      FileKind.spreadsheet => Icons.table_chart_outlined,
      FileKind.presentation => Icons.slideshow_outlined,
      _ => Icons.insert_drive_file_outlined,
    };
  }

  Widget _buildDirectoryBar(AppStrings s, AppPalette palette) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: SingleChildScrollView(
                key: const ValueKey<String>('transfer-dir-breadcrumbs'),
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: <Widget>[
                    for (int i = 0; i < _dirStack.length; i++) ...<Widget>[
                      if (i > 0)
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 15,
                          color: palette.textTertiary,
                        ),
                      TextButton(
                        key: ValueKey<String>('transfer-dir-crumb-$i'),
                        onPressed: _paramsBusy
                            ? null
                            : () => _navigateToDepth(i),
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 5),
                          minimumSize: const Size(0, 30),
                        ),
                        child: Text(
                          i == 0 ? s.transferDirRootLabel : _dirStack[i].label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            IconButton(
              key: const ValueKey<String>('transfer-dir-refresh'),
              tooltip: s.transferDirRefresh,
              onPressed: _paramsBusy
                  ? null
                  : _refreshCurrentDirectory,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            ),
            TextButton.icon(
              key: const ValueKey<String>('transfer-dir-up'),
              onPressed: _paramsBusy || _dirStack.length <= 1
                  ? null
                  : () => _navigateToDepth(_dirStack.length - 2),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 5),
                minimumSize: const Size(0, 34),
              ),
              icon: const Icon(Icons.arrow_upward_rounded, size: 14),
              label: Text(
                s.transferDirUp,
                style: const TextStyle(fontSize: 11.2),
              ),
            ),
            TextButton.icon(
              key: const ValueKey<String>('transfer-dir-root'),
              onPressed: _paramsBusy || _dirStack.length <= 1
                  ? null
                  : () => _navigateToDepth(0),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 5),
                minimumSize: const Size(0, 34),
              ),
              icon: const Icon(Icons.home_outlined, size: 14),
              label: Text(
                s.transferDirRootAction,
                style: const TextStyle(fontSize: 11.2),
              ),
            ),
          ],
        ),
        if (_dirLoading)
          Padding(
            key: const ValueKey<String>('transfer-dir-loading'),
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              children: <Widget>[
                const SizedBox(
                  width: 13,
                  height: 13,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 7),
                Text(
                  s.transferDirLoading,
                  style: TextStyle(fontSize: 10.8, color: palette.textSecondary),
                ),
              ],
            ),
          ),
        if (_dirError != null)
          Container(
            key: const ValueKey<String>('transfer-dir-error'),
            margin: const EdgeInsets.only(bottom: 5),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: palette.dangerSoft,
              borderRadius: BorderRadius.circular(AppRadii.md),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(
                  Icons.error_outline_rounded,
                  size: 15,
                  color: palette.danger,
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    _dirError!,
                    key: const ValueKey<String>('transfer-dir-error-text'),
                    style: TextStyle(
                      fontSize: 11.2,
                      height: 1.35,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
                TextButton(
                  key: const ValueKey<String>('transfer-dir-retry'),
                  onPressed: _dirLoading
                      ? null
                      : () {
                          final _DirRequest? pending = _pendingDirRequest;
                          if (pending != null) {
                            unawaited(_runDirRequest(pending));
                          } else {
                            _refreshCurrentDirectory();
                          }
                        },
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    minimumSize: const Size(0, 28),
                  ),
                  child: Text(
                    s.actionRetry,
                    style: const TextStyle(fontSize: 11.2),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool dark = context.isDark;
    final bool narrow = MediaQuery.sizeOf(context).width < 520;
    final SharePreview? preview = _preview;
    final List<SharePreviewItem> files = _dirStack.isEmpty
        ? (preview?.files ?? const <SharePreviewItem>[])
        : _dirStack.last.items;
    final List<SharePreviewItem> selectableFiles = <SharePreviewItem>[
      for (final SharePreviewItem item in files)
        if (!_isInheritedIncluded(item)) item,
    ];
    final bool allSelected =
        selectableFiles.isNotEmpty &&
        selectableFiles.every(
          (SharePreviewItem f) => _selectedItems.containsKey(f.fsId),
        );
    final bool hasSelectionOutsideCurrent = _selectedItems.keys.any(
      (int id) => !files.any((SharePreviewItem f) => f.fsId == id),
    );
    final bool globalCountMode =
        _dirStack.length > 1 || hasSelectionOutsideCurrent;
    final bool localPathInvalid =
        _autoDownload && _localPathError != null;
    final bool canCreate =
        !_selectionLocked &&
        preview != null &&
        _selectedItems.isNotEmpty &&
        !localPathInvalid;

    return AlertDialog(
      key: const ValueKey<String>('transfer-dialog'),
      scrollable: true,
      insetPadding: EdgeInsets.symmetric(
        horizontal: narrow ? 12 : 40,
        vertical: 24,
      ),
      constraints: const BoxConstraints(maxWidth: 560),
      icon: Icon(Icons.swap_horiz_rounded, color: palette.primary),
      title: Text(s.transferDialogTitle),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              s.transferDialogSubtitle,
              style: TextStyle(
                fontSize: 12.2,
                height: 1.5,
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: TextField(
                    key: const ValueKey<String>('transfer-url-field'),
                    controller: _urlController,
                    enabled: !_paramsBusy,
                    onChanged: (_) => _onParamsChanged(),
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: s.transferShareUrlLabel,
                      hintText: s.transferShareUrlHint,
                      errorText: _urlError,
                      prefixIcon: const Icon(Icons.link_rounded, size: 19),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: TextButton.icon(
                    key: const ValueKey<String>('transfer-paste-button'),
                    onPressed: _paramsBusy ? null : () => unawaited(_paste()),
                    icon: const Icon(Icons.content_paste_rounded, size: 15),
                    label: Text(s.transferPasteAction),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      textStyle: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              key: const ValueKey<String>('transfer-password-field'),
              controller: _pwdController,
              enabled: !_paramsBusy,
              onChanged: (_) => _onParamsChanged(),
              onSubmitted: (_) {
                if (!_paramsBusy) unawaited(_previewShare());
              },
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                labelText: s.transferPasswordLabel,
                hintText: s.transferPasswordHint,
                errorText: _pwdError,
                prefixIcon: Icon(
                  _needsPassword ? Icons.lock_rounded : Icons.key_rounded,
                  size: 19,
                  color: _needsPassword ? palette.warning : null,
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton.icon(
                key: const ValueKey<String>('transfer-preview-button'),
                onPressed: _paramsBusy
                    ? null
                    : () => unawaited(_previewShare()),
                icon: _previewing
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.manage_search_rounded, size: 17),
                label: Text(
                  _previewing ? s.transferPreviewing : s.transferPreviewAction,
                ),
              ),
            ),
            if (_previewStale && preview == null) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                s.transferPreviewStaleHint,
                key: const ValueKey<String>('transfer-preview-stale'),
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.4,
                  color: palette.warning,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            if (preview != null) ...<Widget>[
              const SizedBox(height: AppSpacing.md),
              Container(
                key: const ValueKey<String>('transfer-preview-section'),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: palette.surfaceSubtle,
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  border: Border.all(
                    color: palette.border.withValues(alpha: 0.85),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (_dirStack.isNotEmpty) ...<Widget>[
                      _buildDirectoryBar(s, palette),
                      const SizedBox(height: 8),
                    ],
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            s.transferFilesTitle(files.length),
                            style: TextStyle(
                              fontSize: 12.2,
                              fontWeight: FontWeight.w700,
                              color: palette.textPrimary,
                            ),
                          ),
                        ),
                        if (files.isNotEmpty)
                          TextButton(
                            key: const ValueKey<String>('transfer-toggle-all'),
                            onPressed: _selectionLocked ||
                                    selectableFiles.isEmpty
                                ? null
                                : () => _toggleAllVisible(files),
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              textStyle: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            child: Text(
                              allSelected
                                  ? s.transferDeselectAll
                                  : s.transferSelectAll,
                            ),
                          ),
                      ],
                    ),
                    if (files.isNotEmpty || _selectedItems.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          globalCountMode
                              ? s.transferSelectedGlobalCount(
                                  _selectedItems.length,
                                )
                              : s.transferSelectedCount(
                                  _selectedItems.length,
                                  files.length,
                                ),
                          key: const ValueKey<String>(
                            'transfer-selected-count',
                          ),
                          style: TextStyle(
                            fontSize: 11,
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                    if (files.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Text(
                          _dirStack.length > 1
                              ? s.transferDirEmpty
                              : s.transferPreviewEmpty,
                          key: const ValueKey<String>('transfer-preview-empty'),
                          style: TextStyle(
                            fontSize: 12,
                            color: palette.textSecondary,
                          ),
                        ),
                      )
                    else
                      Column(
                        key: const ValueKey<String>('transfer-file-list'),
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          for (
                            int index = 0;
                            index < files.length;
                            index++
                          ) ...<Widget>[
                            if (index > 0)
                              Divider(
                                height: 8,
                                color: palette.border.withValues(alpha: 0.55),
                              ),
                            Builder(
                              builder: (BuildContext context) {
                                final SharePreviewItem item = files[index];
                                final bool included =
                                    _isInheritedIncluded(item);
                                final bool checked =
                                    _selectedItems.containsKey(item.fsId) ||
                                    included;
                                final Color accent = item.isDir
                                    ? palette.warning
                                    : palette.primary;
                                final bool canNavigate =
                                    item.isDir && !_paramsBusy;
                                return InkWell(
                                  key: ValueKey<String>(
                                    'transfer-file-item-${item.fsId}',
                                  ),
                                  onTap: item.isDir
                                      ? (canNavigate
                                            ? () => _enterFolder(item)
                                            : null)
                                      : (_selectionLocked || included
                                            ? null
                                            : () => _setItemSelected(
                                                item,
                                                !checked,
                                              )),
                                  borderRadius: BorderRadius.circular(8),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 3,
                                    ),
                                    child: Row(
                                      children: <Widget>[
                                        Checkbox(
                                          key: ValueKey<String>(
                                            'transfer-file-checkbox-${item.fsId}',
                                          ),
                                          value: checked,
                                          onChanged: _selectionLocked || included
                                              ? null
                                              : (bool? value) =>
                                                    _setItemSelected(
                                                      item,
                                                      value == true,
                                                    ),
                                          visualDensity: VisualDensity.compact,
                                          materialTapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                        ),
                                        Container(
                                          width: 30,
                                          height: 30,
                                          alignment: Alignment.center,
                                          decoration: BoxDecoration(
                                            color: accent.withValues(
                                              alpha: dark ? 0.18 : 0.10,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              8,
                                            ),
                                          ),
                                          child: Icon(
                                            _itemIcon(item),
                                            size: 16,
                                            color: accent,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            mainAxisSize: MainAxisSize.min,
                                            children: <Widget>[
                                              Tooltip(
                                                message: item.displayName,
                                                waitDuration: const Duration(
                                                  milliseconds: 400,
                                                ),
                                                child: Text(
                                                  item.displayName,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 12.3,
                                                    height: 1.3,
                                                    fontWeight: FontWeight.w600,
                                                    color: palette.textPrimary,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(height: 1),
                                              Text(
                                                item.path,
                                                key: ValueKey<String>(
                                                  'transfer-file-path-${item.fsId}',
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 10.2,
                                                  height: 1.25,
                                                  color: palette.textSecondary,
                                                ),
                                              ),
                                              const SizedBox(height: 1),
                                              Text(
                                                item.isDir
                                                    ? s.transferFolderItem
                                                    : AppFormatters.bytes(
                                                        item.size,
                                                      ),
                                                style: TextStyle(
                                                  fontSize: 10.6,
                                                  color: palette.textTertiary,
                                                ),
                                              ),
                                              if (included) ...<Widget>[
                                                const SizedBox(height: 1),
                                                Text(
                                                  s.transferIncludedByFolder,
                                                  key: ValueKey<String>(
                                                    'transfer-file-included-${item.fsId}',
                                                  ),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 10,
                                                    height: 1.25,
                                                    fontWeight: FontWeight.w600,
                                                    color: palette.primary,
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ],
                        ],
                      ),
                  ],
                ),
              ),
            ],
            if (_errorText != null) ...<Widget>[
              const SizedBox(height: AppSpacing.md),
              Container(
                key: const ValueKey<String>('transfer-error'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: palette.dangerSoft,
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Icon(
                      Icons.error_outline_rounded,
                      size: 17,
                      color: palette.danger,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        _errorText!,
                        key: const ValueKey<String>('transfer-error-text'),
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.45,
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            Container(
              key: const ValueKey<String>('transfer-target-section'),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: palette.primarySoft.withValues(
                  alpha: dark ? 0.32 : 0.55,
                ),
                borderRadius: BorderRadius.circular(AppRadii.md),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Icon(
                        Icons.drive_file_move_outlined,
                        size: 18,
                        color: palette.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              _targetChanged
                                  ? s.transferSaveToSelected
                                  : s.transferSaveToCurrent,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: palette.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Tooltip(
                              message: _targetPath,
                              waitDuration: const Duration(milliseconds: 400),
                              child: Text(
                                s.transferTargetDirectoryLabel(_targetPath),
                                key: const ValueKey<String>(
                                  'transfer-target-path',
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.8,
                                  height: 1.35,
                                  fontWeight: FontWeight.w600,
                                  color: palette.primary,
                                ),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              s.transferTargetHint,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.8,
                                height: 1.35,
                                color: palette.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerRight,
                    child: OutlinedButton.icon(
                      key: const ValueKey<String>('transfer-target-change'),
                      onPressed: _selectionLocked || _pickerOpen
                          ? null
                          : () => unawaited(_openTargetPicker()),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 9),
                        minimumSize: const Size(0, 32),
                        textStyle: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      icon: const Icon(Icons.edit_location_alt_outlined, size: 15),
                      label: Text(s.transferTargetChange),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Container(
              key: const ValueKey<String>('transfer-auto-download-section'),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: palette.surfaceSubtle,
                borderRadius: BorderRadius.circular(AppRadii.md),
                border: Border.all(
                  color: palette.border.withValues(alpha: 0.85),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: <Widget>[
                      Icon(
                        Icons.download_for_offline_outlined,
                        size: 18,
                        color: palette.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              s.transferAutoDownloadLabel,
                              key: const ValueKey<String>(
                                'transfer-auto-download-label',
                              ),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: palette.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              s.transferAutoDownloadHint,
                              style: TextStyle(
                                fontSize: 10.8,
                                height: 1.35,
                                color: palette.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 4),
                      Switch(
                        key: const ValueKey<String>(
                          'transfer-auto-download-switch',
                        ),
                        value: _autoDownload,
                        onChanged: _selectionLocked
                            ? null
                            : _setAutoDownload,
                      ),
                    ],
                  ),
                  if (_autoDownload) ...<Widget>[
                    const SizedBox(height: 8),
                    TextField(
                      key: const ValueKey<String>(
                        'transfer-local-download-path-field',
                      ),
                      controller: _localPathController,
                      enabled: !_selectionLocked,
                      onChanged: _onLocalPathChanged,
                      textInputAction: TextInputAction.done,
                      decoration: InputDecoration(
                        labelText: s.transferLocalDownloadPathLabel,
                        hintText: s.transferLocalDownloadPathHint,
                        helperText: s.transferLocalDownloadPathHelper,
                        helperMaxLines: 3,
                        errorText: _localPathError,
                        errorMaxLines: 3,
                        prefixIcon: const Icon(
                          Icons.folder_open_outlined,
                          size: 18,
                        ),
                        isDense: true,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('transfer-dialog-cancel'),
          onPressed: _paramsBusy ? null : () => Navigator.of(context).pop(),
          child: Text(s.transferDialogCancel),
        ),
        FilledButton(
          key: const ValueKey<String>('transfer-create-button'),
          onPressed: canCreate ? () => unawaited(_create()) : null,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (_creating) ...<Widget>[
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: palette.onPrimary,
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Text(_creating ? s.transferCreating : s.transferCreateAction),
            ],
          ),
        ),
      ],
    );
  }
}
