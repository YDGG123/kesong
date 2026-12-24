import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../player/data/prefs.dart';
import '../player/models/song_match.dart';
import '../player/models/track.dart';
import '../plugins/auth/plugin_account_manager.dart';
import '../plugins/capabilities/plugin_cloud_adapter.dart';
import 'active_account.dart';
import 'plugin_account_cloud.dart';
import 'data/account_http.dart';
import 'models/account_models.dart';

/// 账号歌单详情页的排序方式。
enum CloudPlaylistSort {
  recent('收藏顺序'),
  title('歌名'),
  artist('歌手'),
  duration('时长');

  const CloudPlaylistSort(this.label);

  final String label;
}

/// 对云端歌单曲目排序。默认按收藏时间倒序（最新收藏在最上面），
List<Track> sortCloudPlaylistTracks(
  Iterable<Track> tracks,
  CloudPlaylistSort mode,
) {
  final indexed = tracks.indexed.toList();
  int byOriginal((int, Track) a, (int, Track) b) => a.$1.compareTo(b.$1);
  switch (mode) {
    case CloudPlaylistSort.recent:
      indexed.sort((a, b) {
        final at = a.$2.addedAt ?? 0;
        final bt = b.$2.addedAt ?? 0;
        final diff = bt.compareTo(at);
        return diff != 0 ? diff : byOriginal(a, b);
      });
    case CloudPlaylistSort.title:
      indexed.sort((a, b) {
        final diff = a.$2.title.toLowerCase().compareTo(
          b.$2.title.toLowerCase(),
        );
        if (diff != 0) return diff;
        final artist = a.$2.artist.toLowerCase().compareTo(
          b.$2.artist.toLowerCase(),
        );
        return artist != 0 ? artist : byOriginal(a, b);
      });
    case CloudPlaylistSort.artist:
      indexed.sort((a, b) {
        final diff = a.$2.artist.toLowerCase().compareTo(
          b.$2.artist.toLowerCase(),
        );
        if (diff != 0) return diff;
        final title = a.$2.title.toLowerCase().compareTo(
          b.$2.title.toLowerCase(),
        );
        return title != 0 ? title : byOriginal(a, b);
      });
    case CloudPlaylistSort.duration:
      indexed.sort((a, b) {
        final at = a.$2.duration ?? double.infinity;
        final bt = b.$2.duration ?? double.infinity;
        final diff = at.compareTo(bt);
        return diff != 0 ? diff : byOriginal(a, b);
      });
  }
  return List<Track>.unmodifiable(indexed.map((item) => item.$2));
}

@immutable
class CloudLibraryState {
  const CloudLibraryState({
    this.playlists = const <CloudPlaylist>[],
    this.listsLoading = false,
    this.listsError,
    this.listsFromCache = false,
    this.likedTracks = const <Track>[],
    this.likedLoading = false,
    this.likedError,
    this.likedFromCache = false,
    this.likingIds = const <String>{},
    this.dailyTracks = const <Track>[],
    this.dailyDate = '',
    this.dailyLoading = false,
    this.dailyError,
  });

  final List<CloudPlaylist> playlists;
  final bool listsLoading;
  final String? listsError;
  final bool listsFromCache;

  /// 账号云端「我喜欢」里的歌，用来渲染我的页收藏卡和播放页红心状态。
  final List<Track> likedTracks;
  final bool likedLoading;
  final String? likedError;
  final bool likedFromCache;

  /// 正在同步喜欢/取消喜欢的曲目 id，防止连点重复写云端。
  final Set<String> likingIds;

  final List<Track> dailyTracks;
  final String dailyDate;
  final bool dailyLoading;
  final String? dailyError;

  CloudPlaylist? get likedPlaylist {
    for (final playlist in playlists) {
      if (playlist.isLike) return playlist;
    }
    return null;
  }

  List<CloudPlaylist> get ownPlaylists => playlists
      .where((playlist) => playlist.isOwn && !playlist.isLike)
      .toList(growable: false);

  List<CloudPlaylist> get savedPlaylists => playlists
      .where((playlist) => !playlist.isOwn && !playlist.isLike)
      .toList(growable: false);

  int get likedCount =>
      likedTracks.isNotEmpty ? likedTracks.length : (likedPlaylist?.count ?? 0);

