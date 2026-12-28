import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/widgets/kesong_card.dart';
import '../../../core/widgets/kesong_mascot.dart';
import '../../../core/widgets/kesong_pill_chip.dart';
import '../../../core/widgets/kesong_playlist_cover.dart';
import '../../../core/widgets/kesong_pressable.dart';
import '../../../core/widgets/kesong_skeleton.dart';
import '../../../core/widgets/kesong_state_view.dart';
import '../../player/data/aggregate_search.dart';
import '../../player/data/source_registry.dart';
import '../../player/models/search_playlist.dart';
import '../../player/models/track.dart';
import '../search_controller.dart';

/// 播放数/曲目数展示：缺失或 0 时返回空串，由调用方隐藏。
String formatSearchPlaylistMetric(int value) {
  if (value <= 0) return '';
  if (value < 10000) return '$value';
  if (value < 100000000) {
    final wan = value / 10000;
    final text = wan >= 100 ? wan.toStringAsFixed(0) : wan.toStringAsFixed(1);
    return '${text.endsWith('.0') ? text.substring(0, text.length - 2) : text}万';
  }
  final yi = value / 100000000;
  final text = yi.toStringAsFixed(1);
  return '${text.endsWith('.0') ? text.substring(0, text.length - 2) : text}亿';
}

/// 搜索结果「歌曲 / 歌单」分段切换。
///
/// 竖屏按设计稿整行铺满、两个 tab 各占一半；横屏固定 182pt 与来源胶囊同一行。
/// 选中态用主色实心胶囊 + onAccent 前景，未选中文字/图标用 muted。
class SearchKindSegment extends StatelessWidget {
  const SearchKindSegment({
    super.key,
    required this.kind,
    required this.songCount,
    required this.playlistCount,
    required this.onChanged,
    this.compact = false,
  });

  final SearchKind kind;
  final int songCount;
  final int playlistCount;
  final ValueChanged<SearchKind> onChanged;

