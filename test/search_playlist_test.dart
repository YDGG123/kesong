import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:kesong/app/theme/theme.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/features/account/public_playlist_page.dart';
import 'package:kesong/features/library/cache_controller.dart';
import 'package:kesong/features/player/data/music_catalog.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/features/player/data/source_registry.dart';
import 'package:kesong/features/player/engine/playback_clock.dart';
import 'package:kesong/features/player/models/search_playlist.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/player/player_controller.dart';
import 'package:kesong/features/plugins/capabilities/plugin_source_adapter.dart';
import 'package:kesong/features/plugins/models/plugin_error.dart';
import 'package:kesong/features/plugins/models/plugin_manifest.dart';
import 'package:kesong/features/plugins/runtime/fake_plugin_runtime.dart';
import 'package:kesong/features/plugins/runtime/plugin_runtime.dart';
import 'package:kesong/features/search/search_controller.dart';
import 'package:kesong/features/search/widgets/search_playlist_views.dart';
import 'package:kesong/features/search/search_page.dart';
import 'package:kesong/features/update/update_controller.dart';

import 'support/fakes.dart';
import 'support/plugin_account_fakes.dart';
import 'support/plugin_test_support.dart' hide MemoryKeyValueStore;

class _SongsOnlyClient implements MusicSourceClient {
  _SongsOnlyClient(this.source);

  @override
  final MusicSource source;

  @override
  List<String> get resolveTrace => const <String>[];

  @override
  Future<SearchResult> search(
    String keyword, {
    int page = 1,
    int pageSize = 20,
  }) async => const SearchResult(tracks: <Track>[], total: 0);

  @override
  Future<PlayUrl> resolve(Track track) async =>
      PlayUrl(url: 'https://example.test/${track.ref}.mp3', format: 'mp3');

  @override
  Future<LyricFetch?> lyric(Track track) async => null;
}

class _SongsOnlyOrSongsClient extends _SongsOnlyClient {
  _SongsOnlyOrSongsClient() : super(MusicSource.kugou);

  @override
  Future<SearchResult> search(
    String keyword, {
    int page = 1,
    int pageSize = 20,
  }) async =>
      SearchResult(tracks: [_track(MusicSource.kugou, 'k1', '稻香')], total: 1);
}

SearchPlaylist _playlist(
  MusicSource source,
  String id, {
  String name = '世界之旅',
  int trackCount = 36,
  int playCount = 1284000,
}) {
  return SearchPlaylist(
    source: source,
    id: id,
    name: name,
    cover: 'https://cover.test/$source-$id.jpg',
    creator: '云村编辑部',
    trackCount: trackCount,
    playCount: playCount,
    description: '收录 36 首适合在路上听的歌',
    data: <String, dynamic>{'specialType': 0},
  );
}

Track _track(MusicSource source, String id, String title) => Track(
  id: '${source.id}:$id',
  source: source,
  title: title,
  artist: '歌手$id',
  album: '专辑$id',
  ref: id,
  duration: 200,
  cover: 'https://cover.test/$id.jpg',
);

PluginManifest _manifest() => PluginManifest.parse(
  sampleManifestMap(
    id: 'hello-music',
    sources: [
      {
        'id': 'hello-music',
        'name': 'iTunes 试听',
        'shortName': 'iTunes',
        'color': '#0E7490',
        'requires': ['search@1', 'playback.audio@1', 'lyrics@1'],
      },
    ],
  ),
);

RegisteredSource _registration(Set<String> searchMethods) => RegisteredSource(
  id: 'hello-music',
  capabilities: {
    'search@1': RegisteredCapability(
      methods: searchMethods,
      constants: const <String, Object?>{},
    ),
    'playback.audio@1': const RegisteredCapability(
      methods: {'getAudioSource'},
      constants: {'foreignSongs': false},
    ),
    'lyrics@1': const RegisteredCapability(
      methods: {'getLyrics'},
      constants: {},
    ),
  },
);

PluginSourceClient _pluginClient(
  FakePluginRuntime runtime,
  RegisteredSource registration, {
  void Function(String)? onReject,
}) {
  final manifest = _manifest();
  return PluginSourceClient(
    pluginId: manifest.id,
    pluginName: manifest.name,
    manifest: manifest,
    declaration: manifest.sources.single,
    registration: registration,
    runtime: runtime,
    onReject: onReject ?? (_) {},
  );
}

Future<FakePluginRuntime> _activateRuntime(
  Future<Object?> Function(FakeRuntimeCall call) onInvoke,
) async {
  final runtime = FakePluginRuntime(onInvoke: onInvoke);
  await runtime.activate(
    const PluginRuntimeEnvironment(
      pluginId: 'hello-music',
      pluginVersion: '1.0.0',
      code: '',
      filename: 'index.js',
      appVersion: '1.1.0',
      platform: 'android',
      osVersion: '15',
      language: 'zh-Hans',
      deviceId: 'd',
      storage: {},
      localeStrings: {},
    ),
    onHostRequest: (_) async => null,
  );
  return runtime;
}

void _setViewSize(WidgetTester tester, double width, double height) {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = Size(width * 2, height * 2);
}

