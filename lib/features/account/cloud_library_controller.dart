import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../player/data/prefs.dart';
import '../player/models/song_match.dart';
import '../player/models/track.dart';
import '../player/player_controller.dart' show kugouClientProvider;
import 'account_controller.dart';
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

/// 对云端歌单曲目排序。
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

const String _listsCacheKey = 'mo.cloud.lists.v1';
const String kCloudLikedCacheKey = 'mo.cloud.liked.v1';
const String _dailyCacheKey = 'mo.fm.daily.v1';

String _normTitle(String input) => normSongTitle(input);

String _normArtist(String input) => normSongArtist(input);

bool _sameSong(Track a, Track b) => sameTrack(a, b);

final cloudLibraryControllerProvider =
    NotifierProvider<CloudLibraryController, CloudLibraryState>(
      CloudLibraryController.new,
    );

/// 账号云端歌单、我喜欢与每日推荐：带本地缓存兜底，登录态变化时自动重新加载。
class CloudLibraryController extends Notifier<CloudLibraryState> {
  late KeyValueStore _store;
  String _loadedFor = '';
  String _dailyLoadedFor = '';

  @override
  CloudLibraryState build() {
    _store = ref.read(keyValueStoreProvider);
    // 只订阅登录用户 id：token 续期或昵称/头像刷新也会产生新会话对象。
    final key = ref.watch(
      accountControllerProvider.select(
        (s) => s.session.isLoggedIn ? s.session.userid : '',
      ),
    );
    if (key != _loadedFor) {
      _loadedFor = key;
      if (key.isNotEmpty) {
        unawaited(
          _restoreCacheAndLoad(ref.read(accountControllerProvider).session),
        );
      } else {
        Future<void>.microtask(() {
          state = const CloudLibraryState();
          _dailyLoadedFor = '';
        });
      }
    }
    return const CloudLibraryState();
  }

  String _today() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  Future<void> _restoreCacheAndLoad(AccountSession session) async {
    await _restoreListsCache(session.userid);
    if (!ref.mounted) return;
    await _restoreLikedCache(session.userid);
    if (!ref.mounted) return;
    await _restoreDailyCache();
    if (!ref.mounted) return;
    unawaited(refreshAll());
  }

  Future<void> _restoreListsCache(String userid) async {
    try {
      final raw = await _store.getString(_listsCacheKey);
      if (raw == null || raw.isEmpty) return;
      final parsed = jsonDecode(raw);
      if (parsed is! Map || '${parsed['userid']}' != userid) return;
      final rows = parsed['list'];
      if (rows is! List) return;
      final cached = rows
          .map(CloudPlaylist.fromJson)
          .whereType<CloudPlaylist>()
          .toList();
      if (cached.isNotEmpty && state.playlists.isEmpty) {
        state = state.copyWith(playlists: cached, listsFromCache: true);
      }
    } catch (_) {
      // 缓存坏了忽略。
    }
  }

  Future<void> _restoreLikedCache(String userid) async {
    try {
      final raw = await _store.getString(kCloudLikedCacheKey);
      if (raw == null || raw.isEmpty) return;
      final parsed = jsonDecode(raw);
      if (parsed is! Map || '${parsed['userid']}' != userid) return;
      final rows = parsed['tracks'];
      if (rows is! List) return;
      final cached = rows.map(Track.fromJson).whereType<Track>().toList();
      if (cached.isNotEmpty && state.likedTracks.isEmpty) {
        state = state.copyWith(likedTracks: cached, likedFromCache: true);
      }
    } catch (_) {
      // 缓存坏了忽略。
    }
  }