  bool isLikedTrack(Track track) {
    if (track.source == MusicSource.kugou) {
      final ref = track.ref.toLowerCase();
      if (ref.isEmpty) return false;
      return likedTracks.any((item) => item.ref.toLowerCase() == ref);
    }
    return likedTracks.any((item) => _sameSong(item, track));
  }

  CloudLibraryState copyWith({
    List<CloudPlaylist>? playlists,
    bool? listsLoading,
    Object? listsError = _unset,
    bool? listsFromCache,
    List<Track>? likedTracks,
    bool? likedLoading,
    Object? likedError = _unset,
    bool? likedFromCache,
    Set<String>? likingIds,
    List<Track>? dailyTracks,
    String? dailyDate,
    bool? dailyLoading,
    Object? dailyError = _unset,
  }) {
    return CloudLibraryState(
      playlists: playlists ?? this.playlists,
      listsLoading: listsLoading ?? this.listsLoading,
      listsError: identical(listsError, _unset)
          ? this.listsError
          : listsError as String?,
      listsFromCache: listsFromCache ?? this.listsFromCache,
      likedTracks: likedTracks ?? this.likedTracks,
      likedLoading: likedLoading ?? this.likedLoading,
      likedError: identical(likedError, _unset)
          ? this.likedError
          : likedError as String?,
      likedFromCache: likedFromCache ?? this.likedFromCache,
      likingIds: likingIds ?? this.likingIds,
      dailyTracks: dailyTracks ?? this.dailyTracks,
      dailyDate: dailyDate ?? this.dailyDate,
      dailyLoading: dailyLoading ?? this.dailyLoading,
      dailyError: identical(dailyError, _unset)
          ? this.dailyError
          : dailyError as String?,
    );
  }
}

const Object _unset = Object();

const String _listsCacheKey = 'kesong.cloud.lists.v1';
const String kCloudLikedCacheKey = 'kesong.cloud.liked.v1';
const String _dailyCacheKey = 'kesong.fm.daily.v1';

/// 每个账号来源各自一份缓存；酷狗沿用旧键兼容已有缓存。
String cloudListsCacheKeyFor(String sourceId) =>
    sourceId == kCloudAccountSourceId
    ? _listsCacheKey
    : '$_listsCacheKey.$sourceId';
String cloudLikedCacheKeyFor(String sourceId) =>
    sourceId == kCloudAccountSourceId
    ? kCloudLikedCacheKey
    : '$kCloudLikedCacheKey.$sourceId';
String _dailyCacheKeyFor(String sourceId) => sourceId == kCloudAccountSourceId
    ? _dailyCacheKey
    : '$_dailyCacheKey.$sourceId';

bool _sameSong(Track a, Track b) => sameTrack(a, b);

final cloudLibraryControllerProvider =
    NotifierProvider<CloudLibraryController, CloudLibraryState>(
      CloudLibraryController.new,
    );

/// 本次冷启动（进程）内已为「来源:用户」拉取过一次歌单封面的标记；
final _coverRefreshedSourcesProvider = Provider<Set<String>>(
  (ref) => <String>{},
);

/// 账号云端歌单、我喜欢与每日推荐：带本地缓存兜底，登录态变化时自动重新加载。
class CloudLibraryController extends Notifier<CloudLibraryState> {
  late KeyValueStore _store;
  String _loadedFor = '';
  String _dailyLoadedFor = '';

  bool get _usePlugin => ref.read(pluginCloudLibraryActiveProvider);

  bool _usePluginMutations() =>
      ref.read(pluginCloudLibraryActiveProvider) &&
      ref.read(pluginCloudMutationsActiveProvider);

  String get _activeSourceId => ref.read(activeAccountProvider).sourceId;

  String get _activeSourceLabel => ref.read(activeAccountProvider).sourceName;

  String _pluginUserIdFor(String sourceId) {
    return ref.read(pluginAccountManagerProvider).accounts[sourceId]?.userId ??
        '';
  }

  String _pluginUserId() => _pluginUserIdFor(_activeSourceId);

  bool _isCurrent(String sourceId, String userid) {
    if (!ref.mounted) return false;
    return _activeSourceId == sourceId && _pluginUserIdFor(sourceId) == userid;
  }

