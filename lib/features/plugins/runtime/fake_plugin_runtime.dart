import 'dart:async';

import '../models/plugin_error.dart';
import 'plugin_runtime.dart';

/// FakeRuntime 上被记录的一次能力调用。
class FakeRuntimeCall {
  const FakeRuntimeCall({
    required this.sourceId,
    required this.capability,
    required this.method,
    required this.args,
    required this.timeout,
  });

  final String sourceId;
  final String capability;
  final String method;
  final List<Object?> args;
  final Duration timeout;
}

/// activate 期间给测试用的上下文：可以模拟插件调用 `host.*`。
class FakeActivateContext {
  FakeActivateContext({required this.environment, required this.hostRequest});

  final PluginRuntimeEnvironment environment;
  final PluginHostRequestHandler hostRequest;
  int _seq = 1;

  /// 模拟插件发起一次 host 调用（等价于 JS 里 `await host.xxx(...)`）。
  Future<Object?> hostCall(
    String name, [
    List<Object?> args = const <Object?>[],
  ]) {
    return hostRequest(HostRequest(id: _seq++, name: name, args: args));
  }
}

/// 测试用 runtime：不跑 JS，把能力实现为 Dart 闭包。
class FakePluginRuntime implements PluginRuntime {
  FakePluginRuntime({
    this.activation = const PluginActivation(sources: <RegisteredSource>[]),
    this.activationByPluginId,
    this.onActivate,
    this.onInvoke,
    this.onDispose,
    this.activateError,
    this.activateDelay = Duration.zero,
  });

  final PluginActivation activation;

  /// 多插件测试用：按 [PluginRuntimeEnvironment.pluginId] 返回各自的激活结果。
  final PluginActivation? Function(String pluginId)? activationByPluginId;
  final Future<void> Function(FakeActivateContext context)? onActivate;
  final Future<Object?> Function(FakeRuntimeCall call)? onInvoke;
  final Future<void> Function()? onDispose;
  final Object? activateError;
  final Duration activateDelay;

  final List<FakeRuntimeCall> calls = <FakeRuntimeCall>[];
  bool activated = false;
  bool disposed = false;
  PluginRuntimeEnvironment? environment;
  PluginHostRequestHandler? _onHostRequest;

  @override
  Future<PluginActivation> activate(
    PluginRuntimeEnvironment environment, {
    required PluginHostRequestHandler onHostRequest,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (disposed) {
      throw const PluginException(PluginErrorCodes.pluginStopped, '插件已停止');
    }
    this.environment = environment;
    _onHostRequest = onHostRequest;
    if (activateDelay > Duration.zero) {
      await Future<void>.delayed(activateDelay);
    }
    final error = activateError;
    if (error != null) throw error;
    if (onActivate != null) {
      await onActivate!(
        FakeActivateContext(
          environment: environment,
          hostRequest: onHostRequest,
        ),
      ).timeout(timeout);
    }
    activated = true;
    return activationByPluginId?.call(environment.pluginId) ?? activation;
  }

  @override
  Future<Object?> invoke({
    required String sourceId,
    required String capability,
    required String method,
    required List<Object?> args,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    if (!activated || disposed) {
      throw const PluginException(PluginErrorCodes.pluginStopped, '插件已停止');
    }
    final call = FakeRuntimeCall(
      sourceId: sourceId,
      capability: capability,
      method: method,
      args: args,
      timeout: timeout,
    );
    calls.add(call);
    final handler = onInvoke;
    if (handler == null) {
      throw PluginException(
        PluginErrorCodes.unsupported,
        '测试替身未实现 $capability.$method',
      );
    }
    try {
      return await handler(call).timeout(timeout);
    } on TimeoutException {
      throw const PluginException(PluginErrorCodes.timeout, '插件响应超时');
    }
  }

  @override
  Future<void> dispose({Duration timeout = const Duration(seconds: 3)}) async {
    if (disposed) return;
    disposed = true;
    activated = false;
    try {
      await onDispose?.call().timeout(timeout);
    } catch (_) {
      // dispose 失败不影响停止流程
    }
  }

  /// 测试用：模拟插件在运行期调用 host API。
  Future<Object?> callHost(
    String name, [
    List<Object?> args = const <Object?>[],
  ]) {
    final handler = _onHostRequest;
    if (handler == null) {
      throw StateError('runtime 尚未 activate');
    }
    return handler(HostRequest(id: 1, name: name, args: args));
  }
}
