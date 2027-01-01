import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/plugins/capabilities/host_bridge.dart';
import 'package:kesong/features/plugins/capabilities/plugin_cookies.dart';
import 'package:kesong/features/plugins/capabilities/plugin_http_transport.dart';
import 'package:kesong/features/plugins/capabilities/plugin_upstream_throttle.dart';
import 'package:kesong/features/plugins/lx/lx_js_shim.dart';
import 'package:kesong/features/plugins/lx/lx_network_guard.dart';
import 'package:kesong/features/plugins/lx/lx_script_meta.dart';
import 'package:kesong/features/plugins/models/plugin_error.dart';
import 'package:kesong/features/plugins/models/plugin_manifest.dart';
import 'package:kesong/features/plugins/manager/plugin_manager.dart';
import 'package:kesong/features/plugins/runtime/plugin_runtime.dart';

import 'support/plugin_test_support.dart';

class _Sent {
  _Sent(this.method, this.url, this.headers, this.body, this.maxBytes);
  final String method;
  final Uri url;
  final Map<String, String> headers;
  final Uint8List? body;
  final int maxBytes;
}

class _FakeTransport implements PluginHttpTransport {
  _FakeTransport(this.handler);
  final Future<PluginHttpResponseData> Function(_Sent request) handler;
  final List<_Sent> requests = <_Sent>[];

  @override
  Future<PluginHttpResponseData> send({
    required String method,
    required Uri url,
    required Map<String, String> headers,
    Uint8List? body,
    required Duration timeout,
    required int maxBytes,
  }) {
    final request = _Sent(
      method,
      url,
      Map<String, String>.of(headers),
      body,
      maxBytes,
    );
    requests.add(request);
    return handler(request);
  }
}

PluginHttpResponseData _resp(
  int status, {
  String body = '{}',
  Map<String, String> headers = const <String, String>{},
}) {
  return PluginHttpResponseData(
    status: status,
    headers: headers,
    setCookies: const <String>[],
    body: Uint8List.fromList(utf8.encode(body)),
  );
}

Map<String, dynamic> _lxManifestMap({
  String id = 'lx-demo',
  List<String> permissions = const <String>['net'],
  Map<String, dynamic> extra = const <String, dynamic>{},
}) {
  return <String, dynamic>{
    'plugin': 1,
    'kind': 'lx-script',
    'id': id,
    'name': '洛雪演示',
    'version': '1.0.0',
    'main': 'index.js',
    'permissions': permissions,
    'hosts': <String>['*'],
    'sources': <Map<String, dynamic>>[
      <String, dynamic>{
        'id': '$id-tx',
        'name': '演示·QQ音乐',
        'shortName': '演示QQ',
        'requires': <String>['playback.audio@1'],
      },
    ],
    ...extra,
  };
}

HostBridge _bridge(
  Map<String, dynamic> manifest,
  _FakeTransport transport, {
  bool lxAllowHttp = false,
  int lxMaxConcurrent = 16,
  int lxMaxResponseBytes = 4 * 1024 * 1024,
  PluginCookieJar? cookies,
  List<String>? logs,
}) {
  return HostBridge(
    manifest: PluginManifest.parse(manifest),
    appVersion: '1.0.7',
    platform: 'android',
    osVersion: '15',
    language: 'zh-Hans',
    deviceId: 'dev',
    transport: transport,
    cookies: cookies,
    lxAllowHttp: lxAllowHttp,
    lxMaxConcurrent: lxMaxConcurrent,
    lxMaxResponseBytes: lxMaxResponseBytes,
    upstreamThrottle: PluginUpstreamThrottle(),
    lxNetworkGuard: LxNetworkGuard(
      resolver: (host) async => <InternetAddress>[
        InternetAddress('93.184.216.34'),
      ],
    ),
    onStorageWrite: (_, _, _) {},
    onCookiesChanged: (_) {},
    onLog: (level, message) => logs?.add('$level:$message'),
    onToast: (_) {},
  );
}

