import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models.dart';
import '../../data/providers.dart';
import 'transfers_controller.dart';

/// Poll interval for folder-upload scan status. Tests override this provider
/// with a short duration; the default mirrors Core's ~1s progress cadence.
final uploadScanPollIntervalProvider = Provider<Duration>(
  (Ref ref) => const Duration(seconds: 1),
);

/// Consecutive polling failures tolerated before polling stops and the card
/// shows an error with retry / cancel actions.
const int kUploadScanMaxConsecutiveFailures = 3;

/// Consecutive unknown future status strings tolerated before stopping.
const int kUploadScanMaxUnknownPolls = 3;

enum UploadScanPhase { scanning, completed, failed, cancelled, error }

/// One tracked folder-upload scan. Kept in memory only (never persisted).
class UploadScanItem {
  const UploadScanItem({
    required this.scanTaskId,
    required this.folderName,
    required this.remoteFolder,
    this.localFolder = '',
    this.phase = UploadScanPhase.scanning,
    this.rawStatus = 'scanning',
    this.scannedFiles = 0,
    this.createdTasks = 0,
    this.skippedDuplicates = 0,
    this.totalSize = 0,
    this.errorMessage,
    this.cancelling = false,
  });

  final String scanTaskId;
  final String folderName;
  final String remoteFolder;
  final String localFolder;
  final UploadScanPhase phase;

  /// Raw Core status string (or `cancelled` after local cancel success).
  final String rawStatus;
  final int scannedFiles;
  final int createdTasks;
  final int skippedDuplicates;
  final int totalSize;

  /// Visible polling/cancel error or transient polling warning.
  final String? errorMessage;
  final bool cancelling;

  bool get isScanning => phase == UploadScanPhase.scanning;
  bool get isTerminal => phase != UploadScanPhase.scanning;
  bool get canCancel =>
      phase == UploadScanPhase.scanning || phase == UploadScanPhase.error;
  bool get canRetry => phase == UploadScanPhase.error;
  bool get canDismiss => phase != UploadScanPhase.scanning && !cancelling;

  UploadScanItem copyWith({
    UploadScanPhase? phase,
    String? rawStatus,
    int? scannedFiles,
    int? createdTasks,
    int? skippedDuplicates,
    int? totalSize,
    String? errorMessage,
    bool clearError = false,
    bool? cancelling,
  }) {
    return UploadScanItem(
      scanTaskId: scanTaskId,
      folderName: folderName,
      remoteFolder: remoteFolder,
      localFolder: localFolder,
      phase: phase ?? this.phase,
      rawStatus: rawStatus ?? this.rawStatus,
      scannedFiles: scannedFiles ?? this.scannedFiles,
      createdTasks: createdTasks ?? this.createdTasks,
      skippedDuplicates: skippedDuplicates ?? this.skippedDuplicates,
      totalSize: totalSize ?? this.totalSize,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      cancelling: cancelling ?? this.cancelling,
    );
  }
}

/// Tracks folder-upload scans started from the Files page. Auto-disposed with
/// its last listener (Files page or Transfers upload tab); account switches
/// invalidate it explicitly in `AuthController`, and logout/unmount disposes it.
///
/// Polling is strictly sequential: a timer is only scheduled after the current
/// `getScanStatus` call completes. Known terminal statuses
/// (`completed`/`failed`/`cancelled`) stop immediately and refresh the upload
/// list. Unknown future statuses keep polling up to
/// [kUploadScanMaxUnknownPolls], and consecutive errors stop after
/// [kUploadScanMaxConsecutiveFailures] with a retry/cancelable error card.
final uploadScansProvider =
    NotifierProvider.autoDispose<UploadScanController, List<UploadScanItem>>(
      UploadScanController.new,
    );

class _ScanRuntime {
  Timer? timer;
  int consecutiveFailures = 0;
  int unknownResponses = 0;
}

class UploadScanController extends Notifier<List<UploadScanItem>> {
  final Map<String, _ScanRuntime> _runtime = <String, _ScanRuntime>{};
  bool _disposed = false;

  @override
  List<UploadScanItem> build() {
    // Rebuild (and cancel every timer) when the repository is invalidated on
    // account switch/login/logout.
    ref.watch(transfersRepositoryProvider);
    _disposed = false;
    _cancelAll();
    ref.onDispose(() {
      _disposed = true;
      _cancelAll();
    });
    return const <UploadScanItem>[];
  }

  void _cancelAll() {
    for (final _ScanRuntime runtime in _runtime.values) {
      runtime.timer?.cancel();
      runtime.timer = null;
    }
    _runtime.clear();
  }

  UploadScanItem? _item(String id) {
    for (final UploadScanItem item in state) {
      if (item.scanTaskId == id) return item;
    }
    return null;
  }

  void _replace(UploadScanItem item) {
    state = <UploadScanItem>[
      for (final UploadScanItem existing in state)
        if (existing.scanTaskId == item.scanTaskId) item else existing,
    ];
  }

  String _errorText(Object error) {
    if (error is CoreException && error.message.trim().isNotEmpty) {
      return error.message.trim();
    }
    return error.toString();
  }

  /// Starts tracking one successfully started folder scan. Each scan gets its
  /// own timer/state so multiple folders can be tracked concurrently.
  void startScan({
    required String scanTaskId,
    required String folderName,
    required String remoteFolder,
    String localFolder = '',
  }) {
    if (_disposed || !ref.mounted) return;
    final String id = scanTaskId.trim();
    if (id.isEmpty) return;
    final _ScanRuntime? previous = _runtime.remove(id);
    previous?.timer?.cancel();
    final UploadScanItem item = UploadScanItem(
      scanTaskId: id,
      folderName: folderName,
      remoteFolder: remoteFolder,
      localFolder: localFolder,
    );
    state = <UploadScanItem>[
      item,
      for (final UploadScanItem existing in state)
        if (existing.scanTaskId != id) existing,
    ];
    _runtime[id] = _ScanRuntime();
    unawaited(_poll(id));
  }

