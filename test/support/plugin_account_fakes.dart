import 'dart:async';

import 'package:flutter_riverpod/misc.dart' show Override;

import 'package:kesong/features/account/active_account.dart';
import 'package:kesong/features/account/data/account_http.dart';
import 'package:kesong/features/account/models/account_models.dart';
import 'package:kesong/features/account/plugin_account_cloud.dart';
import 'package:kesong/features/player/models/disliked_track.dart';
import 'package:kesong/features/player/models/search_playlist.dart';
import 'package:kesong/features/player/models/song_match.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/plugins/auth/plugin_account_manager.dart';
import 'package:kesong/features/plugins/auth/plugin_account_store.dart';
import 'package:kesong/features/plugins/capabilities/plugin_cloud_adapter.dart';
import 'package:kesong/features/plugins/runtime/plugin_runtime.dart';

import 'fakes.dart';

/// 测试里记录的一次「写入账号歌曲」。
class FakeCloudAddedSong {
  const FakeCloudAddedSong({
    required this.name,
    required this.hash,
    this.mixsongid,
  });

  final String name;
  final String hash;
  final int? mixsongid;
}

/// 可编程的插件云端网关替身：覆盖 library@1 / recommendations@1 / mutations@1。
class FakeCloudGateway implements PluginCloudGateway {
  /// 模拟网关支持的来源（默认仅酷狗；多账号测试可加入 `qq`）。
  final Set<String> supportedSources = <String>{kCloudAccountSourceId};

  /// 模拟实现官方「不喜欢」读写方法的来源（默认仅酷狗）。
  final Set<String> dislikeSupportedSources = <String>{kCloudAccountSourceId};

  /// 可按来源返回不同歌单/喜欢；未配置时退回共享列表。
  final Map<String, List<CloudPlaylist>> playlistsBySource =
      <String, List<CloudPlaylist>>{};
  final Map<String, List<Track>> likedBySource = <String, List<Track>>{};
  final List<String> requestedPlaylistSources = <String>[];
  final List<({String sourceId, String playlistId})> playlistTrackRequests =
      <({String sourceId, String playlistId})>[];
  final List<String> requestedLikedSources = <String>[];
  final List<String> likedMutationSources = <String>[];

  bool librarySupported = true;
  bool recommendationsSupported = true;
  bool mutationsSupported = true;

  List<CloudPlaylist> playlists = <CloudPlaylist>[
    const CloudPlaylist(
      listid: 'like1',
      gid: 'g_like',
      name: '我喜欢',
      count: 0,
      isOwn: false,
      isLike: true,
    ),
  ];
  final Map<String, List<Track>> tracksByList = <String, List<Track>>{};
  final List<Track> likedTracks = <Track>[];

  final List<FakeCloudAddedSong> added = <FakeCloudAddedSong>[];
  final List<String> addListIds = <String>[];
  final List<String> removedFileIds = <String>[];
  final List<String> createdNames = <String>[];
  final List<({bool liked, Track track})> likeCalls =
      <({bool liked, Track track})>[];
  final List<PluginFmFeedback> fmFeedbacks = <PluginFmFeedback>[];

  /// 模拟实现了「每日推荐不感兴趣」场景反馈的来源（默认不支持）。
  final Set<String> dailyFeedbackSources = <String>{};
  final List<({String sourceId, Track track})> dailyFeedbackCalls =
      <({String sourceId, Track track})>[];
  List<Track> dailyFeedbackResult = const <Track>[];
  bool failDailyFeedback = false;
  Completer<void>? dailyFeedbackGate;

  int fetchPlaylistsCalls = 0;
  int fetchTracksCalls = 0;
  int fetchDailyCalls = 0;
  int fetchDislikeCalls = 0;

  bool failLike = false;
  bool failCreate = false;
  bool failFetchPlaylists = false;
  bool failFetchTracks = false;
  bool failDaily = false;
  bool failEdit = false;
  bool failFetchDislikes = false;
  bool failRemove = false;

  List<Track> dailyTracks = <Track>[kTrackA];
  List<CloudPlaylist>? fetchPlaylistsResult;
  List<Track>? fetchLikedResult;
  FutureOr<Track?> Function(Track track)? likeTransform;
  int _likedFileSeq = 0;

  // mutations@1 dislike 相关
  final List<
    ({
      String sourceId,
      bool add,
      List<({String hash, String name, String mixsongid})> items,
    })
  >
  edits =
      <
        ({
          String sourceId,
          bool add,
          List<({String hash, String name, String mixsongid})> items,
        })
      >[];
  final List<String> requestedDislikeSources = <String>[];
  final Map<String, List<DislikedTrack>> remoteDislikesBySource =
      <String, List<DislikedTrack>>{};
  List<DislikedTrack> remoteDislikes = <DislikedTrack>[];
  Completer<void>? dislikeFetchGate;