  @override
  CloudLibraryState build() {
    _store = ref.read(keyValueStoreProvider);
    // 只订阅「来源 + 登录态 + 用户 id」：token 续期或昵称/头像刷新也会产生新状态，
    // 若盯着整个账号状态重建，会把已加载的歌单/喜欢/推荐状态清空重来。
    final active = ref.watch(
      activeAccountProvider.select(
        (a) => (
          a.sourceId,
          a.pluginReady,
          a.state.isLoggedIn,
          a.state.session.userid,
        ),
      ),
    );
    final pluginMode = ref.watch(pluginCloudLibraryActiveProvider);
    final sourceId = active.$1;
    final pluginUser = active.$3 ? active.$4 : '';
    final key = pluginMode && pluginUser.isNotEmpty
        ? 'plugin:$sourceId:$pluginUser'
        : '';
    if (key != _loadedFor) {
      _loadedFor = key;
      Future<void>.microtask(() async {
        if (!ref.mounted || _loadedFor != key) return;
        state = const CloudLibraryState();
        _dailyLoadedFor = '';
        if (key.isNotEmpty) {
          await _restoreCacheAndLoad(sourceId, pluginUser, key);
        }
      });
    }
    return const CloudLibraryState();
  }

  String _today() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  Future<void> _restoreCacheAndLoad(
    String sourceId,
    String userid,
    String key,
  ) async {
    await _restoreListsCache(sourceId, userid, key);
    if (!ref.mounted || _loadedFor != key) return;
    await _restoreLikedCache(sourceId, userid, key);
    if (!ref.mounted || _loadedFor != key) return;
    await _restoreDailyCache(sourceId, key);
    if (!ref.mounted || _loadedFor != key) return;
    unawaited(refreshAll());
  }

  Future<void> _restoreListsCache(
    String sourceId,
    String userid,
    String key,
  ) async {
    try {
      final raw = await _store.getString(cloudListsCacheKeyFor(sourceId));
      if (raw == null || raw.isEmpty) return;
      final parsed = jsonDecode(raw);
      if (parsed is! Map || '${parsed['userid']}' != userid) return;
      final rows = parsed['list'];
      if (rows is! List) return;
      final cached = rows
          .map(CloudPlaylist.fromJson)
          .whereType<CloudPlaylist>()
          .toList();
      if (!ref.mounted || _loadedFor != key) return;
      if (cached.isNotEmpty && state.playlists.isEmpty) {
        state = state.copyWith(playlists: cached, listsFromCache: true);
      }
    } catch (_) {
      // 缓存坏了忽略。
    }
  }

  Future<void> _restoreLikedCache(
    String sourceId,
    String userid,
    String key,
  ) async {
    try {
      final raw = await _store.getString(cloudLikedCacheKeyFor(sourceId));
      if (raw == null || raw.isEmpty) return;
      final parsed = jsonDecode(raw);
      if (parsed is! Map || '${parsed['userid']}' != userid) return;
      final rows = parsed['tracks'];
      if (rows is! List) return;
      final cached = rows.map(Track.fromJson).whereType<Track>().toList();
      if (!ref.mounted || _loadedFor != key) return;
      if (cached.isNotEmpty && state.likedTracks.isEmpty) {
        state = state.copyWith(likedTracks: cached, likedFromCache: true);
      }
    } catch (_) {
      // 缓存坏了忽略。
    }
  }

  Future<void> _restoreDailyCache(String sourceId, String key) async {
    try {
      final raw = await _store.getString(_dailyCacheKeyFor(sourceId));
      if (raw == null || raw.isEmpty) return;
      final parsed = jsonDecode(raw);
      if (parsed is! Map || parsed['tracks'] is! List) return;
      final cached = (parsed['tracks'] as List)
          .map(Track.fromJson)
          .whereType<Track>()
          .toList();
      if (!ref.mounted || _loadedFor != key) return;
      if (cached.isNotEmpty && state.dailyTracks.isEmpty) {
        state = state.copyWith(
          dailyTracks: cached,
          dailyDate: parsed['date'] as String? ?? '',
        );
      }
    } catch (_) {
      // 忽略损坏缓存。
    }
  }

