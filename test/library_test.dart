import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/account/account_controller.dart';
import 'package:kesong/features/account/cloud_library_controller.dart';
import 'package:kesong/features/account/data/account_http.dart';
import 'package:kesong/features/account/data/account_repository.dart';
import 'package:kesong/features/account/data/kugou_account_api.dart';
import 'package:kesong/features/account/data/secure_session_store.dart';
import 'package:kesong/features/account/models/account_models.dart';
import 'package:kesong/features/library/library_controller.dart';
import 'package:kesong/features/library/models/library_models.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/player/player_controller.dart';

import 'support/fakes.dart';

class _StubHttp extends AccountHttp {
  @override
  Future<AccountHttpResponse> send(
    String url, {
    String method = 'GET',
    Map<String, String> headers = const <String, String>{},
    List<int>? body,
    Duration timeout = const Duration(seconds: 10),
  }) {
    throw UnimplementedError('测试里不应该发真实网络请求：$url');
  }
}

class _FakeCloudApi extends KugouAccountApi {
  _FakeCloudApi(MemoryKeyValueStore store)
    : super(http: _StubHttp(), store: store);

  final List<CloudPlaylist> playlists = <CloudPlaylist>[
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
  final List<CloudUploadSong> added = <CloudUploadSong>[];
  final List<String> addListIds = <String>[];
  final List<String> removedFileIds = <String>[];
  final List<String> createdNames = <String>[];
  int fetchPlaylistsCalls = 0;
  int fetchTracksCalls = 0;
  int fetchDailyCalls = 0;
  bool failLike = false;
  bool failCreate = false;
  bool failFetchPlaylists = false;
  bool failFetchTracks = false;

  @override
  Future<List<CloudPlaylist>> fetchCloudPlaylists(
    String token,
    String userid,
  ) async {
    fetchPlaylistsCalls++;
    if (failFetchPlaylists) {
      throw const AccountHttpException('歌单接口挂了');
    }
    return List<CloudPlaylist>.of(playlists);
  }

  @override
  Future<List<Track>> fetchCloudTracks(
    String token,
    String userid,
    CloudPlaylist list, {
    int page = 1,
    int pageSize = 300,
  }) async {
    fetchTracksCalls++;
    if (failFetchTracks) {
      throw const AccountHttpException('云端歌曲接口挂了');
    }
    return tracksByList[list.listid] ?? const <Track>[];
  }

  @override
  Future<void> addSongsToCloudList(
    String token,
    String userid,
    String listid,
    List<CloudUploadSong> songs,
  ) async {
    if (failLike) throw const AccountHttpException('云端写入失败');
    added.addAll(songs);
    addListIds.add(listid);
  }

  @override
  Future<void> removeSongsFromCloudList(
    String token,
    String userid,
    String listid,
    List<String> fileids,
  ) async {
    if (failLike) throw const AccountHttpException('云端移除失败');
    removedFileIds.addAll(fileids);
  }

  @override
  Future<CloudPlaylist> createCloudPlaylist(
    String token,
    String userid,
    String name,
  ) async {
    if (failCreate) throw const AccountHttpException('建歌单失败');
    createdNames.add(name);
    final playlist = CloudPlaylist(
      listid: 'created_${createdNames.length}',
      gid: 'g_created',
      name: name,
      count: 0,
      isOwn: true,
    );
    playlists.add(playlist);
    return playlist;
  }

  @override
  Future<List<Track>> fetchDailyRecommend(String token, String userid) async {
    fetchDailyCalls++;
    return <Track>[_kugou('daily', '每日一首', '歌手')];
  }
}

class _TestRepo extends AccountRepository {
  _TestRepo({
    required _FakeCloudApi api,
    required MemoryKeyValueStore store,
    required this.loggedIn,
  }) : super(api: api, sessionStore: MemorySecureSessionStore(), store: store);

  final bool loggedIn;

  @override
  Future<T> withAuth<T>(
    Future<T> Function(String token, String userid) run,
  ) async {
    if (!loggedIn) {
      throw const AccountHttpException('还没登录酷狗账号');
    }
    return run('tok', 'u1');
  }
}

class _TestAccount extends AccountController {
  _TestAccount({required this.loggedIn});

  final bool loggedIn;

