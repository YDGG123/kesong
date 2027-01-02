import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/diagnostics/kesong_navigation_log.dart';
import '../../core/widgets/kesong_background.dart';
import '../../core/widgets/kesong_buttons.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_landscape_secondary.dart';
import '../../core/widgets/kesong_page_header.dart';
import '../../core/widgets/kesong_responsive.dart';
import '../../core/widgets/kesong_state_view.dart';
import '../player/models/track.dart';
import '../player/player_controller.dart';
import '../player/widgets/mini_player.dart';
import 'local_library_models.dart';
import 'local_library_providers.dart';
import 'local_library_views.dart';
import 'local_music_models.dart';

class _CollectionViewData {
  const _CollectionViewData({
    required this.title,
    required this.subtitle,
    required this.tracks,
    required this.coverPath,
    required this.folder,
    required this.readonly,
    this.artistAlbums = const <LocalAlbumGroup>[],
  });

  final String title;
  final String subtitle;
  final List<LocalMusicTrack> tracks;
  final String coverPath;
  final bool folder;
  final bool readonly;
  final List<LocalAlbumGroup> artistAlbums;
}

/// 本地合集详情：专辑 / 歌手 / 文件夹共用同一个骨架。
class LocalCollectionDetailPage extends ConsumerWidget {
  const LocalCollectionDetailPage({
    super.key,
    required this.type,
    required this.collectionKey,
  });

  final LocalCollectionType type;
  final String collectionKey;

  _CollectionViewData? _resolve(WidgetRef ref) {
    if (type == LocalCollectionType.album) {
      final albums = ref.watch(localAlbumGroupsProvider);
      for (final album in albums) {
        if (album.key != collectionKey) continue;
        return _CollectionViewData(
          title: album.displayTitle,
          subtitle: '${album.artistLabel} · ${album.count} 首',
          tracks: album.tracks,
          coverPath: album.coverPath,
          folder: false,
          readonly: false,
        );
      }
      return null;
    }
    if (type == LocalCollectionType.artist) {
      final artists = ref.watch(localArtistGroupsProvider);
      for (final artist in artists) {
        if (artist.key != collectionKey) continue;
        final albums = sortLocalAlbums(groupLocalAlbums(artist.tracks));
        return _CollectionViewData(
          title: artist.name,
          subtitle: '${artist.count} 首歌 · ${artist.albumCount} 张专辑',
          tracks: artist.tracks,
          coverPath: artist.coverPath,
          folder: false,
          readonly: false,
          artistAlbums: albums,
        );
      }
      return null;
    }
    final folders = ref.watch(localFolderGroupsProvider);
    for (final folder in folders) {
      if (folder.key != collectionKey) continue;
      return _CollectionViewData(
        title: folder.name,
        subtitle: folder.subtitle,
        tracks: folder.tracks,
        coverPath: '',
        folder: true,
        readonly: folder.readonly,
      );
    }
    return null;
  }

