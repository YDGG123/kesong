import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/player/data/aggregate_search.dart';
import 'package:kesong/features/player/data/community_resolvers.dart';
import 'package:kesong/features/player/data/lyric_fallback.dart';
import 'package:kesong/features/player/data/music_catalog.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/player/player_controller.dart';
import 'package:kesong/features/search/search_controller.dart';

import 'support/fakes.dart';

Track _t(
  MusicSource source,
  String ref,
  String title, {
  String artist = '周杰伦',
  double? duration = 223,
  String? quality,
  bool vip = false,
  String? cover,
  List<Track> alts = const <Track>[],
}) {
  return Track(
    id: '${source.id}:$ref',
    source: source,
    title: title,
    artist: artist,
    ref: ref,
    duration: duration,
    quality: quality,
    vip: vip,
    cover: cover,
    alts: alts,
  );
}

class _FakeResolver implements CommunityResolver {
  _FakeResolver({this.id = 'fake', this.name = '阿汤', required this.onResolve});

  @override
  final String id;
  @override
  final String name;
  @override
  Set<MusicSource> get supports => const <MusicSource>{MusicSource.kugou};
  final Future<PlayUrl> Function(Track track) onResolve;

  @override
  Future<PlayUrl> resolve(Track track) => onResolve(track);
}

class _FakeLyricFallback implements LyricFallbackProvider {
  _FakeLyricFallback(this.raw);

  final String? raw;
  Track? lastTrack;

  @override
  Future<LyricFetch?> fetch(Track track) async {
    lastTrack = track;
    final value = raw;
    if (value == null) return null;
    return LyricFetch(raw: value, isKrc: false);
  }
}

MusicCatalog _catalog({
  required MusicSourceClient kugou,
  MusicSourceClient? qq,
  MusicSourceClient? kuwo,
  List<CommunityResolver> resolvers = const <CommunityResolver>[],
  LyricFallbackProvider? lyricFallback,
}) {
  return MusicCatalog(
    clients: <MusicSource, MusicSourceClient>{
      MusicSource.kugou: kugou,
      MusicSource.qq: qq ?? FakeSourceClient(MusicSource.qq),
      MusicSource.kuwo: kuwo ?? FakeSourceClient(MusicSource.kuwo),
    },
    resolvers: resolvers,
    lyricFallback: lyricFallback,
  );
}

