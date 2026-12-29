import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/player/engine/kesong_player_bridge.dart';
import 'package:kesong/app/state/app_settings.dart';
import 'package:kesong/features/player/data/community_resolvers.dart';
import 'package:kesong/features/player/data/music_catalog.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/features/player/engine/player_engine.dart';
import 'package:kesong/features/player/engine/playback_clock.dart';
import 'package:kesong/features/player/models/quality_preference.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/player/player_controller.dart';
import 'package:kesong/features/account/source_membership.dart';
import 'package:kesong/core/diagnostics/kesong_log.dart';

import 'support/fakes.dart';

class _FakeResolver implements CommunityResolver, CancellableResolver {
  _FakeResolver(this.id, this.name, this.supports, this.onResolve);

  @override
  final String id;
  @override
  final String name;
  @override
  final Set<MusicSource> supports;

  final Future<PlayUrl> Function(Track track) onResolve;
  int calls = 0;
  int cancelCount = 0;

  @override
  Future<PlayUrl> resolve(Track track) {
    calls++;
    return onResolve(track);
  }

  @override
  void cancelPending() {
    cancelCount++;
  }
}

Track _altTrack(MusicSource source, String ref, {String? title}) {
  return Track(
    id: '${source.id}:$ref',
    source: source,
    title: title ?? kTrackA.title,
    artist: kTrackA.artist,
    ref: ref,
    album: kTrackA.album,
    duration: kTrackA.duration,
  );
}

const _flacUrl = PlayUrl(
  url: 'https://example.test/flac-song.flac',
  format: 'flac',
  bitrate: 1644000,
);

const _mp3Url = PlayUrl(
  url: 'https://example.test/song-320.mp3',
  format: 'mp3',
  bitrate: 320000,
);

