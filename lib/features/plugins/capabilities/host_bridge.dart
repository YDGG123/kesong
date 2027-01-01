import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../../../core/app_info.dart';
import '../../../core/diagnostics/kesong_log.dart';
import '../models/plugin_error.dart';
import '../models/plugin_manifest.dart';
import '../lx/lx_network_guard.dart';
import '../../player/data/audio_format_guard.dart';
import '../lx/lx_stream_probe.dart';
import '../runtime/plugin_runtime.dart';
import 'plugin_codec.dart';
import 'plugin_cookies.dart';
import 'plugin_crypto.dart';
import 'plugin_http_transport.dart';
import 'plugin_upstream_throttle.dart';
import '../auth/plugin_risk_verify.dart';
import '../auth/plugin_web_session.dart';
import 'plugin_secrets.dart';
import 'plugin_websocket.dart';

/// 宿主处理插件 `host.*` 调用的统一入口（M-A 集合）。
class HostBridge {
  HostBridge({
    required this.manifest,
    required this.appVersion,
    required this.platform,
    required this.osVersion,
    required this.language,
    required this.deviceId,
    PluginHttpTransport? transport,
    PluginCookieJar? cookies,
    required this.onStorageWrite,
    required this.onCookiesChanged,
    required this.onLog,
    required this.onToast,
    this.secrets,
    this.openWebSession,
    this.riskVerify,
    this.isLoginFlowActive,
    this.maxResponseBytes = 8 * 1024 * 1024,
    PluginWebSocketConnector? webSocketConnector,
    this.lxAllowHttp = false,
    LxNetworkGuard? lxNetworkGuard,
    this.lxMaxResponseBytes = 4 * 1024 * 1024,
    this.lxMaxConcurrent = 16,
    PluginUpstreamThrottle? upstreamThrottle,
  }) : _transport = transport ?? IoPluginHttpTransport(),
       _lxGuard = lxNetworkGuard ?? LxNetworkGuard(),
       _cookies = cookies ?? PluginCookieJar(),
       upstreamThrottle = upstreamThrottle ?? PluginUpstreamThrottle.shared,
       _webSocketConnector = webSocketConnector ?? connectIoPluginWebSocket;

  final PluginManifest manifest;
  final String appVersion;
  final String platform;
  final String osVersion;
  final String language;
  final String deviceId;
  final int maxResponseBytes;

  /// 仅洛雪兼容脚本：是否允许 HTTP 明文请求与 HTTP 播放地址。
  final bool lxAllowHttp;
  final int lxMaxResponseBytes;
  final int lxMaxConcurrent;

  /// 跨插件共享的上游限流与风控冷却器。
  final PluginUpstreamThrottle upstreamThrottle;

  /// storage.set / storage.remove 落盘通知：`removed=true` 时 [value] 为 null。
  final void Function(String key, Object? value, bool removed) onStorageWrite;
  final void Function(PluginCookieJar jar) onCookiesChanged;
  final void Function(String level, String message) onLog;
  final void Function(String text) onToast;

  /// 原生安全存储（`host.secrets`）；为空时调用会返回「不支持」。
  final PluginSecretsStore? secrets;

  /// 隔离网页登录弹层（`host.ui.openWebSession`）；为空时调用返回「不支持」。
  final Future<PluginWebSessionResult> Function(
    PluginWebSessionOptions options,
  )?
  openWebSession;

  /// 原生腾讯人机验证（`host.ui.riskVerify`）；为空时调用返回「不支持」。
  final PluginRiskVerifier? riskVerify;

  /// 当前是否有针对本插件进行中的登录流程；仅此时允许 `openWebSession` 与 `ui.riskVerify`。
  final bool Function()? isLoginFlowActive;

  PluginHttpTransport _transport;
  final LxNetworkGuard _lxGuard;
  int _lxActive = 0;
  final PluginCookieJar _cookies;
  PluginWebSocketConnector _webSocketConnector;
  final Map<String, PluginWebSocketSession> _webSockets =
      <String, PluginWebSocketSession>{};
  int _webSocketSeq = 0;

  PluginCookieJar get cookies => _cookies;

  /// 测试用：替换传输层。
  set transport(PluginHttpTransport value) => _transport = value;

  /// 测试用：替换 WebSocket 连接器。
  set webSocketConnector(PluginWebSocketConnector value) =>
      _webSocketConnector = value;

  /// 插件请求的默认 UA：用桌面浏览器 UA，避免部分开放接口（如 iTunes Search API）
  static const String _defaultUserAgent =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
      'AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/120.0 Safari/537.36';

  static const int _defaultFetchTimeoutMs = 20000;
  static const int _maxFetchTimeoutMs = 120000;
  static const int _maxTimerMs = 60000;
  static const int _maxWebSockets = 8;
  static const int _maxWebSocketHeaders = 24;
  static const int _maxWebSocketHeaderBytes = 8192;
  static const int _defaultWebSocketReceiveTimeoutMs = 30000;
  static const int _maxWebSocketReceiveTimeoutMs = 60000;

  Future<Object?> handle(HostRequest request) async {
    final name = request.name;
    final args = request.args;
    if (name == 'timer.set') {
      final opts = _asMap(args.isEmpty ? null : args.first);
      final rawMs = opts['ms'];
      var ms = rawMs is num ? rawMs.round() : 0;
      if (ms < 0) ms = 0;
      if (ms > _maxTimerMs) ms = _maxTimerMs;
      await Future<void>.delayed(Duration(milliseconds: ms));
      return null;
    }
    if (name == 'net.fetch') return _netFetch(args);
    if (name == 'lx.fetch') return _lxFetch(args);
    if (name == 'lx.probeUrl') return _lxProbeUrl(args);
    if (name == 'lx.checkUrl') return _lxCheckUrl(args);
    if (name.startsWith('net.websocket.')) return _netWebSocket(name, args);
    if (name.startsWith('net.cookies.')) return _netCookies(name, args);
    if (name.startsWith('crypto.')) return _crypto(name, args);
    if (name.startsWith('codec.')) return _codec(name, args);
    if (name == 'storage.set' || name == 'storage.remove') {
      return _storage(name, args);
    }
    if (name == 'log.write') {
      final opts = _asMap(args.isEmpty ? null : args.first);
      final level = opts['level'] is String ? opts['level'] as String : 'info';
      final message = opts['message'] is String
          ? opts['message'] as String
          : '';
      onLog(level, message);
      return null;
    }
    if (name == 'ui.toast') {
      final opts = _asMap(args.isEmpty ? null : args.first);
      final text = opts['text'];
      if (text is String && text.trim().isNotEmpty) onToast(text.trim());
      return null;
    }
    if (name.startsWith('secrets.')) return _secrets(name, args);
    if (name == 'ui.openWebSession') return _openWebSession(args);
    if (name == 'ui.riskVerify') return _riskVerify(args);
    if (name == 'sources.changed') return null;
    throw PluginException(PluginErrorCodes.invalidArgument, '未知的宿主调用：$name');
  }

  // ---------- 通用类型工具 ----------

  static Map<String, Object?> _asMap(Object? value) {
    if (value is! Map) return const <String, Object?>{};
    final out = <String, Object?>{};
    value.forEach((key, item) => out[key.toString()] = item);
    return out;
  }

  static String _asString(Object? value, String what) {
    if (value is String) return value;
    throw PluginException(PluginErrorCodes.invalidArgument, '$what 必须是字符串');
  }

