import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/app/app.dart';
import 'package:kesong/features/account/account_controller.dart';
import 'package:kesong/features/account/data/account_repository.dart';
import 'package:kesong/features/account/cloud_library_controller.dart';
import 'package:kesong/features/account/data/account_http.dart';
import 'package:kesong/features/account/data/kugou_account_api.dart';
import 'package:kesong/features/account/data/secure_session_store.dart';
import 'package:kesong/features/account/models/account_models.dart';
import 'package:kesong/features/library/cache_controller.dart';
import 'package:kesong/features/library/library_controller.dart';
import 'package:kesong/features/library/models/cache_models.dart';
import 'package:kesong/features/player/data/device_identity.dart';
import 'package:kesong/features/player/data/music_catalog.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/features/player/dislike_controller.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/player/player_controller.dart';
import 'package:kesong/features/player/widgets/mini_player.dart';

import 'support/fakes.dart';

String _safeName(String key) => key.replaceAll(RegExp(r'[:/\\?%*|"<>]'), '_');

Track _withFile(Track track, String fileid) {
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

CacheEntry _cacheEntry(
  Track track, {
  int size = 1024 * 1024,
  int atime = 100,
  int? kbps = 128,
  String? lrc = '[00:00.00]离线歌词',
  String? coverPath,
}) {
  return CacheEntry(
    id: track.id,
    track: track,
    file: '/fake/audio/${_safeName(track.id)}.m4a',
    size: size,
    addedAt: atime,
    atime: atime,
    viaSource: track.source.id,
    viaRef: track.ref,
    viaResolver: '测试解析',
    coverPath: coverPath,
    kbps: kbps,
    duration: track.duration,
    lrc: lrc,
    lyricV: lrc == null ? null : 2,
    bitrate: 128000,
  );
}

class _UiHttp extends AccountHttp {
  @override
  Future<AccountHttpResponse> send(
    String url, {
    String method = 'GET',
    Map<String, String> headers = const <String, String>{},
    List<int>? body,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    const text = '{"status":1,"data":{}}';
    return AccountHttpResponse(
      status: 200,
      text: text,
      bytes: text.codeUnits,
      headers: const <String, String>{},
    );
  }
}

class _UiAccountApi extends KugouAccountApi {
  _UiAccountApi()
    : super(
        http: _UiHttp(),
        store: MemoryKeyValueStore(),
        now: () => DateTime(2026, 12, 17),
      ) {
    likedTracks.addAll(<Track>[
      _withFile(kTrackA, 'file-A'),
      _withFile(kTrackB, 'file-B'),
    ]);
    tracksByList['2'] = <Track>[
      const Track(
        id: 'kugou:commute1',
        source: MusicSource.kugou,
        title: '夜曲',
        artist: '周杰伦',
        ref: 'commute1',
        duration: 226,
      ),
      const Track(
        id: 'kugou:commute2',
        source: MusicSource.kugou,
        title: '七里香',
        artist: '周杰伦',
        ref: 'commute2',
        duration: 299,
      ),
    ];
    tracksByList['3'] = <Track>[kTrackA];
  }

  final List<CloudPlaylist> playlists = <CloudPlaylist>[
    const CloudPlaylist(
      listid: '1',
      gid: 'g1',
      name: '我喜欢的音乐',
      count: 2,
      isOwn: true,
      isLike: true,
    ),
    const CloudPlaylist(
      listid: '2',
      gid: 'g2',
      name: '通勤',
      count: 2,
      isOwn: true,
    ),
    const CloudPlaylist(
      listid: '3',
      gid: 'g3',
      name: '雨天',
      count: 1,
      isOwn: false,
    ),
  ];
  final List<Track> likedTracks = <Track>[];
  final Map<String, List<Track>> tracksByList = <String, List<Track>>{};
  final List<String> createdNames = <String>[];
  final List<String> addListIds = <String>[];
  final List<String> removedFileIds = <String>[];

  Track _fromSong(CloudUploadSong song) {
    final parts = song.name.split(' - ');
    return Track(
      id: 'kugou:${song.hash}',
      source: MusicSource.kugou,
      title: parts.first,
      artist: parts.length > 1 ? parts.sublist(1).join(' - ') : '',
      ref: song.hash,
      duration: 180,
      cloudAudioId: song.mixsongid,
    );
  }

  @override
  Future<VipInfo> fetchVipInfo(String token, String userid) async {
    return const VipInfo(vipType: 2, expireAt: 4102444800000, label: '豪华 VIP');
  }

  @override
  Future<UserProfile> fetchUserInfo(String token, String userid) async {
    return const UserProfile(nickname: '小萌', avatar: '');
  }

  @override
  Future<List<CloudPlaylist>> fetchCloudPlaylists(
    String token,
    String userid,
  ) async {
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
    if (list.isLike) return List<Track>.of(likedTracks);
    return List<Track>.of(tracksByList[list.listid] ?? const <Track>[]);
  }

  @override
  Future<List<Track>> fetchDailyRecommend(String token, String userid) async {
    return <Track>[kTrackA];
  }

  @override
  Future<void> addSongsToCloudList(
    String token,
    String userid,
    String listid,
    List<CloudUploadSong> songs,
  ) async {
    addListIds.add(listid);
    final list = playlists.firstWhere((item) => item.listid == listid);
    for (final song in songs) {
      var track = _fromSong(song);
      if (list.isLike) {
        track = _withFile(track, 'file-new-${likedTracks.length + 1}');
        likedTracks.add(track);
      } else {
        tracksByList.putIfAbsent(listid, () => <Track>[]).add(track);
      }
    }
  }

  @override
  Future<void> removeSongsFromCloudList(
    String token,
    String userid,
    String listid,
    List<String> fileids,
  ) async {
    removedFileIds.addAll(fileids);
    final list = playlists.firstWhere((item) => item.listid == listid);
    if (list.isLike) {
      likedTracks.removeWhere((track) => fileids.contains(track.cloudFileid));
    } else {
      tracksByList[listid]?.removeWhere(
        (track) => fileids.contains(track.cloudFileid),
      );
    }
  }

  @override
  Future<CloudPlaylist> createCloudPlaylist(
    String token,
    String userid,
    String name,
  ) async {
    createdNames.add(name);
    final created = CloudPlaylist(
      listid: 'created_${createdNames.length}',
      gid: 'gc_${createdNames.length}',
      name: name,
      count: 0,
      isOwn: true,
    );
    playlists.add(created);
    return created;
  }

  @override
  Future<RefreshedSession> refreshToken(String token, String userid) async {
    return RefreshedSession(token: token, userid: userid);
  }

  @override
  Future<DeviceIdentity> registerDevice(String token, String userid) async {
    return const DeviceIdentity(mid: 'mid', dfid: 'dfid-1', registered: true);
  }
}

class _UiBridge implements AccountNativeBridge {
  @override
  Future<Map<String, String>?> riskVerify(String txAppId) async => null;
  @override
  Future<LoginResult?> loginWeb() async => null;
}

class _UiHarness {
  _UiHarness({int? cacheLimit, this.loggedIn = false}) {
    if (loggedIn) {
      secure.session = const AccountSession(
        token: 'tok',
        userid: 'u1',
        nickname: '小萌',
      );
      store.setString(
        AccountRepository.loginIdentityKey,
        AccountRepository.loginIdentityConcept,
      );
    }
    catalog = buildTestCatalog(
      kugou: kugou,
      qq: FakeSourceClient(MusicSource.qq),
      kuwo: FakeSourceClient(MusicSource.kuwo),
    );
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        cacheNativeProvider.overrideWithValue(native),
        if (cacheLimit != null)
          cacheLimitBytesProvider.overrideWithValue(cacheLimit),
        playerEngineProvider.overrideWithValue(engine),
        kugouClientProvider.overrideWithValue(kugou),
        musicCatalogProvider.overrideWithValue(catalog),
        secureSessionStoreProvider.overrideWithValue(secure),
        accountNativeBridgeProvider.overrideWithValue(_UiBridge()),
        kugouAccountApiProvider.overrideWithValue(api),
      ],
    );
  }

  final bool loggedIn;
  final MemoryKeyValueStore store = MemoryKeyValueStore();
  final MemorySecureSessionStore secure = MemorySecureSessionStore();
  final FakeCacheNative native = FakeCacheNative();
  final FakePlayerEngine engine = FakePlayerEngine();
  final FakeKugouClient kugou = FakeKugouClient();
  final _UiAccountApi api = _UiAccountApi();
  late final MusicCatalogLike catalog;
  late final ProviderContainer container;

  Future<void> seedRecents(List<Track> recents) async {
    await store.setString(
      kLibraryStorageKey,
      jsonEncode(<String, Object?>{
        'recents': recents.map((t) => t.toJson()).toList(),
      }),
    );
  }

  Future<void> seedCache(List<CacheEntry> entries) async {
    await store.setString(
      kCacheIndexKey,
      jsonEncode(<String, Object?>{
        for (final entry in entries) entry.id: entry.toJson(),
      }),
    );
    for (final entry in entries) {
      native.putFile(entry.id, entry.size);
    }
  }

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const MoeApp()),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
  }

  Future<void> goLibrary(WidgetTester tester) async {
    await tester.tap(find.text('我的'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
  }

  Future<void> back(WidgetTester tester) async {
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
  }

  Future<void> scrollTo(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
  }
}

typedef MusicCatalogLike = MusicCatalog;

void main() {
  testWidgets('我的页未登录：账号歌单与喜欢占主位，移除本地收藏和本地歌单入口', (tester) async {
    final h = _UiHarness();
    await h.seedRecents(<Track>[kTrackB, kTrackA]);
    await h.seedCache(<CacheEntry>[_cacheEntry(kTrackA)]);
    await h.pump(tester);
    await h.goLibrary(tester);

    expect(find.text('我的音乐'), findsOneWidget);
    expect(find.text('账号歌单、喜欢与最近播放'), findsOneWidget);
    expect(find.text('本地收藏'), findsNothing);
    expect(find.text('本地歌单'), findsNothing);
    expect(find.text('我喜欢'), findsOneWidget);
    expect(find.text('登录后同步酷狗账号里的收藏与歌单'), findsOneWidget);

    expect(find.text('账号歌单'), findsOneWidget);
    expect(find.text('登录后自动同步酷狗歌单'), findsOneWidget);
    await h.scrollTo(tester, find.text('登录后同步账号歌单'));
    expect(find.text('登录后同步账号歌单'), findsOneWidget);

    await h.scrollTo(tester, find.text('最近播放'));
    expect(find.text('离线缓存'), findsOneWidget);
    expect(find.text('接着听'), findsOneWidget);

    await tester.tap(find.text('最近播放'));
    await tester.pumpAndSettle();
    expect(find.text('本机最近听了 2 首 · 最多保留 60 首'), findsOneWidget);
    await h.back(tester);

    await tester.tap(find.text('离线缓存'));
    await tester.pumpAndSettle();
    expect(find.text('边听边自动缓存 · 1 首'), findsOneWidget);
    expect(find.text('已缓存歌曲'), findsOneWidget);
    await h.back(tester);

    await tester.drag(find.byType(Scrollable).first, const Offset(0, 1200));
    await tester.pumpAndSettle();
    await tester.tap(find.text('我喜欢'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('登录酷狗'), findsOneWidget);
    expect(find.text('扫码登录'), findsOneWidget);
  });

  testWidgets('我的页已登录：账号喜欢 hero、账号歌单网格与新建账号歌单', (tester) async {
    final h = _UiHarness(loggedIn: true);
    await h.pump(tester);
    await h.goLibrary(tester);

    expect(find.text('小萌'), findsOneWidget);
    expect(find.textContaining('豪华 VIP'), findsOneWidget);
    expect(find.text('我喜欢的音乐'), findsOneWidget);
    expect(find.textContaining('账号收藏 · 2 首'), findsOneWidget);
    expect(find.text('酷狗账号同步'), findsOneWidget);
    expect(find.text('账号歌单'), findsOneWidget);
    expect(find.text('我的 1 张 · 收藏 1 张'), findsOneWidget);
    // 「我喜欢」只作为置顶 hero，不重复出现在歌单网格。
    expect(
      find.descendant(of: find.byType(GridView), matching: find.text('我喜欢的音乐')),
      findsNothing,
    );

    await h.scrollTo(tester, find.text('雨天'));
    expect(find.text('通勤'), findsOneWidget);
    expect(find.text('2 首 · 我的歌单'), findsOneWidget);
    expect(find.text('1 首 · 收藏歌单'), findsOneWidget);

    await tester.drag(find.byType(Scrollable).first, const Offset(0, 1000));
    await tester.pumpAndSettle();
    await tester.tap(find.text('我喜欢的音乐'));
    await tester.pumpAndSettle();
    expect(find.text('我喜欢的歌 · 2 首'), findsOneWidget);
    expect(find.text('排序：收藏顺序'), findsOneWidget);
    await tester.tap(find.text('排序：收藏顺序'));
    await tester.pumpAndSettle();
    expect(find.text('歌单排序'), findsOneWidget);
    await tester.tap(find.text('歌名'));
    await tester.pumpAndSettle();
    expect(find.text('排序：歌名'), findsOneWidget);
    expect(find.text('稻香'), findsOneWidget);
    expect(find.text('晴天'), findsOneWidget);
    await h.back(tester);

    await h.scrollTo(tester, find.text('新建'));
    await tester.tap(find.text('新建'));
    await tester.pumpAndSettle();
    expect(find.text('新建账号歌单'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '夜跑');
    await tester.tap(find.widgetWithText(TextButton, '创建'));
    await tester.pumpAndSettle();
    expect(h.api.createdNames, <String>['夜跑']);
    expect(find.text('夜跑'), findsOneWidget);
    expect(find.text('这张歌单还是空的'), findsOneWidget);
    await h.back(tester);

    await h.scrollTo(tester, find.text('夜跑'));
    expect(find.text('我的 2 张 · 收藏 1 张'), findsOneWidget);

    await tester.drag(find.byType(Scrollable).first, const Offset(0, 1200));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('播放我喜欢'));
    await tester.pumpAndSettle();
    expect(h.engine.loads.last.url, 'https://example.test/hashA.mp3');
    expect(find.text('正在播放「我喜欢的音乐」'), findsOneWidget);
  });

  testWidgets('最近播放页：加入账号歌单、继续播放、清空确认与空态', (tester) async {
    final h = _UiHarness(loggedIn: true);
    await h.seedRecents(<Track>[kTrackB, kTrackA]);
    await h.pump(tester);
    await h.goLibrary(tester);
    await tester.tap(find.text('最近播放'));
    await tester.pumpAndSettle();
    expect(find.text('本机最近听了 2 首 · 最多保留 60 首'), findsOneWidget);
    expect(find.text('晴天'), findsOneWidget);
    expect(find.text('稻香'), findsOneWidget);

    await tester.tap(find.byTooltip('加入歌单').first);
    await tester.pumpAndSettle();
    expect(find.text('加入账号歌单'), findsOneWidget);
    await tester.tap(find.text('通勤'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('已把 1 首加入「通勤」'), findsOneWidget);
    expect(h.api.addListIds, <String>['2']);
    expect(h.api.tracksByList['2']!.last.ref, 'hashB');
    expect(
      h.container.read(cloudLibraryControllerProvider).ownPlaylists.first.count,
      3,
    );

    await tester.tap(find.text('继续播放'));
    await tester.pumpAndSettle();
    expect(h.engine.loads.last.url, 'https://example.test/hashB.mp3');
    expect(find.byType(MiniPlayer), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, '清空'));
    await tester.pumpAndSettle();
    expect(find.text('清空最近播放？'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(find.text('晴天'), findsWidgets);

    await tester.tap(find.widgetWithText(TextButton, '清空'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '清空').last);
    await tester.pumpAndSettle();
    expect(find.text('还没有播放记录'), findsOneWidget);
    expect(find.text('听过的歌会自动排在这里'), findsOneWidget);
    expect(h.container.read(libraryControllerProvider).recents, isEmpty);
  });

  testWidgets('缓存页展示容量环、标签，点歌离线起播，删除条目后回到空态', (tester) async {
    final h = _UiHarness(cacheLimit: 10 * 1024 * 1024);
    await h.seedCache(<CacheEntry>[_cacheEntry(kTrackA)]);
    await h.pump(tester);
    await h.goLibrary(tester);
    await tester.tap(find.text('离线缓存'));
    await tester.pumpAndSettle();

    expect(find.text('边听边自动缓存 · 1 首'), findsOneWidget);
    expect(find.text('10%'), findsOneWidget);
    expect(find.text('上限 10.0MB · 还能再存 9.0MB'), findsOneWidget);
    expect(find.text('账号喜欢优先保留'), findsOneWidget);
    expect(find.text('换源自动升级'), findsOneWidget);
    expect(find.text('稻香'), findsOneWidget);
    expect(find.text('标准'), findsOneWidget);
    expect(find.text('离线歌词'), findsOneWidget);

    // 默认无损优先，离线缓存只有标准档：先尝试在线升级，没网时回退缓存播放。
    h.kugou.onResolve = (track) async => throw const SourceException('当前没网');
    await tester.tap(find.text('稻香'));
    await tester.pumpAndSettle();
    expect(h.engine.loads.last.url, 'file:///fake/audio/kugou_hashA.m4a');
    expect(h.container.read(playerControllerProvider).resolverName, '离线缓存');
    expect(find.byType(MiniPlayer), findsOneWidget);
    await tester.pumpAndSettle();
    expect(h.engine.loads.last.url, 'file:///fake/audio/kugou_hashA.m4a');
    expect(h.container.read(playerControllerProvider).resolverName, '离线缓存');
    expect(find.byType(MiniPlayer), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('删除稻香的离线缓存'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('已删除「稻香」的离线缓存'), findsOneWidget);
    expect(find.text('还没有缓存歌曲'), findsOneWidget);
    expect(find.text('边听边自动缓存 · 0 首'), findsOneWidget);
    expect(h.native.files, isEmpty);
  });

  testWidgets('缓存页清空需要确认：取消保留，确认后清空并提示', (tester) async {
    final h = _UiHarness(cacheLimit: 10 * 1024 * 1024);
    await h.seedCache(<CacheEntry>[_cacheEntry(kTrackA)]);
    await h.pump(tester);
    await h.goLibrary(tester);
    await tester.tap(find.text('离线缓存'));
    await tester.pumpAndSettle();
    // 账号未登录时缓存页仍正常。
    expect(find.text('账号喜欢优先保留'), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, '清空'));
    await tester.pumpAndSettle();
    expect(find.text('清空全部离线缓存？'), findsOneWidget);
    expect(find.textContaining('约 1.0MB'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(find.text('稻香'), findsOneWidget);
    expect(h.native.cleared, isFalse);

    await tester.tap(find.widgetWithText(TextButton, '清空'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '清空缓存'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('已清空离线缓存'), findsOneWidget);
    expect(find.text('还没有缓存歌曲'), findsOneWidget);
    expect(h.native.cleared, isTrue);
    expect(h.native.files, isEmpty);
  });

  testWidgets('缓存页显示正在缓存与失败记录，可忽略失败', (tester) async {
    final h = _UiHarness();
    h.native.onFail = (url, key) => url.contains('/fail/');
    await h.pump(tester);

    final controller = h.container.read(cacheControllerProvider.notifier);
    final failTrack = const Track(
      id: 'kugou:FAIL',
      source: MusicSource.kugou,
      title: '失败歌',
      artist: '歌手',
      ref: 'FAIL',
      duration: 100,
    );
    await controller.cachePlayback(
      track: failTrack,
      url: const PlayUrl(url: 'https://cdn.test/fail/x.mp3'),
      via: failTrack,
    );

    final gate = Completer<void>();
    h.native.gate = gate;
    final activeTrack = const Track(
      id: 'kugou:D1',
      source: MusicSource.kugou,
      title: '正在下的歌',
      artist: '歌手',
      ref: 'D1',
      duration: 100,
    );
    unawaited(
      controller.cachePlayback(
        track: activeTrack,
        url: const PlayUrl(url: 'https://cdn.test/active.mp3'),
        via: activeTrack,
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 10));
      if (h.container
              .read(cacheControllerProvider)
              .progress[activeTrack.id]
              ?.state ==
          'downloading') {
        break;
      }
    }
    h.native.emitProgress(activeTrack.id, 512 * 1024, 1024 * 1024);
    await tester.pump();

    await h.goLibrary(tester);
    await tester.tap(find.text('离线缓存'));
    await tester.pumpAndSettle();
    expect(find.text('正在缓存'), findsOneWidget);
    expect(find.text('D1'), findsOneWidget);
    expect(find.text('50%'), findsOneWidget);
    expect(find.text('512KB / 1.0MB'), findsOneWidget);
    expect(find.text('没能缓存'), findsOneWidget);
    expect(find.text('FAIL'), findsOneWidget);
    expect(find.text('模拟下载失败'), findsOneWidget);

    await tester.tap(find.byTooltip('忽略这条失败记录'));
    await tester.pumpAndSettle();
    expect(find.text('没能缓存'), findsNothing);

    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('正在缓存'), findsNothing);
    expect(find.text('正在下的歌'), findsOneWidget);
  });

  testWidgets('原生缓存不可用时缓存页给出说明和重新检查', (tester) async {
    final h = _UiHarness();
    h.native
      ..available = false
      ..unavailableMessage = '安卓端离线缓存还在路上';
    await h.pump(tester);
    await h.goLibrary(tester);
    await tester.tap(find.text('离线缓存'));
    await tester.pumpAndSettle();
    expect(find.text('这台设备还没接入离线缓存'), findsOneWidget);
    expect(find.text('安卓端离线缓存还在路上'), findsOneWidget);
    expect(find.text('重新检查'), findsOneWidget);

    await tester.tap(find.text('重新检查'));
    await tester.pumpAndSettle();
    expect(find.text('这台设备还没接入离线缓存'), findsOneWidget);
  });

  testWidgets('播放页操作药丸：账号喜欢/取消、加入账号歌单、离线缓存入口与状态', (tester) async {
    final h = _UiHarness(loggedIn: true);
    h.api.likedTracks
      ..clear()
      ..add(_withFile(kTrackB, 'file-B'));
    h.native.onSize = (url, key) => 8 * 1024 * 1024;
    await h.pump(tester);

    await h.container
        .read(playerControllerProvider.notifier)
        .playTrack(kTrackA);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MiniPlayer));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.text('正在播放'), findsOneWidget);
    expect(find.text('喜欢'), findsOneWidget);
    expect(find.text('加入歌单'), findsWidgets);
    expect(find.text('已离线 · 高品'), findsOneWidget);

    await tester.tap(find.text('喜欢'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('已喜欢'), findsOneWidget);
    expect(find.text('已加入「我喜欢」'), findsOneWidget);
    expect(
      h.container.read(cloudLibraryControllerProvider).isLikedTrack(kTrackA),
      isTrue,
    );
    expect(h.api.addListIds, <String>['1']);

    await tester.tap(find.text('已喜欢'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('已取消喜欢'), findsOneWidget);
    expect(
      h.container.read(cloudLibraryControllerProvider).isLikedTrack(kTrackA),
      isFalse,
    );
    expect(h.api.removedFileIds.single, startsWith('file-new-'));

    await tester.tap(find.text('加入歌单').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('加入账号歌单'), findsOneWidget);
    expect(find.text('稻香 · 周杰伦'), findsOneWidget);
    await tester.tap(find.text('通勤'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('已把 1 首加入「通勤」'), findsOneWidget);
    expect(h.api.addListIds.last, '2');
    expect(
      h.container.read(cloudLibraryControllerProvider).ownPlaylists.first.count,
      3,
    );

    await tester.tap(find.text('已离线 · 高品'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('边听边自动缓存 · 1 首'), findsOneWidget);
    expect(find.text('已缓存歌曲'), findsOneWidget);
  });

  testWidgets('播放页不喜欢与喜欢互斥：已喜欢时点不喜欢先取消喜欢，点喜欢会恢复推荐', (tester) async {
    final h = _UiHarness(loggedIn: true);
    h.api.likedTracks
      ..clear()
      ..add(_withFile(kTrackA, 'file-A'));
    await h.pump(tester);
    await h.container
        .read(playerControllerProvider.notifier)
        .playTrack(kTrackA);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MiniPlayer));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.text('已喜欢'), findsOneWidget, reason: '账号里已喜欢稻香');
    expect(find.byTooltip('不喜欢'), findsOneWidget);

    // 已喜欢的歌点「不喜欢」：先取消喜欢（云端），再写官方不喜欢黑名单。
    await tester.tap(find.byTooltip('不喜欢'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      h.container.read(cloudLibraryControllerProvider).isLikedTrack(kTrackA),
      isFalse,
    );
    expect(h.api.removedFileIds, <String>['file-A']);
    expect(
      h.container.read(dislikeControllerProvider).isDisliked(kTrackA),
      isTrue,
    );
    expect(find.byTooltip('已不喜欢'), findsOneWidget);
    expect(find.text('喜欢'), findsOneWidget, reason: '喜欢药丸回到未喜欢态');
    expect(find.text('已标为不喜欢，会少推类似的歌'), findsOneWidget);

    // 再点「喜欢」：清除不喜欢，恢复推荐。
    await tester.tap(find.text('喜欢'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      h.container.read(dislikeControllerProvider).isDisliked(kTrackA),
      isFalse,
    );
    expect(find.byTooltip('不喜欢'), findsOneWidget);
    expect(find.text('已喜欢'), findsOneWidget);

    // 不喜欢 → 喜欢：同样把不喜欢清掉。
    await tester.tap(find.byTooltip('不喜欢'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      h.container.read(dislikeControllerProvider).isDisliked(kTrackA),
      isTrue,
    );
    await tester.tap(find.text('喜欢'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      h.container.read(dislikeControllerProvider).isDisliked(kTrackA),
      isFalse,
    );
    expect(find.byTooltip('不喜欢'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