  Future<void> _persistLists(
    String sourceId,
    String userid,
    List<CloudPlaylist> rows,
  ) async {
    try {
      await _store.setString(
        cloudListsCacheKeyFor(sourceId),
        jsonEncode(<String, Object?>{
          'userid': userid,
          'at': DateTime.now().millisecondsSinceEpoch,
          'list': rows.map((item) => item.toJson()).toList(),
        }),
      );
    } catch (_) {
      // 存不下不影响展示。
    }
  }

  Future<void> _persistLiked(
    String sourceId,
    String userid,
    List<Track> tracks,
  ) async {
    try {
      await _store.setString(
        cloudLikedCacheKeyFor(sourceId),
        jsonEncode(<String, Object?>{
          'userid': userid,
          'at': DateTime.now().millisecondsSinceEpoch,
          'tracks': tracks.map((item) => item.toJson()).toList(),
        }),
      );
    } catch (_) {
      // 存不下不影响展示。
    }
  }

  Future<void> loadPlaylists({bool force = false}) async {
    if (!_usePlugin) return;
    final sourceId = _activeSourceId;
    final userid = _pluginUserIdFor(sourceId);
    if (userid.isEmpty) return;
    if (state.listsLoading) return;
    if (!force && state.playlists.isNotEmpty && state.listsError == null) {
      return;
    }
    state = state.copyWith(listsLoading: true, listsError: null);
    try {
      final rows = await ref
          .read(pluginCloudGatewayProvider)
          .getPlaylists(sourceId);
      if (!_isCurrent(sourceId, userid)) return;
      final previous = <String, CloudPlaylist>{
        for (final item in state.playlists) item.listid: item,
      };
      // 接口没给封面时沿用本地缓存里的封面，避免每次刷新先把封面抹掉。
      final merged = <CloudPlaylist>[
        for (final row in rows) _inheritCachedCover(row, previous[row.listid]),
      ];
      final coverKey = '$sourceId:$userid';
      final refreshed = ref.read(_coverRefreshedSourcesProvider);
      final coldStart = !refreshed.contains(coverKey);
      final coverTargets = <String>{
        for (final row in merged)
          if (row.count > 0 &&
              (coldStart ||
                  previous[row.listid] == null ||
                  previous[row.listid]!.count != row.count ||
                  (row.cover ?? '').trim().isEmpty))
            row.listid,
      };
      state = state.copyWith(
        playlists: List<CloudPlaylist>.unmodifiable(merged),
        listsLoading: false,
        listsError: null,
        listsFromCache: false,
      );
      await _persistLists(sourceId, userid, state.playlists);
      if (!_isCurrent(sourceId, userid)) return;
      refreshed.add(coverKey);
      if (coverTargets.isNotEmpty) {
        await _resolvePlaylistCovers(
          sourceId,
          userid,
          state.playlists,
          onlyListIds: coverTargets,
        );
      }
    } catch (error) {
      if (!_isCurrent(sourceId, userid)) return;
      state = state.copyWith(
        listsLoading: false,
        listsError: '$error',
        listsFromCache: state.playlists.isNotEmpty,
      );
    }
  }

  CloudPlaylist _inheritCachedCover(CloudPlaylist row, CloudPlaylist? cached) {
    if ((row.cover ?? '').trim().isNotEmpty) return row;
    final cachedCover = cached?.cover?.trim() ?? '';
    if (cachedCover.isEmpty) return row;
    return CloudPlaylist(
      listid: row.listid,
      gid: row.gid,
      name: row.name,
      count: row.count,
      cover: cachedCover,
      isOwn: row.isOwn,
      isLike: row.isLike,
    );
  }

  Future<void> _resolvePlaylistCovers(
    String sourceId,
    String userid,
    List<CloudPlaylist> rows, {
    Set<String>? onlyListIds,
  }) async {
    var changed = false;
    for (final list in rows) {
      if (!_isCurrent(sourceId, userid)) return;
      if (list.count <= 0 || list.isLike) continue;
      if (onlyListIds != null && !onlyListIds.contains(list.listid)) continue;
      try {
        final tracks =
            (await ref
                    .read(pluginCloudGatewayProvider)
                    .getPlaylistTracks(sourceId, list.listid, pageSize: 300))
                .tracks;
        if (!_isCurrent(sourceId, userid)) return;
        if (tracks.isEmpty) continue;
        final first = sortCloudPlaylistTracks(
          tracks,
          CloudPlaylistSort.recent,
        ).first;
        final cover = first.cover?.trim() ?? '';
        if (cover.isEmpty) continue;
        if (_setPlaylistCover(list.listid, cover)) changed = true;
      } catch (_) {
        // 单个歌单取不到歌时保留缓存里的封面，不阻塞其他歌单。
      }
    }
    if (changed && _isCurrent(sourceId, userid)) {
      await _persistLists(sourceId, userid, state.playlists);
    }
  }

