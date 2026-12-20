import 'package:flutter/material.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models.dart';

/// Core wire values/defaults mirrored by the advanced create/edit form.
const String kBackupWatchDefaultDebounce = '3000';
const int kBackupWatchDebounceDefaultMs = 3000;
const int kBackupWatchDebounceMinMs = 100;
const int kBackupWatchDebounceMaxMs = 60000;

const String kBackupPollModeInterval = 'interval';
const String kBackupPollModeScheduled = 'scheduled';
const String kBackupPollModeDisabled = 'disabled';
const int kBackupPollDefaultIntervalMinutes = 30;
const int kBackupPollMaxIntervalMinutes = 4294967295;
const int kBackupPollDefaultScheduleHour = 3;
const int kBackupPollDefaultScheduleMinute = 30;

const String kBackupUploadSmartDedupe = 'smart_dedup';
const String kBackupUploadAutoRename = 'auto_rename';
const String kBackupUploadOverwrite = 'overwrite';
const List<String> kBackupUploadStrategies = <String>[
  kBackupUploadSmartDedupe,
  kBackupUploadAutoRename,
  kBackupUploadOverwrite,
];

const String kBackupDownloadOverwrite = 'overwrite';
const String kBackupDownloadSkip = 'skip';
const String kBackupDownloadAutoRename = 'auto_rename';
const List<String> kBackupDownloadStrategies = <String>[
  kBackupDownloadOverwrite,
  kBackupDownloadSkip,
  kBackupDownloadAutoRename,
];

const String kBackupSyncLocalWins = 'local_wins';
const String kBackupSyncRemoteWins = 'remote_wins';
const String kBackupSyncNewerWins = 'newer_wins';
const String kBackupSyncSkip = 'skip';
const List<String> kBackupSyncStrategies = <String>[
  kBackupSyncNewerWins,
  kBackupSyncLocalWins,
  kBackupSyncRemoteWins,
  kBackupSyncSkip,
];

const String kBackupSyncInitAutoDetect = 'auto_detect';
const String kBackupSyncInitAdoptBothSides = 'adopt_both_sides';
const List<String> kBackupSyncInitModes = <String>[
  kBackupSyncInitAutoDetect,
  kBackupSyncInitAdoptBothSides,
];

/// Largest signed 64-bit integer representable by the Dart VM/JSON bridge.
/// Core stores sizes as u64, but the Flutter client cannot round-trip values
/// above this without losing integer precision, so it is the client ceiling.
const int kBackupMaxClientFileSize = 9223372036854775807;

/// Splits extension/directory input on newline or comma, trims each item,
/// ignores blanks and removes duplicates keeping first-seen order. Values are
/// otherwise sent verbatim (no dot added/stripped, no case folding).
List<String> parseBackupFilterListInput(String text) {
  final List<String> result = <String>[];
  final Set<String> seen = <String>{};
  for (final String part in text.split(RegExp(r'[\n,]'))) {
    final String value = part.trim();
    if (value.isEmpty) continue;
    if (seen.add(value)) result.add(value);
  }
  return result;
}

/// Looks up a known strategy label, or a friendly unknown fallback.
String backupUploadStrategyLabel(String? wire, AppStrings s) {
  final String raw = (wire ?? '').trim();
  return switch (raw) {
    kBackupUploadSmartDedupe => s.backupUploadStrategySmartDedupe,
    kBackupUploadAutoRename => s.backupUploadStrategyAutoRename,
    kBackupUploadOverwrite => s.backupUploadStrategyOverwrite,
    _ => s.backupStrategyUnknownLabel(raw),
  };
}

String backupDownloadStrategyLabel(String? wire, AppStrings s) {
  final String raw = (wire ?? '').trim();
  return switch (raw) {
    kBackupDownloadOverwrite => s.backupDownloadStrategyOverwrite,
    kBackupDownloadSkip => s.backupDownloadStrategySkip,
    kBackupDownloadAutoRename => s.backupDownloadStrategyAutoRename,
    _ => s.backupStrategyUnknownLabel(raw),
  };
}

String backupSyncStrategyLabel(String? wire, AppStrings s) {
  final String raw = (wire ?? '').trim();
  return switch (raw) {
    kBackupSyncNewerWins => s.backupSyncStrategyNewerWins,
    kBackupSyncLocalWins => s.backupSyncStrategyLocalWins,
    kBackupSyncRemoteWins => s.backupSyncStrategyRemoteWins,
    kBackupSyncSkip => s.backupSyncStrategySkip,
    _ => s.backupStrategyUnknownLabel(raw),
  };
}

String backupSyncInitLabel(String? wire, AppStrings s) {
  final String raw = (wire ?? '').trim();
  return switch (raw) {
    kBackupSyncInitAutoDetect => s.backupSyncInitAutoDetect,
    kBackupSyncInitAdoptBothSides => s.backupSyncInitAdoptBothSides,
    _ => s.backupStrategyUnknownLabel(raw),
  };
}

/// Card summary for watch (enabled + debounce). Download always reports
/// unsupported watching regardless of any legacy stored value.
String backupWatchSummary(BackupConfig config, AppStrings s) {
  if (config.direction == BackupDirection.download) {
    return s.backupSummaryWatchUnsupported;
  }
  final String state = config.watchEnabled
      ? s.backupSummaryWatchOn
      : s.backupSummaryWatchOff;
  return '$state · ${s.backupSummaryWatchDebounce(config.watchDebounceMs)}';
}

String backupPollSummary(BackupConfig config, AppStrings s) {
  final String mode = config.pollMode.trim().toLowerCase();
  if (mode == kBackupPollModeDisabled) return s.backupSummaryPollDisabled;
  if (!config.pollEnabled) {
    return s.backupSummaryPollOff(
      mode.isEmpty ? kBackupPollModeInterval : config.pollMode.trim(),
    );
  }
  switch (mode) {
    case kBackupPollModeInterval:
      return s.backupSummaryPollInterval(config.pollIntervalMinutes);
    case kBackupPollModeScheduled:
      final int hour = config.pollScheduleHour ?? kBackupPollDefaultScheduleHour;
      final int minute =
          config.pollScheduleMinute ?? kBackupPollDefaultScheduleMinute;
      final String time =
          '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
      return s.backupSummaryPollScheduled(time);
    case kBackupPollModeDisabled:
      return s.backupSummaryPollDisabled;
    default:
      return s.backupSummaryPollUnknown(config.pollMode);
  }
}

String backupFilterSummary(BackupConfig config, AppStrings s) {
  final int rules =
      config.filterIncludeExtensions.length +
      config.filterExcludeExtensions.length +
      config.filterExcludeDirectories.length;
  final int min = config.minFileSizeBytes;
  final int max = config.maxFileSizeBytes;
  final String size;
  if (min <= 0 && max <= 0) {
    size = s.backupSummaryFilterUnlimited;
  } else if (max <= 0) {
    size = s.backupSummaryFilterAtLeast(min);
  } else if (min <= 0) {
    size = s.backupSummaryFilterAtMost(max);
  } else {
    size = s.backupSummaryFilterRange(min, max);
  }
  return s.backupSummaryFilter(rules, size);
}

