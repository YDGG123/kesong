import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/library/models/cache_models.dart';
import 'package:kesong/features/player/data/community_resolvers.dart';
import 'package:kesong/features/player/data/kesong_http.dart';
import 'package:kesong/features/player/data/music_catalog.dart';
import 'package:kesong/features/player/data/play_probe.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/features/player/models/quality_preference.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/plugins/capabilities/host_bridge.dart';
import 'package:kesong/features/plugins/capabilities/plugin_http_transport.dart';
import 'package:kesong/features/plugins/capabilities/plugin_source_adapter.dart';
import 'package:kesong/features/plugins/capabilities/plugin_upstream_throttle.dart';
import 'package:kesong/features/plugins/lx/lx_js_shim.dart';
import 'package:kesong/features/plugins/lx/lx_network_guard.dart';
import 'package:kesong/features/plugins/lx/lx_script_meta.dart';
import 'package:kesong/features/plugins/lx/lx_stream_probe.dart';
import 'package:kesong/features/plugins/models/plugin_error.dart';
import 'package:kesong/features/plugins/models/plugin_manifest.dart';
import 'package:kesong/features/plugins/runtime/plugin_js_glue.dart';
import 'package:kesong/features/plugins/runtime/plugin_runtime.dart';

import 'support/fakes.dart';

PluginHttpResponseData _httpResp(
  int status, {
  String body = '{}',
  List<int>? bytes,
  Map<String, String> headers = const <String, String>{},
}) {
  return PluginHttpResponseData(
    status: status,
    headers: headers,
    setCookies: const <String>[],
    body: bytes == null
        ? Uint8List.fromList(utf8.encode(body))
        : Uint8List.fromList(bytes),
  );
}

class _RecordedReq {
  _RecordedReq(this.method, this.url, this.headers, this.maxBytes);
  final String method;
  final Uri url;
  final Map<String, String> headers;
  final int maxBytes;
}

class _FakeTransport implements PluginHttpTransport {
  _FakeTransport(this.handler);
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
    final req = _RecordedReq(
      method,
      url,
      Map<String, String>.of(headers),
      maxBytes,
    );
    requests.add(req);
    return handler(req);
  }
}

Map<String, dynamic> _lxManifest({
  String id = 'lx-m73',
  bool isLx = true,
  List<String> permissions = const <String>['net'],
}) {
  return <String, dynamic>{
    'plugin': 1,
    if (isLx) 'kind': 'lx-script',
    'id': id,
    'name': '洛雪测试音源',
    'version': '1.0.0',
    'main': 'index.js',
    'permissions': permissions,
    'hosts': <String>['*'],
    'sources': <Map<String, dynamic>>[
      <String, dynamic>{
        'id': '$id-tx',
        'name': '测试·QQ',
        'requires': <String>['playback.audio@1'],
      },
    ],
  };
}

HostBridge _bridge(
  _FakeTransport transport, {
  bool isLx = true,
  bool lxAllowHttp = false,
  PluginUpstreamThrottle? throttle,
  Map<String, List<String>> dns = const <String, List<String>>{},
  List<String>? logs,
}) {
  return HostBridge(
    manifest: PluginManifest.parse(_lxManifest(isLx: isLx)),
    appVersion: '1.0.7',
    platform: 'android',
    osVersion: '15',
    language: 'zh-Hans',
    deviceId: 'test-device',
    transport: transport,
    lxAllowHttp: lxAllowHttp,
    upstreamThrottle: throttle ?? PluginUpstreamThrottle(),
    lxNetworkGuard: LxNetworkGuard(
      resolver: (host) async {
        final ips = dns[host];
        if (ips != null) {
          return ips.map(InternetAddress.new).toList(growable: false);
        }
        return <InternetAddress>[InternetAddress('93.184.216.34')];
      },
    ),
    onStorageWrite: (_, _, _) {},
    onCookiesChanged: (_) {},
    onLog: (level, message) => logs?.add('$level:$message'),
    onToast: (_) {},
  );
}

Future<Object?> _callBridge(
  HostBridge bridge,
  String name,
  List<Object?> args,
) {
  return bridge.handle(HostRequest(id: 1, name: name, args: args));
}

Track _track({MusicSource source = MusicSource.kugou, String ref = 't1'}) {
  return Track(
    id: '${source.id}:$ref',
    source: source,
    title: '晴天',
    artist: '周杰伦',
    ref: ref,
    duration: 260,
  );
}

