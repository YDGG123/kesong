import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/player/data/community_resolvers.dart';
import 'package:kesong/features/player/data/music_catalog.dart';
import 'package:kesong/features/player/data/resolver_health.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/features/player/models/quality_preference.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/plugins/capabilities/plugin_http_transport.dart';
import 'package:kesong/features/plugins/capabilities/plugin_upstream_throttle.dart';

const _flac = PlayUrl(
  url: 'https://cdn.test/m82.flac',
  format: 'flac',
  bitrate: 1662000,
);
const _mp3_320 = PlayUrl(
  url: 'https://cdn.test/m82-320.mp3',
  format: 'mp3',
  bitrate: 320000,
);
const _mp3_128 = PlayUrl(
  url: 'https://cdn.test/m82-128.mp3',
  format: 'mp3',
  bitrate: 128000,
);

PluginHttpResponseData _httpJson(String body, {int status = 200}) {
  return PluginHttpResponseData(
    status: status,
    headers: const <String, String>{'content-type': 'application/json'},
    body: utf8.encode(body),
    setCookies: const <String>[],
  );
}

Track _qqTrack(String ref) => Track(
  id: 'qq:$ref',
  source: MusicSource.qq,
  ref: ref,
  title: '测试歌曲$ref',
  artist: '测试歌手',
  duration: 200,
);

class _FakeResolver
    implements CommunityResolver, PrioritizedResolver, CancellableResolver {
  _FakeResolver(this.id, this.name, this.onResolve, {this.priority = 0});

  @override
  final String id;
  @override
  final String name;
  final Future<PlayUrl> Function(Track track) onResolve;
  @override
  final int priority;

  @override
  Set<MusicSource> get supports => <MusicSource>{MusicSource.qq};

  int calls = 0;
  int cancelCalls = 0;

  @override
  Future<PlayUrl> resolve(Track track) {
    calls++;
    return onResolve(track);
  }

  @override
  void cancelPending() => cancelCalls++;
}

