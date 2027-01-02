import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/state/app_settings.dart';
import '../../app/theme/tokens.dart';
import '../../core/haptics.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_responsive.dart';
import '../../core/widgets/kesong_icon_button.dart';
import '../../core/widgets/kesong_image_cache.dart';
import '../../core/widgets/kesong_image_headers.dart';
import '../../core/widgets/kesong_network_image.dart';
import '../../core/widgets/kesong_mascot.dart';
import '../../core/widgets/kesong_playlist_cover.dart';
import '../../core/widgets/kesong_pressable.dart';
import '../../core/widgets/kesong_section_header.dart';
import '../../core/widgets/kesong_state_view.dart';
import '../account/active_account.dart';
import '../announcement/announcement_controller.dart';
import '../announcement/announcement_format.dart';
import '../announcement/announcement_models.dart';
import '../announcement/announcement_sheet.dart';
import '../account/cloud_library_controller.dart';
import '../account/models/account_models.dart';
import '../account/plugin_account_cloud.dart';
import '../player/dislike_controller.dart';
import '../local_music/local_music_controller.dart';
import '../player/models/track.dart';
import '../player/player_controller.dart';
import '../player/widgets/cover_art.dart';
import '../player/widgets/player_sheets.dart';
import '../plugins/auth/plugin_account_manager.dart';
import '../plugins/manager/plugin_update_notice.dart';
import '../plugins/manager/plugin_sources.dart';
import '../update/update_controller.dart';
import '../update/update_sheet.dart';
import 'cache_controller.dart';
import 'library_controller.dart';
import 'models/cache_models.dart';
import 'widgets/library_sheets.dart';

double? _downloadProgress(CacheState cache) {
  final active = cache.progress.values
      .where((progress) => progress.isActive)
      .toList(growable: false);
  if (active.isEmpty) return null;
  final fractions = active
      .map((progress) => progress.fraction)
      .whereType<double>()
      .toList(growable: false);
  if (fractions.isEmpty) return 0;
  return fractions.reduce((a, b) => a + b) / fractions.length;
}

class LibraryPage extends ConsumerWidget {
  const LibraryPage({super.key});

