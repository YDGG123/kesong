import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../player/data/aggregate_search.dart';
import '../player/data/kesong_http.dart';
import '../player/data/source_models.dart';
import '../player/models/search_playlist.dart';
import '../player/models/track.dart';
import '../player/player_controller.dart';

const String kSearchHistoryKey = 'kesong.search.history.v1';
const int kSearchPageSize = 20;
const int kPlaylistSearchPageSize = 12;
const int kSearchHistoryLimit = 12;

enum SearchPhase { idle, loading, ready, error }

/// 搜索结果二切：歌曲 / 歌单。
enum SearchKind { songs, playlists }

@immutable
class SearchState {
  const SearchState({
    this.query = '',
    this.source,
    this.kind = SearchKind.songs,
    this.phase = SearchPhase.idle,
    this.tracks = const <Track>[],
    this.states = const <SourceSearchState>[],
    this.total = 0,
    this.page = 1,
    this.elapsedMs = 0,
    this.loadingMore = false,
    this.hasMore = false,
    this.error,
    this.loadMoreError,
    this.songsCachedQuery,
    this.songsCachedSource,
    this.playlistPhase = SearchPhase.idle,
    this.playlists = const <SearchPlaylist>[],
    this.playlistStates = const <SourcePlaylistSearchState>[],
    this.playlistTotal = 0,
    this.playlistPage = 1,
    this.playlistElapsedMs = 0,
    this.playlistLoadingMore = false,
    this.playlistHasMore = false,
    this.playlistError,
    this.playlistLoadMoreError,
    this.playlistsCachedQuery,
    this.playlistsCachedSource,
    this.history = const <String>[],
    this.historyLoaded = false,
  });

  static const Object _unset = Object();

  final String query;

  /// null 表示「全部」三个源一起搜；否则只搜指定源。
  final MusicSource? source;
  final SearchKind kind;

  // ---------- 歌曲 tab ----------
  final SearchPhase phase;
  final List<Track> tracks;
  final List<SourceSearchState> states;
  final int total;
  final int page;
  final int elapsedMs;
  final bool loadingMore;
  final bool hasMore;
  final String? error;
  final String? loadMoreError;
  final String? songsCachedQuery;
  final MusicSource? songsCachedSource;

  // ---------- 歌单 tab ----------
  final SearchPhase playlistPhase;
  final List<SearchPlaylist> playlists;
  final List<SourcePlaylistSearchState> playlistStates;
  final int playlistTotal;
  final int playlistPage;
  final int playlistElapsedMs;
  final bool playlistLoadingMore;
  final bool playlistHasMore;
  final String? playlistError;
  final String? playlistLoadMoreError;
  final String? playlistsCachedQuery;
  final MusicSource? playlistsCachedSource;

  final List<String> history;
  final bool historyLoaded;

  bool get isIdle => phase == SearchPhase.idle;

  SearchPhase get activePhase =>
      kind == SearchKind.songs ? phase : playlistPhase;