void main() {
  group('M82 账号级 Cookie 风控长冷却（PluginUpstreamThrottle）', () {
    test('cookie异常走 30 分钟长冷却且不抬短退避级数；到期后普通风控仍从 120s 起步', () async {
      var now = DateTime(2026, 12, 24, 12);
      final throttle = PluginUpstreamThrottle(
        clock: () => now,
        sleeper: (_) async {},
        minStartIntervalOverride: Duration.zero,
        burstOverride: 50,
      );
      final uri = Uri.parse('https://api.vkeys.cn/music/tencent/song/link');
      final cooldowns = <Duration>[];

      await throttle.sendGuarded(uri, () async {
        return _httpJson('{"code":110001,"message":"cookie异常：账号被风控无法获取"}');
      }, onCooldownStarted: cooldowns.add);
      expect(cooldowns.single.inMinutes, 1800 ~/ 60);
      expect(cooldowns.single.inSeconds, 1800);
      expect(throttle.cooldownRemaining(uri)!.inSeconds, closeTo(1800, 1));

      // 冷却期内新请求直接快速失败，不再发到上游。
      var upstreamCalls = 0;
      await expectLater(
        throttle.sendGuarded(uri, () async {
          upstreamCalls++;
          return _httpJson('{"code":0}');
        }),
        throwsA(isA<Exception>()),
      );
      expect(upstreamCalls, 0);

      // 推进 31 分钟让 30 分钟冷却自然到期：随后一次普通「系统运行错误」风控应从 120s 起步。
      now = now.add(const Duration(minutes: 31));
      expect(throttle.cooldownRemaining(uri), isNull);
      await throttle.sendGuarded(uri, () async {
        return _httpJson('{"code":500011,"message":"系统运行错误"}');
      }, onCooldownStarted: cooldowns.add);
      expect(
        cooldowns.last.inSeconds,
        120,
        reason: 'cookie 风控未累加 cooldownLevel，普通风控仍从 120s 起步',
      );

      // 再过 3 分钟让 120s 冷却结束，再次 cookie 风控仍固定回 30 分钟长冷却。
      now = now.add(const Duration(minutes: 3));
      await throttle.sendGuarded(uri, () async {
        return _httpJson('{"message":"账号被风控"}');
      }, onCooldownStarted: cooldowns.add);
      expect(cooldowns.last.inSeconds, 1800);
    });

    test('普通 429 与「请求过于频繁」不误判为 cookie 长冷却', () async {
      final throttle = PluginUpstreamThrottle(
        minStartIntervalOverride: Duration.zero,
        burstOverride: 50,
      );
      final uri = Uri.parse('https://api.vkeys.cn/music/tencent/song/link');

      expect(
        PluginUpstreamThrottle.isAccountRiskResponse(
          _httpJson('{"message":"cookie异常"}', status: 429),
        ),
        isFalse,
      );
      expect(
        PluginUpstreamThrottle.isAccountRiskResponse(
          _httpJson('{"message":"请求过于频繁"}'),
        ),
        isFalse,
      );
      expect(
        PluginUpstreamThrottle.isAccountRiskResponse(
          _httpJson('{"code":110001,"message":"cookie异常：账号被风控无法获取"}'),
        ),
        isTrue,
      );

      final r = await throttle.sendGuarded(
        uri,
        () async => _httpJson('{"message":"请求过于频繁"}'),
      );
      expect(r.status, 200);
      final remain = throttle.cooldownRemaining(uri)!.inSeconds;
      expect(remain, closeTo(120, 2));
    });

    test('非策略域名返回 cookie 文案不进入 30 分钟冷却', () async {
      final throttle = PluginUpstreamThrottle();
      final other = Uri.parse('https://cdn.example.com/stream');
      await throttle.sendGuarded(
        other,
        () async => _httpJson('{"message":"cookie异常"}'),
      );
      expect(throttle.cooldownRemaining(other), isNull);
    });
  });

  group('M82 自适应音源优先级（ResolverHealthTracker + MusicCatalog）', () {
    test('preferredHits 累计封顶、成功清失败保留达标数、失败保留达标数', () {
      final t = ResolverHealthTracker(maxPreferredHits: 3);
      t.recordPreferredHit('a');
      t.recordPreferredHit('a');
      expect(t.preferredHitsOf('a'), 2);
      t.recordFailure('a');
      expect(t.failuresOf('a'), 1);
      expect(t.preferredHitsOf('a'), 2);
      t.recordSuccess('a');
      expect(t.failuresOf('a'), 0);
      expect(t.preferredHitsOf('a'), 2);
      t.recordPreferredHit('a');
      t.recordPreferredHit('a');
      t.recordPreferredHit('a');
      expect(t.preferredHitsOf('a'), 3, reason: '超过 maxPreferredHits 后封顶');
      t.reset();
      expect(t.preferredHitsOf('a'), 0);
    });

    test('普通档自动按无损达标排前：第 2 首 waveSize=1 时直接首发抢无损', () async {
      var firstRound = true;
      final r1 = _FakeResolver('built-in-a', '内置甲', (_) async {
        await Future<void>.delayed(const Duration(milliseconds: 60));
        return firstRound ? _mp3_320 : _flac;
      });
      final r2 = _FakeResolver('lx-yuzhou', '宇宙音源', (_) async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        return _flac;
      });
      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[r1, r2],
        resolverWaveSize: 1,
        resolverWaveDelay: const Duration(milliseconds: 40),
      );

      // 第 1 首：首发只有 r1（内置甲，index 靠前），出 320k 不满足无损，补位/波次启动 r2 出 FLAC。
      final first = await catalog.resolve(
        _qqTrack('p1'),
        preference: AudioQualityPreference.lossless,
      );
      expect(first.resolverName, '宇宙音源');
      firstRound = false;

      // 第 2 首：把 r2 单独放回去测 waveSize=1 首发顺序（共享同一 catalog 健康度状态）。
      final catalog2 = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[r1, r2],
        resolverWaveSize: 1,
        resolverWaveDelay: const Duration(seconds: 5),
        resolverHealth: catalog.resolverHealth,
      );
      final r1Before = r1.calls;
      final sw = Stopwatch()..start();
      final second = await catalog2.resolve(
        _qqTrack('p2'),
        preference: AudioQualityPreference.lossless,
      );
      sw.stop();
      expect(second.resolverName, '宇宙音源');
      expect(
        r1.calls,
        r1Before,
        reason: '第 2 首宇宙音源应凭 preferredHits 顶到普通档首位并独占 waveSize=1 首发位，不再先跑内置甲',
      );
      expect(sw.elapsedMilliseconds, lessThan(1500));
    });

    test('手动优先/后置（lxPriority）高于自动达标学习', () async {
      final tracker = ResolverHealthTracker();
      final manualHigh = _FakeResolver(
        'manual',
        '手动优先',
        (_) async => _flac,
        priority: 1,
      );
      final learned = _FakeResolver('learned', '学习优先', (_) async => _flac);
      // 给 learned 预置 5 次达标。
      for (var i = 0; i < 5; i++) {
        tracker.recordSuccess('learned');
        tracker.recordPreferredHit('learned');
      }
      tracker.recordPreferredHit('manual'); // manual 只有 1 次，但手动 priority=1

      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[learned, manualHigh],
        resolverWaveSize: 1,
        resolverWaveDelay: const Duration(seconds: 5),
        resolverHealth: tracker,
      );
      final result = await catalog.resolve(
        _qqTrack('mp'),
        preference: AudioQualityPreference.lossless,
      );
      expect(result.resolverName, '手动优先');
      expect(learned.calls, 0);

      // 手动「后置」（priority=-1）即使有达标记录也排在普通源后面。
      final postposed = _FakeResolver(
        'post',
        '手动后置',
        (_) async => _flac,
        priority: -1,
      );
      final normal = _FakeResolver('normal', '普通', (_) async => _mp3_320);
      for (var i = 0; i < 3; i++) {
        tracker.recordSuccess('post');
        tracker.recordPreferredHit('post');
      }
      final catalog2 = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[postposed, normal],
        resolverWaveSize: 1,
        resolverWaveDelay: const Duration(milliseconds: 50),
        resolverHealth: tracker,
      );
      final r2 = await catalog2.resolve(
        _qqTrack('mp2'),
        preference: AudioQualityPreference.high,
      );
      expect(normal.calls, 1, reason: '手动后置优先级低于普通源');
      expect(postposed.calls, 0, reason: '普通源已出 320K 满足 high 偏好直接胜出，后置源无需再启动');
      expect(r2.url.bitrate, greaterThan(0));
    });

    test('偏好为 high(320K) 时按 320K 达标学习，且 30s 冷却中的源仍排后', () async {
      final tracker = ResolverHealthTracker();
      // a 有 2 次 320K 达标记录但当前处于失败冷却； b 无记录但健康。
      tracker.recordSuccess('a');
      tracker.recordPreferredHit('a');
      tracker.recordSuccess('a');
      tracker.recordPreferredHit('a');
      tracker.recordFailure('a');
      expect(tracker.isCooling('a'), isTrue);

      final a = _FakeResolver('a', '冷却达标源', (_) async => _mp3_320);
      final b = _FakeResolver('b', '健康源', (_) async => _mp3_320);
      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[a, b],
        resolverWaveSize: 1,
        resolverWaveDelay: const Duration(seconds: 5),
        resolverHealth: tracker,
      );
      final res = await catalog.resolve(
        _qqTrack('h1'),
        preference: AudioQualityPreference.high,
      );
      expect(res.resolverName, '健康源');
      expect(a.calls, 0, reason: 'resolverHealth.isCooling 优先级最高，冷却中即使达标多也排后');
    });
  });

  group('M82 竞速窗口空位提前补位', () {
    test('首发脚本快速失败：立即补位启动后续 FLAC 脚本，不等 10s waveDelay', () async {
      final slowHang = Completer<PlayUrl>();
      final r1 = _FakeResolver('r1', '快败甲', (_) async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        throw StateError('no stream');
      });
      final r2 = _FakeResolver('r2', '慢脚本', (_) => slowHang.future);
      final r3 = _FakeResolver('r3', '无损丙', (_) async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return _flac;
      });

      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[r1, r2, r3],
        resolverWaveSize: 2,
        resolverWaveDelay: const Duration(seconds: 10),
      );
      final sw = Stopwatch()..start();
      final result = await catalog.resolve(
        _qqTrack('w1'),
        preference: AudioQualityPreference.lossless,
      );
      sw.stop();
      expect(result.url.bitrate, 1662000);
      expect(r3.calls, 1);
      expect(
        sw.elapsedMilliseconds,
        lessThan(2000),
        reason: 'r1 在 30ms 失败空出脚本位后应立即补位启动 r3，不该等满 10s waveDelay',
      );
      if (!slowHang.isCompleted) slowHang.complete(_mp3_128);
    });

    test('首发只出 128K 不满足无损：立即补位抢无损', () async {
      final slowHang = Completer<PlayUrl>();
      final r1 = _FakeResolver('r1', '低品甲', (_) async => _mp3_128);
      final r2 = _FakeResolver('r2', '慢脚本', (_) => slowHang.future);
      final r3 = _FakeResolver('r3', '无损乙', (_) async => _flac);

      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[r1, r2, r3],
        resolverWaveSize: 2,
        resolverWaveDelay: const Duration(seconds: 10),
      );
      final sw = Stopwatch()..start();
      final result = await catalog.resolve(
        _qqTrack('w2'),
        preference: AudioQualityPreference.lossless,
      );
      sw.stop();
      expect(result.url.bitrate, 1662000);
      expect(r3.calls, 1);
      expect(sw.elapsedMilliseconds, lessThan(2000));
      if (!slowHang.isCompleted) slowHang.complete(_mp3_128);
    });

    test('首发全部挂起：waveDelay 到点仍兜底放行剩余脚本', () async {
      final never = Completer<PlayUrl>();
      final r1 = _FakeResolver('s1', '挂起1', (_) => never.future);
      final r2 = _FakeResolver('s2', '挂起2', (_) => never.future);
      final r3 = _FakeResolver('s3', '兜底3', (_) async {
        await Future<void>.delayed(const Duration(milliseconds: 40));
        return _flac;
      });
      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[r1, r2, r3],
        resolverWaveSize: 2,
        resolverWaveDelay: const Duration(milliseconds: 150),
        raceTimeout: const Duration(seconds: 3),
      );
      final sw = Stopwatch()..start();
      final result = await catalog.resolve(
        _qqTrack('w3'),
        preference: AudioQualityPreference.lossless,
      );
      sw.stop();
      expect(result.url.bitrate, 1662000);
      expect(r3.calls, 1);
      expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(120));
      expect(sw.elapsedMilliseconds, lessThan(2500));
      if (!never.isCompleted) never.complete(_mp3_128);
    });
  });

  group('M82 iOS 预加载状态机源码防回归', () {
    test('初始 preroll 置标志位、回调校验当前 standby 且收敛改静音倍速追赶', () {
      final source = File('ios/Runner/KesongPlayerCore.swift')
          .readAsStringSync();
      final seekStart = source.indexOf('private func seekStandbyForPreroll');
      expect(seekStart, greaterThan(0));
      final seekBody = source.substring(seekStart, seekStart + 900);
      expect(
        seekBody,
        contains('preloadStartedPreroll = true'),
        reason: '缺少该赋值会导致每个 tick 都重新 seek 打断上一次 seek，预加载必超时',
      );
      expect(
        seekBody,
        contains('guard self.preloadPlayer === standby else { return }'),
      );
      expect(source, isNot(contains('if diff > 0.12 {')));
      expect(source, isNot(contains('if diff > 0.035 {')));
      expect(
        source,
        contains('let factor = min(1.3, max(0.7, 1.0 - signedDiff * 0.6))'),
      );
    });
  });
}