void main() {
  group('聚合搜索', () {
    test('跨源交错排序、同名同歌手合并 alts、单源失败不拖垮其他源', () async {
      final kugou = FakeSourceClient(
        MusicSource.kugou,
        onSearch: (_) async => SearchResult(
          tracks: <Track>[
            _t(
              MusicSource.kugou,
              'k1',
              '稻香',
              quality: 'flac',
              cover: 'https://cover/k1.jpg',
            ),
            _t(MusicSource.kugou, 'k2', '晴天', duration: 269),
          ],
          total: 40,
        ),
      );
      final qq = FakeSourceClient(
        MusicSource.qq,
        onSearch: (_) async => SearchResult(
          tracks: <Track>[
            _t(
              MusicSource.qq,
              'q1',
              '稻香',
              quality: '320k',
              vip: true,
              cover: 'https://cover/q1.jpg',
            ),
            _t(MusicSource.qq, 'q2', '七里香', duration: 299),
          ],
          total: 30,
        ),
      );
      final kuwo = FakeSourceClient(
        MusicSource.kuwo,
        onSearch: (_) async => throw const SourceException('酷我挂了'),
      );
      final catalog = _catalog(kugou: kugou, qq: qq, kuwo: kuwo);

      final result = await catalog.search('周杰伦');

      expect(result.items, hasLength(3));
      expect(result.items.map((track) => track.title), <String>[
        '稻香',
        '晴天',
        '七里香',
      ]);
      final merged = result.items.first;
      expect(merged.source, MusicSource.kugou);
      expect(merged.quality, 'flac');
      expect(merged.vip, isFalse);
      expect(merged.cover, 'https://cover/k1.jpg');
      expect(merged.alts, hasLength(1));
      expect(merged.alts.single.source, MusicSource.qq);
      expect(merged.alts.single.alts, isEmpty);
      expect(result.items[1].alts, isEmpty);
      expect(result.rawCount, 4);
      expect(result.total, 70);
      expect(result.allFailed, isFalse);
      expect(result.failed.single.source, MusicSource.kuwo);
      expect(result.failed.single.error, '酷我挂了');
      expect(result.hasMore(page: 1, pageSize: 20), isTrue);
      expect(result.states.map((state) => state.source), <MusicSource>[
        MusicSource.kugou,
        MusicSource.qq,
        MusicSource.kuwo,
      ]);

      final onlyQq = await catalog.search('周杰伦', source: MusicSource.qq);
      expect(onlyQq.states.map((state) => state.source), <MusicSource>[
        MusicSource.qq,
      ]);
      expect(onlyQq.items, hasLength(2));
      expect(onlyQq.allFailed, isFalse);
    });

    test('全源失败标记 allFailed，固定源搜索不再查其他源', () async {
      var kuwoCalls = 0;
      final kugou = FakeSourceClient(
        MusicSource.kugou,
        onSearch: (_) async => throw Exception('socket'),
      );
      final qq = FakeSourceClient(
        MusicSource.qq,
        onSearch: (_) async => throw const SourceException('QQ 没响应'),
      );
      final kuwo = FakeSourceClient(
        MusicSource.kuwo,
        onSearch: (_) async {
          kuwoCalls++;
          throw const SourceException('酷我也没响应');
        },
      );
      final catalog = _catalog(kugou: kugou, qq: qq, kuwo: kuwo);

      final result = await catalog.search('稻香');
      expect(result.allFailed, isTrue);
      expect(result.total, 0);
      expect(result.items, isEmpty);
      expect(result.states[0].error, contains('搜索失败：'));

      final single = await catalog.search('稻香', source: MusicSource.qq);
      expect(single.allFailed, isTrue);
      expect(single.failed.single.source, MusicSource.qq);
      expect(kuwoCalls, 1);
    });

    test('hasMore 边界：总数耗尽或单源条数不足时收尾', () async {
      final kugou = FakeSourceClient(
        MusicSource.kugou,
        onSearch: (_) async => SearchResult(tracks: const <Track>[], total: 40),
      );
      final qq = FakeSourceClient(MusicSource.qq);
      final kuwo = FakeSourceClient(MusicSource.kuwo);
      final result = await searchAcrossSources(
        <MusicSource, MusicSourceClient>{
          MusicSource.kugou: kugou,
          MusicSource.qq: qq,
          MusicSource.kuwo: kuwo,
        },
        '稻香',
        only: MusicSource.kugou,
      );
      expect(result.hasMore(page: 1, pageSize: 20), isTrue);
      expect(result.hasMore(page: 2, pageSize: 20), isFalse);
    });
  });

  group('统一目录 MusicCatalog', () {
    test('官方失败转社区解析，记录每步诊断与实际解析器', () async {
      final kugou = FakeSourceClient(
        MusicSource.kugou,
        onResolve: (_) async => throw const SourceException('版权受限'),
      );
      final resolver = _FakeResolver(
        onResolve: (_) async => const PlayUrl(
          url: 'https://cdn.test/full.mp3',
          format: 'mp3',
          bitrate: 320000,
        ),
      );
      final catalog = _catalog(
        kugou: kugou,
        resolvers: <CommunityResolver>[resolver],
      );
      final track = _t(MusicSource.kugou, 'k1', '稻香');

      final play = await catalog.resolve(track);
      expect(play.url.url, 'https://cdn.test/full.mp3');
      expect(play.via.id, track.id);
      expect(play.resolverName, '阿汤');
      expect(play.trace, <String>['酷狗官方：版权受限', '阿汤解析：成功']);
    });

    test('官方只给试听片段时不放弃，解析器给完整版优先用完整版', () async {
      final kugou = FakeSourceClient(
        MusicSource.kugou,
        onResolve: (_) async => const PlayUrl(
          url: 'https://cdn.test/clip.mp3',
          format: 'mp3',
          partial: true,
        ),
      );
      final bad = _FakeResolver(
        id: 'bad',
        name: '坏解析',
        onResolve: (_) async => throw const SourceException('接口挂了'),
      );
      final good = _FakeResolver(
        id: 'good',
        name: '海棠',
        onResolve: (_) async =>
            const PlayUrl(url: 'https://cdn.test/full.mp3', format: 'mp3'),
      );
      final catalog = _catalog(
        kugou: kugou,
        resolvers: <CommunityResolver>[bad, good],
      );

      final play = await catalog.resolve(_t(MusicSource.kugou, 'k1', '稻香'));
      expect(play.url.url, 'https://cdn.test/full.mp3');
      expect(play.url.partial, isFalse);
      expect(play.resolverName, '海棠');
      expect(play.trace, <String>['酷狗官方：只给到试听片段', '坏解析解析：接口挂了', '海棠解析：成功']);
    });

    test('主源失败沿 alts 换源，记录换源后实际播放源', () async {
      final alt = _t(MusicSource.kugou, 'k1', '稻香');
      final qq = FakeSourceClient(
        MusicSource.qq,
        onResolve: (_) async => throw const SourceException('QQ 音乐这边要会员，放不了整首'),
      )..trace = <String>['qq vkey: QQ 音乐这边要会员，放不了整首'];
      final kugou = FakeSourceClient(MusicSource.kugou)
        ..trace = <String>['酷狗官方：成功'];
      final catalog = _catalog(kugou: kugou, qq: qq);
      final track = _t(MusicSource.qq, 'q1', '稻香', alts: <Track>[alt]);

      final play = await catalog.resolve(track);
      expect(play.url.url, 'https://example.test/kugou-k1.mp3');
      expect(play.via.source, MusicSource.kugou);
      expect(play.via.ref, 'k1');
      expect(play.resolverName, isNull);
      expect(play.trace, <String>['qq vkey: QQ 音乐这边要会员，放不了整首', '酷狗官方：成功']);
    });

    test('没有 alts 时现场搜索其他源按歌名/时长/歌手匹配同一首', () async {
      final qq = FakeSourceClient(
        MusicSource.qq,
        onResolve: (_) async => throw const SourceException('会员曲'),
      );
      final kuwo = FakeSourceClient(
        MusicSource.kuwo,
        onSearch: (keyword) async => SearchResult(
          tracks: <Track>[
            _t(MusicSource.kuwo, 'w0', keyword, duration: 299),
            _t(MusicSource.kuwo, 'w1', keyword, duration: 225),
          ],
          total: 2,
        ),
        onResolve: (track) async => PlayUrl(
          url: 'https://example.test/kuwo-${track.ref}.mp3',
          format: 'mp3',
        ),
      );
      final kugou = FakeSourceClient(
        MusicSource.kugou,
        onSearch: (_) async => SearchResult(
          tracks: <Track>[_t(MusicSource.kugou, 'k1', '稻香', duration: 260)],
          total: 1,
        ),
      );
      final catalog = _catalog(kugou: kugou, qq: qq, kuwo: kuwo);
      final track = _t(MusicSource.qq, 'q1', '稻香');

      final play = await catalog.resolve(track);
      expect(play.via.source, MusicSource.kuwo);
      expect(play.via.ref, 'w1');
      expect(play.url.url, 'https://example.test/kuwo-w1.mp3');
    });

    test('全部失败时有试听片段兜底，没有则把每个源原因抛给界面', () async {
      final qq = FakeSourceClient(
        MusicSource.qq,
        onResolve: (_) async => const PlayUrl(
          url: 'https://cdn.test/clip.mp3',
          format: 'mp3',
          partial: true,
        ),
        onSearch: (_) async => const SearchResult(tracks: <Track>[], total: 0),
      );
      final kugou = FakeSourceClient(
        MusicSource.kugou,
        onSearch: (_) async => const SearchResult(tracks: <Track>[], total: 0),
      );
      final kuwo = FakeSourceClient(
        MusicSource.kuwo,
        onSearch: (_) async => const SearchResult(tracks: <Track>[], total: 0),
      );
      final catalog = _catalog(kugou: kugou, qq: qq, kuwo: kuwo);

      final fallback = await catalog.resolve(_t(MusicSource.qq, 'q1', '稻香'));
      expect(fallback.url.partial, isTrue);
      expect(fallback.via.source, MusicSource.qq);

      final failingKugou = FakeSourceClient(
        MusicSource.kugou,
        onResolve: (_) async => throw const SourceException('没版权'),
        onSearch: (_) async => const SearchResult(tracks: <Track>[], total: 0),
      );
      final failingQq = FakeSourceClient(
        MusicSource.qq,
        onResolve: (_) async => throw const SourceException('要会员'),
        onSearch: (_) async => const SearchResult(tracks: <Track>[], total: 0),
      );
      final failingKuwo = FakeSourceClient(
        MusicSource.kuwo,
        onResolve: (_) async => throw const SourceException('试听片段'),
        onSearch: (_) async => const SearchResult(tracks: <Track>[], total: 0),
      );
      final failing = _catalog(
        kugou: failingKugou,
        qq: failingQq,
        kuwo: failingKuwo,
      );
      await expectLater(
        failing.resolve(_t(MusicSource.kugou, 'k1', '稻香')),
        throwsA(
          isA<SourceException>()
              .having((error) => error.message, 'message', contains('没版权'))
              .having((error) => error.trace, 'trace', contains('酷狗官方：没版权')),
        ),
      );
    });

    test('主源歌词抽风时跨源找同名歌曲，借用其他源歌词', () async {
      final kuwo = FakeSourceClient(
        MusicSource.kuwo,
        onLyric: (_) async => throw const SourceException('酷我歌词查询失败（301）'),
      );
      final kugou = FakeSourceClient(
        MusicSource.kugou,
        onSearch: (keyword) async => SearchResult(
          tracks: <Track>[
            _t(MusicSource.kugou, 'k9', keyword, duration: 299),
            _t(MusicSource.kugou, 'k1', keyword, duration: 225),
          ],
          total: 2,
        ),
        onLyric: (_) async =>
            const LyricFetch(raw: '[00:01.00]酷狗歌词', isKrc: true),
      );
      final catalog = _catalog(kugou: kugou, kuwo: kuwo);

      final fetch = await catalog.resolveLyric(
        _t(MusicSource.kuwo, 'w1', '稻香'),
      );
      expect(fetch?.raw, '[00:01.00]酷狗歌词');
      expect(fetch?.isKrc, isTrue);
    });

    test('所有音源和跨源搜索都没歌词时，最后交给公共歌词库兜底', () async {
      final fallback = _FakeLyricFallback('[00:01.00]公共歌词库歌词');
      final catalog = _catalog(
        kugou: FakeSourceClient(
          MusicSource.kugou,
          onSearch: (_) async =>
              const SearchResult(tracks: <Track>[], total: 0),
        ),
        qq: FakeSourceClient(MusicSource.qq),
        kuwo: FakeSourceClient(
          MusicSource.kuwo,
          onSearch: (_) async =>
              const SearchResult(tracks: <Track>[], total: 0),
          onLyric: (_) async => throw const SourceException('酷我歌词查询失败（301）'),
        ),
        lyricFallback: fallback,
      );
      final track = _t(MusicSource.kuwo, 'w1', '稻香', artist: '周杰伦&林俊杰');
      final fetch = await catalog.resolveLyric(track);
      expect(fetch?.raw, '[00:01.00]公共歌词库歌词');
      expect(fallback.lastTrack?.id, track.id);
    });

    test('歌词主源为空/报错时用实际出声的换源歌词兜底', () async {
      final kugou = FakeSourceClient(
        MusicSource.kugou,
        onLyric: (_) async => null,
      );
      final qq = FakeSourceClient(
        MusicSource.qq,
        onLyric: (_) async =>
            const LyricFetch(raw: '[00:01.00]QQ 歌词', isKrc: false),
      );
      final catalog = _catalog(kugou: kugou, qq: qq);
      final track = _t(MusicSource.qq, 'q1', '稻香');
      final via = _t(MusicSource.kugou, 'k1', '稻香');

      final fetch = await catalog.resolveLyric(track, via: via);
      expect(fetch?.raw, '[00:01.00]QQ 歌词');

      final brokenQq = FakeSourceClient(
        MusicSource.qq,
        onLyric: (_) async => throw const SourceException('QQ 歌词挂了'),
      );
      final brokenCatalog = _catalog(kugou: kugou, qq: brokenQq);
      await expectLater(
        brokenCatalog.resolveLyric(track),
        throwsA(
          isA<SourceException>().having(
            (error) => error.message,
            'message',
            'QQ 歌词挂了',
          ),
        ),
      );

      final bothEmpty = _catalog(
        kugou: FakeSourceClient(MusicSource.kugou, onLyric: (_) async => null),
        qq: FakeSourceClient(MusicSource.qq, onLyric: (_) async => null),
      );
      expect(await bothEmpty.resolveLyric(track), isNull);
    });
  });

  group('搜索控制器', () {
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

    MusicCatalog simpleCatalog({PagedSearchHandler? kugouPage}) {
      return _catalog(
        kugou: FakeSourceClient(MusicSource.kugou, onSearchPaged: kugouPage),
      );
    }

    test('历史恢复、置顶去重、上限 12、删除与清空都会落盘', () async {
      final container = makeContainer(simpleCatalog());
      await container
          .read(keyValueStoreProvider)
          .setString(kSearchHistoryKey, jsonEncode(<String>['旧词', '稻香']));

      final controller = container.read(searchControllerProvider.notifier);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(searchControllerProvider).history, <String>[
        '旧词',
        '稻香',
      ]);
      expect(container.read(searchControllerProvider).historyLoaded, isTrue);

      for (var i = 0; i < 13; i++) {
        await controller.submit('词$i', recordHistory: true);
      }
      var state = container.read(searchControllerProvider);
      expect(state.history, hasLength(kSearchHistoryLimit));
      expect(state.history.first, '词12');
      expect(state.history.contains('旧词'), isFalse);

      await controller.submit('词5');
      state = container.read(searchControllerProvider);
      expect(state.history.first, '词5');
      expect(state.history.where((word) => word == '词5'), hasLength(1));
      var saved = jsonDecode(store.values[kSearchHistoryKey]!) as List;
      expect(saved.first, '词5');
      expect(saved, hasLength(kSearchHistoryLimit));

      await controller.removeHistory('词5');
      expect(
        container.read(searchControllerProvider).history.contains('词5'),
        isFalse,
      );
      saved = jsonDecode(store.values[kSearchHistoryKey]!) as List;
      expect(saved.contains('词5'), isFalse);

      await controller.clearHistory();
      expect(container.read(searchControllerProvider).history, isEmpty);
      expect(store.values.containsKey(kSearchHistoryKey), isFalse);
    });

    test('旧历史恢复与搜索期间新词合并，不覆盖新词', () async {
      final slow = Completer<SearchResult>();
      final container = makeContainer(
        simpleCatalog(
          kugouPage: (keyword, page, size) async {
            if (keyword == '慢') return slow.future;
            return SearchResult(
              tracks: <Track>[_t(MusicSource.kugou, 'k1', keyword)],
              total: 1,
            );
          },
        ),
      );
      await container
          .read(keyValueStoreProvider)
          .setString(kSearchHistoryKey, jsonEncode(<String>['恢复词']));
      final controller = container.read(searchControllerProvider.notifier);
      final first = controller.submit('慢');
      await Future<void>.delayed(Duration.zero);
      await controller.submit('快');
      slow.complete(
        SearchResult(
          tracks: <Track>[_t(MusicSource.kugou, 'k2', '慢')],
          total: 1,
        ),
      );
      await first;

      final state = container.read(searchControllerProvider);
      expect(state.query, '快');
      expect(state.phase, SearchPhase.ready);
      expect(state.tracks.single.title, '快');
      expect(state.history.take(2), <String>['快', '慢']);
      expect(state.history.contains('恢复词'), isTrue);
    });

    test('切源：空查询只改筛选，有查询则只搜指定源且不重复记历史', () async {
      final calls = <String>[];
      final catalog = _catalog(
        kugou: FakeSourceClient(
          MusicSource.kugou,
          onSearch: (keyword) async {
            calls.add('kugou:$keyword');
            return SearchResult(
              tracks: <Track>[_t(MusicSource.kugou, 'k1', keyword)],
              total: 1,
            );
          },
        ),
        qq: FakeSourceClient(
          MusicSource.qq,
          onSearch: (keyword) async {
            calls.add('qq:$keyword');
            return SearchResult(
              tracks: <Track>[_t(MusicSource.qq, 'q1', keyword)],
              total: 1,
            );
          },
        ),
        kuwo: FakeSourceClient(
          MusicSource.kuwo,
          onSearch: (keyword) async {
            calls.add('kuwo:$keyword');
            return SearchResult(
              tracks: <Track>[_t(MusicSource.kuwo, 'w1', keyword)],
              total: 1,
            );
          },
        ),
      );
      final container = makeContainer(catalog);
      final controller = container.read(searchControllerProvider.notifier);
      await Future<void>.delayed(Duration.zero);

      await controller.setSource(MusicSource.qq);
      expect(container.read(searchControllerProvider).source, MusicSource.qq);
      expect(calls, isEmpty);

      await controller.submit('稻香');
      expect(calls, <String>['qq:稻香']);
      expect(container.read(searchControllerProvider).history, <String>['稻香']);

      calls.clear();
      await controller.setSource(MusicSource.kuwo);
      expect(calls, <String>['kuwo:稻香']);
      expect(container.read(searchControllerProvider).source, MusicSource.kuwo);
      expect(container.read(searchControllerProvider).history, <String>['稻香']);
      expect(
        container.read(searchControllerProvider).tracks.single.source,
        MusicSource.kuwo,
      );

      controller.clearQuery();
      expect(container.read(searchControllerProvider).phase, SearchPhase.idle);
      expect(container.read(searchControllerProvider).source, MusicSource.kuwo);
    });

    test('加载更多：自动翻页去重、整页重复收尾、失败保留已有结果可重试', () async {
      var failPage2 = true;
      var mode = 'normal';
      final catalog = simpleCatalog(
        kugouPage: (keyword, page, size) async {
          if (page == 1) {
            if (keyword == '全失败') throw const SourceException('酷狗挂了');
            return SearchResult(
              tracks: <Track>[
                _t(MusicSource.kugou, 'a', '第一首'),
                _t(MusicSource.kugou, 'b', '第二首'),
              ],
              total: 100,
            );
          }
          if (keyword == '全失败') throw const SourceException('酷狗挂了');
          if (failPage2) throw const SourceException('第二页挂了');
          if (mode == 'duplicate') {
            return SearchResult(
              tracks: <Track>[_t(MusicSource.kugou, 'a', '第一首')],
              total: 100,
            );
          }
          return SearchResult(
            tracks: <Track>[
              _t(MusicSource.kugou, 'a', '第一首'),
              _t(MusicSource.kugou, 'c', '第三首'),
            ],
            total: 100,
          );
        },
      );
      final container = makeContainer(catalog);
      final controller = container.read(searchControllerProvider.notifier);
      await Future<void>.delayed(Duration.zero);

      await controller.submit('稻香');
      var state = container.read(searchControllerProvider);
      expect(state.tracks, hasLength(2));
      expect(state.hasMore, isTrue);

      await controller.loadMore();
      state = container.read(searchControllerProvider);
      expect(state.loadMoreError, '第二页挂了');
      expect(state.tracks, hasLength(2));
      expect(state.loadingMore, isFalse);
      expect(state.page, 1);

      failPage2 = false;
      await controller.loadMore();
      state = container.read(searchControllerProvider);
      expect(state.loadMoreError, isNull);
      expect(state.tracks.map((track) => track.title), <String>[
        '第一首',
        '第二首',
        '第三首',
      ]);
      expect(state.page, 2);
      expect(state.hasMore, isTrue);

      mode = 'duplicate';
      await controller.loadMore();
      state = container.read(searchControllerProvider);
      expect(state.tracks, hasLength(3), reason: '整页重复不应追加');
      expect(state.hasMore, isFalse, reason: '整页重复后停止，避免无限翻页');

      final failingContainer = makeContainer(
        _catalog(
          kugou: FakeSourceClient(
            MusicSource.kugou,
            onSearch: (_) async => throw const SourceException('酷狗挂了'),
          ),
          qq: FakeSourceClient(
            MusicSource.qq,
            onSearch: (_) async => throw const SourceException('QQ 挂了'),
          ),
          kuwo: FakeSourceClient(
            MusicSource.kuwo,
            onSearch: (_) async => throw const SourceException('酷我挂了'),
          ),
        ),
      );
      final failingController = failingContainer.read(
        searchControllerProvider.notifier,
      );
      await failingController.submit('全失败');
      final failed = failingContainer.read(searchControllerProvider);
      expect(failed.phase, SearchPhase.error);
      expect(failed.error, '酷狗：酷狗挂了；QQ 音乐：QQ 挂了；酷我：酷我挂了');
    });
  });
}