  CloudPlaylist? _playlistById(String listid) {
    for (final item in state.playlists) {
      if (item.listid == listid) return item;
    }
    return null;
  }

  bool _setPlaylistCover(String listid, String? cover) {
    final normalized = cover?.trim() ?? '';
    final current = _playlistById(listid);
    if (current == null || (current.cover ?? '') == normalized) return false;
    final next = state.playlists
        .map((item) {
          if (item.listid != listid) return item;
          return CloudPlaylist(
            listid: item.listid,
            gid: item.gid,
            name: item.name,
            count: item.count,
            cover: normalized.isEmpty ? null : normalized,
            isOwn: item.isOwn,
            isLike: item.isLike,
          );
        })
        .toList(growable: false);
    state = state.copyWith(playlists: List<CloudPlaylist>.unmodifiable(next));
    return true;
  }

  Future<void> loadLiked({bool force = false}) async {
    if (!_usePlugin) return;
    final sourceId = _activeSourceId;
    final userid = _pluginUserIdFor(sourceId);
    if (userid.isEmpty) return;
    if (state.likedLoading) return;
    if (!force && state.likedTracks.isNotEmpty && state.likedError == null) {
      return;
    }
    final liked = state.likedPlaylist;
    state = state.copyWith(likedLoading: true, likedError: null);
    try {
      final rows =
          (await ref
                  .read(pluginCloudGatewayProvider)
                  .getLikedSongs(sourceId, pageSize: 300))
              .tracks;
      if (!_isCurrent(sourceId, userid)) return;
      final sorted = sortCloudPlaylistTracks(rows, CloudPlaylistSort.recent);
      state = state.copyWith(
        likedTracks: sorted,
        likedLoading: false,
        likedError: null,
        likedFromCache: false,
      );
      await _persistLiked(sourceId, userid, sorted);
      if (!_isCurrent(sourceId, userid)) return;
      if (sorted.isNotEmpty && liked != null) {
        final cover = sorted.first.cover?.trim() ?? '';
        if (cover.isNotEmpty && _setPlaylistCover(liked.listid, cover)) {
          await _persistLists(sourceId, userid, state.playlists);
        }
      }
    } catch (error) {
      if (!_isCurrent(sourceId, userid)) return;
      state = state.copyWith(
        likedLoading: false,
        likedError: '$error',
        likedFromCache: state.likedTracks.isNotEmpty,
      );
    }
  }

  Future<List<Track>> fetchPlaylistTracks(CloudPlaylist list) async {
    final sourceId = _activeSourceId;
    final userid = _pluginUserIdFor(sourceId);
    final rows =
        (await ref
                .read(pluginCloudGatewayProvider)
                .getPlaylistTracks(sourceId, list.listid, pageSize: 300))
            .tracks;
    final sorted = sortCloudPlaylistTracks(rows, CloudPlaylistSort.recent);
    if (_isCurrent(sourceId, userid) && sorted.isNotEmpty) {
      final cover = sorted.first.cover?.trim() ?? '';
      if (cover.isNotEmpty && _setPlaylistCover(list.listid, cover)) {
        if (userid.isNotEmpty) {
          await _persistLists(sourceId, userid, state.playlists);
        }
      }
    }
    return sorted;
  }

