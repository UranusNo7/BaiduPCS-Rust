import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models.dart';
import '../../shared/widgets/app_snackbar.dart';
import 'auth_controller.dart';
import 'login_page.dart';
import 'widgets/user_avatar.dart';

/// Opens the account manager as a responsive modal bottom sheet.
///
/// Used by the desktop sidebar account card (extended + icon rail) and by the
/// settings account section (also the mobile entry point). The sheet itself
/// reads accounts through `AuthController.listAccountsForSwitch()` and performs
/// switching / adding / deleting through the same controller so the auth state
/// and per-account data caches stay consistent everywhere.
Future<void> showAccountManagerSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    sheetAnimationStyle: AppMotion.bottomSheet,
    backgroundColor: context.palette.surface,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (BuildContext sheetContext) {
      final MediaQueryData media = MediaQuery.of(sheetContext);
      return Padding(
        padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: media.size.height * 0.86),
          child: const AccountManagerSheet(),
        ),
      );
    },
  );
}

/// Saved-account list with switch / add / remove actions.
class AccountManagerSheet extends ConsumerStatefulWidget {
  const AccountManagerSheet({super.key});

  @override
  ConsumerState<AccountManagerSheet> createState() =>
      _AccountManagerSheetState();
}

class _AccountManagerSheetState extends ConsumerState<AccountManagerSheet> {
  List<AuthUser> _accounts = const <AuthUser>[];
  bool _loading = true;
  Object? _loadError;
  String? _errorText;
  String? _switchingUid;
  String? _deletingUid;
  bool _adding = false;

  bool get _busy => _switchingUid != null || _deletingUid != null || _adding;

  @override
  void initState() {
    super.initState();
    unawaited(_fetchAccounts());
  }

  Future<void> _fetchAccounts() async {
    try {
      final List<AuthUser> accounts = await ref
          .read(authControllerProvider.notifier)
          .listAccountsForSwitch();
      if (!mounted) return;
      setState(() {
        _accounts = accounts;
        _loading = false;
        _loadError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = error;
      });
    }
  }

  Future<void> _retryLoad() async {
    if (_busy) return;
    setState(() {
      _loading = true;
      _loadError = null;
      _errorText = null;
    });
    await _fetchAccounts();
  }

