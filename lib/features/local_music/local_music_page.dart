import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/state/app_settings.dart';
import '../../app/theme/tokens.dart';
import '../../core/diagnostics/kesong_navigation_log.dart';
import '../../core/widgets/kesong_background.dart';
import '../../core/widgets/kesong_buttons.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_landscape_secondary.dart';
import '../../core/widgets/kesong_mascot.dart';
import '../../core/widgets/kesong_page_header.dart';
import '../../core/widgets/kesong_pressable.dart';
import '../../core/widgets/kesong_responsive.dart';
import '../../core/widgets/kesong_search_field.dart';
import '../../core/widgets/kesong_skeleton.dart';
import '../../core/widgets/kesong_state_view.dart';
import '../player/models/track.dart';
import '../player/player_controller.dart';
import '../player/widgets/mini_player.dart';
import 'data/local_music_repository.dart';
import 'local_library_models.dart';
import 'local_library_providers.dart';
import 'local_library_views.dart';
import 'local_music_controller.dart';
import 'local_music_models.dart';
import 'local_playlist_controller.dart';
import 'local_playlist_pages.dart';

/// 本地音乐：扫描/导入本机音频，支持歌曲 / 专辑 / 歌手 / 文件夹 / 歌单浏览。
class LocalMusicPage extends ConsumerStatefulWidget {
  const LocalMusicPage({super.key});

  @override
  ConsumerState<LocalMusicPage> createState() => _LocalMusicPageState();
}