  /// 歌单列表 / 每日推荐请求的延迟门：用于验证加载骨架屏。
  Completer<void>? playlistsGate;
  Completer<void>? dailyGate;

  // recommendations@1 FM
  List<PluginFmChannel> fmChannels = <PluginFmChannel>[
    const PluginFmChannel(id: 'normal', name: '智能红心'),
  ];
  List<PluginRecommendationEntry> recommendationEntries =
      <PluginRecommendationEntry>[];
  bool failRecommendationEntries = false;

  // recommendations@1.getRecommendedPlaylists（默认未实现，旧插件行为）
  bool recommendedPlaylistsSupported = false;
  bool failRecommendedPlaylists = false;
  Completer<void>? recommendedPlaylistsGate;
  List<SearchPlaylist> recommendedPlaylists = <SearchPlaylist>[];
  final Map<String, List<SearchPlaylist>> recommendedPlaylistsBySource =
      <String, List<SearchPlaylist>>{};
  final List<String> recommendedPlaylistSources = <String>[];
  int recommendedPlaylistCalls = 0;
  final List<String> fmRequestedSources = <String>[];
  final List<String> fmRequestedChannels = <String>[];
  final List<String> fmOptionChannels = <String>[];
  final List<({String channelId, String optionId})> fmTrackRequests =
      <({String channelId, String optionId})>[];
  final List<String> recommendationEntrySources = <String>[];
  List<Track> fmTracks = <Track>[kTrackA];
  List<Track> fmFeedbackTracks = <Track>[];
  bool failFmFeedback = false;
  PluginFmOptionCatalog fmOptions = const PluginFmOptionCatalog.empty();
  bool failFmOptions = false;
  int failFmOptionsTimes = 0;
  int failFmTracksTimes = 0;

  // 兼容旧测试字段命名。
  int get fetchCalls => fetchDislikeCalls;
  set fetchCalls(int value) => fetchDislikeCalls = value;

  Completer<void>? get fetchGate => dislikeFetchGate;
  set fetchGate(Completer<void>? value) => dislikeFetchGate = value;

  List<DislikedTrack> get remote => remoteDislikes;
  set remote(List<DislikedTrack> value) => remoteDislikes = value;

  List<Track> get liked => likedTracks;
  set liked(List<Track> value) {
    likedTracks
      ..clear()
      ..addAll(value);
  }

  bool get failFetch => failFetchDislikes;
  set failFetch(bool value) => failFetchDislikes = value;

  @override
  RegisteredCapability? capabilityFor(String sourceId, String capability) {
    if (!supportedSources.contains(sourceId)) return null;
    return RegisteredCapability(methods: const <String>{}, constants: const {});
  }

  @override
  bool supports(String sourceId, String capability, [String? method]) {
    if (!supportedSources.contains(sourceId)) return false;
    if (capability == 'mutations@1' &&
        (method == 'getDislikes' || method == 'editDislikes')) {
      return mutationsSupported && dislikeSupportedSources.contains(sourceId);
    }
    if (capability == 'recommendations@1' && method == 'reportDailyFeedback') {
      return recommendationsSupported &&
          dailyFeedbackSources.contains(sourceId);
    }
    if (capability == 'recommendations@1' &&
        method == 'getRecommendedPlaylists') {
      return recommendationsSupported && recommendedPlaylistsSupported;
    }
    return switch (capability) {
      'library@1' => librarySupported,
      'recommendations@1' => recommendationsSupported,
      'mutations@1' => mutationsSupported,
      _ => false,
    };
  }

  @override
  Future<List<CloudPlaylist>> getPlaylists(String sourceId) async {
    fetchPlaylistsCalls++;
    requestedPlaylistSources.add(sourceId);
    if (failFetchPlaylists) throw const AccountHttpException('歌单接口挂了');
    final gate = playlistsGate;
    if (gate != null) await gate.future;
    return List<CloudPlaylist>.of(
      fetchPlaylistsResult ?? playlistsBySource[sourceId] ?? playlists,
    );
  }

