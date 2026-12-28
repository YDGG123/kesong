import 'dart:async';
import 'dart:convert';
import 'dart:io'
    show
        CompressionOptions,
        HandshakeException,
        HttpClient,
        HttpHeaders,
        HttpStatus,
        SocketException,
        WebSocket;
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

/// 宿主到 WebSocket 底层的一条连接。
///
/// 默认实现基于 `dart:io`；测试可注入假连接，不依赖真实网络。
abstract class PluginWebSocketConnection {
  Stream<dynamic> get stream;
  int? get closeCode;
  String? get closeReason;

  Future<void> send(Object data);
  Future<void> close([int? code, String? reason]);
}

typedef PluginWebSocketConnector = Future<PluginWebSocketConnection> Function(
  Uri uri,
  Map<String, String> headers,
  List<String> protocols,
);

class IoPluginWebSocketConnection implements PluginWebSocketConnection {
  IoPluginWebSocketConnection(this._socket);

  final WebSocket _socket;

  @override
  Stream<dynamic> get stream => _socket;

  @override
  int? get closeCode => _socket.closeCode;

  @override
  String? get closeReason => _socket.closeReason;

  @override
  Future<void> send(Object data) async {
    _socket.add(data);
  }

  @override
  Future<void> close([int? code, String? reason]) {
    return _socket.close(code, reason);
  }
}

Future<PluginWebSocketConnection> connectIoPluginWebSocket(
  Uri uri,
  Map<String, String> headers,
  List<String> protocols,
) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 6)
    ..userAgent = null
    ..autoUncompress = false;
  const websocketGuid = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';
  var detached = false;
  try {
    final random = Random.secure();
    final keyBytes = Uint8List.fromList(
      List<int>.generate(16, (_) => random.nextInt(256)),
    );
    final key = base64Encode(keyBytes);
    final httpUri = uri.replace(scheme: 'https');
    final request = await client
        .openUrl('GET', httpUri)
        .timeout(const Duration(seconds: 8));
    request.followRedirects = false;
    request.headers.removeAll(HttpHeaders.acceptEncodingHeader);
    request.headers.set(HttpHeaders.upgradeHeader, 'websocket');
    request.headers.set(HttpHeaders.connectionHeader, 'Upgrade');
    request.headers.set('Sec-WebSocket-Key', key);
    request.headers.set('Sec-WebSocket-Version', '13');
    if (!headers.keys.any((k) => k.toLowerCase() == 'origin')) {
      request.headers.set('Origin', 'https://${uri.host}');
    }
    if (protocols.isNotEmpty) {
      request.headers.set('Sec-WebSocket-Protocol', protocols.join(', '));
    }
    headers.forEach((name, value) {
      request.headers.set(name, value);
    });
    final response = await request.close().timeout(const Duration(seconds: 8));
    if (response.statusCode != HttpStatus.switchingProtocols) {
      try {
        await response.drain<void>();
      } catch (_) {}
      throw PluginWebSocketConnectException(
        'WebSocket 握手失败（HTTP ${response.statusCode}）',
      );
    }
    final upgrade = response.headers.value(HttpHeaders.upgradeHeader) ?? '';
    final connection =
        response.headers.value(HttpHeaders.connectionHeader) ?? '';
    if (upgrade.toLowerCase() != 'websocket' ||
        !connection.toLowerCase().contains('upgrade')) {
      throw const PluginWebSocketConnectException('WebSocket 握手响应不合法');
    }
    final expectedAccept = base64Encode(
      crypto.sha1.convert(utf8.encode('$key$websocketGuid')).bytes,
    );
    final accept = response.headers.value('sec-websocket-accept') ?? '';
    if (accept.trim() != expectedAccept) {
      throw const PluginWebSocketConnectException('WebSocket 握手校验失败');
    }
    final selectedProtocol = response.headers
        .value('sec-websocket-protocol')
        ?.trim();
    if (selectedProtocol != null &&
        selectedProtocol.isNotEmpty &&
        !protocols.contains(selectedProtocol)) {
      throw const PluginWebSocketConnectException('WebSocket 子协议不匹配');
    }
    final socket = await response.detachSocket();
    detached = true;
    final webSocket = WebSocket.fromUpgradedSocket(
      socket,
      protocol: selectedProtocol == null || selectedProtocol.isEmpty
          ? null
          : selectedProtocol,
      serverSide: false,
      compression: CompressionOptions.compressionOff,
    );
    return IoPluginWebSocketConnection(webSocket);
  } on TimeoutException {
    throw const PluginWebSocketConnectException('WebSocket 连接超时');
  } on HandshakeException catch (error) {
    throw PluginWebSocketConnectException('WebSocket 握手失败：${error.message}');
  } on SocketException catch (error) {
    throw PluginWebSocketConnectException('WebSocket 连接失败：${error.message}');
  } finally {
    if (!detached) client.close(force: true);
  }
}