  /// 横屏与来源胶囊同一行时使用紧凑高度与固定宽度。
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final height = compact ? 36.0 : 40.0;
    return SizedBox(
      width: compact ? 182 : double.infinity,
      height: height,
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: colors.glass,
          borderRadius: BorderRadius.circular(KesongRadius.pill),
          border: Border.all(color: colors.glassLine),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: colors.shadowSoft,
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: _SegmentItem(
                key: const ValueKey<String>('search-kind-songs'),
                label: '歌曲',
                count: songCount,
                icon: Icons.music_note_rounded,
                selected: kind == SearchKind.songs,
                height: height - 6,
                compact: compact,
                onTap: () => onChanged(SearchKind.songs),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: _SegmentItem(
                key: const ValueKey<String>('search-kind-playlists'),
                label: '歌单',
                count: playlistCount,
                icon: Icons.queue_music_rounded,
                selected: kind == SearchKind.playlists,
                height: height - 6,
                compact: compact,
                onTap: () => onChanged(SearchKind.playlists),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SegmentItem extends StatelessWidget {
  const _SegmentItem({
    super.key,
    required this.label,
    required this.count,
    required this.icon,
    required this.selected,
    required this.height,
    required this.compact,
    required this.onTap,
  });

  final String label;
  final int count;
  final IconData icon;
  final bool selected;
  final double height;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final foreground = selected ? colors.onAccent : colors.muted;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: KesongPressable(
        onTap: onTap,
        scale: 0.96,
        haptic: false,
        child: AnimatedContainer(
          duration: KesongMotion.fast,
          curve: KesongMotion.emphasized,
          height: height,
          alignment: Alignment.center,
          padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 12),
          decoration: BoxDecoration(
            color: selected ? colors.accent : Colors.transparent,
            borderRadius: BorderRadius.circular(KesongRadius.pill),
            boxShadow: selected
                ? <BoxShadow>[
                    BoxShadow(
                      color: colors.shadowSoft.withValues(alpha: 0.75),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: compact ? 14 : 15, color: foreground),
              SizedBox(width: compact ? 4 : 5),
              Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontSize: compact ? 10.5 : 13,
                  fontWeight: FontWeight.w800,
                  color: foreground,
                ),
              ),
              if (count > 0) ...<Widget>[
                const SizedBox(width: 4),
                Text(
                  '$count',
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: compact ? 9.5 : 11,
                    fontWeight: FontWeight.w800,
                    color: foreground.withValues(alpha: 0.78),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 歌单卡片上的平台来源浅色徽标。
class PlaylistSourceBadge extends ConsumerWidget {
  const PlaylistSourceBadge({
    super.key,
    required this.source,
    this.compact = false,
  });

  final MusicSource source;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final registry = ref.watch(sourceRegistryProvider);
    final base = sourceColor(registry, source.id);
    final dark = theme.brightness == Brightness.dark;
    final ink = dark
        ? Color.lerp(base, Colors.white, 0.55)!
        : Color.lerp(base, Colors.black, 0.24)!;
    final label = sourceDisplayName(registry, source.id);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 5 : 6,
        vertical: compact ? 1.5 : 2.5,
      ),
      decoration: BoxDecoration(
        color: colors.surfaceAt(0.9),
        borderRadius: BorderRadius.circular(compact ? 5 : 7),
        border: Border.all(color: base.withValues(alpha: 0.28)),
      ),
      child: Text(
        compact ? label : label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: compact ? 8.5 : 9.5,
          height: 1.2,
          color: ink,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _CoverMetricPill extends StatelessWidget {
  const _CoverMetricPill({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.52),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(Icons.headphones_rounded, size: 9, color: Colors.white),
          const SizedBox(width: 2),
          Text(
            text,
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 8.5,
              height: 1.15,
              color: Colors.white,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

/// 歌单搜索卡片：竖屏双列瀑布（封面在上），横屏 2 列 × 3 行横向卡片（封面在左）。
class SearchPlaylistCard extends ConsumerWidget {
  const SearchPlaylistCard({
    super.key,
    required this.playlist,
    required this.onTap,
    this.landscape = false,
  });

  final SearchPlaylist playlist;
  final VoidCallback onTap;
  final bool landscape;

  String get _subtitle {
    final parts = <String>[
      if (playlist.creator.isNotEmpty) playlist.creator,
      if (playlist.trackCount > 0) '${playlist.trackCount} 首',
    ];
    return parts.join(' · ');
  }

  Widget _cover(BuildContext context, double size) {
    final metric = formatSearchPlaylistMetric(playlist.playCount);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          ClipRRect(
            borderRadius: BorderRadius.circular(KesongRadius.md),
            child: KesongPlaylistCover(
              name: playlist.name,
              cover: playlist.cover,
              radius: KesongRadius.md,
            ),
          ),
          Positioned(
            left: 4,
            top: 4,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: size * 0.72),
              child: PlaylistSourceBadge(
                source: playlist.source,
                compact: true,
              ),
            ),
          ),
          if (metric.isNotEmpty)
            Positioned(
              right: 4,
              bottom: 4,
              child: _CoverMetricPill(text: metric),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final registry = ref.watch(sourceRegistryProvider);
    final sourceName = sourceDisplayName(registry, playlist.source.id);
    final subtitle = _subtitle;
    if (landscape) {
      return SizedBox(
        height: 80,
        child: KesongCard(
          padding: const EdgeInsets.all(8),
          radius: KesongRadius.md,
          child: KesongPressable(
            onTap: onTap,
            haptic: false,
            semanticLabel: '打开歌单 ${playlist.name}，$sourceName',
            child: Row(
              children: <Widget>[
                _cover(context, 64),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Text(
                        playlist.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontSize: 12.5,
                          height: 1.22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (subtitle.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 10,
                            height: 1.2,
                            color: colors.muted,
                          ),
                        ),
                      ],
                      const SizedBox(height: 1),
                      Text(
                        '$sourceName · 公开歌单',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 9,
                          height: 1.2,
                          color: colors.accentInk.withValues(alpha: 0.75),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return KesongCard(
      padding: const EdgeInsets.all(8),
      radius: KesongRadius.lg,
      child: KesongPressable(
        onTap: onTap,
        haptic: false,
        semanticLabel: '打开歌单 ${playlist.name}，$sourceName',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            LayoutBuilder(
              builder: (context, constraints) =>
                  _cover(context, constraints.maxWidth),
            ),
            const SizedBox(height: 7),
            Text(
              playlist.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(
                fontSize: 13.5,
                height: 1.24,
                fontWeight: FontWeight.w800,
              ),
            ),
            if (subtitle.isNotEmpty) ...<Widget>[
              const SizedBox(height: 3),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 10.5,
                  height: 1.2,
                  color: colors.muted,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 单源歌单需要登录 / 暂不支持时的提示卡。
class SearchPlaylistPromptCard extends ConsumerWidget {
  const SearchPlaylistPromptCard({
    super.key,
    required this.source,
    required this.onShowSongs,
    this.onLogin,
    this.unsupported = false,
  });

  final MusicSource source;
  final VoidCallback onShowSongs;
  final VoidCallback? onLogin;
  final bool unsupported;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final registry = ref.watch(sourceRegistryProvider);
    final name = sourceDisplayName(registry, source.id);
    final title = unsupported ? '$name暂不支持搜索歌单' : '登录 $name后搜索歌单';
    final message = unsupported
        ? '这个平台的插件还没实现歌单搜索，先看歌曲结果，或者切换到其他来源。'
        : '$name的歌单搜索需要用你的 $name 账号会话；歌曲不用登录也能继续搜。';
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: KesongCard(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
          child: Column(
            children: <Widget>[
              KesongMascot(
                pose: unsupported
                    ? KesongMascotPose.sleep
                    : KesongMascotPose.search,
                size: 64,
              ),
              const SizedBox(height: 8),
              Text(
                title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                message,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.inkSoft,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  if (!unsupported && onLogin != null)
                    KesongPillChip(
                      key: const ValueKey<String>('search-playlist-login'),
                      label: '去登录 $name',
                      selected: true,
                      icon: Icons.login_rounded,
                      onTap: onLogin!,
                    ),
                  KesongPillChip(
                    key: const ValueKey<String>('search-playlist-show-songs'),
                    label: '先看歌曲结果',
                    selected: false,
                    icon: Icons.music_note_rounded,
                    onTap: onShowSongs,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 歌单搜索结果主体（加载/错误/为空/列表四态，竖屏与横屏通用）。
class SearchPlaylistBody extends ConsumerWidget {
  const SearchPlaylistBody({
    super.key,
    required this.state,
    required this.onRetry,
    required this.onLoadMore,
    required this.onReset,
    required this.onShowSongs,
    required this.onOpen,
    required this.onLogin,
    this.onShowAll,
    this.landscape = false,
    this.bottomInset = 0,
    this.scrollController,
  });

  final SearchState state;
  final VoidCallback onRetry;
  final VoidCallback onLoadMore;
  final VoidCallback onReset;
  final VoidCallback onShowSongs;
  final ValueChanged<SearchPlaylist> onOpen;
  final ValueChanged<MusicSource> onLogin;
  final VoidCallback? onShowAll;
  final bool landscape;
  final double bottomInset;
  final ScrollController? scrollController;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final phase = state.playlistPhase;
    if (phase == SearchPhase.loading) {
      return _PlaylistLoading(landscape: landscape, bottomInset: bottomInset);
    }
    if (phase == SearchPhase.error) {
      final failed = state.playlistStates
          .where((item) => !item.ok)
          .toList(growable: false);
      final single = state.source != null && failed.length == 1
          ? failed.first
          : null;
      Widget child;
      if (single != null && (single.isAuthRequired || single.isUnsupported)) {
        child = Padding(
          padding: EdgeInsets.fromLTRB(12, 8, 12, bottomInset + 24),
          child: SearchPlaylistPromptCard(
            source: single.source,
            unsupported: single.isUnsupported,
            onLogin: single.isAuthRequired
                ? () => onLogin(single.source)
                : null,
            onShowSongs: onShowSongs,
          ),
        );
      } else {
        child = Padding(
          padding: EdgeInsets.fromLTRB(12, 8, 12, bottomInset + 24),
          child: KesongCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: KesongStateView(
              compact: true,
              icon: Icons.wifi_off_rounded,
              mascot: KesongMascotPose.sad,
              title: '歌单搜索没成功',
              message:
                  '“${state.query}”\n${state.playlistError ?? '歌单搜索失败，请稍后重试'}',
              actionLabel: '再试一次',
              actionIcon: Icons.refresh_rounded,
              onAction: onRetry,
              secondaryActionLabel: state.source == null || onShowAll == null
                  ? null
                  : '搜全部音源',
              secondaryActionIcon: Icons.layers_rounded,
              onSecondaryAction: state.source == null ? null : onShowAll,
            ),
          ),
        );
      }
      if (landscape) {
        return ListView(
          key: const ValueKey<String>('search-playlist-land-error'),
          padding: EdgeInsets.zero,
          children: <Widget>[child],
        );
      }
      return child;
    }
    if (state.playlists.isEmpty) {
      final child = Padding(
        padding: EdgeInsets.fromLTRB(12, 8, 12, bottomInset + 24),
        child: KesongCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: KesongStateView(
            compact: true,
            icon: Icons.search_off_rounded,
            mascot: KesongMascotPose.search,
            title: '没找到“${state.query}”的歌单',
            message: state.source == null
                ? '换个关键词，或者只搜歌单名、主题名试试。'
                : '换个关键词，或者切到「全部」看看其他来源。',
            actionLabel: '换个关键词',
            actionIcon: Icons.refresh_rounded,
            onAction: onReset,
            secondaryActionLabel: state.source == null || onShowAll == null
                ? null
                : '搜全部音源',
            secondaryActionIcon: Icons.layers_rounded,
            onSecondaryAction: state.source == null ? null : onShowAll,
          ),
        ),
      );
      if (landscape) {
        return ListView(
          key: const ValueKey<String>('search-playlist-land-empty'),
          padding: EdgeInsets.zero,
          children: <Widget>[child],
        );
      }
      return child;
    }
    return _PlaylistReady(
      state: state,
      landscape: landscape,
      bottomInset: bottomInset,
      scrollController: scrollController,
      onRetry: onRetry,
      onLoadMore: onLoadMore,
      onOpen: onOpen,
      onLogin: onLogin,
    );
  }
}

class _PlaylistLoading extends StatelessWidget {
  const _PlaylistLoading({required this.landscape, required this.bottomInset});

  final bool landscape;
  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final cards = List<Widget>.generate(
      landscape ? 6 : 4,
      (i) => landscape
          ? KesongCard(
              padding: const EdgeInsets.all(8),
              radius: KesongRadius.md,
              child: Row(
                children: <Widget>[
                  const KesongSkeleton(
                    width: 64,
                    height: 64,
                    radius: KesongRadius.md,
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        KesongSkeleton(width: i.isEven ? 122 : 92, height: 13),
                        const SizedBox(height: 8),
                        KesongSkeleton(width: i.isEven ? 78 : 104, height: 10),
                      ],
                    ),
                  ),
                ],
              ),
            )
          : KesongCard(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: const <Widget>[
                  AspectRatio(
                    aspectRatio: 1,
                    child: KesongSkeleton(radius: KesongRadius.md),
                  ),
                  SizedBox(height: 8),
                  KesongSkeleton(width: 110, height: 13),
                  SizedBox(height: 6),
                  KesongSkeleton(width: 72, height: 10),
                ],
              ),
            ),
    );
    final body = landscape
        ? ListView(
            key: const ValueKey<String>('search-playlist-land-loading'),
            padding: EdgeInsets.only(bottom: bottomInset),
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 8),
                child: Row(
                  children: <Widget>[
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          colors.accentInk,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '正在搜索歌单…',
                      style: Theme.of(context).textTheme.labelMedium
                          ?.copyWith(color: colors.inkSoft),
                    ),
                  ],
                ),
              ),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                padding: EdgeInsets.zero,
                itemCount: cards.length,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisExtent: 80,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 8,
                ),
                itemBuilder: (_, index) => cards[index],
              ),
            ],
          )
        : Column(
            key: const ValueKey<String>('search-playlist-loading'),
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 10),
                child: Row(
                  children: <Widget>[
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          colors.accentInk,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '正在搜索歌单…',
                      style: Theme.of(context).textTheme.labelMedium
                          ?.copyWith(color: colors.inkSoft),
                    ),
                  ],
                ),
              ),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                padding: EdgeInsets.zero,
                itemCount: cards.length,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  childAspectRatio: 0.72,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                ),
                itemBuilder: (_, index) => cards[index],
              ),
            ],
          );
    return body;
  }
}

class _PlaylistReady extends ConsumerWidget {
  const _PlaylistReady({
    required this.state,
    required this.landscape,
    required this.bottomInset,
    required this.scrollController,
    required this.onRetry,
    required this.onLoadMore,
    required this.onOpen,
    required this.onLogin,
  });

  final SearchState state;
  final bool landscape;
  final double bottomInset;
  final ScrollController? scrollController;
  final VoidCallback onRetry;
  final VoidCallback onLoadMore;
  final ValueChanged<SearchPlaylist> onOpen;
  final ValueChanged<MusicSource> onLogin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final registry = ref.watch(sourceRegistryProvider);
    final okCount = state.playlistStates.where((item) => item.ok).length;
    final sourceText = state.source == null
        ? '$okCount 个来源'
        : sourceDisplayName(registry, state.source!.id);
    final failed = state.playlistStates
        .where((item) => !item.ok)
        .toList(growable: false);

    final header = Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 6),
      child: Row(
        children: <Widget>[
          Icon(Icons.queue_music_rounded, size: 16, color: colors.accentInk),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '“${state.query}” · $sourceText · ${state.playlistTotal} 张',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                color: colors.inkSoft,
              ),
            ),
          ),
          Text(
            '${state.playlistElapsedMs} ms',
            style: theme.textTheme.labelSmall?.copyWith(
              color: colors.muted,
              fontSize: 10,
            ),
          ),
        ],
      ),
    );

    final pills = state.playlistStates.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 10),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final item in state.playlistStates)
                  _PlaylistSourcePill(state: item),
              ],
            ),
          );

    final notice = failed.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _PlaylistFailureNotice(
              failed: failed,
              onRetry: onRetry,
              onLogin: onLogin,
            ),
          );

    final cards = <Widget>[
      for (final playlist in state.playlists)
        SearchPlaylistCard(
          key: ValueKey<String>('search-playlist-card-${playlist.key}'),
          playlist: playlist,
          landscape: landscape,
          onTap: () => onOpen(playlist),
        ),
    ];

    final footer = _PlaylistFooter(state: state, onLoadMore: onLoadMore);

    if (landscape) {
      return ListView(
        key: const ValueKey<String>('search-playlist-land-list'),
        controller: scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.only(bottom: bottomInset),
        children: <Widget>[
          header,
          pills,
          notice,
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            itemCount: cards.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisExtent: 80,
              crossAxisSpacing: 10,
              mainAxisSpacing: 8,
            ),
            itemBuilder: (_, index) => cards[index],
          ),
          const SizedBox(height: 10),
          footer,
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        header,
        pills,
        notice,
        LayoutBuilder(
          builder: (context, constraints) {
            final cardWidth = (constraints.maxWidth - 10) / 2;
            // 卡片高度按封面（宽度-内边距）+ 标题两行 + 创建者·曲目数估算。
            final cardHeight = cardWidth - 16 + 16 + 7 + 35 + 3 + 16;
            return GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              padding: EdgeInsets.zero,
              itemCount: cards.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisExtent: cardHeight,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
              ),
              itemBuilder: (_, index) => cards[index],
            );
          },
        ),
        const SizedBox(height: 12),
        footer,
      ],
    );
  }
}