  @override
  Future<PluginSongPage> getPlaylistTracks(
    String sourceId,
    String playlistId, {
    int page = 1,
    int pageSize = 300,
  }) async {
    fetchTracksCalls++;
    playlistTrackRequests.add((sourceId: sourceId, playlistId: playlistId));
    if (failFetchTracks) throw const AccountHttpException('云端歌曲接口挂了');
    final playlist = _playlist(playlistId);
    final fallback = playlist?.isLike == true ? likedTracks : const <Track>[];
    final rows = List<Track>.of(tracksByList[playlistId] ?? fallback);
    return PluginSongPage(tracks: rows, total: rows.length, hasMore: false);
  }

  @override
  Future<PluginSongPage> getLikedSongs(
    String sourceId, {
    int page = 1,
    int pageSize = 300,
  }) async {
    fetchTracksCalls++;
    requestedLikedSources.add(sourceId);
    if (failFetchTracks) throw const AccountHttpException('云端歌曲接口挂了');
    final perSource = likedBySource[sourceId];
    final fallback =
        perSource ??
        (likedTracks.isNotEmpty
            ? likedTracks
            : (tracksByList[_likedPlaylistId] ?? likedTracks));
    final rows = List<Track>.of(fetchLikedResult ?? fallback);
    return PluginSongPage(tracks: rows, total: rows.length, hasMore: false);
  }

  @override
  Future<List<Track>> getDailySongs(String sourceId) async {
    fetchDailyCalls++;
    if (failDaily) throw const AccountHttpException('每日推荐接口异常');
    final gate = dailyGate;
    if (gate != null) await gate.future;
    return List<Track>.of(dailyTracks);
  }

  @override
  Future<List<PluginFmChannel>> getFmChannels(String sourceId) async {
    return List<PluginFmChannel>.of(fmChannels);
  }

  @override
  Future<List<PluginRecommendationEntry>> getRecommendationEntries(
    String sourceId,
  ) async {
    recommendationEntrySources.add(sourceId);
    if (failRecommendationEntries) {
      throw const PluginCloudException('推荐入口暂时不可用');
    }
    return List<PluginRecommendationEntry>.of(recommendationEntries);
  }

  @override
  Future<List<SearchPlaylist>> getRecommendedPlaylists(String sourceId) async {
    recommendedPlaylistCalls++;
    recommendedPlaylistSources.add(sourceId);
    if (failRecommendedPlaylists) {
      throw const PluginCloudException('推荐歌单暂时不可用');
    }
    final gate = recommendedPlaylistsGate;
    if (gate != null) await gate.future;
    return List<SearchPlaylist>.of(
      recommendedPlaylistsBySource[sourceId] ?? recommendedPlaylists,
    );
  }

  @override
  Future<PluginFmOptionCatalog> getFmOptions(
    String sourceId,
    String channelId,
  ) async {
    fmOptionChannels.add(channelId);
    if (failFmOptionsTimes > 0) {
      failFmOptionsTimes--;
      throw const PluginCloudException('连接服务器超时，请稍后重试');
    }
    if (failFmOptions) {
      throw const PluginCloudException('模式目录暂时不可用');
    }
    return fmOptions;
  }

  @override
  Future<PluginSongPage> getFmTracks(
    String sourceId,
    String channelId, {
    String optionId = '',
  }) async {
    fmRequestedSources.add(sourceId);
    fmRequestedChannels.add(channelId);
    fmTrackRequests.add((channelId: channelId, optionId: optionId));
    if (failFmTracksTimes > 0) {
      failFmTracksTimes--;
      throw const PluginCloudException('连接服务器超时，请稍后重试');
    }
    final rows = List<Track>.of(fmTracks);
    return PluginSongPage(tracks: rows, total: rows.length, hasMore: false);
  }

  @override
  Future<List<Track>> reportFmFeedback(
    String sourceId,
    Track track,
    PluginFmFeedback feedback,
  ) async {
    fmRequestedSources.add(sourceId);
    fmRequestedChannels.add(feedback.mode);
    fmFeedbacks.add(feedback);
    if (failFmFeedback) {
      throw const PluginCloudException('私人漫游反馈失败');
    }
    return List<Track>.of(fmFeedbackTracks);
  }

  @override
  Future<List<Track>> reportDailyFeedback(String sourceId, Track track) async {
    dailyFeedbackCalls.add((sourceId: sourceId, track: track));
    if (failDailyFeedback) throw const AccountHttpException('日推反馈失败');
    final gate = dailyFeedbackGate;
    if (gate != null) await gate.future;
    return List<Track>.of(dailyFeedbackResult);
  }

  CloudPlaylist? _playlist(String id) {
    for (final item in playlists) {
      if (item.listid == id) return item;
    }
    return null;
  }

