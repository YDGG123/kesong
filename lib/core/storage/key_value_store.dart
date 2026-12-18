import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 持久化存储抽象。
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

  @override
  Future<String?> getString(String key) async {
    if (!_nativeBroken) {
      try {
        final value = await _channel.invokeMethod<String>(
          'get',
          <String, Object?>{'key': key},
        );
        return value;
      } on MissingPluginException {
        _nativeBroken = true;
      } on PlatformException {
        _nativeBroken = true;
      }
    }
    return _fallback[key];
  }

  @override
  Future<void> setString(String key, String value) async {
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

  @override
  Future<void> remove(String key) async {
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
}

/// 测试 / 后台脚本用的内存存储。
class MemoryKeyValueStore implements KeyValueStore {
  final Map<String, String> values = <String, String>{};

  @override
  Future<String?> getString(String key) async => values[key];

  @override
  Future<void> setString(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> remove(String key) async {
    values.remove(key);
  }
}

final keyValueStoreProvider = Provider<KeyValueStore>(
  (ref) => NativeKeyValueStore(),
);
