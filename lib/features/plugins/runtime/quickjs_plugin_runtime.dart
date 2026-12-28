import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import '../../../core/diagnostics/kesong_log.dart';

import '../models/plugin_error.dart';
import 'plugin_js_glue.dart';
import 'plugin_runtime.dart';

/// 低层 JS 引擎通道（Plan B：原生 quickjs-ng）。每次 create 返回一个独立 runtime id。
///
/// 原生方法约定（全部返回 JSON 字符串，除 create/resolve/interrupt/destroy）：
/// - `create({memoryLimitMb})` → `int` runtimeId
/// - `eval(rtId, code, filename)` → `{"ok":true,"value":...}` / `{"ok":false,"error":{name,message,stack}}`
/// - `pump(rtId)` → `{"error":null|{name,message,stack}}`
/// - `takeRequests(rtId)` → `[{"id":1,"name":"net.fetch","args":"<json string>"}]`
/// - `resolve(rtId, id, ok, payload)`
/// - `interrupt(rtId)`、`destroy(rtId)`
abstract interface class JsEngine {
  Future<int> create({int memoryLimitMb = 64});
  Future<String> eval(int runtimeId, String code, String filename);
  Future<String> pump(int runtimeId);
  Future<String> takeRequests(int runtimeId);
  Future<void> resolve(int runtimeId, int id, bool ok, String payload);
  Future<void> interrupt(int runtimeId);
  Future<void> destroy(int runtimeId);
}

class MethodChannelJsEngine implements JsEngine {
  MethodChannelJsEngine({MethodChannel? channel})
    : _channel =
          channel ?? const MethodChannel('com.yd.kesong.music/plugin_runtime');

  final MethodChannel _channel;

  @override
  Future<int> create({int memoryLimitMb = 64}) async {
    try {
      final id = await _channel.invokeMethod<int>('create', <String, Object?>{
        'memoryLimitMb': memoryLimitMb,
      });
      if (id == null) {
        throw const PluginException(PluginErrorCodes.unavailable, '插件运行时不可用');
      }
      return id;
    } on PlatformException catch (error) {
      throw PluginException(
        PluginErrorCodes.unavailable,
        '插件运行时不可用：${error.message ?? error.code}',
      );
    } on MissingPluginException {
      throw const PluginException(
        PluginErrorCodes.unavailable,
        '当前设备暂不支持插件运行时',
      );
    }
  }

  @override
  Future<String> eval(int runtimeId, String code, String filename) async {
    try {
      return await _channel.invokeMethod<String>('eval', <String, Object?>{
            'runtimeId': runtimeId,
            'code': code,
            'filename': filename,
          }) ??
          '{"ok":false,"error":{"name":"Error","message":"运行时没有返回结果"}}';
    } on MissingPluginException {
      throw const PluginException(
        PluginErrorCodes.unavailable,
        '当前设备暂不支持插件运行时',
      );
    }
  }

  @override
  Future<String> pump(int runtimeId) async {
    try {
      return await _channel.invokeMethod<String>('pump', <String, Object?>{
            'runtimeId': runtimeId,
          }) ??
          '{"error":null}';
    } on MissingPluginException {
      throw const PluginException(
        PluginErrorCodes.unavailable,
        '当前设备暂不支持插件运行时',
      );
    }
  }

  @override
  Future<String> takeRequests(int runtimeId) async {
    try {
      return await _channel.invokeMethod<String>(
            'takeRequests',
            <String, Object?>{'runtimeId': runtimeId},
          ) ??
          '[]';
    } on MissingPluginException {
      throw const PluginException(
        PluginErrorCodes.unavailable,
        '当前设备暂不支持插件运行时',
      );
    }
  }

