import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/player/data/aggregate_search.dart';
import 'package:kesong/features/player/data/community_resolvers.dart';
import 'package:kesong/features/player/data/lyric_fallback.dart';
import 'package:kesong/features/player/data/music_catalog.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/data/resolver_health.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/core/diagnostics/kesong_log.dart';
import 'package:kesong/features/player/models/quality_preference.dart';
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
  _FakeResolver({
    this.id = 'fake',
    this.name = '阿汤',
    Set<MusicSource>? supports,
    required this.onResolve,
  }) : _supports = supports ?? <MusicSource>{MusicSource.kugou};

  @override
  final String id;
  @override
  final String name;
  final Set<MusicSource> _supports;
  @override
  Set<MusicSource> get supports => _supports;
  final Future<PlayUrl> Function(Track track) onResolve;

  @override
  Future<PlayUrl> resolve(Track track) => onResolve(track);
}

class _CappedFakeResolver extends _FakeResolver
    implements QualityCappedResolver {
  _CappedFakeResolver({
    super.id,
    super.name,
    required super.onResolve,
    required this.maxQualityRank,
  });

  @override
  final int? maxQualityRank;
}

class _PrioritizedFakeResolver extends _FakeResolver
    implements PrioritizedResolver {
  _PrioritizedFakeResolver({
    super.id,
    super.name,
    required super.onResolve,
    required this.priority,
  });

  @override
  final int priority;
}

class _CancellableSlowResolver
    implements CommunityResolver, CancellableResolver {
  _CancellableSlowResolver({
    required this.id,
    required this.name,
    required this.supports,
    required this.firstGate,
    required this.onLater,
  });

  @override
  final String id;
  @override
  final String name;
  @override
  final Set<MusicSource> supports;
  final Completer<PlayUrl> firstGate;
  final Future<PlayUrl> Function(Track track) onLater;
  bool cancelled = false;
  int calls = 0;

  @override
  Future<PlayUrl> resolve(Track track) {
    calls++;
    if (calls == 1) return firstGate.future;
    return onLater(track);
  }

  @override
  void cancelPending() {
    cancelled = true;
    if (!firstGate.isCompleted) {
      firstGate.completeError(const SourceException('请求已取消'));
    }
  }
}

class _LateSuccessCancellableResolver
    implements CommunityResolver, CancellableResolver {
  _LateSuccessCancellableResolver({
    required this.id,
    required this.name,
    required this.supports,
    required this.gate,
  });

  @override
  final String id;
  @override
  final String name;
  @override
  final Set<MusicSource> supports;
  final Completer<PlayUrl> gate;
  bool cancelled = false;

  @override
  Future<PlayUrl> resolve(Track track) => gate.future;

  @override
  void cancelPending() {
    cancelled = true;
  }
}

