import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/widgets/kesong_background.dart';
import '../../core/widgets/kesong_buttons.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_icon_button.dart';
import '../../core/widgets/kesong_landscape_secondary.dart';
import '../../core/widgets/kesong_mascot.dart';
import '../../core/widgets/kesong_page_header.dart';
import '../../core/widgets/kesong_pill_chip.dart';
import '../../core/widgets/kesong_playlist_cover.dart';
import '../../core/widgets/kesong_responsive.dart';
import '../../core/widgets/kesong_skeleton.dart';
import '../../core/widgets/kesong_state_view.dart';
import '../account/widgets/account_track_tile.dart';
import '../player/data/source_models.dart';
import '../player/data/source_registry.dart';
import '../player/models/search_playlist.dart';
import '../player/models/source_descriptor.dart';
import '../player/models/track.dart';
import '../player/player_controller.dart';
import '../player/widgets/mini_player.dart';
import '../plugins/ui/plugin_login_sheet.dart';
import '../search/widgets/search_playlist_views.dart';

const int _kPublicPlaylistPageSize = 200;
const int _kPublicPlaylistMaxPages = 20;

/// 通用公开歌单详情：从搜索歌单结果进入，显式绑定歌单所属来源，
/// 用该来源的插件账号读取和播放，不切换当前账号。
class PublicPlaylistPage extends ConsumerStatefulWidget {
  const PublicPlaylistPage({super.key, required this.playlist});

  final SearchPlaylist playlist;

  @override
  ConsumerState<PublicPlaylistPage> createState() => _PublicPlaylistPageState();
}

class _PublicPlaylistPageState extends ConsumerState<PublicPlaylistPage> {
  final ScrollController _scroll = ScrollController();
  final math.Random _random = math.Random();

  List<Track> _tracks = const <Track>[];
  int _total = 0;
  int _page = 1;
  bool _hasMore = false;
  bool _loading = true;
  bool _loadingMore = false;
  bool _authRequired = false;
  bool _unsupported = false;
  String? _error;
  String? _loadMoreError;