  static Uint8List _asBytes(Object? value, {String what = '参数'}) {
    if (value == null) return Uint8List(0);
    if (value is Uint8List) return value;
    if (value is String) return Uint8List.fromList(utf8.encode(value));
    if (value is List<int>) return Uint8List.fromList(value);
    if (value is Map) {
      final hex = value['hex'];
      if (hex is String) return PluginCrypto.fromHex(hex);
      final b64 = value['base64'];
      if (b64 is String) return PluginCodec.base64DecodeText(b64);
    }
    throw PluginException(
      PluginErrorCodes.invalidArgument,
      '$what 必须是字符串、字节数组或 {hex}/{base64}',
    );
  }

  /// 在途合并键：HTTP 方法 + 完整 URL（含音质等 query）+ 请求体字节，确保只有完全相同的
  static String _fetchDedupKey(String method, Uri uri, Uint8List? body) {
    final methodUpper = method.toUpperCase();
    final bodyTag = (body == null || body.isEmpty) ? '' : base64Encode(body);
    return '$methodUpper ${uri.toString()}|$bodyTag';
  }

  static Object _formatBytes(
    Uint8List bytes,
    Object? output, {
    String defaultFormat = 'hex',
  }) {
    final format = output is String && output.isNotEmpty
        ? output.toLowerCase()
        : defaultFormat;
    switch (format) {
      case 'hex':
        return PluginCrypto.toHex(bytes);
      case 'base64':
        return PluginCodec.base64EncodeBytes(bytes);
      case 'bytes':
        return bytes;
      case 'utf8':
      case 'text':
        return PluginCodec.utf8Decode(bytes);
    }
    throw PluginException(PluginErrorCodes.invalidArgument, '不支持的输出格式：$format');
  }

  bool _requirePermission(String permission) {
    if (!manifest.hasPermission(permission)) {
      throw PluginException(
        PluginErrorCodes.permissionDenied,
        '插件未声明 $permission 权限',
      );
    }
    return true;
  }

  /// 关闭该插件持有的全部 WebSocket 连接（插件停用、卸载或重载时调用）。
  void dispose() {
    final sessions = _webSockets.values.toList(growable: false);
    _webSockets.clear();
    for (final session in sessions) {
      unawaited(session.close());
    }
  }

  // ---------- host.net ----------

  static final RegExp _wsHeaderNamePattern = RegExp(
    r"^[A-Za-z0-9!#$%&'*+\-.^_`|~]+$",
  );
  static const Set<String> _wsReservedHeaders = <String>{
    'host',
    'connection',
    'upgrade',
    'sec-websocket-key',
    'sec-websocket-version',
    'sec-websocket-protocol',
    'sec-websocket-extensions',
    'proxy-authorization',
    'content-length',
    'transfer-encoding',
  };

  Future<Object?> _netWebSocket(String name, List<Object?> args) async {
    _requirePermission('net');
    switch (name) {
      case 'net.websocket.open':
        return _netWebSocketOpen(args);
      case 'net.websocket.send':
        return _netWebSocketSend(args);
      case 'net.websocket.receive':
        return _netWebSocketReceive(args);
      case 'net.websocket.close':
        return _netWebSocketClose(args);
    }
    throw PluginException(PluginErrorCodes.invalidArgument, '未知的宿主调用：$name');
  }

