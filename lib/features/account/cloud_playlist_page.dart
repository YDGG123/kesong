import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/widgets/kesong_background.dart';
import '../../core/widgets/kesong_buttons.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_landscape_secondary.dart';
import '../../core/widgets/kesong_page_header.dart';
import '../../core/widgets/kesong_playlist_cover.dart';
import '../../core/widgets/kesong_responsive.dart';
import '../../core/widgets/kesong_mascot.dart';
import '../../core/widgets/kesong_pill_chip.dart';
import '../../core/widgets/kesong_pressable.dart';
import '../../core/widgets/kesong_state_view.dart';
import '../player/models/track.dart';
import '../player/player_controller.dart';
import '../player/widgets/mini_player.dart';
import '../player/widgets/player_sheets.dart';
import 'cloud_library_controller.dart';
import 'models/account_models.dart';
import 'widgets/account_track_tile.dart';

/// 云端歌单详情：加载/错误/空/就绪四态，点歌从该位置起播整张歌单。
class CloudPlaylistPage extends ConsumerStatefulWidget {
  const CloudPlaylistPage({super.key, required this.playlist});

  final CloudPlaylist playlist;

  @override
  ConsumerState<CloudPlaylistPage> createState() => _CloudPlaylistPageState();
}

class _CloudPlaylistPageState extends ConsumerState<CloudPlaylistPage> {
  List<Track> _tracks = const <Track>[];
  CloudPlaylistSort _sort = CloudPlaylistSort.recent;
  bool _loading = true;
  String? _error;