  SearchPlaylist get _playlist => widget.playlist;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    unawaited(_load(showLoading: false));
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients ||
        !_hasMore ||
        _loadingMore ||
        _loading ||
        _loadMoreError != null) {
      return;
    }
    final position = _scroll.position;
    if (position.pixels >= position.maxScrollExtent - 200) {
      unawaited(_loadMore());
    }
  }

  Future<void> _load({bool showLoading = true}) async {
    if (showLoading && mounted) {
      setState(() {
        _loading = true;
        _error = null;
        _authRequired = false;
        _unsupported = false;
        _loadMoreError = null;
      });
    }
    try {
      final result = await ref
          .read(musicCatalogProvider)
          .getPublicPlaylistTracks(
            _playlist,
            page: 1,
            pageSize: _kPublicPlaylistPageSize,
          );
      if (!mounted) return;
      final total = result.total > 0
          ? result.total
          : (result.tracks.isNotEmpty
                ? result.tracks.length
                : _playlist.trackCount);
      final hasMore =
          result.hasMore ??
          (result.tracks.isNotEmpty &&
              total > result.tracks.length &&
              result.tracks.length >= _kPublicPlaylistPageSize);
      setState(() {
        _tracks = List<Track>.unmodifiable(result.tracks);
        _total = total;
        _page = 1;
        _hasMore = hasMore;
        _loading = false;
      });
    } on SourceException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _authRequired = error.code == kSourceErrorAuthRequired;
        _unsupported = error.code == kSourceErrorUnsupported;
        _error = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$error';
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    if (_page >= _kPublicPlaylistMaxPages) {
      setState(() => _hasMore = false);
      return;
    }
    final nextPage = _page + 1;
    setState(() {
      _loadingMore = true;
      _loadMoreError = null;
    });
    try {
      final result = await ref
          .read(musicCatalogProvider)
          .getPublicPlaylistTracks(
            _playlist,
            page: nextPage,
            pageSize: _kPublicPlaylistPageSize,
          );
      if (!mounted) return;
      final seen = _tracks
          .map((track) => '${track.source.id}:${track.id}')
          .toSet();
      final added = <Track>[];
      for (final track in result.tracks) {
        if (seen.add('${track.source.id}:${track.id}')) added.add(track);
      }
      final merged = List<Track>.unmodifiable(<Track>[..._tracks, ...added]);
      final total = result.total > 0 ? result.total : _total;
      final explicitHasMore = result.hasMore;
      final inferredHasMore =
          added.isNotEmpty &&
          explicitHasMore != false &&
          (explicitHasMore == true ||
              total > merged.length ||
              result.tracks.length >= _kPublicPlaylistPageSize);
      setState(() {
        _tracks = merged;
        _total = total > 0 ? total : merged.length;
        _page = nextPage;
        _loadingMore = false;
        _hasMore = inferredHasMore;
      });
    } on SourceException catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingMore = false;
        _loadMoreError = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingMore = false;
        _loadMoreError = '加载更多失败：$error';
      });
    }
  }

  Future<void> _play(int index) async {
    if (index < 0 || index >= _tracks.length) return;
    await ref
        .read(playerControllerProvider.notifier)
        .playTrack(
          _tracks[index],
          queue: _tracks,
          index: index,
          origin: 'playlist',
        );
  }

  void _playRandom() {
    if (_tracks.isEmpty) return;
    unawaited(_play(_random.nextInt(_tracks.length)));
  }

  Future<void> _login() async {
    final registry = ref.read(sourceRegistryProvider);
    SourceDescriptor? descriptor;
    for (final item in registry) {
      if (item.id == _playlist.source.id) {
        descriptor = item;
        break;
      }
    }
    final pluginId = descriptor?.pluginId;
    final name = descriptor?.name ?? _playlist.source.label;
    if (pluginId == null) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('$name 暂不支持在可颂里登录')));
      return;
    }
    final record = await showPluginLoginSheet(
      context,
      pluginId: pluginId,
      sourceId: _playlist.source.id,
      sourceName: name,
    );
    if (!mounted || record == null) return;
    await _load();
  }

  String _sourceName(List<SourceDescriptor> registry) =>
      sourceDisplayName(registry, _playlist.source.id);

  int get _displayCount {
    if (_tracks.isNotEmpty) {
      return _total > _tracks.length ? _total : _tracks.length;
    }
    if (_total > 0) return _total;
    return _playlist.trackCount;
  }

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final hasPlayer = ref.watch(
      playerControllerProvider.select((state) => state.hasTrack),
    );
    final registry = ref.watch(sourceRegistryProvider);
    final sourceName = _sourceName(registry);
    if (kesongIsCompactLandscape(context)) {
      return _buildLandscape(
        context,
        colors: colors,
        registry: registry,
        sourceName: sourceName,
      );
    }
    final currentTrackId = ref.watch(
      playerControllerProvider.select((state) => state.track?.id),
    );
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
                  title: '歌单详情',
                  subtitle: '$sourceName · 公开歌单',
                  trailing: KesongIconButton(
                    icon: Icons.refresh_rounded,
                    tooltip: '刷新歌单',
                    onTap: _loading ? null : () => _load(),
                  ),
                ),
              ),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: () => _load(),
                  child: ListView(
                    key: const ValueKey<String>(
                      'public-playlist-portrait-list',
                    ),
                    controller: _scroll,
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(
                      12,
                      KesongSpace.sm,
                      12,
                      hasPlayer ? 214 : 120,
                    ),
                    children: <Widget>[
                      _PortraitPlaylistHeader(
                        playlist: _playlist,
                        sourceName: sourceName,
                        count: _displayCount,
                        loading: _loading && _tracks.isEmpty,
                        canPlay: _tracks.isNotEmpty,
                        onPlayAll: () => _play(0),
                        onShuffle: _playRandom,
                      ),
                      const SizedBox(height: 12),
                      _AccountHintBar(
                        sourceName: sourceName,
                        authRequired: _authRequired,
                        onLogin: _login,
                      ),
                      const SizedBox(height: 12),
                      if (_loading && _tracks.isEmpty)
                        const _TrackListSkeleton(rows: 5)
                      else if (_error != null && _tracks.isEmpty)
                        _PlaylistErrorCard(
                          sourceName: sourceName,
                          authRequired: _authRequired,
                          unsupported: _unsupported,
                          message: _error!,
                          onRetry: () => _load(),
                          onLogin: _login,
                        )
                      else if (_tracks.isEmpty)
                        const KesongCard(
                          padding: EdgeInsets.symmetric(vertical: 4),
                          child: KesongStateView(
                            compact: true,
                            icon: Icons.queue_music_rounded,
                            mascot: KesongMascotPose.sleep,
                            title: '这张歌单还是空的',
                            message: '去对应平台 App 里看看，或者换一张歌单试试。',
                          ),
                        )
                      else ...<Widget>[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
                          child: Row(
                            children: <Widget>[
                              Text(
                                '歌曲 · ${_tracks.length} 首',
                                style: Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w800),
                              ),
                              const Spacer(),
                              Text(
                                '按歌单顺序',
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(color: colors.muted),
                              ),
                            ],
                          ),
                        ),
                        KesongCard(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Column(
                            children: <Widget>[
                              for (var i = 0; i < _tracks.length; i++)
                                AccountTrackTile(
                                  key: ValueKey<String>(
                                    'public-playlist-track-$i',
                                  ),
                                  track: _tracks[i],
                                  index: i,
                                  onTap: () => _play(i),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        _PlaylistFooter(
                          tracks: _tracks,
                          currentTrackId: currentTrackId,
                          loadingMore: _loadingMore,
                          loadMoreError: _loadMoreError,
                          hasMore: _hasMore,
                          page: _page,
                          onLoadMore: _loadMore,
                        ),
                      ],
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
    required List<SourceDescriptor> registry,
    required String sourceName,
  }) {
    final theme = Theme.of(context);
    final currentTrackId = ref.watch(
      playerControllerProvider.select((state) => state.track?.id),
    );
    final metaParts = <String>[
      if (_displayCount > 0) '$_displayCount 首',
      if (formatSearchPlaylistMetric(_playlist.playCount).isNotEmpty)
        '播放 ${formatSearchPlaylistMetric(_playlist.playCount)}',
    ];

    Widget right;
    if (_loading && _tracks.isEmpty) {
      right = const SingleChildScrollView(
        physics: NeverScrollableScrollPhysics(),
        child: _TrackListSkeleton(rows: 6),
      );
    } else if (_error != null && _tracks.isEmpty) {
      right = KesongLandscapeStatePane(
        child: KesongStateView(
          compact: true,
          icon: _authRequired ? Icons.lock_rounded : Icons.cloud_off_rounded,
          mascot: _authRequired
              ? KesongMascotPose.search
              : KesongMascotPose.sad,
          title: _authRequired ? '需要登录 $sourceName' : '歌单没读到',
          message: _authRequired
              ? '这张歌单需要用 $sourceName 的插件账号读取，登录后会自动重试。'
              : _error!,
          actionLabel: _authRequired ? '去登录 $sourceName' : '重试',
          actionIcon: _authRequired
              ? Icons.login_rounded
              : Icons.refresh_rounded,
          onAction: _authRequired ? _login : () => _load(),
        ),
      );
    } else if (_tracks.isEmpty) {
      right = const KesongLandscapeStatePane(
        child: KesongStateView(
          compact: true,
          icon: Icons.queue_music_rounded,
          mascot: KesongMascotPose.sleep,
          title: '这张歌单还是空的',
          message: '去对应平台 App 里看看，或者换一张歌单试试。',
        ),
      );
    } else {
      right = ListView.builder(
        key: const ValueKey<String>('public-playlist-landscape-list'),
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 4),
        itemCount: _tracks.length + 1,
        itemBuilder: (context, index) {
          if (index == _tracks.length) {
            return Padding(
              padding: const EdgeInsets.only(top: 6),
              child: _PlaylistFooter(
                tracks: _tracks,
                currentTrackId: currentTrackId,
                loadingMore: _loadingMore,
                loadMoreError: _loadMoreError,
                hasMore: _hasMore,
                page: _page,
                onLoadMore: _loadMore,
                landscape: true,
              ),
            );
          }
          final track = _tracks[index];
          return AccountLandscapeTrackTile(
            key: ValueKey<String>('public-playlist-landscape-track-$index'),
            track: track,
            highlight: currentTrackId == track.id,
            onTap: () => _play(index),
          );
        },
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
            title: '歌单详情',
            subtitle: '$sourceName · 公开歌单',
            leftWidth: 210,
            left: SingleChildScrollView(
              child: KesongCard(
                padding: const EdgeInsets.all(KesongSpace.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Center(
                      child: PlaylistSourceBadge(source: _playlist.source),
                    ),
                    const SizedBox(height: 6),
                    AspectRatio(
                      aspectRatio: 1,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(KesongRadius.md),
                        child: KesongPlaylistCover(
                          name: _playlist.name,
                          cover: _playlist.cover,
                          radius: KesongRadius.md,
                        ),
                      ),
                    ),
                    const SizedBox(height: KesongSpace.xs),
                    Text(
                      _playlist.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontSize: 13,
                        height: 1.24,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (_playlist.creator.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 2),
                      Text(
                        _playlist.creator,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 10.5,
                          color: colors.muted,
                        ),
                      ),
                    ],
                    if (metaParts.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 3),
                      Text(
                        metaParts.join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 10,
                          color: colors.inkSoft,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    if (_playlist.description.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 4),
                      Text(
                        _playlist.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 9.5,
                          height: 1.35,
                          color: colors.muted,
                        ),
                      ),
                    ],
                    const SizedBox(height: KesongSpace.xs),
                    KesongPrimaryButton(
                      key: const ValueKey<String>(
                        'public-playlist-landscape-play-all',
                      ),
                      label: '播放全部',
                      icon: Icons.play_arrow_rounded,
                      onTap: _tracks.isEmpty ? null : () => _play(0),
                    ),
                    const SizedBox(height: 6),
                    KesongGhostButton(
                      key: const ValueKey<String>(
                        'public-playlist-landscape-shuffle',
                      ),
                      label: '随机播放',
                      icon: Icons.shuffle_rounded,
                      expand: true,
                      onTap: _tracks.isEmpty ? null : _playRandom,
                    ),
                    const SizedBox(height: 8),
                    _LandscapeAccountHint(
                      sourceName: sourceName,
                      authRequired: _authRequired,
                      onLogin: _login,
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

class _PortraitPlaylistHeader extends StatelessWidget {
  const _PortraitPlaylistHeader({
    required this.playlist,
    required this.sourceName,
    required this.count,
    required this.loading,
    required this.canPlay,
    required this.onPlayAll,
    required this.onShuffle,
  });

  final SearchPlaylist playlist;
  final String sourceName;
  final int count;
  final bool loading;
  final bool canPlay;
  final VoidCallback onPlayAll;
  final VoidCallback onShuffle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final metric = formatSearchPlaylistMetric(playlist.playCount);
    return Column(
      children: <Widget>[
        PlaylistSourceBadge(source: playlist.source),
        const SizedBox(height: 10),
        SizedBox(
          width: 148,
          height: 148,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(KesongRadius.lg),
            child: KesongPlaylistCover(
              name: playlist.name,
              cover: playlist.cover,
              radius: KesongRadius.lg,
              iconSize: 42,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          playlist.name,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleLarge?.copyWith(
            fontSize: 20,
            height: 1.25,
            fontWeight: FontWeight.w800,
          ),
        ),
        if (playlist.creator.isNotEmpty) ...<Widget>[
          const SizedBox(height: 5),
          Text(
            playlist.creator,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.inkSoft,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        if (count > 0 || metric.isNotEmpty) ...<Widget>[
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              if (count > 0) _MetaPill(text: '$count 首'),
              if (metric.isNotEmpty) _MetaPill(text: '$metric 播放'),
            ],
          ),
        ],
        if (playlist.description.isNotEmpty) ...<Widget>[
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              playlist.description,
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.muted,
                height: 1.45,
              ),
            ),
          ),
        ],
        const SizedBox(height: 14),
        Row(
          children: <Widget>[
            Expanded(
              child: KesongPrimaryButton(
                key: const ValueKey<String>('public-playlist-play-all'),
                label: loading ? '读取曲目中…' : '播放全部',
                icon: Icons.play_arrow_rounded,
                enabled: canPlay,
                onTap: canPlay ? onPlayAll : null,
              ),
            ),
            const SizedBox(width: 8),
            KesongGhostButton(
              key: const ValueKey<String>('public-playlist-shuffle'),
              label: '随机',
              icon: Icons.shuffle_rounded,
              onTap: canPlay ? onShuffle : null,
            ),
          ],
        ),
      ],
    );
  }
}

class _MetaPill extends StatelessWidget {
  const _MetaPill({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: colors.surfaceSoft,
        borderRadius: BorderRadius.circular(KesongRadius.pill),
        border: Border.all(color: colors.lineSoft),
      ),
      child: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(
          color: colors.inkSoft,
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _AccountHintBar extends StatelessWidget {
  const _AccountHintBar({
    required this.sourceName,
    required this.authRequired,
    required this.onLogin,
  });

  final String sourceName;
  final bool authRequired;
  final VoidCallback onLogin;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
      decoration: BoxDecoration(
        color: authRequired
            ? colors.accentSoft.withValues(alpha: 0.75)
            : colors.surfaceSoft.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(KesongRadius.md),
        border: Border.all(
          color: authRequired
              ? colors.accent.withValues(alpha: 0.35)
              : colors.lineSoft,
        ),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            authRequired ? Icons.lock_rounded : Icons.verified_user_rounded,
            size: 16,
            color: colors.accentInk,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              authRequired
                  ? '用「$sourceName」插件账号读取和播放这张歌单；需要先登录 $sourceName。'
                  : '用「$sourceName」插件账号读取和播放这张歌单，不会切换你当前的账号。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: authRequired ? colors.accentInk : colors.inkSoft,
                height: 1.4,
                fontWeight: authRequired ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
          if (authRequired) ...<Widget>[
            const SizedBox(width: 6),
            KesongPillChip(
              key: const ValueKey<String>('public-playlist-login-hint'),
              label: '去登录',
              selected: true,
              dense: true,
              onTap: onLogin,
            ),
          ],
        ],
      ),
    );
  }
}

class _LandscapeAccountHint extends StatelessWidget {
  const _LandscapeAccountHint({
    required this.sourceName,
    required this.authRequired,
    required this.onLogin,
  });

  final String sourceName;
  final bool authRequired;
  final VoidCallback onLogin;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    if (!authRequired) {
      return Text(
        '用$sourceName插件账号读取与播放，不切当前账号',
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: 9.5,
          height: 1.35,
          color: colors.muted,
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 7, 8, 7),
      decoration: BoxDecoration(
        color: colors.accentSoft.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(KesongRadius.md),
        border: Border.all(color: colors.accent.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '需要登录 $sourceName 后读取与播放，不切当前账号',
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 9.5,
              height: 1.35,
              color: colors.accentInk,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          KesongPillChip(
            key: const ValueKey<String>('public-playlist-land-login'),
            label: '去登录 $sourceName',
            selected: true,
            dense: true,
            onTap: onLogin,
          ),
        ],
      ),
    );
  }
}

class _PlaylistErrorCard extends StatelessWidget {
  const _PlaylistErrorCard({
    required this.sourceName,
    required this.authRequired,
    required this.unsupported,
    required this.message,
    required this.onRetry,
    required this.onLogin,
  });

  final String sourceName;
  final bool authRequired;
  final bool unsupported;
  final String message;
  final VoidCallback onRetry;
  final VoidCallback onLogin;

  @override
  Widget build(BuildContext context) {
    final title = authRequired
        ? '需要登录 $sourceName'
        : unsupported
        ? '这个来源暂不支持打开歌单'
        : '歌单没读到';
    final text = authRequired
        ? '这张歌单需要用 $sourceName 的插件账号读取，登录后会自动重试。'
        : message;
    return KesongCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: KesongStateView(
        compact: true,
        icon: authRequired ? Icons.lock_rounded : Icons.cloud_off_rounded,
        mascot: authRequired ? KesongMascotPose.search : KesongMascotPose.sad,
        title: title,
        message: text,
        actionLabel: authRequired ? '去登录 $sourceName' : '重试',
        actionIcon: authRequired ? Icons.login_rounded : Icons.refresh_rounded,
        onAction: authRequired ? onLogin : onRetry,
      ),
    );
  }
}

