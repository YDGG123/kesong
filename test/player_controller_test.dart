import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/app/state/app_lifecycle.dart';
import 'package:kesong/core/diagnostics/kesong_log.dart';
import 'package:kesong/app/state/app_settings.dart';
import 'package:kesong/features/player/data/community_resolvers.dart';
import 'package:kesong/features/player/data/music_catalog.dart';
import 'package:kesong/features/player/data/kesong_http.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/features/player/engine/playback_clock.dart';
import 'package:kesong/features/player/engine/player_engine.dart';
import 'package:kesong/features/player/models/quality_preference.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/player/player_controller.dart';
import 'package:kesong/features/plugins/auth/plugin_account_manager.dart';
import 'package:kesong/features/plugins/auth/plugin_account_store.dart';

import 'support/fakes.dart';
import 'support/plugin_account_fakes.dart';

class _RecordingAccountsNotifier extends FakePluginAccountsNotifier {
  _RecordingAccountsNotifier() : super(loggedIn: true, sourceId: 'kugou');

  final List<String> refreshed = <String>[];

  @override
  Future<PluginAccountRecord?> refresh(String sourceId) async {
    refreshed.add(sourceId);
    return state.accounts[sourceId];
  }
}

class _Harness {
  _Harness({
    MemoryKeyValueStore? store,
    FakePlayerEngine? engine,
    FakeKugouClient? kugou,
    FakeSourceClient? qq,
    FakeSourceClient? kuwo,
    Duration? startupTimeout,
    Duration? bufferingTimeout,
    List<Duration>? bufferingRetryDelays,
  }) : store = store ?? MemoryKeyValueStore(),
       engine = engine ?? FakePlayerEngine(),
       kugou = kugou ?? FakeKugouClient(),
       qq = qq ?? FakeSourceClient(MusicSource.qq),
       kuwo = kuwo ?? FakeSourceClient(MusicSource.kuwo) {
    clock = PlaybackClock(nowMicros: () => now);
    container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(this.store),
        playbackClockProvider.overrideWithValue(clock),
        playbackRetryDelayProvider.overrideWithValue(Duration.zero),
        if (startupTimeout != null)
          playbackStartupTimeoutProvider.overrideWithValue(startupTimeout),
        if (bufferingTimeout != null)
          playbackBufferingStallTimeoutProvider.overrideWithValue(
            bufferingTimeout,
          ),
        if (bufferingRetryDelays != null)
          playbackBufferingRetryDelaysProvider.overrideWithValue(
            bufferingRetryDelays,
          ),
        playerEngineProvider.overrideWithValue(this.engine),
        musicCatalogProvider.overrideWithValue(
          buildTestCatalog(kugou: this.kugou, qq: this.qq, kuwo: this.kuwo),
        ),
      ],
    );
  }

  final MemoryKeyValueStore store;
  final FakePlayerEngine engine;
  final FakeKugouClient kugou;
  final FakeSourceClient qq;
  final FakeSourceClient kuwo;
  late final PlaybackClock clock;
  late final ProviderContainer container;
  int now = 0;

  PlayerController get controller =>
      container.read(playerControllerProvider.notifier);
  PlayerState get state => container.read(playerControllerProvider);

  Future<void> boot() async {
    controller;
    await flush();
  }

  Future<void> flush() async {
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
  }

  void dispose() {
    container.dispose();
  }
}

