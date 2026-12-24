import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../player/data/aggregate_search.dart';
import '../player/data/kesong_http.dart';
import '../player/data/source_models.dart';
import '../player/models/track.dart';
import '../player/player_controller.dart';

const String kSearchHistoryKey = 'kesong.search.history.v1';
const int kSearchPageSize = 20;
const int kSearchHistoryLimit = 12;

enum SearchPhase { idle, loading, ready, error }

@immutable
class SearchState {
  const SearchState({
    this.query = '',
    this.source,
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
    this.history = const <String>[],
    this.historyLoaded = false,
  });

  static const Object _unset = Object();

  final String query;

  /// null 表示「全部」三个源一起搜；否则只搜指定源。
  final MusicSource? source;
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
  final List<String> history;
  final bool historyLoaded;

  bool get isIdle => phase == SearchPhase.idle;

  SearchState copyWith({
    String? query,
    Object? source = _unset,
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
    List<String>? history,
    bool? historyLoaded,
  }) {
    return SearchState(
      query: query ?? this.query,
      source: identical(source, _unset) ? this.source : source as MusicSource?,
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
    await _run(query, state.source);
  }

  Future<void> setSource(MusicSource? source) async {
    if (source == state.source) return;
    final query = state.query;
    if (query.isEmpty) {
      state = state.copyWith(source: source);
      return;
    }
    state = state.copyWith(source: source);
    await _run(query, source);
  }

  Future<void> retry() async {
    final query = state.query;
    if (query.isEmpty) return;
    await _run(query, state.source);
  }

  Future<void> _run(String query, MusicSource? source) async {
    final token = ++_token;
    state = state.copyWith(
      query: query,
      source: source,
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
    try {
      final result = await ref
          .read(musicCatalogProvider)
          .search(query, source: source, page: 1, pageSize: kSearchPageSize);
      if (token != _token) return;
      if (result.states.isEmpty) {
        state = state.copyWith(phase: SearchPhase.error, error: '没有可用的音源');
        return;
      }
      if (result.allFailed) {
        state = state.copyWith(
          phase: SearchPhase.error,
          states: result.states,
          error: _failureMessage(result),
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
      );
    } on KesongHttpException catch (error) {
      if (token != _token) return;
      state = state.copyWith(phase: SearchPhase.error, error: error.message);
    } on SourceException catch (error) {
      if (token != _token) return;
      state = state.copyWith(phase: SearchPhase.error, error: error.message);
    } catch (error) {
      if (token != _token) return;
      state = state.copyWith(phase: SearchPhase.error, error: '搜索失败：$error');
    }
  }

  Future<void> loadMore() async {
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
}

final searchControllerProvider =
    NotifierProvider<KesongSearchController, SearchState>(
      KesongSearchController.new,
    );