  @override
  AccountState build() {
    return loggedIn
        ? const AccountState(
            session: AccountSession(token: 'tok', userid: 'u1', nickname: '小萌'),
            ready: true,
          )
        : const AccountState(ready: true);
  }
}

/// 可在测试里改写 session（模拟续期换 token / 资料刷新换昵称）的登录态。
class _MutableAccount extends AccountController {
  @override
  AccountState build() => const AccountState(
    session: AccountSession(token: 'tok', userid: 'u1', nickname: '小萌'),
    ready: true,
  );

  void updateNickname(String nickname) {
    state = state.copyWith(session: state.session.copyWith(nickname: nickname));
  }
}

/// 恢复开始时先拍下磁盘快照，等测试放行才返回，用来复现启动恢复竞态。
class _DelayedStore extends MemoryKeyValueStore {
  final Completer<void> gate = Completer<void>();

  @override
  Future<String?> getString(String key) async {
    final snapshot = values[key];
    await gate.future;
    return snapshot;
  }
}

Track _kugou(
  String ref,
  String title,
  String artist, {
  String? cover,
  double seconds = 180,
}) {
  return Track(
    id: 'kugou:$ref',
    source: MusicSource.kugou,
    title: title,
    artist: artist,
    ref: ref,
    cover: cover,
    duration: seconds,
  );
}

Track _qq(String ref, String title, String artist) {
  return Track(
    id: 'qq:$ref',
    source: MusicSource.qq,
    title: title,
    artist: artist,
    ref: ref,
    duration: 200,
  );
}

class _Harness {
  _Harness({
    MemoryKeyValueStore? store,
    _FakeCloudApi? api,
    this.loggedIn = false,
    SearchHandler? onSearch,
    _MutableAccount? account,
  }) : store = store ?? MemoryKeyValueStore(),
       api = api ?? _FakeCloudApi(MemoryKeyValueStore()) {
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        keyValueStoreProvider.overrideWithValue(this.store),
        kugouClientProvider.overrideWithValue(
          FakeKugouClient(onSearch: onSearch),
        ),
        accountControllerProvider.overrideWith(
          () => account ?? _TestAccount(loggedIn: loggedIn),
        ),
        accountRepositoryProvider.overrideWithValue(
          _TestRepo(api: this.api, store: this.store, loggedIn: loggedIn),
        ),
      ],
    );
    addTearDown(container.dispose);
  }

  final MemoryKeyValueStore store;
  final bool loggedIn;
  final _FakeCloudApi api;
  late final ProviderContainer container;

  LibraryController get controller =>
      container.read(libraryControllerProvider.notifier);
  LibraryState get state => container.read(libraryControllerProvider);

  CloudLibraryController get cloud =>
      container.read(cloudLibraryControllerProvider.notifier);
  CloudLibraryState get cloudState =>
      container.read(cloudLibraryControllerProvider);

  Future<void> boot() async {
    container.read(libraryControllerProvider);
    await controller.ensureReady();
  }

  Future<void> bootCloud() async {
    container.read(cloudLibraryControllerProvider);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await _waitFor(
      () =>
          !cloudState.listsLoading &&
          !cloudState.likedLoading &&
          !cloudState.dailyLoading,
      reason: '等待账号歌单与喜欢加载完成',
    );
  }
}

