import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/key_value_store.dart';
import '../player/data/prefs.dart';
import '../player/models/search_playlist.dart';
import '../player/models/track.dart';
import '../plugins/auth/plugin_account_manager.dart';
import '../plugins/capabilities/plugin_cloud_adapter.dart';
import 'active_account.dart';
import 'recommended_playlists_cache.dart';

/// 当前账号来源已登录且插件实现了 `recommendations@1.getRecommendedPlaylists`。
final recommendedPlaylistsSupportedProvider = Provider<bool>((ref) {
  final active = ref.watch(activeAccountProvider);
  if (!active.pluginReady || !active.state.isLoggedIn) return false;
  final sourceId = active.sourceId;
  final account = ref.watch(
    pluginAccountManagerProvider.select((state) => state.accounts[sourceId]),
  );
  if (account == null) return false;
  final gateway = ref.watch(pluginCloudGatewayProvider);
  return gateway.supports(
    sourceId,
    'recommendations@1',
    'getRecommendedPlaylists',
  );
});

@immutable
class RecommendedPlaylistsState {
  const RecommendedPlaylistsState({
    this.playlists = const <SearchPlaylist>[],
    this.loading = false,
    this.error,
    this.fromCache = false,
    this.cacheIsToday = false,
  });

  final List<SearchPlaylist> playlists;
  final bool loading;
  final String? error;

  /// 当前展示的是本机缓存（当天缓存命中或离线兜底旧缓存）。
  final bool fromCache;

  /// 当前缓存确实是今天拉取的结果；过期缓存兜底时为 false。
  final bool cacheIsToday;

  static const Object _unset = Object();

  RecommendedPlaylistsState copyWith({
    List<SearchPlaylist>? playlists,
    bool? loading,
    Object? error = _unset,
    bool? fromCache,
    bool? cacheIsToday,
  }) {
    return RecommendedPlaylistsState(
      playlists: playlists ?? this.playlists,
      loading: loading ?? this.loading,
      error: identical(error, _unset) ? this.error : error as String?,
      fromCache: fromCache ?? this.fromCache,
      cacheIsToday: cacheIsToday ?? this.cacheIsToday,
    );
  }
}

final recommendedPlaylistsControllerProvider =
    NotifierProvider<RecommendedPlaylistsController, RecommendedPlaylistsState>(
      RecommendedPlaylistsController.new,
    );

/// 发现页「推荐歌单」：跟随当前 active 账号加载官方个性化推荐歌单。
class RecommendedPlaylistsController
    extends Notifier<RecommendedPlaylistsState> {
  late KeyValueStore _store;
  String _loadedFor = '';
  String _sourceId = '';
  String _userId = '';

  @override
  RecommendedPlaylistsState build() {
    _store = ref.read(keyValueStoreProvider);
    final active = ref.watch(
      activeAccountProvider.select(
        (a) => (a.sourceId, a.pluginReady, a.state.isLoggedIn),
      ),
    );
    final supported = ref.watch(recommendedPlaylistsSupportedProvider);
    final userId = ref.watch(
      pluginAccountManagerProvider.select(
        (state) => state.accounts[active.$1]?.userId ?? '',
      ),
    );
    final key = supported && active.$3 && userId.isNotEmpty
        ? '${active.$1}|$userId'
        : '';
    if (key != _loadedFor) {
      _loadedFor = key;
      _sourceId = active.$1;
      _userId = userId;
      Future<void>.microtask(() async {
        if (!ref.mounted || _loadedFor != key) return;
        if (key.isEmpty) {
          state = const RecommendedPlaylistsState();
          return;
        }
        await _restoreCacheAndLoad(active.$1, userId, key);
      });
    }
    return RecommendedPlaylistsState(loading: key.isNotEmpty);
  }

  String _today() {
    final now = DateTime.now();
    final month = now.month.toString().padLeft(2, '0');
    final day = now.day.toString().padLeft(2, '0');
    return '${now.year}-$month-$day';
  }

  Future<void> _restoreCacheAndLoad(
    String sourceId,
    String userId,
    String key,
  ) async {
    var restored = false;
    try {
      final raw = await _store.getString(
        recommendedPlaylistsCacheKeyFor(sourceId),
      );
      if (raw != null && raw.trim().isNotEmpty) {
        final parsed = jsonDecode(raw);
        if (parsed is Map && parsed['userId'] == userId) {
          final itemsRaw = parsed['items'];
          final items = <SearchPlaylist>[];
          if (itemsRaw is List) {
            final source = MusicSource.fromId(sourceId);
            for (final rawItem in itemsRaw) {
              final playlist = SearchPlaylist.fromJson(rawItem, source: source);
              if (playlist != null) items.add(playlist);
            }
          }
          if (!ref.mounted || _loadedFor != key) return;
          final cachedToday = parsed['date'] == _today();
          if (cachedToday) {
            // 当天已经拉过：空结果也算命中，避免反复请求。
            state = RecommendedPlaylistsState(
              playlists: List<SearchPlaylist>.unmodifiable(items),
              fromCache: true,
              cacheIsToday: true,
            );
            return;
          }
          if (items.isNotEmpty) {
            // 过期缓存先兜底展示，随后静默刷新当天结果。
            state = RecommendedPlaylistsState(
              playlists: List<SearchPlaylist>.unmodifiable(items),
              fromCache: true,
            );
            restored = true;
          }
        }
      }
    } catch (_) {
      // 缓存损坏当作没有，重新向插件请求。
    }
    if (!ref.mounted || _loadedFor != key) return;
    if (!restored) state = const RecommendedPlaylistsState();
    await load(force: true);
  }

  Future<void> _saveCache(
    String sourceId,
    String userId,
    List<SearchPlaylist> items,
  ) async {
    try {
      await _store.setString(
        recommendedPlaylistsCacheKeyFor(sourceId),
        jsonEncode(<String, Object?>{
          'date': _today(),
          'userId': userId,
          'items': items.map((item) => item.toJson()).toList(),
        }),
      );
    } catch (_) {
      // 存不下不影响展示。
    }
  }

  /// 加载推荐歌单。当天缓存命中时由调用方跳过；[force] 用于手动刷新。
  Future<void> load({bool force = false}) async {
    if (!ref.mounted || !ref.read(recommendedPlaylistsSupportedProvider)) {
      return;
    }
    final sourceId = _sourceId;
    final userId = _userId;
    if (sourceId.isEmpty || userId.isEmpty) return;
    final key = '$sourceId|$userId';
    if (_loadedFor != key) return;
    if (state.loading) return;
    if (!force && state.playlists.isNotEmpty) return;
    state = state.copyWith(loading: true, error: null);
    try {
      final items = await ref
          .read(pluginCloudGatewayProvider)
          .getRecommendedPlaylists(sourceId);
      if (!ref.mounted || _loadedFor != key) return;
      state = RecommendedPlaylistsState(
        playlists: List<SearchPlaylist>.unmodifiable(items),
        loading: false,
        fromCache: false,
        cacheIsToday: false,
      );
      await _saveCache(sourceId, userId, items);
    } catch (error) {
      if (!ref.mounted || _loadedFor != key) return;
      final kept = state.playlists.isNotEmpty;
      state = state.copyWith(
        loading: false,
        error: '$error',
        fromCache: kept,
        cacheIsToday: kept && state.cacheIsToday,
      );
    }
  }

  /// 手动刷新（发现页「刷新」操作 / 错误重试）。
  Future<void> refresh() async {
    if (!ref.mounted || state.loading) return;
    await load(force: true);
  }
}