  void _schedule(_ScanRuntime runtime, String id) {
    runtime.timer?.cancel();
    runtime.timer = Timer(ref.read(uploadScanPollIntervalProvider), () {
      runtime.timer = null;
      unawaited(_poll(id));
    });
  }

  Future<void> _poll(String id) async {
    final _ScanRuntime? runtime = _runtime[id];
    final UploadScanItem? item = _item(id);
    if (_disposed || !ref.mounted || runtime == null || item == null) return;
    runtime.timer?.cancel();
    runtime.timer = null;
    try {
      final UploadScanStatus result = await ref
          .read(transfersRepositoryProvider)
          .getScanStatus(scanTaskId: id);
      if (_disposed ||
          !ref.mounted ||
          !identical(_runtime[id], runtime) ||
          _item(id) == null) {
        return;
      }
      runtime.consecutiveFailures = 0;
      final String status = result.normalizedStatus;
      final UploadScanItem updated = item.copyWith(
        rawStatus: result.status,
        scannedFiles: result.scannedFiles,
        createdTasks: result.createdTasks,
        skippedDuplicates: result.skippedDuplicates,
        totalSize: result.totalSize,
        clearError: true,
      );
      if (status == 'completed' ||
          status == 'failed' ||
          status == 'cancelled') {
        _runtime.remove(id);
        runtime.timer?.cancel();
        _replace(
          updated.copyWith(
            phase: switch (status) {
              'completed' => UploadScanPhase.completed,
              'cancelled' => UploadScanPhase.cancelled,
              _ => UploadScanPhase.failed,
            },
          ),
        );
        ref.invalidate(transferListProvider(TransferKind.upload));
        return;
      }
      if (status == 'scanning') {
        runtime.unknownResponses = 0;
        _replace(updated);
        _schedule(runtime, id);
        return;
      }
      // Unknown future status: non-terminal, but bounded.
      runtime.unknownResponses++;
      if (runtime.unknownResponses >= kUploadScanMaxUnknownPolls) {
        _runtime.remove(id);
        _replace(updated.copyWith(phase: UploadScanPhase.error));
        return;
      }
      _replace(updated);
      _schedule(runtime, id);
    } catch (error) {
      if (_disposed ||
          !ref.mounted ||
          !identical(_runtime[id], runtime) ||
          _item(id) == null) {
        return;
      }
      runtime.consecutiveFailures++;
      final String message = _errorText(error);
      final UploadScanItem? current = _item(id);
      if (current == null) return;
      if (runtime.consecutiveFailures >= kUploadScanMaxConsecutiveFailures) {
        _runtime.remove(id);
        runtime.timer?.cancel();
        _replace(
          current.copyWith(phase: UploadScanPhase.error, errorMessage: message),
        );
        return;
      }
      _replace(current.copyWith(errorMessage: message));
      _schedule(runtime, id);
    }
  }

  /// Restarts polling for a card stopped by polling failures or unknown status.
  void retryScan(String scanTaskId) {
    if (_disposed || !ref.mounted) return;
    final UploadScanItem? item = _item(scanTaskId);
    if (item == null ||
        item.phase != UploadScanPhase.error ||
        item.cancelling) {
      return;
    }
    final _ScanRuntime? old = _runtime.remove(scanTaskId);
    old?.timer?.cancel();
    _runtime[scanTaskId] = _ScanRuntime();
    _replace(item.copyWith(phase: UploadScanPhase.scanning, clearError: true));
    unawaited(_poll(scanTaskId));
  }

  /// Cancels a scan in Core. Success marks the card cancelled, stops polling
  /// immediately and refreshes the upload list. Failure rethrows (UI shows the
  /// Core message), keeps the card and leaves polling/cancel available.
  Future<void> cancelScan(String scanTaskId) async {
    final UploadScanItem? item = _item(scanTaskId);
    if (item == null || item.cancelling || !item.canCancel) return;
    _replace(item.copyWith(cancelling: true));
    try {
      await ref
          .read(transfersRepositoryProvider)
          .cancelScan(scanTaskId: scanTaskId);
      if (_disposed || !ref.mounted) return;
      final UploadScanItem? current = _item(scanTaskId);
      if (current == null) return;
      final _ScanRuntime? runtime = _runtime.remove(scanTaskId);
      runtime?.timer?.cancel();
      _replace(
        current.copyWith(
          phase: UploadScanPhase.cancelled,
          rawStatus: 'cancelled',
          cancelling: false,
          clearError: true,
        ),
      );
      ref.invalidate(transferListProvider(TransferKind.upload));
    } catch (error) {
      if (!_disposed && ref.mounted) {
        final UploadScanItem? current = _item(scanTaskId);
        if (current != null) {
          _replace(
            current.copyWith(
              cancelling: false,
              errorMessage: _errorText(error),
            ),
          );
        }
      }
      rethrow;
    }
  }

  /// Removes a finished/error card (manual close). Active scans cannot be
  /// dismissed without cancelling.
  void dismissScan(String scanTaskId) {
    final UploadScanItem? item = _item(scanTaskId);
    if (item == null ||
        item.cancelling ||
        item.phase == UploadScanPhase.scanning) {
      return;
    }
    final _ScanRuntime? runtime = _runtime.remove(scanTaskId);
    runtime?.timer?.cancel();
    state = <UploadScanItem>[
      for (final UploadScanItem existing in state)
        if (existing.scanTaskId != scanTaskId) existing,
    ];
  }
}
