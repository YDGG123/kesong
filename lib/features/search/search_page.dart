import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/state/app_settings.dart';
import '../../app/theme/tokens.dart';
import '../../core/haptics.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_responsive.dart';
import '../../core/widgets/kesong_logo_mark.dart';
import '../../core/widgets/kesong_mascot.dart';
import '../../core/widgets/kesong_pill_chip.dart';
import '../../core/widgets/kesong_playlist_cover.dart';
import '../../core/widgets/kesong_pressable.dart';
import '../../core/widgets/kesong_search_field.dart';
import '../../core/widgets/kesong_section_header.dart';
import '../../core/widgets/kesong_skeleton.dart';
import '../../core/widgets/kesong_state_view.dart';
import '../account/active_account.dart';
import '../account/fm_controller.dart';
import '../account/plugin_account_cloud.dart';
import '../account/recommended_playlists_controller.dart';
import '../library/cache_controller.dart';
import '../local_music/local_search_section.dart';
import '../library/library_controller.dart';
import '../player/data/aggregate_search.dart';
import '../player/data/source_registry.dart';
import '../player/models/quality_preference.dart';
import '../player/models/search_playlist.dart';
import '../player/models/source_descriptor.dart';
import '../player/models/track.dart';
import '../player/player_controller.dart';
import '../player/widgets/cover_art.dart';
import '../player/widgets/track_actions_sheet.dart';
import '../plugins/capabilities/plugin_cloud_adapter.dart';
import '../plugins/manager/plugin_manager.dart';
import '../plugins/ui/plugin_login_sheet.dart';
import 'search_controller.dart';
import 'widgets/search_playlist_views.dart';
import 'widgets/search_quality_sheet.dart';
import '../../core/diagnostics/kesong_navigation_log.dart';

const List<String> _kQuickSearches = <String>['稻香', '青花瓷', '晴天'];
const Duration _kDebounce = Duration(milliseconds: 450);

class _SourceChoice {
  const _SourceChoice(this.source, this.label, this.icon);

  final MusicSource? source;
  final String label;
  final IconData icon;
}