  List<Track> get _visibleTracks => sortCloudPlaylistTracks(_tracks, _sort);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final tracks = await ref
          .read(cloudLibraryControllerProvider.notifier)
          .fetchPlaylistTracks(widget.playlist);
      if (!mounted) return;
      setState(() {
        _tracks = tracks;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      if (_tracks.isEmpty) {
        setState(() {
          _loading = false;
          _error = '$error';
        });
      } else {
        // 刷新失败时保留已经读到的歌，只用轻提示告知，不把整页切成错误态。
        setState(() => _loading = false);
        ScaffoldMessenger.maybeOf(context)
          ?..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('刷新失败：$error')));
      }
    }
  }

  Future<void> _play(int index) async {
    final tracks = _visibleTracks;
    if (index < 0 || index >= tracks.length) return;
    await ref
        .read(playerControllerProvider.notifier)
        .playTrack(
          tracks[index],
          queue: tracks,
          index: index,
          origin: widget.playlist.isLike ? 'liked' : 'playlist',
        );
  }

  Future<void> _openSortSheet() async {
    final picked = await showKesongSheet<CloudPlaylistSort>(
      context: context,
      builder: (sheetContext) => _SortSheet(selected: _sort),
    );
    if (picked == null || !mounted || picked == _sort) return;
    setState(() => _sort = picked);
  }

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final hasPlayer = ref.watch(
      playerControllerProvider.select((state) => state.hasTrack),
    );
    final playlist = widget.playlist;
    final tracks = _visibleTracks;
    if (kesongIsCompactLandscape(context)) {
      return _buildLandscape(
        context,
        colors: colors,
        playlist: playlist,
        tracks: tracks,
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
                  title: playlist.name,
                  subtitle: playlist.isLike
                      ? '我喜欢的歌 · ${_tracks.isEmpty ? playlist.count : _tracks.length} 首'
                      : '${playlist.isOwn ? '我的歌单' : '收藏歌单'} · ${_tracks.isEmpty ? playlist.count : _tracks.length} 首',
                  trailing: KesongIconButtonLike(
                    loading: _loading,
                    onTap: _loading ? null : _load,
                  ),
                ),
              ),
              Expanded(
                child: _loading && _tracks.isEmpty
                    ? const _PlaylistSkeleton()
                    : _error != null && _tracks.isEmpty
                    ? KesongStateView(
                        icon: Icons.cloud_off_rounded,
                        mascot: KesongMascotPose.sad,
                        title: '歌单没读到',
                        message: _error,
                        actionLabel: '重试',
                        actionIcon: Icons.refresh_rounded,
                        onAction: _load,
                      )
                    : _tracks.isEmpty
                    ? const KesongStateView(
                        icon: Icons.queue_music_rounded,
                        mascot: KesongMascotPose.sleep,
                        title: '这张歌单还是空的',
                        message: '在酷狗 App 里收藏几首歌，再回来刷新就能看到。',
                      )
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: ListView(
                          // 短歌单不足一屏时也保留下拉刷新。
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(
                            12,
                            KesongSpace.sm,
                            12,
                            hasPlayer ? 214 : 120,
                          ),
                          children: <Widget>[
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: KesongSpace.xs,
                              ),
                              // 用 Wrap：窄屏或系统大字体时「播放全部」自动换行，不挤压排序标签。
                              child: Wrap(
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: KesongSpace.sm,
                                runSpacing: 6,
                                children: <Widget>[
                                  KesongPillChip(
                                    label: '排序：${_sort.label}',
                                    icon: Icons.swap_vert_rounded,
                                    selected: false,
                                    dense: true,
                                    onTap: _openSortSheet,
                                  ),
                                  KesongGhostButton(
                                    label: '播放全部',
                                    icon: Icons.play_arrow_rounded,
                                    onTap: () => _play(0),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: KesongSpace.sm),
                            KesongCard(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Column(
                                children: <Widget>[
                                  for (var i = 0; i < tracks.length; i++)
                                    AccountTrackTile(
                                      track: tracks[i],
                                      index: i,
                                      onTap: () => _play(i),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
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

  Widget _buildLandscape(
    BuildContext context, {
    required KesongColors colors,
    required CloudPlaylist playlist,
    required List<Track> tracks,
  }) {
    final theme = Theme.of(context);
    final currentTrackId = ref.watch(
      playerControllerProvider.select((s) => s.track?.id),
    );
    final countText = _tracks.isEmpty ? playlist.count : _tracks.length;
    final subtitle = playlist.isLike
        ? '我喜欢的歌 · $countText 首'
        : '${playlist.isOwn ? '我的歌单' : '收藏歌单'} · $countText 首';

    Widget right;
    if (_loading && _tracks.isEmpty) {
      right = const _PlaylistSkeleton();
    } else if (_error != null && _tracks.isEmpty) {
      right = KesongLandscapeStatePane(
        child: KesongStateView(
          compact: true,
          icon: Icons.cloud_off_rounded,
          mascot: KesongMascotPose.sad,
          title: '歌单没读到',
          message: _error,
          actionLabel: '重试',
          actionIcon: Icons.refresh_rounded,
          onAction: _load,
        ),
      );
    } else if (tracks.isEmpty) {
      right = const KesongLandscapeStatePane(
        child: KesongStateView(
          compact: true,
          icon: Icons.queue_music_rounded,
          mascot: KesongMascotPose.sleep,
          title: '这张歌单还是空的',
          message: '在酷狗 App 里收藏几首歌，再回来刷新就能看到。',
        ),
      );
    } else {
      right = RefreshIndicator(
        onRefresh: _load,
        child: ListView.builder(
          key: const ValueKey<String>('playlist-landscape-list'),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 4),
          itemCount: tracks.length,
          itemBuilder: (context, index) {
            final track = tracks[index];
            return AccountLandscapeTrackTile(
              key: ValueKey<String>('playlist-landscape-track-$index'),
              track: track,
              highlight: currentTrackId == track.id,
              onTap: () => _play(index),
            );
          },
        ),
      );
    }

    return Scaffold(
      backgroundColor: colors.bg,
      body: KesongBackground(
        child: SafeArea(
          bottom: false,
          left: false,
          right: false,
          child: KesongLandscapeSecondaryScaffold(
            title: playlist.name,
            subtitle: subtitle,
            actions: <Widget>[
              KesongLandscapeActionPill(
                key: const ValueKey<String>('playlist-landscape-sort'),
                label: '排序：${_sort.label}',
                icon: Icons.swap_vert_rounded,
                onTap: _openSortSheet,
              ),
              KesongLandscapeIconAction(
                icon: Icons.refresh_rounded,
                tooltip: '刷新歌单',
                onTap: _loading ? null : _load,
              ),
            ],
            leftWidth: 210,
            left: SingleChildScrollView(
              child: KesongCard(
                padding: const EdgeInsets.all(KesongSpace.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    AspectRatio(
                      aspectRatio: 1,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(KesongRadius.md),
                        child: KesongPlaylistCover(
                          name: playlist.name,
                          cover: playlist.cover,
                          isLike: playlist.isLike,
                        ),
                      ),
                    ),
                    const SizedBox(height: KesongSpace.xs),
                    Text(
                      playlist.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                      ),
                    ),
                    const SizedBox(height: KesongSpace.xs),
                    KesongPrimaryButton(
                      key: const ValueKey<String>(
                        'playlist-landscape-play-all',
                      ),
                      label: '播放全部',
                      icon: Icons.play_arrow_rounded,
                      onTap: tracks.isEmpty ? null : () => _play(0),
                    ),
                  ],
                ),
              ),
            ),
            child: right,
          ),
        ),
      ),
    );
  }
}

class _SortSheet extends StatelessWidget {
  const _SortSheet({required this.selected});

  final CloudPlaylistSort selected;

  static const Map<CloudPlaylistSort, String> _hints =
      <CloudPlaylistSort, String>{
        CloudPlaylistSort.recent: '最新收藏在最上面',
        CloudPlaylistSort.title: '按歌名 A → Z',
        CloudPlaylistSort.artist: '按歌手 A → Z',
        CloudPlaylistSort.duration: '时长从短到长',
      };

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Center(
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: colors.line,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              '歌单排序',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 10),
            for (final option in CloudPlaylistSort.values)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: KesongPressable(
                  onTap: () => Navigator.of(context).pop(option),
                  scale: 0.98,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: option == selected
                          ? colors.accentSoft
                          : colors.surfaceSoft,
                      borderRadius: BorderRadius.circular(KesongRadius.lg),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                option.label,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: option == selected
                                      ? colors.accentInk
                                      : colors.ink,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _hints[option] ?? '',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (option == selected)
                          Icon(
                            Icons.check_circle_rounded,
                            size: 20,
                            color: colors.accentInk,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class KesongIconButtonLike extends StatelessWidget {
  const KesongIconButtonLike({super.key, required this.loading, this.onTap});

  final bool loading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return Semantics(
      button: true,
      label: '刷新歌单',
      child: IconButton(
        tooltip: '刷新歌单',
        onPressed: onTap,
        icon: loading
            ? SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: colors.accentInk,
                ),
              )
            : Icon(Icons.refresh_rounded, color: colors.inkSoft),
      ),
    );
  }
}

class _PlaylistSkeleton extends StatelessWidget {
  const _PlaylistSkeleton();

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, KesongSpace.md, 20, 40),
      children: <Widget>[
        for (var i = 0; i < 8; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: KesongSpace.sm),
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
    );
  }
}