  Future<void> loadDaily({bool force = false}) async {
    if (!ref.read(pluginCloudRecommendationsActiveProvider)) return;
    final sourceId = _activeSourceId;
    final userid = _pluginUserIdFor(sourceId);
    if (userid.isEmpty) return;
    final day = _today();
    if (!force &&
        state.dailyTracks.isNotEmpty &&
        state.dailyDate == day &&
        state.dailyError == null) {
      return;
    }
    if (state.dailyLoading) return;
    state = state.copyWith(dailyLoading: true, dailyError: null);
    try {
      final tracks = await ref
          .read(pluginCloudGatewayProvider)
          .getDailySongs(sourceId);
      if (!_isCurrent(sourceId, userid)) return;
      if (tracks.isEmpty) {
        throw const FormatException('接口没给歌');
      }
      state = state.copyWith(
        dailyTracks: tracks,
        dailyDate: day,
        dailyLoading: false,
        dailyError: null,
      );
      _dailyLoadedFor = day;
      try {
        await _store.setString(
          _dailyCacheKeyFor(sourceId),
          jsonEncode(<String, Object?>{
            'date': day,
            'tracks': tracks.map((item) => item.toJson()).toList(),
          }),
        );
      } catch (_) {
        // 忽略。
      }
    } catch (error) {
      if (!_isCurrent(sourceId, userid)) return;
      state = state.copyWith(dailyLoading: false, dailyError: '$error');
    }
  }

  Future<void> refreshAll() async {
    await loadPlaylists(force: true);
    if (!ref.mounted) return;
    await Future.wait(<Future<void>>[
      loadLiked(force: true),
      loadDaily(force: true),
    ]);
  }

  // MARK: - 账号收藏与歌单写入

  void _updatePlaylistCount(
    String listid,
    int count, {
    String? cover,
    bool setCover = false,
  }) {
    final next = state.playlists
        .map((item) {
          if (item.listid != listid) return item;
          final nextCover = setCover
              ? (cover?.trim().isEmpty ?? true ? null : cover!.trim())
              : item.cover;
          return CloudPlaylist(
            listid: item.listid,
            gid: item.gid,
            name: item.name,
            count: count,
            cover: nextCover,
            isOwn: item.isOwn,
            isLike: item.isLike,
          );
        })
        .toList(growable: false);
    state = state.copyWith(playlists: List<CloudPlaylist>.unmodifiable(next));
  }

  Future<bool> _toggleLikePlugin(Track track) async {
    if (state.likingIds.contains(track.id)) return state.isLikedTrack(track);
    final wasLiked = state.isLikedTrack(track);
    state = state.copyWith(
      likingIds: Set<String>.unmodifiable(<String>{
        ...state.likingIds,
        track.id,
      }),
    );
    final sourceId = _activeSourceId;
    final userid = _pluginUserIdFor(sourceId);
    try {
      final gateway = ref.read(pluginCloudGatewayProvider);
      final outcome = await gateway.likeSong(sourceId, track, !wasLiked);
      if (!_isCurrent(sourceId, userid)) return !wasLiked;
      final nowLiked = !wasLiked;
      final nextLiked = List<Track>.of(state.likedTracks);
      if (nowLiked) {
        final added = outcome.track ?? track;
        if (!nextLiked.any((item) => _sameSong(item, added))) {
          nextLiked.insert(0, added);
        }
      } else {
        nextLiked.removeWhere((item) => _sameSong(item, track));
        nextLiked.removeWhere(
          (item) => item.ref.toLowerCase() == track.ref.toLowerCase(),
        );
      }
      final nextBusy = Set<String>.of(state.likingIds)..remove(track.id);
      state = state.copyWith(
        likedTracks: List<Track>.unmodifiable(nextLiked),
        likingIds: Set<String>.unmodifiable(nextBusy),
        likedError: null,
      );
      final liked = state.likedPlaylist;
      if (liked != null) {
        final likedCover = nextLiked.isEmpty
            ? null
            : nextLiked.first.cover?.trim();
        _updatePlaylistCount(
          liked.listid,
          nextLiked.length,
          cover: likedCover,
          setCover: true,
        );
      }
      if (userid.isNotEmpty) {
        await _persistLiked(sourceId, userid, nextLiked);
        await _persistLists(sourceId, userid, state.playlists);
      }
      return nowLiked;
    } catch (error) {
      if (_isCurrent(sourceId, userid)) {
        final nextBusy = Set<String>.of(state.likingIds)..remove(track.id);
        state = state.copyWith(
          likingIds: Set<String>.unmodifiable(nextBusy),
          likedError: '$error',
        );
      }
      rethrow;
    }
  }