  Future<void> _newCloudPlaylist(BuildContext context, WidgetRef ref) async {
    final name = await showPlaylistNameDialog(context, title: '新建账号歌单');
    if (name == null || !context.mounted) return;
    try {
      final playlist = await ref
          .read(cloudLibraryControllerProvider.notifier)
          .createPlaylist(name);
      if (!context.mounted) return;
      context.push('/playlist', extra: playlist);
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final hasPlayer = ref.watch(
      playerControllerProvider.select((state) => state.hasTrack),
    );
    final active = ref.watch(activeAccountProvider);
    final account = active.state;
    final pluginReady = active.pluginReady;
    final cloud = ref.watch(cloudLibraryControllerProvider);
    final dislike = ref.watch(dislikeControllerProvider);
    final dislikeSyncSupported = ref.watch(dislikeSyncSupportedProvider);
    final library = ref.watch(libraryControllerProvider);
    final cache = ref.watch(cacheControllerProvider);
    final updateVersion = ref.watch(
      updateControllerProvider.select((state) => state.noticeVersion),
    );
    final pluginUpdates = ref.watch(pluginUpdateNoticeProvider);
    final announcementBanner = ref.watch(
      announcementControllerProvider.select((state) => state.bannerItem),
    );
    final hasAnnouncementUnread = ref.watch(
      announcementControllerProvider.select((state) => state.hasUnread),
    );
    final playlistsExpanded = ref.watch(
      appSettingsProvider.select((state) => state.accountPlaylistsExpanded),
    );
    final bottomNavLocalMusic = ref.watch(
      appSettingsProvider.select((state) => state.bottomNavLocalMusic),
    );
    final allLists = <CloudPlaylist>[
      ...cloud.ownPlaylists,
      ...cloud.savedPlaylists,
    ];

    void togglePlaylists() {
      KesongHaptics.selection();
      ref
          .read(appSettingsProvider.notifier)
          .setAccountPlaylistsExpanded(!playlistsExpanded);
    }

    if (kesongIsCompactLandscape(context)) {
      return _buildLibraryLandscape(
        context,
        ref,
        active,
        cloud,
        library,
        cache,
        updateVersion,
        pluginUpdates,
        announcementBanner,
        hasAnnouncementUnread,
        allLists,
        playlistsExpanded: playlistsExpanded,
        onTogglePlaylists: togglePlaylists,
        dislikeCount: dislike.items.length,
        dislikeSyncSupported: dislikeSyncSupported,
        bottomNavLocalMusic: bottomNavLocalMusic,
      );
    }

    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        onRefresh: () async {
          if (!account.isLoggedIn) return;
          await Future.wait(<Future<void>>[
            refreshActiveAccountRef(ref),
            ref.read(cloudLibraryControllerProvider.notifier).refreshAll(),
          ]);
        },
        child: ListView(
          // 内容不足一屏时也允许下拉刷新账号与歌单。
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            KesongGutter.page,
            14,
            KesongGutter.page,
            kesongShellBottomClearance(context, hasPlayer: hasPlayer),
          ),
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text('我的音乐', style: theme.textTheme.headlineMedium),
                      const SizedBox(height: 3),
                      Text('账号歌单、下载与最近播放', style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
                _HeaderIconAction(
                  buttonKey: const Key('library-downloads-entry'),
                  icon: Icons.download_rounded,
                  tooltip: '下载与缓存',
                  showDot: false,
                  progressKey: const Key('library-downloads-progress'),
                  progress: _downloadProgress(cache),
                  onTap: () => context.push('/cache'),
                ),
                const SizedBox(width: KesongSpace.xs),
                _HeaderIconAction(
                  buttonKey: const Key('library-plugins-entry'),
                  dotKey: const Key('library-plugins-entry-dot'),
                  icon: Icons.extension_rounded,
                  tooltip: '插件',
                  showDot: pluginUpdates.isNotEmpty,
                  onTap: () => context.push('/plugins'),
                ),
                const SizedBox(width: KesongSpace.xs),
                _HeaderIconAction(
                  dotKey: const Key('settings-update-dot'),
                  icon: Icons.tune_rounded,
                  tooltip: '设置与外观',
                  showDot: updateVersion != null || hasAnnouncementUnread,
                  onTap: () => context.push('/settings'),
                ),
              ],
            ),
            ..._buildTopBanner(
              context,
              ref,
              topGap: KesongSpace.md,
              updateVersion: updateVersion,
              announcementBanner: announcementBanner,
              pluginUpdates: pluginUpdates,
            ),
            const SizedBox(height: KesongSpace.lg),
            const _AccountCard(),
            const SizedBox(height: KesongSpace.md),
            _LikedHeroCard(
              account: account,
              cloud: cloud,
              pluginReady: pluginReady,
              sourceId: active.sourceId,
              sourceName: active.sourceName,
              onLogin: () => showActiveLoginSheet(context),
            ),
            const SizedBox(height: KesongSpace.sm),
            _DislikeEntryCard(
              count: dislike.items.length,
              loggedIn: account.isLoggedIn,
              pluginReady: pluginReady,
              syncSupported: dislikeSyncSupported,
              syncing: dislike.syncing,
              sourceName: active.sourceName,
              onTap: () => context.push('/dislikes'),
            ),
            const SizedBox(height: 26),
            KesongSectionHeader(
              title: '账号歌单',
              subtitle: !pluginReady
                  ? '启用账号插件后同步歌单'
                  : !account.isLoggedIn
                  ? '登录后自动同步${active.sourceName}歌单'
                  : cloud.listsLoading && cloud.playlists.isEmpty
                  ? '正在同步账号歌单…'
                  : allLists.isEmpty
                  ? '账号里的歌单会出现在这里'
                  : '我的 ${cloud.ownPlaylists.length} 张 · 收藏 ${cloud.savedPlaylists.length} 张',
              trailing: allLists.isNotEmpty
                  ? _PlaylistCollapseButton(
                      expanded: playlistsExpanded,
                      onTap: togglePlaylists,
                    )
                  : null,
              actionLabel: account.isLoggedIn ? '新建' : null,
              onAction: account.isLoggedIn
                  ? () => _newCloudPlaylist(context, ref)
                  : null,
            ),
            if (playlistsExpanded) ...<Widget>[
              const SizedBox(height: KesongSpace.xs),
              _CloudPlaylistsSection(
                account: account,
                cloud: cloud,
                pluginReady: pluginReady,
                sourceId: active.sourceId,
                sourceName: active.sourceName,
                installedNames: active.installedAccountNames,
                onLogin: () => showActiveLoginSheet(context),
                onCreate: () => _newCloudPlaylist(context, ref),
              ),
            ],
            const SizedBox(height: 26),
            KesongSectionHeader(
              title: '本机内容',
              subtitle: bottomNavLocalMusic
                  ? '本地音乐已放进底栏 · 这里不再重复'
                  : '存在这台手机上的歌 · 不占云端',
            ),
            const SizedBox(height: KesongSpace.xs),
            if (!bottomNavLocalMusic) ...<Widget>[
              const _LocalMusicEntryCard(),
              const SizedBox(height: KesongSpace.sm),
            ],
            _DownloadOverviewCard(
              cache: cache,
              onTap: () => context.push('/cache'),
            ),
            const SizedBox(height: KesongSpace.sm),
            _RecentsStrip(
              recents: library.recents,
              cacheEntries: cache.entries,
              onTap: () => context.push('/recents'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLibraryLandscape(
    BuildContext context,
    WidgetRef ref,
    dynamic active,
    dynamic cloud,
    dynamic library,
    dynamic cache,
    String? updateVersion,
    List<PluginSourceUpdateCandidate> pluginUpdates,
    Announcement? announcementBanner,
    bool hasAnnouncementUnread,
    List<CloudPlaylist> allLists, {
    required bool playlistsExpanded,
    required VoidCallback onTogglePlaylists,
    required int dislikeCount,
    required bool dislikeSyncSupported,
    required bool bottomNavLocalMusic,
  }) {
    final account = active.state as AccountState;
    final pluginReady = active.pluginReady;
    final recents = library.recents as List<Track>;
    final cacheEntries = cache.entries as Map<String, dynamic>;
    final cloudTyped = cloud as CloudLibraryState;
    final theme = Theme.of(context);
    final bottomInset = kesongShellBottomClearance(context, hasPlayer: false);

    Future<void> onRefresh() async {
      if (!account.isLoggedIn) return;
      await Future.wait(<Future<void>>[
        refreshActiveAccountRef(ref),
        ref.read(cloudLibraryControllerProvider.notifier).refreshAll(),
      ]);
    }

    void openLiked() {
      if (!account.isLoggedIn) {
        showActiveLoginSheet(context);
        return;
      }
      final liked = cloudTyped.likedPlaylist;
      if (liked != null) {
        context.push('/playlist', extra: liked);
        return;
      }
      ref.read(cloudLibraryControllerProvider.notifier).refreshAll().then((_) {
        if (!context.mounted) return;
        final fresh = ref.read(cloudLibraryControllerProvider).likedPlaylist;
        if (fresh != null) {
          context.push('/playlist', extra: fresh);
        }
      });
    }

    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        onRefresh: onRefresh,
        child: ListView(
          key: const Key('library-landscape-list'),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(
            KesongSpace.xs,
            6,
            KesongSpace.xs,
            0,
          ).copyWith(bottom: bottomInset),
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '我的音乐',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        '账号与本地曲库 · 歌单、下载与最近播放',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: KesongColors.of(context).muted,
                        ),
                      ),
                    ],
                  ),
                ),
                _HeaderIconAction(
                  buttonKey: const Key('library-downloads-entry'),
                  icon: Icons.download_rounded,
                  tooltip: '下载与缓存',
                  showDot: false,
                  progressKey: const Key('library-downloads-progress'),
                  progress: _downloadProgress(cache as CacheState),
                  onTap: () => context.push('/cache'),
                ),
                const SizedBox(width: KesongSpace.xs),
                _HeaderIconAction(
                  buttonKey: const Key('library-plugins-entry'),
                  dotKey: const Key('library-plugins-entry-dot'),
                  icon: Icons.extension_rounded,
                  tooltip: '插件',
                  showDot: pluginUpdates.isNotEmpty,
                  onTap: () => context.push('/plugins'),
                ),
                const SizedBox(width: KesongSpace.xs),
                _HeaderIconAction(
                  dotKey: const Key('settings-update-dot'),
                  icon: Icons.tune_rounded,
                  tooltip: '设置与外观',
                  showDot: updateVersion != null || hasAnnouncementUnread,
                  onTap: () => context.push('/settings'),
                ),
              ],
            ),
            ..._buildTopBanner(
              context,
              ref,
              topGap: KesongSpace.xs,
              landscape: true,
              updateVersion: updateVersion,
              announcementBanner: announcementBanner,
              pluginUpdates: pluginUpdates,
            ),
            const SizedBox(height: KesongSpace.sm),
            Row(
              children: <Widget>[
                Expanded(
                  child: _LandQuickEntryCard(
                    entryKey: const Key('land-quick-liked'),
                    icon: Icons.favorite_rounded,
                    title: '我喜欢',
                    subtitle: account.isLoggedIn
                        ? '${cloudTyped.likedCount} 首最爱'
                        : '登录同步最爱',
                    palette: 0,
                    onTap: openLiked,
                  ),
                ),
                const SizedBox(width: KesongSpace.sm),
                Expanded(
                  child: _LandQuickEntryCard(
                    entryKey: const Key('land-quick-recents'),
                    icon: Icons.history_rounded,
                    title: '最近播放',
                    subtitle: recents.isEmpty
                        ? '还没有播放记录'
                        : '最近 ${recents.length} 首',
                    palette: 1,
                    onTap: () => context.push('/recents'),
                  ),
                ),
                const SizedBox(width: KesongSpace.sm),
                Expanded(
                  child: _LandQuickEntryCard(
                    entryKey: const Key('land-quick-cache'),
                    icon: Icons.offline_bolt_rounded,
                    title: '离线缓存',
                    subtitle: cacheEntries.isEmpty
                        ? '缓存歌曲断网听'
                        : '${cacheEntries.length} 首可断网听',
                    palette: 2,
                    onTap: () => context.push('/cache'),
                  ),
                ),
                const SizedBox(width: KesongSpace.sm),
                Expanded(
                  child: _LandQuickEntryCard(
                    entryKey: const Key('land-quick-dislikes'),
                    icon: Icons.thumb_down_rounded,
                    title: '不喜欢的歌',
                    subtitle: _landDislikeSubtitle(
                      dislikeCount,
                      loggedIn: account.isLoggedIn,
                      pluginReady: pluginReady,
                      syncSupported: dislikeSyncSupported,
                    ),
                    palette: 3,
                    onTap: () => context.push('/dislikes'),
                  ),
                ),
              ],
            ),
            if (!bottomNavLocalMusic) ...<Widget>[
              const SizedBox(height: KesongSpace.sm),
              const _LocalMusicEntryCard(landscape: true),
            ],
            const SizedBox(height: KesongSpace.sm),
            LayoutBuilder(
              builder: (context, box) {
                final playlistPanel = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    KesongSectionHeader(
                      title: '账号歌单',
                      subtitle: !account.isLoggedIn
                          ? '登录后同步账号歌单'
                          : allLists.isEmpty
                          ? (cloudTyped.listsLoading ? '正在同步…' : '点新建创建歌单')
                          : '我的 ${cloudTyped.ownPlaylists.length} · 收藏 ${cloudTyped.savedPlaylists.length}',
                      trailing: allLists.isNotEmpty
                          ? _PlaylistCollapseButton(
                              expanded: playlistsExpanded,
                              onTap: onTogglePlaylists,
                            )
                          : null,
                      actionLabel: account.isLoggedIn ? '新建' : null,
                      onAction: account.isLoggedIn
                          ? () => _newCloudPlaylist(context, ref)
                          : null,
                    ),
                    const SizedBox(height: KesongSpace.xs),
                    if (allLists.isNotEmpty && playlistsExpanded)
                      GridView.builder(
                        key: const Key('land-library-grid'),
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        padding: EdgeInsets.zero,
                        itemCount: allLists.length,
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 3,
                              mainAxisSpacing: KesongSpace.sm,
                              crossAxisSpacing: KesongSpace.sm,
                              mainAxisExtent: 62,
                            ),
                        itemBuilder: (context, index) {
                          final item = allLists[index];
                          return _LandPlaylistMiniCard(
                            playlist: item,
                            onTap: () => context.push('/playlist', extra: item),
                          );
                        },
                      )
                    else if (!account.isLoggedIn)
                      _LandLoginPromptCard(
                        pluginReady: active.pluginReady as bool,
                        sourceName: active.sourceName as String,
                        onLogin: () => showActiveLoginSheet(context),
                        onEnablePlugins: () => context.push('/plugins'),
                      )
                    else
                      _CloudPlaylistsSection(
                        account: account,
                        cloud: cloudTyped,
                        pluginReady: active.pluginReady as bool,
                        sourceId: active.sourceId as String,
                        sourceName: active.sourceName as String,
                        installedNames: (active.installedAccountNames as List)
                            .cast<String>(),
                        onLogin: () => showActiveLoginSheet(context),
                        onCreate: () => _newCloudPlaylist(context, ref),
                      ),
                  ],
                );
                if (box.maxWidth < 620) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      const _AccountCard(landscapeCompact: true),
                      const SizedBox(height: KesongSpace.md),
                      playlistPanel,
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const SizedBox(
                      width: 300,
                      child: _AccountCard(landscapeCompact: true),
                    ),
                    const SizedBox(width: KesongSpace.md),
                    Expanded(child: playlistPanel),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

