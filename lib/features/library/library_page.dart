import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/widgets/moe_card.dart';
import '../../core/widgets/moe_icon_button.dart';
import '../../core/widgets/moe_mascot.dart';
import '../../core/widgets/moe_playlist_cover.dart';
import '../../core/widgets/moe_pressable.dart';
import '../../core/widgets/moe_section_header.dart';
import '../../core/widgets/moe_state_view.dart';
import '../account/account_controller.dart';
import '../account/cloud_library_controller.dart';
import '../account/login_sheet.dart';
import '../account/models/account_models.dart';
import '../player/models/track.dart';
import '../player/player_controller.dart';
import '../player/widgets/cover_art.dart';
import '../update/update_controller.dart';
import '../update/update_sheet.dart';
import 'cache_controller.dart';
import 'library_controller.dart';
import 'models/cache_models.dart';
import 'widgets/library_sheets.dart';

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
    final colors = MoeColors.of(context);
    final hasPlayer = ref.watch(
      playerControllerProvider.select((state) => state.hasTrack),
    );
    final account = ref.watch(accountControllerProvider);
    final cloud = ref.watch(cloudLibraryControllerProvider);
    final library = ref.watch(libraryControllerProvider);
    final cache = ref.watch(cacheControllerProvider);
    final updateVersion = ref.watch(
      updateControllerProvider.select((state) => state.noticeVersion),
    );
    final allLists = <CloudPlaylist>[
      ...cloud.ownPlaylists,
      ...cloud.savedPlaylists,
    ];

    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        onRefresh: () async {
          if (!account.isLoggedIn) return;
          await Future.wait(<Future<void>>[
            ref.read(accountControllerProvider.notifier).retryAll(),
            ref.read(cloudLibraryControllerProvider.notifier).refreshAll(),
          ]);
        },
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            MoeGutter.page,
            14,
            MoeGutter.page,
            hasPlayer ? 214 : 132,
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
                      Text('账号歌单、喜欢与最近播放', style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
                SizedBox(
                  width: MoeTouch.minTarget,
                  height: MoeTouch.minTarget,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: <Widget>[
                      MoeIconButton(
                        icon: Icons.tune_rounded,
                        tooltip: '设置与外观',
                        onTap: () => context.push('/settings'),
                      ),
                      if (updateVersion != null)
                        Positioned(
                          top: 5,
                          right: 5,
                          child: Container(
                            key: const Key('settings-update-dot'),
                            width: 9,
                            height: 9,
                            decoration: BoxDecoration(
                              color: colors.danger,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: colors.surface,
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (updateVersion != null) ...<Widget>[
              const SizedBox(height: MoeSpace.md),
              _UpdateBanner(
                version: updateVersion,
                onOpen: () => showUpdateSheet(context),
                onDismiss: () =>
                    ref.read(updateControllerProvider.notifier).dismissNotice(),
              ),
            ],
            const SizedBox(height: MoeSpace.lg),
            const _AccountCard(),
            const SizedBox(height: MoeSpace.md),
            _LikedHeroCard(
              account: account,
              cloud: cloud,
              onLogin: () => showLoginSheet(context),
            ),
            const SizedBox(height: 26),
            MoeSectionHeader(
              title: '账号歌单',
              subtitle: !account.isLoggedIn
                  ? '登录后自动同步酷狗歌单'
                  : cloud.listsLoading && cloud.playlists.isEmpty
                  ? '正在同步账号歌单…'
                  : allLists.isEmpty
                  ? '账号里的歌单会出现在这里'
                  : '我的 ${cloud.ownPlaylists.length} 张 · 收藏 ${cloud.savedPlaylists.length} 张',
              actionLabel: account.isLoggedIn ? '新建' : null,
              onAction: account.isLoggedIn
                  ? () => _newCloudPlaylist(context, ref)
                  : null,
            ),
            const SizedBox(height: MoeSpace.xs),
            _CloudPlaylistsSection(
              account: account,
              cloud: cloud,
              onLogin: () => showLoginSheet(context),
              onCreate: () => _newCloudPlaylist(context, ref),
            ),
            const SizedBox(height: 26),
            Row(
              children: <Widget>[
                Expanded(
                  child: _MiniStat(
                    icon: Icons.history_rounded,
                    label: '最近播放',
                    value: '${library.recents.length}',
                    tint: colors.coolStart.withValues(alpha: 0.5),
                    iconColor: colors.coolInk,
                    onTap: () => context.push('/recents'),
                  ),
                ),
                const SizedBox(width: MoeSpace.xs),
                Expanded(
                  child: _MiniStat(
                    icon: Icons.offline_pin_rounded,
                    label: '离线缓存',
                    value: '${cache.count}',
                    tint: colors.sageStart,
                    iconColor: colors.accentInk,
                    onTap: () => context.push('/cache'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: MoeSpace.sm),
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
}

/// 我的页顶部的轻量更新条：只在本版本未忽略时出现，关闭即忽略该版本。
class _UpdateBanner extends StatelessWidget {
  const _UpdateBanner({
    required this.version,
    required this.onOpen,
    required this.onDismiss,
  });

  final String version;
  final VoidCallback onOpen;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final colors = MoeColors.of(context);
    final theme = Theme.of(context);
    return Container(
      key: const Key('library-update-banner'),
      decoration: BoxDecoration(
        color: colors.accentSoft,
        borderRadius: BorderRadius.circular(MoeRadius.lg),
        border: Border.all(color: colors.accent.withValues(alpha: 0.30)),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: MoePressable(
              onTap: onOpen,
              haptic: false,
              scale: 0.985,
              semanticLabel: '可颂音乐 $version 可更新，查看',
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: MoeTouch.minTarget,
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
                          borderRadius: BorderRadius.circular(MoeRadius.sm),
                        ),
                        child: Icon(
                          Icons.system_update_alt_rounded,
                          size: 16,
                          color: colors.accentInk,
                        ),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          '可颂音乐 $version 可更新',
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
            child: MoePressable(
              onTap: onDismiss,
              haptic: false,
              semanticLabel: '忽略此版本',
              child: SizedBox(
                key: const Key('library-update-dismiss'),
                width: MoeTouch.minTarget,
                height: MoeTouch.minTarget,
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

class _LikedHeroCard extends ConsumerWidget {
  const _LikedHeroCard({
    required this.account,
    required this.cloud,
    required this.onLogin,
  });

  final AccountState account;
  final CloudLibraryState cloud;
  final VoidCallback onLogin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);
    if (!account.isLoggedIn) {
      return MoePressable(
        onTap: onLogin,
        scale: 0.985,
        child: MoeCard(
          padding: const EdgeInsets.all(MoeSpace.md),
          radius: MoeRadius.lg,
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
              const MoeMascot(pose: MoeMascotPose.sun, size: 56),
              const SizedBox(width: MoeSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('我喜欢', style: theme.textTheme.titleLarge),
                    const SizedBox(height: 3),
                    Text(
                      '登录后同步酷狗账号里的收藏与歌单',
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
    return MoePressable(
      onTap: open,
      scale: 0.985,
      child: MoeCard(
        padding: const EdgeInsets.all(MoeSpace.md),
        radius: MoeRadius.lg,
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
            const SizedBox(width: MoeSpace.sm),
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
                        label: '酷狗账号同步',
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
            MoePressable(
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
                    .playTrack(tracks.first, queue: tracks, index: 0);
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
    final colors = MoeColors.of(context);
    final theme = Theme.of(context);
    final fg = onHero ? colors.onAccent : colors.inkSoft;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: onHero
            ? colors.onAccent.withValues(alpha: 0.16)
            : colors.surfaceAt(0.7),
        borderRadius: BorderRadius.circular(MoeRadius.pill),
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

class _CloudPlaylistsSection extends ConsumerWidget {
  const _CloudPlaylistsSection({
    required this.account,
    required this.cloud,
    required this.onLogin,
    required this.onCreate,
  });

  final AccountState account;
  final CloudLibraryState cloud;
  final VoidCallback onLogin;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = MoeColors.of(context);
    final theme = Theme.of(context);
    if (!account.isLoggedIn) {
      return MoeCard(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: MoeStateView(
          compact: true,
          icon: Icons.cloud_outlined,
          title: '登录后同步账号歌单',
          message: '扫码或用手机号登录酷狗账号，歌单、我喜欢都会自动出现在这里。',
          actionLabel: '去登录',
          onAction: onLogin,
        ),
      );
    }
    if (cloud.listsLoading && cloud.playlists.isEmpty) {
      return MoeCard(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          children: <Widget>[
            for (var i = 0; i < 2; i++)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: MoeSpace.md,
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
      return MoeCard(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: MoeStateView(
          compact: true,
          icon: Icons.cloud_off_rounded,
          mascot: MoeMascotPose.sad,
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
      return MoeCard(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: MoeStateView(
          compact: true,
          icon: Icons.queue_music_rounded,
          mascot: MoeMascotPose.sleep,
          title: '还没有账号歌单',
          message: '新建一张歌单，歌曲会自动同步到酷狗账号。',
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
            padding: const EdgeInsets.only(bottom: MoeSpace.xs),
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
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: MoeSpace.sm,
            crossAxisSpacing: MoeSpace.sm,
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
    final colors = MoeColors.of(context);
    return MoePressable(
      onTap: onTap,
      scale: 0.97,
      child: MoeCard(
        padding: const EdgeInsets.all(10),
        radius: MoeRadius.lg,
        shadow: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: SizedBox(
                width: double.infinity,
                child: MoePlaylistCover(
                  name: playlist.name,
                  cover: playlist.cover,
                  isLike: playlist.isLike,
                  radius: MoeRadius.md,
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

class _MiniStat extends StatelessWidget {
  const _MiniStat({
    required this.icon,
    required this.label,
    required this.value,
    required this.tint,
    required this.iconColor,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color tint;
  final Color iconColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);
    return MoePressable(
      onTap: onTap,
      haptic: false,
      scale: 0.97,
      child: MoeCard(
        padding: const EdgeInsets.all(12),
        radius: MoeRadius.md,
        shadow: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: tint,
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(icon, size: 16, color: iconColor),
            ),
            const SizedBox(height: 10),
            Text(
              value,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 1),
            Text(
              label,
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
    final colors = MoeColors.of(context);
    final latest = recents.isEmpty ? null : recents.first;
    final covers = recents.take(3).toList();
    return MoePressable(
      onTap: onTap,
      scale: 0.985,
      child: MoeCard(
        padding: const EdgeInsets.all(12),
        radius: MoeRadius.lg,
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
                              child: MoeCoverArt(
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
            const SizedBox(width: MoeSpace.sm),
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
            const SizedBox(width: MoeSpace.xs),
            Icon(Icons.chevron_right_rounded, color: colors.muted),
          ],
        ),
      ),
    );
  }
}

class _AccountCard extends ConsumerStatefulWidget {
  const _AccountCard();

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
    final ok = await showLoginSheet(context);
    if (!ok || !mounted) return;
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(const SnackBar(content: Text('登录成功，正在同步会员状态与歌单')));
  }

  Future<void> _claimVip() async {
    if (_claiming) return;
    setState(() => _claiming = true);
    final result = await ref
        .read(accountControllerProvider.notifier)
        .claimDailyVip();
    if (!mounted) return;
    setState(() => _claiming = false);
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(result.message)));
  }

  Future<void> _logout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('退出酷狗账号？'),
        content: const Text('退出后会清除本机保存的登录凭证，账号歌单与每日推荐需要重新登录才能看到。'),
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
    await ref.read(accountControllerProvider.notifier).logout();
  }

  Future<void> _relogin() async {
    await _logout();
    if (mounted) await _login();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);
    final account = ref.watch(accountControllerProvider);
    final vip = account.vip;
    final loggedIn = account.isLoggedIn;

    return MoeCard(
      padding: const EdgeInsets.all(MoeSpace.md),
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
          Row(
            children: <Widget>[
              _Avatar(session: account.session, loggedIn: loggedIn),
              const SizedBox(width: MoeSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            account.displayName,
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
                                MoeRadius.pill,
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
                      !loggedIn
                          ? '登录酷狗账号，同步会员、歌单、每日推荐与 FM'
                          : account.vipLoading
                          ? '正在读取会员状态…'
                          : vip != null
                          ? '${vip.label}${vip.expireAt > 0 ? ' · 有效期至 ${_expireText(vip.expireAt)}' : ''}'
                          : (account.vipError ?? '酷狗账号'),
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
                _PillAction(label: '去登录', onTap: _login)
              else
                PopupMenuButton<String>(
                  tooltip: '账号操作',
                  icon: Icon(Icons.more_horiz_rounded, color: colors.inkSoft),
                  onSelected: (value) {
                    if (value == 'refresh') {
                      ref.read(accountControllerProvider.notifier).retryAll();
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
                    const PopupMenuItem(value: 'relogin', child: Text('重新登录')),
                    const PopupMenuItem(value: 'logout', child: Text('退出登录')),
                  ],
                ),
            ],
          ),
          if (loggedIn) ...<Widget>[
            const SizedBox(height: MoeSpace.sm),
            Divider(height: 1, color: colors.lineSoft),
            const SizedBox(height: MoeSpace.sm),
            Wrap(
              spacing: MoeSpace.xs,
              runSpacing: MoeSpace.xs,
              children: <Widget>[
                _MiniAction(
                  icon: Icons.card_giftcard_rounded,
                  label: _claiming ? '领取中…' : '领取今日概念版 VIP',
                  onTap: _claiming ? () {} : _claimVip,
                  primary: true,
                ),
                if (account.tokenDead)
                  _MiniAction(
                    icon: Icons.login_rounded,
                    label: '登录已失效，重新登录',
                    onTap: _relogin,
                    danger: true,
                  )
                else if (account.vipError != null)
                  _MiniAction(
                    icon: Icons.refresh_rounded,
                    label: '重试会员状态',
                    onTap: () => ref
                        .read(accountControllerProvider.notifier)
                        .refreshVip(),
                  ),
              ],
            ),
          ],
        ],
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
    final colors = MoeColors.of(context);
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
            ? Image.network(
                session.avatar,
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
    final colors = MoeColors.of(context);
    final theme = Theme.of(context);
    return MoePressable(
      onTap: onTap,
      scale: 0.95,
      child: Container(
        constraints: const BoxConstraints(minHeight: MoeTouch.minTarget),
        padding: const EdgeInsets.symmetric(horizontal: MoeSpace.md),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: colors.accentInk,
          borderRadius: BorderRadius.circular(MoeRadius.pill),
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
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final colors = MoeColors.of(context);
    final theme = Theme.of(context);
    final fg = danger
        ? colors.danger
        : primary
        ? colors.accentInk
        : colors.inkSoft;
    return MoePressable(
      onTap: onTap,
      scale: 0.96,
      child: Container(
        constraints: const BoxConstraints(minHeight: 36),
        padding: const EdgeInsets.symmetric(horizontal: MoeSpace.sm),
        decoration: BoxDecoration(
          color: colors.surfaceAt(0.72),
          borderRadius: BorderRadius.circular(MoeRadius.pill),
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
                fontWeight: primary || danger
                    ? FontWeight.w700
                    : FontWeight.w500,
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
      child: Image.network(
        remote,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) => fallback,
      ),
    );
  }
}
