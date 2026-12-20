import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/desktop/desktop_providers.dart';
import '../../core/desktop/desktop_shell_controller.dart';
import '../../core/desktop/global_hotkey.dart';
import '../../core/desktop/global_hotkey_bridge.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/settings/app_preferences.dart';
import '../../core/settings/preferences_controller.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_tokens.dart';
import '../../core/utils/app_formatters.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../features/auth/account_manager_sheet.dart';
import '../../features/auth/auth_controller.dart';
import '../../features/auth/widgets/user_avatar.dart';
import '../../shared/widgets/brand_mark.dart';
import '../../shared/widgets/page_header.dart';
import 'transfer_storage_section.dart';

/// Settings: account, appearance (light / dark / system), language (system /
/// 中文 / EN), desktop integration (Windows only: close to tray, launch at
/// startup) and an about section. Changes apply instantly and are persisted
/// through [PreferencesController] → [SettingsStore].
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final ThemeMode themeMode = ref.watch(themeModeProvider);
    final AppLocalePreference locale = ref.watch(localePreferenceProvider);
    // Only present during a real Windows desktop launch (or a test that
    // injects a fake-backed controller): Android/web/tests hide the section.
    final DesktopShellController? desktopShell = ref.watch(
      desktopShellControllerProvider,
    );
    final bool hasSettingsConfig =
        ref.watch(settingsRepositoryProvider) != null;
    final bool desktop =
        MediaQuery.sizeOf(context).width >= AppBreakpoints.compact;
    final double horizontal = desktop
        ? AppSizes.desktopPageHPad
        : AppSizes.compactPageHPad;
    final double top = desktop ? AppSpacing.xxl : AppSpacing.md;

    final String themeDescription = switch (themeMode) {
      ThemeMode.system => s.themeSystemDescription,
      ThemeMode.light => s.themeLightDescription,
      ThemeMode.dark => s.themeDarkDescription,
    };

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        horizontal,
        top,
        horizontal,
        AppSpacing.xxxl,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 840),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              PageHeader(
                title: s.settingsTitle,
                subtitle: desktop ? s.settingsSubtitle : null,
              ),
              const SizedBox(height: AppSpacing.xxl),
              const _SettingsAccountSection(),
              if (hasSettingsConfig) ...<Widget>[
                const SizedBox(height: AppSpacing.xxl),
                _SectionLabel(s.settingsTransferStorage),
                const SizedBox(height: AppSpacing.sm),
                const SettingsTransferStorageSection(),
              ],
              const SizedBox(height: AppSpacing.xxl),
              _SectionLabel(s.settingsAppearance),
              const SizedBox(height: AppSpacing.sm),
              _SettingsCard(
                children: <Widget>[
                  _PreferenceTile(
                    icon: Icons.contrast_rounded,
                    title: s.settingsTheme,
                    subtitle: themeDescription,
                    control: SegmentedButton<ThemeMode>(
                      key: const ValueKey<String>('settings-theme-mode'),
                      showSelectedIcon: false,
                      segments: <ButtonSegment<ThemeMode>>[
                        ButtonSegment<ThemeMode>(
                          value: ThemeMode.system,
                          label: Text(s.themeSystem),
                          icon: const Icon(
                            Icons.brightness_auto_rounded,
                            size: 16,
                          ),
                        ),
                        ButtonSegment<ThemeMode>(
                          value: ThemeMode.light,
                          label: Text(s.themeLight),
                          icon: const Icon(Icons.light_mode_outlined, size: 16),
                        ),
                        ButtonSegment<ThemeMode>(
                          value: ThemeMode.dark,
                          label: Text(s.themeDark),
                          icon: const Icon(Icons.dark_mode_outlined, size: 16),
                        ),
                      ],
                      selected: <ThemeMode>{themeMode},
                      onSelectionChanged: (Set<ThemeMode> selection) => ref
                          .read(preferencesControllerProvider.notifier)
                          .setThemeMode(selection.first),
                    ),
                  ),
                  const _SettingsDivider(),
                  _PreferenceTile(
                    icon: Icons.translate_rounded,
                    title: s.settingsLanguage,
                    subtitle: s.settingsLanguageDescription,
                    control: SegmentedButton<AppLocalePreference>(
                      key: const ValueKey<String>('settings-locale-mode'),
                      showSelectedIcon: false,
                      segments: <ButtonSegment<AppLocalePreference>>[
                        ButtonSegment<AppLocalePreference>(
                          value: AppLocalePreference.system,
                          label: Text(s.localeSystem),
                        ),
                        ButtonSegment<AppLocalePreference>(
                          value: AppLocalePreference.zh,
                          label: Text(s.localeChinese),
                        ),
                        ButtonSegment<AppLocalePreference>(
                          value: AppLocalePreference.en,
                          label: Text(s.localeEnglish),
                        ),
                      ],
                      selected: <AppLocalePreference>{locale},
                      onSelectionChanged:
                          (Set<AppLocalePreference> selection) => ref
                              .read(preferencesControllerProvider.notifier)
                              .setLocale(selection.first),
                    ),
                  ),
                ],
              ),
              if (desktopShell != null) ...<Widget>[
                const SizedBox(height: AppSpacing.xxl),
                const _SettingsDesktopSection(),
              ],
              const SizedBox(height: AppSpacing.xxl),
              _SectionLabel(s.settingsAbout),
              const SizedBox(height: AppSpacing.sm),
              _SettingsCard(
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.all(AppSpacing.xl),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const BrandMark(size: 46),
                        const SizedBox(width: AppSpacing.lg),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                s.appName,
                                style: Theme.of(context).textTheme.titleLarge
                                    ?.copyWith(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w700,
                                      color: palette.textPrimary,
                                    ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                s.appStageLabel,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: palette.primary,
                                ),
                              ),
                              const SizedBox(height: AppSpacing.sm),
                              Text(
                                s.aboutDescription,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  height: 1.65,
                                  color: palette.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const _SettingsDivider(),
                  _InfoTile(
                    icon: Icons.tag_rounded,
                    label: s.aboutVersion,
                    value: s.aboutVersionValue,
                  ),
                  _InfoTile(
                    icon: Icons.memory_rounded,
                    label: s.aboutCore,
                    value: s.aboutCoreValue,
                  ),
                  _InfoTile(
                    icon: Icons.cable_rounded,
                    label: s.aboutTransport,
                    value: s.aboutTransportValue,
                  ),
                  _InfoTile(
                    icon: Icons.layers_outlined,
                    label: s.aboutStage,
                    value: s.aboutStageValue,
                  ),
                  const _SettingsDivider(),
                  _LinkTile(
                    key: const ValueKey<String>('settings-licenses'),
                    icon: Icons.description_outlined,
                    label: s.aboutLicenses,
                    onTap: () => showLicensePage(
                      context: context,
                      applicationName: s.appName,
                      applicationVersion: '0.1.0',
                      applicationLegalese: 'BaiduPCS-Rust · Flutter client',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xxl),
              Center(
                child: Text(
                  s.settingsFooter,
                  style: TextStyle(fontSize: 11.5, color: palette.textTertiary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          height: 1.3,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
          color: context.palette.textTertiary,
        ),
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.xl),
        border: Border.all(color: palette.border),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: palette.shadow.withValues(
              alpha: context.isDark ? 0.22 : 0.04,
            ),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

class _SettingsDivider extends StatelessWidget {
  const _SettingsDivider();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
      child: Divider(
        height: 1,
        color: context.palette.border.withValues(alpha: 0.75),
      ),
    );
  }
}

class _PreferenceTile extends StatelessWidget {
  const _PreferenceTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.control,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget control;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final ThemeData theme = Theme.of(context);
    final Widget labelBlock = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          width: 34,
          height: 34,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: palette.primarySoft,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 18, color: palette.primary),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                title,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: palette.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.6,
                  color: palette.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ],
    );

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final bool wide = constraints.maxWidth >= 600;
        if (wide) {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: Row(
              children: <Widget>[
                Expanded(child: labelBlock),
                const SizedBox(width: AppSpacing.lg),
                control,
              ],
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              labelBlock,
              const SizedBox(height: 14),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: control,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SettingsAccountSection extends ConsumerStatefulWidget {
  const _SettingsAccountSection();

  @override
  ConsumerState<_SettingsAccountSection> createState() =>
      _SettingsAccountSectionState();
}

class _SettingsAccountSectionState
    extends ConsumerState<_SettingsAccountSection> {
  bool _loggingOut = false;

  Future<void> _confirmLogout() async {
    if (_loggingOut) return;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        final AppStrings dialogStrings = AppStrings.of(dialogContext);
        final AppPalette palette = dialogContext.palette;
        return AlertDialog(
          icon: Icon(Icons.logout_rounded, color: palette.danger),
          title: Text(dialogStrings.logoutConfirmTitle),
          content: Text(dialogStrings.logoutConfirmBody),
          actions: <Widget>[
            TextButton(
              key: const ValueKey<String>('logout-cancel'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(dialogStrings.actionCancel),
            ),
            FilledButton(
              key: const ValueKey<String>('logout-confirm'),
              style: FilledButton.styleFrom(
                backgroundColor: palette.danger,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(dialogStrings.actionLogout),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    setState(() => _loggingOut = true);
    try {
      await ref.read(authControllerProvider.notifier).logout();
      // Success: the app gate swaps to the login page on the next frame.
    } catch (error) {
      if (!mounted) return;
      setState(() => _loggingOut = false);
      final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
        context,
      );
      if (messenger != null) {
        final String message = authErrorText(error, AppStrings.of(context));
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(message),
              behavior: SnackBarBehavior.floating,
            ),
          );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AuthUser? user = ref.watch(authUserProvider);
    if (user == null) return const SizedBox.shrink();
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final double? usage = user.storageUsage;
    final int? used = user.usedSpace;
    final int? total = user.totalSpace;
    final String? vip = user.vipBadge;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _SectionLabel(s.settingsAccount),
        const SizedBox(height: AppSpacing.sm),
        _SettingsCard(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.all(AppSpacing.xl),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      UserAvatar(
                        key: const ValueKey<String>('settings-account-avatar'),
                        user: user,
                        size: 54,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              runSpacing: 4,
                              children: <Widget>[
                                Text(
                                  user.displayName,
                                  key: const ValueKey<String>(
                                    'settings-account-name',
                                  ),
                                  style: TextStyle(
                                    fontSize: 16,
                                    height: 1.25,
                                    fontWeight: FontWeight.w700,
                                    color: palette.textPrimary,
                                  ),
                                ),
                                if (vip != null)
                                  Container(
                                    key: const ValueKey<String>(
                                      'settings-account-vip',
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: palette.warningSoft,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        Icon(
                                          Icons.workspace_premium_rounded,
                                          size: 12,
                                          color: palette.warning,
                                        ),
                                        const SizedBox(width: 3),
                                        Text(
                                          vip,
                                          style: TextStyle(
                                            fontSize: 9.5,
                                            height: 1.2,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: 0.2,
                                            color: palette.warning,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '@${user.username} · UID ${user.uid}',
                              key: const ValueKey<String>(
                                'settings-account-meta',
                              ),
                              style: TextStyle(
                                fontSize: 11.8,
                                height: 1.45,
                                color: palette.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (usage != null &&
                      used != null &&
                      total != null) ...<Widget>[
                    const SizedBox(height: 18),
                    Row(
                      children: <Widget>[
                        Text(
                          s.settingsStorageUsage,
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.3,
                            fontWeight: FontWeight.w500,
                            color: palette.textSecondary,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '${AppFormatters.bytes(used)} / ${AppFormatters.bytes(total)}',
                          key: const ValueKey<String>(
                            'settings-account-storage',
                          ),
                          style: TextStyle(
                            fontSize: 11.2,
                            height: 1.3,
                            color: palette.textSecondary,
                            fontFeatures: AppTypography.tabular,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        key: const ValueKey<String>(
                          'settings-account-storage-bar',
                        ),
                        value: usage,
                        minHeight: 6,
                        backgroundColor: palette.surfaceSubtle,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          palette.primary,
                        ),
                        semanticsLabel: s.settingsStorageUsage,
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonalIcon(
                      key: const ValueKey<String>(
                        'settings-account-manage-button',
                      ),
                      onPressed: _loggingOut
                          ? null
                          : () {
                              unawaited(showAccountManagerSheet(context));
                            },
                      icon: const Icon(Icons.switch_account_rounded, size: 17),
                      label: Text(s.accountManagerOpen),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 44),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      key: const ValueKey<String>('settings-logout-button'),
                      onPressed: _loggingOut
                          ? null
                          : () {
                              unawaited(_confirmLogout());
                            },
                      icon: _loggingOut
                          ? SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: palette.danger,
                              ),
                            )
                          : const Icon(Icons.logout_rounded, size: 17),
                      label: Text(s.actionLogout),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: palette.danger,
                        minimumSize: const Size(0, 44),
                        side: BorderSide(
                          color: palette.danger.withValues(alpha: 0.35),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Windows desktop integration preferences. Only rendered when a
/// [DesktopShellController] was injected (real Windows desktop launch, or a
/// widget test with a fake platform). All switches are driven by the shared
/// persisted [AppPreferences] so they survive restarts.
class _SettingsDesktopSection extends ConsumerStatefulWidget {
  const _SettingsDesktopSection();

  @override
  ConsumerState<_SettingsDesktopSection> createState() =>
      _SettingsDesktopSectionState();
}

class _SettingsDesktopSectionState
    extends ConsumerState<_SettingsDesktopSection> {
  bool _autoStartBusy = false;

  Future<void> _setCloseToTray(bool value) async {
    // Apply to the running shell first so the change is effective immediately,
    // then persist it with the other UI preferences.
    final DesktopShellController? desktop = ref.read(
      desktopShellControllerProvider,
    );
    desktop?.setCloseToTray(value);
    await ref
        .read(preferencesControllerProvider.notifier)
        .setCloseToTray(value);
  }

  /// The desktop notification controller watches
  /// `desktopNotificationsEnabledProvider`, so persisting the new value takes
  /// effect immediately (subscription is rebuilt enabled/disabled). If the
  /// injected store throws, the controller has already flipped in memory —
  /// keep the switch at the new value and warn that it may not survive a
  /// restart. (The production file store swallows write failures, so this
  /// banner is only reachable with a failing store.)
  Future<void> _setDesktopNotifications(bool value) async {
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    final String failureMessage = AppStrings.of(
      context,
    ).desktopNotificationsSaveFailed;
    try {
      await ref
          .read(preferencesControllerProvider.notifier)
          .setDesktopNotificationsEnabled(value);
    } catch (_) {
      if (!mounted) return;
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(failureMessage),
            behavior: SnackBarBehavior.floating,
          ),
        );
    }
  }

  String _hotkeyFailureText(AppStrings s, GlobalHotkeyFailure failure) {
    if (failure.isUnsupported) return s.desktopGlobalShortcutUnsupported;
    if (failure.isMissingPlugin) {
      return s.desktopGlobalShortcutChannelUnavailable;
    }
    final String detail = failure.message.trim();
    if (failure.windowsErrorCode != null) {
      return s.desktopGlobalShortcutFailedWithCode(
        failure.windowsErrorCode!,
        detail.isEmpty ? failure.code : detail,
      );
    }
    return s.desktopGlobalShortcutFailed(
      detail.isEmpty ? failure.code : detail,
    );
  }

  Future<void> _runHotkeyOperation(
    AppStrings s,
    Future<GlobalHotkeyOperationResult> Function() operation,
  ) async {
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    final GlobalHotkeyOperationResult result = await operation();
    if (!mounted) return;
    String? warning;
    if (result.failure != null) {
      warning = _hotkeyFailureText(s, result.failure!);
    } else if (result.saveFailed) {
      warning = s.desktopGlobalShortcutSaveFailed;
    }
    if (warning == null) return;
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(warning), behavior: SnackBarBehavior.floating),
      );
  }

  Future<void> _setGlobalShortcut(bool value) async {
    final GlobalHotkeyController? controller = ref.read(
      globalHotkeyControllerProvider,
    );
    if (controller == null || controller.isBusy) return;
    final AppStrings s = AppStrings.of(context);
    await _runHotkeyOperation(s, () => controller.setEnabled(value));
  }

  Future<void> _retryGlobalShortcut() async {
    final GlobalHotkeyController? controller = ref.read(
      globalHotkeyControllerProvider,
    );
    if (controller == null || controller.isBusy) return;
    final AppStrings s = AppStrings.of(context);
    await _runHotkeyOperation(s, controller.retry);
  }

  Widget _globalShortcutStatusRow(
    BuildContext context, {
    required Key key,
    required IconData icon,
    required Color color,
    required String text,
    Widget? trailing,
  }) {
    return Padding(
      key: key,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 1.5),
            child: Icon(icon, size: 15, color: color),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 11.5, height: 1.5, color: color),
            ),
          ),
          if (trailing != null) ...<Widget>[
            const SizedBox(width: AppSpacing.sm),
            trailing,
          ],
        ],
      ),
    );
  }

  Widget _buildGlobalShortcutTile(
    BuildContext context,
    AppStrings s,
    GlobalHotkeyController? controller,
    bool storedEnabled,
  ) {
    final AppPalette palette = context.palette;
    final GlobalHotkeyStatus status =
        controller?.status ?? const GlobalHotkeyStatus();
    final bool available = controller != null;
    final bool busy = available && status.busy;
    final Widget control = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (busy) ...<Widget>[
          const SizedBox(
            key: ValueKey<String>('settings-global-shortcut-spinner'),
            width: 15,
            height: 15,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: AppSpacing.sm),
        ],
        Switch(
          key: const ValueKey<String>('settings-global-shortcut'),
          value: available && storedEnabled,
          onChanged: available && !busy
              ? (bool value) => unawaited(_setGlobalShortcut(value))
              : null,
        ),
      ],
    );

    final List<Widget> children = <Widget>[
      _PreferenceTile(
        icon: Icons.keyboard_outlined,
        title: s.desktopGlobalShortcut,
        subtitle: s.desktopGlobalShortcutDescription,
        control: control,
      ),
    ];
    if (!available) {
      children.add(
        _globalShortcutStatusRow(
          context,
          key: const ValueKey<String>('settings-global-shortcut-unavailable'),
          icon: Icons.info_outline_rounded,
          color: palette.textSecondary,
          text: s.desktopGlobalShortcutUnavailable,
        ),
      );
    } else if (busy) {
      children.add(
        _globalShortcutStatusRow(
          context,
          key: const ValueKey<String>('settings-global-shortcut-busy'),
          icon: Icons.sync_rounded,
          color: palette.textSecondary,
          text: s.desktopGlobalShortcutBusy,
        ),
      );
    } else if (status.failure != null) {
      children.add(
        _globalShortcutStatusRow(
          context,
          key: const ValueKey<String>('settings-global-shortcut-error'),
          icon: Icons.error_outline_rounded,
          color: palette.danger,
          text: _hotkeyFailureText(s, status.failure!),
          trailing: TextButton(
            key: const ValueKey<String>('settings-global-shortcut-retry'),
            onPressed: () => unawaited(_retryGlobalShortcut()),
            child: Text(s.desktopGlobalShortcutRetry),
          ),
        ),
      );
    } else if (status.registered) {
      children.add(
        _globalShortcutStatusRow(
          context,
          key: const ValueKey<String>('settings-global-shortcut-status'),
          icon: Icons.check_circle_outline_rounded,
          color: palette.success,
          text: s.desktopGlobalShortcutActive,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  Future<void> _setLaunchAtStartup(bool value) async {
    if (_autoStartBusy) return;
    final DesktopShellController? desktop = ref.read(
      desktopShellControllerProvider,
    );
    if (desktop == null) return;
    final PreferencesController preferences = ref.read(
      preferencesControllerProvider.notifier,
    );
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(
      context,
    );
    final String failureMessage = AppStrings.of(context).desktopAutoStartFailed;
    setState(() => _autoStartBusy = true);
    final bool applied = await desktop.setAutoStart(value);
    if (!mounted) return;
    setState(() => _autoStartBusy = false);
    if (!applied) {
      // Keep the previous preference and switch position; explain the failure.
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(failureMessage),
            behavior: SnackBarBehavior.floating,
          ),
        );
      return;
    }
    await preferences.setLaunchAtStartup(value);
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final bool closeToTray = ref.watch(closeToTrayProvider);
    final bool launchAtStartup = ref.watch(launchAtStartupProvider);
    final bool desktopNotifications = ref.watch(
      desktopNotificationsEnabledProvider,
    );
    final bool globalShortcutEnabled = ref.watch(
      desktopGlobalShortcutEnabledProvider,
    );
    final GlobalHotkeyController? hotkeyController = ref.watch(
      globalHotkeyControllerProvider,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _SectionLabel(s.settingsDesktop),
        const SizedBox(height: AppSpacing.sm),
        _SettingsCard(
          children: <Widget>[
            _PreferenceTile(
              icon: Icons.minimize_rounded,
              title: s.desktopCloseToTray,
              subtitle: s.desktopCloseToTrayDescription,
              control: Switch(
                key: const ValueKey<String>('settings-close-to-tray'),
                value: closeToTray,
                onChanged: (bool value) => unawaited(_setCloseToTray(value)),
              ),
            ),
            const _SettingsDivider(),
            _PreferenceTile(
              icon: Icons.power_settings_new_rounded,
              title: s.desktopLaunchAtStartup,
              subtitle: s.desktopLaunchAtStartupDescription,
              control: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (_autoStartBusy) ...<Widget>[
                    const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                  ],
                  Switch(
                    key: const ValueKey<String>('settings-launch-at-startup'),
                    value: launchAtStartup,
                    onChanged: _autoStartBusy
                        ? null
                        : (bool value) => unawaited(_setLaunchAtStartup(value)),
                  ),
                ],
              ),
            ),
            const _SettingsDivider(),
            _PreferenceTile(
              icon: Icons.notifications_active_outlined,
              title: s.desktopNotifications,
              subtitle: s.desktopNotificationsDescription,
              control: Switch(
                key: const ValueKey<String>('settings-desktop-notifications'),
                value: desktopNotifications,
                onChanged: (bool value) =>
                    unawaited(_setDesktopNotifications(value)),
              ),
            ),
            const _SettingsDivider(),
            ListenableBuilder(
              listenable:
                  hotkeyController?.statusListenable ??
                  const AlwaysStoppedAnimation<double>(0),
              builder: (BuildContext context, Widget? _) =>
                  _buildGlobalShortcutTile(
                    context,
                    s,
                    hotkeyController,
                    globalShortcutEnabled,
                  ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(top: 1.5),
                child: Icon(
                  Icons.info_outline_rounded,
                  size: 13,
                  color: palette.textTertiary,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  s.desktopSectionNote,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.55,
                    color: palette.textTertiary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _InfoTile extends StatelessWidget {
  const _InfoTile({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 17, color: palette.textTertiary),
          const SizedBox(width: 10),
          Text(
            label,
            style: TextStyle(fontSize: 12.5, color: palette.textSecondary),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: palette.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LinkTile extends StatelessWidget {
  const _LinkTile({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        hoverColor: palette.primary.withValues(alpha: 0.04),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          child: Row(
            children: <Widget>[
              Icon(icon, size: 17, color: palette.textTertiary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: palette.textSecondary,
                  ),
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: palette.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