class _FakeResolver implements CommunityResolver {
  _FakeResolver({
    required this.id,
    required this.name,
    required this.onResolve,
    Set<MusicSource>? supports,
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

class _DynamicResolver extends _FakeResolver
    implements QualityCappedResolver, DynamicQualityResolver {
  _DynamicResolver({
    required super.id,
    required super.name,
    required super.onResolve,
  });

  @override
  int? get maxQualityRank => null;

  @override
  bool get qualityIsDynamic => true;
}

void main() {
  group('PluginUpstreamThrottle 全局限流与风控冷却', () {
    test('isRiskResponse 只认明确风控特征，不误判 code 0 / 200 成功与非 JSON 页面', () {
      expect(
        PluginUpstreamThrottle.isRiskResponse(
          _httpResp(
            200,
            body: '{"code":110001,"message":"cookie异常：账号被风控无法获取"}',
          ),
        ),
        isTrue,
      );
      expect(
        PluginUpstreamThrottle.isRiskResponse(
          _httpResp(200, body: '{"code":500011,"message":"系统运行错误！"}'),
        ),
        isTrue,
      );
      expect(PluginUpstreamThrottle.isRiskResponse(_httpResp(429)), isTrue);
      // 落月接口 code 0 成功、vkeys VIP 接口 code 200 成功：都不能当成风控冷却掉。
      expect(
        PluginUpstreamThrottle.isRiskResponse(
          _httpResp(200, body: '{"code":0,"data":{"url":"https://cdn/a.mp3"}}'),
        ),
        isFalse,
      );
      expect(
        PluginUpstreamThrottle.isRiskResponse(
          _httpResp(200, body: '{"code":200,"msg":"success","data":{}}'),
        ),
        isFalse,
      );
      expect(
        PluginUpstreamThrottle.isRiskResponse(
          _httpResp(200, body: '{"code":400,"msg":"缺少参数"}'),
        ),
        isFalse,
      );
      // 非 JSON 的报错页文案不触发风控冷却（避免误伤 CDN 防盗链 HTML）。
      expect(
        PluginUpstreamThrottle.isRiskResponse(
          _httpResp(
            403,
            body: '<html>cookie异常</html>',
            headers: const <String, String>{'content-type': 'text/html'},
          ),
        ),
        isFalse,
      );
      // 超大响应体不做风控扫描（保护性能与内存）。
      expect(
        PluginUpstreamThrottle.isRiskResponse(
          _httpResp(
            200,
            bytes: Uint8List.fromList(List<int>.filled(40000, 65)),
          ),
        ),
        isFalse,
      );
    });

    test('isUpstreamThrottleMessage 正反例', () {
      expect(isUpstreamThrottleMessage('上游接口风控冷却中（api.vkeys.cn）'), isTrue);
      expect(isUpstreamThrottleMessage('上游接口繁忙，请求过于频繁'), isTrue);
      expect(isUpstreamThrottleMessage('cookie异常：账号被风控无法获取'), isTrue);
      expect(isUpstreamThrottleMessage('链接打不开（HTTP 403）'), isFalse);
      expect(isUpstreamThrottleMessage(null), isFalse);
      expect(isUpstreamThrottleMessage(''), isFalse);
    });

    test('风控进入 120s 冷却后新请求不发网络快速失败；成功恢复后清零退避级数', () async {
      var now = DateTime(2026, 12, 23, 12);
      final sleeps = <Duration>[];
      final throttle = PluginUpstreamThrottle(
        clock: () => now,
        sleeper: (d) async {
          sleeps.add(d);
          now = now.add(d);
        },
      );
      final uri = Uri.parse('https://api.vkeys.cn/music/tencent/song/link');
      var cooldownNotified = 0;
      var sent = 0;

      final r1 = await throttle.sendGuarded(uri, () async {
        sent++;
        return _httpResp(200, body: '{"code":110001,"message":"系统运行错误"}');
      }, onCooldownStarted: (_) => cooldownNotified++);
      expect(r1.status, 200);
      expect(sent, 1);
      expect(cooldownNotified, 1);
      expect(throttle.cooldownRemaining(uri), const Duration(seconds: 120));

      // 冷却期内：立即抛错且不调用底层 send。
      await expectLater(
        throttle.sendGuarded(uri, () async {
          sent++;
          return _httpResp(200, body: '{"code":0}');
        }),
        throwsA(
          isA<PluginException>().having(
            (e) => e.message,
            'message',
            contains(kUpstreamCooldownErrorPrefix),
          ),
        ),
      );
      expect(sent, 1, reason: '冷却期间绝不能再向上游发请求');
      expect(sleeps, isEmpty, reason: '已在冷却中应直接失败而不是排队 sleep');

      // 子域名同样命中 vkeys.cn 策略冷却，且与策略域共享同一状态桶。
      // 推进虚拟时钟 121 秒后恢复；成功响应清零退避级数。
      now = now.add(const Duration(seconds: 121));
      expect(throttle.cooldownRemaining(uri), isNull);
      await throttle.sendGuarded(uri, () async {
        sent++;
        return _httpResp(200, body: '{"code":200,"msg":"ok"}');
      });
      expect(sent, 2);

      // 再次风控：因为中途成功过，退避回到 120s 而不是 240s。
      await throttle.sendGuarded(
        uri,
        () async => _httpResp(200, body: '{"code":500,"msg":"系统运行错误"}'),
      );
      expect(throttle.cooldownRemaining(uri), const Duration(seconds: 120));
      throttle.reset('api.vkeys.cn');
      expect(throttle.cooldownRemaining(uri), isNull);
    });

    test('连续风控退避级数 120s → 240s → 300s 封顶；同策略子域共享冷却状态', () async {
      var now = DateTime(2026, 12, 23, 12);
      final throttle = PluginUpstreamThrottle(
        clock: () => now,
        sleeper: (d) async => now = now.add(d),
      );
      final uri = Uri.parse('https://api.vkeys.cn/v2/music/tencent/geturl');

      Future<void> riskOnce() async {
        await throttle.sendGuarded(
          uri,
          () async =>
              _httpResp(200, body: '{"code":500011,"message":"系统运行错误！"}'),
        );
      }

      await riskOnce();
      expect(throttle.cooldownRemaining(uri), const Duration(seconds: 120));
      now = now.add(const Duration(seconds: 121));

      await riskOnce();
      expect(throttle.cooldownRemaining(uri), const Duration(seconds: 240));
      now = now.add(const Duration(seconds: 241));

      await riskOnce();
      expect(throttle.cooldownRemaining(uri), const Duration(seconds: 300));

      // 同策略域的子域共用同一状态桶，不能靠换子域绕过限流或冷却。
      final otherSub = Uri.parse('https://static.vkeys.cn/other');
      expect(
        throttle.cooldownRemaining(otherSub),
        const Duration(seconds: 300),
      );
    });

    test('非重点域只对 HTTP 429 冷却并尊重 Retry-After（含上下限收敛），不限普通流量', () async {
      var now = DateTime(2026, 12, 23, 12);
      final throttle = PluginUpstreamThrottle(clock: () => now);
      final uri = Uri.parse('https://cdn.example.test/song');

      // 连发 20 个正常 200 请求：非重点域没有令牌桶，不限制普通请求。
      var sent = 0;
      for (var i = 0; i < 20; i++) {
        await throttle.sendGuarded(uri, () async {
          sent++;
          return _httpResp(200, body: '{"code":0}');
        });
      }
      expect(sent, 20);

      // 返回 HTTP 429 + Retry-After: 45（小写键，与 transport 规范化一致）。
      await throttle.sendGuarded(
        uri,
        () async => _httpResp(
          429,
          headers: const <String, String>{'retry-after': '45'},
        ),
      );
      expect(throttle.cooldownRemaining(uri), const Duration(seconds: 45));
      await expectLater(
        throttle.sendGuarded(uri, () async => _httpResp(200)),
        throwsA(isA<PluginException>()),
      );

      // Retry-After 过短收敛到 20s、过长收敛到 300s。
      final uri2 = Uri.parse('https://other.example.test/a');
      await throttle.sendGuarded(
        uri2,
        () async =>
            _httpResp(429, headers: const <String, String>{'retry-after': '2'}),
      );
      expect(throttle.cooldownRemaining(uri2), const Duration(seconds: 20));
      final uri3 = Uri.parse('https://third.example.test/a');
      await throttle.sendGuarded(
        uri3,
        () async => _httpResp(
          429,
          headers: const <String, String>{'retry-after': '9999'},
        ),
      );
      expect(throttle.cooldownRemaining(uri3), const Duration(seconds: 300));
    });

    test('vkeys 并发槽打满时排队请求在 maxAcquireWait 后快速失败且不多发请求，释放后恢复', () async {
      var now = DateTime(2026, 12, 23, 12);
      final throttle = PluginUpstreamThrottle(
        clock: () => now,
        sleeper: (d) async => now = now.add(d),
        maxAcquireWait: const Duration(milliseconds: 600),
        // 生产默认策略已收紧为串行 1 槽；本用例验证多槽位保护机制本身不回归。
        maxConcurrentOverride: 3,
        minStartIntervalOverride: Duration.zero,
        burstOverride: 6,
      );
      final uri = Uri.parse('https://api.vkeys.cn/music/tencent/song/link');
      final completers = <Completer<PluginHttpResponseData>>[];
      var sentCount = 0;
      final pending = <Future<PluginHttpResponseData>>[];

      for (var i = 0; i < 3; i++) {
        final c = Completer<PluginHttpResponseData>();
        completers.add(c);
        pending.add(
          throttle.sendGuarded(uri, () {
            sentCount++;
            return c.future;
          }),
        );
      }
      // 第 4 个请求：3 个并发槽都被占满，token 耗尽。
      final fourth = throttle.sendGuarded(uri, () async {
        sentCount++;
        return _httpResp(200, body: '{"code":0}');
      });

      await expectLater(
        fourth,
        throwsA(
          isA<PluginException>().having(
            (e) => e.message,
            'message',
            kUpstreamRateLimitError,
          ),
        ),
      );
      expect(sentCount, 3, reason: '排队超时的请求绝不能发往上游');

      for (final c in completers) {
        c.complete(_httpResp(200, body: '{"code":0}'));
      }
      final done = await Future.wait(pending);
      expect(done.length, 3);
      // 并发槽释放后新请求立即可发。
      final after = await throttle.sendGuarded(
        uri,
        () async => _httpResp(200, body: '{"code":0}'),
      );
      expect(after.status, 200);
    });

    test('高风险平台策略按策略域共享 3 并发，子域不能绕过', () async {
      var now = DateTime(2026, 12, 23, 12);
      final throttle = PluginUpstreamThrottle(
        clock: () => now,
        sleeper: (d) async => now = now.add(d),
        maxAcquireWait: const Duration(milliseconds: 600),
        minStartIntervalOverride: Duration.zero,
        burstOverride: 10,
      );
      final uris = <Uri>[
        Uri.parse('https://music.163.com/a'),
        Uri.parse('https://interface.music.163.com/b'),
        Uri.parse('https://interface3.music.163.com/c'),
      ];
      final completers = <Completer<PluginHttpResponseData>>[];
      var sentCount = 0;
      final pending = <Future<PluginHttpResponseData>>[];
      for (var i = 0; i < 3; i++) {
        final c = Completer<PluginHttpResponseData>();
        completers.add(c);
        pending.add(
          throttle.sendGuarded(uris[i], () {
            sentCount++;
            return c.future;
          }),
        );
      }
      // 第 4 个请求换到同平台另一个子域，也必须共用同一个 3 并发额度。
      final fourth = throttle.sendGuarded(
        Uri.parse('https://music.163.com/d'),
        () async {
          sentCount++;
          return _httpResp(200, body: '{"code":200}');
        },
      );
      await expectLater(
        fourth,
        throwsA(
          isA<PluginException>().having(
            (e) => e.message,
            'message',
            kUpstreamRateLimitError,
          ),
        ),
      );
      expect(sentCount, 3);
      for (final c in completers) {
        c.complete(_httpResp(200, body: '{"code":200}'));
      }
      await Future.wait(pending);
      final after = await throttle.sendGuarded(
        Uri.parse('https://interface.music.163.com/after'),
        () async => _httpResp(200, body: '{"code":200}'),
      );
      expect(after.status, 200);
    });

    test('普通主机保留宽松同 host 6 并发帽，不同 host 互不影响', () async {
      var now = DateTime(2026, 12, 23, 12);
      final throttle = PluginUpstreamThrottle(
        clock: () => now,
        sleeper: (d) async => now = now.add(d),
        maxAcquireWait: const Duration(milliseconds: 600),
      );
      final uri = Uri.parse('https://plain.example.test/a');
      final completers = <Completer<PluginHttpResponseData>>[];
      var sentCount = 0;
      final pending = <Future<PluginHttpResponseData>>[];
      for (var i = 0; i < 6; i++) {
        final c = Completer<PluginHttpResponseData>();
        completers.add(c);
        pending.add(
          throttle.sendGuarded(uri, () {
            sentCount++;
            return c.future;
          }),
        );
      }
      final seventh = throttle.sendGuarded(uri, () async {
        sentCount++;
        return _httpResp(200, body: '{"ok":true}');
      });
      await expectLater(
        seventh,
        throwsA(
          isA<PluginException>().having(
            (e) => e.message,
            'message',
            kUpstreamRateLimitError,
          ),
        ),
      );
      expect(sentCount, 6);

      // 另一个普通 host 不受该 host 并发帽影响。
      final other = await throttle.sendGuarded(
        Uri.parse('https://other.example.test/a'),
        () async {
          sentCount++;
          return _httpResp(200, body: '{"ok":true}');
        },
      );
      expect(other.status, 200);
      expect(sentCount, 7);

      for (final c in completers) {
        c.complete(_httpResp(200, body: '{"ok":true}'));
      }
      await Future.wait(pending);
      final after = await throttle.sendGuarded(uri, () async {
        sentCount++;
        return _httpResp(200, body: '{"ok":true}');
      });
      expect(after.status, 200);
    });

    test('高风险平台策略识别风控文案，冷却按策略域共享；普通 host 不误撞长冷却', () async {
      var now = DateTime(2026, 12, 23, 12);
      final throttle = PluginUpstreamThrottle(clock: () => now);
      final uri = Uri.parse('https://interface.music.163.com/api');
      await throttle.sendGuarded(
        uri,
        () async => _httpResp(200, body: '{"message":"cookie异常：账号被风控无法获取"}'),
      );
      expect(throttle.cooldownRemaining(uri), const Duration(minutes: 10));
      final sameGroup = Uri.parse('https://music.163.com/other');
      expect(
        throttle.cooldownRemaining(sameGroup),
        const Duration(minutes: 10),
      );
      final otherPlatform = Uri.parse('https://u.y.qq.com/x');
      expect(throttle.cooldownRemaining(otherPlatform), isNull);
    });
  });

  group('lx_stream_probe 纯函数边界', () {
    test('probeTotalBytes 优先 Content-Range 总字节并兼容通配符与大小写键名', () {
      expect(
        probeTotalBytes(const <String, String>{
          'Content-Range': 'bytes 0-4095/10400000',
          'Content-Length': '4096',
        }),
        10400000,
      );
      // 通配符 total（`bytes 0-1023/*`）无法拿到总长时回退 Content-Length。
      expect(
        probeTotalBytes(const <String, String>{
          'content-range': 'bytes 0-1023/*',
          'Content-Length': '10485760',
        }),
        10485760,
      );
      expect(
        probeTotalBytes(const <String, String>{'content-length': '0'}),
        isNull,
      );
      expect(
        probeTotalBytes(const <String, String>{'content-length': 'abc'}),
        isNull,
      );
      expect(probeTotalBytes(const <String, String>{}), isNull);
    });

    test('probeBitrateBps 返回 bps 且对缺失大小或 0 时长安全返回 null', () {
      expect(probeBitrateBps(10400000, 260), 320000);
      expect(probeBitrateBps(55249000, 266), closeTo(1662000, 15000));
      expect(probeBitrateBps(null, 260), isNull);
      expect(probeBitrateBps(0, 260), isNull);
      expect(probeBitrateBps(10400000, 0), isNull);
    });

    test('probeAudioFormat 魔数优先于错误 Content-Type 和 URL 后缀', () {
      final flacMagic = <int>[0x66, 0x4C, 0x61, 0x43, 0, 0, 0, 0];
      expect(
        probeAudioFormat(
          url: 'https://cdn.test/a.ogg',
          contentType: 'audio/x-ogg',
          headBytes: flacMagic,
        ),
        'flac',
      );
      expect(
        probeAudioFormat(
          url: 'https://cdn.test/no-ext?id=1',
          contentType: 'application/octet-stream',
          headBytes: const <int>[0x4F, 0x67, 0x67, 0x53, 0, 0],
        ),
        'ogg',
      );
      expect(
        probeAudioFormat(
          url: 'https://cdn.test/no-ext',
          headBytes: const <int>[0x49, 0x44, 0x33, 3, 0],
        ),
        'mp3',
      );
      expect(
        probeAudioFormat(
          url: 'https://cdn.test/no-ext',
          headBytes: const <int>[0xFF, 0xFB, 0x90, 0],
        ),
        'mp3',
      );
      expect(
        probeAudioFormat(
          url: 'https://cdn.test/stream',
          headBytes: const <int>[0, 0, 0, 24, 0x66, 0x74, 0x79, 0x70],
        ),
        'm4a',
      );
      expect(
        probeAudioFormat(
          url: 'https://cdn.test/a.flac',
          contentType: 'audio/flac',
          headBytes: const <int>[0x49, 0x44, 0x33],
        ),
        'mp3',
        reason: 'URL 叫 .flac 但首字节是 ID3 时按真实 MP3 算',
      );
      expect(
        probeAudioFormat(url: 'https://cdn.test/a.m4a?x=.mp3', contentType: ''),
        'm4a',
      );
      expect(
        probeAudioFormat(url: 'https://cdn.test/', contentType: 'audio/mpeg'),
        'mp3',
      );
      expect(probeAudioFormat(url: 'https://cdn.test/'), '');
    });

    test(
      'isNonAudioStream 拦截 HTML/JSON 报错页，不误杀 x-flac/octet-stream 或错标 CT 的真音频',
      () {
        expect(
          isNonAudioStream(
            contentType: 'text/html; charset=utf-8',
            headBytes: utf8.encode('<html>err</html>'),
            format: 'mp3',
          ),
          isTrue,
        );
        expect(
          isNonAudioStream(
            contentType: 'application/json',
            headBytes: utf8.encode('{"code":403}'),
            format: '',
          ),
          isTrue,
        );
        expect(
          isNonAudioStream(
            contentType: 'text/plain',
            headBytes: utf8.encode('access denied'),
            format: 'mp3',
          ),
          isTrue,
        );
        // 魔数是 fLaC 时，即便 CDN 错标 text/plain 或 text/html 也不误杀。
        expect(
          isNonAudioStream(
            contentType: 'text/html',
            headBytes: const <int>[0x66, 0x4C, 0x61, 0x43],
            format: 'flac',
          ),
          isFalse,
        );
        for (final ct in <String>[
          'application/x-flac',
          'application/octet-stream',
          'audio/mpeg',
          'video/mp4',
          '',
        ]) {
          expect(
            isNonAudioStream(
              contentType: ct,
              headBytes: const <int>[],
              format: '',
            ),
            isFalse,
            reason: ct,
          );
        }
      },
    );
  });

  group('HostBridge lx.probeUrl 探测、重定向与共享冷却', () {
    test('非洛雪插件或关闭 HTTP 时拒绝 lx.probeUrl，且不发任何网络请求', () async {
      final t1 = _FakeTransport((req) async => _httpResp(200));
      final nonLx = _bridge(t1, isLx: false);
      await expectLater(
        _callBridge(nonLx, 'lx.probeUrl', <Object?>[
          'https://a.example.com/a.mp3',
          null,
        ]),
        throwsA(isA<PluginException>()),
      );
      expect(t1.requests, isEmpty);

      final t2 = _FakeTransport((req) async => _httpResp(200));
      final noHttp = _bridge(t2, lxAllowHttp: false);
      await expectLater(
        _callBridge(noHttp, 'lx.probeUrl', <Object?>[
          'http://a.example.com/a.mp3',
          null,
        ]),
        throwsA(isA<PluginException>()),
      );
      expect(t2.requests, isEmpty);
    });

    test('正常 206 分片探测：强制 Range 0-4095、剥除 Cookie、算码率与 FLAC 魔数', () async {
      final body = Uint8List.fromList(<int>[
        0x66, 0x4C, 0x61, 0x43, // fLaC
        ...List<int>.filled(1020, 0),
      ]);
      final t = _FakeTransport((req) async {
        return _httpResp(
          206,
          bytes: body,
          headers: const <String, String>{
            'Content-Range': 'bytes 0-4095/10400000',
            'Content-Type': 'audio/x-ogg', // 故意写错 CT，靠魔数识别 FLAC
          },
        );
      });
      final bridge = _bridge(t, lxAllowHttp: false);
      final res = await _callBridge(bridge, 'lx.probeUrl', <Object?>[
        'https://cdn.example.com/track?id=1',
        <String, Object?>{
          'seconds': 260,
          'timeoutMs': 3000,
          'format': 'mp3',
          'headers': <String, String>{
            'Range': 'bytes=0-0',
            'Cookie': 'session=secret',
            'Referer': 'https://music.qq.com/',
          },
        },
      ]) as Map<String, Object?>;

      expect(t.requests.length, 1);
      final sentHeaders = t.requests.single.headers;
      final rangeKey = sentHeaders.keys.firstWhere(
        (k) => k.toLowerCase() == 'range',
      );
      expect(sentHeaders[rangeKey], 'bytes=0-4095');
      expect(sentHeaders.keys.any((k) => k.toLowerCase() == 'cookie'), isFalse);
      expect(sentHeaders['Referer'], 'https://music.qq.com/');
      expect(t.requests.single.maxBytes, 64 * 1024);

      expect(res['ok'], isTrue);
      expect(res['reachable'], isTrue);
      expect(res['playable'], isTrue);
      expect(res['format'], 'flac');
      expect(res['isFlac'], isTrue);
      expect(res['bitrate'], 320000);
      expect(res['partial'], isFalse);
    });

    test('QQ 加密格式地址即使 HTTP 200 也判为不可播，并标记 encrypted 与原因', () async {
      final t = _FakeTransport((req) async {
        return _httpResp(
          206,
          bytes: Uint8List.fromList(List<int>.filled(1024, 0)),
          headers: const <String, String>{
            'Content-Range': 'bytes 0-4095/10400000',
            'Content-Type': 'audio/mpeg',
          },
        );
      });
      final bridge = _bridge(t, lxAllowHttp: false);
      for (final url in <String>[
        'https://aqqmusic.tc.qq.com/abc.mgg?guid=1',
        'https://aqqmusic.tc.qq.com/abc.mflac',
      ]) {
        final res = await _callBridge(bridge, 'lx.probeUrl', <Object?>[
          url,
          <String, Object?>{'seconds': 200, 'timeoutMs': 3000, 'format': 'mp3'},
        ]) as Map<String, Object?>;
        expect(res['playable'], isFalse);
        expect(res['encrypted'], isTrue);
        expect(res['error'], 'encrypted-format');
      }
    });

    test('HTTP 200 但返回 HTML 页面判为不可播；片段过短标 partial 而非达标无损', () async {
      final htmlBridge = _bridge(
        _FakeTransport(
          (req) async => _httpResp(
            200,
            body: '<html><body>login required</body></html>',
            headers: const <String, String>{'content-type': 'text/html'},
          ),
        ),
      );
      final htmlRes = await _callBridge(htmlBridge, 'lx.probeUrl', <Object?>[
        'https://cdn.example.com/a.mp3',
        null,
      ]) as Map<String, Object?>;
      expect(htmlRes['playable'], isFalse);
      expect(htmlRes['status'], 200);

      // 260 秒的歌只返回 240KB 文件 → 约 7.4kbps，远低于 40kbps → partial: true。
      final shortBridge = _bridge(
        _FakeTransport(
          (req) async => _httpResp(
            206,
            bytes: Uint8List.fromList(<int>[0x49, 0x44, 0x33]),
            headers: const <String, String>{
              'content-range': 'bytes 0-2/240000',
              'content-type': 'audio/mpeg',
            },
          ),
        ),
      );
      final shortRes = await _callBridge(shortBridge, 'lx.probeUrl', <Object?>[
        'https://cdn.example.com/preview.mp3',
        <String, Object?>{'seconds': 260},
      ]) as Map<String, Object?>;
      expect(shortRes['playable'], isTrue);
      expect(shortRes['partial'], isTrue);
    });

    test('302 跳转私网地址被守卫拦截且绝不请求内网；正常公网跳转跟随成功', () async {
      final t1 = _FakeTransport((req) async {
        return _httpResp(
          302,
          headers: const <String, String>{
            'location': 'http://127.0.0.1/internal',
          },
        );
      });
      final bridge1 = _bridge(t1, lxAllowHttp: true);
      await expectLater(
        _callBridge(bridge1, 'lx.probeUrl', <Object?>[
          'https://cdn.example.com/start',
          null,
        ]),
        throwsA(isA<PluginException>()),
      );
      expect(t1.requests.length, 1, reason: '内网地址必须在发起请求前就被拦截');

      // DNS 重绑定场景：域名解析到内网 IP 同样拦截。
      final tDns = _FakeTransport((req) async => _httpResp(200));
      final bridgeDns = _bridge(
        tDns,
        dns: const <String, List<String>>{
          'rebind.example.com': <String>['192.168.1.10'],
        },
      );
      await expectLater(
        _callBridge(bridgeDns, 'lx.probeUrl', <Object?>[
          'https://rebind.example.com/a.mp3',
          null,
        ]),
        throwsA(isA<PluginException>()),
      );
      expect(tDns.requests, isEmpty);

      // 正常 302 跳到公网 CDN 能跟随并返回可播结果。
      var hop = 0;
      final t2 = _FakeTransport((req) async {
        hop++;
        if (hop == 1) {
          return _httpResp(
            302,
            headers: const <String, String>{
              'location': 'https://cdn2.example.com/real.flac',
            },
          );
        }
        return _httpResp(
          206,
          bytes: Uint8List.fromList(const <int>[0x66, 0x4C, 0x61, 0x43]),
          headers: const <String, String>{
            'content-range': 'bytes 0-3/53000000',
            'content-type': 'application/octet-stream',
          },
        );
      });
      final bridge2 = _bridge(t2);
      final res2 = await _callBridge(bridge2, 'lx.probeUrl', <Object?>[
        'https://cdn.example.com/start',
        <String, Object?>{'seconds': 266},
      ]) as Map<String, Object?>;
      expect(t2.requests.length, 2);
      expect(res2['playable'], isTrue);
      expect(res2['format'], 'flac');
      expect(res2['partial'], isFalse);
    });

    test('服务器忽略 Range 导致「响应过大」时补发 HEAD 拿 Content-Length 估算码率', () async {
      final t = _FakeTransport((req) async {
        if (req.method == 'GET') {
          throw const PluginException(
            PluginErrorCodes.network,
            '响应过大（上限 64 KB）',
          );
        }
        return _httpResp(
          200,
          headers: const <String, String>{
            'Content-Length': '41600000',
            'Content-Type': 'audio/mpeg',
          },
        );
      });
      final bridge = _bridge(t);
      final res = await _callBridge(bridge, 'lx.probeUrl', <Object?>[
        'https://cdn.example.com/full-stream',
        <String, Object?>{'seconds': 260},
      ]) as Map<String, Object?>;
      expect(t.requests.length, 2);
      expect(t.requests.first.method, 'GET');
      expect(t.requests.last.method, 'HEAD');
      expect(res['playable'], isTrue);
      expect(res['totalBytes'], 41600000);
      expect(res['bitrate'], 1280000);
      expect(res['partial'], isFalse);
    });

    test('vkeys 风控响应触发冷却后，lx.probeUrl 共享同一冷却直接失败不再发请求', () async {
      var transportCalls = 0;
      final t = _FakeTransport((req) async {
        transportCalls++;
        if (req.url.host == 'api.vkeys.cn') {
          return _httpResp(
            200,
            body: '{"code":110001,"message":"cookie异常：账号被风控无法获取"}',
            headers: const <String, String>{'content-type': 'application/json'},
          );
        }
        return _httpResp(200, bytes: const <int>[0x49, 0x44, 0x33]);
      });
      final logs = <String>[];
      final bridge = _bridge(t, logs: logs);

      // 第一次 lx.fetch 触发风控响应本身返回给脚本（脚本可读错误文案切后端）。
      await _callBridge(bridge, 'lx.fetch', <Object?>[
        'https://api.vkeys.cn/music/tencent/song/link',
        <String, Object?>{'method': 'GET'},
      ]);
      expect(transportCalls, 1);
      expect(logs.any((l) => l.contains('上游接口触发风控冷却')), isTrue);

      // 紧接着同一域名 probeUrl：直接快速失败，transport 调用次数不再增加。
      await expectLater(
        _callBridge(bridge, 'lx.probeUrl', <Object?>[
          'https://api.vkeys.cn/music/tencent/song/link',
          <String, Object?>{'seconds': 200},
        ]),
        throwsA(
          isA<PluginException>().having(
            (e) => e.message,
            'message',
            contains(kUpstreamCooldownErrorPrefix),
          ),
        ),
      );
      expect(transportCalls, 1, reason: '上游风控冷却期内探测请求也不能打向该域名');
    });
  });

  group('probePlayUrl 与 playUrlFromAudioSourceDto 真实场景', () {
    Future<HttpServer> bindServer(
      Future<void> Function(HttpRequest req) handler,
    ) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) {
        handler(req).catchError((Object _) {
          try {
            req.response.close();
          } catch (_) {}
        });
      });
      addTearDown(() => server.close(force: true));
      return server;
    }

    test('http 链接不改写成 https；fLaC 魔数优先于错误 audio/x-ogg 头并算出码率', () async {
      var rangeHeader = '';
      final server = await bindServer((req) async {
        rangeHeader = '${req.headers.value(HttpHeaders.rangeHeader)}';
        req.response.statusCode = 206;
        req.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes 0-1023/10400000',
        );
        req.response.headers.set(HttpHeaders.contentTypeHeader, 'audio/x-ogg');
        req.response.add(<int>[
          0x66,
          0x4C,
          0x61,
          0x43,
          ...List<int>.filled(1020, 0),
        ]);
        await req.response.close();
      });
      final rawUrl = 'http://127.0.0.1:${server.port}/track.flac';
      final result = await probePlayUrl(
        KesongHttpClient(),
        rawUrl,
        seconds: 260,
        format: 'flac',
        headers: const <String, String>{},
      );
      expect(rangeHeader, 'bytes=0-1023');
      expect(result.url, rawUrl);
      expect(
        result.url.startsWith('http://'),
        isTrue,
        reason: '不得擅自改写 http 为 https',
      );
      expect(result.format, 'flac');
      expect(result.bitrate, 320000);
      expect(result.partial, isFalse);
    });

    test('服务器忽略 Range 慢速吐大文件时不卡满超时、不下载整首，仍能返回码率', () async {
      var keepOpen = true;
      final server = await bindServer((req) async {
        req.response.statusCode = 200; // 忽略 Range 直接 200
        req.response.headers.set(HttpHeaders.contentLengthHeader, 10400000);
        req.response.headers.set(HttpHeaders.contentTypeHeader, 'audio/mpeg');
        final chunk = Uint8List.fromList(<int>[
          0x49,
          0x44,
          0x33,
          ...List<int>.filled(65533, 1),
        ]);
        var sentChunks = 0;
        while (keepOpen && sentChunks < 150) {
          req.response.add(chunk);
          try {
            await req.response.flush();
          } catch (_) {
            break;
          }
          sentChunks++;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        try {
          await req.response.close();
        } catch (_) {}
      });
      addTearDown(() => keepOpen = false);

      final sw = Stopwatch()..start();
      final result = await probePlayUrl(
        KesongHttpClient(),
        'http://127.0.0.1:${server.port}/big.mp3',
        seconds: 260,
        format: 'mp3',
        headers: const <String, String>{},
      );
      keepOpen = false;
      sw.stop();
      expect(sw.elapsed.inSeconds, lessThan(4), reason: '应在收到首块数据后立即取消流返回');
      expect(result.bitrate, 320000);
      expect(result.partial, isFalse);
    });

    test(
      '真实 HTTP 403 与 HTML 页面：probePlayUrl 报错，但 playUrlFromAudioSourceDto 不误杀候选',
      () async {
        final server = await bindServer((req) async {
          if (req.uri.path.contains('403')) {
            req.response.statusCode = 403;
            req.response.add(utf8.encode('Forbidden'));
          } else {
            req.response.statusCode = 200;
            req.response.headers.set(
              HttpHeaders.contentTypeHeader,
              'text/html',
            );
            req.response.add(utf8.encode('<html>verify</html>'));
          }
          await req.response.close();
        });
        final http = KesongHttpClient();
        Future<PlayUrl> realProbe(
          String u, {
          required double seconds,
          required String format,
          required Map<String, String> headers,
        }) {
          return probePlayUrl(
            http,
            u,
            seconds: seconds,
            format: format,
            headers: headers,
          );
        }

        for (final path in const <String>['403-a.mp3', 'html-a.mp3']) {
          final rawUrl = 'http://127.0.0.1:${server.port}/$path';
          await expectLater(
            realProbe(rawUrl, seconds: 260, format: 'mp3', headers: const {}),
            throwsA(isA<SourceException>()),
          );
          // 交给统一 DTO 转换：探测报错不抛出，保留候选（码率回退脚本自报值）。
          final kept = await playUrlFromAudioSourceDto(
            <String, Object?>{
              'url': rawUrl,
              'format': 'mp3',
              'bitrate': 320000,
            },
            track: _track(),
            probe: realProbe,
          );
          expect(kept.url, rawUrl);
          expect(kept.bitrate, 320000);
          expect(kept.partial, isFalse);
        }
      },
    );

    test('bitrateVerified 跳过重复探测；实测码率优先于脚本自报标称；探测抛错与超时均不杀候选', () async {
      final track = _track();
      var probeCalls = 0;
      Future<PlayUrl> countingProbe(
        String u, {
        required double seconds,
        required String format,
        required Map<String, String> headers,
      }) async {
        probeCalls++;
        return PlayUrl(url: u, format: 'flac', bitrate: 1662000);
      }

      final verified = await playUrlFromAudioSourceDto(
        <String, Object?>{
          'url': 'https://cdn.example.test/real.flac',
          'format': 'flac',
          'bitrate': 1662000,
          'bitrateVerified': true,
          'partial': false,
        },
        track: track,
        probe: countingProbe,
      );
      expect(probeCalls, 0, reason: 'shim 已验证过码率时不重复探测');
      expect(verified.bitrate, 1662000);
      expect(verified.format, 'flac');

      // 脚本标称 320K（320000）但探测实测只有 128K（128000）→ 以实测为准！
      final measured = await playUrlFromAudioSourceDto(
        <String, Object?>{
          'url': 'https://cdn.example.test/fake320.mp3',
          'format': 'mp3',
          'bitrate': 320000,
        },
        track: track,
        probe: (
          u, {
          required seconds,
          required format,
          required headers,
        }) async => PlayUrl(url: u, format: 'mp3', bitrate: 128000),
      );
      expect(measured.bitrate, 128000);

      // 脚本没标 partial，但探测发现只是几十秒试听片段 → partial 置 true。
      final partialDetected = await playUrlFromAudioSourceDto(
        <String, Object?>{
          'url': 'https://cdn.example.test/preview.mp3',
          'format': 'mp3',
        },
        track: track,
        probe: (
          u, {
          required seconds,
          required format,
          required headers,
        }) async => PlayUrl(url: u, bitrate: 18000, partial: true),
      );
      expect(partialDetected.partial, isTrue);

      // SourceException 与普通异常（超时）均不杀候选、不污染 trace。
      final trace = <String>[];
      for (final error in <Object>[
        const SourceException('链接打不开（HTTP 403）'),
        TimeoutException('probe timeout'),
      ]) {
        final kept = await playUrlFromAudioSourceDto(
          <String, Object?>{
            'url': 'https://cdn.example.test/unprobed.mp3',
            'format': 'm4a',
            'bitrate': 256000,
          },
          track: track,
          onTrace: trace.add,
          probe: (
            u, {
            required seconds,
            required format,
            required headers,
          }) async => throw error,
        );
        expect(kept.url, 'https://cdn.example.test/unprobed.mp3');
        expect(kept.bitrate, 256000);
      }
      expect(trace, isEmpty);
    });
  });