class _LocalMusicPageState extends ConsumerState<LocalMusicPage>
    with WidgetsBindingObserver {
  static const int _tabSongs = 0;
  static const int _tabAlbums = 1;
  static const int _tabArtists = 2;
  static const int _tabFolders = 3;
  static const int _tabPlaylists = 4;

  final TextEditingController _searchController = TextEditingController();
  int _tab = _tabSongs;
  bool _albumsDescending = false;
  bool _artistsDescending = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(localMusicControllerProvider.notifier).enterPage();
      ref.read(localPlaylistsControllerProvider.notifier).ensureLoaded();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    if (lifecycle != AppLifecycleState.resumed || !mounted) return;
    // 从系统设置返回时只读刷新 iOS 资料库授权状态，已允许则自动补扫。
    unawaited(
      ref.read(localMusicControllerProvider.notifier).refreshLibraryAccess(),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchController.dispose();
    super.dispose();
  }

  void _clearSearch() {
    _searchController.clear();
    ref.read(localMusicControllerProvider.notifier).clearQuery();
  }

  void _selectTab(int tab) {
    if (_tab == tab) return;
    _searchController.clear();
    ref.read(localMusicControllerProvider.notifier).clearQuery();
    setState(() => _tab = tab);
  }

  String get _searchHint => switch (_tab) {
    _tabAlbums => '搜专辑或歌手名',
    _tabArtists => '搜歌手名',
    _tabFolders => '搜文件夹名',
    _ => '搜歌名、歌手、专辑或文件名',
  };

  void _openCollection(LocalCollectionType type, String key) {
    context.push(localCollectionLocation(type, key));
  }

  Future<void> _play(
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
    if (!mounted) return;
    await openKesongPlayer<void>(context, 'local_music');
  }

  String _subtitle(
    LocalMusicState state,
    List<LocalMusicTrack> visible, {
    required int albums,
    required int artists,
    required int folders,
  }) {
    switch (state.status) {
      case LocalMusicStatus.loading:
        return '正在扫描手机里的音乐…';
      case LocalMusicStatus.permissionDenied:
        return '需要读取本地音频的权限';
      case LocalMusicStatus.unsupported:
        return '当前设备暂不支持本地音乐';
      case LocalMusicStatus.error:
        return '扫描遇到问题';
      case LocalMusicStatus.idle:
      case LocalMusicStatus.ready:
        if (state.tracks.isEmpty) {
          if (state.libraryAuth == LocalLibraryAuthStatus.authorized) {
            return 'Apple Music 资料库已连接 · 只读';
          }
          if (state.supportsSystemLibrary) {
            return '连接资料库或导入文件，就能搜着播';
          }
          return '手机里的音频文件会出现在这里';
        }
        final searching = state.query.trim().isNotEmpty;
        return switch (_tab) {
          _tabAlbums =>
            searching ? '找到 $albums 张专辑' : '共 $albums 张专辑 · 仅设备本地读取',
          _tabArtists =>
            searching ? '找到 $artists 位歌手' : '共 $artists 位歌手 · 仅设备本地读取',
          _tabFolders =>
            searching ? '找到 $folders 个文件夹' : '共 $folders 个文件夹 · 仅设备本地读取',
          _ =>
            searching
                ? '找到 ${visible.length} 首'
                : '本机 ${state.tracks.length} 首 · 只在设备本地读取',
        };
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final state = ref.watch(localMusicControllerProvider);
    final controller = ref.read(localMusicControllerProvider.notifier);
    final repo = ref.watch(localMusicRepositoryProvider);
    final albumGroups = ref.watch(localAlbumGroupsProvider);
    final artistGroups = ref.watch(localArtistGroupsProvider);
    final folderGroups = ref.watch(localFolderGroupsProvider);
    final visible = state.displayTracks;
    final isShellTab = ref.watch(
      appSettingsProvider.select((settings) => settings.bottomNavLocalMusic),
    );
    final showLibraryGate =
        state.supportsSystemLibrary &&
        state.tracks.isEmpty &&
        (state.libraryAuth == LocalLibraryAuthStatus.notDetermined ||
            state.libraryAuth == LocalLibraryAuthStatus.denied);
    final hasPlayer = ref.watch(
      playerControllerProvider.select((value) => value.hasTrack),
    );
    final landscape = kesongIsCompactLandscape(context);
    final supportsImport = repo.supportsImport;

    void openImport() {
      if (state.busy) return;
      controller.importFiles();
    }

    void refresh() {
      if (state.busy) return;
      controller.scan();
    }

    final playlistsCount = ref.watch(
      localPlaylistsControllerProvider.select((s) => s.playlists.length),
    );
    final onPlaylistsTab = _tab == _tabPlaylists;
    final headerActions = onPlaylistsTab
        ? <Widget>[
            TextButton(
              key: const ValueKey<String>('local-music-new-playlist-header'),
              onPressed: () => createLocalPlaylistInteractively(context, ref),
              child: const Text('新建歌单'),
            ),
          ]
        : <Widget>[
            if (supportsImport)
              TextButton(
                onPressed: state.busy ? null : openImport,
                child: const Text('导入'),
              ),
            TextButton(
              onPressed: state.busy ? null : refresh,
              child: Text(state.scanning ? '扫描中' : '刷新'),
            ),
          ];
    final subtitle = onPlaylistsTab
        ? '本地歌单 $playlistsCount 个 · 仅保存在本机'
        : _subtitle(
            state,
            visible,
            albums: filterLocalAlbums(albumGroups, state.query).length,
            artists: filterLocalArtists(artistGroups, state.query).length,
            folders: filterLocalFolders(folderGroups, state.query).length,
          );

    Widget searchField({double height = 46}) {
      return KesongSearchField(
        key: const ValueKey<String>('local-music-search'),
        controller: _searchController,
        hintText: _searchHint,
        height: height,
        onChanged: controller.setQuery,
        onClear: () {
          _searchController.clear();
          controller.setQuery('');
        },
      );
    }

    Widget tabSwitch({bool compact = false}) {
      const tabs = <({int index, String label, String key})>[
        (index: _tabSongs, label: '歌曲', key: 'songs'),
        (index: _tabAlbums, label: '专辑', key: 'albums'),
        (index: _tabArtists, label: '歌手', key: 'artists'),
        (index: _tabFolders, label: '文件夹', key: 'folders'),
        (index: _tabPlaylists, label: '歌单', key: 'playlists'),
      ];
      return Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: colors.surfaceSoft,
          borderRadius: BorderRadius.circular(KesongRadius.pill),
          border: Border.all(color: colors.lineSoft),
        ),
        child: Row(
          children: <Widget>[
            for (final tab in tabs)
              Expanded(
                child: KesongPressable(
                  key: ValueKey<String>('local-music-tab-${tab.key}'),
                  onTap: () => _selectTab(tab.index),
                  scale: 0.96,
                  semanticLabel: tab.label,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minHeight: KesongTouch.minTarget,
                    ),
                    child: Center(
                      child: AnimatedContainer(
                        duration: KesongMotion.normal,
                        curve: KesongMotion.emphasized,
                        height: compact ? 30 : 34,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: _tab == tab.index
                              ? colors.accent
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(
                            KesongRadius.pill,
                          ),
                          boxShadow: _tab == tab.index
                              ? <BoxShadow>[
                                  BoxShadow(
                                    color: colors.shadowSoft,
                                    blurRadius: 10,
                                    offset: const Offset(0, 3),
                                  ),
                                ]
                              : null,
                        ),
                        child: Text(
                          tab.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: _tab == tab.index
                                ? colors.onAccent
                                : colors.muted,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }

    final landscapeBottom = isShellTab
        ? kesongLandscapeBottomInset(context)
        : 12.0;

    Widget buildTabBody({required bool landscape}) {
      if (onPlaylistsTab) return LocalPlaylistsTab(landscape: landscape);
      if (_tab == _tabSongs || state.tracks.isEmpty) {
        return _buildBody(
          context,
          state,
          visible,
          landscape: landscape,
          supportsImport: supportsImport,
          onRefresh: refresh,
          onImport: openImport,
          onOpenSettings: controller.openSystemSettings,
          onClearSearch: _clearSearch,
          onPlay: (index) => _play(visible, index),
          onShuffle: () => _play(visible, 0, shuffle: true),
          libraryAuth: state.libraryAuth,
          connectingLibrary: state.connectingLibrary,
          onConnectLibrary: () => controller.connectSystemLibrary(),
          bottomPadding: landscape ? landscapeBottom : null,
        );
      }
      final bottomPadding = landscape ? landscapeBottom : null;
      if (_tab == _tabAlbums) {
        return LocalAlbumsView(
          landscape: landscape,
          descending: _albumsDescending,
          onToggleSort: () =>
              setState(() => _albumsDescending = !_albumsDescending),
          onOpen: (album) =>
              _openCollection(LocalCollectionType.album, album.key),
          onClearSearch: _clearSearch,
          bottomPadding: bottomPadding,
        );
      }
      if (_tab == _tabArtists) {
        return LocalArtistsView(
          landscape: landscape,
          descending: _artistsDescending,
          onToggleSort: () =>
              setState(() => _artistsDescending = !_artistsDescending),
          onOpen: (artist) =>
              _openCollection(LocalCollectionType.artist, artist.key),
          onClearSearch: _clearSearch,
          bottomPadding: bottomPadding,
        );
      }
      return LocalFoldersView(
        landscape: landscape,
        onOpen: (folder) =>
            _openCollection(LocalCollectionType.folder, folder.key),
        onClearSearch: _clearSearch,
        bottomPadding: bottomPadding,
      );
    }

    Widget landscapeControls() {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          tabSwitch(compact: true),
          if (!onPlaylistsTab) ...<Widget>[
            const SizedBox(height: 6),
            Row(
              children: <Widget>[
                Expanded(child: searchField(height: 44)),
                if (_tab == _tabSongs && state.tracks.isNotEmpty) ...<Widget>[
                  const SizedBox(width: 6),
                  KesongLandscapeActionPill(
                    key: const ValueKey<String>('land-local-shuffle'),
                    label: '随机播放',
                    icon: Icons.shuffle_rounded,
                    onTap: visible.isEmpty
                        ? null
                        : () => _play(visible, 0, shuffle: true),
                  ),
                  const SizedBox(width: 6),
                  KesongLandscapeActionPill(
                    key: const ValueKey<String>('land-local-play-all'),
                    label: '播放全部',
                    icon: Icons.play_arrow_rounded,
                    tone: KesongLandscapeActionTone.primary,
                    onTap: visible.isEmpty ? null : () => _play(visible, 0),
                  ),
                  const SizedBox(width: 6),
                  KesongLandscapeActionPill(
                    key: const ValueKey<String>('local-music-sort-pill'),
                    label: '排序',
                    icon: Icons.sort_rounded,
                    tone: KesongLandscapeActionTone.soft,
                    onTap: () => showLocalTrackSortSheet(context),
                  ),
                ] else if (_tab == _tabAlbums) ...<Widget>[
                  const SizedBox(width: 6),
                  KesongLandscapeActionPill(
                    key: const ValueKey<String>('local-albums-sort-pill'),
                    label: _albumsDescending ? '专辑倒序' : '专辑正序',
                    icon: Icons.sort_rounded,
                    tone: KesongLandscapeActionTone.soft,
                    onTap: () =>
                        setState(() => _albumsDescending = !_albumsDescending),
                  ),
                ] else if (_tab == _tabArtists) ...<Widget>[
                  const SizedBox(width: 6),
                  KesongLandscapeActionPill(
                    key: const ValueKey<String>('local-artists-sort-pill'),
                    label: _artistsDescending ? '歌手倒序' : '歌手正序',
                    icon: Icons.sort_rounded,
                    tone: KesongLandscapeActionTone.soft,
                    onTap: () => setState(
                      () => _artistsDescending = !_artistsDescending,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      );
    }

    final landscapeActions = onPlaylistsTab
        ? <Widget>[
            KesongLandscapeActionPill(
              key: const ValueKey<String>('land-local-playlist-create'),
              label: '新建歌单',
              icon: Icons.add_rounded,
              onTap: () => createLocalPlaylistInteractively(context, ref),
            ),
          ]
        : <Widget>[
            if (supportsImport)
              KesongLandscapeActionPill(
                key: const ValueKey<String>('local-music-import'),
                label: '导入',
                icon: Icons.file_open_rounded,
                onTap: state.busy ? null : openImport,
              ),
            KesongLandscapeActionPill(
              key: const ValueKey<String>('local-music-refresh'),
              label: '刷新',
              icon: Icons.refresh_rounded,
              onTap: state.busy ? null : refresh,
            ),
          ];

    if (landscape) {
      final body = buildTabBody(landscape: true);
      if (isShellTab) {
        // 作为底栏「本地」Tab：壳层已提供 Rail 与 Dock，页头不再放返回按钮。
        return SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              KesongSpace.xs,
              4,
              KesongSpace.xs,
              0,
            ),
            child: Column(
              children: <Widget>[
                SizedBox(
                  height: 44,
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              '本地音乐',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                height: 1.15,
                              ),
                            ),
                            if (subtitle.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 1),
                                child: Text(
                                  subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.muted,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    height: 1.2,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      for (final action in landscapeActions) ...<Widget>[
                        const SizedBox(width: 8),
                        action,
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                landscapeControls(),
                const SizedBox(height: 6),
                Expanded(child: body),
              ],
            ),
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
              title: '本地音乐',
              subtitle: subtitle,
              actions: landscapeActions,
              child: Column(
                children: <Widget>[
                  landscapeControls(),
                  const SizedBox(height: 6),
                  Expanded(child: body),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final portraitBody = SafeArea(
      bottom: false,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: isShellTab
              ? kesongShellBottomClearance(context, hasPlayer: hasPlayer)
              : 0,
        ),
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
                title: '本地音乐',
                subtitle: subtitle,
                showBack: !isShellTab,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: headerActions,
                ),
              ),
            ),
            if (!showLibraryGate &&
                (state.tracks.isNotEmpty ||
                    state.status == LocalMusicStatus.ready ||
                    state.status == LocalMusicStatus.loading)) ...<Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  KesongGutter.page,
                  KesongSpace.sm,
                  KesongGutter.page,
                  0,
                ),
                child: tabSwitch(),
              ),
              if (!onPlaylistsTab)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    KesongGutter.page,
                    KesongSpace.sm,
                    KesongGutter.page,
                    0,
                  ),
                  child: searchField(),
                ),
            ],
            Expanded(child: buildTabBody(landscape: false)),
          ],
        ),
      ),
    );
    if (isShellTab) return portraitBody;
    return Scaffold(
      backgroundColor: colors.bg,
      body: KesongBackground(child: portraitBody),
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

  Widget _buildBody(
    BuildContext context,
    LocalMusicState state,
    List<LocalMusicTrack> visible, {
    required bool landscape,
    required bool supportsImport,
    required VoidCallback onRefresh,
    required VoidCallback onImport,
    required VoidCallback onOpenSettings,
    required VoidCallback onClearSearch,
    required ValueChanged<int> onPlay,
    required VoidCallback onShuffle,
    LocalLibraryAuthStatus libraryAuth = LocalLibraryAuthStatus.unsupported,
    bool connectingLibrary = false,
    VoidCallback? onConnectLibrary,
    double? bottomPadding,
  }) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final compact = landscape;

    Widget stateView({
      required IconData icon,
      required String title,
      String? message,
      String? actionLabel,
      VoidCallback? onAction,
      IconData? actionIcon,
      String? secondaryLabel,
      VoidCallback? onSecondary,
    }) {
      final view = KesongStateView(
        icon: icon,
        mascot: KesongMascotPose.sleep,
        title: title,
        message: message,
        actionLabel: actionLabel,
        actionIcon: actionIcon,
        onAction: onAction,
        secondaryActionLabel: secondaryLabel,
        onSecondaryAction: onSecondary,
        compact: compact,
      );
      return landscape
          ? SingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: view,
            )
          : view;
    }

    if (state.supportsSystemLibrary &&
        libraryAuth != LocalLibraryAuthStatus.authorized &&
        state.tracks.isEmpty) {
      final gate = _SystemLibraryConnectCard(
        denied: libraryAuth == LocalLibraryAuthStatus.denied,
        connecting: connectingLibrary,
        onConnect: onConnectLibrary,
        onOpenSettings: onOpenSettings,
        onImport: supportsImport ? onImport : null,
      );
      if (landscape) {
        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: gate,
        );
      }
      return ListView(
        padding: const EdgeInsets.fromLTRB(
          KesongGutter.page,
          KesongSpace.md,
          KesongGutter.page,
          24,
        ),
        children: <Widget>[gate],
      );
    }

    if ((state.status == LocalMusicStatus.idle ||
            state.status == LocalMusicStatus.loading) &&
        state.tracks.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(
          KesongGutter.page,
          KesongSpace.md,
          KesongGutter.page,
          24,
        ),
        children: <Widget>[
          for (var i = 0; i < 6; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: <Widget>[
                  const KesongSkeleton(width: 46, height: 46, radius: 12),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        KesongSkeleton(
                          width: 120.0 + (i.isEven ? 56 : 24),
                          height: 13,
                        ),
                        const SizedBox(height: 8),
                        KesongSkeleton(
                          width: 80.0 + (i.isEven ? 30 : 64),
                          height: 11,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
    }

    if (state.status == LocalMusicStatus.permissionDenied) {
      return Padding(
        padding: EdgeInsets.symmetric(
          horizontal: landscape ? 8 : KesongGutter.page,
        ),
        child: stateView(
          icon: Icons.folder_off_rounded,
          title: '允许可颂读取本地音乐',
          message: '授权后会扫描手机里的音频文件，只在本机读取，不会上传到任何地方。',
          actionLabel: '重新授权',
          actionIcon: Icons.lock_open_rounded,
          onAction: onRefresh,
          secondaryLabel: '去系统设置',
          onSecondary: onOpenSettings,
        ),
      );
    }

    if (state.status == LocalMusicStatus.unsupported) {
      return Padding(
        padding: EdgeInsets.symmetric(
          horizontal: landscape ? 8 : KesongGutter.page,
        ),
        child: stateView(
          icon: Icons.devices_other_rounded,
          title: '当前设备暂不支持本地音乐',
          message: state.error ?? '换一台 Android 或 iPhone 设备试试。',
        ),
      );
    }

    if (state.status == LocalMusicStatus.error && state.tracks.isEmpty) {
      return Padding(
        padding: EdgeInsets.symmetric(
          horizontal: landscape ? 8 : KesongGutter.page,
        ),
        child: stateView(
          icon: Icons.error_outline_rounded,
          title: '扫描本地音乐失败',
          message: state.error ?? '请稍后重试。',
          actionLabel: '重试',
          actionIcon: Icons.refresh_rounded,
          onAction: onRefresh,
        ),
      );
    }

    if (state.tracks.isEmpty) {
      final empty = Padding(
        padding: EdgeInsets.symmetric(
          horizontal: landscape ? 8 : KesongGutter.page,
        ),
        child: stateView(
          icon: Icons.library_music_outlined,
          title: '还没有本地音乐',
          message: supportsImport
              ? '点「导入」把「文件」里的音频加进可颂。也可以打开「文件」App，把歌放进「我的 iPhone → 可颂音乐 → LocalMusic」后再刷新。'
              : '手机里的音乐文件会出现在这里。没有看到的话，点「刷新」重新扫描；首次使用需要允许读取音频权限。',
          actionLabel: supportsImport ? '导入音频' : '扫描本地音乐',
          actionIcon: supportsImport
              ? Icons.file_open_rounded
              : Icons.search_rounded,
          onAction: supportsImport ? onImport : onRefresh,
          secondaryLabel: supportsImport ? '刷新' : null,
          onSecondary: supportsImport ? onRefresh : null,
        ),
      );
      return landscape ? SingleChildScrollView(child: empty) : empty;
    }

    if (visible.isEmpty) {
      final noMatch = Padding(
        padding: EdgeInsets.symmetric(
          horizontal: landscape ? 8 : KesongGutter.page,
        ),
        child: stateView(
          icon: Icons.search_off_rounded,
          title: '没有找到这首本地歌',
          message: '换个歌名、歌手、专辑或文件名试试。',
          actionLabel: '清空搜索',
          actionIcon: Icons.close_rounded,
          onAction: onClearSearch,
        ),
      );
      return landscape ? SingleChildScrollView(child: noMatch) : noMatch;
    }

    final summary = '共 ${visible.length} 首 · ${state.sort.summaryLabel}';

    Widget trackListCard() {
      if (landscape) {
        final half = (visible.length / 2).ceil();
        return KesongCard(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  children: <Widget>[
                    for (var i = 0; i < half; i++)
                      LocalTrackTile(
                        key: ValueKey<String>('local-track-${visible[i].id}'),
                        track: visible[i],
                        compact: true,
                        onTap: () => onPlay(i),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  children: <Widget>[
                    for (var i = half; i < visible.length; i++)
                      LocalTrackTile(
                        key: ValueKey<String>('local-track-${visible[i].id}'),
                        track: visible[i],
                        compact: true,
                        onTap: () => onPlay(i),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      }
      return KesongCard(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          children: <Widget>[
            for (var i = 0; i < visible.length; i++)
              LocalTrackTile(
                key: ValueKey<String>('local-track-${visible[i].id}'),
                track: visible[i],
                onTap: () => onPlay(i),
              ),
          ],
        ),
      );
    }

    final list = ListView(
      padding: EdgeInsets.fromLTRB(
        landscape ? 0 : KesongGutter.page,
        KesongSpace.sm,
        landscape ? 0 : KesongGutter.page,
        landscape ? (bottomPadding ?? 12) : 24,
      ),
      children: <Widget>[
        if (state.supportsSystemLibrary &&
            libraryAuth == LocalLibraryAuthStatus.authorized) ...<Widget>[
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: KesongSpace.xs),
            child: Container(
              key: const ValueKey<String>('local-music-library-pill'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: colors.accentSoft,
                borderRadius: BorderRadius.circular(KesongRadius.pill),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.library_music_rounded,
                    size: 13,
                    color: colors.accentInk,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'Apple Music 资料库 · 只读连接',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.accentInk,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        if (!landscape)
          Row(
            children: <Widget>[
              Expanded(
                child: KesongGhostButton(
                  label: '随机播放',
                  icon: Icons.shuffle_rounded,
                  expand: true,
                  onTap: visible.isEmpty ? null : onShuffle,
                ),
              ),
              const SizedBox(width: KesongSpace.sm),
              Expanded(
                child: KesongPrimaryButton(
                  label: '播放全部',
                  icon: Icons.play_arrow_rounded,
                  onTap: visible.isEmpty ? null : () => onPlay(0),
                ),
              ),
            ],
          ),
        if (state.error != null) ...<Widget>[
          const SizedBox(height: KesongSpace.xs),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: colors.surfaceSoft,
              borderRadius: BorderRadius.circular(KesongRadius.md),
              border: Border.all(color: colors.lineSoft),
            ),
            child: Row(
              children: <Widget>[
                Icon(Icons.info_outline_rounded, size: 16, color: colors.muted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    state.error!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.inkSoft,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (!landscape) ...<Widget>[
          const SizedBox(height: KesongSpace.xs),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: Row(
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
                  key: const ValueKey<String>('local-music-sort-pill'),
                  label: '排序',
                  onTap: () => showLocalTrackSortSheet(context),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: KesongSpace.xs),
        trackListCard(),
        const SizedBox(height: KesongSpace.xs),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: KesongSpace.xs),
          child: Text(
            supportsImport
                ? '音频只在本机读取；把文件放进「可颂音乐 / LocalMusic」后点「刷新」也能看到。'
                : '音频只在本机读取，不会上传；文件移动或删除后重新「刷新」即可更新列表。',
            style: theme.textTheme.labelSmall?.copyWith(color: colors.muted),
          ),
        ),
      ],
    );
    return landscape
        ? Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: ClipRect(child: list),
          )
        : list;
  }
}

/// iOS 显式连接 Apple Music 资料库卡片：首次进页不自动弹授权，由用户点按钮触发。
class _SystemLibraryConnectCard extends StatelessWidget {
  const _SystemLibraryConnectCard({
    required this.denied,
    required this.connecting,
    required this.onConnect,
    required this.onOpenSettings,
    this.onImport,
  });

  final bool denied;
  final bool connecting;
  final VoidCallback? onConnect;
  final VoidCallback onOpenSettings;
  final VoidCallback? onImport;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return KesongCard(
      key: const ValueKey<String>('local-music-library-gate'),
      padding: const EdgeInsets.fromLTRB(18, 22, 18, 14),
      child: Column(
        children: <Widget>[
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: denied
                  ? colors.danger.withValues(alpha: 0.14)
                  : colors.accentSoft,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Icon(
              denied ? Icons.block_rounded : Icons.library_music_rounded,
              size: 28,
              color: denied ? colors.danger : colors.accentInk,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            denied ? '还没拿到资料库权限' : '连接 Apple Music 资料库',
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            denied
                ? '之前选择了「不允许」，可颂现在读不到 Apple Music 资料库。可以到系统设置里重新允许，或者改用文件导入。'
                : '只读读取资料库里的歌曲、专辑、歌手和内嵌封面，不会修改或删除你的任何内容；不连接也能用下面的方式导入音频。',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.inkSoft,
              height: 1.6,
            ),
          ),
          const SizedBox(height: 14),
          if (denied)
            KesongPrimaryButton(
              key: const ValueKey<String>('local-music-library-settings'),
              label: '去系统设置',
              icon: Icons.settings_rounded,
              expand: true,
              onTap: onOpenSettings,
            )
          else
            KesongPrimaryButton(
              key: const ValueKey<String>('local-music-connect-library'),
              label: connecting ? '等待系统授权…' : '连接 Apple Music 资料库',
              icon: Icons.link_rounded,
              expand: true,
              onTap: connecting ? null : onConnect,
            ),
          if (onImport != null) ...<Widget>[
            const SizedBox(height: 4),
            TextButton.icon(
              key: const ValueKey<String>('local-music-import-files'),
              onPressed: onImport,
              icon: const Icon(Icons.file_open_rounded, size: 17),
              label: const Text('从「文件」导入音频'),
            ),
          ],
        ],
      ),
    );
  }
}
