import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/plugins/manager/plugin_package.dart';
import 'package:kesong/features/plugins/models/plugin_manifest.dart';
import 'package:kesong/features/plugins/models/plugin_signature.dart';

void main() {
  group('内置 QQ 音乐补源 1.0.0 插件包', () {
    test('包名、版本、官方签名与内置资产一致', () async {
      final file = File('assets/plugins/kesong-qqbackup-1.0.0.mplugin');
      expect(file.existsSync(), isTrue);
      final pkg = parsePluginPackage(file.readAsBytesSync());
      final manifest = PluginManifest.parse(
        pkg.manifestJson,
        allowReservedSourceIds: true,
      );
      expect(manifest.id, 'kesong-qqbackup');
      expect(manifest.version, '1.0.0');
      expect(manifest.sources.single.id, 'qqbackup');
      final sig = PluginSignatureFile.parseBytes(
        pkg.files[kPluginSignatureFileName]!,
      );
      expect(sig.signer.isOfficial, isTrue);
      await sig.verifyAgainstDigest(contentDigestFromFiles(pkg.files));
      expect(
        File('assets/plugins/kesong-vkeys-1.0.2.mplugin').existsSync(),
        isFalse,
      );
    });

    test('Node 真实执行 index.js：cyapi 换 key、巡回寺 M4A 兜底与双失败汇总', () async {
      ProcessResult? nodeVer;
      try {
        nodeVer = await Process.run('node', <String>['--version']);
      } catch (_) {}
      if (nodeVer == null || nodeVer.exitCode != 0) {
        markTestSkipped('本机没有 node，跳过 QQ 补源插件真实执行测试');
        return;
      }

      final pkg = parsePluginPackage(
        File('assets/plugins/kesong-qqbackup-1.0.0.mplugin').readAsBytesSync(),
      );
      final jsSource = utf8.decode(pkg.files['index.js']!);
      final dir = Directory.systemTemp.createTempSync('kesong_qqbackup_test_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final pluginPath = '${dir.path}/qqbackup.js';
      File(pluginPath).writeAsStringSync(jsSource);

      final runner = r'''
const plugin = require(process.argv[2]);
const FLAC_HEAD = [102, 76, 97, 67, 0, 0, 0, 22];
const MP3_HEAD = [0x49, 0x44, 0x33, 3, 0, 0, 0, 0];
const M4A_HEAD = [0, 0, 0, 32, 102, 116, 121, 112, 109, 112, 52, 50];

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
        if (reg.id === 'qqbackup') cap = reg.capabilities['playback.audio@1'];
      },
      error: (code, msg) => { const e = new Error(msg); e.code = code; return e; },
    },
    net: {
      fetch: async (url, opts) => {
        const entry = { url: String(url), method: (opts && opts.method) || 'GET', query: (opts && opts.query) || null, headers: (opts && opts.headers) || {} };
        calls.push(entry);
        if (url.indexOf('cyapi.top') >= 0) {
          if (mode !== 'cyapi') {
            return mode === 'both-fail'
              ? makeResp(502, {}, 'bad gateway')
              : makeResp(200, {'content-type': 'application/json'}, JSON.stringify({ error: 'key invalid' }));
          }
          if (opts.query.apikey.startsWith('1ffdf')) return makeResp(503, {}, 'busy');
          return makeResp(200, {'content-type': 'application/json'}, JSON.stringify({ url: 'http://isure6.stream.qqmusic.qq.com/M800-full.mp3' }));
        }
        if (url.indexOf('api.xunhuisi.store') >= 0) {
          if (mode === 'both-fail') {
            return makeResp(200, {'content-type': 'application/json'}, JSON.stringify({ code: 500, msg: '无版权' }));
          }
          return makeResp(200, {'content-type': 'application/json'}, JSON.stringify({ code: 200, music_url: 'http://isure6.stream.qqmusic.qq.com/M500-xun.m4a' }));
        }
        if (url.indexOf('M800-full.mp3') >= 0) {
          return makeResp(206, { 'content-type': 'audio/mpeg', 'content-range': 'bytes 0-63/10792943' }, '', MP3_HEAD);
        }
        if (url.indexOf('M500-xun.m4a') >= 0) {
          return makeResp(206, { 'content-type': 'audio/mp4', 'content-range': 'bytes 0-63/6519764' }, '', M4A_HEAD);
        }
        return makeResp(404, {}, 'not found');
      },
    },
  };
  plugin.activate(host);
  const song = { id: '0039MnYb0qxYhV', durationMs: 269000 };
  const out = { result: null, error: null, calls };
  try {
    out.result = await cap.getAudioSource(song, 'lossless');
  } catch (e) {
    out.error = { code: e.code, message: e.message };
  }
  out.calls = calls;
  return out;
}

(async () => {
  const out = {
    cyapi: await runScenario('cyapi'),
    fallback: await runScenario('xunhuisi'),
    bothFail: await runScenario('both-fail'),
  };
  process.stdout.write(JSON.stringify(out));
})().catch((e) => { console.error(e); process.exit(2); });
''';
      final scriptPath = '${dir.path}/run.js';
      File(scriptPath).writeAsStringSync(runner);
      final res = await Process.run('node', <String>[scriptPath, pluginPath]);
      expect(res.exitCode, 0, reason: 'node stderr: ${res.stderr}');
      final out = jsonDecode(res.stdout as String) as Map<String, dynamic>;

      final cyapi = out['cyapi'] as Map<String, dynamic>;
      expect(cyapi['error'], isNull);
      final cyapiResult = cyapi['result'] as Map<String, dynamic>;
      expect(cyapiResult['format'], 'mp3');
      expect(cyapiResult['bitrate'], 321000);
      expect(
        cyapiResult['url'],
        'https://isure6.stream.qqmusic.qq.com/M800-full.mp3',
      );
      expect((cyapiResult['headers'] as Map)['Referer'], 'https://y.qq.com/');
      final cyapiKeys = (cyapi['calls'] as List<dynamic>)
          .where((c) => (c as Map)['url'].toString().contains('cyapi.top'))
          .map((c) => ((c as Map)['query'] as Map)['apikey'])
          .toList();
      expect(cyapiKeys, hasLength(2));
      expect(
        (cyapi['calls'] as List<dynamic>).any(
          (c) => (c as Map)['url'].toString().contains('xunhuisi'),
        ),
        isFalse,
      );

      final fallback = out['fallback'] as Map<String, dynamic>;
      expect(fallback['error'], isNull);
      final fallbackResult = fallback['result'] as Map<String, dynamic>;
      expect(fallbackResult['format'], 'm4a');
      expect(fallbackResult['bitrate'], 194000);
      expect(
        fallbackResult['url'],
        'https://isure6.stream.qqmusic.qq.com/M500-xun.m4a',
      );

      final bothFail = out['bothFail'] as Map<String, dynamic>;
      expect(bothFail['error'], isNotNull);
      expect((bothFail['error'] as Map)['code'], 'no-stream');
      expect((bothFail['error'] as Map)['message'], contains('cyapi：HTTP 502'));
      expect((bothFail['error'] as Map)['message'], contains('巡回寺：无版权'));
    });
  });
}