  group('quality_preference 与 MusicCatalog 排序/达标/换源收窄', () {
    test('FLAC 格式参与音质档位判定，低码率 FLAC 不误判高品', () {
      expect(qualityRankForBitrate(150000, format: 'flac'), 3);
      expect(qualityRankForBitrate(150000, format: 'flac24bit'), 3);
      expect(qualityLabelForBitrate(150000, format: 'flac'), '无损');
      expect(
        AudioQualityPreference.lossless.degradeHint(150000, format: 'flac'),
        isNull,
      );
      expect(qualityRankForBitrate(128000, format: 'mp3'), 1);
      expect(qualityRankForBitrate(0, format: 'mp3'), 0);
      expect(qualityLabelForBitrate(null), '');
    });

    test('high 队列先 320K 再无损后 128K，standard 允许升 320K 不冲无损，只声明无损时有兜底', () {
      const full = LxPlatformSource(
        platform: 'tx',
        displayName: 'QQ',
        qualities: <String>['128k', '320k', 'flac'],
      );
      expect(full.candidatesFor('high'), <String>['320k', 'flac', '128k']);
      expect(full.candidatesFor('standard'), <String>['128k', '320k']);
      expect(full.candidatesFor('lossless'), <String>['flac', '320k', '128k']);

      const flacOnly = LxPlatformSource(
        platform: 'kw',
        displayName: '酷我',
        qualities: <String>['flac'],
      );
      expect(flacOnly.candidatesFor('standard'), <String>['flac']);
      expect(flacOnly.candidatesFor('high'), <String>['flac']);

      final configs = buildLxRuntimeConfigSources(
        pluginId: 'p',
        platforms: const <LxPlatformSource>[full],
      );
      expect(configs.single['sourceQualities'], <String>[
        '128k',
        '320k',
        'flac',
      ]);
    });

    test('候选排序：实测可播但码率未知的链接排在明确高品之后、明确 128K 之前', () async {
      // 场景 A：A 未知码率（format mp3、非动态标称兜底），B 明确 128K —— A 胜出。
      final unknownResolver = _DynamicResolver(
        id: 'unk',
        name: '未知码率源',
        onResolve: (_) async => const PlayUrl(
          url: 'https://cdn.example.test/unknown.m4a',
          format: 'mp3',
        ),
      );
      final lowResolver = _DynamicResolver(
        id: 'low',
        name: '128K源',
        onResolve: (_) async => const PlayUrl(
          url: 'https://cdn.example.test/low128.mp3',
          format: 'mp3',
          bitrate: 128000,
        ),
      );
      final catalogA = MusicCatalog(
        clients: <MusicSource, MusicSourceClient>{
          MusicSource.kugou: FakeSourceClient(
            MusicSource.kugou,
            onResolve: (_) async => throw const SourceException('官方无版权'),
          ),
        },
        resolvers: <CommunityResolver>[unknownResolver, lowResolver],
        raceTimeout: const Duration(milliseconds: 120),
      );
      final resA = await catalogA.resolve(
        _track(),
        preference: AudioQualityPreference.high,
      );
      expect(resA.url.url, 'https://cdn.example.test/unknown.m4a');

      // 场景 B：B 实测 320K（达标 high），A 未知码率 —— 320K 胜出且提前结束。
      final hiResolver = _DynamicResolver(
        id: 'hi',
        name: '320K源',
        onResolve: (_) async => const PlayUrl(
          url: 'https://cdn.example.test/hi320.mp3',
          format: 'mp3',
          bitrate: 320000,
        ),
      );
      final catalogB = MusicCatalog(
        clients: <MusicSource, MusicSourceClient>{
          MusicSource.kugou: FakeSourceClient(
            MusicSource.kugou,
            onResolve: (_) async => throw const SourceException('官方无版权'),
          ),
        },
        resolvers: <CommunityResolver>[unknownResolver, hiResolver],
        raceTimeout: const Duration(milliseconds: 200),
      );
      final resB = await catalogB.resolve(
        _track(),
        preference: AudioQualityPreference.high,
      );
      expect(resB.url.url, 'https://cdn.example.test/hi320.mp3');
      expect(resB.url.bitrate, 320000);

      // 场景 C：低码率 FLAC（bitrate 150000 但 format flac）在无损偏好下被当作无损达标。
      final flacResolver = _DynamicResolver(
        id: 'flac',
        name: 'FLAC源',
        onResolve: (_) async => const PlayUrl(
          url: 'https://cdn.example.test/low.flac',
          format: 'flac',
          bitrate: 150000,
        ),
      );
      final lowMp3 = _DynamicResolver(
        id: 'lowmp3',
        name: '普通MP3源',
        onResolve: (_) async => const PlayUrl(
          url: 'https://cdn.example.test/m.mp3',
          format: 'mp3',
          bitrate: 128000,
        ),
      );
      final catalogC = MusicCatalog(
        clients: <MusicSource, MusicSourceClient>{
          MusicSource.kugou: FakeSourceClient(
            MusicSource.kugou,
            onResolve: (_) async => throw const SourceException('官方无版权'),
          ),
        },
        resolvers: <CommunityResolver>[lowMp3, flacResolver],
        raceTimeout: const Duration(milliseconds: 300),
      );
      final resC = await catalogC.resolve(
        _track(),
        preference: AudioQualityPreference.lossless,
      );
      expect(resC.url.format, 'flac');
      expect(resC.url.url, 'https://cdn.example.test/low.flac');
    });

    test('失败后换源链收窄：只补第一个匹配到的替代来源，不再把所有平台同名曲拉起来各跑一轮', () async {
      var qqSearches = 0;
      var kuwoSearches = 0;
      var qqResolveCalls = 0;
      final track = _track(source: MusicSource.kugou, ref: 'main');
      final catalog = MusicCatalog(
        clients: <MusicSource, MusicSourceClient>{
          MusicSource.kugou: FakeSourceClient(
            MusicSource.kugou,
            onSearch: (keyword) async =>
                SearchResult(tracks: <Track>[track], total: 1),
            onResolve: (t) async => throw const SourceException('酷狗无版权'),
          ),
          MusicSource.qq: FakeSourceClient(
            MusicSource.qq,
            onSearch: (keyword) async {
              qqSearches++;
              return SearchResult(
                tracks: <Track>[
                  Track(
                    id: 'qq:q1',
                    source: MusicSource.qq,
                    title: '晴天',
                    artist: '周杰伦',
                    ref: 'q1',
                    duration: 260,
                  ),
                ],
                total: 1,
              );
            },
            onResolve: (t) async {
              qqResolveCalls++;
              throw const SourceException('QQ 也放不了');
            },
          ),
          MusicSource.kuwo: FakeSourceClient(
            MusicSource.kuwo,
            onSearch: (keyword) async {
              kuwoSearches++;
              return SearchResult(
                tracks: <Track>[
                  Track(
                    id: 'kuwo:w1',
                    source: MusicSource.kuwo,
                    title: '晴天',
                    artist: '周杰伦',
                    ref: 'w1',
                    duration: 260,
                  ),
                ],
                total: 1,
              );
            },
          ),
        },
        resolvers: const <CommunityResolver>[],
        raceTimeout: const Duration(milliseconds: 80),
      );

      await expectLater(
        catalog.resolve(track, preference: AudioQualityPreference.standard),
        throwsA(isA<SourceException>()),
      );
      expect(qqSearches, greaterThanOrEqualTo(1));
      expect(qqResolveCalls, greaterThanOrEqualTo(1), reason: 'QQ 替代源应当被尝试');
      expect(kuwoSearches, 0, reason: '已在 QQ 找到匹配替代源后不应再去酷我搜索加宽请求面');
    });
  });

