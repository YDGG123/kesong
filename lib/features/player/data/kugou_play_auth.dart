import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'device_identity.dart';
import 'moe_http.dart';
import 'playback_auth.dart';
import 'prefs.dart';

const String _playAuthUa =
    'Android15-1070-11083-46-0-DiscoveryDRADProtocol-wifi';
const String _liteSalt = 'LnT6xpN3khm36zse0QzvmgTZ3waWdRSA';
const String _gatewayHost = 'https://gateway.kugou.com';

class _AuthProfile {
  const _AuthProfile({
    required this.appid,
    required this.clientver,
    required this.salt,
    required this.name,
  });

  final int appid;
  final String clientver;
  final String salt;
  final String name;
}

/// 只走酷狗概念版身份（appid 3116）：账号登录态与会员权益都挂在概念版上。
const List<_AuthProfile> _authProfiles = <_AuthProfile>[
  _AuthProfile(appid: 3116, clientver: '11621', salt: _liteSalt, name: '概念版'),
  _AuthProfile(appid: 3116, clientver: '11440', salt: _liteSalt, name: '概念版'),
];

/// 一首歌的播放票据：交给 `/tracker/v5/url` 换直链。
class KugouSongTicket {
  const KugouSongTicket({
    required this.auth,
    required this.openTime,
    required this.moduleId,
  });

  final String auth;
  final int openTime;
  final int moduleId;
}

class KugouAuthOutcome<T> {
  const KugouAuthOutcome({this.value, required this.note, this.dead = false});

  final T? value;
  final String note;
  final bool dead;
}

String _md5Hex(String text) => md5.convert(utf8.encode(text)).toString();

String _sortedParams(Map<String, String> params) {
  final keys = params.keys.toList()..sort();
  return keys.map((key) => '$key=${params[key]}').join();
}

String _sign(Map<String, String> params, String salt) {
  return _md5Hex('$salt${_sortedParams(params)}$salt');
}

String _query(Map<String, String> params) {
  return params.entries
      .map(
        (entry) =>
            '${Uri.encodeQueryComponent(entry.key)}='
            '${Uri.encodeQueryComponent(entry.value)}',
      )
      .join('&');
}

Map<String, String> _headers(DeviceIdentity device, String clienttime) {
  return <String, String>{
    'User-Agent': _playAuthUa,
    'dfid': device.dfid,
    'mid': device.mid,
    'clienttime': clienttime,
    'kg-rc': '1',
    'kg-thash': '5d816a0',
    'kg-rec': '1',
    'kg-rf': 'B9EDA08A64250DEFFBCADDEE00F8F25F',
  };
}

String _cookie(String token, String userid, DeviceIdentity device) {
  return 'token=$token; userid=$userid; dfid=${device.dfid}; '
      'KUGOU_API_MID=${device.mid}';
}

final RegExp _deadPattern = RegExp(
  r'\b2001[78]\b|\b35005\b|token invalid|登录信息失效|登录已失效|请重新登录',
);

/// 判断响应是否是登录失效（20017/20018、35005 token 身份不匹配或对应中文提示）。
bool isKugouAuthDeadResponse(Object? body) {
  if (body is! Map) return false;
  final parts = <String>[
    '${body['status'] ?? ''}',
    '${body['error'] ?? ''}',
    '${body['errmsg'] ?? ''}',
    '${body['errcode'] ?? ''}',
    '${body['error_code'] ?? ''}',
  ];
  return _deadPattern.hasMatch(parts.join(' '));
}

String _truncateNote(String note) {
  final trimmed = note.trim();
  return trimmed.length <= 160 ? trimmed : '${trimmed.substring(0, 160)}…';
}

/// 酷狗账号级播放授权：。
class KugouPlayAuth {
  KugouPlayAuth({MoeHttpClient? http, KeyValueStore? store})
    : _http = http ?? MoeHttpClient(),
      _store = store ?? MemoryKeyValueStore();

  final MoeHttpClient _http;
  final KeyValueStore _store;

