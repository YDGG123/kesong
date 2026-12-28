import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../models/plugin_error.dart';

/// `auth@1` 暴露的一种登录方式（由插件声明或宿主按已实现方法推断）。
@immutable
class PluginLoginMethod {
  const PluginLoginMethod({
    required this.id,
    required this.label,
    required this.kind,
  });

  /// 插件自定义 id，如 `qr` / `sms` / `web` / `kugou_qr`。
  final String id;
  final String label;

  /// 宿主渲染方式：`qr` | `sms` | `web`。
  final String kind;

  static const Set<String> supportedKinds = <String>{'qr', 'sms', 'web'};

  static String inferKind(String id) {
    final lower = id.toLowerCase();
    if (lower.contains('sms') || lower.contains('phone')) return 'sms';
    if (lower.contains('web') || lower.contains('browser')) return 'web';
    return 'qr';
  }

  static String defaultLabel(String kind) {
    return switch (kind) {
      'sms' => '短信验证码',
      'web' => '网页登录',
      _ => '扫码登录',
    };
  }
}

/// 插件 `auth@1` 返回的登录会话（已校验）。
@immutable
class PluginAuthSession {
  const PluginAuthSession({
    required this.userId,
    this.nickname,
    this.avatarUrl,
    this.vipType,
    this.membershipLabel,
    this.isMember,
    this.expireAtMs,
    this.credentials,
  });

  final String userId;
  final String? nickname;
  final String? avatarUrl;
  final String? vipType;
  final String? membershipLabel;
  final bool? isMember;
  final int? expireAtMs;

  /// 仅存原生 secrets（`account.<sourceId>/credentials`），绝不写日志或 KV。
  final Object? credentials;

  /// 解析插件返回的会话对象；不是合法对象/缺少 userId 时抛 `invalid-argument`。
  static PluginAuthSession parse(Object? raw) {
    if (raw is! Map) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        '登录结果格式不正确',
      );
    }
    final userIdRaw = raw['userId'];
    final userId = userIdRaw is String || userIdRaw is num
        ? userIdRaw.toString().trim()
        : '';
    if (userId.isEmpty || userId.length > 128) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        '登录结果缺少有效的 userId',
      );
    }
    String? text(Object? value, {int max = 512}) {
      if (value == null) return null;
      if (value is! String && value is! num) return null;
      final trimmed = value.toString().trim();
      if (trimmed.isEmpty) return null;
      return trimmed.length > max ? trimmed.substring(0, max) : trimmed;
    }

    final expireRaw = raw['expireAtMs'];
    int? expireAtMs;
    if (expireRaw is num && expireRaw >= 0) {
      expireAtMs = expireRaw.round();
    }
    bool? isMember;
    if (raw['isMember'] is bool) isMember = raw['isMember'] as bool;
    final avatar = text(raw['avatarUrl'], max: 2048);
    final credentials = raw['credentials'];
    return PluginAuthSession(
      userId: userId,
      nickname: text(raw['nickname'], max: 80),
      avatarUrl: avatar != null && _isHttpImageUrl(avatar) ? avatar : null,
      vipType: text(raw['vipType'], max: 32),
      membershipLabel: text(raw['membershipLabel'], max: 40),
      isMember: isMember,
      expireAtMs: expireAtMs,
      credentials: credentials,
    );
  }

  static bool _isHttpImageUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty;
  }
}

/// 插件 `auth@1.sendSmsCode` 的返回结果。
///
/// `captchaUrl` 非空表示平台要求先完成官方人机/安全验证；
/// 此时短信尚未发送，宿主应引导用户打开官方页面完成验证后再重新获取。
@immutable
class PluginSmsCodeResult {
  const PluginSmsCodeResult({this.retryAfterMs = 60000, this.captchaUrl});

  final int retryAfterMs;
  final String? captchaUrl;

  static const Set<String> trustedCaptchaDomains = <String>{
    'qq.com',
    'tencent.com',
    '163.com',
    '163yun.com',
  };

