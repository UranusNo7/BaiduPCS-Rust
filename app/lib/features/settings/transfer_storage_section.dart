import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/storage/android_storage.dart';
import '../../core/storage/android_storage_controller.dart';
import '../../core/storage/android_storage_widgets.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../data/repositories.dart';
import '../../shared/widgets/app_snackbar.dart';

/// Transfer & storage settings backed by Core's complete `AppConfig` JSON.
///
/// Renders only when [settingsRepositoryProvider] is non-null (real Core or a
/// test override); the default null keeps this whole section hidden in demo /
/// fallback mode and in legacy widget tests.
class SettingsTransferStorageSection extends ConsumerWidget {
  const SettingsTransferStorageSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final SettingsRepository? repository = ref.watch(
      settingsRepositoryProvider,
    );
    final DownloadDirectoryPicker? picker = ref.watch(
      downloadDirectoryPickerProvider,
    );
    final int settingsRevision = ref.watch(settingsRefreshVersionProvider);
    final bool androidStorageEnabled = ref.watch(androidStorageEnabledProvider);
    if (repository == null) return const SizedBox.shrink();
    final Widget form = _TransferStorageForm(
      key: ValueKey<Object>((repository, settingsRevision)),
      repository: repository,
      picker: picker,
    );
    if (!androidStorageEnabled) return form;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const AndroidStorageSettingsNotice(),
        const SizedBox(height: AppSpacing.md),
        form,
      ],
    );
  }
}

class _TransferStorageForm extends StatefulWidget {
  const _TransferStorageForm({
    super.key,
    required this.repository,
    this.picker,
  });

  final SettingsRepository repository;
  final DownloadDirectoryPicker? picker;

  @override
  State<_TransferStorageForm> createState() => _TransferStorageFormState();
}

class _TransferStorageFormState extends State<_TransferStorageForm> {
  late final TextEditingController _dirController;
  late final TextEditingController _downloadController;
  late final TextEditingController _uploadController;
  late final TextEditingController _downloadThreadsController;
  late final TextEditingController _downloadChunkController;
  late final TextEditingController _downloadRetriesController;
  late final TextEditingController _uploadThreadsController;
  late final TextEditingController _uploadChunkController;
  late final TextEditingController _uploadRetriesController;

  bool _loading = true;
  bool _saving = false;
  bool _resetting = false;
  bool _picking = false;
  String? _loadError;
  String? _saveError;
  String? _resetError;
  String? _dirError;
  String? _downloadError;
  String? _uploadError;
  String? _downloadThreadsError;
  String? _downloadChunkError;
  String? _downloadRetriesError;
  String? _uploadThreadsError;
  String? _uploadChunkError;
  String? _uploadRetriesError;
  TransferStorageConfig? _baseline;
  ConfigSaveResult? _warning;
  DownloadConflictStrategy _downloadStrategy =
      DownloadConflictStrategy.overwrite;
  UploadConflictStrategy _uploadStrategy = UploadConflictStrategy.smartDedupe;
  bool _uploadSkipHiddenFiles = false;
  bool _uploadSkipRapidUpload = false;

  bool get _busy => _saving || _resetting || _picking;

  @override
  void initState() {
    super.initState();
    _dirController = TextEditingController();
    _downloadController = TextEditingController();
    _uploadController = TextEditingController();
    _downloadThreadsController = TextEditingController();
    _downloadChunkController = TextEditingController();
    _downloadRetriesController = TextEditingController();
    _uploadThreadsController = TextEditingController();
    _uploadChunkController = TextEditingController();
    _uploadRetriesController = TextEditingController();
    unawaited(_load());
  }

  @override
  void dispose() {
    _dirController.dispose();
    _downloadController.dispose();
    _uploadController.dispose();
    _downloadThreadsController.dispose();
    _downloadChunkController.dispose();
    _downloadRetriesController.dispose();
    _uploadThreadsController.dispose();
    _uploadChunkController.dispose();
    _uploadRetriesController.dispose();
    super.dispose();
  }

  String _errorMessage(Object error, AppStrings s) {
    if (error is CoreException && error.message.trim().isNotEmpty) {
      return error.message.trim();
    }
    return s.genericError;
  }