void main() {
  test('播放成功：取流、交给原生内核、歌词就绪并同步蓝牙时间轴', () async {
    final h = _Harness();
    await h.boot();

    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB],
      index: 0,
    );

    expect(h.state.status, PlaybackStatus.playing);
    expect(h.state.track, kTrackA);
    expect(h.state.queue, <Track>[kTrackA, kTrackB]);
    expect(h.state.index, 0);
    expect(h.state.duration, 223);
    expect(h.state.lyricStatus, LyricLoadStatus.ready);
    expect(h.state.lyric.wordLevel, isTrue);
    expect(h.state.lyric.lines.length, 2);

    expect(h.engine.loads.length, 1);
    final request = h.engine.loads.single;
    expect(request.url, 'https://example.test/hashA.mp3');
    expect(request.title, '稻香');
    expect(request.artist, '周杰伦');
    expect(request.album, '魔杰座');
    expect(request.headers['User-Agent'], 'KesongTest');
    expect(h.engine.calls, <String>['load', 'play']);

    expect(h.engine.lyricCues, isNotEmpty);
    final cues = h.engine.lyricCues.last;
    expect(cues.length, 2);
    expect(cues.first.text, '还记得你说家是唯一的城堡');
    expect(h.engine.lyricOffsets.last, 0);
    expect(h.engine.lyricShares.last, isTrue);

    await h.flush();
    final saved = h.store.values['kesong.player.session.v1'];
    expect(saved, isNotNull);
    final payload = jsonDecode(saved!) as Map<String, dynamic>;
    expect((payload['track'] as Map<String, dynamic>)['title'], '稻香');
    expect(payload['queue'], hasLength(2));
    expect(payload['mode'], 'order');
    h.dispose();
  });

  test('歌词比取流先回来时，load 之后仍会重新同步蓝牙歌词时间轴（回归）', () async {
    final h = _Harness();
    await h.boot();
    final gate = Completer<PlayUrl>();
    h.kugou.onResolve = (_) => gate.future;
    h.kugou.onLyric = (_) async =>
        LyricFetch(raw: sampleKrc(<String>['歌词先到', '取流后到']), isKrc: true);

    final playing = h.controller.playTrack(kTrackA);
    for (
      var i = 0;
      i < 30 && h.state.lyricStatus != LyricLoadStatus.ready;
      i++
    ) {
      await h.flush();
    }
    // 取流还没回来，歌词已经同步过一次（这就是会被 load 清掉的时机）。
    expect(h.engine.loads, isEmpty);
    expect(h.state.lyricStatus, LyricLoadStatus.ready);
    expect(h.engine.activeLyricCues, hasLength(2));

    gate.complete(
      const PlayUrl(
        url: 'https://example.test/late.mp3',
        format: 'mp3',
        bitrate: 320000,
      ),
    );
    await playing;
    expect(h.state.status, PlaybackStatus.playing);
    // iOS loadTrack 会清空旧歌词行：load 之后必须再下发，否则蓝牙设备只显示歌名。
    expect(h.engine.activeLyricCues, hasLength(2));
    expect(h.engine.activeLyricCues.first.text, '歌词先到');
    expect(h.engine.activeLyricCues.last.text, '取流后到');
    h.dispose();
  });

  test('取流失败进入错误态，保留酷狗诊断步骤，歌词仍可独立加载', () async {
    final h = _Harness();
    await h.boot();
    h.kugou.onResolve = (track) async {
      h.kugou.trace = <String>['trackercdn v2: 2', 'getSongInfo: 需要付费'];
      throw const SourceException('这首歌需要会员，M2 接入账号后可播放');
    };

    await h.controller.playTrack(kTrackA);

    expect(h.state.status, PlaybackStatus.error);
    expect(h.state.errorMessage, '这首歌需要会员，M2 接入账号后可播放');
    expect(h.state.resolveNote, contains('getSongInfo: 需要付费'));
    expect(h.engine.loads, isEmpty);
    expect(h.state.lyricStatus, LyricLoadStatus.ready);
    expect(h.clock.playing, isFalse);
    h.dispose();
  });

  test('取流时网络超时也给出中文错误并可重试恢复', () async {
    final h = _Harness();
    await h.boot();
    var attempts = 0;
    h.kugou.onResolve = (track) async {
      attempts++;
      if (attempts == 1) throw const KesongHttpException('请求超时，请检查网络后重试');
      return const PlayUrl(url: 'https://example.test/retry.mp3');
    };

    await h.controller.playTrack(kTrackA);
    expect(h.state.status, PlaybackStatus.error);
    expect(h.state.errorMessage, '请求超时，请检查网络后重试');

    await h.controller.retry();
    expect(attempts, 2);
    expect(h.state.status, PlaybackStatus.playing);
    expect(h.state.errorMessage, isNull);
    expect(h.engine.loads.single.url, 'https://example.test/retry.mp3');
    h.dispose();
  });

  test('原生内核加载失败显示引擎错误，播放失败后时钟停止', () async {
    final h = _Harness();
    await h.boot();
    h.engine.loadError = '音频解码失败';

    await h.controller.playTrack(kTrackA);

    expect(h.state.status, PlaybackStatus.error);
    expect(h.state.errorMessage, '音频解码失败');
    expect(h.clock.playing, isFalse);
    h.dispose();
  });

  test('取流失败自动跳过到队列下一首，失败曲目不会卡住播放', () async {
    final h = _Harness();
    await h.boot();
    h.kugou.onResolve = (track) async {
      if (track.id == kTrackA.id) {
        h.kugou.trace = <String>['getSongInfo: 需要付费'];
        throw const SourceException('这首歌需要会员，放不了整首');
      }
      return PlayUrl(url: 'https://example.test/${track.ref}.mp3');
    };

    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB, kTrackC],
      index: 0,
    );

    expect(h.state.track, kTrackB);
    expect(h.state.index, 1);
    expect(h.state.status, PlaybackStatus.playing);
    expect(h.state.errorMessage, isNull);
    expect(h.engine.loads, hasLength(1));
    expect(h.engine.loads.single.title, '晴天');
    expect(h.engine.calls, <String>['load', 'play']);
    h.dispose();
  });

  test('连续取流失败会逐首跳过，全部失败才停在最后一首错误态', () async {
    final h = _Harness();
    await h.boot();
    var attempts = 0;
    // 非会员/非风控的普通服务异常仍走原地重试 1 次（会员业务拒绝已由 M77 专项用例覆盖为不重试）。
    h.kugou.onResolve = (track) async {
      attempts++;
      throw const SourceException('上游服务暂时不可用，请稍后重试');
    };

    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB, kTrackC],
      index: 0,
    );

    // 非末尾曲目每首先重试一次（A、B 各 2 次），最后一首没有下一首可跳，不再重试（C 1 次）。
    expect(attempts, 5);
    expect(h.state.track, kTrackC);
    expect(h.state.index, 2);
    expect(h.state.status, PlaybackStatus.error);
    expect(h.state.errorMessage, contains('上游服务暂时不可用'));
    expect(h.engine.loads, isEmpty);
    h.dispose();
  });

  test('列表循环模式下整队列都失败也不会无限绕圈', () async {
    final h = _Harness();
    await h.boot();
    var attempts = 0;
    h.kugou.onResolve = (track) async {
      attempts++;
      throw const SourceException('上游服务暂时不可用，请稍后重试');
    };
    h.controller.cyclePlayMode(); // order -> repeatAll

    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB],
      index: 0,
    );

    expect(attempts, 3);
    expect(h.state.track, kTrackB);
    expect(h.state.index, 1);
    expect(h.state.status, PlaybackStatus.error);
    h.dispose();
  });

  test('原生内核加载失败也自动跳过下一首，下一首正常时不再报错', () async {
    final h = _Harness();
    await h.boot();
    h.engine.loadErrorFor = (request) =>
        request.title == '稻香' ? '音频解码失败' : null;

    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB],
      index: 0,
    );

    // 稻香先原地重试一次仍失败，再跳过到晴天。
    expect(h.engine.loads.map((r) => r.title), <String>['稻香', '稻香', '晴天']);
    expect(h.state.track, kTrackB);
    expect(h.state.index, 1);
    expect(h.state.status, PlaybackStatus.playing);
    expect(h.state.errorMessage, isNull);
    h.dispose();
  });

  test('播放内核加载失败后，原地重试会跳过刚失败的解析器并换下一个', () async {
    final store = MemoryKeyValueStore();
    final engine = FakePlayerEngine();
    final clock = PlaybackClock(nowMicros: () => 0);
    final kugou = FakeKugouClient(
      onResolve: (_) async => throw const SourceException('官方源无可用播放地址'),
    );
    var badCalls = 0;
    var goodCalls = 0;
    final catalog = MusicCatalog(
      clients: <MusicSource, MusicSourceClient>{MusicSource.kugou: kugou},
      resolvers: <CommunityResolver>[
        _TestResolver(
          name: '墨澜聚合音源',
          supports: <MusicSource>{MusicSource.kugou},
          onResolve: (_) async {
            badCalls++;
            return const PlayUrl(
              url: 'https://cdn.test/bad.flac',
              format: 'flac',
              bitrate: 1000000,
            );
          },
        ),
        _TestResolver(
          name: '煎饼搜',
          supports: <MusicSource>{MusicSource.kugou},
          onResolve: (_) async {
            goodCalls++;
            // 首次竞速故意慢一点，让“墨澜”先被选中并在内核加载时失败。
            await Future<void>.delayed(const Duration(milliseconds: 40));
            return const PlayUrl(
              url: 'https://cdn.test/good.flac',
              format: 'flac',
              bitrate: 1000000,
            );
          },
        ),
      ],
    );
    final container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        playbackClockProvider.overrideWithValue(clock),
        playbackRetryDelayProvider.overrideWithValue(Duration.zero),
        playerEngineProvider.overrideWithValue(engine),
        musicCatalogProvider.overrideWithValue(catalog),
      ],
    );
    addTearDown(container.dispose);
    engine.loadErrorFor = (request) =>
        request.url.contains('bad.flac') ? 'Cannot Open' : null;

    final controller = container.read(playerControllerProvider.notifier);
    await Future<void>.delayed(Duration.zero);
    await controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB],
      index: 0,
    );

    expect(engine.loads.map((r) => r.url).toList(), <String>[
      'https://cdn.test/bad.flac',
      'https://cdn.test/good.flac',
    ]);
    expect(goodCalls, 2); // 首次竞速发起一次（输给墨澜），重试只再调煎饼搜一次
    expect(badCalls, 1); // 重试跳过墨澜，不再重复选坏源
    final state = container.read(playerControllerProvider);
    expect(state.status, PlaybackStatus.playing);
    expect(state.errorMessage, isNull);
    expect(state.resolverName, '煎饼搜');
  });

  test('播放中引擎报错会先原地重试一次，恢复后留在当前曲', () async {
    final h = _Harness();
    await h.boot();
    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB],
      index: 0,
    );
    expect(h.state.track, kTrackA);

    h.engine.emit(const EngineStateEvent('error', message: '解码中断'));
    for (var i = 0; i < 20 && h.engine.loads.length < 2; i++) {
      await h.flush();
    }

    expect(h.state.track, kTrackA);
    expect(h.state.index, 0);
    expect(h.state.status, PlaybackStatus.playing);
    expect(h.state.errorMessage, isNull);
    expect(h.engine.loads.map((r) => r.title), <String>['稻香', '稻香']);
    h.dispose();
  });

  test('播放中引擎连续两次报错才自动跳到下一首', () async {
    final h = _Harness();
    await h.boot();
    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB],
      index: 0,
    );

    h.engine.emit(const EngineStateEvent('error', message: '解码中断'));
    for (var i = 0; i < 20 && h.engine.loads.length < 2; i++) {
      await h.flush();
    }
    expect(h.state.track, kTrackA);
    expect(h.state.status, PlaybackStatus.playing);

    h.engine.emit(const EngineStateEvent('error', message: '解码中断'));
    for (var i = 0; i < 20 && h.state.track?.id != kTrackB.id; i++) {
      await h.flush();
    }

    expect(h.state.track, kTrackB);
    expect(h.state.index, 1);
    expect(h.state.status, PlaybackStatus.playing);
    expect(h.state.errorMessage, isNull);
    expect(h.engine.loads.map((r) => r.title), <String>['稻香', '稻香', '晴天']);
    h.dispose();
  });

  test('队列里取流偶尔失败一次会自动重试当前曲，不再一直跳下一首', () async {
    final h = _Harness();
    await h.boot();
    var attempts = 0;
    h.kugou.onResolve = (track) async {
      attempts++;
      if (track.id == kTrackA.id && attempts == 1) {
        throw const KesongHttpException('请求超时，请稍后重试');
      }
      return PlayUrl(url: 'https://example.test/${track.ref}.mp3');
    };

    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB],
      index: 0,
    );

    expect(attempts, 2);
    expect(h.state.track, kTrackA);
    expect(h.state.index, 0);
    expect(h.state.status, PlaybackStatus.playing);
    expect(h.state.errorMessage, isNull);
    expect(h.engine.loads.map((r) => r.title), <String>['稻香']);
    h.dispose();
  });

  test('没有歌词时显示无歌词空态，不影响播放', () async {
    final h = _Harness();
    await h.boot();
    h.kugou.onLyric = (track) async => null;

    await h.controller.playTrack(kTrackA);

    expect(h.state.status, PlaybackStatus.playing);
    expect(h.state.lyricStatus, LyricLoadStatus.empty);
    expect(h.state.lyric.isEmpty, isTrue);
    expect(h.engine.lyricCues.last, isEmpty);
    h.dispose();
  });

  test('歌词接口失败只标记歌词错误，不打断播放', () async {
    final h = _Harness();
    await h.boot();
    h.kugou.onLyric = (track) async => throw const SourceException('KRC 解压失败');

    await h.controller.playTrack(kTrackA);

    expect(h.state.status, PlaybackStatus.playing);
    expect(h.state.lyricStatus, LyricLoadStatus.error);
    expect(h.state.lyricError, 'KRC 解压失败');

    h.kugou.onLyric = (track) async =>
        LyricFetch(raw: sampleKrc(<String>['重试成功']), isKrc: true);
    await h.controller.retryLyric();
    expect(h.state.lyricStatus, LyricLoadStatus.ready);
    expect(h.state.lyricError, isNull);
    expect(h.state.lyric.lines.single.text, '重试成功');
    h.dispose();
  });

  test('暂停固化插值位置，继续播放后从原位置走且随倍速推进', () async {
    final h = _Harness();
    await h.boot();
    await h.controller.playTrack(kTrackA);
    await h.controller.setSpeed(1.5);

    h.now = 4000000; // 4 秒
    expect(h.clock.position, closeTo(6.0, 0.001));
    await h.controller.toggle();

    expect(h.state.status, PlaybackStatus.paused);
    expect(h.clock.playing, isFalse);
    expect(h.engine.calls.last, 'pause');
    h.now = 9000000;
    expect(h.clock.position, closeTo(6.0, 0.001));

    await h.controller.toggle();
    expect(h.state.status, PlaybackStatus.playing);
    expect(h.engine.calls.last, 'play');
    h.now = 11000000;
    expect(h.clock.position, closeTo(9.0, 0.001));
    h.dispose();
  });

  test('seek 会夹取边界并通知原生内核；原生时间事件校准时钟', () async {
    final h = _Harness();
    await h.boot();
    await h.controller.playTrack(kTrackA);

    await h.controller.seek(80);
    expect(h.engine.seeks.last, 80);
    expect(h.clock.position, 80);

    await h.controller.seek(-5);
    expect(h.engine.seeks.last, 0);
    expect(h.clock.position, 0);

    await h.controller.seek(9999);
    expect(h.engine.seeks.last, 223);
    expect(h.clock.position, 223);

    h.engine.emit(
      const EngineTimeEvent(position: 12.5, duration: 223, playing: true),
    );
    await h.flush();
    expect(h.clock.position, 12.5);
    h.dispose();
  });

  test('断点续播：恢复歌曲处于 idle，拖动只更新起点，点播放才取流并跳到起点', () async {
    final first = _Harness();
    await first.boot();
    await first.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB],
      index: 0,
    );
    await first.controller.seek(42);
    await first.controller.toggle(); // 暂停会触发保存
    await first.flush();
    final savedStore = first.store;
    first.dispose();

    final second = _Harness(store: savedStore);
    await second.boot();

    expect(second.state.track, kTrackA);
    expect(second.state.status, PlaybackStatus.idle);
    expect(second.state.queue, hasLength(2));
    expect(second.clock.position, closeTo(42, 0.001));
    expect(second.engine.loads, isEmpty);

    // 恢复 idle 时原生空播放器推送的 0 位置事件不能把断点进度覆盖成 0:00。
    second.engine.emit(
      const EngineTimeEvent(position: 0, duration: 0, playing: false),
    );
    await second.flush();
    expect(second.clock.position, closeTo(42, 0.001));
    expect(second.state.status, PlaybackStatus.idle);

    await second.controller.seek(50);
    expect(second.engine.seeks, isEmpty);
    expect(second.clock.position, 50);
    expect(second.state.status, PlaybackStatus.idle);

    await second.controller.toggle();
    expect(second.state.status, PlaybackStatus.playing);
    expect(second.engine.loads, hasLength(1));
    expect(second.engine.loads.single.startAt, 50);
    expect(second.engine.seeks, <double>[50]);
    expect(second.clock.position, closeTo(50, 0.001));
    second.dispose();
  });

  test('断点续播会保存并恢复队列来源（FM），旧会话缺省按 normal 恢复', () async {
    final first = _Harness();
    await first.boot();
    await first.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB],
      index: 0,
      origin: 'fm',
    );
    await first.flush();
    final savedStore = first.store;
    final payload = jsonDecode(
      savedStore.values['kesong.player.session.v1']!,
    ) as Map<String, dynamic>;
    expect(payload['queueOrigin'], 'fm');
    first.dispose();

    final second = _Harness(store: savedStore);
    await second.boot();
    expect(second.state.queueOrigin, 'fm');
    expect(second.state.track, kTrackA);
    expect(second.state.status, PlaybackStatus.idle);
    second.dispose();

    final legacyStore = MemoryKeyValueStore();
    await legacyStore.setString(
      'kesong.player.session.v1',
      jsonEncode(<String, Object?>{
        'track': kTrackA.toJson(),
        'queue': <Object?>[kTrackA.toJson()],
        'index': 0,
        'position': 12.0,
        'rate': 1.0,
        'mode': 'order',
      }),
    );
    final legacy = _Harness(store: legacyStore);
    await legacy.boot();
    expect(legacy.state.queueOrigin, 'normal');
    expect(legacy.state.track, kTrackA);
    legacy.dispose();
  });

  test('断点位置靠近结尾 3 秒内会归零', () async {
    final store = MemoryKeyValueStore();
    await store.setString(
      'kesong.player.session.v1',
      jsonEncode(<String, Object?>{
        'track': kTrackA.toJson(),
        'queue': <Object?>[kTrackA.toJson()],
        'index': 0,
        'position': 221.0,
        'rate': 1.0,
        'mode': 'order',
      }),
    );
    final h = _Harness(store: store);
    await h.boot();
    expect(h.state.track, kTrackA);
    expect(h.clock.position, 0);
    h.dispose();
  });

  test('损坏的断点数据被忽略，不崩溃', () async {
    final store = MemoryKeyValueStore();
    await store.setString('kesong.player.session.v1', '{not json');
    await store.setString('kesong.lyric.offsets.v1', '[1,2,3]');
    final h = _Harness(store: store);
    await h.boot();
    expect(h.state.track, isNull);
    expect(h.state.status, PlaybackStatus.idle);
    expect(h.state.lyricOffset, 0);
    h.dispose();
  });

  test('快速切歌时旧请求晚到不会覆盖新歌', () async {
    final h = _Harness();
    await h.boot();
    final slow = Completer<PlayUrl>();
    h.kugou.onResolve = (track) {
      if (track.id == kTrackA.id) return slow.future;
      return Future<PlayUrl>.value(
        const PlayUrl(url: 'https://example.test/B.mp3'),
      );
    };

    final playA = h.controller.playTrack(kTrackA);
    await h.flush();
    await h.controller.playTrack(kTrackB);
    expect(h.state.track, kTrackB);
    expect(h.state.status, PlaybackStatus.playing);

    slow.complete(const PlayUrl(url: 'https://example.test/A.mp3'));
    await playA;
    await h.flush();

    expect(h.state.track, kTrackB);
    expect(h.state.status, PlaybackStatus.playing);
    expect(h.engine.loads.map((request) => request.url).toList(), <String>[
      'https://example.test/B.mp3',
    ]);
    h.dispose();
  });

  test('顺序模式到队尾不自动切歌；列表循环会回到开头；上一首先回开头', () async {
    final h = _Harness();
    await h.boot();
    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB],
      index: 0,
    );

    await h.controller.next();
    expect(h.state.track, kTrackB);
    expect(h.state.status, PlaybackStatus.playing);

    final loadsBefore = h.engine.loads.length;
    await h.controller.next();
    expect(h.state.track, kTrackB);
    expect(h.engine.loads.length, loadsBefore);

    h.controller.cyclePlayMode();
    expect(h.state.mode, PlayMode.repeatAll);
    await h.controller.next();
    expect(h.state.track, kTrackA);

    h.engine.emit(
      const EngineTimeEvent(position: 12, duration: 223, playing: true),
    );
    await h.flush();
    await h.controller.previous();
    expect(h.state.track, kTrackA);
    expect(h.engine.seeks.last, 0);
    h.dispose();
  });

  test('单曲循环播放结束后从头重播；睡眠定时播完本曲会暂停', () async {
    final h = _Harness();
    await h.boot();
    await h.controller.playTrack(kTrackA);
    h.controller.cyclePlayMode();
    h.controller.cyclePlayMode();
    expect(h.state.mode, PlayMode.repeatOne);

    h.engine.seeks.clear();
    h.engine.calls.clear();
    h.engine.emit(const EngineEndedEvent());
    await h.flush();
    expect(h.state.status, PlaybackStatus.playing);
    expect(h.engine.seeks, <double>[0]);
    expect(h.engine.calls, containsAllInOrder(<String>['seek', 'play']));

    h.controller.setSleepAtTrackEnd();
    h.engine.emit(const EngineEndedEvent());
    await h.flush();
    expect(h.state.status, PlaybackStatus.paused);
    expect(h.state.sleep, isNull);
    expect(h.clock.playing, isFalse);
    h.dispose();
  });

  test('列表循环与随机播放只有一首歌时，播完也从头重播', () async {
    final h = _Harness();
    await h.boot();
    await h.controller.playTrack(kTrackA);

    // order → repeatAll
    h.controller.cyclePlayMode();
    expect(h.state.mode, PlayMode.repeatAll);
    h.engine.seeks.clear();
    h.engine.calls.clear();
    h.engine.emit(const EngineEndedEvent());
    await h.flush();
    expect(h.state.status, PlaybackStatus.playing);
    expect(h.clock.playing, isTrue);
    expect(h.engine.seeks, <double>[0]);
    expect(h.engine.calls, containsAllInOrder(<String>['seek', 'play']));

    // repeatAll → repeatOne → shuffle
    h.controller.cyclePlayMode();
    h.controller.cyclePlayMode();
    expect(h.state.mode, PlayMode.shuffle);
    h.engine.seeks.clear();
    h.engine.calls.clear();
    h.engine.emit(const EngineEndedEvent());
    await h.flush();
    expect(h.state.status, PlaybackStatus.playing);
    expect(h.clock.playing, isTrue);
    expect(h.engine.seeks, <double>[0]);
    expect(h.engine.calls, containsAllInOrder(<String>['seek', 'play']));
    h.dispose();
  });

  test('顺序播放播完停在结尾后，再点播放会从头重播', () async {
    final h = _Harness();
    await h.boot();
    await h.controller.playTrack(kTrackA);
    expect(h.state.mode, PlayMode.order);

    h.engine.emit(const EngineEndedEvent());
    await h.flush();
    expect(h.state.status, PlaybackStatus.paused);
    expect(h.clock.playing, isFalse);
    expect(h.clock.position, closeTo(h.state.duration, 0.01));

    h.engine.seeks.clear();
    h.engine.calls.clear();
    await h.controller.toggle();
    await h.flush();
    expect(h.state.status, PlaybackStatus.playing);
    expect(h.clock.playing, isTrue);
    expect(h.engine.seeks, <double>[0]);
    expect(h.engine.calls, containsAllInOrder(<String>['seek', 'play']));
    h.dispose();
  });

  test('睡眠定时记录总时长，可取消', () async {
    final h = _Harness();
    await h.boot();
    h.controller.startSleepTimer(const Duration(minutes: 30));
    expect(h.state.sleep?.totalMinutes, 30);
    expect(h.state.sleep?.remaining, const Duration(minutes: 30));
    expect(h.state.sleep?.atTrackEnd, isFalse);

    h.controller.cancelSleepTimer();
    expect(h.state.sleep, isNull);
    h.dispose();
  });

  test('打断暂停与自动续播由原生 state 事件同步，不在 Dart 重复触发 play', () async {
    final h = _Harness();
    await h.boot();
    await h.controller.playTrack(kTrackA);
    final playCallsBefore = h.engine.calls.where((c) => c == 'play').length;

    // 原生收到系统打断后只汇报事件，AVPlayer 自己暂停后由 rate 观察器发 paused。
    h.engine.emit(const EngineInterruptionEvent(began: true, wasPlaying: true));
    h.engine.emit(const EngineStateEvent('paused', duration: 223));
    await h.flush();
    expect(h.state.status, PlaybackStatus.paused);
    expect(h.clock.playing, isFalse);

    // 系统允许恢复时 AVPlayer 自己续播，原生先发 playing，再补 interruption ended。
    h.engine.emit(const EngineStateEvent('playing', duration: 223));
    await h.flush();
    expect(h.state.status, PlaybackStatus.playing);
    expect(h.clock.playing, isTrue);

    h.engine.emit(
      const EngineInterruptionEvent(
        began: false,
        shouldResume: true,
        resumed: true,
      ),
    );
    await h.flush();
    await h.flush();
    expect(h.state.status, PlaybackStatus.playing);
    expect(h.clock.playing, isTrue);
    expect(h.engine.calls.where((c) => c == 'play').length, playCallsBefore);
    h.dispose();
  });

  test('打断事件只记日志，不自行改状态或把已暂停的播放拉起来', () async {
    final h = _Harness();
    await h.boot();
    await h.controller.playTrack(kTrackA);
    final playCallsBefore = h.engine.calls.where((c) => c == 'play').length;

    // 只有打断事件、没有原生 paused 状态事件：Dart 不应替原生改状态。
    h.engine.emit(const EngineInterruptionEvent(began: true, wasPlaying: true));
    await h.flush();
    expect(h.state.status, PlaybackStatus.playing);
    expect(h.clock.playing, isTrue);

    // 打断结束即使带 shouldResume，也不由 Dart 调 toggle；是否续播看原生 playing 事件。
    h.engine.emit(
      const EngineInterruptionEvent(began: false, shouldResume: true),
    );
    await h.flush();
    expect(h.state.status, PlaybackStatus.playing);
    expect(h.engine.calls.where((c) => c == 'play').length, playCallsBefore);

    // 用户主动暂停后，迟到的 shouldResume 结束事件不能把播放拉起来。
    await h.controller.toggle();
    expect(h.state.status, PlaybackStatus.paused);
    h.engine.emit(
      const EngineInterruptionEvent(began: false, shouldResume: true),
    );
    await h.flush();
    expect(h.state.status, PlaybackStatus.paused);
    expect(h.engine.calls.where((c) => c == 'play').length, playCallsBefore);
    h.dispose();
  });

  test('打断开始/结束写入诊断日志，便于排查后台不续播', () async {
    final h = _Harness();
    await h.boot();
    await h.controller.playTrack(kTrackA);
    final before = KesongLog.instance.entries.length;

    h.engine.emit(const EngineInterruptionEvent(began: true, wasPlaying: true));
    await h.flush();
    h.engine.emit(
      const EngineInterruptionEvent(
        began: false,
        shouldResume: true,
        resumed: true,
      ),
    );
    await h.flush();
    await h.flush();

    final logs = KesongLog.instance.entries.skip(before).toList();
    final beginLog = logs.singleWhere(
      (e) => e.event == 'playback.interruption.begin',
    );
    expect(beginLog.fields['wasPlaying'], isTrue);
    expect(beginLog.fields.containsKey('nativeKeepAlive'), isFalse);
    final endLog = logs.singleWhere(
      (e) => e.event == 'playback.interruption.end',
    );
    expect(endLog.fields['nativeShouldResume'], isTrue);
    expect(endLog.fields['resumed'], isTrue);
    // Dart 不再替原生 toggle，状态保持原样。
    expect(h.state.status, PlaybackStatus.playing);
    h.dispose();
  });

  test('线控 next / prev 事件驱动切歌', () async {
    final h = _Harness();
    await h.boot();
    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB],
      index: 0,
    );
    h.controller.cyclePlayMode();
    expect(h.state.mode, PlayMode.repeatAll);

    h.engine.emit(const EngineRemoteEvent('next'));
    await h.flush();
    await h.flush();
    expect(h.state.track, kTrackB);

    h.engine.emit(const EngineRemoteEvent('prev'));
    await h.flush();
    await h.flush();
    expect(h.state.track, kTrackA);
    h.dispose();
  });

  test('歌词校准按 0.1 秒步进、夹取 ±10 秒、持久化并同步原生', () async {
    final h = _Harness();
    await h.boot();
    await h.controller.playTrack(kTrackA);
    final baseCues = h.engine.lyricCues.length;

    await h.controller.nudgeLyricOffset(0.1);
    expect(h.state.lyricOffset, closeTo(0.1, 0.0001));
    expect(h.engine.lyricOffsets.last, closeTo(0.1, 0.0001));
    expect(h.engine.lyricCues.length, baseCues + 1);
    final raw = h.store.values['kesong.lyric.offsets.v1']!;
    expect(jsonDecode(raw)[kTrackA.id], closeTo(0.1, 0.0001));

    for (var i = 0; i < 120; i++) {
      await h.controller.nudgeLyricOffset(0.5);
    }
    expect(h.state.lyricOffset, 10.0);

    // 小于 0.05 秒的零头会被归整，不会卡在奇怪的小数上。
    await h.controller.nudgeLyricOffset(-0.04);
    expect(h.state.lyricOffset, 10.0);
    await h.controller.nudgeLyricOffset(-0.1);
    expect(h.state.lyricOffset, closeTo(9.9, 0.0001));

    await h.controller.resetLyricOffset();
    expect(h.state.lyricOffset, 0);
    expect(h.engine.lyricOffsets.last, 0);
    expect(jsonDecode(h.store.values['kesong.lyric.offsets.v1']!), isEmpty);

    await h.controller.nudgeLyricOffset(0.04);
    expect(h.state.lyricOffset, 0);
    h.dispose();
  });

  test('校准偏移与歌词共享开关在下次启动/切歌时恢复', () async {
    final h = _Harness();
    await h.boot();
    await h.controller.playTrack(kTrackA);
    await h.controller.nudgeLyricOffset(0.3);
    await h.controller.setLyricShare(false);
    h.dispose();

    final second = _Harness(store: h.store);
    await second.boot();
    expect(second.state.lyricShare, isFalse);
    await second.controller.playTrack(kTrackA);
    expect(second.state.lyricOffset, closeTo(0.3, 0.0001));
    expect(second.engine.lyricOffsets.last, closeTo(0.3, 0.0001));
    expect(second.engine.lyricShares.last, isFalse);
    second.dispose();
  });

  test('倍速夹取在 0.5x～2.0x 并同步时钟和原生', () async {
    final h = _Harness();
    await h.boot();
    await h.controller.playTrack(kTrackA);

    await h.controller.setSpeed(0.2);
    expect(h.state.speed, 0.5);
    expect(h.clock.rate, 0.5);
    expect(h.engine.rates.last, 0.5);

    await h.controller.setSpeed(3.0);
    expect(h.state.speed, 2.0);
    expect(h.clock.rate, 2.0);
    expect(h.engine.rates.last, 2.0);
    h.dispose();
  });

  test('移除队列中其他歌曲时当前索引自动修正，当前歌曲不可移除', () async {
    final h = _Harness();
    await h.boot();
    await h.controller.playTrack(
      kTrackB,
      queue: <Track>[kTrackA, kTrackB, kTrackC],
      index: 1,
    );

    await h.controller.removeFromQueue(1);
    expect(h.state.queue, hasLength(3));

    await h.controller.removeFromQueue(0);
    expect(h.state.queue.map((track) => track.id).toList(), <String>[
      kTrackB.id,
      kTrackC.id,
    ]);
    expect(h.state.index, 0);
    expect(h.state.track, kTrackB);
    h.dispose();
  });

  test('进度落盘与倍速、模式一起保存到会话', () async {
    final h = _Harness();
    await h.boot();
    await h.controller.playTrack(kTrackA);
    await h.controller.setSpeed(1.25);
    h.controller.cyclePlayMode();
    h.now = 3000000;
    await h.controller.seek(30);
    await h.flush();

    final payload = jsonDecode(
      h.store.values['kesong.player.session.v1']!,
    ) as Map<String, dynamic>;
    expect(payload['position'], closeTo(30, 0.01));
    expect(payload['rate'], 1.25);
    expect(payload['mode'], 'repeatAll');
    h.dispose();
  });

  test('还没在播歌时点下一首播放：直接开始播放这首，不留隐形队列', () async {
    final h = _Harness();
    await h.boot();
    expect(h.controller.playNext(kTrackA), isTrue);
    await h.flush();
    expect(h.state.track, kTrackA);
    expect(h.state.index, 0);
    expect(h.state.queue, <Track>[kTrackA]);
    expect(h.state.status, PlaybackStatus.playing);
    expect(h.engine.loads, hasLength(1));
    h.dispose();
  });

  test('私人 FM 队列里插一首下一首播放：队列来源仍是 fm，不把电台关掉', () async {
    final h = _Harness();
    await h.boot();
    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB],
      index: 0,
      origin: 'fm',
    );
    final fresh = Track(
      id: 'kugou:hashFmNew',
      source: MusicSource.kugou,
      title: '插播',
      artist: '歌手',
      ref: 'hashFmNew',
    );
    expect(h.controller.playNext(fresh), isTrue);
    expect(h.state.queueOrigin, 'fm');
    expect(h.state.queue.map((track) => track.id).toList(), <String>[
      kTrackA.id,
      fresh.id,
      kTrackB.id,
    ]);
    expect(h.state.index, 0);
    expect(h.state.track, kTrackA);
    h.dispose();
  });

  test('下一首播放：插到当前曲后、已在队列就挪位、当前曲不重复排', () async {
    final h = _Harness();
    await h.boot();
    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB, kTrackC],
      index: 0,
    );

    // 已在队尾的歌挪到当前曲后面。
    expect(h.controller.playNext(kTrackC), isTrue);
    expect(h.state.queue.map((track) => track.id).toList(), <String>[
      kTrackA.id,
      kTrackC.id,
      kTrackB.id,
    ]);
    expect(h.state.index, 0);
    expect(h.state.track, kTrackA);

    // 当前正在播的歌再点「下一首播放」不改变队列。
    expect(h.controller.playNext(kTrackA), isFalse);
    expect(h.state.queue.map((track) => track.id).toList(), <String>[
      kTrackA.id,
      kTrackC.id,
      kTrackB.id,
    ]);

    // 新歌直接插在当前曲后面，不打断正在播的歌。
    final fresh = Track(
      id: 'kugou:hashNew',
      source: MusicSource.kugou,
      title: '新歌',
      artist: '歌手',
      ref: 'hashNew',
    );
    expect(h.controller.playNext(fresh), isTrue);
    expect(h.state.queue.map((track) => track.id).toList(), <String>[
      kTrackA.id,
      fresh.id,
      kTrackC.id,
      kTrackB.id,
    ]);
    expect(h.engine.loads, hasLength(1));
    h.dispose();
  });

  test('下一首播放：已有排在当前曲之前的歌也能正确挪位并保持索引', () async {
    final h = _Harness();
    await h.boot();
    await h.controller.playTrack(
      kTrackC,
      queue: <Track>[kTrackA, kTrackB, kTrackC],
      index: 2,
    );

    expect(h.controller.playNext(kTrackA), isTrue);
    expect(h.state.queue.map((track) => track.id).toList(), <String>[
      kTrackB.id,
      kTrackC.id,
      kTrackA.id,
    ]);
    expect(h.state.index, 1);
    expect(h.state.track, kTrackC);
    h.dispose();
  });

  test('加入队尾去重；没有当前曲时也能先攒一个待播队列', () async {
    final h = _Harness();
    await h.boot();

    expect(h.controller.addToQueue(kTrackA), isTrue);
    expect(h.controller.addToQueue(kTrackB), isTrue);
    expect(h.controller.addToQueue(kTrackA), isFalse);
    expect(h.state.queue.map((track) => track.id).toList(), <String>[
      kTrackA.id,
      kTrackB.id,
    ]);
    expect(h.state.index, -1);

    // 还没播过任何歌时「清空待播」把整列清掉。
    expect(h.controller.clearUpcoming(), 2);
    expect(h.state.queue, isEmpty);
    expect(h.state.index, -1);
    h.dispose();
  });

  test('拖拽排序：当前曲索引跟着走、不打断播放；越界与原地不动返回 false', () async {
    final h = _Harness();
    await h.boot();
    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB, kTrackC],
      index: 0,
    );

    expect(h.controller.reorderQueue(0, 2), isTrue);
    expect(h.state.queue.map((track) => track.id).toList(), <String>[
      kTrackB.id,
      kTrackC.id,
      kTrackA.id,
    ]);
    expect(h.state.index, 2);
    expect(h.state.track, kTrackA);
    expect(h.engine.loads, hasLength(1));

    // 再把当前曲拖回最前。
    expect(h.controller.reorderQueue(2, 0), isTrue);
    expect(h.state.queue.map((track) => track.id).toList(), <String>[
      kTrackA.id,
      kTrackB.id,
      kTrackC.id,
    ]);
    expect(h.state.index, 0);

    expect(h.controller.reorderQueue(1, 1), isFalse);
    expect(h.controller.reorderQueue(-1, 0), isFalse);
    expect(h.controller.reorderQueue(0, 99), isTrue);
    expect(h.state.queue.last.id, kTrackA.id);
    expect(h.state.index, 2);
    h.dispose();
  });

  test('清空待播只保留当前曲及已播历史，清掉的数量如实返回', () async {
    final h = _Harness();
    await h.boot();
    await h.controller.playTrack(
      kTrackB,
      queue: <Track>[kTrackA, kTrackB, kTrackC],
      index: 1,
    );

    expect(h.controller.clearUpcoming(), 1);
    expect(h.state.queue.map((track) => track.id).toList(), <String>[
      kTrackA.id,
      kTrackB.id,
    ]);
    expect(h.state.index, 1);
    expect(h.state.track, kTrackB);

    expect(h.controller.clearUpcoming(), 0);
    expect(h.state.queue, hasLength(2));
    h.dispose();
  });

  test('播放状态记录实际码率与所用偏好；改偏好后下一首生效', () async {
    final h = _Harness();
    await h.boot();

    await h.controller.playTrack(kTrackA);
    expect(h.state.playbackBitrate, 320000);
    expect(h.state.playbackPreference, AudioQualityPreference.high);

    h.container
        .read(appSettingsProvider.notifier)
        .setQualityPreference(AudioQualityPreference.standard);
    await h.controller.playTrack(kTrackB);
    expect(h.state.playbackBitrate, 320000);
    expect(h.state.playbackPreference, AudioQualityPreference.standard);
    h.dispose();
  });

  group('dismissTrack（不喜欢时联动播放队列）', () {
    test('不喜欢的是待播曲：只清掉队列里的同款，正在播的不受影响', () async {
      final h = _Harness();
      await h.boot();
      await h.controller.playTrack(
        kTrackA,
        queue: <Track>[kTrackA, kTrackB, kTrackB, kTrackC],
        index: 0,
      );
      final loadsBefore = h.engine.loads.length;

      final switched = await h.controller.dismissTrack(kTrackB);
      expect(switched, isFalse);
      expect(h.state.queue.map((track) => track.id).toList(), <String>[
        kTrackA.id,
        kTrackC.id,
      ]);
      expect(h.state.index, 0);
      expect(h.state.track, kTrackA);
      expect(h.engine.loads.length, loadsBefore, reason: '没有切歌，不该重新取流');

      // 不在队列里的歌什么都不改。
      final other = Track(
        id: 'qq:other',
        source: MusicSource.qq,
        title: '完全不相干的歌',
        artist: '别的歌手',
        ref: 'other',
      );
      expect(await h.controller.dismissTrack(other), isFalse);
      expect(h.state.queue, hasLength(2));
      h.dispose();
    });

    test('不喜欢的正是当前曲：连同其它同款一起移除并切到下一首', () async {
      final h = _Harness();
      await h.boot();
      await h.controller.playTrack(
        kTrackA,
        queue: <Track>[kTrackA, kTrackB, kTrackA, kTrackC],
        index: 0,
      );
      final loadsBefore = h.engine.loads.length;

      final switched = await h.controller.dismissTrack(kTrackA);
      expect(switched, isTrue);
      expect(h.state.queue.map((track) => track.id).toList(), <String>[
        kTrackB.id,
        kTrackC.id,
      ]);
      expect(h.state.index, 0);
      expect(h.state.track, kTrackB);
      expect(h.state.status, PlaybackStatus.playing);
      expect(h.engine.loads.length, loadsBefore + 1);
      expect(h.engine.loads.last.url, contains(kTrackB.ref));
      h.dispose();
    });

    test('顺序播放到队尾没有下一首：当前曲留在队列里，只清掉待播的同款', () async {
      final h = _Harness();
      await h.boot();
      await h.controller.playTrack(
        kTrackB,
        queue: <Track>[kTrackA, kTrackB, kTrackB],
        index: 2,
      );
      final loadsBefore = h.engine.loads.length;

      final switched = await h.controller.dismissTrack(kTrackB);
      expect(switched, isFalse);
      expect(h.state.track, kTrackB);
      expect(h.state.status, PlaybackStatus.playing);
      expect(h.state.queue.map((track) => track.id).toList(), <String>[
        kTrackA.id,
        kTrackB.id,
      ]);
      expect(h.state.index, 1);
      expect(h.engine.loads.length, loadsBefore);
      h.dispose();
    });

    test('列表循环到队尾会绕回队首；队列只剩它时只清同款不切歌', () async {
      final h = _Harness();
      await h.boot();
      h.controller.cyclePlayMode();
      expect(h.state.mode, PlayMode.repeatAll);
      await h.controller.playTrack(
        kTrackB,
        queue: <Track>[kTrackA, kTrackB],
        index: 1,
      );

      final switched = await h.controller.dismissTrack(kTrackB);
      expect(switched, isTrue);
      expect(h.state.queue.map((track) => track.id).toList(), <String>[
        kTrackA.id,
      ]);
      expect(h.state.track, kTrackA);
      expect(h.state.status, PlaybackStatus.playing);

      // 队列只剩当前这一首，再标不喜欢也不切歌。
      final loadsBefore = h.engine.loads.length;
      expect(await h.controller.dismissTrack(kTrackA), isFalse);
      expect(h.state.track, kTrackA);
      expect(h.state.queue, hasLength(1));
      expect(h.engine.loads.length, loadsBefore);
      h.dispose();
    });

    test('随机播放：从其它歌里随机挑下一首，不会选到同款', () async {
      final h = _Harness();
      await h.boot();
      h.controller.cyclePlayMode(); // repeatAll
      h.controller.cyclePlayMode(); // repeatOne
      h.controller.cyclePlayMode(); // shuffle
      expect(h.state.mode, PlayMode.shuffle);
      await h.controller.playTrack(
        kTrackA,
        queue: <Track>[kTrackA, kTrackB, kTrackC, kTrackA],
        index: 0,
      );

      final switched = await h.controller.dismissTrack(kTrackA);
      expect(switched, isTrue);
      expect(h.state.queue.map((track) => track.id).toSet(), <String>{
        kTrackB.id,
        kTrackC.id,
      });
      expect(
        <String>{kTrackB.id, kTrackC.id}.contains(h.state.track?.id),
        isTrue,
      );
      expect(h.state.track, isNot(kTrackA));
      h.dispose();
    });
  });

  test('PlayerController 不缓存旧目录：控制器构建后新增的插件音源仍能取流', () async {
    final store = MemoryKeyValueStore();
    final engine = FakePlayerEngine();
    final clock = PlaybackClock(nowMicros: () => 0);
    final kugou = FakeKugouClient();
    var catalog = buildTestCatalog(kugou: kugou);
    final container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        playbackClockProvider.overrideWithValue(clock),
        playbackRetryDelayProvider.overrideWithValue(Duration.zero),
        playerEngineProvider.overrideWithValue(engine),
        musicCatalogProvider.overrideWith((ref) => catalog),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(playerControllerProvider.notifier);
    await Future<void>.delayed(Duration.zero);

    final pluginSource = MusicSource('hello-music', 'iTunes 试听');
    final pluginClient = FakeSourceClient(
      pluginSource,
      onResolve: (track) async => PlayUrl(
        url: 'https://example.test/preview.m4a',
        format: 'm4a',
        bitrate: 128000,
        headers: const <String, String>{'User-Agent': 'KesongTest'},
      ),
    );
    catalog = MusicCatalog(
      clients: <MusicSource, MusicSourceClient>{
        MusicSource.kugou: kugou,
        pluginSource: pluginClient,
      },
    );
    container.invalidate(musicCatalogProvider);

    final pluginTrack = Track(
      id: 'hello-music:1',
      source: pluginSource,
      title: 'Jay',
      artist: 'Ludovico Einaudi',
      ref: '1',
      duration: 30,
      quality: '试听',
    );
    await controller.playTrack(pluginTrack);

    expect(
      container.read(playerControllerProvider).status,
      PlaybackStatus.playing,
    );
    expect(engine.loads.single.url, 'https://example.test/preview.m4a');
  });

  test('主源插件停用后播放该源歌曲，自动交给已启用的补源插件播放', () async {
    final store = MemoryKeyValueStore();
    final engine = FakePlayerEngine();
    final clock = PlaybackClock(nowMicros: () => 0);
    final container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        playbackClockProvider.overrideWithValue(clock),
        playbackRetryDelayProvider.overrideWithValue(Duration.zero),
        playerEngineProvider.overrideWithValue(engine),
      ],
    );
    addTearDown(container.dispose);
    container.read(pluginSourceClientsProvider.notifier).setAll(
      <MusicSource, MusicSourceClient>{
        MusicSource.qq: FakeSourceClient(MusicSource.qq),
      },
    );
    container.read(pluginCommunityResolversProvider.notifier).setAll(
      <CommunityResolver>[
        _TestResolver(
          name: '煎饼搜',
          supports: <MusicSource>{MusicSource.kugou},
          onResolve: (_) async =>
              const PlayUrl(url: 'https://cdn.test/jbsou.mp3', format: 'mp3'),
        ),
      ],
    );

    final controller = container.read(playerControllerProvider.notifier);
    await Future<void>.delayed(Duration.zero);
    await controller.playTrack(kTrackA);

    expect(
      container.read(playerControllerProvider).status,
      PlaybackStatus.playing,
    );
    expect(
      container.read(playerControllerProvider).resolveNote,
      contains('煎饼搜解析：成功'),
    );
    expect(engine.loads.single.url, 'https://cdn.test/jbsou.mp3');
  });

  test('来源账号为有效会员时，正常播放优先走官方源且不主动补源', () async {
    final store = MemoryKeyValueStore();
    final engine = FakePlayerEngine();
    final clock = PlaybackClock(nowMicros: () => 0);
    final accounts = FakePluginAccountsNotifier(
      loggedIn: true,
      sourceId: 'kugou',
    );
    var resolverCalls = 0;
    final kugou = FakeKugouClient(
      onResolve: (_) async => const PlayUrl(
        url: 'https://example.test/official-lossless.flac',
        format: 'flac',
        bitrate: 1000000,
      ),
    );
    final catalog = MusicCatalog(
      clients: <MusicSource, MusicSourceClient>{MusicSource.kugou: kugou},
      resolvers: <CommunityResolver>[
        _TestResolver(
          name: '煎饼搜',
          supports: <MusicSource>{MusicSource.kugou},
          onResolve: (_) async {
            resolverCalls++;
            return const PlayUrl(
              url: 'https://cdn.test/resolver-lossless.flac',
              format: 'flac',
              bitrate: 1000000,
            );
          },
        ),
      ],
    );
    final container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        playbackClockProvider.overrideWithValue(clock),
        playbackRetryDelayProvider.overrideWithValue(Duration.zero),
        playerEngineProvider.overrideWithValue(engine),
        pluginAccountManagerProvider.overrideWith(() => accounts),
        musicCatalogProvider.overrideWithValue(catalog),
      ],
    );
    addTearDown(container.dispose);

    final controller = container.read(playerControllerProvider.notifier);
    await Future<void>.delayed(Duration.zero);
    await controller.playTrack(kTrackA);

    expect(
      container.read(playerControllerProvider).status,
      PlaybackStatus.playing,
    );
    expect(
      engine.loads.single.url,
      'https://example.test/official-lossless.flac',
    );
    expect(resolverCalls, 0);
  });

  test('会员来源官方失败时自动补源，并后台重检该来源会员状态', () async {
    final store = MemoryKeyValueStore();
    final engine = FakePlayerEngine();
    final clock = PlaybackClock(nowMicros: () => 0);
    final accounts = _RecordingAccountsNotifier();
    var resolverCalls = 0;
    final kugou = FakeKugouClient(
      onResolve: (_) async => throw const SourceException('会员凭证失效'),
    );
    final catalog = MusicCatalog(
      clients: <MusicSource, MusicSourceClient>{MusicSource.kugou: kugou},
      resolvers: <CommunityResolver>[
        _TestResolver(
          name: '煎饼搜',
          supports: <MusicSource>{MusicSource.kugou},
          onResolve: (_) async {
            resolverCalls++;
            return const PlayUrl(
              url: 'https://cdn.test/resolver-lossless.flac',
              format: 'flac',
              bitrate: 1000000,
            );
          },
        ),
      ],
    );
    final container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        playbackClockProvider.overrideWithValue(clock),
        playbackRetryDelayProvider.overrideWithValue(Duration.zero),
        playerEngineProvider.overrideWithValue(engine),
        pluginAccountManagerProvider.overrideWith(() => accounts),
        musicCatalogProvider.overrideWithValue(catalog),
      ],
    );
    addTearDown(container.dispose);

    final controller = container.read(playerControllerProvider.notifier);
    await Future<void>.delayed(Duration.zero);
    await controller.playTrack(kTrackA);

    expect(
      container.read(playerControllerProvider).status,
      PlaybackStatus.playing,
    );
    expect(engine.loads.single.url, 'https://cdn.test/resolver-lossless.flac');
    expect(resolverCalls, 1);
    expect(accounts.refreshed, <String>['kugou']);
  });

  test('当前曲剩余 30 秒时提前预取下一首，切歌直接复用预取结果', () async {
    final h = _Harness();
    final resolvedRefs = <String>[];
    h.kugou.onResolve = (track) async {
      resolvedRefs.add(track.ref);
      return PlayUrl(
        url: 'https://example.test/${track.ref}.mp3',
        format: 'mp3',
        bitrate: 320000,
      );
    };
    await h.boot();
    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB],
      index: 0,
    );
    expect(resolvedRefs, <String>[kTrackA.ref]);
    expect(h.engine.loads.length, 1);

    // 离结尾还早：不预取。
    h.engine.emit(
      const EngineTimeEvent(position: 100, duration: 223, playing: true),
    );
    await h.flush();
    expect(resolvedRefs, <String>[kTrackA.ref]);

    // 剩余 23 秒：提前解析下一首。
    h.engine.emit(
      const EngineTimeEvent(position: 200, duration: 223, playing: true),
    );
    await h.flush();
    expect(resolvedRefs, <String>[kTrackA.ref, kTrackB.ref]);

    // 当前曲结束：直接切到预取好的下一首，不再二次取流。
    h.engine.emit(const EngineEndedEvent());
    await h.flush();
    await h.flush();
    expect(h.state.track, kTrackB);
    expect(h.state.status, PlaybackStatus.playing);
    expect(h.state.index, 1);
    expect(resolvedRefs, <String>[kTrackA.ref, kTrackB.ref]);
    expect(h.engine.loads.length, 2);
    expect(h.engine.loads.last.url, 'https://example.test/${kTrackB.ref}.mp3');
  });

  test('后台只收到一次临近结尾进度事件：也能启动预取并在切歌时命中', () async {
    final h = _Harness();
    final resolvedRefs = <String>[];
    h.kugou.onResolve = (track) async {
      resolvedRefs.add(track.ref);
      return PlayUrl(
        url: 'https://example.test/${track.ref}-320.mp3',
        format: 'mp3',
        bitrate: 320000,
      );
    };
    await h.boot();
    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB],
      index: 0,
    );
    expect(resolvedRefs, <String>[kTrackA.ref]);
    h.container
        .read(appLifecycleProvider.notifier)
        .update(AppLifecycleState.paused);

    // 模拟原生后台仅在剩余 ≤30 秒时补发一次 time 事件。
    h.engine.emit(
      const EngineTimeEvent(position: 200, duration: 223, playing: true),
    );
    await h.flush();
    expect(resolvedRefs, <String>[kTrackA.ref, kTrackB.ref]);

    h.engine.emit(const EngineEndedEvent());
    await h.flush();
    await h.flush();
    expect(h.state.track, kTrackB);
    expect(h.state.status, PlaybackStatus.playing);
    expect(resolvedRefs, <String>[kTrackA.ref, kTrackB.ref]);
    expect(h.engine.loads.length, 2);
    expect(
      h.engine.loads.last.url,
      'https://example.test/${kTrackB.ref}-320.mp3',
    );
  });

  test('后台切歌时预取未完成但已有官方完整流：立即兜底开播', () async {
    final store = MemoryKeyValueStore();
    final engine = FakePlayerEngine();
    final clock = PlaybackClock(nowMicros: () => 0);
    final slowResolverGate = Completer<PlayUrl>();
    final kugou = FakeKugouClient(
      onResolve: (track) async => PlayUrl(
        url: track.id == kTrackB.id
            ? 'https://example.test/b-low.mp3'
            : 'https://example.test/a-high.mp3',
        format: 'mp3',
        bitrate: track.id == kTrackB.id ? 128000 : 320000,
      ),
    );
    final catalog = MusicCatalog(
      clients: <MusicSource, MusicSourceClient>{MusicSource.kugou: kugou},
      resolvers: <CommunityResolver>[
        _TestResolver(
          name: '慢脚本',
          supports: <MusicSource>{MusicSource.kugou},
          onResolve: (_) => slowResolverGate.future,
        ),
      ],
      raceTimeout: const Duration(seconds: 5),
    );
    final container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        playbackClockProvider.overrideWithValue(clock),
        playbackRetryDelayProvider.overrideWithValue(Duration.zero),
        playerEngineProvider.overrideWithValue(engine),
        musicCatalogProvider.overrideWithValue(catalog),
        initialAppSettingsProvider.overrideWithValue(
          const AppSettings(
            qualityPreference: AudioQualityPreference.high,
            cacheLimitBytes: 2 * 1024 * 1024 * 1024,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(playerControllerProvider.notifier);
    await Future<void>.delayed(Duration.zero);
    await controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB],
      index: 0,
    );
    expect(engine.loads.single.url, 'https://example.test/a-high.mp3');

    container
        .read(appLifecycleProvider.notifier)
        .update(AppLifecycleState.paused);
    engine.emit(
      const EngineTimeEvent(position: 200, duration: 223, playing: true),
    );
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    // 预取还在等慢脚本，此时上个播放流已经放完。
    engine.emit(const EngineEndedEvent());
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(container.read(playerControllerProvider).track, kTrackB);
    expect(
      container.read(playerControllerProvider).status,
      PlaybackStatus.playing,
    );
    expect(engine.loads.length, 2);
    expect(engine.loads.last.url, 'https://example.test/b-low.mp3');

    // 收尾：让慢脚本返回，避免竞速定时器悬空。
    slowResolverGate.complete(
      const PlayUrl(
        url: 'https://example.test/b-high.mp3',
        format: 'mp3',
        bitrate: 320000,
      ),
    );
    await Future<void>.delayed(Duration.zero);
  });

  test('后台首次播放没有预取：官方已给完整流时不等满竞速超时', () async {
    final store = MemoryKeyValueStore();
    final engine = FakePlayerEngine();
    final clock = PlaybackClock(nowMicros: () => 0);
    final slowResolverGate = Completer<PlayUrl>();
    final kugou = FakeKugouClient(
      onResolve: (_) async => const PlayUrl(
        url: 'https://example.test/a-low.mp3',
        format: 'mp3',
        bitrate: 128000,
      ),
    );
    final catalog = MusicCatalog(
      clients: <MusicSource, MusicSourceClient>{MusicSource.kugou: kugou},
      resolvers: <CommunityResolver>[
        _TestResolver(
          name: '慢脚本',
          supports: <MusicSource>{MusicSource.kugou},
          onResolve: (_) => slowResolverGate.future,
        ),
      ],
      raceTimeout: const Duration(seconds: 5),
    );
    final container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        playbackClockProvider.overrideWithValue(clock),
        playbackRetryDelayProvider.overrideWithValue(Duration.zero),
        playerEngineProvider.overrideWithValue(engine),
        musicCatalogProvider.overrideWithValue(catalog),
        initialAppSettingsProvider.overrideWithValue(
          const AppSettings(
            qualityPreference: AudioQualityPreference.high,
            cacheLimitBytes: 2 * 1024 * 1024 * 1024,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    container
        .read(appLifecycleProvider.notifier)
        .update(AppLifecycleState.paused);
    final controller = container.read(playerControllerProvider.notifier);
    await Future<void>.delayed(Duration.zero);

    await controller.playTrack(kTrackA);
    await Future<void>.delayed(Duration.zero);
    expect(engine.loads.single.url, 'https://example.test/a-low.mp3');
    expect(
      container.read(playerControllerProvider).status,
      PlaybackStatus.playing,
    );

    slowResolverGate.complete(
      const PlayUrl(
        url: 'https://example.test/a-high.mp3',
        format: 'mp3',
        bitrate: 320000,
      ),
    );
    await Future<void>.delayed(Duration.zero);
  });

  test('无损偏好+酷狗会员，后台首次播放官方先给完整高品流：不等无损窗口立即开播', () async {
    final store = MemoryKeyValueStore();
    final engine = FakePlayerEngine();
    final clock = PlaybackClock(nowMicros: () => 0);
    final accounts = FakePluginAccountsNotifier(
      loggedIn: true,
      sourceId: 'kugou',
    );
    final slowResolverGate = Completer<PlayUrl>();
    final kugou = FakeKugouClient(
      onResolve: (_) async => const PlayUrl(
        url: 'https://example.test/official-320.mp3',
        format: 'mp3',
        bitrate: 320000,
      ),
    );
    final catalog = MusicCatalog(
      clients: <MusicSource, MusicSourceClient>{MusicSource.kugou: kugou},
      resolvers: <CommunityResolver>[
        _TestResolver(
          name: '慢脚本',
          supports: <MusicSource>{MusicSource.kugou},
          onResolve: (_) => slowResolverGate.future,
        ),
      ],
      raceTimeout: const Duration(seconds: 10),
      losslessFirstWindow: const Duration(seconds: 10),
    );
    final container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        playbackClockProvider.overrideWithValue(clock),
        playbackRetryDelayProvider.overrideWithValue(Duration.zero),
        playerEngineProvider.overrideWithValue(engine),
        pluginAccountManagerProvider.overrideWith(() => accounts),
        musicCatalogProvider.overrideWithValue(catalog),
        initialAppSettingsProvider.overrideWithValue(
          const AppSettings(
            qualityPreference: AudioQualityPreference.lossless,
            cacheLimitBytes: 2 * 1024 * 1024 * 1024,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    container
        .read(appLifecycleProvider.notifier)
        .update(AppLifecycleState.paused);
    final controller = container.read(playerControllerProvider.notifier);
    await Future<void>.delayed(Duration.zero);

    final sw = Stopwatch()..start();
    await controller.playTrack(kTrackA);
    sw.stop();
    expect(engine.loads.single.url, 'https://example.test/official-320.mp3');
    expect(sw.elapsedMilliseconds, lessThan(1000));
    expect(
      container.read(playerControllerProvider).status,
      PlaybackStatus.playing,
    );

    slowResolverGate.complete(
      const PlayUrl(
        url: 'https://example.test/resolver-lossless.flac',
        format: 'flac',
        bitrate: 1000000,
      ),
    );
    await Future<void>.delayed(Duration.zero);
  });

  test('QQ 会员无损偏好，后台首次播放官方先给完整 320K：不等竞速立即兜底开播', () async {
    final store = MemoryKeyValueStore();
    final engine = FakePlayerEngine();
    final clock = PlaybackClock(nowMicros: () => 0);
    final accounts = FakePluginAccountsNotifier(loggedIn: true, sourceId: 'qq');
    final slowResolverGate = Completer<PlayUrl>();
    final qqClient = FakeSourceClient(
      MusicSource.qq,
      onResolve: (_) async => const PlayUrl(
        url: 'https://example.test/qq-official-320.mp3',
        format: 'mp3',
        bitrate: 320000,
      ),
    );
    final catalog = MusicCatalog(
      clients: <MusicSource, MusicSourceClient>{
        MusicSource.kugou: FakeKugouClient(),
        MusicSource.qq: qqClient,
      },
      resolvers: <CommunityResolver>[
        _TestResolver(
          name: '慢脚本QQ',
          supports: <MusicSource>{MusicSource.qq},
          onResolve: (_) => slowResolverGate.future,
        ),
      ],
      raceTimeout: const Duration(seconds: 10),
    );
    final container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        playbackClockProvider.overrideWithValue(clock),
        playbackRetryDelayProvider.overrideWithValue(Duration.zero),
        playerEngineProvider.overrideWithValue(engine),
        pluginAccountManagerProvider.overrideWith(() => accounts),
        musicCatalogProvider.overrideWithValue(catalog),
        initialAppSettingsProvider.overrideWithValue(
          const AppSettings(
            qualityPreference: AudioQualityPreference.lossless,
            cacheLimitBytes: 2 * 1024 * 1024 * 1024,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    container
        .read(appLifecycleProvider.notifier)
        .update(AppLifecycleState.paused);
    final controller = container.read(playerControllerProvider.notifier);
    await Future<void>.delayed(Duration.zero);

    final sw = Stopwatch()..start();
    await controller.playTrack(kQqTrackA);
    sw.stop();
    expect(engine.loads.single.url, 'https://example.test/qq-official-320.mp3');
    expect(sw.elapsedMilliseconds, lessThan(1000));
    expect(
      container.read(playerControllerProvider).status,
      PlaybackStatus.playing,
    );

    slowResolverGate.complete(
      const PlayUrl(
        url: 'https://example.test/qq-resolver-lossless.flac',
        format: 'flac',
        bitrate: 1000000,
      ),
    );
    await Future<void>.delayed(Duration.zero);
  });

  test('起播看门狗：取流成功但一直没进度时自动重试，并切到备用地址', () async {
    final h = _Harness(startupTimeout: const Duration(milliseconds: 40));
    await h.boot();
    const primary = 'https://bad-cdn.test/audio/hashA.mp3?sign=1';
    const backup = 'https://backup-cdn.test/audio/hashA.mp3?sign=2';
    var resolveCount = 0;
    h.kugou.onResolve = (_) async {
      resolveCount += 1;
      return const PlayUrl(
        url: primary,
        backupUrls: <String>[backup],
        format: 'mp3',
        bitrate: 320000,
      );
    };

    await h.controller.playTrack(kTrackA, queue: <Track>[kTrackA, kTrackB]);
    expect(h.state.status, PlaybackStatus.playing);
    expect(h.engine.loads.single.url, primary);

    // 内核一直不吐真实进度（模拟 AVPlayer 卡在等待数据且不报错）。
    for (var i = 0; i < 80 && h.engine.loads.length < 2; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await h.flush();
    expect(h.engine.loads, hasLength(2));
    expect(h.engine.loads.last.url, backup);
    expect(resolveCount, 2);
    final logs = KesongLog.instance.entries
        .map((entry) => entry.event)
        .toList();
    expect(logs, contains('playback.startup.timeout'));
    expect(logs, contains('playback.stream.switch_backup'));
    h.dispose();
  });

  test('起播看门狗超时但内核已就绪时，重试从当前进度续播而不是从头开始', () async {
    final h = _Harness(startupTimeout: const Duration(milliseconds: 40));
    await h.boot();
    var resolveCount = 0;
    h.kugou.onResolve = (_) async {
      resolveCount += 1;
      return PlayUrl(
        url: 'https://cdn$resolveCount.test/audio/hashA.mp3',
        format: 'mp3',
        bitrate: 320000,
      );
    };

    await h.controller.playTrack(kTrackA, queue: <Track>[kTrackA, kTrackB]);
    h.engine.emit(const EngineStateEvent('ready', duration: 223));
    h.engine.emit(const EngineBufferingEvent(false));
    // 模拟 iOS 后台不推 20Hz 进度事件：内核已就绪且不在缓冲，时钟已经走了 7 秒。
    h.now = 7000000;
    for (var i = 0; i < 80 && h.engine.loads.length < 2; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await h.flush();
    expect(h.engine.loads, hasLength(2));
    expect(h.engine.loads.last.startAt, closeTo(7.0, 0.05));
    expect(h.engine.seeks, isNotEmpty);
    expect(h.engine.seeks.first, closeTo(7.0, 0.05));
    h.dispose();
  });

  test('起播看门狗：真实播放进度到达后不触发重试', () async {
    final before = KesongLog.instance.memoryCount;
    final h = _Harness(startupTimeout: const Duration(milliseconds: 60));
    await h.boot();
    await h.controller.playTrack(kTrackA);
    h.engine.emit(const EngineStateEvent('ready', duration: 223));
    h.engine.emit(
      const EngineTimeEvent(position: 0.5, duration: 223, playing: true),
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await h.flush();
    expect(h.engine.loads, hasLength(1));
    expect(h.state.status, PlaybackStatus.playing);
    final events = KesongLog.instance.entries
        .skip(before)
        .map((entry) => entry.event)
        .toList();
    expect(
      events,
      containsAll(<String>['playback.engine.ready', 'playback.engine.started']),
    );
    expect(events, isNot(contains('playback.startup.timeout')));
    h.dispose();
  });

  test('起播看门狗：后台只补发一次 0 秒附近 playing=true 时间事件也确认起播', () async {
    final before = KesongLog.instance.memoryCount;
    final h = _Harness(startupTimeout: const Duration(milliseconds: 60));
    await h.boot();
    await h.controller.playTrack(kTrackA);
    h.engine.emit(const EngineStateEvent('ready', duration: 223));
    h.engine.emit(const EngineBufferingEvent(false));
    // 模拟 iOS 锁屏/后台：20Hz 周期进度不推，只在 playing 时补发一次约 0 秒的
    // 时间事件；不能因为没超过 0.12s 阈值就丢弃，否则 10 秒后误判起播超时。
    h.engine.emit(
      const EngineTimeEvent(position: 0.05, duration: 223, playing: true),
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await h.flush();
    expect(h.engine.loads, hasLength(1));
    expect(h.state.status, PlaybackStatus.playing);
    final events = KesongLog.instance.entries
        .skip(before)
        .map((entry) => entry.event)
        .toList();
    expect(
      events,
      containsAll(<String>['playback.engine.ready', 'playback.engine.started']),
    );
    expect(events, isNot(contains('playback.startup.timeout')));
    h.dispose();
  });

  test('起播看门狗：playing 事件早于 ready / 缓冲恢复时，就绪后补确认不误超时', () async {
    final before = KesongLog.instance.memoryCount;
    final h = _Harness(startupTimeout: const Duration(milliseconds: 60));
    await h.boot();
    await h.controller.playTrack(kTrackA);
    // playing 时间事件先到，此时还没 ready；随后进入缓冲、ready、缓冲恢复。
    h.engine.emit(
      const EngineTimeEvent(position: 0.03, duration: 223, playing: true),
    );
    h.engine.emit(const EngineBufferingEvent(true));
    h.engine.emit(const EngineStateEvent('ready', duration: 223));
    h.engine.emit(const EngineBufferingEvent(false));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await h.flush();
    expect(h.engine.loads, hasLength(1));
    expect(h.state.status, PlaybackStatus.playing);
    final events = KesongLog.instance.entries
        .skip(before)
        .map((entry) => entry.event)
        .toList();
    expect(events, contains('playback.engine.started'));
    expect(events, isNot(contains('playback.startup.timeout')));
    h.dispose();
  });

  test('起播看门狗：用户主动暂停后不判失败；恢复播放后重新计时', () async {
    final before = KesongLog.instance.memoryCount;
    final h = _Harness(startupTimeout: const Duration(milliseconds: 50));
    await h.boot();
    await h.controller.playTrack(kTrackA);
    await h.controller.toggle();
    expect(h.state.status, PlaybackStatus.paused);
    await Future<void>.delayed(const Duration(milliseconds: 90));
    await h.flush();
    expect(h.engine.loads, hasLength(1));
    expect(h.state.status, PlaybackStatus.paused);
    expect(
      KesongLog.instance.entries.skip(before).map((entry) => entry.event),
      isNot(contains('playback.startup.timeout')),
    );
    h.dispose();
  });

  group('搜索播放音质与单曲指定', () {
    test('三层优先级：单曲指定 > 搜索音质 > 全局；当前曲不因改设置重载，切非搜索队列清空指定', () async {
      final h = _Harness();
      await h.boot();
      final settings = h.container.read(appSettingsProvider.notifier);
      settings.setQualityPreference(AudioQualityPreference.high);
      settings.setSearchAuditionQuality(AudioQualityPreference.lossless);

      await h.controller.playTrack(
        kTrackA,
        queue: <Track>[kTrackA, kTrackB],
        index: 0,
        origin: 'search',
      );
      expect(h.state.playbackPreference, AudioQualityPreference.lossless);
      expect(h.state.qualityOrigin, PlaybackQualityOrigin.searchAudition);

      // 改搜索音质不打断、不重载当前曲。
      final loadsBefore = h.engine.loads.length;
      settings.setSearchAuditionQuality(AudioQualityPreference.standard);
      await h.flush();
      expect(h.engine.loads.length, loadsBefore);
      expect(h.state.playbackPreference, AudioQualityPreference.lossless);
      expect(h.state.qualityOrigin, PlaybackQualityOrigin.searchAudition);

      // 下一首立刻使用新的搜索音质。
      await h.controller.next();
      await h.flush();
      expect(h.state.track, kTrackB);
      expect(h.state.playbackPreference, AudioQualityPreference.standard);
      expect(h.state.qualityOrigin, PlaybackQualityOrigin.searchAudition);

      // 单曲指定优先于搜索音质。
      await h.controller.playTrack(
        kTrackB,
        queue: <Track>[kTrackA, kTrackB],
        index: 1,
        origin: 'search',
        setPin: true,
        pinQuality: AudioQualityPreference.lossless,
      );
      expect(h.state.pinnedQuality, <String, AudioQualityPreference>{
        kTrackB.id: AudioQualityPreference.lossless,
      });
      expect(h.state.playbackPreference, AudioQualityPreference.lossless);
      expect(h.state.qualityOrigin, PlaybackQualityOrigin.pinned);

      // 同一搜索队列里重建播放，另一首未指定曲的指定仍保留且按搜索音质。
      await h.controller.playTrack(
        kTrackA,
        queue: <Track>[kTrackA, kTrackB],
        index: 0,
        origin: 'search',
      );
      expect(h.state.pinnedQuality.containsKey(kTrackB.id), isTrue);
      expect(h.state.playbackPreference, AudioQualityPreference.standard);
      expect(h.state.qualityOrigin, PlaybackQualityOrigin.searchAudition);
      expect(
        h.controller.effectivePreferenceFor(kTrackB, contextOrigin: 'search'),
        AudioQualityPreference.lossless,
      );

      // 切到歌单等非搜索队列：落回全局并清空单曲指定。
      await h.controller.playTrack(
        kTrackA,
        queue: <Track>[kTrackA, kTrackB],
        index: 0,
        origin: 'playlist',
      );
      expect(h.state.pinnedQuality, isEmpty);
      expect(h.state.playbackPreference, AudioQualityPreference.high);
      expect(h.state.qualityOrigin, PlaybackQualityOrigin.global);
      expect(
        h.controller.effectivePreferenceFor(kTrackB, contextOrigin: 'search'),
        AudioQualityPreference.standard,
      );
      h.dispose();
    });

    test('清空待播保留搜索队列来源并清理被移除曲目的指定；FM 仍退回普通队列', () async {
      final h = _Harness();
      await h.boot();
      final settings = h.container.read(appSettingsProvider.notifier);
      settings.setQualityPreference(AudioQualityPreference.high);
      settings.setSearchAuditionQuality(AudioQualityPreference.lossless);

      await h.controller.playTrack(
        kTrackA,
        queue: <Track>[kTrackA, kTrackB, kTrackC],
        index: 0,
        origin: 'search',
        setPin: true,
        pinQuality: AudioQualityPreference.standard,
      );
      expect(h.controller.clearUpcoming(), 2);
      expect(h.state.queueOrigin, 'search');
      expect(h.state.queue.map((item) => item.id), <String>[kTrackA.id]);
      expect(h.state.pinnedQuality, <String, AudioQualityPreference>{
        kTrackA.id: AudioQualityPreference.standard,
      });

      await h.controller.playTrack(
        kTrackB,
        queue: <Track>[kTrackB, kTrackC],
        index: 0,
        origin: 'fm',
      );
      expect(h.state.pinnedQuality, isEmpty);
      expect(h.controller.clearUpcoming(), 1);
      expect(h.state.queueOrigin, 'normal');

      final empty = _Harness();
      await empty.boot();
      empty.container
          .read(appSettingsProvider.notifier)
          .setSearchAuditionQuality(AudioQualityPreference.lossless);
      empty.controller.playNext(kTrackA, originWhenEmpty: 'search');
      await empty.flush();
      expect(empty.state.queueOrigin, 'search');
      expect(empty.state.track, kTrackA);
      expect(empty.state.playbackPreference, AudioQualityPreference.lossless);
      expect(empty.state.qualityOrigin, PlaybackQualityOrigin.searchAudition);
      empty.dispose();
      h.dispose();
    });

    test('单曲指定随搜索队列会话保存恢复；损坏或未知档位会忽略', () async {
      final store = MemoryKeyValueStore();
      final h = _Harness(store: store);
      await h.boot();
      final settings = h.container.read(appSettingsProvider.notifier);
      settings.setQualityPreference(AudioQualityPreference.high);
      settings.setSearchAuditionQuality(AudioQualityPreference.lossless);
      await h.controller.playTrack(
        kTrackA,
        queue: <Track>[kTrackA, kTrackB],
        index: 0,
        origin: 'search',
        setPin: true,
        pinQuality: AudioQualityPreference.standard,
      );
      await h.flush();
      final rawSession = store.values['kesong.player.session.v1'];
      expect(rawSession, isNotNull);
      final payload = jsonDecode(rawSession!) as Map<String, dynamic>;
      expect(payload['queueOrigin'], 'search');
      expect(payload['pinnedQuality'], <String, Object?>{
        kTrackA.id: 'standard',
      });
      h.dispose();

      final restored = _Harness(store: store);
      await restored.boot();
      expect(restored.state.queueOrigin, 'search');
      expect(restored.state.pinnedQuality, <String, AudioQualityPreference>{
        kTrackA.id: AudioQualityPreference.standard,
      });
      await restored.controller.resume();
      await restored.flush();
      expect(
        restored.state.playbackPreference,
        AudioQualityPreference.standard,
      );
      expect(restored.state.qualityOrigin, PlaybackQualityOrigin.pinned);
      restored.dispose();

      payload['pinnedQuality'] = <String, Object?>{
        kTrackA.id: 'ultra',
        kTrackB.id: 320,
        kTrackC.id: 'lossless',
      };
      await store.setString('kesong.player.session.v1', jsonEncode(payload));
      final corrupted = _Harness(store: store);
      await corrupted.boot();
      final corruptedSettings = corrupted.container.read(
        appSettingsProvider.notifier,
      );
      corruptedSettings.setQualityPreference(AudioQualityPreference.high);
      corruptedSettings.setSearchAuditionQuality(
        AudioQualityPreference.lossless,
      );
      expect(corrupted.state.pinnedQuality, isEmpty);
      await corrupted.controller.resume();
      await corrupted.flush();
      expect(
        corrupted.state.playbackPreference,
        AudioQualityPreference.lossless,
      );
      expect(
        corrupted.state.qualityOrigin,
        PlaybackQualityOrigin.searchAudition,
      );
      corrupted.dispose();
    });

    test('下一首预取使用目标的生效档位：未指定用搜索音质，已指定用单曲指定', () async {
      final h = _Harness();
      await h.boot();
      final settings = h.container.read(appSettingsProvider.notifier);
      settings.setQualityPreference(AudioQualityPreference.high);
      settings.setSearchAuditionQuality(AudioQualityPreference.lossless);
      await h.controller.playTrack(
        kTrackB,
        queue: <Track>[kTrackA, kTrackB],
        index: 1,
        origin: 'search',
        setPin: true,
        pinQuality: AudioQualityPreference.standard,
      );
      await h.controller.playTrack(
        kTrackA,
        queue: <Track>[kTrackA, kTrackB],
        index: 0,
        origin: 'search',
      );
      final before = KesongLog.instance.memoryCount;
      h.engine.emit(
        const EngineTimeEvent(position: 200, duration: 223, playing: true),
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await h.flush();
      final start = KesongLog.instance.entries
          .skip(before)
          .where((entry) => entry.event == 'playback.prefetch.start')
          .toList();
      expect(start, isNotEmpty, reason: '临近结尾应触发下一首预取');
      expect(start.last.fields['preference'], 'standard');
      expect(start.last.fields['qualityOrigin'], 'pinned');
      h.dispose();

      final follow = _Harness();
      await follow.boot();
      follow.container
          .read(appSettingsProvider.notifier)
          .setQualityPreference(AudioQualityPreference.high);
      follow.container
          .read(appSettingsProvider.notifier)
          .setSearchAuditionQuality(AudioQualityPreference.lossless);
      await follow.controller.playTrack(
        kTrackA,
        queue: <Track>[kTrackA, kTrackB],
        index: 0,
        origin: 'search',
      );
      final beforeFollow = KesongLog.instance.memoryCount;
      follow.engine.emit(
        const EngineTimeEvent(position: 200, duration: 223, playing: true),
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await follow.flush();
      final followStart = KesongLog.instance.entries
          .skip(beforeFollow)
          .where((entry) => entry.event == 'playback.prefetch.start')
          .toList();
      expect(followStart, isNotEmpty);
      expect(followStart.last.fields['preference'], 'lossless');
      expect(followStart.last.fields['qualityOrigin'], 'searchAudition');
      follow.dispose();
    });
  });

  test('播放中缓冲时冻结时钟，恢复缓冲后从冻结位置继续走', () async {
    final h = _Harness();
    await h.boot();
    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB],
      index: 0,
    );
    h.engine.emit(const EngineStateEvent('ready', duration: 223));
    h.engine.emit(
      const EngineTimeEvent(position: 4.0, duration: 223, playing: true),
    );
    await h.flush();
    expect(h.clock.playing, isTrue);

    h.engine.emit(const EngineBufferingEvent(true));
    await h.flush();
    expect(h.state.buffering, isTrue);
    expect(h.clock.playing, isFalse);
    // 模拟内核卡在等待数据 60 秒不吐时间事件，进度条不能再按真实时间空走。
    h.now = 60000000;
    expect(h.clock.position, closeTo(4.0, 0.001));

    h.engine.emit(const EngineBufferingEvent(false));
    await h.flush();
    expect(h.state.buffering, isFalse);
    expect(h.clock.playing, isTrue);
    h.now += 2000000;
    expect(h.clock.position, closeTo(6.0, 0.001));
    await h.controller.pause();
    h.dispose();
  });

  test('播放中缓冲超时：从冻结位置触发重试并优先切到备用地址', () async {
    final before = KesongLog.instance.memoryCount;
    final h = _Harness(
      bufferingTimeout: const Duration(milliseconds: 60),
      bufferingRetryDelays: const <Duration>[
        Duration(milliseconds: 20),
        Duration(milliseconds: 40),
        Duration(milliseconds: 60),
      ],
    );
    await h.boot();
    const primary = 'https://bad-cdn.test/audio/hashA.mp3?sign=1';
    const backup = 'https://backup-cdn.test/audio/hashA.mp3?sign=2';
    var resolveCount = 0;
    h.kugou.onResolve = (_) async {
      resolveCount += 1;
      return const PlayUrl(
        url: primary,
        backupUrls: <String>[backup],
        format: 'mp3',
        bitrate: 320000,
      );
    };

    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB],
      index: 0,
    );
    h.engine.emit(const EngineStateEvent('ready', duration: 223));
    h.engine.emit(
      const EngineTimeEvent(position: 4.0, duration: 223, playing: true),
    );
    await h.flush();
    h.engine.emit(const EngineBufferingEvent(true));
    await h.flush();
    // 卡住期间时间流逝，但冻结位置保持 4.0 秒。
    h.now = 60000000;
    expect(h.clock.position, closeTo(4.0, 0.001));

    for (var i = 0; i < 80 && h.engine.loads.length < 2; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await h.flush();
    expect(h.engine.loads, hasLength(2));
    expect(h.engine.loads.last.url, backup);
    expect(resolveCount, 2);
    expect(h.engine.loads.last.startAt, closeTo(4.0, 0.05));
    expect(h.engine.seeks, isNotEmpty);
    expect(h.engine.seeks.first, closeTo(4.0, 0.05));
    final events = KesongLog.instance.entries
        .skip(before)
        .map((entry) => entry.event)
        .toList();
    expect(events, contains('playback.buffering.timeout'));
    expect(events, contains('playback.stream.switch_backup'));
    h.dispose();
  });

  test('播放中缓冲连续重试失败会停在当前曲错误态，不自动跳下一首', () async {
    final before = KesongLog.instance.memoryCount;
    final h = _Harness(
      bufferingTimeout: const Duration(milliseconds: 50),
      bufferingRetryDelays: const <Duration>[
        Duration(milliseconds: 20),
        Duration(milliseconds: 20),
        Duration(milliseconds: 20),
      ],
    );
    await h.boot();
    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB],
      index: 0,
    );
    h.engine.emit(const EngineStateEvent('ready', duration: 223));
    h.engine.emit(
      const EngineTimeEvent(position: 12.5, duration: 223, playing: true),
    );
    await h.flush();
    // 从这一刻起模拟地铁彻底断网，任何重新取流都失败。
    h.kugou.onResolve = (_) async => throw Exception('网络断开');
    h.engine.emit(const EngineBufferingEvent(true));
    await h.flush();
    h.now = 50000000;
    for (var i = 0; i < 100 && h.state.status != PlaybackStatus.error; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await h.flush();

    expect(h.state.status, PlaybackStatus.error);
    expect(h.state.track, kTrackA);
    expect(h.state.index, 0);
    expect(h.state.buffering, isFalse);
    expect(h.state.errorMessage, contains('音频缓冲超时'));
    expect(h.clock.playing, isFalse);
    expect(h.clock.position, closeTo(12.5, 0.001));
    expect(h.engine.loads, hasLength(1));
    final retries = KesongLog.instance.entries
        .skip(before)
        .where((entry) => entry.event == 'playback.buffering.retry_wait')
        .toList();
    expect(retries, hasLength(3));
    expect(retries.map((entry) => entry.fields['attempt']).toList(), <Object?>[
      1,
      2,
      3,
    ]);
    final events = KesongLog.instance.entries
        .skip(before)
        .map((entry) => entry.event)
        .toList();
    expect(events, contains('playback.buffering.give_up'));
    h.dispose();
  });

  test('缓冲重试失败后网络恢复，用户点播放会从冻结位置手动重试当前曲', () async {
    final h = _Harness(
      bufferingTimeout: const Duration(milliseconds: 50),
      bufferingRetryDelays: const <Duration>[Duration(milliseconds: 20)],
    );
    await h.boot();
    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB],
      index: 0,
    );
    h.engine.emit(const EngineStateEvent('ready', duration: 223));
    h.engine.emit(
      const EngineTimeEvent(position: 12.5, duration: 223, playing: true),
    );
    await h.flush();
    h.kugou.onResolve = (_) async => throw Exception('网络断开');
    h.engine.emit(const EngineBufferingEvent(true));
    await h.flush();
    h.now = 50000000;
    for (var i = 0; i < 60 && h.state.status != PlaybackStatus.error; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await h.flush();
    expect(h.state.status, PlaybackStatus.error);
    expect(h.state.track, kTrackA);
    expect(h.engine.loads, hasLength(1));

    // 网络恢复，用户点播放键：错误态 toggle 会走 retry，从冻结位置续播。
    h.kugou.onResolve = (_) async => const PlayUrl(
      url: 'https://example.test/recovered-hashA.mp3',
      format: 'mp3',
      bitrate: 320000,
    );
    await h.controller.toggle();
    await h.flush();
    expect(h.state.status, PlaybackStatus.playing);
    expect(h.state.track, kTrackA);
    expect(h.state.index, 0);
    expect(h.engine.loads, hasLength(2));
    expect(h.engine.loads.last.url, 'https://example.test/recovered-hashA.mp3');
    expect(h.engine.loads.last.startAt, closeTo(12.5, 0.05));
    h.dispose();
  });

  test('缓冲中用户暂停会撤掉看门狗，缓冲恢复后也不自动续播', () async {
    final h = _Harness(bufferingTimeout: const Duration(milliseconds: 40));
    await h.boot();
    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB],
      index: 0,
    );
    h.engine.emit(const EngineStateEvent('ready', duration: 223));
    h.engine.emit(
      const EngineTimeEvent(position: 4.0, duration: 223, playing: true),
    );
    await h.flush();
    h.engine.emit(const EngineBufferingEvent(true));
    await h.flush();
    h.now = 10000000;
    await h.controller.pause();
    await h.flush();
    expect(h.state.status, PlaybackStatus.paused);
    expect(h.state.buffering, isFalse);

    h.engine.emit(const EngineBufferingEvent(false));
    await Future<void>.delayed(const Duration(milliseconds: 90));
    await h.flush();
    expect(h.state.status, PlaybackStatus.paused);
    expect(h.clock.playing, isFalse);
    expect(h.clock.position, closeTo(4.0, 0.001));
    expect(h.engine.loads, hasLength(1));
    h.dispose();
  });

  test('安卓缓冲时回报 paused（isPlaying=false）仍按播放中缓冲超时重试', () async {
    final h = _Harness(
      bufferingTimeout: const Duration(milliseconds: 50),
      bufferingRetryDelays: const <Duration>[
        Duration(milliseconds: 20),
        Duration(milliseconds: 20),
        Duration(milliseconds: 20),
      ],
    );
    await h.boot();
    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB],
      index: 0,
    );
    h.engine.emit(const EngineStateEvent('ready', duration: 223));
    h.engine.emit(
      const EngineTimeEvent(position: 4.0, duration: 223, playing: true),
    );
    await h.flush();
    h.engine.emit(const EngineBufferingEvent(true));
    await h.flush();
    h.now = 60000000;
    // 安卓 ExoPlayer 缓冲时 isPlaying=false，会上报 paused；此时缓冲标志仍在。
    h.engine.emit(const EngineStateEvent('paused'));
    await h.flush();
    expect(h.state.status, PlaybackStatus.paused);
    expect(h.state.buffering, isTrue);

    for (var i = 0; i < 80 && h.engine.loads.length < 2; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await h.flush();
    expect(h.engine.loads, hasLength(2));
    expect(h.engine.loads.last.startAt, closeTo(4.0, 0.05));
    h.dispose();
  });
}

class _TestResolver implements CommunityResolver {
  _TestResolver({
    required this.name,
    required this.supports,
    required this.onResolve,
  });

  @override
  String get id => name;

  @override
  final String name;

  @override
  final Set<MusicSource> supports;

  final Future<PlayUrl> Function(Track track) onResolve;

  @override
  Future<PlayUrl> resolve(Track track) => onResolve(track);
}