String backupStrategySummary(BackupConfig config, AppStrings s) {
  switch (config.direction) {
    case BackupDirection.upload:
      final String stored = (config.uploadConflictStrategy ?? '').trim();
      final String raw = stored.isEmpty ? kBackupUploadSmartDedupe : stored;
      if (!kBackupUploadStrategies.contains(raw)) {
        return s.backupSummaryStrategyUnknown(raw);
      }
      return s.backupSummaryUploadStrategy(
        backupUploadStrategyLabel(raw, s),
      );
    case BackupDirection.download:
      final String stored = (config.downloadConflictStrategy ?? '').trim();
      final String raw = stored.isEmpty ? kBackupDownloadOverwrite : stored;
      if (!kBackupDownloadStrategies.contains(raw)) {
        return s.backupSummaryStrategyUnknown(raw);
      }
      return s.backupSummaryDownloadStrategy(
        backupDownloadStrategyLabel(raw, s),
      );
    case BackupDirection.sync:
      final String storedSync = (config.syncConflictStrategy ?? '').trim();
      final String storedInit = (config.syncInitMode ?? '').trim();
      final String raw = storedSync.isEmpty
          ? kBackupSyncNewerWins
          : storedSync;
      final String init = storedInit.isEmpty
          ? kBackupSyncInitAutoDetect
          : storedInit;
      if (!kBackupSyncStrategies.contains(raw) ||
          !kBackupSyncInitModes.contains(init)) {
        return s.backupSummaryStrategyUnknown(storedSync.isEmpty ? storedInit : storedSync);
      }
      return s.backupSummarySyncStrategy(
        backupSyncStrategyLabel(raw, s),
        backupSyncInitLabel(init, s),
      );
    case BackupDirection.unknown:
      return s.backupSummaryStrategyUnknown(config.rawDirection);
  }
}

/// Shared advanced options draft used by create and edit backup dialogs.
/// Owns all advanced TextEditingControllers and advanced selection state.
/// Editing only emits a group/patch field when it was actually changed.
class BackupAdvancedDraft extends ChangeNotifier {
  BackupAdvancedDraft._({
    required this.editMode,
    required BackupConfig? original,
    required bool initiallyExpanded,
  }) : _expanded = initiallyExpanded {
    final BackupConfig? c = original;
    _direction = c?.direction ?? BackupDirection.upload;

    // Raw nested extras for forward-compatible round-tripping when a group is
    // edited; create starts with no extras.
    _watchRawExtras = _rawMapExtras(c, 'watch_config');
    _pollRawExtras = _rawMapExtras(c, 'poll_config');
    _filterRawExtras = _rawMapExtras(c, 'filter_config');

    // Watch: Core defaults enabled=true / 3000ms. Download is forced off.
    _initialWatchRawEnabled = c?.watchEnabled ?? true;
    _watchEnabled = _initialWatchRawEnabled;
    final String debounceText = c == null
        ? kBackupWatchDefaultDebounce
        : c.watchDebounceMs.toString();
    _initialDebounceText = debounceText;
    debounceController = TextEditingController(text: debounceText);

    // Poll: normalize unknown/malformed originals to safe display defaults and
    // remember the abnormal state for an explanatory note.
    final String rawMode = (c?.pollMode ?? kBackupPollModeInterval)
        .trim()
        .toLowerCase();
    bool abnormal = false;
    String displayMode;
    if (rawMode == kBackupPollModeInterval ||
        rawMode == kBackupPollModeScheduled ||
        rawMode == kBackupPollModeDisabled) {
      displayMode = rawMode;
    } else {
      displayMode = kBackupPollModeInterval;
      abnormal = true;
    }
    bool displayEnabled = c?.pollEnabled ?? true;
    if (displayMode == kBackupPollModeDisabled) displayEnabled = false;

    final int? rawInterval = c?.pollIntervalMinutes;
    final bool intervalValid =
        rawInterval != null &&
        rawInterval >= 1 &&
        rawInterval <= kBackupPollMaxIntervalMinutes;
    final String intervalText = intervalValid
        ? rawInterval.toString()
        : kBackupPollDefaultIntervalMinutes.toString();
    if (c != null && displayMode == kBackupPollModeInterval && !intervalValid) {
      abnormal = true;
    }

    final int? rawHour = c?.pollScheduleHour;
    final int? rawMinute = c?.pollScheduleMinute;
    final bool hourValid = rawHour != null && rawHour >= 0 && rawHour <= 23;
    final bool minuteValid =
        rawMinute != null && rawMinute >= 0 && rawMinute <= 59;
    final String hourText = hourValid
        ? rawHour.toString()
        : kBackupPollDefaultScheduleHour.toString();
    final String minuteText = minuteValid
        ? rawMinute.toString()
        : kBackupPollDefaultScheduleMinute.toString();
    if (c != null &&
        displayMode == kBackupPollModeScheduled &&
        (!hourValid || !minuteValid)) {
      abnormal = true;
    }
    _pollAbnormalOriginal = abnormal;
    _pollEnabled = displayEnabled;
    _initialPollEnabled = displayEnabled;
    _pollMode = displayMode;
    _initialPollMode = displayMode;
    _initialPollIntervalText = intervalText;
    _initialPollHourText = hourText;
    _initialPollMinuteText = minuteText;
    pollIntervalController = TextEditingController(text: intervalText);
    pollHourController = TextEditingController(text: hourText);
    pollMinuteController = TextEditingController(text: minuteText);

    // Filters: preserve original item spellings one per line for prefill.
    String joinList(List<String> values) => values.join('\n');
    _initialIncludeExtensionsText = joinList(
      c?.filterIncludeExtensions ?? const <String>[],
    );
    _initialExcludeExtensionsText = joinList(
      c?.filterExcludeExtensions ?? const <String>[],
    );
    _initialExcludeDirectoriesText = joinList(
      c?.filterExcludeDirectories ?? const <String>[],
    );
    _initialMaxSizeText = (c?.maxFileSizeBytes ?? 0).toString();
    _initialMinSizeText = (c?.minFileSizeBytes ?? 0).toString();
    includeExtensionsController = TextEditingController(
      text: _initialIncludeExtensionsText,
    );
    excludeExtensionsController = TextEditingController(
      text: _initialExcludeExtensionsText,
    );
    excludeDirectoriesController = TextEditingController(
      text: _initialExcludeDirectoriesText,
    );
    maxSizeController = TextEditingController(text: _initialMaxSizeText);
    minSizeController = TextEditingController(text: _initialMinSizeText);

    // Direction-relevant strategy selections. Missing values display Core's
    // default without becoming dirty; unknown raw values select no chip and
    // show an explanatory note.
    _initUpload(c?.uploadConflictStrategy);
    _initDownload(c?.downloadConflictStrategy);
    _initSync(c?.syncConflictStrategy);
    _initSyncInit(c?.syncInitMode);

    debounceController.addListener(_onAnyChanged);
    pollIntervalController.addListener(_onAnyChanged);
    pollHourController.addListener(_onAnyChanged);
    pollMinuteController.addListener(_onAnyChanged);
    includeExtensionsController.addListener(_onAnyChanged);
    excludeExtensionsController.addListener(_onAnyChanged);
    excludeDirectoriesController.addListener(_onAnyChanged);
    maxSizeController.addListener(_onAnyChanged);
    minSizeController.addListener(_onAnyChanged);
  }

  factory BackupAdvancedDraft.create() {
    return BackupAdvancedDraft._(
      editMode: false,
      original: null,
      initiallyExpanded: false,
    );
  }

  factory BackupAdvancedDraft.edit(BackupConfig config) {
    return BackupAdvancedDraft._(
      editMode: true,
      original: config,
      // Edit shows prefilled advanced fields immediately; users can collapse.
      initiallyExpanded: true,
    );
  }

  static Map<String, dynamic> _rawMapExtras(
    BackupConfig? config,
    String key,
  ) {
    if (config == null) return <String, dynamic>{};
    final Object? nested = config.rawMap[key];
    if (nested is Map) {
      return Map<String, dynamic>.from(nested);
    }
    return <String, dynamic>{};
  }

