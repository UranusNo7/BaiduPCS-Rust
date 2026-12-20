import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models.dart';

/// A repository-backed cron preview call (`count` defaults to 3 in the UI).
typedef ShareSyncPreviewCronCall =
    Future<ShareSyncCronPreview> Function(String expr, {int? count});

/// The six filter lists supported by CreateShareSubscriptionRequest and
/// UpdateShareSubscriptionRequest. Order here is also the form display order.
enum ShareSyncFilterField {
  includePatterns('include_patterns', 'include-patterns'),
  excludePatterns('exclude_patterns', 'exclude-patterns'),
  excludePaths('exclude_paths', 'exclude-paths'),
  includeRegexPatterns('include_regex_patterns', 'include-regex-patterns'),
  excludeRegexPatterns('exclude_regex_patterns', 'exclude-regex-patterns'),
  includePaths('include_paths', 'include-paths');

  const ShareSyncFilterField(this.wireName, this.keySlug);

  final String wireName;
  final String keySlug;
}

/// Parses multi-line rule input: trim every line, drop blank lines and remove
/// duplicates while preserving first-seen order. No other normalization is
/// applied (wildcard, exact path and regex text are kept verbatim).
List<String> parseShareSyncRuleLines(String text) {
  final List<String> result = <String>[];
  final Set<String> seen = <String>{};
  for (final String line in text.split('\n')) {
    final String trimmed = line.trim();
    if (trimmed.isEmpty) continue;
    if (seen.add(trimmed)) result.add(trimmed);
  }
  return result;
}

/// Formats Core's scheduled fallback (03:00 server-local) and friendly poll
/// summaries consistently on cards and in the edit dialog.
String shareSyncFormatPollSummary(ShareSyncPollConfig poll, AppStrings s) {
  if (!poll.enabled || poll.mode == ShareSyncPollMode.disabled) {
    return s.shareSyncPollDisabled;
  }
  switch (poll.mode) {
    case ShareSyncPollMode.interval:
      if (poll.intervalSecs >= 60 && poll.intervalSecs % 60 == 0) {
        return s.shareSyncPollIntervalMinutes(poll.intervalSecs ~/ 60);
      }
      return s.shareSyncPollIntervalSeconds(poll.intervalSecs);
    case ShareSyncPollMode.scheduled:
      final int hour = poll.scheduleHour ?? 3;
      final int minute = poll.scheduleMinute ?? 0;
      final String time =
          '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
      return s.shareSyncPollScheduled(time);
    case ShareSyncPollMode.cron:
      final String expr = poll.cronExpr?.trim() ?? '';
      return s.shareSyncPollCron(expr.isEmpty ? '—' : expr);
    case ShareSyncPollMode.disabled:
      return s.shareSyncPollDisabled;
    case ShareSyncPollMode.unknown:
      return s.shareSyncPollUnknown(poll.rawMode);
  }
}

String shareSyncFormatUtcOffset(int minutes) {
  final String sign = minutes >= 0 ? '+' : '-';
  final int absMinutes = minutes.abs();
  final String hh = (absMinutes ~/ 60).toString().padLeft(2, '0');
  final String mm = (absMinutes % 60).toString().padLeft(2, '0');
  return 'UTC$sign$hh:$mm';
}

String shareSyncPreviewErrorMessage(Object error, AppStrings s) {
  if (error is CoreException) {
    final String message = error.message.trim();
    if (message.isNotEmpty) {
      return error.code == 'DEMO_UNAVAILABLE' ? s.demoCoreError : message;
    }
  }
  return s.genericError;
}

/// Editable draft for advanced polling + filter rules shared by the create and
/// edit dialogs. Owns all controllers; dialogs listen and rebuild via
/// [addListener]. Never writes raw rule/poll text to logs or overrides
/// unrecognized poll fields (they remain in `rawMap` for round-tripping).
class ShareSyncAdvancedDraft extends ChangeNotifier {
  ShareSyncAdvancedDraft._({
    required this.editMode,
    required this.previewCall,
    required ShareSyncPollConfig originalPoll,
    required this.unsupportedOriginal,
    required Map<ShareSyncFilterField, String> initialFilterTexts,
  }) : _originalPoll = originalPoll,
       _initialFilterTexts = Map<ShareSyncFilterField, String>.unmodifiable(
         initialFilterTexts,
       ) {
    final _InitialPollValues values = _initialPollValues(
      originalPoll,
      editMode: editMode,
    );
    _mode = values.mode;
    _initialMode = values.mode;
    _initialIntervalText = values.intervalText;
    _initialHourText = values.hourText;
    _initialMinuteText = values.minuteText;
    _initialCronText = values.cronText;

    intervalController = TextEditingController(text: values.intervalText);
    hourController = TextEditingController(text: values.hourText);
    minuteController = TextEditingController(text: values.minuteText);
    cronController = TextEditingController(text: values.cronText);
    intervalController.addListener(_onPollTextChanged);
    hourController.addListener(_onPollTextChanged);
    minuteController.addListener(_onPollTextChanged);
    cronController.addListener(_onPollTextChanged);
    for (final ShareSyncFilterField field in ShareSyncFilterField.values) {
      final TextEditingController controller = TextEditingController(
        text: initialFilterTexts[field] ?? '',
      );
      controller.addListener(_onFilterChanged);
      _filterControllers[field] = controller;
    }
  }