  /// 切换当前曲目在账号「我喜欢」里的状态，返回切换后是否为喜欢。
  Future<bool> toggleLike(Track track) async {
    final label = _activeSourceLabel;
    if (_pluginUserId().isEmpty) {
      throw AccountHttpException('先登录$label账号再收藏');
    }
    if (!_usePluginMutations()) {
      throw AccountHttpException('当前$label插件不支持收藏');
    }
    return _toggleLikePlugin(track);
  }

  Future<bool> _addTrackToPlaylistPlugin(
    Track track,
    CloudPlaylist playlist,
  ) async {
    if (state.likingIds.contains(track.id)) return false;
    state = state.copyWith(
      likingIds: Set<String>.unmodifiable(<String>{
        ...state.likingIds,
        track.id,
      }),
    );
    final sourceId = _activeSourceId;
    final userid = _pluginUserIdFor(sourceId);
    try {
      final outcome = await ref
          .read(pluginCloudGatewayProvider)
          .addSongToPlaylist(sourceId, playlist.listid, track);
      if (!_isCurrent(sourceId, userid)) return outcome.changed ?? true;
      final added = outcome.changed ?? true;
      final nextBusy = Set<String>.of(state.likingIds)..remove(track.id);
      if (added) {
        final matched = outcome.track ?? track;
        final newCover = matched.cover?.trim().isNotEmpty == true
            ? matched.cover
            : playlist.cover;
        final nextLists = state.playlists
            .map((item) {
              if (item.listid != playlist.listid) return item;
              return CloudPlaylist(
                listid: item.listid,
                gid: item.gid,
                name: item.name,
                count: item.count + 1,
                cover: newCover,
                isOwn: item.isOwn,
                isLike: item.isLike,
              );
            })
            .toList(growable: false);
        state = state.copyWith(
          playlists: List<CloudPlaylist>.unmodifiable(nextLists),
          likingIds: Set<String>.unmodifiable(nextBusy),
        );
        if (userid.isNotEmpty) {
          await _persistLists(sourceId, userid, nextLists);
        }
      } else {
        state = state.copyWith(likingIds: Set<String>.unmodifiable(nextBusy));
      }
      return added;
    } catch (error) {
      if (_isCurrent(sourceId, userid)) {
        final nextBusy = Set<String>.of(state.likingIds)..remove(track.id);
        state = state.copyWith(likingIds: Set<String>.unmodifiable(nextBusy));
      }
      rethrow;
    }
  }

  /// 把一首歌加入账号歌单（或喜欢你歌单）；已存在返回 false。
  Future<bool> addTrackToPlaylist(Track track, CloudPlaylist playlist) async {
    final label = _activeSourceLabel;
    if (_pluginUserId().isEmpty) {
      throw AccountHttpException('先登录$label账号再加入歌单');
    }
    if (!_usePluginMutations()) {
      throw AccountHttpException('当前$label插件不支持账号写入');
    }
    if (playlist.isLike) {
      if (state.isLikedTrack(track)) return false;
      await toggleLike(track);
      return true;
    }
    return _addTrackToPlaylistPlugin(track, playlist);
  }

  Future<CloudPlaylist> createPlaylist(String rawName) async {
    final name = rawName.trim();
    if (name.isEmpty) {
      throw const AccountHttpException('歌单名不能为空');
    }
    final label = _activeSourceLabel;
    final sourceId = _activeSourceId;
    final userid = _pluginUserIdFor(sourceId);
    if (userid.isEmpty) {
      throw AccountHttpException('先登录$label账号再新建歌单');
    }
    if (!_usePluginMutations()) {
      throw AccountHttpException('当前$label插件不支持账号写入');
    }
    final created = await ref
        .read(pluginCloudGatewayProvider)
        .createPlaylist(sourceId, name);
    if (!_isCurrent(sourceId, userid)) return created;
    final liked = state.likedPlaylist;
    final others = state.playlists.where(
      (item) => !item.isLike && item.listid != created.listid,
    );
    final next = <CloudPlaylist>[?liked, created, ...others];
    state = state.copyWith(playlists: List<CloudPlaylist>.unmodifiable(next));
    await _persistLists(sourceId, userid, next);
    return created;
  }

  /// 供测试/调试：当前是否已为当天加载过。
  bool get dailyLoadedForToday => _dailyLoadedFor == _today();
}