  final bool editMode;

  late BackupDirection _direction;
  bool _expanded;
  bool _disposed = false;

  late final Map<String, dynamic> _watchRawExtras;
  late final Map<String, dynamic> _pollRawExtras;
  late final Map<String, dynamic> _filterRawExtras;

  // Watch
  late final TextEditingController debounceController;
  late bool _initialWatchRawEnabled;
  late bool _watchEnabled;
  late String _initialDebounceText;

  // Poll
  late final TextEditingController pollIntervalController;
  late final TextEditingController pollHourController;
  late final TextEditingController pollMinuteController;
  late bool _initialPollEnabled;
  late bool _pollEnabled;
  late String _initialPollMode;
  late String _pollMode;
  late String _initialPollIntervalText;
  late String _initialPollHourText;
  late String _initialPollMinuteText;
  late bool _pollAbnormalOriginal;

  // Filter
  late final TextEditingController includeExtensionsController;
  late final TextEditingController excludeExtensionsController;
  late final TextEditingController excludeDirectoriesController;
  late final TextEditingController maxSizeController;
  late final TextEditingController minSizeController;
  late String _initialIncludeExtensionsText;
  late String _initialExcludeExtensionsText;
  late String _initialExcludeDirectoriesText;
  late String _initialMaxSizeText;
  late String _initialMinSizeText;

  // Strategies
  String? _uploadSelection;
  String? _initialUploadSelection;
  bool _uploadMissing = false;
  String? _uploadUnknownRaw;

  String? _downloadSelection;
  String? _initialDownloadSelection;
  bool _downloadMissing = false;
  String? _downloadUnknownRaw;

  String? _syncSelection;
  String? _initialSyncSelection;
  bool _syncMissing = false;
  String? _syncUnknownRaw;

  String? _syncInitSelection;
  String? _initialSyncInitSelection;
  bool _syncInitMissing = false;
  String? _syncInitUnknownRaw;

  void _initUpload(String? rawValue) {
    final String raw = (rawValue ?? '').trim();
    if (!editMode) {
      _uploadSelection = kBackupUploadSmartDedupe;
      _initialUploadSelection = kBackupUploadSmartDedupe;
      return;
    }
    if (raw.isEmpty) {
      _uploadSelection = kBackupUploadSmartDedupe;
      _initialUploadSelection = kBackupUploadSmartDedupe;
      _uploadMissing = true;
    } else if (kBackupUploadStrategies.contains(raw)) {
      _uploadSelection = raw;
      _initialUploadSelection = raw;
    } else {
      _uploadSelection = null;
      _initialUploadSelection = null;
      _uploadUnknownRaw = raw;
    }
  }

  void _initDownload(String? rawValue) {
    final String raw = (rawValue ?? '').trim();
    if (!editMode) {
      _downloadSelection = kBackupDownloadOverwrite;
      _initialDownloadSelection = kBackupDownloadOverwrite;
      return;
    }
    if (raw.isEmpty) {
      _downloadSelection = kBackupDownloadOverwrite;
      _initialDownloadSelection = kBackupDownloadOverwrite;
      _downloadMissing = true;
    } else if (kBackupDownloadStrategies.contains(raw)) {
      _downloadSelection = raw;
      _initialDownloadSelection = raw;
    } else {
      _downloadSelection = null;
      _initialDownloadSelection = null;
      _downloadUnknownRaw = raw;
    }
  }

  void _initSync(String? rawValue) {
    final String raw = (rawValue ?? '').trim();
    if (!editMode) {
      _syncSelection = kBackupSyncNewerWins;
      _initialSyncSelection = kBackupSyncNewerWins;
      return;
    }
    if (raw.isEmpty) {
      _syncSelection = kBackupSyncNewerWins;
      _initialSyncSelection = kBackupSyncNewerWins;
      _syncMissing = true;
    } else if (kBackupSyncStrategies.contains(raw)) {
      _syncSelection = raw;
      _initialSyncSelection = raw;
    } else {
      _syncSelection = null;
      _initialSyncSelection = null;
      _syncUnknownRaw = raw;
    }
  }

  void _initSyncInit(String? rawValue) {
    final String raw = (rawValue ?? '').trim();
    if (!editMode) {
      _syncInitSelection = kBackupSyncInitAutoDetect;
      _initialSyncInitSelection = kBackupSyncInitAutoDetect;
      return;
    }
    if (raw.isEmpty) {
      _syncInitSelection = kBackupSyncInitAutoDetect;
      _initialSyncInitSelection = kBackupSyncInitAutoDetect;
      _syncInitMissing = true;
    } else if (kBackupSyncInitModes.contains(raw)) {
      _syncInitSelection = raw;
      _initialSyncInitSelection = raw;
    } else {
      _syncInitSelection = null;
      _initialSyncInitSelection = null;
      _syncInitUnknownRaw = raw;
    }
  }

  BackupDirection get direction => _direction;
  bool get isDownload => _direction == BackupDirection.download;
  bool get expanded => _expanded;

  bool get watchEnabledEffective => isDownload ? false : _watchEnabled;
  bool get pollEnabled => _pollEnabled;
  String get pollMode => _pollMode;
  bool get pollAbnormalOriginal => _pollAbnormalOriginal;

  String? get uploadSelection => _uploadSelection;
  String? get downloadSelection => _downloadSelection;
  String? get syncSelection => _syncSelection;
  String? get syncInitSelection => _syncInitSelection;

  // Original missing/unknown notes disappear once the user actively selects a
  // replacement chip (the original Core value is still preserved when the
  // selection is left untouched).
  bool get uploadMissingOriginal =>
      editMode && _uploadMissing && _uploadSelection == _initialUploadSelection;
  bool get downloadMissingOriginal =>
      editMode &&
      _downloadMissing &&
      _downloadSelection == _initialDownloadSelection;
  bool get syncMissingOriginal =>
      editMode && _syncMissing && _syncSelection == _initialSyncSelection;
  bool get syncInitMissingOriginal =>
      editMode &&
      _syncInitMissing &&
      _syncInitSelection == _initialSyncInitSelection;
  String? get uploadUnknownOriginal =>
      editMode && _uploadSelection == null ? _uploadUnknownRaw : null;
  String? get downloadUnknownOriginal =>
      editMode && _downloadSelection == null ? _downloadUnknownRaw : null;
  String? get syncUnknownOriginal =>
      editMode && _syncSelection == null ? _syncUnknownRaw : null;
  String? get syncInitUnknownOriginal =>
      editMode && _syncInitSelection == null ? _syncInitUnknownRaw : null;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _onAnyChanged() {
    _notify();
  }

  void toggleExpanded() {
    if (_disposed) return;
    _expanded = !_expanded;
    _notify();
  }

  void expand() {
    if (_disposed || _expanded) return;
    _expanded = true;
    _notify();
  }

  void setDirection(BackupDirection next) {
    if (!editMode && next != _direction && next.isKnown) {
      // Reset selections that belong only to the direction being left; the
      // new direction starts from its Core-aligned defaults and unrelated
      // fields are never rendered or submitted.
      switch (_direction) {
        case BackupDirection.upload:
          _uploadSelection = kBackupUploadSmartDedupe;
        case BackupDirection.download:
          _downloadSelection = kBackupDownloadOverwrite;
        case BackupDirection.sync:
          _syncSelection = kBackupSyncNewerWins;
          _syncInitSelection = kBackupSyncInitAutoDetect;
        case BackupDirection.unknown:
          break;
      }
      _direction = next;
      _notify();
    }
  }

  void setWatchEnabled(bool value) {
    if (isDownload) return;
    if (_watchEnabled == value) return;
    _watchEnabled = value;
    _notify();
  }

