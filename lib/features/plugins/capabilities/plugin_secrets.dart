import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/plugin_error.dart';

/// 原生安全存储（`com.yd.kesong.music/secrets`）：iOS Keychain / Android Keystore。
/// 命名空间：`plugin.<pluginId>`（插件自有）与 `account.<sourceId>`（宿主管理的登录凭证）。
abstract interface class PluginSecretsStore {
  Future<String?> get(String namespace, String slot);
  Future<void> set(String namespace, String slot, String value);
  Future<void> remove(String namespace, String slot);
  Future<void> clearNamespace(String namespace);
}

class MethodChannelPluginSecrets implements PluginSecretsStore {
  MethodChannelPluginSecrets({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('com.yd.kesong.music/secrets');

  final MethodChannel _channel;

  @override
  Future<String?> get(String namespace, String slot) async {
    try {
      return await _channel.invokeMethod<String>('get', <String, Object?>{
        'namespace': namespace,
        'slot': slot,
      });
    } on MissingPluginException {
      throw const PluginException(PluginErrorCodes.unavailable, '当前设备暂不支持安全存储');
    } on PlatformException catch (error) {
      throw PluginException(
        PluginErrorCodes.unavailable,
        '读取安全存储失败：${error.message ?? error.code}',
      );
    }
  }

  @override
  Future<void> set(String namespace, String slot, String value) async {
    try {
      await _channel.invokeMethod<void>('set', <String, Object?>{
        'namespace': namespace,
        'slot': slot,
        'value': value,
      });
    } on MissingPluginException {
      throw const PluginException(PluginErrorCodes.unavailable, '当前设备暂不支持安全存储');
    } on PlatformException catch (error) {
      throw PluginException(
        PluginErrorCodes.unavailable,
        '写入安全存储失败：${error.message ?? error.code}',
      );
    }
  }

  @override
  Future<void> remove(String namespace, String slot) async {
    try {
      await _channel.invokeMethod<void>('remove', <String, Object?>{
        'namespace': namespace,
        'slot': slot,
      });
    } on MissingPluginException {
      throw const PluginException(PluginErrorCodes.unavailable, '当前设备暂不支持安全存储');
    } on PlatformException catch (error) {
      throw PluginException(
        PluginErrorCodes.unavailable,
        '删除安全存储失败：${error.message ?? error.code}',
      );
    }
  }

  @override
  Future<void> clearNamespace(String namespace) async {
    try {
      await _channel.invokeMethod<void>('clearNamespace', <String, Object?>{
        'namespace': namespace,
      });
    } on MissingPluginException {
      throw const PluginException(PluginErrorCodes.unavailable, '当前设备暂不支持安全存储');
    } on PlatformException catch (error) {
      throw PluginException(
        PluginErrorCodes.unavailable,
        '清理安全存储失败：${error.message ?? error.code}',
      );
    }
  }
}

/// 内存实现：测试与原生通道不可用时的替身。
class MemoryPluginSecrets implements PluginSecretsStore {
  final Map<String, Map<String, String>> _data =
      <String, Map<String, String>>{};

  @override
  Future<String?> get(String namespace, String slot) async =>
      _data[namespace]?[slot];

  @override
  Future<void> set(String namespace, String slot, String value) async {
    (_data[namespace] ??= <String, String>{})[slot] = value;
  }

  @override
  Future<void> remove(String namespace, String slot) async {
    final bucket = _data[namespace];
    if (bucket == null) return;
    bucket.remove(slot);
    if (bucket.isEmpty) _data.remove(namespace);
  }

  @override
  Future<void> clearNamespace(String namespace) async {
    _data.remove(namespace);
  }
}

final pluginSecretsStoreProvider = Provider<PluginSecretsStore>((ref) {
  return MethodChannelPluginSecrets();
});