class _Harness {
  _Harness({required MusicCatalog catalog}) {
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        cacheNativeProvider.overrideWithValue(FakeCacheNative()),
        playbackClockProvider.overrideWithValue(clock),
        playbackRetryDelayProvider.overrideWithValue(Duration.zero),
        playerEngineProvider.overrideWithValue(engine),
        musicCatalogProvider.overrideWithValue(catalog),
        sourceRegistryProvider.overrideWithValue(testSourceDescriptors()),
        updateAutoCheckEnabledProvider.overrideWithValue(false),
        ...pluginAccountOverrides(loggedIn: false),
      ],
    );
  }

  final MemoryKeyValueStore store = MemoryKeyValueStore();
  final FakePlayerEngine engine = FakePlayerEngine();
  late final PlaybackClock clock = PlaybackClock(nowMicros: () => 0);
  late final ProviderContainer container;

  Future<void> pump(
    WidgetTester tester,
    Widget home, {
    double width = 390,
    double height = 844,
  }) async {
    _setViewSize(tester, width, height);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: kesongLightTheme,
          home: Material(child: home),
        ),
      ),
    );
    await tester.pump();
  }

  void cleanup(WidgetTester tester) {
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      clock.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetViewPadding();
      tester.view.resetDevicePixelRatio();
    });
  }
}

