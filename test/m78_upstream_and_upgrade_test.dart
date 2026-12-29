import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/core/diagnostics/kesong_log.dart';
import 'package:kesong/features/player/data/community_resolvers.dart';
import 'package:kesong/features/player/data/music_catalog.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/features/player/models/quality_preference.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/plugins/capabilities/host_bridge.dart';
import 'package:kesong/features/plugins/capabilities/plugin_http_transport.dart';
import 'package:kesong/features/plugins/capabilities/plugin_source_adapter.dart';
import 'package:kesong/features/plugins/capabilities/plugin_upstream_throttle.dart';
import 'package:kesong/features/plugins/lx/lx_network_guard.dart';
import 'package:kesong/features/plugins/models/plugin_error.dart';
import 'package:kesong/features/plugins/models/plugin_manifest.dart';
import 'package:kesong/features/plugins/runtime/fake_plugin_runtime.dart';
import 'package:kesong/features/plugins/runtime/plugin_runtime.dart';

import 'support/plugin_test_support.dart';

const _kVkeysBase = 'https://api.vkeys.cn/music/tencent/song/link';

const _flac = PlayUrl(
  url: 'https://cdn.test/m78.flac',
  format: 'flac',
  bitrate: 1662000,
);
const _mp3_320 = PlayUrl(
  url: 'https://cdn.test/m78-320.mp3',
  format: 'mp3',
  bitrate: 320000,
);

Track _qqTrack(String ref) => Track(
  id: 'qq:$ref',
  source: MusicSource.qq,
  title: '测试曲',
  artist: '歌手',
  ref: ref,
  duration: 200,
);

PluginHttpResponseData _httpJson(
  String body, {
  int status = 200,
  Map<String, String> headers = const <String, String>{
    'content-type': 'application/json',
  },
}) {
  return PluginHttpResponseData(
    status: status,
    headers: headers,
    body: utf8.encode(body),
    setCookies: const <String>[],
  );
}

class _RecordedReq {
  _RecordedReq(this.method, this.url, this.body);
  final String method;
  final Uri url;
  final List<int>? body;
}

class _MockTransport implements PluginHttpTransport {
  _MockTransport(this.handler);
  final Future<PluginHttpResponseData> Function(_RecordedReq req) handler;
  final List<_RecordedReq> requests = <_RecordedReq>[];

  @override
  Future<PluginHttpResponseData> send({
    required String method,
    required Uri url,
    required Map<String, String> headers,
    Uint8List? body,
    required Duration timeout,
    required int maxBytes,
  }) {
    final req = _RecordedReq(method, url, body);
    requests.add(req);
    return handler(req);
  }
}

HostBridge _buildBridge(
  _MockTransport transport, {
  required bool isLx,
  required PluginUpstreamThrottle throttle,
}) {
  final manifestMap = sampleManifestMap(
    id: isLx ? 'lx-m78' : 'plugin-m78',
    permissions: <String>['net'],
    hosts: <String>['api.vkeys.cn'],
  );
  if (isLx) {
    manifestMap['kind'] = 'lx-script';
    manifestMap['hosts'] = <String>['*'];
  }
  final manifest = PluginManifest.parse(manifestMap);
  return HostBridge(
    manifest: manifest,
    appVersion: '1.0.7',
    platform: 'ios',
    osVersion: '16.4',
    language: 'zh-Hans',
    deviceId: 'm78-test',
    transport: transport,
    upstreamThrottle: throttle,
    lxNetworkGuard: LxNetworkGuard(
      resolver: (_) async => <InternetAddress>[
        InternetAddress('93.184.216.34'),
      ],
    ),
    onStorageWrite: (_, _, _) {},
    onCookiesChanged: (_) {},
    onLog: (_, _) {},
    onToast: (_) {},
  );
}