  @override
  Future<void> resolve(int runtimeId, int id, bool ok, String payload) async {
    try {
      await _channel.invokeMethod<void>('resolve', <String, Object?>{
        'runtimeId': runtimeId,
        'id': id,
        'ok': ok,
        'payload': payload,
      });
    } on MissingPluginException {
      throw const PluginException(
        PluginErrorCodes.unavailable,
        '当前设备暂不支持插件运行时',
      );
    }
  }

  @override
  Future<void> interrupt(int runtimeId) async {
    try {
      await _channel.invokeMethod<void>('interrupt', <String, Object?>{
        'runtimeId': runtimeId,
      });
    } on MissingPluginException {
      // 忽略：退出路径上的尽力而为
    } on PlatformException {
      // 忽略：退出路径上的尽力而为
    }
  }

  @override
  Future<void> destroy(int runtimeId) async {
    try {
      await _channel.invokeMethod<void>('destroy', <String, Object?>{
        'runtimeId': runtimeId,
      });
    } on MissingPluginException {
      // 忽略
    } on PlatformException {
      // 忽略
    }
  }
}

/// 把 Dart 值编码成宿主→JS 的 JSON 协议：Uint8List/TypedData 变成 `{"$bytes": base64}`。
Object? encodeHostWire(Object? value) {
  if (value == null || value is bool || value is String) return value;
  if (value is num) return value.isFinite ? value : null;
  if (value is Uint8List) {
    return <String, Object?>{r'$bytes': base64Encode(value)};
  }
  if (value is List<int>) {
    return <String, Object?>{r'$bytes': base64Encode(value)};
  }
  if (value is List) {
    return value.map(encodeHostWire).toList(growable: false);
  }
  if (value is Map) {
    final out = <String, Object?>{};
    value.forEach((key, item) {
      if (item == null) return;
      out[key.toString()] = encodeHostWire(item);
    });
    return out;
  }
  throw const PluginException(
    PluginErrorCodes.invalidArgument,
    '宿主返回值不是可序列化的 JSON 值',
  );
}

/// 把 JS→宿主的参数解码：`{"$bytes": base64}` 还原为 Uint8List。
Object? decodeHostWire(Object? value) {
  if (value is Map) {
    if (value.length == 1 && value[r'$bytes'] is String) {
      try {
        return base64Decode(value[r'$bytes'] as String);
      } on FormatException {
        throw const PluginException(
          PluginErrorCodes.invalidArgument,
          '字节参数不是合法的 base64',
        );
      }
    }
    final out = <String, Object?>{};
    value.forEach((key, item) {
      out[key.toString()] = decodeHostWire(item);
    });
    return out;
  }
  if (value is List) {
    return value.map(decodeHostWire).toList(growable: false);
  }
  return value;
}

class _HostOutcome {
  const _HostOutcome(this.id, this.ok, this.payload);

  final int id;
  final bool ok;
  final String payload;
}

class _InvocationToken {
  _InvocationToken({
    required this.sourceId,
    required this.capability,
    required this.method,
  });

  final String sourceId;
  final String capability;
  final String method;
  bool cancelled = false;
  final Completer<void> _cancelSignal = Completer<void>();

  Future<void> get onCancel => _cancelSignal.future;

  void cancel() {
    if (cancelled) return;
    cancelled = true;
    if (!_cancelSignal.isCompleted) _cancelSignal.complete();
  }
}

/// Plan B 实现：Dart 侧驱动 glue 事件循环，原生侧只负责 eval / pump / 请求队列。
class QuickJsPluginRuntime implements PluginRuntime, CancellablePluginRuntime {
  QuickJsPluginRuntime({JsEngine Function()? engineFactory})
    : _engineFactory = engineFactory ?? MethodChannelJsEngine.new;

  final JsEngine Function() _engineFactory;
  JsEngine? _engine;
  int? _runtimeId;
  int _callSeq = 1;
  bool _destroyed = false;
  String? _pluginId;
  PluginHostRequestHandler? _onHostRequest;
  Future<void> _serial = Future<void>.value();
  final Set<_InvocationToken> _invocations = <_InvocationToken>{};

