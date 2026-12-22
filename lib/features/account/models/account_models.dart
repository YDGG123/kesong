import 'package:flutter/foundation.dart';

/// 一次酷狗登录会话。token 只落到原生安全存储（iOS Keychain，安卓 M5 接 Keystore）。
@immutable
class AccountSession {
  const AccountSession({
    this.token = '',
    this.userid = '',
    this.nickname = '',
    this.avatar = '',
  });

  static const AccountSession empty = AccountSession();

  final String token;
  final String userid;
  final String nickname;
  final String avatar;

  bool get isLoggedIn => token.isNotEmpty;

  AccountSession copyWith({
    String? token,
    String? userid,
    String? nickname,
    String? avatar,
  }) {
    return AccountSession(
      token: token ?? this.token,
      userid: userid ?? this.userid,
      nickname: nickname ?? this.nickname,
      avatar: avatar ?? this.avatar,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'token': token,
    'userid': userid,
    'nickname': nickname,
    'avatar': avatar,
  };

  static AccountSession fromJson(Object? raw) {
    if (raw is! Map) return empty;
    return AccountSession(
      token: raw['token'] as String? ?? '',
      userid: raw['userid'] as String? ?? '',
      nickname: raw['nickname'] as String? ?? '',
      avatar: raw['avatar'] as String? ?? '',
    );
  }
}

@immutable
class VipInfo {
  const VipInfo({
    required this.vipType,
    required this.expireAt,
    required this.label,
    this.concept = false,
  });

  /// 0 普通用户，1 会员，2 豪华会员。
  final int vipType;

  /// 到期时间（毫秒），0 表示没有。
  final int expireAt;
  final bool concept;
  final String label;

  bool get isVip => vipType > 0;
  DateTime? get expireDate =>
      expireAt > 0 ? DateTime.fromMillisecondsSinceEpoch(expireAt) : null;
}

@immutable
class CloudPlaylist {
  const CloudPlaylist({
    required this.listid,
    required this.gid,
    required this.name,
    required this.count,
    this.cover,
    this.isOwn = true,
    this.isLike = false,
  });

  final String listid;
  final String gid;
  final String name;
  final int count;
  final String? cover;
  final bool isOwn;
  final bool isLike;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'listid': listid,
    'gid': gid,
    'name': name,
    'count': count,
    'cover': cover,
    'isOwn': isOwn,
    'isLike': isLike,
  };

  static CloudPlaylist? fromJson(Object? raw) {
    if (raw is! Map) return null;
    return CloudPlaylist(
      listid: raw['listid'] as String? ?? '',
      gid: raw['gid'] as String? ?? '',
      name: raw['name'] as String? ?? '未命名歌单',
      count: raw['count'] is num ? (raw['count'] as num).toInt() : 0,
      cover: raw['cover'] as String?,
      isOwn: raw['isOwn'] != false,
      isLike: raw['isLike'] == true,
    );
  }
}