void main() {
  group('parsePlaylistDto', () {
    test('兼容 id 数字/字符串、coverUrl/cover 与 data 透传', () {
      final playlist = parsePlaylistDto(
        {
          'id': 8200996862,
          'name': ' 世界之旅 ',
          'cover': 'https://cover.test/a.jpg',
          'creator': ' 云村编辑部 ',
          'trackCount': '36',
          'playCount': 1284000,
          'description': ' 简介 ',
          'data': {'specialType': 5, 'subscribed': true},
        },
        sourceId: 'netease',
        source: MusicSource.netease,
      );
      expect(playlist, isNotNull);
      expect(playlist!.id, '8200996862');
      expect(playlist.name, '世界之旅');
      expect(playlist.cover, 'https://cover.test/a.jpg');
      expect(playlist.creator, '云村编辑部');
      expect(playlist.trackCount, 36);
      expect(playlist.playCount, 1284000);
      expect(playlist.description, '简介');
      expect(playlist.key, 'netease:8200996862');
      expect(playlist.toPluginDto()['data'], {
        'specialType': 5,
        'subscribed': true,
      });
      expect(playlist.toPluginDto()['coverUrl'], 'https://cover.test/a.jpg');
    });

    test('缺 id/名称、非法 data 被拒绝并记录原因', () {
      final reasons = <String>[];
      SearchPlaylist? parse(Object? raw) => parsePlaylistDto(
        raw,
        sourceId: 'qq',
        source: MusicSource.qq,
        onReject: reasons.add,
      );
      expect(parse(null), isNull);
      expect(parse({'name': '缺 id'}), isNull);
      expect(parse({'id': '', 'name': '空 id'}), isNull);
      expect(parse({'id': 1, 'name': '   '}), isNull);
      final tooBig = parse({
        'id': 1,
        'name': '大 data',
        'data': {'blob': 'x' * (kMaxPlaylistDataBytes + 1)},
      });
      expect(tooBig, isNull);
      expect(reasons.any((reason) => reason.contains('16 KB')), isTrue);
      final minimal = parse({'id': 2, 'name': '最简'});
      expect(minimal!.cover, isNull);
      expect(minimal.creator, '');
      expect(minimal.data, isEmpty);
    });
  });

  group('PluginSourceClient 歌单能力', () {
    test('searchPlaylists：参数/映射/过滤非法项/错误码透传', () async {
      final runtime = await _activateRuntime((call) async {
        expect(call.capability, 'search@1');
        if (call.method == 'searchPlaylists') {
          if (call.args[0] == '要登录') {
            throw const PluginException('auth-required', 'QQ 音乐需要登录');
          }
          expect(call.args, ['旅行', 2, 10]);
          return {
            'items': [
              {'id': 'pl1', 'name': '世界之旅', 'trackCount': 36},
              {'id': '', 'name': '缺 id'},
            ],
            'total': 24,
            'hasMore': true,
          };
        }
        if (call.method == 'getPlaylistTracks') {
          // 插件应收到宿主透传的公开歌单 DTO（含 data）。
          final dto = call.args[0] as Map;
          expect(dto['id'], 'pl1');
          expect(dto['name'], '世界之旅');
          expect(dto['data'], {'specialType': 5});
          expect(call.args.sublist(1), [2, 100]);
          return {
            'items': [
              {
                'id': 's1',
                'title': '晴天',
                'artists': [
                  {'name': '周杰伦'},
                ],
              },
            ],
            'total': 3,
            'hasMore': false,
          };
        }
        throw StateError('unexpected ${call.method}');
      });
      final registration = _registration(const {
        'searchSongs',
        'searchPlaylists',
        'getPlaylistTracks',
      });
      final rejected = <String>[];
      final client = _pluginClient(
        runtime,
        registration,
        onReject: rejected.add,
      );
      final result = await client.searchPlaylists('旅行', page: 2, pageSize: 10);
      expect(result.playlists, hasLength(1));
      expect(result.playlists.single.name, '世界之旅');
      expect(result.total, 24);
      expect(result.hasMore, isTrue);
      expect(rejected, hasLength(1), reason: '缺 id 的歌单被拒');

      final playlist = SearchPlaylist(
        source: client.source,
        id: 'pl1',
        name: '世界之旅',
        data: const <String, dynamic>{'specialType': 5},
      );
      final tracks = await client.getPublicPlaylistTracks(
        playlist,
        page: 2,
        pageSize: 100,
      );
      expect(tracks.tracks.single.title, '晴天');
      expect(tracks.total, 3);
      expect(tracks.hasMore, isFalse);

      await expectLater(
        client.searchPlaylists('要登录'),
        throwsA(
          isA<SourceException>()
              .having((e) => e.code, 'code', kSourceErrorAuthRequired)
              .having((e) => e.message, 'message', 'QQ 音乐需要登录'),
        ),
      );
      // 别的来源的歌单不能拿这个客户端读。
      await expectLater(
        client.getPublicPlaylistTracks(
          SearchPlaylist(source: MusicSource.qq, id: 'x', name: '别家'),
        ),
        throwsA(isA<SourceException>()),
      );
    });

    test(
      '旧插件未实现 searchPlaylists/getPlaylistTracks：返回 unsupported 语义错误',
      () async {
        final runtime = await _activateRuntime((call) async => null);
        final client = _pluginClient(
          runtime,
          _registration(const {'searchSongs'}),
        );
        await expectLater(
          client.searchPlaylists('旅行'),
          throwsA(
            isA<SourceException>()
                .having((e) => e.code, 'code', kSourceErrorUnsupported)
                .having((e) => e.message, 'message', contains('暂不支持搜索歌单')),
          ),
        );
        await expectLater(
          client.getPublicPlaylistTracks(_playlist(client.source, '1')),
          throwsA(
            isA<SourceException>().having(
              (e) => e.code,
              'code',
              kSourceErrorUnsupported,
            ),
          ),
        );
        // 返回格式异常也不会崩溃
        final bad = await _activateRuntime((call) async => {'items': '不是列表'});
        final badClient = _pluginClient(
          bad,
          _registration(const {'searchPlaylists', 'getPlaylistTracks'}),
        );
        await expectLater(
          badClient.searchPlaylists('x'),
          throwsA(
            isA<SourceException>().having(
              (e) => e.message,
              'message',
              contains('格式不对'),
            ),
          ),
        );
        await expectLater(
          badClient.getPublicPlaylistTracks(
            SearchPlaylist(source: badClient.source, id: '1', name: 'x'),
          ),
          throwsA(
            isA<SourceException>().having(
              (e) => e.message,
              'message',
              contains('格式不对'),
            ),
          ),
        );
      },
    );
  });

  group('跨平台歌单聚合', () {
    test('同名歌单不合并去重，按来源交错混排并累加总数', () async {
      final netease = FakeSourceClient(
        MusicSource.netease,
        onSearchPlaylists: (keyword, page, pageSize) async =>
            PlaylistSearchResult(
              playlists: [
                _playlist(MusicSource.netease, 'same', name: '同名歌单'),
                _playlist(MusicSource.netease, 'n2', name: '网易第二张'),
              ],
              total: 20,
              hasMore: true,
            ),
      );
      final qq = FakeSourceClient(
        MusicSource.qq,
        onSearchPlaylists: (keyword, page, pageSize) async =>
            PlaylistSearchResult(
              playlists: [
                _playlist(MusicSource.qq, 'same', name: '同名歌单'),
                _playlist(MusicSource.qq, 'q2', name: 'QQ第二张'),
                _playlist(MusicSource.qq, 'q3', name: 'QQ第三张'),
              ],
              total: 30,
              hasMore: true,
            ),
      );
      final catalog = MusicCatalog(
        clients: {MusicSource.netease: netease, MusicSource.qq: qq},
      );
      final result = await catalog.searchPlaylists('旅行');
      expect(result.states.every((state) => state.ok), isTrue);
      expect(result.items, hasLength(5));
      expect(result.rawCount, 5);
      expect(result.total, 50);
      // 交错：N1、Q1、N2、Q2、Q3，两张同名歌单都保留。
      expect(result.items.map((item) => '${item.source.id}:${item.id}'), [
        'netease:same',
        'qq:same',
        'netease:n2',
        'qq:q2',
        'qq:q3',
      ]);
      expect(result.hasMore(page: 1, pageSize: 12), isTrue);
    });

    test('单源鉴权/不支持/失败不拖累其他源，并保留分类与 hasMore 兜底', () async {
      final auth = FakeSourceClient(
        MusicSource.qq,
        onSearchPlaylists: (keyword, page, pageSize) async =>
            throw const SourceException(
              'QQ 音乐需要登录',
              code: kSourceErrorAuthRequired,
            ),
      );
      final ok = FakeSourceClient(
        MusicSource.netease,
        onSearchPlaylists: (keyword, page, pageSize) async =>
            PlaylistSearchResult(
              playlists: [_playlist(MusicSource.netease, 'n1')],
              total: 1,
              hasMore: false,
            ),
      );
      final catalog = MusicCatalog(
        clients: {
          MusicSource.netease: ok,
          MusicSource.qq: auth,
          MusicSource.kugou: _SongsOnlyClient(MusicSource.kugou),
          MusicSource.kuwo: _SongsOnlyClient(MusicSource.kuwo),
        },
      );
      final result = await catalog.searchPlaylists('旅行');
      expect(result.allFailed, isFalse);
      expect(result.items.map((p) => p.source), [MusicSource.netease]);
      final qqState = result.states.firstWhere(
        (state) => state.source == MusicSource.qq,
      );
      expect(qqState.isAuthRequired, isTrue);
      expect(qqState.error, 'QQ 音乐需要登录');
      final kugouState = result.states.firstWhere(
        (state) => state.source == MusicSource.kugou,
      );
      expect(kugouState.isUnsupported, isTrue);
      expect(result.hasMore(page: 1, pageSize: 12), isFalse);

      // 只搜单源时只返回该源状态；无此源时状态为空且 allFailed=false。
      final onlyAuth = await catalog.searchPlaylists(
        '旅行',
        source: MusicSource.qq,
      );
      expect(onlyAuth.items, isEmpty);
      expect(onlyAuth.allFailed, isTrue);
      expect(onlyAuth.failed.single.isAuthRequired, isTrue);
      final missing = await catalog.searchPlaylists(
        '旅行',
        source: const MusicSource('unknown'),
      );
      expect(missing.states, isEmpty);
      expect(missing.allFailed, isFalse);
    });
  });

  group('搜索控制器歌单 tab', () {
    late MemoryKeyValueStore store;

    ProviderContainer makeContainer(MusicCatalog catalog) {
      store = MemoryKeyValueStore();
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          musicCatalogProvider.overrideWithValue(catalog),
        ],
      );
      addTearDown(container.dispose);
      return container;
    }

    test('切 tab 保留已加载结果不重搜；换词/换源重置两 tab 且只搜当前 tab', () async {
      final songCalls = <String>[];
      final playlistCalls = <String>[];
      final catalog = MusicCatalog(
        clients: {
          MusicSource.kugou: FakeSourceClient(
            MusicSource.kugou,
            onSearch: (keyword) async {
              songCalls.add('kugou:$keyword');
              return SearchResult(
                tracks: [_track(MusicSource.kugou, 'k1', keyword)],
                total: 1,
              );
            },
            onSearchPlaylists: (keyword, page, pageSize) async {
              playlistCalls.add('kugou:$keyword:$page');
              return PlaylistSearchResult(
                playlists: [
                  _playlist(MusicSource.kugou, 'same', name: '$keyword 歌单'),
                ],
                total: 1,
                hasMore: false,
              );
            },
          ),
          MusicSource.qq: FakeSourceClient(
            MusicSource.qq,
            onSearch: (keyword) async {
              songCalls.add('qq:$keyword');
              return SearchResult(
                tracks: [_track(MusicSource.qq, 'q1', keyword)],
                total: 1,
              );
            },
            onSearchPlaylists: (keyword, page, pageSize) async {
              playlistCalls.add('qq:$keyword:$page');
              return PlaylistSearchResult(
                playlists: [
                  _playlist(MusicSource.qq, 'same', name: '$keyword 歌单'),
                ],
                total: 1,
                hasMore: false,
              );
            },
          ),
        },
      );
      final container = makeContainer(catalog);
      final controller = container.read(searchControllerProvider.notifier);

      await controller.submit('旅行');
      var state = container.read(searchControllerProvider);
      expect(state.phase, SearchPhase.ready);
      expect(state.playlistPhase, SearchPhase.idle, reason: '默认只搜歌曲 tab');
      expect(songCalls, ['kugou:旅行', 'qq:旅行']);
      expect(playlistCalls, isEmpty);

      await controller.setKind(SearchKind.playlists);
      state = container.read(searchControllerProvider);
      expect(state.kind, SearchKind.playlists);
      expect(state.playlistPhase, SearchPhase.ready);
      expect(state.playlists, hasLength(2));
      expect(playlistCalls, ['kugou:旅行:1', 'qq:旅行:1']);
      expect(songCalls, hasLength(2), reason: '切 tab 不重搜歌曲');

      await controller.setKind(SearchKind.songs);
      expect(container.read(searchControllerProvider).tracks, hasLength(2));
      expect(songCalls, hasLength(2), reason: '切回已加载 tab 不重搜');
      await controller.setKind(SearchKind.playlists);
      expect(container.read(searchControllerProvider).playlists, hasLength(2));
      expect(playlistCalls, hasLength(2), reason: '切回歌单 tab 不重搜');

      // 换关键词：两个 tab 都清空，只搜当前（歌单）tab。
      playlistCalls.clear();
      songCalls.clear();
      await controller.submit('新词');
      state = container.read(searchControllerProvider);
      expect(state.query, '新词');
      expect(state.kind, SearchKind.playlists);
      expect(state.phase, SearchPhase.idle);
      expect(state.tracks, isEmpty);
      expect(state.playlistPhase, SearchPhase.ready);
      expect(songCalls, isEmpty);
      expect(playlistCalls, ['kugou:新词:1', 'qq:新词:1']);

      // 切回歌曲时因为被重置，懒加载新词歌曲。
      await controller.setKind(SearchKind.songs);
      state = container.read(searchControllerProvider);
      expect(state.phase, SearchPhase.ready);
      expect(songCalls, ['kugou:新词', 'qq:新词']);
      expect(playlistCalls, hasLength(2), reason: '切到歌曲不重搜歌单');

      // 换来源：同样重置两 tab，只搜当前（歌曲）tab。
      songCalls.clear();
      await controller.setSource(MusicSource.qq);
      state = container.read(searchControllerProvider);
      expect(state.source, MusicSource.qq);
      expect(state.phase, SearchPhase.ready);
      expect(state.playlistPhase, SearchPhase.idle);
      expect(songCalls, ['qq:新词']);
    });

    test('歌单懒加载分页：追加去重、保留页码，整页重复时收尾', () async {
      var calls = 0;
      final catalog = MusicCatalog(
        clients: {
          MusicSource.netease: FakeSourceClient(
            MusicSource.netease,
            onSearchPlaylists: (keyword, page, pageSize) async {
              calls++;
              if (page == 1) {
                return PlaylistSearchResult(
                  playlists: [
                    for (var i = 0; i < 3; i++)
                      _playlist(MusicSource.netease, 'p$i', name: '歌单$i'),
                  ],
                  total: 5,
                  hasMore: true,
                );
              }
              return PlaylistSearchResult(
                playlists: [
                  _playlist(MusicSource.netease, 'p2', name: '重复'),
                  _playlist(MusicSource.netease, 'p3', name: '歌单3'),
                  _playlist(MusicSource.netease, 'p4', name: '歌单4'),
                ],
                total: 5,
                hasMore: false,
              );
            },
          ),
        },
      );
      final container = makeContainer(catalog);
      final controller = container.read(searchControllerProvider.notifier);
      await controller.submit('旅行');
      await controller.setKind(SearchKind.playlists);
      var state = container.read(searchControllerProvider);
      expect(state.playlists, hasLength(3));
      expect(state.playlistHasMore, isTrue);

      await controller.loadMore();
      state = container.read(searchControllerProvider);
      expect(calls, 2);
      expect(state.playlistPage, 2);
      expect(state.playlists.map((p) => p.id), ['p0', 'p1', 'p2', 'p3', 'p4']);
      expect(state.playlistHasMore, isFalse);
    });

    test('单源需登录进入错误态并可重试；全部来源只跳过需登录的平台', () async {
      var attempts = 0;
      var loggedIn = false;
      final qq = FakeSourceClient(
        MusicSource.qq,
        onSearchPlaylists: (keyword, page, pageSize) async {
          attempts++;
          if (!loggedIn) {
            throw const SourceException(
              'QQ 音乐需要登录',
              code: kSourceErrorAuthRequired,
            );
          }
          return PlaylistSearchResult(
            playlists: [_playlist(MusicSource.qq, 'q1')],
            total: 1,
            hasMore: false,
          );
        },
      );
      final netease = FakeSourceClient(
        MusicSource.netease,
        onSearchPlaylists: (keyword, page, pageSize) async =>
            PlaylistSearchResult(
              playlists: [_playlist(MusicSource.netease, 'n1')],
              total: 1,
              hasMore: false,
            ),
      );
      final catalog = MusicCatalog(
        clients: {MusicSource.qq: qq, MusicSource.netease: netease},
      );
      final container = makeContainer(catalog);
      final controller = container.read(searchControllerProvider.notifier);

      // 全部来源：QQ 需要登录，但网易云照常出结果。
      await controller.submit('旅行');
      await controller.setKind(SearchKind.playlists);
      var state = container.read(searchControllerProvider);
      expect(state.playlistPhase, SearchPhase.ready);
      expect(state.playlists.single.source, MusicSource.netease);
      final qqState = state.playlistStates.firstWhere(
        (item) => item.source == MusicSource.qq,
      );
      expect(qqState.isAuthRequired, isTrue);

      // 单源 QQ：整 tab 进入错误态并携带 auth-required 分类。
      await controller.setSource(MusicSource.qq);
      state = container.read(searchControllerProvider);
      expect(state.playlistPhase, SearchPhase.error);
      expect(state.playlistError, 'QQ 音乐需要登录');
      expect(state.playlistStates.single.isAuthRequired, isTrue);

      // 登录后 retryActive 只重试当前来源并成功。
      loggedIn = true;
      await controller.retryActive();
      state = container.read(searchControllerProvider);
      expect(state.playlistPhase, SearchPhase.ready);
      expect(state.playlists.single.id, 'q1');
      expect(attempts, 3);
    });

    test('旧插件不支持歌单搜索：单源错误态标记 unsupported', () async {
      final catalog = MusicCatalog(
        clients: {MusicSource.kugou: _SongsOnlyClient(MusicSource.kugou)},
      );
      final container = makeContainer(catalog);
      final controller = container.read(searchControllerProvider.notifier);
      await controller.submit('旅行');
      await controller.setSource(MusicSource.kugou);
      await controller.setKind(SearchKind.playlists);
      final state = container.read(searchControllerProvider);
      expect(state.playlistPhase, SearchPhase.error);
      expect(state.playlistStates.single.isUnsupported, isTrue);
      expect(state.playlistError, contains('暂不支持搜索歌单'));
      // 歌曲 tab 仍可看
      await controller.setKind(SearchKind.songs);
      expect(container.read(searchControllerProvider).phase, SearchPhase.ready);
    });
  });

  group('发现页搜索歌单 UI 与公开歌单详情', () {
    testWidgets('竖屏搜索页：歌曲/歌单分段、同名不去重卡片、切回不重搜且不溢出', (tester) async {
      var songSearchCalls = 0;
      var playlistSearchCalls = 0;
      final catalog = MusicCatalog(
        clients: {
          MusicSource.kugou: FakeSourceClient(
            MusicSource.kugou,
            onSearch: (keyword) async {
              songSearchCalls++;
              return SearchResult(
                tracks: [_track(MusicSource.kugou, 'k1', '稻香')],
                total: 1,
              );
            },
            onSearchPlaylists: (keyword, page, pageSize) async {
              playlistSearchCalls++;
              return PlaylistSearchResult(
                playlists: [_playlist(MusicSource.kugou, 'same', name: '同名歌单')],
                total: 1,
                hasMore: false,
              );
            },
          ),
          MusicSource.qq: FakeSourceClient(
            MusicSource.qq,
            onSearch: (keyword) async {
              songSearchCalls++;
              return SearchResult(
                tracks: [_track(MusicSource.qq, 'q1', '晴天')],
                total: 1,
              );
            },
            onSearchPlaylists: (keyword, page, pageSize) async {
              playlistSearchCalls++;
              return PlaylistSearchResult(
                playlists: [
                  _playlist(MusicSource.qq, 'same', name: '同名歌单'),
                  _playlist(MusicSource.qq, 'q2', name: 'QQ 独家歌单'),
                ],
                total: 2,
                hasMore: false,
              );
            },
          ),
          MusicSource.kuwo: FakeSourceClient(MusicSource.kuwo),
        },
      );
      final harness = _Harness(catalog: catalog);
      harness.cleanup(tester);
      await harness.pump(tester, const SearchPage());
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(find.byType(TextField).first);
      await tester.pump();
      await tester.enterText(find.byType(TextField).first, '旅行');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('稻香'), findsOneWidget);
      expect(songSearchCalls, greaterThan(0));
      expect(playlistSearchCalls, 0);

      // 分段条按设计稿铺满一行：两半均分、带图标、竖屏高 40。
      final songsTab = find.byKey(const ValueKey<String>('search-kind-songs'));
      final playlistsTab = find.byKey(
        const ValueKey<String>('search-kind-playlists'),
      );
      expect(tester.getSize(find.byType(SearchKindSegment)).height, 40);
      expect(tester.getSize(songsTab).height, 32);
      expect(tester.getSize(songsTab).width, greaterThan(140));
      expect(tester.getSize(playlistsTab).width, greaterThan(140));
      expect(
        find.descendant(
          of: songsTab,
          matching: find.byIcon(Icons.music_note_rounded),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: playlistsTab,
          matching: find.byIcon(Icons.queue_music_rounded),
        ),
        findsOneWidget,
      );

      // 切歌单 tab：双列卡片、同名歌单来自不同平台各自显示。
      await tester.tap(
        find.byKey(const ValueKey<String>('search-kind-playlists')),
      );
      await tester.pump();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey<String>('search-playlist-card-kugou:same')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('search-playlist-card-qq:same')),
        findsOneWidget,
      );
      expect(find.text('QQ 独家歌单'), findsOneWidget);
      expect(find.text('云村编辑部 · 36 首'), findsWidgets);
      expect(playlistSearchCalls, 2, reason: '酷狗 + QQ 各搜一次');
      final playlistCallsAfter = playlistSearchCalls;
      final songCallsAfter = songSearchCalls;

      // 切回歌曲 tab 不重搜歌曲，再切回歌单也不重搜歌单。
      await tester.tap(find.byKey(const ValueKey<String>('search-kind-songs')));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('稻香'), findsOneWidget);
      expect(songSearchCalls, songCallsAfter);
      await tester.tap(
        find.byKey(const ValueKey<String>('search-kind-playlists')),
      );
      await tester.pump();
      await tester.pumpAndSettle();
      expect(playlistSearchCalls, playlistCallsAfter);
      expect(tester.takeException(), isNull);
    });

    testWidgets('单源歌单为空可直接搜全部音源并保留关键词', (tester) async {
      final catalog = MusicCatalog(
        clients: {
          MusicSource.kugou: FakeSourceClient(
            MusicSource.kugou,
            onSearch: (keyword) async => SearchResult(
              tracks: [_track(MusicSource.kugou, 'k1', '稻香')],
              total: 1,
            ),
            onSearchPlaylists: (keyword, page, pageSize) async =>
                PlaylistSearchResult(
                  playlists: [_playlist(MusicSource.kugou, 'p1', name: '酷狗歌单')],
                  total: 1,
                  hasMore: false,
                ),
          ),
          MusicSource.qq: FakeSourceClient(
            MusicSource.qq,
            onSearch: (keyword) async =>
                SearchResult(tracks: <Track>[], total: 0),
            onSearchPlaylists: (keyword, page, pageSize) async =>
                PlaylistSearchResult(
                  playlists: const <SearchPlaylist>[],
                  total: 0,
                  hasMore: false,
                ),
          ),
          MusicSource.kuwo: FakeSourceClient(MusicSource.kuwo),
        },
      );
      final harness = _Harness(catalog: catalog);
      harness.cleanup(tester);
      await harness.pump(tester, const SearchPage());
      await tester.tap(find.byType(TextField).first);
      await tester.pump();
      final controller = harness.container.read(
        searchControllerProvider.notifier,
      );
      await controller.submit('旅行');
      await controller.setSource(MusicSource.qq);
      await controller.setKind(SearchKind.playlists);
      await tester.pumpAndSettle();

      expect(find.text('没找到“旅行”的歌单'), findsOneWidget);
      expect(find.text('搜全部音源'), findsOneWidget);

      await tester.tap(find.text('搜全部音源'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('search-playlist-card-kugou:p1')),
        findsOneWidget,
      );
      expect(harness.container.read(searchControllerProvider).query, '旅行');
      expect(tester.takeException(), isNull);
    });

    testWidgets('竖屏单源歌单需登录：提示卡两个出口，先看歌曲回到歌曲 tab', (tester) async {
      var qqSongCalls = 0;
      var qqPlaylistCalls = 0;
      final catalog = MusicCatalog(
        clients: {
          MusicSource.kugou: FakeSourceClient(MusicSource.kugou),
          MusicSource.qq: FakeSourceClient(
            MusicSource.qq,
            onSearch: (keyword) async {
              qqSongCalls++;
              return SearchResult(
                tracks: [_track(MusicSource.qq, 'q1', '晴天')],
                total: 1,
              );
            },
            onSearchPlaylists: (keyword, page, pageSize) async {
              qqPlaylistCalls++;
              throw const SourceException(
                'QQ 音乐需要登录',
                code: kSourceErrorAuthRequired,
              );
            },
          ),
          MusicSource.kuwo: FakeSourceClient(MusicSource.kuwo),
        },
      );
      final harness = _Harness(catalog: catalog);
      harness.cleanup(tester);
      await harness.pump(tester, const SearchPage());
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(find.byType(TextField).first);
      await tester.pump();
      await tester.enterText(find.byType(TextField).first, '旅行');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      // 选 QQ 来源：会按单源重新搜一次歌曲
      await tester.tap(find.text('QQ').first);
      await tester.pumpAndSettle();
      expect(qqSongCalls, 2);
      final songCallsAfterSelect = qqSongCalls;
      await tester.tap(
        find.byKey(const ValueKey<String>('search-kind-playlists')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(qqPlaylistCalls, 1);
      expect(find.text('登录 QQ 音乐后搜索歌单'), findsOneWidget);
      expect(find.text('去登录 QQ 音乐'), findsOneWidget);
      expect(find.text('先看歌曲结果'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('search-playlist-show-songs')),
      );
      await tester.pumpAndSettle();
      expect(find.text('晴天'), findsOneWidget);
      expect(qqSongCalls, songCallsAfterSelect, reason: '歌曲结果已缓存，不重新请求');
      expect(tester.takeException(), isNull);
    });

    testWidgets('竖屏单源旧插件不支持搜歌单：提示不支持并可看歌曲', (tester) async {
      final catalog = MusicCatalog(
        clients: {
          MusicSource.kugou: _SongsOnlyOrSongsClient(),
          MusicSource.qq: FakeSourceClient(MusicSource.qq),
          MusicSource.kuwo: FakeSourceClient(MusicSource.kuwo),
        },
      );
      final harness = _Harness(catalog: catalog);
      harness.cleanup(tester);
      await harness.pump(tester, const SearchPage());
      await tester.tap(find.byType(TextField).first);
      await tester.pump();
      final controller = harness.container.read(
        searchControllerProvider.notifier,
      );
      await controller.submit('旅行');
      await controller.setSource(MusicSource.kugou);
      await controller.setKind(SearchKind.playlists);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('酷狗暂不支持搜索歌单'), findsOneWidget);
      expect(find.text('先看歌曲结果'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('search-playlist-show-songs')),
      );
      await tester.pumpAndSettle();
      expect(find.text('稻香'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('横屏搜索歌单：926×428 与 844×390 都不溢出，卡片 2 列展示', (tester) async {
      final catalog = MusicCatalog(
        clients: {
          MusicSource.kugou: FakeSourceClient(
            MusicSource.kugou,
            onSearch: (keyword) async => SearchResult(
              tracks: [_track(MusicSource.kugou, 'k1', '稻香')],
              total: 1,
            ),
            onSearchPlaylists: (keyword, page, pageSize) async =>
                PlaylistSearchResult(
                  playlists: [
                    for (var i = 0; i < 4; i++)
                      _playlist(MusicSource.kugou, 'k$i', name: '酷狗歌单$i'),
                  ],
                  total: 4,
                  hasMore: false,
                ),
          ),
          MusicSource.qq: FakeSourceClient(
            MusicSource.qq,
            onSearch: (keyword) async => SearchResult(
              tracks: [_track(MusicSource.qq, 'q1', '晴天')],
              total: 1,
            ),
            onSearchPlaylists: (keyword, page, pageSize) async =>
                PlaylistSearchResult(
                  playlists: [
                    for (var i = 0; i < 4; i++)
                      _playlist(MusicSource.qq, 'q$i', name: 'QQ歌单$i'),
                  ],
                  total: 4,
                  hasMore: false,
                ),
          ),
          MusicSource.kuwo: FakeSourceClient(MusicSource.kuwo),
        },
      );
      for (final (w, h) in const <(double, double)>[(926, 428), (844, 390)]) {
        final harness = _Harness(catalog: catalog);
        harness.cleanup(tester);
        await harness.pump(tester, const SearchPage(), width: w, height: h);
        await tester.tap(find.byType(TextField).first);
        await tester.pump();
        final controller = harness.container.read(
          searchControllerProvider.notifier,
        );
        await controller.submit('旅行');
        await controller.setKind(SearchKind.playlists);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '横屏 $w×$h');
        expect(
          find.byKey(const ValueKey<String>('search-kind-playlists')),
          findsOneWidget,
        );
        expect(
          tester.getSize(find.byType(SearchKindSegment)),
          const Size(182, 36),
          reason: '横屏分段条按设计稿固定 182×36',
        );
        expect(
          tester
              .getSize(find.byKey(const ValueKey<String>('search-kind-songs')))
              .height,
          28,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey<String>('search-kind-songs')),
            matching: find.byIcon(Icons.music_note_rounded),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('search-playlist-card-kugou:k0')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('search-playlist-card-qq:q0')),
          findsOneWidget,
        );
      }
    });

    testWidgets('公开歌单详情竖屏：头部身份、账号提示、曲目、分页加载与重试恢复', (tester) async {
      var calls = 0;
      var shouldFail = true;
      final tracks = [
        _track(MusicSource.qq, 's1', '晴天'),
        _track(MusicSource.qq, 's2', '夜曲'),
      ];
      final qq = FakeSourceClient(
        MusicSource.qq,
        onPublicPlaylistTracks: (playlist, page, pageSize) async {
          calls++;
          if (shouldFail) {
            shouldFail = false;
            throw const SourceException('网络开小差了');
          }
          if (page == 1) {
            return SearchResult(tracks: tracks, total: 4, hasMore: true);
          }
          return SearchResult(
            tracks: [
              tracks.first,
              _track(MusicSource.qq, 's3', '七里香'),
              _track(MusicSource.qq, 's4', '花海'),
            ],
            total: 4,
            hasMore: false,
          );
        },
      );
      final catalog = MusicCatalog(
        clients: {MusicSource.qq: qq, MusicSource.kugou: FakeKugouClient()},
      );
      final playlist = _playlist(MusicSource.qq, '7039749142');
      final harness = _Harness(catalog: catalog);
      harness.cleanup(tester);
      await harness.pump(tester, PublicPlaylistPage(playlist: playlist));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('歌单详情'), findsOneWidget);
      expect(find.text('QQ 音乐 · 公开歌单'), findsOneWidget);
      expect(find.text('世界之旅'), findsOneWidget);
      expect(find.text('云村编辑部'), findsOneWidget);
      expect(find.textContaining('不会切换你当前的账号'), findsOneWidget);
      expect(find.text('歌单没读到'), findsOneWidget);

      // 重试成功：头部保留，曲目列表出现，分页可继续加载且重复曲目去掉。
      await tester.tap(find.text('重试').last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('晴天'), findsOneWidget);
      expect(find.text('夜曲'), findsOneWidget);
      expect(find.textContaining('已加载 2 首'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('public-playlist-load-more')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('七里香'), findsOneWidget);
      expect(find.text('花海'), findsOneWidget);
      expect(find.text('晴天'), findsOneWidget, reason: '第二页重复曲目应去重');
      expect(calls, 3);
    });

    testWidgets('公开歌单详情需要登录：提示条和列表区都给出登录入口，不切当前账号', (tester) async {
      final qq = FakeSourceClient(
        MusicSource.qq,
        onPublicPlaylistTracks: (playlist, page, pageSize) async {
          throw const SourceException(
            'QQ 音乐需要登录',
            code: kSourceErrorAuthRequired,
          );
        },
      );
      final catalog = MusicCatalog(
        clients: {MusicSource.qq: qq, MusicSource.kugou: FakeKugouClient()},
      );
      final playlist = _playlist(MusicSource.qq, '7039749142');
      final harness = _Harness(catalog: catalog);
      harness.cleanup(tester);
      await harness.pump(tester, PublicPlaylistPage(playlist: playlist));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('需要登录 QQ 音乐'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('public-playlist-login-hint')),
        findsOneWidget,
      );
      expect(find.textContaining('不会切换'), findsNothing);
      expect(find.textContaining('需要先登录 QQ 音乐'), findsOneWidget);
    });

    testWidgets('公开歌单详情空态与横屏：左列身份保留，右列曲目 46pt 行不溢出', (tester) async {
      var empty = true;
      final qq = FakeSourceClient(
        MusicSource.qq,
        onPublicPlaylistTracks: (playlist, page, pageSize) async {
          if (empty) {
            return const SearchResult(
              tracks: <Track>[],
              total: 0,
              hasMore: false,
            );
          }
          return SearchResult(
            tracks: [
              _track(MusicSource.qq, 's1', '晴天'),
              _track(MusicSource.qq, 's2', '夜曲'),
            ],
            total: 2,
            hasMore: false,
          );
        },
      );
      final catalog = MusicCatalog(
        clients: {MusicSource.qq: qq, MusicSource.kugou: FakeKugouClient()},
      );
      final playlist = _playlist(MusicSource.qq, '7039749142');

      // 竖屏空态
      final portrait = _Harness(catalog: catalog);
      portrait.cleanup(tester);
      await portrait.pump(tester, PublicPlaylistPage(playlist: playlist));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('这张歌单还是空的'), findsOneWidget);
      await portrait.pump(tester, const SizedBox.shrink());

      // 横屏有曲目：926×428 与 844×390 都不溢出
      empty = false;
      for (final (w, h) in const <(double, double)>[(926, 428), (844, 390)]) {
        final harness = _Harness(catalog: catalog);
        harness.cleanup(tester);
        await harness.pump(
          tester,
          PublicPlaylistPage(playlist: playlist),
          width: w,
          height: h,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '公开歌单横屏 $w×$h');
        expect(find.text('歌单详情'), findsOneWidget);
        expect(find.text('QQ 音乐 · 公开歌单'), findsOneWidget);
        expect(
          find.byKey(
            const ValueKey<String>('public-playlist-landscape-track-0'),
          ),
          findsOneWidget,
        );
        expect(find.text('晴天'), findsOneWidget);
        expect(find.textContaining('不切当前账号'), findsOneWidget);
      }
    });
  });
}