  SearchState copyWith({
    String? query,
    Object? source = _unset,
    SearchKind? kind,
    SearchPhase? phase,
    List<Track>? tracks,
    List<SourceSearchState>? states,
    int? total,
    int? page,
    int? elapsedMs,
    bool? loadingMore,
    bool? hasMore,
    Object? error = _unset,
    Object? loadMoreError = _unset,
    Object? songsCachedQuery = _unset,
    Object? songsCachedSource = _unset,
    SearchPhase? playlistPhase,
    List<SearchPlaylist>? playlists,
    List<SourcePlaylistSearchState>? playlistStates,
    int? playlistTotal,
    int? playlistPage,
    int? playlistElapsedMs,
    bool? playlistLoadingMore,
    bool? playlistHasMore,
    Object? playlistError = _unset,
    Object? playlistLoadMoreError = _unset,
    Object? playlistsCachedQuery = _unset,
    Object? playlistsCachedSource = _unset,
    List<String>? history,
    bool? historyLoaded,
  }) {
    return SearchState(
      query: query ?? this.query,
      source: identical(source, _unset) ? this.source : source as MusicSource?,
      kind: kind ?? this.kind,
      phase: phase ?? this.phase,
      tracks: tracks ?? this.tracks,
      states: states ?? this.states,
      total: total ?? this.total,
      page: page ?? this.page,
      elapsedMs: elapsedMs ?? this.elapsedMs,
      loadingMore: loadingMore ?? this.loadingMore,
      hasMore: hasMore ?? this.hasMore,
      error: identical(error, _unset) ? this.error : error as String?,
      loadMoreError: identical(loadMoreError, _unset)
          ? this.loadMoreError
          : loadMoreError as String?,
      songsCachedQuery: identical(songsCachedQuery, _unset)
          ? this.songsCachedQuery
          : songsCachedQuery as String?,
      songsCachedSource: identical(songsCachedSource, _unset)
          ? this.songsCachedSource
          : songsCachedSource as MusicSource?,
      playlistPhase: playlistPhase ?? this.playlistPhase,
      playlists: playlists ?? this.playlists,
      playlistStates: playlistStates ?? this.playlistStates,
      playlistTotal: playlistTotal ?? this.playlistTotal,
      playlistPage: playlistPage ?? this.playlistPage,
      playlistElapsedMs: playlistElapsedMs ?? this.playlistElapsedMs,
      playlistLoadingMore: playlistLoadingMore ?? this.playlistLoadingMore,
      playlistHasMore: playlistHasMore ?? this.playlistHasMore,
      playlistError: identical(playlistError, _unset)
          ? this.playlistError
          : playlistError as String?,
      playlistLoadMoreError: identical(playlistLoadMoreError, _unset)
          ? this.playlistLoadMoreError
          : playlistLoadMoreError as String?,
      playlistsCachedQuery: identical(playlistsCachedQuery, _unset)
          ? this.playlistsCachedQuery
          : playlistsCachedQuery as String?,
      playlistsCachedSource: identical(playlistsCachedSource, _unset)
          ? this.playlistsCachedSource
          : playlistsCachedSource as MusicSource?,
      history: history ?? this.history,
      historyLoaded: historyLoaded ?? this.historyLoaded,
    );
  }
}

class KesongSearchController extends Notifier<SearchState> {
  int _token = 0;

  @override
  SearchState build() {
    unawaited(_restoreHistory());
    return const SearchState();
  }

