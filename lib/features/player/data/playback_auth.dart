import 'package:flutter/foundation.dart';

/// 播放层所需的账号凭证，与账号模块解耦。
@immutable
class PlaybackCredentials {
  const PlaybackCredentials({required this.token, required this.userid});

  final String token;
  final String userid;

  bool get isLoggedIn => token.isNotEmpty && userid.isNotEmpty;
}

/// 酷狗会员曲取流需要的账号能力，由账号模块实现并注入。
abstract interface class PlaybackAuthSource {
  /// 当前已登录会话；未登录返回 null。
  PlaybackCredentials? get current;

  /// 确保设备已在服务端注册（正式 dfid），并发只发一次。
  Future<void> ensureDeviceRegistered(String token, String userid);

  /// 登录失效时续期一次；失败抛错。
  Future<PlaybackCredentials?> refresh(String token, String userid);

  /// 清除用户级播放授权缓存（换号/退出/续期后调用）。
  Future<void> clearAuthCache();
}

/// 用户级播放授权缓存键（`{userid, auth}` JSON）。
const String kKugouPlayAuthCacheKey = 'moe.playauth.v1';