  Future<void> _load() async {
    if (_busy) return;
    if (!_loading) {
      setState(() {
        _loading = true;
        _loadError = null;
        _dirError = null;
        _downloadError = null;
        _uploadError = null;
        _downloadThreadsError = null;
        _downloadChunkError = null;
        _downloadRetriesError = null;
        _uploadThreadsError = null;
        _uploadChunkError = null;
        _uploadRetriesError = null;
        _saveError = null;
        _resetError = null;
      });
    }
    try {
      final ClientConfig config = await widget.repository.load();
      if (!mounted) return;
      setState(() {
        _applyBaseline(config.transferStorage);
        _loading = false;
        _loadError = null;
        _warning = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = _errorMessage(error, AppStrings.of(context));
      });
    }
  }

  void _applyBaseline(TransferStorageConfig config) {
    _baseline = config;
    _dirController.text = config.downloadDir;
    _downloadController.text = '${config.downloadMaxConcurrentTasks}';
    _uploadController.text = '${config.uploadMaxConcurrentTasks}';
    _downloadThreadsController.text = '${config.downloadMaxGlobalThreads}';
    _downloadChunkController.text = '${config.downloadChunkSizeMb}';
    _downloadRetriesController.text = '${config.downloadMaxRetries}';
    _uploadThreadsController.text = '${config.uploadMaxGlobalThreads}';
    _uploadChunkController.text = '${config.uploadChunkSizeMb}';
    _uploadRetriesController.text = '${config.uploadMaxRetries}';
    _downloadStrategy = config.downloadConflictStrategy;
    _uploadStrategy = config.uploadConflictStrategy;
    _uploadSkipHiddenFiles = config.uploadSkipHiddenFiles;
    _uploadSkipRapidUpload = config.uploadSkipRapidUpload;
    _dirError = null;
    _downloadError = null;
    _uploadError = null;
    _downloadThreadsError = null;
    _downloadChunkError = null;
    _downloadRetriesError = null;
    _uploadThreadsError = null;
    _uploadChunkError = null;
    _uploadRetriesError = null;
    _saveError = null;
    _resetError = null;
  }

  bool get _dirty {
    final TransferStorageConfig? baseline = _baseline;
    if (baseline == null) return false;
    return _dirController.text.trim() != baseline.downloadDir ||
        _downloadController.text.trim() !=
            '${baseline.downloadMaxConcurrentTasks}' ||
        _uploadController.text.trim() !=
            '${baseline.uploadMaxConcurrentTasks}' ||
        _downloadThreadsController.text.trim() !=
            '${baseline.downloadMaxGlobalThreads}' ||
        _downloadChunkController.text.trim() !=
            '${baseline.downloadChunkSizeMb}' ||
        _downloadRetriesController.text.trim() !=
            '${baseline.downloadMaxRetries}' ||
        _uploadThreadsController.text.trim() !=
            '${baseline.uploadMaxGlobalThreads}' ||
        _uploadChunkController.text.trim() != '${baseline.uploadChunkSizeMb}' ||
        _uploadRetriesController.text.trim() !=
            '${baseline.uploadMaxRetries}' ||
        _downloadStrategy != baseline.downloadConflictStrategy ||
        _uploadStrategy != baseline.uploadConflictStrategy ||
        _uploadSkipHiddenFiles != baseline.uploadSkipHiddenFiles ||
        _uploadSkipRapidUpload != baseline.uploadSkipRapidUpload;
  }

  void _onDirChanged(String _) {
    setState(() {
      _dirError = null;
      _saveError = null;
      // A previous path warning describes the old download directory; editing
      // the directory invalidates it. Other field edits keep the warning.
      _warning = null;
    });
  }

  void _onNumberChanged(String _) {
    setState(() {
      _downloadError = null;
      _uploadError = null;
      _downloadThreadsError = null;
      _downloadChunkError = null;
      _downloadRetriesError = null;
      _uploadThreadsError = null;
      _uploadChunkError = null;
      _uploadRetriesError = null;
      _saveError = null;
    });
  }

  void _onUploadSkipHiddenChanged(bool value) {
    setState(() {
      _uploadSkipHiddenFiles = value;
      _saveError = null;
    });
  }

  void _onUploadSkipRapidChanged(bool value) {
    setState(() {
      _uploadSkipRapidUpload = value;
      _saveError = null;
    });
  }