Future<void> _waitFor(bool Function() condition, {String? reason}) async {
  for (var i = 0; i < 200; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  fail(reason ?? '等待条件超时');
}

void main() {
  group('本地库控制器（最近播放）', () {
    test('最近播放置顶去重、最多保留 60 首、清空并持久化', () async {
      final store = MemoryKeyValueStore();
      final h = _Harness(store: store);
      await h.boot();
      for (var i = 1; i <= 65; i++) {
        h.controller.touchRecent(_kugou('R$i', '歌 $i', '歌手'));
      }
      expect(h.state.recents, hasLength(kRecentLimit));
      expect(h.state.recents.first.ref, 'R65');
      expect(h.state.recents.any((t) => t.ref == 'R1'), isFalse);
      expect(h.state.recents.any((t) => t.ref == 'R6'), isTrue);

      h.controller.touchRecent(_kugou('R10', '歌 10', '歌手'));
      expect(h.state.recents.first.ref, 'R10');
      expect(h.state.recents.where((t) => t.ref == 'R10'), hasLength(1));
      await Future<void>.delayed(Duration.zero);

      final reopened = _Harness(store: store);
      await reopened.boot();
      expect(reopened.state.recents.first.ref, 'R10');
      expect(reopened.state.recents, hasLength(kRecentLimit));

      reopened.controller.clearRecents();
      await Future<void>.delayed(Duration.zero);
      final third = _Harness(store: store);
      await third.boot();
      expect(third.state.recents, isEmpty);
    });

    test('旧版本地库里的收藏与歌单被忽略，只恢复最近播放并清理旧字段', () async {
      final store = MemoryKeyValueStore();
      final good = _kugou('G1', '好歌', '歌手');
      await store.setString(
        kLibraryStorageKey,
        jsonEncode(<String, Object?>{
          'favorites': <Object?>[
            good.toJson(),
            <String, Object?>{'id': 1},
          ],
          'playlists': <Object?>[
            <String, Object?>{
              'id': 'pl_1',
              'name': '旧本地歌单',
              'createdAt': 1,
              'tracks': <Object?>[good.toJson()],
            },
            <String, Object?>{'id': '', 'name': '坏'},
          ],
          'recents': <Object?>[good.toJson(), 'bad'],
        }),
      );
      final mixed = _Harness(store: store);
      await mixed.boot();
      expect(mixed.state.recents.single.id, good.id);

      mixed.controller.touchRecent(_kugou('N1', '新歌', '歌手'));
      await Future<void>.delayed(Duration.zero);
      final raw = await store.getString(kLibraryStorageKey);
      final decoded = jsonDecode(raw!) as Map<String, Object?>;
      expect(decoded.containsKey('favorites'), isFalse);
      expect(decoded.containsKey('playlists'), isFalse);
      expect(
        (decoded['recents']! as List<Object?>).length,
        2,
        reason: '只持久化最近播放',
      );
    });

    test('库数据损坏时仍能启动并回到空最近播放', () async {
      final store = MemoryKeyValueStore();
      await store.setString(kLibraryStorageKey, '{not-json');
      final broken = _Harness(store: store);
      await broken.boot();
      expect(broken.state.ready, isTrue);
      expect(broken.state.recents, isEmpty);
    });

    test('磁盘恢复还没完成时点播的新歌，不会被旧最近播放快照覆盖', () async {
      final store = _DelayedStore();
      final old = _kugou('OLD', '旧歌', '歌手');
      await store.setString(
        kLibraryStorageKey,
        jsonEncode(<String, Object?>{
          'recents': <Object?>[old.toJson()],
        }),
      );
      final h = _Harness(store: store);
      h.controller; // 触发 build，恢复卡在 gate 前
      final fresh = _kugou('NEW', '新歌', '歌手');
      h.controller.touchRecent(fresh);

      store.gate.complete();
      await h.controller.ensureReady();
      expect(h.state.recents.first.id, fresh.id);
      expect(h.state.recents.map((track) => track.id), contains(old.id));
    });
  });

  group('账号云端喜欢与歌单', () {
    test('未登录时点赞、新建歌单、加入歌单都明确提示先登录且不碰云端', () async {
      final h = _Harness();
      await h.boot();
      final a = _kugou('H1', '晴天', '周杰伦');
      await expectLater(
        h.cloud.toggleLike(a),
        throwsA(
          isA<AccountHttpException>().having(
            (e) => e.message,
            'message',
            contains('先登录'),
          ),
        ),
      );
      await expectLater(
        h.cloud.createPlaylist('通勤'),
        throwsA(
          isA<AccountHttpException>().having(
            (e) => e.message,
            'message',
            contains('先登录'),
          ),
        ),
      );
      await expectLater(
        h.cloud.addTrackToPlaylist(
          a,
          const CloudPlaylist(
            listid: 'mine',
            gid: 'g',
            name: '我的',
            count: 0,
            isOwn: true,
          ),
        ),
        throwsA(isA<AccountHttpException>()),
      );
      expect(h.api.fetchPlaylistsCalls, 0);
      expect(h.api.added, isEmpty);
      expect(h.cloudState.isLikedTrack(a), isFalse);
    });

    test('云歌单排序：收藏时间倒序，歌名/歌手/时长排序稳定且缺时长垫底', () {
      final tracks = <Track>[
        _kugou('s1', '晴天', '周杰伦', seconds: 269).copyWith(addedAt: 100),
        _kugou('s2', '稻香', '周杰伦', seconds: 223).copyWith(addedAt: 300),
        _kugou('s3', '夜曲', '周杰伦', seconds: 226).copyWith(addedAt: 200),
        Track(
          id: 'kugou:s4',
          source: MusicSource.kugou,
          title: 'Beat It',
          artist: 'Michael Jackson',
          ref: 's4',
        ),
      ];
      expect(sortCloudPlaylistTracks(tracks, CloudPlaylistSort.recent), <Track>[
        tracks[1],
        tracks[2],
        tracks[0],
        tracks[3],
      ]);
      // 歌名按码点排：Beat It 最前；同歌名再按歌手。
      expect(
        sortCloudPlaylistTracks(tracks, CloudPlaylistSort.title).first.title,
        'Beat It',
      );
      // 歌手：Michael Jackson 在周杰伦前；周杰伦内部按歌名稳定排。
      final byArtist = sortCloudPlaylistTracks(
        tracks,
        CloudPlaylistSort.artist,
      );
      expect(byArtist.first.artist, 'Michael Jackson');
      expect(
        byArtist.skip(1).map((t) => t.title).toList(),
        <String>['夜曲', '晴天', '稻香'].toList(),
      );
      // 时长从短到长，没有时长的排最后。
      expect(
        sortCloudPlaylistTracks(
          tracks,
          CloudPlaylistSort.duration,
        ).map((t) => t.ref),
        <String>['s2', 's3', 's1', 's4'],
      );
      // 缺少收藏时间时保持接口原顺序。
      final noTimeA = _kugou('n1', '甲', '甲').copyWith(addedAt: null);
      final noTimeB = _kugou('n2', '乙', '乙').copyWith(addedAt: null);
      expect(
        sortCloudPlaylistTracks([
          noTimeA,
          noTimeB,
        ], CloudPlaylistSort.recent).map((t) => t.ref),
        <String>['n1', 'n2'],
      );
    });

    test('资料刷新只换 session 对象时，已加载的云端歌单与喜欢不会被清空', () async {
      final account = _MutableAccount();
      final h = _Harness(loggedIn: true, account: account);
      h.api.tracksByList['like1'] = <Track>[_kugou('H1', '晴天', '周杰伦')];
      await h.bootCloud();
      await _waitFor(
        () =>
            h.cloudState.playlists.isNotEmpty &&
            h.cloudState.likedTracks.isNotEmpty,
        reason: '等待歌单与喜欢加载完成',
      );

      account.updateNickname('新昵称');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(h.cloudState.playlists, isNotEmpty);
      expect(h.cloudState.likedTracks, isNotEmpty);
    });

    test('云歌单封面取收藏顺序第一首歌的封面，并随歌单一起持久化', () async {
      final h = _Harness(loggedIn: true);
      h.api.playlists.add(
        const CloudPlaylist(
          listid: 'pl2',
          gid: 'g2',
          name: '通勤',
          count: 2,
          isOwn: true,
        ),
      );
      h.api.tracksByList['pl2'] = <Track>[
        _kugou(
          'old',
          '旧歌',
          '甲',
          cover: 'https://img/old.jpg',
        ).copyWith(addedAt: 100),
        _kugou(
          'new',
          '新歌',
          '乙',
          cover: 'https://img/new.jpg',
        ).copyWith(addedAt: 300),
      ];
      await h.bootCloud();
      await h.cloud.loadPlaylists(force: true);
      CloudPlaylist commute() =>
          h.cloudState.playlists.firstWhere((p) => p.listid == 'pl2');
      expect(commute().cover, 'https://img/new.jpg');

      final stored = await h.store.getString('mo.cloud.lists.v1');
      expect(stored, contains('https://img/new.jpg'));

      final tracks = await h.cloud.fetchPlaylistTracks(commute());
      expect(tracks.map((t) => t.title), <String>['新歌', '旧歌']);
    });

    test('加歌与取消喜欢后，我喜欢封面跟着第一首歌变化', () async {
      final h = _Harness(loggedIn: true);
      await h.bootCloud();
      final first = _kugou('f1', '第一首', '甲', cover: 'https://img/first.jpg');
      expect(await h.cloud.toggleLike(first), isTrue);
      expect(h.cloudState.likedPlaylist?.cover, 'https://img/first.jpg');

      // 云端移除后列表里没有这首歌了，取消喜欢后封面清空。
      h.api.tracksByList['like1'] = <Track>[
        first.copyWithCloudFileid('file-1'),
      ];
      expect(await h.cloud.toggleLike(first), isFalse);
      expect(h.cloudState.likedPlaylist?.cover, isNull);
    });

    test('已登录喜欢写入账号「我喜欢」，取消按 fileid 移除，再点可重新加入', () async {
      final h = _Harness(loggedIn: true);
      await h.bootCloud();
      final a = _kugou('H1', '晴天', '周杰伦');

      expect(await h.cloud.toggleLike(a), isTrue);
      expect(h.cloudState.isLikedTrack(a), isTrue);
      expect(h.cloudState.likedCount, 1);
      expect(h.api.addListIds, <String>['like1']);
      expect(h.api.added.single.hash, 'H1');
      expect(h.api.added.single.name, '晴天 - 周杰伦');
      expect(h.cloudState.likingIds, isEmpty);
      expect(h.cloudState.likedError, isNull);

      h.api.tracksByList['like1'] = <Track>[a.copyWithCloudFileid('file-1')];
      expect(await h.cloud.toggleLike(a), isFalse);
      expect(h.api.removedFileIds, <String>['file-1']);
      expect(h.cloudState.isLikedTrack(a), isFalse);
      expect(h.cloudState.likedCount, 0);

      h.api.added.clear();
      expect(await h.cloud.toggleLike(a), isTrue);
      expect(h.api.added.single.hash, 'H1');
      expect(h.cloudState.isLikedTrack(a), isTrue);
    });

    test('云端喜欢失败时不会虚标喜欢，清掉进行中状态并保留中文错误', () async {
      final h = _Harness(loggedIn: true);
      await h.bootCloud();
      h.api.failLike = true;
      final a = _kugou('H9', '稻香', '周杰伦');
      await expectLater(
        h.cloud.toggleLike(a),
        throwsA(
          isA<AccountHttpException>().having(
            (e) => e.message,
            'message',
            contains('云端写入失败'),
          ),
        ),
      );
      expect(h.cloudState.isLikedTrack(a), isFalse);
      expect(h.cloudState.likingIds, isEmpty);
      expect(h.cloudState.likedError, contains('云端写入失败'));
    });

    test('非酷狗曲目按清洗后的标题/歌手匹配到酷狗 hash 再收藏', () async {
      final h = _Harness(
        loggedIn: true,
        onSearch: (keyword) async => SearchResult(
          tracks: <Track>[
            _kugou('wrong', '晴天 (Live)', '某某'),
            _kugou('H_good', '晴天', '周杰伦 / 费玉清'),
          ],
          total: 2,
        ),
      );
      await h.bootCloud();
      final q = _qq('q1', '晴天（伴奏）', '周杰伦 feat. 某人');
      expect(await h.cloud.toggleLike(q), isTrue);
      expect(h.api.added.single.hash, 'H_good');
      expect(h.cloudState.isLikedTrack(q), isTrue);
    });

    test('跨源找不到同款时报中文错误且不写云端', () async {
      final h = _Harness(
        loggedIn: true,
        onSearch: (keyword) async =>
            const SearchResult(tracks: <Track>[], total: 0),
      );
      await h.bootCloud();
      final q = _qq('q2', '搜不到的歌', '某人');
      await expectLater(
        h.cloud.toggleLike(q),
        throwsA(
          isA<AccountHttpException>().having(
            (e) => e.message,
            'message',
            contains('没找到同款'),
          ),
        ),
      );
      expect(h.api.added, isEmpty);
      expect(h.cloudState.isLikedTrack(q), isFalse);
    });

    test('新建账号歌单写到云端、排在我喜欢之后并持久化，刷新失败时回退缓存', () async {
      final store = MemoryKeyValueStore();
      final h = _Harness(store: store, loggedIn: true);
      await h.bootCloud();

      await expectLater(
        h.cloud.createPlaylist('   '),
        throwsA(
          isA<AccountHttpException>().having(
            (e) => e.message,
            'message',
            contains('不能为空'),
          ),
        ),
      );
      final created = await h.cloud.createPlaylist('  通勤 ');
      expect(created.name, '通勤');
      expect(h.api.createdNames, <String>['通勤']);
      expect(h.cloudState.playlists.first.isLike, isTrue);
      expect(h.cloudState.playlists[1].name, '通勤');
      expect(h.cloudState.ownPlaylists.single.name, '通勤');

      h.api.failCreate = true;
      await expectLater(
        h.cloud.createPlaylist('会失败'),
        throwsA(
          isA<AccountHttpException>().having(
            (e) => e.message,
            'message',
            contains('建歌单失败'),
          ),
        ),
      );

      final api2 = _FakeCloudApi(MemoryKeyValueStore())
        ..failFetchPlaylists = true
        ..failFetchTracks = true;
      final reopened = _Harness(store: store, api: api2, loggedIn: true);
      await reopened.bootCloud();
      expect(reopened.cloudState.playlists.map((p) => p.name), contains('通勤'));
      expect(reopened.cloudState.listsFromCache, isTrue);
      expect(reopened.cloudState.likedFromCache, isFalse);
    });

    test('喜欢缓存：重启后接口失败仍显示上次的账号喜欢', () async {
      final store = MemoryKeyValueStore();
      final h = _Harness(store: store, loggedIn: true);
      await h.bootCloud();
      final a = _kugou('H1', '晴天', '周杰伦');
      await h.cloud.toggleLike(a);

      final api2 = _FakeCloudApi(MemoryKeyValueStore())..failFetchTracks = true;
      final reopened = _Harness(store: store, api: api2, loggedIn: true);
      await reopened.bootCloud();
      expect(reopened.cloudState.likedTracks.single.ref, 'H1');
      expect(reopened.cloudState.isLikedTrack(a), isTrue);
      expect(reopened.cloudState.likedFromCache, isTrue);
      expect(reopened.cloudState.likedError, contains('云端歌曲接口挂了'));
    });

    test('把歌曲加入自己的账号歌单：去重、数量加一，重复加入返回 false', () async {
      final h = _Harness(loggedIn: true);
      h.api.playlists.add(
        const CloudPlaylist(
          listid: 'mine_1',
          gid: 'g_mine',
          name: '通勤',
          count: 0,
          isOwn: true,
        ),
      );
      await h.bootCloud();
      final playlist = h.cloudState.ownPlaylists.single;
      final a = _kugou('H1', '稻香', '周杰伦');

      expect(await h.cloud.addTrackToPlaylist(a, playlist), isTrue);
      expect(h.api.addListIds, <String>['mine_1']);
      expect(h.api.added.single.hash, 'H1');
      expect(h.cloudState.ownPlaylists.single.count, 1);

      h.api.tracksByList['mine_1'] = <Track>[a];
      expect(await h.cloud.addTrackToPlaylist(a, playlist), isFalse);
      expect(h.api.added, hasLength(1));
      expect(h.cloudState.ownPlaylists.single.count, 1);
    });

    test('加入「我喜欢」歌单走账号收藏逻辑，已喜欢则不重复写云端', () async {
      final h = _Harness(loggedIn: true);
      await h.bootCloud();
      final liked = h.cloudState.likedPlaylist!;
      final a = _kugou('H2', '七里香', '周杰伦');

      expect(await h.cloud.addTrackToPlaylist(a, liked), isTrue);
      expect(h.api.added.single.hash, 'H2');
      expect(h.cloudState.isLikedTrack(a), isTrue);

      h.api.added.clear();
      expect(await h.cloud.addTrackToPlaylist(a, liked), isFalse);
      expect(h.api.added, isEmpty);
    });
  });
}

extension on Track {
  Track copyWithCloudFileid(String fileid) {
    return Track(
      id: id,
      source: source,
      title: title,
      artist: artist,
      ref: ref,
      album: album,
      cover: cover,
      duration: duration,
      quality: quality,
      vip: vip,
      cloudAudioId: cloudAudioId,
      cloudFileid: fileid,
      alts: alts,
    );
  }
}