  factory ShareSyncAdvancedDraft.create({
    required ShareSyncPreviewCronCall previewCall,
  }) {
    return ShareSyncAdvancedDraft._(
      editMode: false,
      previewCall: previewCall,
      originalPoll: const ShareSyncPollConfig(),
      unsupportedOriginal: false,
      initialFilterTexts: <ShareSyncFilterField, String>{
        for (final ShareSyncFilterField field in ShareSyncFilterField.values)
          field: '',
      },
    );
  }

  factory ShareSyncAdvancedDraft.edit({
    required ShareSyncPreviewCronCall previewCall,
    required ShareSyncSubscription subscription,
  }) {
    final ShareSyncPollConfig poll = subscription.pollConfig;
    return ShareSyncAdvancedDraft._(
      editMode: true,
      previewCall: previewCall,
      originalPoll: poll,
      unsupportedOriginal: _pollHasUnsupportedValues(poll),
      initialFilterTexts: <ShareSyncFilterField, String>{
        ShareSyncFilterField.includePatterns: subscription.includePatterns.join(
          '\n',
        ),
        ShareSyncFilterField.excludePatterns: subscription.excludePatterns.join(
          '\n',
        ),
        ShareSyncFilterField.excludePaths: subscription.excludePaths.join('\n'),
        ShareSyncFilterField.includeRegexPatterns: subscription
            .includeRegexPatterns
            .join('\n'),
        ShareSyncFilterField.excludeRegexPatterns: subscription
            .excludeRegexPatterns
            .join('\n'),
        ShareSyncFilterField.includePaths: subscription.includePaths.join('\n'),
      },
    );
  }

  final bool editMode;
  final ShareSyncPreviewCronCall previewCall;
  final ShareSyncPollConfig _originalPoll;
  final bool unsupportedOriginal;
  final Map<ShareSyncFilterField, String> _initialFilterTexts;
  final Map<ShareSyncFilterField, TextEditingController> _filterControllers =
      <ShareSyncFilterField, TextEditingController>{};

  late final TextEditingController intervalController;
  late final TextEditingController hourController;
  late final TextEditingController minuteController;
  late final TextEditingController cronController;

  late ShareSyncPollMode _mode;
  late ShareSyncPollMode _initialMode;
  late String _initialIntervalText;
  late String _initialHourText;
  late String _initialMinuteText;
  late String _initialCronText;

  bool _filtersExpanded = false;
  bool _disposed = false;

  // Cron preview state for the current (trimmed) expression.
  bool _cronPreviewLoading = false;
  ShareSyncCronPreview? _cronPreviewResult;
  String? _cronPreviewRequestError;
  String? _cronPreviewExpr;
  Future<bool>? _cronPreviewInFlight;
  int _cronPreviewSeq = 0;

  ShareSyncPollMode get mode => _mode;
  bool get filtersExpanded => _filtersExpanded;
  bool get cronPreviewLoading => _cronPreviewLoading;
  ShareSyncCronPreview? get cronPreviewResult => _cronPreviewResult;

  static bool _pollHasUnsupportedValues(ShareSyncPollConfig poll) {
    if (poll.mode == ShareSyncPollMode.unknown) return true;
    if (poll.mode == ShareSyncPollMode.interval && poll.intervalSecs < 600) {
      return true;
    }
    if (poll.mode == ShareSyncPollMode.scheduled) {
      final int? hour = poll.scheduleHour;
      final int? minute = poll.scheduleMinute;
      if (hour != null && (hour < 0 || hour > 23)) return true;
      if (minute != null && (minute < 0 || minute > 59)) return true;
    }
    if (poll.mode == ShareSyncPollMode.cron &&
        (poll.cronExpr == null || poll.cronExpr!.trim().isEmpty)) {
      return true;
    }
    return false;
  }

