import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/plugins/capabilities/host_bridge.dart';
import 'package:kesong/features/plugins/capabilities/plugin_codec.dart';
import 'package:kesong/features/plugins/capabilities/plugin_cookies.dart';
import 'package:kesong/features/plugins/capabilities/plugin_crypto.dart';
import 'package:kesong/features/plugins/capabilities/plugin_http_transport.dart';
import 'package:kesong/features/plugins/capabilities/plugin_secrets.dart';
import 'package:kesong/features/plugins/auth/plugin_risk_verify.dart';
import 'package:kesong/features/plugins/models/plugin_error.dart';
import 'package:kesong/features/plugins/models/plugin_manifest.dart';
import 'package:kesong/features/plugins/runtime/plugin_runtime.dart';

import 'support/plugin_test_support.dart';

class _SentRequest {
  _SentRequest(this.method, this.url, this.headers, this.body);
  final String method;
  final Uri url;
  final Map<String, String> headers;
  final Uint8List? body;
}

class _FakeTransport implements PluginHttpTransport {
  _FakeTransport(this.handler);

  final PluginHttpResponseData Function(_SentRequest request) handler;
  final List<_SentRequest> requests = <_SentRequest>[];

  @override
  Future<PluginHttpResponseData> send({
    required String method,
    required Uri url,
    required Map<String, String> headers,
    Uint8List? body,
    required Duration timeout,
    required int maxBytes,
  }) async {
    final request = _SentRequest(
      method,
      url,
      Map<String, String>.of(headers),
      body,
    );
    requests.add(request);
    return handler(request);
  }
}

class _Harness {
  _Harness({
    Map<String, dynamic>? manifest,
    _FakeTransport Function()? transportFactory,
    PluginCookieJar? cookies,
    PluginSecretsStore? secrets,
    PluginRiskVerifier? riskVerify,
    bool Function()? isLoginFlowActive,
  }) {
    transport =
        (transportFactory ??
        () => _FakeTransport((_) => responseData(200, body: '{}')))();
    bridge = HostBridge(
      manifest: PluginManifest.parse(manifest ?? sampleManifestMap()),
      appVersion: '1.1.0',
      platform: 'android',
      osVersion: '15',
      language: 'zh-Hans',
      deviceId: 'device-123',
      transport: transport,
      cookies: cookies,
      onStorageWrite: (key, value, removed) =>
          storageEvents.add((key, value, removed)),
      onCookiesChanged: (_) => cookieEvents++,
      onLog: (level, message) => logs.add('$level:$message'),
      onToast: (text) => toasts.add(text),
      secrets: secrets ?? store,
      riskVerify: riskVerify,
      isLoginFlowActive: isLoginFlowActive,
    );
  }

  late final _FakeTransport transport;
  late final HostBridge bridge;
  final List<(String, Object?, bool)> storageEvents =
      <(String, Object?, bool)>[];
  final List<String> logs = <String>[];
  final List<String> toasts = <String>[];
  final PluginSecretsStore store = MemoryPluginSecrets();
  int cookieEvents = 0;

  Future<Object?> call(String name, [List<Object?> args = const <Object?>[]]) {
    return bridge.handle(HostRequest(id: 1, name: name, args: args));
  }
}

Matcher _throwsPlugin(String code) =>
    throwsA(isA<PluginException>().having((e) => e.code, 'code', code));