  Future<void> _restoreHistory() async {
    final store = ref.read(keyValueStoreProvider);
    var parsed = const <String>[];
    try {
      final raw = await store.getString(kSearchHistoryKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          parsed = decoded
              .whereType<String>()
              .map((item) => item.trim())
              .where((item) => item.isNotEmpty)
              .take(kSearchHistoryLimit)
              .toList(growable: false);
        }
      }
    } catch (_) {
      parsed = const <String>[];
    }
    // 如果恢复期间用户已经搜过，不要把刚写入的新历史覆盖掉。
    if (state.history.isEmpty) {
      state = state.copyWith(history: parsed, historyLoaded: true);
    } else {
      final merged = <String>[...state.history];
      for (final word in parsed) {
        if (!merged.contains(word)) merged.add(word);
      }
      state = state.copyWith(
        history: List<String>.unmodifiable(merged.take(kSearchHistoryLimit)),
        historyLoaded: true,
      );
    }
  }

  Future<void> submit(String raw, {bool recordHistory = true}) async {
    final query = raw.trim();
    if (query.isEmpty) {
      clearQuery();
      return;
    }
    if (recordHistory) {
      await _remember(query);
    }
    await _run(query, state.source, kind: state.kind);
  }

  Future<void> setSource(MusicSource? source) async {
    if (source == state.source) return;
    final query = state.query;
    if (query.isEmpty) {
      state = state.copyWith(source: source);
      return;
    }
    await _run(query, source, kind: state.kind);
  }

  /// 切「歌曲 / 歌单」：当前关键词下已加载过的 tab 直接复原，没加载过的懒加载。
  Future<void> setKind(SearchKind kind) async {
    if (state.kind == kind) return;
    state = state.copyWith(kind: kind);
    final query = state.query;
    if (query.isEmpty) return;
    final source = state.source;
    if (kind == SearchKind.songs) {
      final cached =
          state.songsCachedQuery == query &&
          state.songsCachedSource == source &&
          state.phase != SearchPhase.idle;
      if (cached) return;
      final token = ++_token;
      state = state.copyWith(
        phase: SearchPhase.loading,
        tracks: const <Track>[],
        states: const <SourceSearchState>[],
        total: 0,
        page: 1,
        elapsedMs: 0,
        loadingMore: false,
        hasMore: false,
        error: null,
        loadMoreError: null,
      );
      await _fetchSongs(token, query, source);
    } else {
      final cached =
          state.playlistsCachedQuery == query &&
          state.playlistsCachedSource == source &&
          state.playlistPhase != SearchPhase.idle;
      if (cached) return;
      final token = ++_token;
      state = state.copyWith(
        playlistPhase: SearchPhase.loading,
        playlists: const <SearchPlaylist>[],
        playlistStates: const <SourcePlaylistSearchState>[],
        playlistTotal: 0,
        playlistPage: 1,
        playlistElapsedMs: 0,
        playlistLoadingMore: false,
        playlistHasMore: false,
        playlistError: null,
        playlistLoadMoreError: null,
      );
      await _fetchPlaylists(token, query, source);
    }
  }

  Future<void> retry() async {
    final query = state.query;
    if (query.isEmpty) return;
    await _reloadActive(query, state.source, state.kind);
  }

  /// 登录完或来源状态变化后，只重搜当前 tab，另一个 tab 的缓存保留。
  Future<void> retryActive() async {
    final query = state.query;
    if (query.isEmpty) return;
    await _reloadActive(query, state.source, state.kind);
  }

  Future<void> _reloadActive(
    String query,
    MusicSource? source,
    SearchKind kind,
  ) async {
    final token = ++_token;
    if (kind == SearchKind.songs) {
      state = state.copyWith(
        phase: SearchPhase.loading,
        tracks: const <Track>[],
        states: const <SourceSearchState>[],
        total: 0,
        page: 1,
        elapsedMs: 0,
        loadingMore: false,
        hasMore: false,
        error: null,
        loadMoreError: null,
      );
      await _fetchSongs(token, query, source);
    } else {
      state = state.copyWith(
        playlistPhase: SearchPhase.loading,
        playlists: const <SearchPlaylist>[],
        playlistStates: const <SourcePlaylistSearchState>[],
        playlistTotal: 0,
        playlistPage: 1,
        playlistElapsedMs: 0,
        playlistLoadingMore: false,
        playlistHasMore: false,
        playlistError: null,
        playlistLoadMoreError: null,
      );
      await _fetchPlaylists(token, query, source);
    }
  }

  /// 新关键词/新来源：两个 tab 都清空，只搜当前 tab，另一个等切过去再搜。
  Future<void> _run(
    String query,
    MusicSource? source, {
    required SearchKind kind,
  }) async {
    final token = ++_token;
    state = state.copyWith(
      query: query,
      source: source,
      kind: kind,
      phase: kind == SearchKind.songs ? SearchPhase.loading : SearchPhase.idle,
      tracks: const <Track>[],
      states: const <SourceSearchState>[],
      total: 0,
      page: 1,
      elapsedMs: 0,
      loadingMore: false,
      hasMore: false,
      error: null,
      loadMoreError: null,
      songsCachedQuery: null,
      songsCachedSource: null,
      playlistPhase: kind == SearchKind.playlists
          ? SearchPhase.loading
          : SearchPhase.idle,
      playlists: const <SearchPlaylist>[],
      playlistStates: const <SourcePlaylistSearchState>[],
      playlistTotal: 0,
      playlistPage: 1,
      playlistElapsedMs: 0,
      playlistLoadingMore: false,
      playlistHasMore: false,
      playlistError: null,
      playlistLoadMoreError: null,
      playlistsCachedQuery: null,
      playlistsCachedSource: null,
    );
    if (kind == SearchKind.songs) {
      await _fetchSongs(token, query, source);
    } else {
      await _fetchPlaylists(token, query, source);
    }
  }

  Future<void> _fetchSongs(int token, String query, MusicSource? source) async {
    try {
      final result = await ref
          .read(musicCatalogProvider)
          .search(query, source: source, page: 1, pageSize: kSearchPageSize);
      if (token != _token) return;
      if (result.states.isEmpty) {
        state = state.copyWith(
          phase: SearchPhase.error,
          error: '没有可用的音源',
          songsCachedQuery: query,
          songsCachedSource: source,
        );
        return;
      }
      if (result.allFailed) {
        state = state.copyWith(
          phase: SearchPhase.error,
          states: result.states,
          error: _failureMessage(result),
          songsCachedQuery: query,
          songsCachedSource: source,
        );
        return;
      }
      state = state.copyWith(
        phase: SearchPhase.ready,
        tracks: result.items,
        states: result.states,
        total: result.total,
        page: 1,
        elapsedMs: result.elapsedMs,
        hasMore:
            result.items.isNotEmpty &&
            result.hasMore(page: 1, pageSize: kSearchPageSize),
        songsCachedQuery: query,
        songsCachedSource: source,
      );
    } on KesongHttpException catch (error) {
      if (token != _token) return;
      state = state.copyWith(
        phase: SearchPhase.error,
        error: error.message,
        songsCachedQuery: query,
        songsCachedSource: source,
      );
    } on SourceException catch (error) {
      if (token != _token) return;
      state = state.copyWith(
        phase: SearchPhase.error,
        error: error.message,
        songsCachedQuery: query,
        songsCachedSource: source,
      );
    } catch (error) {
      if (token != _token) return;
      state = state.copyWith(
        phase: SearchPhase.error,
        error: '搜索失败：$error',
        songsCachedQuery: query,
        songsCachedSource: source,
      );
    }
  }

  Future<void> _fetchPlaylists(
    int token,
    String query,
    MusicSource? source,
  ) async {
    try {
      final result = await ref
          .read(musicCatalogProvider)
          .searchPlaylists(
            query,
            source: source,
            page: 1,
            pageSize: kPlaylistSearchPageSize,
          );
      if (token != _token) return;
      if (result.states.isEmpty) {
        state = state.copyWith(
          playlistPhase: SearchPhase.error,
          playlistError: '没有可用的音源',
          playlistsCachedQuery: query,
          playlistsCachedSource: source,
        );
        return;
      }
      if (result.allFailed) {
        state = state.copyWith(
          playlistPhase: SearchPhase.error,
          playlistStates: result.states,
          playlistError: _playlistFailureMessage(result),
          playlistsCachedQuery: query,
          playlistsCachedSource: source,
        );
        return;
      }
      state = state.copyWith(
        playlistPhase: SearchPhase.ready,
        playlists: result.items,
        playlistStates: result.states,
        playlistTotal: result.total,
        playlistPage: 1,
        playlistElapsedMs: result.elapsedMs,
        playlistHasMore:
            result.items.isNotEmpty &&
            result.hasMore(page: 1, pageSize: kPlaylistSearchPageSize),
        playlistsCachedQuery: query,
        playlistsCachedSource: source,
      );
    } on KesongHttpException catch (error) {
      if (token != _token) return;
      state = state.copyWith(
        playlistPhase: SearchPhase.error,
        playlistError: error.message,
        playlistsCachedQuery: query,
        playlistsCachedSource: source,
      );
    } on SourceException catch (error) {
      if (token != _token) return;
      state = state.copyWith(
        playlistPhase: SearchPhase.error,
        playlistError: error.message,
        playlistsCachedQuery: query,
        playlistsCachedSource: source,
      );
    } catch (error) {
      if (token != _token) return;
      state = state.copyWith(
        playlistPhase: SearchPhase.error,
        playlistError: '歌单搜索失败：$error',
        playlistsCachedQuery: query,
        playlistsCachedSource: source,
      );
    }
  }

  Future<void> loadMore() async {
    if (state.kind == SearchKind.playlists) {
      await _loadMorePlaylists();
      return;
    }
    if (state.phase != SearchPhase.ready ||
        state.loadingMore ||
        !state.hasMore ||
        state.query.isEmpty) {
      return;
    }
    final token = _token;
    final nextPage = state.page + 1;
    state = state.copyWith(loadingMore: true, loadMoreError: null);
    try {
      final result = await ref
          .read(musicCatalogProvider)
          .search(
            state.query,
            source: state.source,
            page: nextPage,
            pageSize: kSearchPageSize,
          );
      if (token != _token) return;
      if (result.allFailed) {
        state = state.copyWith(
          loadingMore: false,
          loadMoreError: _failureMessage(result),
        );
        return;
      }
      final seenKeys = state.tracks.map(mergeKey).toSet();
      final added = <Track>[];
      for (final track in result.items) {
        if (seenKeys.add(mergeKey(track))) added.add(track);
      }
      if (result.failed.isNotEmpty) {
        // 这一页有源失败：先收下成功源的新内容，但不推进页码，
        // 底部提示重试；重试会重新请求这一页，靠去重避免重复歌曲。
        state = state.copyWith(
          tracks: List<Track>.unmodifiable(<Track>[...state.tracks, ...added]),
          states: result.states,
          total: result.total,
          loadingMore: false,
          loadMoreError: _failureMessage(result),
          hasMore: true,
        );
        return;
      }
      // 整页都是重复项时直接收尾，避免无限加载。
      final keepGoing =
          added.isNotEmpty &&
          result.hasMore(page: nextPage, pageSize: kSearchPageSize) &&
          nextPage < 20;
      state = state.copyWith(
        tracks: List<Track>.unmodifiable(<Track>[...state.tracks, ...added]),
        states: result.states,
        total: result.total,
        page: nextPage,
        loadingMore: false,
        hasMore: keepGoing,
      );
    } on KesongHttpException catch (error) {
      if (token != _token) return;
      state = state.copyWith(loadingMore: false, loadMoreError: error.message);
    } on SourceException catch (error) {
      if (token != _token) return;
      state = state.copyWith(loadingMore: false, loadMoreError: error.message);
    } catch (error) {
      if (token != _token) return;
      state = state.copyWith(
        loadingMore: false,
        loadMoreError: '加载更多失败：$error',
      );
    }
  }

  Future<void> _loadMorePlaylists() async {
    if (state.playlistPhase != SearchPhase.ready ||
        state.playlistLoadingMore ||
        !state.playlistHasMore ||
        state.query.isEmpty) {
      return;
    }
    final token = _token;
    final nextPage = state.playlistPage + 1;
    state = state.copyWith(
      playlistLoadingMore: true,
      playlistLoadMoreError: null,
    );
    try {
      final result = await ref
          .read(musicCatalogProvider)
          .searchPlaylists(
            state.query,
            source: state.source,
            page: nextPage,
            pageSize: kPlaylistSearchPageSize,
          );
      if (token != _token) return;
      if (result.allFailed) {
        state = state.copyWith(
          playlistLoadingMore: false,
          playlistLoadMoreError: _playlistFailureMessage(result),
        );
        return;
      }
      // 同一平台翻页重复项要去掉；跨平台同 id 仍保留。
      final seenKeys = state.playlists.map((item) => item.key).toSet();
      final added = <SearchPlaylist>[];
      for (final playlist in result.items) {
        if (seenKeys.add(playlist.key)) added.add(playlist);
      }
      if (result.failed.isNotEmpty) {
        state = state.copyWith(
          playlists: List<SearchPlaylist>.unmodifiable(<SearchPlaylist>[
            ...state.playlists,
            ...added,
          ]),
          playlistStates: result.states,
          playlistTotal: result.total,
          playlistLoadingMore: false,
          playlistLoadMoreError: _playlistFailureMessage(result),
          playlistHasMore: true,
        );
        return;
      }
      final keepGoing =
          added.isNotEmpty &&
          result.hasMore(page: nextPage, pageSize: kPlaylistSearchPageSize) &&
          nextPage < 20;
      state = state.copyWith(
        playlists: List<SearchPlaylist>.unmodifiable(<SearchPlaylist>[
          ...state.playlists,
          ...added,
        ]),
        playlistStates: result.states,
        playlistTotal: result.total,
        playlistPage: nextPage,
        playlistLoadingMore: false,
        playlistHasMore: keepGoing,
      );
    } on KesongHttpException catch (error) {
      if (token != _token) return;
      state = state.copyWith(
        playlistLoadingMore: false,
        playlistLoadMoreError: error.message,
      );
    } on SourceException catch (error) {
      if (token != _token) return;
      state = state.copyWith(
        playlistLoadingMore: false,
        playlistLoadMoreError: error.message,
      );
    } catch (error) {
      if (token != _token) return;
      state = state.copyWith(
        playlistLoadingMore: false,
        playlistLoadMoreError: '加载更多失败：$error',
      );
    }
  }

  void clearQuery() {
    _token++;
    state = state.copyWith(
      query: '',
      phase: SearchPhase.idle,
      tracks: const <Track>[],
      states: const <SourceSearchState>[],
      total: 0,
      page: 1,
      elapsedMs: 0,
      loadingMore: false,
      hasMore: false,
      error: null,
      loadMoreError: null,
      songsCachedQuery: null,
      songsCachedSource: null,
      playlistPhase: SearchPhase.idle,
      playlists: const <SearchPlaylist>[],
      playlistStates: const <SourcePlaylistSearchState>[],
      playlistTotal: 0,
      playlistPage: 1,
      playlistElapsedMs: 0,
      playlistLoadingMore: false,
      playlistHasMore: false,
      playlistError: null,
      playlistLoadMoreError: null,
      playlistsCachedQuery: null,
      playlistsCachedSource: null,
    );
  }

  Future<void> _remember(String query) async {
    final next = <String>[
      query,
      ...state.history.where((item) => item != query),
    ].take(kSearchHistoryLimit).toList(growable: false);
    state = state.copyWith(history: List<String>.unmodifiable(next));
    await _saveHistory(next);
  }

  Future<void> removeHistory(String word) async {
    final next = state.history.where((item) => item != word).toList();
    state = state.copyWith(history: List<String>.unmodifiable(next));
    await _saveHistory(next);
  }

  Future<void> clearHistory() async {
    state = state.copyWith(history: const <String>[]);
    await ref.read(keyValueStoreProvider).remove(kSearchHistoryKey);
  }

  Future<void> _saveHistory(List<String> words) async {
    await ref
        .read(keyValueStoreProvider)
        .setString(kSearchHistoryKey, jsonEncode(words));
  }

  static String _failureMessage(AggregateSearchResult result) {
    final failed = result.failed;
    if (failed.isEmpty) return '搜索失败，请稍后重试';
    if (failed.length == 1) return failed.first.error ?? '搜索失败，请稍后重试';
    return failed
        .map((state) => '${state.source.label}：${state.error ?? '没搜成'}')
        .join('；');
  }

  static String _playlistFailureMessage(AggregatePlaylistSearchResult result) {
    final failed = result.failed;
    if (failed.isEmpty) return '歌单搜索失败，请稍后重试';
    if (failed.length == 1) return failed.first.error ?? '歌单搜索失败，请稍后重试';
    return failed
        .map((state) => '${state.source.label}：${state.error ?? '没搜成'}')
        .join('；');
  }
}

final searchControllerProvider =
    NotifierProvider<KesongSearchController, SearchState>(
      KesongSearchController.new,
    );
