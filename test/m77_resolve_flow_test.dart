import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/core/diagnostics/kesong_log.dart';
import 'package:kesong/features/player/data/community_resolvers.dart';
import 'package:kesong/features/player/data/music_catalog.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/features/player/engine/playback_clock.dart';
import 'package:kesong/features/player/models/quality_preference.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/player/player_controller.dart';

import 'support/fakes.dart';

const _flac = PlayUrl(
  url: 'https://cdn.test/flac.flac',
  format: 'flac',
  bitrate: 1662000,
);
const _mp3_320 = PlayUrl(
  url: 'https://cdn.test/320.mp3',
  format: 'mp3',
  bitrate: 320000,
);
const _mp3_128 = PlayUrl(
  url: 'https://cdn.test/128.mp3',
  format: 'mp3',
  bitrate: 128000,
);

Track _track(String ref) => Track(
  id: 'qq:$ref',
  source: MusicSource.qq,
  title: '参悟',
  artist: '毒药',
  ref: ref,
  duration: 200,
);

class _FakeResolver implements CommunityResolver, CancellableResolver {
  _FakeResolver(this.id, this.supports, this.onResolve, {this.maxQualityRank});

  @override
  final String id;
  @override
  final Set<MusicSource> supports;
  final Future<PlayUrl> Function(Track track) onResolve;
  final int? maxQualityRank;

  int calls = 0;
  int cancelCalls = 0;

  @override
  String get name => id;

  @override
  Future<PlayUrl> resolve(Track track) {
    calls++;
    return onResolve(track);
  }

  @override
  void cancelPending() {
    cancelCalls++;
  }
}

/// 同时声明档位上限与动态音质标记的测试解析器（对应洛雪 dynamicQuality）。
class _DynamicCappedResolver extends _FakeResolver
    implements QualityCappedResolver, DynamicQualityResolver {
  _DynamicCappedResolver(super.id, super.supports, super.onResolve)
    : super(maxQualityRank: 3);

  @override
  bool get qualityIsDynamic => true;
}

class _Plain320Resolver extends _FakeResolver {
  _Plain320Resolver(super.id, super.supports, super.onResolve);
}

class _StubCatalog extends MusicCatalog {
  _StubCatalog({required this.onResolveTrack})
    : super(clients: const <MusicSource, MusicSourceClient>{});

  final Future<ResolvedPlay> Function(Track track) onResolveTrack;
  final Map<String, int> resolveCalls = <String, int>{};

  @override
  Future<ResolvedPlay> resolve(
    Track track, {
    Set<MusicSource> skip = const <MusicSource>{},
    Set<String> skipResolverNames = const <String>{},
    AudioQualityPreference preference = AudioQualityPreference.lossless,
    bool Function(MusicSource source)? preferOfficialFor,
    bool Function(Track track)? officialLastFor,
    void Function(MusicSource source)? onPreferredOfficialFailed,
    String? attemptId,
    bool enableCrossSourceLossless = false,
    Duration? fallbackGraceOverride,
    void Function(ResolvedPlay play)? onOfficialFallback,
  }) {
    resolveCalls[track.id] = (resolveCalls[track.id] ?? 0) + 1;
    return onResolveTrack(track);
  }
}

