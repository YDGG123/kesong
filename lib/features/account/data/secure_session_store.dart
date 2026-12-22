import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../player/data/prefs.dart';
import '../models/account_models.dart';

/// 旧版内置账号时的登录 token 落盘抽象：仅保留给一次性会话迁移读取。
abstract class SecureSessionStore {
  Future<AccountSession> load();
  Future<void> save(AccountSession session);
  Future<void> clear();
}

/// 读取旧版内置账号存下来的会话（iOS Keychain / 安卓原生通道，原生不可用时回落偏好存储）。
class NativeSecureSessionStore implements SecureSessionStore {
  NativeSecureSessionStore({KeyValueStore? fallbackStore})
    : _channel = const MethodChannel('com.yd.kesong.music/account'),
      _fallbackStore = fallbackStore ?? MemoryKeyValueStore();

  final MethodChannel _channel;
  final KeyValueStore _fallbackStore;
  bool _nativeBroken = false;
  static const String _fallbackKey = 'kesong.account.fallback.v1';

  @override
  Future<AccountSession> load() async {
    if (!_nativeBroken) {
      try {
        final raw = await _channel.invokeMapMethod<String, Object?>('load');
        if (raw != null) return AccountSession.fromJson(raw);
        _nativeBroken = true;
      } on MissingPluginException {
        _nativeBroken = true;
      } on PlatformException {
        _nativeBroken = true;
      }
    }
    final text = await _fallbackStore.getString(_fallbackKey);
    if (text == null || text.isEmpty) return AccountSession.empty;
    try {
      return AccountSession.fromJson(jsonDecode(text));
    } catch (_) {
      // 兼容早期管道分隔格式。
      try {
        final parts = Uri.decodeQueryComponent(text).split('|');
        if (parts.isEmpty || parts.first.isEmpty) return AccountSession.empty;
        return AccountSession(
          token: parts[0],
          userid: parts.length > 1 ? parts[1] : '',
          nickname: parts.length > 2 ? parts[2] : '',
          avatar: parts.length > 3 ? parts[3] : '',
        );
      } catch (_) {
        return AccountSession.empty;
      }
    }
  }

  @override
  Future<void> save(AccountSession session) async {
    if (!_nativeBroken) {
      try {
        final saved = await _channel.invokeMethod<bool>(
          'save',
          session.toJson(),
        );
        if (saved == true) return;
        _nativeBroken = true;
      } on MissingPluginException {
        _nativeBroken = true;
      } on PlatformException {
        _nativeBroken = true;
      }
    }
    await _fallbackStore.setString(_fallbackKey, jsonEncode(session.toJson()));
  }

  @override
  Future<void> clear() async {
    if (!_nativeBroken) {
      try {
        final cleared = await _channel.invokeMethod<bool>('clear');
        if (cleared == true) return;
        _nativeBroken = true;
      } on MissingPluginException {
        _nativeBroken = true;
      } on PlatformException {
        _nativeBroken = true;
      }
    }
    await _fallbackStore.remove(_fallbackKey);
  }
}

class MemorySecureSessionStore implements SecureSessionStore {
  AccountSession session = AccountSession.empty;
  int saves = 0;
  int clears = 0;

  @override
  Future<AccountSession> load() async => session;

  @override
  Future<void> save(AccountSession session) async {
    saves += 1;
    this.session = session;
  }

  @override
  Future<void> clear() async {
    clears += 1;
    session = AccountSession.empty;
  }
}

final secureSessionStoreProvider = Provider<SecureSessionStore>((ref) {
  return NativeSecureSessionStore(
    fallbackStore: ref.watch(keyValueStoreProvider),
  );
});
