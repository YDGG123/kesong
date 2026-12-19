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

/// 会话元信息：续期节流、设备指纹漂移检测与诊断面板使用，放普通偏好存储。
@immutable
class AccountMeta {
  const AccountMeta({
    this.loginAt = 0,
    this.refreshedAt = 0,
    this.refreshCount = 0,
    this.dfidAtLogin = '',
  });

  final int loginAt;
  final int refreshedAt;
  final int refreshCount;
  final String dfidAtLogin;

  AccountMeta copyWith({
    int? loginAt,
    int? refreshedAt,
    int? refreshCount,
    String? dfidAtLogin,
  }) {
    return AccountMeta(
      loginAt: loginAt ?? this.loginAt,
      refreshedAt: refreshedAt ?? this.refreshedAt,
      refreshCount: refreshCount ?? this.refreshCount,
      dfidAtLogin: dfidAtLogin ?? this.dfidAtLogin,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'loginAt': loginAt,
    'refreshedAt': refreshedAt,
    'refreshCount': refreshCount,
    'dfidAtLogin': dfidAtLogin,
  };

  static AccountMeta fromJson(Object? raw) {
    if (raw is! Map) return const AccountMeta();
    int numOf(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
    return AccountMeta(
      loginAt: numOf(raw['loginAt']),
      refreshedAt: numOf(raw['refreshedAt']),
      refreshCount: numOf(raw['refreshCount']),
      dfidAtLogin: raw['dfidAtLogin'] as String? ?? '',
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
class UserProfile {
  const UserProfile({this.nickname = '', this.avatar = ''});

  final String nickname;
  final String avatar;
}

@immutable
class QrTicket {
  const QrTicket({required this.key, required this.image});

  final String key;

  /// 接口直接给的 PNG base64（可带 data:image 前缀）。
  final String image;
}

enum QrStatus { expired, waiting, scanned, ok }

@immutable
class QrPollResult {
  const QrPollResult({
    required this.status,
    this.token = '',
    this.userid = '',
    this.nickname = '',
    this.avatar = '',
  });

  final QrStatus status;
  final String token;
  final String userid;
  final String nickname;
  final String avatar;
}

@immutable
class RiskVerifyInfo {
  const RiskVerifyInfo({required this.type, required this.txAppId});

  final int type;
  final String txAppId;
}

@immutable
class SmsAccount {
  const SmsAccount({
    required this.userid,
    required this.nickname,
    required this.avatar,
    this.grade,
  });

  final String userid;
  final String nickname;
  final String avatar;
  final int? grade;
}

@immutable
class LoginResult {
  const LoginResult({
    required this.token,
    required this.userid,
    this.nickname = '',
    this.avatar = '',
    this.vipType,
  });

  final String token;
  final String userid;
  final String nickname;
  final String avatar;
  final int? vipType;
}

@immutable
class RefreshedSession {
  const RefreshedSession({required this.token, required this.userid});

  final String token;
  final String userid;
}

class RiskVerificationRequired implements Exception {
  const RiskVerificationRequired(this.eventId);

  final String eventId;

  @override
  String toString() => '需要先完成人机验证';
}

class AccountSelectionRequired implements Exception {
  const AccountSelectionRequired(this.accounts);

  final List<SmsAccount> accounts;

  @override
  String toString() => '该手机号绑定了多个账号，请选择要登录的账号';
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

@immutable
class DailyVipResult {
  const DailyVipResult({required this.upgraded, required this.message});

  final bool upgraded;
  final String message;
}

@immutable
class CloudUploadSong {
  const CloudUploadSong({
    required this.name,
    required this.hash,
    this.albumId,
    this.mixsongid,
  });

  final String name;
  final String hash;
  final int? albumId;
  final int? mixsongid;
}

bool isAuthDeadText(String text) {
  // 20017/20018：登录失效；35005：token 不属于当前（概念版）身份。
  return RegExp(r'\b2001[78]\b|\b35005\b|token invalid|登录信息失效|登录已失效|请重新登录')
      .hasMatch(text);
}