  Future<void> _pickDownloadDirectory() async {
    final DownloadDirectoryPicker? picker = widget.picker;
    if (picker == null || _busy || _loading || _baseline == null) return;
    setState(() => _picking = true);
    try {
      final String? raw = await picker();
      if (!mounted) return;
      final String picked = raw?.trim() ?? '';
      if (picked.isEmpty) {
        // Cancel or empty selection: keep the input/dirty/warning untouched.
        setState(() => _picking = false);
        return;
      }
      setState(() {
        _picking = false;
        _dirController.text = picked;
        _dirError = null;
        _saveError = null;
        // A newly picked directory invalidates any previous path warning.
        _warning = null;
      });
    } catch (error) {
      if (!mounted) return;
      debugPrint(
        'download directory picker failed: ${error is AndroidStorageException ? error.code : error.runtimeType}',
      );
      setState(() => _picking = false);
      AppSnackBar.show(
        context,
        _pickErrorMessage(error, AppStrings.of(context)),
        isError: true,
      );
    }
  }

  String _pickErrorMessage(Object error, AppStrings s) {
    if (error is AndroidStorageException) {
      final String message = error.message.trim();
      if (message.isNotEmpty) return message;
    }
    if (error is CoreException) {
      final String message = error.message.trim();
      if (message.isNotEmpty) return message;
    }
    return s.settingsTransferPickDirFailed;
  }

  Future<void> _confirmResetToRecommended() async {
    if (_busy || _loading || _baseline == null) return;
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        key: const ValueKey<String>('settings-reset-recommended-dialog'),
        scrollable: true,
        icon: Icon(
          Icons.settings_backup_restore_rounded,
          color: dialogContext.palette.warning,
        ),
        title: Text(s.settingsTransferResetDialogTitle),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Text(s.settingsTransferResetDialogBody),
        ),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('settings-reset-recommended-cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(s.settingsTransferResetCancel),
          ),
          FilledButton(
            key: const ValueKey<String>('settings-reset-recommended-confirm'),
            style: FilledButton.styleFrom(
              backgroundColor: dialogContext.palette.warning,
              foregroundColor: palette.canvas,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(s.settingsTransferResetConfirm),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || _busy) return;
    await _resetToRecommended();
  }

  Future<void> _resetToRecommended() async {
    if (_busy) return;
    final AppStrings s = AppStrings.of(context);
    setState(() {
      _resetting = true;
      _resetError = null;
    });
    try {
      final ConfigResetResult result = await widget.repository
          .resetToRecommended();
      if (!mounted) return;
      setState(() {
        _resetting = false;
        _applyBaseline(result.config.transferStorage);
        _warning = null;
        _dirError = null;
        _saveError = null;
        _resetError = null;
      });
      AppSnackBar.show(context, s.settingsTransferResetSuccess);
    } catch (error) {
      if (!mounted) return;
      final String message = _errorMessage(error, s);
      setState(() {
        _resetting = false;
        _resetError = message;
      });
      AppSnackBar.show(context, message, isError: true);
    }
  }

  void _revert() {
    if (_busy) return;
    final TransferStorageConfig? baseline = _baseline;
    if (baseline == null) return;
    setState(() {
      _dirController.text = baseline.downloadDir;
      _downloadController.text = '${baseline.downloadMaxConcurrentTasks}';
      _uploadController.text = '${baseline.uploadMaxConcurrentTasks}';
      _downloadThreadsController.text = '${baseline.downloadMaxGlobalThreads}';
      _downloadChunkController.text = '${baseline.downloadChunkSizeMb}';
      _downloadRetriesController.text = '${baseline.downloadMaxRetries}';
      _uploadThreadsController.text = '${baseline.uploadMaxGlobalThreads}';
      _uploadChunkController.text = '${baseline.uploadChunkSizeMb}';
      _uploadRetriesController.text = '${baseline.uploadMaxRetries}';
      _downloadStrategy = baseline.downloadConflictStrategy;
      _uploadStrategy = baseline.uploadConflictStrategy;
      _uploadSkipHiddenFiles = baseline.uploadSkipHiddenFiles;
      _uploadSkipRapidUpload = baseline.uploadSkipRapidUpload;
      _dirError = null;
      _downloadError = null;
      _uploadError = null;
      _downloadThreadsError = null;
      _downloadChunkError = null;
      _downloadRetriesError = null;
      _uploadThreadsError = null;
      _uploadChunkError = null;
      _uploadRetriesError = null;
      _saveError = null;
      _resetError = null;
      _warning = null;
    });
  }