String _pluginUpdateTitle(List<PluginSourceUpdateCandidate> updates) {
  if (updates.length == 1) {
    final item = updates.single;
    return '插件 ${item.pluginName} ${item.entry.version} 可更新';
  }
  return '${updates.length} 个插件可更新';
}

/// 我的页顶部的轻量更新条：只在本版本未忽略时出现，关闭即忽略该版本。
class _LandQuickEntryCard extends StatelessWidget {
  const _LandQuickEntryCard({
    required this.entryKey,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.palette,
    required this.onTap,
  });

  final Key entryKey;
  final IconData icon;
  final String title;
  final String subtitle;
  final int palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final (tintBg, iconColor) = switch (palette) {
      0 => (colors.accentSoft, colors.accentInk),
      1 => (colors.coolStart, colors.coolInk),
      2 => (colors.sageStart, colors.inkSoft),
      _ => (colors.accentSoft, colors.accentDeep),
    };
    return KesongPressable(
      key: entryKey,
      onTap: onTap,
      scale: 0.97,
      semanticLabel: '$title，$subtitle',
      child: KesongCard(
        height: 64,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        radius: KesongRadius.lg,
        shadow: false,
        child: Row(
          children: <Widget>[
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: tintBg,
                borderRadius: BorderRadius.circular(KesongRadius.md),
              ),
              child: Icon(icon, size: 20, color: iconColor),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 10.5,
                      color: colors.muted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LandPlaylistMiniCard extends StatelessWidget {
  const _LandPlaylistMiniCard({required this.playlist, required this.onTap});

  final CloudPlaylist playlist;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return KesongPressable(
      onTap: onTap,
      scale: 0.97,
      semanticLabel: '${playlist.name}，${playlist.count} 首',
      child: KesongCard(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        radius: KesongRadius.lg,
        shadow: false,
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 40,
              height: 40,
              child: KesongPlaylistCover(
                name: playlist.name,
                cover: playlist.cover,
                isLike: playlist.isLike,
                radius: KesongRadius.sm + 2,
                iconSize: 18,
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    playlist.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${playlist.count} 首',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 10,
                      color: colors.muted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeaderIconAction extends StatelessWidget {
  const _HeaderIconAction({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    required this.showDot,
    this.dotKey,
    this.buttonKey,
    this.progress,
    this.progressKey,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool showDot;
  final Key? dotKey;
  final Key? buttonKey;
  final double? progress;
  final Key? progressKey;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return SizedBox(
      width: KesongTouch.minTarget,
      height: KesongTouch.minTarget,
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          KesongIconButton(
            key: buttonKey,
            icon: icon,
            tooltip: tooltip,
            onTap: onTap,
          ),
          if (showDot && dotKey != null)
            Positioned(
              top: 5,
              right: 5,
              child: Container(
                key: dotKey,
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: colors.danger,
                  shape: BoxShape.circle,
                  border: Border.all(color: colors.surface, width: 1.5),
                ),
              ),
            ),
          if (progress != null)
            Positioned(
              top: 3,
              right: 3,
              child: Container(
                key: progressKey,
                width: 14,
                height: 14,
                padding: const EdgeInsets.all(1.5),
                decoration: BoxDecoration(
                  color: colors.surface,
                  shape: BoxShape.circle,
                ),
                child: CircularProgressIndicator(
                  value: progress!.clamp(0.0, 1.0).toDouble(),
                  strokeWidth: 2,
                  backgroundColor: colors.surfaceSoft,
                  valueColor: AlwaysStoppedAnimation<Color>(colors.accentInk),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

Future<void> _openAnnouncementSheet(
  BuildContext context, {
  String? expandId,
}) async {
  final result = await showAnnouncementSheet(context, expandId: expandId);
  if (!context.mounted) return;
  switch (result) {
    case AnnouncementSheetResult.plugins:
      context.push('/plugins');
    case AnnouncementSheetResult.update:
      await showUpdateSheet(context);
    case null:
      break;
  }
}

/// 「我的」页顶部槽位的单条显示优先级：App 更新条 → 重要公告 → 插件更新。
enum LibraryTopBannerKind { update, announcement, plugin, none }

LibraryTopBannerKind resolveLibraryTopBanner({
  required String? updateVersion,
  required bool hasAnnouncement,
  required bool hasPluginUpdate,
}) {
  if (updateVersion != null) return LibraryTopBannerKind.update;
  if (hasAnnouncement) return LibraryTopBannerKind.announcement;
  if (hasPluginUpdate) return LibraryTopBannerKind.plugin;
  return LibraryTopBannerKind.none;
}

/// 「我的」页顶部同一槽位只显示一条：App 更新条 → 重要公告 → 插件更新。
List<Widget> _buildTopBanner(
  BuildContext context,
  WidgetRef ref, {
  required double topGap,
  required String? updateVersion,
  required Announcement? announcementBanner,
  required List<PluginSourceUpdateCandidate> pluginUpdates,
  bool landscape = false,
}) {
  Widget? banner;
  final kind = resolveLibraryTopBanner(
    updateVersion: updateVersion,
    hasAnnouncement: announcementBanner != null,
    hasPluginUpdate: pluginUpdates.isNotEmpty,
  );
  switch (kind) {
    case LibraryTopBannerKind.update:
      banner = _UpdateBanner(
        title: '可颂音乐 $updateVersion 可更新',
        semanticLabel: '可颂音乐 $updateVersion 可更新，查看',
        bannerKey: const Key('library-update-banner'),
        dismissKey: const Key('library-update-dismiss'),
        onOpen: () => showUpdateSheet(context),
        onDismiss: () =>
            ref.read(updateControllerProvider.notifier).dismissNotice(),
      );
    case LibraryTopBannerKind.announcement:
      final item = announcementBanner!;
      banner = _AnnouncementBanner(
        item: item,
        landscape: landscape,
        onOpen: () => _openAnnouncementSheet(context, expandId: item.id),
        onDismiss: () => ref
            .read(announcementControllerProvider.notifier)
            .dismissBanner(item.id),
      );
    case LibraryTopBannerKind.plugin:
      banner = _UpdateBanner(
        title: _pluginUpdateTitle(pluginUpdates),
        semanticLabel: '${_pluginUpdateTitle(pluginUpdates)}，查看',
        bannerKey: const Key('library-plugin-update-banner'),
        dismissKey: const Key('library-plugin-update-dismiss'),
        icon: Icons.extension_rounded,
        onOpen: () => context.push('/plugins'),
        onDismiss: () =>
            ref.read(pluginUpdateNoticeControllerProvider.notifier).dismiss(),
      );
    case LibraryTopBannerKind.none:
      break;
  }
  if (banner == null) return const <Widget>[];
  return <Widget>[SizedBox(height: topGap), banner];
}

/// 「我的」页顶部重要公告轻提醒（浅蓝玻璃条）：只在 important 且未读、未被 × 忽略时出现。
class _AnnouncementBanner extends ConsumerWidget {
  const _AnnouncementBanner({
    required this.item,
    required this.onOpen,
    required this.onDismiss,
    this.landscape = false,
  });

  final Announcement item;
  final VoidCallback onOpen;
  final VoidCallback onDismiss;
  final bool landscape;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final now = ref.watch(announcementClockProvider)();
    final skySoft = Color.alphaBlend(
      colors.coolStart.withValues(alpha: colors.isJelly ? 0.55 : 0.62),
      colors.surfaceSolid,
    );
    final timeText = formatAnnouncementBannerTime(item.publishedAt, now: now);

    return Container(
      key: const Key('library-announcement-banner'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          stops: const <double>[0.0, 0.68],
          colors: <Color>[skySoft, colors.glassStrong],
        ),
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: colors.glassLine),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: colors.shadowSoft,
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: KesongPressable(
              onTap: onOpen,
              haptic: false,
              scale: 0.985,
              semanticLabel: '重要公告：${item.title}，查看',
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: KesongTouch.minTarget,
                ),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    10,
                    landscape ? 5 : 8,
                    4,
                    landscape ? 5 : 8,
                  ),
                  child: Row(
                    children: <Widget>[
                      Container(
                        width: landscape ? 24 : 28,
                        height: landscape ? 24 : 28,
                        decoration: BoxDecoration(
                          color: colors.glassStrong,
                          borderRadius: BorderRadius.circular(10),
                          boxShadow: <BoxShadow>[
                            BoxShadow(
                              color: colors.shadowSoft,
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Icon(
                          Icons.campaign_rounded,
                          size: landscape ? 13 : 15,
                          color: colors.coolInk,
                        ),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Container(
                                  height: 18,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colors.glassStrong,
                                    borderRadius: BorderRadius.circular(
                                      KesongRadius.pill,
                                    ),
                                    border: Border.all(color: colors.glassLine),
                                  ),
                                  child: Center(
                                    child: Text(
                                      '重要',
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            color: colors.coolInk,
                                            fontWeight: FontWeight.w800,
                                            fontSize: 9.5,
                                          ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Expanded(
                                  child: Text(
                                    item.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelLarge?.copyWith(
                                      color: colors.ink,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (!landscape) ...<Widget>[
                              const SizedBox(height: 2),
                              Text(
                                '$timeText · 来自可颂音乐',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.muted,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 10.5,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '查看',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colors.accentInk,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: colors.accentInk,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Tooltip(
            message: '忽略这条公告',
            child: KesongPressable(
              onTap: onDismiss,
              haptic: false,
              semanticLabel: '忽略这条公告',
              child: SizedBox(
                key: const Key('library-announcement-dismiss'),
                width: KesongTouch.minTarget,
                height: KesongTouch.minTarget,
                child: Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: colors.inkSoft,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _UpdateBanner extends StatelessWidget {
  const _UpdateBanner({
    required this.title,
    required this.semanticLabel,
    required this.bannerKey,
    required this.dismissKey,
    required this.onOpen,
    required this.onDismiss,
    this.icon = Icons.system_update_alt_rounded,
  });

  final String title;
  final String semanticLabel;
  final Key bannerKey;
  final Key dismissKey;
  final IconData icon;
  final VoidCallback onOpen;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Container(
      key: bannerKey,
      decoration: BoxDecoration(
        color: colors.accentSoft,
        borderRadius: BorderRadius.circular(KesongRadius.lg),
        border: Border.all(color: colors.accent.withValues(alpha: 0.30)),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: KesongPressable(
              onTap: onOpen,
              haptic: false,
              scale: 0.985,
              semanticLabel: semanticLabel,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: KesongTouch.minTarget,
                ),
                child: Padding(
                  padding: const EdgeInsets.only(
                    left: 10,
                    right: 4,
                    top: 7,
                    bottom: 7,
                  ),
                  child: Row(
                    children: <Widget>[
                      Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: colors.surfaceAt(0.72),
                          borderRadius: BorderRadius.circular(KesongRadius.sm),
                        ),
                        child: Icon(icon, size: 16, color: colors.accentInk),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelLarge?.copyWith(
                            color: colors.ink,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '查看',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colors.accentInk,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: colors.accentInk,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Tooltip(
            message: '忽略此版本',
            child: KesongPressable(
              onTap: onDismiss,
              haptic: false,
              semanticLabel: '忽略此版本',
              child: SizedBox(
                key: dismissKey,
                width: KesongTouch.minTarget,
                height: KesongTouch.minTarget,
                child: Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: colors.inkSoft,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _landDislikeSubtitle(
  int count, {
  required bool loggedIn,
  required bool pluginReady,
  required bool syncSupported,
}) {
  if (loggedIn && pluginReady && syncSupported) {
    return '已同步 $count 首';
  }
  return count == 0 ? '仅本机生效' : '仅本机 $count 首';
}

/// 「我的」页「不喜欢的歌」曲库入口（竖屏）：与「我喜欢」相邻，但视觉上
class _DislikeEntryCard extends StatelessWidget {
  const _DislikeEntryCard({
    required this.count,
    required this.loggedIn,
    required this.pluginReady,
    required this.syncSupported,
    required this.syncing,
    required this.sourceName,
    required this.onTap,
  });

  final int count;
  final bool loggedIn;
  final bool pluginReady;
  final bool syncSupported;
  final bool syncing;
  final String sourceName;
  final VoidCallback onTap;

  bool get _synced => loggedIn && pluginReady && syncSupported;

  String get _subtitle {
    if (!_synced) {
      if (!loggedIn) return '仅保存在本机 · 不上传';
      return '$sourceName账号 · 仅本机生效';
    }
    if (syncing) return '正在同步$sourceName账号…';
    return '$sourceName账号 · 已同步';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return KesongPressable(
      key: const Key('library-dislikes-entry'),
      onTap: onTap,
      scale: 0.985,
      semanticLabel: '不喜欢的歌，$count 首，$_subtitle',
      child: KesongCard(
        padding: const EdgeInsets.symmetric(
          horizontal: KesongSpace.sm,
          vertical: 10,
        ),
        radius: KesongRadius.lg,
        shadow: false,
        child: Row(
          children: <Widget>[
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: colors.accentSoft,
                borderRadius: BorderRadius.circular(13),
              ),
              child: Icon(
                Icons.thumb_down_rounded,
                size: 19,
                color: colors.accentInk,
              ),
            ),
            const SizedBox(width: KesongSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '不喜欢的歌',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: <Widget>[
                      Icon(
                        _synced
                            ? Icons.cloud_done_rounded
                            : Icons.smartphone_rounded,
                        size: 13,
                        color: _synced ? colors.accentInk : colors.muted,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          _subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.muted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (count > 0) ...<Widget>[
              const SizedBox(width: KesongSpace.xs),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: colors.surfaceSoft,
                  borderRadius: BorderRadius.circular(KesongRadius.pill),
                  border: Border.all(color: colors.lineSoft),
                ),
                child: Text(
                  '$count 首',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.inkSoft,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
            const SizedBox(width: 2),
            Icon(Icons.chevron_right_rounded, size: 20, color: colors.muted),
          ],
        ),
      ),
    );
  }
}

class _LikedHeroCard extends ConsumerWidget {
  const _LikedHeroCard({
    required this.account,
    required this.cloud,
    required this.pluginReady,
    required this.sourceId,
    required this.sourceName,
    required this.onLogin,
  });

  final AccountState account;
  final CloudLibraryState cloud;
  final bool pluginReady;
  final String sourceId;
  final String sourceName;
  final VoidCallback onLogin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    if (!account.isLoggedIn) {
      return KesongPressable(
        onTap: onLogin,
        scale: 0.985,
        child: KesongCard(
          padding: const EdgeInsets.all(KesongSpace.md),
          radius: KesongRadius.lg,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[
              colors.accentSoft,
              colors.surfaceOver(colors.accentSoft, 0.65),
            ],
          ),
          child: Row(
            children: <Widget>[
              const KesongMascot(pose: KesongMascotPose.sun, size: 56),
              const SizedBox(width: KesongSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('我喜欢', style: theme.textTheme.titleLarge),
                    const SizedBox(height: 3),
                    Text(
                      pluginReady
                          ? '登录后同步$sourceName账号里的收藏与歌单'
                          : '启用账号插件后同步收藏与歌单',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.inkSoft,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: colors.muted),
            ],
          ),
        ),
      );
    }
    final liked = cloud.likedPlaylist;
    final count = cloud.likedCount;
    final name = liked?.name ?? '我喜欢';
    final subtitle = liked == null
        ? (cloud.listsLoading ? '正在同步账号收藏…' : '点一下重试读取账号收藏')
        : '账号收藏 · $count 首${cloud.likedFromCache ? ' · 上次缓存' : ''}';
    void open() async {
      if (liked != null) {
        context.push('/playlist', extra: liked);
        return;
      }
      await ref.read(cloudLibraryControllerProvider.notifier).refreshAll();
      if (!context.mounted) return;
      final fresh = ref.read(cloudLibraryControllerProvider).likedPlaylist;
      if (fresh != null) context.push('/playlist', extra: fresh);
    }

    final heroInk = colors.onAccent;
    final darkBg = colors.bg.computeLuminance() < 0.25;
    final heroGradient = colors.isJelly
        ? <Color>[colors.accent, colors.accent2]
        : darkBg
        ? <Color>[colors.accent, colors.accentDeep]
        : <Color>[
            colors.accentInk,
            Color.lerp(colors.accentInk, colors.accentDeep, 0.35)!,
          ];
    return KesongPressable(
      onTap: open,
      scale: 0.985,
      child: KesongCard(
        padding: const EdgeInsets.all(KesongSpace.md),
        radius: KesongRadius.lg,
        border: false,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: heroGradient,
        ),
        child: Row(
          children: <Widget>[
            _LikedHeroCover(
              cover: cloud.likedTracks.isNotEmpty
                  ? cloud.likedTracks.first.cover
                  : liked?.cover,
              heroInk: heroInk,
            ),
            const SizedBox(width: KesongSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge?.copyWith(color: heroInk),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: heroInk.withValues(alpha: 0.86),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: <Widget>[
                      _SoftChip(
                        icon: Icons.cloud_done_rounded,
                        label: '$sourceName账号同步',
                        onHero: true,
                      ),
                      if (cloud.likedLoading)
                        _SoftChip(
                          icon: Icons.sync_rounded,
                          label: '刷新中',
                          onHero: true,
                        ),
                    ],
                  ),
                ],
              ),
            ),
            KesongPressable(
              semanticLabel: '播放我喜欢',
              scale: 0.92,
              onTap: () async {
                final tracks = ref
                    .read(cloudLibraryControllerProvider)
                    .likedTracks;
                if (tracks.isEmpty) {
                  open();
                  return;
                }
                await ref
                    .read(playerControllerProvider.notifier)
                    .playTrack(
                      tracks.first,
                      queue: tracks,
                      index: 0,
                      origin: 'liked',
                    );
                if (!context.mounted) return;
                ScaffoldMessenger.maybeOf(context)
                  ?..hideCurrentSnackBar()
                  ..showSnackBar(
                    SnackBar(
                      duration: const Duration(milliseconds: 1500),
                      content: Text('正在播放「$name」'),
                    ),
                  );
              },
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: heroInk,
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: colors.shadowCard,
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: cloud.likedLoading
                    ? Padding(
                        padding: const EdgeInsets.all(12),
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colors.accentInk,
                        ),
                      )
                    : Icon(
                        Icons.play_arrow_rounded,
                        color: colors.accentInk,
                        size: 26,
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SoftChip extends StatelessWidget {
  const _SoftChip({
    required this.icon,
    required this.label,
    this.onHero = false,
  });

  final IconData icon;
  final String label;
  final bool onHero;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final fg = onHero ? colors.onAccent : colors.inkSoft;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: onHero
            ? colors.onAccent.withValues(alpha: 0.16)
            : colors.surfaceAt(0.7),
        borderRadius: BorderRadius.circular(KesongRadius.pill),
        border: Border.all(
          color: onHero
              ? colors.onAccent.withValues(alpha: 0.22)
              : colors.lineSoft,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            icon,
            size: 12,
            color: onHero ? colors.onAccent : colors.accentInk,
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: fg,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _PlaylistCollapseButton extends StatelessWidget {
  const _PlaylistCollapseButton({required this.expanded, required this.onTap});

  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return KesongPressable(
      key: const ValueKey<String>('account-playlists-toggle'),
      onTap: onTap,
      scale: 0.95,
      semanticLabel: expanded ? '收起账号歌单' : '展开账号歌单',
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: KesongTouch.minTarget,
          minWidth: KesongTouch.minTarget,
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: KesongSpace.xxs),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  expanded ? '收起' : '展开',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.accentInk,
                  ),
                ),
                const SizedBox(width: 1),
                Icon(
                  expanded
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  size: 18,
                  color: colors.accentInk,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CloudPlaylistsSection extends ConsumerWidget {
  const _CloudPlaylistsSection({
    required this.account,
    required this.cloud,
    required this.pluginReady,
    required this.sourceId,
    required this.sourceName,
    required this.installedNames,
    required this.onLogin,
    required this.onCreate,
  });

  final AccountState account;
  final CloudLibraryState cloud;
  final bool pluginReady;
  final String sourceId;
  final String sourceName;
  final List<String> installedNames;
  final VoidCallback onLogin;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    if (!account.isLoggedIn) {
      final names = installedNames.isEmpty
          ? ''
          : '${installedNames.join(" / ")}账号插件';
      final enableMessage = names.isEmpty
          ? '在「我的」右上角打开「插件」启用账号插件后，登录即可同步歌单与收藏。'
          : '在「我的」右上角打开「插件」启用$names后，登录即可同步歌单与收藏。';
      return KesongCard(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: KesongStateView(
          compact: true,
          icon: pluginReady ? Icons.cloud_outlined : Icons.extension_rounded,
          title: pluginReady ? '登录后同步账号歌单' : '启用账号插件',
          message: pluginReady
              ? (sourceId == kCloudAccountSourceId
                    ? '扫码或用手机号登录酷狗账号，歌单、我喜欢都会自动出现在这里。'
                    : '登录$sourceName账号后，歌单、我喜欢都会自动出现在这里。')
              : enableMessage,
          actionLabel: pluginReady ? '去登录' : '去启用',
          onAction: pluginReady ? onLogin : () => context.push('/plugins'),
        ),
      );
    }
    if (cloud.listsLoading && cloud.playlists.isEmpty) {
      return KesongCard(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          children: <Widget>[
            for (var i = 0; i < 2; i++)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: KesongSpace.md,
                  vertical: 10,
                ),
                child: Row(
                  children: <Widget>[
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: colors.surfaceSoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Container(
                        height: 14,
                        decoration: BoxDecoration(
                          color: colors.surfaceSoft,
                          borderRadius: BorderRadius.circular(7),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      );
    }
    if (cloud.listsError != null && cloud.playlists.isEmpty) {
      return KesongCard(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: KesongStateView(
          compact: true,
          icon: Icons.cloud_off_rounded,
          mascot: KesongMascotPose.sad,
          title: '歌单没读到',
          message: cloud.listsError!,
          actionLabel: '重试',
          actionIcon: Icons.refresh_rounded,
          onAction: () =>
              ref.read(cloudLibraryControllerProvider.notifier).refreshAll(),
        ),
      );
    }
    final lists = <CloudPlaylist>[
      ...cloud.ownPlaylists,
      ...cloud.savedPlaylists,
    ];
    if (lists.isEmpty) {
      return KesongCard(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: KesongStateView(
          compact: true,
          icon: Icons.queue_music_rounded,
          mascot: KesongMascotPose.sleep,
          title: '还没有账号歌单',
          message: '新建一张歌单，歌曲会自动同步到$sourceName账号。',
          actionLabel: '新建歌单',
          actionIcon: Icons.add_rounded,
          onAction: onCreate,
        ),
      );
    }
    return Column(
      children: <Widget>[
        if (cloud.listsError != null)
          Padding(
            padding: const EdgeInsets.only(bottom: KesongSpace.xs),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '刷新失败，先显示上次缓存：${cloud.listsError}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.danger,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => ref
                      .read(cloudLibraryControllerProvider.notifier)
                      .refreshAll(),
                  child: const Text('重试'),
                ),
              ],
            ),
          ),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          itemCount: lists.length,
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 190,
            mainAxisSpacing: KesongSpace.sm,
            crossAxisSpacing: KesongSpace.sm,
            childAspectRatio: 0.98,
          ),
          itemBuilder: (context, index) => _CloudPlaylistCard(
            playlist: lists[index],
            onTap: () => context.push('/playlist', extra: lists[index]),
          ),
        ),
      ],
    );
  }
}

class _CloudPlaylistCard extends StatelessWidget {
  const _CloudPlaylistCard({required this.playlist, required this.onTap});

  final CloudPlaylist playlist;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return KesongPressable(
      onTap: onTap,
      scale: 0.97,
      child: KesongCard(
        padding: const EdgeInsets.all(10),
        radius: KesongRadius.lg,
        shadow: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: SizedBox(
                width: double.infinity,
                child: KesongPlaylistCover(
                  name: playlist.name,
                  cover: playlist.cover,
                  isLike: playlist.isLike,
                  radius: KesongRadius.md,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              playlist.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '${playlist.count} 首 · ${playlist.isOwn ? '我的歌单' : '收藏歌单'}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
            ),
          ],
        ),
      ),
    );
  }
}

class _DownloadOverviewCard extends StatelessWidget {
  const _DownloadOverviewCard({required this.cache, required this.onTap});

  final CacheState cache;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final summary =
        '已下载 ${cache.downloadedCount} · 已缓存 ${cache.autoCacheCount}'
        ' · 占用 ${formatCacheBytes(cache.totalBytes)}';
    return Semantics(
      button: true,
      label: '下载与缓存，$summary',
      child: KesongPressable(
        key: const Key('library-downloads-overview'),
        onTap: onTap,
        scale: 0.985,
        semanticLabel: '下载与缓存，$summary',
        child: KesongCard(
          padding: const EdgeInsets.all(14),
          radius: KesongRadius.lg,
          shadow: false,
          child: Row(
            children: <Widget>[
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: colors.accentSoft,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  Icons.download_done_rounded,
                  size: 21,
                  color: colors.accentInk,
                ),
              ),
              const SizedBox(width: KesongSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Text(
                          '下载与缓存',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (cache.activeCount > 0) ...<Widget>[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: colors.accentSoft,
                              borderRadius: BorderRadius.circular(
                                KesongRadius.pill,
                              ),
                            ),
                            child: Text(
                              '下载中 ${cache.activeCount}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.accentInk,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      summary,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.inkSoft,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: KesongSpace.xs),
              Icon(Icons.chevron_right_rounded, color: colors.muted),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecentsStrip extends StatelessWidget {
  const _RecentsStrip({
    required this.recents,
    required this.cacheEntries,
    required this.onTap,
  });

  final List<Track> recents;
  final Map<String, CacheEntry> cacheEntries;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final latest = recents.isEmpty ? null : recents.first;
    final covers = recents.take(3).toList();
    return KesongPressable(
      onTap: onTap,
      scale: 0.985,
      child: KesongCard(
        padding: const EdgeInsets.all(12),
        radius: KesongRadius.lg,
        shadow: false,
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 86,
              height: 48,
              child: covers.isEmpty
                  ? Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: colors.surfaceSoft,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(
                        Icons.history_rounded,
                        color: colors.accentInk,
                      ),
                    )
                  : Stack(
                      clipBehavior: Clip.none,
                      children: <Widget>[
                        for (var i = covers.length - 1; i >= 0; i--)
                          Positioned(
                            left: i * 19.0,
                            top: 0,
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(13),
                                border: Border.all(
                                  color: colors.surface,
                                  width: 2,
                                ),
                              ),
                              child: KesongCoverArt(
                                cover: covers[i].cover,
                                localPath:
                                    cacheEntries[covers[i].id]?.coverPath,
                                size: 44,
                                radius: 11,
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
            const SizedBox(width: KesongSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Text(
                        latest == null ? '最近播放' : '接着听',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (latest != null) ...<Widget>[
                        const SizedBox(width: 6),
                        Text(
                          '最近播放 ${recents.length} 首',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.muted,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    latest == null
                        ? '听过的歌会按时间排在前面'
                        : '${latest.title} · ${latest.artist}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.inkSoft,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: KesongSpace.xs),
            Icon(Icons.chevron_right_rounded, color: colors.muted),
          ],
        ),
      ),
    );
  }
}

/// 横屏「我的」页未登录歌单轻提示卡：横式图标 + 两行说明 + 登录/启用按钮，避免大空态首屏被 Dock 遮挡。
class _LandLoginPromptCard extends StatelessWidget {
  const _LandLoginPromptCard({
    required this.pluginReady,
    required this.sourceName,
    required this.onLogin,
    required this.onEnablePlugins,
  });

  final bool pluginReady;
  final String sourceName;
  final VoidCallback onLogin;
  final VoidCallback onEnablePlugins;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return KesongCard(
      padding: const EdgeInsets.all(KesongSpace.md),
      child: Row(
        children: <Widget>[
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: colors.accentSoft,
              shape: BoxShape.circle,
            ),
            child: Icon(
              pluginReady ? Icons.cloud_outlined : Icons.extension_rounded,
              size: 24,
              color: colors.accentInk,
            ),
          ),
          const SizedBox(width: KesongSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  pluginReady ? '登录后同步账号歌单' : '启用账号插件',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  pluginReady
                      ? '登录$sourceName账号后，歌单和我喜欢自动同步到这里。'
                      : '右上角打开「插件」启用账号插件后，登录即可同步歌单与收藏。',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.inkSoft,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: KesongSpace.sm),
          _PillAction(
            label: pluginReady ? '去登录' : '去启用',
            onTap: pluginReady ? onLogin : onEnablePlugins,
          ),
        ],
      ),
    );
  }
}

class _LocalMusicEntryCard extends ConsumerWidget {
  const _LocalMusicEntryCard({this.landscape = false});

  final bool landscape;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final trackCount = ref.watch(
      localMusicControllerProvider.select((state) => state.tracks.length),
    );
    final subtitle = trackCount > 0
        ? '本机 $trackCount 首 · 搜歌名、歌手直接播'
        : '扫描或导入手机里的音频，搜一搜就能播';
    return KesongPressable(
      key: ValueKey<String>(
        landscape ? 'land-local-music-entry' : 'local-music-entry',
      ),
      onTap: () => context.push('/local-music'),
      scale: 0.985,
      semanticLabel: '本地音乐，$subtitle',
      child: KesongCard(
        padding: EdgeInsets.symmetric(
          horizontal: KesongSpace.sm,
          vertical: landscape ? 7 : 10,
        ),
        radius: KesongRadius.lg,
        shadow: false,
        child: Row(
          children: <Widget>[
            Container(
              width: landscape ? 32 : 38,
              height: landscape ? 32 : 38,
              decoration: BoxDecoration(
                color: colors.accentSoft,
                borderRadius: BorderRadius.circular(landscape ? 11 : 13),
              ),
              child: Icon(
                Icons.library_music_rounded,
                size: landscape ? 17 : 19,
                color: colors.accentInk,
              ),
            ),
            const SizedBox(width: KesongSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '本地音乐',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      fontSize: landscape ? 12.5 : null,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.muted,
                      fontWeight: FontWeight.w600,
                      fontSize: landscape ? 10 : null,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right_rounded, size: 20, color: colors.muted),
          ],
        ),
      ),
    );
  }
}

class _AccountCard extends ConsumerStatefulWidget {
  const _AccountCard({this.landscapeCompact = false});

  final bool landscapeCompact;

  @override
  ConsumerState<_AccountCard> createState() => _AccountCardState();
}

class _AccountCardState extends ConsumerState<_AccountCard> {
  bool _claiming = false;

  String _expireText(int ms) {
    if (ms <= 0) return '';
    final date = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }

  Future<void> _login() async {
    if (!ref.read(activeAccountProvider).pluginReady) {
      context.push('/plugins');
      return;
    }
    final ok = await showActiveLoginSheet(context);
    if (!ok || !mounted) return;
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(const SnackBar(content: Text('登录成功，正在同步会员状态与歌单')));
  }

  Future<bool> _switchSource(
    String sourceId, {
    bool openLoginIfNeeded = false,
  }) async {
    final active = ref.read(activeAccountProvider);
    if (sourceId == active.sourceId) return false;
    AccountSourceOption? target;
    for (final source in active.sources) {
      if (source.sourceId == sourceId) {
        target = source;
        break;
      }
    }
    final label = target?.accountLabel ?? sourceId;
    final current = active.sourceName;
    final loggedIn = target?.loggedIn ?? false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('切换到$label账号？'),
        content: Text(
          loggedIn
              ? '切换后「我的」与账号歌单会改用$label账号的内容；$current账号的登录状态会保留，随时可以切回。'
              : '切换后「我的」与账号歌单会改用$label账号的内容；$label账号还没登录，登录后才能同步会员与歌单。',
        ),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('account-switch-cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            key: const ValueKey<String>('account-switch-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('切换'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return false;
    await selectActiveAccountSource(ref, sourceId);
    if (openLoginIfNeeded && mounted && target != null && !target.loggedIn) {
      await _login();
    }
    return true;
  }

  AccountSourceOption _currentSourceOption(ActiveAccount active) {
    for (final source in active.sources) {
      if (source.sourceId == active.sourceId) return source;
    }
    return AccountSourceOption(
      sourceId: active.sourceId,
      pluginId: active.pluginId ?? '',
      name: active.sourceName,
      shortName: active.shortName,
      loggedIn: active.state.isLoggedIn,
      running: active.pluginReady,
    );
  }

  Future<void> _openPlatformSheet() async {
    if (!mounted) return;
    final picked = await showKesongSheet<String>(
      context: context,
      builder: (sheetContext) => _AccountPlatformSheet(
        onManagePlugins: () =>
            Navigator.of(sheetContext).pop(_kAccountSheetManagePlugins),
      ),
    );
    if (!mounted || picked == null) return;
    if (picked == _kAccountSheetManagePlugins) {
      context.push('/plugins');
      return;
    }
    final active = ref.read(activeAccountProvider);
    if (picked == active.sourceId) {
      if (!active.state.isLoggedIn && active.pluginReady) await _login();
      return;
    }
    await _switchSource(picked, openLoginIfNeeded: true);
  }

  Future<void> _claimVip() async {
    if (_claiming) return;
    setState(() => _claiming = true);
    String message;
    try {
      message = await claimDailyVipActiveRef(ref);
    } catch (error) {
      message = error.toString().replaceFirst('PluginException: ', '');
    }
    if (!mounted) return;
    setState(() => _claiming = false);
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _logout() async {
    final active = ref.read(activeAccountProvider);
    final label = active.sourceName;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('退出$label账号？'),
        content: Text('退出后会清除本机保存的登录凭证，$label账号歌单与收藏需要重新登录才能看到。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('退出登录'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await logoutActiveAccountRef(ref);
  }

  Future<void> _relogin() async {
    await _logout();
    if (mounted) await _login();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final active = ref.watch(activeAccountProvider);
    final account = active.state;
    final pluginReady = active.pluginReady;
    final vip = account.vip;
    final loggedIn = account.isLoggedIn;
    final installed = active.installedAccountNames;
    final supportsRecommendations = active.sourceId == kCloudAccountSourceId;
    final notReadyHint = installed.isEmpty
        ? '在插件页启用账号插件后才能登录并同步会员与歌单'
        : '在插件页启用 ${installed.join(" / ")} 账号插件后才能登录并同步会员与歌单';
    final showFooter =
        loggedIn && (active.supportsDailyVip || account.vipError != null);

    return KesongCard(
      padding: const EdgeInsets.all(KesongSpace.md),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[
          colors.accentSoft,
          colors.surfaceOver(colors.accentSoft, 0.55),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (active.sources.isNotEmpty) ...<Widget>[
            _CurrentAccountButton(
              source: _currentSourceOption(active),
              name: active.sourceName,
              onTap: _openPlatformSheet,
            ),
            const SizedBox(height: KesongSpace.sm),
          ],
          if (!widget.landscapeCompact)
            Row(
              children: <Widget>[
                _Avatar(session: account.session, loggedIn: loggedIn),
                const SizedBox(width: KesongSpace.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              !pluginReady ? '账号插件未启用' : account.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                          if (loggedIn && vip != null && vip.isVip) ...<Widget>[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: colors.accentInk,
                                borderRadius: BorderRadius.circular(
                                  KesongRadius.pill,
                                ),
                              ),
                              child: Text(
                                vip.concept ? '概念版' : 'VIP',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colors.onAccent,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        !pluginReady
                            ? notReadyHint
                            : !loggedIn
                            ? (supportsRecommendations
                                  ? '登录酷狗账号，同步会员、歌单、每日推荐与 FM'
                                  : '登录${active.sourceName}账号，同步会员、歌单与我喜欢')
                            : account.vipLoading
                            ? '正在读取会员状态…'
                            : vip != null
                            ? '${vip.label}${vip.expireAt > 0 ? ' · 有效期至 ${_expireText(vip.expireAt)}' : ''}'
                            : (account.vipError ?? '${active.sourceName}账号'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: account.vipError != null && loggedIn
                              ? colors.danger
                              : colors.inkSoft,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!loggedIn)
                  _PillAction(label: pluginReady ? '去登录' : '去启用', onTap: _login)
                else
                  PopupMenuButton<String>(
                    tooltip: '账号操作',
                    icon: Icon(Icons.more_horiz_rounded, color: colors.inkSoft),
                    onSelected: (value) {
                      if (value == 'refresh') {
                        refreshActiveAccountRef(ref);
                      } else if (value == 'logout') {
                        _logout();
                      } else if (value == 'relogin') {
                        _relogin();
                      }
                    },
                    itemBuilder: (_) => <PopupMenuEntry<String>>[
                      const PopupMenuItem(
                        value: 'refresh',
                        child: Text('刷新会员与资料'),
                      ),
                      const PopupMenuItem(
                        value: 'relogin',
                        child: Text('重新登录'),
                      ),
                      const PopupMenuItem(value: 'logout', child: Text('退出登录')),
                    ],
                  ),
              ],
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    _Avatar(session: account.session, loggedIn: loggedIn),
                    const SizedBox(width: KesongSpace.sm),
                    Expanded(
                      child: Row(
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              !pluginReady ? '账号插件未启用' : account.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                          if (loggedIn && vip != null && vip.isVip) ...<Widget>[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: colors.accentInk,
                                borderRadius: BorderRadius.circular(
                                  KesongRadius.pill,
                                ),
                              ),
                              child: Text(
                                vip.concept ? '概念版' : 'VIP',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colors.onAccent,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: KesongSpace.xs),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        !pluginReady
                            ? notReadyHint
                            : !loggedIn
                            ? (supportsRecommendations
                                  ? '登录酷狗账号，同步会员、歌单、每日推荐与 FM'
                                  : '登录${active.sourceName}账号，同步会员、歌单与我喜欢')
                            : account.vipLoading
                            ? '正在读取会员状态…'
                            : vip != null
                            ? '${vip.label}${vip.expireAt > 0 ? ' · 有效期至 ${_expireText(vip.expireAt)}' : ''}'
                            : (account.vipError ?? '${active.sourceName}账号'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: account.vipError != null && loggedIn
                              ? colors.danger
                              : colors.inkSoft,
                        ),
                      ),
                    ),
                    const SizedBox(width: KesongSpace.sm),
                    if (!loggedIn)
                      _PillAction(
                        label: pluginReady ? '去登录' : '去启用',
                        onTap: _login,
                      )
                    else
                      PopupMenuButton<String>(
                        tooltip: '账号操作',
                        icon: Icon(
                          Icons.more_horiz_rounded,
                          color: colors.inkSoft,
                        ),
                        onSelected: (value) {
                          if (value == 'refresh') {
                            refreshActiveAccountRef(ref);
                          } else if (value == 'logout') {
                            _logout();
                          } else if (value == 'relogin') {
                            _relogin();
                          }
                        },
                        itemBuilder: (_) => <PopupMenuEntry<String>>[
                          const PopupMenuItem(
                            value: 'refresh',
                            child: Text('刷新会员与资料'),
                          ),
                          const PopupMenuItem(
                            value: 'relogin',
                            child: Text('重新登录'),
                          ),
                          const PopupMenuItem(
                            value: 'logout',
                            child: Text('退出登录'),
                          ),
                        ],
                      ),
                  ],
                ),
              ],
            ),
          if (showFooter) ...<Widget>[
            const SizedBox(height: KesongSpace.sm),
            Divider(height: 1, color: colors.lineSoft),
            const SizedBox(height: KesongSpace.sm),
            Wrap(
              spacing: KesongSpace.xs,
              runSpacing: KesongSpace.xs,
              children: <Widget>[
                if (active.supportsDailyVip)
                  _MiniAction(
                    icon: Icons.card_giftcard_rounded,
                    label: _claiming ? '领取中…' : '领取今日概念版 VIP',
                    onTap: _claiming ? () {} : _claimVip,
                    primary: true,
                  ),
                if (account.vipError != null)
                  _MiniAction(
                    icon: Icons.refresh_rounded,
                    label: '重试会员状态',
                    onTap: () => refreshActiveAccountRef(ref),
                  ),
              ],
            ),
          ],
          if (active.sources.isNotEmpty) ...<Widget>[
            const SizedBox(height: KesongSpace.sm),
            Divider(height: 1, color: colors.lineSoft),
            const SizedBox(height: KesongSpace.xs),
            Row(
              children: <Widget>[
                Icon(Icons.check_circle_rounded, size: 14, color: colors.sage),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    '已登录 ${active.sources.where((s) => s.loggedIn).length} 个平台',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.muted,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// 账号来源切换器：轨道里分段浮起，选中段用白底描边（奶油）或青提渐变（果冻）。
String? _accountSourceIconAsset(String sourceId) {
  switch (sourceId) {
    case 'kugou':
      return 'assets/branding/accounts/kugou.webp';
    case 'qq':
      return 'assets/branding/accounts/qq.webp';
    case 'netease':
      return 'assets/branding/accounts/netease.webp';
    default:
      return null;
  }
}

class _AccountSourceBadge extends StatelessWidget {
  const _AccountSourceBadge({
    required this.source,
    required this.selected,
    required this.isJelly,
    this.size = 22,
  });

  final AccountSourceOption source;
  final bool selected;
  final bool isJelly;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final short = source.shortName.trim().isNotEmpty
        ? source.shortName.trim()
        : source.accountLabel;
    final fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: selected && isJelly
            ? colors.onAccent.withValues(alpha: 0.16)
            : colors.accentSoft,
        shape: BoxShape.circle,
      ),
      child: Text(
        short.isEmpty ? '?' : short.substring(0, 1),
        style: theme.textTheme.labelSmall?.copyWith(
          color: selected && isJelly ? colors.onAccent : colors.accentInk,
          fontWeight: FontWeight.w700,
          fontSize: size * 0.5,
        ),
      ),
    );
    final iconAsset = _accountSourceIconAsset(source.sourceId);
    if (iconAsset == null) return fallback;
    return ClipOval(
      child: Image.asset(
        iconAsset,
        width: size,
        height: size,
        cacheWidth: size.ceil(),
        cacheHeight: size.ceil(),
        useLogicalCacheSize: true,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        errorBuilder: (context, error, stackTrace) => fallback,
      ),
    );
  }
}

const String _kAccountSheetManagePlugins = '__manage_account_plugins__';

/// 账号卡顶部的「当前账号」胶囊：只展示当前音源，点开账号与平台列表。
class _CurrentAccountButton extends StatelessWidget {
  const _CurrentAccountButton({
    required this.source,
    required this.name,
    required this.onTap,
  });

  final AccountSourceOption source;
  final String name;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return KesongPressable(
      key: const ValueKey<String>('account-current-source-button'),
      onTap: onTap,
      scale: 0.98,
      semanticLabel: '当前账号 $name，切换账号',
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: colors.accentSoft.withValues(
            alpha: colors.isJelly ? 0.72 : 0.9,
          ),
          borderRadius: BorderRadius.circular(KesongRadius.lg),
          border: Border.all(color: colors.accent.withValues(alpha: 0.28)),
        ),
        child: Row(
          children: <Widget>[
            _AccountSourceBadge(
              source: source,
              selected: false,
              isJelly: colors.isJelly,
              size: 28,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    '当前账号',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.muted,
                      height: 1.1,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: colors.accentInk,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Text(
              '切换',
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.accentInk,
                fontWeight: FontWeight.w700,
              ),
            ),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 18,
              color: colors.accentInk,
            ),
          ],
        ),
      ),
    );
  }
}

/// 账号与平台列表面板：横屏右侧抽屉、竖屏底部弹层共用。
class _AccountPlatformSheet extends ConsumerWidget {
  const _AccountPlatformSheet({required this.onManagePlugins});

  final VoidCallback onManagePlugins;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final active = ref.watch(activeAccountProvider);
    final records = ref.watch(pluginAccountManagerProvider).accounts;
    final landscape = kesongIsCompactLandscape(context);
    final loggedInCount = active.sources.where((s) => s.loggedIn).length;

    Widget row(AccountSourceOption source) {
      final selected = source.sourceId == active.sourceId;
      final nickname = records[source.sourceId]?.nickname?.trim() ?? '';
      final status = selected
          ? (source.loggedIn
                ? '${nickname.isNotEmpty ? nickname : active.state.displayName} · 已登录'
                : '未登录 · 点击登录')
          : (source.loggedIn
                ? (nickname.isNotEmpty ? '$nickname · 已登录' : '已登录')
                : '未登录 · 点击登录');
      final actionColor = selected || source.loggedIn
          ? colors.accentInk
          : colors.muted;
      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: KesongPressable(
          key: ValueKey<String>('account-source-${source.sourceId}'),
          onTap: () => Navigator.of(context).pop(source.sourceId),
          scale: 0.98,
          semanticLabel:
              '${source.accountLabel}账号，${source.loggedIn ? '已登录' : '未登录'}${selected ? '，当前账号' : ''}',
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: selected ? colors.accentSoft : Colors.transparent,
              borderRadius: BorderRadius.circular(KesongRadius.lg),
              border: Border.all(
                color: selected
                    ? colors.accent.withValues(alpha: 0.32)
                    : Colors.transparent,
              ),
            ),
            child: Row(
              children: <Widget>[
                _AccountSourceBadge(
                  source: source,
                  selected: false,
                  isJelly: colors.isJelly,
                  size: 30,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        source.accountLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: selected ? colors.accentInk : colors.ink,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        status,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (selected)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        Icons.check_circle_rounded,
                        size: 16,
                        color: colors.accent,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        '当前',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.accentInk,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  )
                else
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        source.loggedIn ? '切换' : '去登录',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: actionColor,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 16,
                        color: actionColor,
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      );
    }

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight:
            MediaQuery.of(context).size.height * (landscape ? 1.0 : 0.82),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (!landscape) ...<Widget>[
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: colors.line,
                  borderRadius: BorderRadius.circular(KesongRadius.pill),
                ),
              ),
              const SizedBox(height: 10),
            ],
            Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        '账号与平台',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '同一时间只启用一个音源',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                KesongPressable(
                  onTap: () => Navigator.of(context).pop(),
                  semanticLabel: '关闭',
                  child: Container(
                    width: 32,
                    height: 32,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: colors.surfaceAt(0.62),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: colors.inkSoft,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Flexible(
              child: ListView(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                children: <Widget>[
                  for (final source in active.sources) row(source),
                  KesongPressable(
                    key: const ValueKey<String>('account-add-platform'),
                    onTap: onManagePlugins,
                    scale: 0.98,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 48),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: colors.surfaceAt(0.35),
                        borderRadius: BorderRadius.circular(KesongRadius.lg),
                        border: Border.all(color: colors.lineSoft),
                      ),
                      child: Row(
                        children: <Widget>[
                          Container(
                            width: 30,
                            height: 30,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: colors.surfaceAt(0.55),
                              shape: BoxShape.circle,
                              border: Border.all(color: colors.line),
                            ),
                            child: Icon(
                              Icons.add_rounded,
                              size: 17,
                              color: colors.muted,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Text(
                                  '添加音乐平台',
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: colors.inkSoft,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  '更多平台通过插件扩展',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            Icons.add_rounded,
                            size: 16,
                            color: colors.muted,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Divider(height: 1, color: colors.lineSoft),
            const SizedBox(height: 6),
            Row(
              children: <Widget>[
                KesongPressable(
                  onTap: onManagePlugins,
                  semanticLabel: '管理账号插件',
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: KesongSpace.xs,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          Icons.extension_rounded,
                          size: 15,
                          color: colors.accentInk,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          '管理账号插件',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.accentInk,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const Spacer(),
                Text(
                  '$loggedInCount 个已登录',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.muted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.session, required this.loggedIn});

  final AccountSession session;
  final bool loggedIn;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final fallback = Container(
      width: 52,
      height: 52,
      alignment: Alignment.center,
      child: Icon(
        loggedIn ? Icons.person_rounded : Icons.music_note_rounded,
        color: colors.onAccent,
      ),
    );
    return Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[colors.accent, colors.accentDeep],
        ),
        border: Border.all(color: colors.surfaceAt(0.7), width: 2),
      ),
      child: ClipOval(
        child: loggedIn && session.avatar.isNotEmpty
            ? Image(
                image: kesongSizedImageProvider(
                  KesongNetworkImageProvider(
                    session.avatar,
                    headers: kesongImageHeaders(session.avatar),
                  ),
                  width: 52,
                  height: 52,
                ),
                width: 52,
                height: 52,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => fallback,
              )
            : fallback,
      ),
    );
  }
}

class _PillAction extends StatelessWidget {
  const _PillAction({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return KesongPressable(
      onTap: onTap,
      scale: 0.95,
      child: Container(
        constraints: const BoxConstraints(minHeight: KesongTouch.minTarget),
        padding: const EdgeInsets.symmetric(horizontal: KesongSpace.md),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: colors.accentInk,
          borderRadius: BorderRadius.circular(KesongRadius.pill),
        ),
        child: Text(
          label,
          style: theme.textTheme.labelMedium?.copyWith(
            color: colors.onAccent,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _MiniAction extends StatelessWidget {
  const _MiniAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.primary = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final fg = primary ? colors.accentInk : colors.inkSoft;
    return KesongPressable(
      onTap: onTap,
      scale: 0.96,
      child: Container(
        constraints: const BoxConstraints(minHeight: KesongTouch.minTarget),
        padding: const EdgeInsets.symmetric(horizontal: KesongSpace.sm),
        decoration: BoxDecoration(
          color: colors.surfaceAt(0.72),
          borderRadius: BorderRadius.circular(KesongRadius.pill),
          border: Border.all(
            color: primary
                ? colors.accent.withValues(alpha: 0.35)
                : colors.line,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 15, color: fg),
            const SizedBox(width: 5),
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: fg,
                fontWeight: primary ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LikedHeroCover extends StatelessWidget {
  const _LikedHeroCover({required this.cover, required this.heroInk});

  final String? cover;
  final Color heroInk;

  @override
  Widget build(BuildContext context) {
    final remote = cover?.trim() ?? '';
    final fallback = Container(
      width: 64,
      height: 64,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: heroInk.withValues(alpha: 0.16),
        border: Border.all(color: heroInk.withValues(alpha: 0.22)),
      ),
      child: Icon(Icons.favorite_rounded, color: heroInk, size: 30),
    );
    if (remote.isEmpty) return fallback;
    return Container(
      width: 64,
      height: 64,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: heroInk.withValues(alpha: 0.16),
      ),
      clipBehavior: Clip.antiAlias,
      child: Image(
        image: kesongSizedImageProvider(
          KesongNetworkImageProvider(
            remote,
            headers: kesongImageHeaders(remote),
          ),
          width: 64,
          height: 64,
        ),
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) => fallback,
      ),
    );
  }
}