void main() {
  group('host.net.fetch', () {
    test('HTTPS + 白名单域名：拼接 query、拼 Cookie、带默认 UA、吸收 Set-Cookie', () async {
      final jar = PluginCookieJar()
        ..set('sid', 'abc', domain: 'itunes.apple.com');
      final transport = _FakeTransport((request) {
        return responseData(
          200,
          body: '{"ok":true}',
          headers: {'content-type': 'application/json'},
          setCookies: ['token=xyz; Path=/; Secure'],
        );
      });
      final h = _Harness(transportFactory: () => transport, cookies: jar);
      final result = await h.call('net.fetch', [
        'https://itunes.apple.com/search?media=music',
        {
          'query': {'term': '晴天', 'limit': 10},
          'timeout': 5000,
        },
      ]);
      final map = result! as Map<String, Object?>;
      expect(map['ok'], isTrue);
      expect(map['status'], 200);
      expect(utf8.decode(map['body']! as List<int>), '{"ok":true}');
      expect(transport.requests, hasLength(1));
      final req = transport.requests.single;
      expect(req.method, 'GET');
      expect(req.url.host, 'itunes.apple.com');
      expect(req.url.queryParameters['media'], 'music');
      expect(req.url.queryParameters['term'], '晴天');
      expect(req.url.queryParameters['limit'], '10');
      expect(req.headers['Cookie'], contains('sid=abc'));
      // 默认 UA 用桌面浏览器标识，避免 iTunes 等开放接口按移动端 UA 重定向到 App 协议。
      expect(req.headers['User-Agent'], contains('Mozilla/5.0'));
      expect(req.headers['User-Agent'], isNot(contains('iPhone')));
      // 响应里的 Set-Cookie 被吸收
      expect(jar.getByName('token')?.value, 'xyz');
      expect(h.cookieEvents, 1);
    });

    test('JSON 请求体自动 POST + Content-Type；自定义头与 UA', () async {
      final transport = _FakeTransport((_) => responseData(201, body: '{}'));
      final h = _Harness(transportFactory: () => transport);
      final result = await h.call('net.fetch', [
        'https://api.apple.com/v1/login',
        {
          'method': 'post',
          'json': {'user': '测试'},
          'headers': {'X-Test': '1'},
          'userAgent': 'MyAgent/2.0',
          'cookies': false,
        },
      ]);
      expect((result! as Map)['status'], 201);
      final req = transport.requests.single;
      expect(req.method, 'POST');
      expect(req.headers['Content-Type'], contains('application/json'));
      expect(req.headers['X-Test'], '1');
      expect(req.headers['User-Agent'], 'MyAgent/2.0');
      expect(jsonDecode(utf8.decode(req.body!)), {'user': '测试'});
    });

    test('headers 中显式 User-Agent 不被默认 UA 覆盖，userAgent 选项优先', () async {
      final transport = _FakeTransport((_) => responseData(200, body: '{}'));
      final h = _Harness(transportFactory: () => transport);
      await h.call('net.fetch', [
        'https://api.apple.com/v8/send_mobile_code',
        {
          'method': 'POST',
          'headers': {
            'User-Agent': 'Android16-1070-11520-130-0-LOGIN-wifi',
            'X-Test': '1',
          },
          'body': '{}',
        },
      ]);
      await h.call('net.fetch', [
        'https://api.apple.com/v8/send_mobile_code',
        {
          'method': 'POST',
          'headers': {'User-Agent': 'HeaderAgent/1.0'},
          'userAgent': 'OptionAgent/2.0',
          'body': '{}',
        },
      ]);
      expect(transport.requests, hasLength(2));
      expect(
        transport.requests[0].headers['User-Agent'],
        'Android16-1070-11520-130-0-LOGIN-wifi',
      );
      expect(transport.requests[0].headers['X-Test'], '1');
      expect(transport.requests[1].headers['User-Agent'], 'OptionAgent/2.0');
      expect(
        transport.requests[1].headers.keys
            .where((k) => k.toLowerCase() == 'user-agent')
            .length,
        1,
      );
    });

    test('query 空字符串值保留等号，不变成裸 key', () async {
      final transport = _FakeTransport((_) => responseData(200, body: '{}'));
      final h = _Harness(transportFactory: () => transport);
      await h.call('net.fetch', [
        'https://api.apple.com/v8/send_mobile_code?empty=',
        {
          'query': {
            'dfid': 'abc',
            'token': '',
            'userid': '0',
            'list': ['x', ''],
          },
        },
      ]);
      final url = transport.requests.single.url.toString();
      expect(url, contains('?empty=&'));
      expect(url, contains('&token=&'));
      expect(url, contains('&userid=0'));
      expect(url, contains('&list=x&list='));
      expect(url, isNot(contains('token&')));
    });

    test('form 表单编码与 text body', () async {
      final transport = _FakeTransport((_) => responseData(200, body: 'ok'));
      final h = _Harness(transportFactory: () => transport);
      await h.call('net.fetch', [
        'https://api.apple.com/form',
        {
          'form': {
            'a': '1 2',
            'b': ['x', 'y'],
          },
        },
      ]);
      expect(transport.requests.last.method, 'POST');
      expect(utf8.decode(transport.requests.last.body!), 'a=1+2&b=x&b=y');
      await h.call('net.fetch', [
        'https://api.apple.com/raw',
        {'body': 'hello', 'method': 'PUT'},
      ]);
      expect(transport.requests.last.method, 'PUT');
      expect(
        transport.requests.last.headers['Content-Type'],
        contains('text/plain'),
      );
      expect(utf8.decode(transport.requests.last.body!), 'hello');
    });

    test('非 HTTPS / 不在白名单 / 子域欺骗 → host-not-allowed', () async {
      final h = _Harness();
      expect(
        () => h.call('net.fetch', ['http://itunes.apple.com/search']),
        _throwsPlugin('host-not-allowed'),
      );
      expect(
        () => h.call('net.fetch', ['https://evil.com/search']),
        _throwsPlugin('host-not-allowed'),
      );
      expect(
        () => h.call('net.fetch', ['https://itunes.apple.com.evil.com/search']),
        _throwsPlugin('host-not-allowed'),
      );
      expect(
        () => h.call('net.fetch', ['not a url']),
        _throwsPlugin('host-not-allowed'),
      );
      expect(() => h.call('net.fetch', []), _throwsPlugin('invalid-argument'));
      expect(
        () => h.call('net.fetch', [
          'https://itunes.apple.com/',
          {'redirect': 'weird'},
        ]),
        _throwsPlugin('invalid-argument'),
      );
      // 未声明 net 权限
      final noNet = _Harness(
        manifest: sampleManifestMap(permissions: ['storage'], hosts: []),
      );
      expect(
        () => noNet.call('net.fetch', ['https://itunes.apple.com/']),
        _throwsPlugin('permission-denied'),
      );
    });

    test('重定向：follow 到白名单内域名时继续请求；越界域名拒绝；manual 直接返回 302', () async {
      final transport = _FakeTransport((request) {
        if (request.url.path == '/start') {
          return responseData(
            302,
            headers: {'location': 'https://m.apple.com/next'},
          );
        }
        if (request.url.path == '/escape') {
          return responseData(302, headers: {'location': 'https://evil.com/x'});
        }
        return responseData(200, body: 'final');
      });
      final h = _Harness(transportFactory: () => transport);
      final followed = await h.call('net.fetch', [
        'https://itunes.apple.com/start',
      ]);
      expect((followed! as Map)['status'], 200);
      expect(utf8.decode((followed as Map)['body'] as List<int>), 'final');
      expect(transport.requests.map((r) => r.url.host).toList(), [
        'itunes.apple.com',
        'm.apple.com',
      ]);

      final manual = await h.call('net.fetch', [
        'https://itunes.apple.com/start',
        {'redirect': 'manual'},
      ]);
      expect((manual! as Map)['status'], 302);

      expect(
        () => h.call('net.fetch', ['https://itunes.apple.com/escape']),
        _throwsPlugin('host-not-allowed'),
      );
      expect(
        () => h.call('net.fetch', [
          'https://itunes.apple.com/start',
          {'redirect': 'error'},
        ]),
        _throwsPlugin('network'),
      );
    });

    test('302 对 POST 改 GET 并留下 body', () async {
      final transport = _FakeTransport((request) {
        if (request.url.path == '/submit') {
          return responseData(302, headers: {'location': '/done'});
        }
        return responseData(200, body: 'ok');
      });
      final h = _Harness(transportFactory: () => transport);
      await h.call('net.fetch', [
        'https://itunes.apple.com/submit',
        {
          'json': {'a': 1},
        },
      ]);
      expect(transport.requests[0].method, 'POST');
      expect(transport.requests[1].method, 'GET');
      expect(transport.requests[1].url.path, '/done');
      expect(transport.requests[1].body, isNull);
    });
  });

  group('host.net.cookies', () {
    test('set/get/list/remove/clear 与权限', () async {
      final h = _Harness();
      await h.call('net.cookies.set', [
        'sid',
        'v1',
        {'domain': 'itunes.apple.com'},
      ]);
      expect(await h.call('net.cookies.get', ['sid']), 'v1');
      final list = await h.call('net.cookies.list') as List;
      expect(list, hasLength(1));
      expect((list.single as Map)['domain'], 'itunes.apple.com');
      expect(await h.call('net.cookies.remove', ['sid']), isTrue);
      expect(await h.call('net.cookies.get', ['sid']), isNull);
      await h.call('net.cookies.set', [
        'a',
        '1',
        {'domain': 'itunes.apple.com'},
      ]);
      await h.call('net.cookies.clear');
      expect(await h.call('net.cookies.list'), isEmpty);
      // 同名不存在且没给 domain → invalid-argument
      expect(
        () => h.call('net.cookies.set', ['missing', 'x']),
        _throwsPlugin('invalid-argument'),
      );
    });

    test('Cookie 罐规则：域名/路径/Secure/过期/Max-Age=0 删除', () {
      final jar = PluginCookieJar();
      expect(
        jar.absorb(Uri.parse('https://itunes.apple.com/api/v1/search'), [
          'a=1; Path=/',
          'b=2; Domain=.apple.com; Path=/api',
          'c=3; Max-Age=0',
        ]),
        isTrue,
      );
      expect(
        jar.headerFor(Uri.parse('https://itunes.apple.com/api/v1/search')),
        contains('a=1'),
      );
      expect(
        jar.headerFor(Uri.parse('https://itunes.apple.com/api/v1/search')),
        contains('b=2'),
      );
      expect(
        jar.headerFor(Uri.parse('https://m.apple.com/api/v1/x')),
        contains('b=2'),
      );
      expect(jar.headerFor(Uri.parse('https://m.apple.com/other')), isNull);
      expect(jar.headerFor(Uri.parse('https://evil.com/api/x')), isNull);
      // 非 https 不发送带 Secure 的 cookie；普通 cookie 可发
      jar.absorb(Uri.parse('https://itunes.apple.com/api/v1/search'), [
        's=3; Secure; Path=/',
      ]);
      expect(
        jar.headerFor(Uri.parse('http://itunes.apple.com/api/v1/search')),
        isNot(contains('s=3')),
      );
      expect(
        jar.headerFor(Uri.parse('https://itunes.apple.com/api/v1/search')),
        contains('s=3'),
      );
      // 跨域 Domain 注入被拒
      expect(
        jar.absorb(Uri.parse('https://itunes.apple.com/'), [
          'x=1; Domain=evil.com',
        ]),
        isFalse,
      );
      expect(jar.getByName('x'), isNull);
      // Max-Age=0 删除已有 cookie
      jar.absorb(Uri.parse('https://itunes.apple.com/'), [
        'a=1; Max-Age=0; Path=/',
      ]);
      expect(jar.getByName('a'), isNull);
      // encode/decode 往返
      final raw = jar.encode();
      final restored = PluginCookieJar.decode(raw);
      expect(restored.where((c) => c.name == 'b').single.value, '2');
      expect(PluginCookieJar.decode('不是 json'), isEmpty);
    });
  });

  group('host.storage / log / toast / 未知调用', () {
    test('storage.set/remove 需 storage 权限并通知落盘', () async {
      final h = _Harness();
      await h.call('storage.set', [
        {
          'key': 'k',
          'value': {'a': 1},
        },
      ]);
      expect(h.storageEvents.single.$1, 'k');
      expect(h.storageEvents.single.$2, {'a': 1});
      expect(h.storageEvents.single.$3, isFalse);
      await h.call('storage.remove', [
        {'key': 'k'},
      ]);
      expect(h.storageEvents.last.$1, 'k');
      expect(h.storageEvents.last.$2, isNull);
      expect(h.storageEvents.last.$3, isTrue);
      expect(
        () => h.call('storage.set', [
          {'value': 1},
        ]),
        _throwsPlugin('invalid-argument'),
      );
      final noStorage = _Harness(
        manifest: sampleManifestMap(permissions: ['net'], hosts: ['a.com']),
      );
      expect(
        () => noStorage.call('storage.set', ['bad']),
        _throwsPlugin('permission-denied'),
      );
    });

    test('log.write / ui.toast / sources.changed / 未知调用', () async {
      final h = _Harness();
      await h.call('log.write', [
        {'level': 'warn', 'message': '注意'},
      ]);
      expect(h.logs, ['warn:注意']);
      await h.call('ui.toast', [
        {'text': '  你好  '},
      ]);
      expect(h.toasts, ['你好']);
      await h.call('ui.toast', [
        {'text': ''},
      ]);
      expect(h.toasts, ['你好']);
      expect(await h.call('sources.changed', ['x']), isNull);
      expect(
        () => h.call('what.is.this', []),
        _throwsPlugin('invalid-argument'),
      );
    });
  });

  group('host.secrets', () {
    Map<String, dynamic> secretManifest({List<String>? permissions}) =>
        sampleManifestMap(
          permissions: permissions ?? ['secrets'],
          secrets: ['token', 'device'],
        );

    test('未声明 secrets 权限 → permission-denied', () async {
      final h = _Harness();
      await expectLater(
        h.call('secrets.get', ['token']),
        _throwsPlugin('permission-denied'),
      );
    });

    test(
      'set/get/remove 走 plugin.<id> 命名空间；未声明槽位 → secrets-undeclared',
      () async {
        final h = _Harness(manifest: secretManifest());
        await expectLater(
          h.call('secrets.get', ['other']),
          _throwsPlugin('secrets-undeclared'),
        );
        expect(await h.call('secrets.get', ['token']), isNull);
        expect(await h.call('secrets.set', ['token', 'abc-123']), isNull);
        expect(await h.call('secrets.get', ['token']), 'abc-123');
        expect(await h.store.get('plugin.hello-music', 'token'), 'abc-123');
        // 非字符串值拒绝
        await expectLater(
          h.call('secrets.set', ['token', 123]),
          _throwsPlugin('invalid-argument'),
        );
        // 超过 64 KB 拒绝
        await expectLater(
          h.call('secrets.set', ['token', 'x' * (64 * 1024 + 1)]),
          _throwsPlugin('invalid-argument'),
        );
        expect(await h.call('secrets.remove', ['token']), isNull);
        expect(await h.call('secrets.get', ['token']), isNull);
        expect(await h.store.get('plugin.hello-music', 'token'), isNull);
      },
    );

    test('secrets 值不进入日志', () async {
      final h = _Harness(manifest: secretManifest());
      await h.call('secrets.set', ['token', 'super-secret-value']);
      expect(h.logs, isEmpty);
      expect(h.logs.join('\n'), isNot(contains('super-secret-value')));
    });
  });

  group('host.codec / host.crypto', () {
    test('base64（含 url-safe）/ hex / utf8 / zlib / gzip', () async {
      final h = _Harness();
      final bytes = Uint8List.fromList(utf8.encode('可颂音乐 hello'));
      final b64 = await h.call('codec.base64.encode', [bytes]) as String;
      expect(b64, base64Encode(bytes));
      expect(
        PluginCodec.utf8Decode(
          await h.call('codec.base64.decode', [b64]) as Uint8List,
        ),
        '可颂音乐 hello',
      );
      final urlSafe = await h.call('codec.base64.encode', [
        Uint8List.fromList([0xfb, 0xff, 0xfe]),
        {'url': true},
      ]) as String;
      expect(urlSafe.contains('+'), isFalse);
      expect(urlSafe.contains('/'), isFalse);
      expect(urlSafe.contains('='), isFalse);
      final hex = await h.call('codec.hex.encode', [bytes]) as String;
      expect(
        PluginCodec.utf8Decode(
          await h.call('codec.hex.decode', [hex]) as Uint8List,
        ),
        '可颂音乐 hello',
      );
      expect(
        await h.call('codec.utf8.encode', ['abc']) as Uint8List,
        utf8.encode('abc'),
      );
      expect(await h.call('codec.utf8.decode', [bytes]), '可颂音乐 hello');
      final deflated = await h.call('codec.zlib.deflate', [bytes]) as Uint8List;
      expect(
        PluginCodec.utf8Decode(
          await h.call('codec.zlib.decompress', [deflated]) as Uint8List,
        ),
        '可颂音乐 hello',
      );
      final gz = await h.call('codec.gzip.compress', [bytes]) as Uint8List;
      expect(
        PluginCodec.utf8Decode(
          await h.call('codec.gzip.decompress', [gz]) as Uint8List,
        ),
        '可颂音乐 hello',
      );
    });

    test('摘要与 HMAC 标准向量', () async {
      final h = _Harness();
      expect(
        await h.call('crypto.md5', ['abc']),
        '900150983cd24fb0d6963f7d28e17f72',
      );
      expect(
        await h.call('crypto.sha1', ['abc']),
        'a9993e364706816aba3e25717850c26c9cd0d89d',
      );
      expect(
        await h.call('crypto.sha256', ['abc']),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
      expect(
        await h.call('crypto.sha512', ['abc']),
        'ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a'
        '2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f',
      );
      expect(
        await h.call('crypto.sha256', ['abc', 'base64']),
        base64Encode(
          PluginCrypto.fromHex(
            'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
          ),
        ),
      );
      // RFC 4231 Test Case 2
      expect(
        await h.call('crypto.hmac', [
          'sha256',
          {'hex': '4a656665'},
          {'hex': '7768617420646f2079612077616e7420666f72206e6f7468696e673f'},
        ]),
        '5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843',
      );
      // 输入支持 {base64}
      expect(
        await h.call('crypto.md5', [
          {'base64': base64Encode(utf8.encode('abc'))},
        ]),
        '900150983cd24fb0d6963f7d28e17f72',
      );
    });

    test('AES-128-ECB 标准向量；CBC 往返；DES-ECB 标准向量', () async {
      final h = _Harness();
      // AES-128-ECB 向量：FIPS-197
      final cipher = await h.call('crypto.aes.encrypt', [
        {'hex': '00112233445566778899aabbccddeeff'},
        {'hex': '000102030405060708090a0b0c0d0e0f'},
        {'mode': 'ecb', 'padding': false, 'output': 'hex'},
      ]);
      expect(cipher, '69c4e0d86a7b0430d8cdb78070b4c55a');
      final plain = await h.call('crypto.aes.decrypt', [
        {'hex': cipher as String},
        {'hex': '000102030405060708090a0b0c0d0e0f'},
        {'mode': 'ecb', 'padding': false, 'output': 'hex'},
      ]);
      expect(plain, '00112233445566778899aabbccddeeff');

      // AES-CBC + PKCS7 文本往返
      final cbc = await h.call('crypto.aes.encrypt', [
        '可颂音乐',
        {'hex': '000102030405060708090a0b0c0d0e0f'},
        {
          'mode': 'cbc',
          'iv': {'hex': '101112131415161718191a1b1c1d1e1f'},
        },
      ]) as String;
      expect(cbc, isNot(contains('可颂')));
      final back = await h.call('crypto.aes.decrypt', [
        {'base64': cbc},
        {'hex': '000102030405060708090a0b0c0d0e0f'},
        {
          'mode': 'cbc',
          'iv': {'hex': '101112131415161718191a1b1c1d1e1f'},
        },
      ]);
      expect(back, '可颂音乐');

      // DES-ECB 标准向量
      final des = await h.call('crypto.des.encrypt', [
        {'hex': '0123456789abcdef'},
        {'hex': '133457799bbcdff1'},
        {'mode': 'ecb', 'padding': false, 'output': 'hex'},
      ]);
      expect(des, '85e813540f0ab405');
      final desBack = await h.call('crypto.des.decrypt', [
        {'hex': des as String},
        {'hex': '133457799bbcdff1'},
        {'mode': 'ecb', 'padding': false, 'output': 'hex'},
      ]);
      expect(desBack, '0123456789abcdef');
    });

    test('AES-128-GCM 输出密文+16 字节标签（与标准实现一致）', () async {
      final h = _Harness();
      final out = await h.call('crypto.aes.encrypt', [
        'hello world',
        {'hex': '000102030405060708090a0b0c0d0e0f'},
        {
          'mode': 'gcm',
          'iv': {'hex': '101112131415161718191a1b'},
          'output': 'hex',
        },
      ]);
      expect(out, 'ac4b6fc3606fc18065b13942b975e8c514dd004c46fd9f2bae7933');
    });

    test('X25519 RFC 7748 公钥与共享密钥向量', () async {
      final h = _Harness();
      final alicePriv = await h.call('crypto.randomBytes', [32]);
      expect(alicePriv, isA<Uint8List>());
      final alicePub = await h.call('crypto.x25519.publicKey', [
        {
          'hex': '77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a',
        },
      ]) as Uint8List;
      expect(
        alicePub,
        Uint8List.fromList(
          _hex(
            '8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a',
          ),
        ),
      );
      final bobPub = await h.call('crypto.x25519.publicKey', [
        {
          'hex': '5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb',
        },
      ]) as Uint8List;
      expect(
        bobPub,
        Uint8List.fromList(
          _hex(
            'de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f',
          ),
        ),
      );
      final shared = await h.call('crypto.x25519.sharedSecret', [
        {
          'hex': '77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a',
        },
        {
          'hex': 'de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f',
        },
      ]) as Uint8List;
      expect(
        shared,
        Uint8List.fromList(
          _hex(
            '4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742',
          ),
        ),
      );
      expect(
        () => h.call('crypto.x25519.sharedSecret', ['short', 'short']),
        _throwsPlugin('invalid-argument'),
      );
    });

    test('randomBytes / uuid 格式与长度', () async {
      final h = _Harness();
      final random = await h.call('crypto.randomBytes', [16]) as Uint8List;
      expect(random, hasLength(16));
      expect(random.any((b) => b != 0), isTrue);
      expect(await h.call('crypto.randomBytes', []), hasLength(16));
      expect(
        () => h.call('crypto.randomBytes', ['16']),
        _throwsPlugin('invalid-argument'),
      );
      final uuid = await h.call('crypto.uuid') as String;
      expect(
        uuid,
        matches(
          RegExp(
            r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
          ),
        ),
      );
      final uuid2 = await h.call('crypto.uuid') as String;
      expect(uuid2, isNot(uuid));
    });

    test('参数不全与未知调用', () async {
      final h = _Harness();
      expect(
        () => h.call('crypto.hmac', ['sha256', 'k']),
        _throwsPlugin('invalid-argument'),
      );
      expect(
        () => h.call('crypto.aes.encrypt', ['data']),
        _throwsPlugin('invalid-argument'),
      );
      expect(
        () => h.call('crypto.rsa.encrypt', ['x']),
        _throwsPlugin('invalid-argument'),
      );
      expect(
        () => h.call('crypto.nope', []),
        _throwsPlugin('invalid-argument'),
      );
      expect(() => h.call('codec.nope', []), _throwsPlugin('invalid-argument'));
      expect(
        () => h.call('crypto.sha256', ['x', 'bogus']),
        _throwsPlugin('invalid-argument'),
      );
      expect(
        () => h.call('codec.base64.decode', ['!!!']),
        _throwsPlugin('invalid-argument'),
      );
    });
  });

  group('host.ui.riskVerify', () {
    Map<String, dynamic> authManifest() => sampleManifestMap(
      sources: <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'hello-music',
          'name': '测试账号',
          'shortName': '测试',
          'requires': <String>['search@1', 'auth@1'],
        },
      ],
    );

    test('登录流程内向原生验证器传 txAppId 并返回票据', () async {
      final calls = <String>[];
      final h = _Harness(
        manifest: authManifest(),
        isLoginFlowActive: () => true,
        riskVerify: (txAppId) async {
          calls.add(txAppId);
          return <String, String>{'ticket': 'tk-1', 'randstr': 'rs-1'};
        },
      );
      final result = await h.call('ui.riskVerify', ['197787253']);
      expect(calls, <String>['197787253']);
      expect(result, <String, Object?>{'ticket': 'tk-1', 'randstr': 'rs-1'});
    });

    test('用户取消返回 null', () async {
      final h = _Harness(
        manifest: authManifest(),
        isLoginFlowActive: () => true,
        riskVerify: (_) async => null,
      );
      expect(await h.call('ui.riskVerify', ['197787253']), isNull);
    });

    test('非账号插件、非登录流程、非法参数和验证器缺失都会被拒绝', () async {
      final plain = _Harness(
        isLoginFlowActive: () => true,
        riskVerify: (_) async => <String, String>{},
      );
      expect(
        () => plain.call('ui.riskVerify', ['197787253']),
        _throwsPlugin('permission-denied'),
      );

      final idle = _Harness(
        manifest: authManifest(),
        isLoginFlowActive: () => false,
        riskVerify: (_) async => <String, String>{},
      );
      expect(
        () => idle.call('ui.riskVerify', ['197787253']),
        _throwsPlugin('permission-denied'),
      );

      final badArgs = _Harness(
        manifest: authManifest(),
        isLoginFlowActive: () => true,
        riskVerify: (_) async => <String, String>{},
      );
      expect(
        () => badArgs.call('ui.riskVerify', ['']),
        _throwsPlugin('invalid-argument'),
      );
      expect(
        () => badArgs.call('ui.riskVerify', ["1977' OR 1=1"]),
        _throwsPlugin('invalid-argument'),
      );

      final missing = _Harness(
        manifest: authManifest(),
        isLoginFlowActive: () => true,
      );
      expect(
        () => missing.call('ui.riskVerify', ['197787253']),
        _throwsPlugin('unavailable'),
      );
    });
  });
}

List<int> _hex(String text) {
  final out = <int>[];
  for (var i = 0; i < text.length; i += 2) {
    out.add(int.parse(text.substring(i, i + 2), radix: 16));
  }
  return out;
}