  Track _withLikedFile(Track track) {
    final fileid = 'file-new-${++_likedFileSeq}';
    return Track(
      id: track.id,
      source: track.source,
      title: track.title,
      artist: track.artist,
      ref: track.ref,
      album: track.album,
      cover: track.cover,
      duration: track.duration,
      quality: track.quality,
      vip: track.vip,
      cloudAudioId: track.cloudAudioId,
      cloudFileid: fileid,
      alts: track.alts,
    );
  }

  String get _likedPlaylistId {
    for (final item in playlists) {
      if (item.isLike) return item.listid;
    }
    return 'like1';
  }

  @override
  Future<PluginMutationResult> likeSong(
    String sourceId,
    Track track,
    bool liked,
  ) async {
    likeCalls.add((liked: liked, track: track));
    likedMutationSources.add(sourceId);
    if (failLike) {
      throw AccountHttpException(liked ? '云端写入失败' : '云端移除失败');
    }
    if (!liked && failRemove) {
      throw const AccountHttpException('取消喜欢失败');
    }
    if (liked) {
      final transform = likeTransform;
      final base = transform == null ? track : await transform(track);
      if (base == null) {
        throw const AccountHttpException('没找到同款可收藏的酷狗歌曲');
      }
      final resolved = (base.cloudFileid ?? '').isEmpty
          ? _withLikedFile(base)
          : base;
      final listId = _likedPlaylistId;
      added.add(
        FakeCloudAddedSong(
          name: '${resolved.title} - ${resolved.artist}'.trim(),
          hash: resolved.ref,
          mixsongid: resolved.cloudAudioId,
        ),
      );
      addListIds.add(listId);
      likedTracks.removeWhere((item) => sameTrack(item, resolved));
      likedTracks.insert(0, resolved);
      return PluginMutationResult(changed: true, track: resolved);
    }
    Track? existing;
    final listId = _likedPlaylistId;
    for (final item in tracksByList[listId] ?? const <Track>[]) {
      if (sameTrack(item, track)) {
        existing = item;
        break;
      }
    }
    if (existing == null) {
      for (final item in likedTracks) {
        if (sameTrack(item, track)) {
          existing = item;
          break;
        }
      }
    }
    final fileid = existing?.cloudFileid;
    if (fileid != null && fileid.isNotEmpty) removedFileIds.add(fileid);
    likedTracks.removeWhere((item) => sameTrack(item, track));
    tracksByList[listId]?.removeWhere((item) => sameTrack(item, track));
    return PluginMutationResult(changed: true, track: track);
  }

  @override
  Future<PluginMutationResult> addSongToPlaylist(
    String sourceId,
    String playlistId,
    Track track,
  ) async {
    if (failLike) throw const AccountHttpException('云端写入失败');
    final list = _playlist(playlistId);
    if (list?.isLike != true) {
      final existing = tracksByList[playlistId] ?? const <Track>[];
      for (final item in existing) {
        if (sameTrack(item, track)) {
          return PluginMutationResult(changed: false, track: item);
        }
      }
    } else {
      for (final item in likedTracks) {
        if (sameTrack(item, track)) {
          return PluginMutationResult(changed: false, track: item);
        }
      }
    }
    added.add(
      FakeCloudAddedSong(
        name: '${track.title} - ${track.artist}'.trim(),
        hash: track.ref,
        mixsongid: track.cloudAudioId,
      ),
    );
    addListIds.add(playlistId);
    if (list?.isLike == true) {
      final saved = _withLikedFile(track);
      likedTracks.insert(0, saved);
      return PluginMutationResult(changed: true, track: saved);
    }
    tracksByList.putIfAbsent(playlistId, () => <Track>[]).add(track);
    return PluginMutationResult(changed: true, track: track);
  }

  @override
  Future<void> removeSongFromPlaylist(
    String sourceId,
    String playlistId,
    Track track,
  ) async {
    if (failRemove) throw const AccountHttpException('取消喜欢失败');
    final list = tracksByList[playlistId] ?? <Track>[];
    for (final item in list) {
      if (sameTrack(item, track)) {
        final fileid = item.cloudFileid;
        if (fileid != null && fileid.isNotEmpty) removedFileIds.add(fileid);
        break;
      }
    }
    list.removeWhere((item) => sameTrack(item, track));
    likedTracks.removeWhere((item) => sameTrack(item, track));
  }

  @override
  Future<CloudPlaylist> createPlaylist(String sourceId, String name) async {
    if (failCreate) throw const AccountHttpException('建歌单失败');
    createdNames.add(name);
    final created = CloudPlaylist(
      listid: 'created_${createdNames.length}',
      gid: 'g_created',
      name: name,
      count: 0,
      isOwn: true,
    );
    playlists.add(created);
    return created;
  }