void main() {
  _BridgeTests.run();
  group('MusicCatalog.resolveLosslessFromAlternatives', () {
    test('只搜未试过的跨源且最多 2 个源，拿到真无损立即返回并取消慢候选', () async {
      final qq = FakeSourceClient(MusicSource.qq);
      final kuwo = FakeSourceClient(MusicSource.kuwo);
      final kugou = FakeSourceClient(MusicSource.kugou);
      var qqSearch = 0;
      var kuwoSearch = 0;
      var kugouSearch = 0;
      qq.onSearch = (_) async {
        qqSearch++;
        return SearchResult(
          tracks: <Track>[_altTrack(MusicSource.qq, 'midQ')],
          total: 1,
        );
      };
      kuwo.onSearch = (_) async {
        kuwoSearch++;
        return SearchResult(
          tracks: <Track>[_altTrack(MusicSource.kuwo, 'ridW')],
          total: 1,
        );
      };
      kugou.onSearch = (_) async {
        kugouSearch++;
        return SearchResult(tracks: const <Track>[], total: 0);
      };
      qq.onResolve = (_) async => _mp3Url;
      kuwo.onResolve = (_) async => _flacUrl;

      final slowCompleter = Completer<PlayUrl>();
      final r1 = _FakeResolver('r1', '补源1', <MusicSource>{
        MusicSource.kuwo,
      }, (_) async => _mp3Url);
      final r2 = _FakeResolver('r2', '补源2', <MusicSource>{
        MusicSource.kuwo,
      }, (_) => slowCompleter.future);
      final r3 = _FakeResolver('r3', '补源3', <MusicSource>{
        MusicSource.kuwo,
      }, (_) async => _flacUrl);

      final catalog = MusicCatalog(
        clients: <MusicSource, FakeSourceClient>{
          MusicSource.kugou: kugou,
          MusicSource.qq: qq,
          MusicSource.kuwo: kuwo,
        },
        resolvers: <CommunityResolver>[r1, r2, r3],
        raceTimeout: const Duration(seconds: 3),
      );

      final sw = Stopwatch()..start();
      final found = await catalog.resolveLosslessFromAlternatives(
        kTrackA,
        budget: const Duration(seconds: 6),
      );
      expect(found, isNotNull);
      expect(found!.url.format, 'flac');
      expect(found.via.source, MusicSource.kuwo);
      expect(kugouSearch, 0, reason: '原曲所在源 kugou 不应重复搜索');
      expect(qqSearch + kuwoSearch, lessThanOrEqualTo(2));
      expect(r3.calls, 0, reason: '每个替代曲最多只跑 2 个补源解析器，第 3 个不应启动');
      expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('excludeSources 排除首轮已试过的替代源，不为它重复发搜索请求', () async {
      final qq = FakeSourceClient(MusicSource.qq);
      final kuwo = FakeSourceClient(MusicSource.kuwo);
      var qqSearch = 0;
      var kuwoSearch = 0;
      qq.onSearch = (_) async {
        qqSearch++;
        return SearchResult(
          tracks: <Track>[_altTrack(MusicSource.qq, 'midQ')],
          total: 1,
        );
      };
      kuwo.onSearch = (_) async {
        kuwoSearch++;
        return SearchResult(
          tracks: <Track>[_altTrack(MusicSource.kuwo, 'ridW')],
          total: 1,
        );
      };
      qq.onResolve = (_) async => _flacUrl;
      kuwo.onResolve = (_) async => _flacUrl;

      final catalog = MusicCatalog(
        clients: <MusicSource, FakeSourceClient>{
          MusicSource.qq: qq,
          MusicSource.kuwo: kuwo,
        },
      );
      final found = await catalog.resolveLosslessFromAlternatives(
        kTrackA,
        excludeSources: <MusicSource>{MusicSource.qq},
      );
      expect(found, isNotNull);
      expect(qqSearch, 0);
      expect(kuwoSearch, 1);
    });

    test('替代源只给 320K 或试听片段时返回 null，不拿低档冒充无损换流', () async {
      final qq = FakeSourceClient(MusicSource.qq);
      final kuwo = FakeSourceClient(MusicSource.kuwo);
      qq.onSearch = (_) async => SearchResult(
        tracks: <Track>[_altTrack(MusicSource.qq, 'q1')],
        total: 1,
      );
      kuwo.onSearch = (_) async => SearchResult(
        tracks: <Track>[_altTrack(MusicSource.kuwo, 'w1')],
        total: 1,
      );
      qq.onResolve = (_) async => _mp3Url;
      kuwo.onResolve = (_) async => const PlayUrl(
        url: 'https://example.test/preview.mp3',
        format: 'mp3',
        bitrate: 320000,
        partial: true,
      );
      final catalog = MusicCatalog(
        clients: <MusicSource, FakeSourceClient>{
          MusicSource.qq: qq,
          MusicSource.kuwo: kuwo,
        },
      );
      final found = await catalog.resolveLosslessFromAlternatives(kTrackA);
      expect(found, isNull);
    });

    test('搜索失败、同名不同歌手或时长严重不符时过滤且不发多余取流', () async {
      final qq = FakeSourceClient(MusicSource.qq);
      final kuwo = FakeSourceClient(MusicSource.kuwo);
      qq.onSearch = (_) async => throw StateError('搜索接口 502');
      kuwo.onSearch = (_) async => SearchResult(
        tracks: <Track>[
          Track(
            id: 'kuwo:other',
            source: MusicSource.kuwo,
            title: kTrackA.title,
            artist: '完全不相干的歌手',
            ref: 'other',
            duration: 120,
          ),
        ],
        total: 1,
      );
      var kuwoResolve = 0;
      kuwo.onResolve = (_) async {
        kuwoResolve++;
        return _flacUrl;
      };
      final catalog = MusicCatalog(
        clients: <MusicSource, FakeSourceClient>{
          MusicSource.qq: qq,
          MusicSource.kuwo: kuwo,
        },
      );
      final found = await catalog.resolveLosslessFromAlternatives(kTrackA);
      expect(found, isNull);
      expect(kuwoResolve, 0);
    });

    test('搜索源一直挂起不响应时，按预算超时返回 null 而不无限卡住', () async {
      final qq = FakeSourceClient(MusicSource.qq);
      qq.onSearch = (_) => Completer<SearchResult>().future;
      final catalog = MusicCatalog(
        clients: <MusicSource, FakeSourceClient>{MusicSource.qq: qq},
      );
      final sw = Stopwatch()..start();
      final found = await catalog.resolveLosslessFromAlternatives(
        kTrackA,
        budget: const Duration(milliseconds: 900),
      );
      expect(found, isNull);
      expect(sw.elapsed, lessThan(const Duration(seconds: 3)));
    });
  });

  group('方案 B：起播优先无损 + 播放中绝不换流', () {
    final qqTrack = Track(
      id: 'qq:midMutou',
      source: MusicSource.qq,
      title: kTrackA.title,
      artist: kTrackA.artist,
      ref: 'midMutou',
      album: kTrackA.album,
      duration: kTrackA.duration,
    );

    Future<
      ({
        ProviderContainer container,
        FakePlayerEngine engine,
        PlaybackClock clock,
      })
    >
    setupController({
      Duration losslessFirstWindow = const Duration(milliseconds: 200),
      Duration? raceTimeout,
      AudioQualityPreference preference = AudioQualityPreference.lossless,
      SourceMembership kugouMembership = SourceMembership.active,
      void Function(FakeSourceClient qq, FakeSourceClient kugou)?
      configureClients,
      List<CommunityResolver> resolvers = const <CommunityResolver>[],
    }) async {
      final kugou = FakeSourceClient(MusicSource.kugou);
      final qq = FakeSourceClient(MusicSource.qq);
      kugou.onSearch = (_) async =>
          SearchResult(tracks: <Track>[kTrackA], total: 1);
      kugou.onResolve = (_) async => _mp3Url;
      qq.onResolve = (_) async => _mp3Url;
      configureClients?.call(qq, kugou);

      final catalog = MusicCatalog(
        clients: <MusicSource, FakeSourceClient>{
          MusicSource.kugou: kugou,
          MusicSource.qq: qq,
        },
        resolvers: resolvers,
        raceTimeout: raceTimeout ?? const Duration(seconds: 2),
        losslessFirstWindow: losslessFirstWindow,
      );
      final eng = FakePlayerEngine();
      final clk = PlaybackClock();
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(MemoryKeyValueStore()),
          playbackClockProvider.overrideWithValue(clk),
          playerEngineProvider.overrideWithValue(eng),
          musicCatalogProvider.overrideWithValue(catalog),
          sourceMembershipSnapshotProvider.overrideWithValue(
            SourceMembershipSnapshot(
              bootstrapped: true,
              bySource: <String, SourceMembership>{'kugou': kugouMembership},
            ),
          ),
        ],
      );
      container
          .read(appSettingsProvider.notifier)
          .setQualityPreference(preference);
      return (container: container, engine: eng, clock: clk);
    }

    test('跨源酷狗窗口内出 FLAC：直接以 FLAC 起播，播放中不再二次 load 或换流', () async {
      final kugouFlac = _FakeResolver(
        'kgOfficial',
        '酷狗音乐官方',
        <MusicSource>{MusicSource.kugou},
        (_) async {
          await Future<void>.delayed(const Duration(milliseconds: 80));
          return _flacUrl;
        },
      );
      final env = await setupController(
        losslessFirstWindow: const Duration(milliseconds: 500),
        resolvers: <CommunityResolver>[kugouFlac],
      );
      addTearDown(env.container.dispose);
      final before = KesongLog.instance.memoryCount;

      final controller = env.container.read(playerControllerProvider.notifier);
      await controller.playTrack(qqTrack);

      final state = env.container.read(playerControllerProvider);
      expect(env.engine.loads, hasLength(1));
      expect(env.engine.loads.single.url, _flacUrl.url);
      expect(state.playbackBitrate, 1644000);
      expect(state.playbackSource, MusicSource.kugou);
      expect(state.status, PlaybackStatus.playing);

      final logs = KesongLog.instance.entries.sublist(before);
      expect(
        logs.any((e) => e.event == 'resolve.lossless_first'),
        isTrue,
        reason: '应记录起播无损优先决策日志',
      );

      await Future<void>.delayed(const Duration(milliseconds: 350));
      expect(env.engine.loads, hasLength(1));
      expect(env.engine.preloadSwitches, isEmpty);
      expect(env.engine.seeks, isEmpty);
    });

    test('回归木头的心：窗口内没等到跨源无损 → 320K 稳播，迟到 FLAC 与拖动进度条都不换流重播', () async {
      final slowFlac = _FakeResolver(
        'kgSlow',
        '酷狗音乐官方',
        <MusicSource>{MusicSource.kugou},
        (_) async {
          await Future<void>.delayed(const Duration(milliseconds: 700));
          return _flacUrl;
        },
      );
      final env = await setupController(
        losslessFirstWindow: const Duration(milliseconds: 200),
        resolvers: <CommunityResolver>[slowFlac],
      );
      addTearDown(env.container.dispose);

      final controller = env.container.read(playerControllerProvider.notifier);
      await controller.playTrack(qqTrack);
      expect(env.engine.loads, hasLength(1));
      expect(env.engine.loads.single.url, _mp3Url.url);

      // 等迟到的 FLAC 解析完成（原本此时会触发后台预加载换流），再模拟用户多次拉进度条。
      await Future<void>.delayed(const Duration(milliseconds: 800));
      env.clock.seekTo(126.0);
      await controller.seek(126.0);
      await Future<void>.delayed(const Duration(milliseconds: 300));

      final state = env.container.read(playerControllerProvider);
      expect(
        env.engine.loads,
        hasLength(1),
        reason: '迟到无损或拖动进度条绝不能触发二次 load（二次 load 会从头缓冲重播）',
      );
      expect(env.engine.preloadSwitches, isEmpty);
      expect(state.playbackBitrate, 320000);
      expect(state.playbackSource, MusicSource.qq);
      expect(state.status, PlaybackStatus.playing);
    });

    test('同源直接出 FLAC：提前交付起播，不干等跨源慢候选，之后也不换流', () async {
      final slowKgFlac = _FakeResolver(
        'kgSlow2',
        '酷狗音乐官方',
        <MusicSource>{MusicSource.kugou},
        (_) async {
          await Future<void>.delayed(const Duration(seconds: 3));
          return _flacUrl;
        },
      );
      final env = await setupController(
        losslessFirstWindow: const Duration(seconds: 1, milliseconds: 200),
        resolvers: <CommunityResolver>[slowKgFlac],
        configureClients: (qq, _) {
          qq.onResolve = (_) async {
            await Future<void>.delayed(const Duration(milliseconds: 30));
            return _flacUrl;
          };
        },
      );
      addTearDown(env.container.dispose);
      final sw = Stopwatch()..start();

      await env.container
          .read(playerControllerProvider.notifier)
          .playTrack(qqTrack);

      expect(sw.elapsedMilliseconds, lessThan(900));
      expect(env.engine.loads.single.url, _flacUrl.url);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(env.engine.loads, hasLength(1));
      expect(env.engine.preloadSwitches, isEmpty);
    });

    test('起播窗口内用户切歌：旧歌晚到结果不覆盖新歌，也不污染播放状态', () async {
      const newSongUrl = PlayUrl(
        url: 'https://example.test/track-b-320.mp3',
        format: 'mp3',
        bitrate: 320000,
      );
      final slowKgFlac = _FakeResolver(
        'kgSlow3',
        '酷狗音乐官方',
        <MusicSource>{MusicSource.kugou},
        (track) async {
          if (track.ref == kTrackB.ref) return newSongUrl;
          await Future<void>.delayed(const Duration(milliseconds: 600));
          return _flacUrl;
        },
      );
      final env = await setupController(
        losslessFirstWindow: const Duration(milliseconds: 400),
        resolvers: <CommunityResolver>[slowKgFlac],
        configureClients: (_, kugou) {
          kugou.onResolve = (track) async =>
              track.ref == kTrackB.ref ? newSongUrl : _mp3Url;
        },
      );
      addTearDown(env.container.dispose);
      final controller = env.container.read(playerControllerProvider.notifier);

      final first = controller.playTrack(
        qqTrack,
        queue: <Track>[qqTrack, kTrackB],
        index: 0,
      );
      await Future<void>.delayed(const Duration(milliseconds: 60));
      final second = controller.playTrack(
        kTrackB,
        queue: <Track>[qqTrack, kTrackB],
        index: 1,
      );
      await Future.wait<void>(<Future<void>>[first, second]);
      await Future<void>.delayed(const Duration(milliseconds: 700));

      final state = env.container.read(playerControllerProvider);
      expect(state.track?.id, kTrackB.id);
      expect(state.index, 1);
      expect(env.engine.preloadSwitches, isEmpty);
      expect(env.engine.loads.last.url, newSongUrl.url);
      expect(env.engine.loads.any((l) => l.url == _flacUrl.url), isFalse);
    });

    test('高品偏好+酷狗会员：QQ 官方失败时跨源走酷狗 VIP 官方线路拿到 320K', () async {
      var kugouSearches = 0;
      var kugouResolves = 0;
      final env = await setupController(
        preference: AudioQualityPreference.high,
        resolvers: const <CommunityResolver>[],
        configureClients: (qq, kugou) {
          qq.onResolve = (_) async => throw StateError('QQ 要会员');
          kugou.onSearch = (_) async {
            kugouSearches++;
            return SearchResult(tracks: <Track>[kTrackA], total: 1);
          };
          kugou.onResolve = (_) async {
            kugouResolves++;
            return _mp3Url;
          };
        },
      );
      addTearDown(env.container.dispose);

      await env.container
          .read(playerControllerProvider.notifier)
          .playTrack(qqTrack);

      final state = env.container.read(playerControllerProvider);
      expect(env.engine.loads.single.url, _mp3Url.url);
      expect(state.playbackBitrate, 320000);
      expect(state.playbackSource, MusicSource.kugou);
      expect(state.track?.source, MusicSource.qq);
      expect(kugouSearches, 1);
      expect(kugouResolves, 1);
      expect(env.engine.preloadSwitches, isEmpty);
    });

    test('高品偏好+酷狗会员：同源补源先回 128K 时，宽限内等酷狗 VIP 320K 胜出', () async {
      final fast128 = _FakeResolver(
        'qq128',
        '快补源',
        <MusicSource>{MusicSource.qq},
        (_) async => const PlayUrl(
          url: 'https://example.test/song-128.mp3',
          format: 'mp3',
          bitrate: 128000,
        ),
      );
      final env = await setupController(
        preference: AudioQualityPreference.high,
        resolvers: <CommunityResolver>[fast128],
        configureClients: (qq, kugou) {
          qq.onResolve = (_) async => throw StateError('QQ 要会员');
          kugou.onResolve = (_) async {
            await Future<void>.delayed(const Duration(milliseconds: 200));
            return _mp3Url;
          };
        },
      );
      addTearDown(env.container.dispose);

      await env.container
          .read(playerControllerProvider.notifier)
          .playTrack(qqTrack);

      final state = env.container.read(playerControllerProvider);
      expect(env.engine.loads.single.url, _mp3Url.url);
      expect(state.playbackBitrate, 320000);
      expect(state.playbackSource, MusicSource.kugou);
      expect(env.engine.preloadSwitches, isEmpty);
    });

    test('酷狗非会员（inactive）：高品偏好也不跨源搜酷狗', () async {
      var kugouSearches = 0;
      final env = await setupController(
        preference: AudioQualityPreference.high,
        kugouMembership: SourceMembership.inactive,
        resolvers: const <CommunityResolver>[],
        configureClients: (qq, kugou) {
          kugou.onSearch = (_) async {
            kugouSearches++;
            return SearchResult(tracks: <Track>[kTrackA], total: 1);
          };
        },
      );
      addTearDown(env.container.dispose);

      await env.container
          .read(playerControllerProvider.notifier)
          .playTrack(qqTrack);

      expect(env.engine.loads.single.url, _mp3Url.url);
      expect(kugouSearches, 0);
    });

    test('低品宽限默认 6 秒：3 秒后才回来的 320K 补源不再被提前掐掉', () async {
      final fast128 = _FakeResolver(
        'fast128',
        '快补源',
        <MusicSource>{MusicSource.qq},
        (_) async => const PlayUrl(
          url: 'https://example.test/song-128.mp3',
          format: 'mp3',
          bitrate: 128000,
        ),
      );
      final slow320 = _FakeResolver(
        'slow320',
        '慢补源',
        <MusicSource>{MusicSource.qq},
        (_) async {
          await Future<void>.delayed(const Duration(milliseconds: 3300));
          return _mp3Url;
        },
      );
      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[fast128, slow320],
      );
      final sw = Stopwatch()..start();
      final result = await catalog.resolve(
        qqTrack,
        preference: AudioQualityPreference.high,
      );
      expect(result.url.bitrate, 320000);
      expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(3000));
    });

    test('losslessFirstWindow 传 Duration.zero：关闭首发窗口，退回原同源串行链', () async {
      final kugouFlac = _FakeResolver('kgZero', '酷狗音乐官方', <MusicSource>{
        MusicSource.kugou,
      }, (_) async => _flacUrl);
      var kugouSearches = 0;
      final env = await setupController(
        losslessFirstWindow: Duration.zero,
        resolvers: <CommunityResolver>[kugouFlac],
        configureClients: (_, kugou) {
          kugou.onSearch = (_) async {
            kugouSearches++;
            return SearchResult(tracks: <Track>[kTrackA], total: 1);
          };
        },
      );
      addTearDown(env.container.dispose);

      await env.container
          .read(playerControllerProvider.notifier)
          .playTrack(qqTrack);

      expect(env.engine.loads.single.url, _mp3Url.url);
      expect(kugouSearches, 0);
    });

    test('酷狗搜索抛异常：窗口内正常用同源 320K 稳播，不向播放层抛错', () async {
      final kugouFlac = _FakeResolver('kgErr', '酷狗音乐官方', <MusicSource>{
        MusicSource.kugou,
      }, (_) async => _flacUrl);
      final env = await setupController(
        losslessFirstWindow: const Duration(milliseconds: 180),
        resolvers: <CommunityResolver>[kugouFlac],
        configureClients: (_, kugou) {
          kugou.onSearch = (_) async => throw Exception('kugou search 502');
        },
      );
      addTearDown(env.container.dispose);

      await env.container
          .read(playerControllerProvider.notifier)
          .playTrack(qqTrack);

      expect(env.engine.loads.single.url, _mp3Url.url);
      expect(
        env.container.read(playerControllerProvider).status,
        PlaybackStatus.playing,
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(env.engine.loads, hasLength(1));
      expect(env.engine.preloadSwitches, isEmpty);
    });

    test('酷狗搜到同名不同歌手/时长严重不符：过滤掉不错误取流，稳用 320K 开播', () async {
      final wrongTrack = Track(
        id: 'kugou:wrong',
        source: MusicSource.kugou,
        title: kTrackA.title,
        artist: '别的歌手',
        ref: 'wrong',
        duration: 95,
      );
      final kugouFlac = _FakeResolver('kgWrong', '酷狗音乐官方', <MusicSource>{
        MusicSource.kugou,
      }, (_) async => _flacUrl);
      final env = await setupController(
        losslessFirstWindow: const Duration(milliseconds: 150),
        resolvers: <CommunityResolver>[kugouFlac],
        configureClients: (_, kugou) {
          kugou.onSearch = (_) async =>
              SearchResult(tracks: <Track>[wrongTrack], total: 1);
        },
      );
      addTearDown(env.container.dispose);

      await env.container
          .read(playerControllerProvider.notifier)
          .playTrack(qqTrack);

      expect(env.engine.loads.single.url, _mp3Url.url);
      expect(kugouFlac.calls, 0, reason: '同名错歌手不应进入取流阶段');
    });

    test('慢网边界：窗口内同源 320K 还没出齐时不放弃同源，继续等链完成稳播起播', () async {
      final env = await setupController(
        losslessFirstWindow: const Duration(milliseconds: 40),
        raceTimeout: const Duration(milliseconds: 1200),
        configureClients: (qq, kugou) {
          kugou.onSearch = (_) async =>
              SearchResult(tracks: <Track>[], total: 0);
          qq.onResolve = (_) async {
            await Future<void>.delayed(const Duration(milliseconds: 200));
            return _mp3Url;
          };
        },
      );
      addTearDown(env.container.dispose);

      await env.container
          .read(playerControllerProvider.notifier)
          .playTrack(qqTrack);

      expect(env.engine.loads, hasLength(1));
      expect(env.engine.loads.single.url, _mp3Url.url);
      expect(
        env.container.read(playerControllerProvider).status,
        PlaybackStatus.playing,
      );
    });

    test('暂停/恢复与连续多次拖动进度条：始终只保留最初那一次流加载', () async {
      final env = await setupController(
        losslessFirstWindow: const Duration(milliseconds: 150),
      );
      addTearDown(env.container.dispose);
      final controller = env.container.read(playerControllerProvider.notifier);

      await controller.playTrack(qqTrack);
      await controller.pause();
      await controller.resume();
      await controller.seek(30);
      await controller.seek(95.5);
      await controller.seek(150);
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(env.engine.loads, hasLength(1));
      expect(env.engine.preloadSwitches, isEmpty);
      expect(
        env.container.read(playerControllerProvider).status,
        PlaybackStatus.playing,
      );
    });

    test('酷狗未登录/非会员（isActive=false）：不跨源搜酷狗、不等跨源窗口，直接走同源链稳播', () async {
      final kugouFlac = _FakeResolver('kgGateOff', '酷狗音乐官方', <MusicSource>{
        MusicSource.kugou,
      }, (_) async => _flacUrl);
      var kugouSearches = 0;
      final env = await setupController(
        losslessFirstWindow: const Duration(seconds: 2),
        kugouMembership: SourceMembership.inactive,
        resolvers: <CommunityResolver>[kugouFlac],
        configureClients: (_, kugou) {
          kugou.onSearch = (_) async {
            kugouSearches++;
            return SearchResult(tracks: <Track>[kTrackA], total: 1);
          };
        },
      );
      addTearDown(env.container.dispose);
      final sw = Stopwatch()..start();

      await env.container
          .read(playerControllerProvider.notifier)
          .playTrack(qqTrack);

      expect(env.engine.loads.single.url, _mp3Url.url);
      expect(sw.elapsedMilliseconds, lessThan(500), reason: '非会员不应干等跨源窗口');
      expect(kugouSearches, 0, reason: '非会员不应发起跨源酷狗搜索');
      expect(kugouFlac.calls, 0);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(env.engine.loads, hasLength(1));
      expect(env.engine.preloadSwitches, isEmpty);
    });

    test('酷狗会员状态未知（unknown）：同样不跨源快探，避免盲目消耗请求', () async {
      var kugouSearches = 0;
      final env = await setupController(
        kugouMembership: SourceMembership.unknown,
        configureClients: (_, kugou) {
          kugou.onSearch = (_) async {
            kugouSearches++;
            return SearchResult(tracks: <Track>[kTrackA], total: 1);
          };
        },
      );
      addTearDown(env.container.dispose);

      await env.container
          .read(playerControllerProvider.notifier)
          .playTrack(qqTrack);

      expect(env.engine.loads.single.url, _mp3Url.url);
      expect(kugouSearches, 0);
    });

    test('曲目本身就是酷狗源：不重复跨源搜酷狗，直接走酷狗同源链出流', () async {
      var kugouSearches = 0;
      final env = await setupController(
        losslessFirstWindow: const Duration(milliseconds: 200),
        configureClients: (qq, kugou) {
          kugou.onSearch = (_) async {
            kugouSearches++;
            return SearchResult(tracks: <Track>[kTrackA], total: 1);
          };
          kugou.onResolve = (_) async => _flacUrl;
        },
      );
      addTearDown(env.container.dispose);

      await env.container
          .read(playerControllerProvider.notifier)
          .playTrack(kTrackA);

      expect(env.engine.loads.single.url, _flacUrl.url);
      expect(kugouSearches, 0);
      expect(env.engine.preloadSwitches, isEmpty);
    });
  });
}