PluginCommunityResolver _pluginCommunityResolver(
  String pluginId, {
  PluginUpstreamThrottle? upstreamThrottle,
  bool Function()? upstreamCooldownProbe,
}) {
  final manifest = PluginManifest.parse(sampleManifestMap(id: pluginId));
  final registration = RegisteredSource(
    id: manifest.sources.single.id,
    capabilities: <String, RegisteredCapability>{
      'playback.audio@1': RegisteredCapability(
        methods: const <String>{'getAudioSource'},
        constants: const <String, Object?>{'foreignSongs': true},
      ),
    },
  );
  return PluginCommunityResolver(
    pluginId: pluginId,
    pluginName: manifest.name,
    manifest: manifest,
    declaration: manifest.sources.single,
    registration: registration,
    runtime: FakePluginRuntime(),
    upstreamThrottle: upstreamThrottle,
    upstreamCooldownProbe: upstreamCooldownProbe,
  );
}

class _CatalogFakeResolver
    implements
        CommunityResolver,
        PrioritizedResolver,
        QualityCappedResolver,
        CancellableResolver {
  _CatalogFakeResolver(this.id, this.name, this.onResolve, {this.priority = 0});

  @override
  final String id;
  @override
  final String name;
  final Future<PlayUrl> Function(Track track) onResolve;
  @override
  final int? maxQualityRank = 3;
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
  void cancelPending() {
    cancelCalls++;
  }
}

class _CoolingAwareResolver extends _CatalogFakeResolver
    implements UpstreamCooldownAwareResolver {
  _CoolingAwareResolver(
    super.id,
    super.name,
    super.onResolve, {
    super.priority,
    this.cooling = false,
  });

  final bool cooling;

  @override
  bool get isUpstreamCoolingDown => cooling;
}