  Future<String?> _readCache(String userid) async {
    try {
      final raw = await _store.getString(kKugouPlayAuthCacheKey);
      if (raw == null || raw.isEmpty) return null;
      final parsed = jsonDecode(raw);
      if (parsed is! Map) return null;
      if ('${parsed['userid'] ?? ''}' != userid) return null;
      final auth = '${parsed['auth'] ?? ''}';
      return auth.isEmpty ? null : auth;
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeCache(String userid, String auth) async {
    try {
      await _store.setString(
        kKugouPlayAuthCacheKey,
        jsonEncode(<String, String>{'userid': userid, 'auth': auth}),
      );
    } catch (_) {
      // 存不下也不影响本次播放。
    }
  }

  Future<void> clearCache() async {
    try {
      await _store.remove(kKugouPlayAuthCacheKey);
    } catch (_) {
      // 忽略。
    }
  }

  Future<KugouAuthOutcome<String>> userAuth({
    required PlaybackCredentials credentials,
    required DeviceIdentity device,
    int moduleId = 51,
  }) async {
    final cached = await _readCache(credentials.userid);
    if (cached != null) {
      return KugouAuthOutcome<String>(value: cached, note: '本地已有');
    }
    var last = '无返回';
    var dead = false;
    for (final profile in _authProfiles) {
      final clienttime = '${DateTime.now().millisecondsSinceEpoch ~/ 1000}';
      final params = <String, String>{
        'dfid': device.dfid,
        'mid': device.mid,
        'uuid': '-',
        'appid': '${profile.appid}',
        'clientver': profile.clientver,
        'clienttime': clienttime,
        'token': credentials.token,
        'userid': credentials.userid,
        'module_id': '$moduleId',
      };
      params['signature'] = _sign(params, profile.salt);
      try {
        final res = await _http.getJson(
          Uri.parse('$_gatewayHost/v1/user_verify?${_query(params)}'),
          headers: <String, String>{
            ..._headers(device, clienttime),
            'Cookie': _cookie(credentials.token, credentials.userid, device),
            'x-router': 'trackercdngz.kugou.com',
          },
          timeout: const Duration(seconds: 10),
        );
        if (isKugouAuthDeadResponse(res)) dead = true;
        if (res is Map) {
          final data = res['data'];
          final auth = data is Map ? '${data['auth'] ?? ''}' : '';
          if (auth.isNotEmpty) {
            await _writeCache(credentials.userid, auth);
            return KugouAuthOutcome<String>(
              value: auth,
              note: '${profile.name} 已拿到',
            );
          }
          last = _truncateNote(
            '${profile.name} status=${res['status'] ?? '-'} '
            '${res['error'] ?? res['errmsg'] ?? ''}',
          );
        } else {
          last = '${profile.name} 返回格式异常';
        }
      } catch (error) {
        last = _truncateNote('${profile.name} $error');
      }
    }
    return KugouAuthOutcome<String>(note: last, dead: dead);
  }

  Future<KugouAuthOutcome<KugouSongTicket>> songTicket({
    required PlaybackCredentials credentials,
    required DeviceIdentity device,
    required String hash,
    required int albumAudioId,
    int moduleId = 51,
  }) async {
    final firstLogin = await userAuth(
      credentials: credentials,
      device: device,
      moduleId: moduleId,
    );
    var dead = firstLogin.dead;
    if (firstLogin.value == null || firstLogin.value!.isEmpty) {
      return KugouAuthOutcome<KugouSongTicket>(
        note: firstLogin.note,
        dead: dead,
      );
    }

    final fromCache = firstLogin.note == '本地已有';
    var attempt = await _authorize(
      credentials: credentials,
      device: device,
      loginAuth: firstLogin.value!,
      hash: hash,
      albumAudioId: albumAudioId,
      moduleId: moduleId,
    );
    dead = dead || attempt.dead;
    if (attempt.value != null) {
      return attempt;
    }

    // 缓存里的用户级 auth 可能已随登录态/设备更新过期：清掉缓存换新再试一次。
    if (fromCache) {
      await clearCache();
      final fresh = await userAuth(
        credentials: credentials,
        device: device,
        moduleId: moduleId,
      );
      dead = dead || fresh.dead;
      if (fresh.value != null && fresh.value!.isNotEmpty) {
        attempt = await _authorize(
          credentials: credentials,
          device: device,
          loginAuth: fresh.value!,
          hash: hash,
          albumAudioId: albumAudioId,
          moduleId: moduleId,
        );
        dead = dead || attempt.dead;
        if (attempt.value != null) {
          return KugouAuthOutcome<KugouSongTicket>(
            value: attempt.value,
            note: '${attempt.note}（缓存票据已换新）',
            dead: dead,
          );
        }
      }
    }
    return KugouAuthOutcome<KugouSongTicket>(note: attempt.note, dead: dead);
  }

  Future<KugouAuthOutcome<KugouSongTicket>> _authorize({
    required PlaybackCredentials credentials,
    required DeviceIdentity device,
    required String loginAuth,
    required String hash,
    required int albumAudioId,
    required int moduleId,
  }) async {
    var last = '无票据';
    var dead = false;
    for (final profile in _authProfiles) {
      final clienttime = '${DateTime.now().millisecondsSinceEpoch ~/ 1000}';
      final params = <String, String>{
        'dfid': device.dfid,
        'mid': device.mid,
        'uuid': '-',
        'appid': '${profile.appid}',
        'clientver': profile.clientver,
        'clienttime': clienttime,
        'token': credentials.token,
        'userid': credentials.userid,
        'authorization': loginAuth,
        'module_id': '$moduleId',
        'album_audio_id': '${albumAudioId > 0 ? albumAudioId : 0}',
        'hash': hash.toLowerCase(),
      };
      params['signature'] = _sign(params, profile.salt);
      try {
        final res = await _http.getJson(
          Uri.parse('$_gatewayHost/v1/authorization?${_query(params)}'),
          headers: <String, String>{
            ..._headers(device, clienttime),
            'Cookie': _cookie(credentials.token, credentials.userid, device),
            'x-router': 'trackercdngz.kugou.com',
          },
          timeout: const Duration(seconds: 10),
        );
        if (isKugouAuthDeadResponse(res)) dead = true;
        if (res is Map) {
          final data = res['data'];
          final auth = data is Map ? '${data['auth'] ?? ''}' : '';
          final openRaw = data is Map ? data['open_time'] : null;
          final openTime = openRaw is num
              ? openRaw.toInt()
              : int.tryParse('${openRaw ?? ''}') ?? 0;
          if (auth.isNotEmpty && openTime > 0) {
            return KugouAuthOutcome<KugouSongTicket>(
              value: KugouSongTicket(
                auth: auth,
                openTime: openTime,
                moduleId: moduleId,
              ),
              note: '${profile.name} 拿到播放票据',
            );
          }
          last = _truncateNote(
            '${profile.name} status=${res['status'] ?? '-'} '
            '${res['error'] ?? res['errmsg'] ?? res['errcode'] ?? ''}',
          );
        } else {
          last = '${profile.name} 返回格式异常';
        }
      } catch (error) {
        last = _truncateNote('${profile.name} $error');
      }
    }
    return KugouAuthOutcome<KugouSongTicket>(note: last, dead: dead);
  }
}
