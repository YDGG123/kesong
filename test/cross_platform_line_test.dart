import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/player/data/community_resolvers.dart';
import 'package:kesong/features/player/data/line_candidate_matcher.dart';
import 'package:kesong/features/player/data/music_catalog.dart';
import 'package:kesong/features/player/data/platform_adapters.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/plugins/capabilities/plugin_source_adapter.dart';
import 'package:kesong/features/plugins/models/plugin_error.dart';
import 'package:kesong/features/plugins/models/plugin_manifest.dart';
import 'package:kesong/features/plugins/runtime/fake_plugin_runtime.dart';
import 'package:kesong/features/plugins/runtime/plugin_runtime.dart';

import 'support/fakes.dart';
import 'support/plugin_test_support.dart';

Track _t(
  MusicSource source,
  String ref,
  String title, {
  String artist = '周杰伦',
  double? duration = 223,
  String album = '专辑',
  List<Track> alts = const <Track>[],
  Map<String, dynamic> data = const <String, dynamic>{},
}) {
  return Track(
    id: '${source.id}:$ref',
    source: source,
    title: title,
    artist: artist,
    ref: ref,
    album: album,
    duration: duration,
    alts: alts,
    data: data,
  );
}

class _CountingClient extends FakeSourceClient {
  _CountingClient(super.source, {super.onSearch, super.onResolve});

  int searchCalls = 0;
  int resolveCalls = 0;

  @override
  Future<SearchResult> search(
    String keyword, {
    int page = 1,
    int pageSize = 20,
  }) {
    searchCalls++;
    return super.search(keyword, page: page, pageSize: pageSize);
  }

  @override
  Future<PlayUrl> resolve(Track track) {
    resolveCalls++;
    return super.resolve(track);
  }
}

class _FakeLineResolver
    implements
        CommunityResolver,
        OpenCommunityResolver,
        CrossPlatformLineResolver,
        CancellableResolver,
        UpstreamCooldownAwareResolver {
  _FakeLineResolver({
    required this.id,
    required this.name,
    required this.accept,
    this.handler,
    this.cooling = false,
    this.onCancel,
  });

  @override
  final String id;
  @override
  final String name;
  final bool Function(MusicSource source) accept;
  final Future<PlayUrl> Function(Track track)? handler;
  final bool cooling;
  final void Function()? onCancel;

  int calls = 0;
  int cancelCalls = 0;
  final List<Track> seen = <Track>[];

  @override
  Set<MusicSource> get supports => const <MusicSource>{};

  @override
  bool accepts(MusicSource source) => accept(source);

  @override
  bool get isUpstreamCoolingDown => cooling;

  @override
  Future<PlayUrl> resolve(Track track) async {
    calls++;
    seen.add(track);
    final h = handler;
    if (h != null) return h(track);
    return PlayUrl(
      url: 'https://line.test/${track.source.id}/${track.ref}.mp3',
      format: 'mp3',
      bitrate: 320000,
    );
  }

  @override
  void cancelPending() {
    cancelCalls++;
    onCancel?.call();
  }
}

Future<PluginCommunityResolver> _pluginResolver({
  required Future<Object?> Function(FakeRuntimeCall call) onInvoke,
  Map<String, Object?> constants = const <String, Object?>{},
}) async {
  final manifest = PluginManifest.parse(sampleManifestMap());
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
      storage: <String, String>{},
      localeStrings: <String, String>{},
    ),
    onHostRequest: (_) async => null,
  );
  final registration = RegisteredSource(
    id: manifest.sources.single.id,
    capabilities: <String, RegisteredCapability>{
      'playback.audio@1': RegisteredCapability(
        methods: const <String>{'getAudioSource'},
        constants: <String, Object?>{'foreignSongs': true, ...constants},
      ),
    },
  );
  return PluginCommunityResolver(
    pluginId: manifest.id,
    pluginName: manifest.name,
    manifest: manifest,
    declaration: manifest.sources.single,
    registration: registration,
    runtime: runtime,
    probe: (u, {required seconds, required format, required headers}) async =>
        PlayUrl(url: u, format: format, bitrate: 320000),
  );
}

