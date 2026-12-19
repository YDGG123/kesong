import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPage;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'theme/tokens.dart';

import '../features/account/cloud_playlist_page.dart';
import '../features/account/daily_page.dart';
import '../features/account/fm_page.dart';
import '../features/account/models/account_models.dart';
import '../features/design/design_system_page.dart';
import '../features/library/cache_page.dart';
import '../features/library/library_page.dart';
import '../features/library/recents_page.dart';
import '../features/player/player_page.dart';
import '../features/search/search_page.dart';
import '../features/settings/disliked_page.dart';
import '../features/settings/settings_page.dart';
import '../features/shell/app_shell.dart';

GoRouter createMoeRouter() {
  return GoRouter(
    initialLocation: '/search',
    routes: <RouteBase>[
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AppShell(navigationShell: navigationShell),
        branches: <StatefulShellBranch>[
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: '/search',
                name: 'search',
                builder: (context, state) => const SearchPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: <RouteBase>[
              GoRoute(
                path: '/library',
                name: 'library',
                builder: (context, state) => const LibraryPage(),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/player',
        name: 'player',
        pageBuilder: (context, state) {
          // iOS 用原生推入转场，自带左侧边缘右滑返回手势。
          if (defaultTargetPlatform == TargetPlatform.iOS) {
            return CupertinoPage<void>(
              key: state.pageKey,
              name: state.name,
              arguments: state.extra,
              child: const PlayerPage(),
            );
          }
          return CustomTransitionPage<void>(
            key: state.pageKey,
            fullscreenDialog: true,
            transitionDuration: MoeMotion.slow,
            reverseTransitionDuration: MoeMotion.normal,
            child: const PlayerPage(),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  final curved = CurvedAnimation(
                    parent: animation,
                    curve: MoeMotion.emphasized,
                    reverseCurve: MoeMotion.exit,
                  );
                  return FadeTransition(
                    opacity: curved,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.07),
                        end: Offset.zero,
                      ).animate(curved),
                      child: child,
                    ),
                  );
                },
          );
        },
      ),
      GoRoute(
        path: '/daily',
        name: 'daily',
        builder: (context, state) => const DailyPage(),
      ),
      GoRoute(
        path: '/fm',
        name: 'fm',
        builder: (context, state) => const FmPage(),
      ),
      GoRoute(
        path: '/playlist',
        name: 'playlist',
        builder: (context, state) {
          final extra = state.extra;
          if (extra is CloudPlaylist) {
            return CloudPlaylistPage(playlist: extra);
          }
          return const _RouteErrorPage(message: '歌单信息丢了，请返回重试');
        },
      ),
      GoRoute(
        path: '/recents',
        name: 'recents',
        builder: (context, state) => const RecentsPage(),
      ),
      GoRoute(
        path: '/cache',
        name: 'cache',
        builder: (context, state) => const CachePage(),
      ),
      GoRoute(
        path: '/settings',
        name: 'settings',
        builder: (context, state) => const SettingsPage(),
      ),
      GoRoute(
        path: '/dislikes',
        name: 'dislikes',
        builder: (context, state) => const DislikedPage(),
      ),
      GoRoute(
        path: '/design',
        name: 'design',
        builder: (context, state) => const DesignSystemPage(),
      ),
    ],
    errorBuilder: (context, state) =>
        _RouteErrorPage(message: state.error?.toString() ?? '页面不存在'),
  );
}

class _RouteErrorPage extends StatelessWidget {
  const _RouteErrorPage({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Icon(Icons.error_outline_rounded, size: 40),
              const SizedBox(height: 12),
              Text(message, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              TextButton(
                onPressed: () => context.go('/search'),
                child: const Text('回到首页'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