  /// 只允许官方机构提供的 HTTPS 安全验证页，防止插件把宿主当成任意链接跳板。
  /// 当前放行腾讯（QQ/QQ 音乐）与网易云（网易云音乐）的安全验证域名。
  static String? validateCaptchaUrl(String raw) {
    final text = raw.trim();
    if (text.isEmpty || text.length > 2048) return null;
    final uri = Uri.tryParse(text);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.hasPort && uri.port != 443)) {
      return null;
    }
    final host = uri.host.toLowerCase();
    final trusted = trustedCaptchaDomains.any(
      (domain) => host == domain || host.endsWith('.$domain'),
    );
    return trusted ? uri.toString() : null;
  }

  static PluginSmsCodeResult parse(Object? raw) {
    if (raw is num) {
      return PluginSmsCodeResult(retryAfterMs: _clampRetry(raw));
    }
    if (raw is! Map) {
      return const PluginSmsCodeResult();
    }
    final retryRaw = raw['retryAfterMs'];
    var retryAfterMs = 60000;
    if (retryRaw is num && retryRaw > 0) {
      retryAfterMs = _clampRetry(retryRaw);
    }
    final captchaRaw = raw['captchaUrl'];
    String? captchaUrl;
    if (captchaRaw != null) {
      if (captchaRaw is! String || captchaRaw.trim().isEmpty) {
        throw const PluginException(
          PluginErrorCodes.invalidArgument,
          '插件返回的安全验证地址异常',
        );
      }
      captchaUrl = validateCaptchaUrl(captchaRaw);
      if (captchaUrl == null) {
        throw const PluginException(
          PluginErrorCodes.invalidArgument,
          '插件返回的安全验证地址不受信任',
        );
      }
    }
    return PluginSmsCodeResult(
      retryAfterMs: retryAfterMs,
      captchaUrl: captchaUrl,
    );
  }

  static int _clampRetry(num value) {
    return value.round().clamp(1000, 300000);
  }
}

/// 插件 `smsLogin` 返回 `{captchaUrl: ...}` 时由宿主抛出：
/// 平台在最终登录校验阶段要求先完成官方安全验证，验证完成后再重试登录。
@immutable
class PluginSmsCaptchaRequired implements Exception {
  const PluginSmsCaptchaRequired(this.captchaUrl);

  final String captchaUrl;

  static PluginSmsCaptchaRequired? tryParse(Object? raw) {
    if (raw is! Map || raw['captchaUrl'] == null) return null;
    final result = PluginSmsCodeResult.parse(raw);
    final captchaUrl = result.captchaUrl;
    if (captchaUrl == null) return null;
    return PluginSmsCaptchaRequired(captchaUrl);
  }

  @override
  String toString() => 'PluginSmsCaptchaRequired';
}

/// 插件 `smsLogin` 返回 `{webLoginRequired: true, message: ...}` 时由宿主抛出：
/// 手机号验证码登录被平台风控拦截，且没有可直接打开的验证页，改在手机号页
/// 内打开平台官方网页登录兜底。
@immutable
class PluginSmsWebLoginRequired implements Exception {
  const PluginSmsWebLoginRequired({this.message = '网易云要求行为验证，请在官方网页完成登录。'});

  final String message;

  static PluginSmsWebLoginRequired? tryParse(Object? raw) {
    if (raw is! Map || raw['webLoginRequired'] != true) return null;
    final rawMessage = raw['message'];
    final message = rawMessage is String && rawMessage.trim().isNotEmpty
        ? rawMessage.trim()
        : '网易云要求行为验证，请在官方网页完成登录。';
    return PluginSmsWebLoginRequired(message: message);
  }

  @override
  String toString() => 'PluginSmsWebLoginRequired';
}

/// 插件 `auth@1` 返回的二维码登录票据。

@immutable
class PluginQrLoginTicket {
  const PluginQrLoginTicket({
    required this.qrId,
    this.imageUrl,
    this.imageBytes,
    this.qrText,
    this.message,
    this.expiresInMs = 180000,
    this.pollIntervalMs = 3000,
  });

  final String qrId;
  final String? imageUrl;

  /// 由 `imageDataUrl`（data:image/…;base64,…）解码出的二维码图片字节。
  final Uint8List? imageBytes;
  final String? qrText;
  final String? message;
  final int expiresInMs;
  final int pollIntervalMs;

  static PluginQrLoginTicket parse(Object? raw) {
    if (raw is! Map) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        '二维码登录结果格式不正确',
      );
    }
    final qrId = raw['qrId'];
    if (qrId is! String || qrId.trim().isEmpty || qrId.length > 256) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        '二维码登录没有返回有效的 qrId',
      );
    }
    String? text(Object? value, {int max = 512}) {
      if (value is! String) return null;
      final trimmed = value.trim();
      if (trimmed.isEmpty) return null;
      return trimmed.length > max ? trimmed.substring(0, max) : trimmed;
    }

    final image = text(raw['imageUrl'], max: 2048);
    final imageUrl =
        image != null &&
            image.startsWith('https://') &&
            (Uri.tryParse(image)?.host.isNotEmpty ?? false)
        ? image
        : null;
    final qrText = text(raw['qrText'] ?? raw['qrPayload'], max: 2048);
    Uint8List? imageBytes;
    final dataUrl = raw['imageDataUrl'];
    if (dataUrl is String && dataUrl.startsWith('data:image/')) {
      final comma = dataUrl.indexOf(',');
      if (comma > 0 &&
          dataUrl.substring(0, comma).contains(';base64') &&
          dataUrl.length <= 512 * 1024) {
        try {
          final decoded = base64Decode(dataUrl.substring(comma + 1));
          if (decoded.isNotEmpty && decoded.length <= 384 * 1024) {
            imageBytes = decoded;
          }
        } catch (_) {
          imageBytes = null;
        }
      }
    }
    if (imageUrl == null && imageBytes == null && qrText == null) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        '二维码登录没有返回可展示的二维码内容',
      );
    }
    final pollRaw = raw['pollIntervalMs'];
    final expiresRaw = raw['expiresInMs'];
    return PluginQrLoginTicket(
      qrId: qrId.trim(),
      imageUrl: imageUrl,
      imageBytes: imageBytes,
      qrText: qrText,
      message: text(raw['message'], max: 120),
      expiresInMs: expiresRaw is num && expiresRaw > 0
          ? expiresRaw.round().clamp(5000, 600000)
          : 180000,
      pollIntervalMs: pollRaw is num && pollRaw > 0
          ? pollRaw.round().clamp(1000, 10000)
          : 3000,
    );
  }
}