MusicCatalog _catalog({
  required Map<MusicSource, MusicSourceClient> clients,
  List<CommunityResolver> resolvers = const <CommunityResolver>[],
  Duration timeout = const Duration(seconds: 4),
  int maxPlatforms = 2,
}) {
  return MusicCatalog(
    clients: clients,
    resolvers: resolvers,
    raceTimeout: const Duration(milliseconds: 400),
    losslessFirstWindow: Duration.zero,
    highFallbackGrace: null,
    preferredQualityGrace: const Duration(milliseconds: 10),
    crossPlatformTimeout: timeout,
    crossPlatformMaxPlatforms: maxPlatforms,
  );
}

void main() {
  group('平台适配表', () {
    test('内置平台映射、展示名与洛雪字段完整，未知来源走通用兜底', () {
      expect(kBuiltinPlatformAdapters.map((a) => a.sourceId), <String>[
        'qq',
        'kugou',
        'kuwo',
        'netease',
      ]);
      expect(platformAdapters.all.map((a) => a.lxPlatform), <String>[
        'tx',
        'kg',
        'kw',
        'wy',
      ]);
      expect(platformAdapters.bySourceId('kuwo')!.lineLabel, '酷我线路');
      expect(platformAdapters.bySourceId('netease')!.lxPlatform, 'wy');
      expect(platformAdapters.resolveSource('kg'), MusicSource.kugou);
      expect(platformAdapters.resolveSource('wy'), MusicSource.netease);
      expect(platformAdapters.resolveSource('qq'), MusicSource.qq);
      expect(platformAdapters.resolveSource('soda'), const MusicSource('soda'));
      expect(platformAdapters.resolveSource('  '), isNull);

      final registry = PlatformAdapterRegistry(
        adapters: kBuiltinPlatformAdapters,
      );
      registry.register(
        const PlatformAdapter(
          sourceId: 'soda',
          lxPlatform: 'qs',
          displayName: '汽水音乐',
          shortName: '汽水',
          lxDisplayName: '汽水音乐',
          lxIdFields: <String>['songmid'],
        ),
      );
      final soda = registry.adapterFor(const MusicSource('soda'));
      expect(soda.displayName, '汽水音乐');
      expect(soda.lineLabel, '汽水线路');
      expect(registry.lxSourceId('qs'), 'soda');
      final fallback = PlatformAdapter.generic(const MusicSource('plugin-x'));
      expect(fallback.displayName, isNotEmpty);
      expect(fallback.shortName, isNotEmpty);
    });

    test('公开 DTO 与公开标识不携带私有 data', () {
      final track = _t(
        MusicSource.kuwo,
        'KW123',
        '晴天',
        data: <String, dynamic>{
          'rid': 'KW123',
          'songmid': 'MID9',
          'secret': 'cookie-abc',
          'kugouAuthTicket': <String, dynamic>{'token': 'x'},
        },
      );
      final dto = publicSongDto(track);
      expect(dto['id'], 'KW123');
      expect(dto['source'], 'kuwo');
      expect(dto.containsKey('data'), isFalse);
      expect(
        dto.values.any((v) => v.toString().contains('cookie-abc')),
        isFalse,
      );

      final candidate = publicCandidateDto(track);
      expect(candidate['source'], 'kuwo');
      expect(candidate.containsKey('data'), isFalse);

      final ids = platformAdapters
          .adapterFor(MusicSource.kuwo)
          .publicIdentifiers(track);
      expect(ids, containsPair('ref', 'KW123'));
      expect(ids, containsPair('rid', 'KW123'));
      expect(ids.values, isNot(contains('cookie-abc')));
      expect(ids.containsKey('secret'), isFalse);

      final foreign = foreignSongDtoFromTrack(track);
      expect(foreign['source'], 'kuwo');
      expect(foreign.containsKey('data'), isFalse);
    });
  });

  group('高置信候选匹配器', () {
    const matcher = CrossPlatformMatchMatcher();

    test('同歌名同歌手且时长差在容限内才通过', () {
      final origin = _t(MusicSource.qq, 'q1', '晴天', duration: 269);
      expect(
        matcher.isHighConfidenceMatch(
          origin,
          _t(MusicSource.kuwo, 'k1', '晴天', duration: 269),
        ),
        isTrue,
      );
      expect(
        matcher.isHighConfidenceMatch(
          origin,
          _t(MusicSource.kuwo, 'k1', '晴天', duration: 277),
        ),
        isTrue,
      );
      expect(
        matcher.isHighConfidenceMatch(
          origin,
          _t(MusicSource.kuwo, 'k1', '晴天', duration: 278),
        ),
        isFalse,
      );
      expect(
        matcher.isHighConfidenceMatch(
          origin,
          _t(MusicSource.kuwo, 'k1', '晴天', artist: '其他歌手'),
        ),
        isFalse,
      );
      expect(
        matcher.isHighConfidenceMatch(
          origin,
          _t(MusicSource.kuwo, 'k1', '稻香', duration: 269),
        ),
        isFalse,
      );
      expect(
        matcher.isHighConfidenceMatch(
          origin,
          _t(MusicSource.kuwo, 'k1', '晴天', duration: null),
        ),
        isFalse,
      );
      expect(
        matcher.isHighConfidenceMatch(
          _t(MusicSource.qq, 'q1', '晴天', duration: null),
          _t(MusicSource.kuwo, 'k1', '晴天', duration: 269),
        ),
        isFalse,
      );
      expect(
        matcher.isHighConfidenceMatch(
          origin,
          _t(MusicSource.kuwo, '', '晴天', duration: 269),
        ),
        isFalse,
      );
    });

    test('版本噪声（Live/伴奏/Remix/翻唱）不一致时宁可不接，双方一致才接', () {
      final origin = _t(MusicSource.qq, 'q1', '晴天', duration: 269);
      expect(
        matcher.isHighConfidenceMatch(
          origin,
          _t(MusicSource.kuwo, 'k1', '晴天 (Live)', duration: 269),
        ),
        isFalse,
      );
      expect(
        matcher.isHighConfidenceMatch(
          origin,
          _t(MusicSource.kuwo, 'k1', '晴天（伴奏）', duration: 269),
        ),
        isFalse,
      );
      expect(
        matcher.isHighConfidenceMatch(
          origin,
          _t(MusicSource.kuwo, 'k1', '晴天 Remix', duration: 269),
        ),
        isFalse,
      );
      final liveOrigin = _t(MusicSource.qq, 'q1', '晴天 (Live)', duration: 269);
      expect(
        matcher.isHighConfidenceMatch(
          liveOrigin,
          _t(MusicSource.kuwo, 'k1', '晴天（现场版）', duration: 270),
        ),
        isTrue,
      );
      final remixOrigin = _t(MusicSource.qq, 'q1', '晴天 (Remix)', duration: 269);
      expect(
        matcher.isHighConfidenceMatch(
          remixOrigin,
          _t(MusicSource.kuwo, 'k1', '晴天 Remix', duration: 269),
        ),
        isTrue,
      );
    });
  });

  group('插件返回线路字段与跨平台模式', () {
    test('解析插件返回的 viaSource/viaLabel（兼容洛雪平台号），旧插件缺省为空', () async {
      final track = _t(MusicSource.qq, 'q1', '晴天');
      final withLine = await playUrlFromAudioSourceDto(<String, Object?>{
        'url': 'https://example.test/a.mp3',
        'viaSource': 'kg',
        'viaLabel': '酷狗自搜线路',
      }, track: track);
      expect(withLine.lineSource, MusicSource.kugou);
      expect(withLine.lineLabel, '酷狗自搜线路');

      final viaId = await playUrlFromAudioSourceDto(<String, Object?>{
        'url': 'https://example.test/b.mp3',
        'viaSource': 'netease',
      }, track: track);
      expect(viaId.lineSource, MusicSource.netease);
      expect(viaId.lineLabel, isNull);

      final legacy = await playUrlFromAudioSourceDto(<String, Object?>{
        'url': 'https://example.test/c.mp3',
      }, track: track);
      expect(legacy.lineSource, isNull);
      expect(legacy.lineLabel, isNull);
    });

    test(
      'PluginCommunityResolver 是跨平台线路提供者；模式 A 目标候选 DTO 带目标平台且无 data',
      () async {
        final resolver = await _pluginResolver(
          constants: <String, Object?>{
            'foreignSources': <String>['kuwo', 'netease'],
          },
          onInvoke: (call) async {
            final dto = call.args[0]! as Map;
            return <String, Object?>{
              'url': 'https://example.test/${dto['source']}-${dto['id']}.mp3',
              'bitrate': 320000,
              'bitrateVerified': true,
            };
          },
        );
        expect(resolver, isA<CrossPlatformLineResolver>());
        expect(resolver.supportsSelfCrossSearch, isFalse);

        final candidate = _t(
          MusicSource.kuwo,
          'KW7',
          '晴天',
          data: <String, dynamic>{'secret': 'must-not-leak'},
        );
        final url = await resolver.resolve(candidate);
        expect(url.url, 'https://example.test/kuwo-KW7.mp3');
        final dto =
            (resolver.runtime as FakePluginRuntime).calls.single.args[0]!
                as Map;
        expect(dto['id'], 'KW7');
        expect(dto['source'], 'kuwo');
        expect(dto.containsKey('data'), isFalse);
      },
    );

    test('模式 B 自搜声明：原曲 DTO 无 data，附带公开 candidates，返回 viaSource 写入线路', () async {
      final resolver = await _pluginResolver(
        constants: <String, Object?>{
          'foreignSources': <String>['qq'],
          'selfCrossSearch': true,
        },
        onInvoke: (call) async => <String, Object?>{
          'url': 'https://example.test/self.mp3',
          'bitrate': 320000,
          'bitrateVerified': true,
          'viaSource': 'kugou',
          'viaLabel': '酷狗自搜',
        },
      );
      expect(resolver.supportsSelfCrossSearch, isTrue);
      final origin = _t(
        MusicSource.qq,
        'q1',
        '晴天',
        data: <String, dynamic>{'secret': 'must-not-leak'},
      );
      final candidate = _t(
        MusicSource.kugou,
        'HASH9',
        '晴天',
        data: <String, dynamic>{'secret': 'candidate-secret'},
      );
      final url = await resolver.resolveWithCrossCandidates(origin, <Track>[
        candidate,
      ]);
      expect(url.url, 'https://example.test/self.mp3');
      expect(url.lineSource, MusicSource.kugou);
      expect(url.lineLabel, '酷狗自搜');
      final dto =
          (resolver.runtime as FakePluginRuntime).calls.single.args[0]! as Map;
      expect(dto['source'], 'qq');
      expect(dto['id'], 'q1');
      expect(dto.containsKey('data'), isFalse);
      final candidates = dto['candidates'] as List;
      expect(candidates, hasLength(1));
      final c0 = candidates.single as Map;
      expect(c0['id'], 'HASH9');
      expect(c0['source'], 'kugou');
      expect(c0.containsKey('data'), isFalse);
      expect(c0.toString(), isNot(contains('candidate-secret')));

      // 模式 B 即使没有候选也要带空 candidates 数组，让声明自搜的插件识别调用。
      await resolver.resolveWithCrossCandidates(origin, const <Track>[]);
      final emptyDto =
          (resolver.runtime as FakePluginRuntime).calls.last.args[0]! as Map;
      expect(emptyDto['candidates'], isA<List>());
      expect(emptyDto['candidates'], isEmpty);
      expect(emptyDto.containsKey('data'), isFalse);
    });
  });

  group('MusicCatalog 跨平台补源', () {
    test('同源成功时完全不进入跨平台阶段（不搜、不调线路）', () async {
      final line = _FakeLineResolver(
        id: 'line',
        name: '酷狗线路',
        accept: (s) => s == MusicSource.kugou,
      );
      final qq = _CountingClient(
        MusicSource.qq,
        onResolve: (_) async =>
            const PlayUrl(url: 'https://example.test/qq.mp3', bitrate: 320000),
      );
      final kugou = _CountingClient(MusicSource.kugou);
      final catalog = _catalog(
        clients: {MusicSource.qq: qq, MusicSource.kugou: kugou},
        resolvers: <CommunityResolver>[line],
      );
      final play = await catalog.resolve(_t(MusicSource.qq, 'q1', '晴天'));
      expect(play.url.url, 'https://example.test/qq.mp3');
      expect(play.originSource, MusicSource.qq);
      expect(play.lineSource, MusicSource.qq);
      expect(play.lineLabel, isNull);
      expect(line.calls, 0);
      expect(kugou.searchCalls, 0);
      expect(kugou.resolveCalls, 0);
    });

    test('同源失败后按需搜索命中目标平台，交给插件/LX 线路；官方目标客户端只搜不取流', () async {
      final line = _FakeLineResolver(
        id: 'lx-kg',
        name: '测试脚本·酷狗音乐',
        accept: (s) => s == MusicSource.kugou,
      );
      final qq = _CountingClient(
        MusicSource.qq,
        onResolve: (_) async => throw const SourceException('会员曲'),
        onSearch: (_) async => SearchResult(tracks: <Track>[], total: 0),
      );
      final kugou = _CountingClient(
        MusicSource.kugou,
        onSearch: (_) async => SearchResult(
          tracks: <Track>[
            _t(MusicSource.kugou, 'wrong', '晴天 (Live)', duration: 223),
            _t(MusicSource.kugou, 'k1', '晴天', duration: 224),
            _t(MusicSource.kugou, 'k2', '晴天', duration: 223),
          ],
          total: 3,
        ),
        onResolve: (_) async => const PlayUrl(
          url: 'https://official.test/should-not-be-used.mp3',
          bitrate: 320000,
        ),
      );
      final catalog = _catalog(
        clients: {MusicSource.qq: qq, MusicSource.kugou: kugou},
        resolvers: <CommunityResolver>[line],
      );
      final origin = _t(
        MusicSource.qq,
        'q1',
        '晴天',
        duration: 223,
        data: <String, dynamic>{'secret': 'cookie-qq'},
      );
      final play = await catalog.resolve(origin);
      expect(play.url.url, 'https://line.test/kugou/k1.mp3');
      expect(play.originSource, MusicSource.qq);
      expect(play.lineSource, MusicSource.kugou);
      expect(play.lineLabel, '酷狗线路');
      expect(play.via.source, MusicSource.kugou);
      expect(play.via.ref, 'k1');
      expect(play.resolverName, '测试脚本·酷狗音乐');
      // 每个目标平台最多 1 个候选：命中第一条高置信候选即止。
      expect(line.calls, 1);
      expect(line.seen.single.ref, 'k1');
      expect(line.seen.single.data, isEmpty);
      // 官方目标客户端只允许被搜索用于找候选，绝不作为线路取流。
      expect(kugou.searchCalls, 1);
      expect(kugou.resolveCalls, 0);
    });

    test('单次最多尝试 2 个目标平台、每平台最多 1 个候选；首个失败继续第二个', () async {
      final attemptedSources = <MusicSource>[];
      final line = _FakeLineResolver(
        id: 'line-all',
        name: '多平台补源',
        accept: (s) => s != MusicSource.qq,
        handler: (track) async {
          attemptedSources.add(track.source);
          if (track.source == MusicSource.kugou) {
            throw const SourceException('酷狗线路挂了');
          }
          return PlayUrl(
            url: 'https://line.test/${track.source.id}/${track.ref}.mp3',
            bitrate: 320000,
          );
        },
      );
      final qq = _CountingClient(
        MusicSource.qq,
        onResolve: (_) async => throw const SourceException('会员曲'),
        onSearch: (_) async => SearchResult(tracks: <Track>[], total: 0),
      );
      final kugou = _CountingClient(
        MusicSource.kugou,
        onSearch: (_) async => SearchResult(
          tracks: <Track>[
            _t(MusicSource.kugou, 'k1', '晴天', duration: 223),
            _t(MusicSource.kugou, 'k2', '晴天', duration: 223),
          ],
          total: 2,
        ),
        onResolve: (_) async => throw const SourceException('官方不能用'),
      );
      final kuwo = _CountingClient(
        MusicSource.kuwo,
        onSearch: (_) async => SearchResult(
          tracks: <Track>[_t(MusicSource.kuwo, 'w1', '晴天', duration: 223)],
          total: 1,
        ),
        onResolve: (_) async => throw const SourceException('官方不能用'),
      );
      final netease = _CountingClient(
        MusicSource.netease,
        onSearch: (_) async => SearchResult(
          tracks: <Track>[_t(MusicSource.netease, 'n1', '晴天', duration: 223)],
          total: 1,
        ),
        onResolve: (_) async => throw const SourceException('官方不能用'),
      );
      final catalog = _catalog(
        clients: {
          MusicSource.qq: qq,
          MusicSource.kugou: kugou,
          MusicSource.kuwo: kuwo,
          MusicSource.netease: netease,
        },
        resolvers: <CommunityResolver>[line],
      );
      final play = await catalog.resolve(_t(MusicSource.qq, 'q1', '晴天'));
      expect(play.lineSource, MusicSource.kuwo);
      expect(play.via.ref, 'w1');
      expect(attemptedSources, <MusicSource>[
        MusicSource.kugou,
        MusicSource.kuwo,
      ]);
      expect(line.calls, 2);
      expect(kugou.searchCalls, 1);
      expect(kuwo.searchCalls, 1);
      // 超过 2 个目标平台的搜索不会发出，官方客户端 resolve 一次都不调用。
      expect(netease.searchCalls, 0);
      expect(kugou.resolveCalls, 0);
      expect(kuwo.resolveCalls, 0);
      expect(netease.resolveCalls, 0);
    });

    test('alts 优先且零搜索；保留原曲并记录实际线路', () async {
      final line = _FakeLineResolver(
        id: 'line',
        name: '酷我线路',
        accept: (s) => s == MusicSource.kuwo,
      );
      final qq = _CountingClient(
        MusicSource.qq,
        onResolve: (_) async => throw const SourceException('会员曲'),
        onSearch: (_) async => SearchResult(tracks: <Track>[], total: 0),
      );
      final catalog = _catalog(
        clients: {MusicSource.qq: qq},
        resolvers: <CommunityResolver>[line],
      );
      final badAlt = _t(MusicSource.kugou, 'k-bad', '晴天 (Live)', duration: 223);
      final goodAlt = _t(MusicSource.kuwo, 'w-good', '晴天', duration: 223);
      final origin = _t(
        MusicSource.qq,
        'q1',
        '晴天',
        alts: <Track>[badAlt, goodAlt],
      );
      final play = await catalog.resolve(origin);
      expect(play.originSource, MusicSource.qq);
      expect(play.lineSource, MusicSource.kuwo);
      expect(play.via.ref, 'w-good');
      expect(play.resolverName, '酷我线路');
      expect(play.lineLabel, '酷我线路');
      expect(line.seen.map((t) => t.ref), <String>['w-good']);
      expect(line.seen.every((t) => t.data.isEmpty), isTrue);
      expect(qq.searchCalls, 0);
    });

    test('不匹配候选绝不放行（宁可不接），并回到原失败链路', () async {
      var kugouSearchCount = 0;
      final line = _FakeLineResolver(
        id: 'line',
        name: '酷狗线路',
        accept: (s) => s == MusicSource.kugou,
      );
      final qq = _CountingClient(
        MusicSource.qq,
        onResolve: (_) async => throw const SourceException('会员曲'),
        onSearch: (_) async => SearchResult(tracks: <Track>[], total: 0),
      );
      final kugou = _CountingClient(
        MusicSource.kugou,
        onSearch: (_) async {
          // 第一次是跨平台找候选；之后原回退链路再搜返回空，避免旧链路官方取流干扰断言。
          if (kugouSearchCount++ == 0) {
            return SearchResult(
              tracks: <Track>[
                _t(MusicSource.kugou, 'k1', '晴天 (伴奏)', duration: 223),
                _t(MusicSource.kugou, 'k2', '晴天', duration: 300),
                _t(MusicSource.kugou, 'k3', '晴天', duration: null),
              ],
              total: 3,
            );
          }
          return SearchResult(tracks: <Track>[], total: 0);
        },
        onResolve: (_) async => throw const SourceException('官方也没资源'),
      );
      final catalog = _catalog(
        clients: {MusicSource.qq: qq, MusicSource.kugou: kugou},
        resolvers: <CommunityResolver>[line],
      );
      await expectLater(
        catalog.resolve(_t(MusicSource.qq, 'q1', '晴天')),
        throwsA(isA<SourceException>()),
      );
      expect(line.calls, 0);
      expect(kugou.resolveCalls, 0);
    });

    test('冷却中的线路直接跳过', () async {
      final line = _FakeLineResolver(
        id: 'line',
        name: '冷却线路',
        accept: (s) => s == MusicSource.kugou,
        cooling: true,
      );
      final qq = _CountingClient(
        MusicSource.qq,
        onResolve: (_) async => throw const SourceException('会员曲'),
        onSearch: (_) async => SearchResult(tracks: <Track>[], total: 0),
      );
      final catalog = _catalog(
        clients: {MusicSource.qq: qq},
        resolvers: <CommunityResolver>[line],
      );
      await expectLater(
        catalog.resolve(_t(MusicSource.qq, 'q1', '晴天')),
        throwsA(isA<SourceException>()),
      );
      expect(line.calls, 0);
      expect(qq.searchCalls, 0);
    });

    test('跨平台独立超时预算：线路挂起时到点取消并回到原回退链路', () async {
      var kugouSearchCount = 0;
      final gate = Completer<PlayUrl>();
      final line = _FakeLineResolver(
        id: 'line-slow',
        name: '慢线路',
        accept: (s) => s == MusicSource.kugou,
        handler: (_) => gate.future,
        onCancel: () {
          if (!gate.isCompleted) {
            gate.completeError(const SourceException('请求已取消'));
          }
        },
      );
      final qq = _CountingClient(
        MusicSource.qq,
        onResolve: (_) async => throw const SourceException('会员曲'),
        onSearch: (_) async => SearchResult(tracks: <Track>[], total: 0),
      );
      final kugou = _CountingClient(
        MusicSource.kugou,
        onSearch: (_) async {
          if (kugouSearchCount++ == 0) {
            return SearchResult(
              tracks: <Track>[_t(MusicSource.kugou, 'k1', '晴天', duration: 223)],
              total: 1,
            );
          }
          return SearchResult(tracks: <Track>[], total: 0);
        },
        onResolve: (_) async => throw const SourceException('官方不能用'),
      );
      final catalog = _catalog(
        clients: {MusicSource.qq: qq, MusicSource.kugou: kugou},
        resolvers: <CommunityResolver>[line],
        timeout: const Duration(milliseconds: 160),
      );
      final sw = Stopwatch()..start();
      await expectLater(
        catalog.resolve(_t(MusicSource.qq, 'q1', '晴天')),
        throwsA(isA<SourceException>()),
      );
      sw.stop();
      expect(line.calls, 1);
      expect(line.cancelCalls, greaterThanOrEqualTo(1));
      expect(sw.elapsedMilliseconds, lessThan(1500));
      expect(kugou.resolveCalls, 0);
    });

    test('切歌取消：cancelPendingCrossPlatform 立刻取消并忽略跨平台结果', () async {
      var kugouSearchCount = 0;
      final gate = Completer<PlayUrl>();
      final line = _FakeLineResolver(
        id: 'line-cancel',
        name: '可取消线路',
        accept: (s) => s == MusicSource.kugou,
        handler: (_) => gate.future,
        onCancel: () {
          if (!gate.isCompleted) {
            gate.completeError(const SourceException('请求已取消'));
          }
        },
      );
      final qq = _CountingClient(
        MusicSource.qq,
        onResolve: (_) async => throw const SourceException('会员曲'),
        onSearch: (_) async => SearchResult(tracks: <Track>[], total: 0),
      );
      final kugou = _CountingClient(
        MusicSource.kugou,
        onSearch: (_) async {
          if (kugouSearchCount++ == 0) {
            return SearchResult(
              tracks: <Track>[_t(MusicSource.kugou, 'k1', '晴天', duration: 223)],
              total: 1,
            );
          }
          return SearchResult(tracks: <Track>[], total: 0);
        },
        onResolve: (_) async => throw const SourceException('官方不能用'),
      );
      final catalog = _catalog(
        clients: {MusicSource.qq: qq, MusicSource.kugou: kugou},
        resolvers: <CommunityResolver>[line],
        timeout: const Duration(seconds: 3),
      );
      final sw = Stopwatch()..start();
      final future = catalog.resolve(_t(MusicSource.qq, 'q1', '晴天'));
      await Future<void>.delayed(const Duration(milliseconds: 120));
      catalog.cancelPendingCrossPlatform();
      await expectLater(future, throwsA(isA<SourceException>()));
      sw.stop();
      expect(line.calls, 1);
      expect(line.cancelCalls, greaterThanOrEqualTo(1));
      expect(sw.elapsedMilliseconds, lessThan(1200));
    });

    test('模式 B：宿主把原曲 DTO 与公开候选交给自搜插件，结果记录 viaSource 线路', () async {
      var invokeCount = 0;
      final resolver = await _pluginResolver(
        constants: <String, Object?>{
          'foreignSources': <String>['qq'],
          'selfCrossSearch': true,
        },
        onInvoke: (call) async {
          invokeCount++;
          if (invokeCount == 1) {
            throw const PluginException('no-stream', '同源取不到');
          }
          final dto = call.args[0]! as Map;
          expect(dto['source'], 'qq');
          expect(dto['id'], 'q1');
          expect(dto.containsKey('data'), isFalse);
          final candidates = dto['candidates'] as List;
          expect(candidates, hasLength(1));
          final candidate = candidates.single as Map;
          expect(candidate['source'], 'kugou');
          expect(candidate['id'], 'HASH1');
          expect(candidate.containsKey('data'), isFalse);
          return <String, Object?>{
            'url': 'https://example.test/self-cross.mp3',
            'bitrate': 320000,
            'bitrateVerified': true,
            'viaSource': 'kugou',
            'viaLabel': '插件自搜酷狗',
          };
        },
      );
      final qq = _CountingClient(
        MusicSource.qq,
        onResolve: (_) async => throw const SourceException('会员曲'),
        onSearch: (_) async => SearchResult(tracks: <Track>[], total: 0),
      );
      final catalog = _catalog(
        clients: {MusicSource.qq: qq},
        resolvers: <CommunityResolver>[resolver],
      );
      final origin = _t(
        MusicSource.qq,
        'q1',
        '晴天',
        alts: <Track>[
          _t(
            MusicSource.kugou,
            'HASH1',
            '晴天',
            data: <String, dynamic>{'secret': 'alt-secret'},
          ),
        ],
        data: <String, dynamic>{'secret': 'cookie-qq'},
      );
      final play = await catalog.resolve(origin);
      expect(play.url.url, 'https://example.test/self-cross.mp3');
      expect(play.originSource, MusicSource.qq);
      expect(play.lineSource, MusicSource.kugou);
      expect(play.lineLabel, '插件自搜酷狗');
      expect(play.via.source, MusicSource.qq);
      expect(play.resolverName, 'iTunes 试听');
      expect(invokeCount, 2);
      expect((resolver.runtime as FakePluginRuntime).calls.length, 2);
    });
  });
}
