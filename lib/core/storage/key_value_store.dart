import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'legacy_keys.dart';

/// 持久化存储抽象。生产环境走原生键值通道（不引第三方插件），
/// 测试用内存实现；原生侧暂不可用时自动回落到内存，不影响本次会话。
///
/// 旧键兼容：读取新键为空时会尝试改名前对应的旧键，读到后搬到新键并删掉旧键，
/// 升级覆盖安装后用户数据（设置、登录态、缓存索引、播放进度等）不丢失。
abstract class KeyValueStore {
  Future<String?> getString(String key);
  Future<void> setString(String key, String value);
  Future<void> remove(String key);
}

class NativeKeyValueStore implements KeyValueStore {
  NativeKeyValueStore()
    : _channel = const MethodChannel('com.yd.kesong.music/prefs');

  final MethodChannel _channel;
  final Map<String, String> _fallback = <String, String>{};
  bool _nativeBroken = false;

  Future<String?> _rawGet(String key) async {
    if (!_nativeBroken) {
      try {
        return await _channel.invokeMethod<String>('get', <String, Object?>{
          'key': key,
        });
      } on MissingPluginException {
        _nativeBroken = true;
      } on PlatformException {
        _nativeBroken = true;
      }
    }
    return _fallback[key];
  }

  Future<void> _rawSet(String key, String value) async {
    if (!_nativeBroken) {
      try {
        await _channel.invokeMethod<bool>('set', <String, Object?>{
          'key': key,
          'value': value,
        });
        return;
      } on MissingPluginException {
        _nativeBroken = true;
      } on PlatformException {
        _nativeBroken = true;
      }
    }
    _fallback[key] = value;
  }

  Future<void> _rawRemove(String key) async {
    if (!_nativeBroken) {
      try {
        await _channel.invokeMethod<bool>('remove', <String, Object?>{
          'key': key,
        });
        return;
      } on MissingPluginException {
        _nativeBroken = true;
      } on PlatformException {
        _nativeBroken = true;
      }
    }
    _fallback.remove(key);
  }

  @override
  Future<String?> getString(String key) async {
    final value = await _rawGet(key);
    if (value != null) return value;
    final legacy = kLegacyKeyByNewKey[key];
    if (legacy == null) return null;
    final old = await _rawGet(legacy);
    if (old == null) return null;
    await _rawSet(key, old);
    await _rawRemove(legacy);
    return old;
  }

  @override
  Future<void> setString(String key, String value) => _rawSet(key, value);

  @override
  Future<void> remove(String key) async {
    await _rawRemove(key);
    final legacy = kLegacyKeyByNewKey[key];
    if (legacy != null) await _rawRemove(legacy);
  }
}

/// 测试 / 后台脚本用的内存存储。
class MemoryKeyValueStore implements KeyValueStore {
  final Map<String, String> values = <String, String>{};

  @override
  Future<String?> getString(String key) async {
    final value = values[key];
    if (value != null) return value;
    final legacy = kLegacyKeyByNewKey[key];
    if (legacy == null) return null;
    final old = values[legacy];
    if (old == null) return null;
    values[key] = old;
    values.remove(legacy);
    return old;
  }

  @override
  Future<void> setString(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> remove(String key) async {
    values.remove(key);
    final legacy = kLegacyKeyByNewKey[key];
    if (legacy != null) values.remove(legacy);
  }
}

final keyValueStoreProvider = Provider<KeyValueStore>(
  (ref) => NativeKeyValueStore(),
);