Future<void> _pumpUntil(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 4));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) throw StateError('pumpUntil 超时');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  group('M77 首轮高品宽限开播（highFallbackGrace）', () {
    test('无损偏好下 320K 先到且慢 FLAC 超时未到：宽限到点提前播 320K 并取消慢候选', () async {
      final slowFlacCompleter = Completer<PlayUrl>();
      final r320 = _Plain320Resolver('r320', <MusicSource>{
        MusicSource.qq,
      }, (_) async => _mp3_320);
      final rFlac = _DynamicCappedResolver('lxFlac', <MusicSource>{
        MusicSource.qq,
      }, (_) => slowFlacCompleter.future);
      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[r320, rFlac],
        raceTimeout: const Duration(seconds: 3),
        highFallbackGrace: const Duration(milliseconds: 220),
      );
      final before = KesongLog.instance.memoryCount;
      final sw = Stopwatch()..start();

      final result = await catalog.resolve(
        _track('m77-a'),
        preference: AudioQualityPreference.lossless,
      );

      expect(result.url.bitrate, 320000);
      expect(result.url.url, contains('320.mp3'));
      expect(sw.elapsedMilliseconds, lessThan(1200));
      expect(rFlac.cancelCalls, greaterThanOrEqualTo(1));
      final events = KesongLog.instance.entries
          .sublist(before)
          .map((e) => e.event)
          .toList();
      expect(events, contains('resolve.race.high_fallback'));
      if (!slowFlacCompleter.isCompleted) {
        slowFlacCompleter.complete(_flac);
      }
    });

    test('对照：宽限内 FLAC 先到，正常竞速出无损、不触发高品提前交付日志', () async {
      final r320 = _Plain320Resolver('r320b', <MusicSource>{MusicSource.qq}, (
        _,
      ) async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return _mp3_320;
      });
      final rFlac = _DynamicCappedResolver(
        'lxFlacB',
        <MusicSource>{MusicSource.qq},
        (_) async {
          await Future<void>.delayed(const Duration(milliseconds: 120));
          return _flac;
        },
      );
      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[r320, rFlac],
        highFallbackGrace: const Duration(milliseconds: 600),
      );
      final before = KesongLog.instance.memoryCount;
      final result = await catalog.resolve(
        _track('m77-b'),
        preference: AudioQualityPreference.lossless,
      );
      expect(result.url.format, 'flac');
      final events = KesongLog.instance.entries
          .sublist(before)
          .map((e) => e.event)
          .toList();
      expect(events, isNot(contains('resolve.race.high_fallback')));
    });

    test('边界：宽限到点只有 128K 时不提前切低品，继续等慢 FLAC', () async {
      final r128 = _Plain320Resolver('r128', <MusicSource>{
        MusicSource.qq,
      }, (_) async => _mp3_128);
      final rFlac = _DynamicCappedResolver(
        'lxFlacC',
        <MusicSource>{MusicSource.qq},
        (_) async {
          await Future<void>.delayed(const Duration(milliseconds: 520));
          return _flac;
        },
      );
      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[r128, rFlac],
        highFallbackGrace: const Duration(milliseconds: 150),
      );
      final before = KesongLog.instance.memoryCount;
      final sw = Stopwatch()..start();
      final result = await catalog.resolve(
        _track('m77-c'),
        preference: AudioQualityPreference.lossless,
      );
      expect(result.url.format, 'flac');
      expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(400));
      final events = KesongLog.instance.entries
          .sublist(before)
          .map((e) => e.event)
          .toList();
      expect(events, isNot(contains('resolve.race.high_fallback')));
    });

    test('边界：highFallbackGrace 传 null 时关闭高品宽限，等齐候选择优', () async {
      final r320 = _Plain320Resolver('r320d', <MusicSource>{
        MusicSource.qq,
      }, (_) async => _mp3_320);
      final rFlac = _DynamicCappedResolver(
        'lxFlacD',
        <MusicSource>{MusicSource.qq},
        (_) async {
          await Future<void>.delayed(const Duration(milliseconds: 320));
          return _flac;
        },
      );
      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[r320, rFlac],
        highFallbackGrace: null,
      );
      final result = await catalog.resolve(
        _track('m77-d'),
        preference: AudioQualityPreference.lossless,
      );
      expect(result.url.format, 'flac');
    });
  });

  group('M77 业务明确失败跳过原地重试', () {
    ProviderContainer makeContainer(_StubCatalog catalog) {
      return ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(MemoryKeyValueStore()),
          playbackClockProvider.overrideWithValue(
            PlaybackClock(nowMicros: () => 0),
          ),
          playbackRetryDelayProvider.overrideWithValue(Duration.zero),
          playerEngineProvider.overrideWithValue(FakePlayerEngine()),
          musicCatalogProvider.overrideWithValue(catalog),
        ],
      );
    }

    for (final msg in <String>[
      'QQ 音乐放不了（QQ 音乐官方：无数据（104003））',
      '洛雪脚本未返回可用播放地址',
      '音质 flac：该曲为会员专享，要会员才能取流',
    ]) {
      test('message 含明确业务拒绝「$msg」：不原地重试直接切下一首', () async {
        final trackA = _track('biz-fail');
        final trackB = _track('biz-next');
        final catalog = _StubCatalog(
          onResolveTrack: (track) async {
            if (track.id == trackA.id) {
              throw SourceException(msg);
            }
            return ResolvedPlay(
              url: _flac,
              via: Track(
                id: 'qq:biz-next',
                source: MusicSource.qq,
                title: '下一首',
                artist: '毒药',
                ref: 'biz-next',
              ),
              trace: <String>[],
            );
          },
        );
        final container = makeContainer(catalog);
        addTearDown(container.dispose);
        final controller = container.read(playerControllerProvider.notifier);
        final before = KesongLog.instance.memoryCount;

        await controller.playTrack(trackA, queue: <Track>[trackA, trackB]);
        await _pumpUntil(
          () =>
              container.read(playerControllerProvider).track?.id == trackB.id &&
              container.read(playerControllerProvider).status ==
                  PlaybackStatus.playing,
        );

        expect(catalog.resolveCalls[trackA.id], 1);
        final events = KesongLog.instance.entries
            .sublist(before)
            .map((e) => e.event)
            .toList();
        expect(events, contains('playback.retry.skip_definitive'));
        expect(events, isNot(contains('playback.retry')));
      });
    }

    test('边界对照：风控词藏在 trace 第 2 条且 message 普通时仍优先按风控跳过而非重试', () async {
      final trackA = _track('throttle-trace');
      final trackB = _track('throttle-next');
      final catalog = _StubCatalog(
        onResolveTrack: (track) async {
          if (track.id == trackA.id) {
            throw const SourceException(
              '洛雪取流失败',
              trace: <String>['宇宙脚本：上游接口风控冷却中（api.vkeys.cn，约 60s 后恢复）'],
            );
          }
          return ResolvedPlay(url: _flac, via: track, trace: const <String>[]);
        },
      );
      final container = makeContainer(catalog);
      addTearDown(container.dispose);
      final controller = container.read(playerControllerProvider.notifier);
      await controller.playTrack(trackA, queue: <Track>[trackA, trackB]);
      await _pumpUntil(
        () =>
            container.read(playerControllerProvider).track?.id == trackB.id &&
            container.read(playerControllerProvider).status ==
                PlaybackStatus.playing,
      );
      expect(catalog.resolveCalls[trackA.id], 1);
    });
  });
}