class _DynamicCappedResolver extends _FakeResolver
    implements QualityCappedResolver, DynamicQualityResolver {
  _DynamicCappedResolver({
    super.id,
    super.name,
    super.supports,
    required super.onResolve,
    required this.maxQualityRank,
    required this.qualityIsDynamic,
  });

  @override
  final int? maxQualityRank;
  @override
  final bool qualityIsDynamic;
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
        onSearch: (_) async => SearchResult(tracks: <Track>[], total: 40),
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

    test('主源插件未启用时仍触发补源解析器，所有来源都能兜底播放', () async {
      final sources = <MusicSource>[
        MusicSource.kugou,
        MusicSource.qq,
        MusicSource.kuwo,
        const MusicSource('netease', '网易云'),
      ];
      for (final source in sources) {
        final seen = <Track>[];
        final resolver = _FakeResolver(
          supports: sources.toSet(),
          onResolve: (track) async {
            seen.add(track);
            return PlayUrl(
              url: 'https://cdn.test/${track.source.id}.mp3',
              format: 'mp3',
            );
          },
        );
        final catalog = MusicCatalog(
          clients: const <MusicSource, MusicSourceClient>{},
          resolvers: <CommunityResolver>[resolver],
        );
        final track = _t(source, 'r1', '稻香');

        final play = await catalog.resolve(track);
        expect(seen.single.id, track.id);
        expect(play.via.id, track.id);
        expect(play.url.url, 'https://cdn.test/${source.id}.mp3');
        expect(play.resolverName, '阿汤');
        expect(play.trace, <String>['${source.label}官方：还没有接入', '阿汤解析：成功']);
      }
    });

    test('所有来源官方取流失败后都继续走补源解析器', () async {
      final sources = <MusicSource>[
        MusicSource.kugou,
        MusicSource.qq,
        MusicSource.kuwo,
        const MusicSource('netease', '网易云'),
      ];
      for (final source in sources) {
        final official = FakeSourceClient(
          source,
          onResolve: (_) async => throw const SourceException('官方失败'),
        );
        final resolver = _FakeResolver(
          supports: sources.toSet(),
          onResolve: (_) async => PlayUrl(
            url: 'https://cdn.test/${source.id}-resolver.mp3',
            format: 'mp3',
          ),
        );
        final catalog = MusicCatalog(
          clients: <MusicSource, MusicSourceClient>{source: official},
          resolvers: <CommunityResolver>[resolver],
        );

        final play = await catalog.resolve(_t(source, 'r1', '稻香'));
        expect(play.url.url, 'https://cdn.test/${source.id}-resolver.mp3');
        expect(play.resolverName, '阿汤');
        expect(play.trace, <String>['${source.label}官方：官方失败', '阿汤解析：成功']);
      }
    });

    test('主源未启用且补源都失败时，仍会搜索其他已启用音源换源', () async {
      final resolverCalls = <String>[];
      final qq = FakeSourceClient(
        MusicSource.qq,
        onSearch: (_) async => SearchResult(
          tracks: <Track>[_t(MusicSource.qq, 'q1', '稻香')],
          total: 1,
        ),
        onResolve: (_) async =>
            const PlayUrl(url: 'https://cdn.test/qq.mp3', format: 'mp3'),
      );
      final failing = _FakeResolver(
        id: 'bad',
        name: '煎饼搜',
        supports: <MusicSource>{MusicSource.kugou},
        onResolve: (_) async {
          resolverCalls.add('bad');
          throw const SourceException('没找到');
        },
      );
      final catalog = MusicCatalog(
        clients: <MusicSource, MusicSourceClient>{MusicSource.qq: qq},
        resolvers: <CommunityResolver>[failing],
      );

      final play = await catalog.resolve(_t(MusicSource.kugou, 'k1', '稻香'));
      expect(resolverCalls, <String>['bad']);
      expect(play.via.source, MusicSource.qq);
      expect(play.resolverName, isNull);
    });

    test('主源未启用且补源失败时，错误说明已尝试补源并保留 trace', () async {
      final failing = _FakeResolver(
        id: 'bad',
        name: '煎饼搜',
        supports: <MusicSource>{MusicSource.kugou},
        onResolve: (_) async => throw const SourceException('没找到'),
      );
      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[failing],
      );

      await expectLater(
        catalog.resolve(_t(MusicSource.kugou, 'k1', '稻香')),
        throwsA(
          isA<SourceException>()
              .having(
                (error) => error.message,
                'message',
                '还没有接入酷狗，补源也没能接上（没找到）',
              )
              .having((error) => error.trace, 'trace', <String>[
                '酷狗官方：还没有接入',
                '煎饼搜解析：没找到',
              ]),
        ),
      );
    });

    test('不接受该来源的解析器不会被调用，也不会虚报已补源', () async {
      var called = false;
      final resolver = _FakeResolver(
        supports: <MusicSource>{MusicSource.qq},
        onResolve: (_) async {
          called = true;
          return const PlayUrl(url: 'https://cdn.test/qq.mp3', format: 'mp3');
        },
      );
      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[resolver],
      );

      await expectLater(
        catalog.resolve(_t(MusicSource.kugou, 'k1', '稻香')),
        throwsA(
          isA<SourceException>()
              .having((error) => error.message, 'message', '还没有接入酷狗')
              .having((error) => error.trace, 'trace', <String>['酷狗官方：还没有接入']),
        ),
      );
      expect(called, isFalse);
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
        onSearch: (_) async => SearchResult(tracks: <Track>[], total: 0),
      );
      final kugou = FakeSourceClient(
        MusicSource.kugou,
        onSearch: (_) async => SearchResult(tracks: <Track>[], total: 0),
      );
      final kuwo = FakeSourceClient(
        MusicSource.kuwo,
        onSearch: (_) async => SearchResult(tracks: <Track>[], total: 0),
      );
      final catalog = _catalog(kugou: kugou, qq: qq, kuwo: kuwo);

      final fallback = await catalog.resolve(_t(MusicSource.qq, 'q1', '稻香'));
      expect(fallback.url.partial, isTrue);
      expect(fallback.via.source, MusicSource.qq);

      final failingKugou = FakeSourceClient(
        MusicSource.kugou,
        onResolve: (_) async => throw const SourceException('没版权'),
        onSearch: (_) async => SearchResult(tracks: <Track>[], total: 0),
      );
      final failingQq = FakeSourceClient(
        MusicSource.qq,
        onResolve: (_) async => throw const SourceException('要会员'),
        onSearch: (_) async => SearchResult(tracks: <Track>[], total: 0),
      );
      final failingKuwo = FakeSourceClient(
        MusicSource.kuwo,
        onResolve: (_) async => throw const SourceException('试听片段'),
        onSearch: (_) async => SearchResult(tracks: <Track>[], total: 0),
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

    test('会员来源官方音质达标时直接播放，不主动触发补源', () async {
      var resolverCalls = 0;
      final kugou = FakeSourceClient(
        MusicSource.kugou,
        onResolve: (_) async => const PlayUrl(
          url: 'https://cdn.test/lossless.flac',
          format: 'flac',
          bitrate: 1000000,
        ),
      )..trace = <String>['酷狗官方：无损'];
      final resolver = _FakeResolver(
        onResolve: (_) async {
          resolverCalls++;
          return const PlayUrl(
            url: 'https://cdn.test/resolver.flac',
            format: 'flac',
            bitrate: 1000000,
          );
        },
      );
      final catalog = _catalog(
        kugou: kugou,
        resolvers: <CommunityResolver>[resolver],
      );

      final play = await catalog.resolve(
        _t(MusicSource.kugou, 'k1', '稻香'),
        preference: AudioQualityPreference.lossless,
        preferOfficialFor: (source) => source == MusicSource.kugou,
      );
      expect(play.url.url, 'https://cdn.test/lossless.flac');
      expect(play.resolverName, isNull);
      expect(resolverCalls, 0);
      expect(play.trace, <String>['酷狗官方：无损']);

      // 官方没回报码率时无法判定降级，同样视为可用，不无谓补源。
      final unknownBitrate = FakeSourceClient(
        MusicSource.kugou,
        onResolve: (_) async =>
            const PlayUrl(url: 'https://cdn.test/unknown.mp3', format: 'mp3'),
      );
      final unknownCatalog = _catalog(
        kugou: unknownBitrate,
        resolvers: <CommunityResolver>[resolver],
      );
      final unknownPlay = await unknownCatalog.resolve(
        _t(MusicSource.kugou, 'k2', '晴天'),
        preference: AudioQualityPreference.lossless,
        preferOfficialFor: (source) => source == MusicSource.kugou,
      );
      expect(unknownPlay.url.url, 'https://cdn.test/unknown.mp3');
      expect(resolverCalls, 0);
    });

    test('会员来源官方失败后并发补源，并通知后台重检会员', () async {
      final calls = <String>[];
      final gateA = Completer<void>();
      final gateB = Completer<void>();
      final refreshed = <MusicSource>[];
      final kugou = FakeSourceClient(
        MusicSource.kugou,
        onResolve: (_) async => throw const SourceException('会员凭证失效'),
      );
      final first = _FakeResolver(
        id: 'jbsou',
        name: '煎饼搜',
        onResolve: (_) async {
          calls.add('煎饼搜');
          await gateA.future;
          return const PlayUrl(
            url: 'https://cdn.test/high.mp3',
            format: 'mp3',
            bitrate: 320000,
          );
        },
      );
      final second = _FakeResolver(
        id: 'buguyy',
        name: '布谷',
        onResolve: (_) async {
          calls.add('布谷');
          await gateB.future;
          return const PlayUrl(
            url: 'https://cdn.test/lossless.flac',
            format: 'flac',
            bitrate: 1000000,
          );
        },
      );
      final catalog = _catalog(
        kugou: kugou,
        resolvers: <CommunityResolver>[first, second],
      );

      final future = catalog.resolve(
        _t(MusicSource.kugou, 'k1', '稻香'),
        preference: AudioQualityPreference.lossless,
        preferOfficialFor: (source) => source == MusicSource.kugou,
        onPreferredOfficialFailed: refreshed.add,
      );
      for (var i = 0; i < 4; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(calls, <String>['煎饼搜', '布谷']);
      expect(refreshed, <MusicSource>[MusicSource.kugou]);

      gateA.complete();
      for (var i = 0; i < 4; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      gateB.complete();
      final play = await future;
      expect(play.resolverName, '布谷');
      expect(play.url.bitrate, 1000000);
      expect(play.trace, contains('煎饼搜解析：成功'));
      expect(play.trace, contains('布谷解析：成功'));
    });

    test('会员来源官方只给低档音质时触发补源，补源失败仍保留官方降级兜底', () async {
      var resolverCalls = 0;
      final kugou = FakeSourceClient(
        MusicSource.kugou,
        onResolve: (_) async => const PlayUrl(
          url: 'https://cdn.test/standard.mp3',
          format: 'mp3',
          bitrate: 128000,
        ),
      );
      final failing = _FakeResolver(
        onResolve: (_) async {
          resolverCalls++;
          throw const SourceException('补源也没档位');
        },
      );
      final catalog = _catalog(
        kugou: kugou,
        resolvers: <CommunityResolver>[failing],
      );

      final play = await catalog.resolve(
        _t(MusicSource.kugou, 'k1', '稻香'),
        preference: AudioQualityPreference.lossless,
        preferOfficialFor: (source) => source == MusicSource.kugou,
      );
      expect(resolverCalls, 1);
      expect(play.url.bitrate, 128000);
      expect(play.resolverName, isNull);
      expect(play.via.source, MusicSource.kugou);
    });

    test('非会员或状态未知时官方与补源直接并发，官方慢也不拖累补源', () async {
      final officialGate = Completer<PlayUrl>();
      final officialStarted = Completer<void>();
      final kugou = FakeSourceClient(
        MusicSource.kugou,
        onResolve: (_) {
          if (!officialStarted.isCompleted) officialStarted.complete();
          return officialGate.future;
        },
      );
      final resolver = _FakeResolver(
        onResolve: (_) async => const PlayUrl(
          url: 'https://cdn.test/resolver-lossless.flac',
          format: 'flac',
          bitrate: 1000000,
        ),
      );
      final catalog = _catalog(
        kugou: kugou,
        resolvers: <CommunityResolver>[resolver],
      );

      final future = catalog.resolve(
        _t(MusicSource.kugou, 'k1', '稻香'),
        preference: AudioQualityPreference.lossless,
      );
      await officialStarted.future;
      final play = await future.timeout(const Duration(seconds: 1));
      expect(play.url.url, 'https://cdn.test/resolver-lossless.flac');
      expect(play.resolverName, '阿汤');
      // 官方迟到结果直接丢弃，不会覆盖已播结果。
      officialGate.complete(
        const PlayUrl(
          url: 'https://cdn.test/official-late.flac',
          format: 'flac',
          bitrate: 1000000,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(play.url.url, 'https://cdn.test/resolver-lossless.flac');
    });

    test('补源未回报码率但声明最高 320K 时，按声明上限兜底而不是沿用搜索源的 flac 标称', () async {
      final kugou = FakeSourceClient(
        MusicSource.kugou,
        onResolve: (_) async => const PlayUrl(
          url: 'https://cdn.test/official-unknown.mp3',
          format: 'mp3',
        ),
      );
      final jbsou = _CappedFakeResolver(
        id: 'jbsou',
        name: '煎饼搜',
        maxQualityRank: 2,
        onResolve: (_) async =>
            const PlayUrl(url: 'https://cdn.test/jbsou.mp3', format: 'mp3'),
      );
      final catalog = _catalog(
        kugou: kugou,
        resolvers: <CommunityResolver>[jbsou],
      );

      final play = await catalog.resolve(
        _t(
          MusicSource.kugou,
          'k1',
          '아니 (Not)',
          duration: null,
          quality: 'flac',
        ),
        preference: AudioQualityPreference.lossless,
      );
      expect(play.resolverName, '煎饼搜');
      expect(play.url.bitrate, 320000);
      expect(play.url.format, 'mp3');
      expect(play.via.source, MusicSource.kugou);
    });

    test('补源有真实码率时优先真实码率，不被声明的最高档位覆盖', () async {
      final kugou = FakeSourceClient(
        MusicSource.kugou,
        onResolve: (_) async => throw const SourceException('官方失败'),
      );
      final jbsou = _CappedFakeResolver(
        id: 'jbsou',
        name: '煎饼搜',
        maxQualityRank: 2,
        onResolve: (_) async => const PlayUrl(
          url: 'https://cdn.test/jbsou-128.mp3',
          format: 'mp3',
          bitrate: 128000,
        ),
      );
      final catalog = _catalog(
        kugou: kugou,
        resolvers: <CommunityResolver>[jbsou],
      );

      final play = await catalog.resolve(
        _t(MusicSource.kugou, 'k1', '稻香', duration: null, quality: 'flac'),
      );
      expect(play.url.bitrate, 128000);
    });

    test('补源声明最高高品且无真实码率时，高品偏好会把它当作达标结果', () async {
      final officialGate = Completer<PlayUrl>();
      final kugou = FakeSourceClient(
        MusicSource.kugou,
        onResolve: (_) => officialGate.future,
      );
      final jbsou = _CappedFakeResolver(
        id: 'jbsou',
        name: '煎饼搜',
        maxQualityRank: 2,
        onResolve: (_) async =>
            const PlayUrl(url: 'https://cdn.test/jbsou.mp3', format: 'mp3'),
      );
      final catalog = _catalog(
        kugou: kugou,
        resolvers: <CommunityResolver>[jbsou],
      );

      final play = await catalog
          .resolve(
            _t(MusicSource.kugou, 'k1', '稻香', duration: null),
            preference: AudioQualityPreference.high,
          )
          .timeout(const Duration(seconds: 1));
      expect(play.resolverName, '煎饼搜');
      expect(play.url.bitrate, 320000);
      officialGate.complete(
        const PlayUrl(url: 'https://cdn.test/official-late.mp3', format: 'mp3'),
      );
      await Future<void>.delayed(Duration.zero);
    });

    test('既不回报码率也没声明档位的补源保持未知，由播放页避免误标无损', () async {
      final kugou = FakeSourceClient(
        MusicSource.kugou,
        onResolve: (_) async => throw const SourceException('官方失败'),
      );
      final custom = _FakeResolver(
        id: 'custom',
        name: '自装解析',
        onResolve: (_) async =>
            const PlayUrl(url: 'https://cdn.test/custom.mp3', format: 'mp3'),
      );
      final catalog = _catalog(
        kugou: kugou,
        resolvers: <CommunityResolver>[custom],
      );

      final play = await catalog.resolve(
        _t(MusicSource.kugou, 'k1', '稻香', duration: null, quality: 'flac'),
      );
      expect(play.resolverName, '自装解析');
      expect(play.url.bitrate, isNull);
    });

    test('偏好无损只拿到 128K 时走低品宽限提前开播，不等慢源拖满超时', () async {
      final slowGate = Completer<PlayUrl>();
      final low = _FakeResolver(
        id: 'low',
        name: '低品源',
        supports: <MusicSource>{MusicSource.qq},
        onResolve: (_) async => const PlayUrl(
          url: 'https://cdn.test/low.mp3',
          format: 'mp3',
          bitrate: 128000,
        ),
      );
      final slow = _FakeResolver(
        id: 'slow',
        name: '慢源',
        supports: <MusicSource>{MusicSource.qq},
        onResolve: (_) => slowGate.future,
      );
      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[low, slow],
        raceTimeout: const Duration(seconds: 3),
        highFallbackGrace: const Duration(seconds: 2),
        lowFallbackGrace: const Duration(milliseconds: 120),
      );
      final before = KesongLog.instance.memoryCount;
      final sw = Stopwatch()..start();
      final play = await catalog.resolve(
        _t(MusicSource.qq, 'q-low-1', '稻香'),
        preference: AudioQualityPreference.lossless,
      );
      sw.stop();
      expect(play.url.bitrate, 128000);
      expect(sw.elapsedMilliseconds, lessThan(1000));
      final events = KesongLog.instance.entries
          .sublist(before)
          .map((e) => e.event)
          .toList();
      expect(events, contains('resolve.race.low_fallback'));
      if (!slowGate.isCompleted) {
        slowGate.complete(
          const PlayUrl(
            url: 'https://cdn.test/late.flac',
            format: 'flac',
            bitrate: 1000000,
          ),
        );
      }
    });

    test('偏好高品只拿到 128K 时同样走低品宽限提前开播', () async {
      final slowGate = Completer<PlayUrl>();
      final low = _FakeResolver(
        id: 'low2',
        name: '低品源',
        supports: <MusicSource>{MusicSource.qq},
        onResolve: (_) async => const PlayUrl(
          url: 'https://cdn.test/low2.mp3',
          format: 'mp3',
          bitrate: 128000,
        ),
      );
      final slow = _FakeResolver(
        id: 'slow2',
        name: '慢源',
        supports: <MusicSource>{MusicSource.qq},
        onResolve: (_) => slowGate.future,
      );
      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[low, slow],
        raceTimeout: const Duration(seconds: 3),
        highFallbackGrace: null,
        lowFallbackGrace: const Duration(milliseconds: 100),
      );
      final sw = Stopwatch()..start();
      final play = await catalog.resolve(
        _t(MusicSource.qq, 'q-low-2', '稻香'),
        preference: AudioQualityPreference.high,
      );
      sw.stop();
      expect(play.url.bitrate, 128000);
      expect(sw.elapsedMilliseconds, lessThan(1000));
      if (!slowGate.isCompleted) {
        slowGate.complete(
          const PlayUrl(
            url: 'https://cdn.test/late2.mp3',
            format: 'mp3',
            bitrate: 320000,
          ),
        );
      }
    });

    test('冷却中的失败源不占首轮并发名额：健康源先出结果时本轮不再请求它', () async {
      final tracker = ResolverHealthTracker();
      tracker.recordFailure('cool');
      var coolingCalls = 0;
      final healthy = _FakeResolver(
        id: 'healthy',
        name: '健康源',
        supports: <MusicSource>{MusicSource.qq},
        onResolve: (_) async {
          await Future<void>.delayed(const Duration(milliseconds: 120));
          return const PlayUrl(
            url: 'https://cdn.test/healthy.flac',
            format: 'flac',
            bitrate: 1000000,
          );
        },
      );
      final cooling = _FakeResolver(
        id: 'cool',
        name: '冷却源',
        supports: <MusicSource>{MusicSource.qq},
        onResolve: (_) async {
          coolingCalls++;
          return const PlayUrl(
            url: 'https://cdn.test/cooling.mp3',
            format: 'mp3',
            bitrate: 320000,
          );
        },
      );
      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[cooling, healthy],
        resolverWaveSize: 2,
        resolverWaveDelay: const Duration(seconds: 5),
        raceTimeout: const Duration(seconds: 2),
        resolverHealth: tracker,
      );
      final beforeLog = KesongLog.instance.memoryCount;
      final play = await catalog.resolve(
        _t(MusicSource.qq, 'q-cool', '稻香'),
        preference: AudioQualityPreference.lossless,
      );
      final debugLogs = KesongLog.instance.entries
          .sublist(beforeLog)
          .map((e) => '${e.event}:${e.message}:${e.fields}')
          .join('\n');
      expect(play.resolverName, '健康源');
      expect(coolingCalls, 0, reason: debugLogs);
    });

    test('所有脚本都在冷却中仍会照常启动兜底，不会无源可用', () async {
      final tracker = ResolverHealthTracker();
      tracker.recordFailure('only');
      final only = _FakeResolver(
        id: 'only',
        name: '唯一源',
        supports: <MusicSource>{MusicSource.qq},
        onResolve: (_) async => const PlayUrl(
          url: 'https://cdn.test/only.mp3',
          format: 'mp3',
          bitrate: 320000,
        ),
      );
      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[only],
        resolverHealth: tracker,
      );
      final play = await catalog.resolve(
        _t(MusicSource.qq, 'q-only', '稻香'),
        preference: AudioQualityPreference.high,
      );
      expect(play.resolverName, '唯一源');
    });

    test('并发补源等到达标无损再停，不被先到的高品抢先', () async {
      final losslessGate = Completer<PlayUrl>();
      final kugou = FakeSourceClient(
        MusicSource.kugou,
        onResolve: (_) async => throw const SourceException('官方失败'),
      );
      final high = _FakeResolver(
        id: 'jbsou',
        name: '煎饼搜',
        onResolve: (_) async => const PlayUrl(
          url: 'https://cdn.test/high.mp3',
          format: 'mp3',
          bitrate: 320000,
        ),
      );
      final lossless = _FakeResolver(
        id: 'mitu',
        name: '米兔',
        onResolve: (_) => losslessGate.future,
      );
      final catalog = _catalog(
        kugou: kugou,
        resolvers: <CommunityResolver>[high, lossless],
      );

      var settled = false;
      final future = catalog
          .resolve(
            _t(MusicSource.kugou, 'k1', '稻香'),
            preference: AudioQualityPreference.lossless,
          )
          .whenComplete(() => settled = true);
      for (var i = 0; i < 6; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(settled, isFalse, reason: '高品只是未达标兜底，要等无损或超时');
      losslessGate.complete(
        const PlayUrl(
          url: 'https://cdn.test/lossless.flac',
          format: 'flac',
          bitrate: 1000000,
        ),
      );
      final play = await future;
      expect(play.resolverName, '米兔');
      expect(play.url.bitrate, 1000000);
    });

    test('并发补源超时后按已得最高档位收尾，未被最慢的源拖死', () async {
      final hanging = Completer<PlayUrl>();
      final kugou = FakeSourceClient(
        MusicSource.kugou,
        onResolve: (_) async => const PlayUrl(
          url: 'https://cdn.test/standard.mp3',
          format: 'mp3',
          bitrate: 128000,
        ),
      );
      final high = _FakeResolver(
        id: 'jbsou',
        name: '煎饼搜',
        onResolve: (_) async => const PlayUrl(
          url: 'https://cdn.test/high.mp3',
          format: 'mp3',
          bitrate: 320000,
        ),
      );
      final slow = _FakeResolver(
        id: 'buguyy',
        name: '布谷',
        onResolve: (_) => hanging.future,
      );
      final catalog = MusicCatalog(
        clients: <MusicSource, MusicSourceClient>{MusicSource.kugou: kugou},
        resolvers: <CommunityResolver>[high, slow],
        raceTimeout: const Duration(milliseconds: 50),
      );

      final play = await catalog.resolve(
        _t(MusicSource.kugou, 'k1', '稻香'),
        preference: AudioQualityPreference.lossless,
      );
      expect(play.resolverName, '煎饼搜');
      expect(play.url.bitrate, 320000);
      expect(play.trace, contains('布谷解析：超时'));
      hanging.complete(
        const PlayUrl(
          url: 'https://cdn.test/late-lossless.flac',
          format: 'flac',
          bitrate: 1000000,
        ),
      );
      await Future<void>.delayed(Duration.zero);
    });

    test('多个脚本按优先级排序、首轮限流，延迟窗口后才补发后面的脚本', () async {
      final calls = <String>[];
      final highGate = Completer<PlayUrl>();
      final normalGate = Completer<PlayUrl>();
      final lowGate = Completer<PlayUrl>();
      final official = FakeSourceClient(
        MusicSource.kugou,
        onResolve: (_) async => throw const SourceException('需要会员'),
      );
      final catalog = MusicCatalog(
        clients: <MusicSource, MusicSourceClient>{MusicSource.kugou: official},
        resolvers: <CommunityResolver>[
          _PrioritizedFakeResolver(
            id: 'low',
            name: '后置源',
            priority: -1,
            onResolve: (_) {
              calls.add('low');
              return lowGate.future;
            },
          ),
          _PrioritizedFakeResolver(
            id: 'normal',
            name: '普通源',
            priority: 0,
            onResolve: (_) {
              calls.add('normal');
              return normalGate.future;
            },
          ),
          _PrioritizedFakeResolver(
            id: 'high',
            name: '优先源',
            priority: 1,
            onResolve: (_) {
              calls.add('high');
              return highGate.future;
            },
          ),
        ],
        resolverWaveDelay: const Duration(milliseconds: 30),
        raceTimeout: const Duration(seconds: 1),
      );

      final future = catalog.resolve(
        _t(MusicSource.kugou, 'k1', '稻香'),
        preference: AudioQualityPreference.lossless,
      );
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      // 官方源不占脚本名额；首轮先发优先级最高的 2 个脚本。
      expect(calls, <String>['high', 'normal']);

      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(calls, <String>['high', 'normal', 'low']);

      lowGate.complete(
        const PlayUrl(
          url: 'https://cdn.test/low.flac',
          format: 'flac',
          bitrate: 1000000,
        ),
      );
      final play = await future;
      expect(play.resolverName, '后置源');
      highGate.complete(const PlayUrl(url: 'https://cdn.test/late-high.flac'));
      normalGate.complete(
        const PlayUrl(url: 'https://cdn.test/late-normal.flac'),
      );
      await Future<void>.delayed(Duration.zero);
    });

    test('首轮脚本全部快速失败时立即补发后续脚本，不干等补发计时器', () async {
      final calls = <String>[];
      final official = FakeSourceClient(
        MusicSource.kugou,
        onResolve: (_) async => throw const SourceException('需要会员'),
      );
      final catalog = MusicCatalog(
        clients: <MusicSource, MusicSourceClient>{MusicSource.kugou: official},
        resolvers: <CommunityResolver>[
          _PrioritizedFakeResolver(
            id: 'a',
            name: '脚本A',
            priority: 1,
            onResolve: (_) async {
              calls.add('a');
              throw const SourceException('线路A超时');
            },
          ),
          _PrioritizedFakeResolver(
            id: 'b',
            name: '脚本B',
            priority: 0,
            onResolve: (_) async {
              calls.add('b');
              throw const SourceException('线路B失败');
            },
          ),
          _PrioritizedFakeResolver(
            id: 'c',
            name: '脚本C',
            priority: -1,
            onResolve: (_) async {
              calls.add('c');
              return const PlayUrl(
                url: 'https://cdn.test/c.mp3',
                format: 'mp3',
                bitrate: 320000,
              );
            },
          ),
        ],
        resolverWaveDelay: const Duration(seconds: 5),
        raceTimeout: const Duration(milliseconds: 900),
      );
      final watch = Stopwatch()..start();

      final play = await catalog.resolve(
        _t(MusicSource.kugou, 'k1', '稻香'),
        preference: AudioQualityPreference.high,
      );

      expect(watch.elapsedMilliseconds, lessThan(500));
      expect(play.resolverName, '脚本C');
      expect(calls, <String>['a', 'b', 'c']);
    });

    test('脚本失败后进入冷却降权，冷却结束恢复原有优先级', () async {
      var now = DateTime(2026, 12, 23, 12);
      final tracker = ResolverHealthTracker(
        now: () => now,
        cooldown: const Duration(seconds: 30),
      );
      var highFails = true;
      final calls = <String>[];
      final official = FakeSourceClient(
        MusicSource.kugou,
        onResolve: (_) async => throw const SourceException('需要会员'),
      );
      final catalog = MusicCatalog(
        clients: <MusicSource, MusicSourceClient>{MusicSource.kugou: official},
        resolvers: <CommunityResolver>[
          _PrioritizedFakeResolver(
            id: 'normal',
            name: '普通源',
            priority: 0,
            onResolve: (_) async {
              calls.add('normal');
              return const PlayUrl(
                url: 'https://cdn.test/normal.mp3',
                format: 'mp3',
                bitrate: 320000,
              );
            },
          ),
          _PrioritizedFakeResolver(
            id: 'high',
            name: '优先源',
            priority: 1,
            onResolve: (_) async {
              calls.add('high');
              if (highFails) throw const SourceException('上游限流');
              return const PlayUrl(
                url: 'https://cdn.test/high.mp3',
                format: 'mp3',
                bitrate: 320000,
              );
            },
          ),
        ],
        resolverWaveSize: 1,
        resolverWaveDelay: const Duration(milliseconds: 20),
        raceTimeout: const Duration(seconds: 1),
        resolverHealth: tracker,
      );
      final track = _t(MusicSource.kugou, 'k1', '稻香');

      final first = await catalog.resolve(
        track,
        preference: AudioQualityPreference.high,
      );
      expect(calls, <String>['high', 'normal']);
      expect(first.resolverName, '普通源');
      expect(tracker.isCooling('high'), isTrue);
      expect(tracker.failuresOf('high'), 1);

      // 冷却期内即使优先级更高也排到健康脚本后面，不再首轮启动。
      calls.clear();
      final second = await catalog.resolve(
        track,
        preference: AudioQualityPreference.high,
      );
      expect(second.resolverName, '普通源');
      expect(calls, <String>['normal']);

      // 30 秒冷却结束后恢复优先；成功一次后失败记录清零。
      now = now.add(const Duration(seconds: 31));
      calls.clear();
      highFails = false;
      final third = await catalog.resolve(
        track,
        preference: AudioQualityPreference.high,
      );
      expect(third.resolverName, '优先源');
      expect(calls, <String>['high']);
      expect(tracker.isCooling('high'), isFalse);
      expect(tracker.failuresOf('high'), 0);
    });

    test('竞速胜出后取消仍在等待的解析器，下一首不会被旧调用堵住', () async {
      final gate = Completer<PlayUrl>();
      var fastShouldFail = false;
      final slow = _CancellableSlowResolver(
        id: 'slow',
        name: '慢脚本',
        supports: <MusicSource>{MusicSource.kugou},
        firstGate: gate,
        onLater: (_) async =>
            const PlayUrl(url: 'https://slow/next.mp3', bitrate: 320000),
      );
      final fast = _FakeResolver(
        id: 'fast',
        name: '快脚本',
        supports: <MusicSource>{MusicSource.kugou},
        onResolve: (_) async {
          if (fastShouldFail) throw const SourceException('快脚本这次失败');
          return const PlayUrl(url: 'https://fast/ok.mp3', bitrate: 320000);
        },
      );
      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[slow, fast],
        raceTimeout: const Duration(seconds: 2),
      );
      final track = _t(MusicSource.kugou, 'k1', '晴天');
      final first = await catalog.resolve(
        track,
        preference: AudioQualityPreference.high,
      );
      expect(first.resolverName, '快脚本');
      await Future<void>.delayed(Duration.zero);
      expect(slow.cancelled, isTrue);

      fastShouldFail = true;
      final sw = Stopwatch()..start();
      final second = await catalog.resolve(
        track,
        preference: AudioQualityPreference.high,
      );
      expect(second.resolverName, '慢脚本');
      expect(second.url.url, 'https://slow/next.mp3');
      expect(sw.elapsed, lessThan(const Duration(seconds: 1)));
      expect(slow.calls, 2);
    });

    test('竞速胜出后被取消的解析器迟到成功，不再补写候选成功日志', () async {
      final log = KesongLog.instance;
      log.resetForTesting();
      addTearDown(log.resetForTesting);
      final gate = Completer<PlayUrl>();
      final slow = _LateSuccessCancellableResolver(
        id: 'slow-late',
        name: '慢脚本',
        supports: <MusicSource>{MusicSource.kugou},
        gate: gate,
      );
      final fast = _FakeResolver(
        id: 'fast',
        name: '快脚本',
        supports: <MusicSource>{MusicSource.kugou},
        onResolve: (_) async =>
            const PlayUrl(url: 'https://fast/ok.mp3', bitrate: 320000),
      );
      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[slow, fast],
        raceTimeout: const Duration(seconds: 2),
      );
      final result = await catalog.resolve(
        _t(MusicSource.kugou, 'k1', '晴天'),
        preference: AudioQualityPreference.high,
        attemptId: 'p-late',
      );
      expect(result.resolverName, '快脚本');
      expect(slow.cancelled, isTrue);
      gate.complete(
        const PlayUrl(url: 'https://slow/late.mp3', bitrate: 320000),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      final candidateLogs = log.entries.where(
        (entry) =>
            entry.event == 'resolve.candidate' &&
            entry.attemptId == 'p-late' &&
            entry.message.contains('慢脚本'),
      );
      expect(candidateLogs, isEmpty);
      final finish = log.entries.singleWhere(
        (entry) => entry.event == 'resolve.race.finish',
      );
      expect(finish.fields['cancelled'], contains('慢脚本'));
    });

    test('动态音质解析器没有真实码率时不伪造无损兜底，也不提前判定达标', () async {
      final resolver = _DynamicCappedResolver(
        id: 'dyn',
        name: '洛雪脚本',
        supports: <MusicSource>{MusicSource.kugou},
        maxQualityRank: 3,
        qualityIsDynamic: true,
        onResolve: (_) async =>
            const PlayUrl(url: 'https://example.com/a.mp3', bitrate: null),
      );
      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[resolver],
        raceTimeout: const Duration(milliseconds: 50),
      );
      final result = await catalog.resolve(
        _t(MusicSource.kugou, 'k1', '晴天'),
        preference: AudioQualityPreference.lossless,
      );
      expect(result.resolverName, '洛雪脚本');
      expect(result.url.bitrate, isNull);
    });

    test('默认取流总预算为 18 秒，覆盖洛雪脚本 14 秒降级预算与校验余量', () {
      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
      );
      expect(catalog.raceTimeout, const Duration(seconds: 18));
      expect(catalog.resolverWaveSize, 2);
      expect(catalog.resolverWaveDelay, const Duration(milliseconds: 1500));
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
          onSearch: (_) async => SearchResult(tracks: <Track>[], total: 0),
        ),
        qq: FakeSourceClient(MusicSource.qq),
        kuwo: FakeSourceClient(
          MusicSource.kuwo,
          onSearch: (_) async => SearchResult(tracks: <Track>[], total: 0),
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

    test('切源竞态：切源前发出的旧搜索晚到后不会覆盖新源结果，关键词保持', () async {
      final slow = Completer<SearchResult>();
      final catalog = MusicCatalog(
        clients: {
          MusicSource.kugou: FakeSourceClient(
            MusicSource.kugou,
            onSearch: (_) => slow.future,
          ),
          MusicSource.qq: FakeSourceClient(
            MusicSource.qq,
            onSearch: (keyword) async => SearchResult(
              tracks: <Track>[_t(MusicSource.qq, 'q1', keyword)],
              total: 1,
            ),
          ),
          MusicSource.kuwo: FakeSourceClient(
            MusicSource.kuwo,
            onSearch: (keyword) async =>
                SearchResult(tracks: const <Track>[], total: 0),
          ),
        },
      );
      final container = makeContainer(catalog);
      final controller = container.read(searchControllerProvider.notifier);
      await Future<void>.delayed(Duration.zero);

      final oldRequest = controller.submit('稻香');
      await Future<void>.delayed(Duration.zero);
      await controller.setSource(MusicSource.qq);
      var state = container.read(searchControllerProvider);
      expect(state.source, MusicSource.qq);
      expect(state.query, '稻香');
      expect(state.tracks.single.source, MusicSource.qq);

      slow.complete(
        SearchResult(
          tracks: <Track>[_t(MusicSource.kugou, 'k1', '旧结果')],
          total: 1,
        ),
      );
      await oldRequest;
      state = container.read(searchControllerProvider);
      expect(state.source, MusicSource.qq);
      expect(state.query, '稻香');
      expect(state.tracks.single.source, MusicSource.qq);
      expect(state.phase, SearchPhase.ready);
      expect(state.history, <String>['稻香']);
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