  group('upgradeSkippedFor 缓存升级跳过 TTL', () {
    CacheEntry entryWithSkip({String? pref, int? atMs}) {
      final t = _track();
      return CacheEntry(
        id: t.id,
        track: t,
        file: '/tmp/a.m4a',
        size: 4000000,
        addedAt: atMs ?? 0,
        atime: atMs ?? 0,
        viaSource: 'kugou',
        bitrate: 128000,
        upgradeSkippedFor: pref,
        upgradeSkippedAtMs: atMs,
      );
    }

    test('有效期内跳过同偏好升级，不同偏好不跳过；超过 30 分钟自动允许重新尝试升级', () {
      final base = DateTime(2026, 12, 23, 12).millisecondsSinceEpoch;
      final e = entryWithSkip(pref: 'lossless', atMs: base);
      expect(
        e.isUpgradeSkippedRecently(
          AudioQualityPreference.lossless,
          now: DateTime.fromMillisecondsSinceEpoch(base + 1000),
        ),
        isTrue,
      );
      expect(
        e.isUpgradeSkippedRecently(
          AudioQualityPreference.standard,
          now: DateTime.fromMillisecondsSinceEpoch(base + 1000),
        ),
        isFalse,
      );
      // 29 分钟 59 秒仍有效，30 分 01 秒已过期。
      expect(
        e.isUpgradeSkippedRecently(
          AudioQualityPreference.lossless,
          now: DateTime.fromMillisecondsSinceEpoch(
            base + const Duration(minutes: 29, seconds: 59).inMilliseconds,
          ),
        ),
        isTrue,
      );
      expect(
        e.isUpgradeSkippedRecently(
          AudioQualityPreference.lossless,
          now: DateTime.fromMillisecondsSinceEpoch(
            base + const Duration(minutes: 30, seconds: 1).inMilliseconds,
          ),
        ),
        isFalse,
      );

      // JSON 往返保留时间戳与 copyWith 清空语义。
      final restored = CacheEntry.fromJson(
        jsonDecode(jsonEncode(e.toJson())) as Map<String, dynamic>,
      )!;
      expect(restored.upgradeSkippedAtMs, base);
      final cleared = restored.copyWith(upgradeSkippedAtMs: null);
      expect(cleared.upgradeSkippedAtMs, isNull);
      expect(
        cleared.isUpgradeSkippedRecently(AudioQualityPreference.lossless),
        isTrue,
      );
    });

    test('旧版本缓存 JSON 没有 upgradeSkippedAtMs 字段也能解析并给一个 30 分钟宽限期', () {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final legacy = entryWithSkip(
        pref: 'lossless',
        atMs: nowMs - const Duration(days: 7).inMilliseconds,
      ).toJson()..remove('upgradeSkippedAtMs');
      final parsed = CacheEntry.fromJson(legacy)!;
      expect(parsed.upgradeSkippedAtMs, isNotNull);
      // 刚升级解析完：仍视为近期标记（不会升级后立刻对所有旧缓存并发重打一轮在线取流）。
      expect(
        parsed.isUpgradeSkippedRecently(AudioQualityPreference.lossless),
        isTrue,
      );
      // 31 分钟后：旧标记过期解锁（即便 addedAt/atime 是 7 天前也不永久锁死）。
      expect(
        parsed.isUpgradeSkippedRecently(
          AudioQualityPreference.lossless,
          now: DateTime.now().add(const Duration(minutes: 31)),
        ),
        isFalse,
      );
    });
  });

