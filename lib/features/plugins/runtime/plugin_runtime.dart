import '../models/plugin_error.dart';

/// 插件 JS 发给宿主的一次 `host.*` 调用（宿主已把 argsJson 解成 Dart 结构；字节已还原为 Uint8List）。
class HostRequest {
  const HostRequest({required this.id, required this.name, required this.args});

  final int id;

  /// 如 `net.fetch`、`crypto.md5`、`storage.set`、`timer.set`。
  final String name;

  /// 调用参数数组（JSON 解码后的 Dart 对象）。
  final List<Object?> args;

  /// 第一个参数（多为字符串/对象），不存在时为 null。
  Object? get first => args.isEmpty ? null : args.first;
}

/// 一个能力注册信息：哪些成员是函数（可调用），哪些是常量（注册时读取）。
class RegisteredCapability {
  const RegisteredCapability({required this.methods, required this.constants});

  final Set<String> methods;
  final Map<String, Object?> constants;

  bool hasMethod(String name) => methods.contains(name);

  /// 读取常量里的非负整数毫秒（如 `timeoutMs`），没有或类型不对返回 null。
  int? positiveIntConstant(String key, {int? max}) {
    final value = constants[key];
    if (value is! num) return null;
    var parsed = value.round();
    if (parsed <= 0) return null;
    if (max != null && parsed > max) parsed = max;
    return parsed;
  }

  bool? boolConstant(String key) {
    final value = constants[key];
    return value is bool ? value : null;
  }

  List<String>? stringListConstant(String key) {
    final value = constants[key];
    if (value is! List) return null;
    final out = <String>[];
    for (final item in value) {
      if (item is String && item.trim().isNotEmpty) out.add(item.trim());
    }
    return out;
  }
}

class RegisteredSource {
  const RegisteredSource({required this.id, required this.capabilities});

  final String id;
  final Map<String, RegisteredCapability> capabilities;

  RegisteredCapability? capability(String name) => capabilities[name];
}

/// `activate(host)` 完成后读到的注册表。
class PluginActivation {
  const PluginActivation({required this.sources});

  final List<RegisteredSource> sources;
}

/// 启动一个插件 runtime 所需的全部输入（均已脱敏，不含密钥）。
class PluginRuntimeEnvironment {
  const PluginRuntimeEnvironment({
    required this.pluginId,
    required this.pluginVersion,
    required this.code,
    required this.filename,
    required this.appVersion,
    required this.platform,
    required this.osVersion,
    required this.language,
    required this.deviceId,
    required this.storage,
    required this.localeStrings,
  });

  final String pluginId;
  final String pluginVersion;
  final String code;
  final String filename;
  final String appVersion;
  final String platform;
  final String osVersion;
  final String language;
  final String deviceId;

  /// 插件 storage.json 的当前内容（启动时注入 JS，供同步 host.storage 使用）。
  final Map<String, Object?> storage;

  /// 当前语言对应的文案表（`key -> text`）。
  final Map<String, String> localeStrings;

  /// 注入给 JS 的 `globalThis.__ks_env`。
  Map<String, Object?> toJsEnvironment() => <String, Object?>{
    'plugin': <String, Object?>{'id': pluginId, 'version': pluginVersion},
    'appVersion': appVersion,
    'device': <String, Object?>{
      'platform': platform,
      'osVersion': osVersion,
      'appVersion': appVersion,
      'language': language,
      'deviceId': deviceId,
    },
    'storage': storage,
    'language': language,
    'strings': localeStrings,
  };
}

/// 处理一次 host 调用：返回可 JSON 序列化的值（字节用 Uint8List），失败抛 [PluginException]。
typedef PluginHostRequestHandler = Future<Object?> Function(
  HostRequest request,
);

/// 插件 JS runtime 抽象（Plan B 原生 QuickJS 实现；测试用 FakePluginRuntime）。
abstract class PluginRuntime {
  /// 创建引擎、注入胶水与插件代码、调用 `activate(host)` 并等待完成，返回注册表。
  Future<PluginActivation> activate(
    PluginRuntimeEnvironment environment, {
    required PluginHostRequestHandler onHostRequest,
    Duration timeout = const Duration(seconds: 5),
  });

  /// 调用某个能力的某个方法；插件抛错或超时统一转成 [PluginException]。
  Future<Object?> invoke({
    required String sourceId,
    required String capability,
    required String method,
    required List<Object?> args,
    Duration timeout = const Duration(seconds: 20),
  });

  /// 调用 dispose（若插件返回了）并销毁引擎；重复调用安全。
  Future<void> dispose({Duration timeout = const Duration(seconds: 3)});
}

/// 可选能力：运行时支持取消某类仍在排队或执行中的调用（洛雪取流竞速结束时用）。
abstract interface class CancellablePluginRuntime {
  void cancelInvocation({
    required String sourceId,
    required String capability,
    required String method,
  });
}
