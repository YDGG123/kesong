import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPage;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform, ValueNotifier;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'theme/tokens.dart';

import '../features/account/cloud_playlist_page.dart';
import '../features/account/public_playlist_page.dart';
import '../features/account/daily_page.dart';
import '../features/account/fm_page.dart';
import '../features/account/models/account_models.dart';
import '../features/audio_effects/audio_effects_page.dart';
import '../features/design/design_system_page.dart';
import '../features/library/cache_page.dart';
import '../features/library/library_page.dart';
import '../features/library/recents_page.dart';
import '../features/local_music/local_collection_pages.dart';
import '../features/local_music/local_library_models.dart';
import '../features/local_music/local_music_page.dart';
import '../features/local_music/local_playlist_pages.dart';
import '../features/player/player_page.dart';
import '../features/plugins/ui/plugin_detail_page.dart';
import '../features/plugins/ui/plugins_page.dart';
import '../features/search/search_page.dart';
import '../features/player/models/search_playlist.dart';
import '../features/settings/diagnostics_page.dart';
import '../features/settings/disliked_page.dart';
import '../features/settings/settings_page.dart';
import '../features/settings/open_source_page.dart';
import '../features/shell/app_shell.dart';
import '../features/shell/kesong_branch_pager.dart';
import '../core/diagnostics/kesong_navigation_log.dart';

/// 全局 Navigator key：应用级弹层（如分享/打开插件时的安装确认）使用。
final GlobalKey<NavigatorState> kesongNavigatorKey =
    GlobalKey<NavigatorState>();

GoRouter createKesongRouter({
  ValueNotifier<int>? shellPopupCount,
  bool localMusicTab = false,
  String initialLocation = '/search',
}) {
  final popupCount = shellPopupCount ?? ValueNotifier<int>(0);
  return GoRouter(
    navigatorKey: kesongNavigatorKey,
    initialLocation: initialLocation,
    observers: <NavigatorObserver>[KesongNavigationLogObserver()],
    routes: <RouteBase>[
      StatefulShellRoute(
        builder: (context, state, navigationShell) => AppShell(
          navigationShell: navigationShell,
          shellPopupCount: popupCount,
        ),
        navigatorContainerBuilder: (context, navigationShell, children) =>
            KesongBranchPager(
              currentIndex: navigationShell.currentIndex,
              onBranchSelected: (index) => navigationShell.goBranch(index),
              children: children,
            ),
        branches: <StatefulShellBranch>[
          StatefulShellBranch(
            preload: true,
            observers: <NavigatorObserver>[_ShellPopupObserver(popupCount)],
            routes: <RouteBase>[
              GoRoute(
                path: '/search',
                name: 'search',
                builder: (context, state) => const SearchPage(),
              ),
            ],
          ),
          if (localMusicTab)
            StatefulShellBranch(
              preload: true,
              observers: <NavigatorObserver>[_ShellPopupObserver(popupCount)],
              routes: <RouteBase>[
                GoRoute(
                  path: '/local-music',
                  name: 'localMusicTab',
                  builder: (context, state) => const LocalMusicPage(),
                ),
              ],
            ),
          StatefulShellBranch(
            preload: true,
            observers: <NavigatorObserver>[_ShellPopupObserver(popupCount)],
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
          logKesongPlayerRouteBuild(
            name: state.name ?? 'player',
            path: state.uri.path,
          );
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
            transitionDuration: KesongMotion.slow,
            reverseTransitionDuration: KesongMotion.normal,
            child: const PlayerPage(),
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  final curved = CurvedAnimation(
                    parent: animation,
                    curve: KesongMotion.emphasized,
                    reverseCurve: KesongMotion.exit,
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
        path: '/public-playlist',
        name: 'public-playlist',
        builder: (context, state) {
          final extra = state.extra;
          if (extra is SearchPlaylist) {
            return PublicPlaylistPage(playlist: extra);
          }
          return const _RouteErrorPage(message: '歌单信息丢了，请返回搜索重试');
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
      if (!localMusicTab)
        GoRoute(
          path: '/local-music',
          name: 'localMusic',
          builder: (context, state) => const LocalMusicPage(),
        ),
      GoRoute(
        path: '/local-music/collection',
        name: 'localMusicCollection',
        builder: (context, state) {
          final type = LocalCollectionType.fromName(
            state.uri.queryParameters['type'],
          );
          final key = state.uri.queryParameters['key'] ?? '';
          if (type == null || key.isEmpty) {
            return const _RouteErrorPage(message: '本地合集信息丢了，请返回重试');
          }
          return LocalCollectionDetailPage(type: type, collectionKey: key);
        },
      ),
      GoRoute(
        path: '/local-music/playlist/:id',
        name: 'localMusicPlaylist',
        builder: (context, state) => LocalPlaylistDetailPage(
          playlistId: state.pathParameters['id'] ?? '',
        ),
      ),
      GoRoute(
        path: '/settings',
        name: 'settings',
        builder: (context, state) => const SettingsPage(),
      ),
      GoRoute(
        path: '/plugins',
        name: 'plugins',
        pageBuilder: (context, state) =>
            _secondaryPage(state, const PluginsPage()),
      ),
      GoRoute(
        path: '/plugins/:id',
        name: 'pluginDetail',
        pageBuilder: (context, state) => _secondaryPage(
          state,
          PluginDetailPage(pluginId: state.pathParameters['id'] ?? ''),
        ),
      ),
      GoRoute(
        path: '/open-source',
        name: 'openSource',
        pageBuilder: (context, state) =>
            _secondaryPage(state, const OpenSourcePage()),
      ),
      GoRoute(
        path: '/diagnostics',
        name: 'diagnostics',
        pageBuilder: (context, state) =>
            _secondaryPage(state, const DiagnosticsPage()),
      ),
      GoRoute(
        path: '/audio-effects',
        name: 'audioEffects',
        pageBuilder: (context, state) =>
            _secondaryPage(state, const AudioEffectsPage()),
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

/// 统计壳层各 Tab 分支里打开中的弹层路由（底部弹层、对话框等 PopupRoute），
class _ShellPopupObserver extends NavigatorObserver {
  _ShellPopupObserver(this.popupCount);

  final ValueNotifier<int> popupCount;
  final Set<Route<dynamic>> _activePopups = <Route<dynamic>>{};

  void _add(Route<dynamic>? route) {
    if (route is PopupRoute && _activePopups.add(route)) {
      popupCount.value = popupCount.value + 1;
    }
  }

  void _remove(Route<dynamic>? route) {
    if (route != null && _activePopups.remove(route)) {
      popupCount.value = popupCount.value > 0 ? popupCount.value - 1 : 0;
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _add(route);
    super.didPush(route, previousRoute);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _remove(route);
    super.didPop(route, previousRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _remove(route);
    super.didRemove(route, previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _remove(oldRoute);
    _add(newRoute);
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
  }
}

/// 二级页面转场：iOS 用原生推入（支持左缘右滑返回），其它平台沿用默认转场。
Page<void> _secondaryPage(GoRouterState state, Widget child) {
  if (defaultTargetPlatform == TargetPlatform.iOS) {
    return CupertinoPage<void>(
      key: state.pageKey,
      name: state.name,
      child: child,
    );
  }
  return MaterialPage<void>(key: state.pageKey, name: state.name, child: child);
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