  Future<Object?> _netWebSocketOpen(List<Object?> args) async {
    if (args.isEmpty) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'websocket.open 需要 url',
      );
    }
    if (_webSockets.length >= _maxWebSockets) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        '同时打开的 WebSocket 连接过多',
      );
    }
    final rawUrl = _asString(args[0], 'url').trim();
    final Uri parsed;
    try {
      parsed = Uri.parse(rawUrl);
    } on FormatException {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'url 格式不合法',
      );
    }
    if (parsed.scheme.toLowerCase() != 'wss') {
      throw const PluginException(
        PluginErrorCodes.hostNotAllowed,
        '仅允许 WSS 连接',
      );
    }
    if (parsed.host.isEmpty) {
      throw const PluginException(PluginErrorCodes.invalidArgument, 'url 缺少域名');
    }
    if (parsed.userInfo.isNotEmpty) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'url 不能携带认证信息',
      );
    }
    if (parsed.hasPort && parsed.port != 443) {
      throw const PluginException(
        PluginErrorCodes.hostNotAllowed,
        'WSS 仅允许 443 端口',
      );
    }
    if (!manifest.hostAllowed(parsed.host)) {
      throw PluginException(
        PluginErrorCodes.hostNotAllowed,
        '域名未在 hosts 白名单中：${parsed.host}',
      );
    }
    final opts = args.length > 1 ? _asMap(args[1]) : const <String, Object?>{};
    final headers = <String, String>{};
    final rawHeaders = opts['headers'];
    if (rawHeaders is Map) {
      var totalBytes = 0;
      rawHeaders.forEach((key, value) {
        if (value == null) return;
        if (headers.length >= _maxWebSocketHeaders) {
          throw const PluginException(
            PluginErrorCodes.invalidArgument,
            'WebSocket 请求头过多',
          );
        }
        final name = key.toString().trim();
        final lower = name.toLowerCase();
        if (!_wsHeaderNamePattern.hasMatch(name) ||
            _wsReservedHeaders.contains(lower)) {
          throw PluginException(
            PluginErrorCodes.invalidArgument,
            'WebSocket 请求头不合法：$name',
          );
        }
        final text = value.toString();
        if (text.contains('\r') || text.contains('\n')) {
          throw const PluginException(
            PluginErrorCodes.invalidArgument,
            'WebSocket 请求头不能包含换行',
          );
        }
        totalBytes += name.length + text.length + 4;
        if (totalBytes > _maxWebSocketHeaderBytes) {
          throw const PluginException(
            PluginErrorCodes.invalidArgument,
            'WebSocket 请求头过大',
          );
        }
        headers[name] = text;
      });
    }
    final protocols = <String>[];
    final rawProtocols = opts['protocols'];
    if (rawProtocols is List) {
      if (rawProtocols.length > 8) {
        throw const PluginException(
          PluginErrorCodes.invalidArgument,
          'WebSocket 子协议过多',
        );
      }
      for (final item in rawProtocols) {
        final protocol = item.toString().trim();
        if (!_wsHeaderNamePattern.hasMatch(protocol)) {
          throw const PluginException(
            PluginErrorCodes.invalidArgument,
            'WebSocket 子协议不合法',
          );
        }
        protocols.add(protocol);
      }
    }
    final uri = parsed.replace(port: 443);
    final PluginWebSocketConnection connection;
    try {
      connection = await _webSocketConnector(uri, headers, protocols);
    } on PluginException {
      rethrow;
    } on PluginWebSocketConnectException catch (error) {
      throw PluginException(PluginErrorCodes.network, error.message);
    } catch (error) {
      throw PluginException(PluginErrorCodes.network, 'WebSocket 连接失败：$error');
    }
    final id = 'ws${++_webSocketSeq}';
    _webSockets[id] = PluginWebSocketSession(connection);
    return <String, Object?>{'id': id};
  }

  PluginWebSocketSession _webSocketOf(Object? rawId) {
    final id = _asString(rawId, 'websocket id');
    final session = _webSockets[id];
    if (session == null) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'WebSocket 不存在或已关闭',
      );
    }
    return session;
  }

  Future<Object?> _netWebSocketSend(List<Object?> args) async {
    if (args.length < 2) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'websocket.send 需要 id 和 data',
      );
    }
    final session = _webSocketOf(args[0]);
    final data = args[1];
    final Object payload;
    if (data is String) {
      payload = data;
    } else {
      payload = _asBytes(data, what: 'websocket.send 的 data');
    }
    if (payload is Uint8List && payload.length > 1024 * 1024) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'WebSocket 单条消息不能超过 1 MB',
      );
    }
    try {
      await session.send(payload);
    } on StateError catch (error) {
      throw PluginException(PluginErrorCodes.invalidArgument, error.message);
    }
    return null;
  }

  Future<Object?> _netWebSocketReceive(List<Object?> args) async {
    if (args.isEmpty) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'websocket.receive 需要 id',
      );
    }
    final session = _webSocketOf(args[0]);
    if (session.hasWaiter) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        '同一个 WebSocket 已有等待中的 receive 调用',
      );
    }
    var timeoutMs = args.length > 1 && args[1] is num
        ? (args[1] as num).round()
        : 0;
    if (timeoutMs <= 0) timeoutMs = _defaultWebSocketReceiveTimeoutMs;
    if (timeoutMs > _maxWebSocketReceiveTimeoutMs) {
      timeoutMs = _maxWebSocketReceiveTimeoutMs;
    }
    return session.receive(timeoutMs);
  }

  Future<Object?> _netWebSocketClose(List<Object?> args) async {
    if (args.isEmpty) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'websocket.close 需要 id',
      );
    }
    final id = _asString(args[0], 'websocket id');
    final session = _webSockets.remove(id);
    if (session == null) return false;
    await session.close();
    return true;
  }

  Future<Object?> _netCookies(String name, List<Object?> args) async {
    _requirePermission('net');
    switch (name) {
      case 'net.cookies.list':
        return _cookies.cookies.map((cookie) => cookie.toPublicJson()).toList();
      case 'net.cookies.get':
        final target = _asString(args.isEmpty ? null : args.first, 'cookie 名称');
        final cookie = _cookies.getByName(target);
        return cookie?.value;
      case 'net.cookies.set':
        if (args.length < 2) {
          throw const PluginException(
            PluginErrorCodes.invalidArgument,
            'cookies.set 需要 name 和 value',
          );
        }
        final cookieName = _asString(args[0], 'cookie 名称');
        final cookieValue = _asString(args[1], 'cookie 值');
        final opts = args.length > 2
            ? _asMap(args[2])
            : const <String, Object?>{};
        final domain = opts['domain'] is String
            ? opts['domain'] as String
            : null;
        final path = opts['path'] is String ? opts['path'] as String : null;
        if (domain == null || domain.isEmpty) {
          final ok = _cookies.setByName(cookieName, cookieValue, path: path);
          if (!ok) {
            throw const PluginException(
              PluginErrorCodes.invalidArgument,
              '同名 Cookie 不存在，设置时请提供 domain',
            );
          }
        } else {
          _cookies.set(cookieName, cookieValue, domain: domain, path: path);
        }
        onCookiesChanged(_cookies);
        return null;
      case 'net.cookies.remove':
        final target = _asString(args.isEmpty ? null : args.first, 'cookie 名称');
        final removed = _cookies.remove(target);
        if (removed) onCookiesChanged(_cookies);
        return removed;
      case 'net.cookies.clear':
        _cookies.clear();
        onCookiesChanged(_cookies);
        return null;
    }
    throw PluginException(PluginErrorCodes.invalidArgument, '未知的宿主调用：$name');
  }

  Future<Object?> _netFetch(List<Object?> args) async {
    _requirePermission('net');
    if (args.isEmpty) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'fetch 需要 url',
      );
    }
    final rawUrl = _asString(args[0], 'url').trim();
    final opts = args.length > 1 ? _asMap(args[1]) : const <String, Object?>{};
    final Uri parsed;
    try {
      parsed = Uri.parse(rawUrl);
    } on FormatException {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'url 格式不合法',
      );
    }
    if (parsed.scheme.toLowerCase() != 'https') {
      throw const PluginException(
        PluginErrorCodes.hostNotAllowed,
        '仅允许 HTTPS 请求',
      );
    }
    if (parsed.host.isEmpty) {
      throw const PluginException(PluginErrorCodes.invalidArgument, 'url 缺少域名');
    }
    if (!manifest.hostAllowed(parsed.host)) {
      throw PluginException(
        PluginErrorCodes.hostNotAllowed,
        '域名未在 hosts 白名单中：${parsed.host}',
      );
    }

    // query 拼接
    var uri = parsed;
    final query = opts['query'];
    if (query is Map && query.isNotEmpty) {
      final merged = <String, List<String>>{};
      uri.queryParametersAll.forEach((k, v) => merged[k] = List<String>.of(v));
      query.forEach((key, value) {
        final k = key.toString();
        if (value == null) return;
        final values = value is List ? value : <Object?>[value];
        merged.putIfAbsent(k, () => <String>[]);
        for (final item in values) {
          if (item != null) merged[k]!.add(item.toString());
        }
      });
      // 自己拼接 query：Uri.replace(queryParameters:) 会把空字符串值写成裸 key
      //（`token` 而不是 `token=`），酷狗等按原始 query 验签的接口会直接拒签（20006）。
      final pairs = <String>[];
      merged.forEach((key, values) {
        final encodedKey = Uri.encodeQueryComponent(key);
        for (final value in values) {
          pairs.add('$encodedKey=${Uri.encodeQueryComponent(value)}');
        }
      });
      uri = uri.replace(query: pairs.join('&'));
    }

    // 方法
    final hasBody =
        opts.containsKey('json') ||
        opts.containsKey('form') ||
        opts.containsKey('body');
    var method =
        opts['method'] is String && (opts['method'] as String).trim().isNotEmpty
        ? (opts['method'] as String).trim().toUpperCase()
        : (hasBody ? 'POST' : 'GET');

    // 请求头
    final headers = <String, String>{};
    final rawHeaders = opts['headers'];
    if (rawHeaders is Map) {
      rawHeaders.forEach((key, value) {
        if (value == null) return;
        headers[key.toString()] = value.toString();
      });
    }
    bool hasHeader(String name) =>
        headers.keys.any((k) => k.toLowerCase() == name);
    final optionUserAgent =
        opts['userAgent'] is String &&
            (opts['userAgent'] as String).trim().isNotEmpty
        ? opts['userAgent'] as String
        : null;
    if (optionUserAgent != null) {
      headers.removeWhere((k, _) => k.toLowerCase() == 'user-agent');
      headers['User-Agent'] = optionUserAgent;
    } else if (!hasHeader('user-agent') ||
        headers.entries
            .firstWhere((e) => e.key.toLowerCase() == 'user-agent')
            .value
            .trim()
            .isEmpty) {
      headers.removeWhere((k, _) => k.toLowerCase() == 'user-agent');
      headers['User-Agent'] = _defaultUserAgent;
    }

    // 请求体
    Uint8List? body;
    if (opts.containsKey('json')) {
      if (!hasHeader('content-type')) {
        headers['Content-Type'] = 'application/json; charset=utf-8';
      }
      body = Uint8List.fromList(utf8.encode(jsonEncode(opts['json'])));
    } else if (opts.containsKey('form')) {
      if (!hasHeader('content-type')) {
        headers['Content-Type'] =
            'application/x-www-form-urlencoded; charset=utf-8';
      }
      final form = _asMap(opts['form']);
      final pairs = <String>[];
      form.forEach((key, value) {
        if (value == null) return;
        if (value is List) {
          for (final item in value) {
            pairs.add(
              '${Uri.encodeQueryComponent(key)}=${Uri.encodeQueryComponent(item.toString())}',
            );
          }
        } else {
          pairs.add(
            '${Uri.encodeQueryComponent(key)}=${Uri.encodeQueryComponent(value.toString())}',
          );
        }
      });
      body = Uint8List.fromList(utf8.encode(pairs.join('&')));
    } else if (opts.containsKey('body')) {
      final rawBody = opts['body'];
      if (rawBody != null) {
        body = _asBytes(rawBody, what: 'body');
        if (rawBody is String && !hasHeader('content-type')) {
          headers['Content-Type'] = 'text/plain; charset=utf-8';
        }
      }
    }

    // 超时
    var timeoutMs = _defaultFetchTimeoutMs;
    final rawTimeout = opts['timeout'];
    if (rawTimeout is num) {
      timeoutMs = rawTimeout.round();
      if (timeoutMs <= 0) timeoutMs = _defaultFetchTimeoutMs;
      if (timeoutMs > _maxFetchTimeoutMs) timeoutMs = _maxFetchTimeoutMs;
    }
    final timeout = Duration(milliseconds: timeoutMs);

    final redirectMode = opts['redirect'] is String
        ? (opts['redirect'] as String).toLowerCase()
        : 'follow';
    if (!const <String>{'follow', 'manual', 'error'}.contains(redirectMode)) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        "redirect 只能是 'follow' | 'manual' | 'error'",
      );
    }
    final useCookies = opts['cookies'] != false;

    var currentUri = uri;
    var currentMethod = method;
    var currentBody = body;
    final stopwatch = Stopwatch()..start();

    for (var hop = 0; hop < 6; hop++) {
      if (stopwatch.elapsed > timeout) {
        throw const PluginException(PluginErrorCodes.network, '请求超时，请检查网络后重试');
      }
      final requestHeaders = Map<String, String>.of(headers);
      if (useCookies) {
        final cookieHeader = _cookies.headerFor(currentUri);
        if (cookieHeader != null &&
            !requestHeaders.keys.any((k) => k.toLowerCase() == 'cookie')) {
          requestHeaders['Cookie'] = cookieHeader;
        }
      }
      final response = await upstreamThrottle.sendGuarded(
        currentUri,
        () => _transport.send(
          method: currentMethod,
          url: currentUri,
          headers: requestHeaders,
          body: currentBody,
          timeout: timeout - stopwatch.elapsed,
          maxBytes: maxResponseBytes,
        ),
        dedupKey: _fetchDedupKey(currentMethod, currentUri, currentBody),
        onCooldownStarted: (cooldown) =>
            _reportUpstreamCooldown(currentUri.host, cooldown),
      );
      if (useCookies && response.setCookies.isNotEmpty) {
        if (_cookies.absorb(currentUri, response.setCookies)) {
          onCookiesChanged(_cookies);
        }
      }
      final location = response.headers['location'];
      final isRedirect = const <int>{
        301,
        302,
        303,
        307,
        308,
      }.contains(response.status);
      if (isRedirect && location != null && location.isNotEmpty) {
        if (redirectMode == 'manual') {
          return _encodeFetchResponse(response, currentUri);
        }
        if (redirectMode == 'error') {
          throw const PluginException(
            PluginErrorCodes.network,
            '请求被重定向，已按设置拒绝',
          );
        }
        if (hop == 5) {
          throw const PluginException(PluginErrorCodes.network, '重定向次数过多');
        }
        final Uri next;
        try {
          next = currentUri.resolve(location);
        } on FormatException {
          throw const PluginException(PluginErrorCodes.network, '重定向地址不合法');
        }
        if (next.scheme.toLowerCase() != 'https') {
          throw PluginException(
            PluginErrorCodes.hostNotAllowed,
            '重定向目标仅允许 HTTPS：$next',
          );
        }
        if (!manifest.hostAllowed(next.host)) {
          throw PluginException(
            PluginErrorCodes.hostNotAllowed,
            '重定向目标域名未在白名单中：${next.host}',
          );
        }
        if (response.status == 303 ||
            ((response.status == 301 || response.status == 302) &&
                currentMethod == 'POST')) {
          currentMethod = 'GET';
          currentBody = null;
          headers.removeWhere(
            (k, _) => const <String>{
              'content-type',
              'content-length',
            }.contains(k.toLowerCase()),
          );
        }
        currentUri = next;
        continue;
      }
      return _encodeFetchResponse(response, currentUri);
    }
    throw const PluginException(PluginErrorCodes.network, '重定向次数过多');
  }

  // ---------- 洛雪兼容网络通道 ----------

  void _lxLog(String level, String message) {
    try {
      onLog(level, message);
    } catch (_) {}
  }

  /// 首次进入上游风控冷却时写全局诊断 warn（冷却期内被拦截/迟到的响应不会重复刷）。
  void _reportUpstreamCooldown(String host, Duration cooldown) {
    final seconds = cooldown.inSeconds;
    KesongLog.instance.warn(
      'plugin',
      'plugin.upstream.cooldown',
      message: '上游接口触发风控冷却：$host（约 ${seconds}s 后恢复）',
      fields: <String, Object?>{'host': host, 'cooldownSeconds': seconds},
    );
  }

  Future<Object?> _lxCheckUrl(List<Object?> args) async {
    if (!manifest.isLxScript) {
      throw const PluginException(
        PluginErrorCodes.permissionDenied,
        '当前插件不支持洛雪兼容网络通道',
      );
    }
    _requirePermission('net');
    final url = args.isEmpty ? '' : _asString(args.first, 'url');
    return _lxGuard.isAllowedUrl(url, allowHttp: lxAllowHttp);
  }

  Future<Object?> _lxFetch(List<Object?> args) async {
    if (!manifest.isLxScript) {
      throw const PluginException(
        PluginErrorCodes.permissionDenied,
        '当前插件不支持洛雪兼容网络通道',
      );
    }
    _requirePermission('net');
    if (args.isEmpty) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'fetch 需要 url',
      );
    }
    final rawUrl = _asString(args[0], 'url').trim();
    final opts = args.length > 1 ? _asMap(args[1]) : const <String, Object?>{};
    final Uri parsed;
    try {
      parsed = await _lxGuard.ensureAllowedUrl(rawUrl, allowHttp: lxAllowHttp);
    } on PluginException catch (error) {
      _lxLog('warn', '洛雪请求被拦截：${error.message}');
      rethrow;
    }

    // query 合并
    var uri = parsed;
    final query = opts['query'];
    if (query is Map && query.isNotEmpty) {
      final merged = <String, List<String>>{};
      uri.queryParametersAll.forEach((k, v) => merged[k] = List<String>.of(v));
      query.forEach((key, value) {
        final k = key.toString();
        if (value == null) return;
        final values = value is List ? value : <Object?>[value];
        merged.putIfAbsent(k, () => <String>[]);
        for (final item in values) {
          if (item != null) merged[k]!.add(item.toString());
        }
      });
      final pairs = <String>[];
      merged.forEach((key, values) {
        final encodedKey = Uri.encodeQueryComponent(key);
        for (final value in values) {
          pairs.add('$encodedKey=${Uri.encodeQueryComponent(value)}');
        }
      });
      uri = uri.replace(query: pairs.join('&'));
    }

    final hasBody =
        opts.containsKey('json') ||
        opts.containsKey('form') ||
        opts.containsKey('body');
    var method =
        opts['method'] is String && (opts['method'] as String).trim().isNotEmpty
        ? (opts['method'] as String).trim().toUpperCase()
        : (hasBody ? 'POST' : 'GET');
    if (!const <String>{'GET', 'POST', 'HEAD'}.contains(method)) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        '洛雪兼容通道仅允许 GET / POST / HEAD 请求',
      );
    }

    final headers = <String, String>{};
    final rawHeaders = opts['headers'];
    if (rawHeaders is Map) {
      rawHeaders.forEach((key, value) {
        if (value == null) return;
        final name = key.toString();
        final lower = name.toLowerCase();
        if (const <String>{
          'content-length',
          'connection',
          'transfer-encoding',
          'upgrade',
        }.contains(lower)) {
          return;
        }
        headers[name] = value.toString();
      });
    }
    bool hasHeader(String name) =>
        headers.keys.any((k) => k.toLowerCase() == name);
    if (!hasHeader('user-agent')) {
      headers['User-Agent'] = _defaultUserAgent;
    }

    Uint8List? body;
    if (opts.containsKey('json')) {
      if (!hasHeader('content-type')) {
        headers['Content-Type'] = 'application/json; charset=utf-8';
      }
      body = Uint8List.fromList(utf8.encode(jsonEncode(opts['json'])));
    } else if (opts.containsKey('form')) {
      if (!hasHeader('content-type')) {
        headers['Content-Type'] =
            'application/x-www-form-urlencoded; charset=utf-8';
      }
      final form = _asMap(opts['form']);
      final pairs = <String>[];
      form.forEach((key, value) {
        if (value == null) return;
        if (value is List) {
          for (final item in value) {
            pairs.add(
              '${Uri.encodeQueryComponent(key)}=${Uri.encodeQueryComponent(item.toString())}',
            );
          }
        } else {
          pairs.add(
            '${Uri.encodeQueryComponent(key)}=${Uri.encodeQueryComponent(value.toString())}',
          );
        }
      });
      body = Uint8List.fromList(utf8.encode(pairs.join('&')));
    } else if (opts.containsKey('body')) {
      final rawBody = opts['body'];
      if (rawBody != null) {
        body = _asBytes(rawBody, what: 'body');
        if (rawBody is String && !hasHeader('content-type')) {
          headers['Content-Type'] = 'text/plain; charset=utf-8';
        }
      }
    }
    if (method == 'GET' || method == 'HEAD') body = null;

    var timeoutMs = _defaultFetchTimeoutMs;
    final rawTimeout = opts['timeout'];
    if (rawTimeout is num) {
      timeoutMs = rawTimeout.round();
      if (timeoutMs <= 0) timeoutMs = _defaultFetchTimeoutMs;
      if (timeoutMs > 30000) timeoutMs = 30000;
    }
    final timeout = Duration(milliseconds: timeoutMs);

    final redirectMode = opts['redirect'] is String
        ? (opts['redirect'] as String).toLowerCase()
        : 'follow';
    if (!const <String>{'follow', 'manual', 'error'}.contains(redirectMode)) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        "redirect 只能是 'follow' | 'manual' | 'error'",
      );
    }

    if (_lxActive >= lxMaxConcurrent) {
      _lxLog('warn', '洛雪请求并发已达上限（本地保护 $_lxActive/$lxMaxConcurrent），本次请求被拒绝');
      throw const PluginException(
        PluginErrorCodes.network,
        '洛雪脚本并发已达上限（本地保护），请稍后再试',
      );
    }
    _lxActive++;
    var currentUri = uri;
    var currentMethod = method;
    var currentBody = body;
    final stopwatch = Stopwatch()..start();
    final logPath =
        '${currentUri.scheme}://${currentUri.host}${currentUri.path}';
    try {
      for (var hop = 0; hop < 6; hop++) {
        final remaining = timeout - stopwatch.elapsed;
        if (remaining <= Duration.zero) {
          throw const PluginException(
            PluginErrorCodes.network,
            '请求超时，请检查网络后重试',
          );
        }
        final PluginHttpResponseData response;
        try {
          response = await upstreamThrottle.sendGuarded(
            currentUri,
            () => _transport.send(
              method: currentMethod,
              url: currentUri,
              headers: Map<String, String>.of(headers),
              body: currentBody,
              timeout: remaining,
              maxBytes: lxMaxResponseBytes,
            ),
            dedupKey: _fetchDedupKey(currentMethod, currentUri, currentBody),
            onCooldownStarted: (cooldown) {
              _reportUpstreamCooldown(currentUri.host, cooldown);
              _lxLog(
                'warn',
                '上游接口触发风控冷却：${currentUri.host}'
                    '（约 ${cooldown.inSeconds}s 后恢复）',
              );
            },
          );
        } on PluginException catch (error) {
          if (!isUpstreamThrottleMessage(error.message)) {
            _lxLog('warn', '洛雪请求 $currentMethod $logPath 失败：${error.message}');
          }
          rethrow;
        }
        final location = response.headers['location'];
        final isRedirect = const <int>{
          301,
          302,
          303,
          307,
          308,
        }.contains(response.status);
        if (isRedirect && location != null && location.isNotEmpty) {
          if (redirectMode == 'manual') {
            _lxLog(
              'info',
              '洛雪请求 $currentMethod $logPath → ${response.status}（不跟随重定向）',
            );
            return _encodeLxFetchResponse(response, currentUri);
          }
          if (redirectMode == 'error') {
            throw const PluginException(
              PluginErrorCodes.network,
              '请求被重定向，已按设置拒绝',
            );
          }
          if (hop == 5) {
            throw const PluginException(PluginErrorCodes.network, '重定向次数过多');
          }
          final Uri nextRaw;
          try {
            nextRaw = currentUri.resolve(location);
          } on FormatException {
            throw const PluginException(PluginErrorCodes.network, '重定向地址不合法');
          }
          final Uri next;
          try {
            next = await _lxGuard.ensureAllowedUrl(
              nextRaw.toString(),
              allowHttp: lxAllowHttp,
            );
          } on PluginException catch (error) {
            _lxLog('warn', '洛雪重定向被拦截：${error.message}');
            rethrow;
          }
          if (response.status == 303 ||
              ((response.status == 301 || response.status == 302) &&
                  currentMethod == 'POST')) {
            currentMethod = 'GET';
            currentBody = null;
            headers.removeWhere(
              (k, _) => const <String>{
                'content-type',
                'content-length',
              }.contains(k.toLowerCase()),
            );
          }
          currentUri = next;
          continue;
        }
        final elapsedMs = stopwatch.elapsedMilliseconds;
        final ok = response.status >= 200 && response.status < 300;
        if (!ok || elapsedMs >= 2000) {
          _lxLog(
            ok ? 'info' : 'warn',
            '洛雪请求 $currentMethod $logPath → ${response.status}'
            '（${elapsedMs}ms）',
          );
        }
        return _encodeLxFetchResponse(response, currentUri);
      }
      throw const PluginException(PluginErrorCodes.network, '重定向次数过多');
    } finally {
      _lxActive--;
    }
  }

  Map<String, Object?> _encodeLxFetchResponse(
    PluginHttpResponseData response,
    Uri finalUri,
  ) {
    return <String, Object?>{
      'ok': response.status >= 200 && response.status < 300,
      'status': response.status,
      'url': finalUri.toString(),
      'headers': response.headers,
      'body': response.body,
    };
  }

  Map<String, Object?> _encodeFetchResponse(
    PluginHttpResponseData response,
    Uri finalUri,
  ) {
    return <String, Object?>{
      'ok': response.status >= 200 && response.status < 300,
      'status': response.status,
      'url': finalUri.toString(),
      'headers': response.headers,
      'body': response.body,
    };
  }

  /// 供洛雪兼容 shim 核验候选链接的真实码率：发 `Range: bytes=0-4095` 流式探测，
  Future<Object?> _lxProbeUrl(List<Object?> args) async {
    if (!manifest.isLxScript) {
      throw const PluginException(
        PluginErrorCodes.hostNotAllowed,
        '当前插件不支持洛雪兼容网络通道',
      );
    }
    _requirePermission('net');
    if (args.isEmpty) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'probeUrl 需要 url',
      );
    }
    final rawUrl = _asString(args[0], 'url').trim();
    final opts = args.length > 1 ? _asMap(args[1]) : const <String, Object?>{};
    final rawSeconds = opts['seconds'];
    final seconds = rawSeconds is num ? rawSeconds.toDouble() : 0.0;
    var timeoutMs = 3500;
    final rawTimeout = opts['timeoutMs'];
    if (rawTimeout is num && rawTimeout.isFinite && rawTimeout.round() > 0) {
      timeoutMs = rawTimeout.round().clamp(1000, 8000);
    }
    final timeout = Duration(milliseconds: timeoutMs);

    final headers = <String, String>{};
    final rawHeaders = opts['headers'];
    if (rawHeaders is Map) {
      rawHeaders.forEach((key, value) {
        if (value == null) return;
        final name = key.toString();
        final lower = name.toLowerCase();
        if (const <String>{
          'cookie',
          'host',
          'content-length',
          'connection',
          'transfer-encoding',
          'upgrade',
          'range',
        }.contains(lower)) {
          return;
        }
        headers[name] = value.toString();
      });
    }
    headers['Range'] = 'bytes=0-4095';
    if (!headers.keys.any((k) => k.toLowerCase() == 'user-agent')) {
      headers['User-Agent'] = _defaultUserAgent;
    }

    Uri currentUri = await _lxGuard.ensureAllowedUrl(
      rawUrl,
      allowHttp: lxAllowHttp,
    );
    final stopwatch = Stopwatch()..start();

    Map<String, Object?> buildResult({
      required bool ok,
      required bool reachable,
      required bool playable,
      required int status,
      required int totalBytes,
      required String contentType,
      required List<int> headBytes,
      String? fallbackFormat,
      String? error,
    }) {
      final detected = probeAudioFormat(
        url: currentUri.toString(),
        contentType: contentType,
        headBytes: headBytes,
      );
      final format = detected.isNotEmpty
          ? detected
          : (fallbackFormat ?? '').trim().toLowerCase();
      final nonAudio = isNonAudioStream(
        contentType: contentType,
        headBytes: headBytes,
        format: format,
      );
      final encrypted = encryptedAudioFormat(
        url: currentUri.toString(),
        format: format,
      );
      final bitrate = probeBitrateBps(totalBytes, seconds);
      final partial = playable && bitrate != null && bitrate < 40000;
      return <String, Object?>{
        'ok': ok,
        'reachable': reachable,
        'status': status,
        'playable': playable && !nonAudio && encrypted.isEmpty,
        if (encrypted.isNotEmpty) 'encrypted': true,
        if (totalBytes > 0) 'totalBytes': totalBytes,
        'bitrate': ?bitrate,
        'format': format,
        'isFlac': format == 'flac',
        'partial': partial,
        'contentType': contentType,
        'error': ?(error ?? (encrypted.isNotEmpty ? 'encrypted-format' : null)),
      };
    }

    String headerValue(Map<String, String> map, String name) {
      for (final entry in map.entries) {
        if (entry.key.toLowerCase() == name) return entry.value;
      }
      return '';
    }

    for (var hop = 0; hop < 6; hop++) {
      final remaining = timeout - stopwatch.elapsed;
      if (remaining <= Duration.zero) {
        return buildResult(
          ok: false,
          reachable: false,
          playable: false,
          status: 0,
          totalBytes: 0,
          contentType: '',
          headBytes: const <int>[],
          error: '探测超时',
        );
      }
      try {
        final PluginHttpResponseData response;
        try {
          response = await upstreamThrottle.sendGuarded(
            currentUri,
            () => _transport.send(
              method: 'GET',
              url: currentUri,
              headers: Map<String, String>.of(headers),
              body: null,
              timeout: remaining,
              maxBytes: 64 * 1024,
            ),
            onCooldownStarted: (cooldown) {
              _reportUpstreamCooldown(currentUri.host, cooldown);
              _lxLog(
                'warn',
                '上游探测触发风控冷却：${currentUri.host}'
                    '（约 ${cooldown.inSeconds}s 后恢复）',
              );
            },
          );
        } on PluginException catch (error) {
          // 服务器忽略 Range 直接返回完整音频时传输层会因超过 64KB 主动中止；
          // 此时补一次 HEAD 拿 Content-Length / Content-Type，不下载整文件。
          if (error.message.contains('响应过大')) {
            final headRemaining = timeout - stopwatch.elapsed;
            Map<String, String> headHeaders = responseHeadersFallback;
            int headStatus = 200;
            if (headRemaining > Duration.zero) {
              try {
                final head = await upstreamThrottle.sendGuarded(
                  currentUri,
                  () => _transport.send(
                    method: 'HEAD',
                    url: currentUri,
                    headers: <String, String>{...headers}..remove('Range'),
                    body: null,
                    timeout: headRemaining,
                    maxBytes: 1024,
                  ),
                );
                headHeaders = head.headers;
                headStatus = head.status;
              } catch (_) {}
            }
            final headOk = headStatus >= 200 && headStatus < 400;
            final total = headOk ? (probeTotalBytes(headHeaders) ?? 0) : 0;
            final ct = headerValue(headHeaders, 'content-type');
            return buildResult(
              ok: headOk,
              reachable: true,
              playable: headOk,
              status: headStatus,
              totalBytes: total,
              contentType: ct,
              headBytes: const <int>[],
              fallbackFormat: opts['format'] is String
                  ? opts['format'] as String
                  : null,
            );
          }
          if (isUpstreamThrottleMessage(error.message)) rethrow;
          return buildResult(
            ok: false,
            reachable: false,
            playable: false,
            status: 0,
            totalBytes: 0,
            contentType: '',
            headBytes: const <int>[],
            error: error.message,
          );
        }

        final contentType = headerValue(response.headers, 'content-type');
        final locationRaw = headerValue(response.headers, 'location');
        final location = locationRaw.isEmpty ? null : locationRaw;
        final isRedirect = const <int>{
          301,
          302,
          303,
          307,
          308,
        }.contains(response.status);
        if (isRedirect && location != null && location.isNotEmpty) {
          final nextRaw = currentUri.resolve(location);
          currentUri = await _lxGuard.ensureAllowedUrl(
            nextRaw.toString(),
            allowHttp: lxAllowHttp,
          );
          continue;
        }

        final isOk = response.status >= 200 && response.status < 300;
        final totalBytes = isOk ? (probeTotalBytes(response.headers) ?? 0) : 0;
        final headBytes = response.body.length <= 64
            ? response.body
            : response.body.sublist(0, 64);
        return buildResult(
          ok: isOk,
          reachable: true,
          playable: isOk,
          status: response.status,
          totalBytes: totalBytes,
          contentType: contentType,
          headBytes: headBytes,
          fallbackFormat: opts['format'] is String
              ? opts['format'] as String
              : null,
        );
      } on PluginException {
        rethrow;
      } on FormatException {
        return buildResult(
          ok: false,
          reachable: false,
          playable: false,
          status: 0,
          totalBytes: 0,
          contentType: '',
          headBytes: const <int>[],
          error: '重定向地址不合法',
        );
      }
    }
    return buildResult(
      ok: false,
      reachable: false,
      playable: false,
      status: 0,
      totalBytes: 0,
      contentType: '',
      headBytes: const <int>[],
      error: '重定向次数过多',
    );
  }

  static const Map<String, String> responseHeadersFallback = <String, String>{};

  // ---------- host.crypto ----------

  Future<Object?> _crypto(String name, List<Object?> args) async {
    switch (name) {
      case 'crypto.md5':
      case 'crypto.sha1':
      case 'crypto.sha256':
      case 'crypto.sha512':
        final algorithm = name.substring('crypto.'.length);
        final data = _asBytes(args.isEmpty ? null : args[0], what: 'data');
        final output = args.length > 1 ? args[1] : 'hex';
        return _formatBytes(
          PluginCrypto.digest(algorithm, data),
          output,
          defaultFormat: 'hex',
        );
      case 'crypto.hmac':
        if (args.length < 3) {
          throw const PluginException(
            PluginErrorCodes.invalidArgument,
            'hmac 需要 (algorithm, key, data)',
          );
        }
        final algorithm = _asString(args[0], 'algorithm');
        final key = _asBytes(args[1], what: 'key');
        final data = _asBytes(args[2], what: 'data');
        final output = args.length > 3 ? args[3] : 'hex';
        return _formatBytes(
          PluginCrypto.hmacBytes(algorithm, key, data),
          output,
          defaultFormat: 'hex',
        );
      case 'crypto.aes.encrypt':
      case 'crypto.aes.decrypt':
      case 'crypto.des.encrypt':
      case 'crypto.des.decrypt':
        return _symmetric(name, args);
      case 'crypto.rsa.encrypt':
        if (args.length < 2) {
          throw const PluginException(
            PluginErrorCodes.invalidArgument,
            'rsa.encrypt 需要 (data, publicKey)',
          );
        }
        final data = _asBytes(args[0], what: 'data');
        final key = _asString(args[1], 'publicKey');
        final opts = args.length > 2
            ? _asMap(args[2])
            : const <String, Object?>{};
        final padding = opts['padding'] is String
            ? (opts['padding'] as String).toLowerCase()
            : 'pkcs1';
        final bytes = PluginCrypto.rsaEncrypt(
          data: data,
          keyOrPem: key,
          padding: padding,
        );
        return _formatBytes(bytes, opts['output'], defaultFormat: 'hex');
      case 'crypto.x25519.publicKey':
        if (args.isEmpty) {
          throw const PluginException(
            PluginErrorCodes.invalidArgument,
            'x25519.publicKey 需要 (privateKey)',
          );
        }
        return PluginCrypto.x25519PublicKey(
          _asBytes(args[0], what: 'privateKey'),
        );
      case 'crypto.x25519.sharedSecret':
        if (args.length < 2) {
          throw const PluginException(
            PluginErrorCodes.invalidArgument,
            'x25519.sharedSecret 需要 (privateKey, peerPublicKey)',
          );
        }
        return PluginCrypto.x25519SharedSecret(
          _asBytes(args[0], what: 'privateKey'),
          _asBytes(args[1], what: 'peerPublicKey'),
        );
      case 'crypto.randomBytes':
        final rawLength = args.isEmpty ? 16 : args.first;
        if (rawLength is! num) {
          throw const PluginException(
            PluginErrorCodes.invalidArgument,
            'randomBytes 长度必须是数字',
          );
        }
        return PluginCrypto.randomBytes(rawLength.round());
      case 'crypto.uuid':
        return PluginCrypto.uuidV4();
    }
    throw PluginException(PluginErrorCodes.invalidArgument, '未知的宿主调用：$name');
  }

  Future<Object?> _symmetric(String name, List<Object?> args) async {
    final isDes = name.startsWith('crypto.des.');
    final encrypt = name.endsWith('.encrypt');
    final label = isDes ? 'DES' : 'AES';
    if (args.length < 2) {
      throw PluginException(
        PluginErrorCodes.invalidArgument,
        '$label 需要 (data, key, options)',
      );
    }
    final data = _asBytes(args[0], what: 'data');
    final key = _asBytes(args[1], what: 'key');
    final opts = args.length > 2 ? _asMap(args[2]) : const <String, Object?>{};
    final mode = opts['mode'] is String
        ? (opts['mode'] as String).toLowerCase()
        : 'cbc';
    final iv = opts['iv'] == null ? null : _asBytes(opts['iv'], what: 'iv');
    final padding = opts['padding'] != false;
    if (!isDes && mode == 'gcm') {
      final ivBytes = iv ?? Uint8List(0);
      final bytes = encrypt
          ? await PluginCrypto.aesGcmEncrypt(data: data, key: key, iv: ivBytes)
          : await PluginCrypto.aesGcmDecrypt(data: data, key: key, iv: ivBytes);
      if (encrypt) {
        return _formatBytes(bytes, opts['output'], defaultFormat: 'base64');
      }
      final output =
          opts['output'] is String && (opts['output'] as String).isNotEmpty
          ? opts['output']
          : 'utf8';
      return _formatBytes(bytes, output, defaultFormat: 'utf8');
    }
    final Uint8List result;
    if (isDes) {
      result = encrypt
          ? PluginCrypto.desEncrypt(
              data: data,
              key: key,
              mode: mode,
              iv: iv,
              padding: padding,
            )
          : PluginCrypto.desDecrypt(
              data: data,
              key: key,
              mode: mode,
              iv: iv,
              padding: padding,
            );
    } else {
      result = encrypt
          ? PluginCrypto.aesEncrypt(
              data: data,
              key: key,
              mode: mode,
              iv: iv,
              padding: padding,
            )
          : PluginCrypto.aesDecrypt(
              data: data,
              key: key,
              mode: mode,
              iv: iv,
              padding: padding,
            );
    }
    if (encrypt) {
      return _formatBytes(result, opts['output'], defaultFormat: 'base64');
    }
    // 解密：默认按 UTF-8 文本返回；binary 数据请显式 output: 'bytes' | 'hex' | 'base64'
    final output =
        opts['output'] is String && (opts['output'] as String).isNotEmpty
        ? opts['output']
        : 'utf8';
    return _formatBytes(result, output, defaultFormat: 'utf8');
  }

  // ---------- host.codec ----------

  Future<Object?> _codec(String name, List<Object?> args) async {
    switch (name) {
      case 'codec.base64.encode':
        final bytes = _asBytes(args.isEmpty ? null : args[0], what: 'bytes');
        final opts = args.length > 1
            ? _asMap(args[1])
            : const <String, Object?>{};
        return PluginCodec.base64EncodeBytes(
          bytes,
          urlSafe: opts['url'] == true,
        );
      case 'codec.base64.decode':
        return PluginCodec.base64DecodeText(
          _asString(args.isEmpty ? null : args[0], 'text'),
        );
      case 'codec.hex.encode':
        return PluginCodec.hexEncode(
          _asBytes(args.isEmpty ? null : args[0], what: 'bytes'),
        );
      case 'codec.hex.decode':
        return PluginCodec.hexDecode(
          _asString(args.isEmpty ? null : args[0], 'text'),
        );
      case 'codec.utf8.encode':
        return PluginCodec.utf8Encode(
          _asString(args.isEmpty ? null : args[0], 'text'),
        );
      case 'codec.utf8.decode':
        return PluginCodec.utf8Decode(
          _asBytes(args.isEmpty ? null : args[0], what: 'bytes'),
        );
      case 'codec.zlib.deflate':
        return PluginCodec.zlibDeflate(
          _asBytes(args.isEmpty ? null : args[0], what: 'bytes'),
        );
      case 'codec.zlib.decompress':
        return PluginCodec.zlibInflate(
          _asBytes(args.isEmpty ? null : args[0], what: 'bytes'),
        );
      case 'codec.gzip.compress':
        return PluginCodec.gzipCompress(
          _asBytes(args.isEmpty ? null : args[0], what: 'bytes'),
        );
      case 'codec.gzip.decompress':
        return PluginCodec.gzipDecompress(
          _asBytes(args.isEmpty ? null : args[0], what: 'bytes'),
        );
    }
    throw PluginException(PluginErrorCodes.invalidArgument, '未知的宿主调用：$name');
  }

  // ---------- host.storage ----------

  // ---------- host.secrets ----------

  Future<Object?> _riskVerify(List<Object?> args) async {
    final hasAuth = manifest.sources.any(
      (source) => source.requires.contains('auth@1'),
    );
    if (!hasAuth) {
      throw const PluginException(
        PluginErrorCodes.permissionDenied,
        '仅账号插件可以打开人机验证',
      );
    }
    if (isLoginFlowActive?.call() != true) {
      throw const PluginException(
        PluginErrorCodes.permissionDenied,
        '只能在登录流程中打开人机验证',
      );
    }
    final verifier = riskVerify;
    if (verifier == null) {
      throw const PluginException(PluginErrorCodes.unavailable, '当前设备暂不支持人机验证');
    }
    final txAppId = args.isEmpty || args.first == null
        ? ''
        : args.first.toString().trim();
    if (txAppId.isEmpty ||
        txAppId.length > 64 ||
        !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(txAppId)) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        '人机验证参数不合法',
      );
    }
    try {
      final result = await verifier(txAppId);
      if (result == null) return null;
      return <String, Object?>{
        'ticket': result['ticket'] ?? '',
        'randstr': result['randstr'] ?? '',
      };
    } on PluginException {
      rethrow;
    } catch (_) {
      throw const PluginException(PluginErrorCodes.unavailable, '人机验证失败');
    }
  }

  Future<Object?> _openWebSession(List<Object?> args) async {
    if (!manifest.permissions.contains('ui.web')) {
      throw const PluginException(
        PluginErrorCodes.permissionDenied,
        '未声明 ui.web 权限，无法打开登录网页',
      );
    }
    if (isLoginFlowActive?.call() != true) {
      throw const PluginException(
        PluginErrorCodes.permissionDenied,
        '只能在登录流程中打开登录网页',
      );
    }
    final opener = openWebSession;
    if (opener == null) {
      throw const PluginException(PluginErrorCodes.unavailable, '当前设备暂不支持网页登录');
    }
    final opts = _asMap(args.isEmpty ? null : args.first);
    final rawUrl = opts['url'];
    final rawText = rawUrl is String ? rawUrl.trim() : '';
    final uri = rawUrl is String ? Uri.tryParse(rawText) : null;
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        rawText.contains('#')) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        '登录网页地址仅支持 HTTPS',
      );
    }
    final rawTitle = opts['title'];
    final title = rawTitle is String && rawTitle.trim().isNotEmpty
        ? rawTitle.trim()
        : '登录';
    if (title.length > 80) {
      throw const PluginException(PluginErrorCodes.invalidArgument, '登录网页标题过长');
    }
    String? userAgent;
    if (opts['userAgent'] != null) {
      if (opts['userAgent'] is! String) {
        throw const PluginException(
          PluginErrorCodes.invalidArgument,
          'userAgent 必须是字符串',
        );
      }
      final value = (opts['userAgent'] as String).trim();
      if (value.length > 512) {
        throw const PluginException(
          PluginErrorCodes.invalidArgument,
          'userAgent 过长',
        );
      }
      if (value.isNotEmpty) userAgent = value;
    }
    String? finishCookie;
    String? finishUrlPrefix;
    String? finishButton;
    if (opts['finish'] != null) {
      final finish = _asMap(opts['finish']);
      String? readText(String key, {int max = 256}) {
        final value = finish[key];
        if (value == null) return null;
        if (value is! String) {
          throw PluginException(
            PluginErrorCodes.invalidArgument,
            'finish.$key 必须是字符串',
          );
        }
        final trimmed = value.trim();
        if (trimmed.length > max) {
          throw PluginException(
            PluginErrorCodes.invalidArgument,
            'finish.$key 过长',
          );
        }
        return trimmed.isEmpty ? null : trimmed;
      }

      finishCookie = readText('cookie');
      finishButton = readText('button', max: 20);
      finishUrlPrefix = readText('urlPrefix', max: 2048);
      if (finishUrlPrefix != null && !finishUrlPrefix.startsWith('https://')) {
        throw const PluginException(
          PluginErrorCodes.invalidArgument,
          'finish.urlPrefix 必须以 https:// 开头',
        );
      }
    }
    var timeoutMs = PluginWebSessionOptions.defaultTimeoutMs;
    final rawTimeout = opts['timeoutMs'];
    if (rawTimeout != null) {
      if (rawTimeout is! num) {
        throw const PluginException(
          PluginErrorCodes.invalidArgument,
          'timeoutMs 必须是数字',
        );
      }
      timeoutMs = rawTimeout.round().clamp(
        1000,
        PluginWebSessionOptions.maxTimeoutMs,
      );
    }
    try {
      final result = await opener(
        PluginWebSessionOptions(
          url: uri.toString(),
          title: title,
          userAgent: userAgent,
          finishCookie: finishCookie,
          finishUrlPrefix: finishUrlPrefix,
          finishButton: finishButton,
          timeoutMs: timeoutMs,
        ),
      );
      return <String, Object?>{
        'url': result.url,
        'cookies': Map<String, Object?>.from(result.cookies),
      };
    } on PluginException {
      rethrow;
    } catch (error) {
      throw PluginException(PluginErrorCodes.unavailable, '打开登录网页失败：$error');
    }
  }

  Future<Object?> _secrets(String name, List<Object?> args) async {
    _requirePermission('secrets');
    final slot = args.isEmpty ? null : args.first;
    if (slot is! String || slot.isEmpty) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'secrets 槽位名不合法',
      );
    }
    if (!manifest.secrets.contains(slot)) {
      throw PluginException(
        PluginErrorCodes.secretsUndeclared,
        '插件未在清单声明 secrets 槽位：$slot',
      );
    }
    final store = secrets;
    if (store == null) {
      throw const PluginException(PluginErrorCodes.unavailable, '当前环境不支持安全存储');
    }
    final namespace = 'plugin.${manifest.id}';
    switch (name) {
      case 'secrets.get':
        return store.get(namespace, slot);
      case 'secrets.set':
        if (args.length < 2 || args[1] is! String) {
          throw const PluginException(
            PluginErrorCodes.invalidArgument,
            'secrets.set 的值必须是字符串',
          );
        }
        final value = args[1] as String;
        if (utf8.encode(value).length > 64 * 1024) {
          throw const PluginException(
            PluginErrorCodes.invalidArgument,
            'secrets 单个槽位不能超过 64 KB',
          );
        }
        await store.set(namespace, slot, value);
        return null;
      case 'secrets.remove':
        await store.remove(namespace, slot);
        return null;
    }
    throw PluginException(PluginErrorCodes.invalidArgument, '未知的宿主调用：$name');
  }

  Future<Object?> _storage(String name, List<Object?> args) async {
    _requirePermission('storage');
    final opts = _asMap(args.isEmpty ? null : args.first);
    final key = opts['key'];
    if (key is! String || key.isEmpty) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'storage key 不合法',
      );
    }
    if (name == 'storage.remove') {
      onStorageWrite(key, null, true);
      return null;
    }
    onStorageWrite(key, opts['value'], false);
    return null;
  }

  /// 供宿主其它模块读取的默认 App 版本字符串。
  String get hostAppVersion => appVersion.isEmpty ? kAppVersion : appVersion;
}
