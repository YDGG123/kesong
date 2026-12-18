import 'dart:convert';

import 'package:flutter/services.dart';

import '../../player/data/prefs.dart';
import '../models/account_models.dart';

/// 登录 token 的落盘抽象：生产走原生安全存储，测试走内存。
abstract class SecureSessionStore {
  Future<AccountSession> load();
  Future<void> save(AccountSession session);
  Future<void> clear();
}

/// iOS 走 Keychain（安卓在 M5 接 Keystore 同通道）；原生通道不可用时临时回落普通偏好存储。
class NativeSecureSessionStore implements SecureSessionStore {
  NativeSecureSessionStore({KeyValueStore? fallbackStore})
    : _channel = const MethodChannel('com.yd.kesong.music/account'),
      _fallbackStore = fallbackStore ?? MemoryKeyValueStore();

  final MethodChannel _channel;
  final KeyValueStore _fallbackStore;
  bool _nativeBroken = false;
  static const String _fallbackKey = 'moe.account.fallback.v1';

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

/// 人机验证 / 官方网页登录的原生入口。测试里可替换。
abstract class AccountNativeBridge {
  Future<Map<String, String>?> riskVerify(String txAppId);
  Future<LoginResult?> loginWeb();
}

class MethodChannelAccountBridge implements AccountNativeBridge {
  const MethodChannelAccountBridge();

  static const MethodChannel _channel = MethodChannel(
    'com.yd.kesong.music/account',
  );

  @override
  Future<Map<String, String>?> riskVerify(String txAppId) async {
    try {
      final map = await _channel.invokeMapMethod<String, Object?>(
        'riskVerify',
        <String, Object?>{'txAppId': txAppId},
      );
      if (map == null) return null;
      return <String, String>{
        'ticket': '${map['ticket'] ?? ''}',
        'randstr': '${map['randstr'] ?? ''}',
      };
    } on PlatformException catch (error) {
      if (error.code == 'cancelled') return null;
      throw AccountNativeException(error.message ?? '人机验证失败');
    } on MissingPluginException {
      throw const AccountNativeException('当前设备暂不支持人机验证，请用官方网页登录');
    }
  }

  @override
  Future<LoginResult?> loginWeb() async {
    try {
      final map = await _channel.invokeMapMethod<String, Object?>('loginWeb');
      if (map == null) return null;
      return LoginResult(
        token: '${map['token'] ?? ''}',
        userid: '${map['userid'] ?? ''}',
      );
    } on PlatformException catch (error) {
      if (error.code == 'cancelled') return null;
      throw AccountNativeException(error.message ?? '网页登录失败');
    } on MissingPluginException {
      throw const AccountNativeException('当前设备暂不支持网页登录');
    }
  }
}

class AccountNativeException implements Exception {
  const AccountNativeException(this.message);

  final String message;

  @override
  String toString() => message;
}