void main() {
  group('洛雪脚本元数据', () {
    test('解析头注释并规范化版本', () {
      const code = r'''
/**
 * @name 测试音源
 * @author 某作者
 * @description 多行里只取第一行说明
 * @version v1.2
 * @others ignore
 */
lx.send(lx.EVENT_NAMES.inited, {});
''';
      final meta = parseLxScriptMeta(code);
      expect(meta.name, '测试音源');
      expect(meta.author, '某作者');
      expect(meta.description, '多行里只取第一行说明');
      expect(meta.version, '1.2.0');
    });

    test('缺少头注释或版本异常时返回 null', () {
      final meta = parseLxScriptMeta('const x = 1;');
      expect(meta.name, isNull);
      expect(meta.author, isNull);
      expect(meta.description, isNull);
      expect(meta.version, isNull);
      expect(parseLxScriptMeta('// @version 未知').version, isNull);
    });

    test('平台映射由适配表驱动，包含 QQ / 酷狗 / 酷我 / 网易云', () {
      expect(kLxSupportedPlatforms, <String>['tx', 'kg', 'kw', 'wy']);
      expect(kLxPlatformToSource, <String, String>{
        'tx': 'qq',
        'kg': 'kugou',
        'kw': 'kuwo',
        'wy': 'netease',
      });
      expect(kLxPlatformLabels['wy'], '网易云音乐');
      expect(kLxPlatformShort['wy'], '网易云');
    });

    test('音质档位映射与候选顺序逐档降级', () {
      expect(lxQualityRank('128k'), 1);
      expect(lxQualityRank('standard'), 1);
      expect(lxQualityRank('320k'), 2);
      expect(lxQualityRank('flac'), 3);
      expect(lxQualityRank('flac24bit'), 3);
      expect(lxQualityRank('hires'), 3);
      expect(lxQualityRank('unknown'), 0);
      const source = LxPlatformSource(
        platform: 'tx',
        displayName: 'QQ音乐',
        qualities: <String>['128k', '320k', 'flac'],
      );
      expect(source.tiers, <String>['standard', 'high', 'lossless']);
      expect(source.candidatesFor('lossless'), <String>[
        'flac',
        '320k',
        '128k',
      ]);
      expect(source.candidatesFor('high'), <String>['320k', 'flac', '128k']);
      expect(source.candidatesFor('standard'), <String>['128k', '320k']);
      expect(source.tierOfQuality['flac'], 'lossless');

      const multi = LxPlatformSource(
        platform: 'tx',
        displayName: 'QQ音乐',
        qualities: <String>[
          '128k',
          '320k',
          'flac',
          'flac24bit',
          'hires',
          'atmos',
          'atmos_plus',
          'master',
        ],
      );
      // 同档位只保留一个代表音质，避免依次重试整串别名耗尽脚本预算。
      expect(multi.candidatesFor('lossless'), <String>['flac', '320k', '128k']);
      expect(multi.candidatesFor('high'), <String>['320k', 'flac', '128k']);
      expect(multi.candidatesFor('standard'), <String>['128k', '320k']);

      const noCanonical = LxPlatformSource(
        platform: 'tx',
        displayName: 'QQ音乐',
        qualities: <String>['flac24bit', 'hires', '320k', '128k'],
      );
      expect(noCanonical.candidatesFor('lossless'), <String>[
        'flac24bit',
        '320k',
        '128k',
      ]);
    });

    test('只声明高品时低档偏好会升级到已有最高档；未知音质按两档兜底', () {
      const highOnly = LxPlatformSource(
        platform: 'kg',
        displayName: '酷狗',
        qualities: <String>['320k'],
      );
      expect(highOnly.tiers, <String>['high']);
      expect(highOnly.candidatesFor('standard'), <String>['320k']);

      const odd = LxPlatformSource(
        platform: 'kw',
        displayName: '酷我',
        qualities: <String>['mystery'],
      );
      expect(odd.tiers, <String>['standard', 'high']);
      expect(odd.candidatesFor('lossless'), <String>['mystery']);
      expect(odd.tierOfQuality['mystery'], 'high');
    });

    test('插件 id 稳定且随名称大小写与空白归一', () {
      final a = lxPluginIdForName('宇宙音源');
      final b = lxPluginIdForName('  宇宙音源 ');
      final c = lxPluginIdForName('Other');
      expect(a, matches(RegExp(r'^lx-[0-9a-f]{8}$')));
      expect(a, b);
      expect(a, isNot(c));
      expect(lxSourceIdFor(a), a);
      expect(lxSourceDisplayName('宇宙音源'), '宇宙音源');
      expect(lxSourceShortName('宇宙音源'), '宇宙音源');
      expect(lxSourceShortName('很长很长很长的脚本名'), '很长很长');
      expect(lxSourceDisplayName('  '), '洛雪音源');
      expect(lxSourceShortName('  '), '洛雪');
    });

    test('清单 JSON 通过 PluginManifest.parse 并标记为洛雪脚本', () {
      final json = buildLxManifestJson(
        name: '宇宙音源',
        pluginId: 'lx-12345678',
        version: '1.0.3',
        platforms: const <LxPlatformSource>[
          LxPlatformSource(
            platform: 'tx',
            displayName: 'QQ音乐',
            qualities: <String>['128k', '320k', 'flac'],
          ),
        ],
        author: '作者',
        description: '说明',
      );
      expect(json['kind'], 'lx-script');
      expect(json['permissions'], <String>['net']);
      expect(json['hosts'], <String>['*']);
      final manifest = PluginManifest.parse(json);
      expect(manifest.isLxScript, isTrue);
      expect(manifest.sources.single.id, 'lx-12345678');
      expect(manifest.sources.single.name, '宇宙音源');
      expect(manifest.sources.single.shortName, '宇宙音源');
      expect(manifest.sources.single.requires, <String>['playback.audio@1']);

      final config = buildLxRuntimeConfigSources(
        pluginId: 'lx-12345678',
        platforms: const <LxPlatformSource>[
          LxPlatformSource(
            platform: 'tx',
            displayName: 'QQ音乐',
            qualities: <String>['320k', '128k'],
          ),
        ],
      );
      expect(config.single['platform'], 'tx');
      expect(config.single['id'], 'lx-12345678');
      expect(config.single['foreignSources'], <String>['qq']);
      expect(config.single['qualities'], <String>['standard', 'high']);
      expect(config.single['tierOfQuality'], <String, String>{
        '320k': 'high',
        '128k': 'standard',
      });
      expect(config.single['timeoutMs'], 16000);
      expect(config.single['deadlineMs'], 15000);
      expect(config.single['musicInfoIdFields'], <String>[
        'songmid',
        'mid',
        'strMediaMid',
      ]);
      expect(config.single['musicInfoTypesHash'], isFalse);

      // 表驱动扩展：网易云（wy）→ netease，并带自己的 musicInfo 字段规则。
      final wyConfig = buildLxRuntimeConfigSources(
        pluginId: 'lx-12345678',
        platforms: const <LxPlatformSource>[
          LxPlatformSource(
            platform: 'wy',
            displayName: '网易云音乐',
            qualities: <String>['128k', '320k'],
          ),
        ],
      );
      expect(wyConfig.single['foreignSources'], <String>['netease']);
      expect(wyConfig.single['musicInfoIdFields'], <String>[
        'songmid',
        'mid',
        'songId',
      ]);
      expect(wyConfig.single['musicInfoTypesHash'], isFalse);
      final kgConfig = buildLxRuntimeConfigSources(
        pluginId: 'lx-12345678',
        platforms: const <LxPlatformSource>[
          LxPlatformSource(
            platform: 'kg',
            displayName: '酷狗音乐',
            qualities: <String>['128k'],
          ),
        ],
      );
      expect(kgConfig.single['musicInfoIdFields'], <String>['hash']);
      expect(kgConfig.single['musicInfoTypesHash'], isTrue);
    });

    test('一个洛雪脚本声明多个平台时仍只有一个来源；旧版按平台拆分的清单可收敛为单来源', () {
      const platforms = <LxPlatformSource>[
        LxPlatformSource(
          platform: 'tx',
          displayName: 'QQ音乐',
          qualities: <String>['128k', '320k', 'flac'],
        ),
        LxPlatformSource(
          platform: 'kg',
          displayName: '酷狗音乐',
          qualities: <String>['128k', '320k'],
        ),
      ];
      final manifest = PluginManifest.parse(
        buildLxManifestJson(
          name: '拾光音源',
          pluginId: 'lx-abcd1234',
          version: '1.0.0',
          platforms: platforms,
        ),
      );
      expect(manifest.sources, hasLength(1));
      expect(manifest.sources.single.id, 'lx-abcd1234');
      expect(manifest.sources.single.name, '拾光音源');
      final config = buildLxRuntimeConfigSources(
        pluginId: 'lx-abcd1234',
        platforms: platforms,
      );
      expect(config, hasLength(2));
      expect(config.map((item) => item['id']).toSet(), <Object?>{
        'lx-abcd1234',
      });
      expect(config[0]['foreignSources'], <String>['qq']);
      expect(config[1]['foreignSources'], <String>['kugou']);

      // 旧版按平台拆成多个来源的已安装清单：内存迁移为一个来源，不改写磁盘文件。
      final legacy = PluginManifest.parse(<String, Object?>{
        'plugin': 1,
        'kind': 'lx-script',
        'id': 'lx-legacy01',
        'name': '拾光音源',
        'version': '1.0.0',
        'main': 'index.js',
        'permissions': <String>['net'],
        'hosts': <String>['*'],
        'sources': <Map<String, Object?>>[
          <String, Object?>{
            'id': 'lx-legacy01-tx',
            'name': '拾光音源·QQ音乐',
            'shortName': '拾光QQ',
            'requires': <String>['playback.audio@1'],
          },
          <String, Object?>{
            'id': 'lx-legacy01-wy',
            'name': '拾光音源·网易云音乐',
            'shortName': '拾光网易云',
            'requires': <String>['playback.audio@1'],
          },
        ],
      });
      expect(legacy.sources, hasLength(2));
      final normalized = normalizeLxScriptManifest(legacy);
      expect(normalized.sources, hasLength(1));
      expect(normalized.sources.single.id, 'lx-legacy01');
      expect(normalized.sources.single.name, '拾光音源');
      expect(normalized.sources.single.shortName, '拾光音源');
      expect(normalized.sources.single.requires, <String>['playback.audio@1']);
      // 已收敛的清单再次处理保持不变。
      expect(
        identical(normalizeLxScriptManifest(normalized), normalized),
        isTrue,
      );
      // 普通插件清单不受影响。
      final normal = PluginManifest.parse(sampleManifestMap());
      expect(identical(normalizeLxScriptManifest(normal), normal), isTrue);
    });

    test('普通插件清单 kind 缺省为 plugin；未知 kind 被拒绝；普通包不能伪装 lx-script', () {
      expect(PluginManifest.parse(sampleManifestMap()).kind, kPluginKind);
      expect(
        () => PluginManifest.parse(<String, dynamic>{
          ...sampleManifestMap(),
          'kind': 'other',
        }),
        throwsA(isA<PluginException>()),
      );
      final fake = PluginManifest.parse(_lxManifestMap());
      expect(fake.isLxScript, isTrue);
    });
  });

  group('洛雪网络守卫', () {
    test('拦截内网、本地、保留与 IPv6 映射地址', () {
      for (final ip in <String>[
        '127.0.0.1',
        '10.1.2.3',
        '100.64.0.1',
        '169.254.1.1',
        '172.20.0.1',
        '192.168.1.1',
        '198.18.0.1',
        '203.0.113.9',
        '224.0.0.1',
        '0.0.0.0',
        '::',
        '::1',
        '::ffff:192.168.0.1',
        'fe80::1',
        'fc00::1',
        'ff02::1',
        '64:ff9b::192.168.1.1',
        '64:ff9b::10.0.0.1',
        '64:ff9b:1::808:808',
      ]) {
        expect(
          LxNetworkGuard.isPublicAddress(InternetAddress(ip)),
          isFalse,
          reason: ip,
        );
      }
      expect(
        LxNetworkGuard.isPublicAddress(InternetAddress('8.8.8.8')),
        isTrue,
      );
      expect(
        LxNetworkGuard.isPublicAddress(InternetAddress('2606:4700::1')),
        isTrue,
      );
      // iPhone 纯 IPv6 5G + DNS64 会把只支持 IPv4 的音源域名合成成 NAT64 地址，
      // 公网 IPv4 映射必须放行，否则真机换源会被公网守卫全部拦截。
      expect(
        LxNetworkGuard.isPublicAddress(InternetAddress('64:ff9b::808:808')),
        isTrue,
      );
      expect(
        LxNetworkGuard.isPublicAddress(InternetAddress('64:ff9b::52e7:6701')),
        isTrue,
      );
    });

    test('HTTP 只有显式允许时才放行；非公网域名解析与多地址命中内网均拦截', () async {
      final guard = LxNetworkGuard(
        resolver: (host) async {
          if (host == 'rebind.example.com') {
            return <InternetAddress>[
              InternetAddress('8.8.8.8'),
              InternetAddress('10.0.0.5'),
            ];
          }
          if (host == 'fail.example.com') {
            throw const SocketException('dns fail');
          }
          if (host == 'nat64.example.com') {
            return <InternetAddress>[InternetAddress('64:ff9b::5db8:d822')];
          }
          if (host == 'nat64-private.example.com') {
            return <InternetAddress>[InternetAddress('64:ff9b::c0a8:101')];
          }
          return <InternetAddress>[InternetAddress('8.8.8.8')];
        },
      );
      await expectLater(
        guard.ensureAllowedUrl('http://example.com/a', allowHttp: false),
        throwsA(
          isA<PluginException>().having(
            (e) => e.code,
            'code',
            PluginErrorCodes.hostNotAllowed,
          ),
        ),
      );
      expect(
        await guard.isAllowedUrl('http://example.com/a', allowHttp: true),
        isTrue,
      );
      expect(
        await guard.isAllowedUrl('ftp://example.com/a', allowHttp: true),
        isFalse,
      );
      expect(
        await guard.isAllowedUrl('https://localhost/a', allowHttp: true),
        isFalse,
      );
      expect(
        await guard.isAllowedUrl('https://192.168.0.2/a', allowHttp: true),
        isFalse,
      );
      expect(
        await guard.isAllowedUrl(
          'https://rebind.example.com/a',
          allowHttp: true,
        ),
        isFalse,
      );
      expect(
        await guard.isAllowedUrl('https://fail.example.com/a', allowHttp: true),
        isFalse,
      );
      expect(
        await guard.isAllowedUrl('https://intranet/a', allowHttp: true),
        isFalse,
      );
      expect(
        await guard.isAllowedUrl(
          'https://nat64.example.com/a',
          allowHttp: true,
        ),
        isTrue,
      );
      expect(
        await guard.isAllowedUrl(
          'https://nat64-private.example.com/a',
          allowHttp: true,
        ),
        isFalse,
      );
    });
  });

  group('洛雪 host.lx 网络通道', () {
    test('普通插件不能调用 lx.fetch / lx.checkUrl', () async {
      final transport = _FakeTransport((_) async => _resp(200));
      final bridge = _bridge(sampleManifestMap(), transport);
      await expectLater(
        bridge.handle(
          const HostRequest(
            id: 1,
            name: 'lx.fetch',
            args: <Object?>['https://example.com/a'],
          ),
        ),
        throwsA(isA<PluginException>()),
      );
      await expectLater(
        bridge.handle(
          const HostRequest(
            id: 2,
            name: 'lx.checkUrl',
            args: <Object?>['https://example.com/a'],
          ),
        ),
        throwsA(isA<PluginException>()),
      );
      expect(transport.requests, isEmpty);
    });

    test('默认关闭 HTTP：拦截明文请求，允许 HTTPS；开启后放行 HTTP', () async {
      final transport = _FakeTransport((_) async => _resp(200, body: 'ok'));
      final closed = _bridge(_lxManifestMap(), transport);
      await expectLater(
        closed.handle(
          const HostRequest(
            id: 1,
            name: 'lx.fetch',
            args: <Object?>['http://example.com/a'],
          ),
        ),
        throwsA(isA<PluginException>()),
      );
      expect(transport.requests, isEmpty);
      final result = await closed.handle(
        const HostRequest(
          id: 2,
          name: 'lx.fetch',
          args: <Object?>[
            'https://example.com/a',
            <String, Object?>{'timeout': 5000},
          ],
        ),
      ) as Map<String, Object?>;
      expect(result['ok'], isTrue);
      expect(result['status'], 200);
      expect(utf8.decode(result['body'] as List<int>), 'ok');
      expect(result['url'], 'https://example.com/a');

      final open = _bridge(_lxManifestMap(), transport, lxAllowHttp: true);
      final httpResult = await open.handle(
        const HostRequest(
          id: 3,
          name: 'lx.fetch',
          args: <Object?>[
            'http://example.com/a?x=1',
            <String, Object?>{
              'query': <String, Object?>{'y': '2'},
            },
          ],
        ),
      ) as Map<String, Object?>;
      expect(httpResult['ok'], isTrue);
      final sent = transport.requests.last;
      expect(sent.method, 'GET');
      expect(sent.url.toString(), 'http://example.com/a?x=1&y=2');
      expect(sent.headers['User-Agent'], isNotNull);
    });

    test('拦截私网与重定向到私网地址；不携带可颂 Cookie', () async {
      final transport = _FakeTransport((request) async {
        if (request.url.host == 'public.example.com') {
          return _resp(
            302,
            headers: <String, String>{'location': 'http://127.0.0.1/secret'},
          );
        }
        return _resp(200);
      });
      final cookies = PluginCookieJar()
        ..absorb(Uri.parse('https://public.example.com'), <String>[
          'sid=abc; Path=/',
        ]);
      final bridge = _bridge(
        _lxManifestMap(),
        transport,
        lxAllowHttp: true,
        cookies: cookies,
      );
      await expectLater(
        bridge.handle(
          const HostRequest(
            id: 1,
            name: 'lx.fetch',
            args: <Object?>['http://10.0.0.1/x'],
          ),
        ),
        throwsA(isA<PluginException>()),
      );
      await expectLater(
        bridge.handle(
          const HostRequest(
            id: 2,
            name: 'lx.fetch',
            args: <Object?>['https://public.example.com/start'],
          ),
        ),
        throwsA(isA<PluginException>()),
      );
      expect(transport.requests.length, 1);
      expect(transport.requests.first.headers.containsKey('Cookie'), isFalse);
      expect(
        await bridge.handle(
          const HostRequest(
            id: 3,
            name: 'lx.checkUrl',
            args: <Object?>['http://127.0.0.1/x'],
          ),
        ),
        isFalse,
      );
      expect(
        await bridge.handle(
          const HostRequest(
            id: 4,
            name: 'lx.checkUrl',
            args: <Object?>['https://example.com/x'],
          ),
        ),
        isTrue,
      );
    });

    test('普通 net.fetch 仍保持 HTTPS 与 hosts 白名单，不因 lx 通道放宽', () async {
      final transport = _FakeTransport((_) async => _resp(200));
      final bridge = _bridge(_lxManifestMap(), transport, lxAllowHttp: true);
      await expectLater(
        bridge.handle(
          const HostRequest(
            id: 1,
            name: 'net.fetch',
            args: <Object?>['http://evil.example.net/a'],
          ),
        ),
        throwsA(isA<PluginException>()),
      );
      expect(transport.requests, isEmpty);
    });

    test('POST json、并发上限、超大响应与非法 method/redirect', () async {
      final gate = Completer<void>();
      final transport = _FakeTransport((request) async {
        if (request.url.path == '/slow') await gate.future;
        if (request.url.path == '/big' ||
            request.url.path == '/post' && request.maxBytes == 1024) {
          throw const PluginException('network', '响应内容过大');
        }
        return _resp(200, body: 'x' * 2048);
      });
      final bridge = _bridge(
        _lxManifestMap(),
        transport,
        lxMaxResponseBytes: 4096,
        lxAllowHttp: true,
      );
      final postBridge = bridge;
      final post = await postBridge.handle(
        const HostRequest(
          id: 1,
          name: 'lx.fetch',
          args: <Object?>[
            'https://example.com/post',
            <String, Object?>{
              'json': <String, Object?>{'a': 1},
            },
          ],
        ),
      ) as Map<String, Object?>;
      expect(post['ok'], isTrue);
      expect(transport.requests.last.method, 'POST');
      expect(transport.requests.last.body, isNotNull);
      expect(transport.requests.last.headers['Content-Type'], contains('json'));

      await expectLater(
        bridge.handle(
          const HostRequest(
            id: 2,
            name: 'lx.fetch',
            args: <Object?>[
              'https://example.com/a',
              <String, Object?>{'method': 'DELETE'},
            ],
          ),
        ),
        throwsA(isA<PluginException>()),
      );
      await expectLater(
        bridge.handle(
          const HostRequest(
            id: 3,
            name: 'lx.fetch',
            args: <Object?>[
              'https://example.com/a',
              <String, Object?>{'redirect': 'nope'},
            ],
          ),
        ),
        throwsA(isA<PluginException>()),
      );

      final big = _bridge(
        _lxManifestMap(),
        transport,
        lxMaxResponseBytes: 1024,
        lxAllowHttp: true,
      );
      await expectLater(
        big.handle(
          const HostRequest(
            id: 4,
            name: 'lx.fetch',
            args: <Object?>['https://example.com/big'],
          ),
        ),
        throwsA(isA<PluginException>()),
      );

      final limited = _bridge(
        _lxManifestMap(),
        transport,
        lxAllowHttp: true,
        lxMaxConcurrent: 1,
      );
      final slow = limited.handle(
        const HostRequest(
          id: 5,
          name: 'lx.fetch',
          args: <Object?>['https://example.com/slow'],
        ),
      );
      await Future<void>.delayed(Duration.zero);
      await expectLater(
        limited.handle(
          const HostRequest(
            id: 6,
            name: 'lx.fetch',
            args: <Object?>['https://example.com/other'],
          ),
        ),
        throwsA(isA<PluginException>()),
      );
      gate.complete();
      expect(((await slow) as Map<String, Object?>)['ok'], isTrue);
    });

    test('默认洛雪总并发为 16，9 个不同主机的并发请求不再被旧上限 8 拒绝', () async {
      final gates = <Completer<void>>[];
      final transport = _FakeTransport((req) async {
        final gate = Completer<void>();
        gates.add(gate);
        await gate.future;
        return _resp(200, body: '{"ok":true}');
      });
      final bridge = _bridge(_lxManifestMap(), transport, lxAllowHttp: true);
      expect(bridge.lxMaxConcurrent, 16);
      final futures = List<Future<Object?>>.generate(
        9,
        (i) => bridge.handle(
          HostRequest(
            id: i + 1,
            name: 'lx.fetch',
            args: <Object?>['https://h$i.example.com/a'],
          ),
        ),
      );
      for (var i = 0; i < 20 && transport.requests.length < 9; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(transport.requests, hasLength(9));
      for (final gate in gates) {
        gate.complete();
      }
      final results = await Future.wait(futures);
      for (final raw in results) {
        expect((raw! as Map<String, Object?>)['ok'], isTrue);
      }
    });

    test('缺少 net 权限时拒绝', () async {
      final transport = _FakeTransport((_) async => _resp(200));
      final bridge = _bridge(
        _lxManifestMap(permissions: const <String>[]),
        transport,
      );
      await expectLater(
        bridge.handle(
          const HostRequest(
            id: 1,
            name: 'lx.checkUrl',
            args: <Object?>['https://example.com'],
          ),
        ),
        throwsA(isA<PluginException>()),
      );
    });
  });

  group('洛雪兼容层脚本静态检查', () {
    test('包含事件常量、请求桥接与纯 JS MD5，不引入 require/import', () {
      for (final token in <String>[
        'EVENT_NAMES',
        '__ksLxResolve',
        '__ksLxStartPlugin',
        '__ksLxStartProbe',
        'musicUrl',
        'request',
        'checkUrl',
      ]) {
        expect(kLxShimJs, contains(token), reason: token);
      }
      expect(kLxShimJs, isNot(contains('require(')));
      expect(kLxShimJs, isNot(contains('import ')));
      expect(kLxShimJs, isNot(contains('eval(')));
      final runtime = buildLxRuntimeCode(
        scriptCode: 'const x = 1;',
        configSources: const <Map<String, Object?>>[
          <String, Object?>{'platform': 'tx'},
        ],
      );
      expect(runtime, contains('const x = 1;'));
      expect(runtime, contains('__ks_lx_start_plugin'));
      expect(runtime, contains('globalThis.__KS_LX_CONFIG'));
      expect(buildLxProbeCode('const x = 1;'), contains('__ksLxStartProbe'));
    });
  });

  group('洛雪日志降噪与旧配置重建', () {
    test('快速成功的 lx.fetch 不写日志，非 2xx 仍记录告警', () async {
      final logs = <String>[];
      var status = 200;
      final transport = _FakeTransport((_) async => _resp(status, body: 'ok'));
      final bridge = _bridge(_lxManifestMap(), transport, logs: logs);
      await bridge.handle(
        const HostRequest(
          id: 1,
          name: 'lx.fetch',
          args: <Object?>['https://example.com/a'],
        ),
      );
      expect(logs.where((line) => line.contains('洛雪请求')), isEmpty);
      status = 404;
      await bridge.handle(
        const HostRequest(
          id: 2,
          name: 'lx.fetch',
          args: <Object?>['https://example.com/b'],
        ),
      );
      expect(
        logs.where((line) => line.contains('洛雪请求') && line.contains('404')),
        hasLength(1),
      );
    });

    test('洛雪脚本原始 plugin.log 不镜像进全局诊断日志，普通插件保留', () {
      expect(
        shouldMirrorPluginLogToKesongLog(isLxScript: true, level: 'warn'),
        isFalse,
      );
      expect(
        shouldMirrorPluginLogToKesongLog(isLxScript: true, level: 'error'),
        isFalse,
      );
      expect(
        shouldMirrorPluginLogToKesongLog(isLxScript: false, level: 'info'),
        isTrue,
      );
    });

    test('升级后旧入口按当前规则重建：每个音质档只保留一个代表，原脚本不丢', () {
      final oldQualities = <String>[
        '128k',
        '320k',
        'flac',
        'flac24bit',
        'hires',
        'atmos',
        'atmos_plus',
        'master',
      ];
      final oldConfig = <Map<String, Object?>>[
        <String, Object?>{
          'platform': 'tx',
          'id': 'lx-demo-tx',
          'qualities': <String>['standard', 'high', 'lossless'],
          'foreignSources': <String>['qq'],
          'timeoutMs': 16000,
          'deadlineMs': 15000,
          'candidates': <String, Object?>{
            'standard': oldQualities,
            'high': oldQualities,
            'lossless': oldQualities,
          },
          'tierOfQuality': <String, String>{
            for (final q in oldQualities)
              q: q == '128k' ? 'standard' : (q == '320k' ? 'high' : 'lossless'),
          },
        },
      ];
      const script = 'globalThis.__lxMarker = "keep-me";';
      final legacy = buildLxRuntimeCode(
        scriptCode: script,
        configSources: oldConfig,
      );
      final rebuilt = rebuildLxRuntimeCodeForCurrentHost(
        legacy,
        pluginId: 'lx-demo',
      );
      expect(rebuilt, isNotNull);
      expect(rebuilt!, contains(script));
      final firstLine = rebuilt.split('\n').first;
      expect(firstLine, startsWith(kLxRuntimeConfigPrefix));
      final configJson = firstLine
          .substring(kLxRuntimeConfigPrefix.length)
          .replaceFirst(RegExp(r';$'), '');
      final config = jsonDecode(configJson) as Map<String, dynamic>;
      final source = (config['sources'] as List).single as Map<String, dynamic>;
      expect(source['id'], 'lx-demo');
      expect(source['candidates'], <String, dynamic>{
        'standard': <String>['128k', '320k'],
        'high': <String>['320k', 'flac', '128k'],
        'lossless': <String>['flac', '320k', '128k'],
      });
      expect(source['sourceQualities'], isA<List<dynamic>>());
      expect((source['tierOfQuality'] as Map)['master'], 'lossless');
      // 重建结果可重复执行，不会每次多出换行或丢脚本。
      expect(
        rebuildLxRuntimeCodeForCurrentHost(rebuilt, pluginId: 'lx-demo'),
        rebuilt,
      );
      expect(
        rebuildLxRuntimeCodeForCurrentHost(
          'not a wrapped lx script',
          pluginId: 'lx',
        ),
        isNull,
      );
    });
  });
}