  int? _parseIntInRange(String raw, int min, int max) {
    final int? value = int.tryParse(raw.trim());
    if (value == null || value < min || value > max) return null;
    return value;
  }

  Future<void> _submit() async {
    if (_busy || _loading || !_dirty) return;
    final TransferStorageConfig? baseline = _baseline;
    if (baseline == null) return;
    final AppStrings s = AppStrings.of(context);
    final String dir = _dirController.text.trim();
    final int? download = int.tryParse(_downloadController.text.trim());
    final int? upload = int.tryParse(_uploadController.text.trim());
    final int? downloadThreads = _parseIntInRange(
      _downloadThreadsController.text,
      TransferStorageLimits.threadsMin,
      TransferStorageLimits.threadsMax,
    );
    final int? downloadChunk = _parseIntInRange(
      _downloadChunkController.text,
      TransferStorageLimits.downloadChunkMinMb,
      TransferStorageLimits.downloadChunkMaxMb,
    );
    final int? downloadRetries = _parseIntInRange(
      _downloadRetriesController.text,
      TransferStorageLimits.retriesMin,
      TransferStorageLimits.retriesMax,
    );
    final int? uploadThreads = _parseIntInRange(
      _uploadThreadsController.text,
      TransferStorageLimits.threadsMin,
      TransferStorageLimits.threadsMax,
    );
    final int? uploadChunk = _parseIntInRange(
      _uploadChunkController.text,
      TransferStorageLimits.uploadChunkMinMb,
      TransferStorageLimits.uploadChunkMaxMb,
    );
    final int? uploadRetries = _parseIntInRange(
      _uploadRetriesController.text,
      TransferStorageLimits.retriesMin,
      TransferStorageLimits.retriesMax,
    );
    final String? dirError = dir.isEmpty
        ? s.settingsTransferDownloadDirRequired
        : null;
    final String? downloadError = download == null || download <= 0
        ? s.settingsTransferDownloadConcurrencyInvalid
        : null;
    final String? uploadError = upload == null || upload <= 0
        ? s.settingsTransferUploadConcurrencyInvalid
        : null;
    final String? downloadThreadsError = downloadThreads == null
        ? s.settingsTransferDownloadThreadsInvalid
        : null;
    final String? downloadChunkError = downloadChunk == null
        ? s.settingsTransferDownloadChunkInvalid
        : null;
    final String? downloadRetriesError = downloadRetries == null
        ? s.settingsTransferDownloadRetriesInvalid
        : null;
    final String? uploadThreadsError = uploadThreads == null
        ? s.settingsTransferUploadThreadsInvalid
        : null;
    final String? uploadChunkError = uploadChunk == null
        ? s.settingsTransferUploadChunkInvalid
        : null;
    final String? uploadRetriesError = uploadRetries == null
        ? s.settingsTransferUploadRetriesInvalid
        : null;
    if (dirError != null ||
        downloadError != null ||
        uploadError != null ||
        downloadThreadsError != null ||
        downloadChunkError != null ||
        downloadRetriesError != null ||
        uploadThreadsError != null ||
        uploadChunkError != null ||
        uploadRetriesError != null) {
      setState(() {
        _dirError = dirError;
        _downloadError = downloadError;
        _uploadError = uploadError;
        _downloadThreadsError = downloadThreadsError;
        _downloadChunkError = downloadChunkError;
        _downloadRetriesError = downloadRetriesError;
        _uploadThreadsError = uploadThreadsError;
        _uploadChunkError = uploadChunkError;
        _uploadRetriesError = uploadRetriesError;
        _saveError = null;
      });
      return;
    }

    final TransferStorageConfig edited = baseline.copyWith(
      downloadDir: dir,
      downloadConflictStrategy: _downloadStrategy,
      uploadConflictStrategy: _uploadStrategy,
      downloadMaxConcurrentTasks: download!,
      uploadMaxConcurrentTasks: upload!,
      downloadMaxGlobalThreads: downloadThreads!,
      downloadChunkSizeMb: downloadChunk!,
      downloadMaxRetries: downloadRetries!,
      uploadMaxGlobalThreads: uploadThreads!,
      uploadChunkSizeMb: uploadChunk!,
      uploadMaxRetries: uploadRetries!,
      uploadSkipHiddenFiles: _uploadSkipHiddenFiles,
      uploadSkipRapidUpload: _uploadSkipRapidUpload,
    );
    setState(() {
      _saving = true;
      _saveError = null;
      _resetError = null;
      _dirError = null;
      _downloadError = null;
      _uploadError = null;
      _downloadThreadsError = null;
      _downloadChunkError = null;
      _downloadRetriesError = null;
      _uploadThreadsError = null;
      _uploadChunkError = null;
      _uploadRetriesError = null;
    });
    try {
      final ConfigSaveResult result = await widget.repository.save(edited);
      if (!mounted) return;
      final String message = result.message.trim().isNotEmpty
          ? result.message.trim()
          : s.settingsTransferSaved;
      setState(() {
        _saving = false;
        _applyBaseline(edited);
        _warning = result.valid ? null : result;
      });
      if (result.valid) {
        AppSnackBar.show(context, message);
      } else {
        AppSnackBar.show(context, s.settingsTransferSavedWithWarning);
      }
    } catch (error) {
      if (!mounted) return;
      final String message = _errorMessage(error, s);
      setState(() {
        _saving = false;
        _saveError = message;
      });
      AppSnackBar.show(context, message, isError: true);
    }
  }