class _PlaylistSourcePill extends ConsumerWidget {
  const _PlaylistSourcePill({required this.state});

  final SourcePlaylistSearchState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final name = sourceDisplayName(
      ref.watch(sourceRegistryProvider),
      state.source.id,
    );
    final ok = state.ok;
    final color = ok ? colors.accentInk : colors.muted;
    final text = ok
        ? '$name ${state.count}'
        : state.isAuthRequired
        ? '$name 需登录'
        : state.isUnsupported
        ? '$name 不支持'
        : '$name 未响应';
    return Tooltip(
      message: ok
          ? '$name · ${state.count} 张 · ${state.elapsedMs}ms'
          : '$name · ${state.error ?? '没搜成'}',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: ok
              ? colors.accentSoft.withValues(alpha: 0.6)
              : colors.surfaceSoft,
          borderRadius: BorderRadius.circular(KesongRadius.pill),
          border: Border.all(
            color: ok ? colors.accent.withValues(alpha: 0.25) : colors.lineSoft,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 5,
              height: 5,
              decoration: BoxDecoration(shape: BoxShape.circle, color: color),
            ),
            const SizedBox(width: 5),
            Text(
              text,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 10,
                color: color,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlaylistFailureNotice extends ConsumerWidget {
  const _PlaylistFailureNotice({
    required this.failed,
    required this.onRetry,
    required this.onLogin,
  });

  final List<SourcePlaylistSearchState> failed;
  final VoidCallback onRetry;
  final ValueChanged<MusicSource> onLogin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final registry = ref.watch(sourceRegistryProvider);
    final names = failed
        .map((item) => sourceDisplayName(registry, item.source.id))
        .join('、');
    final single = failed.length == 1 ? failed.first : null;
    final canLogin = single != null && single.isAuthRequired;
    final message = single == null
        ? '$names 没搜成，先显示其余来源的歌单'
        : single.isAuthRequired
        ? '$names 需要登录才能搜歌单，先显示其余来源'
        : single.isUnsupported
        ? '$names 暂不支持搜歌单，先显示其余来源'
        : '$names 没搜成，先显示其余来源的歌单';
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
      decoration: BoxDecoration(
        color: colors.warmStart.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(KesongRadius.md),
        border: Border.all(color: colors.warmEnd.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.info_outline_rounded, size: 16, color: colors.accentInk),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.inkSoft),
            ),
          ),
          KesongPressable(
            key: const ValueKey<String>('search-playlist-partial-action'),
            onTap: canLogin ? () => onLogin(single.source) : onRetry,
            semanticLabel: canLogin ? '去登录' : '重试搜索',
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: KesongTouch.minTarget,
                minHeight: KesongTouch.minTarget,
              ),
              child: Center(
                child: Text(
                  canLogin ? '去登录' : '重试',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.accentInk,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlaylistFooter extends StatelessWidget {
  const _PlaylistFooter({required this.state, required this.onLoadMore});

  final SearchState state;
  final VoidCallback onLoadMore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    if (state.playlistLoadingMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(colors.accentInk),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '正在加载更多…',
              style: theme.textTheme.labelMedium?.copyWith(color: colors.muted),
            ),
          ],
        ),
      );
    }
    if (state.playlistLoadMoreError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: <Widget>[
              Text(
                '加载更多没成功：${state.playlistLoadMoreError}',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
              ),
              const SizedBox(height: 6),
              KesongPillChip(
                label: '重试加载',
                selected: false,
                icon: Icons.refresh_rounded,
                dense: true,
                onTap: onLoadMore,
              ),
            ],
          ),
        ),
      );
    }
    if (state.playlistHasMore) {
      return Center(
        child: Column(
          children: <Widget>[
            KesongPillChip(
              key: const ValueKey<String>('search-playlist-load-more'),
              label: '加载更多',
              selected: false,
              icon: Icons.expand_more_rounded,
              dense: true,
              onTap: onLoadMore,
            ),
            const SizedBox(height: 4),
            Text(
              '已显示 ${state.playlists.length} / ${state.playlistTotal}',
              style: theme.textTheme.labelSmall?.copyWith(color: colors.muted),
            ),
          ],
        ),
      );
    }
    if (state.playlistPage > 1) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: Text(
            '已经到底啦',
            style: theme.textTheme.labelSmall?.copyWith(color: colors.muted),
          ),
        ),
      );
    }
    return const SizedBox(height: 4);
  }
}