  void setPollEnabled(bool value) {
    final String nextMode = _pollMode == kBackupPollModeDisabled && value
        ? kBackupPollModeInterval
        : _pollMode;
    if (_pollEnabled == value && nextMode == _pollMode) return;
    _pollEnabled = value;
    _pollMode = nextMode;
    _notify();
  }

  void setPollMode(String mode) {
    if (mode != kBackupPollModeInterval &&
        mode != kBackupPollModeScheduled &&
        mode != kBackupPollModeDisabled) {
      return;
    }
    if (_pollMode == mode) return;
    final bool wasDisabled = _pollMode == kBackupPollModeDisabled;
    _pollMode = mode;
    if (mode == kBackupPollModeDisabled) {
      _pollEnabled = false;
    } else if (wasDisabled) {
      // Leaving Disabled implicitly enables polling.
      _pollEnabled = true;
    }
    _notify();
  }

  void setUploadStrategy(String wire) {
    if (!kBackupUploadStrategies.contains(wire)) return;
    if (_uploadSelection == wire) return;
    _uploadSelection = wire;
    _notify();
  }

  void setDownloadStrategy(String wire) {
    if (!kBackupDownloadStrategies.contains(wire)) return;
    if (_downloadSelection == wire) return;
    _downloadSelection = wire;
    _notify();
  }

  void setSyncStrategy(String wire) {
    if (!kBackupSyncStrategies.contains(wire)) return;
    if (_syncSelection == wire) return;
    _syncSelection = wire;
    _notify();
  }

  void setSyncInitMode(String wire) {
    if (!kBackupSyncInitModes.contains(wire)) return;
    if (_syncInitSelection == wire) return;
    _syncInitSelection = wire;
    _notify();
  }

  // ---------------------------------------------------------------------------
  // Validation (client-side conservative guards)
  // ---------------------------------------------------------------------------

  BigInt? _parseBigInt(String raw) {
    final String text = raw.trim();
    if (text.isEmpty) return null;
    final int? small = int.tryParse(text);
    if (small != null) return BigInt.from(small);
    return BigInt.tryParse(text);
  }

  String? watchDebounceError(AppStrings s) {
    final String raw = debounceController.text.trim();
    final int? parsed = int.tryParse(raw);
    if (parsed == null ||
        parsed < kBackupWatchDebounceMinMs ||
        parsed > kBackupWatchDebounceMaxMs) {
      return s.backupWatchDebounceInvalid;
    }
    return null;
  }

  String? pollIntervalError(AppStrings s) {
    if (_pollMode != kBackupPollModeInterval) return null;
    final BigInt? parsed = _parseBigInt(pollIntervalController.text);
    if (parsed == null || parsed <= BigInt.zero) {
      return s.backupPollIntervalInvalid;
    }
    if (parsed > BigInt.from(kBackupPollMaxIntervalMinutes)) {
      return s.backupPollIntervalTooLarge;
    }
    return null;
  }

  String? pollHourError(AppStrings s) {
    if (_pollMode != kBackupPollModeScheduled) return null;
    final int? value = int.tryParse(pollHourController.text.trim());
    if (value == null || value < 0 || value > 23) {
      return s.backupPollScheduledHourInvalid;
    }
    return null;
  }

  String? pollMinuteError(AppStrings s) {
    if (_pollMode != kBackupPollModeScheduled) return null;
    final int? value = int.tryParse(pollMinuteController.text.trim());
    if (value == null || value < 0 || value > 59) {
      return s.backupPollScheduledMinuteInvalid;
    }
    return null;
  }

  String? _fileSizeError(String raw, AppStrings s) {
    final BigInt? parsed = _parseBigInt(raw);
    if (parsed == null || parsed < BigInt.zero) {
      return s.backupFilterSizeInvalid;
    }
    if (parsed > BigInt.from(kBackupMaxClientFileSize)) {
      return s.backupFilterSizeTooLarge;
    }
    return null;
  }

  String? maxFileSizeError(AppStrings s) =>
      _fileSizeError(maxSizeController.text, s);

  String? minFileSizeError(AppStrings s) =>
      _fileSizeError(minSizeController.text, s);

  String? filterSizeError(AppStrings s) =>
      maxFileSizeError(s) ?? minFileSizeError(s);

  bool get _maxBelowMin {
    final BigInt? max = _parseBigInt(maxSizeController.text);
    final BigInt? min = _parseBigInt(minSizeController.text);
    if (max == null || min == null) return false;
    return max > BigInt.zero && max < min;
  }

  /// Non-blocking warning (Core accepts this combination but no file passes).
  String? filterSizeConflictWarning(AppStrings s) =>
      _maxBelowMin ? s.backupFilterSizeConflictWarning : null;

  // ---------------------------------------------------------------------------
  // Dirty tracking / visibility of client validation errors (edit)
  // ---------------------------------------------------------------------------

  bool get watchDirty {
    if (!editMode) return true;
    final bool initialEffective = isDownload
        ? false
        : _initialWatchRawEnabled;
    return watchEnabledEffective != initialEffective ||
        debounceController.text.trim() != _initialDebounceText;
  }

  bool get pollDirty {
    if (!editMode) return true;
    return _pollMode != _initialPollMode ||
        _pollEnabled != _initialPollEnabled ||
        pollIntervalController.text.trim() != _initialPollIntervalText ||
        pollHourController.text.trim() != _initialPollHourText ||
        pollMinuteController.text.trim() != _initialPollMinuteText;
  }

  bool get filterDirty {
    if (!editMode) return true;
    return includeExtensionsController.text != _initialIncludeExtensionsText ||
        excludeExtensionsController.text != _initialExcludeExtensionsText ||
        excludeDirectoriesController.text !=
            _initialExcludeDirectoriesText ||
        maxSizeController.text.trim() != _initialMaxSizeText ||
        minSizeController.text.trim() != _initialMinSizeText;
  }

  String? watchVisibleError(AppStrings s) =>
      watchDirty ? watchDebounceError(s) : null;

  String? pollIntervalVisibleError(AppStrings s) =>
      pollDirty ? pollIntervalError(s) : null;

  String? pollHourVisibleError(AppStrings s) =>
      pollDirty ? pollHourError(s) : null;

  String? pollMinuteVisibleError(AppStrings s) =>
      pollDirty ? pollMinuteError(s) : null;

  String? maxSizeVisibleError(AppStrings s) =>
      filterDirty ? maxFileSizeError(s) : null;

  String? minSizeVisibleError(AppStrings s) =>
      filterDirty ? minFileSizeError(s) : null;

  bool hasBlockingError(AppStrings s) {
    if (watchDirty && watchDebounceError(s) != null) return true;
    if (pollDirty &&
        (pollIntervalError(s) != null ||
            pollHourError(s) != null ||
            pollMinuteError(s) != null)) {
      return true;
    }
    if (filterDirty && filterSizeError(s) != null) return true;
    return false;
  }

  bool get _uploadChanged =>
      editMode && _uploadSelection != _initialUploadSelection;
  bool get _downloadChanged =>
      editMode && _downloadSelection != _initialDownloadSelection;
  bool get _syncChanged =>
      editMode && _syncSelection != _initialSyncSelection;
  bool get _syncInitChanged =>
      editMode && _syncInitSelection != _initialSyncInitSelection;

  bool get hasStrategyChanges {
    if (!editMode) return false;
    return switch (_direction) {
      BackupDirection.upload => _uploadChanged,
      BackupDirection.download => _downloadChanged,
      BackupDirection.sync => _syncChanged || _syncInitChanged,
      BackupDirection.unknown => false,
    };
  }

