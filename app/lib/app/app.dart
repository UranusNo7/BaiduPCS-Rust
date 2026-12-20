import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/desktop/desktop_providers.dart';
import '../core/desktop/desktop_shell_controller.dart';
import '../core/desktop/desktop_tray_labels.dart';
import '../core/desktop/global_hotkey_bridge.dart';
import '../core/l10n/app_strings.dart';
import '../core/settings/app_preferences.dart';
import '../core/settings/preferences_controller.dart';
import '../core/storage/android_storage_widgets.dart';
import '../core/theme/app_theme.dart';
import '../core/theme/app_tokens.dart';
import '../data/models.dart';
import '../features/auth/auth_controller.dart';
import '../features/auth/auth_gate_views.dart';
import '../features/auth/login_page.dart';
import 'router.dart';

/// Root widget: wires router, theme mode, locale, responsive density and the
/// authentication gate.
///
/// When nobody is signed in (`AuthController` → `AsyncData(null)`) the router
/// is not mounted at all; the user sees [LoginPage] inside a plain
/// [MaterialApp] (so the page still has a Navigator / overlay / snackbars).
/// After a successful login the router mounts and lands on `/files`; files /
/// transfer controllers were invalidated by [AuthController] so they refetch.
class BaiduPcsApp extends ConsumerWidget {
  const BaiduPcsApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // App-level system hotkey: keep the controller created at the root (not
    // inside AppShell) so hiding/logging out does not unregister Ctrl+Alt+Shift+B;
    // it stays active on the login page and after account switches. No-op
    // (null) in tests, Android/web, demo mode and failed desktop/Core starts.
    ref.watch(globalHotkeyControllerProvider);
    final GoRouter router = ref.watch(routerProvider);
    final ThemeMode themeMode = ref.watch(themeModeProvider);
    final AppLocalePreference localePreference = ref.watch(
      localePreferenceProvider,
    );
    final AsyncValue<AuthUser?> auth = ref.watch(authControllerProvider);

    ref.listen<AsyncValue<AuthUser?>>(authControllerProvider, (
      AsyncValue<AuthUser?>? previous,
      AsyncValue<AuthUser?> next,
    ) {
      final AuthUser? before = previous?.value;
      final AuthUser? after = next.value;
      if (before == null && after != null) {
        // Returning from the login gate always lands on the files workspace,
        // regardless of where the router was when the session ended.
        router.go('/files');
      }
    });

    // Keep the native tray menu in sync with the interface language. The
    // controller is null on Android/web/tests, so this is a no-op there.
    ref.listen<AppLocalePreference>(localePreferenceProvider, (
      AppLocalePreference? previous,
      AppLocalePreference next,
    ) {
      final DesktopShellController? desktop = ref.read(
        desktopShellControllerProvider,
      );
      if (desktop == null) return;
      unawaited(
        desktop.updateTrayLabels(
          desktopTrayLabelsFor(
            next,
            systemLocale: PlatformDispatcher.instance.locale,
          ),
        ),
      );
    });

    Widget plainApp(Widget home) {
      return MaterialApp(
        title: 'BaiduPCS',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: themeMode,
        locale: localePreference.locale,
        supportedLocales: AppStrings.supportedLocales,
        localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
          AppStrings.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        localeResolutionCallback: _resolveLocale,
        builder: _appBuilder,
        home: home,
      );
    }

    if (auth.hasError && !auth.hasValue) {
      return plainApp(
        AuthErrorView(
          error: auth.error,
          onRetry: () => ref.invalidate(authControllerProvider),
        ),
      );
    }
    if (auth.isLoading && !auth.hasValue) {
      return plainApp(const AuthLoadingView());
    }
    if (auth.value == null) {
      return plainApp(const LoginPage());
    }

    return MaterialApp.router(
      title: 'BaiduPCS',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: themeMode,
      routerConfig: router,
      locale: localePreference.locale,
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        AppStrings.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      localeResolutionCallback: _resolveLocale,
      builder: _appBuilder,
    );
  }
}

Locale? _resolveLocale(Locale? locale, Iterable<Locale> supportedLocales) {
  if (locale != null) {
    for (final Locale supported in supportedLocales) {
      if (supported.languageCode == locale.languageCode) {
        return supported;
      }
    }
  }
  // Chinese-first fallback for unsupported system locales.
  return supportedLocales.first;
}

Widget _appBuilder(BuildContext context, Widget? child) {
  final ThemeData theme = Theme.of(context);
  final bool desktop =
      MediaQuery.sizeOf(context).width >= AppBreakpoints.compact;
  return Theme(
    data: theme.copyWith(
      visualDensity: desktop ? VisualDensity.compact : VisualDensity.standard,
    ),
    child: AndroidStoragePermissionHost(
      child: child ?? const SizedBox.shrink(),
    ),
  );
}