@immutable
class PluginQrPollResult {
  const PluginQrPollResult({required this.status, this.message, this.session});

  /// `pending` | `scanned` | `confirmed` | `expired` | `cancelled`
  final String status;
  final String? message;
  final PluginAuthSession? session;

  static PluginQrPollResult parse(Object? raw) {
    if (raw is! Map) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        '二维码状态结果格式不正确',
      );
    }
    final status = raw['status'];
    if (status is! String ||
        !const <String>{
          'pending',
          'scanned',
          'confirmed',
          'expired',
          'cancelled',
        }.contains(status)) {
      throw const PluginException(PluginErrorCodes.invalidArgument, '二维码状态不合法');
    }
    final messageRaw = raw['message'];
    final message = messageRaw is String && messageRaw.trim().isNotEmpty
        ? messageRaw.trim()
        : null;
    if (status == 'confirmed') {
      final sessionRaw = raw['session'] ?? raw;
      return PluginQrPollResult(
        status: status,
        message: message,
        session: PluginAuthSession.parse(sessionRaw),
      );
    }
    return PluginQrPollResult(status: status, message: message);
  }
}

/// 短信登录需要选择账号时的候选项（如酷狗一个手机号绑定多个账号，errcode=34175）。
@immutable
class PluginSmsAccountOption {
  const PluginSmsAccountOption({
    required this.userId,
    required this.nickname,
    this.avatarUrl,
    this.level,
  });

  final String userId;
  final String nickname;
  final String? avatarUrl;
  final int? level;
}

/// 插件 `smsLogin` 返回 `{selectionRequired: true, accounts: [...]}` 时由宿主抛出，
/// 登录弹层据此展示账号选择列表；选定后带 `selectedUserId` 重新调用 `smsLogin`。
@immutable
class PluginSmsAccountSelectionRequired implements Exception {
  const PluginSmsAccountSelectionRequired(this.accounts);

  final List<PluginSmsAccountOption> accounts;

  static PluginSmsAccountSelectionRequired? tryParse(Object? raw) {
    if (raw is! Map || raw['selectionRequired'] != true) return null;
    final list = raw['accounts'];
    final options = <PluginSmsAccountOption>[];
    if (list is List) {
      for (final item in list) {
        if (item is! Map) continue;
        final idRaw = item['userId'];
        final id = idRaw is String || idRaw is num
            ? idRaw.toString().trim()
            : '';
        if (id.isEmpty || id.length > 128) continue;
        final nameRaw = item['nickname'];
        final nickname = nameRaw is String && nameRaw.trim().isNotEmpty
            ? nameRaw.trim()
            : '未命名用户';
        final avatarRaw = item['avatarUrl'];
        final avatar =
            avatarRaw is String &&
                PluginAuthSession._isHttpImageUrl(avatarRaw.trim())
            ? avatarRaw.trim()
            : null;
        int? level;
        final levelRaw = item['level'];
        if (levelRaw is num && levelRaw > 0) {
          level = levelRaw.round();
        } else if (levelRaw is String) {
          final parsed = int.tryParse(levelRaw.trim());
          if (parsed != null && parsed > 0) level = parsed;
        }
        options.add(
          PluginSmsAccountOption(
            userId: id,
            nickname: nickname.length > 80
                ? nickname.substring(0, 80)
                : nickname,
            avatarUrl: avatar,
            level: level,
          ),
        );
        if (options.length >= 20) break;
      }
    }
    if (options.isEmpty) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        '账号选择结果缺少有效账号',
      );
    }
    return PluginSmsAccountSelectionRequired(List.unmodifiable(options));
  }

  @override
  String toString() => 'PluginSmsAccountSelectionRequired(${accounts.length})';
}