  Future<void> _play(
    BuildContext context,
    WidgetRef ref,
    List<LocalMusicTrack> source,
    int index, {
    bool shuffle = false,
  }) async {
    if (source.isEmpty) return;
    var at = index;
    var items = source;
    if (shuffle) {
      final order = List<int>.generate(source.length, (i) => i)..shuffle();
      items = <LocalMusicTrack>[for (final i in order) source[i]];
      at = 0;
    }
    final queue = <Track>[for (final item in items) item.toTrack()];
    await ref
        .read(playerControllerProvider.notifier)
        .playTrack(queue[at], queue: queue, index: at, origin: 'local');
    if (!context.mounted) return;
    await openKesongPlayer<void>(context, 'local_collection');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final landscape = kesongIsCompactLandscape(context);
    final data = _resolve(ref);
    final hasPlayer = ref.watch(
      playerControllerProvider.select((state) => state.hasTrack),
    );

    if (data == null) {
      return Scaffold(
        backgroundColor: colors.bg,
        body: KesongBackground(
          child: Center(
            child: KesongStateView(
              icon: Icons.inbox_rounded,
              title: '这个本地合集已经不存在了',
              message: '可能已重新扫描本地曲库或删除了相关文件，返回本地音乐重新选择。',
              actionLabel: '返回',
              onAction: () => context.canPop() ? context.pop() : null,
              compact: landscape,
            ),
          ),
        ),
      );
    }

    Widget albumStrip() {
      if (data.artistAlbums.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '专辑',
            style: theme.textTheme.labelMedium?.copyWith(
              color: colors.inkSoft,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: KesongSpace.xs),
          SizedBox(
            height: 94,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: data.artistAlbums.length,
              separatorBuilder: (context, index) =>
                  const SizedBox(width: KesongSpace.sm),
              itemBuilder: (context, index) {
                final album = data.artistAlbums[index];
                return SizedBox(
                  width: 78,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      GestureDetector(
                        key: ValueKey<String>(
                          'local-collection-album-${album.key}',
                        ),
                        onTap: () => context.push(
                          localCollectionLocation(
                            LocalCollectionType.album,
                            album.key,
                          ),
                        ),
                        child: SizedBox(
                          width: 70,
                          height: 70,
                          child: LocalCollectionCover(
                            name: album.unknown ? '未命名专辑' : album.name,
                            coverPath: album.coverPath,
                            radius: KesongRadius.md,
                            centralText: '',
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        album.displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      );
    }

    Widget trackCard({required bool compact}) {
      return KesongCard(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          children: <Widget>[
            for (var i = 0; i < data.tracks.length; i++)
              LocalTrackTile(
                key: ValueKey<String>(
                  'local-collection-track-${data.tracks[i].id}',
                ),
                track: data.tracks[i],
                compact: compact,
                onTap: () => _play(context, ref, data.tracks, i),
              ),
          ],
        ),
      );
    }

    if (landscape) {
      return Scaffold(
        backgroundColor: colors.bg,
        body: KesongBackground(
          child: SafeArea(
            bottom: false,
            left: false,
            right: false,
            child: KesongLandscapeSecondaryScaffold(
              title: data.title,
              subtitle: '${type.label} · ${data.subtitle}',
              actions: <Widget>[
                KesongLandscapeActionPill(
                  key: const ValueKey<String>('land-local-collection-shuffle'),
                  label: '随机播放',
                  icon: Icons.shuffle_rounded,
                  onTap: data.tracks.isEmpty
                      ? null
                      : () =>
                            _play(context, ref, data.tracks, 0, shuffle: true),
                ),
                KesongLandscapeActionPill(
                  key: const ValueKey<String>('land-local-collection-play-all'),
                  label: '播放全部',
                  icon: Icons.play_arrow_rounded,
                  tone: KesongLandscapeActionTone.primary,
                  onTap: data.tracks.isEmpty
                      ? null
                      : () => _play(context, ref, data.tracks, 0),
                ),
              ],
              leftWidth: 188,
              left: SingleChildScrollView(
                child: Column(
                  children: <Widget>[
                    SizedBox(
                      width: 132,
                      height: 132,
                      child: LocalCollectionCover(
                        name: data.title,
                        coverPath: data.coverPath,
                        radius: KesongRadius.xl,
                        folder: data.folder,
                        readonly: data.readonly,
                      ),
                    ),
                    const SizedBox(height: KesongSpace.sm),
                    Text(
                      data.title,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      data.subtitle,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              child: ListView(
                key: const ValueKey<String>('local-collection-detail-list'),
                padding: const EdgeInsets.only(bottom: 12),
                children: <Widget>[
                  if (data.artistAlbums.isNotEmpty) ...<Widget>[
                    albumStrip(),
                    const SizedBox(height: KesongSpace.sm),
                  ],
                  trackCard(compact: true),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: colors.bg,
      body: KesongBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  KesongGutter.page,
                  12,
                  KesongGutter.page,
                  0,
                ),
                child: KesongPageHeader(
                  title: type.label,
                  subtitle: '本地音乐 · ${data.tracks.length} 首',
                ),
              ),
              Expanded(
                child: ListView(
                  key: const ValueKey<String>('local-collection-detail-list'),
                  padding: const EdgeInsets.fromLTRB(
                    KesongGutter.page,
                    KesongSpace.sm,
                    KesongGutter.page,
                    24,
                  ),
                  children: <Widget>[
                    Center(
                      child: Column(
                        children: <Widget>[
                          SizedBox(
                            width: 118,
                            height: 118,
                            child: LocalCollectionCover(
                              name: data.title,
                              coverPath: data.coverPath,
                              radius: KesongRadius.xl,
                              folder: data.folder,
                              readonly: data.readonly,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            data.title,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            data.subtitle,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.muted,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: KesongSpace.sm),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: KesongGhostButton(
                            label: '随机播放',
                            icon: Icons.shuffle_rounded,
                            expand: true,
                            onTap: data.tracks.isEmpty
                                ? null
                                : () => _play(
                                    context,
                                    ref,
                                    data.tracks,
                                    0,
                                    shuffle: true,
                                  ),
                          ),
                        ),
                        const SizedBox(width: KesongSpace.sm),
                        Expanded(
                          child: KesongPrimaryButton(
                            label: '播放全部',
                            icon: Icons.play_arrow_rounded,
                            onTap: data.tracks.isEmpty
                                ? null
                                : () => _play(context, ref, data.tracks, 0),
                          ),
                        ),
                      ],
                    ),
                    if (data.artistAlbums.isNotEmpty) ...<Widget>[
                      const SizedBox(height: KesongSpace.md),
                      albumStrip(),
                    ],
                    const SizedBox(height: KesongSpace.sm),
                    trackCard(compact: false),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: hasPlayer
          ? const SafeArea(
              top: false,
              child: Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: MiniPlayer(),
              ),
            )
          : null,
    );
  }
}