  String _downloadStrategyLabel(AppStrings s, DownloadConflictStrategy value) {
    return switch (value) {
      DownloadConflictStrategy.overwrite => s.settingsStrategyOverwrite,
      DownloadConflictStrategy.skip => s.settingsStrategySkip,
      DownloadConflictStrategy.autoRename => s.settingsStrategyAutoRename,
    };
  }

  String _uploadStrategyLabel(AppStrings s, UploadConflictStrategy value) {
    return switch (value) {
      UploadConflictStrategy.smartDedupe => s.settingsStrategySmartDedupe,
      UploadConflictStrategy.autoRename => s.settingsStrategyAutoRename,
      UploadConflictStrategy.overwrite => s.settingsStrategyOverwrite,
    };
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool dark = context.isDark;
    return Container(
      key: const ValueKey<String>('settings-transfer-section'),
      padding: const EdgeInsets.all(AppSpacing.xl),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.xl),
        border: Border.all(color: palette.border),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: palette.shadow.withValues(alpha: dark ? 0.22 : 0.04),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            s.settingsTransferStorageDescription,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.5,
              color: palette.textSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          if (_loading)
            _LoadingState(
              key: const ValueKey<String>('settings-transfer-loading'),
            )
          else if (_loadError != null)
            _LoadErrorState(
              message: _loadError!,
              onRetry: () {
                unawaited(_load());
              },
            )
          else
            _buildForm(context, s, palette),
        ],
      ),
    );
  }

  Widget _buildForm(BuildContext context, AppStrings s, AppPalette palette) {
    final bool dirty = _dirty;
    // All inputs/buttons lock while saving, resetting or picking a folder;
    // only the Save button itself shows the saving spinner/label.
    final bool saving = _busy;
    final ConfigSaveResult? warning = _warning;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _buildDirectoryField(s, palette),
        const SizedBox(height: AppSpacing.lg),
        _buildDownloadGroup(s, palette),
        const SizedBox(height: AppSpacing.lg),
        _buildUploadGroup(s, palette),
        if (warning != null) ...<Widget>[
          const SizedBox(height: AppSpacing.lg),
          _WarningBanner(result: warning),
        ],
        if (_saveError != null) ...<Widget>[
          const SizedBox(height: AppSpacing.lg),
          Container(
            key: const ValueKey<String>('settings-transfer-save-error'),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _saveError!,
                    key: const ValueKey<String>(
                      'settings-transfer-save-error-text',
                    ),
                    style: TextStyle(
                      fontSize: 12.2,
                      height: 1.45,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (_resetError != null) ...<Widget>[
          const SizedBox(height: AppSpacing.lg),
          Container(
            key: const ValueKey<String>('settings-transfer-reset-error'),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _resetError!,
                    key: const ValueKey<String>(
                      'settings-transfer-reset-error-text',
                    ),
                    style: TextStyle(
                      fontSize: 12.2,
                      height: 1.45,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.lg),
        Row(
          children: <Widget>[
            if (dirty) ...<Widget>[
              Container(
                key: const ValueKey<String>(
                  'settings-transfer-dirty-indicator',
                ),
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: palette.warning,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  s.settingsTransferUnsaved,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: palette.warning,
                  ),
                ),
              ),
            ] else
              const Spacer(),
            TextButton.icon(
              key: const ValueKey<String>('settings-transfer-reload'),
              onPressed: saving
                  ? null
                  : () {
                      unawaited(_load());
                    },
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: Text(s.settingsTransferReload),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            OutlinedButton.icon(
              key: const ValueKey<String>('settings-reset-recommended'),
              style: OutlinedButton.styleFrom(foregroundColor: palette.warning),
              onPressed: saving
                  ? null
                  : () {
                      unawaited(_confirmResetToRecommended());
                    },
              icon: _resetting
                  ? SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: palette.warning,
                      ),
                    )
                  : const Icon(Icons.settings_backup_restore_rounded, size: 17),
              label: Text(
                _resetting
                    ? s.settingsTransferResettingRecommended
                    : s.settingsTransferResetRecommended,
              ),
            ),
            OutlinedButton(
              key: const ValueKey<String>('settings-transfer-revert'),
              onPressed: dirty && !saving ? _revert : null,
              child: Text(s.settingsTransferRevert),
            ),
            FilledButton(
              key: const ValueKey<String>('settings-transfer-save'),
              onPressed: dirty && !saving
                  ? () {
                      unawaited(_submit());
                    }
                  : null,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (_saving) ...<Widget>[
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
                  Text(
                    _saving ? s.settingsTransferSaving : s.settingsTransferSave,
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          s.settingsTransferPreserveNote,
          style: TextStyle(
            fontSize: 11.2,
            height: 1.45,
            color: palette.textTertiary,
          ),
        ),
      ],
    );
  }

  Widget _buildDirectoryField(AppStrings s, AppPalette palette) {
    final Widget field = TextField(
      key: const ValueKey<String>('settings-transfer-dir-field'),
      controller: _dirController,
      enabled: !_busy,
      onChanged: _onDirChanged,
      decoration: InputDecoration(
        labelText: s.settingsTransferDownloadDir,
        hintText: s.settingsTransferDownloadDirHint,
        errorText: _dirError,
        prefixIcon: const Icon(Icons.folder_outlined, size: 19),
      ),
    );
    if (widget.picker == null) return field;
    final Widget button = OutlinedButton.icon(
      key: const ValueKey<String>('settings-pick-download-dir'),
      onPressed: _busy || _loading
          ? null
          : () {
              unawaited(_pickDownloadDirectory());
            },
      icon: _picking
          ? SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: palette.primary,
              ),
            )
          : const Icon(Icons.folder_open_rounded, size: 18),
      label: Text(
        _picking
            ? s.settingsTransferPickingDirectory
            : s.settingsTransferPickDirectory,
      ),
    );
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        if (constraints.maxWidth >= 560) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(child: field),
              const SizedBox(width: 10),
              button,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            field,
            const SizedBox(height: 8),
            Align(alignment: Alignment.centerLeft, child: button),
          ],
        );
      },
    );
  }

  Widget _buildDownloadGroup(AppStrings s, AppPalette palette) {
    return _buildGroup(
      title: s.settingsTransferDownloadGroupTitle,
      icon: Icons.download_rounded,
      palette: palette,
      children: <Widget>[
        _FieldLabel(text: s.settingsTransferDownloadStrategy),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            for (final DownloadConflictStrategy value
                in DownloadConflictStrategy.values)
              ChoiceChip(
                key: ValueKey<String>(
                  'settings-transfer-download-strategy-${value.wireValue}',
                ),
                label: Text(_downloadStrategyLabel(s, value)),
                selected: _downloadStrategy == value,
                onSelected: _busy
                    ? null
                    : (_) => setState(() => _downloadStrategy = value),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        _buildFieldsGrid(<Widget>[
          _NumberField(
            fieldKey: const ValueKey<String>(
              'settings-transfer-download-concurrency-field',
            ),
            label: s.settingsTransferDownloadConcurrency,
            hint: s.settingsTransferConcurrencyHint,
            controller: _downloadController,
            enabled: !_busy,
            errorText: _downloadError,
            onChanged: _onNumberChanged,
          ),
          _NumberField(
            fieldKey: const ValueKey<String>(
              'settings-transfer-download-threads-field',
            ),
            label: s.settingsTransferDownloadThreads,
            hint: '',
            helperText: s.settingsTransferRangeThreads,
            controller: _downloadThreadsController,
            enabled: !_busy,
            errorText: _downloadThreadsError,
            onChanged: _onNumberChanged,
          ),
          _NumberField(
            fieldKey: const ValueKey<String>(
              'settings-transfer-download-chunk-size-field',
            ),
            label: s.settingsTransferDownloadChunkSize,
            hint: '',
            helperText: s.settingsTransferRangeDownloadChunk,
            controller: _downloadChunkController,
            enabled: !_busy,
            errorText: _downloadChunkError,
            onChanged: _onNumberChanged,
          ),
          _NumberField(
            fieldKey: const ValueKey<String>(
              'settings-transfer-download-retries-field',
            ),
            label: s.settingsTransferDownloadRetries,
            hint: '',
            helperText: s.settingsTransferRangeRetries,
            controller: _downloadRetriesController,
            enabled: !_busy,
            errorText: _downloadRetriesError,
            onChanged: _onNumberChanged,
          ),
        ]),
      ],
    );
  }

  Widget _buildUploadGroup(AppStrings s, AppPalette palette) {
    return _buildGroup(
      title: s.settingsTransferUploadGroupTitle,
      icon: Icons.upload_rounded,
      palette: palette,
      children: <Widget>[
        _FieldLabel(text: s.settingsTransferUploadStrategy),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            for (final UploadConflictStrategy value
                in UploadConflictStrategy.values)
              ChoiceChip(
                key: ValueKey<String>(
                  'settings-transfer-upload-strategy-${value.wireValue}',
                ),
                label: Text(_uploadStrategyLabel(s, value)),
                selected: _uploadStrategy == value,
                onSelected: _busy
                    ? null
                    : (_) => setState(() => _uploadStrategy = value),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        _buildFieldsGrid(<Widget>[
          _NumberField(
            fieldKey: const ValueKey<String>(
              'settings-transfer-upload-concurrency-field',
            ),
            label: s.settingsTransferUploadConcurrency,
            hint: s.settingsTransferConcurrencyHint,
            controller: _uploadController,
            enabled: !_busy,
            errorText: _uploadError,
            onChanged: _onNumberChanged,
          ),
          _NumberField(
            fieldKey: const ValueKey<String>(
              'settings-transfer-upload-threads-field',
            ),
            label: s.settingsTransferUploadThreads,
            hint: '',
            helperText: s.settingsTransferRangeThreads,
            controller: _uploadThreadsController,
            enabled: !_busy,
            errorText: _uploadThreadsError,
            onChanged: _onNumberChanged,
          ),
          _NumberField(
            fieldKey: const ValueKey<String>(
              'settings-transfer-upload-chunk-size-field',
            ),
            label: s.settingsTransferUploadChunkSize,
            hint: '',
            helperText: s.settingsTransferRangeUploadChunk,
            controller: _uploadChunkController,
            enabled: !_busy,
            errorText: _uploadChunkError,
            onChanged: _onNumberChanged,
          ),
          _NumberField(
            fieldKey: const ValueKey<String>(
              'settings-transfer-upload-retries-field',
            ),
            label: s.settingsTransferUploadRetries,
            hint: '',
            helperText: s.settingsTransferRangeRetries,
            controller: _uploadRetriesController,
            enabled: !_busy,
            errorText: _uploadRetriesError,
            onChanged: _onNumberChanged,
          ),
        ]),
        const SizedBox(height: AppSpacing.md),
        _buildUploadSwitchRow(
          switchKey: const ValueKey<String>(
            'settings-transfer-upload-skip-hidden-switch',
          ),
          title: s.settingsTransferSkipHiddenFiles,
          subtitle: s.settingsTransferSkipHiddenFilesHint,
          value: _uploadSkipHiddenFiles,
          onChanged: _onUploadSkipHiddenChanged,
          palette: palette,
        ),
        const SizedBox(height: 8),
        _buildUploadSwitchRow(
          switchKey: const ValueKey<String>(
            'settings-transfer-upload-skip-rapid-switch',
          ),
          title: s.settingsTransferSkipRapidUpload,
          subtitle: s.settingsTransferSkipRapidUploadHint,
          value: _uploadSkipRapidUpload,
          onChanged: _onUploadSkipRapidChanged,
          palette: palette,
        ),
      ],
    );
  }

  Widget _buildFieldsGrid(List<Widget> fields) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        const double gap = AppSpacing.md;
        final bool twoColumns = constraints.maxWidth >= 520;
        final double width = twoColumns
            ? (constraints.maxWidth - gap) / 2 - 0.5
            : constraints.maxWidth;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: <Widget>[
            for (final Widget field in fields)
              SizedBox(width: width, child: field),
          ],
        );
      },
    );
  }

  Widget _buildGroup({
    required String title,
    required IconData icon,
    required List<Widget> children,
    required AppPalette palette,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.surfaceSubtle.withValues(alpha: 0.48),
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(color: palette.border.withValues(alpha: 0.8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon, size: 17, color: palette.primary),
              const SizedBox(width: 7),
              Text(
                title,
                style: TextStyle(
                  fontSize: 13.2,
                  fontWeight: FontWeight.w800,
                  color: palette.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          ...children,
        ],
      ),
    );
  }

  Widget _buildUploadSwitchRow({
    required Key switchKey,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
    required AppPalette palette,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
      decoration: BoxDecoration(
        color: palette.surface.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: palette.border.withValues(alpha: 0.7)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 12.4,
                    fontWeight: FontWeight.w700,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 10.8,
                    height: 1.4,
                    color: palette.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Switch(
            key: switchKey,
            value: value,
            onChanged: _busy ? null : onChanged,
          ),
        ],
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Text(
      text,
      style: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
        color: palette.textPrimary,
      ),
    );
  }
}

