import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/core/diagnostics/kesong_log.dart';
import 'package:kesong/core/storage/key_value_store.dart' as kv;
import 'package:kesong/features/player/engine/playback_clock.dart';
import 'package:kesong/features/player/engine/player_engine.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/player/player_controller.dart';
import 'package:flutter/services.dart';

import 'support/fakes.dart';

class _SeekHarness {
  _SeekHarness({kv.MemoryKeyValueStore? store})
    : store = store ?? kv.MemoryKeyValueStore(),
      engine = FakePlayerEngine() {
    clock = PlaybackClock(nowMicros: () => now);
    container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(this.store),
        playbackClockProvider.overrideWithValue(clock),
        playbackRetryDelayProvider.overrideWithValue(Duration.zero),
        playerEngineProvider.overrideWithValue(engine),
        musicCatalogProvider.overrideWithValue(
          buildTestCatalog(
            kugou: FakeKugouClient(),
            qq: FakeSourceClient(MusicSource.qq),
            kuwo: FakeSourceClient(MusicSource.kuwo),
          ),
        ),
      ],
    );
  }

  final kv.MemoryKeyValueStore store;
  final FakePlayerEngine engine;
  late final PlaybackClock clock;
  late final ProviderContainer container;
  int now = 0;

  PlayerController get controller =>
      container.read(playerControllerProvider.notifier);
  PlayerState get state => container.read(playerControllerProvider);

  Future<void> bootAndPlay() async {
    controller;
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    await controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB],
      index: 0,
    );
  }

  void dispose() => container.dispose();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    // PlayerController 内部会写剪贴板/持久化等平台通道时用 mock 兜底。
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => '/tmp/kesong-m84-test',
    );
  });

  group('PlayerSeekOutcome.fromMap', () {
    test('正常解析原生落点回执', () {
      final o = PlayerSeekOutcome.fromMap(<Object?, Object?>{
        'target': 80,
        'position': 79.95,
        'finished': true,
        'elapsedMs': 312,
      });
      expect(o.target, 80);
      expect(o.position, 79.95);
      expect(o.finished, isTrue);
      expect(o.elapsedMs, 312);
    });

    test('字段缺失/类型异常时回退到 target 并容错 finished 缺省', () {
      final o = PlayerSeekOutcome.fromMap(<Object?, Object?>{
        'target': 50.0,
        'position': 'bad',
        'elapsedMs': 'bad',
      });
      expect(o.position, 50.0);
      expect(o.finished, isTrue);
      expect(o.elapsedMs, 0);
    });
  });

  group('进度定位 seek 鲁棒性与可观测日志', () {
    test('正常 seek：立即拨本地时钟，原生落点一致后不回拨也不刷 warn', () async {
      final h = _SeekHarness();
      await h.bootAndPlay();
      final beforeSeq = KesongLog.instance.entries.length;

      await h.controller.seek(80);
      expect(h.engine.seeks, <double>[80]);
      expect(h.clock.position, closeTo(80, 0.001));

      final logs = KesongLog.instance.entries.skip(beforeSeq).toList();
      expect(logs.where((e) => e.event == 'playback.seek.start'), hasLength(1));
      expect(logs.where((e) => e.event == 'playback.seek.ok'), hasLength(1));
      expect(logs.where((e) => e.event == 'playback.seek.drift'), isEmpty);
      h.dispose();
    });

    test('流不支持 Range 导致原生退回 0 重播：回写真实位置并记 warn 诊断日志', () async {
      final h = _SeekHarness();
      await h.bootAndPlay();
      h.engine.onSeekOutcome = (target) => PlayerSeekOutcome(
        target: target,
        position: 0.15,
        finished: false,
        elapsedMs: 640,
      );
      final beforeSeq = KesongLog.instance.entries.length;

      await h.controller.seek(80);
      expect(h.clock.position, closeTo(0.15, 0.001));

      final logs = KesongLog.instance.entries.skip(beforeSeq).toList();
      final drifts = logs
          .where((e) => e.event == 'playback.seek.drift')
          .toList();
      expect(drifts, hasLength(1));
      expect(drifts.single.level, KesongLogLevel.warn);
      expect((drifts.single.fields['target'] as num).toDouble(), 80);
      expect((drifts.single.fields['actual'] as num).toDouble(), 0.15);
      expect(
        (drifts.single.fields['driftSec'] as num).toDouble(),
        closeTo(79.85, 0.01),
      );
      h.dispose();
    });

    test('落点微差在容差内（<1.5s）按正常完成处理，不误报 drift', () async {
      final h = _SeekHarness();
      await h.bootAndPlay();
      h.engine.onSeekOutcome = (target) => PlayerSeekOutcome(
        target: target,
        position: target - 0.08,
        finished: true,
        elapsedMs: 120,
      );
      final beforeSeq = KesongLog.instance.entries.length;

      await h.controller.seek(120);
      expect(h.clock.position, closeTo(120, 0.001));
      final logs = KesongLog.instance.entries.skip(beforeSeq).toList();
      expect(logs.where((e) => e.event == 'playback.seek.drift'), isEmpty);
      expect(logs.where((e) => e.event == 'playback.seek.ok'), hasLength(1));
      h.dispose();
    });

    test('idle 断点恢复态 seek 只更新待播起点不调用原生', () async {
      final first = _SeekHarness();
      await first.bootAndPlay();
      await first.controller.seek(42);
      await first.controller.toggle();
      final savedStore = first.store;
      first.dispose();

      final second = _SeekHarness(store: savedStore);
      second.controller;
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(second.state.status, PlaybackStatus.idle);

      await second.controller.seek(50);
      expect(second.engine.seeks, isEmpty);
      expect(second.clock.position, closeTo(50, 0.001));
      second.dispose();
    });
  });

  group('iOS 原生 seek 与预加载状态机源码防回归', () {
    late String swift;

    setUpAll(() {
      swift = File('ios/Runner/KesongPlayerCore.swift').readAsStringSync();
    });

    test('seek 期间屏蔽 timeObserver 旧位置推流，防止进度条弹回旧位置', () {
      expect(swift, contains('if active && !self.mainSeekInFlight'));
      expect(swift, contains('mainSeekInFlight = true'));
      expect(swift, contains('self.mainSeekInFlight = false'));
    });

    test('后台仅在临近结尾补发一次进度事件触发预取（iOS/Android 阈值 30 秒）', () {
      expect(swift, contains('private let prefetchLeadSeconds: Double = 30.0'));
      expect(
        swift,
        contains(
          '!active && !self.mainSeekInFlight && playing && !self.prefetchHintSent',
        ),
      );
      final kotlin = File(
        'android/app/src/main/kotlin/com/yd/kesong/music/KesongPlayerCore.kt',
      ).readAsStringSync();
      expect(kotlin, contains('private val prefetchLeadSeconds = 30.0'));
      expect(kotlin, contains('playing && !prefetchHintSent && total > 0'));
      expect(swift, contains('prefetchHintSent = false'));
      expect(kotlin, contains('prefetchHintSent = false'));
    });

    test('连续快速 seek 用 generation 丢弃过期回调且不污染新进度', () {
      expect(swift, contains('mainSeekGeneration += 1'));
      expect(swift, contains('guard generation == self.mainSeekGeneration'));
      expect(swift, contains('"finished": finished'));
      expect(swift, contains('toleranceBefore: CMTime(seconds: 0.05'));
    });

    test('iOS 打断不手动 pause 以保留后台通知，结束时按 shouldResume 原生续播', () {
      // 根因：打断时手动 pause 会让进程被挂起，ended 通知拖到回前台才到；
      // 不手动 pause 后 ended 能及时送达，再由原生激活会话续播。
      expect(swift, contains('private var wantsPlayback = false'));
      expect(swift, contains('private var interruptionShouldResume = false'));
      expect(
        swift,
        contains(
          'let wasPlaying = self.wantsPlayback || (self.player?.rate ?? 0) > 0',
        ),
      );
      expect(
        swift,
        contains(
          'let shouldResumeNow = self.interruptionShouldResume && shouldResume && self.wantsPlayback',
        ),
      );
      expect(swift, contains('if player.rate <= 0 {'));
      expect(swift, contains('self.activateSession()'));
      expect(swift, contains('player.play()'));
      expect(swift, contains('"resumed": resumed'));
      expect(swift, contains('self.sendState("playing")'));
      // 用户主动暂停/切歌/停止时清掉待恢复意图，结束时不把已暂停的播放拉起来。
      expect(swift, contains('self.interruptionShouldResume = false'));
      expect(swift, isNot(contains('self.player?.pause()')));
      // 不再用混音静音引擎保活。
      expect(swift, isNot(contains('AVAudioSourceNode')));
      expect(swift, isNot(contains('AVAudioEngine')));
      expect(swift, isNot(contains('mixWithOthers')));
      expect(swift, isNot(contains('keepAlive')));
      expect(swift, isNot(contains('isOtherAudioPlaying')));
    });

    test('跨源预加载采用静音倍速追赶而非高频零容差 seek', () {
      expect(swift, contains('let signedDiff = subPos - mainPos'));
      expect(
        swift,
        contains('let factor = min(1.3, max(0.7, 1.0 - signedDiff * 0.6))'),
      );
      expect(swift, contains('standby.playImmediately(atRate: targetRate)'));
      expect(swift, contains('if absDiff > 0.06 {'));
      expect(
        swift,
        contains('bufferedAheadSeconds(item: item, at: subPos) >= 0.5'),
      );
      // 旧的 0.3s 节流反复 seek 已移除，大偏差兜底至少间隔 1.5s。
      expect(swift, isNot(contains('preloadLastRealignAt) >= 0.3')));
      expect(swift, contains('preloadLastRealignAt) >= 1.5'));
      expect(
        swift,
        contains('seekStandbyForPreroll(standby, to: mainPos + 0.2)'),
      );
    });
  });
}