class _BridgeTests {
  static void run() {
    TestWidgetsFlutterBinding.ensureInitialized();
    group('KesongPlayerBridge.switchWithPreload 通道编解码', () {
      const channel = MethodChannel('com.yd.kesong.music/player');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      tearDown(() => messenger.setMockMethodCallHandler(channel, null));

      test('传递 url/headers/duration/rate 与 timeoutMs 并解析原生结果', () async {
        MethodCall? received;
        messenger.setMockMethodCallHandler(channel, (call) async {
          received = call;
          return <Object?, Object?>{
            'switched': true,
            'position': 42.125,
            'reason': '',
          };
        });
        final bridge = KesongPlayerBridge();
        final res = await bridge.switchWithPreload(
          const LoadRequest(
            url: 'https://example.test/a.flac',
            title: '歌名',
            artist: '歌手',
            duration: 180,
            headers: <String, String>{'User-Agent': 'Kesong'},
            rate: 1.25,
          ),
          timeout: const Duration(milliseconds: 6500),
        );
        expect(received?.method, 'switchWithPreload');
        final args = Map<Object?, Object?>.from(
          received!.arguments as Map<Object?, Object?>,
        );
        expect(args['url'], 'https://example.test/a.flac');
        expect(args['timeoutMs'], 6500);
        expect(args['duration'], 180);
        expect(args['rate'], 1.25);
        expect(
          (args['headers'] as Map<Object?, Object?>)['User-Agent'],
          'Kesong',
        );
        expect(res.switched, isTrue);
        expect(res.position, closeTo(42.125, 1e-6));

        messenger.setMockMethodCallHandler(channel, (call) async {
          return <Object?, Object?>{
            'switched': false,
            'position': 0.0,
            'reason': 'timeout',
          };
        });
        final res2 = await bridge.switchWithPreload(
          const LoadRequest(
            url: 'https://example.test/b.flac',
            title: 't',
            artist: 'a',
          ),
        );
        expect(res2.switched, isFalse);
        expect(res2.reason, 'timeout');
      });

      test('原生抛 PlatformException 时转成 PlayerEngineException', () async {
        messenger.setMockMethodCallHandler(channel, (call) async {
          throw PlatformException(code: 'switch_error', message: '备用流创建失败');
        });
        final bridge = KesongPlayerBridge();
        await expectLater(
          bridge.switchWithPreload(
            const LoadRequest(
              url: 'https://x.test/a.flac',
              title: 't',
              artist: 'a',
            ),
          ),
          throwsA(
            isA<PlayerEngineException>().having(
              (e) => e.message,
              'message',
              contains('备用流创建失败'),
            ),
          ),
        );
      });
    });
  }
}