/// 「全部」+ 当前启用的音源（内置三源顺序不变，插件源随后）。
List<_SourceChoice> _sourceChoicesFrom(List<SourceDescriptor> registry) {
  return <_SourceChoice>[
    const _SourceChoice(null, '全部', Icons.layers_rounded),
    for (final d in registry)
      _SourceChoice(d.source, d.shortName, d.icon ?? Icons.music_note_rounded),
  ];
}

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key});

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scroll = ScrollController();
  Timer? _debounce;

  /// 搜索态：只有点过搜索框或正在看结果时才显示音源筛选、最近搜索与试试搜；
  bool _searchMode = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTextChanged);
    _focusNode.addListener(_onFocusChanged);
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.removeListener(_onTextChanged);
    _focusNode.removeListener(_onFocusChanged);
    _controller.dispose();
    _focusNode.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!mounted) return;
    if (_focusNode.hasFocus && !_searchMode) {
      setState(() => _searchMode = true);
    }
  }

  void _cancelSearch() {
    _debounce?.cancel();
    _controller.clear();
    ref.read(searchControllerProvider.notifier).clearQuery();
    _focusNode.unfocus();
    if (_searchMode) setState(() => _searchMode = false);
  }

  void _resetSearch() {
    _debounce?.cancel();
    _controller.clear();
    ref.read(searchControllerProvider.notifier).clearQuery();
    _focusNode.requestFocus();
    if (!_searchMode) setState(() => _searchMode = true);
  }

  void _onTextChanged() {
    final text = _controller.text.trim();
    if (text.isEmpty) {
      _debounce?.cancel();
      ref.read(searchControllerProvider.notifier).clearQuery();
      return;
    }
    // 中文输入法还在拼写（拼音串）时不要提前搜。
    if (_controller.value.composing.isValid) return;
    _debounce?.cancel();
    _debounce = Timer(_kDebounce, () {
      if (!mounted) return;
      final current = _controller.text.trim();
      if (current == text && !_controller.value.composing.isValid) {
        unawaited(_submitWord(text, unfocus: false));
      }
    });
  }

  Future<void> _submitWord(String word, {bool unfocus = true}) {
    _debounce?.cancel();
    if (!_searchMode) setState(() => _searchMode = true);
    if (unfocus) _focusNode.unfocus();
    return ref.read(searchControllerProvider.notifier).submit(word);
  }

  void _onSubmitted(String value) {
    final query = value.trim();
    if (query.isEmpty) return;
    unawaited(_submitWord(query));
  }

  void _useWord(String word) {
    _controller.value = TextEditingValue(
      text: word,
      selection: TextSelection.collapsed(offset: word.length),
    );
    if (!_searchMode) setState(() => _searchMode = true);
    unawaited(_submitWord(word));
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final state = ref.read(searchControllerProvider);
    final isPlaylist = state.kind == SearchKind.playlists;
    final ready = isPlaylist
        ? state.playlistPhase == SearchPhase.ready
        : state.phase == SearchPhase.ready;
    final hasMore = isPlaylist ? state.playlistHasMore : state.hasMore;
    final loadingMore = isPlaylist
        ? state.playlistLoadingMore
        : state.loadingMore;
    final loadMoreError = isPlaylist
        ? state.playlistLoadMoreError
        : state.loadMoreError;
    if (!ready ||
        !hasMore ||
        loadingMore ||
        loadMoreError != null ||
        state.query.isEmpty) {
      return;
    }
    final position = _scroll.position;
    if (position.pixels >= position.maxScrollExtent - 240) {
      unawaited(ref.read(searchControllerProvider.notifier).loadMore());
    }
  }

  Future<void> _selectKind(SearchKind kind) async {
    if (ref.read(searchControllerProvider).kind == kind) return;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    await ref.read(searchControllerProvider.notifier).setKind(kind);
  }

  void _openPlaylist(SearchPlaylist playlist) {
    KesongHaptics.tap();
    unawaited(context.push('/public-playlist', extra: playlist));
  }

  Future<void> _loginSource(MusicSource source) async {
    final registry = ref.read(sourceRegistryProvider);
    SourceDescriptor? descriptor;
    for (final item in registry) {
      if (item.id == source.id) {
        descriptor = item;
        break;
      }
    }
    final pluginId = descriptor?.pluginId;
    final name = descriptor?.name ?? sourceDisplayName(registry, source.id);
    if (pluginId == null) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('$name 暂不支持在可颂音乐里登录')));
      return;
    }
    final record = await showPluginLoginSheet(
      context,
      pluginId: pluginId,
      sourceId: source.id,
      sourceName: name,
    );
    if (!mounted || record == null) return;
    await ref.read(searchControllerProvider.notifier).retryActive();
  }

  Future<void> _selectSource(MusicSource? source) async {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    final notifier = ref.read(searchControllerProvider.notifier);
    final typed = _controller.text.trim();
    final state = ref.read(searchControllerProvider);
    if (typed.isNotEmpty && typed != state.query) {
      notifier.clearQuery();
      await notifier.setSource(source);
      await _submitWord(typed);
      return;
    }
    await notifier.setSource(source);
    if (state.query.isEmpty && typed.isNotEmpty) {
      await _submitWord(typed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final search = ref.watch(searchControllerProvider);
    final hasPlayer = ref.watch(
      playerControllerProvider.select((state) => state.hasTrack),
    );
    final account = ref.watch(activeAccountProvider).state;
    final sourceChoices = _sourceChoicesFrom(ref.watch(enabledSourcesProvider));
    if (kesongIsCompactLandscape(context)) {
      return _buildLandscapeHome(
        context,
        search,
        account,
        hasPlayer,
        sourceChoices,
      );
    }
    return SafeArea(
      bottom: false,
      child: ListView(
        controller: _scroll,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(
          KesongGutter.page,
          _searchMode ? 10 : 14,
          KesongGutter.page,
          kesongShellBottomClearance(context, hasPlayer: hasPlayer),
        ),
        children: <Widget>[
          // 搜索态聚焦搜索框：品牌头平滑收起，给最近搜索/试试搜腾出空间。
          // 保持列表子项位置稳定，避免搜索态切换时重建搜索框丢失输入焦点。
          AnimatedSize(
            duration: KesongMotion.normal,
            curve: KesongMotion.emphasized,
            alignment: Alignment.topCenter,
            child: _searchMode
                ? const SizedBox(width: double.infinity)
                : Column(
                    children: <Widget>[
                      _SearchHeader(
                        loggedIn: account.isLoggedIn,
                        displayName: account.displayName,
                      ),
                      const SizedBox(height: 20),
                    ],
                  ),
          ),
          Row(
            children: <Widget>[
              Expanded(
                child: KesongSearchField(
                  controller: _controller,
                  focusNode: _focusNode,
                  onSubmitted: _onSubmitted,
                  onClear: () {
                    _debounce?.cancel();
                    ref.read(searchControllerProvider.notifier).clearQuery();
                  },
                ),
              ),
              if (_searchMode) ...<Widget>[
                const SizedBox(width: 6),
                _SearchCancelButton(onTap: _cancelSearch),
              ],
            ],
          ),
          AnimatedSize(
            duration: KesongMotion.normal,
            curve: KesongMotion.emphasized,
            alignment: Alignment.topCenter,
            child: _searchMode
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const SizedBox(height: 12),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        clipBehavior: Clip.none,
                        child: Row(
                          children: <Widget>[
                            for (
                              var i = 0;
                              i < sourceChoices.length;
                              i++
                            ) ...<Widget>[
                              if (i > 0) const SizedBox(width: KesongSpace.xs),
                              KesongPillChip(
                                label: sourceChoices[i].label,
                                selected:
                                    search.source == sourceChoices[i].source,
                                icon: sourceChoices[i].icon,
                                dense: true,
                                onTap: () => unawaited(
                                  _selectSource(sourceChoices[i].source),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      SearchKindSegment(
                        kind: search.kind,
                        songCount: search.phase == SearchPhase.ready
                            ? search.total
                            : 0,
                        playlistCount: search.playlistPhase == SearchPhase.ready
                            ? search.playlistTotal
                            : 0,
                        onChanged: (kind) => unawaited(_selectKind(kind)),
                      ),
                      const SizedBox(height: 14),
                    ],
                  )
                : const SizedBox(width: double.infinity),
          ),
          if (search.kind == SearchKind.songs && search.query.trim().isNotEmpty)
            LocalSearchSection(query: search.query),
          AnimatedSwitcher(
            duration: KesongMotion.normal,
            switchInCurve: KesongMotion.emphasized,
            switchOutCurve: KesongMotion.exit,
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.topCenter,
              children: <Widget>[...previous, ?current],
            ),
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.015),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              ),
            ),
            child:
                search.kind == SearchKind.playlists && search.query.isNotEmpty
                ? SearchPlaylistBody(
                    key: ValueKey<String>(
                      'playlist-results-${search.query}-${search.source}',
                    ),
                    state: search,
                    onRetry: () => unawaited(
                      ref.read(searchControllerProvider.notifier).retry(),
                    ),
                    onLoadMore: () => unawaited(
                      ref.read(searchControllerProvider.notifier).loadMore(),
                    ),
                    onReset: _resetSearch,
                    onShowSongs: () => unawaited(_selectKind(SearchKind.songs)),
                    onOpen: _openPlaylist,
                    onLogin: (source) => unawaited(_loginSource(source)),
                    onShowAll: () => unawaited(_selectSource(null)),
                  )
                : switch (search.phase) {
                    SearchPhase.idle =>
                      _searchMode
                          ? _SearchIdle(
                              key: const ValueKey<String>('search-idle'),
                              history: search.history,
                              onHistory: _useWord,
                              onRemoveHistory: (word) => unawaited(
                                ref
                                    .read(searchControllerProvider.notifier)
                                    .removeHistory(word),
                              ),
                              onClearHistory: () => unawaited(
                                ref
                                    .read(searchControllerProvider.notifier)
                                    .clearHistory(),
                              ),
                              onQuickSearch: _useWord,
                            )
                          : _HomeDiscovery(
                              key: const ValueKey<String>('home-discovery'),
                              onStartSearch: () {
                                if (!_searchMode) {
                                  setState(() => _searchMode = true);
                                }
                                _focusNode.requestFocus();
                              },
                            ),
                    SearchPhase.loading => _ResultsLoading(
                      key: ValueKey<String>(
                        'loading-${search.query}-${search.source}',
                      ),
                      query: search.query,
                    ),
                    SearchPhase.error => _SearchError(
                      key: ValueKey<String>(
                        'error-${search.query}-${search.source}',
                      ),
                      query: search.query,
                      source: search.source,
                      message: search.error ?? '搜索没成功',
                      onRetry: () => unawaited(
                        ref.read(searchControllerProvider.notifier).retry(),
                      ),
                      onShowAll: () => unawaited(_selectSource(null)),
                    ),
                    SearchPhase.ready =>
                      search.tracks.isEmpty
                          ? Column(
                              key: ValueKey<String>(
                                'empty-${search.query}-${search.source}',
                              ),
                              children: <Widget>[
                                const LocalSearchHint(),
                                _SearchEmpty(
                                  query: search.query,
                                  source: search.source,
                                  onReset: _resetSearch,
                                  onShowAll: () =>
                                      unawaited(_selectSource(null)),
                                ),
                              ],
                            )
                          : _SearchResults(
                              key: ValueKey<String>(
                                'results-${search.query}-${search.source}',
                              ),
                              state: search,
                              onPlay: (index) {
                                KesongHaptics.tap();
                                unawaited(
                                  ref
                                      .read(playerControllerProvider.notifier)
                                      .playTrack(
                                        search.tracks[index],
                                        queue: search.tracks,
                                        index: index,
                                        origin: 'search',
                                      ),
                                );
                                unawaited(
                                  openKesongPlayer<void>(
                                    context,
                                    'search_results',
                                  ),
                                );
                              },
                              onRetry: () => unawaited(
                                ref
                                    .read(searchControllerProvider.notifier)
                                    .retry(),
                              ),
                              onLoadMore: () => unawaited(
                                ref
                                    .read(searchControllerProvider.notifier)
                                    .loadMore(),
                              ),
                            ),
                  },
          ),
        ],
      ),
    );
  }

  Widget _buildLandscapeHome(
    BuildContext context,
    SearchState search,
    AccountState account,
    bool hasPlayer,
    List<_SourceChoice> sourceChoices,
  ) {
    final bottomInset = kesongShellBottomClearance(
      context,
      hasPlayer: hasPlayer,
    );
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          KesongSpace.xs,
          8,
          KesongSpace.xs,
          0,
        ),
        child: Column(
          children: <Widget>[
            LayoutBuilder(
              builder: (context, constraints) {
                final field = KesongSearchField(
                  controller: _controller,
                  focusNode: _focusNode,
                  height: 44,
                  radius: KesongRadius.pill,
                  onSubmitted: _onSubmitted,
                  onClear: () {
                    _debounce?.cancel();
                    ref.read(searchControllerProvider.notifier).clearQuery();
                  },
                );
                if (_searchMode) {
                  return Row(
                    children: <Widget>[
                      Expanded(child: field),
                      const SizedBox(width: 6),
                      _SearchCancelButton(onTap: _cancelSearch),
                    ],
                  );
                }
                final searchW = math.min(324.0, constraints.maxWidth * 0.46);
                return Row(
                  children: <Widget>[
                    Expanded(
                      child: _LandscapeGreeting(
                        loggedIn: account.isLoggedIn,
                        displayName: account.displayName,
                      ),
                    ),
                    const SizedBox(width: KesongSpace.md),
                    SizedBox(width: searchW, child: field),
                  ],
                );
              },
            ),
            if (_searchMode) ...<Widget>[
              const SizedBox(height: 4),
              SizedBox(
                height: 44,
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: <Widget>[
                            for (
                              var i = 0;
                              i < sourceChoices.length;
                              i++
                            ) ...<Widget>[
                              if (i > 0) const SizedBox(width: KesongSpace.xs),
                              KesongPillChip(
                                label: sourceChoices[i].label,
                                selected:
                                    search.source == sourceChoices[i].source,
                                icon: sourceChoices[i].icon,
                                dense: true,
                                onTap: () => unawaited(
                                  _selectSource(sourceChoices[i].source),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SearchKindSegment(
                      kind: search.kind,
                      compact: true,
                      songCount: search.phase == SearchPhase.ready
                          ? search.total
                          : 0,
                      playlistCount: search.playlistPhase == SearchPhase.ready
                          ? search.playlistTotal
                          : 0,
                      onChanged: (kind) => unawaited(_selectKind(kind)),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 4),
            Expanded(
              child:
                  search.kind == SearchKind.playlists && search.query.isNotEmpty
                  ? SearchPlaylistBody(
                      landscape: true,
                      bottomInset: bottomInset,
                      scrollController: _scroll,
                      state: search,
                      onRetry: () => unawaited(
                        ref.read(searchControllerProvider.notifier).retry(),
                      ),
                      onLoadMore: () => unawaited(
                        ref.read(searchControllerProvider.notifier).loadMore(),
                      ),
                      onReset: _resetSearch,
                      onShowSongs: () =>
                          unawaited(_selectKind(SearchKind.songs)),
                      onOpen: _openPlaylist,
                      onLogin: (source) => unawaited(_loginSource(source)),
                      onShowAll: () => unawaited(_selectSource(null)),
                    )
                  : switch (search.phase) {
                      SearchPhase.idle =>
                        _searchMode
                            ? ListView(
                                key: const ValueKey<String>(
                                  'landscape-search-idle',
                                ),
                                keyboardDismissBehavior:
                                    ScrollViewKeyboardDismissBehavior.onDrag,
                                padding: EdgeInsets.only(bottom: bottomInset),
                                children: <Widget>[
                                  _SearchIdle(
                                    history: search.history,
                                    onHistory: _useWord,
                                    onRemoveHistory: (word) => unawaited(
                                      ref
                                          .read(
                                            searchControllerProvider.notifier,
                                          )
                                          .removeHistory(word),
                                    ),
                                    onClearHistory: () => unawaited(
                                      ref
                                          .read(
                                            searchControllerProvider.notifier,
                                          )
                                          .clearHistory(),
                                    ),
                                    onQuickSearch: _useWord,
                                  ),
                                ],
                              )
                            : ListView(
                                key: const ValueKey<String>(
                                  'home-discovery-landscape',
                                ),
                                controller: _scroll,
                                physics: const AlwaysScrollableScrollPhysics(),
                                padding: EdgeInsets.only(bottom: bottomInset),
                                children: <Widget>[
                                  _HomeDiscovery(
                                    key: const ValueKey<String>(
                                      'home-discovery-landscape-body',
                                    ),
                                    landscape: true,
                                    onStartSearch: () {
                                      setState(() => _searchMode = true);
                                      _focusNode.requestFocus();
                                    },
                                  ),
                                ],
                              ),
                      SearchPhase.loading => _ResultsLoading(
                        query: search.query,
                      ),
                      SearchPhase.error => ListView(
                        key: ValueKey<String>(
                          'land-error-${search.query}-${search.source}',
                        ),
                        padding: EdgeInsets.only(bottom: bottomInset),
                        children: <Widget>[
                          _SearchError(
                            query: search.query,
                            source: search.source,
                            message: search.error ?? '搜索没成功',
                            onRetry: () => unawaited(
                              ref
                                  .read(searchControllerProvider.notifier)
                                  .retry(),
                            ),
                            onShowAll: () => unawaited(_selectSource(null)),
                          ),
                        ],
                      ),
                      SearchPhase.ready =>
                        search.tracks.isEmpty
                            ? ListView(
                                key: const ValueKey<String>('land-empty-songs'),
                                padding: EdgeInsets.only(bottom: bottomInset),
                                children: <Widget>[
                                  LocalSearchSection(query: search.query),
                                  const LocalSearchHint(),
                                  _SearchEmpty(
                                    query: search.query,
                                    source: search.source,
                                    onReset: _resetSearch,
                                    onShowAll: () =>
                                        unawaited(_selectSource(null)),
                                  ),
                                ],
                              )
                            : ListView(
                                key: ValueKey<String>(
                                  'land-results-${search.query}-${search.source}',
                                ),
                                controller: _scroll,
                                physics: const AlwaysScrollableScrollPhysics(),
                                padding: EdgeInsets.only(bottom: bottomInset),
                                children: <Widget>[
                                  LocalSearchSection(query: search.query),
                                  _SearchResults(
                                    state: search,
                                    onPlay: (index) {
                                      KesongHaptics.tap();
                                      unawaited(
                                        ref
                                            .read(
                                              playerControllerProvider.notifier,
                                            )
                                            .playTrack(
                                              search.tracks[index],
                                              queue: search.tracks,
                                              index: index,
                                              origin: 'search',
                                            ),
                                      );
                                      unawaited(
                                        openKesongPlayer<void>(
                                          context,
                                          'search_results',
                                        ),
                                      );
                                    },
                                    onRetry: () => unawaited(
                                      ref
                                          .read(
                                            searchControllerProvider.notifier,
                                          )
                                          .retry(),
                                    ),
                                    onLoadMore: () => unawaited(
                                      ref
                                          .read(
                                            searchControllerProvider.notifier,
                                          )
                                          .loadMore(),
                                    ),
                                  ),
                                ],
                              ),
                    },
            ),
          ],
        ),
      ),
    );
  }
}

String kesongGreetingForHour(int hour) {
  if (hour < 5) return '夜深了';
  if (hour < 11) return '早上好';
  if (hour < 14) return '中午好';
  if (hour < 18) return '下午好';
  return '晚上好';
}

class _SearchHeader extends StatelessWidget {
  const _SearchHeader({required this.loggedIn, required this.displayName});

  final bool loggedIn;
  final String displayName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final greeting = kesongGreetingForHour(DateTime.now().hour);
    return Row(
      children: <Widget>[
        const KesongLogoMark(size: 46),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                loggedIn ? '$greeting，$displayName' : '可颂音乐 · 耳朵的小面包房',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.inkSoft,
                  letterSpacing: 0.2,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '想听点什么？',
                style: theme.textTheme.headlineMedium?.copyWith(fontSize: 24),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SearchCancelButton extends StatelessWidget {
  const _SearchCancelButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return KesongPressable(
      onTap: onTap,
      haptic: false,
      scale: 0.95,
      semanticLabel: '取消搜索',
      child: Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        alignment: Alignment.center,
        child: Text(
          '取消',
          style: theme.textTheme.labelLarge?.copyWith(
            color: colors.accentInk,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

/// 发现首页：不常驻搜索筛选与历史，只保留值得逛的入口。
class _HomeDiscovery extends ConsumerWidget {
  const _HomeDiscovery({
    super.key,
    required this.onStartSearch,
    this.landscape = false,
  });

  final VoidCallback onStartSearch;
  final bool landscape;

  Future<void> _openGated(
    BuildContext context,
    bool loggedIn,
    bool recommendationsReady,
    String route,
  ) async {
    if (!loggedIn) {
      await showActiveLoginSheet(context);
      return;
    }
    if (!recommendationsReady) {
      _showUnsupportedTip(context);
      return;
    }
    if (context.mounted) context.push(route);
  }

  void _showUnsupportedTip(BuildContext context) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('当前账号暂不支持每日推荐和私人电台，请切换账号或更新账号插件')),
      );
  }

  Future<void> _openFmEntry(
    BuildContext context,
    WidgetRef ref,
    bool loggedIn,
    bool recommendationsReady,
    PluginRecommendationEntry entry,
  ) async {
    if (!loggedIn) {
      await showActiveLoginSheet(context);
      return;
    }
    if (!recommendationsReady) {
      _showUnsupportedTip(context);
      return;
    }
    final mode = FmMode.fromPluginEntry(entry);
    if (context.mounted) context.push('/fm');
    unawaited(ref.read(fmControllerProvider.notifier).openChannel(mode));
  }

  Future<void> _playRecent(
    BuildContext context,
    WidgetRef ref,
    List<Track> recents,
    int index,
  ) async {
    KesongHaptics.tap();
    unawaited(
      ref
          .read(playerControllerProvider.notifier)
          .playTrack(
            recents[index],
            queue: recents,
            index: index,
            origin: 'recent',
          ),
    );
    await openKesongPlayer<void>(context, 'search_recents');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = KesongColors.of(context);
    // watch 确保账号会话在首页就会恢复，点入口时拿到的是已加载的登录态。
    final loggedIn = ref.watch(
      activeAccountProvider.select((s) => s.state.isLoggedIn),
    );
    final recommendationsReady = ref.watch(
      pluginCloudRecommendationsActiveProvider,
    );
    final recents = ref.watch(
      libraryControllerProvider.select((s) => s.recents),
    );
    final activeAccount = ref.watch(activeAccountProvider);
    final activeSourceId = activeAccount.sourceId;
    final selectedSourceId =
        ref.watch(activeAccountSourceSelectionProvider)?.trim() ?? '';
    final startupSettled =
        ref.watch(pluginManagerProvider.select((s) => s.bootstrapped)) &&
        ref.watch(activeAccountSourceRestoredProvider);
    final recommendationEntries = ref
        .watch(recommendationEntriesProvider)
        .asData
        ?.value;
    final discoveryCache = ref.watch(discoveryEntriesCacheProvider);
    final List<PluginRecommendationEntry> pluginEntries;
    if (!startupSettled) {
      // 首帧插件还没恢复完：按上次选中的来源取本地快照，而不是盲取 lastSourceId，
      // 避免显示别家缓存（绿色「猜你喜欢」）或默认「私人 FM」后再跳成当前来源。
      if (selectedSourceId.isNotEmpty) {
        pluginEntries = discoveryCache.containsSource(selectedSourceId)
            ? discoveryCache.entriesFor(selectedSourceId)
            : const <PluginRecommendationEntry>[];
      } else {
        pluginEntries =
            discoveryCache.latest?.entries ??
            const <PluginRecommendationEntry>[];
      }
    } else if (!activeAccount.pluginReady) {
      pluginEntries = const <PluginRecommendationEntry>[];
    } else if (recommendationEntries != null &&
        recommendationEntries.sourceId == activeSourceId) {
      pluginEntries = recommendationEntries.entries;
    } else if (discoveryCache.containsSource(activeSourceId)) {
      pluginEntries = discoveryCache.entriesFor(activeSourceId);
    } else {
      pluginEntries = const <PluginRecommendationEntry>[];
    }
    final dailyCard = _DiscoveryCard(
      title: '每日推荐',
      subtitle: '每天按口味换一批',
      icon: Icons.wb_sunny_rounded,
      start: colors.warmStart,
      end: colors.warmEnd,
      iconColor: colors.accentInk,
      mascot: KesongMascotPose.sun,
      onTap: () =>
          _openGated(context, loggedIn, recommendationsReady, '/daily'),
    );
    final accountCard = _DiscoveryCard(
      title: '账号歌单',
      subtitle: '同步账号歌单与我喜欢',
      icon: Icons.queue_music_rounded,
      start: colors.sageStart,
      end: colors.sageEnd,
      iconColor: colors.inkSoft,
      horizontal: true,
      onTap: () => context.go('/library'),
    );
    Widget? entryCard(PluginRecommendationEntry entry) {
      final isGuess = entry.icon == 'heart' || entry.id == 'guess';
      return _DiscoveryCard(
        title: entry.name,
        subtitle: entry.hint.isNotEmpty
            ? entry.hint
            : isGuess
            ? '猜你喜欢电台'
            : '为你连续推荐',
        icon: isGuess ? Icons.favorite_rounded : Icons.radio_rounded,
        start: isGuess ? colors.sageStart : colors.coolStart,
        end: isGuess ? colors.sageEnd : colors.coolEnd,
        iconColor: isGuess ? colors.inkSoft : colors.coolInk,
        mascot: isGuess ? KesongMascotPose.heart : KesongMascotPose.radio,
        onTap: () =>
            _openFmEntry(context, ref, loggedIn, recommendationsReady, entry),
      );
    }

    final discoveryCards = <Widget>[
      dailyCard,
      if (pluginEntries.isNotEmpty)
        for (final entry in pluginEntries) entryCard(entry)!
      else
        _DiscoveryCard(
          title: '私人 FM',
          subtitle: '不知道听什么就听它',
          icon: Icons.radio_rounded,
          start: colors.coolStart,
          end: colors.coolEnd,
          iconColor: colors.coolInk,
          mascot: KesongMascotPose.radio,
          onTap: () =>
              _openGated(context, loggedIn, recommendationsReady, '/fm'),
        ),
    ];
    if (landscape) {
      return _buildLandscape(
        context,
        ref,
        loggedIn,
        recommendationsReady,
        recents,
        pluginEntries,
      );
    }
    // 推荐入口两列排布；「账号歌单」始终单独占一行长条，各账号观感一致。
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const KesongSectionHeader(title: '听点什么', subtitle: '从这里开始，随便听听'),
        const SizedBox(height: KesongSpace.xs),
        for (var i = 0; i < discoveryCards.length; i += 2) ...<Widget>[
          if (i > 0) const SizedBox(height: KesongSpace.sm),
          Row(
            children: <Widget>[
              Expanded(child: SizedBox(height: 156, child: discoveryCards[i])),
              const SizedBox(width: KesongSpace.sm),
              Expanded(
                child: i + 1 < discoveryCards.length
                    ? SizedBox(height: 156, child: discoveryCards[i + 1])
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ],
        const SizedBox(height: KesongSpace.sm),
        SizedBox(height: 82, child: accountCard),
        const _RecommendedPlaylistsSection(),
        if (recents.isNotEmpty) ...<Widget>[
          const SizedBox(height: 22),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: KesongSectionHeader(
              title: '接着听',
              subtitle: '上次听到这儿',
              actionLabel: '最近播放',
              onAction: () => context.push('/recents'),
            ),
          ),
          const SizedBox(height: KesongSpace.xs),
          SizedBox(
            height: 156,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.zero,
              itemCount: recents.take(6).length,
              separatorBuilder: (_, _) => const SizedBox(width: KesongSpace.sm),
              itemBuilder: (context, index) => _RecentCoverCard(
                track: recents[index],
                index: index,
                onTap: () => _playRecent(context, ref, recents, index),
              ),
            ),
          ),
        ],
        const SizedBox(height: 18),
        Align(
          alignment: Alignment.centerLeft,
          child: KesongMascotTip(
            pose: recents.isEmpty
                ? KesongMascotPose.search
                : KesongMascotPose.heart,
            text: recents.isEmpty ? '想听什么就点一下搜索，酥酥帮你找～' : '点一下封面，酥酥帮你放首歌～',
            onTap: recents.isEmpty
                ? onStartSearch
                : () => _playRecent(context, ref, recents, 0),
          ),
        ),
      ],
    );
  }

  Widget _buildLandscape(
    BuildContext context,
    WidgetRef ref,
    bool loggedIn,
    bool recommendationsReady,
    List<Track> recents,
    List<PluginRecommendationEntry> pluginEntries,
  ) {
    final colors = KesongColors.of(context);
    final entries = <_LandBentoData>[
      const _LandBentoData(
        title: '每日推荐',
        subtitle: '每天按口味换一批',
        icon: Icons.wb_sunny_rounded,
        palette: 0,
      ),
      if (pluginEntries.isNotEmpty)
        for (final entry in pluginEntries)
          _LandBentoData(
            title: entry.name,
            subtitle: entry.hint.isNotEmpty
                ? entry.hint
                : (entry.icon == 'heart' || entry.id == 'guess')
                ? '越听越懂你'
                : '为你连续推荐',
            icon: (entry.icon == 'heart' || entry.id == 'guess')
                ? Icons.favorite_rounded
                : Icons.radio_rounded,
            palette: (entry.icon == 'heart' || entry.id == 'guess') ? 2 : 1,
          )
      else
        const _LandBentoData(
          title: '私人 FM',
          subtitle: '不知道听什么就听它',
          icon: Icons.radio_rounded,
          palette: 1,
        ),
      const _LandBentoData(
        title: '账号歌单',
        subtitle: '同步歌单与我喜欢',
        icon: Icons.queue_music_rounded,
        palette: 2,
      ),
    ];
    void onTapBento(int index) {
      if (index == 0) {
        _openGated(context, loggedIn, recommendationsReady, '/daily');
      } else if (index == entries.length - 1) {
        context.go('/library');
      } else {
        if (pluginEntries.isNotEmpty) {
          _openFmEntry(
            context,
            ref,
            loggedIn,
            recommendationsReady,
            pluginEntries[index - 1],
          );
        } else {
          _openGated(context, loggedIn, recommendationsReady, '/fm');
        }
      }
    }

    final cols = entries.length >= 4 ? 4 : math.max(3, entries.length);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const _LandSectionHeader(title: '听点什么', subtitle: '从这里开始，随便听听'),
        const SizedBox(height: KesongSpace.xs),
        GridView.builder(
          key: const Key('land-bento-grid'),
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          itemCount: entries.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            mainAxisSpacing: KesongSpace.sm,
            crossAxisSpacing: KesongSpace.sm + 1,
            mainAxisExtent: 104,
          ),
          itemBuilder: (context, index) {
            final item = entries[index];
            final (start, end, iconColor) = switch (item.palette) {
              0 => (colors.warmStart, colors.warmEnd, colors.accentInk),
              2 => (colors.sageStart, colors.sageEnd, colors.inkSoft),
              _ => (colors.coolStart, colors.coolEnd, colors.coolInk),
            };
            return _LandscapeBentoTile(
              data: item,
              start: start,
              end: end,
              iconColor: iconColor,
              onTap: () => onTapBento(index),
            );
          },
        ),
        const _RecommendedPlaylistsSection(landscape: true),
        if (recents.isNotEmpty) ...<Widget>[
          const SizedBox(height: KesongSpace.sm),
          _LandSectionHeader(
            title: '接着听',
            subtitle: '上次听到这儿',
            actionLabel: '最近播放',
            onAction: () => context.push('/recents'),
          ),
          const SizedBox(height: KesongSpace.xs),
          GridView.builder(
            key: const Key('land-recents-grid'),
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            itemCount: recents.take(6).length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: KesongSpace.sm,
              crossAxisSpacing: KesongSpace.sm + 1,
              mainAxisExtent: 62,
            ),
            itemBuilder: (context, index) => _LandscapeRecentTile(
              track: recents[index],
              onTap: () => _playRecent(context, ref, recents, index),
            ),
          ),
        ],
      ],
    );
  }
}

double _recommendedPlaylistsRowHeight(BuildContext context, bool landscape) {
  final width = landscape ? 104.0 : 128.0;
  final scale = MediaQuery.textScalerOf(context)
      .scale(1.0)
      .clamp(1.0, 1.6)
      .toDouble();
  final titleHeight = (landscape ? 11.5 : 13.0) * 1.22 * 2 * scale;
  final subHeight = (landscape ? 9.5 : 10.5) * 1.2 * scale;
  final computed =
      width +
      (landscape ? 5 : 7) +
      titleHeight +
      (landscape ? 1 : 3) +
      subHeight +
      2;
  return math.max(landscape ? 154.0 : 186.0, computed);
}

class _RecommendedPlaylistsSection extends ConsumerWidget {
  const _RecommendedPlaylistsSection({this.landscape = false});

  final bool landscape;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final supported = ref.watch(recommendedPlaylistsSupportedProvider);
    if (!supported) return const SizedBox.shrink();
    final state = ref.watch(recommendedPlaylistsControllerProvider);
    final hasItems = state.playlists.isNotEmpty;
    if (!state.loading && !hasItems && state.error == null) {
      return const SizedBox.shrink();
    }
    final activeSourceId = ref.watch(
      activeAccountProvider.select((a) => a.sourceId),
    );
    // 网易云「每日推荐歌单」官方一天一批，手动刷新拿到的仍是同一批，不提供刷新入口；
    // 失败后的「重试」仍保留，用于网络恢复后重新拉取。
    final canRefresh = activeSourceId != MusicSource.netease.id;
    final notifier = ref.read(recommendedPlaylistsControllerProvider.notifier);
    final updating = state.loading && hasItems;
    final staleRefreshing = updating && state.fromCache && !state.cacheIsToday;
    final subtitle = state.error != null && hasItems
        ? '网络不好，先看看上次的推荐'
        : staleRefreshing
        ? '上次的推荐 · 正在更新今日…'
        : state.fromCache && state.cacheIsToday
        ? '按你的口味挑的 · 今天已更新'
        : '按你的口味挑的';
    // 没有任何缓存且加载失败时，错误卡片自带「重试」，标题右侧不再重复；
    // 加载中不出现可点的刷新，有旧列表时显示「更新中」。
    final String? actionLabel;
    final VoidCallback? action;
    if (updating) {
      actionLabel = '更新中';
      action = null;
    } else if (state.error != null && hasItems) {
      actionLabel = '重试';
      action = () => unawaited(notifier.refresh());
    } else if (!state.loading && state.error == null && canRefresh) {
      actionLabel = '刷新';
      action = () => unawaited(notifier.refresh());
    } else {
      actionLabel = null;
      action = null;
    }
    final Widget child;
    if (state.loading && !hasItems) {
      child = _RecommendedPlaylistsSkeleton(landscape: landscape);
    } else if (!hasItems && state.error != null) {
      child = _RecommendedPlaylistsError(
        landscape: landscape,
        onRetry: () => unawaited(notifier.refresh()),
      );
    } else {
      child = AnimatedOpacity(
        duration: const Duration(milliseconds: 180),
        opacity: staleRefreshing ? 0.72 : 1,
        child: _RecommendedPlaylistsRow(
          playlists: state.playlists,
          landscape: landscape,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SizedBox(height: landscape ? KesongSpace.sm : 22),
        _RecommendedPlaylistsHeader(
          subtitle: subtitle,
          actionLabel: actionLabel,
          updating: updating,
          onAction: action,
          landscape: landscape,
        ),
        child,
      ],
    );
  }
}

class _RecommendedPlaylistsHeader extends StatelessWidget {
  const _RecommendedPlaylistsHeader({
    required this.subtitle,
    required this.actionLabel,
    required this.updating,
    required this.onAction,
    required this.landscape,
  });

  final String subtitle;
  final String? actionLabel;
  final bool updating;
  final VoidCallback? onAction;
  final bool landscape;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final action = actionLabel == null
        ? null
        : _RecommendedPlaylistsAction(
            label: actionLabel!,
            updating: updating,
            onTap: onAction,
            landscape: landscape,
          );
    final Widget content;
    if (landscape) {
      content = Row(
        children: <Widget>[
          Text(
            '推荐歌单',
            style: theme.textTheme.titleMedium?.copyWith(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 10.5,
                color: colors.muted,
              ),
            ),
          ),
          ?action,
        ],
      );
    } else {
      content = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text('推荐歌单', style: theme.textTheme.titleLarge),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.muted,
                    ),
                  ),
                ],
              ),
            ),
            ?action,
          ],
        ),
      );
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: KesongTouch.minTarget),
      child: Center(child: content),
    );
  }
}