  bool get hasChanges =>
      watchDirty || pollDirty || filterDirty || hasStrategyChanges;

  // ---------------------------------------------------------------------------
  // JSON builders (full groups; known keys overwrite preserved raw extras)
  // ---------------------------------------------------------------------------

  int? get _validWatchDebounce =>
      int.tryParse(debounceController.text.trim());

  Map<String, dynamic> buildWatchConfig() {
    final int debounce = _validWatchDebounce ?? kBackupWatchDebounceDefaultMs;
    return <String, dynamic>{
      ..._watchRawExtras,
      'enabled': watchEnabledEffective,
      'debounce_ms': debounce,
    };
  }

  int? _validPollInterval() {
    final BigInt? parsed = _parseBigInt(pollIntervalController.text);
    if (parsed == null ||
        parsed <= BigInt.zero ||
        parsed > BigInt.from(kBackupPollMaxIntervalMinutes)) {
      return null;
    }
    return parsed.toInt();
  }

  int? _validPollHour() {
    final int? value = int.tryParse(pollHourController.text.trim());
    return value != null && value >= 0 && value <= 23 ? value : null;
  }

  int? _validPollMinute() {
    final int? value = int.tryParse(pollMinuteController.text.trim());
    return value != null && value >= 0 && value <= 59 ? value : null;
  }

  Map<String, dynamic> buildPollConfig() {
    final int interval =
        _validPollInterval() ?? kBackupPollDefaultIntervalMinutes;
    final bool scheduled = _pollMode == kBackupPollModeScheduled;
    final int? hour = scheduled
        ? (_validPollHour() ?? kBackupPollDefaultScheduleHour)
        : null;
    final int? minute = scheduled
        ? (_validPollMinute() ?? kBackupPollDefaultScheduleMinute)
        : null;
    return <String, dynamic>{
      ..._pollRawExtras,
      'enabled': _pollMode == kBackupPollModeDisabled ? false : _pollEnabled,
      'mode': _pollMode,
      'interval_minutes': interval,
      'schedule_hour': hour,
      'schedule_minute': minute,
    };
  }

  BigInt? _validFileSize(String raw) {
    final BigInt? parsed = _parseBigInt(raw);
    if (parsed == null ||
        parsed < BigInt.zero ||
        parsed > BigInt.from(kBackupMaxClientFileSize)) {
      return null;
    }
    return parsed;
  }

  Map<String, dynamic> buildFilterConfig() {
    final BigInt? max = _validFileSize(maxSizeController.text);
    final BigInt? min = _validFileSize(minSizeController.text);
    return <String, dynamic>{
      ..._filterRawExtras,
      'include_extensions': List<String>.unmodifiable(
        parseBackupFilterListInput(includeExtensionsController.text),
      ),
      'exclude_extensions': List<String>.unmodifiable(
        parseBackupFilterListInput(excludeExtensionsController.text),
      ),
      'exclude_directories': List<String>.unmodifiable(
        parseBackupFilterListInput(excludeDirectoriesController.text),
      ),
      'max_file_size': (max ?? BigInt.zero).toInt(),
      'min_file_size': (min ?? BigInt.zero).toInt(),
    };
  }

  // Create always sends complete groups and only direction-relevant strategy.
  String get createUploadConflictStrategy =>
      _uploadSelection ?? kBackupUploadSmartDedupe;
  String get createDownloadConflictStrategy =>
      _downloadSelection ?? kBackupDownloadOverwrite;
  String get createSyncConflictStrategy =>
      _syncSelection ?? kBackupSyncNewerWins;
  String get createSyncInitMode =>
      _syncInitSelection ?? kBackupSyncInitAutoDetect;

  // Edit patch fields: only changed direction-relevant groups/strategies.
  Map<String, dynamic>? get watchPatch =>
      watchDirty ? buildWatchConfig() : null;
  Map<String, dynamic>? get pollPatch =>
      pollDirty ? buildPollConfig() : null;
  Map<String, dynamic>? get filterPatch =>
      filterDirty ? buildFilterConfig() : null;

  String? get uploadStrategyPatch =>
      _direction == BackupDirection.upload && _uploadChanged
      ? _uploadSelection
      : null;
  String? get downloadStrategyPatch =>
      _direction == BackupDirection.download && _downloadChanged
      ? _downloadSelection
      : null;
  String? get syncStrategyPatch =>
      _direction == BackupDirection.sync && _syncChanged
      ? _syncSelection
      : null;
  String? get syncInitModePatch =>
      _direction == BackupDirection.sync && _syncInitChanged
      ? _syncInitSelection
      : null;

  int get parsedFilterRuleCount =>
      parseBackupFilterListInput(includeExtensionsController.text).length +
      parseBackupFilterListInput(excludeExtensionsController.text).length +
      parseBackupFilterListInput(excludeDirectoriesController.text).length;

  /// Count of non-default advanced attributes shown in the collapsed summary.
  int get customCount {
    int count = 0;
    final bool defaultWatchEnabled = !isDownload;
    if (watchEnabledEffective != defaultWatchEnabled) count++;
    if ((_validWatchDebounce ?? kBackupWatchDebounceDefaultMs) !=
        kBackupWatchDebounceDefaultMs) {
      count++;
    }
    final int defaultInterval = kBackupPollDefaultIntervalMinutes;
    final bool pollDefault =
        _pollMode == kBackupPollModeInterval &&
        _pollEnabled &&
        (_validPollInterval() ?? defaultInterval) == defaultInterval;
    if (!pollDefault) count++;
    if (_pollMode == kBackupPollModeScheduled) {
      if ((_validPollHour() ?? kBackupPollDefaultScheduleHour) !=
              kBackupPollDefaultScheduleHour ||
          (_validPollMinute() ?? kBackupPollDefaultScheduleMinute) !=
              kBackupPollDefaultScheduleMinute) {
        count++;
      }
    }
    if (parseBackupFilterListInput(includeExtensionsController.text).isNotEmpty) {
      count++;
    }
    if (parseBackupFilterListInput(excludeExtensionsController.text).isNotEmpty) {
      count++;
    }
    if (parseBackupFilterListInput(excludeDirectoriesController.text).isNotEmpty) {
      count++;
    }
    if ((_validFileSize(maxSizeController.text) ?? BigInt.zero) !=
        BigInt.zero) {
      count++;
    }
    if ((_validFileSize(minSizeController.text) ?? BigInt.zero) !=
        BigInt.zero) {
      count++;
    }
    switch (_direction) {
      case BackupDirection.upload:
        if ((_uploadSelection ?? kBackupUploadSmartDedupe) !=
            kBackupUploadSmartDedupe) {
          count++;
        }
      case BackupDirection.download:
        if ((_downloadSelection ?? kBackupDownloadOverwrite) !=
            kBackupDownloadOverwrite) {
          count++;
        }
      case BackupDirection.sync:
        if ((_syncSelection ?? kBackupSyncNewerWins) != kBackupSyncNewerWins) {
          count++;
        }
        if ((_syncInitSelection ?? kBackupSyncInitAutoDetect) !=
            kBackupSyncInitAutoDetect) {
          count++;
        }
      case BackupDirection.unknown:
        break;
    }
    return count;
  }

