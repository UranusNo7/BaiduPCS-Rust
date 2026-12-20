import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/files/files_page.dart';
import '../features/backup/backup_page.dart';
import '../features/more/more_page.dart';
import '../features/not_found/not_found_page.dart';
import '../features/offline/offline_page.dart';
import '../features/shares/shares_page.dart';
import '../features/share_sync/share_sync_page.dart';
import '../features/settings/settings_page.dart';
import '../features/transfers/transfers_page.dart';
import 'shell/app_shell.dart';
import 'shell/nav_destinations.dart';

final routerProvider = Provider<GoRouter>((Ref ref) {
  final GoRouter router = createAppRouter();
  ref.onDispose(router.dispose);
  return router;
});

/// Builds the app router. Exposed separately so tests can create an isolated
/// router with a specific [initialLocation] when needed.
GoRouter createAppRouter({String initialLocation = '/files'}) {
  return GoRouter(
    initialLocation: initialLocation,
    debugLogDiagnostics: false,
    redirect: (BuildContext context, GoRouterState state) {
      final String path = state.uri.path;
      if (path == '/transfers' || path == '/transfers/') {
        return '/transfers/downloads';
      }
      return null;
    },
    routes: <RouteBase>[
      StatefulShellRoute.indexedStack(
        builder:
            (
              BuildContext context,
              GoRouterState state,
              StatefulNavigationShell navigationShell,
            ) => AppShell(navigationShell: navigationShell),
        branches: <StatefulShellBranch>[
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: filesDestination.path,
                name: 'files',
                builder: (BuildContext context, GoRouterState state) =>
                    const FilesPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            initialLocation: '/transfers/downloads',
            routes: <RouteBase>[
              GoRoute(
                path: transfersDestination.path,
                name: 'transfers',
                redirect: (BuildContext context, GoRouterState state) {
                  final String path = state.uri.path;
                  if (path == '/transfers' || path == '/transfers/') {
                    return '/transfers/downloads';
                  }
                  return null;
                },
                routes: <RouteBase>[
                  GoRoute(
                    path: ':tab',
                    redirect: (BuildContext context, GoRouterState state) {
                      final String? slug = state.pathParameters['tab'];
                      final TransferTab? tab = TransferTab.fromSlug(slug);
                      if (tab == null) {
                        return '/transfers/downloads';
                      }
                      if (tab.slug != slug) {
                        return '/transfers/${tab.slug}';
                      }
                      return null;
                    },
                    builder: (BuildContext context, GoRouterState state) {
                      final TransferTab tab =
                          TransferTab.fromSlug(state.pathParameters['tab']) ??
                          TransferTab.downloads;
                      return TransfersPage(tab: tab);
                    },
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: sharesDestination.path,
                name: 'shares',
                builder: (BuildContext context, GoRouterState state) =>
                    const SharesPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: backupDestination.path,
                name: 'backup',
                builder: (BuildContext context, GoRouterState state) =>
                    const BackupPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: shareSyncDestination.path,
                name: 'share-sync',
                builder: (BuildContext context, GoRouterState state) =>
                    const ShareSyncPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: offlineDestination.path,
                name: 'offline',
                builder: (BuildContext context, GoRouterState state) =>
                    const OfflinePage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: moreDestination.path,
                name: 'more',
                builder: (BuildContext context, GoRouterState state) =>
                    const MorePage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: settingsDestination.path,
                name: 'settings',
                builder: (BuildContext context, GoRouterState state) =>
                    const SettingsPage(),
              ),
            ],
          ),
        ],
      ),
    ],
    errorBuilder: (BuildContext context, GoRouterState state) =>
        const NotFoundPage(),
  );
}
