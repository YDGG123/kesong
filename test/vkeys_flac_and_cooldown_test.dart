import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/core/diagnostics/kesong_log.dart';
import 'package:kesong/features/plugins/capabilities/host_bridge.dart';
import 'package:kesong/features/plugins/capabilities/plugin_http_transport.dart';
import 'package:kesong/features/plugins/capabilities/plugin_upstream_throttle.dart';
import 'package:kesong/features/plugins/manager/plugin_package.dart';
import 'package:kesong/features/plugins/models/plugin_error.dart';
import 'package:kesong/features/plugins/models/plugin_manifest.dart';
import 'package:kesong/features/plugins/models/plugin_signature.dart';
import 'package:kesong/features/plugins/runtime/plugin_runtime.dart';

import 'support/plugin_test_support.dart';

void main() {
  group('内置 vkeys 1.0.2 插件包', () {
    test('包名、版本、官方签名与内置资产列表一致', () async {
      final file = File('assets/plugins/kesong-vkeys-1.0.2.mplugin');
      expect(file.existsSync(), isTrue);
      final bytes = file.readAsBytesSync();
      final pkg = parsePluginPackage(bytes);
      final manifest = PluginManifest.parse(
        pkg.manifestJson,
        allowReservedSourceIds: true,
      );
      expect(manifest.id, 'kesong-vkeys');
      expect(manifest.version, '1.0.2');
      final sig = PluginSignatureFile.parseBytes(
        pkg.files[kPluginSignatureFileName]!,
      );
      expect(sig.signer.isOfficial, isTrue);
      await sig.verifyAgainstDigest(contentDigestFromFiles(pkg.files));
      expect(
        File('assets/plugins/kesong-vkeys-1.0.1.mplugin').existsSync(),
        isFalse,
      );
    });

    test('Node 真实执行 index.js：lossless 走 10 档验 fLaC、降级不冒充、省请求与风控停止', () async {
      ProcessResult? nodeVer;
      try {
        nodeVer = await Process.run('node', <String>['--version']);
      } catch (_) {}
      if (nodeVer == null || nodeVer.exitCode != 0) {
        markTestSkipped('本机没有 node，跳过 vkeys 插件真实执行测试');
        return;
      }

      final pkg = parsePluginPackage(
        File('assets/plugins/kesong-vkeys-1.0.2.mplugin').readAsBytesSync(),
      );
      final jsSource = utf8.decode(pkg.files['index.js']!);
      final dir = Directory.systemTemp.createTempSync('kesong_vkeys_test_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final pluginPath = '${dir.path}/vkeys.js';
      File(pluginPath).writeAsStringSync(jsSource);

      final runner = r'''
const plugin = require(process.argv[2]);
const FLAC_HEAD = [102, 76, 97, 67, 0, 0, 0, 22];
const MP3_HEAD = [0x49, 0x44, 0x33, 3, 0, 0, 0, 0];

function makeResp(status, headers, bodyStr, bytesArr) {
  const bodyBytes = bytesArr || Array.from(Buffer.from(bodyStr || '', 'utf8'));
  return {
    ok: status >= 200 && status < 300,
    status,
    headers: { get: (k) => (headers[String(k).toLowerCase()] ?? null) },
    json: async () => JSON.parse(bodyStr),
    bytes: async () => new Uint8Array(bodyBytes),
  };
}

async function runScenario(mode) {
  let cap = null;
  const calls = [];
  const host = {
    sources: {
      register: (reg) => {
        if (reg.id === 'vkeys') cap = reg.capabilities['playback.audio@1'];
      },
      error: (code, msg) => { const e = new Error(msg); e.code = code; return e; },
    },
    net: {
      fetch: async (url, opts) => {
        const entry = { url: String(url), method: (opts && opts.method) || 'GET', query: (opts && opts.query) || null, headers: (opts && opts.headers) || {} };
        calls.push(entry);
        if (url.indexOf('/music/tencent/song/link') >= 0) {
          const q = opts.query.quality;
          if (mode === 'risk') {
            return makeResp(200, {'content-type': 'application/json'}, JSON.stringify({ code: 110001, message: 'cookie异常：账号被风控' }));
          }
          if (mode === 'preview-to-320') {
            if (q === '10') {
              return makeResp(200, {}, JSON.stringify({ code: 0, data: { url: 'http://ws.stream.qqmusic.qq.com/preview.flac' } }));
            }
            return makeResp(200, {}, JSON.stringify({ code: 0, data: { url: 'https://ws.stream.qqmusic.qq.com/full.mp3' } }));
          }
          // lossless / high 默认地址
          const suffix = q === '10' ? '10' : (q === '8' ? '8' : '6');
          return makeResp(200, {}, JSON.stringify({ code: 0, data: { url: 'http://ws.stream.qqmusic.qq.com/t' + suffix } }));
        }
        if (url.indexOf('preview.flac') >= 0) {
          // 20 秒就 800KB（约 320kbps 试听片段 → partial=false? 800000*8/269=23.8kbps -> partial=true）
          return makeResp(206, { 'content-range': 'bytes 0-4095/800000' }, '', FLAC_HEAD);
        }
        if (url.endsWith('/t10')) {
          if (mode === 'lossless-silent-mp3') {
            return makeResp(206, { 'content-range': 'bytes 0-4095/10600000' }, '', MP3_HEAD);
          }
          return makeResp(206, { 'content-range': 'bytes 0-4095/55397039' }, '', FLAC_HEAD);
        }
        if (url.endsWith('/t8') || url.endsWith('full.mp3')) {
          return makeResp(200, { 'content-length': '10600000', 'content-type': 'audio/mpeg' }, '');
        }
        return makeResp(200, { 'content-length': '4200000', 'content-type': 'audio/mpeg' }, '');
      },
    },
  };
  plugin.activate(host);
  const song = { id: '0039MnYb0qxYhV', durationMs: 269000 };
  const pref = mode === 'high' ? 'high' : 'lossless';
  const out = { result: null, error: null, calls };
  try {
    out.result = await cap.getAudioSource(song, pref);
  } catch (e) {
    out.error = { code: e.code, message: e.message };
  }
  out.calls = calls;
  return out;
}

(async () => {
  const out = {
    flac: await runScenario('flac'),
    silentMp3: await runScenario('lossless-silent-mp3'),
    previewTo320: await runScenario('preview-to-320'),
    high: await runScenario('high'),
    risk: await runScenario('risk'),
  };
  process.stdout.write(JSON.stringify(out));
})().catch((e) => { console.error(e); process.exit(2); });
''';
      final scriptPath = '${dir.path}/run.js';
      File(scriptPath).writeAsStringSync(runner);
      final res = await Process.run('node', <String>[scriptPath, pluginPath]);
      expect(res.exitCode, 0, reason: 'node stderr: ${res.stderr}');
      final out = jsonDecode(res.stdout as String) as Map<String, dynamic>;

      // 1) lossless 命中 quality=10 且魔数 fLaC：只发 1 次接口 + 1 次 Range GET，format=flac。
      final flac = out['flac'] as Map<String, dynamic>;
      expect(flac['error'], isNull);
      final flacResult = flac['result'] as Map<String, dynamic>;
      expect(flacResult['format'], 'flac');
      expect((flacResult['bitrate'] as num) >= 1600000, isTrue);
      expect(flacResult['url'], startsWith('https://'));
      expect((flacResult['headers'] as Map)['Referer'], 'https://y.qq.com/');
      final flacCalls = flac['calls'] as List<dynamic>;
      expect(flacCalls, hasLength(2), reason: '无损档应只有 1 次接口请求 + 1 次 Range 探测');
      expect((flacCalls[0] as Map)['query']['quality'], '10');
      expect((flacCalls[1] as Map)['method'], 'GET');
      expect((flacCalls[1] as Map)['headers']['Range'], 'bytes=0-4095');

      // 2) quality=10 静默降级 MP3：如实标 mp3（不冒充 flac），且不浪费 quality=8 请求。
      final silent = out['silentMp3'] as Map<String, dynamic>;
      final silentResult = silent['result'] as Map<String, dynamic>;
      expect(silentResult['format'], 'mp3');
      final silentQualities = (silent['calls'] as List<dynamic>)
          .where((c) => (c as Map)['query'] != null)
          .map((c) => (c as Map)['query']['quality'])
          .toList();
      expect(silentQualities, <String>['10']);

      // 3) quality=10 只给试听片段：自动降级到 quality=8 完整曲。
      final preview = out['previewTo320'] as Map<String, dynamic>;
      expect(preview['error'], isNull);
      final previewQualities = (preview['calls'] as List<dynamic>)
          .where((c) => (c as Map)['query'] != null)
          .map((c) => (c as Map)['query']['quality'])
          .toList();
      expect(previewQualities, <String>['10', '8']);
      expect((preview['result'] as Map)['format'], 'mp3');

      // 4) high 偏好直接走 quality=8 且 HEAD 探测成功不发 Range GET。
      final high = out['high'] as Map<String, dynamic>;
      final highCalls = high['calls'] as List<dynamic>;
      expect((highCalls[0] as Map)['query']['quality'], '8');
      expect((highCalls[1] as Map)['method'], 'HEAD');
      expect(highCalls, hasLength(2));

      // 5) 风控码 110001：立即停止后续档位请求，不拿 8/6 继续打风控上游。
      final risk = out['risk'] as Map<String, dynamic>;
      expect(risk['error'], isNotNull);
      expect((risk['error'] as Map)['code'], 'no-stream');
      final riskQualities = (risk['calls'] as List<dynamic>)
          .map((c) => ((c as Map)['query'] as Map)['quality'])
          .toList();
      expect(riskQualities, <String>['10']);
    });
  });

  group('上游首次风控冷却 warn 日志', () {
    test('并发在途请求先后返回风控：只回调一次 onCooldownStarted、不连跳冷却时长', () async {
      var now = DateTime(2026, 12, 23, 21);
      // 生产默认策略已收紧为串行 1 槽；此处模拟多并发在途验证迟到风控不重复升级冷却的保护。
      final throttle = PluginUpstreamThrottle(
        clock: () => now,
        maxConcurrentOverride: 3,
        minStartIntervalOverride: Duration.zero,
        burstOverride: 6,
      );
      final uri = Uri.parse('https://api.vkeys.cn/music/tencent/song/link');
      var notified = 0;

      final futureA = throttle.sendGuarded(uri, () async {
        await Future<void>.delayed(const Duration(milliseconds: 40));
        return PluginHttpResponseData(
          setCookies: const <String>[],
          status: 200,
          headers: const <String, String>{'content-type': 'application/json'},
          body: utf8.encode('{"code":110001,"message":"系统运行错误"}'),
        );
      }, onCooldownStarted: (_) => notified++);
      final futureB = throttle.sendGuarded(uri, () async {
        await Future<void>.delayed(const Duration(milliseconds: 120));
        return PluginHttpResponseData(
          setCookies: const <String>[],
          status: 200,
          headers: const <String, String>{'content-type': 'application/json'},
          body: utf8.encode('{"code":110001,"message":"系统运行错误"}'),
        );
      }, onCooldownStarted: (_) => notified++);

      await Future.wait(<Future<Object?>>[futureA, futureB]);
      expect(notified, 1, reason: '并发请求同时触发风控只应回调一次首次冷却');
      // B 在 120ms 后才返回，若未去重会把 120s 冷却重置推迟到 120ms 之后；这里虚拟时钟未变，
      // 改用推进时钟验证剩余冷却不再被迟到响应重新拉长。
      now = now.add(const Duration(seconds: 20));
      final remain = throttle.cooldownRemaining(uri)!;
      expect(remain.inSeconds, closeTo(100, 2), reason: '冷却中迟到的风控响应不应重置冷却截止时间');

      // 验证退避级数没有因并发 2 个请求而连跳 2 级：下一次独立触发仍是 120s 级（而非 240s 级）。
      throttle.reset();
      now = now.add(const Duration(seconds: 200));
      await throttle.sendGuarded(
        uri,
        () async => PluginHttpResponseData(
          setCookies: const <String>[],
          status: 200,
          headers: const <String, String>{'content-type': 'application/json'},
          body: utf8.encode('{"code":110001,"message":"系统运行错误"}'),
        ),
      );
      expect(throttle.cooldownRemaining(uri)!.inSeconds, 120);
    });

    test('普通插件 net.fetch 首次风控冷却写全局 KesongLog warn，冷却期内拦截不重复刷', () async {
      await KesongLog.instance.clear();
      final throttle = PluginUpstreamThrottle();
      var transportCalls = 0;
      final transport = _MockTransport(() {
        transportCalls++;
        return PluginHttpResponseData(
          setCookies: const <String>[],
          status: 200,
          headers: const <String, String>{'content-type': 'application/json'},
          body: utf8.encode('{"code":110001,"message":"cookie异常：账号被风控"}'),
        );
      });
      final manifest = PluginManifest.parse(
        sampleManifestMap(
          permissions: <String>['net'],
          hosts: <String>['api.vkeys.cn'],
        ),
      );
      final bridge = HostBridge(
        manifest: manifest,
        appVersion: '1.0.7',
        platform: 'ios',
        osVersion: '16.4',
        language: 'zh-Hans',
        deviceId: 'test-device',
        transport: transport,
        upstreamThrottle: throttle,
        onStorageWrite: (_, _, _) {},
        onCookiesChanged: (_) {},
        onLog: (_, _) {},
        onToast: (_) {},
      );

      // 首次请求真实发出并触发冷却 → 全局日志写 1 条 warn。
      await bridge.handle(
        HostRequest(
          id: 1,
          name: 'net.fetch',
          args: <Object?>['https://api.vkeys.cn/music/tencent/song/link'],
        ),
      );
      var warns = KesongLog.instance.entries
          .where((e) => e.event == 'plugin.upstream.cooldown')
          .toList();
      expect(warns, hasLength(1));
      expect(warns.single.level, KesongLogLevel.warn);
      expect(warns.single.message, contains('api.vkeys.cn'));

      // 冷却期内再发 3 次：全部快速失败，底层网络只打过 1 次，日志不新增 warn。
      for (var i = 0; i < 3; i++) {
        await expectLater(
          bridge.handle(
            HostRequest(
              id: 2 + i,
              name: 'net.fetch',
              args: <Object?>['https://api.vkeys.cn/music/tencent/song/link'],
            ),
          ),
          throwsA(
            isA<PluginException>().having(
              (e) => e.message,
              'message',
              contains(kUpstreamCooldownErrorPrefix),
            ),
          ),
        );
      }
      expect(transportCalls, 1);
      warns = KesongLog.instance.entries
          .where((e) => e.event == 'plugin.upstream.cooldown')
          .toList();
      expect(warns, hasLength(1));
      await KesongLog.instance.clear();
    });
  });
}

class _MockTransport implements PluginHttpTransport {
  _MockTransport(this.onSend);
  final PluginHttpResponseData Function() onSend;

  @override
  Future<PluginHttpResponseData> send({
    required String method,
    required Uri url,
    required Map<String, String> headers,
    Uint8List? body,
    required Duration timeout,
    required int maxBytes,
  }) async => onSend();
}
