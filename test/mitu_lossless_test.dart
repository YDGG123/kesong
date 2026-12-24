import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/plugins/capabilities/plugin_source_adapter.dart';
import 'package:kesong/features/plugins/manager/plugin_package.dart';
import 'package:kesong/features/plugins/manager/bundled_plugins.dart';
import 'package:kesong/features/plugins/models/plugin_manifest.dart';
import 'package:kesong/features/plugins/models/plugin_signature.dart';

void main() {
  group('内置米兔 1.0.3 插件包', () {
    test('包名、版本、官方签名与内置资产列表一致', () async {
      final file = File('assets/plugins/kesong-mitu-1.0.3.mplugin');
      expect(file.existsSync(), isTrue);
      final bytes = file.readAsBytesSync();
      final pkg = parsePluginPackage(bytes);
      final manifest = PluginManifest.parse(
        pkg.manifestJson,
        allowReservedSourceIds: true,
      );
      expect(manifest.id, 'kesong-mitu');
      expect(manifest.version, '1.0.3');
      final sig = PluginSignatureFile.parseBytes(
        pkg.files[kPluginSignatureFileName]!,
      );
      expect(sig.signer.isOfficial, isTrue);
      await sig.verifyAgainstDigest(contentDigestFromFiles(pkg.files));
      expect(
        kBundledOfficialPluginAssets,
        contains('assets/plugins/kesong-mitu-1.0.3.mplugin'),
      );
      expect(
        File('assets/plugins/kesong-mitu-1.0.2.mplugin').existsSync(),
        isFalse,
      );
    });

    test('Node 真实执行：lossless 档位传参、FLAC 格式识别、回落不冒充与宿主衔接', () async {
      ProcessResult? nodeVer;
      try {
        nodeVer = await Process.run('node', <String>['--version']);
      } catch (_) {}
      if (nodeVer == null || nodeVer.exitCode != 0) {
        markTestSkipped('本机没有 node，跳过米兔插件真实执行测试');
        return;
      }

      final pkg = parsePluginPackage(
        File('assets/plugins/kesong-mitu-1.0.3.mplugin').readAsBytesSync(),
      );
      final dir = Directory.systemTemp.createTempSync('kesong_mitu_test_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final pluginPath = '${dir.path}/mitu.cjs';
      File(pluginPath).writeAsStringSync(utf8.decode(pkg.files['index.js']!));

      final runner = r'''
const assert = require('assert');
const mod = require(process.argv[2]);
const activate = mod.activate || mod;

function makeResp(status, headers, bodyStr, url) {
  const lower = {};
  for (const k of Object.keys(headers || {})) lower[k.toLowerCase()] = headers[k];
  return {
    ok: status >= 200 && status < 300,
    status,
    url: url || '',
    headers: { get: (k) => (lower[String(k).toLowerCase()] ?? null) },
    json: async () => JSON.parse(bodyStr || '{}'),
    bytes: async () => new Uint8Array(Buffer.from(bodyStr || '', 'utf8')),
  };
}

async function runOne(scenario) {
  let cap = null;
  const kwLevels = [];
  const FLAC_URL = 'https://car-er.kuwo.cn/test/F000123_1.flac';
  const MP3_URL = 'https://car-er.kuwo.cn/test/M800123_1.mp3';

  const host = {
    sources: {
      register: (reg) => { cap = reg.capabilities['playback.audio@1']; },
      error: (code, msg) => { const e = new Error(msg); e.code = code; return e; },
    },
    net: {
      fetch: async (url, opts) => {
        const u = String(url);
        if (u.indexOf('/songs.php') >= 0) {
          return makeResp(200, { 'content-type': 'application/json' }, JSON.stringify({
            code: 200,
            data: [{ rid: '348208', name: '木头的心', artist: '周思涵' }],
          }));
        }
        if (u.indexOf('/kw.php') >= 0) {
          kwLevels.push(opts.query.level);
          if (scenario === 'mp3-track') {
            return makeResp(200, { 'content-type': 'application/json' }, JSON.stringify({ code: 200, data: { url: MP3_URL } }));
          }
          return makeResp(200, { 'content-type': 'application/json' }, JSON.stringify({ code: 200, data: { url: FLAC_URL } }));
        }
        // 直链 HEAD 探测
        const isProbe = opts && opts.method === 'HEAD';
        if (scenario === 'flac-by-ct' && u === FLAC_URL) {
          // 无后缀链接模拟：把返回 url 改成带查询参数但 content-type 为 flac 已覆盖，这里额外处理无后缀场景见下
        }
        if (scenario === 'flac-no-ext' && u === FLAC_URL) {
          return makeResp(200, { 'content-type': 'audio/x-flac', 'content-length': '44000000' }, '', 'https://cdn.example.com/stream/12345?token=abc');
        }
        if (scenario === 'flac-redirect' && u === FLAC_URL) {
          return makeResp(200, { 'content-type': 'audio/x-flac', 'content-length': '44000000' }, '', 'https://car-er.kuwo.cn/real/SONG_9.FLAC?from=kw');
        }
        if (u.endsWith('.mp3')) {
          return makeResp(200, { 'content-type': 'audio/mpeg', 'content-length': '10000000' }, '', u);
        }
        if (scenario === 'html-err') {
          return makeResp(200, { 'content-type': 'text/html' }, '<html></html>', u);
        }
        return makeResp(200, { 'content-type': 'audio/x-flac', 'content-length': '44000000' }, '', u);
      },
    },
  };

  activate(host);
  const song = { source: scenario === 'kuwo-source' ? 'kuwo' : 'qq', title: '木头的心', artist: '周思涵', durationMs: 260000 };
  const out = await cap.getAudioSource(song, scenario === 'no-pref' ? undefined : (scenario.startsWith('pref-') ? scenario.slice(5) : 'lossless'));
  return { qualities: cap.qualities, kwLevels, out };
}

(async () => {
  const scenarios = [
    'pref-lossless', 'pref-high', 'pref-standard', 'no-pref',
    'mp3-track', 'flac-no-ext', 'flac-redirect', 'html-err', 'kuwo-source',
  ];
  const results = {};
  for (const s of scenarios) {
    try {
      results[s] = { ok: true, value: await runOne(s) };
    } catch (e) {
      results[s] = { ok: false, error: String(e && e.message || e), code: e && e.code };
    }
  }
  process.stdout.write(JSON.stringify(results));
})();
''';
      final runnerPath = '${dir.path}/runner.cjs';
      File(runnerPath).writeAsStringSync(runner);
      final res = await Process.run('node', <String>[runnerPath, pluginPath]);
      expect(res.exitCode, 0, reason: '${res.stderr}');
      final data = (jsonDecode(res.stdout as String) as Map)
          .cast<String, dynamic>();
      Map<String, dynamic> val(String k) =>
          ((data[k] as Map)['value'] as Map).cast<String, dynamic>();
      Map<String, dynamic> outOf(String k) =>
          (val(k)['out'] as Map).cast<String, dynamic>();

      for (final k in [
        'pref-lossless',
        'pref-high',
        'pref-standard',
        'no-pref',
        'mp3-track',
        'flac-no-ext',
        'flac-redirect',
        'kuwo-source',
      ]) {
        expect(data[k]['ok'], isTrue, reason: '场景 $k 应成功：${data[k]}');
      }

      // qualities 声明含 lossless
      final qs = (val('pref-lossless')['qualities'] as List).cast<String>();
      expect(qs, containsAll(<String>['standard', 'high', 'lossless']));

      // 档位参数：lossless 传 lossless，其余保持 exhigh
      expect((val('pref-lossless')['kwLevels'] as List).single, 'lossless');
      expect((val('pref-high')['kwLevels'] as List).single, 'exhigh');
      expect((val('pref-standard')['kwLevels'] as List).single, 'exhigh');
      expect((val('no-pref')['kwLevels'] as List).single, 'exhigh');

      // FLAC 识别：后缀 .flac + audio/x-flac
      final flacOut = outOf('pref-lossless');
      expect(flacOut['format'], 'flac');
      expect(flacOut['partial'], isFalse);
      expect((flacOut['bitrate'] as num) > 0, isTrue);
      expect(flacOut['headers'], isA<Map>());

      // 无 .flac 后缀重定向链接按 Content-Type 判 flac
      expect(outOf('flac-no-ext')['format'], 'flac');
      // 大写 .FLAC?query 后缀识别 flac
      expect(outOf('flac-redirect')['format'], 'flac');

      // lossless 偏好下上游回落 MP3：如实报 mp3，不冒充无损
      final mp3Out = outOf('mp3-track');
      expect(mp3Out['format'], 'mp3');
      expect((val('mp3-track')['kwLevels'] as List).single, 'lossless');

      // 非音频响应（text/html）拒绝返回
      expect(data['html-err']['ok'], isFalse);

      // 跨源 kuwo DTO 也能正常无损取流
      expect(outOf('kuwo-source')['format'], 'flac');

      // 宿主 playUrlFromAudioSourceDto 消费插件 flac 结果：
      // 插件未标 bitrateVerified 时会走一次宿主 probe，probe 识别 flac 后 PlayUrl 仍为 flac。
      var probeCalled = 0;
      final track = Track(
        id: 'qq:test',
        source: MusicSource.qq,
        title: '木头的心',
        artist: '周思涵',
        ref: 'test',
        duration: 260,
      );
      final p1 = await playUrlFromAudioSourceDto(
        flacOut,
        track: track,
        probe:
            (url, {required seconds, required format, required headers}) async {
              probeCalled++;
              expect(format, 'flac');
              return const PlayUrl(
                url: 'https://car-er.kuwo.cn/test/F000123_1.flac',
                format: 'flac',
                bitrate: 1350000,
              );
            },
      );
      expect(probeCalled, 1);
      expect(p1.format, 'flac');
      expect(p1.bitrate, 1350000);
      expect(p1.partial, isFalse);

      // 宿主不重复探测时（probe 传 null）：保留插件 flac 判定
      final p2 = await playUrlFromAudioSourceDto(
        flacOut,
        track: track,
        probe: null,
      );
      expect(p2.format, 'flac');
      expect(p2.partial, isFalse);
    });
  });
}