  group('洛雪 shim 真实执行（Node 端到端）', () {
    test('队列核验择优、musicInfo 平台字段、音质达标标签、切片超时与取消传播', () async {
      ProcessResult? nodeVer;
      try {
        nodeVer = await Process.run('node', <String>['--version']);
      } catch (_) {
        nodeVer = null;
      }
      if (nodeVer == null || nodeVer.exitCode != 0) {
        markTestSkipped('本机没有 node，跳过洛雪 shim 真实执行测试');
        return;
      }

      final dir = Directory.systemTemp.createTempSync('kesong_lx_shim_m73_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });

      const fakeScript = r'''
globalThis.__fakeCalls = [];
globalThis.__fakeMode = 'normal';
lx.on('request', function (payload) {
  globalThis.__fakeCalls.push({
    source: payload.source,
    action: payload.action,
    type: payload.info.type,
    musicInfo: JSON.parse(JSON.stringify(payload.info.musicInfo || {}))
  });
  var mode = globalThis.__fakeMode;
  var t = payload.info.type;
  if (mode === 'cancel') return Promise.reject(new Error('请求已取消'));
  if (mode === 'flaky' && t === '320k') return Promise.reject(new Error('临时网络抖动'));
  if (mode === 'hangFirst' && t === '320k') return new Promise(function () {});
  if (mode === 'hangFlac' && t === 'flac') return new Promise(function () {});
  if (mode === 'mggAll') {
    return Promise.resolve({ url: 'https://aqqmusic.tc.qq.com/' + payload.source + '/' + t + '.mgg?guid=123', type: t });
  }
  if (mode === 'mggFlac' && t === 'flac') {
    return Promise.resolve({ url: 'https://aqqmusic.tc.qq.com/' + payload.source + '/encrypted.mflac', type: 'flac' });
  }
  if (mode === 'slowFlac' && t === 'flac') {
    return new Promise(function (resolve) {
      setTimeout(function () {
        resolve({ url: 'https://cdn-mock.test/' + payload.source + '/' + t + '.bin', type: t });
      }, 1500);
    });
  }
  return Promise.resolve({
    url: 'https://cdn-mock.test/' + payload.source + '/' + t + '.bin',
    type: t
  });
});
''';

      final platforms = <LxPlatformSource>[
        const LxPlatformSource(
          platform: 'tx',
          displayName: 'QQ音乐',
          qualities: <String>['128k', '320k', 'flac'],
        ),
        const LxPlatformSource(
          platform: 'kg',
          displayName: '酷狗音乐',
          qualities: <String>['128k', '320k', 'flac'],
        ),
        const LxPlatformSource(
          platform: 'kw',
          displayName: '酷我音乐',
          qualities: <String>['128k', '320k', 'flac'],
        ),
      ];
      File('${dir.path}/glue.js').writeAsStringSync(kPluginGlueJs);
      File('${dir.path}/plugin.js').writeAsStringSync(
        buildLxRuntimeCode(
          scriptCode: fakeScript,
          configSources: buildLxRuntimeConfigSources(
            pluginId: 'lx-demo',
            platforms: platforms,
            // 单测 deadline 设 2.5s：hangFirst 场景下首档切片约 1.6s 超时后仍有充足预算试下一档，
            // 其它场景都是毫秒级完成，互不干扰。
            deadlineMs: 2500,
          ),
        ),
      );
      File('${dir.path}/ids.json').writeAsStringSync(
        jsonEncode(<String, String>{
          'tx': lxSourceIdFor('lx-demo'),
          'kg': lxSourceIdFor('lx-demo'),
          'kw': lxSourceIdFor('lx-demo'),
        }),
      );
      File('${dir.path}/harness.js').writeAsStringSync(_shimNodeHarness);

      final result = await Process.run(
        'node',
        <String>['${dir.path}/harness.js', dir.path],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      ).timeout(const Duration(seconds: 25));

      expect(
        result.exitCode,
        0,
        reason: 'stdout:\n${result.stdout}\nstderr:\n${result.stderr}',
      );
      final report = jsonDecode(
        (result.stdout as String).trim().split('\n').last,
      ) as Map<String, dynamic>;
      expect(report['ok'], isTrue, reason: '${report['errors']}');

      // s1：high 偏好下，320k 接口返回 129kbps 伪 320K → 继续取 flac，拿到 1.66Mbps 真 FLAC。
      final s1 = report['s1'] as Map<String, dynamic>;
      final s1Val = s1['value'] as Map<String, dynamic>;
      expect((s1Val['url'] as String).endsWith('/tx/flac.bin'), isTrue);
      expect(s1Val['format'], 'flac');
      expect(s1Val['quality'], 'lossless');
      expect(s1Val['bitrate'], 1662000);
      expect(s1Val['bitrateVerified'], isTrue);
      expect(s1Val['partial'], isFalse);
      expect(s1['types'], <dynamic>['320k', 'flac']);

      // tx 平台 musicInfo 字段核对。
      final mi1 = s1['musicInfo'] as Map<String, dynamic>;
      expect(mi1['name'], '晴天');
      expect(mi1['singer'], '周杰伦');
      expect(mi1['interval'], '3:05');
      expect(mi1['albumName'], '叶惠美');
      expect(mi1['songmid'], '003abc');
      expect(mi1['strMediaMid'], '003abc');
      expect(mi1['hash'], '');
      expect(mi1['rid'], '');
      expect(mi1['source'], 'tx');
      final types1 = mi1['types'] as List<dynamic>;
      expect(types1.length, greaterThanOrEqualTo(3));
      expect(types1.any((t) => (t as Map)['type'] == 'flac'), isTrue);
      final typesMap1 = mi1['_types'] as Map<String, dynamic>;
      expect(typesMap1.containsKey('320k'), isTrue);

      // s2：所有候选实测都只有约 128K → 返回实测可播且码率最高的兜底（不冒充无损、不标片段）。
      final s2 = report['s2'] as Map<String, dynamic>;
      final s2Val = s2['value'] as Map<String, dynamic>;
      expect((s2Val['url'] as String).endsWith('/tx/128k.bin'), isTrue);
      expect(s2Val['quality'], 'standard');
      expect(s2Val['partial'], isFalse);
      expect(s2Val['bitrate'], 129000);
      expect(s2['types'], <dynamic>['320k', 'flac', '128k']);

      // s3a：standard 偏好 128K 达标即停（省流，不继续请求 320K / flac）。
      final s3a = report['s3a'] as Map<String, dynamic>;
      expect(s3a['types'], <dynamic>['128k']);
      expect(s3a['probeCount'], 1);
      expect((s3a['value'] as Map<String, dynamic>)['quality'], 'standard');

      // s3b：standard 偏好首候选 403 → 升到 320K（用户允许），仍不冲无损（不碰 flac）。
      final s3b = report['s3b'] as Map<String, dynamic>;
      expect(s3b['types'], <dynamic>['128k', '320k']);
      final s3bVal = s3b['value'] as Map<String, dynamic>;
      expect((s3bVal['url'] as String).endsWith('/tx/320k.bin'), isTrue);
      expect(s3bVal['quality'], 'high');
      expect(s3bVal['bitrate'], 320000);

      // s4：kg 与 kw 平台 musicInfo 字段语义。
      final miKg = report['kgInfo'] as Map<String, dynamic>;
      expect(miKg['source'], 'kg');
      expect(miKg['hash'], 'HASH123');
      expect(miKg['songmid'], '');
      expect(miKg['rid'], '');
      final kgTypesMap = miKg['_types'] as Map<String, dynamic>;
      expect((kgTypesMap['128k'] as Map<String, dynamic>)['hash'], 'HASH123');
      expect(report['kgPayloadSource'], 'kg');

      final miKw = report['kwInfo'] as Map<String, dynamic>;
      expect(miKw['source'], 'kw');
      expect(miKw['rid'], 'KW998');
      expect(miKw['musicrid'], 'KW998');
      expect(miKw['hash'], '');
      expect(miKw['songmid'], '');

      // s5a：首档脚本自身报错（非取消）继续下一档，返回链接按实测格式/码率标注（非按请求档位）。
      final s5a = report['s5a'] as Map<String, dynamic>;
      expect(s5a['types'], <dynamic>['320k', 'flac']);
      final s5aVal = s5a['value'] as Map<String, dynamic>;
      expect(s5aVal['quality'], 'high');
      expect(
        s5aVal['format'],
        'mp3',
        reason: '请求的是 flac 档但实测魔数/格式是 mp3 时按真实 mp3 标',
      );

      // s5b：脚本抛「请求已取消」→ 立即向外抛错终止，不再继续消耗下一档（保证竞速取消生效）。
      final s5b = report['s5b'] as Map<String, dynamic>;
      expect(s5b['ok'], isFalse);
      expect(s5b['callCount'], 1);

      // s5c：首档脚本卡死挂起 → 单档超时切片生效，跳到下一档拿到达标链接。
      final s5c = report['s5c'] as Map<String, dynamic>;
      expect(s5c['ok'], isTrue, reason: '${s5c['message']}');
      expect(s5c['types'], <dynamic>['320k', 'flac']);
      expect(s5c['elapsedMs'], lessThan(2350));

      // s6：probeUrl 抛异常（如该链接受限或冷却）→ 跳过该候选继续试下一档。
      final s6 = report['s6'] as Map<String, dynamic>;
      expect(s6['ok'], isTrue, reason: '${s6['message']}');
      expect((s6['value'] as Map<String, dynamic>)['quality'], 'lossless');
      expect((s6['value'] as Map<String, dynamic>)['format'], 'flac');

      // s7 M77 错峰并发：flac 卡死时 320k 在错峰窗口内并发补位并交付高品完整流。
      final s7 = report['s7'] as Map<String, dynamic>;
      expect(s7['ok'], isTrue, reason: '${s7['message']}');
      final s7Val = s7['value'] as Map<String, dynamic>;
      expect(s7Val['quality'], 'high');
      expect(s7Val['bitrate'], 320000);
      expect((s7['types'] as List<dynamic>).take(2), <dynamic>['flac', '320k']);
      expect((s7['elapsedMs'] as int), lessThan(2450));

      // s8 M77 宽限内高分回补：flac 在 1.5s 返回真 FLAC，优先交付无损而不是提前交的 320K。
      final s8 = report['s8'] as Map<String, dynamic>;
      expect(s8['ok'], isTrue, reason: '${s8['message']}');
      final s8Val = s8['value'] as Map<String, dynamic>;
      expect(s8Val['quality'], 'lossless');
      expect((s8Val['url'] as String), endsWith('/tx/flac.bin'));

      // s9a Mgg：所有音质都返回 QQ 加密格式（mgg / mflac）→ 不发起 probe，直接判失败并给出清晰原因。
      final s9a = report['s9a'] as Map<String, dynamic>;
      expect(s9a['ok'], isFalse);
      expect('${s9a['message']}', contains('加密格式'));
      expect(s9a['probeUrls'], isEmpty);
      expect(s9a['types'], <dynamic>['flac', '320k', '128k']);

      // s9b：flac 返回加密 mflac，320k 正常 → 跳过加密候选，继续选 320K。
      final s9b = report['s9b'] as Map<String, dynamic>;
      expect(s9b['ok'], isTrue, reason: '${s9b['message']}');
      final s9bVal = s9b['value'] as Map<String, dynamic>;
      expect(s9bVal['quality'], 'high');
      expect((s9bVal['url'] as String), endsWith('/tx/320k.bin'));
      // 可能同时探测 320k 与 128k 兜底档，但绝不能探测加密 mflac 地址。
      expect((s9b['probeUrls'] as List<dynamic>).length, lessThanOrEqualTo(2));
      for (final probed in s9b['probeUrls'] as List<dynamic>) {
        expect('$probed', isNot(contains('.mflac')));
        expect('$probed', isNot(contains('.mgg')));
      }
    }, timeout: const Timeout(Duration(seconds: 60)));
    test('分档全部失败时错误信息汇总各音质原因并去重限长，不再只剩最后一档', () async {
      ProcessResult? nodeVer;
      try {
        nodeVer = await Process.run('node', <String>['--version']);
      } catch (_) {
        nodeVer = null;
      }
      if (nodeVer == null || nodeVer.exitCode != 0) {
        markTestSkipped('本机没有 node，跳过洛雪 shim 真实执行测试');
        return;
      }

      final dir = Directory.systemTemp.createTempSync('kesong_lx_err_summary_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });

      const fakeScript = r'''
globalThis.__fakeMode = 'multiFail';
lx.on('request', function (payload) {
  var mode = globalThis.__fakeMode;
  var t = payload.info.type;
  if (mode === 'multiFail') {
    if (t === 'flac') return Promise.reject(new Error('QQ官方vkey 无数据'));
    if (t === '320k') return Promise.reject(new Error('上游接口风控冷却中（api.vkeys.cn）'));
    return Promise.resolve({ url: '' });
  }
  return Promise.reject(new Error('共同原因：账号被风控 ' + 'x'.repeat(160)));
});
''';

      const platforms = <LxPlatformSource>[
        LxPlatformSource(
          platform: 'tx',
          displayName: 'QQ音乐',
          qualities: <String>['flac', '320k', '128k'],
        ),
      ];
      File('${dir.path}/glue.js').writeAsStringSync(kPluginGlueJs);
      File('${dir.path}/plugin.js').writeAsStringSync(
        buildLxRuntimeCode(
          scriptCode: fakeScript,
          configSources: buildLxRuntimeConfigSources(
            pluginId: 'lx-err-demo',
            platforms: platforms,
            deadlineMs: 4000,
          ),
        ),
      );
      File('${dir.path}/ids.json').writeAsStringSync(
        jsonEncode(<String, String>{'tx': lxSourceIdFor('lx-err-demo')}),
      );
      File('${dir.path}/harness.js').writeAsStringSync(_shimErrSummaryHarness);

      final result = await Process.run(
        'node',
        <String>['${dir.path}/harness.js', dir.path],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      ).timeout(const Duration(seconds: 25));

      expect(
        result.exitCode,
        0,
        reason: 'stdout:\n${result.stdout}\nstderr:\n${result.stderr}',
      );
      final report = jsonDecode(
        (result.stdout as String).trim().split('\n').last,
      ) as Map<String, dynamic>;
      expect(report['ok'], isTrue, reason: '${report['errors']}');

      final m1 = '${report['m1Message']}';
      expect(m1, contains('flac'));
      expect(m1, contains('QQ官方vkey 无数据'));
      expect(m1, contains('320k'));
      expect(m1, contains('上游接口风控冷却中'));
      expect(m1, contains('128k'));
      expect(m1, contains('返回链接无效'));

      final m2 = '${report['m2Message']}';
      expect(m2, contains('账号被风控'));
      expect(m2.length, lessThanOrEqualTo(300));
    });
  });
}

const String _shimErrSummaryHarness = r'''
'use strict';
const fs = require('fs');
const path = require('path');
const dir = process.argv[2];
const ids = JSON.parse(fs.readFileSync(path.join(dir, 'ids.json'), 'utf8'));

globalThis.__ks_env = {
  plugin: { id: 'lx-err-demo', version: '1.0.0' },
  appVersion: '1.0.7',
  device: {
    platform: 'android', osVersion: '15', appVersion: '1.0.7',
    language: 'zh-Hans', deviceId: 'test-device'
  },
  storage: {}, language: 'zh-Hans', strings: {}
};

const __nodeSetTimeout = setTimeout;
globalThis.__nativeSend = function (id, name, argsJson) {
  const replyLater = function (fn) { __nodeSetTimeout(fn, 0); };
  if (name.indexOf('log.') === 0) return;
  if (name === 'lx.checkUrl') {
    replyLater(function () { globalThis.__resolveHost(id, true, 'true'); });
    return;
  }
  if (name === 'timer.set') {
    let opts = [];
    try { opts = JSON.parse(argsJson); } catch (e) {}
    const ms = Array.isArray(opts)
      ? (opts[0] && opts[0].ms ? opts[0].ms : 0)
      : (opts && opts.ms ? opts.ms : 0);
    __nodeSetTimeout(function () {
      globalThis.__resolveHost(id, true, 'null');
    }, Math.max(0, ms));
    return;
  }
  replyLater(function () {
    globalThis.__resolveHost(id, false, JSON.stringify({ code: 'invalid-argument', message: 'unexpected ' + name }));
  });
};

function load(file) {
  (0, eval)(fs.readFileSync(path.join(dir, file), 'utf8'));
}

async function tryGet(callId) {
  globalThis.__ks_invoke_start(
    ids.tx,
    'playback.audio@1',
    'getAudioSource',
    JSON.stringify([{ id: 'x1', title: '参悟', artists: [{ name: '歌手' }], durationMs: 200000, source: 'qq' }, 'lossless']),
    callId
  );
  const t0 = Date.now();
  while (Date.now() - t0 < 15000) {
    const raw = globalThis.__ks_take_result();
    if (raw) return JSON.parse(raw);
    await new Promise(function (r) { __nodeSetTimeout(r, 10); });
  }
  return { ok: false, timeout: true };
}

(async function main() {
  load('glue.js');
  load('plugin.js');
  globalThis.__ks_activate_start();
  for (let i = 0; i < 100; i++) {
    await new Promise(function (r) { __nodeSetTimeout(r, 5); });
    const a = globalThis.__ks_take_activate_result();
    if (a) break;
  }
  const r1 = await tryGet(1);
  globalThis.__fakeMode = 'longReason';
  const r2 = await tryGet(2);
  const msg1 = r1.error && r1.error.message ? String(r1.error.message) : String(r1.message || JSON.stringify(r1));
  const msg2 = r2.error && r2.error.message ? String(r2.error.message) : String(r2.message || JSON.stringify(r2));
  process.stdout.write(JSON.stringify({ ok: true, m1Message: msg1, m2Message: msg2 }) + '\n');
  process.exit(0);
})().catch(function (e) {
  process.stdout.write(JSON.stringify({ ok: false, errors: [String(e && e.stack || e)] }) + '\n');
  process.exit(1);
});
''';

const String _shimNodeHarness = r'''
'use strict';
const fs = require('fs');
const path = require('path');
const dir = process.argv[2];
const ids = JSON.parse(fs.readFileSync(path.join(dir, 'ids.json'), 'utf8'));

const errors = [];
function assert(cond, msg) { if (!cond) errors.push(String(msg)); }
const __nodeSetTimeout = setTimeout;
const __nodeClearTimeout = clearTimeout;

globalThis.__ks_env = {
  plugin: { id: 'lx-demo', version: '1.0.0' },
  appVersion: '1.0.7',
  device: {
    platform: 'android',
    osVersion: '15',
    appVersion: '1.0.7',
    language: 'zh-Hans',
    deviceId: 'test-device'
  },
  storage: {},
  language: 'zh-Hans',
  strings: {}
};

let probeTable = {};
const probeUrls = [];

function replyLater(fn) {
  __nodeSetTimeout(fn, 0);
}

globalThis.__nativeSend = function (id, name, argsJson) {
  let args = null;
  try { args = JSON.parse(argsJson); } catch (e) { args = argsJson; }
  if (name === 'log.write' || name.indexOf('log.') === 0) return;
  if (name === 'lx.checkUrl') {
    replyLater(function () { globalThis.__resolveHost(id, true, 'true'); });
    return;
  }
  if (name === 'timer.set') {
    const opts = Array.isArray(args) ? args[0] : args;
    const ms = opts && typeof opts.ms === 'number' ? opts.ms : 0;
    __nodeSetTimeout(function () {
      globalThis.__resolveHost(id, true, 'null');
    }, Math.max(0, ms));
    return;
  }
  if (name === 'lx.probeUrl') {
    const url = String(args[0]);
    probeUrls.push(url);
    const entry = probeTable[url];
    const delay = entry && entry.delayMs ? entry.delayMs : 0;
    __nodeSetTimeout(function () {
      if (!entry) {
        globalThis.__resolveHost(id, false, JSON.stringify({ code: 'network', message: 'no mock probe for ' + url }));
        return;
      }
      if (entry.error) {
        globalThis.__resolveHost(id, false, JSON.stringify({ code: 'network', message: entry.error }));
      } else {
        globalThis.__resolveHost(id, true, JSON.stringify(entry.result));
      }
    }, delay);
    return;
  }
  replyLater(function () {
    globalThis.__resolveHost(id, false, JSON.stringify({ code: 'invalid-argument', message: 'unexpected host call ' + name }));
  });
};

function load(file) {
  (0, eval)(fs.readFileSync(path.join(dir, file), 'utf8'));
}

async function invokeGet(idSource, song, pref, callId) {
  globalThis.__ks_invoke_start(
    idSource,
    'playback.audio@1',
    'getAudioSource',
    JSON.stringify([song, pref]),
    callId
  );
  const t0 = Date.now();
  while (Date.now() - t0 < 12000) {
    const raw = globalThis.__ks_take_result();
    if (raw) return JSON.parse(raw);
    await new Promise(function (r) { __nodeSetTimeout(r, 10); });
  }
  throw new Error('invokeGet timeout for ' + pref);
}

function playableMp3(bitrate) {
  return {
    ok: true, reachable: true, status: 206, playable: true,
    format: 'mp3', isFlac: false, bitrate: bitrate, partial: false
  };
}

function playableFlac(bitrate) {
  return {
    ok: true, reachable: true, status: 206, playable: true,
    format: 'flac', isFlac: true, bitrate: bitrate, partial: false
  };
}

function http403() {
  return {
    ok: false, reachable: true, status: 403, playable: false,
    format: 'mp3', isFlac: false, partial: false
  };
}

function cdnUrl(platform, q) {
  return 'https://cdn-mock.test/' + platform + '/' + q + '.bin';
}

function setProbeEntries(entries) {
  probeTable = {};
  probeUrls.length = 0;
  for (const k of Object.keys(entries)) {
    probeTable[k] = entries[k];
  }
}

function lastTypes() {
  return globalThis.__fakeCalls.map(function (c) { return c.type; });
}

(async function main() {
  load('glue.js');
  load('plugin.js');
  globalThis.__ks_activate_start();
  let actRaw = null;
  for (let i = 0; i < 100; i++) {
    await new Promise(function (r) { __nodeSetTimeout(r, 5); });
    actRaw = globalThis.__ks_take_activate_result();
    if (actRaw) break;
  }
  assert(actRaw && JSON.parse(actRaw).ok === true, 'activate 失败: ' + actRaw);
  const sources = JSON.parse(globalThis.__ks_dump_sources());
  assert(sources.length === 1, '一个洛雪脚本只应注册 1 个来源，实际 ' + sources.length);
  const lxSource = sources[0];
  assert(lxSource.id === ids.tx, '洛雪单来源 id 应为脚本统一来源 id: ' + lxSource.id);
  const lxCap = lxSource.capabilities['playback.audio@1'] || {};
  const lxConstants = lxCap.constants || {};
  assert(
    JSON.stringify(lxConstants.foreignSources || []) === JSON.stringify(['qq', 'kugou', 'kuwo']),
    '洛雪单来源 foreignSources 应合并脚本所有平台: ' + JSON.stringify(lxConstants.foreignSources)
  );
  assert(
    JSON.stringify(lxConstants.qualities || []) === JSON.stringify(['standard', 'high', 'lossless']),
    '洛雪单来源 qualities 应合并脚本所有平台: ' + JSON.stringify(lxConstants.qualities)
  );

  const songTx = {
    id: '003abc', title: '晴天', artists: [{ name: '周杰伦' }],
    album: { name: '叶惠美' }, durationMs: 185000,
    quality: '320k', source: 'qq'
  };

  const report = { ok: true, errors: errors };
  let callId = 100;

  // s1
  globalThis.__fakeMode = 'normal';
  globalThis.__fakeCalls = [];
  setProbeEntries({
    [cdnUrl('tx', '320k')]: { result: playableMp3(129000) },
    [cdnUrl('tx', 'flac')]: { result: playableFlac(1662000) },
    [cdnUrl('tx', '128k')]: { result: playableMp3(128000) }
  });
  const s1r = await invokeGet(ids.tx, songTx, 'high', callId++);
  report.s1 = {
    value: s1r.value,
    ok: s1r.ok,
    types: lastTypes(),
    probeUrls: probeUrls.slice(),
    musicInfo: globalThis.__fakeCalls[0].musicInfo
  };
  assert(s1r.ok && s1ValUrl(s1r) && s1r.value.url.endsWith('/tx/flac.bin'), 's1 应选到真 FLAC: ' + JSON.stringify(s1r));

  // s2
  globalThis.__fakeMode = 'normal';
  globalThis.__fakeCalls = [];
  setProbeEntries({
    [cdnUrl('tx', '320k')]: { result: playableMp3(128000) },
    [cdnUrl('tx', 'flac')]: { result: playableMp3(128000) },
    [cdnUrl('tx', '128k')]: { result: playableMp3(129000) }
  });
  const s2r = await invokeGet(ids.tx, songTx, 'high', callId++);
  report.s2 = { value: s2r.value, ok: s2r.ok, types: lastTypes(), probeCount: probeUrls.length };

  // s3a
  globalThis.__fakeMode = 'normal';
  globalThis.__fakeCalls = [];
  setProbeEntries({
    [cdnUrl('tx', '128k')]: { result: playableMp3(128000) },
    [cdnUrl('tx', '320k')]: { result: playableMp3(320000) },
    [cdnUrl('tx', 'flac')]: { result: playableFlac(1662000) }
  });
  const s3ar = await invokeGet(ids.tx, songTx, 'standard', callId++);
  report.s3a = { value: s3ar.value, ok: s3ar.ok, types: lastTypes(), probeCount: probeUrls.length };

  // s3b
  globalThis.__fakeMode = 'normal';
  globalThis.__fakeCalls = [];
  setProbeEntries({
    [cdnUrl('tx', '128k')]: { result: http403() },
    [cdnUrl('tx', '320k')]: { result: playableMp3(320000) },
    [cdnUrl('tx', 'flac')]: { result: playableFlac(1662000) }
  });
  const s3br = await invokeGet(ids.tx, songTx, 'standard', callId++);
  report.s3b = { value: s3br.value, ok: s3br.ok, types: lastTypes() };

  // s4 kg / kw
  globalThis.__fakeMode = 'normal';
  globalThis.__fakeCalls = [];
  setProbeEntries({
    [cdnUrl('kg', '320k')]: { result: playableMp3(320000) },
    [cdnUrl('kw', '320k')]: { result: playableMp3(320000) }
  });
  const songKg = { id: 'HASH123', title: '晴天', artist: '周杰伦', durationMs: 185000, source: 'kugou' };
  const s4kgr = await invokeGet(ids.kg, songKg, 'high', callId++);
  assert(s4kgr.ok, 'kg 取流应成功');
  const miKg = globalThis.__fakeCalls[0].musicInfo;

  globalThis.__fakeCalls = [];
  const songKw = { id: 'KW998', title: '晴天', artist: '周杰伦', durationMs: 185000, source: 'kuwo' };
  const s4kwr = await invokeGet(ids.kw, songKw, 'high', callId++);
  assert(s4kwr.ok, 'kw 取流应成功');
  const miKw = globalThis.__fakeCalls[0].musicInfo;

  report.kgInfo = miKg;
  report.kwInfo = miKw;
  globalThis.__fakeCalls = [];
  await invokeGet(ids.kg, songKg, 'high', callId++);
  report.kgPayloadSource = globalThis.__fakeCalls[0].source;

  // s5a flaky
  globalThis.__fakeMode = 'flaky';
  globalThis.__fakeCalls = [];
  setProbeEntries({
    [cdnUrl('tx', 'flac')]: { result: playableMp3(320000) }
  });
  const s5ar = await invokeGet(ids.tx, songTx, 'high', callId++);
  report.s5a = { value: s5ar.value, ok: s5ar.ok, types: lastTypes() };

  // s5b cancel
  globalThis.__fakeMode = 'cancel';
  globalThis.__fakeCalls = [];
  setProbeEntries({});
  const s5br = await invokeGet(ids.tx, songTx, 'high', callId++);
  report.s5b = { ok: s5br.ok, message: errText(s5br), callCount: globalThis.__fakeCalls.length };

  // s5c hangFirst
  globalThis.__fakeMode = 'hangFirst';
  globalThis.__fakeCalls = [];
  setProbeEntries({
    [cdnUrl('tx', 'flac')]: { result: playableMp3(320000) }
  });
  const t5c = Date.now();
  const s5cr = await invokeGet(ids.tx, songTx, 'high', callId++);
  report.s5c = {
    ok: s5cr.ok,
    message: errText(s5cr),
    value: s5cr.value,
    types: lastTypes(),
    elapsedMs: Date.now() - t5c
  };

  // s6 probeUrl 抛异常跳过候选
  globalThis.__fakeMode = 'normal';
  globalThis.__fakeCalls = [];
  setProbeEntries({
    [cdnUrl('tx', '320k')]: { error: '目标地址触发限流冷却' },
    [cdnUrl('tx', 'flac')]: { result: playableFlac(1662000) }
  });
  // 期望 320k 探测抛错后跳过（flac 是真 FLAC 1.66Mbps → lossless 也满足 high）
  const s6r = await invokeGet(ids.tx, songTx, 'high', callId++);
  report.s6 = { ok: s6r.ok, message: errText(s6r), value: s6r.value };

  // s7 M77：flac 首档卡死不返回，错峰并发补 320k，宽限后先交付可播 320K，不死等整轮预算。
  globalThis.__fakeMode = 'hangFlac';
  globalThis.__fakeCalls = [];
  setProbeEntries({
    [cdnUrl('tx', '320k')]: { result: playableMp3(320000) },
    [cdnUrl('tx', '128k')]: { result: playableMp3(128000) }
  });
  const t7 = Date.now();
  const s7r = await invokeGet(ids.tx, songTx, 'lossless', callId++);
  report.s7 = {
    ok: s7r.ok, message: errText(s7r), value: s7r.value,
    types: lastTypes(), elapsedMs: Date.now() - t7
  };

  // s8 M77：flac 慢（1.5s）但最终在 best 宽限内出真 FLAC，320k 已并发兜底也不误降级。
  globalThis.__fakeMode = 'slowFlac';
  globalThis.__fakeCalls = [];
  setProbeEntries({
    [cdnUrl('tx', 'flac')]: { result: playableFlac(1662000) },
    [cdnUrl('tx', '320k')]: { result: playableMp3(320000) },
    [cdnUrl('tx', '128k')]: { result: playableMp3(128000) }
  });
  const s8r = await invokeGet(ids.tx, songTx, 'lossless', callId++);
  report.s8 = {
    ok: s8r.ok, message: errText(s8r), value: s8r.value,
    types: lastTypes()
  };

  // s9a：全档返回 QQ 加密格式，应直接失败且不发 probe
  globalThis.__fakeMode = 'mggAll';
  globalThis.__fakeCalls = [];
  setProbeEntries({});
  const s9ar = await invokeGet(ids.tx, songTx, 'lossless', callId++);
  report.s9a = {
    ok: s9ar.ok, message: errText(s9ar), value: s9ar.value,
    types: lastTypes(), probeUrls: probeUrls.slice()
  };
  assert(!s9ar.ok, 's9a 全档加密格式不应播放成功: ' + JSON.stringify(s9ar));

  // s9b：flac 为加密 mflac，320k 正常 → 选 320k 且不 probe 加密地址
  globalThis.__fakeMode = 'mggFlac';
  globalThis.__fakeCalls = [];
  setProbeEntries({
    [cdnUrl('tx', '320k')]: { result: playableMp3(320000) },
    [cdnUrl('tx', '128k')]: { result: playableMp3(128000) }
  });
  const s9br = await invokeGet(ids.tx, songTx, 'lossless', callId++);
  report.s9b = {
    ok: s9br.ok, message: errText(s9br), value: s9br.value,
    types: lastTypes(), probeUrls: probeUrls.slice()
  };
  assert(s9br.ok && s9br.value && s9br.value.url.endsWith('/tx/320k.bin'), 's9b 应跳过加密 mflac 选 320k: ' + JSON.stringify(s9br));
  assert(probeUrls.every(function (u) { return u.indexOf('.mflac') < 0 && u.indexOf('.mgg') < 0; }), 's9b 不应 probe 加密地址: ' + JSON.stringify(probeUrls));

  report.ok = errors.length === 0;
  // 胶水层会把全局 console 接管到 host.log（宿主日志通道），测试报告必须直接写 stdout。
  process.stdout.write(JSON.stringify(report) + '\n');
})().catch(function (e) {
  process.stdout.write(JSON.stringify({ ok: false, errors: [String(e && e.stack || e)] }) + '\n');
  process.exit(1);
});

function s1ValUrl(r) { return r && r.value && r.value.url; }
function errText(r) {
  if (!r || !r.error) return '';
  return typeof r.error === 'string' ? r.error : String(r.error.message || JSON.stringify(r.error));
}
''';