class PluginWebSocketConnectException implements Exception {
  const PluginWebSocketConnectException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 把底层 WebSocket 的消息流整理成可供插件 `receive` 逐条拉取的事件队列。
class PluginWebSocketSession {
  PluginWebSocketSession(this.connection) {
    _subscription = connection.stream.listen(
      _onData,
      onError: _onError,
      onDone: _onDone,
      cancelOnError: false,
    );
  }

  static const int _maxQueued = 128;

  final PluginWebSocketConnection connection;
  final List<Map<String, Object?>> _queue = <Map<String, Object?>>[];
  late final StreamSubscription<dynamic> _subscription;
  Completer<Map<String, Object?>>? _waiter;
  Timer? _waitTimer;
  bool _closed = false;
  bool _errored = false;
  String? _errorMessage;
  bool _disposed = false;

  bool get hasWaiter => _waiter != null;

  void _deliver(Map<String, Object?> event) {
    final waiter = _waiter;
    if (waiter != null && !waiter.isCompleted) {
      _waiter = null;
      _waitTimer?.cancel();
      _waitTimer = null;
      waiter.complete(event);
      return;
    }
    if (_queue.length >= _maxQueued) {
      _queue.removeAt(0);
    }
    _queue.add(event);
  }

  void _onData(dynamic data) {
    if (_disposed) return;
    if (data is String) {
      _deliver(<String, Object?>{
        'type': 'message',
        'binary': false,
        'data': data,
      });
      return;
    }
    if (data is List<int>) {
      _deliver(<String, Object?>{
        'type': 'message',
        'binary': true,
        'data': Uint8List.fromList(data),
      });
    }
  }

  void _onError(Object error) {
    if (_disposed) return;
    _errored = true;
    _errorMessage = error.toString();
    if (_queue.isEmpty) {
      _deliver(<String, Object?>{'type': 'error', 'message': _errorMessage});
    }
  }

  void _onDone() {
    if (_disposed) return;
    _closed = true;
    if (_queue.isEmpty) {
      _deliver(_closedEvent());
    }
  }

  Map<String, Object?> _closedEvent() {
    if (_errored) {
      return <String, Object?>{'type': 'error', 'message': _errorMessage};
    }
    return <String, Object?>{
      'type': 'closed',
      'code': connection.closeCode,
      'reason': connection.closeReason,
    };
  }

  Future<void> send(Object data) async {
    if (_disposed || _closed) {
      throw StateError('WebSocket 已关闭');
    }
    await connection.send(data);
  }

  Future<Map<String, Object?>> receive(int timeoutMs) {
    if (_queue.isNotEmpty) {
      return Future<Map<String, Object?>>.value(_queue.removeAt(0));
    }
    if (_closed || _errored) {
      return Future<Map<String, Object?>>.value(_closedEvent());
    }
    final completer = Completer<Map<String, Object?>>();
    _waiter = completer;
    if (timeoutMs > 0) {
      _waitTimer = Timer(Duration(milliseconds: timeoutMs), () {
        if (identical(_waiter, completer) && !completer.isCompleted) {
          _waiter = null;
          _waitTimer = null;
          completer.complete(const <String, Object?>{'type': 'timeout'});
        }
      });
    }
    return completer.future.whenComplete(() {
      _waitTimer?.cancel();
      _waitTimer = null;
      if (identical(_waiter, completer)) _waiter = null;
    });
  }

  Future<void> close() async {
    if (_disposed) return;
    _disposed = true;
    _waitTimer?.cancel();
    _waitTimer = null;
    final waiter = _waiter;
    _waiter = null;
    if (waiter != null && !waiter.isCompleted) {
      waiter.complete(<String, Object?>{
        'type': 'closed',
        'code': connection.closeCode,
        'reason': connection.closeReason,
      });
    }
    await _subscription.cancel();
    try {
      await connection.close(1000, 'plugin closed');
    } catch (_) {
      // 关闭失败不影响宿主清理。
    }
  }
}