class _TrackListSkeleton extends StatelessWidget {
  const _TrackListSkeleton({required this.rows});

  final int rows;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        for (var i = 0; i < rows; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: KesongCard(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: <Widget>[
                  SizedBox(
                    width: 22,
                    child: Text(
                      '${i + 1}',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: KesongColors.of(context).muted),
                    ),
                  ),
                  const KesongSkeleton(
                    width: 44,
                    height: 44,
                    radius: KesongRadius.sm,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        KesongSkeleton(width: i.isEven ? 140 : 104, height: 13),
                        const SizedBox(height: 7),
                        KesongSkeleton(width: i.isEven ? 86 : 122, height: 10),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _PlaylistFooter extends StatelessWidget {
  const _PlaylistFooter({
    required this.tracks,
    required this.currentTrackId,
    required this.loadingMore,
    required this.loadMoreError,
    required this.hasMore,
    required this.page,
    required this.onLoadMore,
    this.landscape = false,
  });

  final List<Track> tracks;
  final String? currentTrackId;
  final bool loadingMore;
  final String? loadMoreError;
  final bool hasMore;
  final int page;
  final VoidCallback onLoadMore;
  final bool landscape;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final loadedText = landscape
        ? '已加载 ${tracks.length} 首'
        : '已加载 ${tracks.length} 首';
    if (loadingMore) {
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
    if (loadMoreError != null) {
      return Center(
        child: Column(
          children: <Widget>[
            Text(
              '加载更多没成功：$loadMoreError',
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
      );
    }
    if (hasMore) {
      return Center(
        child: Column(
          children: <Widget>[
            KesongPillChip(
              key: const ValueKey<String>('public-playlist-load-more'),
              label: '加载更多',
              selected: false,
              icon: Icons.expand_more_rounded,
              dense: true,
              onTap: onLoadMore,
            ),
            const SizedBox(height: 4),
            Text(
              loadedText,
              style: theme.textTheme.labelSmall?.copyWith(color: colors.muted),
            ),
          ],
        ),
      );
    }
    if (page > 1 || landscape) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: Text(
            page > 1 ? '共 ${tracks.length} 首 · 已经到底啦' : '共 ${tracks.length} 首',
            style: theme.textTheme.labelSmall?.copyWith(color: colors.muted),
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}