  Future<void> _switchTo(AuthUser account) async {
    if (_busy) return;
    final AppStrings s = AppStrings.of(context);
    setState(() {
      _switchingUid = account.uid;
      _errorText = null;
    });
    try {
      final AuthUser active = await ref
          .read(authControllerProvider.notifier)
          .switchAccount(account.uid);
      if (!mounted) return;
      // Account switch always lands at the files root for the new account so
      // no nested folder / search / transfer view of the old account lingers.
      GoRouter.maybeOf(context)?.go('/files');
      AppSnackBar.show(context, s.accountSwitched(active.displayName));
      Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _switchingUid = null;
        _errorText = authErrorText(error, AppStrings.of(context));
      });
    }
  }

  Future<void> _onDeletePressed(AuthUser account) async {
    if (_busy) return;
    final bool active = ref.read(authUserProvider)?.uid == account.uid;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        final AppStrings ds = AppStrings.of(dialogContext);
        final AppPalette palette = dialogContext.palette;
        return AlertDialog(
          icon: Icon(Icons.person_remove_outlined, color: palette.danger),
          title: Text(ds.accountDeleteConfirmTitle),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(ds.accountDeleteConfirmBody(account.displayName)),
              if (active) ...<Widget>[
                const SizedBox(height: 10),
                Text(
                  ds.accountDeleteActiveWarning,
                  key: const ValueKey<String>('account-delete-active-warning'),
                ),
              ],
            ],
          ),
          actions: <Widget>[
            TextButton(
              key: const ValueKey<String>('account-delete-cancel'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(ds.actionCancel),
            ),
            FilledButton(
              key: const ValueKey<String>('account-delete-confirm'),
              style: FilledButton.styleFrom(
                backgroundColor: palette.danger,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(ds.accountDeleteConfirmAction),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    await _performDelete(account, force: false);
  }

  Future<bool?> _confirmForceDelete(AuthUser account, CoreException conflict) {
    return showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        final AppStrings ds = AppStrings.of(dialogContext);
        final AppPalette palette = dialogContext.palette;
        return AlertDialog(
          icon: Icon(Icons.warning_amber_rounded, color: palette.warning),
          title: Text(ds.accountForceDeleteTitle),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(ds.accountForceDeleteBody(account.displayName)),
              const SizedBox(height: 10),
              Container(
                key: const ValueKey<String>('account-force-delete-detail'),
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: palette.warningSoft,
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
                child: Text(
                  conflict.message,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.45,
                    color: palette.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              key: const ValueKey<String>('account-force-delete-cancel'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(ds.actionCancel),
            ),
            FilledButton(
              key: const ValueKey<String>('account-force-delete-confirm'),
              style: FilledButton.styleFrom(
                backgroundColor: palette.danger,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(ds.accountForceDeleteAction),
            ),
          ],
        );
      },
    );
  }

  Future<void> _performDelete(AuthUser account, {required bool force}) async {
    if (!mounted) return;
    final String? beforeUid = ref.read(authUserProvider)?.uid;
    setState(() {
      _deletingUid = account.uid;
      _errorText = null;
    });
    try {
      await ref
          .read(authControllerProvider.notifier)
          .deleteAccount(account.uid, force: force);
      if (!mounted) return;
      final AuthUser? current = ref.read(authUserProvider);
      if (current == null) {
        // Deleting the last / active account signed the user out: the app gate
        // swaps to LoginPage and disposes this sheet on the next frame.
        return;
      }
      final bool activeChanged =
          beforeUid == account.uid || beforeUid != current.uid;
      setState(() => _deletingUid = null);
      await _fetchAccounts();
      if (!mounted) return;
      if (activeChanged) {
        GoRouter.maybeOf(context)?.go('/files');
        AppSnackBar.show(
          context,
          AppStrings.of(context).accountSwitched(current.displayName),
        );
      }
    } on CoreException catch (error) {
      if (!mounted) return;
      if (!force && error.code == 'conflict') {
        // The account still has running tasks: ask for explicit confirmation,
        // then retry with force=true.
        setState(() => _deletingUid = null);
        final bool? confirmed = await _confirmForceDelete(account, error);
        if (confirmed == true && mounted) {
          await _performDelete(account, force: true);
        }
        return;
      }
      setState(() {
        _deletingUid = null;
        _errorText = authErrorText(error, AppStrings.of(context));
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _deletingUid = null;
        _errorText = authErrorText(error, AppStrings.of(context));
      });
    }
  }

  Future<void> _openAddAccount() async {
    if (_busy) return;
    final AuthController controller = ref.read(authControllerProvider.notifier);
    final String? beforeUid = ref.read(authUserProvider)?.uid;
    setState(() {
      _adding = true;
      _errorText = null;
    });
    AuthUser? returned;
    try {
      returned = await Navigator.of(context, rootNavigator: true)
          .push<AuthUser?>(
            MaterialPageRoute<AuthUser?>(
              builder: (BuildContext context) =>
                  const LoginPage(addAccount: true),
            ),
          );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _adding = false;
        _errorText = authErrorText(error, AppStrings.of(context));
      });
      return;
    }
    if (!mounted) return;
    setState(() => _adding = false);
    try {
      // Confirm Core's actual active account and refresh data caches if the
      // active account changed outside AuthController's login path.
      final AuthUser? current = await controller.reconcileAfterExternalAuth();
      if (!mounted) return;
      await _fetchAccounts();
      if (!mounted) return;
      final bool changed = beforeUid != current?.uid;
      if (current != null && changed) {
        GoRouter.maybeOf(context)?.go('/files');
        AppSnackBar.show(
          context,
          AppStrings.of(context).accountAddedAndSwitched(current.displayName),
        );
      } else if (returned != null && current != null) {
        AppSnackBar.show(
          context,
          AppStrings.of(context).accountAdded(current.displayName),
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _errorText = authErrorText(error, AppStrings.of(context));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(context);
    final AppPalette palette = context.palette;
    final AuthUser? current = ref.watch(authUserProvider);
    final bool busy = _busy;
    return Material(
      key: const ValueKey<String>('account-manager-sheet'),
      color: palette.surface,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 10, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: palette.primarySoft,
                    borderRadius: BorderRadius.circular(AppRadii.lg),
                  ),
                  child: Icon(
                    Icons.switch_account_rounded,
                    size: 22,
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
                        s.accountManagerTitle,
                        key: const ValueKey<String>('account-manager-title'),
                        style: TextStyle(
                          fontSize: 18,
                          height: 1.25,
                          fontWeight: FontWeight.w700,
                          color: palette.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        s.accountManagerSubtitle,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.4,
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  key: const ValueKey<String>('account-manager-close'),
                  tooltip: s.actionClose,
                  onPressed: busy ? null : () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded, size: 20),
                  color: palette.textSecondary,
                ),
              ],
            ),
          ),
          if (_errorText != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Container(
                key: const ValueKey<String>('account-manager-error'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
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
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _errorText!,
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
            ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: _buildAccountsBody(context, s, palette, current),
            ),
          ),
          Divider(height: 1, color: palette.border),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                FilledButton.tonalIcon(
                  key: const ValueKey<String>('account-add-button'),
                  onPressed: busy
                      ? null
                      : () {
                          unawaited(_openAddAccount());
                        },
                  icon: _adding
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.person_add_alt_1_rounded, size: 18),
                  label: Text(s.accountAdd),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 44),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  s.accountAddHint,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.45,
                    color: palette.textTertiary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAccountsBody(
    BuildContext context,
    AppStrings s,
    AppPalette palette,
    AuthUser? current,
  ) {
    if (_loading && _accounts.isEmpty) {
      return Padding(
        key: const ValueKey<String>('account-manager-loading'),
        padding: const EdgeInsets.symmetric(vertical: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: palette.primary,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              s.accountManagerLoading,
              style: TextStyle(fontSize: 12, color: palette.textSecondary),
            ),
          ],
        ),
      );
    }
    if (_loadError != null && _accounts.isEmpty) {
      return Padding(
        key: const ValueKey<String>('account-manager-load-error'),
        padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.cloud_off_rounded,
              size: 30,
              color: palette.textTertiary,
            ),
            const SizedBox(height: 8),
            Text(
              s.accountManagerLoadError,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: palette.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              authErrorText(_loadError, s),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.45,
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const ValueKey<String>('account-manager-retry'),
              onPressed: _busy
                  ? null
                  : () {
                      unawaited(_retryLoad());
                    },
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: Text(s.actionRetry),
            ),
          ],
        ),
      );
    }
    if (_accounts.isEmpty) {
      return Padding(
        key: const ValueKey<String>('account-manager-empty'),
        padding: const EdgeInsets.symmetric(vertical: 32),
        child: Center(
          child: Text(
            s.accountManagerEmpty,
            style: TextStyle(fontSize: 12.5, color: palette.textSecondary),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (int i = 0; i < _accounts.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: 8),
          _buildAccountTile(context, s, palette, _accounts[i], current),
        ],
        if (_loadError != null) ...<Widget>[
          const SizedBox(height: 8),
          Text(
            authErrorText(_loadError, s),
            key: const ValueKey<String>('account-manager-refresh-error'),
            style: TextStyle(fontSize: 11.5, color: palette.danger),
          ),
        ],
      ],
    );
  }

  Widget _buildAccountTile(
    BuildContext context,
    AppStrings s,
    AppPalette palette,
    AuthUser user,
    AuthUser? current,
  ) {
    final bool active = current != null && current.uid == user.uid;
    final bool switching = _switchingUid == user.uid;
    final bool deleting = _deletingUid == user.uid;
    final bool busy = _busy;
    final String? vip = user.vipBadge;
    final Color dangerColor = palette.danger;
    return Container(
      key: ValueKey<String>('account-item-${user.uid}'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: active
            ? palette.primarySoft.withValues(alpha: 0.5)
            : palette.surfaceSubtle,
        borderRadius: BorderRadius.circular(AppRadii.xl),
        border: Border.all(
          color: active
              ? palette.primary.withValues(alpha: 0.45)
              : palette.border.withValues(alpha: 0.8),
        ),
      ),
      child: Row(
        children: <Widget>[
          UserAvatar(user: user, size: 40),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    Text(
                      user.displayName,
                      key: ValueKey<String>('account-name-${user.uid}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color: palette.textPrimary,
                      ),
                    ),
                    if (vip != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: palette.warningSoft,
                          borderRadius: BorderRadius.circular(AppRadii.pill),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(
                              Icons.workspace_premium_rounded,
                              size: 11,
                              color: palette.warning,
                            ),
                            const SizedBox(width: 2),
                            Text(
                              vip,
                              style: TextStyle(
                                fontSize: 9,
                                height: 1.2,
                                fontWeight: FontWeight.w700,
                                color: palette.warning,
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (active)
                      Container(
                        key: ValueKey<String>(
                          'account-active-badge-${user.uid}',
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: palette.primary,
                          borderRadius: BorderRadius.circular(AppRadii.pill),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(
                              Icons.check_rounded,
                              size: 10,
                              color: palette.onPrimary,
                            ),
                            const SizedBox(width: 2),
                            Text(
                              s.accountActiveBadge,
                              style: TextStyle(
                                fontSize: 9,
                                height: 1.2,
                                fontWeight: FontWeight.w700,
                                color: palette.onPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  '@${user.username} · UID ${user.uid}',
                  key: ValueKey<String>('account-meta-${user.uid}'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.8,
                    height: 1.35,
                    color: palette.textTertiary,
                    fontFeatures: AppTypography.tabular,
                  ),
                ),
              ],
            ),
          ),
          if (!active) ...<Widget>[
            const SizedBox(width: 6),
            OutlinedButton(
              key: ValueKey<String>('account-switch-button-${user.uid}'),
              onPressed: busy
                  ? null
                  : () {
                      unawaited(_switchTo(user));
                    },
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 34),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
                textStyle: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: switching
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(s.accountSwitch),
            ),
          ],
          IconButton(
            key: ValueKey<String>('account-delete-button-${user.uid}'),
            tooltip: s.accountDeleteTooltip,
            onPressed: busy
                ? null
                : () {
                    unawaited(_onDeletePressed(user));
                  },
            icon: deleting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.delete_outline_rounded, size: 19),
            color: dangerColor,
            disabledColor: palette.textTertiary,
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
          ),
        ],
      ),
    );
  }
}
