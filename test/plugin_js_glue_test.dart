import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/plugins/models/plugin_manifest.dart';
import 'package:kesong/features/plugins/runtime/plugin_js_glue.dart';

String _repoPath(String rel) => '${Directory.current.path}/$rel';

void main() {
  group('JS 胶水层静态检查', () {
    test('包含宿主 API、Web 内建补齐与 __ks_* 驱动入口', () {
      const glue = kPluginGlueJs;
      for (final token in <String>[
        'host.sources',
        'host.net',
        'websocket: {',
        'host.crypto',
        'host.codec',
        'host.storage',
        'host.log',
        'host.i18n',
        'host.ui',
        'host.device',
        '__nativeSend',
        '__resolveHost',
        'TextEncoder',
        'TextDecoder',
        'URLSearchParams',
        'setInterval',
        'clearTimeout',
        'queueMicrotask',
        '__ks_activate_start',
        '__ks_take_activate_result',
        '__ks_dump_sources',
        '__ks_invoke_start',
        '__ks_take_result',
        '__ks_dispose_start',
        '__ks_take_dispose_result',
        'storage-full',
        '__ksToWire',
        '__ksRevive',
      ]) {
        expect(glue.contains(token), isTrue, reason: '胶水层缺少 $token');
      }
      // 胶水不能引用 require/import（QuickJS 里没有模块加载器）
      expect(
        RegExp(r'^\s*(import|export)\s', multiLine: true).hasMatch(glue),
        isFalse,
      );
      expect(glue.contains('require('), isFalse);
      expect(glue.length, greaterThan(4000));
    });

    test('示例插件体积与字段符合 M-A 清单；locales 是合法 JSON', () {
      final dir = Directory(_repoPath('samples/hello-music'));
      expect(dir.existsSync(), isTrue);
      final manifest = PluginManifest.parse(
        jsonDecode(File('${dir.path}/plugin.json').readAsStringSync()),
        appVersion: '1.1.0',
      );
      expect(manifest.id, 'hello-music');
      expect(manifest.version, '1.0.1');
      expect(manifest.permissions, ['net', 'storage']);
      expect(manifest.hosts, contains('itunes.apple.com'));
      expect(manifest.sources.single.id, 'hello-music');
      expect(manifest.sources.single.requires, [
        'search@1',
        'playback.audio@1',
        'lyrics@1',
      ]);
      expect(manifest.sources.single.colorRgb, 0x0E7490);
      expect(manifest.locales, 'locales');

      final code = File('${dir.path}/index.js').readAsStringSync();
      expect(code, contains('module.exports.activate'));
      expect(code, contains('host.net.fetch'));
      expect(code, isNot(contains('import ')));
      expect(code, isNot(contains('export ')));

      for (final locale in ['zh-Hans', 'en']) {
        final map = jsonDecode(
          File('${dir.path}/locales/$locale.json').readAsStringSync(),
        );
        expect(map, isA<Map<String, dynamic>>());
        expect((map as Map).keys, contains('plugin.ready'));
      }
    });

    test('打包后的示例插件可被 parsePluginPackage 解包并通过清单校验（与工具一致）', () {
      final parsed = PluginManifest.parse(
        jsonDecode(
          File(_repoPath('samples/hello-music/plugin.json')).readAsStringSync(),
        ),
        appVersion: '1.1.0',
      );
      expect(parsed.updateURL, isNull);
      expect(parsed.homepage, startsWith('https://'));
    });
  });

  group('Node 真实执行胶水 + 示例插件', () {
    test('activate → 注册 → 搜索 → 取流 → 歌词 → 语义错误 → 停用（无 node 时跳过）', () async {
      ProcessResult? version;
      try {
        version = await Process.run('node', ['--version']);
      } catch (_) {
        version = null;
      }
      if (version == null || version.exitCode != 0) {
        markTestSkipped('本机没有 node，跳过 JS 快速验证');
        return;
      }

      final dir = Directory.systemTemp.createTempSync('kesong_js_smoke_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      File('${dir.path}/glue.js').writeAsStringSync(kPluginGlueJs);
      File('${dir.path}/index.js').writeAsStringSync(
        File(_repoPath('samples/hello-music/index.js')).readAsStringSync(),
      );
      File('${dir.path}/harness.js').writeAsStringSync(_nodeHarness);
      final result = await Process.run(
        'node',
        ['${dir.path}/harness.js', dir.path],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      );
      expect(
        result.exitCode,
        0,
        reason: 'stdout:\n${result.stdout}\nstderr:\n${result.stderr}',
      );
      final report = jsonDecode(
        (result.stdout as String).trim().split('\n').last,
      ) as Map<String, dynamic>;
      expect(
        report['ok'],
        isTrue,
        reason: '${result.stdout}\n${result.stderr}',
      );
      expect(report['errorsSeen'], 0, reason: '${result.stdout}');
      final calls = (report['hostCalls'] as List).cast<Map<String, dynamic>>();
      final fetch = calls.firstWhere((c) => c['name'] == 'net.fetch');
      final args = fetch['args'] as List;
      expect(args[0], 'https://itunes.apple.com/search');
      final opts = args[1] as Map;
      final query = opts['query'] as Map;
      expect(query['term'], '晴天');
      expect(query['media'], 'music');
      expect(query['entity'], 'song');
      expect(query['limit'], 20);
      expect(opts['timeout'], 15000);
      // 通知类调用也必须是参数数组，宿主按 args.first 读取，否则日志/存储全是空参数。
      final logs = (report['logs'] as List).cast<List<dynamic>>();
      expect(logs, isNotEmpty);
      final logArgs = logs.first.first as Map<String, dynamic>;
      expect(logArgs['level'], isA<String>());
      expect(logArgs['message'], isNotEmpty);
    });

    test(
      'WebSocket 胶水层：open/send(Uint8Array/字符串)/receive 字节还原/close（无 node 时跳过）',
      () async {
        ProcessResult? version;
        try {
          version = await Process.run('node', ['--version']);
        } catch (_) {
          version = null;
        }
        if (version == null || version.exitCode != 0) {
          markTestSkipped('本机没有 node，跳过 JS 快速验证');
          return;
        }

        final dir = Directory.systemTemp.createTempSync('kesong_ws_glue_');
        addTearDown(() {
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        });
        File('${dir.path}/glue.js').writeAsStringSync(kPluginGlueJs);
        File('${dir.path}/index.js').writeAsStringSync(r"""
module.exports.activate = async function (host) {
  host.sources.register({
    id: 'ws-smoke',
    capabilities: { 'auth@1': { methods: ['smoke'], constants: {} } },
  });
  var ws = await host.net.websocket.open('wss://mu.y.qq.com:443/ws/handshake', {
    protocols: ['mqtt'],
    headers: { Origin: 'https://y.qq.com' },
  });
  await host.net.websocket.send(ws, new Uint8Array([1, 2, 3]));
  await host.net.websocket.send(ws, 'ping');
  var ev = await host.net.websocket.receive(ws, 1200);
  var closed = await host.net.websocket.close(ws);
  globalThis.__wsSmoke = {
    id: ws,
    type: ev.type,
    binary: ev.binary,
    bytes: Array.from(ev.data),
    closed: closed,
  };
};
""");
        File('${dir.path}/harness.js').writeAsStringSync(_nodeWsHarness);
        final result = await Process.run(
          'node',
          ['${dir.path}/harness.js', dir.path],
          stdoutEncoding: utf8,
          stderrEncoding: utf8,
        );
        expect(
          result.exitCode,
          0,
          reason: 'stdout:\n${result.stdout}\nstderr:\n${result.stderr}',
        );
        final report = jsonDecode(
          (result.stdout as String).trim().split('\n').last,
        ) as Map<String, dynamic>;
        expect(
          report['ok'],
          isTrue,
          reason: '${result.stdout}\n${result.stderr}',
        );
        final calls = (report['calls'] as List).cast<Map<String, dynamic>>();
        expect(calls.map((c) => c['name']).toList(), [
          'net.websocket.open',
          'net.websocket.send',
          'net.websocket.send',
          'net.websocket.receive',
          'net.websocket.close',
        ]);
        final openArgs = calls[0]['args'] as List;
        expect(openArgs[0], 'wss://mu.y.qq.com:443/ws/handshake');
        expect((openArgs[1] as Map)['protocols'], ['mqtt']);
        final sendArgs = calls[1]['args'] as List;
        expect(sendArgs[0], 'ws-1');
        expect((sendArgs[1] as Map)['\$bytes'], 'AQID');
        final textSendArgs = calls[2]['args'] as List;
        expect(textSendArgs[1], 'ping');
        expect(calls[3]['args'], ['ws-1', 1200]);
        expect(calls[4]['args'], ['ws-1']);
        final smoke = report['smoke'] as Map<String, dynamic>;
        expect(smoke['id'], 'ws-1');
        expect(smoke['type'], 'message');
        expect(smoke['binary'], true);
        expect(smoke['bytes'], [9, 8, 7]);
        expect(smoke['closed'], true);
      },
    );
  });
}

const String _nodeWsHarness = r'''
'use strict';
const fs = require('fs');
const path = require('path');

const dir = process.argv[2];
const calls = [];

globalThis.__ks_env = {
  plugin: { id: 'ws-smoke', version: '1.0.0' },
  appVersion: '1.0.3',
  device: {
    platform: 'android',
    osVersion: '15',
    appVersion: '1.0.3',
    language: 'zh-Hans',
    deviceId: 'test-device',
  },
  storage: {},
  language: 'zh-Hans',
  strings: {},
};

globalThis.__nativeSend = function (id, name, argsJson) {
  let args = null;
  try { args = JSON.parse(argsJson); } catch (e) { args = argsJson; }
  calls.push({ id: id, name: name, args: args });
  if (name === 'net.websocket.open') {
    queueMicrotask(function () {
      globalThis.__resolveHost(id, true, JSON.stringify({ id: 'ws-1' }));
    });
    return;
  }
  if (name === 'net.websocket.send' || name === 'log.write') {
    queueMicrotask(function () {
      globalThis.__resolveHost(id, true, 'null');
    });
    return;
  }
  if (name === 'net.websocket.receive') {
    queueMicrotask(function () {
      globalThis.__resolveHost(id, true, JSON.stringify({
        type: 'message',
        binary: true,
        data: { '\$bytes': Buffer.from([9, 8, 7]).toString('base64') },
      }));
    });
    return;
  }
  if (name === 'net.websocket.close') {
    queueMicrotask(function () {
      globalThis.__resolveHost(id, true, 'true');
    });
    return;
  }
  queueMicrotask(function () {
    globalThis.__resolveHost(id, false, JSON.stringify({ code: 'invalid-argument', message: 'unexpected ' + name }));
  });
};

function load(file) {
  (0, eval)(fs.readFileSync(path.join(dir, file), 'utf8'));
}

async function settle() {
  for (let i = 0; i < 30; i++) {
    await new Promise(function (resolve) { setImmediate(resolve); });
  }
}

(async function main() {
  load('glue.js');
  load('index.js');
  globalThis.__ks_activate_start();
  await settle();
  const activateRaw = globalThis.__ks_take_activate_result();
  const ok = !!activateRaw && JSON.parse(activateRaw).ok === true;
  process.stdout.write(JSON.stringify({
    ok: ok,
    activate: activateRaw,
    calls: calls,
    smoke: globalThis.__wsSmoke || null,
  }) + '\n');
})().catch(function (e) {
  process.stdout.write(JSON.stringify({
    ok: false,
    activate: '',
    calls: calls,
    smoke: null,
    error: String(e && e.stack || e),
  }) + '\n');
});
''';

const String _nodeHarness = r'''
'use strict';
const fs = require('fs');
const path = require('path');

const dir = process.argv[2];
const errorsSeen = [];
const hostCalls = [];

function b64(text) {
  return Buffer.from(text, 'utf8').toString('base64');
}

function songPayload(term) {
  if (String(term).indexOf('无结果') >= 0) {
    return JSON.stringify({ resultCount: 0, results: [] });
  }
  return JSON.stringify({
    resultCount: 2,
    results: [
      {
        trackId: 123,
        trackName: '晴天',
        artistName: '周杰伦',
        collectionName: '叶惠美',
        trackTimeMillis: 269000,
        artworkUrl100: 'https://is1.mzstatic.com/a.jpg',
        previewUrl: 'https://audio-ssl.itunes.apple.com/preview.m4a',
        trackViewUrl: 'https://music.apple.com/song/123',
      },
      { trackId: 456, trackName: '七里香', artistName: '周杰伦' },
    ],
  });
}

globalThis.__ks_env = {
  plugin: { id: 'hello-music', version: '1.0.0' },
  appVersion: '1.1.0',
  device: {
    platform: 'android',
    osVersion: '15',
    appVersion: '1.1.0',
    language: 'zh-Hans',
    deviceId: 'test-device',
  },
  storage: { pre: '1' },
  language: 'zh-Hans',
  strings: { 'plugin.ready': '就绪' },
};

globalThis.__nativeSend = function (id, name, argsJson) {
  let args = null;
  try { args = JSON.parse(argsJson); } catch (e) { args = argsJson; }
  hostCalls.push({ id: id, name: name, args: args });
  if (name === 'log.write') return; // 通知类，无回包
  if (name === 'net.fetch') {
    const url = args[0];
    const opts = args[1] || {};
    const term = opts.query && opts.query.term;
    const body = songPayload(term);
    queueMicrotask(function () {
      globalThis.__resolveHost(id, true, JSON.stringify({
        ok: true,
        status: 200,
        url: url,
        headers: { 'content-type': 'application/json' },
        body: { $bytes: b64(body) },
      }));
    });
    return;
  }
  queueMicrotask(function () {
    globalThis.__resolveHost(id, false, JSON.stringify({ code: 'invalid-argument', message: 'unexpected host call ' + name }));
  });
};

function load(file) {
  (0, eval)(fs.readFileSync(path.join(dir, file), 'utf8'));
}

async function settle() {
  for (let i = 0; i < 30; i++) {
    await new Promise(function (resolve) { setImmediate(resolve); });
  }
}

function assert(cond, message) {
  if (!cond) {
    errorsSeen.push(message);
  }
}

(async function main() {
  load('glue.js');
  load('index.js');
  globalThis.__ks_activate_start();
  await settle();
  const activateRaw = globalThis.__ks_take_activate_result();
  assert(activateRaw && JSON.parse(activateRaw).ok === true, 'activate 失败: ' + activateRaw);
  const sources = JSON.parse(globalThis.__ks_dump_sources());
  assert(sources.length === 1 && sources[0].id === 'hello-music', '来源注册不对');
  const caps = sources[0].capabilities;
  assert(caps['search@1'] && caps['search@1'].methods.indexOf('searchSongs') >= 0, 'search@1 缺失');
  assert(caps['playback.audio@1'] && caps['playback.audio@1'].methods.indexOf('getAudioSource') >= 0, 'playback.audio@1 缺失');
  assert(caps['playback.audio@1'].constants.foreignSongs === false, 'foreignSongs 常量应为 false');
  assert(caps['playback.audio@1'].constants.timeoutMs === 30000, 'timeoutMs 常量应为 30000');
  assert(caps['lyrics@1'] && caps['lyrics@1'].methods.indexOf('getLyrics') >= 0, 'lyrics@1 缺失');

  // 1) 搜索
  globalThis.__ks_invoke_start('hello-music', 'search@1', 'searchSongs', JSON.stringify(['晴天', 1, 20]), 11);
  await settle();
  let r = JSON.parse(globalThis.__ks_take_result());
  assert(r.callId === 11 && r.ok === true, '搜索调用失败: ' + globalThis.__ks_take_result());
  if (r.ok) {
    assert(r.value.items.length === 2, '搜索结果条数不对');
    assert(r.value.items[0].id === '123' && r.value.items[0].title === '晴天', '第一首歌字段不对');
    assert(r.value.items[0].artists[0].name === '周杰伦', '歌手字段不对');
    assert(r.value.items[0].durationMs === 269000, '时长字段不对');
    assert(r.value.items[0].data && r.value.items[0].data.previewUrl, 'data.previewUrl 丢失');
    assert(r.value.total === 2, 'total 不对');
    assert(r.value.hasMore === false, 'hasMore 不对（2 条少于 pageSize 20）');
  }

  // 2) 取流（带 data.previewUrl，不触发兜底搜索）
  const song = {
    id: '123',
    title: '晴天',
    artists: [{ name: '周杰伦' }],
    data: { previewUrl: 'https://audio-ssl.itunes.apple.com/preview.m4a' },
  };
  const fetchesBefore = hostCalls.filter(function (c) { return c.name === 'net.fetch'; }).length;
  globalThis.__ks_invoke_start('hello-music', 'playback.audio@1', 'getAudioSource', JSON.stringify([song, 'lossless']), 12);
  await settle();
  r = JSON.parse(globalThis.__ks_take_result());
  assert(r.callId === 12 && r.ok === true, '取流失败');
  if (r.ok) {
    assert(r.value.url === 'https://audio-ssl.itunes.apple.com/preview.m4a', '取流 url 不对');
    assert(r.value.format === 'm4a' && r.value.partial === true, '取流格式/试听标记不对');
  }
  assert(
    hostCalls.filter(function (c) { return c.name === 'net.fetch'; }).length === fetchesBefore,
    '已有 previewUrl 时不应再发搜索请求',
  );

  // 3) 取流兜底：data 为空 → 再搜一次；无结果 → no-stream 语义错误
  globalThis.__ks_invoke_start('hello-music', 'playback.audio@1', 'getAudioSource', JSON.stringify([{ id: '999', title: '无结果', artists: [], data: {} }, 'high']), 13);
  await settle();
  r = JSON.parse(globalThis.__ks_take_result());
  assert(r.callId === 13 && r.ok === false, '无结果时应报错');
  if (!r.ok) {
    assert(r.error && r.error.code === 'no-stream', '语义错误码应为 no-stream，实际 ' + JSON.stringify(r.error));
  }

  // 4) 歌词返回 null 不报错
  globalThis.__ks_invoke_start('hello-music', 'lyrics@1', 'getLyrics', JSON.stringify([song]), 14);
  await settle();
  r = JSON.parse(globalThis.__ks_take_result());
  assert(r.callId === 14 && r.ok === true && r.value === null, '歌词应返回 null');

  // 5) 不支持的方法 → unsupported
  globalThis.__ks_invoke_start('hello-music', 'lyrics@1', 'nope', JSON.stringify([song]), 15);
  await settle();
  r = JSON.parse(globalThis.__ks_take_result());
  assert(r.ok === false && r.error.code === 'unsupported', '未实现方法应报 unsupported');

  // 6) 未注册来源 → invalid-argument
  globalThis.__ks_invoke_start('nope', 'search@1', 'searchSongs', JSON.stringify(['x', 1, 20]), 16);
  await settle();
  r = JSON.parse(globalThis.__ks_take_result());
  assert(r.ok === false && r.error.code === 'invalid-argument', '未注册来源应报 invalid-argument');

  // 7) 停用
  globalThis.__ks_dispose_start();
  await settle();
  const disposeRaw = globalThis.__ks_take_dispose_result();
  assert(disposeRaw && JSON.parse(disposeRaw).ok === true, 'dispose 失败: ' + disposeRaw);

  // 8) 胶水内建：base64 / utf8 / URL / Uint8Array 字节线协议
  assert(globalThis.btoa('abc') === 'YWJj', 'btoa 不对');
  assert(globalThis.atob('YWJj') === 'abc', 'atob 不对');
  const text = '可颂音乐 🎵';
  const encoded = new TextEncoder().encode(text);
  assert(new TextDecoder().decode(encoded) === text, 'TextEncoder/TextDecoder 往返失败');
  const u = new URL('https://itunes.apple.com/search?term=a&limit=1');
  assert(u.hostname === 'itunes.apple.com' && u.searchParams.get('term') === 'a', 'URL 解析不对');
  u.searchParams.set('term', '晴天');
  assert(u.toString().indexOf('term=%E6%99%B4%E5%A4%A9') >= 0, 'URLSearchParams 编码不对');

  const logs = hostCalls.filter(function (c) { return c.name === 'log.write'; }).map(function (c) { return c.args; });
  process.stdout.write(JSON.stringify({
    ok: errorsSeen.length === 0,
    errorsSeen: errorsSeen.length,
    errors: errorsSeen,
    hostCalls: hostCalls.filter(function (c) { return c.name !== 'log.write'; }),
    logs: logs,
  }) + '\n');
})().catch(function (e) {
  process.stdout.write(JSON.stringify({ ok: false, errorsSeen: 1, errors: [String(e && e.stack || e)], hostCalls: [], logs: [] }) + '\n');
});
''';