  Future<void> _restoreDailyCache() async {
    try {
      final raw = await _store.getString(_dailyCacheKey);
      if (raw == null || raw.isEmpty) return;
      final parsed = jsonDecode(raw);
      if (parsed is! Map || parsed['tracks'] is! List) return;
      final cached = (parsed['tracks'] as List)
          .map(Track.fromJson)
          .whereType<Track>()
          .toList();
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

  Future<void> _persistLists(String userid, List<CloudPlaylist> rows) async {
    try {
      await _store.setString(
        _listsCacheKey,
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

  Future<void> _persistLiked(String userid, List<Track> tracks) async {
    try {
      await _store.setString(
        kCloudLikedCacheKey,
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
    final account = ref.read(accountControllerProvider);
    if (!account.isLoggedIn) return;
    if (state.listsLoading) return;
    if (!force && state.playlists.isNotEmpty && state.listsError == null) {
      return;
    }
    state = state.copyWith(listsLoading: true, listsError: null);
    try {
      final repository = ref.read(accountRepositoryProvider);
      final rows = await repository.withAuth(
        (token, userid) => repository.api.fetchCloudPlaylists(token, userid),
      );
      if (!ref.mounted) return;
      state = state.copyWith(
        playlists: rows,
        listsLoading: false,
        listsError: null,
        listsFromCache: false,
      );
      await _persistLists(account.session.userid, rows);
      await _resolvePlaylistCovers(account.session.userid, rows);
    } catch (error) {
      if (!ref.mounted) return;
      state = state.copyWith(
        listsLoading: false,
        listsError: '$error',
        listsFromCache: state.playlists.isNotEmpty,
      );
    }
  }

  Future<void> _resolvePlaylistCovers(
    String userid,
    List<CloudPlaylist> rows,
  ) async {
    final repository = ref.read(accountRepositoryProvider);
    var changed = false;
    for (final list in rows) {
      if (!ref.mounted) return;
      if (list.count <= 0) continue;
      try {
        final tracks = await repository.withAuth(
          (token, uid) =>
              repository.api.fetchCloudTracks(token, uid, list, pageSize: 300),
        );
        if (!ref.mounted) return;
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
    if (changed && ref.mounted) {
      await _persistLists(userid, state.playlists);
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
    final account = ref.read(accountControllerProvider);
    if (!account.isLoggedIn) return;
    if (state.likedLoading) return;
    if (!force && state.likedTracks.isNotEmpty && state.likedError == null) {
      return;
    }
    final liked = state.likedPlaylist;
    if (liked == null) return;
    state = state.copyWith(likedLoading: true, likedError: null);
    try {
      final repository = ref.read(accountRepositoryProvider);
      final rows = await repository.withAuth(
        (token, userid) => repository.api.fetchCloudTracks(
          token,
          userid,
          liked,
          pageSize: 300,
        ),
      );
      if (!ref.mounted) return;
      final sorted = sortCloudPlaylistTracks(rows, CloudPlaylistSort.recent);
      state = state.copyWith(
        likedTracks: sorted,
        likedLoading: false,
        likedError: null,
        likedFromCache: false,
      );
      await _persistLiked(account.session.userid, sorted);
      if (sorted.isNotEmpty) {
        final cover = sorted.first.cover?.trim() ?? '';
        if (cover.isNotEmpty && _setPlaylistCover(liked.listid, cover)) {
          await _persistLists(account.session.userid, state.playlists);
        }
      }
    } catch (error) {
      if (!ref.mounted) return;
      state = state.copyWith(
        likedLoading: false,
        likedError: '$error',
        likedFromCache: state.likedTracks.isNotEmpty,
      );
    }
  }

  Future<List<Track>> fetchPlaylistTracks(CloudPlaylist list) async {
    final repository = ref.read(accountRepositoryProvider);
    final rows = await repository.withAuth(
      (token, userid) =>
          repository.api.fetchCloudTracks(token, userid, list, pageSize: 300),
    );
    final sorted = sortCloudPlaylistTracks(rows, CloudPlaylistSort.recent);
    if (ref.mounted && sorted.isNotEmpty) {
      final cover = sorted.first.cover?.trim() ?? '';
      if (cover.isNotEmpty && _setPlaylistCover(list.listid, cover)) {
        final account = ref.read(accountControllerProvider);
        if (account.isLoggedIn) {
          await _persistLists(account.session.userid, state.playlists);
        }
      }
    }
    return sorted;
  }

  Future<void> loadDaily({bool force = false}) async {
    final account = ref.read(accountControllerProvider);
    if (!account.isLoggedIn) return;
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
      final repository = ref.read(accountRepositoryProvider);
      final tracks = await repository.withAuth(
        (token, userid) => repository.api.fetchDailyRecommend(token, userid),
      );
      if (!ref.mounted) return;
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
          _dailyCacheKey,
          jsonEncode(<String, Object?>{
            'date': day,
            'tracks': tracks.map((item) => item.toJson()).toList(),
          }),
        );
      } catch (_) {
        // 忽略。
      }
    } catch (error) {
      if (!ref.mounted) return;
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

  Future<Track?> _matchKugouTrack(Track track) async {
    if (track.source == MusicSource.kugou && track.ref.isNotEmpty) return track;
    final keyword = '${track.title} ${track.artist}'.trim();
    if (keyword.isEmpty) return null;
    final result = await ref
        .read(kugouClientProvider)
        .search(keyword, pageSize: 15);
    final wantTitle = _normTitle(track.title);
    final wantArtist = _normArtist(track.artist);
    Track? best;
    var bestScore = -1;
    for (final item in result.tracks) {
      if (item.ref.isEmpty) continue;
      final itemTitle = _normTitle(item.title);
      final titleHit = itemTitle == wantTitle;
      final artistHit =
          wantArtist.isNotEmpty &&
          _normArtist(item.artist).contains(wantArtist);
      if (!titleHit && !(artistHit && itemTitle.contains(wantTitle))) {
        continue;
      }
      final score = (titleHit ? 2 : 0) + (artistHit ? 1 : 0);
      if (score > bestScore) {
        bestScore = score;
        best = item;
      }
    }
    return best;
  }

  Future<CloudPlaylist?> _ensureLikedPlaylist() async {
    var liked = state.likedPlaylist;
    if (liked != null) return liked;
    await loadPlaylists(force: true);
    if (!ref.mounted) return null;
    liked = state.likedPlaylist;
    return liked;
  }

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

  /// 切换当前曲目在账号「我喜欢」里的状态，返回切换后是否为喜欢。
  Future<bool> toggleLike(Track track) async {
    final account = ref.read(accountControllerProvider);
    if (!account.isLoggedIn) {
      throw const AccountHttpException('先登录酷狗账号再收藏');
    }
    if (state.likingIds.contains(track.id)) return state.isLikedTrack(track);
    final liked = await _ensureLikedPlaylist();
    if (!ref.mounted) return state.isLikedTrack(track);
    if (liked == null) {
      throw const AccountHttpException('账号里没找到「我喜欢」歌单');
    }
    final wasLiked = state.isLikedTrack(track);
    state = state.copyWith(
      likingIds: Set<String>.unmodifiable(<String>{
        ...state.likingIds,
        track.id,
      }),
    );
    try {
      final repository = ref.read(accountRepositoryProvider);
      final outcome = await repository.withAuth((token, userid) async {
        final api = repository.api;
        if (wasLiked) {
          final rows = await api.fetchCloudTracks(
            token,
            userid,
            liked,
            pageSize: 300,
          );
          Track? row;
          for (final item in rows) {
            if (_sameSong(item, track)) {
              row = item;
              break;
            }
          }
          final fileid = row?.cloudFileid;
          if (fileid == null || fileid.isEmpty) {
            throw const AccountHttpException('云端没找到这首歌，刷新后再试');
          }
          await api.removeSongsFromCloudList(
            token,
            userid,
            liked.listid,
            <String>[fileid],
          );
          return <String, Object?>{'liked': false, 'track': null};
        }
        final kugou = await _matchKugouTrack(track);
        if (kugou == null) {
          throw const AccountHttpException('酷狗里没找到同款，换一首试试');
        }
        await api.addSongsToCloudList(
          token,
          userid,
          liked.listid,
          <CloudUploadSong>[
            CloudUploadSong(
              name: '${kugou.title} - ${kugou.artist}'.trim(),
              hash: kugou.ref,
              mixsongid: kugou.cloudAudioId,
            ),
          ],
        );
        return <String, Object?>{'liked': true, 'track': kugou};
      });
      if (!ref.mounted) return outcome['liked'] == true;
      final nowLiked = outcome['liked'] == true;
      final nextLiked = List<Track>.of(state.likedTracks);
      if (nowLiked) {
        final added = outcome['track'] as Track?;
        if (added != null && !nextLiked.any((item) => _sameSong(item, added))) {
          nextLiked.insert(0, added);
        }
      } else {
        nextLiked.removeWhere((item) => _sameSong(item, track));
      }
      final nextBusy = Set<String>.of(state.likingIds)..remove(track.id);
      state = state.copyWith(
        likedTracks: List<Track>.unmodifiable(nextLiked),
        likingIds: Set<String>.unmodifiable(nextBusy),
        likedError: null,
      );
      final likedCover = nextLiked.isEmpty
          ? null
          : nextLiked.first.cover?.trim();
      _updatePlaylistCount(
        liked.listid,
        nextLiked.length,
        cover: likedCover,
        setCover: true,
      );
      await _persistLiked(account.session.userid, nextLiked);
      await _persistLists(account.session.userid, state.playlists);
      return nowLiked;
    } catch (error) {
      if (ref.mounted) {
        final nextBusy = Set<String>.of(state.likingIds)..remove(track.id);
        state = state.copyWith(
          likingIds: Set<String>.unmodifiable(nextBusy),
          likedError: '$error',
        );
      }
      rethrow;
    }
  }

  /// 把一首歌加入账号歌单（或喜欢你歌单）；已存在返回 false。
  Future<bool> addTrackToPlaylist(Track track, CloudPlaylist playlist) async {
    final account = ref.read(accountControllerProvider);
    if (!account.isLoggedIn) {
      throw const AccountHttpException('先登录酷狗账号再加入歌单');
    }
    if (playlist.isLike) {
      if (state.isLikedTrack(track)) return false;
      await toggleLike(track);
      return true;
    }
    if (state.likingIds.contains(track.id)) return false;
    state = state.copyWith(
      likingIds: Set<String>.unmodifiable(<String>{
        ...state.likingIds,
        track.id,
      }),
    );
    try {
      final repository = ref.read(accountRepositoryProvider);
      String? addedCover;
      final added = await repository.withAuth((token, userid) async {
        final api = repository.api;
        final kugou = await _matchKugouTrack(track);
        if (kugou == null) {
          throw const AccountHttpException('酷狗里没找到同款，换一首试试');
        }
        final rows = await api.fetchCloudTracks(
          token,
          userid,
          playlist,
          pageSize: 300,
        );
        if (rows.any(
          (row) => row.ref.toLowerCase() == kugou.ref.toLowerCase(),
        )) {
          return false;
        }
        addedCover = kugou.cover;
        await api.addSongsToCloudList(
          token,
          userid,
          playlist.listid,
          <CloudUploadSong>[
            CloudUploadSong(
              name: '${kugou.title} - ${kugou.artist}'.trim(),
              hash: kugou.ref,
              mixsongid: kugou.cloudAudioId,
            ),
          ],
        );
        return true;
      });
      if (!ref.mounted) return added;
      final nextBusy = Set<String>.of(state.likingIds)..remove(track.id);
      if (added) {
        // 新加的歌收藏时间最新，排在歌单最上面，封面也跟着变成它的封面。
        final newCover = addedCover?.trim().isNotEmpty == true
            ? addedCover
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
        await _persistLists(account.session.userid, nextLists);
      } else {
        state = state.copyWith(likingIds: Set<String>.unmodifiable(nextBusy));
      }
      return added;
    } catch (error) {
      if (ref.mounted) {
        final nextBusy = Set<String>.of(state.likingIds)..remove(track.id);
        state = state.copyWith(likingIds: Set<String>.unmodifiable(nextBusy));
      }
      rethrow;
    }
  }

  Future<CloudPlaylist> createPlaylist(String rawName) async {
    final name = rawName.trim();
    if (name.isEmpty) {
      throw const AccountHttpException('歌单名不能为空');
    }
    final account = ref.read(accountControllerProvider);
    if (!account.isLoggedIn) {
      throw const AccountHttpException('先登录酷狗账号再新建歌单');
    }
    final repository = ref.read(accountRepositoryProvider);
    final created = await repository.withAuth(
      (token, userid) =>
          repository.api.createCloudPlaylist(token, userid, name),
    );
    if (!ref.mounted) return created;
    final liked = state.likedPlaylist;
    final others = state.playlists.where(
      (item) => !item.isLike && item.listid != created.listid,
    );
    final next = <CloudPlaylist>[?liked, created, ...others];
    state = state.copyWith(playlists: List<CloudPlaylist>.unmodifiable(next));
    await _persistLists(account.session.userid, next);
    return created;
  }

  /// 供测试/调试：当前是否已为当天加载过。
  bool get dailyLoadedForToday => _dailyLoadedFor == _today();
}