  @override
  void cancelInvocation({
    required String sourceId,
    required String capability,
    required String method,
  }) {
    final targets = _invocations
        .where(
          (token) =>
              token.sourceId == sourceId &&
              token.capability == capability &&
              token.method == method,
        )
        .toList(growable: false);
    for (final token in targets) {
      token.cancel();
    }
  }

  Future<T> _exclusive<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _serial = _serial.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stack) {
        completer.completeError(error, stack);
      }
    });
    return completer.future;
  }

  @override
  Future<PluginActivation> activate(
    PluginRuntimeEnvironment environment, {
    required PluginHostRequestHandler onHostRequest,
    Duration timeout = const Duration(seconds: 5),
  }) {
    return _exclusive(() async {
      if (_destroyed) {
        throw const PluginException(PluginErrorCodes.pluginStopped, '插件已停止');
      }
      _onHostRequest = onHostRequest;
      _pluginId = environment.pluginId;
      final engine = _engine ??= _engineFactory();
      final runtimeId = _runtimeId ??= await engine.create();
      try {
        final envJson = jsonEncode(
          encodeHostWire(environment.toJsEnvironment()),
        );
        await _eval(
          engine,
          runtimeId,
          'globalThis.__ks_env = $envJson;',
          'env.js',
        );
        await _eval(engine, runtimeId, kPluginGlueJs, 'kesong-glue.js');
        await _eval(engine, runtimeId, environment.code, environment.filename);
        await _eval(engine, runtimeId, '__ks_activate_start();', 'activate.js');
        final resultJson = await _runLoop<String?>(
          engine,
          runtimeId,
          () async {
            final value = await _evalValue(
              engine,
              runtimeId,
              '__ks_take_activate_result()',
            );
            if (value is String && value.isNotEmpty) return value;
            return null;
          },
          timeout: timeout,
          timeoutMessage: '插件启动超时',
        );
        final result = jsonDecode(resultJson ?? '{}');
        if (result is! Map || result['ok'] != true) {
          final error = PluginException.fromJson(
            result is Map ? result['error'] : null,
          );
          throw PluginException(
            error.code == PluginErrorCodes.timeout
                ? PluginErrorCodes.timeout
                : PluginErrorCodes.script,
            error.message,
            stack: error.stack,
          );
        }
        final dumped = await _evalValue(
          engine,
          runtimeId,
          '__ks_dump_sources()',
        );
        return PluginActivation(sources: _parseSources(dumped));
      } catch (error) {
        // 启动失败：打断仍在跑的脚本，让 runtime 回到干净状态由调用方 destroy。
        await engine.interrupt(runtimeId);
        rethrow;
      }
    });
  }

  @override
  Future<Object?> invoke({
    required String sourceId,
    required String capability,
    required String method,
    required List<Object?> args,
    Duration timeout = const Duration(seconds: 20),
  }) {
    final token = _InvocationToken(
      sourceId: sourceId,
      capability: capability,
      method: method,
    );
    final stopwatch = Stopwatch()..start();
    final log = KesongLog.instance;
    _invocations.add(token);
    final future = _exclusive(() async {
      if (token.cancelled) {
        _invocations.remove(token);
        throw const PluginException(PluginErrorCodes.timeout, '请求已取消');
      }
      try {
        final engine = _engine;
        final runtimeId = _runtimeId;
        if (_destroyed || engine == null || runtimeId == null) {
          throw const PluginException(PluginErrorCodes.pluginStopped, '插件已停止');
        }
        final callId = _callSeq++;
        final argsJson = jsonEncode(encodeHostWire(args));
        await _eval(
          engine,
          runtimeId,
          '__ks_invoke_start(${jsonEncode(sourceId)}, ${jsonEncode(capability)}, '
              '${jsonEncode(method)}, ${jsonEncode(argsJson)}, $callId);',
          'invoke.js',
        );
        final resultJson = await _runLoop<String?>(
          engine,
          runtimeId,
          () async {
            final value = await _evalValue(
              engine,
              runtimeId,
              '__ks_take_result($callId)',
            );
            if (value is String && value.isNotEmpty) return value;
            return null;
          },
          timeout: timeout,
          timeoutMessage: '插件响应超时',
          token: token,
        );
        final decoded = jsonDecode(resultJson ?? '{}');
        if (decoded is! Map) {
          throw const PluginException(PluginErrorCodes.script, '插件返回了无法识别的结果');
        }
        if (decoded['callId'] != null && decoded['callId'] != callId) {
          throw const PluginException(PluginErrorCodes.script, '插件返回结果错位，请重试');
        }
        if (decoded['ok'] == true) return decoded['value'];
        throw _errorFromInvoke(decoded['error']);
      } finally {
        _invocations.remove(token);
      }
    });
    final bounded = future.timeout(
      timeout + const Duration(seconds: 1),
      onTimeout: () {
        token.cancel();
        final engine = _engine;
        final runtimeId = _runtimeId;
        if (engine != null && runtimeId != null) {
          unawaited(engine.interrupt(runtimeId));
        }
        throw const PluginException(PluginErrorCodes.timeout, '插件响应超时');
      },
    );
    return _observeInvoke(
      bounded,
      sourceId: sourceId,
      capability: capability,
      method: method,
      args: args,
      stopwatch: stopwatch,
      log: log,
    );
  }

  Future<Object?> _observeInvoke(
    Future<Object?> future, {
    required String sourceId,
    required String capability,
    required String method,
    required List<Object?> args,
    required Stopwatch stopwatch,
    required KesongLog log,
  }) async {
    final trackTag = _trackTagFromArgs(method, args);
    // 注意 elapsedMs 必须在 future 完成、写日志这一刻读取；若在 await 前放入
    // baseFields，Map 会存死启动时的 0ms。
    final baseFields = <String, Object?>{
      'pluginId': _pluginId,
      'sourceId': sourceId,
      'capability': capability,
      'method': method,
      'track': ?trackTag,
    };
    try {
      final result = await future;
      log.debug(
        'plugin',
        'plugin.invoke',
        message: '$sourceId · $method 完成',
        fields: <String, Object?>{
          ...baseFields,
          'elapsedMs': stopwatch.elapsedMilliseconds,
          'status': 'ok',
        },
      );
      return result;
    } on PluginException catch (error) {
      final cancelled = error.message.contains('请求已取消');
      log.log(
        cancelled ? KesongLogLevel.info : KesongLogLevel.warn,
        'plugin',
        'plugin.invoke',
        message: '$sourceId · $method：${error.message}',
        fields: <String, Object?>{
          ...baseFields,
          'elapsedMs': stopwatch.elapsedMilliseconds,
          'status': cancelled ? 'cancelled' : 'failed',
          'code': error.code,
          'error': error.message,
        },
      );
      rethrow;
    } catch (error) {
      log.warn(
        'plugin',
        'plugin.invoke',
        message: '$sourceId · $method：$error',
        fields: <String, Object?>{
          ...baseFields,
          'elapsedMs': stopwatch.elapsedMilliseconds,
          'status': 'failed',
          'error': '$error',
        },
      );
      rethrow;
    }
  }

  /// 从 getAudioSource 的歌曲入参里提取短标签（歌名+ref），方便在插件日志里
  /// 区分并发/竞速中不同脚本的调用是在取哪首歌。
  static String? _trackTagFromArgs(String method, List<Object?> args) {
    if (method != 'getAudioSource' || args.isEmpty) return null;
    final first = args.first;
    if (first is! Map) return null;
    String? ref;
    for (final key in const <String>['ref', 'id', 'songmid', 'mid', 'hash']) {
      final value = first[key];
      if (value != null && '$value'.trim().isNotEmpty) {
        ref = '$value'.trim();
        break;
      }
    }
    final rawTitle = first['title'] ?? first['name'];
    final title = rawTitle is String && rawTitle.trim().isNotEmpty
        ? rawTitle.trim()
        : null;
    String cut(String value) =>
        value.length > 24 ? value.substring(0, 24) : value;
    if (title != null && ref != null) return '${cut(title)}(${cut(ref)})';
    if (title != null) return cut(title);
    if (ref != null) return cut(ref);
    return null;
  }

  PluginException _errorFromInvoke(Object? raw) {
    final info = raw is Map ? raw : const <Object?, Object?>{};
    final code = info['code'] is String && (info['code'] as String).isNotEmpty
        ? info['code'] as String
        : PluginErrorCodes.script;
    final message =
        info['message'] is String && (info['message'] as String).isNotEmpty
        ? info['message'] as String
        : '插件运行出错';
    final stack = info['stack'] is String ? info['stack'] as String : null;
    // 语义码与宿主码都原样保留；未知码归为 script。
    final normalized = PluginErrorCodes.all.contains(code)
        ? code
        : PluginErrorCodes.script;
    return PluginException(normalized, message, stack: stack);
  }

  @override
  Future<void> dispose({Duration timeout = const Duration(seconds: 3)}) {
    return _exclusive(() async {
      if (_destroyed) return;
      _destroyed = true;
      final engine = _engine;
      final runtimeId = _runtimeId;
      _engine = null;
      _runtimeId = null;
      if (engine == null || runtimeId == null) return;
      try {
        // 尽力调用插件 dispose（短超时、吞掉所有异常），随后销毁引擎。
        await _evalValue(engine, runtimeId, '__ks_dispose_start()');
        await _runLoop<String?>(
          engine,
          runtimeId,
          () async {
            final value = await _evalValue(
              engine,
              runtimeId,
              '__ks_take_dispose_result()',
            );
            if (value is String && value.isNotEmpty) return value;
            return null;
          },
          timeout: timeout,
          timeoutMessage: '插件停止超时',
          swallowErrors: true,
        );
      } catch (_) {
        // dispose 失败不影响卸载/停用
      } finally {
        await engine.interrupt(runtimeId);
        await engine.destroy(runtimeId);
      }
    });
  }

  Future<Object?> _eval(
    JsEngine engine,
    int runtimeId,
    String code,
    String filename,
  ) async {
    final raw = await engine.eval(runtimeId, code, filename);
    final decoded = _decodeEvalEnvelope(raw);
    if (decoded is Map && decoded['ok'] == true) return decoded['value'];
    final error = decoded is Map ? decoded['error'] : null;
    if (error is Map) {
      final name = error['name'] is String ? error['name'] as String : 'Error';
      final message = error['message'] is String
          ? error['message'] as String
          : '脚本执行失败';
      final stack = error['stack'] is String ? error['stack'] as String : null;
      final text =
          name == 'Interrupted' || message.toLowerCase().contains('interrupt')
          ? '脚本被中断（可能执行了死循环或已被停止）'
          : '$name: $message';
      throw PluginException(PluginErrorCodes.script, text, stack: stack);
    }
    throw const PluginException(PluginErrorCodes.script, '脚本执行失败');
  }

  Future<Object?> _evalValue(
    JsEngine engine,
    int runtimeId,
    String code,
  ) async {
    return _eval(engine, runtimeId, code, 'host.js');
  }

  Object? _decodeEvalEnvelope(String raw) {
    if (raw.isEmpty) return null;
    try {
      return jsonDecode(raw);
    } on FormatException {
      throw const PluginException(PluginErrorCodes.unavailable, '插件运行时返回了无效数据');
    }
  }

  Future<void> _checkPumpError(JsEngine engine, int runtimeId) async {
    final raw = await engine.pump(runtimeId);
    if (raw.isEmpty) return;
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return;
    final error = decoded['error'];
    if (error == null) return;
    if (error is Map) {
      final name = error['name'] is String ? error['name'] as String : 'Error';
      final message = error['message'] is String
          ? error['message'] as String
          : '脚本里有未捕获的异常';
      final stack = error['stack'] is String ? error['stack'] as String : null;
      final text =
          name == 'Interrupted' || message.toLowerCase().contains('interrupt')
          ? '脚本被中断（可能执行了死循环或已被停止）'
          : '$name: $message';
      throw PluginException(PluginErrorCodes.script, text, stack: stack);
    }
    throw const PluginException(PluginErrorCodes.script, '脚本里有未捕获的异常');
  }

  List<HostRequest> _decodeRequests(String raw) {
    if (raw.isEmpty) return const <HostRequest>[];
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const <HostRequest>[];
    final out = <HostRequest>[];
    for (final item in decoded) {
      if (item is! Map) continue;
      final id = item['id'];
      final name = item['name'];
      if (id is! num || name is! String) continue;
      Object? parsedArgs;
      final argsRaw = item['args'];
      if (argsRaw is String && argsRaw.isNotEmpty) {
        try {
          parsedArgs = decodeHostWire(jsonDecode(argsRaw));
        } on FormatException {
          parsedArgs = null;
        }
      }
      if (parsedArgs is List) {
        out.add(HostRequest(id: id.toInt(), name: name, args: parsedArgs));
      } else if (parsedArgs is Map) {
        // 兼容旧胶水：通知类调用曾直接发对象而不是参数数组。
        out.add(
          HostRequest(id: id.toInt(), name: name, args: <Object?>[parsedArgs]),
        );
      } else {
        out.add(
          HostRequest(id: id.toInt(), name: name, args: const <Object?>[]),
        );
      }
    }
    return out;
  }

  Future<T?> _runLoop<T>(
    JsEngine engine,
    int runtimeId,
    Future<T?> Function() read, {
    required Duration timeout,
    required String timeoutMessage,
    bool swallowErrors = false,
    _InvocationToken? token,
  }) async {
    final stopwatch = Stopwatch()..start();
    final inbox = <_HostOutcome>[];
    final pendingRequestIds = <int>{};
    final cancelledRequestIds = <int>{};
    var pendingHandlers = 0;
    Completer<void>? wake;
    var idleRounds = 0;
    var cancelHandled = false;
    Duration? cancelDeadline;

    void notify() {
      final current = wake;
      wake = null;
      if (current != null && !current.isCompleted) current.complete();
    }

    Future<void> handle(HostRequest request) async {
      _HostOutcome outcome;
      try {
        final value = await _onHostRequest!(request);
        outcome = _HostOutcome(
          request.id,
          true,
          jsonEncode(encodeHostWire(value)),
        );
      } on PluginException catch (error) {
        outcome = _HostOutcome(request.id, false, jsonEncode(error.toJson()));
      } catch (error) {
        outcome = _HostOutcome(
          request.id,
          false,
          jsonEncode(
            PluginException(
              PluginErrorCodes.script,
              '宿主处理 ${request.name} 出错',
            ).toJson(),
          ),
        );
      }
      if (cancelledRequestIds.contains(request.id)) return;
      pendingRequestIds.remove(request.id);
      inbox.add(outcome);
      notify();
    }

    try {
      while (true) {
        if (_destroyed && !swallowErrors) {
          throw const PluginException(PluginErrorCodes.pluginStopped, '插件已停止');
        }
        final cancelled = token?.cancelled ?? false;
        if (cancelled) {
          if (!cancelHandled) {
            cancelHandled = true;
            cancelDeadline =
                stopwatch.elapsed + const Duration(milliseconds: 350);
            final payload = jsonEncode(<String, Object?>{
              'code': PluginErrorCodes.timeout,
              'message': '请求已取消',
            });
            for (final id in pendingRequestIds.toList(growable: false)) {
              pendingRequestIds.remove(id);
              cancelledRequestIds.add(id);
              await engine.resolve(runtimeId, id, false, payload);
            }
            await _checkPumpError(engine, runtimeId);
          }
          if (stopwatch.elapsed > cancelDeadline!) {
            await engine.interrupt(runtimeId);
            throw const PluginException(PluginErrorCodes.timeout, '请求已取消');
          }
        }
        if (stopwatch.elapsed > timeout) {
          await engine.interrupt(runtimeId);
          throw PluginException(PluginErrorCodes.timeout, timeoutMessage);
        }
        while (inbox.isNotEmpty) {
          final outcome = inbox.removeAt(0);
          pendingRequestIds.remove(outcome.id);
          await engine.resolve(
            runtimeId,
            outcome.id,
            outcome.ok,
            outcome.payload,
          );
          await _checkPumpError(engine, runtimeId);
        }
        final requests = _decodeRequests(await engine.takeRequests(runtimeId));
        for (final request in requests) {
          if (cancelled) {
            cancelledRequestIds.add(request.id);
            inbox.add(
              _HostOutcome(
                request.id,
                false,
                jsonEncode(<String, Object?>{
                  'code': PluginErrorCodes.timeout,
                  'message': '请求已取消',
                }),
              ),
            );
            continue;
          }
          pendingRequestIds.add(request.id);
          pendingHandlers++;
          unawaited(
            handle(request).whenComplete(() {
              pendingHandlers--;
              notify();
            }),
          );
        }
        await _checkPumpError(engine, runtimeId);
        final result = await read();
        if (result != null) {
          if (cancelled) {
            throw const PluginException(PluginErrorCodes.timeout, '请求已取消');
          }
          return result;
        }
        if (requests.isNotEmpty || inbox.isNotEmpty) {
          idleRounds = 0;
          continue;
        }
        if (pendingHandlers == 0) {
          if (cancelled) {
            idleRounds = 0;
          } else {
            idleRounds++;
            if (idleRounds >= 3) {
              throw const PluginException(
                PluginErrorCodes.script,
                '插件没有返回结果（可能卡在等待中）',
              );
            }
          }
        } else {
          idleRounds = 0;
        }
        final waiter = Completer<void>();
        wake = waiter;
        await Future.any<void>(<Future<void>>[
          waiter.future,
          Future<void>.delayed(const Duration(milliseconds: 8)),
          if (token != null) token.onCancel,
        ]);
      }
    } on PluginException {
      if (swallowErrors) return null;
      rethrow;
    }
  }

  List<RegisteredSource> _parseSources(Object? dumped) {
    if (dumped is! String || dumped.isEmpty) return const <RegisteredSource>[];
    final decoded = jsonDecode(dumped);
    if (decoded is! List) return const <RegisteredSource>[];
    final out = <RegisteredSource>[];
    for (final item in decoded) {
      if (item is! Map) continue;
      final id = item['id'];
      if (id is! String || id.isEmpty) continue;
      final capsRaw = item['capabilities'];
      final caps = <String, RegisteredCapability>{};
      if (capsRaw is Map) {
        capsRaw.forEach((key, value) {
          if (value is! Map) return;
          final methodsRaw = value['methods'];
          final methods = <String>{
            if (methodsRaw is List) ...methodsRaw.whereType<String>(),
          };
          final constantsRaw = value['constants'];
          final constants = <String, Object?>{};
          if (constantsRaw is Map) {
            constantsRaw.forEach((k, v) => constants[k.toString()] = v);
          }
          caps[key.toString()] = RegisteredCapability(
            methods: Set<String>.unmodifiable(methods),
            constants: Map<String, Object?>.unmodifiable(constants),
          );
        });
      }
      out.add(
        RegisteredSource(
          id: id,
          capabilities: Map<String, RegisteredCapability>.unmodifiable(caps),
        ),
      );
    }
    return out;
  }
}