class _NumberField extends StatelessWidget {
  const _NumberField({
    required this.fieldKey,
    required this.label,
    required this.hint,
    required this.controller,
    required this.enabled,
    required this.errorText,
    required this.onChanged,
    this.helperText,
  });

  final Key fieldKey;
  final String label;
  final String hint;
  final TextEditingController controller;
  final bool enabled;
  final String? errorText;
  final ValueChanged<String> onChanged;
  final String? helperText;

  @override
  Widget build(BuildContext context) {
    return TextField(
      key: fieldKey,
      controller: controller,
      enabled: enabled,
      keyboardType: const TextInputType.numberWithOptions(decimal: false),
      onChanged: onChanged,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint.isEmpty ? null : hint,
        helperText: helperText,
        helperMaxLines: 2,
        errorText: errorText,
        errorMaxLines: 3,
        prefixIcon: const Icon(Icons.tune_rounded, size: 19),
      ),
    );
  }
}

class _WarningBanner extends StatelessWidget {
  const _WarningBanner({required this.result});

  final ConfigSaveResult result;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final String message = result.validationMessage.trim().isNotEmpty
        ? result.validationMessage.trim()
        : s.settingsTransferPathWarningFallback;
    final String details = result.details?.trim() ?? '';
    return Container(
      key: const ValueKey<String>('settings-transfer-warning'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.warningSoft,
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: palette.warning.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.warning_amber_rounded, size: 19, color: palette.warning),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  s.settingsTransferWarningTitle,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  message,
                  key: const ValueKey<String>(
                    'settings-transfer-warning-message',
                  ),
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color: palette.textPrimary,
                  ),
                ),
                if (details.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 4),
                  Text(
                    '${s.settingsTransferDetails}: $details',
                    key: const ValueKey<String>(
                      'settings-transfer-warning-details',
                    ),
                    style: TextStyle(
                      fontSize: 11.2,
                      height: 1.4,
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LoadingState extends StatelessWidget {
  const _LoadingState({super.key});

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: palette.primary,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              s.settingsTransferLoading,
              style: TextStyle(fontSize: 12.5, color: palette.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

class _LoadErrorState extends StatelessWidget {
  const _LoadErrorState({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    return Container(
      key: const ValueKey<String>('settings-transfer-load-error'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.dangerSoft,
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.error_outline_rounded, size: 19, color: palette.danger),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  s.settingsTransferLoadFailed,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  message,
                  key: const ValueKey<String>(
                    'settings-transfer-load-error-text',
                  ),
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const ValueKey<String>('settings-transfer-retry'),
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: Text(s.settingsTransferRetry),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