void main() {
  group('M78 vkeys 在途合并与串行限流（PluginUpstreamThrottle）', () {
    test('相同 dedupKey 并发 5 个请求只发 1 次，全部拿到结果；结束后新请求重新发', () async {
      final throttle = PluginUpstreamThrottle(
        minStartIntervalOverride: Duration.zero,
      );
      final uri = Uri.parse('$_kVkeysBase?id=1001&type=flac');
      var sent = 0;
      final gate = Completer<PluginHttpResponseData>();

      Future<PluginHttpResponseData> run() => throttle.sendGuarded(uri, () {
        sent++;
        return gate.future;
      }, dedupKey: 'GET $uri');

      final futures = List<Future<PluginHttpResponseData>>.generate(
        5,
        (_) => run(),
      );
      await Future<void>.delayed(Duration.zero);
      expect(sent, 1, reason: '在途合并窗口内同参数请求只能真正发出一次');

      gate.complete(_httpJson('{"code":0,"data":{"url":"a.flac"}}'));
      final results = await Future.wait(futures);
      expect(results, hasLength(5));
      for (final r in results) {
        expect(utf8.decode(r.body), contains('a.flac'));
      }

      // 合并槽释放后再次请求要重新发（不做 TTL 长期缓存，避免跨歌缓存错误）。
      final second = await throttle.sendGuarded(uri, () async {
        sent++;
        return _httpJson('{"code":0}');
      }, dedupKey: 'GET $uri');
      expect(second.status, 200);
      expect(sent, 2);
    });

    test('不同 dedupKey（不同音质参数）绝不合并，且串行单发、相邻启动间隔满足 minStartInterval', () async {
      final throttle = PluginUpstreamThrottle(
        maxConcurrentOverride: 1,
        burstOverride: 1,
        minStartIntervalOverride: const Duration(milliseconds: 120),
        maxAcquireWait: const Duration(seconds: 30),
      );
      final keys = <String>[];
      final startTimes = <int>[];
      var active = 0;
      var maxActive = 0;

      Future<PluginHttpResponseData> fire(String key) {
        final uri = Uri.parse('https://api.vkeys.cn/url?quality=$key');
        return throttle.sendGuarded(uri, () async {
          keys.add(key);
          startTimes.add(DateTime.now().millisecondsSinceEpoch);
          active++;
          if (active > maxActive) maxActive = active;
          try {
            // 上游耗时（80ms）小于最小启动间隔（120ms），确保间隔约束来自节流器本身。
            await Future<void>.delayed(const Duration(milliseconds: 80));
            return _httpJson(
              '{"code":0,"data":{"url":"https://cdn/$key.flac"}}',
            );
          } finally {
            active--;
          }
        }, dedupKey: 'GET $uri');
      }

      final results = await Future.wait(<Future<PluginHttpResponseData>>[
        fire('k1'),
        fire('k2'),
        fire('k3'),
      ]);
      for (final r in results) {
        expect(r.status, 200);
      }
      expect(keys, hasLength(3));
      expect(Set<String>.from(keys), <String>{'k1', 'k2', 'k3'});
      expect(startTimes, hasLength(3));
      expect(maxActive, 1);
      expect(startTimes[1] - startTimes[0], greaterThanOrEqualTo(100));
      expect(startTimes[2] - startTimes[1], greaterThanOrEqualTo(100));
    });

    test('生产默认 vkeys 策略的 minStartInterval 为 400ms', () async {
      final throttle = PluginUpstreamThrottle();
      final t0 = DateTime.now();
      final sentAt = <DateTime>[];
      final u1 = Uri.parse('$_kVkeysBase?id=901');
      final u2 = Uri.parse('$_kVkeysBase?id=902');
      await Future.wait(<Future<PluginHttpResponseData>>[
        throttle.sendGuarded(u1, () async {
          sentAt.add(DateTime.now());
          return _httpJson('{"code":0}');
        }),
        throttle.sendGuarded(u2, () async {
          sentAt.add(DateTime.now());
          return _httpJson('{"code":0}');
        }),
      ]);
      expect(sentAt, hasLength(2));
      expect(sentAt[0].difference(t0).inMilliseconds, lessThan(500));
      expect(
        sentAt[1].difference(sentAt[0]) >= const Duration(milliseconds: 380),
        isTrue,
        reason: '默认 400ms 最小启动间隔应生效（允许少量计时抖动）',
      );
    });

    test('不传 dedupKey（探测）与非策略域名都不参与合并', () async {
      final throttle = PluginUpstreamThrottle(
        maxConcurrentOverride: 3,
        burstOverride: 6,
        minStartIntervalOverride: Duration.zero,
      );
      final vkeysUri = Uri.parse('$_kVkeysBase?id=1');
      var vkeysSent = 0;
      final gate = Completer<PluginHttpResponseData>();
      Future<PluginHttpResponseData> probe() =>
          throttle.sendGuarded(vkeysUri, () {
            vkeysSent++;
            return gate.future;
          });
      final p1 = probe();
      final p2 = probe();
      await Future<void>.delayed(Duration.zero);
      expect(vkeysSent, 2, reason: '探测请求不传 dedupKey 时不合并');
      gate.complete(_httpJson('{"code":0}'));
      await Future.wait(<Future<PluginHttpResponseData>>[p1, p2]);

      final otherUri = Uri.parse('https://other-host.test/link?id=1');
      var otherSent = 0;
      final otherGate = Completer<PluginHttpResponseData>();
      Future<PluginHttpResponseData> other() =>
          throttle.sendGuarded(otherUri, () {
            otherSent++;
            return otherGate.future;
          }, dedupKey: 'same');
      final o1 = other();
      final o2 = other();
      await Future<void>.delayed(Duration.zero);
      expect(otherSent, 2, reason: '非策略域名即使有 dedupKey 也不合并');
      otherGate.complete(_httpJson('{"ok":true}'));
      await Future.wait(<Future<PluginHttpResponseData>>[o1, o2]);
    });

    test('合并请求返回风控：只回调一次 onCooldownStarted、只升一级冷却、follower 拿到同一结果', () async {
      final throttle = PluginUpstreamThrottle(
        minStartIntervalOverride: Duration.zero,
      );
      final uri = Uri.parse(_kVkeysBase);
      var notified = 0;
      var sent = 0;
      const riskBody = '{"code":110001,"message":"cookie异常：账号被风控无法获取"}';

      Future<PluginHttpResponseData> call(int id) => throttle.sendGuarded(
        uri,
        () async {
          sent++;
          await Future<void>.delayed(const Duration(milliseconds: 30));
          return _httpJson(riskBody);
        },
        onCooldownStarted: (_) => notified++,
        dedupKey: 'GET $uri',
      );

      final list = await Future.wait(<Future<PluginHttpResponseData>>[
        call(1),
        call(2),
        call(3),
      ]);
      expect(sent, 1);
      expect(notified, 1, reason: '合并请求的风控冷却回调只能触发一次');
      for (final r in list) {
        expect(utf8.decode(r.body), riskBody);
      }
      expect(
        throttle.cooldownRemaining(uri)!.inSeconds,
        closeTo(1800, 1),
        reason: 'M82 起 cookie异常属账号级凭据风控，走 30 分钟长冷却而非 120s 短退避',
      );

      // 冷却生效后再请求快速失败且不再发到上游。
      await expectLater(
        throttle.sendGuarded(uri, () async {
          sent++;
          return _httpJson('{"code":0}');
        }, dedupKey: 'GET $uri'),
        throwsA(
          isA<PluginException>().having(
            (e) => e.message,
            'message',
            contains(kUpstreamCooldownErrorPrefix),
          ),
        ),
      );
      expect(sent, 1);
    });

    test('合并领头请求抛异常：所有 follower 收到同一异常，且合并槽释放后后续请求可恢复', () async {
      final throttle = PluginUpstreamThrottle(
        minStartIntervalOverride: Duration.zero,
      );
      final uri = Uri.parse(_kVkeysBase);
      var calls = 0;
      Future<PluginHttpResponseData> run() =>
          throttle.sendGuarded(uri, () async {
            calls++;
            await Future<void>.delayed(const Duration(milliseconds: 20));
            throw StateError('network boom');
          }, dedupKey: 'GET $uri');

      final results = await Future.wait(<Future<Object?>>[
        run().then<Object?>((v) => v, onError: (Object e) => e),
        run().then<Object?>((v) => v, onError: (Object e) => e),
      ]);
      expect(calls, 1);
      expect(results[0], isA<StateError>());
      expect(results[1], isA<StateError>());

      // 异常清理 _inFlight 后，下一次新请求可以正常发出成功。
      final ok = await throttle.sendGuarded(uri, () async {
        calls++;
        return _httpJson('{"code":0}');
      }, dedupKey: 'GET $uri');
      expect(ok.status, 200);
      expect(calls, 2);
    });

    test('默认串行下首请求长期占槽时，后续不同请求在 maxAcquireWait 超时快速失败且不多发', () async {
      var now = DateTime(2026, 12, 24, 3);
      final throttle = PluginUpstreamThrottle(
        clock: () => now,
        sleeper: (d) async {
          await Future<void>.delayed(Duration.zero);
          now = now.add(d);
        },
        maxAcquireWait: const Duration(milliseconds: 600),
      );
      final uri1 = Uri.parse('$_kVkeysBase?id=1');
      final uri2 = Uri.parse('$_kVkeysBase?id=2');
      final stuck = Completer<PluginHttpResponseData>();
      var secondSent = false;

      final first = throttle.sendGuarded(uri1, () => stuck.future);
      await Future<void>.delayed(Duration.zero);
      final second = expectLater(
        throttle.sendGuarded(uri2, () async {
          secondSent = true;
          return _httpJson('{"code":0}');
        }),
        throwsA(
          isA<PluginException>().having(
            (e) => e.message,
            'message',
            kUpstreamRateLimitError,
          ),
        ),
      );
      await second;
      expect(secondSent, isFalse);
      stuck.complete(_httpJson('{"code":0}'));
      await first;
    });
  });

  group('M78 HostBridge 真实网络出口在途合并', () {
    test('普通插件 net.fetch：并发相同 vkeys URL 只打一次网络；不同音质参数分开打', () async {
      final transport = _MockTransport((req) async {
        await Future<void>.delayed(const Duration(milliseconds: 60));
        return _httpJson(
          '{"code":0,"url":"${req.url.queryParameters['type']}"}',
        );
      });
      final bridge = _buildBridge(
        transport,
        isLx: false,
        throttle: PluginUpstreamThrottle(
          minStartIntervalOverride: Duration.zero,
        ),
      );

      final r1 = bridge.handle(
        const HostRequest(
          id: 1,
          name: 'net.fetch',
          args: <Object?>['$_kVkeysBase?id=1&type=flac'],
        ),
      );
      final r2 = bridge.handle(
        const HostRequest(
          id: 2,
          name: 'net.fetch',
          args: <Object?>['$_kVkeysBase?id=1&type=flac'],
        ),
      );
      await Future.wait(<Future<Object?>>[r1, r2]);
      expect(transport.requests, hasLength(1));

      // 音质参数不同（flac vs 320k）必须各自发出，绝不串用链接。
      await bridge.handle(
        const HostRequest(
          id: 3,
          name: 'net.fetch',
          args: <Object?>['$_kVkeysBase?id=1&type=320k'],
        ),
      );
      expect(transport.requests, hasLength(2));

      // POST body 不同也不合并。
      final b1 = bridge.handle(
        const HostRequest(
          id: 4,
          name: 'net.fetch',
          args: <Object?>[
            _kVkeysBase,
            <String, Object?>{'method': 'POST', 'body': 'id=111'},
          ],
        ),
      );
      final b2 = bridge.handle(
        const HostRequest(
          id: 5,
          name: 'net.fetch',
          args: <Object?>[
            _kVkeysBase,
            <String, Object?>{'method': 'POST', 'body': 'id=222'},
          ],
        ),
      );
      await Future.wait(<Future<Object?>>[b1, b2]);
      expect(transport.requests, hasLength(4));
    });

    test('洛雪 lx.fetch：并发相同 vkeys URL 共享一次请求，两边都拿到正常响应', () async {
      final transport = _MockTransport((req) async {
        await Future<void>.delayed(const Duration(milliseconds: 60));
        return _httpJson('{"code":0,"from":"lx"}');
      });
      final bridge = _buildBridge(
        transport,
        isLx: true,
        throttle: PluginUpstreamThrottle(
          minStartIntervalOverride: Duration.zero,
        ),
      );

      final results = await Future.wait(<Future<Object?>>[
        bridge.handle(
          const HostRequest(
            id: 11,
            name: 'lx.fetch',
            args: <Object?>[
              '$_kVkeysBase?id=777&type=flac',
              <String, Object?>{'timeout': 5000},
            ],
          ),
        ),
        bridge.handle(
          const HostRequest(
            id: 12,
            name: 'lx.fetch',
            args: <Object?>[
              '$_kVkeysBase?id=777&type=flac',
              <String, Object?>{'timeout': 5000},
            ],
          ),
        ),
      ]);
      expect(transport.requests, hasLength(1));
      for (final raw in results) {
        final map = raw! as Map<String, Object?>;
        expect(map['ok'], isTrue);
        expect(utf8.decode(map['body']! as List<int>), contains('"from":"lx"'));
      }
    });
  });

  group('M78 冷却中的补源跳过与 PluginCommunityResolver 冷却感知', () {
    test('内置 QQ 补源双上游都在冷却才跳过，单边冷却继续走另一边；洛雪混合脚本不误杀', () async {
      final throttle = PluginUpstreamThrottle(
        minStartIntervalOverride: Duration.zero,
      );
      final builtIn = _pluginCommunityResolver(
        'kesong-qqbackup',
        upstreamThrottle: throttle,
      );
      final lxScript = _pluginCommunityResolver(
        'lx-shiguang',
        upstreamThrottle: throttle,
      );
      expect(builtIn.isUpstreamCoolingDown, isFalse);

      final cyapi = Uri.parse('https://cyapi.top/API/qq_music.php');
      final xunhuisi = Uri.parse(
        'https://api.xunhuisi.store/API/QQMusic/Song.php',
      );
      await throttle.sendGuarded(
        cyapi,
        () async => _httpJson('rate limited', status: 429),
      );
      expect(
        builtIn.isUpstreamCoolingDown,
        isFalse,
        reason: '只有 cyapi 冷却时仍可由插件回退巡回寺，不能整路跳过',
      );
      await throttle.sendGuarded(
        xunhuisi,
        () async => _httpJson('rate limited', status: 429),
      );
      expect(builtIn.isUpstreamCoolingDown, isTrue);
      expect(
        lxScript.isUpstreamCoolingDown,
        isFalse,
        reason: '洛雪脚本除 vkeys 外还有其他后端，不能整脚本跳过',
      );

      final cool = throttle.cooldownRemaining(cyapi)!;
      expect(cool.inSeconds, greaterThan(0));
    });

    test('isUpstreamCoolingDown 支持注入探针', () {
      var cooling = true;
      final r = _pluginCommunityResolver(
        'lx-any',
        upstreamCooldownProbe: () => cooling,
      );
      expect(r.isUpstreamCoolingDown, isTrue);
      cooling = false;
      expect(r.isUpstreamCoolingDown, isFalse);
    });

    test(
      '首轮竞速跳过冷却中的 vkeys（0 次调用、不占 wave 名额）并写 resolve.cooldown_skip 日志',
      () async {
        final before = KesongLog.instance.entries.length;
        final vkeys = _CoolingAwareResolver(
          'plugin:kesong-vkeys:qq',
          'vkeys',
          (_) async => throw StateError('should not be called'),
          priority: 10,
          cooling: true,
        );
        final lx2 = _CatalogFakeResolver('lx:yuzhou', '宇宙音源·QQ音乐', (_) async {
          await Future<void>.delayed(const Duration(milliseconds: 40));
          return _flac;
        }, priority: 5);
        final lx3 = _CatalogFakeResolver(
          'lx:shiguang',
          '拾光音源·QQ音乐',
          (_) async => _mp3_320,
          priority: 1,
        );

        final catalog = MusicCatalog(
          clients: const <MusicSource, MusicSourceClient>{},
          resolvers: <CommunityResolver>[vkeys, lx2, lx3],
          resolverWaveSize: 2,
          resolverWaveDelay: const Duration(seconds: 10),
        );
        final sw = Stopwatch()..start();
        final result = await catalog.resolve(
          _qqTrack('cool-1'),
          preference: AudioQualityPreference.lossless,
        );
        sw.stop();

        expect(result.url.bitrate, 1662000);
        expect(vkeys.calls, 0, reason: '冷却中的补源不能被调用');
        expect(lx2.calls, 1, reason: 'vkeys 不占首发 wave 名额，宇宙音源应第 1 波立即启动');
        expect(
          sw.elapsedMilliseconds,
          lessThan(5000),
          reason: '健康 FLAC 40ms 内即可胜出，不该被补发计时器卡住',
        );

        final logs = KesongLog.instance.entries.sublist(before);
        final skipLogs = logs.where((e) => e.event == 'resolve.cooldown_skip');
        expect(skipLogs, isNotEmpty);
        expect(skipLogs.first.fields.toString(), contains('vkeys'));
      },
    );

    test('对照：补源未冷却时正常参与首轮取流', () async {
      final vkeys = _CoolingAwareResolver(
        'plugin:kesong-vkeys:qq',
        'vkeys',
        (_) async => _flac,
        priority: 10,
        cooling: false,
      );
      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[vkeys],
      );
      final result = await catalog.resolve(
        _qqTrack('cool-ctrl'),
        preference: AudioQualityPreference.lossless,
      );
      expect(result.url.bitrate, 1662000);
      expect(vkeys.calls, 1);
    });

    test('后台同源补无损 resolveLosslessFromAlternatives 同样跳过冷却补源', () async {
      final coolingVkeys = _CoolingAwareResolver(
        'plugin:kesong-vkeys:qq',
        'vkeys',
        (_) async => throw StateError('cooling'),
        cooling: true,
      );
      final yuzhou = _CatalogFakeResolver('lx:yuzhou', '宇宙音源·QQ音乐', (_) async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return _flac;
      });
      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[coolingVkeys, yuzhou],
      );
      final found = await catalog.resolveLosslessFromAlternatives(
        _qqTrack('bg-1'),
        maxAlternativeSources: 0,
        budget: const Duration(seconds: 4),
      );
      expect(found, isNotNull);
      expect(found!.url.bitrate, 1662000);
      expect(coolingVkeys.calls, 0);
      expect(yuzhou.calls, 1);
    });
  });

  group('M78 竞速收尾日志区分 cancelled 与 unstarted', () {
    test('分出胜负时：已启动慢候选进 cancelled，未启动候选进 unstarted 且不触发取消', () async {
      final before = KesongLog.instance.entries.length;
      final slowCompleter = Completer<PlayUrl>();
      final r1 = _CatalogFakeResolver('a', '快脚本', (_) async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        return _flac;
      });
      final r2 = _CatalogFakeResolver('b', '慢脚本', (_) => slowCompleter.future);
      final r3 = _CatalogFakeResolver('c', '排队甲', (_) async => _flac);
      final r4 = _CatalogFakeResolver('d', '排队乙', (_) async => _flac);

      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[r1, r2, r3, r4],
        resolverWaveSize: 2,
        resolverWaveDelay: const Duration(seconds: 10),
      );
      final result = await catalog.resolve(
        _qqTrack('race-1'),
        preference: AudioQualityPreference.lossless,
      );
      expect(result.url.bitrate, 1662000);

      final entries = KesongLog.instance.entries.sublist(before);
      final finishLogs = entries.where((e) => e.event == 'resolve.race.finish');
      expect(finishLogs, isNotEmpty);
      final fields = finishLogs.last.fields;
      final cancelled = (fields['cancelled'] as List).cast<String>();
      final unstarted = (fields['unstarted'] as List).cast<String>();
      final results = (fields['results'] as List).cast<String>();

      expect(cancelled, contains('慢脚本'));
      expect(unstarted, containsAll(<String>['排队甲', '排队乙']));
      expect(unstarted, isNot(contains('慢脚本')));
      expect(results.any((s) => s.startsWith('慢脚本:cancelled')), isTrue);
      expect(results.any((s) => s.startsWith('排队甲:unstarted')), isTrue);
      expect(r2.cancelCalls, greaterThanOrEqualTo(1));
      expect(r3.calls, 0);
      expect(r3.cancelCalls, 0, reason: '未启动候选不应调用 onCancel 取消回调');
      expect(r4.calls, 0);
      expect(r4.cancelCalls, 0);
      if (!slowCompleter.isCompleted) slowCompleter.complete(_flac);
    });

    test('竞速超时时：已启动未完成项仍记 timeout 且在 cancelled 中，未启动项标 unstarted', () async {
      final before = KesongLog.instance.entries.length;
      final never1 = Completer<PlayUrl>();
      final never2 = Completer<PlayUrl>();
      final r1 = _CatalogFakeResolver('t1', '挂起甲', (_) => never1.future);
      final r2 = _CatalogFakeResolver('t2', '挂起乙', (_) => never2.future);
      final r3 = _CatalogFakeResolver('t3', '未跑丙', (_) async => _flac);

      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
        resolvers: <CommunityResolver>[r1, r2, r3],
        resolverWaveSize: 2,
        resolverWaveDelay: const Duration(seconds: 10),
        raceTimeout: const Duration(milliseconds: 160),
      );
      await expectLater(
        catalog.resolve(
          _qqTrack('race-timeout'),
          preference: AudioQualityPreference.lossless,
        ),
        throwsA(isA<Object>()),
      );

      final finishLogs = KesongLog.instance.entries
          .sublist(before)
          .where((e) => e.event == 'resolve.race.finish');
      expect(finishLogs, isNotEmpty);
      final fields = finishLogs.last.fields;
      expect(fields['timedOut'], isTrue);
      final cancelled = (fields['cancelled'] as List).cast<String>();
      final unstarted = (fields['unstarted'] as List).cast<String>();
      final results = (fields['results'] as List).cast<String>();

      expect(cancelled, containsAll(<String>['挂起甲', '挂起乙']));
      expect(unstarted, <String>['未跑丙']);
      expect(results.any((s) => s.startsWith('挂起甲:timeout')), isTrue);
      expect(results.any((s) => s.startsWith('未跑丙:unstarted')), isTrue);
      expect(r3.cancelCalls, 0);
      if (!never1.isCompleted) never1.complete(_flac);
      if (!never2.isCompleted) never2.complete(_flac);
    });
  });

  group('M78 iOS 原生无缝换流超时公式防回归', () {
    test(
      'KesongPlayerCore.swift 先把 timeoutMs 除 1000 再做 min/max 截断，不被恒压成 1 秒',
      () {
        final source = File('ios/Runner/KesongPlayerCore.swift')
            .readAsStringSync();
        expect(
          source,
          contains('let timeoutSec = max(1.0, min(20.0, timeoutMs / 1000.0))'),
        );
        expect(
          source.contains(
            'min(20.0, (args["timeoutMs"] as? NSNumber)?.doubleValue ?? 8000) / 1000.0',
          ),
          isFalse,
          reason: '旧括号写法会先把毫秒截成 20 再除 1000，导致超时恒为 1 秒',
        );
      },
    );
  });
}
