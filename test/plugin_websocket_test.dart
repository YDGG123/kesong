import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/plugins/capabilities/host_bridge.dart';
import 'package:kesong/features/plugins/capabilities/plugin_cookies.dart';
import 'package:kesong/features/plugins/capabilities/plugin_http_transport.dart';
import 'package:kesong/features/plugins/capabilities/plugin_websocket.dart';
import 'package:kesong/features/plugins/models/plugin_error.dart';
import 'package:kesong/features/plugins/models/plugin_manifest.dart';
import 'package:kesong/features/plugins/runtime/plugin_runtime.dart';

import 'support/plugin_test_support.dart';

class _FakeConnection implements PluginWebSocketConnection {
  _FakeConnection(this.uri, this.headers, this.protocols);

  final Uri uri;
  final Map<String, String> headers;
  final List<String> protocols;
  final StreamController<dynamic> controller = StreamController<dynamic>();
  final List<Object> sent = <Object>[];
  bool closed = false;
  @override
  int? closeCode;
  @override
  String? closeReason;

  @override
  Stream<dynamic> get stream => controller.stream;

  @override
  Future<void> send(Object data) async {
    sent.add(data);
  }

  @override
  Future<void> close([int? code, String? reason]) async {
    closed = true;
    closeCode = code;
    closeReason = reason;
    if (!controller.isClosed) await controller.close();
  }

  void serverSend(dynamic data) => controller.add(data);

  Future<void> serverClose([int? code, String? reason]) async {
    closeCode = code;
    closeReason = reason;
    if (!controller.isClosed) await controller.close();
  }
}

class _WsHarness {
  _WsHarness({bool withNet = true, List<String>? hosts}) {
    connections = <_FakeConnection>[];
    opens = <_FakeConnection>[];
    final manifest = sampleManifestMap(
      permissions: withNet
          ? const <String>['net', 'storage']
          : const <String>['storage'],
      hosts: hosts ?? const <String>['mu.y.qq.com'],
    );
    bridge = HostBridge(
      manifest: PluginManifest.parse(manifest),
      appVersion: '1.0.3',
      platform: 'android',
      osVersion: '15',
      language: 'zh-Hans',
      deviceId: 'device-ws',
      transport: _NoopTransport(),
      cookies: PluginCookieJar(),
      onStorageWrite: (_, _, _) {},
      onCookiesChanged: (_) {},
      onLog: (_, _) {},
      onToast: (_) {},
      webSocketConnector: (uri, headers, protocols) async {
        final conn = _FakeConnection(uri, headers, protocols);
        connections.add(conn);
        return conn;
      },
    );
  }

  late final HostBridge bridge;
  late final List<_FakeConnection> connections;
  late final List<_FakeConnection> opens;

  Future<Object?> call(String name, [List<Object?> args = const []]) {
    return bridge.handle(HostRequest(id: 1, name: name, args: args));
  }
}

class _NoopTransport implements PluginHttpTransport {
  @override
  Future<PluginHttpResponseData> send({
    required String method,
    required Uri url,
    required Map<String, String> headers,
    Uint8List? body,
    required Duration timeout,
    required int maxBytes,
  }) async {
    return PluginHttpResponseData(
      status: 200,
      headers: const <String, String>{},
      setCookies: const <String>[],
      body: Uint8List(0),
    );
  }
}

Matcher _throwsPlugin(String code) =>
    throwsA(isA<PluginException>().having((e) => e.code, 'code', code));