  static _InitialPollValues _initialPollValues(
    ShareSyncPollConfig poll, {
    required bool editMode,
  }) {
    if (!editMode) {
      return const _InitialPollValues(
        mode: ShareSyncPollMode.interval,
        intervalText: '1800',
        hourText: '3',
        minuteText: '30',
        cronText: '*/10 * * * *',
      );
    }
    final bool effectiveDisabled =
        !poll.enabled ||
        poll.mode == ShareSyncPollMode.disabled ||
        poll.mode == ShareSyncPollMode.unknown;
    final ShareSyncPollMode uiMode = effectiveDisabled
        ? ShareSyncPollMode.disabled
        : switch (poll.mode) {
            ShareSyncPollMode.interval => ShareSyncPollMode.interval,
            ShareSyncPollMode.scheduled => ShareSyncPollMode.scheduled,
            ShareSyncPollMode.cron => ShareSyncPollMode.cron,
            ShareSyncPollMode.disabled ||
            ShareSyncPollMode.unknown => ShareSyncPollMode.disabled,
          };
    final String intervalText = poll.intervalSecs >= 600
        ? poll.intervalSecs.toString()
        : '1800';
    final int? hour = poll.scheduleHour;
    final int? minute = poll.scheduleMinute;
    final String hourText = hour != null && hour >= 0 && hour <= 23
        ? hour.toString()
        : '3';
    final String minuteText = minute != null && minute >= 0 && minute <= 59
        ? minute.toString()
        : '0';
    final String? cron = poll.cronExpr?.trim();
    final String cronText = cron != null && cron.isNotEmpty
        ? cron
        : '*/10 * * * *';
    return _InitialPollValues(
      mode: uiMode,
      intervalText: intervalText,
      hourText: hourText,
      minuteText: minuteText,
      cronText: cronText,
    );
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _onPollTextChanged() {
    final String expr = cronController.text.trim();
    if (expr != _cronPreviewExpr) {
      _invalidateCronPreview(notify: false);
    }
    _notify();
  }

  void _onFilterChanged() {
    _notify();
  }

  void _invalidateCronPreview({bool notify = true}) {
    _cronPreviewSeq++;
    _cronPreviewLoading = false;
    _cronPreviewInFlight = null;
    _cronPreviewResult = null;
    _cronPreviewRequestError = null;
    _cronPreviewExpr = null;
    if (notify) _notify();
  }

  void setMode(ShareSyncPollMode mode) {
    if (_disposed) return;
    if (mode == ShareSyncPollMode.unknown || _mode == mode) return;
    _mode = mode;
    if (mode != ShareSyncPollMode.cron) {
      // Keep any cached cron result until the expression changes; if the user
      // comes back to cron with the same expression it is still authoritative.
    }
    _submitErrorCleared();
    _notify();
  }

  void _submitErrorCleared() {
    // Parent dialogs clear their submit error via their own listeners when
    // needed; this hook intentionally does nothing else.
  }

  void toggleFilters() {
    if (_disposed) return;
    _filtersExpanded = !_filtersExpanded;
    _notify();
  }

  TextEditingController filterController(ShareSyncFilterField field) =>
      _filterControllers[field]!;

  String filterText(ShareSyncFilterField field) =>
      _filterControllers[field]!.text;

  List<String> parsedFilter(ShareSyncFilterField field) =>
      parseShareSyncRuleLines(_filterControllers[field]!.text);

  bool filterChanged(ShareSyncFilterField field) {
    // Compare the editable text to its original prefill: any edit (including
    // deduplicating a prefilled duplicate or trimming a line) marks the list
    // for an explicit normalized patch; untouched fields stay omitted.
    return _filterControllers[field]!.text !=
        (_initialFilterTexts[field] ?? '');
  }

  bool get hasFilterChanges {
    for (final ShareSyncFilterField field in ShareSyncFilterField.values) {
      if (filterChanged(field)) return true;
    }
    return false;
  }

  int get configuredFilterCount {
    int count = 0;
    for (final ShareSyncFilterField field in ShareSyncFilterField.values) {
      count += parsedFilter(field).length;
    }
    return count;
  }

  List<String>? _createFilter(ShareSyncFilterField field) {
    final List<String> parsed = parsedFilter(field);
    return parsed.isEmpty ? null : parsed;
  }

  List<String>? _patchFilter(ShareSyncFilterField field) {
    if (!filterChanged(field)) return null;
    return parsedFilter(field);
  }

  /// Create request filter args: empty lists are `null` so the request omits
  /// them (Core defaults); non-empty lists are normalized (trim/dedup).
  Map<ShareSyncFilterField, List<String>?> buildCreateFilters() {
    return <ShareSyncFilterField, List<String>?>{
      for (final ShareSyncFilterField field in ShareSyncFilterField.values)
        field: _createFilter(field),
    };
  }

  /// Patch filter args: unchanged lists are `null` (omitted), changed lists
  /// include explicit `[]` when cleared.
  Map<ShareSyncFilterField, List<String>?> buildPatchFilters() {
    return <ShareSyncFilterField, List<String>?>{
      for (final ShareSyncFilterField field in ShareSyncFilterField.values)
        field: _patchFilter(field),
    };
  }

  bool get pollChanged {
    if (!editMode) return true;
    return _mode != _initialMode ||
        intervalController.text.trim() != _initialIntervalText ||
        hourController.text.trim() != _initialHourText ||
        minuteController.text.trim() != _initialMinuteText ||
        cronController.text.trim() != _initialCronText;
  }

  bool get hasBasicPollError {
    if (!pollChanged) return false;
    if (_mode == ShareSyncPollMode.interval) {
      return _intervalErrorKey() != null;
    }
    if (_mode == ShareSyncPollMode.scheduled) {
      return _hourInvalid || _minuteInvalid;
    }
    if (_mode == ShareSyncPollMode.cron) {
      return cronController.text.trim().isEmpty;
    }
    return false;
  }

  String? _intervalErrorKey() {
    final int? parsed = int.tryParse(intervalController.text.trim());
    if (parsed == null || parsed <= 0) return 'invalid';
    if (parsed < 600) return 'short';
    return null;
  }

  bool get _hourInvalid {
    final String raw = hourController.text.trim();
    final int? value = int.tryParse(raw);
    return raw.isEmpty || value == null || value < 0 || value > 23;
  }

  bool get _minuteInvalid {
    final String raw = minuteController.text.trim();
    final int? value = int.tryParse(raw);
    return raw.isEmpty || value == null || value < 0 || value > 59;
  }

  String? intervalError(AppStrings s) {
    if (_mode != ShareSyncPollMode.interval) return null;
    return switch (_intervalErrorKey()) {
      'invalid' => s.shareSyncCreatePollInvalid,
      'short' => s.shareSyncCreatePollTooShort,
      _ => null,
    };
  }

  String? hourError(AppStrings s) {
    if (_mode != ShareSyncPollMode.scheduled) return null;
    return _hourInvalid ? s.shareSyncPollScheduledHourInvalid : null;
  }

  String? minuteError(AppStrings s) {
    if (_mode != ShareSyncPollMode.scheduled) return null;
    return _minuteInvalid ? s.shareSyncPollScheduledMinuteInvalid : null;
  }

  String? cronRequiredError(AppStrings s) {
    if (_mode != ShareSyncPollMode.cron) return null;
    return cronController.text.trim().isEmpty
        ? s.shareSyncPollCronRequired
        : null;
  }

  /// Core/preview error for the current expression, or null when no preview
  /// has failed for it (valid results return null too; inspect
  /// [cronPreviewResult] for description/next runs).
  String? cronPreviewErrorText(AppStrings s) {
    if (_mode != ShareSyncPollMode.cron) return null;
    final String current = cronController.text.trim();
    if (current.isEmpty || _cronPreviewExpr != current) return null;
    final String? requestError = _cronPreviewRequestError;
    if (requestError != null) return requestError;
    final ShareSyncCronPreview? result = _cronPreviewResult;
    if (result != null && !result.valid) {
      final String error = result.error?.trim() ?? '';
      return error.isEmpty ? s.shareSyncPollCronPreviewInvalidFallback : error;
    }
    return null;
  }

  /// Calls previewCron(count: 3) for the current cron expression (or re-runs
  /// it when [force] is true), caching per expression. Returns true only when
  /// the expression is non-empty and Core reported `valid == true`.
  Future<bool> ensureCronPreview({
    bool force = false,
    String Function(Object error)? errorMessage,
  }) async {
    if (_disposed) return false;
    final String expr = cronController.text.trim();
    if (expr.isEmpty) return false;
    if (!force) {
      if (_cronPreviewExpr == expr && !_cronPreviewLoading) {
        final ShareSyncCronPreview? result = _cronPreviewResult;
        if (result != null) return result.valid;
      }
      if (_cronPreviewLoading &&
          _cronPreviewExpr == expr &&
          _cronPreviewInFlight != null) {
        return _cronPreviewInFlight!;
      }
    } else if (_cronPreviewLoading &&
        _cronPreviewExpr == expr &&
        _cronPreviewInFlight != null) {
      return _cronPreviewInFlight!;
    }

    final int seq = ++_cronPreviewSeq;
    _cronPreviewExpr = expr;
    _cronPreviewLoading = true;
    _cronPreviewResult = null;
    _cronPreviewRequestError = null;
    _notify();

    final Future<bool> future = () async {
      try {
        final ShareSyncCronPreview result = await previewCall(expr, count: 3);
        if (_disposed ||
            seq != _cronPreviewSeq ||
            cronController.text.trim() != expr) {
          return false;
        }
        _cronPreviewLoading = false;
        _cronPreviewInFlight = null;
        _cronPreviewResult = result;
        _cronPreviewRequestError = null;
        _notify();
        return result.valid;
      } catch (error) {
        if (_disposed ||
            seq != _cronPreviewSeq ||
            cronController.text.trim() != expr) {
          return false;
        }
        _cronPreviewLoading = false;
        _cronPreviewInFlight = null;
        _cronPreviewResult = null;
        _cronPreviewRequestError = (errorMessage ?? _defaultPreviewError)(
          error,
        );
        _notify();
        return false;
      }
    }();
    _cronPreviewInFlight = future;
    return future;
  }

  static String _defaultPreviewError(Object error) {
    if (error is CoreException) {
      final String message = error.message.trim();
      if (message.isNotEmpty) return message;
    }
    return 'Cron preview failed';
  }

  /// Builds a complete poll config for the selected mode. Optional known fields
  /// are set only for the relevant mode; unknown extras come from the original
  /// poll's rawMap and are merged by `_pollToMap` without overwriting known
  /// fields.
  ShareSyncPollConfig buildPollConfig() {
    final int parsedInterval = int.tryParse(intervalController.text.trim()) ?? 1800;
    final int intervalSecs = parsedInterval >= 600 ? parsedInterval : 1800;
    final Map<String, dynamic> raw = _originalPoll.rawMap;
    switch (_mode) {
      case ShareSyncPollMode.interval:
        return ShareSyncPollConfig(
          enabled: true,
          mode: ShareSyncPollMode.interval,
          rawMode: 'interval',
          intervalSecs: intervalSecs,
          rawMap: raw,
        );
      case ShareSyncPollMode.scheduled:
        return ShareSyncPollConfig(
          enabled: true,
          mode: ShareSyncPollMode.scheduled,
          rawMode: 'scheduled',
          intervalSecs: intervalSecs,
          scheduleHour: int.tryParse(hourController.text.trim()) ?? 3,
          scheduleMinute: int.tryParse(minuteController.text.trim()) ?? 0,
          rawMap: raw,
        );
      case ShareSyncPollMode.cron:
        return ShareSyncPollConfig(
          enabled: true,
          mode: ShareSyncPollMode.cron,
          rawMode: 'cron',
          intervalSecs: intervalSecs,
          cronExpr: cronController.text.trim(),
          rawMap: raw,
        );
      case ShareSyncPollMode.disabled:
        return ShareSyncPollConfig(
          enabled: false,
          mode: ShareSyncPollMode.disabled,
          rawMode: 'disabled',
          intervalSecs: intervalSecs,
          rawMap: raw,
        );
      case ShareSyncPollMode.unknown:
        return ShareSyncPollConfig(
          enabled: _originalPoll.enabled,
          mode: ShareSyncPollMode.unknown,
          rawMode: _originalPoll.rawMode,
          intervalSecs: _originalPoll.intervalSecs,
          rawMap: raw,
        );
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _cronPreviewSeq++;
    intervalController.removeListener(_onPollTextChanged);
    hourController.removeListener(_onPollTextChanged);
    minuteController.removeListener(_onPollTextChanged);
    cronController.removeListener(_onPollTextChanged);
    intervalController.dispose();
    hourController.dispose();
    minuteController.dispose();
    cronController.dispose();
    for (final TextEditingController controller in _filterControllers.values) {
      controller.dispose();
    }
    _filterControllers.clear();
    super.dispose();
  }
}

class _InitialPollValues {
  const _InitialPollValues({
    required this.mode,
    required this.intervalText,
    required this.hourText,
    required this.minuteText,
    required this.cronText,
  });

  final ShareSyncPollMode mode;
  final String intervalText;
  final String hourText;
  final String minuteText;
  final String cronText;
}

/// Shared polling + advanced filter UI for ShareSync create/edit dialogs.
/// Parents own [draft], listen with `addListener`, and pass `enabled` =
/// `!submitting`. `keyPrefix` is `share-sync-create` or `share-sync-edit`.
class ShareSyncAdvancedFields extends StatelessWidget {
  const ShareSyncAdvancedFields({
    super.key,
    required this.draft,
    required this.keyPrefix,
    required this.isEdit,
    required this.enabled,
  });

  final ShareSyncAdvancedDraft draft;
  final String keyPrefix;
  final bool isEdit;
  final bool enabled;

  Future<void> _previewCron(AppStrings s, {bool force = false}) async {
    await draft.ensureCronPreview(
      force: force,
      errorMessage: (Object error) => shareSyncPreviewErrorMessage(error, s),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool dark = context.isDark;
    final bool busy = !enabled;
    final ShareSyncPollMode mode = draft.mode;
    final ShareSyncCronPreview? preview = draft.cronPreviewResult;
    final String? previewError = draft.cronPreviewErrorText(s);
    final String? intervalError = draft.intervalError(s);
    final String? hourError = draft.hourError(s);
    final String? minuteError = draft.minuteError(s);
    final String? cronRequiredError = draft.cronRequiredError(s);
    final TextStyle sectionLabelStyle = TextStyle(
      fontSize: 12.2,
      fontWeight: FontWeight.w700,
      color: palette.textPrimary,
    );
    final TextStyle helperStyle = TextStyle(
      fontSize: 10.8,
      height: 1.42,
      color: palette.textSecondary,
    );
    final TextStyle noteStyle = TextStyle(
      fontSize: 10.5,
      height: 1.4,
      color: palette.textTertiary,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          s.shareSyncPollModeLabel,
          key: ValueKey<String>('$keyPrefix-poll-section-title'),
          style: sectionLabelStyle,
        ),
        if (isEdit) ...<Widget>[
          const SizedBox(height: 4),
          Text(
            s.shareSyncEditPollSectionNote,
            key: ValueKey<String>('$keyPrefix-poll-edit-note'),
            style: noteStyle,
          ),
        ],
        const SizedBox(height: 6),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: <Widget>[
            for (final ShareSyncPollMode option in <ShareSyncPollMode>[
              ShareSyncPollMode.interval,
              ShareSyncPollMode.scheduled,
              ShareSyncPollMode.cron,
              ShareSyncPollMode.disabled,
            ])
              ChoiceChip(
                key: ValueKey<String>(
                  '$keyPrefix-poll-mode-${option.wireValue}',
                ),
                showCheckmark: false,
                selected: mode == option,
                onSelected: busy
                    ? null
                    : (bool selected) {
                        if (selected) draft.setMode(option);
                      },
                label: Text(switch (option) {
                  ShareSyncPollMode.interval => s.shareSyncPollModeInterval,
                  ShareSyncPollMode.scheduled => s.shareSyncPollModeScheduled,
                  ShareSyncPollMode.cron => s.shareSyncPollModeCron,
                  ShareSyncPollMode.disabled => s.shareSyncPollModeDisabled,
                  ShareSyncPollMode.unknown => s.shareSyncPollModeDisabled,
                }),
              ),
          ],
        ),
        if (isEdit) ...<Widget>[
          const SizedBox(height: 6),
          Text(
            shareSyncFormatPollSummary(draft.buildPollConfig(), s),
            key: const ValueKey<String>('share-sync-edit-poll-summary'),
            style: TextStyle(
              fontSize: 11.4,
              fontWeight: FontWeight.w600,
              color: palette.textSecondary,
            ),
          ),
        ],
        if (draft.unsupportedOriginal) ...<Widget>[
          const SizedBox(height: 6),
          Container(
            key: ValueKey<String>('$keyPrefix-poll-unsupported-note'),
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: palette.warningSoft.withValues(alpha: dark ? 0.45 : 0.75),
              borderRadius: BorderRadius.circular(AppRadii.sm),
            ),
            child: Text(s.shareSyncPollUnknownOriginalNote, style: helperStyle),
          ),
        ],
        const SizedBox(height: AppSpacing.sm),
        if (mode == ShareSyncPollMode.interval) ...<Widget>[
          TextField(
            key: ValueKey<String>('$keyPrefix-poll-interval-field'),
            controller: draft.intervalController,
            enabled: enabled,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: s.shareSyncPollIntervalLabel,
              hintText: s.shareSyncPollIntervalHint,
              helperText: s.shareSyncPollModeIntervalHint,
              helperMaxLines: 2,
              errorText: intervalError,
              prefixIcon: const Icon(Icons.schedule_rounded, size: 18),
            ),
          ),
        ] else if (mode == ShareSyncPollMode.scheduled) ...<Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: TextField(
                  key: ValueKey<String>('$keyPrefix-poll-hour-field'),
                  controller: draft.hourController,
                  enabled: enabled,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: s.shareSyncPollScheduledHourLabel,
                    hintText: s.shareSyncPollScheduledHourHint,
                    errorText: hourError,
                    prefixIcon: const Icon(Icons.schedule_rounded, size: 18),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: TextField(
                  key: ValueKey<String>('$keyPrefix-poll-minute-field'),
                  controller: draft.minuteController,
                  enabled: enabled,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: s.shareSyncPollScheduledMinuteLabel,
                    hintText: s.shareSyncPollScheduledMinuteHint,
                    errorText: minuteError,
                    prefixIcon: const Icon(Icons.timer_outlined, size: 18),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            s.shareSyncPollScheduledHelper,
            key: ValueKey<String>('$keyPrefix-poll-scheduled-note'),
            style: noteStyle,
          ),
        ] else if (mode == ShareSyncPollMode.cron) ...<Widget>[
          TextField(
            key: ValueKey<String>('$keyPrefix-poll-cron-field'),
            controller: draft.cronController,
            enabled: enabled,
            keyboardType: TextInputType.text,
            textInputAction: TextInputAction.done,
            maxLines: 2,
            minLines: 1,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontFamilyFallback: <String>['Courier New', 'Courier'],
              fontSize: 12.5,
            ),
            onSubmitted: (_) {
              if (!busy && !draft.cronPreviewLoading) {
                unawaited(_previewCron(s, force: true));
              }
            },
            decoration: InputDecoration(
              labelText: s.shareSyncPollCronLabel,
              hintText: s.shareSyncPollCronHint,
              helperText: s.shareSyncPollCronHelper,
              helperMaxLines: 4,
              errorText: cronRequiredError,
              prefixIcon: const Icon(Icons.event_repeat_rounded, size: 18),
            ),
          ),
          const SizedBox(height: 7),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: ValueKey<String>('$keyPrefix-poll-preview-button'),
              onPressed: busy || draft.cronPreviewLoading
                  ? null
                  : () => unawaited(_previewCron(s, force: true)),
              icon: draft.cronPreviewLoading
                  ? const SizedBox(
                      width: 13,
                      height: 13,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.fact_check_outlined, size: 16),
              label: Text(
                draft.cronPreviewLoading
                    ? s.shareSyncPollCronPreviewLoading
                    : s.shareSyncPollCronPreviewAction,
              ),
            ),
          ),
          if (draft.cronPreviewLoading) ...<Widget>[
            const SizedBox(height: 6),
            Row(
              key: ValueKey<String>('$keyPrefix-poll-preview-loading'),
              children: <Widget>[
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    s.shareSyncPollCronPreviewLoading,
                    style: helperStyle,
                  ),
                ),
              ],
            ),
          ],
          if (previewError != null) ...<Widget>[
            const SizedBox(height: 6),
            KeyedSubtree(
              key: ValueKey<String>('$keyPrefix-poll-preview-error'),
              child: Container(
                key: ValueKey<String>('$keyPrefix-poll-cron-error'),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: palette.dangerSoft,
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Icon(
                      Icons.error_outline_rounded,
                      size: 16,
                      color: palette.danger,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        previewError,
                        key: ValueKey<String>(
                          '$keyPrefix-poll-cron-error-text',
                        ),
                        style: TextStyle(
                          fontSize: 11.4,
                          height: 1.42,
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (preview != null && preview.valid) ...<Widget>[
            const SizedBox(height: 6),
            Container(
              key: ValueKey<String>('$keyPrefix-poll-preview-result'),
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: palette.successSoft.withValues(
                  alpha: dark ? 0.35 : 0.6,
                ),
                borderRadius: BorderRadius.circular(AppRadii.sm),
                border: Border.all(
                  color: palette.success.withValues(alpha: 0.35),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Icon(
                        Icons.check_circle_outline_rounded,
                        size: 16,
                        color: palette.success,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '${s.shareSyncPollCronDescriptionLabel}：${preview.description?.trim().isNotEmpty == true ? preview.description!.trim() : '—'}',
                          key: ValueKey<String>(
                            '$keyPrefix-poll-preview-description',
                          ),
                          style: TextStyle(
                            fontSize: 11.8,
                            fontWeight: FontWeight.w600,
                            color: palette.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    s.shareSyncPollCronTimezone(
                      shareSyncFormatUtcOffset(preview.utcOffsetMinutes),
                    ),
                    key: ValueKey<String>(
                      '$keyPrefix-poll-preview-timezone',
                    ),
                    style: helperStyle,
                  ),
                  const SizedBox(height: 5),
                  Text(
                    s.shareSyncPollCronNextRunsLabel,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: palette.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  if (preview.nextRuns.isEmpty)
                    Text('—', style: helperStyle)
                  else
                    for (int i = 0; i < preview.nextRuns.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(top: 1.5),
                        child: Text(
                          preview.nextRuns[i],
                          key: ValueKey<String>(
                            '$keyPrefix-poll-preview-run-$i',
                          ),
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontFamilyFallback: const <String>[
                              'Courier New',
                              'Courier',
                            ],
                            fontSize: 11.5,
                            color: palette.textPrimary,
                          ),
                        ),
                      ),
                ],
              ),
            ),
          ],
        ] else if (mode == ShareSyncPollMode.disabled) ...<Widget>[
          Container(
            key: ValueKey<String>('$keyPrefix-poll-disabled-note'),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: palette.surfaceSubtle,
              borderRadius: BorderRadius.circular(AppRadii.sm),
              border: Border.all(
                color: palette.border.withValues(alpha: 0.8),
              ),
            ),
            child: Text(s.shareSyncPollDisabledNote, style: helperStyle),
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        Container(
          decoration: BoxDecoration(
            color: palette.surfaceSubtle,
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: Border.all(color: palette.border.withValues(alpha: 0.8)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Semantics(
                button: true,
                enabled: !busy,
                child: InkWell(
                  key: ValueKey<String>('$keyPrefix-filters-toggle'),
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  onTap: busy ? null : draft.toggleFilters,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 9,
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          Icons.filter_alt_outlined,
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
                                s.shareSyncFiltersTitle,
                                style: TextStyle(
                                  fontSize: 12.2,
                                  fontWeight: FontWeight.w700,
                                  color: palette.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                s.shareSyncFiltersSummary(
                                  draft.configuredFilterCount,
                                ),
                                key: ValueKey<String>(
                                  '$keyPrefix-filters-summary',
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
                          draft.filtersExpanded
                              ? s.shareSyncFiltersCollapse
                              : s.shareSyncFiltersExpand,
                          style: TextStyle(
                            fontSize: 11,
                            color: palette.textSecondary,
                          ),
                        ),
                        const SizedBox(width: 3),
                        Icon(
                          draft.filtersExpanded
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
              if (draft.filtersExpanded)
                Padding(
                  key: ValueKey<String>('$keyPrefix-filters-panel'),
                  padding: const EdgeInsets.fromLTRB(10, 2, 10, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        s.shareSyncFiltersIntro,
                        key: ValueKey<String>('$keyPrefix-filters-intro'),
                        style: noteStyle,
                      ),
                      const SizedBox(height: 6),
                      _ruleField(
                        context,
                        s,
                        draft: draft,
                        keyPrefix: keyPrefix,
                        field: ShareSyncFilterField.includePatterns,
                        label: s.shareSyncFilterIncludePatternsLabel,
                        hint: s.shareSyncFilterIncludePatternsHint,
                        enabled: enabled,
                        helperStyle: helperStyle,
                      ),
                      _ruleField(
                        context,
                        s,
                        draft: draft,
                        keyPrefix: keyPrefix,
                        field: ShareSyncFilterField.excludePatterns,
                        label: s.shareSyncFilterExcludePatternsLabel,
                        hint: s.shareSyncFilterExcludePatternsHint,
                        enabled: enabled,
                        helperStyle: helperStyle,
                      ),
                      _ruleField(
                        context,
                        s,
                        draft: draft,
                        keyPrefix: keyPrefix,
                        field: ShareSyncFilterField.excludePaths,
                        label: s.shareSyncFilterExcludePathsLabel,
                        hint: s.shareSyncFilterExcludePathsHint,
                        enabled: enabled,
                        helperStyle: helperStyle,
                      ),
                      _ruleField(
                        context,
                        s,
                        draft: draft,
                        keyPrefix: keyPrefix,
                        field: ShareSyncFilterField.includeRegexPatterns,
                        label: s.shareSyncFilterIncludeRegexPatternsLabel,
                        hint: s.shareSyncFilterIncludeRegexPatternsHint,
                        enabled: enabled,
                        helperStyle: helperStyle,
                      ),
                      _ruleField(
                        context,
                        s,
                        draft: draft,
                        keyPrefix: keyPrefix,
                        field: ShareSyncFilterField.excludeRegexPatterns,
                        label: s.shareSyncFilterExcludeRegexPatternsLabel,
                        hint: s.shareSyncFilterExcludeRegexPatternsHint,
                        enabled: enabled,
                        helperStyle: helperStyle,
                      ),
                      _ruleField(
                        context,
                        s,
                        draft: draft,
                        keyPrefix: keyPrefix,
                        field: ShareSyncFilterField.includePaths,
                        label: s.shareSyncFilterIncludePathsLabel,
                        hint: s.shareSyncFilterIncludePathsHint,
                        enabled: enabled,
                        helperStyle: helperStyle,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        s.shareSyncFilterGlobNote,
                        key: ValueKey<String>('$keyPrefix-filters-syntax-note'),
                        style: noteStyle,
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

  Widget _ruleField(
    BuildContext context,
    AppStrings s, {
    required ShareSyncAdvancedDraft draft,
    required String keyPrefix,
    required ShareSyncFilterField field,
    required String label,
    required String hint,
    required bool enabled,
    required TextStyle helperStyle,
  }) {
    final AppPalette palette = context.palette;
    final int count = draft.parsedFilter(field).length;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: TextField(
        key: ValueKey<String>('$keyPrefix-filter-${field.keySlug}'),
        controller: draft.filterController(field),
        enabled: enabled,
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
          labelText: label,
          hintText: hint,
          helperText: count > 0 ? s.shareSyncFiltersSummary(count) : null,
          helperStyle: helperStyle,
          alignLabelWithHint: true,
          prefixIcon: Padding(
            padding: const EdgeInsets.only(left: 10, right: 6, bottom: 16),
            child: Icon(
              field == ShareSyncFilterField.excludePaths ||
                      field == ShareSyncFilterField.includePaths
                  ? Icons.folder_outlined
                  : field == ShareSyncFilterField.includeRegexPatterns ||
                        field == ShareSyncFilterField.excludeRegexPatterns
                  ? Icons.code_rounded
                  : Icons.texture_outlined,
              size: 17,
              color: palette.textTertiary,
            ),
          ),
        ),
      ),
    );
  }
}