  String? _riskText(AppStrings s) {
    switch (_direction) {
      case BackupDirection.upload:
        if (_uploadSelection == kBackupUploadOverwrite) {
          return s.backupStrategyRiskUploadOverwrite;
        }
        return null;
      case BackupDirection.download:
        if (_downloadSelection == kBackupDownloadOverwrite) {
          return s.backupStrategyRiskDownloadOverwrite;
        }
        return null;
      case BackupDirection.sync:
        final List<String> risks = <String>[];
        if (_syncSelection == kBackupSyncLocalWins) {
          risks.add(s.backupStrategyRiskSyncLocalWins);
        } else if (_syncSelection == kBackupSyncRemoteWins) {
          risks.add(s.backupStrategyRiskSyncRemoteWins);
        }
        if (_syncInitSelection == kBackupSyncInitAdoptBothSides) {
          risks.add(s.backupStrategyRiskSyncAdoptBothSides);
        }
        return risks.isEmpty ? null : risks.join('\n');
      case BackupDirection.unknown:
        return null;
    }
  }

  String? riskText(AppStrings s) => _riskText(s);

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    debounceController.removeListener(_onAnyChanged);
    pollIntervalController.removeListener(_onAnyChanged);
    pollHourController.removeListener(_onAnyChanged);
    pollMinuteController.removeListener(_onAnyChanged);
    includeExtensionsController.removeListener(_onAnyChanged);
    excludeExtensionsController.removeListener(_onAnyChanged);
    excludeDirectoriesController.removeListener(_onAnyChanged);
    maxSizeController.removeListener(_onAnyChanged);
    minSizeController.removeListener(_onAnyChanged);
    debounceController.dispose();
    pollIntervalController.dispose();
    pollHourController.dispose();
    pollMinuteController.dispose();
    includeExtensionsController.dispose();
    excludeExtensionsController.dispose();
    excludeDirectoriesController.dispose();
    maxSizeController.dispose();
    minSizeController.dispose();
    super.dispose();
  }
}

/// Shared advanced options UI used by both backup create/edit dialogs.
/// [enabled] is `!submitting`; [keyPrefix] is `backup-create` or `backup-edit`.
class BackupAdvancedFields extends StatelessWidget {
  const BackupAdvancedFields({
    super.key,
    required this.draft,
    required this.keyPrefix,
    required this.enabled,
  });

  final BackupAdvancedDraft draft;
  final String keyPrefix;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool dark = context.isDark;
    final bool busy = !enabled;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          decoration: BoxDecoration(
            color: palette.surfaceSubtle,
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: Border.all(color: palette.border.withValues(alpha: 0.85)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Semantics(
                button: true,
                enabled: !busy,
                child: InkWell(
                  key: ValueKey<String>('$keyPrefix-advanced-toggle'),
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  onTap: busy ? null : draft.toggleExpanded,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 9,
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          Icons.tune_rounded,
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
                                s.backupAdvancedOptionsTitle,
                                style: TextStyle(
                                  fontSize: 12.2,
                                  fontWeight: FontWeight.w700,
                                  color: palette.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                s.backupAdvancedSummary(draft.customCount),
                                key: ValueKey<String>(
                                  '$keyPrefix-advanced-summary',
                                ),
                                style: TextStyle(
                                  fontSize: 10.7,
                                  color: palette.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          draft.expanded
                              ? s.backupAdvancedCollapse
                              : s.backupAdvancedExpand,
                          style: TextStyle(
                            fontSize: 11,
                            color: palette.textSecondary,
                          ),
                        ),
                        const SizedBox(width: 3),
                        Icon(
                          draft.expanded
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          size: 19,
                          color: palette.textSecondary,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (draft.expanded)
                Padding(
                  key: ValueKey<String>('$keyPrefix-advanced-panel'),
                  padding: const EdgeInsets.fromLTRB(10, 2, 10, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        s.backupAdvancedIntro,
                        key: ValueKey<String>('$keyPrefix-advanced-intro'),
                        style: TextStyle(
                          fontSize: 10.6,
                          height: 1.4,
                          color: palette.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 7),
                      _section(
                        context,
                        palette,
                        keyName: '$keyPrefix-advanced-watch-section',
                        child: _buildWatch(context, s, palette, dark, busy),
                      ),
                      const SizedBox(height: 8),
                      _section(
                        context,
                        palette,
                        keyName: '$keyPrefix-advanced-poll-section',
                        child: _buildPoll(context, s, palette, busy),
                      ),
                      const SizedBox(height: 8),
                      _section(
                        context,
                        palette,
                        keyName: '$keyPrefix-advanced-filter-section',
                        child: _buildFilter(context, s, palette, busy),
                      ),
                      const SizedBox(height: 8),
                      _section(
                        context,
                        palette,
                        keyName: '$keyPrefix-advanced-strategy-section',
                        child: _buildStrategies(context, s, palette, busy),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _section(
    BuildContext context,
    AppPalette palette, {
    required String keyName,
    required Widget child,
  }) {
    return Container(
      key: ValueKey<String>(keyName),
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        border: Border.all(color: palette.border.withValues(alpha: 0.8)),
      ),
      child: child,
    );
  }

  Widget _sectionTitle(String title, AppPalette palette) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 11.8,
          fontWeight: FontWeight.w700,
          color: palette.textPrimary,
        ),
      ),
    );
  }

  Widget _noteBox(
    BuildContext context, {
    required String keyName,
    required String text,
    required bool danger,
    IconData? icon,
  }) {
    final AppPalette palette = context.palette;
    final bool dark = context.isDark;
    final Color color = danger ? palette.danger : palette.warning;
    return Container(
      key: ValueKey<String>(keyName),
      width: double.infinity,
      padding: const EdgeInsets.all(7),
      decoration: BoxDecoration(
        color: (danger ? palette.dangerSoft : palette.warningSoft).withValues(
          alpha: dark ? 0.5 : 0.75,
        ),
        borderRadius: BorderRadius.circular(AppRadii.sm),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon ?? Icons.info_outline_rounded, size: 15, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 10.6,
                height: 1.4,
                color: palette.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWatch(
    BuildContext context,
    AppStrings s,
    AppPalette palette,
    bool dark,
    bool busy,
  ) {
    final bool isDownload = draft.isDownload;
    final bool effective = draft.watchEnabledEffective;
    final String? error = draft.watchVisibleError(s);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _sectionTitle(s.backupWatchSectionTitle, palette),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                s.backupWatchEnabledLabel,
                style: TextStyle(
                  fontSize: 11.8,
                  fontWeight: FontWeight.w600,
                  color: palette.textPrimary,
                ),
              ),
            ),
            Switch(
              key: ValueKey<String>('$keyPrefix-watch-enabled-switch'),
              value: effective,
              onChanged: busy || isDownload
                  ? null
                  : (bool value) => draft.setWatchEnabled(value),
            ),
          ],
        ),
        if (isDownload) ...<Widget>[
          _noteBox(
            context,
            keyName: '$keyPrefix-watch-download-note',
            text: s.backupWatchDownloadDisabledNote,
            danger: false,
          ),
          const SizedBox(height: 7),
        ] else if (!effective) ...<Widget>[
          _noteBox(
            context,
            keyName: '$keyPrefix-watch-disabled-note',
            text: s.backupWatchDisabledNote,
            danger: false,
          ),
          const SizedBox(height: 7),
        ],
        TextField(
          key: ValueKey<String>('$keyPrefix-watch-debounce-field'),
          controller: draft.debounceController,
          enabled: !busy,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            labelText: s.backupWatchDebounceLabel,
            helperText: s.backupWatchDebounceHelper,
            helperMaxLines: 3,
            errorText: error,
            prefixIcon: const Icon(Icons.timer_outlined, size: 18),
          ),
        ),
      ],
    );
  }