  @override
  Future<void> deletePlaylist(String sourceId, String playlistId) async {
    playlists.removeWhere((item) => item.listid == playlistId);
    tracksByList.remove(playlistId);
  }

  @override
  Future<void> editDislikes(
    String sourceId, {
    required bool add,
    required List<({String hash, String name, String mixsongid})> items,
  }) async {
    if (failEdit) throw const AccountHttpException('官方黑名单写入失败');
    edits.add((sourceId: sourceId, add: add, items: List.of(items)));
  }

  @override
  Future<List<DislikedTrack>> getDislikes(String sourceId) async {
    fetchDislikeCalls++;
    requestedDislikeSources.add(sourceId);
    final gate = dislikeFetchGate;
    if (gate != null) await gate.future;
    if (failFetchDislikes) {
      throw const AccountHttpException('读取官方不喜欢失败');
    }
    final bySource = remoteDislikesBySource[sourceId];
    return List<DislikedTrack>.of(bySource ?? remoteDislikes);
  }
}

/// 测试用插件账号状态：直接给出已登录/未登录账号，不走插件运行时。
class FakePluginAccountsNotifier extends PluginAccountsNotifier {
  FakePluginAccountsNotifier({
    this.loggedIn = false,
    this.sourceId = kCloudAccountSourceId,
  });

  final bool loggedIn;
  final String sourceId;

  @override
  PluginAccountsState build() {
    return PluginAccountsState(
      bootstrapped: true,
      accounts: loggedIn
          ? <String, PluginAccountRecord>{
              sourceId: PluginAccountRecord(
                sourceId: sourceId,
                userId: sourceId == kCloudAccountSourceId
                    ? 'u1'
                    : 'u-$sourceId',
                nickname: sourceId == kCloudAccountSourceId ? '小萌' : 'QQ 用户',
                avatarUrl: '',
                isMember: true,
                membershipLabel: '豪华 VIP',
                vipType: '2',
                expireAtMs: 4102444800000,
                updatedAt: 1,
              ),
            }
          : const <String, PluginAccountRecord>{},
    );
  }

  @override
  Future<void> bootstrap() async {}

  void updateNickname(String nickname) {
    final current = state.accounts[sourceId];
    if (current == null) return;
    state = state.copyWith(
      accounts: <String, PluginAccountRecord>{
        ...state.accounts,
        sourceId: current.copyWith(
          nickname: nickname,
          updatedAt: current.updatedAt + 1,
        ),
      },
    );
  }
}

/// 插件账号测试覆写集合：按登录态提供 fake gateway、账号状态与云端能力开关。
List<Override> pluginAccountOverrides({
  required bool loggedIn,
  FakeCloudGateway? gateway,
  bool? pluginRunning,
  PluginAccountsNotifier Function()? accountsNotifier,
  Override? activeAccountOverride,
  Override? recommendationsActiveOverride,
}) {
  final fakeGateway = gateway ?? FakeCloudGateway();
  final running = pluginRunning ?? loggedIn;
  return <Override>[
    pluginCloudGatewayProvider.overrideWithValue(fakeGateway),
    pluginAccountManagerProvider.overrideWith(
      accountsNotifier ?? () => FakePluginAccountsNotifier(loggedIn: loggedIn),
    ),
    if (activeAccountOverride != null)
      activeAccountOverride
    else
      activeAccountProvider.overrideWith((ref) {
        if (!running) {
          return const ActiveAccount(state: AccountState(ready: true));
        }
        if (!loggedIn) {
          return const ActiveAccount(
            state: AccountState(ready: true),
            pluginId: 'official-kugou',
          );
        }
        return ActiveAccount(
          state: const AccountState(
            session: AccountSession(
              token: 'plugin:kugou',
              userid: 'u1',
              nickname: '小萌',
            ),
            ready: true,
            vip: VipInfo(
              vipType: 2,
              expireAt: 4102444800000,
              label: '豪华 VIP',
              concept: true,
            ),
          ),
          pluginId: 'official-kugou',
        );
      }),
    pluginCloudLibraryActiveProvider.overrideWithValue(loggedIn && running),
    recommendationsActiveOverride ??
        pluginCloudRecommendationsActiveProvider.overrideWithValue(
          loggedIn && running,
        ),
    pluginCloudMutationsActiveProvider.overrideWithValue(
      loggedIn && running && fakeGateway.mutationsSupported,
    ),
  ];
}