void main() {
  group('host.net.websocket', () {
    test('拒绝非 WSS、非白名单域名、非 443 端口与未声明 net 权限', () async {
      final h = _WsHarness();
      expect(
        () => h.call('net.websocket.open', ['ws://mu.y.qq.com/ws/handshake']),
        _throwsPlugin('host-not-allowed'),
      );
      expect(
        () => h.call('net.websocket.open', [
          'wss://evil.example.com/ws/handshake',
        ]),
        _throwsPlugin('host-not-allowed'),
      );
      expect(
        () => h.call('net.websocket.open', [
          'wss://mu.y.qq.com:8443/ws/handshake',
        ]),
        _throwsPlugin('host-not-allowed'),
      );
      expect(
        () => h.call('net.websocket.open', [
          'wss://user:pass@mu.y.qq.com/ws/handshake',
        ]),
        _throwsPlugin('invalid-argument'),
      );
      expect(
        () => h.call('net.websocket.open', [
          'wss://mu.y.qq.com/ws/handshake',
          {
            'headers': <String, Object?>{'Host': 'evil.example.com'},
          },
        ]),
        _throwsPlugin('invalid-argument'),
      );
      expect(
        () => h.call('net.websocket.open', [
          'wss://mu.y.qq.com/ws/handshake',
          {
            'headers': <String, Object?>{'X-Test': 'a\r\nb'},
          },
        ]),
        _throwsPlugin('invalid-argument'),
      );
      final denied = _WsHarness(withNet: false);
      expect(
        () => denied.call('net.websocket.open', [
          'wss://mu.y.qq.com/ws/handshake',
        ]),
        _throwsPlugin('permission-denied'),
      );
    });

    test('打开连接并传递请求头、文本/二进制消息与接收超时', () async {
      final h = _WsHarness();
      final opened = await h.call('net.websocket.open', [
        'wss://mu.y.qq.com/ws/handshake',
        {
          'headers': <String, Object?>{
            'Origin': 'https://y.qq.com',
            'Referer': 'https://y.qq.com/',
            'User-Agent': 'QQMusic Test',
          },
          'protocols': <Object?>['mqtt'],
        },
      ]) as Map;
      final id = opened['id'] as String;
      expect(id, isNotEmpty);
      expect(h.connections, hasLength(1));
      expect(h.connections.single.uri.scheme, 'wss');
      expect(h.connections.single.uri.host, 'mu.y.qq.com');
      expect(h.connections.single.uri.port, 443);
      expect(h.connections.single.uri.path, '/ws/handshake');
      expect(h.connections.single.headers['Origin'], 'https://y.qq.com');
      expect(h.connections.single.headers['Referer'], 'https://y.qq.com/');
      expect(h.connections.single.protocols, <String>['mqtt']);

      await h.call('net.websocket.send', [id, 'hello']);
      await h.call('net.websocket.send', [
        id,
        Uint8List.fromList(<int>[1, 2, 3]),
      ]);
      expect(h.connections.single.sent[0], 'hello');
      expect(h.connections.single.sent[1], Uint8List.fromList(<int>[1, 2, 3]));

      final first = await h.call('net.websocket.receive', [id, 1000]) as Map;
      expect(first, const <String, Object?>{'type': 'timeout'});

      h.connections.single.serverSend('pong');
      h.connections.single.serverSend(
        Uint8List.fromList(<int>[0x10, 0x02, 0, 0]),
      );
      final text = await h.call('net.websocket.receive', [id, 1000]) as Map;
      expect(text['type'], 'message');
      expect(text['binary'], false);
      expect(text['data'], 'pong');
      final binary = await h.call('net.websocket.receive', [id, 1000]) as Map;
      expect(binary['type'], 'message');
      expect(binary['binary'], true);
      expect(binary['data'], Uint8List.fromList(<int>[0x10, 0x02, 0, 0]));

      await h.call('net.websocket.send', [id, 'x']);
      final pending = h.call('net.websocket.receive', [id, 1200]);
      expect(
        () => h.call('net.websocket.receive', [id, 1200]),
        _throwsPlugin('invalid-argument'),
      );
      h.connections.single.serverSend('after');
      expect((await pending as Map)['data'], 'after');

      expect(await h.call('net.websocket.close', [id]), isTrue);
      expect(h.connections.single.closed, isTrue);
      expect(await h.call('net.websocket.close', [id]), isFalse);
      expect(
        () => h.call('net.websocket.send', [id, 'x']),
        _throwsPlugin('invalid-argument'),
      );
    });

    test('服务端关闭后返回 closed 事件，dispose 关闭所有连接', () async {
      final h = _WsHarness();
      final a =
          ((await h.call('net.websocket.open', ['wss://mu.y.qq.com/ws/a']))
                  as Map)['id']
              as String;
      final b =
          ((await h.call('net.websocket.open', ['wss://mu.y.qq.com/ws/b']))
                  as Map)['id']
              as String;
      final receiveA = h.call('net.websocket.receive', [a, 1000]);
      await h.connections[0].serverClose(1001, 'bye');
      final closed = await receiveA as Map;
      expect(closed['type'], 'closed');
      expect(closed['code'], 1001);
      expect(closed['reason'], 'bye');
      final closedAgain =
          await h.call('net.websocket.receive', [a, 1000]) as Map;
      expect(closedAgain['type'], 'closed');

      h.bridge.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(h.connections.every((c) => c.closed), isTrue);
      expect(
        () => h.call('net.websocket.send', [b, 'x']),
        _throwsPlugin('invalid-argument'),
      );
    });

    test('最多允许同时打开 8 条连接', () async {
      final h = _WsHarness();
      for (var i = 0; i < 8; i++) {
        await h.call('net.websocket.open', ['wss://mu.y.qq.com/ws/$i']);
      }
      expect(
        () => h.call('net.websocket.open', ['wss://mu.y.qq.com/ws/8']),
        _throwsPlugin('invalid-argument'),
      );
    });
  });
}