class _RecommendedPlaylistsAction extends StatelessWidget {
  const _RecommendedPlaylistsAction({
    required this.label,
    required this.updating,
    required this.onTap,
    required this.landscape,
  });

  final String label;
  final bool updating;
  final VoidCallback? onTap;
  final bool landscape;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (updating) ...<Widget>[
          SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(
              strokeWidth: 1.8,
              color: colors.muted,
            ),
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 10.5,
              color: colors.muted,
              fontWeight: FontWeight.w700,
            ),
          ),
        ] else ...<Widget>[
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              fontSize: landscape ? 11 : 12,
              color: colors.accentInk,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(width: 2),
          Icon(
            Icons.refresh_rounded,
            size: landscape ? 14 : 15,
            color: colors.accentInk,
          ),
        ],
      ],
    );
    if (updating || onTap == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: row,
      );
    }
    return KesongPressable(
      onTap: onTap,
      scale: 0.95,
      semanticLabel: label == '重试' ? '重新加载推荐歌单' : '刷新推荐歌单',
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minWidth: KesongTouch.minTarget,
          minHeight: KesongTouch.minTarget,
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: row,
          ),
        ),
      ),
    );
  }
}

class _RecommendedPlaylistsRow extends ConsumerWidget {
  const _RecommendedPlaylistsRow({
    required this.playlists,
    required this.landscape,
  });