  Widget _buildPoll(
    BuildContext context,
    AppStrings s,
    AppPalette palette,
    bool busy,
  ) {
    final String mode = draft.pollMode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _sectionTitle(s.backupPollSectionTitle, palette),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                s.backupPollEnabledLabel,
                style: TextStyle(
                  fontSize: 11.8,
                  fontWeight: FontWeight.w600,
                  color: palette.textPrimary,
                ),
              ),
            ),
            Switch(
              key: ValueKey<String>('$keyPrefix-poll-enabled-switch'),
              value: draft.pollEnabled,
              onChanged: busy
                  ? null
                  : (bool value) => draft.setPollEnabled(value),
            ),
          ],
        ),
        const SizedBox(height: 3),
        Text(
          s.backupPollModeLabel,
          style: TextStyle(
            fontSize: 11.4,
            fontWeight: FontWeight.w600,
            color: palette.textSecondary,
          ),
        ),
        const SizedBox(height: 5),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: <Widget>[
            for (final ({String wire, String label}) option
                in <({String wire, String label})>[
                  (
                    wire: kBackupPollModeInterval,
                    label: s.backupPollModeInterval,
                  ),
                  (
                    wire: kBackupPollModeScheduled,
                    label: s.backupPollModeScheduled,
                  ),
                  (
                    wire: kBackupPollModeDisabled,
                    label: s.backupPollModeDisabled,
                  ),
                ])
              ChoiceChip(
                key: ValueKey<String>(
                  '$keyPrefix-poll-mode-${option.wire}',
                ),
                showCheckmark: false,
                selected: mode == option.wire,
                onSelected: busy
                    ? null
                    : (bool selected) {
                        if (selected) draft.setPollMode(option.wire);
                      },
                label: Text(option.label),
              ),
          ],
        ),
        const SizedBox(height: 7),
        if (mode == kBackupPollModeInterval) ...<Widget>[
          TextField(
            key: ValueKey<String>('$keyPrefix-poll-interval-field'),
            controller: draft.pollIntervalController,
            enabled: !busy,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: s.backupPollIntervalLabel,
              helperText: s.backupPollIntervalHelper,
              helperMaxLines: 3,
              errorText: draft.pollIntervalVisibleError(s),
              prefixIcon: const Icon(Icons.schedule_rounded, size: 18),
            ),
          ),
          if (!draft.pollEnabled) ...<Widget>[
            const SizedBox(height: 5),
            _noteBox(
              context,
              keyName: '$keyPrefix-poll-enabled-off-note',
              text: s.backupPollEnabledOffNote,
              danger: false,
            ),
          ],
        ] else if (mode == kBackupPollModeScheduled) ...<Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: TextField(
                  key: ValueKey<String>('$keyPrefix-poll-hour-field'),
                  controller: draft.pollHourController,
                  enabled: !busy,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: s.backupPollScheduledHourLabel,
                    helperText: '0–23',
                    errorText: draft.pollHourVisibleError(s),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: TextField(
                  key: ValueKey<String>('$keyPrefix-poll-minute-field'),
                  controller: draft.pollMinuteController,
                  enabled: !busy,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: s.backupPollScheduledMinuteLabel,
                    helperText: '0–59',
                    errorText: draft.pollMinuteVisibleError(s),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            s.backupPollScheduledHelper,
            key: ValueKey<String>('$keyPrefix-poll-scheduled-note'),
            style: TextStyle(
              fontSize: 10.5,
              height: 1.4,
              color: palette.textTertiary,
            ),
          ),
          if (!draft.pollEnabled) ...<Widget>[
            const SizedBox(height: 5),
            _noteBox(
              context,
              keyName: '$keyPrefix-poll-enabled-off-note',
              text: s.backupPollEnabledOffNote,
              danger: false,
            ),
          ],
        ] else ...<Widget>[
          _noteBox(
            context,
            keyName: '$keyPrefix-poll-disabled-note',
            text: s.backupPollDisabledNote,
            danger: false,
          ),
        ],
        if (draft.pollAbnormalOriginal) ...<Widget>[
          const SizedBox(height: 6),
          _noteBox(
            context,
            keyName: '$keyPrefix-poll-abnormal-note',
            text: s.backupPollAbnormalNote,
            danger: false,
          ),
        ],
      ],
    );
  }

  Widget _buildFilter(
    BuildContext context,
    AppStrings s,
    AppPalette palette,
    bool busy,
  ) {
    final TextStyle noteStyle = TextStyle(
      fontSize: 10.5,
      height: 1.4,
      color: palette.textSecondary,
    );
    final String? warning = draft.filterSizeConflictWarning(s);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _sectionTitle(s.backupFilterSectionTitle, palette),
        Text(
          s.backupFilterIntro,
          key: ValueKey<String>('$keyPrefix-filter-intro'),
          style: noteStyle,
        ),
        const SizedBox(height: 7),
        TextField(
          key: ValueKey<String>('$keyPrefix-filter-include-extensions-field'),
          controller: draft.includeExtensionsController,
          enabled: !busy,
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
          minLines: 2,
          maxLines: 4,
          autocorrect: false,
          enableSuggestions: false,
          style: const TextStyle(
            fontFamily: 'monospace',
            fontFamilyFallback: <String>['Courier New', 'Courier'],
            fontSize: 12,
            height: 1.4,
          ),
          decoration: InputDecoration(
            labelText: s.backupFilterIncludeExtensionsLabel,
            hintText: s.backupFilterIncludeExtensionsHint,
            alignLabelWithHint: true,
            prefixIcon: const Padding(
              padding: EdgeInsets.only(left: 10, right: 6, bottom: 16),
              child: Icon(Icons.text_snippet_outlined, size: 17),
            ),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          key: ValueKey<String>('$keyPrefix-filter-exclude-extensions-field'),
          controller: draft.excludeExtensionsController,
          enabled: !busy,
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
          minLines: 2,
          maxLines: 4,
          autocorrect: false,
          enableSuggestions: false,
          style: const TextStyle(
            fontFamily: 'monospace',
            fontFamilyFallback: <String>['Courier New', 'Courier'],
            fontSize: 12,
            height: 1.4,
          ),
          decoration: InputDecoration(
            labelText: s.backupFilterExcludeExtensionsLabel,
            hintText: s.backupFilterExcludeExtensionsHint,
            alignLabelWithHint: true,
            prefixIcon: const Padding(
              padding: EdgeInsets.only(left: 10, right: 6, bottom: 16),
              child: Icon(Icons.block_rounded, size: 17),
            ),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          key: ValueKey<String>('$keyPrefix-filter-exclude-directories-field'),
          controller: draft.excludeDirectoriesController,
          enabled: !busy,
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
          minLines: 2,
          maxLines: 4,
          autocorrect: false,
          enableSuggestions: false,
          style: const TextStyle(
            fontFamily: 'monospace',
            fontFamilyFallback: <String>['Courier New', 'Courier'],
            fontSize: 12,
            height: 1.4,
          ),
          decoration: InputDecoration(
            labelText: s.backupFilterExcludeDirectoriesLabel,
            hintText: s.backupFilterExcludeDirectoriesHint,
            alignLabelWithHint: true,
            prefixIcon: const Padding(
              padding: EdgeInsets.only(left: 10, right: 6, bottom: 16),
              child: Icon(Icons.folder_off_outlined, size: 17),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: TextField(
                key: ValueKey<String>('$keyPrefix-filter-max-size-field'),
                controller: draft.maxSizeController,
                enabled: !busy,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: s.backupFilterMaxSizeLabel,
                  hintText: s.backupFilterSizeHint,
                  errorText: draft.maxSizeVisibleError(s),
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: TextField(
                key: ValueKey<String>('$keyPrefix-filter-min-size-field'),
                controller: draft.minSizeController,
                enabled: !busy,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: s.backupFilterMinSizeLabel,
                  hintText: s.backupFilterSizeHint,
                  errorText: draft.minSizeVisibleError(s),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        Text(
          s.backupFilterSizeHelper,
          key: ValueKey<String>('$keyPrefix-filter-size-helper'),
          style: noteStyle,
        ),
        if (warning != null) ...<Widget>[
          const SizedBox(height: 6),
          _noteBox(
            context,
            keyName: '$keyPrefix-filter-size-warning',
            text: warning,
            danger: false,
          ),
        ],
      ],
    );
  }

  Widget _chips({
    required String keyPrefixPart,
    required List<({String wire, String label})> options,
    required String? selected,
    required bool busy,
    required ValueChanged<String> onSelected,
  }) {
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: <Widget>[
        for (final ({String wire, String label}) option in options)
          ChoiceChip(
            key: ValueKey<String>(
              '$keyPrefix-$keyPrefixPart-${option.wire}',
            ),
            showCheckmark: false,
            selected: selected == option.wire,
            onSelected: busy
                ? null
                : (bool value) {
                    if (value) onSelected(option.wire);
                  },
            label: Text(option.label),
          ),
      ],
    );
  }

  Widget _buildStrategies(
    BuildContext context,
    AppStrings s,
    AppPalette palette,
    bool busy,
  ) {
    final List<Widget> children = <Widget>[
      _sectionTitle(s.backupStrategySectionTitle, palette),
      Text(
        s.backupStrategyIntro,
        key: ValueKey<String>('$keyPrefix-strategy-intro'),
        style: TextStyle(
          fontSize: 10.5,
          height: 1.4,
          color: palette.textSecondary,
        ),
      ),
      const SizedBox(height: 7),
    ];
    final BackupDirection direction = draft.direction;
    if (direction == BackupDirection.unknown) {
      children.add(
        _noteBox(
          context,
          keyName: '$keyPrefix-strategy-unknown-direction-note',
          text: s.backupStrategyUnknownDirectionNote,
          danger: false,
        ),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: children,
      );
    }

    bool missing = false;
    bool unknown = false;
    String unknownRaw = '';
    if (direction == BackupDirection.upload) {
      children.add(
        Text(
          s.backupStrategyUploadLabel,
          style: TextStyle(
            fontSize: 11.4,
            fontWeight: FontWeight.w600,
            color: palette.textSecondary,
          ),
        ),
      );
      children.add(const SizedBox(height: 5));
      children.add(
        _chips(
          keyPrefixPart: 'upload-strategy',
          options: <({String wire, String label})>[
            (
              wire: kBackupUploadSmartDedupe,
              label: s.backupUploadStrategySmartDedupe,
            ),
            (
              wire: kBackupUploadAutoRename,
              label: s.backupUploadStrategyAutoRename,
            ),
            (
              wire: kBackupUploadOverwrite,
              label: s.backupUploadStrategyOverwrite,
            ),
          ],
          selected: draft.uploadSelection,
          busy: busy,
          onSelected: draft.setUploadStrategy,
        ),
      );
      missing = draft.uploadMissingOriginal;
      unknown = draft.uploadUnknownOriginal != null;
      unknownRaw = draft.uploadUnknownOriginal ?? '';
    } else if (direction == BackupDirection.download) {
      children.add(
        Text(
          s.backupStrategyDownloadLabel,
          style: TextStyle(
            fontSize: 11.4,
            fontWeight: FontWeight.w600,
            color: palette.textSecondary,
          ),
        ),
      );
      children.add(const SizedBox(height: 5));
      children.add(
        _chips(
          keyPrefixPart: 'download-strategy',
          options: <({String wire, String label})>[
            (
              wire: kBackupDownloadOverwrite,
              label: s.backupDownloadStrategyOverwrite,
            ),
            (
              wire: kBackupDownloadSkip,
              label: s.backupDownloadStrategySkip,
            ),
            (
              wire: kBackupDownloadAutoRename,
              label: s.backupDownloadStrategyAutoRename,
            ),
          ],
          selected: draft.downloadSelection,
          busy: busy,
          onSelected: draft.setDownloadStrategy,
        ),
      );
      missing = draft.downloadMissingOriginal;
      unknown = draft.downloadUnknownOriginal != null;
      unknownRaw = draft.downloadUnknownOriginal ?? '';
    } else {
      children.add(
        Text(
          s.backupStrategySyncLabel,
          style: TextStyle(
            fontSize: 11.4,
            fontWeight: FontWeight.w600,
            color: palette.textSecondary,
          ),
        ),
      );
      children.add(const SizedBox(height: 5));
      children.add(
        _chips(
          keyPrefixPart: 'sync-strategy',
          options: <({String wire, String label})>[
            (
              wire: kBackupSyncNewerWins,
              label: s.backupSyncStrategyNewerWins,
            ),
            (
              wire: kBackupSyncLocalWins,
              label: s.backupSyncStrategyLocalWins,
            ),
            (
              wire: kBackupSyncRemoteWins,
              label: s.backupSyncStrategyRemoteWins,
            ),
            (wire: kBackupSyncSkip, label: s.backupSyncStrategySkip),
          ],
          selected: draft.syncSelection,
          busy: busy,
          onSelected: draft.setSyncStrategy,
        ),
      );
      const SizedBox(height: 8);
      children.add(
        Text(
          s.backupStrategySyncInitLabel,
          style: TextStyle(
            fontSize: 11.4,
            fontWeight: FontWeight.w600,
            color: palette.textSecondary,
          ),
        ),
      );
      children.add(const SizedBox(height: 5));
      children.add(
        _chips(
          keyPrefixPart: 'sync-init',
          options: <({String wire, String label})>[
            (
              wire: kBackupSyncInitAutoDetect,
              label: s.backupSyncInitAutoDetect,
            ),
            (
              wire: kBackupSyncInitAdoptBothSides,
              label: s.backupSyncInitAdoptBothSides,
            ),
          ],
          selected: draft.syncInitSelection,
          busy: busy,
          onSelected: draft.setSyncInitMode,
        ),
      );
      missing = draft.syncMissingOriginal || draft.syncInitMissingOriginal;
      final List<String> raws = <String>[
        if (draft.syncUnknownOriginal != null) draft.syncUnknownOriginal!,
        if (draft.syncInitUnknownOriginal != null)
          draft.syncInitUnknownOriginal!,
      ];
      unknown = raws.isNotEmpty;
      unknownRaw = raws.join(', ');
    }

    if (missing) {
      children.add(const SizedBox(height: 7));
      children.add(
        _noteBox(
          context,
          keyName: '$keyPrefix-strategy-missing-note',
          text: s.backupStrategyMissingOriginalNote,
          danger: false,
        ),
      );
    }
    if (unknown) {
      children.add(const SizedBox(height: 7));
      children.add(
        _noteBox(
          context,
          keyName: '$keyPrefix-strategy-unknown-note',
          text:
              '${s.backupStrategyUnknownOriginalNote}${unknownRaw.isEmpty ? '' : '（$unknownRaw）'}',
          danger: false,
        ),
      );
    }
    final String? risk = draft.riskText(s);
    if (risk != null) {
      children.add(const SizedBox(height: 7));
      children.add(
        _noteBox(
          context,
          keyName: '$keyPrefix-strategy-risk-warning',
          text: risk,
          danger: true,
          icon: Icons.warning_amber_rounded,
        ),
      );
    } else {
      children.add(const SizedBox(height: 7));
      children.add(
        _noteBox(
          context,
          keyName: '$keyPrefix-strategy-safe-note',
          text: s.backupStrategySafeNote,
          danger: false,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }
}
