import 'dart:async';

import 'models.dart';

export 'models.dart' show OpenFolderCapability;

/// Host-level system integration used by transfer actions.
///
/// [getOpenFolderCapability] queries whether this host can reveal a local
/// file/folder in the system file manager. [openLocalFolder] asks the host to
/// reveal an existing local path (files are selected in their folder; folders
/// open directly). Neither method performs HTTP/network calls; Core errors
/// propagate as [CoreException] with original code/message/retryable/details.
abstract interface class SystemRepository {
  Future<OpenFolderCapability> getOpenFolderCapability();

  Future<void> openLocalFolder(String path);
}

/// In-memory/demo [SystemRepository].
///
/// Defaults to unsupported so demo mode and existing widget tests never show
/// the open-folder action or touch a real desktop file manager. Tests can set
/// [supported]/[reason], script [capabilityError]/[openError], hold calls with
/// [capabilityGate]/[openGate], or constrain accepted paths with
/// [existingPaths]. Every call is recorded (`capabilityCalls`, `openCalls`,
/// `openedPaths`); `path` is forwarded verbatim without trimming.
class FakeSystemRepository implements SystemRepository {
  FakeSystemRepository({
    this.supported = false,
    this.reason,
    this.capabilityError,
    this.openError,
    this.capabilityGate,
    this.openGate,
    this.existingPaths,
    this.latency = Duration.zero,
  });

  bool supported;
  String? reason;
  Object? capabilityError;
  Object? openError;
  Completer<void>? capabilityGate;
  Completer<void>? openGate;

  /// When non-null, [openLocalFolder] rejects blank paths with
  /// `invalid_argument`「路径不能为空」and paths not contained in this set
  /// with `not_found`「路径不存在: `<raw>`」. When null any path succeeds unless
  /// [openError] is scripted.
  Set<String>? existingPaths;

  Duration latency;

  int capabilityCalls = 0;
  int openCalls = 0;

  /// Raw paths passed to [openLocalFolder], in call order (including calls
  /// that later fail through [openError]/[existingPaths]).
  final List<String> openedPaths = <String>[];

  String? get lastOpenedPath =>
      openedPaths.isEmpty ? null : openedPaths.last;

  Future<void> _wait() async {
    if (latency > Duration.zero) await Future<void>.delayed(latency);
  }

  @override
  Future<OpenFolderCapability> getOpenFolderCapability() async {
    capabilityCalls++;
    await _wait();
    final Completer<void>? gate = capabilityGate;
    if (gate != null) await gate.future;
    final Object? error = capabilityError;
    if (error != null) throw error;
    return OpenFolderCapability(supported: supported, reason: reason);
  }

  @override
  Future<void> openLocalFolder(String path) async {
    openCalls++;
    openedPaths.add(path);
    await _wait();
    final Completer<void>? gate = openGate;
    if (gate != null) await gate.future;
    final Object? error = openError;
    if (error != null) throw error;
    final Set<String>? allowed = existingPaths;
    if (allowed != null) {
      if (path.trim().isEmpty) {
        throw const CoreException(
          code: 'invalid_argument',
          message: '路径不能为空',
          retryable: false,
        );
      }
      if (!allowed.contains(path)) {
        throw CoreException(
          code: 'not_found',
          message: '路径不存在: $path',
          retryable: false,
        );
      }
    }
  }
}