  final List<SearchPlaylist> playlists;
  final bool landscape;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final registry = ref.watch(sourceRegistryProvider);
    final width = landscape ? 104.0 : 128.0;
    return SizedBox(
      key: ValueKey<String>(
        landscape ? 'land-recommended-playlists' : 'recommended-playlists',
      ),
      height: _recommendedPlaylistsRowHeight(context, landscape),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.zero,
        itemCount: playlists.length,
        separatorBuilder: (_, _) => const SizedBox(width: KesongSpace.sm),
        itemBuilder: (context, index) {
          final playlist = playlists[index];
          return _RecommendedPlaylistCard(
            playlist: playlist,
            width: width,
            compact: landscape,
            sourceName: sourceDisplayName(registry, playlist.source.id),
            onTap: () {
              KesongHaptics.tap();
              unawaited(context.push('/public-playlist', extra: playlist));
            },
          );
        },
      ),
    );
  }
}

class _RecommendedPlaylistCard extends StatelessWidget {
  const _RecommendedPlaylistCard({
    required this.playlist,
    required this.width,
    required this.compact,
    required this.sourceName,
    required this.onTap,
  });

  final SearchPlaylist playlist;
  final double width;
  final bool compact;
  final String sourceName;
  final VoidCallback onTap;

  String get _subtitle {
    final parts = <String>[
      playlist.creator.isNotEmpty ? playlist.creator : sourceName,
      if (playlist.trackCount > 0) '${playlist.trackCount} 首',
    ];
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final subtitle = _subtitle;
    return SizedBox(
      width: width,
      child: KesongPressable(
        onTap: onTap,
        scale: 0.96,
        semanticLabel: '打开推荐歌单 ${playlist.name}，$sourceName',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(KesongRadius.lg),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: colors.shadowSoft,
                    blurRadius: 14,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: SizedBox(
                width: width,
                height: width,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(KesongRadius.lg),
                  child: KesongPlaylistCover(
                    name: playlist.name,
                    cover: playlist.cover,
                    radius: KesongRadius.lg,
                  ),
                ),
              ),
            ),
            SizedBox(height: compact ? 5 : 7),
            Text(
              playlist.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(
                fontSize: compact ? 11.5 : 13,
                height: 1.22,
                fontWeight: FontWeight.w800,
              ),
            ),
            if (subtitle.isNotEmpty) ...<Widget>[
              SizedBox(height: compact ? 1 : 3),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: compact ? 9.5 : 10.5,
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

class _RecommendedPlaylistsSkeleton extends StatelessWidget {
  const _RecommendedPlaylistsSkeleton({required this.landscape});

  final bool landscape;

  @override
  Widget build(BuildContext context) {
    final width = landscape ? 104.0 : 128.0;
    return SizedBox(
      key: ValueKey<String>(
        landscape
            ? 'land-recommended-playlists-skeleton'
            : 'recommended-playlists-skeleton',
      ),
      height: _recommendedPlaylistsRowHeight(context, landscape),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        itemCount: 3,
        separatorBuilder: (_, _) => const SizedBox(width: KesongSpace.sm),
        itemBuilder: (context, index) => SizedBox(
          width: width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              KesongSkeleton(
                width: width,
                height: width,
                radius: KesongRadius.lg,
              ),
              SizedBox(height: landscape ? 5 : 7),
              const SizedBox(height: 1),
              KesongSkeleton(width: width * 0.82, height: landscape ? 10 : 11),
              const SizedBox(height: 6),
              KesongSkeleton(width: width * 0.5, height: 10),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecommendedPlaylistsError extends StatelessWidget {
  const _RecommendedPlaylistsError({required this.landscape, this.onRetry});

  final bool landscape;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(11, landscape ? 7 : 9, 8, landscape ? 7 : 9),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(KesongRadius.lg),
        border: Border.all(color: colors.lineSoft),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: colors.shadowSoft,
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: colors.surfaceSoft,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.cloud_off_rounded, size: 16, color: colors.muted),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  '推荐歌单没拉到',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: colors.ink,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  '网络开小差了，稍后再试试',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 10.5,
                    color: colors.muted,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          KesongPressable(
            onTap: onRetry,
            scale: 0.95,
            semanticLabel: '重新加载推荐歌单',
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: KesongTouch.minTarget,
                minHeight: KesongTouch.minTarget,
              ),
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: Container(
                  height: 30,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: colors.accentSoft,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        Icons.refresh_rounded,
                        size: 13,
                        color: colors.accentInk,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        '重试',
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontSize: 11,
                          color: colors.accentInk,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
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

class _LandBentoData {
  const _LandBentoData({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.palette,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final int palette;
}

class _LandscapeGreeting extends StatelessWidget {
  const _LandscapeGreeting({required this.loggedIn, required this.displayName});

  final bool loggedIn;
  final String displayName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final greeting = kesongGreetingForHour(DateTime.now().hour);
    return Row(
      children: <Widget>[
        const KesongLogoMark(size: 42),
        const SizedBox(width: 11),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                loggedIn ? '$greeting，$displayName' : '可颂音乐 · 耳朵的小面包房',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 11,
                  color: colors.muted,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '想听点什么？',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.headlineMedium?.copyWith(
                  fontSize: 21,
                  height: 1.2,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _LandSectionHeader extends StatelessWidget {
  const _LandSectionHeader({
    required this.title,
    this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String? subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontSize: 14.5,
            fontWeight: FontWeight.w800,
          ),
        ),
        if (subtitle != null) ...<Widget>[
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 10.5,
                color: colors.muted,
              ),
            ),
          ),
        ],
        if (actionLabel != null && onAction != null) ...<Widget>[
          const Spacer(),
          KesongPressable(
            onTap: onAction,
            haptic: false,
            scale: 0.95,
            child: SizedBox(
              height: KesongTouch.minTarget,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      actionLabel!,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 11,
                        color: colors.accentInk,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 15,
                      color: colors.accentInk,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _LandscapeBentoTile extends StatelessWidget {
  const _LandscapeBentoTile({
    required this.data,
    required this.start,
    required this.end,
    required this.iconColor,
    required this.onTap,
  });

  final _LandBentoData data;
  final Color start;
  final Color end;
  final Color iconColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return KesongPressable(
      onTap: onTap,
      scale: 0.97,
      semanticLabel: '${data.title}，${data.subtitle}',
      child: KesongCard(
        padding: const EdgeInsets.fromLTRB(12, 11, 12, 10),
        radius: KesongRadius.xl,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[start, end],
        ),
        border: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: colors.surfaceAt(0.62),
                    borderRadius: BorderRadius.circular(KesongRadius.sm + 3),
                  ),
                  child: Icon(data.icon, size: 18, color: iconColor),
                ),
                const Spacer(),
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: colors.surfaceAt(0.5),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.arrow_outward_rounded,
                    size: 13,
                    color: colors.inkSoft,
                  ),
                ),
              ],
            ),
            const Spacer(),
            Text(
              data.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall?.copyWith(
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              data.subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 10,
                color: colors.inkSoft,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LandscapeRecentTile extends ConsumerWidget {
  const _LandscapeRecentTile({required this.track, required this.onTap});

  final Track track;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final localPath = ref.watch(
      cacheControllerProvider.select(
        (state) => state.entries[track.id]?.coverPath,
      ),
    );
    return KesongPressable(
      onTap: onTap,
      scale: 0.97,
      semanticLabel: '播放 ${track.title}，${track.artist}',
      child: KesongCard(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        radius: KesongRadius.lg,
        shadow: false,
        child: Row(
          children: <Widget>[
            KesongCoverArt(
              cover: track.cover,
              localPath: localPath,
              size: 42,
              radius: KesongRadius.sm + 3,
              iconSize: 22,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    track.artist,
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
            const SizedBox(width: 4),
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: colors.accentSoft,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.play_arrow_rounded,
                size: 16,
                color: colors.accentInk,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RecentCoverCard extends ConsumerWidget {
  const _RecentCoverCard({
    required this.track,
    required this.index,
    required this.onTap,
  });

  final Track track;
  final int index;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final localPath = ref.watch(
      cacheControllerProvider.select(
        (state) => state.entries[track.id]?.coverPath,
      ),
    );
    return SizedBox(
      width: 108,
      child: KesongPressable(
        onTap: onTap,
        scale: 0.96,
        semanticLabel: '播放 ${track.title}，${track.artist}',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(KesongRadius.lg),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: colors.shadowSoft,
                    blurRadius: 14,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: KesongCoverArt(
                cover: track.cover,
                localPath: localPath,
                size: 108,
                radius: KesongRadius.lg,
                iconSize: 34,
              ),
            ),
            const SizedBox(height: 7),
            Text(
              track.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 1),
            Text(
              track.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 11,
                color: colors.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 搜索态待输入：只显示最近搜索与试试搜，不混入发现内容。
class _SearchIdle extends StatelessWidget {
  const _SearchIdle({
    super.key,
    required this.history,
    required this.onHistory,
    required this.onRemoveHistory,
    required this.onClearHistory,
    required this.onQuickSearch,
  });

  final List<String> history;
  final ValueChanged<String> onHistory;
  final ValueChanged<String> onRemoveHistory;
  final VoidCallback onClearHistory;
  final ValueChanged<String> onQuickSearch;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        KesongSectionHeader(
          title: '最近搜索',
          actionLabel: history.isNotEmpty ? '清空' : null,
          onAction: history.isNotEmpty ? onClearHistory : null,
        ),
        const SizedBox(height: KesongSpace.xs),
        if (history.isEmpty)
          KesongCard(
            padding: const EdgeInsets.symmetric(
              horizontal: KesongSpace.md,
              vertical: 14,
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: colors.surfaceSoft,
                  ),
                  child: Icon(
                    Icons.history_rounded,
                    size: 20,
                    color: colors.inkSoft,
                  ),
                ),
                const SizedBox(width: KesongSpace.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text('还没有搜索记录', style: theme.textTheme.titleSmall),
                      const SizedBox(height: 2),
                      Text(
                        '搜过的歌会留在这里，随时能再听一遍',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          )
        else
          Wrap(
            spacing: KesongSpace.xs,
            runSpacing: KesongSpace.xs,
            children: <Widget>[
              for (final word in history)
                KesongPillChip(
                  label: word,
                  selected: false,
                  icon: Icons.history_rounded,
                  dense: true,
                  onTap: () => onHistory(word),
                  onLongPress: () => onRemoveHistory(word),
                ),
            ],
          ),
        const SizedBox(height: 24),
        Text('试试搜', style: theme.textTheme.titleMedium?.copyWith(fontSize: 15)),
        const SizedBox(height: 10),
        Wrap(
          spacing: KesongSpace.xs,
          runSpacing: KesongSpace.xs,
          children: <Widget>[
            for (final word in _kQuickSearches)
              KesongPillChip(
                label: word,
                selected: false,
                icon: Icons.north_west_rounded,
                dense: true,
                onTap: () => onQuickSearch(word),
              ),
          ],
        ),
        const SizedBox(height: 18),
        const LocalSearchHint(),
        const SizedBox(height: 14),
        Center(
          child: Column(
            children: <Widget>[
              const KesongMascot(pose: KesongMascotPose.search, size: 126),
              const SizedBox(height: 4),
              Text(
                '搜点什么，酥酥帮你找',
                style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DiscoveryCard extends StatelessWidget {
  const _DiscoveryCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.start,
    required this.end,
    required this.iconColor,
    required this.onTap,
    this.horizontal = false,
    this.mascot,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color start;
  final Color end;
  final Color iconColor;
  final VoidCallback onTap;
  final bool horizontal;
  final KesongMascotPose? mascot;

  Widget _iconBadge(KesongColors colors) {
    return Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: colors.surfaceAt(0.58),
      ),
      child: Icon(icon, size: 20, color: iconColor),
    );
  }

  Widget _arrowBadge(KesongColors colors) {
    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: colors.surfaceAt(0.5),
      ),
      child: Icon(Icons.arrow_outward_rounded, size: 16, color: colors.inkSoft),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final gradient = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: <Color>[start, end],
    );
    return KesongPressable(
      onTap: onTap,
      scale: 0.975,
      semanticLabel: '$title，$subtitle',
      child: KesongCard(
        padding: horizontal
            ? const EdgeInsets.symmetric(horizontal: 16, vertical: 12)
            : const EdgeInsets.all(16),
        gradient: gradient,
        border: false,
        clipBehavior: mascot != null ? Clip.antiAlias : Clip.none,
        child: mascot != null && !horizontal
            ? Stack(
                children: <Widget>[
                  Positioned(
                    right: -16,
                    bottom: -26,
                    child: IgnorePointer(
                      child: KesongMascot(pose: mascot!, size: 82),
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          _iconBadge(colors),
                          const Spacer(),
                          _arrowBadge(colors),
                        ],
                      ),
                      const Spacer(),
                      Padding(
                        // 右侧给探头的酥酥留出位置，副标题不再压到它身上。
                        padding: const EdgeInsets.only(right: 26),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              title,
                              style: theme.textTheme.titleMedium?.copyWith(
                                shadows: <Shadow>[
                                  Shadow(
                                    color: colors.bg.withValues(alpha: 0.85),
                                    blurRadius: 6,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 2),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                subtitle,
                                maxLines: 1,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: colors.ink,
                                  shadows: <Shadow>[
                                    Shadow(
                                      color: colors.bg.withValues(alpha: 0.9),
                                      blurRadius: 7,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              )
            : horizontal
            ? Row(
                children: <Widget>[
                  _iconBadge(colors),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(title, style: theme.textTheme.titleMedium),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.inkSoft,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _arrowBadge(colors),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      _iconBadge(colors),
                      const Spacer(),
                      _arrowBadge(colors),
                    ],
                  ),
                  const Spacer(),
                  Text(title, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.inkSoft,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

// MARK: - 搜索结果

class _SearchResults extends ConsumerWidget {
  const _SearchResults({
    super.key,
    required this.state,
    required this.onPlay,
    required this.onRetry,
    required this.onLoadMore,
  });

  final SearchState state;
  final ValueChanged<int> onPlay;
  final VoidCallback onRetry;
  final VoidCallback onLoadMore;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final registry = ref.watch(sourceRegistryProvider);
    final settings = ref.watch(appSettingsProvider);
    final okCount = state.states.where((item) => item.ok).length;
    final sourceText = state.source == null
        ? '$okCount 个源'
        : sourceDisplayName(registry, state.source!.id);
    final failed = state.states.where((item) => !item.ok).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 6),
          child: Row(
            children: <Widget>[
              Icon(Icons.search_rounded, size: 16, color: colors.accentInk),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '“${state.query}” · $sourceText · ${state.total} 首',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.inkSoft,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _SearchQualityPill(preference: settings.searchAuditionQuality),
            ],
          ),
        ),
        if (state.states.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 10),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final item in state.states) _SourceStatusPill(state: item),
              ],
            ),
          ),
        if (failed.isNotEmpty) ...<Widget>[
          _PartialFailureNotice(failed: failed, onRetry: onRetry),
          const SizedBox(height: 10),
        ],
        for (var i = 0; i < state.tracks.length; i++) ...<Widget>[
          _ResultTile(
            track: state.tracks[i],
            onTap: () => onPlay(i),
            qualityContext: TrackActionsQualityContext.search(
              queue: state.tracks,
              index: i,
            ),
          ),
          if (i < state.tracks.length - 1) const SizedBox(height: 8),
        ],
        const SizedBox(height: 14),
        _ResultsFooter(state: state, onLoadMore: onLoadMore),
      ],
    );
  }
}

class _SearchQualityPill extends ConsumerWidget {
  const _SearchQualityPill({required this.preference});

  /// null 表示跟随全局设置。
  final AudioQualityPreference? preference;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final selected = preference != null;
    final label = preference?.shortLabel ?? '跟随';
    return Semantics(
      button: true,
      label: '搜索播放音质：$label',
      child: KesongPressable(
        key: const Key('search-quality-entry'),
        haptic: false,
        scale: 0.95,
        onTap: () => showSearchQualitySheet(context),
        child: AnimatedContainer(
          duration: KesongMotion.fast,
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: selected ? colors.accentSoft : colors.surfaceAt(0.68),
            borderRadius: BorderRadius.circular(KesongRadius.pill),
            border: Border.all(
              color: selected
                  ? colors.accent.withValues(alpha: 0.38)
                  : colors.lineSoft,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                Icons.tune_rounded,
                size: 13,
                color: selected ? colors.accentInk : colors.muted,
              ),
              const SizedBox(width: 4),
              Text(
                '搜索音质 · $label',
                maxLines: 1,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: selected ? colors.accentInk : colors.inkSoft,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SourceStatusPill extends ConsumerWidget {
  const _SourceStatusPill({required this.state});

  final SourceSearchState state;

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
    return Tooltip(
      message: ok
          ? '$name · ${state.count} 条 · ${state.elapsedMs}ms'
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
              ok ? '$name ${state.count}' : '$name 未响应',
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

class _PartialFailureNotice extends ConsumerWidget {
  const _PartialFailureNotice({required this.failed, required this.onRetry});

  final List<SourceSearchState> failed;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final registry = ref.watch(sourceRegistryProvider);
    final names = failed
        .map((item) => sourceDisplayName(registry, item.source.id))
        .join('、');
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
      decoration: BoxDecoration(
        color: colors.warmStart.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(KesongRadius.md),
        border: Border.all(color: colors.warmEnd.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.wifi_off_rounded, size: 16, color: colors.accentInk),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '$names 没搜成，先显示其余音源的结果',
              style: theme.textTheme.bodySmall?.copyWith(color: colors.inkSoft),
            ),
          ),
          KesongPressable(
            key: const ValueKey<String>('search-partial-retry'),
            onTap: onRetry,
            semanticLabel: '重试搜索',
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: KesongTouch.minTarget,
                minHeight: KesongTouch.minTarget,
              ),
              child: Center(
                child: Text(
                  '重试',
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

class _ResultsLoading extends StatelessWidget {
  const _ResultsLoading({super.key, required this.query});

  final String query;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return Column(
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
                  valueColor: AlwaysStoppedAnimation<Color>(colors.accentInk),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '正在搜索“$query”…',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.inkSoft,
                  ),
                ),
              ),
            ],
          ),
        ),
        for (var i = 0; i < 4; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: KesongCard(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              child: Row(
                children: <Widget>[
                  const KesongSkeleton(
                    width: 52,
                    height: 52,
                    radius: KesongRadius.md,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        KesongSkeleton(width: i.isEven ? 150 : 112, height: 15),
                        const SizedBox(height: 8),
                        KesongSkeleton(width: i.isEven ? 96 : 140, height: 12),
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

class _SearchError extends ConsumerWidget {
  const _SearchError({
    super.key,
    required this.query,
    required this.source,
    required this.message,
    required this.onRetry,
    this.onShowAll,
  });

  final String query;
  final MusicSource? source;
  final String message;
  final VoidCallback onRetry;
  final VoidCallback? onShowAll;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = source == null
        ? '全部音源'
        : sourceDisplayName(ref.watch(sourceRegistryProvider), source!.id);
    return KesongCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: KesongStateView(
        compact: true,
        icon: Icons.wifi_off_rounded,
        mascot: KesongMascotPose.sad,
        title: '搜索没成功',
        message: '“$query” · $scope\n$message',
        actionLabel: '再试一次',
        actionIcon: Icons.refresh_rounded,
        onAction: onRetry,
        secondaryActionLabel: source == null || onShowAll == null
            ? null
            : '搜全部音源',
        secondaryActionIcon: Icons.layers_rounded,
        onSecondaryAction: source == null ? null : onShowAll,
      ),
    );
  }
}

class _SearchEmpty extends ConsumerWidget {
  const _SearchEmpty({
    required this.query,
    required this.source,
    required this.onReset,
    this.onShowAll,
  });

  final String query;
  final MusicSource? source;
  final VoidCallback onReset;
  final VoidCallback? onShowAll;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = source == null
        ? null
        : sourceDisplayName(ref.watch(sourceRegistryProvider), source!.id);
    return KesongCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: KesongStateView(
        compact: true,
        icon: Icons.search_off_rounded,
        mascot: KesongMascotPose.search,
        title: '没找到“$query”',
        message: scope == null
            ? '已启用的音源都没找到，换个关键词，或者只搜歌名、歌手名。'
            : '$scope 没找到，换个关键词，或者切到「全部」看看其他来源。',
        actionLabel: '换个关键词',
        actionIcon: Icons.refresh_rounded,
        onAction: onReset,
        secondaryActionLabel: source == null || onShowAll == null
            ? null
            : '搜全部音源',
        secondaryActionIcon: Icons.layers_rounded,
        onSecondaryAction: source == null ? null : onShowAll,
      ),
    );
  }
}

class _ResultTile extends StatelessWidget {
  const _ResultTile({
    required this.track,
    required this.onTap,
    required this.qualityContext,
  });

  final Track track;
  final VoidCallback onTap;
  final TrackActionsQualityContext qualityContext;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final extraSources = track.alts.length;
    return KesongCard(
      padding: EdgeInsets.zero,
      radius: KesongRadius.lg,
      child: KesongPressable(
        onTap: onTap,
        haptic: false,
        semanticLabel: '播放 ${track.title}，${track.artist}',
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: Row(
            children: <Widget>[
              Stack(
                children: <Widget>[
                  KesongCoverArt(
                    cover: track.cover,
                    size: 52,
                    radius: KesongRadius.md,
                  ),
                  Positioned(
                    right: 2,
                    bottom: 2,
                    child: Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: colors.surfaceAt(0.88),
                      ),
                      child: Icon(
                        Icons.play_arrow_rounded,
                        size: 15,
                        color: colors.accentInk,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (track.vip) ...<Widget>[
                          const SizedBox(width: 6),
                          const _Tag(label: 'VIP', highlight: true),
                        ],
                        if (track.quality == 'flac') ...<Widget>[
                          const SizedBox(width: 4),
                          const _Tag(label: '无损'),
                        ] else if (track.quality == '320k') ...<Widget>[
                          const SizedBox(width: 4),
                          const _Tag(label: 'HQ'),
                        ],
                        if (extraSources > 0) ...<Widget>[
                          const SizedBox(width: 4),
                          _Tag(label: '+$extraSources 源', highlight: true),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      <String>[
                        track.artist,
                        if ((track.album ?? '').isNotEmpty) track.album!,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _SourceBadge(source: track.source),
                  const SizedBox(height: 2),
                  TrackMoreButton(track: track, qualityContext: qualityContext),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SourceBadge extends ConsumerWidget {
  const _SourceBadge({required this.source});

  final MusicSource source;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final registry = ref.watch(sourceRegistryProvider);
    final base = sourceColor(registry, source.id);
    final label = sourceDisplayName(registry, source.id);
    final ink = dark ? Color.lerp(base, Colors.white, 0.45)! : base;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: base.withValues(alpha: dark ? 0.22 : 0.1),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: 9.5,
          height: 1.2,
          color: ink,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _ResultsFooter extends StatelessWidget {
  const _ResultsFooter({required this.state, required this.onLoadMore});

  final SearchState state;
  final VoidCallback onLoadMore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    if (state.loadingMore) {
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
    if (state.loadMoreError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            children: <Widget>[
              Text(
                '加载更多没成功：${state.loadMoreError}',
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
    if (state.hasMore) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: KesongPillChip(
            label: '加载更多',
            selected: false,
            icon: Icons.expand_more_rounded,
            dense: true,
            onTap: onLoadMore,
          ),
        ),
      );
    }
    if (state.page > 1) {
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

class _Tag extends StatelessWidget {
  const _Tag({required this.label, this.highlight = false});

  final String label;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: highlight ? colors.accentSoft : colors.surfaceSoft,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: highlight
              ? colors.accent.withValues(alpha: 0.4)
              : colors.lineSoft,
        ),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: 9.5,
          height: 1.2,
          color: highlight ? colors.accentInk : colors.inkSoft,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
