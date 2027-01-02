import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_pressable.dart';
import '../../core/widgets/kesong_state_view.dart';
import '../account/widgets/account_track_tile.dart';
import '../player/widgets/player_sheets.dart';
import 'local_library_models.dart';
import 'local_library_providers.dart';
import 'local_music_controller.dart';
import 'local_music_models.dart';

/// 本地歌曲行：沿用账号曲目行样式，补充时长与格式标签。
class LocalTrackTile extends StatelessWidget {
  const LocalTrackTile({
    super.key,
    required this.track,
    required this.onTap,
    this.compact = false,
  });

  final LocalMusicTrack track;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return AccountTrackTile(
      track: track.toTrack(),
      onTap: onTap,
      showMore: true,
      trailing: compact
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Text(
                  track.durationLabel,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.muted,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
                const SizedBox(height: 2),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: colors.surfaceSoft,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    track.formatLabel,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.inkSoft,
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

/// 本地合集封面：有真实封面用真实封面，否则用低饱和主题渐变 + 名称首字占位。
class LocalCollectionCover extends StatelessWidget {
  const LocalCollectionCover({
    super.key,
    required this.name,
    this.coverPath = '',
    this.radius = KesongRadius.lg,
    this.folder = false,
    this.readonly = false,
    this.caption = '',
    this.centralText,
  });

  final String name;
  final String coverPath;
  final double radius;
  final bool folder;
  final bool readonly;
  final String caption;

  /// 中间展示的文字；传空字符串隐藏，传 null 时按名称首字兜底。
  final String? centralText;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final hasCover =
        coverPath.trim().isNotEmpty && File(coverPath).existsSync();
    final Widget child;
    if (hasCover) {
      child = Image.file(
        File(coverPath),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (context, error, stackTrace) =>
            _buildFallback(context, colors, theme),
      );
    } else {
      child = _buildFallback(context, colors, theme);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox.expand(child: child),
    );
  }

  Widget _buildFallback(
    BuildContext context,
    KesongColors colors,
    ThemeData theme,
  ) {
    final palette = _collectionPalette(colors, localCoverSeed(name));
    final text = centralText ?? _initialOf(name);
    return LayoutBuilder(
      builder: (context, constraints) {
        final side = constraints.biggest.shortestSide;
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[palette.$1, palette.$2],
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              if (folder)
                Center(
                  child: Icon(
                    readonly
                        ? Icons.library_music_rounded
                        : Icons.folder_rounded,
                    size: side * 0.42,
                    color: Colors.white.withValues(alpha: 0.94),
                  ),
                )
              else if (text.isNotEmpty)
                Center(
                  child: Padding(
                    padding: EdgeInsets.all(side * 0.14),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        text,
                        maxLines: 1,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w900,
                          fontSize: side * 0.28,
                          height: 1.1,
                          shadows: const <Shadow>[
                            Shadow(
                              color: Color(0x33000000),
                              blurRadius: 8,
                              offset: Offset(0, 2),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              if (caption.trim().isNotEmpty)
                Positioned(
                  left: side * 0.1,
                  right: side * 0.06,
                  bottom: side * 0.08,
                  child: Text(
                    caption.trim(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: Colors.white.withValues(alpha: 0.92),
                      fontWeight: FontWeight.w800,
                      fontSize: side * 0.085,
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  static String _initialOf(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return '♪';
    final chars = trimmed.characters;
    return chars.isEmpty ? '♪' : chars.first;
  }

  static (Color, Color) _collectionPalette(KesongColors colors, int seed) {
    final dark = colors.bg.computeLuminance() < 0.35;
    final List<(Color, Color)> palettes;
    if (dark) {
      palettes = <(Color, Color)>[
        (colors.coolStart, colors.coolEnd),
        (colors.warmStart, colors.warmEnd),
        (colors.sageStart, colors.sageEnd),
        (colors.accentSoft, colors.surfaceSolid),
      ];
    } else {
      palettes = <(Color, Color)>[
        (Color.lerp(colors.coolStart, colors.coolInk, 0.78)!, colors.coolInk),
        (
          Color.lerp(colors.warmStart, colors.accentDeep, 0.8)!,
          colors.accentDeep,
        ),
        (
          Color.lerp(colors.sageStart, colors.sage, 0.86)!,
          Color.lerp(colors.sage, colors.ink, 0.42)!,
        ),
        (
          colors.accentDeep,
          Color.lerp(colors.accentDeep, colors.coolInk, 0.55)!,
        ),
      ];
    }
    return palettes[seed % palettes.length];
  }
}

/// 摘要行里的轻量排序胶囊（列表上方）。
class LocalSortCapsule extends StatelessWidget {
  const LocalSortCapsule({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return KesongPressable(
      onTap: onTap,
      scale: 0.95,
      semanticLabel: label,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: KesongTouch.minTarget,
          minWidth: KesongTouch.minTarget,
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: colors.accentSoft,
              borderRadius: BorderRadius.circular(KesongRadius.pill),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(Icons.sort_rounded, size: 14, color: colors.accentInk),
                const SizedBox(width: 4),
                Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.accentInk,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class LocalCollectionSearchEmpty extends StatelessWidget {
  const LocalCollectionSearchEmpty({
    super.key,
    required this.landscape,
    required this.onClearSearch,
    this.title = '没有找到匹配的本地内容',
  });

  final bool landscape;
  final VoidCallback onClearSearch;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: KesongStateView(
          icon: Icons.search_off_rounded,
          title: title,
          message: '换个关键词试试。',
          actionLabel: '清空搜索',
          actionIcon: Icons.close_rounded,
          onAction: onClearSearch,
          compact: landscape,
        ),
      ),
    );
  }
}

/// 本地音乐 · 专辑视图：两列封面网格（横屏一屏 4 列）。
class LocalAlbumsView extends ConsumerWidget {
  const LocalAlbumsView({
    super.key,
    required this.landscape,
    required this.descending,
    required this.onToggleSort,
    required this.onOpen,
    required this.onClearSearch,
    this.bottomPadding,
  });

  final bool landscape;
  final bool descending;
  final VoidCallback onToggleSort;
  final ValueChanged<LocalAlbumGroup> onOpen;
  final VoidCallback onClearSearch;
  final double? bottomPadding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final query = ref.watch(
      localMusicControllerProvider.select((state) => state.query),
    );
    final all = ref.watch(localAlbumGroupsProvider);
    final filtered = filterLocalAlbums(all, query);
    final albums = sortLocalAlbums(filtered, descending: descending);
    if (albums.isEmpty && query.trim().isNotEmpty) {
      return LocalCollectionSearchEmpty(
        landscape: landscape,
        onClearSearch: onClearSearch,
        title: '没有找到这张本地专辑',
      );
    }
    final summary = query.trim().isNotEmpty
        ? '找到 ${albums.length} 张专辑 · 按专辑名${descending ? '倒序' : '正序'}'
        : '共 ${albums.length} 张专辑 · 按专辑名${descending ? '倒序' : '正序'}';
    return ListView(
      key: const ValueKey<String>('local-albums-list'),
      padding: EdgeInsets.fromLTRB(
        landscape ? 0 : KesongGutter.page,
        KesongSpace.xs,
        landscape ? 0 : KesongGutter.page,
        bottomPadding ?? (landscape ? 20 : 24),
      ),
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                summary,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.muted,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 8),
            LocalSortCapsule(
              key: const ValueKey<String>('local-albums-sort-pill'),
              label: '排序',
              onTap: onToggleSort,
            ),
          ],
        ),
        const SizedBox(height: KesongSpace.xs),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = landscape ? 4 : 2;
            const gap = KesongSpace.sm;
            final cardWidth =
                (constraints.maxWidth - gap * (columns - 1)) / columns;
            return GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              padding: EdgeInsets.zero,
              itemCount: albums.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisSpacing: 14,
                crossAxisSpacing: gap,
                mainAxisExtent: cardWidth + 44,
              ),
              itemBuilder: (context, index) {
                final album = albums[index];
                return _AlbumCard(
                  key: ValueKey<String>('local-album-${album.key}'),
                  album: album,
                  onTap: () => onOpen(album),
                );
              },
            );
          },
        ),
      ],
    );
  }
}

class _AlbumCard extends StatelessWidget {
  const _AlbumCard({super.key, required this.album, required this.onTap});

  final LocalAlbumGroup album;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return Semantics(
      button: true,
      label: '${album.displayTitle}，${album.artistLabel}，${album.count} 首',
      child: KesongPressable(
        onTap: onTap,
        scale: 0.97,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            AspectRatio(
              aspectRatio: 1,
              child: LocalCollectionCover(
                name: album.unknown ? '未命名专辑' : album.name,
                coverPath: album.coverPath,
                radius: KesongRadius.lg,
                caption: album.artistLabel,
                centralText: '',
              ),
            ),
            const SizedBox(height: 5),
            Text(
              album.displayTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 1),
            Text(
              '${album.artistLabel} · ${album.count} 首',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.muted,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 本地音乐 · 歌手视图：头像行列表。
class LocalArtistsView extends ConsumerWidget {
  const LocalArtistsView({
    super.key,
    required this.landscape,
    required this.descending,
    required this.onToggleSort,
    required this.onOpen,
    required this.onClearSearch,
    this.bottomPadding,
  });

  final bool landscape;
  final bool descending;
  final VoidCallback onToggleSort;
  final ValueChanged<LocalArtistGroup> onOpen;
  final VoidCallback onClearSearch;
  final double? bottomPadding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final query = ref.watch(
      localMusicControllerProvider.select((state) => state.query),
    );
    final all = ref.watch(localArtistGroupsProvider);
    final filtered = filterLocalArtists(all, query);
    final artists = sortLocalArtists(filtered, descending: descending);
    if (artists.isEmpty && query.trim().isNotEmpty) {
      return LocalCollectionSearchEmpty(
        landscape: landscape,
        onClearSearch: onClearSearch,
        title: '没有找到这位本地歌手',
      );
    }
    final summary = query.trim().isNotEmpty
        ? '找到 ${artists.length} 位歌手 · 按歌手名${descending ? '倒序' : '正序'}'
        : '共 ${artists.length} 位歌手 · 按歌手名${descending ? '倒序' : '正序'}';
    return ListView(
      key: const ValueKey<String>('local-artists-list'),
      padding: EdgeInsets.fromLTRB(
        landscape ? 0 : KesongGutter.page,
        KesongSpace.xs,
        landscape ? 0 : KesongGutter.page,
        bottomPadding ?? (landscape ? 20 : 24),
      ),
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                summary,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.muted,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 8),
            LocalSortCapsule(
              key: const ValueKey<String>('local-artists-sort-pill'),
              label: '按歌手',
              onTap: onToggleSort,
            ),
          ],
        ),
        const SizedBox(height: KesongSpace.xs),
        for (final artist in artists)
          Padding(
            padding: const EdgeInsets.only(bottom: KesongSpace.xs),
            child: KesongCard(
              key: ValueKey<String>('local-artist-${artist.key}'),
              padding: EdgeInsets.zero,
              radius: KesongRadius.lg,
              child: KesongPressable(
                onTap: () => onOpen(artist),
                scale: 0.985,
                semanticLabel:
                    '${artist.name}，${artist.count} 首，${artist.albumCount} 张专辑',
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: KesongSpace.sm,
                    vertical: 8,
                  ),
                  child: Row(
                    children: <Widget>[
                      SizedBox(
                        width: 42,
                        height: 42,
                        child: LocalCollectionCover(
                          name: artist.name,
                          coverPath: artist.coverPath,
                          radius: KesongRadius.pill,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              artist.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${artist.count} 首歌 · ${artist.albumCount} 张专辑'
                              '${artist.unknown ? ' · 未填歌手标签' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.muted,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                        color: colors.muted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 本地音乐 · 文件夹视图：按 LocalMusic 相对目录 / 外部目录浏览。
class LocalFoldersView extends ConsumerWidget {
  const LocalFoldersView({
    super.key,
    required this.landscape,
    required this.onOpen,
    required this.onClearSearch,
    this.bottomPadding,
  });

  final bool landscape;
  final ValueChanged<LocalFolderGroup> onOpen;
  final VoidCallback onClearSearch;
  final double? bottomPadding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final query = ref.watch(
      localMusicControllerProvider.select((state) => state.query),
    );
    final all = ref.watch(localFolderGroupsProvider);
    final folders = filterLocalFolders(all, query);
    if (folders.isEmpty && query.trim().isNotEmpty) {
      return LocalCollectionSearchEmpty(
        landscape: landscape,
        onClearSearch: onClearSearch,
        title: '没有找到这个本地文件夹',
      );
    }
    final hasLocalMusic = all.any(
      (folder) =>
          folder.relativePath == 'LocalMusic' ||
          folder.relativePath.startsWith('LocalMusic/'),
    );
    final tip = hasLocalMusic
        ? '按 LocalMusic 里的文件夹原样浏览；点进去看该文件夹内的歌曲。'
        : '按音频所在文件夹浏览；点进去看该文件夹里的歌曲。';
    return ListView(
      key: const ValueKey<String>('local-folders-list'),
      padding: EdgeInsets.fromLTRB(
        landscape ? 0 : KesongGutter.page,
        KesongSpace.xs,
        landscape ? 0 : KesongGutter.page,
        bottomPadding ?? (landscape ? 20 : 24),
      ),
      children: <Widget>[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: colors.surfaceSoft,
            borderRadius: BorderRadius.circular(KesongRadius.md),
            border: Border.all(color: colors.lineSoft),
          ),
          child: Row(
            children: <Widget>[
              Icon(
                Icons.folder_open_rounded,
                size: 16,
                color: colors.accentInk,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  tip,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.muted,
                    fontWeight: FontWeight.w600,
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: KesongSpace.xs),
        for (final folder in folders)
          Padding(
            padding: const EdgeInsets.only(bottom: KesongSpace.xs),
            child: KesongCard(
              key: ValueKey<String>('local-folder-${folder.key}'),
              padding: EdgeInsets.zero,
              radius: KesongRadius.lg,
              child: KesongPressable(
                onTap: () => onOpen(folder),
                scale: 0.985,
                semanticLabel: '${folder.name}，${folder.subtitle}',
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: KesongSpace.sm,
                    vertical: 8,
                  ),
                  child: Row(
                    children: <Widget>[
                      SizedBox(
                        width: 42,
                        height: 42,
                        child: LocalCollectionCover(
                          name: folder.name,
                          radius: KesongRadius.md,
                          folder: true,
                          readonly: folder.readonly,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              folder.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              folder.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.muted,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 20,
                        color: colors.muted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 本地歌曲排序底部弹层（横屏自动变右侧抽屉）。
Future<void> showLocalTrackSortSheet(BuildContext context) {
  return showKesongSheet<void>(
    context: context,
    builder: (sheetContext) {
      return Consumer(
        builder: (context, ref, child) {
          final state = ref.watch(localMusicControllerProvider);
          final sort = state.sort;
          final controller = ref.read(localMusicControllerProvider.notifier);
          final theme = Theme.of(context);
          final colors = KesongColors.of(context);
          void apply(LocalTrackSort next) {
            unawaited(controller.setSort(next));
          }

          Widget fieldOption(LocalTrackSortField field) {
            final selected = sort.field == field;
            return Expanded(
              child: KesongPressable(
                key: ValueKey<String>('local-sort-field-${field.name}'),
                onTap: () => apply(sort.copyWith(field: field)),
                scale: 0.97,
                semanticLabel: field.label,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 3.5),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: selected ? colors.accentSoft : colors.surfaceSoft,
                      borderRadius: BorderRadius.circular(KesongRadius.md),
                      border: Border.all(
                        color: selected ? colors.accent : Colors.transparent,
                      ),
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          selected
                              ? Icons.check_circle_rounded
                              : Icons.radio_button_unchecked_rounded,
                          size: 16,
                          color: selected
                              ? colors.accentInk
                              : colors.muted.withValues(alpha: 0.4),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            field.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: selected
                                  ? colors.accentInk
                                  : colors.inkSoft,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }

          Widget orderChip(
            String label,
            bool selected,
            String keyName,
            VoidCallback onTap,
          ) {
            return KesongPressable(
              key: ValueKey<String>(keyName),
              onTap: onTap,
              scale: 0.96,
              semanticLabel: label,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44, minWidth: 64),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: AnimatedContainer(
                    duration: KesongMotion.normal,
                    curve: KesongMotion.emphasized,
                    height: 34,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: selected ? colors.accent : Colors.transparent,
                      borderRadius: BorderRadius.circular(KesongRadius.pill),
                    ),
                    child: Text(
                      label,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: selected ? colors.onAccent : colors.muted,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ),
            );
          }

          return SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: colors.line,
                        borderRadius: BorderRadius.circular(KesongRadius.pill),
                      ),
                    ),
                  ),
                  const SizedBox(height: KesongSpace.xs),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          '排序方式',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      Text(
                        '本地音乐 · ${state.tracks.length} 首',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.muted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: KesongSpace.sm),
                  Row(
                    children: <Widget>[
                      fieldOption(LocalTrackSortField.title),
                      fieldOption(LocalTrackSortField.artist),
                    ],
                  ),
                  const SizedBox(height: 7),
                  Row(
                    children: <Widget>[
                      fieldOption(LocalTrackSortField.album),
                      fieldOption(LocalTrackSortField.duration),
                    ],
                  ),
                  const SizedBox(height: 7),
                  Row(
                    children: <Widget>[
                      fieldOption(LocalTrackSortField.recentlyAdded),
                      fieldOption(LocalTrackSortField.format),
                    ],
                  ),
                  const SizedBox(height: KesongSpace.xs),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          '排序方向',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colors.inkSoft,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: colors.surfaceSoft,
                          borderRadius: BorderRadius.circular(
                            KesongRadius.pill,
                          ),
                          border: Border.all(color: colors.lineSoft),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            orderChip(
                              '正序',
                              !sort.descending,
                              'local-sort-order-asc',
                              () => apply(sort.copyWith(descending: false)),
                            ),
                            orderChip(
                              '倒序',
                              sort.descending,
                              'local-sort-order-desc',
                              () => apply(sort.copyWith(descending: true)),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: KesongSpace.xs),
                  Text(
                    '排序只改变本地列表展示，不修改文件标签；记住上次选择，下次进入本地音乐继续沿用。点遮罩或下滑收起。',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.muted,
                      fontWeight: FontWeight.w600,
                      height: 1.55,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}
